import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend_app/export_service.dart';

const _pages = [
  ExportPage('=== Page 1 ===', 'پاکستان ایک خوبصورت ملک ہے\n\n• العلم نور\nنام\tعمر'),
  ExportPage('=== Page 2 ===', 'A & B <test>'),
];

void main() {
  test('DOCX contains every page header and escaped RTL text', () {
    final bytes = buildBookDocx(_pages);
    final archive = ZipDecoder().decodeBytes(bytes);
    expect(archive.findFile('[Content_Types].xml'), isNotNull);
    expect(archive.findFile('_rels/.rels'), isNotNull);
    final xml = utf8.decode(archive.findFile('word/document.xml')!.content as List<int>);
    expect(xml, contains('=== Page 1 ==='));
    expect(xml, contains('=== Page 2 ==='));
    expect(xml, contains('پاکستان ایک خوبصورت ملک ہے'));
    expect(xml, contains('نام   |   عمر')); // TAB -> column separator
    expect(xml, contains('A &amp; B &lt;test&gt;'));
    expect(xml, contains('<w:bidi/>'));
    expect('<w:br w:type="page"/>'.allMatches(xml).length, 1);
  });

  // Like rootBundle.load() on a phone: the font is a view at a non-zero
  // offset inside a larger buffer (used to throw RangeError on export).
  ByteData fontView(String name) {
    final bytes = File('assets/fonts/$name').readAsBytesSync();
    final padded = Uint8List(bytes.length + 64)..setRange(64, 64 + bytes.length, bytes);
    return ByteData.sublistView(padded, 64);
  }

  test('PDF is produced from real OCR pages with the bundled font', () async {
    final pages = [
      ..._pages,
      ExportPage('=== Page 3 ===', File('test/fixtures/real_page_urdu.txt').readAsStringSync()),
      ExportPage('=== Page 4 ===', File('test/fixtures/real_page_bullets.txt').readAsStringSync()),
    ];
    final pdf = await buildBookPdf(
      pages,
      regularFont: fontView('NotoNaskhArabic-Regular.ttf'),
      boldFont: fontView('NotoNaskhArabic-Bold.ttf'),
    );
    expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
    expect(pdf.length, greaterThan(1000));
  });

  // A book page like a real one: heading, Quran lines, Urdu lines, bullets, table.
  const md = '''## سورۃ آل عمران

مِنْ قَبْلُ هُدًى لِّلنَّاسِ وَاَنْزَلَ الْفُرْقَانَ  
اِنَّ اللّٰهَ لَا يَخْفٰى عَلَيْهِ شَيْءٌ ۝٥

اور اس نے وہ کسوٹی اتاری ہے (جو حق اور باطل کا فرق دکھانے والی ہے)۔  
اللہ بے پناہ طاقت کا مالک ہے & <سزا> دینے والا ہے۔

- پہلا نکتہ
- دوسرا نکتہ

| سَمِعَ | اس نے سنا |
| --- | --- |
| عَلِمَ | اس نے جانا |
''';
  final book = [
    ExportPage('1', '', blocks: ExportBlock.ofMarkdown(md)),
    ExportPage('2', File('test/fixtures/real_page_urdu.txt').readAsStringSync()),
  ];

  test('Word file embeds the Naskh font (obfuscated as Word expects)', () {
    final regular = fontView('NotoNaskhArabic-Regular.ttf');
    final bytes = buildBookDocx(book,
        title: 'تفسیر', regularFont: regular, boldFont: fontView('NotoNaskhArabic-Bold.ttf'));
    final zip = ZipDecoder().decodeBytes(bytes);
    String text(String name) => utf8.decode(zip.findFile(name)!.content as List<int>);
    final table = text('word/fontTable.xml');
    final key = RegExp(r'embedRegular r:id="rIdF1" w:fontKey="(\{[0-9A-F-]+\})"').firstMatch(table)![1]!;
    final stored = zip.findFile('word/fonts/font1.odttf')!.content as List<int>;
    // Obfuscating twice gives the font back.
    final back = obfuscateFont(ByteData.sublistView(Uint8List.fromList(stored)), key);
    expect(back, regular.buffer.asUint8List(regular.offsetInBytes, regular.lengthInBytes));
    expect(stored.take(32), isNot(back.take(32)));
    expect(text('[Content_Types].xml'), contains('obfuscatedFont'));
    expect(text('word/settings.xml'), contains('embedTrueTypeFonts'));
    expect(text('word/_rels/fontTable.xml.rels'), contains('fonts/font2.odttf'));
    final doc = text('word/document.xml');
    expect(doc, contains('تفسیر'));
    expect(doc, contains('سورۃ آل عمران'));
    expect(doc, contains('&amp; &lt;سزا&gt;'));
    expect(doc, contains('<w:tbl>'));
  });

  test('EPUB: mimetype first and stored, pages in order, right to left, font inside', () {
    final bytes = buildBookEpub(book,
        title: 'تفسیر & Notes',
        regularFont: fontView('NotoNaskhArabic-Regular.ttf'),
        boldFont: fontView('NotoNaskhArabic-Bold.ttf'));
    // The first file of the zip is "mimetype", not compressed.
    expect(String.fromCharCodes(bytes.sublist(30, 38)), 'mimetype');
    expect(String.fromCharCodes(bytes.sublist(38, 58)), 'application/epub+zip');
    final zip = ZipDecoder().decodeBytes(bytes);
    String text(String name) => utf8.decode(zip.findFile(name)!.content as List<int>);
    final opf = text('OEBPS/content.opf');
    expect(opf, contains('<spine page-progression-direction="rtl"><itemref idref="cover"/>'
        '<itemref idref="page-1"/><itemref idref="page-2"/>'));
    expect(opf, contains('<dc:language>ur</dc:language>'));
    final cover = text('OEBPS/cover.xhtml');
    expect(cover, contains('<h1>تفسیر &amp; Notes</h1>'));
    expect(cover, contains('HarfScan'));
    expect(opf, contains('<dc:title>تفسیر &amp; Notes</dc:title>'));
    expect(opf, contains('media-type="font/ttf"'));
    expect(zip.findFile('OEBPS/fonts/NotoNaskhArabic-Regular.ttf'), isNotNull);
    final page1 = text('OEBPS/page-1.xhtml');
    expect(page1, contains('dir="rtl"'));
    expect(page1, contains('lang="ur" xml:lang="ur" dir="rtl"'));
    expect(page1, contains('<h2 class="pageno">صفحہ 1</h2>')); // one chapter per page
    expect(page1, contains('<h3>سورۃ آل عمران</h3>'));
    expect(page1, contains('lang="ar"'));                       // Quran lines marked Arabic
    expect(page1, contains('<ul><li>پہلا نکتہ</li><li>دوسرا نکتہ</li></ul>'));
    expect(page1, contains('<td lang="ar" xml:lang="ar">سَمِعَ</td><td>اس نے سنا</td>'));
    expect(page1, contains('&amp; &lt;سزا&gt;'));
    expect(text('OEBPS/nav.xhtml'), contains('<a href="page-2.xhtml">صفحہ 2</a>'));

    // For checking in Word / an e-book checker: EXPORT_SAMPLES=<folder>.
    final out = Platform.environment['EXPORT_SAMPLES'];
    if (out != null) {
      File('$out/sample.epub').writeAsBytesSync(bytes);
      File('$out/sample.docx').writeAsBytesSync(buildBookDocx(book,
          title: 'تفسیر',
          regularFont: fontView('NotoNaskhArabic-Regular.ttf'),
          boldFont: fontView('NotoNaskhArabic-Bold.ttf')));
    }
  });
}
