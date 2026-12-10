import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend_app/api_service.dart';
import 'package:frontend_app/book_session.dart';
import 'package:frontend_app/export_service.dart';
import 'package:frontend_app/page_capture.dart';
import 'package:frontend_app/theme.dart';

// Lines of a real page (the Zul-Hijjah page of the test scans).
const _lines = [
  'ذی الحجہ کی تیسری اور آٹھویں تاریخ کو بعد نماز فجر یا ظہر',
  'عشرہ ذی الحجہ میں روزانہ باوضو کسی وقت بھی سورۃ فجر کا پڑھنا بہت افضل ہے۔',
  'أَشْهَدُ أَنْ لَا إِلٰهَ إِلَّا اللّٰهُ وَحْدَهُ لَا شَرِيْكَ لَهُ',
  'اسے بہشت کی بے شمار نعمتیں انشاء اللہ تعالیٰ عطا فرمائے گا۔',
  'وَلَمْ يَكُنْ لَّهُ كُفُوًا أَحَدٌ ۝۴',
];

void main() {
  setUpAll(() => harfUseGoogleFonts = false);
  testWidgets('PDF pages are rendered off-screen, not blank, numbered and searchable', (tester) async {
    Map<String, dynamic> cell(String t) => {'bbox': [0, 0, 1, 1], 'column': 0, 'text': t, 'language': 'urdu',
        'engine': 'Gemini', 'confidence': 99, 'candidates': {'urdu': {'text': t, 'confidence': 99}}};
    final result = OcrResult.fromJson({
      'image': {'width': 100, 'height': 100},
      'blocks': [
        {'id': 0, 'type': 'Title', 'bbox': [0, 0, 1, 1], 'columns': 1, 'language': 'urdu',
          'rows': [{'bbox': [0, 0, 1, 1], 'is_bullet': false, 'cells': [cell('نفل روزہ')]}]},
        {'id': 1, 'type': 'Text', 'bbox': [0, 0, 1, 1], 'columns': 1, 'language': 'urdu',
          'rows': [for (var i = 0; i < 60; i++) {'bbox': [0, 0, 1, 1], 'is_bullet': false, 'cells': [cell(_lines[i % _lines.length])]}]},
      ],
    });
    final book = BookSession(title: 'T')..addPage(result, '');
    List<List<PageSheet>>? sheets;
    Object? error;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => Scaffold(body: Center(
        child: ElevatedButton(
          onPressed: () async {
            try { sheets = await capturePages(context, book.pages); } catch (e) { error = e; }
          },
          child: const Text('go')))))));
    await tester.runAsync(() async {
      await tester.tap(find.text('go'));
      for (var i = 0; i < 50 && sheets == null && error == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    });
    expect(error, isNull); // capturePages throws BlankPageException for an empty page
    expect(sheets, hasLength(1));
    final pageSheets = sheets!.single;
    expect(pageSheets.length, greaterThan(1)); // 61 lines: more than one A4 sheet
    // every printed line is on exactly one sheet, inside its image
    final placed = [for (final s in pageSheets) ...s.lines];
    expect(placed.map((l) => l.text), ['نفل روزہ', for (var i = 0; i < 60; i++) _lines[i % _lines.length]]);
    for (final s in pageSheets) {
      for (final l in s.lines) {
        expect(l.top, greaterThanOrEqualTo(0));
        expect(l.bottom, lessThanOrEqualTo(s.height));
        expect(l.bottom, greaterThan(l.top));
      }
    }
    await tester.runAsync(() async {
      final font = File('assets/fonts/NotoNaskhArabic-Regular.ttf').readAsBytesSync();
      final pdf = await buildImagePdf(sheets!, textFont: ByteData.sublistView(font));
      expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
      // every A4 slice is embedded as an image (a PDF with only page numbers was the bug)
      final text = String.fromCharCodes(pdf);
      expect(RegExp('/SMask ').allMatches(text).length, pageSheets.length); // one per slice image
      // Saved for a look with a PDF viewer (search the text with Ctrl+F).
      File('${Directory.systemTemp.path}/harfscan_searchable_test.pdf').writeAsBytesSync(pdf);
    });
  });

  test('Lines are placed one per row of text, or by length over the text area', () {
    expect(placeLines(['الف', 'ب'], [(10, 40), (50, 80)]).map((l) => (l.text, l.top, l.bottom)),
        [('الف', 10.0, 40.0), ('ب', 50.0, 80.0)]);
    final spread = placeLines(['ایک لمبی سطر', 'دو'], [(0, 30), (40, 70), (80, 100)]);
    expect(spread.first.top, 0);
    expect(spread.last.bottom, 100);
    expect(spread.first.bottom, closeTo(100 * 12 / 14, 0.01)); // the long line gets more
    expect(placeLines([], [(0, 10)]), isEmpty);
  });

  test('Invisible text is in visual order: words and letters reversed, numbers kept', () {
    expect(visualWords('نفل روزہ'), ['ہزور', 'لفن']);
    expect(visualWords('ہے ۝۱۲'), ['۝۱۲', 'ےہ']);
    expect(visualWords('سورۃ 112 «الاخلاص»'), ['«صالخالا»', '112', 'ۃروس']);
    expect(visualWords('PDF کتاب'), ['باتک', 'PDF']);
  });
}
