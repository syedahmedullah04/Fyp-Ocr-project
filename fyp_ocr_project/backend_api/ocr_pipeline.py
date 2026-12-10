# naye type hints purane Python mein bhi chalein
from __future__ import annotations

# logging
import logging
# environment variables (settings)
import os
# regular expressions (text ke patterns)
import re
# sys.path - UTRNet ka folder import ke liye jorna
import sys
# lock - ek waqt mein ek hi thread model chalaye
import threading
# waqt naapne ke liye
import time
# background threads (EasyOCR aur layout saath saath)
from concurrent.futures import ThreadPoolExecutor
# data classes
from dataclasses import dataclass, field
# file paths
from pathlib import Path
# settings ka chhota object (UTRNet ke options)
from types import SimpleNamespace
# type hints
from typing import Dict, Iterator, List, Optional, Sequence, Tuple

# OpenCV
import cv2
# NumPy
import numpy as np

# hamari photo safai wali file
import image_processing as ip
from services.gemini_service import (MATCH_MIN_SIMILARITY, correct_extracted_text, correct_lines,
                                     is_available, last_model, text_similarity)

# is file ka logger
logger = logging.getLogger(__name__)

# --------------------------------------------------------------------------- #
# Paths / configuration (override with environment variables if needed)
# --------------------------------------------------------------------------- #
# backend_api folder
BACKEND_DIR = Path(__file__).resolve().parent
# UTRNet code ka folder (env se badla ja sakta hai)
UTRNET_DIR = Path(os.getenv(
    "UTRNET_DIR", BACKEND_DIR / "UTRNet-High-Resolution-Urdu-Text-Recognition"))
# UTRNet-Large weights ki file
UTRNET_WEIGHTS = Path(os.getenv(
    "UTRNET_WEIGHTS", UTRNET_DIR / "saved_models" / "UTRNet-Large" / "best_norm_ED.pth"))
# UTRNet ke Urdu huroof (glyphs) ki list
UTRNET_GLYPHS = UTRNET_DIR / "UrduGlyphs.txt"

# PaddleOCR detector model ka naam
PADDLE_DET_MODEL = os.getenv("PADDLE_DET_MODEL", "PP-OCRv5_mobile_det")
# LayoutParser model ki config
LAYOUT_MODEL_CONFIG = os.getenv(
    "LAYOUT_MODEL_CONFIG", "lp://PubLayNet/ppyolov2_r50vd_dcn_365e/config")
# layout ke result ka kam se kam score
LAYOUT_SCORE_THRESHOLD = float(os.getenv("LAYOUT_SCORE_THRESHOLD", "0.5"))
# "cpu" (default) or "gpu" (needs CUDA builds of PyTorch and PaddlePaddle).
# cpu ya gpu
OCR_DEVICE = os.getenv("OCR_DEVICE", "cpu").lower()
# PyTorch (UTRNet, EasyOCR) gets all cores; the Paddle detector gets half.
# PyTorch (UTRNet, EasyOCR) ke threads = saare cores
TORCH_THREADS = int(os.getenv("TORCH_THREADS", str(os.cpu_count() or 4)))
# Paddle detector ke threads = aadhe cores
CPU_THREADS = int(os.getenv("OCR_CPU_THREADS", str(max(1, (os.cpu_count() or 4) // 2))))
# UTRNet results below this confidence are treated as non-text (page
# ornaments, stains, torn edges) and dropped from the rough draft.
# UTRNet ka is se kam confidence = text nahi (dhabba, naqsh)
MIN_TEXT_CONFIDENCE = float(os.getenv("MIN_TEXT_CONFIDENCE", "0.5"))
# EasyOCR's scores are on a much lower scale (correct Quran lines scored
# 0.01-0.3), so its noise threshold is separate.
# EasyOCR ka alag noise threshold (us ke score chhote hote hain)
EASYOCR_MIN_CONFIDENCE = float(os.getenv("EASYOCR_MIN_CONFIDENCE", "0.005"))
# Gemini post-correction of the extracted text (the Khulasa summary is not
# affected by this setting):
#   "page" (default, or "1") - the local OCR's rough draft + the photo go to
#                       Gemini, which returns every printed line of the page
#                       (Urdu and Arabic) with its box, the corrected text and
#                       the layout. Local detectors cut or merge curved Quran
#                       lines with heavy harakat; Gemini's line boxes do not.
#                       If Gemini fails, the local boxes + raw text are kept.
#   "lines"           - the boxes and layout come from the local image
#                       processing / detector (PaddleOCR + LayoutParser); the
#                       text UTRNet / EasyOCR read in every box (Urdu and
#                       Arabic) goes to Gemini with the photo and the box, and
#                       comes back corrected for the same box.
#   "off"  (or "0")   - no correction: the raw output of the local models.
_page_ai = os.getenv("PAGE_AI_CORRECTION", "page").strip().lower()
PAGE_AI_CORRECTION = {"1": "page", "0": "off"}.get(_page_ai, _page_ai)
if PAGE_AI_CORRECTION not in ("lines", "page", "off"):
    raise ValueError(f"PAGE_AI_CORRECTION must be lines, page or off, got {PAGE_AI_CORRECTION!r}")

# zabaan ke naam ke constants
LANG_URDU = "urdu"
# Arabic
LANG_ARABIC = "arabic"
# Arabic script ke huroof pehchanne ka pattern
_ARABIC_SCRIPT_RE = re.compile(r"[؀-ۿݐ-ݿﭐ-﷿ﹰ-﻿]")


# --------------------------------------------------------------------------- #
# Data structures
# --------------------------------------------------------------------------- #
# EngineResult: ek engine ne ek box ka kya parha
@dataclass
class EngineResult:
    """Output of one recogniser for one box."""
    # engine ka naam
    engine: str          # "UTRNet" | "EasyOCR"
    # zabaan
    language: str        # LANG_URDU | LANG_ARABIC
    # parha hua text
    text: str
    # confidence 0-1
    confidence: float    # 0.0 - 1.0


# Cell: ek kata hua text box (line, line ka hissa, ya table ka khana)
@dataclass
class Cell:
    """One auto-cropped text box (a line, part of a line, or a table cell)."""
    # box saaf ki hui tasveer par
    box: ip.Box                            # on the pre-processed image
    # table column (0 = sab se daayein)
    column: int = 0                        # table column (0 = right-most)
    # text
    text: str = ""
    # zabaan
    language: str = "unknown"
    # kis engine ka text maana gaya
    engine: str = ""
    # us engine ka confidence
    confidence: float = 0.0                # of the accepted engine, 0-1
    # dono engines ke nateeje
    candidates: Dict[str, EngineResult] = field(default_factory=dict)
    # parhna mukammal hua ya nahi
    done: bool = False


# Row: ek printed line ke cells, daayein se bayein
@dataclass
class Row:
    """Cells that sit on the same printed line, ordered right-to-left."""
    # line ka box
    box: ip.Box
    # line ke cells
    cells: List[Cell] = field(default_factory=list)
    # bullet wali line hai?
    is_bullet: bool = False

    # line ka text banana
    def text(self, table: bool = False, columns: int = 0) -> str:
        # table ho to
        if table:
            # har column ke liye khaali jagah
            slots = [""] * max(columns, 1)
            # har cell
            for c in self.cells:
                # jis mein text ho
                if c.text:
                    # us ke column mein text jorna
                    slots[c.column] = (slots[c.column] + " " + c.text).strip()
            # columns ko TAB se jor kar
            return "\t".join(slots).rstrip("\t")
        # aam line: cells space se jore hue
        return " ".join(c.text for c in self.cells if c.text)


# Block: layout ka hissa - Text, Title, List ya Table
@dataclass
class Block:
    """A layout region: paragraph ("Text"), "Title", "List" or "Table"."""
    # block ka box
    box: ip.Box
    # block ki qisam
    type: str = "Text"
    # block ki lines
    rows: List[Row] = field(default_factory=list)
    # kitne columns (table ke liye)
    columns: int = 1

    @property
    # block ki zabaan
    def language(self) -> str:
        # saare cells ki zabaanein
        langs = {c.language for r in self.rows for c in r.cells if c.text}
        # koi text nahi
        if not langs:
            # unknown
            return "unknown"
        # ek zabaan to woh, warna mixed
        return langs.pop() if len(langs) == 1 else "mixed"

    # block ka poora text (har printed line alag line par)
    def text(self) -> str:
        """One output line per printed line; tables use TAB between columns,
        list items start with '• '."""
        # lines
        out = []
        # har row
        for row in self.rows:
            # row ka text
            t = row.text(table=self.type == "Table", columns=self.columns)
            # khaali na ho to
            if t.strip():
                # bullet ho to aage nishaan
                out.append(f"• {t}" if row.is_bullet else t)
        # lines ko newline se jorna
        return "\n".join(out)


# --------------------------------------------------------------------------- #
# Recogniser 1: UTRNet (Urdu, Nastaliq)
# --------------------------------------------------------------------------- #
# UTRNet se Urdu (Nastaliq) lines parhne wali class
class UTRNetRecognizer:
    """Inference wrapper around the cloned UTRNet repository (only the files
    needed for inference are kept: model.py, utils.py, modules/,
    UrduGlyphs.txt, the weights and the LICENSE).

    Pre-processing follows the upstream repo's ``read.py`` (grayscale, horizontal flip, height 32,
    normalise to [-1, 1]) with one speed change: instead of right-padding
    every image to 400 px, each image is padded only to the next multiple of
    16 (HRNet's down-sampling factor). HRNet cost grows with width, so short
    words / table cells are ~4x faster; accuracy on real book cells was the
    same or better in our tests.
    """

    # engine ka naam
    name = "UTRNet"
    # yeh Urdu ke liye hai
    language = LANG_URDU
    # input ki unchai 32 aur max chaudai 400
    IMG_H, MAX_W = 32, 400

    # model load karna
    def __init__(self, weights: Path = UTRNET_WEIGHTS, device: str = "cpu"):
        # weights ki file na mile to
        if not weights.is_file():
            # saaf error ke saath ruk jana
            raise FileNotFoundError(
                f"UTRNet weights not found at {weights}. Download UTRNet-Large "
                "from the link in the UTRNet README into saved_models/UTRNet-Large/.")

        # The repo uses top-level imports (``from model import Model``,
        # ``from modules... import``), so its folder must be on sys.path.
        # UTRNet ka folder import path mein na ho to
        if str(UTRNET_DIR) not in sys.path:
            # jor dena
            sys.path.insert(0, str(UTRNET_DIR))
        # PyTorch
        import torch
        # UTRNet ka Model class
        from model import Model                       # UTRNet/model.py
        # CTC decoder (index -> harf)
        from utils import CTCLabelConverter           # UTRNet/utils.py

        # torch ko yaad rakhna
        self._torch = torch
        # kitne CPU threads
        torch.set_num_threads(TORCH_THREADS)
        # cpu ya cuda
        self.device = torch.device(device)

        # Urdu huroof ki file kholna
        with open(UTRNET_GLYPHS, encoding="utf-8") as fh:
            # saare huroof ek string mein + space
            glyphs = "".join(line.strip("\n") for line in fh) + " "
        # CTC converter banana
        self.converter = CTCLabelConverter(glyphs)

        # UTRNet ke options (authors wale)
        opt = SimpleNamespace(
            # HRNet + DBiLSTM + CTC
            FeatureExtraction="HRNet", SequenceModeling="DBiLSTM", Prediction="CTC",
            # input size aur max line lambai
            imgH=self.IMG_H, imgW=self.MAX_W, batch_max_length=100, num_fiducial=20,
            # grayscale input, HRNet ke 32 output channels
            input_channel=1, output_channel=32,  # read.py forces 32 for HRNet
            # LSTM size aur classes ki taadaad
            hidden_size=256, num_class=len(self.converter.character),
            # device
            device=self.device, rgb=False,
        )
        # model banana
        self.model = Model(opt).to(self.device)
        # weights load karna (sirf tensors, safe)
        state = torch.load(str(weights), map_location=self.device, weights_only=True)
        # weights model mein daalna
        self.model.load_state_dict(state)
        # inference mode (training band)
        self.model.eval()
        # UTRNet's test-time "temporal dropout" draws from NumPy's global RNG;
        # we seed it per call (under a lock) so results are reproducible.
        # lock: ek waqt mein ek hi call
        self._lock = threading.Lock()
        # log: UTRNet load ho gaya
        logger.info("UTRNet loaded from %s", weights)

    # crop ko UTRNet ke input tensor mein badalna
    def _to_tensor(self, gray: np.ndarray):
        # Pillow
        from PIL import Image
        # torch
        torch = self._torch
        # grayscale image
        img = Image.fromarray(gray).convert("L")
        # ulta (mirror) karna - UTRNet aise hi train hua
        img = img.transpose(Image.Transpose.FLIP_LEFT_RIGHT)          # as in read.py
        # chaudai aur unchai
        w, h = img.size
        # unchai 32 karne par nayi chaudai (16 se 400 ke beech)
        new_w = min(self.MAX_W, max(16, int(np.ceil(self.IMG_H * w / float(h)))))
        # resize
        img = img.resize((new_w, self.IMG_H), Image.Resampling.BICUBIC)
        # 0-1 values ka tensor
        x = torch.from_numpy(np.asarray(img, dtype=np.float32) / 255.0)
        # -1 se 1 tak, aur [1,1,H,W] shakal
        x = x.sub_(0.5).div_(0.5)[None, None]                          # [1,1,H,W]
        # chaudai ko 16 ke agle multiple tak
        padded_w = -(-new_w // 16) * 16
        # agar padding chahiye
        if padded_w != new_w:  # replicate last column, like NormalizePAD
            # aakhri column dohra kar padding
            x = torch.cat([x, x[..., -1:].expand(1, 1, self.IMG_H, padded_w - new_w)], dim=3)
        # device par bhejna
        return x.to(self.device)

    # model ke output ko text aur confidence mein badalna
    def _decode(self, logits) -> Tuple[str, float]:
        # har time step par probabilities
        probs = self._torch.softmax(logits, dim=2)
        # har step ka sab se zyada imkaan wala harf
        max_probs, indices = probs.max(dim=2)
        # huroof, un ki probability, pichla index
        chars, char_probs, prev = [], [], 0
        # har time step
        for p, i in zip(max_probs[0].cpu().numpy(), indices[0].cpu().numpy()):
            # blank (0) aur dohraye hue harf chhod kar (CTC greedy)
            if i != 0 and i != prev:           # standard CTC greedy decoding
                # harf jorna
                chars.append(self.converter.character[i])
                # us ki probability
                char_probs.append(float(p))
            # pichla yaad rakhna
            prev = i
        # text banana
        text = "".join(chars).strip()
        # text aur average confidence
        return text, (float(np.mean(char_probs)) if char_probs and text else 0.0)

    # kai crops ek ek karke parhna
    def recognize_batch(self, images: Sequence[np.ndarray]) -> List[EngineResult]:
        """Recognise grayscale crops (each at its own width)."""
        # Paddle resets PyTorch to 1 thread when it loads / detects; use all.
        # PyTorch ko saare threads
        self._torch.set_num_threads(TORCH_THREADS)
        # nateeje
        results = []
        # har crop
        for gray in images:
            # tensor banana
            x = self._to_tensor(gray)
            # lock aur bina gradient
            with self._lock, self._torch.no_grad():
                # NumPy random ki halat yaad rakhna
                rng_state = np.random.get_state()
                # seed 0: har dafa ek jaisa nateeja
                np.random.seed(0)
                # model chalana
                try:
                    # logits (har step ke scores)
                    logits = self.model(x)
                # har haal mein
                finally:
                    # random ki halat wapas
                    np.random.set_state(rng_state)
            # text aur confidence
            text, conf = self._decode(logits)
            # nateeja list mein
            results.append(EngineResult(self.name, self.language, text, conf))
        # saare nateeje wapas
        return results


# --------------------------------------------------------------------------- #
# Recogniser 2: EasyOCR (Arabic, Naskh)
# --------------------------------------------------------------------------- #
# EasyOCR se Arabic (Naskh) lines parhne wali class
class EasyOcrArabicRecognizer:
    """EasyOCR's Arabic recognition model (github.com/JaidedAI/EasyOCR):
    local and open source. Only the recogniser is used (``detector=False``);
    the boxes come from :class:`TextDetector`."""

    # engine ka naam
    name = "EasyOCR"
    # yeh Arabic ke liye
    language = LANG_ARABIC

    # EasyOCR load karna
    def __init__(self, device: str = "cpu"):
        # easyocr library
        import easyocr
        # Arabic reader, sirf recognition (detector=False)
        self.reader = easyocr.Reader(["ar"], gpu=device != "cpu", detector=False, verbose=False)
        # lock
        self._lock = threading.Lock()
        # log: EasyOCR load ho gaya
        logger.info("EasyOCR Arabic recogniser loaded")

    # kai crops parhna
    def recognize_batch(self, images: Sequence[np.ndarray]) -> List[EngineResult]:
        # torch
        import torch
        # threads wapas poore (Paddle 1 kar deta hai)
        torch.set_num_threads(TORCH_THREADS)   # Paddle resets it to 1
        # nateeje
        results = []
        # har crop
        for gray in images:
            # size
            h, w = gray.shape[:2]
            # ek waqt mein ek
            with self._lock:
                # contrast_ths=0: no second pass with adjusted contrast. EasyOCR
                # repeats every line scored below 0.1, i.e. almost every Arabic
                # line: 30 % slower, same text on the test lines.
                # poore crop ko ek line maan kar parhna
                parts = self.reader.recognize(gray, horizontal_list=[[0, w, 0, h]], free_list=[],
                                              detail=1, paragraph=False, contrast_ths=0.0)
            # saare tukdon ka text jorna
            text = " ".join(str(p[1]).strip() for p in parts if str(p[1]).strip())
            # average confidence
            conf = float(np.mean([p[2] for p in parts])) if parts and text else 0.0
            # nateeja list mein
            results.append(EngineResult(self.name, self.language, text, conf))
        # wapas
        return results


# --------------------------------------------------------------------------- #
# Script routing
# --------------------------------------------------------------------------- #
# sirf Arabic mein aane wale huroof: ك ي ة ى أ إ
_ARABIC_ONLY_RE = re.compile(r"[\u0643\u064A\u0629\u0649\u0623\u0625]")   # ك ي ة ى أ إ
# harakat (zabar, zer, pesh, waghera)
_HARAKAT_RE = re.compile(r"[\u064B-\u0652]")
# Arabic/Urdu huroof
_LETTER_RE = re.compile(r"[\u0621-\u064A\u0671-\u06D3]")


# UTRNet ki parhi line Arabic hai ya Urdu - faisla
def looks_arabic(text: str) -> bool:
    """True if a (UTRNet) reading is Arabic rather than Urdu: Arabic-only
    letters (Urdu writes ک ی ہ instead of ك ي ة), or vocalised text - one
    haraka per 4 letters or more, as in Quran verses."""
    # huroof ginna
    letters = len(_LETTER_RE.findall(text))
    # 3 se kam huroof
    if letters < 3:
        # to Urdu hi maano
        return False
    # sirf-Arabic huroof ginna
    arabic_only = len(_ARABIC_ONLY_RE.findall(text))
    # 8% sirf-Arabic huroof ya har 4 huroof par ek haraka = Arabic
    return arabic_only / letters >= 0.08 or len(_HARAKAT_RE.findall(text)) / letters >= 0.25


# Gemini gives no per-word score; its corrected text is reported with this.
GEMINI_CONFIDENCE = 0.99


def missing_lines(local: "PipelineResult", corrected: List["Block"]) -> List[Cell]:
    """Lines of the local reading that the corrected page left out, as new
    cells in the coordinates of the uploaded photo (the corrected page's).

    A local line counts as left out when no corrected box covers at least
    half of it AND no corrected line reads like it (text_similarity) - so a
    local box that straddles two lines, or sits a little off, is not
    mistaken for a missing line. Only line-like boxes with a few letters are
    considered (no specks, ornaments or page-edge marks)."""
    boxes = [c.box for b in corrected for r in b.rows for c in r.cells]
    texts = [c.text for b in corrected for r in b.rows for c in r.cells]
    out: List[Cell] = []
    for b in local.blocks:
        for r in b.rows:
            for c in r.cells:
                x1, y1, x2, y2 = local.pre.to_original(c.box)
                w, h = x2 - x1, y2 - y1
                if w <= 0 or h <= 0 or w < 2 * h or len(_LETTER_RE.findall(c.text)) < 4:
                    continue
                area = float(w * h)
                cover = sum(max(0, min(x2, g[2]) - max(x1, g[0])) * max(0, min(y2, g[3]) - max(y1, g[1]))
                            for g in boxes) / area
                if cover >= 0.5 or any(text_similarity(c.text, t) >= MATCH_MIN_SIMILARITY for t in texts):
                    continue
                out.append(Cell(box=(x1, y1, x2, y2), column=0, text=c.text, language=c.language,
                                engine=c.engine, confidence=c.confidence,
                                candidates=dict(c.candidates), done=True))
    return out


def blocks_from_gemini(page: dict, width: int, height: int, language: str = "mixed",
                       engine: str = "Gemini") -> List["Block"]:
    """Turns the vision model's JSON page ({"blocks": [{type, rows:
    [{is_bullet, cells: [{column, box_2d, text}]}]}]}) into Block / Row /
    Cell. ``box_2d`` is [ymin, xmin, ymax, xmax] on a 0-1000 scale of the
    photo; boxes are converted to pixels of the photo (``width`` x
    ``height``). The language of each line is "arabic" for Arabic text
    (:func:`looks_arabic`), else "urdu" - unless the user chose one."""
    def to_box(b) -> Optional[ip.Box]:
        try:
            y1, x1, y2, x2 = (min(1000, max(0, int(v))) for v in b[:4])
        except (TypeError, ValueError):
            return None
        x1, x2 = sorted((x1, x2))
        y1, y2 = sorted((y1, y2))
        if x2 <= x1 or y2 <= y1:
            return None
        return (x1 * width // 1000, y1 * height // 1000,
                -(-x2 * width // 1000), -(-y2 * height // 1000))

    blocks: List[Block] = []
    for b in page.get("blocks", []):
        kind = b.get("type") if b.get("type") in ("Title", "Text", "List", "Table") else "Text"
        rows: List[Row] = []
        for r in b.get("rows", []):
            cells = []
            for c in r.get("cells", []):
                text = " ".join(str(c.get("text", "")).split())
                box = to_box(c.get("box_2d"))
                if not text or box is None:
                    continue
                if language in (LANG_URDU, LANG_ARABIC):
                    lang = language
                else:
                    lang = LANG_ARABIC if looks_arabic(text) else LANG_URDU
                result = EngineResult(engine, lang, text, GEMINI_CONFIDENCE)
                cells.append(Cell(box=box, column=int(c.get("column") or 0), text=text,
                                  language=lang, engine=engine, confidence=GEMINI_CONFIDENCE,
                                  candidates={lang: result}, done=True))
            if not cells:
                continue
            if kind == "Table":
                cells.sort(key=lambda c: c.column)
            rows.append(Row(box=ip.union_box([c.box for c in cells]), cells=cells,
                            is_bullet=bool(r.get("is_bullet"))))
        if not rows:
            continue
        block = Block(box=ip.union_box([r.box for r in rows]), type=kind, rows=rows)
        if kind == "Table":
            used = sorted({c.column for r in rows for c in r.cells})
            remap = {old: new for new, old in enumerate(used)}
            for r in rows:
                for c in r.cells:
                    c.column = remap[c.column]
            block.columns = len(used)
        else:
            for r in rows:                      # one cell per line outside tables
                for c in r.cells:
                    c.column = 0
        blocks.append(block)
    return blocks


# --------------------------------------------------------------------------- #
# Auto-crop: text detection
# --------------------------------------------------------------------------- #
# TextDetector: PaddleOCR DB detector se page ki har text line ka box (auto-crop)
class TextDetector:
    """Finds every text line / table cell on the page (PaddleOCR DB detector).

    This is the automatic crop: the user photographs the whole page and each
    returned box is read separately. Settings were tuned on a real book page:
    ``unclip_ratio=1.0`` keeps boxes tight so neighbouring rows with heavy
    harakat do not merge, ``limit_side_len=1280`` gives enough resolution to
    separate table cells.
    """

    # detector load karna
    def __init__(self, model_name: str = PADDLE_DET_MODEL, device: str = "cpu"):
        # Paddle ko model source check se rokna (offline chal sake)
        os.environ.setdefault("PADDLE_PDX_DISABLE_MODEL_SOURCE_CHECK", "True")
        # PaddleOCR ka TextDetection model
        from paddleocr import TextDetection
        # enable_mkldnn=False: Paddle 3.3's oneDNN path fails on this model
        # ("ConvertPirAttribute2RuntimeAttribute not support").
        # detector ki settings: tight boxes (unclip 1.0), 1280 px resolution, thresholds
        self.model = TextDetection(
            model_name=model_name, device=device, cpu_threads=CPU_THREADS,
            enable_mkldnn=False, limit_side_len=1280, limit_type="max",
            thresh=0.3, box_thresh=0.5, unclip_ratio=1.0)
        # ek waqt mein ek call
        self._lock = threading.Lock()
        # log: detector load ho gaya
        logger.info("PaddleOCR text detector loaded: %s", model_name)

    # detector chala kar polygons lena
    def _predict(self, gray: np.ndarray) -> List[np.ndarray]:
        """The detector's polygons (one per text line / cell)."""
        # lock ke andar
        with self._lock:
            # grayscale ko BGR bana kar model chalana
            out = self.model.predict(input=cv2.cvtColor(gray, cv2.COLOR_GRAY2BGR))[0]
        # har polygon ko NumPy array mein
        return [np.asarray(poly, dtype=float) for poly in out["dt_polys"]]

    # class ka function (object ki zaroorat nahi)
    @staticmethod
    # detect hui lines ka darmiyana jhukao (degree) - page ghalat seedha hua to pata chale
    def line_tilt(polys: Sequence[np.ndarray]) -> Optional[float]:
        """Median tilt of the detected text lines in degrees (+ = the line
        rises to the right), from the long polygons only; None if there are
        too few. The detector follows the printed lines, so this shows when
        the page was straightened by a wrong angle."""
        # har line ka angle
        angles = []
        # har polygon
        for p in polys:
            # sirf chaar kone wale
            if len(p) != 4:
                # baaki chhodo
                continue
            # x coordinates
            xs = p[:, 0]
            # chaudai
            width = xs.max() - xs.min()
            # unchai
            height = p[:, 1].max() - p[:, 1].min()
            # sirf lambi leti lines (300 px se lambi, unchai se 4 guna)
            if width < 300 or width < 4 * height:
                # chhodo
                continue
            # kone bayein se daayein
            order = np.argsort(xs)
            # bayein do kono ka beech aur daayein do ka beech
            left, right = p[order[:2]].mean(axis=0), p[order[2:]].mean(axis=0)
            # un ke beech ka angle
            angles.append(np.degrees(np.arctan2(left[1] - right[1], right[0] - left[0])))
        # kam se kam 3 lines hon to median angle
        return float(np.median(angles)) if len(angles) >= 3 else None

    # polygons ko seedhe (axis-aligned) boxes mein badalna
    def _detect_raw(self, gray: np.ndarray,
                    polys: Optional[List[np.ndarray]] = None) -> List[ip.Box]:
        """Axis-aligned boxes of the detector's polygons, clipped to the image."""
        # tasveer ka size
        h, w = gray.shape[:2]
        # boxes
        boxes: List[ip.Box] = []
        # har polygon (pehle se diye hon to wahi)
        for p in self._predict(gray) if polys is None else polys:
            # sab se chhote x,y
            x1, y1 = np.floor(p.min(axis=0)).astype(int)
            # sab se bare x,y
            x2, y2 = np.ceil(p.max(axis=0)).astype(int)
            # tasveer ki hadd ke andar box
            box = (max(0, x1), max(0, y1), min(w, x2), min(h, y2))
            # kam se kam 6x6 px ho
            if box[2] - box[0] >= 6 and box[3] - box[1] >= 6:
                # box rakh lo
                boxes.append(box)
        # saare boxes
        return boxes

    # poora detection: boxes nikaal kar saare rules lagana
    def detect(self, gray: np.ndarray, binary: np.ndarray,
               polys: Optional[List[np.ndarray]] = None) -> List[ip.Box]:
        """``polys``: the detector's output for ``gray`` if already known."""
        # detector ke boxes
        boxes = self._detect_raw(gray, polys)
        # detector ne kuch nahi diya
        if not boxes:
            # to OpenCV fallback se lines dhoondna
            return self._drop_vertical_strips(self._fallback(binary, []))
        # kinare wali patli khari pattiyan hatana
        boxes = self._drop_vertical_strips(boxes)
        # do lines wale box todna, phir ek lafz ke upar/neeche ke tukde jorna
        boxes = self._merge_stacked(self._split_tall(gray, binary, boxes))
        # andar wale boxes ka masla hal karna, phir upar neeche overlap kaatna
        boxes = self._trim_stacked_overlap(self._resolve_containment(boxes))
        # The OpenCV fallback can pick up page borders too: filter again.
        # fallback se chhooti lines jorna aur phir pattiyan hatana
        return self._drop_vertical_strips(self._fallback(binary, boxes))

    # bohat ooncha box (kai lines jur gayin) todna
    def _split_tall(self, gray: np.ndarray, binary: np.ndarray,
                    boxes: List[ip.Box]) -> List[ip.Box]:
        """A box much taller than a typical line holds several merged lines
        (common for a column of short Arabic words with heavy harakat).

        The region is enlarged 2x and detected again: at the larger scale the
        detector separates the lines itself. If that still gives one box,
        the projection-profile line segmenter is used instead.
        """
        # aam line ki unchai
        median_h = float(np.median([b[3] - b[1] for b in boxes]))
        # naye boxes
        result = []
        # har box
        for b in boxes:
            # aam line se 1.8 guna se kam ooncha
            if b[3] - b[1] <= 1.8 * median_h:
                # waisa hi rakh lo
                result.append(b)
                # agla
                continue
            # thoda padding
            pad = int(0.2 * median_h)
            # padding ke saath shuru ka kona
            x0, y0 = max(0, b[0] - pad), max(0, b[1] - pad)
            # box ka hissa kaatna
            region = ip.crop(gray, (x0, y0, b[2] + pad, b[3] + pad))
            # 2 guna bara karna
            big = cv2.resize(region, None, fx=2.0, fy=2.0, interpolation=cv2.INTER_CUBIC)
            # bari tasveer par dobara detect karke boxes asal size mein wapas
            sub = [(x0 + s[0] // 2, y0 + s[1] // 2, x0 + -(-s[2] // 2), y0 + -(-s[3] // 2))
                   for s in self._detect_raw(big)]
            # bohat chhote tukde hatana
            sub = [s for s in sub if s[3] - s[1] >= 0.4 * median_h]
            # 2 ya zyada lines mil gayin
            if len(sub) >= 2:
                # unhein rakh lo
                result.extend(sub)
                # agla
                continue
            # warna projection profile se lines kaatna
            bands = ip.segment_lines(ip.crop(binary, b))
            # 2 ya zyada lines
            if len(bands) >= 2:
                # har line ka box
                result.extend((b[0], b[1] + t, b[2], b[1] + bt) for t, bt in bands)
            # warna
            else:
                # box waisa hi
                result.append(b)
        # naye boxes
        return result

    @staticmethod
    # aisa box jo padosi line ko bhi nigal le, use theek karna
    def _resolve_containment(boxes: List[ip.Box]) -> List[ip.Box]:
        """Fix boxes that swallow a neighbouring line.

        With dense harakat / waqf marks (e.g. Quranic text) the detector may
        return one box covering two lines AND a separate box for one of
        those lines. The big box is then replaced by the part of it that no
        other box covers (the missing line); leftovers shorter than half a
        line are dropped. This removes duplicate lines and recovers lost ones.

        Only inner boxes at least half as wide as the big box, or as tall as
        a line, count as lines. A smaller one is a piece of the big box's own line (e.g. a few words
        with tall harakat found again on their own); it is dropped and the
        big box is kept - cutting the big box around it would lose the line.
        """
        # 2 se kam boxes
        if len(boxes) < 2:
            # kuch nahi karna
            return boxes
        # aam line ki unchai
        median_h = float(np.median([b[3] - b[1] for b in boxes]))

        # kya b box outer ke andar hai (aur outer us se kaafi ooncha)
        def inside(outer: ip.Box, b: ip.Box) -> bool:
            # 80% se zyada overlap
            return (ip.boxes_overlap_ratio(outer, b) > 0.8
                    and (b[3] - b[1]) * (b[2] - b[0]) < (outer[3] - outer[1]) * (outer[2] - outer[0])
                    and outer[3] - outer[1] > 1.3 * (b[3] - b[1]))

        # kya andar wala box asal line hai (sirf lafz ka tukda nahi)
        def is_line_of(outer: ip.Box, b: ip.Box) -> bool:
            # a short last line of a paragraph is still as tall as a line
            # kaafi chaura ya kaafi ooncha = line
            return b[2] - b[0] >= 0.5 * (outer[2] - outer[0]) or b[3] - b[1] >= 0.7 * median_h

        # Big boxes that hold no other full line: their small inner boxes are
        # word pieces of the same line.
        # aise bare boxes jin ke andar koi poori line nahi (andar ke chhote tukde usi line ke hain)
        whole = [o for o in boxes
                 if not any(inside(o, b) and is_line_of(o, b) for b in boxes if b is not o)]
        # result
        result = []
        # har box
        for i, outer in enumerate(boxes):
            # agar yeh kisi rakhe hue bari line ka tukda hai
            if any(o is not outer and inside(o, outer) and not is_line_of(o, outer) for o in whole):
                # chhodo
                continue                                   # word piece of a kept line
            # box ki unchai
            oh = outer[3] - outer[1]
            # is box ke andar ki lines
            inner = [b for j, b in enumerate(boxes) if j != i
                     and inside(outer, b) and is_line_of(outer, b)]
            # andar koi line nahi
            if not inner:
                # box rakh lo
                result.append(outer)
                # agla
                continue
            # vertical spans of `outer` not covered by any inner box
            # box ki har row: kisi andar wali line ne cover ki ya nahi
            covered = np.zeros(oh, dtype=bool)
            # har andar wali line
            for b in inner:
                # us ki rows cover
                covered[max(0, b[1] - outer[1]):max(0, b[3] - outer[1])] = True
            # upar se
            y = 0
            # neeche tak
            while y < oh:
                # cover hai
                if covered[y]:
                    # aage
                    y += 1
                    # agla
                    continue
                # khaali hissa shuru
                start = y
                # jahan tak cover nahi
                while y < oh and not covered[y]:
                    # aage
                    y += 1
                # na cover hua hissa = gum shuda line
                piece = (outer[0], outer[1] + start, outer[2], outer[1] + y)
                # us ka area
                piece_area = float((piece[2] - piece[0]) * (piece[3] - piece[1]))

                # yeh hissa kisi doosre box se kitna dhaka hua hai
                def covered_by(b: ip.Box) -> float:
                    """Share of the piece's OWN area that box b covers."""
                    # overlap chaudai
                    ix = max(0, min(piece[2], b[2]) - max(piece[0], b[0]))
                    # overlap unchai
                    iy = max(0, min(piece[3], b[3]) - max(piece[1], b[1]))
                    # nisbat
                    return ix * iy / piece_area

                # kisi doosre box ne aadha dhaka hai to duplicate
                duplicate = any(covered_by(b) > 0.5 for j, b in enumerate(boxes) if j != i)
                # kaafi ooncha aur duplicate nahi
                if y - start >= 0.5 * median_h and not duplicate:
                    # nayi line rakh lo
                    result.append(piece)
        # kuch badla to
        if len(result) != len(boxes):
            # log mein likhna
            logger.info("containment: %d boxes -> %d", len(boxes), len(result))
        # result
        return result

    @staticmethod
    # lambi patli khari pattiyan (page border, fold) hatana
    def _drop_vertical_strips(boxes: List[ip.Box]) -> List[ip.Box]:
        """Remove tall, narrow boxes: decorative page borders and the book's
        fold, which the detector often reports as text. Urdu/Arabic lines run
        horizontally, so a box much taller than a line yet narrower than one
        line height cannot be text."""
        # aam line ki unchai
        median_h = float(np.median([b[3] - b[1] for b in boxes]))
        # sirf woh boxes rakhna jo patli oonchi patti na hon
        kept = [b for b in boxes
                if not (b[3] - b[1] > 2.5 * median_h and b[2] - b[0] < 0.8 * median_h)
                and not (b[3] - b[1] > 4 * median_h and b[2] - b[0] < 0.2 * (b[3] - b[1]))]
        # kuch hataya to
        if len(kept) < len(boxes):
            # log
            logger.info("dropped %d border/ornament strips", len(boxes) - len(kept))
        # sab hat gaye to asal list hi wapas
        return kept or boxes

    @staticmethod
    # upar neeche ki lines ke boxes overlap karein to beech se kaatna
    def _trim_stacked_overlap(boxes: List[ip.Box]) -> List[ip.Box]:
        """Consecutive full-width lines whose boxes overlap in height (tall
        Nastaliq letters, small photos) are cut at the middle of the overlap,
        so each crop holds one line and not the top of the next one."""
        # 2 se kam boxes
        if len(boxes) < 2:
            # waisa hi
            return boxes
        # aam line ki unchai
        median_h = float(np.median([b[3] - b[1] for b in boxes]))
        # boxes upar se neeche (badalne ke liye list)
        out = [list(b) for b in sorted(boxes, key=lambda b: b[1])]
        # har box a
        for i, a in enumerate(out):
            # us ke neeche wala b
            for b in out[i + 1:]:
                # patla box ki chaudai
                narrower = min(a[2] - a[0], b[2] - b[0])
                # leta overlap
                overlap_x = min(a[2], b[2]) - max(a[0], b[0])
                # khara overlap
                overlap_y = a[3] - b[1]
                # dono poori lines na hon ya overlap na ho
                if narrower < 4 * median_h or overlap_x < 0.6 * narrower or overlap_y <= 0:
                    # chhodo
                    continue
                # ek hi line ke hisse hain
                if b[1] - a[1] < 0.5 * min(a[3] - a[1], b[3] - b[1]):
                    # chhodo
                    continue                       # same line, not the next one
                # overlap ke beech ki row
                cut = (a[3] + b[1]) // 2
                # wahan se kaat dena
                a[3], b[1] = cut, cut
        # bohat patle bache boxes hata kar wapas
        return [tuple(b) for b in out if b[3] - b[1] > 0.3 * median_h]

    @staticmethod
    # ek lafz ke upar (harakat) aur neeche (huroof) ke alag boxes ko jorna
    def _merge_stacked(boxes: List[ip.Box]) -> List[ip.Box]:
        """Re-join a word the detector cut into an upper and a lower part.

        With heavy harakat (fatha, kasra, shadda) on short Arabic words the
        marks above and the letters below can come out as two boxes stacked
        on top of each other. Two boxes are merged when they overlap
        horizontally for most of the narrower one, the vertical gap is small
        and the result is still no taller than a normal line.
        """
        # 2 se kam
        if len(boxes) < 2:
            # waisa hi
            return boxes
        # aam line unchai
        median_h = float(np.median([b[3] - b[1] for b in boxes]))
        # loop chalane ke liye
        merged = True
        # list ki copy
        boxes = list(boxes)
        # jab tak kuch jurta rahe
        while merged:
            # is chakkar mein abhi kuch nahi jura
            merged = False
            # har box i
            for i in range(len(boxes)):
                # har agla box j
                for j in range(i + 1, len(boxes)):
                    # dono boxes
                    a, b = boxes[i], boxes[j]
                    # leta overlap
                    overlap_x = min(a[2], b[2]) - max(a[0], b[0])
                    # patle ki chaudai
                    narrower = min(a[2] - a[0], b[2] - b[0])
                    # khara faasla
                    gap_y = max(a[1], b[1]) - min(a[3], b[3])      # < 0 if overlapping
                    # dono ko gherne wala box
                    union = ip.union_box([a, b])
                    # Two full-width lines (tall Nastaliq lines overlap in
                    # height) are never merged - only pieces of a word.
                    # dono poori lines hain to nahi jorna
                    both_lines = narrower > 4 * median_h
                    # kaafi overlap, chhota faasla, aur jor kar bhi aam line jitna
                    if overlap_x > 0.6 * narrower and gap_y < 0.3 * median_h and \
                            union[3] - union[1] <= 1.6 * median_h and not both_lines:
                        # jor diya
                        boxes[i] = union
                        # doosra hata diya
                        del boxes[j]
                        # kuch jura
                        merged = True
                        # dobara shuru
                        break
                # kuch jura to
                if merged:
                    # bahar wale loop se bhi niklo
                    break
        # boxes
        return boxes

    @staticmethod
    # detector se chhooti line ko OpenCV se dhoondna (safety net)
    def _fallback(binary: np.ndarray, boxes: List[ip.Box]) -> List[ip.Box]:
        """Safety net: a word or line the detector missed is found with
        OpenCV on the ink not covered by any box.

        On real photos the uncovered ink is mostly NOT text (page borders,
        the other page, the table cloth, stains), so a candidate is only
        accepted when it looks like one printed line: 0.5-1.6 line heights
        tall, at most 8 line heights wide, and centred inside the area where
        the detector found text. With no detected boxes at all (e.g. a very
        faint scan) every paragraph line is accepted."""
        # black/white tasveer ki copy
        uncovered = binary.copy()
        # har detect hua box
        for b in boxes:
            # us ko safaid kar do (sirf bachi ink rahe)
            uncovered[b[1]:b[3], b[0]:b[2]] = 255
        # aam line ki unchai
        median_h = float(np.median([b[3] - b[1] for b in boxes])) if boxes else 0.0
        # jahan text mila us ka poora area
        area = ip.union_box(boxes) if boxes else None
        # nayi lines
        extra = []
        # bachi ink ke paragraphs
        for para in ip.detect_paragraphs(uncovered):
            # paragraph ka hissa
            para_bin = ip.crop(uncovered, para)
            # paragraph ki har line
            for top, bottom in ip.segment_lines(para_bin) or [(0, para[3] - para[1])]:
                # line ki ink ka box
                ink = ip.ink_bounds(para_bin[top:bottom])
                # koi ink nahi
                if ink is None:
                    # chhodo
                    continue
                # line ka box poore page par
                box = (para[0] + ink[0], para[1] + top + ink[1], para[0] + ink[2], para[1] + top + ink[3])
                # koi box tha hi nahi
                if area is None:
                    # to har line le lo
                    extra.append(box)
                    # agla
                    continue
                # unchai, chaudai
                bh, bw = box[3] - box[1], box[2] - box[0]
                # beech ka nuqta
                cx, cy = (box[0] + box[2]) / 2, (box[1] + box[3]) / 2
                # line jaisa size hai?
                line_like = 0.5 * median_h <= bh <= 1.6 * median_h and 0.5 * median_h <= bw <= 8 * median_h
                # text wale area ke andar hai?
                inside = area[0] < cx < area[2] and area[1] < cy < area[3]
                # dono theek
                if line_like and inside:
                    # rakh lo
                    extra.append(box)
        # kuch mila to
        if extra:
            # log
            logger.info("detector fallback added %d boxes", len(extra))
        # purane + naye boxes
        return boxes + extra


# --------------------------------------------------------------------------- #
# LayoutParser (block-type hints)
# --------------------------------------------------------------------------- #
# LayoutAnalyzer: LayoutParser se Title/List ke hints
class LayoutAnalyzer:
    """LayoutParser PaddleDetection PubLayNet model.

    Used for block *types* (Title / List) when it recognises a region. The
    model was trained on English research papers and usually finds nothing on
    Urdu/Arabic book pages, so the page structure itself comes from
    :func:`build_layout`; the pipeline never depends on this model alone.
    """

    # model ke label numbers ke naam
    LABEL_MAP = {0: "Text", 1: "Title", 2: "List", 3: "Table", 4: "Figure"}

    # LayoutParser load karne ki koshish
    def __init__(self):
        # abhi model nahi
        self.model = None
        # engine ka naam (na mile to unavailable)
        self.engine = "unavailable"
        # load karne ki koshish
        try:
            # model load
            self.model = self._load_layoutparser()
            # engine ka naam
            self.engine = "layoutparser-paddledetection"
            # log: load ho gaya
            logger.info("LayoutParser model loaded: %s", LAYOUT_MODEL_CONFIG)
        # na mile (internet / package) to bhi pipeline chalti rahe
        except Exception:  # network error, missing package ...
            # log mein error
            logger.exception("LayoutParser unavailable - continuing without block-type hints")
        # lock
        self._lock = threading.Lock()

    # class ka function
    @staticmethod
    # LayoutParser model banana
    def _load_layoutparser():
        # layoutparser library
        import layoutparser as lp
        # Paddle inference
        import paddle.inference as paddle_infer

        # Paddle 3.x par crash na ho is liye apna version (oneDNN band)
        class _CpuSafePaddleLayoutModel(lp.PaddleDetectionLayoutModel):
            """LayoutParser 0.3.4 targets Paddle 2.x. On Paddle 3.x the default
            oneDNN fusion passes crash this model ("OneDnnContext does not
            have the input Filter"), so the predictor is rebuilt with oneDNN
            disabled. Everything else mirrors the original implementation."""

            # predictor banana
            def load_predictor(self, model_dir, device=None, enable_mkldnn=False,
                               thread_num=10):
                # model files ki config
                cfg = paddle_infer.Config(os.path.join(model_dir, "inference.pdmodel"),
                                          os.path.join(model_dir, "inference.pdiparams"))
                # GPU band
                cfg.disable_gpu()
                # CPU threads
                cfg.set_cpu_math_library_num_threads(thread_num)
                # oneDNN band (crash ki wajah)
                cfg.disable_onednn()
                # fazool log band
                cfg.disable_glog_info()
                # memory bachat
                cfg.enable_memory_optim()
                # feed/fetch ops band
                cfg.switch_use_feed_fetch_ops(False)
                # predictor wapas
                return paddle_infer.create_predictor(cfg)

        # model banana: config, labels, cpu, threshold aur threads
        return _CpuSafePaddleLayoutModel(
            config_path=LAYOUT_MODEL_CONFIG,
            label_map=LayoutAnalyzer.LABEL_MAP,
            device="cpu",
            extra_config={"threshold": LAYOUT_SCORE_THRESHOLD, "thread_num": CPU_THREADS},
        )

    # photo par Title/List/Text/Table hisse dhoondna
    def detect(self, color_bgr: np.ndarray) -> List[Tuple[ip.Box, str]]:
        """Return (box, type) for Title / List / Text / Table regions."""
        # model nahi hai
        if self.model is None:
            # khaali list
            return []
        # model RGB maangta hai
        rgb = cv2.cvtColor(color_bgr, cv2.COLOR_BGR2RGB)  # model expects RGB
        # ek waqt mein ek
        with self._lock:
            # layout detect
            layout = self.model.detect(rgb)
        # hisse
        regions = []
        # har hissa
        for tb in layout:
            # tasveer (Figure) nahi chahiye
            if tb.type == "Figure":
                # chhodo
                continue
            # box ke kinare
            x1, y1, x2, y2 = (int(round(v)) for v in tb.coordinates)
            # box aur us ki qisam
            regions.append(((x1, y1, x2, y2), tb.type))
        # wapas
        return regions


# --------------------------------------------------------------------------- #
# Page structure: boxes -> rows -> blocks (paragraph / list / table / title)
# --------------------------------------------------------------------------- #
# boxes ko printed lines (rows) mein jorna, daayein se bayein
def _group_rows(boxes: List[ip.Box], line_h: float) -> List[Row]:
    """Chain boxes into printed lines, right-to-left.

    Each box is linked to its nearest neighbour on the LEFT whose vertical
    centre is within half a line height. Because the comparison is always
    local (neighbour to neighbour), a line that slowly drifts up or down
    across a curved book page still stays one row, while a global "same y"
    test would split it or merge it with the next row.
    """
    # boxes ki taadaad
    n = len(boxes)
    # har box ka khara center
    cy = [(b[1] + b[3]) / 2 for b in boxes]
    # table ke chaure faasle bhi jur sakein
    max_gap = 8 * line_h                   # wide table gaps are still joined

    # Candidate links right -> left, best (smallest cost) first.
    # jorne ke umeedwar (cost, i, j)
    links = []
    # har box a
    for i, a in enumerate(boxes):
        # har box b
        for j, b in enumerate(boxes):
            # apne aap se nahi
            if i == j:
                # chhodo
                continue
            # b, a ke bayein kitna door hai
            gap = a[0] - b[2]                        # b lies to the left of a
            # leta overlap
            overlap_x = min(a[2], b[2]) - max(a[0], b[0])
            # b bayein mein qareeb hai aur zyada overlap nahi
            if -0.3 * line_h <= gap <= max_gap and overlap_x < 0.5 * min(a[2] - a[0], b[2] - b[0]):
                # khara farq
                dy = abs(cy[i] - cy[j])
                # 0.62: tolerates page curl, yet stays below half the usual
                # line pitch (~1.3 line heights) so rows are not crossed.
                # khara farq 0.62 line se kam (mud'te page par bhi)
                if dy < 0.62 * line_h:
                    # cost: faasla + 4 guna khara farq
                    links.append((max(gap, 0) + 4 * dy, i, j))
    # sasta link pehle
    links.sort()

    # har box ka bayein aur daayein wala saathi
    left_of, right_of = [None] * n, [None] * n
    # har link sasta pehle
    for _, i, j in links:
        # dono abhi aazad hon
        if left_of[i] is None and right_of[j] is None:
            # jor do
            left_of[i], right_of[j] = j, i

    # rows
    rows: List[Row] = []
    # har box
    for start in range(n):
        # agar is ke daayein koi hai
        if right_of[start] is not None:
            # to yeh line ka shuru nahi
            continue                                 # not the right-most box
        # line ka shuru (sab se daayein)
        cells, k = [], start
        # bayein chalte jao
        while k is not None:
            # cell jorna
            cells.append(Cell(box=boxes[k]))
            # agla bayein wala
            k = left_of[k]
        # row banana
        rows.append(Row(box=ip.union_box([c.box for c in cells]), cells=cells))
    # Order rows by the vertical centre of their right-most cell (start of line).
    # rows upar se neeche
    rows.sort(key=lambda r: (r.cells[0].box[1] + r.cells[0].box[3]) / 2)
    # wapas
    return rows


# kya row mein do cells ke beech table column jitna faasla hai
def _has_column_gap(row: Row, line_h: float) -> bool:
    """True if two neighbouring cells are separated by a table-column gap
    (wider than a line height), not just a word space."""
    # faasla ek line se zyada = column
    return any(a.box[0] - b.box[2] > 1.0 * line_h for a, b in zip(row.cells, row.cells[1:]))


# table ke cells ko columns mein baantna (daayein kinare se)
def _assign_columns(block: Block, line_h: float) -> None:
    """Cluster cells into table columns by their RIGHT edge (Urdu/Arabic
    text is right-aligned), 0 = right-most column."""
    # saare cells
    cells = [c for r in block.rows for c in r.cells]
    # daayein kinare bare se chhote
    edges = sorted((c.box[2] for c in cells), reverse=True)
    # pehla column
    columns: List[List[float]] = [[edges[0]]]
    # har agla kinara
    for x in edges[1:]:
        # pichle se kaafi door
        if columns[-1][-1] - x > 1.0 * line_h:
            # naya column
            columns.append([x])
        # warna
        else:
            # usi column mein
            columns[-1].append(x)
    # har column ka darmiyana kinara
    anchors = [float(np.median(col)) for col in columns]
    # har cell
    for c in cells:
        # sab se qareeb column
        c.column = int(np.argmin([abs(c.box[2] - a) for a in anchors]))
    # columns ki taadaad
    block.columns = len(anchors)


# table ki rows ko column ba column dobara banana (sequence alignment)
def _align_table_rows(block: Block, line_h: float) -> None:
    """Rebuild a table's rows column by column with sequence alignment.

    Within one column the cells are simply ordered top to bottom. Each next
    column (right to left) is aligned to the rows built so far with dynamic
    programming (like Needleman-Wunsch): matching two cells costs their
    vertical distance, skipping one costs a fixed gap penalty. The reference
    height of a row is its most recently added cell, so a row that drifts
    down a curved page is followed step by step, and order is never swapped.
    Requires cell.column to be set (see _assign_columns).
    """
    # cell ka khara center
    def cy(c: Cell) -> float:
        return (c.box[1] + c.box[3]) / 2

    # har column ke cells upar se neeche
    columns = [sorted((c for r in block.rows for c in r.cells if c.column == k), key=cy)
               for k in range(block.columns)]
    # banti hui rows
    rows: List[List[Cell]] = []
    # gap penalty aur max farq
    GAP, MAX_DY = 0.6, 0.9 * line_h      # a match (< 0.9) always beats two gaps (1.2)
    # har column
    for col in columns:
        # khaali column
        if not col:
            # chhodo
            continue
        # pehla column
        if not rows:
            # har cell ek row
            rows = [[c] for c in col]
            # agla
            continue
        # har row ka aakhri center (reference)
        ref = [cy(r[-1]) for r in rows]
        # rows aur cells ki taadaad
        m, n = len(ref), len(col)
        # cost table
        cost = np.full((m + 1, n + 1), np.inf)
        # kaunsa qadam liya (match, skip, nayi row)
        move = np.zeros((m + 1, n + 1), dtype=np.int8)   # 1 match, 2 skip row, 3 new row
        # pehli row: sirf naye cells
        cost[0, :] = np.arange(n + 1) * GAP
        # pehla column: sirf rows chhorna
        cost[:, 0] = np.arange(m + 1) * GAP
        # shuru ke qadam
        move[1:, 0], move[0, 1:] = 2, 3
        # har row
        for i in range(1, m + 1):
            # har cell
            for j in range(1, n + 1):
                # khara farq
                dy = abs(ref[i - 1] - cy(col[j - 1]))
                # do options: row chhorna ya nayi row
                options = [(cost[i - 1, j] + GAP, 2), (cost[i, j - 1] + GAP, 3)]
                # farq kam ho to
                if dy < MAX_DY:
                    # match ka option
                    options.append((cost[i - 1, j - 1] + dy / line_h, 1))
                # sab se sasta
                cost[i, j], move[i, j] = min(options)
        # nayi rows
        merged: List[List[Cell]] = []
        # aakhir se
        i, j = m, n
        # peeche chalna (backtrack)
        while i > 0 or j > 0:
            # qadam
            step = move[i, j]
            # match
            if step == 1:
                # row mein cell jorna
                merged.append(rows[i - 1] + [col[j - 1]])
                # dono peeche
                i, j = i - 1, j - 1
            # row chhori
            elif step == 2:
                # row waisi
                merged.append(rows[i - 1])
                # row peeche
                i -= 1
            # nayi row
            else:
                # akela cell
                merged.append([col[j - 1]])
                # cell peeche
                j -= 1
        # ulti tarteeb seedhi
        rows = merged[::-1]

    # rows ko Row objects mein
    block.rows = [Row(box=ip.union_box([c.box for c in cells]), cells=cells) for cells in rows]
    # block ka box
    block.box = ip.union_box([r.box for r in block.rows])


# sirf photo wale page ka text rakhna (saath wala page / kinare hatana)
def select_main_page(boxes: List[ip.Box], rules: List[int],
                     image_size: Tuple[int, int]) -> List[ip.Box]:
    """Keep only text that belongs to the photographed page.

    * Boxes touching the image edge are cut off by the camera frame (the
      facing page, the table cloth) and cannot be read completely: dropped -
      except a full-width line of the text column at the top / bottom edge.
    * If a long vertical printed line (page frame / the book's fold) separates
      the main text from a small amount of text beyond it, that text is the
      facing page: dropped. A rule is only used this way when the text beyond
      it is less than a quarter of all text, so a two-column page (whose
      columns are also separated by a rule) is never cut in half.
    """
    # photo ka size
    w, h = image_size
    # kinare se 3 px
    edge = 3
    # jo boxes photo ke kinare ko nahi chhoote
    inner = [b for b in boxes if b[0] > edge and b[1] > edge and b[2] < w - edge and b[3] < h - edge]
    # koi nahi
    if not inner:
        # sab waise hi
        return boxes
    # A full-width line of the page's text column that touches the top or
    # bottom edge is kept: the camera frame cut off the page border above or
    # below it (or a bit of margin), not the facing page.
    # text column ke bayein/daayein kinare
    text_x1, text_x2 = min(b[0] for b in inner), max(b[2] for b in inner)
    # andar wale boxes + upar/neeche kinare wali poori chaudi lines
    kept = [b for b in boxes if b in inner or (
        b[0] > edge and b[2] < w - edge and b[2] - b[0] >= 0.6 * (text_x2 - text_x1)
        and b[0] >= text_x1 - 0.05 * w and b[2] <= text_x2 + 0.05 * w)]
    # har box ka area
    area = np.array([(b[2] - b[0]) * (b[3] - b[1]) for b in kept], dtype=np.float64)
    # har box ka beech x
    cx = np.array([(b[0] + b[2]) / 2 for b in kept])
    # x ki tarteeb
    order = np.argsort(cx)
    # area ke hisaab se darmiyana x (page ka beech)
    centre = cx[order][np.searchsorted(np.cumsum(area[order]), area.sum() / 2)]  # area-weighted median
    # kul area
    total = area.sum()
    # beech se daayein wali khari lakeerein
    right = [r for r in rules if r > centre]
    # bayein wali
    left = [r for r in rules if r < centre]
    # rakhne ka nishaan
    keep = np.ones(len(kept), dtype=bool)
    # Only boxes lying ENTIRELY beyond a rule are dropped: a side header that
    # straddles the page frame still belongs to the page.
    # box ka bayan kinara
    bx1 = np.array([b[0] for b in kept], dtype=np.float64)
    # daayan kinara
    bx2 = np.array([b[2] for b in kept], dtype=np.float64)
    # lakeer se daayein thoda sa text = saath wala page
    if right and area[bx1 > min(right)].sum() < 0.25 * total:
        # hata do
        keep &= ~(bx1 > min(right))
    # bayein bhi yahi
    if left and area[bx2 < max(left)].sum() < 0.25 * total:
        # hata do
        keep &= ~(bx2 < max(left))

    # Text margins: the main page's lines end on common right / left margins
    # (Urdu/Arabic is justified). A box that STARTS beyond the right margin
    # or ENDS before the left margin is the facing page - this also works
    # when a curled page hides the frame line.
    # area ke hisaab se percentile
    def weighted_percentile(values: np.ndarray, q: float) -> float:
        # tarteeb
        idx = np.argsort(values)
        # jama area
        cum = np.cumsum(area[idx]) / total
        # q wali value
        return float(values[idx][min(len(idx) - 1, np.searchsorted(cum, q))])

    # aam line unchai
    median_h = float(np.median([b[3] - b[1] for b in kept]))
    # bayein kinare
    x1 = np.array([b[0] for b in kept], dtype=np.float64)
    # daayein kinare
    x2 = np.array([b[2] for b in kept], dtype=np.float64)
    # daayan margin
    right_margin = weighted_percentile(x2, 0.9) + 0.3 * median_h
    # bayan margin
    left_margin = weighted_percentile(x1, 0.1) - 0.3 * median_h
    # chaudai
    width = np.maximum(x2 - x1, 1.0)
    # more than half of the box lies outside the margin
    # aadha box daayein margin se bahar
    beyond_right = np.clip(x2 - np.maximum(x1, right_margin), 0, None) / width > 0.5
    # aadha box bayein margin se pehle
    before_left = np.clip(np.minimum(x2, left_margin) - x1, 0, None) / width > 0.5
    # thoda sa ho to
    if area[beyond_right].sum() < 0.25 * total:
        # hata do
        keep &= ~beyond_right
    # thoda sa ho to
    if area[before_left].sum() < 0.25 * total:
        # hata do
        keep &= ~before_left
    # kitne hataye
    dropped = len(boxes) - int(keep.sum())
    # kuch hataye to
    if dropped:
        # log
        logger.info("main page: dropped %d boxes outside the page / at the photo edge", dropped)
    # rakhe hue boxes
    return [b for b, k in zip(kept, keep) if k]


# sab kuch page ki parhne wali tarteeb mein lagana
def sort_reading_order(blocks: List[Block]) -> List[Block]:
    """Put everything in the reading order of the printed page.

    * inside a row: cells right-to-left (descending X), as Urdu/Arabic are read
    * inside a block: rows top-to-bottom by their vertical centre (median of
      the cells' centres, robust to one tall box with harakat)
    * blocks: top-to-bottom by their first row
    """
    # row ka khara center (median)
    def row_y(row: Row) -> float:
        return float(np.median([(c.box[1] + c.box[3]) / 2 for c in row.cells])) if row.cells else row.box[1]

    # har block
    for block in blocks:
        # har row
        for row in block.rows:
            # cells daayein se bayein
            row.cells.sort(key=lambda c: c.box[2], reverse=True)
        # rows upar se neeche
        block.rows.sort(key=row_y)
    # blocks upar se neeche
    blocks.sort(key=lambda b: row_y(b.rows[0]) if b.rows else b.box[1])
    # wapas
    return blocks


# boxes se page ka dhaancha banana: rows, blocks, table, title
def build_layout(boxes: List[ip.Box], separators: Sequence[int] = ()) -> List[Block]:
    """Re-create the page structure from the auto-cropped boxes.

    * rows   : boxes on the same line, ordered right-to-left
    * blocks : consecutive rows closer than ~0.8 line heights (a larger gap
               starts a new paragraph / title / table)
    * types  : "Table" when most rows have column gaps, "Title" for a lone
               centred or large line (LayoutParser hints: apply_layout_hints)
    """
    # koi box nahi
    if not boxes:
        # khaali
        return []
    # Typical line height = median box height (robust to a few merged boxes).
    # aam line ki unchai
    line_h = float(np.median([b[3] - b[1] for b in boxes]))
    # boxes ko rows mein jorna
    rows = _group_rows(boxes, line_h)

    # saare text ka area
    page = ip.union_box(boxes)
    # page ka beech aur chaudai
    page_cx, page_w = (page[0] + page[2]) / 2, page[2] - page[0]

    # kya row heading hai (akela chhota beech wala box)
    def is_heading(row: Row) -> bool:
        """A single short box centred on the page (e.g. a chapter heading)."""
        # row ka box
        b = row.box
        # ek cell, aadhe page se chhota, aur beech mein
        return len(row.cells) == 1 and (b[2] - b[0]) < 0.5 * page_w and \
            abs((b[0] + b[2]) / 2 - page_cx) < 0.1 * page_w

    # Consecutive rows closer than ~0.8 line heights form one block; a
    # centred heading never merges with the block around it.
    # blocks
    blocks: List[Block] = []
    # har row
    for row in rows:
        # pehle se block hai
        if blocks:
            # pichla block
            prev = blocks[-1]
            # pichli row se khara faasla
            gap = row.box[1] - prev.rows[-1].box[3]
            # leta overlap
            h_overlap = min(prev.box[2], row.box[2]) - max(prev.box[0], row.box[0])
            # heading aur aam row ek block mein nahi
            separate = is_heading(row) != is_heading(prev.rows[-1])
            # A printed horizontal rule between the two rows ends the block.
            # pichli row ka center
            prev_cy = (prev.rows[-1].box[1] + prev.rows[-1].box[3]) / 2
            # is row ka center
            row_cy = (row.box[1] + row.box[3]) / 2
            # dono ke beech printed lakeer hai?
            ruled = any(prev_cy < y < row_cy for y in separators)
            # qareeb, overlap, aur alag karne ki wajah nahi
            if gap < 0.8 * line_h and h_overlap > 0 and not separate and not ruled:
                # isi block mein
                prev.rows.append(row)
                # block ka box bara
                prev.box = ip.union_box([prev.box, row.box])
                # agli row
                continue
        # naya block
        blocks.append(Block(box=row.box, rows=[row]))

    # har block ki qisam tay karna
    for i, block in enumerate(blocks):
        # kitni rows mein column faasle
        gapped = sum(_has_column_gap(r, line_h) for r in block.rows)
        # aadhi se zyada = table
        if len(block.rows) >= 2 and gapped >= 0.5 * len(block.rows):
            # Table
            block.type = "Table"
            # columns tay karna
            _assign_columns(block, line_h)
            # rows dobara banana
            _align_table_rows(block, line_h)
        # akeli row, aur heading ya pehli bari line
        elif len(block.rows) == 1 and len(blocks) > 1 and (
                is_heading(block.rows[0]) or
                (i == 0 and block.box[3] - block.box[1] > 1.2 * line_h)):
            # Title
            block.type = "Title"                   # centred or large lone line
    # parhne ki tarteeb mein wapas
    return sort_reading_order(blocks)


# LayoutParser ke Title/List hints aam paragraphs par lagana
def apply_layout_hints(blocks: List[Block], hints: List[Tuple[ip.Box, str]]) -> None:
    """Use LayoutParser's Title / List labels for plain paragraphs it covers."""
    # har block
    for block in blocks:
        # sirf aam Text
        if block.type == "Text":
            # har hint
            for hbox, htype in hints:
                # Title/List aur 60% overlap
                if htype in ("Title", "List") and ip.boxes_overlap_ratio(block.box, hbox) > 0.6:
                    # qisam badal do
                    block.type = htype


# --------------------------------------------------------------------------- #
# Bullet / list-item detection
# --------------------------------------------------------------------------- #
# Numbered markers at the start (logical order) of a line: "1.", "۱۔", "(٣)", "a)".
# line ke shuru mein number wala nishaan: 1. ۱۔ (٣) a)
_NUMBERED_RE = re.compile(r"^\s*[\(\[]?([0-9۰-۹٠-٩]{1,3}|[a-zA-Z])[\)\]\.\-۔:،]\s*")
# Symbols an OCR engine may emit for a printed bullet dot (UTRNet has no "•"
# in its alphabet and typically reads a bullet as a quote mark or a full stop).
# bullet ke liye OCR jo nishaan de sakta hai
_BULLET_CHARS = "•●▪◦○■□*-–—·٭‘’'\"`´“”.۔،,۰٠°"


# line ki tasveer mein bullet (chhota bhara gol/chokor) hai ya nahi
def detect_bullet_glyph(line_binary: np.ndarray) -> bool:
    """Geometric bullet check on a binarised line (text = 0).

    In RTL text the bullet is the right-most glyph. It is treated as a bullet
    when it is a small, solid, roughly square blob, vertically centred in the
    line and separated from the text by a clear gap. Nuqta dots are excluded
    because they sit close to their letter.
    """
    # ink
    ink = (line_binary == 0).astype(np.uint8)
    # components
    n, _, stats, _ = cv2.connectedComponentsWithStats(ink, connectivity=8)
    # bullet + text ke liye kam se kam 2
    if n < 3:  # need a bullet + at least one text component
        # nahi
        return False
    # background ke ilawa
    comps = stats[1:]
    # line ka upar
    line_top = comps[:, cv2.CC_STAT_TOP].min()
    # line ka neeche
    line_bottom = (comps[:, cv2.CC_STAT_TOP] + comps[:, cv2.CC_STAT_HEIGHT]).max()
    # line ki unchai
    line_h = max(1, line_bottom - line_top)

    # sab se daayein wala component (RTL mein bullet yahin)
    right = comps[np.argmax(comps[:, cv2.CC_STAT_LEFT] + comps[:, cv2.CC_STAT_WIDTH])]
    # us ka box aur area
    bx, by, bw, bh, area = (int(v) for v in right[:5])
    # chhota aur lagbhag chokor na ho
    if not (bw <= 0.45 * line_h and bh <= 0.45 * line_h and 0.5 <= bw / max(bh, 1) <= 2.0):
        # bullet nahi
        return False
    # bhara hua na ho
    if area / float(bw * bh) < 0.6:          # must be solid
        # bullet nahi
        return False
    # line mein khari jagah
    centre = (by + bh / 2.0 - line_top) / line_h
    # Loose window: Nastaliq descenders stretch the line box downwards.
    # beech mein na ho
    if not 0.15 <= centre <= 0.85:           # roughly vertically centred
        # bullet nahi
        return False
    # baaki components
    others = [c for c in comps if not np.array_equal(c, right)]
    # un ka sab se daayan kinara
    nearest_right_edge = max(int(c[0] + c[2]) for c in others)
    # bullet aur text ke beech saaf faasla ho
    return bx - nearest_right_edge >= max(bw, 0.25 * line_h)   # clear gap


# bullet ke nishaan saaf karna
def clean_bullet_text(text: str, glyph_bullet: bool) -> Tuple[str, bool]:
    """Normalise list markers. Returns (text, is_bullet)."""
    # shuru ki space hatana
    stripped = text.lstrip()
    # tasveer mein bullet mila
    if glyph_bullet:
        # Drop whatever the OCR engine produced for the bullet dot.
        # OCR ka bullet wala nishaan
        if stripped and stripped[0] in _BULLET_CHARS:
            # hata do
            stripped = stripped[1:].lstrip()
        # text aur bullet = true
        return stripped, True
    # text khud bullet se shuru
    if stripped and stripped[0] in "•●▪◦":
        # nishaan hata kar bullet
        return stripped[1:].lstrip(), True
    # bullet nahi
    return text, False


# cell noise hai (naqsh/dhabba) ya asli text
def _is_noise(cell: Cell) -> bool:
    """Page ornaments / stains read as text: the recogniser is unsure, or
    the output has no Arabic-script letters at modest confidence. EasyOCR
    scores are on a far lower scale than UTRNet's, so each engine has its
    own threshold."""
    # khaali
    if not cell.text:
        # noise
        return True
    # EasyOCR ka cell
    if cell.engine == EasyOcrArabicRecognizer.name:
        # kam score ya Arabic harf nahi = noise
        return cell.confidence < EASYOCR_MIN_CONFIDENCE or not _ARABIC_SCRIPT_RE.search(cell.text)
    # UTRNet ka kam confidence
    if cell.confidence < MIN_TEXT_CONFIDENCE:
        # noise
        return True
    # akela harf aur shak
    if len(cell.text.strip()) == 1 and cell.confidence < 0.9:
        # noise
        return True                     # a lone uncertain glyph: ornament / stain
    # Arabic harf nahi aur kam confidence = noise
    return not _ARABIC_SCRIPT_RE.search(cell.text) and cell.confidence < 0.8


# --------------------------------------------------------------------------- #
# Pipeline
# --------------------------------------------------------------------------- #
# --------------------------------------------------------------------------- #
# Markdown output
# --------------------------------------------------------------------------- #
# Markdown ke khaas huroof (escape karne ke liye)
_MD_INLINE = re.compile(r"([\\`*_\[\]<>|~])")
# line ke shuru mein Markdown ke nishaan (#, >, -, 1.)
_MD_LINE_START = re.compile(r"^(\s*)([#>+\-=]|\d+[.)])")


# OCR text ke Markdown wale nishaan escape karna taake waise hi dikhein
def md_escape(text: str, table: bool = False) -> str:
    """Escape Markdown syntax characters in recognised text so it is shown
    literally (Urdu / Arabic text rarely contains them, digits and
    brackets in it must not turn into lists or links)."""
    # faltu spaces hata kar khaas huroof ke aage backslash
    text = _MD_INLINE.sub(r"\\\1", " ".join(text.split()))
    # table ke bahar line ke shuru wale nishaan bhi escape
    return text if table else _MD_LINE_START.sub(lambda m: m.group(1) + "\\" + m.group(2), text)


# blocks ko Markdown mein badalna (heading, bullets, table, line breaks)
def blocks_to_markdown(blocks: Sequence["Block"]) -> str:
    """Markdown that mirrors the printed page:

    * Title          -> ``## heading`` (one per printed line)
    * Text / List    -> one Markdown line per printed line, joined with hard
                        line breaks (two trailing spaces), bullets as ``- ``
    * Table          -> GitHub table; column 0 (right-most in the book) is the
                        first Markdown column, which right-to-left renderers
                        show on the right. The first row is used as the
                        header row (Markdown tables need one).
    * blocks are separated by a blank line.
    """
    # Markdown ke hisse
    out: List[str] = []
    # har block
    for block in blocks:
        # table
        if block.type == "Table":
            # columns
            cols = max(block.columns, 1)
            # table ki lines
            lines = []
            # har row
            for i, row in enumerate(block.rows):
                # har column ki khaali jagah
                slots = [""] * cols
                # har cell
                for c in row.cells:
                    # text ho aur column sahi ho
                    if c.text and c.column < cols:
                        # us column mein text
                        slots[c.column] = (slots[c.column] + " " + md_escape(c.text, True)).strip()
                # | a | b | wali line
                lines.append("| " + " | ".join(s or " " for s in slots) + " |")
                # pehli row ke baad
                if i == 0:
                    # header ke neeche --- wali line
                    lines.append("|" + "|".join([" --- "] * cols) + "|")
            # lines hain to
            if lines:
                # table jorna
                out.append("\n".join(lines))
            # agla block
            continue
        # aam block ki lines
        lines = []
        # har row
        for row in block.rows:
            # row ka text
            text = " ".join(md_escape(c.text) for c in row.cells if c.text)
            # khaali
            if not text:
                # chhodo
                continue
            # title
            if block.type == "Title":
                # ## heading
                lines.append(f"## {text}")
            # bullet
            elif row.is_bullet:
                # - bullet
                lines.append(f"- {text}")
            # aam line
            else:
                # waisi hi
                lines.append(text)
        # koi line nahi
        if not lines:
            # chhodo
            continue
        # title ki lines
        if block.type == "Title":
            # khaali line se alag
            out.append("\n\n".join(lines))
        # warna
        else:
            # Hard line break after every printed line (not after list items,
            # which already start their own line).
            # har printed line ke baad hard line break (do spaces)
            joined = [line + ("  " if i < len(lines) - 1 and not lines[i + 1].startswith("- ")
                              and not line.startswith("- ") else "")
                      for i, line in enumerate(lines)]
            # jorna
            out.append("\n".join(joined))
    # blocks ke beech khaali line
    return "\n\n".join(out) + ("\n" if out else "")


# PipelineResult: ek page ka poora nateeja
@dataclass
class PipelineResult:
    # pre-processing ki maloomat
    pre: ip.PreprocessResult
    # page ke blocks
    blocks: List[Block]
    # layout kis ne banaya
    layout_engine: str
    # kitne milliseconds lage
    processing_ms: int
    # page kitna ghumaya gaya
    rotation: int = 0            # degrees CCW applied to make the page upright
    ai_correction: str = "off"   # Gemini model that corrected the draft; "off"; "failed: ..."

    # kacha text (blocks ke beech khaali line)
    def formatted_text(self) -> str:
        """The ROUGH DRAFT of the local OCR: boxes sorted top-to-bottom and
        right-to-left into lines; blank line between blocks, TAB between
        table columns, bullets as '• '."""
        # har block ka text jorna
        return "\n\n".join(t for t in (b.text() for b in self.blocks) if t)

    # page Markdown mein
    def markdown(self) -> str:
        """The page as Markdown (:func:`blocks_to_markdown`): built from the
        corrected blocks when the vision model ran, else from the draft."""
        # blocks se Markdown
        return blocks_to_markdown(self.blocks)


# OcrPipeline: saare models ek dafa load karke poora page process karna
class OcrPipeline:
    """Loads all models once and processes whole-page photos end-to-end."""

    # Boxes recognised together; also the streaming granularity.
    # ek saath kitne boxes parhe jate hain (stream ka hissa bhi)
    CHUNK = 4
    # Detected boxes read upright and flipped for the 0/180 decision.
    # page ulta hai ya nahi jaanchne ke liye kitni lines
    ORIENTATION_SAMPLE_LINES = 4

    # saare models load karna
    def __init__(self, device: str = OCR_DEVICE):
        """``device``: "cpu" or "gpu" (PyTorch 'cuda' / Paddle 'gpu:0')."""
        # waqt shuru
        t0 = time.perf_counter()
        # GPU istemal karna hai?
        use_gpu = device == "gpu"
        # UTRNet (Urdu)
        self.urdu = UTRNetRecognizer(device="cuda" if use_gpu else "cpu")
        # EasyOCR (Arabic)
        self.arabic = EasyOcrArabicRecognizer(device="cuda" if use_gpu else "cpu")
        # PaddleOCR detector
        self.detector = TextDetector(device="gpu:0" if use_gpu else "cpu")
        # LayoutParser
        self.layout = LayoutAnalyzer()
        ai = PAGE_AI_CORRECTION != "off" and is_available()
        # Whole page rebuilt by Gemini / the text of every local box corrected.
        self.page_correction_available = ai and PAGE_AI_CORRECTION == "page"
        self.lines_correction_available = ai and PAGE_AI_CORRECTION == "lines"
        logger.info("Text post-correction: %s", {
            "page": "whole page (Gemini)", "lines": "every box's text (Gemini), local boxes",
            "off": "OFF, raw output of the local OCR models"}[PAGE_AI_CORRECTION]
            if ai or PAGE_AI_CORRECTION == "off" else "OFF (no GEMINI_API_KEY)")
        # EasyOCR re-reads Arabic boxes on its own worker, next to UTRNet.
        # EasyOCR ke liye alag background thread
        self._arabic_executor = ThreadPoolExecutor(max_workers=1, thread_name_prefix="easyocr")
        # LayoutParser runs in the background on its own worker.
        # LayoutParser ke liye alag background thread
        self._layout_executor = ThreadPoolExecutor(max_workers=1, thread_name_prefix="layout")
        # har model ek dafa chala kar garam karna
        self._warm_up()
        # log: pipeline tayyar
        logger.info("OCR pipeline ready in %.1f s", time.perf_counter() - t0)

    # nakli tasveer par saare models ek dafa chalana (pehla scan tez ho)
    def _warm_up(self) -> None:
        """Run every model once on a dummy image. Paddle and PyTorch do
        one-off setup work on the first call; doing it at start-up keeps it
        out of the user's first scan."""
        # safaid nakli page
        page = np.full((400, 600), 255, np.uint8)
        # kuch kaali pattiyan (nakli lines)
        for y in range(60, 360, 60):
            # patti banana
            cv2.rectangle(page, (60, y), (540, y + 22), 0, -1)
        # ek line ka hissa
        line = page[50:95, 50:550]
        # detector chalana
        self.detector.detect(page, page)
        # layout chalana
        self.layout.detect(cv2.cvtColor(page, cv2.COLOR_GRAY2BGR))
        # UTRNet chalana
        self.urdu.recognize_batch([line])
        # EasyOCR chalana
        self.arabic.recognize_batch([line])

    # server band hone par threads band karna
    def close(self) -> None:
        # EasyOCR thread band
        self._arabic_executor.shutdown(wait=False, cancel_futures=True)
        # layout thread band
        self._layout_executor.shutdown(wait=False, cancel_futures=True)

    # ------------------------------------------------------------------ API
    # Values accepted for the ``language`` option.
    # language ki jaiz values
    LANGUAGES = ("mixed", LANG_URDU, LANG_ARABIC)

    # poora page chala kar sirf aakhri nateeja dena
    def process(self, image_bgr: np.ndarray, language: str = "mixed",
                ai_correct: bool = True) -> PipelineResult:
        """Run everything and return the final result."""
        # nateeja
        result = None
        # har event
        for event, payload in self.process_iter(image_bgr, language, ai_correct):
            # done event
            if event == "done":
                # nateeja yaad
                result = payload
        # wapas
        return result

    # page ko qadam ba qadam chalana aur har qadam par event dena (stream ke liye)
    def process_iter(self, image_bgr: np.ndarray, language: str = "mixed",
                     ai_correct: bool = True) -> Iterator[Tuple[str, object]]:
        """Generator for streaming. Yields, in order:

        ("layout", PipelineResult)            page structure, no text yet
        ("cell",  (block_i, row_i, cell_i, Cell))   one per box, reading order
                                              (a box may be sent twice in
                                              "mixed": UTRNet, then EasyOCR)
        ("status", "ai_correcting")           rough draft done, vision model
                                              correcting (only with Gemini)
        ("done",  PipelineResult)             final page: rough draft
                                              (formatted_text) + Markdown

        ``language`` (chosen by the user in the app):
          * "urdu"   - every box is read by UTRNet;
          * "arabic" - every box is read by EasyOCR;
          * "mixed"  - UTRNet reads every box, boxes whose reading looks
                       Arabic (:func:`looks_arabic`) are read by EasyOCR.

        ``ai_correct``: Gemini post-correction as set by PAGE_AI_CORRECTION
        (needs GEMINI_API_KEY): the Arabic lines only, or the whole page. If
        Gemini is unavailable the rough draft is returned as Markdown.
        """
        # ghalat language
        if language not in self.LANGUAGES:
            # error
            raise ValueError(f"language must be one of {self.LANGUAGES}, got {language!r}")
        # waqt shuru
        t0 = time.perf_counter()
        # Orientation: detect text boxes on the photo as it is; if they are
        # mostly tall (lines running top-to-bottom) the page is turned 90 deg.
        # Then 0 vs 180 deg is checked on the detected boxes. Only a sideways
        # or upside-down page is processed twice.
        # kitna ghumaya, aur ulta karne ke liye kitna
        turns, flipped_turns = 0, 2
        # photo jaisi hai waisi safai + detection
        pre, boxes = self._prepare(image_bgr, 0)
        # kitne boxes chaure (leti lines) hain
        wide = self._wide_fraction(boxes)
        # 80% se kam chaure = page shayad tircha (90 degree)
        if wide < 0.8:
            # Upright text lines give ~100 % wide boxes; a sideways page gives
            # small pieces (~50 %). Try the page turned 90 deg and keep the
            # direction in which the lines come out wide.
            # 90 degree ghuma kar dobara
            pre_t, boxes_t = self._prepare(image_bgr, 1)
            # ab kitne chaure
            wide_t = self._wide_fraction(boxes_t)
            # log
            logger.info("orientation: wide boxes %.0f%% as photographed, %.0f%% turned 90 deg",
                        100 * wide, 100 * wide_t)
            # ghumane se behtar hua
            if wide_t > wide:
                # ghumaya hua rakh lo
                turns, flipped_turns, pre, boxes = 1, 3, pre_t, boxes_t
        # With the vision correction the page (text, boxes, layout) is rebuilt
        # from the ORIGINAL photo, so the slow 0/180 check (~25 s on this
        # CPU) and LayoutParser are only needed for the local-only result.
        correcting = ai_correct and self.page_correction_available
        # PAGE_AI_CORRECTION=lines: the text of every local box is corrected.
        lines_fix = ai_correct and self.lines_correction_available
        # page ulta (180) to nahi
        if not correcting and self._is_upside_down(pre, boxes):
            # ulta ho to
            turns = flipped_turns
            # ghuma kar dobara
            pre, boxes = self._prepare(image_bgr, turns)

        # LayoutParser only supplies block-type hints, so it runs in the
        # background and is applied at the end - it never delays the text.
        # LayoutParser background mein (text ko nahi rokta)
        fut_hints = None if correcting else self._layout_executor.submit(self.layout.detect, pre.color)
        # Arabic chosen by the user: the full lines are made along their curve
        # right away (see _arabic_lines). In mixed mode that happens once
        # UTRNet has shown which boxes are Arabic.
        # curved Arabic lines ke cuts
        cuts: Dict[ip.Box, ip.LineCut] = {}
        # user ne Arabic chuna
        if language == LANG_ARABIC:
            # Arabic lines foran curve ke saath dhoondna
            replaced, new_cuts = self._arabic_lines(pre, boxes, [])
            # naye cuts
            cuts = {cut.box: cut for cut in new_cuts}
            # purane boxes ki jagah nayi lines
            boxes = [b for b in boxes if b not in replaced] + list(cuts)
        # boxes se layout banana
        blocks = build_layout(boxes, pre.horizontal_rules)
        # pehla nateeja (abhi text nahi)
        result = PipelineResult(pre=pre, blocks=blocks, layout_engine=self.layout.engine,
                                processing_ms=0, rotation=turns * 90)
        # log
        logger.info("layout: %d boxes, %d blocks in %d ms (rotated %d deg)", len(boxes),
                    len(blocks), (time.perf_counter() - t0) * 1000, turns * 90)
        # layout event: phone par boxes foran dikhte hain
        yield "layout", result

        # Rough draft. Reading order: block by block, row by row (top to
        # bottom), right-to-left within a row.
        # har cell parhne ki tarteeb mein
        order = [(bi, ri, ci, cell) for bi, b in enumerate(blocks)
                 for ri, r in enumerate(b.rows) for ci, cell in enumerate(r.cells)]
        # Mixed: UTRNet reads every box; the boxes it reads as Arabic are read
        # again by EasyOCR - full Arabic lines after their boxes are made anew
        # along the curve of the printed lines (see _arabic_lines).
        # jo boxes UTRNet ne Arabic parhe
        to_arabic = []                                # items UTRNet read as Arabic
        # CHUNK (4) boxes ek saath
        for start in range(0, len(order), self.CHUNK):
            # yeh 4 boxes
            chunk = order[start:start + self.CHUNK]
            # un ke crops
            images = [self._crop(pre, item[3].box, cuts) for item in chunk]
            # Arabic chuna to EasyOCR, warna UTRNet
            engine = self.arabic if language == LANG_ARABIC else self.urdu
            # har box ka nateeja
            for item, res in zip(chunk, engine.recognize_batch(images)):
                # nateeja cell mein daalna
                self._accept(item[3], res)
                # mixed mein Arabic lage to
                if language == "mixed" and looks_arabic(res.text):
                    # EasyOCR ke liye list
                    to_arabic.append(item)
                # cell event phone ko
                yield "cell", item
        # Arabic boxes mile
        if to_arabic:
            # un ke boxes
            arabic_boxes = [item[3].box for item in to_arabic]
            # baaki (Urdu) cells
            others = [item[3] for item in order if item[3].box not in set(arabic_boxes)]
            # Arabic lines ko curve ke saath dobara dhoondna
            replaced, new_cuts = self._arabic_lines(
                pre, arabic_boxes, [c.box for c in others],
                [c.box for c in others if len(_LETTER_RE.findall(c.text)) <
                 (c.box[2] - c.box[0]) / max(1, c.box[3] - c.box[1])])
            # nayi lines mili
            if new_cuts:
                # cuts jorna
                cuts.update({cut.box: cut for cut in new_cuts})
                # layout dobara banana
                result.blocks = self._rebuild(result.blocks, replaced, list(cuts), pre)
                # naye blocks
                blocks = result.blocks
                # naya layout phone ko
                yield "layout", result
                # nayi tarteeb
                order = [(bi, ri, ci, cell) for bi, b in enumerate(blocks)
                         for ri, r in enumerate(b.rows) for ci, cell in enumerate(r.cells)]
            # jo cells EasyOCR se dobara parhne hain
            again = [item for item in order if item[3].box in cuts or
                     (item[3].box in arabic_boxes and item[3].box not in replaced)]
            # un ke crops
            images = [self._crop(pre, item[3].box, cuts) for item in again]
            # EasyOCR se parhna
            for item, res in zip(again, self.arabic.recognize_batch(images)):
                # nateeja cell mein
                self._accept(item[3], res)
                # cell event phone ko
                yield "cell", item
            # log
            logger.info("EasyOCR read %d Arabic boxes (%d lines made along their curve)",
                        len(again), len(new_cuts))

        # LayoutParser ke hints mil gaye hon
        if fut_hints is not None:
            # unhein blocks par lagana
            apply_layout_hints(result.blocks, fut_hints.result())
        # aakhri safai (bullets, noise)
        self._finalise(result)
        # log: kacha text tayyar
        logger.info("rough draft: %d boxes in %d ms", len(order), (time.perf_counter() - t0) * 1000)

        # Line-by-line correction (PAGE_AI_CORRECTION=lines): see _correct_lines.
        if lines_fix and any(c.text.strip() for b in result.blocks for r in b.rows for c in r.cells):
            yield "status", "ai_correcting"
            self._correct_lines(result)

        # PAGE_AI_CORRECTION=page - vision-LLM correction (Gemini,
        # services/gemini_service.py) of the whole page: original image +
        # rough draft -> the corrected page with its line boxes and layout. The page shown in the app (boxes, selection, book page, PDF)
        # is built from this one answer.
        if correcting:
            yield "status", "ai_correcting"
            t_ai = time.perf_counter()
            try:
                # No second try here: when the full models are overloaded
                # (HTTP 503) a second minute of waiting rarely helps; the
                # line-by-line correction below (any model) takes over.
                page = correct_extracted_text(result.formatted_text(), image_bgr)
                h, w = image_bgr.shape[:2]
                blocks = blocks_from_gemini(page, w, h, language)
                if not blocks:
                    raise RuntimeError("the corrected page has no text")
                # A model now and then leaves lines out. Lines the local OCR
                # found that no corrected line covers are corrected on their
                # own (with their local boxes) and put back in their place.
                missing = missing_lines(result, blocks)
                if missing:
                    logger.warning("Gemini left out %d of the local lines: correcting them on "
                                   "their own", len(missing))
                    try:
                        texts = correct_lines([c.text for c in missing], [c.box for c in missing],
                                              image_bgr)
                        for c, text in zip(missing, texts):
                            if text != c.text:
                                c.text, c.confidence = text, GEMINI_CONFIDENCE
                    except Exception as exc:  # keep their raw text
                        logger.warning("correcting the left-out lines failed: %s", exc)
                    blocks = sort_reading_order(blocks + [
                        Block(box=c.box, type="Text", rows=[Row(box=c.box, cells=[c])])
                        for c in missing])
                gray = cv2.cvtColor(image_bgr, cv2.COLOR_BGR2GRAY)
                identity = ip.PreprocessResult(color=image_bgr, gray=gray, binary=gray,
                                               skew_angle=0.0, original_size=(w, h))
                result = PipelineResult(pre=identity, blocks=blocks, layout_engine="gemini",
                                        processing_ms=0, rotation=0,
                                        ai_correction=last_model())
                logger.info("Gemini (%s) corrected the draft: %d lines in %d ms",
                            result.ai_correction, sum(len(b.rows) for b in blocks),
                            (time.perf_counter() - t_ai) * 1000)
            except Exception as exc:  # network, quota, bad answer, no full model
                # The local boxes stay; their text is corrected line by line
                # (any model, also the lite ones, will do for that).
                logger.warning("Gemini page correction failed (%s) - correcting the local "
                               "lines instead", exc)
                self._correct_lines(result)
        # kul waqt
        result.processing_ms = int((time.perf_counter() - t0) * 1000)
        # log
        logger.info("page done in %d ms", result.processing_ms)
        # done event: poora page
        yield "done", result

    def _correct_lines(self, result: PipelineResult) -> None:
        """Line-by-line correction (Gemini, services/gemini_service.py): every
        box the local detector found keeps its place; its rough text (Urdu or
        Arabic) + the box + the page photo go to the model, which reads what
        is printed in that box and returns it corrected. The raw reading stays
        in cell.candidates. Sets result.ai_correction ("lines: <model>" or
        "lines failed: ...")."""
        cells = [c for b in result.blocks for r in b.rows for c in r.cells if c.text.strip()]
        if not cells:
            return
        t_ai = time.perf_counter()
        try:
            lines, boxes = [c.text for c in cells], [c.box for c in cells]
            try:
                fixed = correct_lines(lines, boxes, result.pre.color)
            except RuntimeError as exc:
                if "daily quota" in str(exc):
                    raise
                # Busy models / a slow connection often answer on a second try.
                logger.warning("Line correction: %s - trying once more", exc)
                fixed = correct_lines(lines, boxes, result.pre.color)
            changed = 0
            for c, text in zip(cells, fixed):
                changed += text != c.text
                c.text, c.confidence = text, GEMINI_CONFIDENCE
            result.ai_correction = f"lines: {last_model()}"
            logger.info("Gemini (%s) corrected the lines: %d boxes, %d changed in %d ms",
                        last_model(), len(cells), changed, (time.perf_counter() - t_ai) * 1000)
        except Exception as exc:  # network, quota, bad answer: keep the raw lines
            logger.warning("Line correction failed, keeping the raw lines: %s", exc)
            result.ai_correction = f"lines failed: {str(exc)[:160]}"

    # class ka function
    @staticmethod
    # engine ka parha hua text cell mein rakhna
    def _accept(cell: Cell, res: EngineResult) -> None:
        """Store a recogniser's reading of a box in the cell."""
        # text
        cell.text = res.text
        # zabaan (text na ho to unknown)
        cell.language = res.language if res.text else "unknown"
        # engine
        cell.engine = res.engine if res.text else ""
        # confidence
        cell.confidence = res.confidence
        # is zabaan ka nateeja yaad rakhna
        cell.candidates[res.language] = res
        # parh liya
        cell.done = True

    # ------------------------------------------------------------ helpers
    # Text lines still tilted by more than this after straightening (degrees):
    # the page is straightened again by the lines' own angle.
    # seedha karne ke baad bhi lines is se zyada jhuki hon to dobara seedha karna
    MAX_LINE_TILT = 0.7

    # page ki safai (aur ghumao) karke us ke text boxes lena
    def _prepare(self, image_bgr: np.ndarray, turns: int
                 ) -> Tuple[ip.PreprocessResult, List[ip.Box]]:
        """Pre-processed page (``turns`` quarter turns CCW) and its text boxes.

        The skew estimate (projection profile) can lock onto page borders,
        rules or ornaments instead of the text and turn a straight photo
        crooked; every box then covers parts of two lines. The detected lines
        show it: if they are still tilted, the page is straightened again by
        their measured angle."""
        # safai, max 2000 px
        pre = ip.preprocess(image_bgr, max_side=2000, quarter_turns=turns)
        # detector ke polygons
        polys = self.detector._predict(pre.gray)
        # lines ka jhukao
        tilt = self.detector.line_tilt(polys)
        # abhi bhi 0.7 degree se zyada jhuki
        if tilt is not None and abs(tilt) > self.MAX_LINE_TILT:
            # naya sahi angle
            angle = pre.skew_angle - tilt
            # log
            logger.info("text lines tilted %.1f deg after straightening by %.1f deg: "
                        "straightening by %.1f deg instead", tilt, pre.skew_angle, angle)
            # naye angle se dobara safai
            pre = ip.preprocess(image_bgr, max_side=2000, quarter_turns=turns, skew_angle=angle)
            # polygons dobara banenge
            polys = None
        # safai ka nateeja aur main page ke boxes
        return pre, self._page_boxes(pre, polys)

    # sirf main page ke text boxes
    def _page_boxes(self, pre: ip.PreprocessResult,
                    polys: Optional[List[np.ndarray]] = None) -> List[ip.Box]:
        """Auto-cropped text boxes of the main page only."""
        # detector + rules
        boxes = self.detector.detect(pre.gray, pre.binary, polys)
        # tasveer ka size
        h, w = pre.gray.shape[:2]
        # saath wale page / kinare hatana
        return select_main_page(boxes, pre.vertical_rules, (w, h))

    # Arabic ki poori chaudi lines ko curve ke saath dobara banana
    def _arabic_lines(self, pre: ip.PreprocessResult, arabic: List[ip.Box],
                      others: List[ip.Box], junk: Sequence[ip.Box] = ()
                      ) -> Tuple[set, List[ip.LineCut]]:
        """Line boxes for the full-width Arabic lines, made along the curve
        of the printed lines (ip.curved_lines).

        Quran lines with large harakat on a curved book page defeat the
        straight detector boxes: they cover parts of two lines, or a line is
        cut into pieces, and the text of a box then mixes two lines. Here
        the run of Arabic lines between two Urdu lines is taken as one
        region and its lines are found again from the ink.

        ``arabic``: boxes read as Arabic; ``others``: the other (Urdu) boxes;
        ``junk``: those of ``others`` in which UTRNet found hardly any letters.
        Returns (the boxes that are replaced, the new lines). A region whose
        result does not look right keeps its detector boxes."""
        # koi Arabic box nahi
        if not arabic:
            # kuch nahi
            return set(), []
        # saare text ka area
        page = ip.union_box(arabic + others)
        # page ki chaudai
        page_w = page[2] - page[0]
        # aam line unchai
        line_h = float(np.median([b[3] - b[1] for b in arabic + others]))
        # sirf aadhe page se chaudi Arabic lines, upar se neeche
        wide = sorted((b for b in arabic if b[2] - b[0] >= 0.5 * page_w),
                      key=lambda b: (b[1] + b[3]) / 2)

        # box ka khara center
        def cy(b: ip.Box) -> float:
            return (b[1] + b[3]) / 2

        # leta overlap
        def x_overlap(a: ip.Box, b: ip.Box) -> int:
            return min(a[2], b[2]) - max(a[0], b[0])

        # khara overlap
        def y_overlap(a: ip.Box, b: ip.Box) -> int:
            return min(a[3], b[3]) - max(a[1], b[1])

        # Urdu lines that end a run of Arabic lines. Not a piece of an Arabic
        # line that UTRNet misread as Urdu: that sits half inside an Arabic
        # box, or UTRNet found next to no letters in it (``junk``).
        # woh Urdu lines jo Arabic lines ka silsila torti hain
        splitters = [o for o in others if o[2] - o[0] >= 0.5 * page_w and o not in junk
                     and not any(x_overlap(o, a) > 0 and y_overlap(o, a) > 0.3 * (o[3] - o[1])
                                 for a in wide)]

        # Runs of Arabic lines not interrupted by an Urdu line.
        # Arabic lines ke silsile (groups)
        groups: List[List[ip.Box]] = []
        # har chaudi Arabic line
        for b in wide:
            # group pehle se hai
            if groups:
                # pichli line
                prev = groups[-1][-1]
                # dono ke beech koi Urdu line hai?
                between = any(cy(prev) < cy(o) < cy(b) and x_overlap(o, b) > 0 for o in splitters)
                # beech mein Urdu nahi aur faasla kam
                if not between and b[1] - max(g[3] for g in groups[-1]) < 1.5 * line_h:
                    # isi group mein
                    groups[-1].append(b)
                    # agli
                    continue
            # naya group
            groups.append([b])

        # hataye jaane wale boxes aur nayi lines
        replaced, cuts = set(), []
        # tasveer ka size
        h_img, w_img = pre.binary.shape[:2]
        # har group
        for group in groups:
            # group ka box
            x1, y1, x2, y2 = ip.union_box(group)
            # line ka faasla (pitch)
            pitch = float(np.median([b[3] - b[1] for b in group]))
            # thoda padding
            pad = int(0.15 * pitch)
            # padding ke saath leti hadd
            x1, x2 = max(0, x1 - pad), min(w_img, x2 + pad)
            # padding ke saath khari hadd
            y1, y2 = max(0, y1 - pad), min(h_img, y2 + pad)
            # Not into the Urdu lines above / below (also one whose box
            # reaches into the Arabic lines).
            # region ke qareeb wali Urdu lines
            near = [o for o in others if o[2] - o[0] >= 0.5 * page_w and o not in junk
                    and x_overlap(o, (x1, y1, x2, y2)) > 0]
            # har qareebi Urdu line
            for o in near:
                # upar wali ho to
                if cy(o) <= y1 + 0.5 * (o[3] - o[1]) and cy(o) < (y1 + y2) / 2:
                    # region upar se chhota
                    y1 = max(y1, int(cy(o)))
                # neeche wali ho to
                elif cy(o) >= y2 - 0.5 * (o[3] - o[1]) and cy(o) > (y1 + y2) / 2:
                    # region neeche se chhota
                    y2 = min(y2, int(cy(o)))
            # curved_lines se lines dhoondna (Urdu lines ki jagah wali nahi)
            found = [c for c in ip.curved_lines(pre.binary, (x1, y1, x2, y2), pitch)
                     if all(abs(cy(c.box) - cy(o)) >= 0.5 * pitch for o in near)]
            # A low strip at the edge of the region is what reaches in from
            # the line above / below (descenders, harakat), not a line.
            # ek se zyada lines mili
            if len(found) > 1:
                # aam line unchai
                tall = float(np.median([c.box[3] - c.box[1] for c in found]))
                # kinare wali chhoti pattiyan (doosri line ke harakat) hatana
                found = [c for i, c in enumerate(found)
                         if 0 < i < len(found) - 1 or c.box[3] - c.box[1] >= 0.65 * tall]
            # nateeja ajeeb ho (bohat kam/zyada lines)
            if not 0.5 * len(group) <= len(found) <= 2 * len(group) + 1:
                # log
                logger.info("Arabic lines: %d boxes -> %d curved lines, kept the boxes",
                            len(group), len(found))
                # purane boxes rakho
                continue
            # region
            region = (x1, y1, x2, y2)
            # Every box of the region (also word pieces and ayah numbers read
            # on their own) is replaced by the new lines.
            # region ke andar ke saare boxes
            for b in arabic + others:
                # box ka area
                area = max(1, (b[2] - b[0]) * (b[3] - b[1]))
                # region ke andar kitna
                inside = max(0, x_overlap(b, region)) * max(0, min(b[3], y2) - max(b[1], y1))
                # group ka hissa, ya 60% andar (Urdu line na ho)
                if b in group or (b not in splitters and b not in near and inside >= 0.6 * area):
                    # hatane ki list mein
                    replaced.add(b)
            # nayi lines jorna
            cuts.extend(found)
            # log
            logger.info("Arabic lines: %d boxes -> %d curved lines", len(group), len(found))
        # hataye gaye boxes aur nayi lines
        return replaced, cuts

    # class ka function
    @staticmethod
    # purane boxes ki jagah naye boxes daal kar layout dobara banana
    def _rebuild(blocks: List[Block], replaced: set, new_boxes: List[ip.Box],
                 pre: ip.PreprocessResult) -> List[Block]:
        """The page structure again, with the ``replaced`` boxes swapped for
        ``new_boxes``; the cells that stay keep what was read in them."""
        # jo cells rehte hain (un ka text bachana)
        old = {c.box: c for b in blocks for r in b.rows for c in r.cells if c.box not in replaced}
        # naya layout
        fresh = build_layout(list(old) + [b for b in new_boxes if b not in old],
                             pre.horizontal_rules)
        # har block
        for b in fresh:
            # har row
            for r in b.rows:
                # har cell
                for i, c in enumerate(r.cells):
                    # purana cell hai?
                    keep = old.get(c.box)
                    # agar haan
                    if keep is not None:
                        # naya column number
                        keep.column = c.column
                        # purana cell (us ka text) wapas
                        r.cells[i] = keep
        # naya layout
        return fresh

    # box ka grayscale crop (thoda margin aur safaid border)
    def _crop(self, pre: ip.PreprocessResult, box: ip.Box,
              cuts: Optional[Dict[ip.Box, ip.LineCut]] = None) -> np.ndarray:
        """Grayscale crop with a little vertical margin (harakat that stick
        out of the tight detector box) and a white border. A line made along
        its curve (``cuts``) is cropped without the lines above and below."""
        # curve wali line ho to
        if cuts and box in cuts:
            # us ka khaas crop (padosi lines ke baghair)
            return cuts[box].crop(pre.gray)
        # box ki unchai
        h = box[3] - box[1]
        # upar neeche 8% margin (harakat ke liye)
        extra = max(2, int(0.08 * h))
        # crop
        gray = ip.crop(pre.gray, (box[0], box[1] - extra, box[2], box[3] + extra))
        # 4 px safaid border
        return cv2.copyMakeBorder(gray, 4, 4, 4, 4, cv2.BORDER_CONSTANT, value=255)

    # aakhri safai: noise hatana, bullets, columns dobara number
    def _finalise(self, result: PipelineResult) -> None:
        """Drop noise, mark bullets, re-number empty structures."""
        # pre-processing
        pre = result.pre
        # rakhe jaane wale blocks
        kept_blocks = []
        # har block
        for block in result.blocks:
            # rakhi jaane wali rows
            kept_rows = []
            # har row
            for row in block.rows:
                # noise cells hatana
                row.cells = [c for c in row.cells if not _is_noise(c)]
                # row khaali
                if not row.cells:
                    # chhodo
                    continue
                # row ka naya box
                row.box = ip.union_box([c.box for c in row.cells])
                # table nahi
                if block.type != "Table":
                    # pehla (sab se daayein) cell
                    first = row.cells[0]                       # right-most = start of line
                    # tasveer mein bullet hai?
                    glyph = detect_bullet_glyph(ip.crop(pre.binary, row.box))
                    # bullet ka nishaan saaf karna
                    first.text, row.is_bullet = clean_bullet_text(first.text, glyph)
                # row rakh lo
                kept_rows.append(row)
            # koi row nahi
            if not kept_rows:
                # block chhodo
                continue
            # rows
            block.rows = kept_rows
            # block ka box
            block.box = ip.union_box([r.box for r in kept_rows])
            # table
            if block.type == "Table":
                # Re-number columns: a column may have held only noise.
                # jo columns bache
                used = sorted({c.column for r in kept_rows for c in r.cells})
                # naye number
                remap = {old: new for new, old in enumerate(used)}
                # har row
                for r in kept_rows:
                    # har cell
                    for c in r.cells:
                        # naya column
                        c.column = remap[c.column]
                # columns ki taadaad
                block.columns = len(used)
            # aam text block
            if block.type == "Text":
                # har row ka pehla text
                texts = [r.cells[0].text for r in kept_rows]
                # kitni rows bullet ya number wali
                listy = sum(1 for r, t in zip(kept_rows, texts) if r.is_bullet or _NUMBERED_RE.match(t))
                # aadhi ya zyada
                if listy >= max(1, len(kept_rows) // 2):
                    # to List
                    block.type = "List"
            # block rakh lo
            kept_blocks.append(block)
        # zabaan badle to block todna, phir tarteeb
        result.blocks = sort_reading_order(self._split_on_language(kept_blocks))

    # class ka function
    @staticmethod
    # Arabic se Urdu (ya ulta) badle to naya block shuru karna
    def _split_on_language(blocks: List[Block]) -> List[Block]:
        """Start a new block where the running text switches between Arabic
        and Urdu (e.g. an Arabic verse followed by its Urdu translation), so
        the formatted text keeps them as separate paragraphs. Tables are
        left alone (a table row mixes both languages by design)."""
        # naye blocks
        out: List[Block] = []
        # har block
        for block in blocks:
            # table ya ek row
            if block.type == "Table" or len(block.rows) < 2:
                # waisa hi
                out.append(block)
                # agla
                continue
            # chalti rows
            current: List[Row] = []
            # chalti zabaan
            current_lang = None
            # har row
            for row in block.rows:
                # row ki zabaanein
                langs = [c.language for c in row.cells if c.text]
                # sab se zyada wali zabaan
                lang = max(set(langs), key=langs.count) if langs else None
                # zabaan badal gayi
                if current and lang and current_lang and lang != current_lang:
                    # ab tak ki rows alag block
                    out.append(Block(box=ip.union_box([r.box for r in current]),
                                     type=block.type, rows=current))
                    # nayi shuruat
                    current = []
                # row jorna
                current.append(row)
                # zabaan yaad
                current_lang = lang or current_lang
            # aakhri hissa block
            out.append(Block(box=ip.union_box([r.box for r in current]),
                             type=block.type, rows=current, columns=block.columns))
        # naye blocks
        return out

    # class ka function
    @staticmethod
    # chaure boxes ka hissa (lines leti hain ya khari)
    def _wide_fraction(boxes: List[ip.Box]) -> float:
        """Share (by area) of the clearly wide boxes among the clearly wide
        or tall ones. The detector finds text lines in any direction, so
        this tells the text axis far more reliably than ink profiles, which
        page borders and frames can dominate. 0.5 when it cannot tell."""
        # chaure boxes ka area
        wide = sum((b[2] - b[0]) * (b[3] - b[1]) for b in boxes if (b[2] - b[0]) >= 1.5 * (b[3] - b[1]))
        # oonche boxes ka area
        tall = sum((b[2] - b[0]) * (b[3] - b[1]) for b in boxes if (b[3] - b[1]) >= 1.5 * (b[2] - b[0]))
        # chaure / (chaure + oonche), pata na chale to 0.5
        return wide / (wide + tall) if wide + tall else 0.5

    # page ulta (180) hai ya nahi: kuch lines seedhi aur ulti parh kar confidence milana
    def _is_upside_down(self, pre: ip.PreprocessResult, boxes: List[ip.Box]) -> bool:
        """Read a sample of the DETECTED text boxes with UTRNet as they are
        and turned 180 deg. Upside-down Arabic-script text gets a clearly
        lower confidence. Using detector boxes (not raw ink) keeps page
        borders and background patterns out of the test."""
        # koi box nahi
        if not boxes:
            # ulta nahi
            return False
        # aam line unchai
        median_h = float(np.median([b[3] - b[1] for b in boxes]))
        # line jaise boxes
        textlike = [b for b in boxes
                    if 0.5 * median_h <= b[3] - b[1] <= 2 * median_h and b[2] - b[0] >= 1.5 * (b[3] - b[1])]
        # sab se chaure 4 boxes
        sample = sorted(textlike or boxes, key=lambda b: b[2] - b[0],
                        reverse=True)[:self.ORIENTATION_SAMPLE_LINES]
        # un ke crops
        crops = [self._crop(pre, b) for b in sample]
        # seedha parhna
        upright = self.urdu.recognize_batch(crops)
        # 180 ghuma kar parhna
        flipped = self.urdu.recognize_batch([np.ascontiguousarray(np.rot90(c, 2)) for c in crops])
        # seedhe ka average confidence
        up = float(np.mean([r.confidence for r in upright]))
        # ulte ka average confidence
        down = float(np.mean([r.confidence for r in flipped]))
        # log
        logger.info("orientation check on %d boxes: upright=%.3f flipped=%.3f", len(crops), up, down)
        # Upside-down photos are rare and give a clear gap (about 0.5 vs 0.3);
        # small, blurry photos give low scores both ways, so demand a clear
        # margin before turning the page over.
        # ulta waala saaf zyada ho tabhi page ulta
        return down > up + 0.12
