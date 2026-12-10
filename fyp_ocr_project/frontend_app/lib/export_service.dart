// export_service.dart
//
// Exports the compiled book (all pages, in order) as PDF, Word (.docx) or
// e-book (EPUB) and hands the file to the system share sheet (Files, Drive,
// WhatsApp ...). Word and EPUB carry the bundled Noto Naskh Arabic font (the
// PDF's font), so the text looks the same where that font is not installed.
//
// The builders are pure functions (bytes in, bytes out) so they can be unit
// tested without a device.

// UTF-8
import 'dart:convert' show utf8;
// File
import 'dart:io';
// math aur random
import 'dart:math' as math;
// byte lists
import 'dart:typed_data';

// zip banana/kholna
import 'package:archive/archive.dart';
// Android channel aur app ki files
import 'package:flutter/services.dart' show MethodChannel, rootBundle;
// debugPrint
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
// BuildContext
import 'package:flutter/widgets.dart' show BuildContext;
// app ka documents folder
import 'package:path_provider/path_provider.dart';
// PDF formats
import 'package:pdf/pdf.dart';
// PDF widgets
import 'package:pdf/widgets.dart' as pw;
// share
import 'package:share_plus/share_plus.dart';

// OcrResult models
import 'api_service.dart';
// books
import 'book_session.dart';
// page ki images
import 'page_capture.dart';
// Markdown helpers
import 'page_markdown.dart';

/// One printed line: its cells (one for text lines, one per column for
/// table rows, column 0 = right-most) and whether it is a bullet item.
// ExportRow: ek printed line
class ExportRow {
  // constructor
  const ExportRow(this.cells, {this.bullet = false});

  // cells
  final List<String> cells;
  // bullet?
  final bool bullet;
}

/// A layout block of the page: "Title", "Text", "List" or "Table".
// ExportBlock: page ka ek hissa (heading, text, list, table)
class ExportBlock {
  // constructor
  const ExportBlock(this.type, this.rows);

  /// The page's blocks with their lines, in reading order.
  // OCR nateeje se blocks
  static List<ExportBlock> ofResult(OcrResult result) => [
        // har block
        for (final b in result.blocks)
          // block
          ExportBlock(b.type, [
            // har row
            for (final r in b.rows)
              // text wali rows
              if (r.cells.any((c) => c.text.isNotEmpty))
                // table ho to columns, warna poori line
                ExportRow(b.isTable ? _tableCells(b, r) : [b.rowText(r)], bullet: r.isBullet),
          ]),
      ].where((b) => b.rows.isNotEmpty).toList();

  /// The blocks of page Markdown: '#' headings -> Title, '- ' items ->
  /// List (bullets), '|' rows -> Table, other lines -> Text; a blank line
  /// starts a new block.
  // Markdown se blocks
  static List<ExportBlock> ofMarkdown(String md) {
    // blocks
    final blocks = <ExportBlock>[];
    // abhi ki qisam
    var type = '';
    // abhi ki rows
    var rows = <ExportRow>[];
    // block mukammal karna
    void flush() {
      // rows hain to block jorna
      if (rows.isNotEmpty) blocks.add(ExportBlock(type, rows));
      // nayi rows
      rows = <ExportRow>[];
      // qisam reset
      type = '';
    }

    // har line
    for (final raw in md.split('\n')) {
      // saaf line
      final t = raw.trim();
      // khaali ya --- line
      if (t.isEmpty || RegExp(r'^(\*{3,}|-{3,}|_{3,})$').hasMatch(t)) {
        // block khatam
        flush();
        // agli line
        continue;
      }
      // line ki qisam
      final String kind;
      // line
      final ExportRow row;
      // heading
      if (t.startsWith('#')) {
        // Title
        kind = 'Title';
        // saada text
        row = ExportRow([markdownToPlain(t)]);
      // table row
      } else if (t.startsWith('|')) {
        // --- wali line chhodo
        if (RegExp(r'^\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?$').hasMatch(t)) continue; // header rule
        // Table
        kind = 'Table';
        // cells alag
        row = ExportRow(t
            .replaceAll(RegExp(r'^\||\|$'), '')
            .split('|')
            .map((c) => markdownToPlain(c.trim()))
            .toList());
      // bullet
      } else if (t.startsWith('- ') || t.startsWith('* ') || t.startsWith('+ ')) {
        // List
        kind = 'List';
        // bullet ke baad ka text
        row = ExportRow([markdownToPlain(t.substring(2))], bullet: true);
      // warna
      } else {
        // list ke andar ho to list, warna Text
        kind = type == 'List' ? 'List' : 'Text';
        // saada text
        row = ExportRow([markdownToPlain(t)]);
      }
      // qisam badli to naya block
      if (type.isNotEmpty && type != kind) flush();
      // qisam
      type = kind;
      // row jorna
      rows.add(row);
    }
    // aakhri block
    flush();
    // blocks
    return blocks;
  }

  // table row ke cells column ke hisaab se
  static List<String> _tableCells(OcrBlock block, OcrRow row) {
    // har column ki jagah
    final slots = List<String>.filled(block.columns < 1 ? 1 : block.columns, '');
    // har cell
    for (final c in row.cells) {
      // khaali ya bahar ka chhodo
      if (c.text.isEmpty || c.column >= slots.length) continue;
      // column mein jorna
      slots[c.column] = slots[c.column].isEmpty ? c.text : '${slots[c.column]} ${c.text}';
    }
    // cells
    return slots;
  }

  // qisam
  final String type;
  // rows
  final List<ExportRow> rows;

  // table hai?
  bool get isTable => type == 'Table';
}

/// One page as it is exported: "=== Page N ===" header + its content.
// ExportPage: export hone wala ek page
class ExportPage {
  // constructor
  const ExportPage(this.header, this.text, {this.blocks = const []});

  /// The page header in exports is just its number.
  // page se ExportPage
  factory ExportPage.of(BookPage page) =>
      // number aur text
      ExportPage('${page.number}', page.text,
          // edit ho to user ka Markdown
          blocks: page.isEdited
              ? ExportBlock.ofMarkdown(page.editedMarkdown!)
              : page.result.isCorrected
                  ? ExportBlock.ofMarkdown(page.result.markdown)
                  // warna OCR blocks
                  : ExportBlock.ofResult(page.result));

  // page number
  final String header;

  /// Page text: one printed line per text line, blank line between blocks,
  /// TAB between table columns, "• " bullets. Used when [blocks] is empty.
  // page ka text
  final String text;

  /// The page layout (headings, paragraphs, lists, tables) - exported with
  /// the same formatting as the printed page.
  // page ke blocks
  final List<ExportBlock> blocks;
}

/// Table columns are separated by TAB in the OCR text; shown as " | ".
// tab ko | se dikhana
String _displayLine(String line) => line.replaceAll('\t', '   |   ');

// --------------------------------------------------------------------------
// PDF
// --------------------------------------------------------------------------

/// Copies [data] into its own buffer starting at offset 0. On a phone,
/// rootBundle.load() returns a view into a larger buffer, and the pdf
/// package's TTF parser reads `data.buffer` ignoring `offsetInBytes`, which
/// threw a RangeError on export.
// font ko apne buffer mein copy (phone par RangeError se bachne ke liye)
ByteData _ownBuffer(ByteData data) => ByteData.sublistView(Uint8List.fromList(
    data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes)));

/// Builds the book PDF. [regularFont] / [boldFont] must cover Arabic-script
/// glyphs (Noto Naskh Arabic is bundled); the pdf package shapes Arabic and
/// Urdu letters and lays the lines out right-to-left.
// text se book ka PDF banana
Future<Uint8List> buildBookPdf(List<ExportPage> pages,
    {required ByteData regularFont, required ByteData boldFont, String title = 'HarfScan Book'}) {
  // regular font
  final regular = pw.Font.ttf(_ownBuffer(regularFont));
  // bold font
  final bold = pw.Font.ttf(_ownBuffer(boldFont));
  // PDF document
  final doc = pw.Document(
    // title
    title: title,
    // banane wala
    creator: 'HarfScan',
    // Naskh has no Latin glyphs: headers, digits and "|" fall back to Helvetica.
    // fonts (English ke liye Helvetica)
    theme: pw.ThemeData.withFont(
        base: regular, bold: bold, fontFallback: [pw.Font.helvetica(), pw.Font.helveticaBold()]),
  );
  // page jorna
  doc.addPage(
    // kai sheets wala page
    pw.MultiPage(
      // A4
      pageFormat: PdfPageFormat.a4,
      // margin
      margin: const pw.EdgeInsets.fromLTRB(40, 30, 40, 40),
      // right to left
      textDirection: pw.TextDirection.rtl,
      // content
      build: (context) => [
        // har book page
        for (final (i, page) in pages.indexed) ...[
          // Every book page on a new sheet; its header is just the number.
          // naya page naye sheet par
          if (i > 0) pw.NewPage(),
          // page number beech mein
          pw.Center(
            child: pw.Text(page.header,
                textDirection: pw.TextDirection.ltr,
                style: const pw.TextStyle(fontSize: 11, color: PdfColors.grey700)),
          ),
          // faasla
          pw.SizedBox(height: 14),
          // blocks nahi to text line by line
          if (page.blocks.isEmpty)
            // har line
            for (final line in page.text.split('\n'))
              line.trim().isEmpty
                  ? pw.SizedBox(height: 8)
                  : _pdfLine(_displayLine(line).replaceAll('•', _pdfBullet))
          // warna
          else
            // har block
            for (final block in page.blocks) ...[
              // block
              ..._pdfBlock(block),
              // faasla
              pw.SizedBox(height: 10),
            ],
        ],
      ],
    ),
  );
  // PDF bytes
  return doc.save();
}

// "•" is in neither font: the Arabic star "٭" is used as the bullet.
// bullet ka nishaan
const _pdfBullet = '٭';

/// U+200F (right-to-left mark) in front of every line: the bidi package used
/// by pdf throws a RangeError when a line STARTS with a hamza letter and a
/// diacritic (e.g. "أُرِيدُ", "إِيْمَانٌ"); the invisible mark avoids it.
// right-to-left mark (PDF error se bachne ke liye)
const _rlm = '\u200F';

/// The pdf package lays right-to-left lines out without mirroring paired
/// brackets, so "(۱۹)" came out as ")۱۹(". Swapping them first displays
/// them the right way round.
// brackets ulte karna
const _mirror = {'(': ')', ')': '(', '[': ']', ']': '[', '{': '}', '}': '{', '<': '>', '>': '<'};

/// The pdf package does not shape Urdu yeh (U+06CC) when a diacritic follows
/// it inside a word ("ایْمان" lost its dots). In that position Arabic yeh
/// (U+064A) looks identical, so it is drawn instead.
// Urdu ye ke baad harakat
final _urduYehBeforeMark = RegExp('\u06CC(?=[\u064B-\u065F\u0670]+[\u0621-\u064A\u0671-\u06D3])');

// PDF ke liye text theek karna
String _pdfText(String text) => text.isEmpty
    ? text
    : '$_rlm${text.replaceAll(_urduYehBeforeMark, '\u064A').split('').map((c) => _mirror[c] ?? c).join()}';

// PDF ki ek line
pw.Widget _pdfLine(String text,
        {double size = 13, bool bold = false, pw.TextAlign align = pw.TextAlign.right}) =>
    // text
    pw.Text(_pdfText(text),
        // right to left
        textDirection: pw.TextDirection.rtl,
        // alignment
        textAlign: align,
        // font size aur bold
        style: pw.TextStyle(
            fontSize: size, lineSpacing: 4, fontWeight: bold ? pw.FontWeight.bold : null));

/// One block laid out like the printed page.
// ek block PDF mein
List<pw.Widget> _pdfBlock(ExportBlock block) {
  // qisam
  switch (block.type) {
    // heading
    case 'Title':
      // list
      return [
        // har row
        for (final r in block.rows)
          // dabba
          pw.Container(
            // poori chaudai
            width: double.infinity,
            // beech mein
            alignment: pw.Alignment.center,
            // bara bold text
            child: _pdfLine(r.cells.join(' '), size: 17, bold: true, align: pw.TextAlign.center),
          ),
      ];
    // table
    case 'Table':
      // kitne columns
      final cols = block.rows.fold<int>(1, (n, r) => r.cells.length > n ? r.cells.length : n);
      // list
      return [
        // PDF table
        pw.Table(
          // border
          border: pw.TableBorder.all(color: PdfColors.grey600, width: 0.6),
          // beech mein
          defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
          // rows
          children: [
            // har row
            for (final r in block.rows)
              // table row
              pw.TableRow(children: [
                // Column 0 is the right-most column of the book: PDF tables
                // are laid out left-to-right, so the cells go in reverse.
                // ulta (column 0 daayein)
                for (var c = cols - 1; c >= 0; c--)
                  // cell
                  pw.Padding(
                    // faasla
                    padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                    // cell ka text
                    child: _pdfLine(c < r.cells.length ? r.cells[c] : ''),
                  ),
              ]),
          ],
        ),
      ];
    // text/list
    default: // Text, List: one line per printed line
      // list
      return [
        // har row
        for (final r in block.rows)
          // line (bullet ho to nishaan)
          _pdfLine(r.bullet ? '$_pdfBullet ${r.cells.join(' ')}' : r.cells.join(' ')),
      ];
  }
}

/// Builds the book PDF from page images rendered by the app (see
/// page_capture.dart): every book page starts on a new A4 sheet, long pages
/// continue on the next sheet, and the only header is the sheet's number
/// (1, 2, 3 ... through the whole PDF).
///
/// With [textFont], the text of every line is also written invisibly over
/// the line in the image, so the PDF can be searched (Ctrl+F) and its text
/// selected and copied.
// page images se PDF banana
Future<Uint8List> buildImagePdf(List<List<PageSheet>> pages,
    {String title = 'HarfScan Book', ByteData? textFont}) {
  // PDF document
  final doc = pw.Document(title: title, creator: 'HarfScan');
  // chhupe text ka font
  final font = textFont == null ? null : PdfTtfFont(doc.document, textFont);
  // sheet ginti
  var count = 0;
  // har book page
  for (final sheets in pages) {
    // har sheet
    for (final sheet in sheets) {
      // A copy per sheet: the page is built later (on save), not in this loop.
      // sheet number
      final number = ++count;
      // sheet ki image
      final image = pw.Image(pw.MemoryImage(sheet.png),
          fit: pw.BoxFit.contain, alignment: pw.Alignment.topCenter);
      // PDF page jorna
      doc.addPage(pw.Page(
        // A4
        pageFormat: PdfPageFormat.a4,
        // margin
        margin: const pw.EdgeInsets.fromLTRB(40, 30, 40, 40),
        // column
        build: (context) => pw.Column(
          // poori chaudai
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          // hisse
          children: [
            // number beech mein
            pw.Center(
              // number
              child: pw.Text('$number',
                  style: const pw.TextStyle(fontSize: 11, color: PdfColors.grey700)),
            ),
            // faasla
            pw.SizedBox(height: 14),
            // Expanded: the slice gets exactly the space left under the page
            // number. (A fitWidth image taller than that space was silently
            // left out of the PDF - pages came out blank.)
            // baaki jagah image
            pw.Expanded(
              // CustomPaint takes the image's own box (the drawn image, at the
              // top of the sheet), so the text lies exactly on it. (In a
              // Stack, a short slice was drawn at the bottom of the sheet.)
              // font na ho ya lines na hon to sirf image
              child: font == null || sheet.lines.isEmpty
                  ? image
                  : pw.CustomPaint(
                      foregroundPainter: (canvas, size) => _invisibleText(canvas, size, sheet, font),
                      child: image),
            ),
          ],
        ),
      ));
    }
  }
  // PDF bytes
  return doc.save();
}

/// Writes the sheet's lines invisibly where they are in its image ([size] =
/// the drawn image).
///
/// So that PDF viewers give the text back as it is written, the letters are
/// not joined (one glyph per character: their Unicode letters are in the
/// font's ToUnicode map), each word is one text run, and the words and their
/// letters are put in the visual (left-to-right) order the viewer reverses.
// image par chhupa text likhna (search ho sake)
void _invisibleText(PdfGraphics canvas, PdfPoint size, PageSheet sheet, PdfFont font) {
  // image ka scale
  final scale = math.min(size.x / sheet.width, size.y / sheet.height);
  // bayein faasla
  final left = (size.x - sheet.width * scale) / 2;
  // lafz ki chaudai
  double width(String s, double fontSize) => font.stringMetrics(s).advanceWidth * fontSize;
  // space ki chaudai
  final space = width(' ', 1);
  // har line
  for (final line in sheet.lines) {
    // lafz dikhne wali tarteeb mein
    final words = visualWords(line.text);
    // khaali
    if (words.isEmpty) continue;
    // text area bayein/daayein
    final x1 = left + sheet.textLeft * scale, x2 = left + sheet.textRight * scale;
    // line ka upar/neeche (PDF mein y upar)
    final top = size.y - line.top * scale, bottom = size.y - line.bottom * scale; // y is up
    // size 1 par kul chaudai
    final atOne = words.fold<double>(0, (w, word) => w + width(word, 1)) + space * (words.length - 1);
    // ghalat size
    if (atOne <= 0 || top <= bottom) continue;
    // font size line mein fit
    final fontSize = math.max(2.0, math.min((top - bottom) * 0.9, (x2 - x1) / atOne));
    // daayein se shuru
    var x = x2 - atOne * fontSize; // right-aligned, like the printed line
    // baseline
    final baseline = bottom + (top - bottom - fontSize) / 2 + fontSize * 0.25;
    // har lafz
    for (final word in words) {
      // chhupa likhna
      canvas.drawString(font, fontSize, word, x, baseline, mode: PdfTextRenderingMode.invisible);
      // aage
      x += width(word, fontSize) + space * fontSize;
    }
  }
}

// numbers pehchanna
final _numberChar = RegExp(r'[0-9٠-٩۰-۹؀-؅۝]');
// English huroof
final _latinChar = RegExp(r'[A-Za-z]');
// brackets ke jore
const _mirrored = {'(': ')', ')': '(', '[': ']', ']': '[', '{': '}', '}': '{', '<': '>', '>': '<',
  '«': '»', '»': '«', '﴾': '﴿', '﴿': '﴾'};

/// The words of a right-to-left line in visual (left-to-right) order, the
/// letters of each word reversed (brackets mirrored, as viewers mirror them
/// back) - except numbers (with the ayah sign ۝), which are written left to
/// right, and Latin words, which stay as they are.
// sirf tests ke liye bahar
@visibleForTesting
// line ke lafz dikhne wali tarteeb mein
List<String> visualWords(String line) {
  // huroof ulte (brackets bhi)
  String reversed(String run) => run.split('').reversed.map((c) => _mirrored[c] ?? c).join();

  // ek lafz
  String visualWord(String word) {
    // English lafz waisa hi
    if (_latinChar.hasMatch(word) && !RegExp(r'[؀-ۿ]').hasMatch(word)) return word;
    // hisse
    final runs = <String>[];
    // jaari hissa
    final run = StringBuffer();
    // number hai?
    bool? number;
    // har harf
    for (final ch in word.runes.map(String.fromCharCode)) {
      // number hai?
      final isNumber = _numberChar.hasMatch(ch) ||
          (number == true && (ch == '.' || ch == ',' || ch == '٫' || ch == '٬'));
      // qisam badli
      if (number != null && isNumber != number) {
        // hissa jorna (number seedha, baaki ulta)
        runs.add(number ? run.toString() : reversed(run.toString()));
        // naya hissa
        run.clear();
      }
      // qisam
      number = isNumber;
      // harf likhna
      run.write(ch);
    }
    // aakhri hissa
    if (run.isNotEmpty) runs.add(number! ? run.toString() : reversed(run.toString()));
    // hisse ulte jor kar
    return runs.reversed.join();
  }

  // lafz alag, har lafz theek, tarteeb ulti
  return line.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).map(visualWord).toList().reversed.toList();
}

// --------------------------------------------------------------------------
// Word (.docx)
// --------------------------------------------------------------------------

// Characters XML 1.0 does not allow (control characters in OCR text), and
// carriage returns (Windows line ends), which Word draws as a gap.
// XML mein mana huroof
final _xmlInvalid = RegExp(r'[\x00-\x08\x0B-\x1F]');

// XML ke liye escape
String _xmlEscape(String s) => s
    .replaceAll(_xmlInvalid, '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

// Word font
const _font = 'Noto Naskh Arabic';

// A right-to-left (w:bidi) paragraph starts on the right by itself; Word
// reads w:jc="right" in it as the far (left) side, so no w:jc is set.
// Word ka right-to-left paragraph
String _rtlParagraph(String text) => '<w:p><w:pPr><w:bidi/>'
    '<w:spacing w:after="80" w:line="360" w:lineRule="auto"/></w:pPr>'
    '<w:r><w:rPr><w:rFonts w:ascii="$_font" w:hAnsi="$_font" w:cs="$_font"/>'
    '<w:rtl/><w:sz w:val="28"/><w:szCs w:val="28"/></w:rPr>'
    '<w:t xml:space="preserve">${_xmlEscape(text)}</w:t></w:r></w:p>';

/// Page number at the top of each book page (centred, small, grey).
// page number paragraph
String _headerParagraph(String text) => '<w:p><w:pPr><w:jc w:val="center"/>'
    '<w:spacing w:before="0" w:after="200"/></w:pPr>'
    '<w:r><w:rPr><w:color w:val="666666"/><w:sz w:val="22"/></w:rPr>'
    '<w:t xml:space="preserve">${_xmlEscape(text)}</w:t></w:r></w:p>';

// naya page
const _pageBreak = '<w:p><w:r><w:br w:type="page"/></w:r></w:p>';

// Word ka text run
String _run(String text, {int size = 28, bool bold = false}) =>
    '<w:r><w:rPr><w:rFonts w:ascii="$_font" w:hAnsi="$_font" w:cs="$_font"/>'
    '${bold ? '<w:b/><w:bCs/>' : ''}<w:rtl/><w:sz w:val="$size"/><w:szCs w:val="$size"/></w:rPr>'
    '<w:t xml:space="preserve">${_xmlEscape(text)}</w:t></w:r>';

// heading paragraph
String _titleParagraph(String text) => '<w:p><w:pPr><w:bidi/><w:jc w:val="center"/>'
    '<w:spacing w:before="120" w:after="120"/></w:pPr>${_run(text, size: 34, bold: true)}</w:p>';

// table cell ka paragraph
String _cellParagraph(String text) => '<w:p><w:pPr><w:bidi/>'
    '<w:spacing w:after="0"/></w:pPr>${_run(text, size: 26)}</w:p>';

/// A bordered table; w:bidiVisual puts the first cell (column 0) on the right.
// Word table
String _docxTable(ExportBlock block) {
  // kitne columns
  final cols = block.rows.fold<int>(1, (n, r) => r.cells.length > n ? r.cells.length : n);
  // border
  const border = 'w:val="single" w:sz="4" w:space="0" w:color="808080"';
  // table shuru
  final out = StringBuffer('<w:tbl><w:tblPr><w:bidiVisual/><w:tblW w:w="5000" w:type="pct"/>'
      '<w:tblBorders><w:top $border/><w:left $border/><w:bottom $border/><w:right $border/>'
      '<w:insideH $border/><w:insideV $border/></w:tblBorders></w:tblPr><w:tblGrid>');
  // har column
  for (var c = 0; c < cols; c++) {
    // column
    out.write('<w:gridCol/>');
  }
  // grid khatam
  out.write('</w:tblGrid>');
  // har row
  for (final r in block.rows) {
    // row shuru
    out.write('<w:tr>');
    // har column
    for (var c = 0; c < cols; c++) {
      // cell
      out.write('<w:tc><w:tcPr><w:tcW w:w="0" w:type="auto"/></w:tcPr>'
          '${_cellParagraph(c < r.cells.length ? r.cells[c] : '')}</w:tc>');
    }
    // row khatam
    out.write('</w:tr>');
  }
  // table khatam
  out.write('</w:tbl><w:p/>');
  // XML
  return out.toString();
}

// ek block Word mein
String _docxBlock(ExportBlock block) {
  // qisam
  switch (block.type) {
    // heading
    case 'Title':
      // har row heading
      return block.rows.map((r) => _titleParagraph(r.cells.join(' '))).join();
    // table
    case 'Table':
      // table
      return _docxTable(block);
    // text/list
    default:
      // har line paragraph
      return '${block.rows.map((r) => _rtlParagraph(r.bullet ? '• ${r.cells.join(' ')}' : r.cells.join(' '))).join()}<w:p/>';
  }
}

/// A random GUID ("{XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX}"), upper case.
// random GUID
String _guid(math.Random random) {
  // 32 hex huroof
  final hex = List.generate(32, (_) => random.nextInt(16).toRadixString(16)).join().toUpperCase();
  // GUID shakal
  return '{${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}}';
}

/// A font as Word embeds it (.odttf, ECMA-376 Part 1, 17.8.1): the first 32
/// bytes XOR-ed with the font key - the bytes of the GUID [fontKey] in
/// reverse order.
// sirf tests ke liye bahar
@visibleForTesting
// Word ke liye font ko chhupana (pehle 32 bytes XOR)
Uint8List obfuscateFont(ByteData font, String fontKey) {
  // GUID ke hex
  final hex = fontKey.replaceAll(RegExp(r'[{}-]'), '');
  // key ke bytes ulte
  final key = [for (var i = 0; i < 16; i++) int.parse(hex.substring(2 * i, 2 * i + 2), radix: 16)]
      .reversed
      .toList();
  // font ki copy
  final out = Uint8List.fromList(font.buffer.asUint8List(font.offsetInBytes, font.lengthInBytes));
  // pehle 32 bytes
  for (var i = 0; i < 32 && i < out.length; i++) {
    // XOR
    out[i] ^= key[i % 16];
  }
  // font
  return out;
}

// relationships namespace
const _relsNs = 'http://schemas.openxmlformats.org/package/2006/relationships';
// relationship types
const _relType = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';

/// Builds a minimal, valid WordprocessingML document: the book [title] (if
/// given) as a heading, then each book page on a new Word page with its page
/// number, laid out like the book: centred bold headings, one right-to-left
/// paragraph per printed line, bullets, and real bordered tables. With
/// [regularFont] / [boldFont], Noto Naskh Arabic is embedded in the file.
// Word (.docx) file banana
Uint8List buildBookDocx(List<ExportPage> pages,
    {String? title, ByteData? regularFont, ByteData? boldFont, math.Random? random}) {
  // document ka body
  final body = StringBuffer();
  // book ka naam heading
  if (title != null && title.trim().isNotEmpty) body.write(_titleParagraph(title.trim()));
  // har page
  for (var i = 0; i < pages.length; i++) {
    // naya page
    if (i > 0) body.write(_pageBreak);
    // page number
    body.write(_headerParagraph(pages[i].header));
    // blocks hain to
    if (pages[i].blocks.isNotEmpty) {
      // har block
      pages[i].blocks.map(_docxBlock).forEach(body.write);
      // agla page
      continue;
    }
    // warna har line
    for (final line in pages[i].text.split('\n')) {
      // paragraph
      body.write(line.trim().isEmpty ? '<w:p/>' : _rtlParagraph(_displayLine(line)));
    }
  }
  // document.xml
  final document = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:body>$body<w:sectPr><w:pgSz w:w="11906" w:h="16838"/>'
      '<w:pgMar w:top="1134" w:right="1134" w:bottom="1134" w:left="1134" '
      'w:header="708" w:footer="708" w:gutter="0"/><w:bidi/></w:sectPr></w:body></w:document>';
  // rels
  const rels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="$_relsNs">'
      '<Relationship Id="rId1" Type="$_relType/officeDocument" Target="word/document.xml"/>'
      '</Relationships>';

  // font embed karna hai?
  final embed = regularFont != null;
  // content types
  final contentTypes = StringBuffer('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>');
  // font ho to
  if (embed) {
    // font ki types
    contentTypes.write('<Default Extension="odttf" '
        'ContentType="application/vnd.openxmlformats-officedocument.obfuscatedFont"/>'
        '<Override PartName="/word/fontTable.xml" '
        'ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.fontTable+xml"/>'
        '<Override PartName="/word/settings.xml" '
        'ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml"/>');
  }
  // document ki type
  contentTypes.write('<Override PartName="/word/document.xml" '
      'ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
      '</Types>');

  // zip mein files
  final archive = Archive()
    ..addFile(ArchiveFile.string('[Content_Types].xml', contentTypes.toString()))
    ..addFile(ArchiveFile.string('_rels/.rels', rels))
    ..addFile(ArchiveFile.string('word/document.xml', document));
  // font ho to
  if (embed) {
    // random
    final rnd = random ?? math.Random.secure();
    // fonts
    final fonts = [('Regular', regularFont), if (boldFont != null) ('Bold', boldFont)];
    // har font ki key
    final keys = [for (final _ in fonts) _guid(rnd)];
    // embed tags
    final embeds = StringBuffer();
    // font rels
    final fontRels = StringBuffer();
    // har font
    for (final (i, f) in fonts.indexed) {
      // embed tag
      embeds.write('<w:embed${f.$1} r:id="rIdF${i + 1}" w:fontKey="${keys[i]}"/>');
      // rel
      fontRels.write('<Relationship Id="rIdF${i + 1}" Type="$_relType/font" '
          'Target="fonts/font${i + 1}.odttf"/>');
      // chhupa font file
      archive.addFile(ArchiveFile.bytes('word/fonts/font${i + 1}.odttf', obfuscateFont(f.$2, keys[i])));
    }
    // baaki Word files
    archive
      ..addFile(ArchiveFile.string(
          'word/_rels/document.xml.rels',
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="$_relsNs">'
              '<Relationship Id="rId1" Type="$_relType/fontTable" Target="fontTable.xml"/>'
              '<Relationship Id="rId2" Type="$_relType/settings" Target="settings.xml"/>'
              '</Relationships>'))
      ..addFile(ArchiveFile.string(
          'word/settings.xml',
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
              '<w:settings xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
              '<w:embedTrueTypeFonts/></w:settings>'))
      ..addFile(ArchiveFile.string(
          'word/fontTable.xml',
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
              '<w:fonts xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
              'xmlns:r="$_relType">'
              // As Word itself writes this font: charset B2 (Arabic) and the
              // Unicode ranges it covers.
              '<w:font w:name="$_font"><w:panose1 w:val="020B0502040504020204"/>'
              '<w:charset w:val="B2"/><w:family w:val="swiss"/><w:pitch w:val="variable"/>'
              '<w:sig w:usb0="80002003" w:usb1="82002042" w:usb2="00000008" w:usb3="00000000" '
              'w:csb0="00000040" w:csb1="00000000"/>$embeds</w:font></w:fonts>'))
      ..addFile(ArchiveFile.string(
          'word/_rels/fontTable.xml.rels',
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
              '<Relationships xmlns="$_relsNs">$fontRels</Relationships>'));
  }
  // zip bytes
  return ZipEncoder().encodeBytes(archive);
}

// --------------------------------------------------------------------------
// E-book (EPUB 3)
// --------------------------------------------------------------------------

// Right to left comes from dir="rtl" on every page (EPUB style sheets may
// not set 'direction'). Margins are on the sections so that reading apps
// that add their own page margins do not double them.
// EPUB ka CSS style
const _epubCss = '''
@font-face { font-family: "Noto Naskh Arabic"; font-weight: normal;
  src: url("fonts/NotoNaskhArabic-Regular.ttf"); }
@font-face { font-family: "Noto Naskh Arabic"; font-weight: bold;
  src: url("fonts/NotoNaskhArabic-Bold.ttf"); }
body { font-family: "Noto Naskh Arabic", serif; text-align: right;
  line-height: 1.9; margin: 0; padding: 0; }
section.page { margin: 1.5em 6% 2em 6%; }
h2.pageno { text-align: center; color: #666666; font-size: 0.9em; font-weight: normal;
  margin: 0 0 1.2em 0; padding-bottom: 0.3em; border-bottom: 1px solid #cccccc; }
h3 { text-align: center; font-size: 1.3em; margin: 0.6em 0; }
p.line { margin: 0; text-indent: 0; }
div.block { margin-bottom: 0.9em; }
ul { margin: 0 1.2em 0.9em 0; padding: 0; }
table { border-collapse: collapse; margin: 0 0 0.9em 0; }
td { border: 1px solid #808080; padding: 0.1em 0.5em; vertical-align: middle; }
section.cover { text-align: center; margin: 22% 8% 0 8%; }
div.mark { display: inline-block; width: 1.6em; height: 1.6em; line-height: 1.6em; font-size: 3em;
  background-color: #0B0D0C; color: #B7E4C7; border-radius: 0.3em; text-align: center; }
p.brand { text-align: center; font-family: sans-serif; letter-spacing: 0.08em; color: #555555;
  margin: 0.6em 0 2.5em 0; }
h1 { text-align: center; font-size: 1.8em; margin: 0 0 0.6em 0; }
p.meta { text-align: center; color: #666666; font-size: 0.9em; margin: 0; }
nav ol { list-style: none; margin: 1em 6%; padding: 0; }
nav li { margin: 0.4em 0; }
''';

/// Language of the e-book: "ar" when most lines are Arabic, else "ur".
// e-book ki zuban (zyada lines Arabic to ar)
String epubLanguage(List<ExportPage> pages) {
  // ginti
  var arabic = 0, other = 0;
  // har page
  for (final p in pages) {
    // har line
    for (final line in p.text.split('\n')) {
      // khaali
      if (line.trim().isEmpty) continue;
      // Arabic ya doosri
      looksArabic(line) ? arabic++ : other++;
    }
  }
  // ar ya ur
  return arabic > other ? 'ar' : 'ur';
}

/// "Page N" in the book's language.
// Page N zuban mein
String epubPageLabel(int n, String language) => language == 'ar' ? 'الصفحة $n' : 'صفحہ $n';

/// lang attribute for a line in another language than the book's.
// line ki zuban alag ho to lang attribute
String _lang(String text, String bookLang) {
  // line ki zuban
  final line = looksArabic(text) ? 'ar' : 'ur';
  // wahi ho to kuch nahi
  return line == bookLang ? '' : ' lang="$line" xml:lang="$line"';
}

// ek block EPUB HTML mein
String _epubBlock(ExportBlock block, String lang) {
  // HTML
  final out = StringBuffer();
  // qisam
  switch (block.type) {
    // heading
    case 'Title':
      // har row
      for (final r in block.rows) {
        // text
        final t = r.cells.join(' ');
        // h3
        out.write('<h3${_lang(t, lang)}>${_xmlEscape(t)}</h3>');
      }
    // table
    case 'Table':
      // kitne columns
      final cols = block.rows.fold<int>(1, (n, r) => r.cells.length > n ? r.cells.length : n);
      // table shuru
      out.write('<table>');
      // har row
      for (final r in block.rows) {
        // row shuru
        out.write('<tr>');
        // A right-to-left table: the first cell (column 0) is on the right.
        // har column
        for (var c = 0; c < cols; c++) {
          // text
          final t = c < r.cells.length ? r.cells[c] : '';
          // cell
          out.write('<td${_lang(t, lang)}>${_xmlEscape(t)}</td>');
        }
        // row khatam
        out.write('</tr>');
      }
      // table khatam
      out.write('</table>');
    // text/list
    default:
      // sab bullets
      if (block.rows.every((r) => r.bullet)) {
        // list shuru
        out.write('<ul>');
        // har row
        for (final r in block.rows) {
          // text
          final t = r.cells.join(' ');
          // item
          out.write('<li${_lang(t, lang)}>${_xmlEscape(t)}</li>');
        }
        // list khatam
        out.write('</ul>');
      // warna
      } else {
        // block shuru
        out.write('<div class="block">');
        // har row
        for (final r in block.rows) {
          // text
          final t = r.bullet ? '• ${r.cells.join(' ')}' : r.cells.join(' ');
          // paragraph
          out.write('<p class="line"${_lang(t, lang)}>${_xmlEscape(t)}</p>');
        }
        // block khatam
        out.write('</div>');
      }
  }
  // HTML
  return out.toString();
}

// EPUB ka ek XHTML page
String _xhtml(String title, String body, String lang) =>
    '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE html>\n'
    '<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" '
    'lang="$lang" xml:lang="$lang" dir="rtl"><head><meta charset="UTF-8"/><title>${_xmlEscape(title)}</title>'
    '<link rel="stylesheet" type="text/css" href="style.css"/></head><body>$body</body></html>';

/// Builds an EPUB 3 e-book: a cover (title and the HarfScan mark), one
/// chapter per book page ("Page N" on top, headings, one paragraph per
/// printed line, bullets, tables), a table of contents with every page,
/// right-to-left page order, the book's language ([epubLanguage] when not
/// given) and the bundled Noto Naskh Arabic font.
// EPUB e-book banana
Uint8List buildBookEpub(List<ExportPage> pages,
    {required String title,
    required ByteData regularFont,
    required ByteData boldFont,
    String? language,
    DateTime? modified,
    math.Random? random}) {
  // random
  final rnd = random ?? math.Random.secure();
  // 32 hex
  final hex = List.generate(32, (_) => rnd.nextInt(16).toRadixString(16)).join();
  // book ki uuid
  final uuid = '${hex.substring(0, 8)}-${hex.substring(8, 12)}-4${hex.substring(13, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
  // tabdeeli ka waqt
  final when = (modified ?? DateTime.now()).toUtc().toIso8601String().substring(0, 19);
  // naam
  final bookTitle = title.trim().isEmpty ? 'HarfScan Book' : title.trim();
  // zuban
  final lang = language ?? epubLanguage(pages);
  // font ke bytes
  Uint8List bytes(ByteData d) => d.buffer.asUint8List(d.offsetInBytes, d.lengthInBytes);

  // kitne pages
  final count = '${pages.length} صفحات';
  // zip
  final archive = Archive()
    // First and not compressed, as the EPUB format requires.
    ..addFile(ArchiveFile.noCompress('mimetype', 20, utf8.encode('application/epub+zip')))
    ..addFile(ArchiveFile.string(
        'META-INF/container.xml',
        '<?xml version="1.0" encoding="UTF-8"?>'
            '<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
            '<rootfiles><rootfile full-path="OEBPS/content.opf" '
            'media-type="application/oebps-package+xml"/></rootfiles></container>'))
    ..addFile(ArchiveFile.string('OEBPS/style.css', _epubCss))
    ..addFile(ArchiveFile.bytes('OEBPS/fonts/NotoNaskhArabic-Regular.ttf', bytes(regularFont)))
    ..addFile(ArchiveFile.bytes('OEBPS/fonts/NotoNaskhArabic-Bold.ttf', bytes(boldFont)))
    ..addFile(ArchiveFile.string(
        'OEBPS/cover.xhtml',
        _xhtml(
            bookTitle,
            '<section epub:type="cover" class="cover">'
                '<div class="mark">ح</div>'
                '<p class="brand" lang="en" xml:lang="en" dir="ltr">HarfScan</p>'
                '<h1>${_xmlEscape(bookTitle)}</h1>'
                '<p class="meta">$count</p></section>',
            lang)));

  // fehrist
  final toc = StringBuffer();
  // manifest (saari files)
  final manifest = StringBuffer(
      '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>'
      '<item id="cover" href="cover.xhtml" media-type="application/xhtml+xml"/>'
      '<item id="css" href="style.css" media-type="text/css"/>'
      '<item id="font-regular" href="fonts/NotoNaskhArabic-Regular.ttf" media-type="font/ttf"/>'
      '<item id="font-bold" href="fonts/NotoNaskhArabic-Bold.ttf" media-type="font/ttf"/>');
  // spine (pages ki tarteeb)
  final spine = StringBuffer('<itemref idref="cover"/>');
  // har page
  for (final (i, page) in pages.indexed) {
    // number
    final n = i + 1;
    // label
    final label = epubPageLabel(n, lang);
    // page ka HTML
    final body = StringBuffer('<section epub:type="chapter" class="page" id="page-$n">'
        '<h2 class="pageno">${_xmlEscape(label)}</h2>');
    // blocks hain to
    if (page.blocks.isNotEmpty) {
      // har block
      for (final b in page.blocks) {
        // HTML
        body.write(_epubBlock(b, lang));
      }
    // warna
    } else {
      // block shuru
      body.write('<div class="block">');
      // har line
      for (final line in page.text.split('\n')) {
        // khaali
        if (line.trim().isEmpty) continue;
        // text
        final t = _displayLine(line);
        // paragraph
        body.write('<p class="line"${_lang(t, lang)}>${_xmlEscape(t)}</p>');
      }
      // block khatam
      body.write('</div>');
    }
    // section khatam
    body.write('</section>');
    // page file
    archive.addFile(ArchiveFile.string('OEBPS/page-$n.xhtml', _xhtml('$bookTitle - $label', '$body', lang)));
    // fehrist mein
    toc.write('<li><a href="page-$n.xhtml">${_xmlEscape(label)}</a></li>');
    // manifest mein
    manifest.write('<item id="page-$n" href="page-$n.xhtml" media-type="application/xhtml+xml"/>');
    // spine mein
    spine.write('<itemref idref="page-$n"/>');
  }
  // fehrist ka naam
  final contents = lang == 'ar' ? 'المحتويات' : 'فہرست';
  // nav aur content.opf
  archive
    ..addFile(ArchiveFile.string(
        'OEBPS/nav.xhtml',
        _xhtml(
            bookTitle,
            '<nav epub:type="toc" id="toc"><h2>${_xmlEscape(contents)}</h2><ol>'
                '<li><a href="cover.xhtml">${_xmlEscape(bookTitle)}</a></li>$toc</ol></nav>'
                '<nav epub:type="landmarks" id="landmarks" hidden="hidden"><ol>'
                '<li><a epub:type="cover" href="cover.xhtml">Cover</a></li>'
                '<li><a epub:type="bodymatter" href="page-1.xhtml">${_xmlEscape(epubPageLabel(1, lang))}</a></li>'
                '</ol></nav>',
            lang)))
    ..addFile(ArchiveFile.string(
        'OEBPS/content.opf',
        '<?xml version="1.0" encoding="UTF-8"?>'
            '<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="bookid" '
            'xml:lang="$lang" dir="rtl">'
            '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
            '<dc:identifier id="bookid">urn:uuid:$uuid</dc:identifier>'
            '<dc:title>${_xmlEscape(bookTitle)}</dc:title>'
            '<dc:language>$lang</dc:language>'
            '<dc:creator>HarfScan</dc:creator>'
            '<meta property="dcterms:modified">${when}Z</meta>'
            '</metadata><manifest>$manifest</manifest>'
            '<spine page-progression-direction="rtl">$spine</spine></package>'));
  // zip bytes
  return ZipEncoder().encodeBytes(archive);
}

/// One page of an e-book made by [buildBookEpub], read back for the
/// in-app reader: its label and its lines in order.
// EpubPage: e-book ka ek page (reader ke liye)
class EpubPage {
  // constructor
  const EpubPage(this.label, this.lines, {this.cover = false});

  // label
  final String label;
  // lines
  final List<EpubLine> lines;

  /// The cover (title page).
  // cover hai?
  final bool cover;
}

/// A line of an e-book page. [kind]: "title", "line", "bullet" or "row"
/// (table row; cells joined by "   |   ").
// EpubLine: e-book ki ek line
class EpubLine {
  // constructor
  const EpubLine(this.kind, this.text);

  // qisam
  final String kind;
  // text
  final String text;

  // Arabic hai?
  bool get arabic => looksArabic(text);
}

// HTML tags hata kar text
String _xmlUnescape(String s) => s
    .replaceAll(RegExp(r'<[^>]+>'), '')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&amp;', '&');

/// Reads an e-book made by [buildBookEpub] (title, language, pages in
/// spine order). Other EPUBs are read as far as they use the same tags.
// EPUB parhna
({String title, String language, List<EpubPage> pages}) readBookEpub(Uint8List bytes) {
  // zip kholna
  final zip = ZipDecoder().decodeBytes(bytes);
  // file ka text
  String? text(String name) {
    // file
    final f = zip.findFile(name);
    // UTF-8 text
    return f == null ? null : utf8.decode(f.content as List<int>);
  }

  // content.opf
  final opf = text('OEBPS/content.opf') ?? '';
  // naam
  final title = _xmlUnescape(RegExp(r'<dc:title>(.*?)</dc:title>').firstMatch(opf)?.group(1) ?? '');
  // zuban
  final language = RegExp(r'<dc:language>(.*?)</dc:language>').firstMatch(opf)?.group(1) ?? 'ur';
  // id se file
  final hrefs = {
    for (final m in RegExp(r'<item id="([^"]+)" href="([^"]+)"').allMatches(opf)) m.group(1)!: m.group(2)!
  };
  // pages
  final pages = <EpubPage>[];
  // spine ki tarteeb mein
  for (final m in RegExp(r'<itemref idref="([^"]+)"').allMatches(opf)) {
    // page ka HTML
    final html = text('OEBPS/${hrefs[m.group(1)]}');
    // nahi mila
    if (html == null) continue;
    // body
    final body = RegExp(r'<body>(.*)</body>', dotAll: true).firstMatch(html)?.group(1) ?? '';
    // cover
    if (m.group(1) == 'cover') {
      // cover page
      pages.add(EpubPage(title, const [], cover: true));
      // agla
      continue;
    }
    // label
    var label = '';
    // lines
    final lines = <EpubLine>[];
    // har tag
    for (final t in RegExp(r'<(h2|h3|p|li|tr)\b([^>]*)>(.*?)</\1>', dotAll: true).allMatches(body)) {
      // tag
      final tag = t.group(1)!;
      // attributes
      final attrs = t.group(2)!;
      // andar ka text
      final inner = t.group(3)!;
      // page number heading
      if (tag == 'h2' && attrs.contains('pageno')) {
        // label
        label = _xmlUnescape(inner);
        // agla
        continue;
      }
      // table row ho to cells jorna, warna text
      final value = tag == 'tr'
          ? RegExp(r'<td[^>]*>(.*?)</td>', dotAll: true)
              .allMatches(inner)
              .map((c) => _xmlUnescape(c.group(1)!))
              .join('   |   ')
          : _xmlUnescape(inner);
      // line jorna
      lines.add(EpubLine(
          switch (tag) { 'h2' || 'h3' => 'title', 'li' => 'bullet', 'tr' => 'row', _ => 'line' }, value));
    }
    // page jorna
    pages.add(EpubPage(label.isEmpty ? epubPageLabel(pages.length, language) : label, lines));
  }
  // nateeja
  return (title: title, language: language, pages: pages);
}

// --------------------------------------------------------------------------
// Save + share
// --------------------------------------------------------------------------

// ExportFormat: PDF, Word, EPUB
enum ExportFormat {
  // PDF
  pdf('pdf', 'application/pdf'),
  // Word
  docx('docx', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'),
  // EPUB
  epub('epub', 'application/epub+zip');

  // extension aur type
  const ExportFormat(this.extension, this.mime);
  // extension
  final String extension;
  // file type
  final String mime;
}

// ExportService: file banana aur save/share
class ExportService {
  // object nahi banta
  const ExportService._();

  // Android ka Downloads channel
  static const _downloads = MethodChannel('harfscan/downloads');

  /// Builds the file for the whole book and saves it in the phone's
  /// Downloads folder (Download/HarfScan). Returns where it was saved and
  /// the file in the app's folder (for sharing).
  ///
  /// The PDF is made from the pages as the app draws them (same fonts and
  /// layout as on screen); if that fails, from the text with the bundled
  /// Naskh font. Every failure is also reported to the server log.
  // poori book export karna
  static Future<(String, File)> exportBook(BuildContext context, BookSession session,
      ExportFormat format, {String? fileName, void Function(String where, String error)? report}) async {
    // har page export ke liye
    final pages = session.pages.map(ExportPage.of).toList();
    // file ke bytes
    final Uint8List bytes;
    // extension
    final String extension;
    // format
    switch (format) {
      // PDF
      case ExportFormat.pdf:
        // page images
        List<List<PageSheet>>? sheets;
        // koshish
        try {
          // pages ki images banana
          sheets = await capturePages(context, session.pages);
        // na bani
        } catch (e, st) {
          // log
          debugPrint('Rendered PDF not possible, using the text PDF: $e');
          report?.call('pdf-render', '$e\n${st.toString().split('\n').take(8).join('\n')}');
        }
        // images bani to image PDF, warna text PDF
        bytes = sheets != null && sheets.length == pages.length
            ? await buildImagePdf(sheets,
                title: session.title,
                textFont: await rootBundle.load('assets/fonts/NotoNaskhArabic-Regular.ttf'))
            : await buildBookPdf(
                pages,
                title: session.title,
                regularFont: await rootBundle.load('assets/fonts/NotoNaskhArabic-Regular.ttf'),
                boldFont: await rootBundle.load('assets/fonts/NotoNaskhArabic-Bold.ttf'),
              );
        // extension
        extension = 'pdf';
      // Word
      case ExportFormat.docx:
        // docx banana
        bytes = buildBookDocx(pages,
            title: session.title,
            regularFont: await rootBundle.load('assets/fonts/NotoNaskhArabic-Regular.ttf'),
            boldFont: await rootBundle.load('assets/fonts/NotoNaskhArabic-Bold.ttf'));
        // extension
        extension = 'docx';
      // EPUB
      case ExportFormat.epub:
        // epub banana
        bytes = buildBookEpub(pages,
            title: session.title,
            regularFont: await rootBundle.load('assets/fonts/NotoNaskhArabic-Regular.ttf'),
            boldFont: await rootBundle.load('assets/fonts/NotoNaskhArabic-Bold.ttf'));
        // extension
        extension = 'epub';
    }
    // app ka folder
    final dir = await getApplicationDocumentsDirectory();
    // file ka naam saaf
    final base = safeFileName(fileName ?? defaultFileName(session));
    // naam + extension
    final name = '${base.isEmpty ? defaultFileName(session) : base}.$extension';
    // file
    final file = File('${dir.path}/$name');
    // likhna
    await file.writeAsBytes(bytes, flush: true);

    // file type
    final mime = format.mime;
    // koshish
    try {
      // Downloads mein save
      final saved = await _downloads
          .invokeMethod<String>('save', {'path': file.path, 'name': name, 'mime': mime});
      // kahan save hui aur file
      return (saved ?? name, file);
    // ghalti
    } catch (e) {
      report?.call('save-downloads', '$e');
      // aage bhejna
      rethrow;
    }
  }

  /// The suggested file name: the book title (Latin letters / digits only,
  /// as some apps fail on other names) and the date.
  // default file naam: book ka naam + tareekh
  static String defaultFileName(BookSession session) {
    // sirf English huroof
    final ascii = session.title.replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '').trim().replaceAll(' ', '_');
    // aaj ki tareekh
    final day = DateTime.now().toIso8601String().substring(0, 10);
    // naam
    return '${ascii.isEmpty ? 'HarfScan_Book' : ascii}_$day';
  }

  /// A name the user typed, without characters a file name cannot have and
  /// without an extension the user may have typed.
  // user ka likha naam saaf karna
  static String safeFileName(String name) => name
      .trim()
      .replaceAll(RegExp(r'\.(pdf|docx|epub)$', caseSensitive: false), '')
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '')
      .trim();

  /// Opens the share sheet (WhatsApp, Drive, email ...) for an exported file.
  // file share karna
  static Future<void> share(File file, String subject) =>
      SharePlus.instance.share(ShareParams(files: [XFile(file.path)], subject: subject));
}
