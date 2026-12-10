// page_markdown.dart
//
// A digitised page as Markdown (same rules as the backend's
// ocr_pipeline.blocks_to_markdown) and the widget that renders it:
//
//   Title          -> "## heading"               (centred, bold)
//   Text / List    -> one line per printed line  (hard line breaks), "- " bullets
//   Table          -> Markdown table, column 0 (right-most in the book) first;
//                     rendered right-to-left so it is on the right again
//
// Words read with low confidence are wrapped in ==...== and shown with a
// gold background.

// Flutter widgets
import 'package:flutter/material.dart';
// Markdown dikhane wala widget
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
// Markdown parser
import 'package:markdown/markdown.dart' as md;

// OcrResult models
import 'api_service.dart';
// fonts aur rang
import 'theme.dart';

// Markdown ke khaas nishaan (line ke andar)
final _mdInline = RegExp(r'([\\`*_\[\]<>|~=])');
// line ke shuru ke khaas nishaan (#, -, 1.)
final _mdLineStart = RegExp(r'^(\s*)([#>+\-]|\d+[.)])');

/// Escapes Markdown syntax characters so OCR text is shown literally.
// OCR text ke Markdown nishaan escape karna (text jaisa hai waisa dikhe)
String mdEscape(String text, {bool table = false}) {
  // spaces ek, phir nishaan escape
  final t = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).join(' ')
      .replaceAllMapped(_mdInline, (m) => '\\${m[1]}');
  // table nahi to line ka shuru bhi escape
  return table ? t : t.replaceFirstMapped(_mdLineStart, (m) => '${m[1]}\\${m[2]}');
}

/// Markdown for the page. [isLow] marks cells to highlight for review.
// page ka Markdown banana
String pageMarkdown(OcrResult result, {bool Function(double confidence)? isLow}) {
  // ek cell ka text
  String cellText(OcrCell c, {bool table = false}) {
    // escape
    final t = mdEscape(c.text, table: table);
    // kam confidence ho to ==text== (highlight)
    return (isLow != null && isLow(c.confidence)) ? '==$t==' : t;
  }

  // Markdown ke hisse
  final out = <String>[];
  // har block
  for (final block in result.blocks) {
    // table ho to
    if (block.isTable) {
      // kitne columns (kam se kam 1)
      final cols = block.columns < 1 ? 1 : block.columns;
      // table ki lines
      final lines = <String>[];
      // har row
      for (var i = 0; i < block.rows.length; i++) {
        // har column ki jagah
        final slots = List<String>.filled(cols, '');
        // row ka har cell
        for (final c in block.rows[i].cells) {
          // khaali ya bahar ka column chhodo
          if (c.text.isEmpty || c.column >= cols) continue;
          // cell ka text
          final t = cellText(c, table: true);
          // column mein jorna
          slots[c.column] = slots[c.column].isEmpty ? t : '${slots[c.column]} $t';
        }
        // | a | b | row
        lines.add('| ${slots.map((s) => s.isEmpty ? ' ' : s).join(' | ')} |');
        // pehli row ke baad --- line
        if (i == 0) lines.add('|${List.filled(cols, ' --- ').join('|')}|');
      }
      // table jorna
      if (lines.isNotEmpty) out.add(lines.join('\n'));
      // agla block
      continue;
    }
    // aam block ki lines
    final lines = <String>[];
    // har row
    for (final row in block.rows) {
      // row ka text
      final text = row.cells.where((c) => c.text.isNotEmpty).map(cellText).join(' ');
      // khaali chhodo
      if (text.isEmpty) continue;
      // heading ho to
      if (block.type == 'Title') {
        // ## heading
        lines.add('## $text');
      // bullet ho to
      } else if (row.isBullet) {
        // - bullet
        lines.add('- $text');
      // warna
      } else {
        // saada line
        lines.add(text);
      }
    }
    // kuch nahi
    if (lines.isEmpty) continue;
    // heading block
    if (block.type == 'Title') {
      // headings alag alag
      out.add(lines.join('\n\n'));
    // warna
    } else {
      // jori hui lines
      final joined = <String>[];
      // har line
      for (var i = 0; i < lines.length; i++) {
        // line break chahiye? (do saada lines ke beech)
        final hardBreak = i < lines.length - 1 &&
            !lines[i].startsWith('- ') &&
            !lines[i + 1].startsWith('- ');
        // do spaces = Markdown line break
        joined.add(hardBreak ? '${lines[i]}  ' : lines[i]);
      }
      // block jorna
      out.add(joined.join('\n'));
    }
  }
  // poora Markdown
  return out.isEmpty ? '' : '${out.join('\n\n')}\n';
}

/// What is shown, printed and exported for a page: the vision model's
/// corrected Markdown, or the rough draft as Markdown ([isLow] marks the
/// uncertain words of a rough draft).
String displayMarkdown(OcrResult result, {bool Function(double confidence)? isLow}) =>
    pageMarkdown(result, isLow: result.isCorrected ? null : isLow);

/// Page Markdown as the user edits it: without the two trailing spaces
/// that mark the book's line breaks.
// edit ke liye Markdown (line ke aakhir ke spaces hata kar)
String markdownToEditable(String md) =>
    md.split('\n').map((l) => l.trimRight()).join('\n').trim();

// khaas line (#, |, -) pehchanna
final _mdSpecialLine = RegExp(r'^(#|\||[-*+]\s)');

/// Edited text back to page Markdown: every printed line stays its own line
/// (hard break between plain lines, as in [pageMarkdown]).
// edit kiye text ko wapas Markdown
String editableToMarkdown(String text) {
  // lines (Windows newline bhi theek)
  final lines = text.replaceAll('\r\n', '\n').split('\n').map((l) => l.trimRight()).toList();
  // saada line hai?
  bool plain(String l) => l.trim().isNotEmpty && !_mdSpecialLine.hasMatch(l.trim());
  // nayi lines
  final out = [
    // har line
    for (var i = 0; i < lines.length; i++)
      // do saada lines ke beech line break
      i < lines.length - 1 && plain(lines[i]) && plain(lines[i + 1]) ? '${lines[i]}  ' : lines[i],
  ];
  // zyada khaali lines kam karna
  final md = out.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  // Markdown wapas
  return md.isEmpty ? '' : '$md\n';
}

/// The printed lines of page Markdown as plain text (no blank lines; table
/// cells separated by spaces).
// page ki printed lines (saada text, khaali lines nahi)
List<String> printedLines(String markdown) => markdownToPlain(markdown)
    .split('\n')
    .map((l) => l.replaceAll('\t', '   ').trim())
    .where((l) => l.isNotEmpty)
    .toList();

// table ki --- line pehchanna
final _mdTableRule = RegExp(r'^\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?$');
// escape kiye nishaan pehchanna
final _mdEscape = RegExp(r'\\([\\`*_\[\]<>|~=#+\-.!()])');

/// Plain text of page Markdown (for Copy and the master text): headings
/// without '#', bullets as '• ', table cells separated by TAB, inline
/// markers and escapes removed.
// Markdown se saada text
String markdownToPlain(String md) {
  // lines
  final out = <String>[];
  // har line
  for (var line in md.split('\n')) {
    // aakhir ke spaces
    line = line.trimRight();
    // saaf line
    final t = line.trim();
    // table ki --- ya *** line chhodo
    if (_mdTableRule.hasMatch(t) || RegExp(r'^(\*{3,}|-{3,}|_{3,})$').hasMatch(t)) continue;
    // heading
    if (t.startsWith('#')) {
      // # hatana
      line = t.replaceFirst(RegExp(r'^#+\s*'), '');
    // bullet
    } else if (t.startsWith('- ') || t.startsWith('* ') || t.startsWith('+ ')) {
      // • lagana
      line = '• ${t.substring(2)}';
    // table row
    } else if (t.startsWith('|')) {
      // cells tab se alag
      line = t.replaceAll(RegExp(r'^\||\|$'), '').split('|').map((c) => c.trim()).join('\t');
    }
    // bold/highlight nishaan aur escapes hatana
    line = line
        .replaceAll(RegExp(r'(\*\*|__|==)'), '')
        .replaceAllMapped(_mdEscape, (m) => m[1]!);
    // jorna
    out.add(line);
  }
  // saada text
  return out.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
}

/// Most common script on the page ("urdu" / "arabic"), for the reading font.
// page ki zuban (zyada huroof kis ke)
String pageLanguage(OcrResult result) {
  // ginti
  var urdu = 0, arabic = 0;
  // har cell
  for (final c in result.cells) {
    // Arabic huroof
    if (c.language == 'arabic') arabic += c.text.length;
    // Urdu huroof
    if (c.language == 'urdu') urdu += c.text.length;
  }
  // zyada wali
  return arabic > urdu ? 'arabic' : 'urdu';
}

/// Renders page Markdown right-to-left in the book's reading font.
// MarkdownPage: page ka Markdown right to left dikhana
class MarkdownPage extends StatelessWidget {
  // constructor
  const MarkdownPage(
      {super.key, required this.markdown, required this.language, this.paper = false});

  // Markdown
  final String markdown;
  // zuban
  final String language;

  /// Printed look (dark text on white, for the PDF) instead of the app's
  /// gold-on-navy look.
  // PDF ke liye kaghaz wala rang?
  final bool paper;

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // text ka rang
    final ink = paper ? Colors.black : HarfColors.ink;
    // heading ka rang
    final accent = paper ? HarfColors.navy : HarfColors.brightGold;
    // aam font
    final base = scriptStyle(language, size: paper ? 16 : 18, color: ink);
    // heading ka style
    TextStyle heading(double scale) => base.copyWith(
        fontSize: (base.fontSize ?? 18) * scale, fontWeight: FontWeight.w700, color: accent);
    // Markdown ka style
    final sheet = MarkdownStyleSheet(
      // paragraph
      p: base,
      // Every heading level in the reading font (Gemini uses # .. ###),
      // centred like headings in the book.
      // h1
      h1: heading(1.3),
      // h2
      h2: heading(1.22),
      // h3
      h3: heading(1.15),
      // h4
      h4: heading(1.1),
      // h5
      h5: heading(1.05),
      // h6
      h6: heading(1.0),
      // headings beech mein
      h1Align: WrapAlignment.center,
      h2Align: WrapAlignment.center,
      h3Align: WrapAlignment.center,
      h4Align: WrapAlignment.center,
      h5Align: WrapAlignment.center,
      h6Align: WrapAlignment.center,
      // bold
      strong: const TextStyle(fontWeight: FontWeight.w700),
      // bullet ka rang
      listBullet: base.copyWith(color: paper ? Colors.black : HarfColors.gold),
      // table heading
      tableHead: base,
      // table body
      tableBody: base,
      // table border
      tableBorder: TableBorder.all(
          color: paper ? Colors.black54 : HarfColors.gold.withValues(alpha: 0.45), width: 0.8),
      // cell padding
      tableCellsPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      // column ki chaudai text jitni
      tableColumnWidth: const IntrinsicColumnWidth(),
      // blocks ke beech faasla
      blockSpacing: 10,
      // shuru se
      textAlign: WrapAlignment.start,
    );
    // Markdown widget
    final body = MarkdownBody(
      // Arabic lines par nishaan
      data: markArabicLines(markdown),
      // style
      styleSheet: sheet,
      // Markdown ke qawaid
      extensionSet: md.ExtensionSet(
        // GitHub wale block qawaid
        md.ExtensionSet.gitHubFlavored.blockSyntaxes,
        // Arabic aur highlight ke qawaid bhi
        [_ArabicSyntax(), _MarkSyntax(), ...md.ExtensionSet.gitHubFlavored.inlineSyntaxes],
      ),
      // khaas nishaanon ke builders
      builders: {'mark': _MarkBuilder(), 'ar': _ArabicBuilder()},
    );
    // PDF ho to seedha right to left
    if (paper) return Directionality(textDirection: TextDirection.rtl, child: body);
    // app mein
    return Directionality(
      // right to left
      textDirection: TextDirection.rtl,
      // side mein scroll
      child: SingleChildScrollView(
        // Wide lines / tables scroll instead of overflowing. Right-to-left, a
        // horizontal scroll view already starts at the RIGHT edge, where
        // Urdu/Arabic lines begin ("reverse" would start it at the left).
        // horizontal
        scrollDirection: Axis.horizontal,
        // kam se kam chaudai
        child: ConstrainedBox(
          // screen jitni
          constraints: BoxConstraints(minWidth: MediaQuery.sizeOf(context).width - 72),
          // text jitna
          child: IntrinsicWidth(child: body),
        ),
      ),
    );
  }
}

// sirf Arabic wale huroof
final _arabicOnly = RegExp(r'[\u0643\u064A\u0629\u0649\u0623\u0625]'); // ك ي ة ى أ إ
// harakat
final _harakat = RegExp(r'[\u064B-\u0652\u0670]');
// huroof
final _letters = RegExp(r'[\u0621-\u064A\u0671-\u06D3]');

/// True for Arabic text (Quran verses, duas): vocalised (one haraka per 4
/// letters or more) or with Arabic-only letters. Same rule as the server's
/// ``looks_arabic``.
// text Arabic hai? (server ke looks_arabic jaisa)
bool looksArabic(String text) {
  // kitne huroof
  final letters = _letters.allMatches(text).length;
  // bohat kam
  if (letters < 3) return false;
  // Arabic huroof 8% ya harakat 25%
  return _arabicOnly.allMatches(text).length / letters >= 0.08 ||
      _harakat.allMatches(text).length / letters >= 0.25;
}

// Arabic line ke nishaan (kitab mein kabhi nahi aate)
const _arOpen = '\u2045', _arClose = '\u2046'; // ⁅ ⁆ - never in book text

/// Wraps the text of Arabic lines in ⁅...⁆ so they are drawn in Naskh (as
/// Arabic is printed) while Urdu lines stay in Nastaliq. Table rows are
/// left alone (they mix both scripts by cell).
// Arabic lines ko nishaanon mein band karna (Naskh font ke liye)
String markArabicLines(String markdown) => markdown.split('\n').map((line) {
      // line ka shuru, text, aakhir
      final m = RegExp(r'^(\s*(?:#{1,6}\s+|[-*+]\s+)?)(.*?)(\s*)$').firstMatch(line)!;
      // text
      final body = m[2]!;
      // khaali, table ya Arabic nahi to waisi hi
      if (body.isEmpty || body.startsWith('|') || !looksArabic(body)) return line;
      // nishaan lagana
      return '${m[1]}$_arOpen${body.replaceAll(_arOpen, '').replaceAll(_arClose, '')}$_arClose${m[3]}';
    }).join('\n');

/// `⁅text⁆` -> `<ar>text</ar>`
// _ArabicSyntax: nishaan wala text -> ar element
class _ArabicSyntax extends md.InlineSyntax {
  // pattern
  _ArabicSyntax() : super('$_arOpen([^$_arClose]*)$_arClose');

  // mila to
  @override
  // onMatch
  bool onMatch(md.InlineParser parser, Match match) {
    // ar element
    parser.addNode(md.Element.text('ar', match[1]!));
    // ho gaya
    return true;
  }
}

// _ArabicBuilder: ar element ko Naskh font mein
class _ArabicBuilder extends MarkdownElementBuilder {
  // build
  @override
  // element ke baad
  Widget? visitElementAfterWithContext(BuildContext context, md.Element element,
      TextStyle? preferredStyle, TextStyle? parentStyle) {
    // upar ka style
    final style = parentStyle ?? preferredStyle ?? const TextStyle();
    // Naskh font
    final naskh = scriptStyle('arabic', size: style.fontSize ?? 18, color: style.color)
        .copyWith(fontWeight: style.fontWeight);
    // text
    return Text.rich(TextSpan(text: element.textContent, style: naskh));
  }
}

/// ==text== -> <mark>text</mark>
// _MarkSyntax: ==text== -> mark
class _MarkSyntax extends md.InlineSyntax {
  // pattern
  _MarkSyntax() : super(r'==([^=\n]+)==');

  // mila to
  @override
  // onMatch
  bool onMatch(md.InlineParser parser, Match match) {
    // mark element
    parser.addNode(md.Element.text('mark', match[1]!));
    // ho gaya
    return true;
  }
}

// _MarkBuilder: mark ko rangeen background
class _MarkBuilder extends MarkdownElementBuilder {
  // build
  @override
  // element ke baad
  Widget? visitElementAfterWithContext(BuildContext context, md.Element element,
      TextStyle? preferredStyle, TextStyle? parentStyle) {
    // text
    return Text.rich(TextSpan(
      // text
      text: element.textContent,
      // kam confidence ka rang
      style: (parentStyle ?? preferredStyle)?.copyWith(backgroundColor: HarfColors.lowConfidence),
    ));
  }
}
