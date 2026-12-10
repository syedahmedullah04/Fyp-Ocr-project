// E-books kept in the app (ebook_shelf.dart), read back for the in-app
// reader, and checked with EPUBCheck when it is available.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend_app/ebook_shelf.dart';
import 'package:frontend_app/ebooks_screen.dart';
import 'package:frontend_app/export_service.dart';
import 'package:frontend_app/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

ByteData _font(String name) => ByteData.sublistView(File('assets/fonts/$name').readAsBytesSync());

Uint8List _epub(List<ExportPage> pages, {String title = 'کتاب'}) => buildBookEpub(pages,
    title: title,
    regularFont: _font('NotoNaskhArabic-Regular.ttf'),
    boldFont: _font('NotoNaskhArabic-Bold.ttf'));

const _md = '''
## سورۃ الفاتحہ

بِسْمِ اللَّهِ الرَّحْمَٰنِ الرَّحِيمِ
یہ پہلی سطر ہے & <دوسری>

- پہلا نکتہ
- دوسرا نکتہ
''';

final _pages = [
  ExportPage('1', '', blocks: ExportBlock.ofMarkdown(_md)),
  ExportPage('2', 'دوسرے صفحے کی سطر\nایک اور سطر'),
];

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('harf_ebooks'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('Save, list (newest first, title / pages / size) and delete', () async {
    final shelf = EbookShelf(dir);
    expect(await shelf.list(), isEmpty);

    final bytes = _epub(_pages);
    final first = await shelf.save(bytes, name: 'Kitab', title: 'کتاب', pages: 2, language: 'ur');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final second = await shelf.save(bytes, name: 'Kitab', title: 'کتاب دوم', pages: 2, language: 'ur');
    expect(second.file.path, endsWith('Kitab (2).epub')); // never overwritten

    final list = await shelf.list();
    expect(list.map((b) => b.title), ['کتاب دوم', 'کتاب']);
    expect(list.first.pages, 2);
    expect(list.first.size, bytes.length);

    await shelf.delete(first);
    expect((await shelf.list()).map((b) => b.title), ['کتاب دوم']);
    expect(first.file.existsSync(), isFalse);
    expect(File('${first.file.path}.json').existsSync(), isFalse);
  });

  test('The reader gets the cover, then every page with its lines in order', () {
    final book = readBookEpub(_epub(_pages, title: 'تفسیر & نوٹس'));
    expect(book.title, 'تفسیر & نوٹس');
    expect(book.language, 'ur');
    expect(book.pages.length, 3);
    expect(book.pages.first.cover, isTrue);
    expect(book.pages[1].label, 'صفحہ 1');
    final lines = book.pages[1].lines;
    expect(lines.first.kind, 'title');
    expect(lines.first.text, 'سورۃ الفاتحہ');
    expect(lines.any((l) => l.arabic && l.text.startsWith('بِسْمِ')), isTrue); // Naskh line
    expect(lines.any((l) => l.text == 'یہ پہلی سطر ہے & <دوسری>'), isTrue); // unescaped
    expect(lines.where((l) => l.kind == 'bullet').map((l) => l.text), ['پہلا نکتہ', 'دوسرا نکتہ']);
    expect(book.pages[2].lines.map((l) => l.text), ['دوسرے صفحے کی سطر', 'ایک اور سطر']);
  });

  test('An Arabic book is marked "ar"', () {
    final arabic = [ExportPage('1', 'بِسْمِ اللَّهِ الرَّحْمَٰنِ الرَّحِيمِ\nالْحَمْدُ لِلَّهِ رَبِّ الْعَالَمِينَ')];
    expect(epubLanguage(arabic), 'ar');
    expect(readBookEpub(_epub(arabic)).language, 'ar');
    expect(epubLanguage(_pages), 'ur');
  });

  testWidgets('E-books screen: empty state, then Read opens the book reader', (tester) async {
    harfUseGoogleFonts = false;
    SharedPreferences.setMockInitialValues({});
    final shelf = EbookShelf(dir);
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
        await tester.pump();
      }
    }

    await tester.runAsync(() => tester.pumpWidget(MaterialApp(home: EbooksScreen(shelf: shelf))));
    await settle();
    expect(find.text('No e-books yet'), findsOneWidget);

    await tester.runAsync(() => shelf.save(_epub(_pages), name: 'Kitab', title: 'کتاب', pages: 2, language: 'ur'));
    await tester.runAsync(() => tester.pumpWidget(MaterialApp(home: EbooksScreen(shelf: shelf, key: UniqueKey()))));
    await settle();
    expect(find.text('کتاب'), findsOneWidget);
    expect(find.textContaining('2 pages'), findsOneWidget);
    expect(find.byTooltip('Share'), findsOneWidget);
    expect(find.byTooltip('Delete'), findsOneWidget);

    await tester.tap(find.text('Read'));
    await settle();
    expect(find.text('1 / 3'), findsOneWidget); // cover + 2 pages
    await tester.tap(find.byTooltip('Next page'));
    await settle();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('2 / 3'), findsOneWidget);
    expect(find.text('سورۃ الفاتحہ'), findsOneWidget);
    await tester.tap(find.byTooltip('Bigger text'));
    await tester.pump();
    await tester.tap(find.byTooltip('Contents'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('صفحہ 2'), findsWidgets);
  });

  // EPUBCHECK_JAR=<path to epubcheck.jar>: the e-book must have no errors.
  final jar = Platform.environment['EPUBCHECK_JAR'];
  test('EPUBCheck finds no errors', () async {
    final file = File('${dir.path}/check.epub')..writeAsBytesSync(_epub(_pages, title: 'تفسیر & Notes'));
    final r = await Process.run('java', ['-jar', jar!, file.path]);
    expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
    expect('${r.stdout}', contains('No errors or warnings detected'));
  }, skip: jar == null ? 'set EPUBCHECK_JAR to run EPUBCheck' : false);
}
