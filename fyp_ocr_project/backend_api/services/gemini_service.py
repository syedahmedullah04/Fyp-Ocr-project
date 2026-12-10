"""
services/gemini_service.py
==========================

Every call to the Gemini API is in this file; the rest of the server only
uses the functions at the bottom:

* correct_extracted_text(raw_text, image_bgr) - the final step of the OCR
  pipeline: the original page photo + the rough draft of the local OCR
  (UTRNet / EasyOCR) go to a Gemini Flash vision model, which fixes spelling
  and ligature errors and returns the page as structure (blocks / lines /
  boxes) matching the visual layout.
* correct_lines(lines, boxes, image_bgr) - line by line (Urdu and Arabic):
  each box's rough text + its place on the photo -> corrected text; the boxes
  and layout stay the local ones.
* correct_selected_text(raw_text, image_bgr) - the same for a part of a page
  the user selected in the app; returns Markdown.
* summarize_text(text) - Khulasa: a short Urdu summary of a page or book.

Requests go to the first Gemini model in GEMINI_MODELS that answers; a model
that is busy, out of quota or gives a bad answer hands over to the next one.
Needs GEMINI_API_KEY (backend_api/.env); without it is_available() is False
and the pipeline returns the uncorrected draft.
"""

from __future__ import annotations

import json
import logging
import os
import queue
import re
import threading
import time
from typing import Dict, List, Optional, Sequence, Tuple

import cv2
import numpy as np

logger = logging.getLogger(__name__)

# --------------------------------------------------------------------------- #
# Configuration (override with environment variables / backend_api/.env)
# --------------------------------------------------------------------------- #
GEMINI_CORRECTION = os.getenv("GEMINI_CORRECTION", "1") != "0"
GEMINI_MODELS = [m.strip() for m in os.getenv(
    "GEMINI_MODELS", "gemini-3.8-flash,gemini-3.7-flash,gemini-3.6-flash,"
                     "gemini-3.5-flash,gemini-3-flash-preview,"
                     # Last resort (own daily quota, ~5 s, follow the layout
                     # less strictly): better than the uncorrected draft.
                     "gemini-flash-lite-latest,gemini-3.5-flash-lite,gemini-3.1-flash-lite"
                     ).split(",") if m.strip()]
GEMINI_MAX_SIDE = int(os.getenv("GEMINI_MAX_SIDE", "2000"))
# Smaller photos are enlarged to this long side before they are sent.
GEMINI_MIN_SIDE = int(os.getenv("GEMINI_MIN_SIDE", "1600"))
GEMINI_TIMEOUT = float(os.getenv("GEMINI_TIMEOUT", "60"))  # seconds for the whole page
GEMINI_HEDGE_AFTER = float(os.getenv("GEMINI_HEDGE_AFTER", "5"))
GEMINI_ROUNDS = int(os.getenv("GEMINI_ROUNDS", "3"))
# Seconds still given to a model that has not answered when the others all
# said HTTP 503 (Google overloaded); then the caller's fallback takes over.
GEMINI_OVERLOAD_WAIT = float(os.getenv("GEMINI_OVERLOAD_WAIT", "15"))
GEMINI_THINKING = os.getenv("GEMINI_THINKING", "low")

KHULASA_PROMPT = (
    "You are an assistant for historical Arabic/Urdu literature. Read the provided text and "
    "produce a concise 3-4 bullet-point summary ('Khulasa') in clear, modern Urdu. Return only "
    "the summary.")
# Longest text sent for a summary (characters); a whole book is cut here.
KHULASA_MAX_CHARS = 30000

_ARABIC_SCRIPT_RE = re.compile(r"[؀-ۿݐ-ݿﭐ-﷿ﹰ-﻿]")
# Letters of other scripts (Devanagari, Bengali, ..., Thai) that a weak model
# sometimes mixes into an Urdu word: such an answer is not used.
_FOREIGN_SCRIPT_RE = re.compile(r"[ऀ-෿฀-๿]")
_HTML_TAG_RE = re.compile(r"</?(?:u|b|i|em|strong|span|sup|sub|small|big|font|mark|br)(?![a-z])[^>]*>",
                          re.I)
_FENCE_RE = re.compile(r"^\s*```[a-zA-Z]*\s*\n(.*?)\n\s*```\s*$", re.S)


# Letters only, in one spelling (Arabic / Urdu letter forms, no harakat), for
# comparing a rough OCR line with a corrected one.
_NOT_LETTER_RE = re.compile(r"[^ء-غف-يٱ-ۓۺ-ۿ]")
_SAME_LETTER = str.maketrans({"ي": "ی", "ى": "ی", "ے": "ی",
                              "ك": "ک", "ة": "ہ", "ه": "ہ",
                              "ھ": "ہ", "أ": "ا", "إ": "ا",
                              "آ": "ا", "ٱ": "ا", "ؤ": "و"})
# A corrected text replaces a box's rough text only if they are at least this
# alike (a rough line vs. the same printed line: ~0.7-0.97 on real pages; the
# next / another line: up to ~0.45, as Urdu lines share many short words).
MATCH_MIN_SIMILARITY = float(os.getenv("MATCH_MIN_SIMILARITY", "0.55"))


def _letters(text: str) -> str:
    return _NOT_LETTER_RE.sub("", text).translate(_SAME_LETTER)


def text_similarity(a: str, b: str) -> float:
    """0..1: how alike two lines are, by their letters only."""
    from difflib import SequenceMatcher
    a, b = _letters(a), _letters(b)
    if not a or not b:
        return 0.0
    return SequenceMatcher(None, a, b, autojunk=False).ratio()


def match_corrections(rough: List[str], corrected: List[str]) -> List[str]:
    """Gives each rough line (in reading order) the corrected line it
    resembles most, keeping the order of both lists (sequence alignment, best
    total similarity). A rough line with no corrected line at least
    MATCH_MIN_SIMILARITY alike keeps its rough text, so a text can never land
    in another line's box."""
    n, m = len(rough), len(corrected)
    sim = [[text_similarity(r, c) for c in corrected] for r in rough]
    # best[i][j]: best total for rough[i:] and corrected[j:]
    best = [[0.0] * (m + 1) for _ in range(n + 1)]
    for i in range(n - 1, -1, -1):
        for j in range(m - 1, -1, -1):
            take = sim[i][j] + best[i + 1][j + 1] if sim[i][j] >= MATCH_MIN_SIMILARITY else -1.0
            best[i][j] = max(take, best[i + 1][j], best[i][j + 1])
    out, i, j = list(rough), 0, 0
    while i < n and j < m:
        if sim[i][j] >= MATCH_MIN_SIMILARITY and best[i][j] == sim[i][j] + best[i + 1][j + 1]:
            out[i] = " ".join(corrected[j].split()) or rough[i]
            i, j = i + 1, j + 1
        elif best[i][j] == best[i + 1][j]:
            i += 1
        else:
            j += 1
    return out


def hard_line_breaks(md: str) -> str:
    """Markdown joins consecutive lines into one paragraph; the book's line
    breaks are kept by ending every text line that is followed by another
    text line with two spaces (a hard break). Headings, list items, tables
    and blank lines are left as they are."""
    lines = md.split("\n")

    def plain(line: str) -> bool:
        t = line.strip()
        return bool(t) and not t.startswith(("#", "-", "*", "+", "|", ">")) and not re.match(r"\d+[.)]\s", t)

    out = []
    for i, line in enumerate(lines):
        nxt = lines[i + 1] if i + 1 < len(lines) else ""
        if plain(line) and plain(nxt) and not line.endswith("  "):
            line = line.rstrip() + "  "
        out.append(line)
    return "\n".join(out)


class GeminiClient:
    """Talks to the Gemini Flash models.

    Correction: the ORIGINAL full page image and the rough draft from the
    local OCR go to a vision model in a single request; it fixes spelling /
    ligature errors and returns the page as Markdown matching the visual
    layout. Summary: the Khulasa of a text (text only, no image).

    The free tier allows ~20 requests per day per model, so the next model
    in ``GEMINI_MODELS`` takes over when one is exhausted or overloaded.
    Failures raise; the pipeline then returns the uncorrected draft.
    """

    URL = "https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent"
    # The system prompt exactly as specified for the project.
    SYSTEM_PROMPT = (
        "You are an expert document reconstruction AI. I am providing you with the original "
        "image of a book page and the rough text extracted by local OCR models. Visually "
        "inspect the original image, compare it with the rough text, and fix ALL spelling and "
        "ligature errors. Finally, format the output in perfect 'Markdown' format to exactly "
        "match the visual layout of the original image (use markdown lists for bullet points, "
        "markdown headers for titles, and exact line breaks). Return ONLY the corrected, "
        "perfectly formatted Markdown string.")
    # Added to the request (not the system prompt): marks that must be kept.
    MARKS = (
        "Line breaks: the rough text has ONE line per printed line of the page. Keep exactly "
        "these line breaks - every printed line is its own line in your Markdown; never join "
        "lines into a paragraph and never split a line. Separate paragraphs / sections with "
        "a blank line, as on the page.\n"
        "Keep every mark that is printed on the page, exactly where it stands: the end-of-ayah "
        "sign after every Quranic verse written as \u06dd followed by the verse number in the "
        "same digits as printed (e.g. \u06dd\u0669, \u06dd\u06f1\u06f2), the ruku sign \u0639, waqf "
        "marks (\u0637 \u062c \u0645 \u0644\u0627 \u06da \u06d6 \u06d7), inverted commas and quotation "
        "marks (\u201c \u201d \u2018 \u2019 \u00ab \u00bb), brackets ( ) \ufd3e \ufd3f, footnote markers, "
        "the page number, harakat as printed and all punctuation (\u060c \u061b \u061f \u06d4).")

    # The corrected page comes back as structure (the server builds the
    # Markdown from it), so the boxes, the text and the format the app shows
    # all come from the same answer.
    LAYOUT = (
        "Return the corrected page in the JSON structure of the response schema (the "
        "server turns it into Markdown): blocks in reading order (top to bottom; when "
        "regions sit side by side, the right-hand one first). Block type: Title (a heading), "
        "Text (paragraph), List (bulleted or numbered items), Table. Each row is ONE printed "
        "line - exactly the line breaks of the page. In Text / Title / List blocks a row has "
        "one cell for the whole line; in Table blocks one cell per column, column 0 = the "
        "RIGHT-most column. For every cell give box_2d = [ymin, xmin, ymax, xmax] on a "
        "0-1000 scale of this image, tight around that text, and the corrected text. If a "
        "line starts with a bullet symbol set is_bullet true and leave the symbol out. "
        "Include headers, page numbers and every line.")
    SCHEMA = {"type": "OBJECT", "properties": {"blocks": {"type": "ARRAY", "items": {
        "type": "OBJECT", "properties": {
            "type": {"type": "STRING", "enum": ["Title", "Text", "List", "Table"]},
            "rows": {"type": "ARRAY", "items": {"type": "OBJECT", "properties": {
                "is_bullet": {"type": "BOOLEAN"},
                "cells": {"type": "ARRAY", "items": {"type": "OBJECT", "properties": {
                    "column": {"type": "INTEGER"},
                    "box_2d": {"type": "ARRAY", "items": {"type": "INTEGER"}},
                    "text": {"type": "STRING"}},
                    "required": ["box_2d", "text"]}}},
                "required": ["cells"]}}},
        "required": ["type", "rows"]}}}, "required": ["blocks"]}

    def __init__(self, api_key: str, models: Sequence[str] = tuple(GEMINI_MODELS)):
        import requests
        self.api_key = api_key
        self.models = list(models)
        # Models whose line boxes are exact enough to rebuild a page from.
        self.page_models = [m for m in self.models if "lite" not in m] or self.models
        self.last_model = ""                       # model that answered last
        self._resting: Dict[str, float] = {}      # model -> time its quota is back
        self._http = requests.Session()
        logger.info("Gemini correction enabled: %s", ", ".join(self.models))

    @classmethod
    def from_env(cls) -> Optional["GeminiClient"]:
        key = os.getenv("GEMINI_API_KEY", "").strip()
        if not key or not GEMINI_CORRECTION:
            logger.info("Gemini correction disabled (no GEMINI_API_KEY or GEMINI_CORRECTION=0)")
            return None
        return cls(key)

    @staticmethod
    def _image_part(image_bgr: np.ndarray) -> dict:
        """The photo as JPEG: big photos reduced to GEMINI_MAX_SIDE, small
        ones (e.g. sent via WhatsApp) enlarged to GEMINI_MIN_SIDE so tiny
        marks - ayah numbers in their circles, waqf signs, quotes - stay
        legible."""
        import base64
        h, w = image_bgr.shape[:2]
        long_side = float(max(h, w))
        s = min(1.0, GEMINI_MAX_SIDE / long_side)
        if long_side < GEMINI_MIN_SIDE:
            s = GEMINI_MIN_SIDE / long_side
        send = image_bgr if s == 1.0 else cv2.resize(
            image_bgr, (max(1, int(w * s)), max(1, int(h * s))),
            interpolation=cv2.INTER_AREA if s < 1.0 else cv2.INTER_CUBIC)
        ok, buf = cv2.imencode(".jpg", send, [cv2.IMWRITE_JPEG_QUALITY, 92])
        return {"inline_data": {"mime_type": "image/jpeg",
                                "data": base64.b64encode(buf.tobytes()).decode("ascii")}}

    def correct(self, image_bgr: np.ndarray, rough_text: str, part: bool = False) -> str:
        """Corrected page as Markdown (with the book's line breaks).

        ``part``: the rough text is only a part of the page the user
        selected; only that part is returned."""
        selection = ("IMPORTANT: the rough text below is only a PART of the page that the user "
                     "selected. Find that part in the image and return ONLY that part, "
                     "corrected - nothing else from the page.\n\n") if part else ""
        body = {
            "systemInstruction": {"parts": [{"text": self.SYSTEM_PROMPT}]},
            "contents": [{"role": "user", "parts": [
                self._image_part(image_bgr),
                {"text": selection + "Rough text extracted by the local OCR models (top to bottom, each "
                         "line right to left):\n\n" + (rough_text.strip() or "(nothing found)")
                         + "\n\n" + self.MARKS},
            ]}],
            "generationConfig": {
                "temperature": 0,
                "mediaResolution": "MEDIA_RESOLUTION_HIGH",
                "thinkingConfig": {"thinkingLevel": GEMINI_THINKING},
            },
        }
        return hard_line_breaks(self._post(body, self._parse_markdown))

    def correct_page(self, image_bgr: np.ndarray, rough_text: str) -> dict:
        """The corrected page as structure: blocks / rows (= printed lines) /
        cells with box_2d (0-1000) and corrected text."""
        body = {
            "systemInstruction": {"parts": [{"text": self.SYSTEM_PROMPT}]},
            "contents": [{"role": "user", "parts": [
                self._image_part(image_bgr),
                {"text": "Rough text extracted by the local OCR models (top to bottom, each "
                         "line right to left):\n\n" + (rough_text.strip() or "(nothing found)")
                         + "\n\n" + self.MARKS + "\n" + self.LAYOUT},
            ]}],
            "generationConfig": {
                "temperature": 0,
                "responseMimeType": "application/json",
                "responseSchema": self.SCHEMA,
                "mediaResolution": "MEDIA_RESOLUTION_HIGH",
                "thinkingConfig": {"thinkingLevel": GEMINI_THINKING},
            },
        }
        # Only the full Flash models: the lite ones place the line boxes up to
        # half a line off (tested on real pages); without a full model the
        # pipeline keeps the local boxes and corrects the text line by line.
        return self._post(body, self._parse_page, models=self.page_models)

    # Line-by-line correction: the boxes (and the page layout) are the local
    # detector's; every box's rough text goes to the model, numbered and with
    # its box, and comes back corrected under the same number.
    LINES = (
        "The numbered lines below are the text boxes of this page found by the local OCR "
        "(each a printed line, part of a line or a table cell), with the text the local "
        "models read in each (Urdu in Nastaliq, or Arabic e.g. Quran verses with harakat; "
        "each line right to left). Each is given with box_2d = [ymin, xmin, ymax, xmax] on a "
        "0-1000 scale of this image: where that text is printed.\n"
        "For every numbered line, read the printed text INSIDE ITS BOX and return it "
        "corrected: fix ALL spelling, ligature and harakat errors so it matches what is "
        "printed there exactly, in the same language and script (never translate). Use the "
        "box, not the order. Never add text that is not in the box, never move text from one "
        "id to another, never join or split lines. Return every id given, with the same id.\n")
    LINE_MARKS = (
        "Keep every mark that is printed in the box, exactly where it stands: the end-of-ayah "
        "sign written as ۝ followed by the verse number in the same digits as printed "
        "(e.g. ۝٩), waqf marks (ط ج م لا ۚ ۖ ۗ), "
        "inverted commas and quotation marks (“ ” ‘ ’ « »), brackets "
        "( ) ﴾ ﴿, footnote markers, harakat as printed and all punctuation "
        "(، ؛ ؟ ۔).\n"
        "Return JSON in the response schema: {\"lines\": [{\"id\": <id>, \"text\": "
        "<corrected text>}]}.")
    LINES_SCHEMA = {"type": "OBJECT", "properties": {"lines": {"type": "ARRAY", "items": {
        "type": "OBJECT", "properties": {"id": {"type": "INTEGER"}, "text": {"type": "STRING"}},
        "required": ["id", "text"]}}}, "required": ["lines"]}

    def correct_lines(self, image_bgr: np.ndarray, lines: Sequence[str],
                      boxes: Sequence[Sequence[int]]) -> List[str]:
        """The rough ``lines`` corrected, in the same order; a line the model
        leaves out keeps its rough text. ``boxes``: where each line is,
        [x1, y1, x2, y2] in pixels of ``image_bgr``."""
        h, w = image_bgr.shape[:2]

        def box_2d(b) -> str:
            x1, y1, x2, y2 = b
            return (f"[{y1 * 1000 // h}, {x1 * 1000 // w}, "
                    f"{-(-y2 * 1000 // h)}, {-(-x2 * 1000 // w)}]")

        numbered = "\n".join(f"{i} {box_2d(box)}: {line.strip()}"
                             for i, (line, box) in enumerate(zip(lines, boxes), 1))
        body = {
            "systemInstruction": {"parts": [{"text": self.SYSTEM_PROMPT}]},
            "contents": [{"role": "user", "parts": [
                self._image_part(image_bgr),
                {"text": self.LINES + "\n" + numbered + "\n\n" + self.LINE_MARKS},
            ]}],
            "generationConfig": {
                "temperature": 0,
                "responseMimeType": "application/json",
                "responseSchema": self.LINES_SCHEMA,
                "mediaResolution": "MEDIA_RESOLUTION_HIGH",
                "thinkingConfig": {"thinkingLevel": GEMINI_THINKING},
            },
        }
        fixed = self._post(body, self._parse_lines)
        # The model sometimes hands the texts out by order instead of by box
        # (e.g. when the detector cut a line into pieces), which would shift
        # every following line. So each answer is matched to the box whose
        # rough text it resembles, not taken by its id.
        return match_corrections(list(lines), [fixed[i] for i in sorted(fixed)])

    @staticmethod
    def _parse_lines(data: dict) -> Dict[int, str]:
        """{id: corrected text} of a reply; raises if it is cut off, not valid
        JSON or has no Urdu/Arabic text (that model's answer is then not used)."""
        cand = data["candidates"][0]
        reason = cand.get("finishReason", "STOP")
        if reason != "STOP":
            raise RuntimeError(f"answer incomplete ({reason})")
        answer = "".join(p.get("text", "") for p in cand["content"].get("parts", [])
                         if not p.get("thought"))
        lines = json.loads(answer).get("lines")
        if not isinstance(lines, list):
            raise RuntimeError("answer has no lines")
        fixed = {}
        for line in lines:
            try:
                text = str(line["text"])
                if _ARABIC_SCRIPT_RE.search(text):
                    fixed[int(line["id"])] = text
            except (KeyError, TypeError, ValueError):
                continue
        if not fixed:
            raise RuntimeError("answer has no Urdu/Arabic text")
        if _FOREIGN_SCRIPT_RE.search(answer):
            raise RuntimeError("answer has letters of another script")
        return fixed

    def summarize(self, text: str) -> str:
        """Khulasa of ``text`` as Markdown bullets (same fallback across models)."""
        text = text.strip()[:KHULASA_MAX_CHARS]
        body = {
            "systemInstruction": {"parts": [{"text": KHULASA_PROMPT}]},
            "contents": [{"role": "user", "parts": [{"text": text}]}],
            "generationConfig": {"temperature": 0.2, "thinkingConfig": {"thinkingLevel": "low"}},
        }
        # _parse_markdown also rejects cut-off answers and answers that are not
        # in Urdu/Arabic script, so the next model takes over.
        return self._post(body, self._parse_markdown)

    @staticmethod
    def _parse_page(data: dict) -> dict:
        """The page JSON of a reply; raises if it is cut off, not valid JSON
        or has no Urdu/Arabic text (that model's answer is then not used)."""
        cand = data["candidates"][0]
        reason = cand.get("finishReason", "STOP")
        if reason != "STOP":
            raise RuntimeError(f"answer incomplete ({reason})")
        answer = "".join(p.get("text", "") for p in cand["content"].get("parts", [])
                         if not p.get("thought"))
        page = json.loads(answer)
        if not isinstance(page, dict) or not isinstance(page.get("blocks"), list):
            raise RuntimeError("answer has no blocks")
        if not _ARABIC_SCRIPT_RE.search(answer):
            raise RuntimeError("answer has no Urdu/Arabic text")
        if _FOREIGN_SCRIPT_RE.search(answer):
            raise RuntimeError("answer has letters of another script")
        return page

    @staticmethod
    def _parse_markdown(data: dict) -> str:
        """The Markdown of a reply; raises if it is cut off, empty or not
        Urdu/Arabic text (that model's answer is then not used)."""
        cand = data["candidates"][0]
        reason = cand.get("finishReason", "STOP")
        if reason != "STOP":
            raise RuntimeError(f"answer incomplete ({reason})")
        md = "".join(p.get("text", "") for p in cand["content"].get("parts", [])
                     if not p.get("thought")).strip()
        fenced = _FENCE_RE.match(md)
        if fenced:
            md = fenced.group(1).strip()
        # HTML tags (e.g. <u> for underlined words) are not Markdown and would
        # show as raw text; invisible direction marks are dropped too.
        md = _HTML_TAG_RE.sub("", md)
        md = re.sub(r"^[‎‏؜]+", "", md, flags=re.M)
        if not _ARABIC_SCRIPT_RE.search(md):
            raise RuntimeError("answer has no Urdu/Arabic text")
        return md

    def _post(self, body: dict, parse, models: Optional[Sequence[str]] = None):
        """Sends the request and returns ``parse(reply)`` of the first good answer.
        ``models``: the models to try (default: all, in GEMINI_MODELS order).

        Speed: Google's Flash models are often overloaded, so a request is not
        retried after a pause. A model that fails (busy, quota, bad answer)
        hands over to the next model at once, and a model that has not
        answered after GEMINI_HEDGE_AFTER seconds gets the next model as a
        parallel backup - whichever answers first is used.
        """
        deadline = time.time() + GEMINI_TIMEOUT
        errors: List[str] = []
        tried = list(models) if models else None
        # Overloaded models often answer a few seconds later: go round the
        # models again (until the deadline) before giving up.
        for round_no in range(GEMINI_ROUNDS):
            models = [m for m in (tried or self.models) if self._resting.get(m, 0) <= time.time()]
            if not models:
                break                                  # daily quota used up everywhere
            if round_no:
                time.sleep(1.5)
            if time.time() + 5 > deadline:
                break
            before = len(errors)
            try:
                return self._post_round(models, body, parse, deadline, errors)
            except RuntimeError:
                failed = errors[before:]
                if len(failed) >= max(2, len(models) - 1) and all("HTTP 503" in e for e in failed):
                    break                          # all overloaded: another round won't help
                continue
        if errors:
            raise RuntimeError("no Gemini model gave a usable answer (" + "; ".join(errors[-5:]) + ")")
        if any(self._resting.get(m, 0) <= time.time() for m in (tried or self.models)):
            raise RuntimeError(f"no Gemini answer within {GEMINI_TIMEOUT:.0f} s (models busy or no internet)")
        raise RuntimeError("no Gemini model available (daily quota used up)")

    def _post_round(self, models: List[str], body: dict, parse, deadline: float,
                    errors: List[str]):
        """One pass over ``models`` (hedged, see :meth:`_post`)."""
        replies: "queue.Queue[Tuple[str, object, Optional[Exception]]]" = queue.Queue()

        def call(model: str) -> None:
            try:
                replies.put((model, parse(self._call(model, body)), None))
            except Exception as exc:  # reported to the waiting loop
                replies.put((model, None, exc))

        started, pending = 0, 0

        def start_next() -> bool:
            nonlocal started, pending
            if started >= len(models):
                return False
            threading.Thread(target=call, args=(models[started],), daemon=True).start()
            started += 1
            pending += 1
            return True

        start_next()
        overloaded = 0                             # models that said HTTP 503 in this pass
        while pending:
            # Google overloaded: every other model said 503, so the one still
            # "thinking" is most likely stuck too - wait for it only briefly.
            if overloaded >= 2 and started >= len(models):
                deadline = min(deadline, time.time() + GEMINI_OVERLOAD_WAIT)
            wait = min(GEMINI_HEDGE_AFTER, deadline - time.time())
            if wait <= 0:
                break
            try:
                model, result, error = replies.get(timeout=wait)
            except queue.Empty:
                start_next()                       # slow answer: start a backup model
                continue
            pending -= 1
            if error is None:
                self.last_model = model
                return result
            errors.append(f"{model}: {str(error)[:80]}")
            overloaded += "HTTP 503" in str(error)
            if not pending:
                start_next()                       # failed: next model right away
        raise RuntimeError("round failed")

    def _call(self, model: str, body: dict) -> dict:
        """One request to one model; raises on any non-200 reply."""
        resp = self._http.post(self.URL.format(model=model), json=body, timeout=GEMINI_TIMEOUT,
                               headers={"x-goog-api-key": self.api_key})
        if resp.status_code == 200:
            return resp.json()
        if resp.status_code == 429:
            wait = self._retry_delay(resp)
            if "PerDay" in resp.text or wait > 60:
                self._resting[model] = time.time() + max(wait, 600)
                logger.warning("Gemini %s: daily free quota used up", model)
        raise RuntimeError(f"HTTP {resp.status_code}")

    @staticmethod
    def _retry_delay(resp) -> float:
        """Seconds Google asks us to wait (RetryInfo.retryDelay), 0 if unknown."""
        try:
            for d in resp.json()["error"].get("details", []):
                if "retryDelay" in d:
                    return float(str(d["retryDelay"]).rstrip("s"))
        except Exception:
            pass
        return 0.0


# --------------------------------------------------------------------------- #
# Service functions used by the rest of the server
# --------------------------------------------------------------------------- #
_client: Optional[GeminiClient] = None
_client_loaded = False
_client_lock = threading.Lock()


def _get_client() -> GeminiClient:
    if not is_available():
        raise RuntimeError("Gemini is not available (no GEMINI_API_KEY or GEMINI_CORRECTION=0)")
    return _client


def is_available() -> bool:
    """True if GEMINI_API_KEY is set (and GEMINI_CORRECTION is not 0). The
    client is made on the first call, after main.py has loaded .env."""
    global _client, _client_loaded
    with _client_lock:
        if not _client_loaded:
            _client = GeminiClient.from_env()
            _client_loaded = True
    return _client is not None


def last_model() -> str:
    """The Gemini model that answered the last request ("" before the first)."""
    return _client.last_model if _client is not None else ""


def correct_extracted_text(raw_text: str, image_bgr: np.ndarray) -> dict:
    """OCR post-correction of a whole page: the rough draft of the local OCR
    + the original photo -> the corrected page as structure (blocks / rows
    = printed lines / cells with box_2d on a 0-1000 scale and the text)."""
    return _get_client().correct_page(image_bgr, raw_text)


def correct_lines(lines: Sequence[str], boxes: Sequence[Sequence[int]],
                  image_bgr: np.ndarray) -> List[str]:
    """OCR post-correction line by line (Urdu and Arabic): the text the local
    models read in each box (boxes in pixels of ``image_bgr``) + the page
    photo -> the same lines corrected, in the same order. The boxes and the
    layout stay the local ones."""
    return _get_client().correct_lines(image_bgr, lines, boxes)


def correct_selected_text(raw_text: str, image_bgr: np.ndarray) -> str:
    """OCR post-correction of a part of the page the user selected: only
    that part comes back, corrected, as Markdown."""
    return _get_client().correct(image_bgr, raw_text, part=True)


def summarize_text(text: str) -> str:
    """Khulasa: a 3-4 bullet summary of ``text`` in Urdu, as Markdown."""
    return _get_client().summarize(text)
