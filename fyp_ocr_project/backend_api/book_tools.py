"""
book_tools.py
=============

Searchable PDF of finished (OCR'd) pages (the Khulasa summary is in
services/gemini_service.py):

* Searchable PDF - "dual layer" PDF like Acrobat's OCR output: the original
                 scan is the visible page, and the extracted text lies
                 invisibly on top of it, line by line where it is printed,
                 so the text can be selected, copied and found with Ctrl+F.

How the invisible text is written (tested with PDFium - Chrome, Android's
PDF viewers - and MuPDF):
* glyphs are NOT shaped: one glyph per character, so a viewer's text
  extraction gives back the plain Unicode letters;
* each line is put in bidi VISUAL order (python-bidi) - viewers read the
  characters by position and reverse right-to-left runs themselves;
* brackets / guillemets are un-mirrored, and every word is its own text run
  (a zero-width haraka at the end of a word otherwise sticks to the next word);
* the font's ToUnicode map is rewritten to the base Arabic letters (PyMuPDF
  maps them to presentation forms, which some viewers return as-is).
"""

# naye Python type hints (jaise List[str]) purane version mein bhi chalein
from __future__ import annotations

# server.log mein messages likhne ke liye
import logging
# dataclass: sirf data rakhne wali chhoti classes asaani se banane ke liye
from dataclasses import dataclass
# file aur folder ke raaste (paths) ke liye
from pathlib import Path
# type hints ke liye types
from typing import List, Optional, Sequence

# OpenCV: tasveer chhoti karna aur JPEG banana
import cv2
# NumPy: tasveer pixels ki array ki shakal mein
import numpy as np

# server wala hi logger
logger = logging.getLogger("ocr-api")

# Naskh font of the text layer: backend_api/fonts/, else the same file the
# app bundles (OneDrive has removed backend_api/fonts more than once).
# is file ka apna folder (backend_api)
_HERE = Path(__file__).resolve().parent
# Naskh font ki file dhoondna: pehle backend_api/fonts, warna app ke assets/fonts
FONT_FILE = next((p for p in (_HERE / "fonts" / "NotoNaskhArabic-Regular.ttf",
                              _HERE.parent / "frontend_app" / "assets" / "fonts" /
                              "NotoNaskhArabic-Regular.ttf") if p.is_file()),
                 _HERE / "fonts" / "NotoNaskhArabic-Regular.ttf")

# Page width of the PDF in points (A4 width); the height follows the photo.
# PDF page ki chaudai points mein (A4 ki chaudai); lambai photo ke hisaab se
PDF_PAGE_WIDTH = 595.0
# Long side of the scan stored in the PDF, and its JPEG quality.
# PDF mein rakhi jaane wali tasveer ki sab se lambi side (pixels)
PDF_IMAGE_MAX_SIDE = 2000
# JPEG ki quality (80 = achhi quality, chhoti file)
PDF_JPEG_QUALITY = 80

# --------------------------------------------------------------------------- #
# Searchable (dual-layer) PDF
# --------------------------------------------------------------------------- #
# PdfLine: PDF ki ek line - us ka text aur photo par us ka box
@dataclass
class PdfLine:
    # line ka text
    text: str
    # line ka box [x1, y1, x2, y2] photo ke pixels mein (na ho to None)
    bbox: Optional[Sequence[float]] = None   # [x1, y1, x2, y2] in uploaded-image pixels


# PdfPage: PDF ka ek page - photo, us ki lines, ghumao aur text wala hissa
@dataclass
class PdfPage:
    # page ki photo (BGR rang, OpenCV wali shakal)
    image: np.ndarray                        # BGR, as decoded by image_processing.decode_image
    # is page ki saari lines
    lines: List[PdfLine]
    # page ko seedha karne ke liye kitne degree ghumana hai
    rotation: int = 0                        # degrees CCW that make the page upright
    # text wala hissa - un lines ke liye jin ka apna box nahi
    area: Optional[Sequence[float]] = None   # text area, for lines without a box


# brackets ki ulti jori: RTL mein bidi brackets ulat deta hai, yeh unhein wapas seedha karta hai
_MIRRORED = str.maketrans("()[]{}<>«»﴾﴿", ")(][}{><»«﴿﴾")


# ek line ke alfaaz ko dikhne wali (bayein se daayein) tarteeb mein lauta'ta hai
def visual_words(text: str) -> List[str]:
    """The words of a line in visual (left-to-right) order, each word's
    characters in visual order, brackets un-mirrored."""
    # python-bidi: Urdu/Arabic ko visual tarteeb mein badalne ke liye
    from bidi import get_display
    # line ko visual tarteeb mein laao, brackets theek karo, space par tod kar khaali alfaaz hatao
    return [w for w in get_display(text).translate(_MIRRORED).split(" ") if w]


# photo aur us ke boxes ko seedha (upright) karta hai, jaise OCR ne kiya tha
def _upright(image: np.ndarray, lines: List[PdfLine], area, rotation: int):
    """Turns the scan upright (as the OCR did) and moves the boxes with it."""
    # rotation ko 90 degree ke qadmon (0-3) mein badalna
    k = (rotation // 90) % 4
    # ghumana nahi hai to sab waisa hi wapas
    if not k:
        return image, lines, area
    # photo ki unchai aur chaudai
    h, w = image.shape[:2]

    # ek box ke kone (corners) ghumao ke mutabiq nayi jagah par le jana
    def move(b):
        # box ke charon kinare
        x1, y1, x2, y2 = b
        # 90 degree ulta ghumao
        if k == 1:    # 90 CCW: (x, y) -> (y, w - x)
            return [y1, w - x2, y2, w - x1]
        # 180 degree ghumao
        if k == 2:
            return [w - x2, h - y2, w - x1, h - y1]
        # 270 degree ghumao
        return [h - y2, x1, h - y1, x2]  # 270 CCW: (x, y) -> (h - y, x)

    # ghumai hui photo, nayi jagah wali lines aur text area wapas
    return (np.ascontiguousarray(np.rot90(image, k)),
            [PdfLine(l.text, move(l.bbox) if l.bbox else None) for l in lines],
            move(area) if area else None)


# har line ko photo par jagah dena: (text, x1, y1, x2, y2)
def _place_lines(lines: List[PdfLine], width: float, height: float, area=None) -> List[tuple]:
    """(text, x1, y1, x2, y2) in image pixels for every line. Lines without
    a box (e.g. text the user edited) share the text area of the page:
    ``area``, else the union of the boxes given, else the page minus margins."""
    # khaali lines nikaal do
    lines = [l for l in lines if l.text.strip()]
    # agar har line ka apna box hai to wahi istemal karo
    if lines and all(l.bbox for l in lines):
        # har line ka text aur us ka box
        return [(l.text, *l.bbox) for l in lines]
    # jin lines ke box hain unhein lo, warna poore text area ko
    boxes = [l.bbox for l in lines if l.bbox] or ([area] if area else [])
    # agar kuch box mile to un sab ko gherne wala bara box banao
    if boxes:
        # sab se upar-bayein kona
        x1, y1 = min(b[0] for b in boxes), min(b[1] for b in boxes)
        # sab se neeche-daayein kona
        x2, y2 = max(b[2] for b in boxes), max(b[3] for b in boxes)
    # koi box nahi: page ke kinare (margins) chhod kar poora page
    else:
        # 6% bayein-daayein aur 5% upar-neeche ka margin
        x1, y1, x2, y2 = width * 0.06, height * 0.05, width * 0.94, height * 0.95
    # har line ko barabar unchai ki patti (band) milegi
    band = (y2 - y1) / max(1, len(lines))
    # lines ko upar se neeche barabar pattiyon mein rakhna
    return [(l.text, x1, y1 + i * band, x2, y1 + (i + 1) * band) for i, l in enumerate(lines)]


# PDF par ek line likhna: daayein taraf se, box ke size ke mutabiq
def _write_line(page, font, text: str, rect, render_mode: int) -> None:
    """One line, right-aligned in ``rect`` (PDF points), sized to its box."""
    # PyMuPDF library (sirf zaroorat par load hoti hai)
    import pymupdf
    # line ke alfaaz visual tarteeb mein
    words = visual_words(text)
    # koi lafz nahi to kuch nahi likhna
    if not words:
        # khaali line - wapas
        return
    # box ki chaudai aur unchai
    box_w, box_h = rect.width, rect.height
    # 1 point font size par poori line ki lambai (alfaaz + spaces)
    at_1pt = sum(font.text_length(w, 1) for w in words) + font.text_length(" ", 1) * (len(words) - 1)
    # lambai zero ho to likhna mumkin nahi
    if at_1pt <= 0:
        # wapas
        return
    # font size: box ki unchai ka 90% ya chaudai mein fit - jo chhota ho (kam se kam 2)
    size = max(2.0, min(box_h * 0.9, box_w / at_1pt))
    # is size par ek space ki chaudai
    space = font.text_length(" ", size)
    # shuru ka x: daayein kinare se line ki lambai peeche (right-aligned)
    x = rect.x1 - (at_1pt * size)              # right-aligned like the printed line
    # baseline: box ke beech mein text ko khara karne ki unchai
    baseline = rect.y1 - (box_h - size) / 2 - size * 0.25
    # har lafz ko alag text run mein likhna (harakat agle lafz se na chipkein)
    for w in words:
        # naya TextWriter is page ke liye
        tw = pymupdf.TextWriter(page.rect)
        # lafz ko is jagah aur size par jorna
        tw.append((x, baseline), w, font=font, fontsize=size)
        # page par likhna; render_mode 3 = invisible (sirf search/copy ke liye)
        tw.write_text(page, render_mode=render_mode)
        # agle lafz ki jagah: is lafz ki chaudai + ek space
        x += font.text_length(w, size) + space


# PDF ke font ka ToUnicode map theek karna taake copy karne par asal Arabic huroof milein
def _fix_to_unicode(doc, font) -> None:
    """Maps every glyph of the embedded Naskh font to its base Unicode
    letter (instead of an Arabic presentation form)."""
    # Unicode ki woh ranges jin ke glyphs ka map banana hai (Arabic, Latin, punctuation)
    ranges = [(0x0600, 0x06FF), (0x0750, 0x077F), (0x08A0, 0x08FF), (0xFD3E, 0xFD3F),
              (0x0020, 0x007E), (0x00A0, 0x00FF), (0x2000, 0x206F)]
    # glyph number -> Unicode letter ka map
    gid_to_cp = {}
    # har range ke liye
    for lo, hi in ranges:
        # range ka har code point
        for cp in range(lo, hi + 1):
            # font mein is harf ka glyph number
            gid = font.has_glyph(cp)
            # pehli dafa mila glyph hi rakhna
            if gid and gid not in gid_to_cp:
                # glyph ko us ke asal harf se jorna
                gid_to_cp[gid] = cp
    # map ki har entry CMap ki shakal mein: <glyph> <unicode>
    entries = [f"<{g:04x}> <{cp:04x}>" for g, cp in sorted(gid_to_cp.items())]
    # 100-100 entries ke tukde (CMap ki hadd)
    chunks = [entries[i:i + 100] for i in range(0, len(entries), 100)]
    # poora ToUnicode CMap ka text banana
    cmap = ("/CIDInit /ProcSet findresource begin 12 dict begin begincmap\n"
            "/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n"
            "/CMapName /Adobe-Identity-UCS def /CMapType 2 def\n"
            "1 begincodespacerange <0000> <ffff> endcodespacerange\n"
            + "".join(f"{len(c)} beginbfchar\n" + "\n".join(c) + "\nendbfchar\n" for c in chunks)
            + "endcmap CMapName currentdict /CMap defineresource pop end end\n")
    # PDF ke har object ko dekhna
    for xref in range(1, doc.xref_length()):
        # sirf Type0 (composite) fonts chahiye
        if doc.xref_get_key(xref, "Subtype") != ("name", "/Type0"):
            # baaki objects chhodo
            continue
        # sirf Naskh font
        if "Naskh" not in doc.xref_get_key(xref, "BaseFont")[1]:
            # doosre fonts chhodo
            continue
        # is font ka ToUnicode stream dhoondna
        kind, ref = doc.xref_get_key(xref, "ToUnicode")
        # agar mila to
        if kind == "xref":
            # us stream ko hamare naye CMap se badal dena
            doc.update_stream(int(ref.split()[0]), cmap.encode("ascii"))


# saare pages se ek searchable PDF banana (photo + invisible text)
def searchable_pdf(pages: List[PdfPage], title: str = "HarfScan", show_text: bool = False) -> bytes:
    """The pages as one searchable PDF: the scan, with the text invisibly on
    top. ``show_text`` draws the text visibly (to check where it lies)."""
    # PyMuPDF load karna
    import pymupdf
    # Naskh font kholna
    font = pymupdf.Font(fontfile=str(FONT_FILE))
    # naya khaali PDF document
    doc = pymupdf.open()
    # har page ke liye
    for p in pages:
        # photo aur boxes ko seedha karna
        image, lines, area = _upright(p.image, p.lines, p.area, p.rotation)
        # seedhi photo ki unchai aur chaudai
        h, w = image.shape[:2]
        # pixels ko PDF points mein badalne ka scale
        scale = PDF_PAGE_WIDTH / w
        # naya PDF page, photo ke tanasub (ratio) ke mutabiq
        page = doc.new_page(width=PDF_PAGE_WIDTH, height=h * scale)

        # photo ko max 2000 px tak chhota karne ka scale
        s = min(1.0, PDF_IMAGE_MAX_SIDE / max(h, w))
        # zaroorat ho to photo chhoti karna (INTER_AREA = achhi quality)
        small = image if s == 1.0 else cv2.resize(image, (int(w * s), int(h * s)),
                                                   interpolation=cv2.INTER_AREA)
        # photo ko JPEG bytes mein badalna
        ok, jpg = cv2.imencode(".jpg", small, [cv2.IMWRITE_JPEG_QUALITY, PDF_JPEG_QUALITY])
        # photo ko poore page par lagana
        page.insert_image(page.rect, stream=jpg.tobytes())

        # har line ka text aur jagah
        for text, x1, y1, x2, y2 in _place_lines(lines, w, h, area):
            # line ka box PDF points mein
            rect = pymupdf.Rect(x1 * scale, y1 * scale, x2 * scale, y2 * scale)
            # line likhna (show_text na ho to invisible)
            _write_line(page, font, text, rect, render_mode=0 if show_text else 3)
    # font ka ToUnicode map theek karna
    _fix_to_unicode(doc, font)
    # PDF ki metadata: title, banane wala
    doc.set_metadata({"title": title, "producer": "HarfScan", "creator": "HarfScan"})
    # PDF ko bytes mein (chhota karke) wapas dena
    return doc.tobytes(garbage=3, deflate=True)
