// page_capture.dart
//
// Renders book pages exactly as the app shows them (same fonts - Nastaliq
// for Urdu, Naskh for Arabic - same line breaks, bullets and tables) as
// dark text on white paper, and turns them into images for the PDF.
// Flutter's own text engine shapes the Urdu/Arabic letters, so the PDF
// looks the same as the extracted text in the app.
//
// Every page is drawn in its own off-screen render tree (not on the
// visible screen), so nothing on the screen can hide or blank it.
//
// The rows of text are found in the image, and every printed line of the
// page is given its place on a sheet: the PDF writes the text there
// invisibly, so it can be searched.

// math (max/min)
import 'dart:math' as math;
// byte lists
import 'dart:typed_data';
// images aur canvas
import 'dart:ui' as ui;

// Flutter widgets
import 'package:flutter/material.dart';
// render tree
import 'package:flutter/rendering.dart';
// Google fonts
import 'package:google_fonts/google_fonts.dart';

// books
import 'book_session.dart';
// Markdown dikhana
import 'page_markdown.dart';
// fonts
import 'theme.dart';

/// Content area of an A4 PDF page (height / width), used to cut long pages.
// A4 page ke text area ki oonchai/chaudai ka tanasub
const double kA4ContentRatio = (842.0 - 30 - 40 - 30) / (595.0 - 2 * 40);

/// Logical width a page is laid out at (about the width of a phone screen,
/// so lines wrap like in the app).
// page kis chaudai par banaya jaye (phone jitna)
const double kPrintWidth = 420;
// image ki resolution (3x)
const double _pixelRatio = 3;

/// Left / right padding of a printed page (logical pixels, see [PrintedPage]).
// page ke bayein/daayein faasla
const double _printPadding = 14;

/// A printed line on a sheet: its text and its top / bottom (pixels of the
/// sheet's image).
// SheetLine: sheet par ek line aur us ki jagah
class SheetLine {
  // constructor
  const SheetLine(this.text, this.top, this.bottom);

  // line ka text
  final String text;
  // upar
  final double top;
  // neeche
  final double bottom;
}

/// One A4 sheet of a book page: the PNG image and the lines on it.
// PageSheet: ek A4 sheet ki image aur lines
class PageSheet {
  // constructor
  const PageSheet(this.png, this.width, this.height,
      {this.lines = const [], this.textLeft = 0, double? textRight})
      // textRight na ho to poori chaudai
      : textRight = textRight ?? width + 0.0;

  // PNG image
  final Uint8List png;
  // chaudai
  final int width;
  // oonchai
  final int height;
  // lines
  final List<SheetLine> lines;

  /// Where the text is, left to right (pixels of the image).
  // text kahan se shuru
  final double textLeft;
  // text kahan khatam
  final double textRight;
}

/// Thrown when a page was rendered without any visible text.
// BlankPageException: page khaali bana
class BlankPageException implements Exception {
  // constructor
  const BlankPageException(this.page);
  // page number
  final int page;

  // message
  @override
  // text
  String toString() => 'Page $page rendered empty';
}

/// A page as it is printed: dark text on white paper.
// PrintedPage: safed kaghaz par kaala text
class PrintedPage extends StatelessWidget {
  // constructor
  const PrintedPage({super.key, required this.page, this.width = kPrintWidth});

  // page
  final BookPage page;
  // chaudai
  final double width;

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // dabba
    return Container(
      // chaudai
      width: width,
      // safed
      color: Colors.white,
      // faasla
      padding: const EdgeInsets.fromLTRB(_printPadding, 10, _printPadding, 14),
      // page Markdown mein
      child: MarkdownPage(
        // Markdown
        markdown: page.markdown,
        // zuban
        language: pageLanguage(page.result),
        // kaghaz wale rang
        paper: true,
      ),
    );
  }
}

/// Renders every page; returns, per book page, one or more sheets (PNG
/// slices that each fit on one A4 sheet, with their lines). Throws
/// [BlankPageException] if a page with text came out empty (the caller then
/// uses the text-based PDF).
// saare pages ki images banana
Future<List<List<PageSheet>>> capturePages(BuildContext context, List<BookPage> pages) async {
  // Google fonts istemal ho to
  if (harfUseGoogleFonts) {
    // Ask for both reading fonts, then wait until they are loaded.
    // Urdu font mangwana
    scriptStyle('urdu');
    // Arabic font mangwana
    scriptStyle('arabic');
    // load hone ka intezar
    await GoogleFonts.pendingFonts();
  }
  // nateeje
  final out = <List<PageSheet>>[];
  // har page
  for (final page in pages) {
    // screen band ho gayi
    if (!context.mounted) throw StateError('Export screen closed');
    // page ki image banana (screen se bahar)
    final image = await renderOffscreen(context, PrintedPage(page: page), kPrintWidth);
    // koshish
    try {
      // A4 tukde banana
      out.add(await _slices(image, printedLines(page.markdown), pageNumber: page.number));
    // aakhir mein
    } finally {
      // image khatam
      image.dispose();
    }
  }
  // sheets
  return out;
}

/// Lays out and paints [widget] in a separate render tree [width] logical
/// pixels wide (height = whatever the widget needs) and returns the image.
// sirf tests ke liye bahar
@visibleForTesting
// widget ko alag render tree mein bana kar image lena
Future<ui.Image> renderOffscreen(BuildContext context, Widget widget, double width) async {
  // image lene wala dabba
  final boundary = RenderRepaintBoundary();
  // root view
  final renderView = RenderView(
    // screen
    view: View.of(context),
    // upar beech mein widget
    child: RenderPositionedBox(alignment: Alignment.topCenter, heightFactor: 1, child: boundary),
    // size ki hadd
    configuration: ViewConfiguration(
      // logical size
      logicalConstraints: BoxConstraints(maxWidth: width, maxHeight: 100000),
      // physical size
      physicalConstraints:
          BoxConstraints(maxWidth: width * _pixelRatio, maxHeight: 100000 * _pixelRatio),
      // resolution
      devicePixelRatio: _pixelRatio,
    ),
  );
  // layout/paint chalane wala
  final pipelineOwner = PipelineOwner()..rootNode = renderView;
  // pehla frame tayyar
  renderView.prepareInitialFrame();
  // widgets banane wala
  final buildOwner = BuildOwner(focusManager: FocusManager());
  // widget ko tree se jorna
  final root = RenderObjectToWidgetAdapter<RenderBox>(
    // dabba
    container: boundary,
    // app ka theme saath
    child: InheritedTheme.captureAll(
      // context
      context,
      // screen ki maloomat
      MediaQuery(
        // data
        data: MediaQuery.of(context),
        // direction
        child: Directionality(
          // right to left
          textDirection: TextDirection.rtl,
          // safed background
          child: Material(color: Colors.white, child: widget),
        ),
      ),
    ),
  ).attachToRenderTree(buildOwner);
  // widgets banana
  buildOwner.buildScope(root);
  // tree mukammal
  buildOwner.finalizeTree();
  // layout
  pipelineOwner.flushLayout();
  // compositing
  pipelineOwner.flushCompositingBits();
  // paint
  pipelineOwner.flushPaint();
  // image lena
  final image = await boundary.toImage(pixelRatio: _pixelRatio);
  // Tear the temporary tree down.
  // temporary tree khatam
  root.update(RenderObjectToWidgetAdapter<RenderBox>(container: boundary));
  // mukammal
  buildOwner.finalizeTree();
  // image wapas
  return image;
}

/// Places the page's printed [lines] on the rows of text found in its image
/// ([bands]: top / bottom pixel of each row): one line per row when the
/// numbers match, else (a long line wrapped onto two rows, a table drawn as
/// one block ...) each line gets a share of the text area by its length.
// sirf tests ke liye bahar
@visibleForTesting
// lines ko image ki text rows par rakhna
List<SheetLine> placeLines(List<String> lines, List<(int, int)> bands) {
  // kuch nahi
  if (lines.isEmpty || bands.isEmpty) return const [];
  // lines aur rows barabar
  if (lines.length == bands.length) {
    // har line ek row par
    return [
      // har line
      for (var i = 0; i < lines.length; i++)
        // line aur row
        SheetLine(lines[i], bands[i].$1.toDouble(), bands[i].$2.toDouble()),
    ];
  }
  // text area ka upar aur neeche
  final top = bands.first.$1.toDouble(), bottom = bands.last.$2.toDouble();
  // kul huroof
  final total = lines.fold<int>(0, (n, l) => n + l.length);
  // shuru
  var y = top;
  // har line ko lambai ke hisaab se hissa
  return [
    // har line
    for (final l in lines)
      // line aur us ka hissa
      SheetLine(l, y, y += (bottom - top) * l.length / total),
  ];
}

/// Cuts a tall page into A4-sized slices, preferring a blank row between
/// two lines so no line of text is cut in half, and puts each of the page's
/// [lines] on the slice where it is drawn.
// lamba page A4 tukdon mein kaatna
Future<List<PageSheet>> _slices(ui.Image image, List<String> lines, {required int pageNumber}) async {
  // text hai to siyahi zaroori
  final requireInk = lines.isNotEmpty;
  // image ka size
  final w = image.width, h = image.height;
  // ek sheet ki zyada se zyada oonchai
  final maxH = (w * kA4ContentRatio).floor();
  // image ke raw pixels
  final raw = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  // row khaali (safed) hai?
  bool blankRow(int y) {
    // har doosra pixel
    for (var x = 0; x < w; x += 2) {
      // pixel ka index
      final i = (y * w + x) * 4;
      // safed nahi
      if (raw.getUint8(i) < 245 || raw.getUint8(i + 1) < 245 || raw.getUint8(i + 2) < 245) {
        // khaali nahi
        return false;
      }
    }
    // khaali
    return true;
  }

  // text hona chahiye
  if (requireInk) {
    // siyahi mili?
    var ink = false;
    // har teesri row
    for (var y = 0; y < h && !ink; y += 3) {
      // check
      ink = !blankRow(y);
    }
    // kuch nahi bana = error
    if (!ink) throw BlankPageException(pageNumber);
  }

  // kahan kaatna hai
  final cuts = <int>[0];
  // jab tak baaki hissa bara hai
  while (h - cuts.last > maxH) {
    // pehle poori oonchai par
    var cut = cuts.last + maxH;
    // peeche khaali row dhoondna
    for (var y = cut; y > cuts.last + maxH * 3 ~/ 4; y--) {
      // khaali row
      if (blankRow(y)) {
        // wahan kaato
        cut = y;
        // ruk jao
        break;
      }
    }
    // cut jorna
    cuts.add(cut);
  }
  // aakhir
  cuts.add(h);

  // Rows of text: inked rows, with gaps of up to 3 logical pixels (between
  // the dots and the letters of a line) closed.
  // text rows
  final bands = <(int, int)>[];
  // 3 pixel tak ka faasla jor dena
  const gap = 3 * _pixelRatio;
  // row ka shuru
  int? start;
  // aakhri siyahi wali row
  var last = -1000;
  // har row
  for (var y = 0; y < h; y++) {
    // khaali chhodo
    if (blankRow(y)) continue;
    // bara faasla = nayi row
    if (start != null && y - last > gap) {
      // pichli row jorna
      bands.add((start, last + 1));
      // reset
      start = null;
    }
    // shuru
    start ??= y;
    // aakhri
    last = y;
  }
  // aakhri row
  if (start != null) bands.add((start, last + 1));
  // lines rows par
  final placed = placeLines(lines, bands);

  // sheets
  final sheets = <PageSheet>[];
  // har tukda
  for (var i = 0; i < cuts.length - 1; i++) {
    // tukde ka upar aur oonchai
    final top = cuts[i], sliceH = cuts[i + 1] - cuts[i];
    // nayi tasveer
    final recorder = ui.PictureRecorder();
    // tukda kaat kar banana
    Canvas(recorder).drawImageRect(
      // image
      image,
      // kahan se
      Rect.fromLTWH(0, top.toDouble(), w.toDouble(), sliceH.toDouble()),
      // kahan
      Rect.fromLTWH(0, 0, w.toDouble(), sliceH.toDouble()),
      // paint
      Paint(),
    );
    // tukde ki image
    final slice = await recorder.endRecording().toImage(w, sliceH);
    // PNG mein
    final png = await slice.toByteData(format: ui.ImageByteFormat.png);
    // khatam
    slice.dispose();
    // tukde ka neeche
    final bottom = cuts[i + 1];
    // sheet jorna
    sheets.add(PageSheet(
      // PNG bytes
      png!.buffer.asUint8List(),
      // chaudai
      w,
      // oonchai
      sliceH,
      // is tukde ki lines
      lines: [
        // har line
        for (final l in placed)
          // jis ka beech is tukde mein
          if ((l.top + l.bottom) / 2 >= top && (l.top + l.bottom) / 2 < bottom)
            // tukde ke hisaab se jagah
            SheetLine(l.text, math.max(0, l.top - top), math.min(sliceH.toDouble(), l.bottom - top)),
      ],
      // text bayein
      textLeft: _printPadding * _pixelRatio,
      // text daayein
      textRight: w - _printPadding * _pixelRatio,
    ));
  }
  // sheets
  return sheets;
}
