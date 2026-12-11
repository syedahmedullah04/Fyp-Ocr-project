# naye type hints purane Python mein bhi chalein
from __future__ import annotations

# JSON banane/parhne ke liye
import json
# logging (server.log) ke liye
import logging
# environment variables (settings) parhne ke liye
import os
# har request ko ek unique id dene ke liye
import uuid
# server start/stop par models load/close karne ke liye
from contextlib import asynccontextmanager
# file paths ke liye
from pathlib import Path
# type hints
from typing import Dict, Iterator, List, Optional

# NumPy - tasveer ki array
import numpy as np
# .env file se settings load karne ke liye
from dotenv import load_dotenv

# backend_api/.env file ki settings environment mein load karna
load_dotenv(Path(__file__).resolve().parent / ".env")

from fastapi import FastAPI, File, Form, HTTPException, Request, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import Response, StreamingResponse
from pydantic import BaseModel, Field

# optional X-API-Key check (API_KEY env)
import api_key
# searchable PDF banane wali file
import book_tools
# photo ki safai wali file (ip naam se)
import image_processing as ip
# OCR pipeline aur us ke result ki classes
from ocr_pipeline import Cell, OcrPipeline, PipelineResult
from services import gemini_service

# is file ka folder
BACKEND_DIR = Path(__file__).resolve().parent
# upload hui photos ka temporary folder
UPLOAD_DIR = BACKEND_DIR / "temp_uploads"
# sab se bari photo ka size bytes mein (default 20 MB)
MAX_UPLOAD_BYTES = int(os.getenv("MAX_UPLOAD_MB", "20")) * 1024 * 1024
# kaunsi file extensions jaani pehchani hain
ALLOWED_EXTENSIONS = {".jpg", ".jpeg", ".png", ".bmp", ".tif", ".tiff", ".webp", ".heic", ".heif"}
# Keep uploaded images after processing (useful for collecting test data).
# KEEP_UPLOADS=1 ho to photos kaam ke baad bhi rakhi jati hain
KEEP_UPLOADS = os.getenv("KEEP_UPLOADS", "0") == "1"

# log file ko ek had tak bara hone dena (rotate)
from logging.handlers import RotatingFileHandler

# logging ki setting: level, format aur kahan likhna hai
logging.basicConfig(
    # kitni tafseel se log (default INFO)
    level=os.getenv("LOG_LEVEL", "INFO"),
    # har log line ka format: waqt, level, naam, message
    format="%(asctime)s %(levelname)-7s %(name)s: %(message)s",
    # log do jagah jayega
    handlers=[
        # terminal (console) mein
        logging.StreamHandler(),
        # aur server.log file mein (max 1 MB, ek purani copy)
        RotatingFileHandler(Path(__file__).resolve().parent / "server.log",
                            maxBytes=1_000_000, backupCount=1, encoding="utf-8"),
    ],
)
# server ka logger
logger = logging.getLogger("ocr-api")


class Candidate(BaseModel):
    text: str
    confidence: float = Field(..., description="0-100")


class CellOut(BaseModel):
    bbox: List[int] = Field(..., description="[x1, y1, x2, y2] in uploaded-image pixels")
    column: int = Field(..., description="Table column, 0 = right-most")
    text: str
    language: str = Field(..., description="urdu | arabic | unknown")
    engine: str = Field(..., description="UTRNet | PaddleOCR (empty until read)")
    confidence: float = Field(..., description="0-100, of the accepted engine")
    candidates: Dict[str, Candidate] = Field(
        default_factory=dict, description="Both engines' raw results, keyed by language")


class RowOut(BaseModel):
    bbox: List[int]
    is_bullet: bool
    text: str
    cells: List[CellOut] = Field(..., description="Right-to-left reading order")


class BlockOut(BaseModel):
    id: int
    type: str = Field(..., description="Text | Title | List | Table")
    bbox: List[int]
    columns: int = Field(..., description="Number of table columns (1 for text)")
    language: str = Field(..., description="urdu | arabic | mixed | unknown")
    text: str
    rows: List[RowOut]


class ReadingLine(BaseModel):
    """One printed line, in the reading order of the page."""
    block: int = Field(..., description="Index into blocks")
    type: str = Field(..., description="Type of the block the line belongs to")
    bbox: List[int]
    language: str = Field(..., description="urdu | arabic | mixed | unknown")
    text: str = Field(..., description="Cells right-to-left; TAB between table columns")


class ImageInfo(BaseModel):
    width: int
    height: int


class OcrResponse(BaseModel):
    request_id: str
    image: ImageInfo
    rotation: int = Field(0, description="0/90/180/270: degrees (counter-clockwise) the "
                                          "page was turned to make it upright")
    skew_angle: float = Field(..., description="Degrees the page was rotated to deskew it")
    layout_engine: str
    blocks: List[BlockOut]
    reading_order: List[ReadingLine] = Field(
        default_factory=list,
        description="Every line of the page top-to-bottom (Y), each line's words "
                    "right-to-left (X): the exact reading order of the original layout")
    formatted_text: str = Field(..., description="ROUGH DRAFT of the local OCR (UTRNet / "
                                                 "EasyOCR): blank line between blocks, "
                                                 "TAB between table columns, '• ' bullets")
    markdown: str = Field("", description="FINAL page as Markdown: corrected by the vision "
                                          "model if ai_correction names a model, else the "
                                          "rough draft as Markdown: ## headings, - bullets, one "
                                          "line per printed line (hard breaks), tables")
    processing_ms: int
    ai_correction: str = Field("off", description="Gemini model that corrected the draft, 'off' "
                                                  "(not corrected), or 'failed: <reason>' (rough "
                                                  "draft returned because Gemini was unavailable)")


# 0-1 value ko 0-100 percent mein badalna
def _pct(x: float) -> float:
    # percent 2 decimal tak
    return round(100.0 * x, 2)


# pipeline ke ek Cell ko jawab wale CellOut mein badalna
def cell_out(pre: ip.PreprocessResult, cell: Cell) -> CellOut:
    # CellOut banana
    return CellOut(
        # box ko asal photo ke coordinates mein wapas le jana
        bbox=list(pre.to_original(cell.box)),
        # table column
        column=cell.column,
        # parha hua text
        text=cell.text,
        # zabaan (urdu/arabic)
        language=cell.language,
        # kis engine ne parha
        engine=cell.engine,
        # confidence percent mein
        confidence=_pct(cell.confidence),
        # dono engines ke kache nateeje
        candidates={lang: Candidate(text=c.text, confidence=_pct(c.confidence))
                    for lang, c in cell.candidates.items()},
    )


# pipeline ke poore result ko jawab (OcrResponse) mein badalna
def to_response(request_id: str, result: PipelineResult) -> OcrResponse:
    """Convert pipeline output to the API schema, mapping every box back to
    the coordinate system of the image the client uploaded."""
    # pre-processing ki maloomat (coordinates wapas le jane ke liye)
    pre = result.pre
    # blocks aur reading order ki lists
    blocks_out, reading = [], []
    # result.blocks is already in reading order (ocr_pipeline.sort_reading_order).
    # har block (pehle se reading order mein)
    for idx, block in enumerate(result.blocks):
        # is block ki rows
        rows = []
        # har row (printed line)
        for row in block.rows:
            # row ka text (table ho to columns TAB se)
            text = row.text(table=block.type == "Table", columns=block.columns)
            # row ka box asal photo par
            bbox = list(pre.to_original(row.box))
            # row ko jawab mein jorna
            rows.append(RowOut(bbox=bbox, is_bullet=row.is_bullet, text=text,
                               cells=[cell_out(pre, c) for c in row.cells]))
            # is row mein kaunsi zabaanein hain
            langs = {c.language for c in row.cells if c.text}
            # reading order mein line jorna
            reading.append(ReadingLine(
                block=idx, type=block.type, bbox=bbox,
                # ek zabaan ho to woh, warna mixed/unknown
                language=langs.pop() if len(langs) == 1 else ("mixed" if langs else "unknown"),
                # bullet ho to aage nishaan
                text=f"• {text}" if row.is_bullet and text else text))
        # block ko jawab mein jorna
        blocks_out.append(BlockOut(
            id=idx, type=block.type, bbox=list(pre.to_original(block.box)),
            columns=block.columns, language=block.language, text=block.text(), rows=rows))
    # asal photo ka size
    width, height = pre.original_size
    # poora jawab banana
    return OcrResponse(
        # request ki id
        request_id=request_id,
        # photo ka size
        image=ImageInfo(width=width, height=height),
        # page kitna ghumaya gaya
        rotation=result.rotation,
        # tilt kitna seedha kiya
        skew_angle=pre.skew_angle,
        # layout kis ne banaya
        layout_engine=result.layout_engine,
        # saare blocks
        blocks=blocks_out,
        # lines reading order mein
        reading_order=reading,
        # kacha text
        formatted_text=result.formatted_text(),
        # aakhri page Markdown mein
        markdown=result.markdown(),
        # kitne milliseconds lage
        processing_ms=result.processing_ms,
        ai_correction=result.ai_correction,
    )


# --------------------------------------------------------------------------- #
# App
# --------------------------------------------------------------------------- #
# server start hote waqt ek dafa chalne wala function
@asynccontextmanager
async def lifespan(app: FastAPI):
    """Load all models once at start-up (~40 s; the first run also
    downloads the PaddleOCR and LayoutParser models)."""
    # temp_uploads folder bana dena (agar na ho)
    UPLOAD_DIR.mkdir(parents=True, exist_ok=True)
    # log: models load ho rahe hain
    logger.info("Loading OCR models ...")
    # saare OCR models ek dafa load karke rakh lena (~30-40 s)
    app.state.pipeline = OcrPipeline()  # device from OCR_DEVICE env (default cpu)
    # yahan server chalta rehta hai
    yield
    # server band ho to pipeline band karna
    app.state.pipeline.close()


app = FastAPI(
    title="Bilingual Urdu & Arabic OCR API",
    version="2.0.0",
    description="Digitises photos of historical books with mixed Urdu (Nastaliq) "
                "and Arabic (Naskh) text: automatic text detection, UTRNet / PaddleOCR "
                "confidence-score routing, and page-layout reconstruction.",
    lifespan=lifespan,
)

app.add_middleware(CORSMiddleware, allow_origins=["*"], allow_methods=["*"],
                   allow_headers=["*"])
# API_KEY set ho to /api/... par X-API-Key header zaroori (api_key.py)
app.middleware("http")(api_key.api_key_middleware)


@app.get("/health")
def health(request: Request) -> dict:
    pipeline: Optional[OcrPipeline] = getattr(request.app.state, "pipeline", None)
    if pipeline is None:
        return {"status": "loading"}
    return {
        "status": "ok",
        "models": {
            "urdu": "UTRNet-Large (HRNet-DBiLSTM-CTC)",
            "arabic": pipeline.arabic.name,
            "detection": "PP-OCRv5_mobile_det",
            "layout": pipeline.layout.engine,
        },
    }


# upload hui photo ko check karna, save karna aur decode karna
def _read_upload(file: UploadFile) -> tuple[str, Path, np.ndarray]:
    """Validate the upload, store it in temp_uploads/ and decode it.

    The file name / extension is NOT trusted (phone apps send camera files
    with various or missing extensions); the content itself is decoded and a
    non-image is rejected with 400.
    """
    # is request ki random id
    request_id = uuid.uuid4().hex
    # file ka extension
    ext = Path(file.filename or "").suffix.lower()
    # anjaan extension ho to
    if ext not in ALLOWED_EXTENSIONS:
        # sirf temp file ke naam ke liye .img
        ext = ".img"  # only used for the temp file name
    # photo parhna (hadd se ek byte zyada, taake bari file pakri jaye)
    data = file.file.read(MAX_UPLOAD_BYTES + 1)
    # hadd se bari ho to
    if len(data) > MAX_UPLOAD_BYTES:
        # 413 error: photo bohat bari
        raise HTTPException(413, f"Image larger than {MAX_UPLOAD_BYTES // (1024 * 1024)} MB")
    # khaali file ho to
    if not data:
        # 400 error
        raise HTTPException(400, "Empty file")

    # temp file ka raasta
    temp_path = UPLOAD_DIR / f"{request_id}{ext}"
    # photo disk par likhna
    temp_path.write_bytes(data)
    # photo decode karne ki koshish
    try:
        # bytes se tasveer
        image = ip.decode_image(data)
    # photo nahi khuli to
    except ValueError as exc:
        # file ka naam failed_ se badal dena (baad mein dekhne ke liye)
        temp_path.rename(temp_path.with_name(f"failed_{temp_path.name}"))
        # log mein tafseel likhna
        logger.warning("upload %s (%s, %d bytes, starts %s, ends %s) not decodable: %s",
                       request_id, file.filename, len(data), data[:8].hex(), data[-4:].hex(), exc)
        # 400 error wapas
        raise HTTPException(400, str(exc)) from exc
    # id, file ka raasta aur tasveer wapas
    return request_id, temp_path, image


# language field ki madad wali tehreer (docs ke liye)
LANGUAGE_HELP = ("mixed = UTRNet reads every box, Arabic boxes are re-read by EasyOCR "
                 "(default); urdu = UTRNet only; arabic = EasyOCR only")
AI_HELP = ("true = the original image + rough draft go to Gemini, which returns the "
           "corrected page as Markdown; without Gemini the rough draft is returned "
           "(needs GEMINI_API_KEY)")


# language sahi hai ya nahi check karna
def _check_language(language: str) -> None:
    # agar urdu/arabic/mixed mein se nahi
    if language not in OcrPipeline.LANGUAGES:
        # 422 error
        raise HTTPException(422, f"language must be one of {', '.join(OcrPipeline.LANGUAGES)}")


# kaam ke baad temp photo delete karna
def _cleanup(path: Path) -> None:
    # agar KEEP_UPLOADS band hai
    if not KEEP_UPLOADS:
        # file mita do (na ho to bhi error nahi)
        path.unlink(missing_ok=True)


@app.post("/api/v1/ocr", response_model=OcrResponse)
def ocr(request: Request, file: UploadFile = File(..., description="Whole page photo"),
        language: str = Form("mixed", description=LANGUAGE_HELP),
        ai_correct: bool = Form(True, description=AI_HELP)) -> OcrResponse:
    _check_language(language)
    request_id, temp_path, image = _read_upload(file)
    try:
        result = request.app.state.pipeline.process(image, language, ai_correct)
        response = to_response(request_id, result)
        logger.info("request %s: %d blocks, %d ms", request_id, len(response.blocks),
                    response.processing_ms)
        return response
    except Exception as exc:
        logger.exception("request %s failed", request_id)
        raise HTTPException(500, "OCR processing failed. See server log for details.") from exc
    finally:
        _cleanup(temp_path)


@app.post("/api/v1/log")
def app_log(message: str = Form(..., max_length=4000), where: str = Form("app", max_length=80)):
    """Errors reported by the app (e.g. a failed PDF export) are written to
    server.log, so they can be looked into without the phone."""
    logger.warning("APP ERROR [%s]: %s", where, message)
    return {"ok": True}


class CorrectResponse(BaseModel):
    markdown: str = Field(..., description="The selected part, corrected, as Markdown")
    ai_correction: str = Field(..., description="Gemini model that corrected it")


@app.post("/api/v1/correct", response_model=CorrectResponse)
def correct(request: Request, file: UploadFile = File(..., description="The page photo"),
            rough_text: str = Form(..., description="Rough OCR text of the SELECTED part")
            ) -> CorrectResponse:
    """Corrects a part of a page the user selected in the app: the photo +
    the rough text of the selection go to the vision model, which returns
    only that part, corrected, as Markdown."""
    if not request.app.state.pipeline.page_correction_available:
        raise HTTPException(503, "Correction is not available (only with PAGE_AI_CORRECTION=page "
                                 "and a GEMINI_API_KEY)")
    if not rough_text.strip():
        raise HTTPException(422, "rough_text is empty")
    request_id, temp_path, image = _read_upload(file)
    try:
        md = gemini_service.correct_selected_text(rough_text, image)
        model = gemini_service.last_model()
        logger.info("correct %s: %d chars by %s", request_id, len(md), model)
        return CorrectResponse(markdown=md, ai_correction=model)
    except Exception as exc:
        logger.warning("correct %s failed: %s", request_id, exc)
        raise HTTPException(502, "Correction failed, the rough text is kept") from exc
    finally:
        _cleanup(temp_path)


class SummarizeRequest(BaseModel):
    text: str = Field(..., max_length=200_000, description="Page or book text to summarise")


class SummarizeResponse(BaseModel):
    summary: str = Field(..., description="Khulasa: 3-4 Markdown bullets in Urdu")


@app.post("/api/v1/summarize", response_model=SummarizeResponse)
def summarize(request: Request, body: SummarizeRequest) -> SummarizeResponse:
    """Khulasa: a short Urdu summary of the extracted text, written by the
    vision model (text only, no image)."""
    if not gemini_service.is_available():
        raise HTTPException(503, "Summary is not available (no GEMINI_API_KEY)")
    if not body.text.strip():
        raise HTTPException(422, "text is empty")
    try:
        summary = gemini_service.summarize_text(body.text)
        logger.info("summary: %d chars -> %d chars by %s", len(body.text), len(summary),
                    gemini_service.last_model())
        return SummarizeResponse(summary=summary)
    except Exception as exc:
        logger.warning("summary failed: %s", exc)
        raise HTTPException(502, "The summary could not be written. Please try again.") from exc


class PdfLineIn(BaseModel):
    text: str
    bbox: Optional[List[float]] = Field(
        None, description="[x1, y1, x2, y2] in uploaded-image pixels; null = spread "
                          "the line over the page's text area")


class PdfPageIn(BaseModel):
    rotation: int = Field(0, description="Degrees CCW that make the page upright (OCR result)")
    area: Optional[List[float]] = Field(None, description="Text area [x1, y1, x2, y2] for "
                                                          "lines without a bbox")
    lines: List[PdfLineIn]


@app.post("/api/v1/export-searchable-pdf")
def export_searchable_pdf(
        files: List[UploadFile] = File(..., description="Page photos, in page order"),
        pages: str = Form(..., description="JSON list, one per photo: "
                                           '{"rotation": 0, "lines": [{"text", "bbox"}]}'),
        title: str = Form("HarfScan", max_length=200)) -> Response:
    """Searchable (dual-layer) PDF: every page is the original scan, with the
    extracted text invisibly on top where it is printed, so it can be
    selected and found with Ctrl+F."""
    try:
        specs = [PdfPageIn.model_validate(p) for p in json.loads(pages)]
    except Exception as exc:
        raise HTTPException(422, f"pages is not valid: {exc}") from exc
    if len(specs) != len(files):
        raise HTTPException(422, f"{len(files)} photos but {len(specs)} pages")
    out_pages = []
    for i, (file, spec) in enumerate(zip(files, specs), start=1):
        data = file.file.read(MAX_UPLOAD_BYTES + 1)
        if len(data) > MAX_UPLOAD_BYTES:
            raise HTTPException(413, f"Photo of page {i} is larger than "
                                     f"{MAX_UPLOAD_BYTES // (1024 * 1024)} MB")
        try:
            image = ip.decode_image(data)  # EXIF applied: the boxes' coordinate system
        except ValueError as exc:
            raise HTTPException(400, f"Photo of page {i}: {exc}") from exc
        out_pages.append(book_tools.PdfPage(
            image=image, rotation=spec.rotation, area=spec.area,
            lines=[book_tools.PdfLine(l.text, l.bbox) for l in spec.lines]))
    try:
        pdf = book_tools.searchable_pdf(out_pages, title=title)
    except Exception as exc:
        logger.exception("searchable PDF failed")
        raise HTTPException(500, "The PDF could not be made. See server log for details.") from exc
    logger.info("searchable PDF: %d pages, %d KB", len(out_pages), len(pdf) // 1024)
    return Response(pdf, media_type="application/pdf")


@app.post("/api/v1/ocr/stream")
def ocr_stream(request: Request, file: UploadFile = File(..., description="Whole page photo"),
               language: str = Form("mixed", description=LANGUAGE_HELP),
               ai_correct: bool = Form(True, description=AI_HELP)) -> StreamingResponse:
    _check_language(language)
    request_id, temp_path, image = _read_upload(file)
    pipeline: OcrPipeline = request.app.state.pipeline

    def events() -> Iterator[bytes]:
        """NDJSON: one compact JSON object per line (UTF-8, Urdu kept as-is)."""
        def line(obj: dict) -> bytes:
            return (json.dumps(obj, ensure_ascii=False) + "\n").encode("utf-8")

        try:
            pre = None
            for event, payload in pipeline.process_iter(image, language, ai_correct):
                if event == "layout":
                    pre = payload.pre
                    body = to_response(request_id, payload).model_dump()
                    body["total_cells"] = sum(len(r.cells) for b in payload.blocks for r in b.rows)
                    yield line({"event": "layout", **body})
                elif event == "cell":
                    bi, ri, ci, cell = payload
                    yield line({"event": "cell", "block": bi, "row": ri, "cell": ci,
                                **cell_out(pre, cell).model_dump()})
                elif event == "status":
                    yield line({"event": "status", "stage": payload})
                elif event == "done":
                    body = to_response(request_id, payload).model_dump()
                    logger.info("stream %s: %d blocks, %d ms", request_id,
                                len(body["blocks"]), body["processing_ms"])
                    yield line({"event": "done", **body})
        except Exception:
            logger.exception("stream %s failed", request_id)
            yield line({"event": "error",
                        "detail": "OCR processing failed. See server log for details."})
        finally:
            _cleanup(temp_path)

    return StreamingResponse(events(), media_type="application/x-ndjson",
                             headers={"Cache-Control": "no-cache", "X-Accel-Buffering": "no"})


# agar yeh file seedhi chalayi jaye (python main.py)
if __name__ == "__main__":
    # uvicorn server
    import uvicorn
    # server chalana: host 0.0.0.0 (sab network se) aur port 8000
    uvicorn.run(app, host=os.getenv("HOST", "0.0.0.0"), port=int(os.getenv("PORT", "8000")))
