"""Unit tests for the searchable PDF (no network, no models).

Run from backend_api/:  venv\\Scripts\\python -m unittest test_book_tools -v
"""
import unittest

import numpy as np
import pymupdf

from book_tools import PdfLine, PdfPage, searchable_pdf, visual_words

URDU = "اللہ تعالیٰ کا ارشاد ہے"
# MuPDF (used by these tests) moves a word-final haraka to the next word;
# PDFium (Chrome, Android viewers) reads URDU back exactly.
URDU_PLAIN = "ذی الحجہ کی تیسری تاریخ"


class SearchablePdfTest(unittest.TestCase):
    @staticmethod
    def pdf(pages):
        return pymupdf.open(stream=searchable_pdf(pages), filetype="pdf")

    def test_scan_is_the_page_and_text_is_invisible(self):
        image = np.full((1000, 600, 3), 230, np.uint8)
        doc = self.pdf([PdfPage(image, [PdfLine(URDU, [50, 100, 550, 160])])])
        page = doc[0]
        self.assertAlmostEqual(page.rect.width / page.rect.height, 0.6, places=2)
        self.assertEqual(len(page.get_images()), 1)
        self.assertTrue(page.get_text().strip())
        # render mode 3 (invisible): rendering the page shows only the scan
        self.assertIn(b"3 Tr", b"".join(doc.xref_stream(x) or b"" for x in page.get_contents()))

    def test_text_comes_back_as_plain_letters(self):
        image = np.full((800, 600, 3), 255, np.uint8)
        doc = self.pdf([PdfPage(image, [PdfLine(URDU_PLAIN, [40, 100, 560, 150])])])
        text = doc[0].get_text()
        self.assertIn(URDU_PLAIN, text)               # base letters, not presentation forms
        self.assertFalse(any(0xFB50 <= ord(c) <= 0xFEFF for c in text))

    def test_every_photo_is_a_page_and_lines_without_boxes_are_spread(self):
        image = np.full((800, 600, 3), 255, np.uint8)
        doc = self.pdf([PdfPage(image, [PdfLine("پہلا صفحہ", [40, 100, 560, 150])]),
                        PdfPage(image, [PdfLine("دوسرا صفحہ"), PdfLine("تیسری سطر")])])
        self.assertEqual(len(doc), 2)
        lines = [l for b in doc[1].get_text("dict")["blocks"] for l in b.get("lines", [])]
        tops = sorted(l["bbox"][1] for l in lines)
        self.assertEqual(len(tops), 2)
        self.assertGreater(tops[1] - tops[0], 50)     # one band each, not on top of each other

    def test_lines_without_boxes_share_the_text_area(self):
        image = np.full((800, 600, 3), 255, np.uint8)
        doc = self.pdf([PdfPage(image, [PdfLine("پہلی سطر"), PdfLine("دوسری سطر")],
                                area=[300, 400, 600, 600])])
        scale = doc[0].rect.width / 600
        for b in doc[0].get_text("dict")["blocks"]:
            for l in b.get("lines", []):
                self.assertGreaterEqual(l["bbox"][1], 390 * scale)
                self.assertGreaterEqual(l["bbox"][0], 290 * scale)

    def test_rotated_page_is_turned_upright_with_its_boxes(self):
        image = np.zeros((600, 800, 3), np.uint8)     # landscape photo of a portrait page
        doc = self.pdf([PdfPage(image, [PdfLine(URDU_PLAIN, [100, 50, 160, 550])], rotation=90)])
        self.assertLess(doc[0].rect.width, doc[0].rect.height)
        self.assertIn(URDU_PLAIN, doc[0].get_text())

    def test_visual_order_keeps_brackets_and_numbers(self):
        self.assertEqual(visual_words("سورۃ 112 «الاخلاص»"),
                         ["«صالخالا»", "112", "ۃروس"])


if __name__ == "__main__":
    unittest.main()
