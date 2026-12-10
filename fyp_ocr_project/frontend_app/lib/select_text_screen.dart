// select_text_screen.dart
//
// Page 3 - Select text (like Google Lens).
// The whole photo is sent to the backend and read; every recognised word is
// then laid over the photo. The user puts a finger on the FIRST word and
// drags to the LAST word - everything in between (in reading order, across
// lines) is selected. The gold handles can be dragged to adjust the
// selection, a magnifier shows the words under the finger, and
// "Add to Book" appends the selected text as the next book page.

// StreamSubscription
import 'dart:async';
// File
import 'dart:io';
// math (min/max)
import 'dart:math' as math;

// Flutter widgets
import 'package:flutter/material.dart';
// Clipboard aur PlatformException
import 'package:flutter/services.dart';
// camera/gallery
import 'package:image_picker/image_picker.dart';
// share
import 'package:share_plus/share_plus.dart';

import 'api_service.dart';
// settings
import 'app_settings.dart';
// kai photos wali screen
import 'batch_scan_screen.dart';
// books
import 'book_session.dart';
// photo preview screen
import 'photo_preview_screen.dart';
// rang aur fonts
import 'theme.dart';

// SelectTextScreen: photo par text select karna
class SelectTextScreen extends StatefulWidget {
  // constructor
  const SelectTextScreen(
      {super.key, required this.image, required this.session, required this.settings});

  // photo
  final File image;
  // book
  final BookSession session;
  // settings
  final AppSettings settings;

  /// Picks a photo (camera or gallery), shows it for rotate / crop /
  /// retake, opens the selection screen and returns true if a page was
  /// added to the book. "Scan again" on the result starts over.
  // Scan again ka nishaan
  static const scanAgain = 'again';

  // photo le kar select screen tak ka poora raasta
  static Future<bool> pickAndSelect(BuildContext context,
      {required ImageSource source,
      required BookSession session,
      required AppSettings settings}) async {
    // message dikhane wala (pehle rakh lo)
    final messenger = ScaffoldMessenger.of(context);
    // navigator (pehle rakh lo)
    final navigator = Navigator.of(context);
    // koshish
    try {
      // gallery ki pehli photo
      XFile? first;
      // gallery ho to
      if (source == ImageSource.gallery) {
        // Gallery: several pages at once (camera stays one photo).
        // kai photos chunna
        final picked = await ImagePicker().pickMultiImage(
          // zyada se zyada 5
          limit: maxBatchPages,
          // extra maloomat nahi
          requestFullMetadata: false,
          // chaudai
          maxWidth: 2400,
          // oonchai
          maxHeight: 2400,
          // quality
          imageQuality: 92,
        );
        // kitni photos: koi nahi, ek ya kai
        final (route, files) = galleryRoute(picked);
        // kuch na chuna
        if (route == GalleryRoute.none) return false;
        // 5 se zyada chuni
        if (picked.length > maxBatchPages) {
          // batana ke pehli 5 parhi jayengi
          messenger.showSnackBar(SnackBar(
              content: Text('${picked.length} photos chosen - the first $maxBatchPages are read')));
        }
        // kai photos
        if (route == GalleryRoute.batch) {
          // batch screen kholna
          final added = await navigator.push<bool>(MaterialPageRoute(
            builder: (_) => BatchScanScreen(
                images: [for (final f in files) File(f.path)], session: session, settings: settings),
          ));
          // pages jure?
          return added == true;
        }
        // ek photo
        first = files.single;
      }
      // jab tak user scan again kare
      while (true) {
        // photo (gallery wali ya camera se nayi)
        final XFile? photo = first ??
            await ImagePicker().pickImage(
              source: source,
              preferredCameraDevice: CameraDevice.rear,
              requestFullMetadata: false,
              // At most 2400 px: plenty for small print (the server reads pages at
              // 2000 px) and the upload is several times smaller and faster.
              maxWidth: 2400,
              maxHeight: 2400,
              imageQuality: 92,
            );
        // agli dafa nayi photo
        first = null; // "Scan again" picks one new photo
        // cancel
        if (photo == null) return false; // user cancelled
        // preview screen (ghumana/crop)
        final ready = await navigator.push<File>(MaterialPageRoute(
          builder: (_) => PhotoPreviewScreen(image: File(photo.path), source: source),
        ));
        // preview se wapas
        if (ready == null) return false; // back from the preview
        // select screen kholna
        final result = await navigator.push<Object>(MaterialPageRoute(
          builder: (_) => SelectTextScreen(image: ready, session: session, settings: settings),
        ));
        // page jur gaya
        if (result == true) return true;
        // scan again nahi to khatam
        if (result != scanAgain) return false;
      }
    // camera/gallery na khula
    } on PlatformException catch (e) {
      // message
      messenger.showSnackBar(SnackBar(
          content: Text(
              'Could not open ${source == ImageSource.camera ? 'camera' : 'gallery'}: ${e.message}')));
      // kuch nahi jura
      return false;
    }
  }

  // state
  @override
  // state banana
  State<SelectTextScreen> createState() => _SelectTextScreenState();
}

// gallery ke teen raaste
enum GalleryRoute { none, single, batch }

/// Photos picked from the gallery: none (cancelled), one (the single-page
/// flow) or several (the batch screen; at most [maxBatchPages], the first ones).
// photos ki ginti se raasta chunna
(GalleryRoute, List<T>) galleryRoute<T>(List<T> picked) {
  // pehli 5
  final files = picked.take(maxBatchPages).toList();
  // raasta aur files
  return (
    // 0, 1 ya kai
    switch (files.length) { 0 => GalleryRoute.none, 1 => GalleryRoute.single, _ => GalleryRoute.batch },
    // files
    files
  );
}

/// One selectable word laid over the photo (image pixel coordinates).
// _Word: photo par ek lafz
class _Word {
  // constructor
  const _Word(this.block, this.row, this.cell, this.text, this.rect);

  // block, row, cell
  final int block, row, cell;
  // lafz
  final String text;
  // photo par jagah
  final Rect rect;
}

// screen ke teen haal: parh rahe, chun rahe, fail
enum _Phase { reading, selecting, failed }

// screen ki state
class _SelectTextScreenState extends State<SelectTextScreen> {
  StreamSubscription<OcrEvent>? _scan;
  // abhi parh rahe
  _Phase _phase = _Phase.reading;
  // ek dafa khud dobara koshish
  bool _retried = false; // one automatic retry after finding the server again
  bool _adding = false; // a partial selection is being corrected
  // favourite?
  bool _favorite = false; // the page is saved as a favourite scan
  String _stage = ''; // 'ai_correcting' (vision model) or 'searching' (server)
  // error message
  String _error = '';
  // server ka nateeja
  OcrResult? _result;
  // saare lafz
  List<_Word> _words = const [];
  // lines ke dabbe
  List<Rect> _boxes = const []; // line / table-cell boxes, shown on the photo

  // Selection = words [min(_anchor,_focus) .. max(_anchor,_focus)].
  // selection ka shuru
  int? _anchor;
  // selection ka aakhir
  int? _focus;
  // ungli kahan hai (magnifier ke liye)
  Offset? _finger; // screen position while dragging (for the magnifier)

  // chhota index
  int? get _lo => _anchor == null ? null : math.min(_anchor!, _focus!);
  // bara index
  int? get _hi => _anchor == null ? null : math.max(_anchor!, _focus!);
  // kuch chuna hai?
  bool get _hasSelection => _anchor != null;
  // kitne lafz chune
  int get _selectedCount => _hasSelection ? _hi! - _lo! + 1 : 0;

  // shuru
  @override
  // initState
  void initState() {
    // parent
    super.initState();
    // parhna shuru
    _read();
  }

  // band karte waqt
  @override
  // dispose
  void dispose() {
    // parhna band
    _scan?.cancel();
    // parent
    super.dispose();
  }

  // ------------------------------------------------------------- reading

  // photo parhwana
  void _read() {
    // purana band
    _scan?.cancel();
    // sab reset
    setState(() {
      // parh rahe
      _phase = _Phase.reading;
      // nateeja khaali
      _result = null;
      // lafz khaali
      _words = const [];
      // dabbe khaali
      _boxes = const [];
      // selection khaali
      _anchor = _focus = null;
      // stage khaali
      _stage = '';
    });
    _scan = widget.settings.api
        .scanStream(widget.image,
            language: widget.settings.language.apiValue, aiCorrect: widget.settings.aiCorrect)
        .listen(
      // har event par
      (event) {
        // screen band
        if (!mounted) return;
        // update
        setState(() {
          // event ki qisam
          switch (event) {
            // page ka dhancha mila
            case LayoutEvent(:final result):
              // nateeja rakhna
              _result = result;
            // ek dabba parha gaya
            case CellEvent(:final block, :final row, :final index, :final cell):
              // nateeja
              final r = _result;
              // sahi jagah
              if (r != null && block < r.blocks.length) {
                // row ke cells
                final cells = r.blocks[block].rows[row].cells;
                // cell badalna
                if (index < cells.length) cells[index] = cell;
              }
            // halat badli
            case StatusEvent(:final stage):
              // stage
              _stage = stage;
            // parhna mukammal
            case DoneEvent(:final result):
              // nateeja
              _result = result;
              // lafz banana
              _words = _buildWords(result);
              // dabbe
              _boxes = [
                // har cell
                for (final c in result.cells)
                  // text ho to dabba
                  if (c.text.isNotEmpty) Rect.fromLTRB(c.bbox.x1, c.bbox.y1, c.bbox.x2, c.bbox.y2),
              ];
              // ab chunna
              _phase = _Phase.selecting;
              // lafz hain to
              if (_words.isNotEmpty) {
                // poora page chuna hua
                _anchor = 0; // whole page selected: "Add to Book" adds the corrected page
                // aakhri lafz tak
                _focus = _words.length - 1;
              }
          }
        });
      },
      onError: (Object e) async {
        // screen band
        if (!mounted) return;
        final unreachable = e is ApiException &&
            (e.message.startsWith('Cannot reach') || e.message.startsWith('The server did not respond')) &&
            !_retried;
        // server nahi mila
        if (unreachable) {
          // Server not reachable (restarted / new IP): look for it on the
          // Wi-Fi network and try once more before showing an error.
          // dobara nahi
          _retried = true;
          // searching dikhana
          setState(() => _stage = 'searching');
          if (await widget.settings.discoverServer() && mounted) {
            // dobara parhna
            _read();
            // khatam
            return;
          }
        }
        // screen band
        if (!mounted) return;
        // update
        setState(() {
          // fail
          _phase = _Phase.failed;
          _error = e is ApiException ? e.message : 'Reading failed: $e';
          // server na mila ho to
          if (unreachable) {
            // hidayat jorna
            _error += '\n\nThe HarfScan server was not found on this Wi-Fi. Make sure the PC '
                'is on, the server window is open, and the phone is on the same Wi-Fi.';
          }
        });
      },
      // error par band
      cancelOnError: true,
    );
  }

  /// Splits every recognised box into words. The backend reads whole boxes
  /// (a line or part of a line); each word gets a share of the box width
  /// proportional to its length, right-to-left as Urdu/Arabic is written.
  // har dabbe ko lafzon mein torna
  static List<_Word> _buildWords(OcrResult r) {
    // lafz
    final words = <_Word>[];
    // har block
    for (var b = 0; b < r.blocks.length; b++) {
      // rows
      final rows = r.blocks[b].rows;
      // har row
      for (var ri = 0; ri < rows.length; ri++) {
        // cells
        final cells = rows[ri].cells;
        // har cell
        for (var ci = 0; ci < cells.length; ci++) {
          // cell
          final cell = cells[ci];
          // lafz alag
          final parts = cell.text.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
          // khaali
          if (parts.isEmpty) continue;
          // cell ka dabba
          final box = Rect.fromLTRB(cell.bbox.x1, cell.bbox.y1, cell.bbox.x2, cell.bbox.y2);
          // dabba lafzon mein baantna
          final rects = _splitBox(box, parts, r.rotation);
          // har lafz
          for (var i = 0; i < parts.length; i++) {
            // jorna
            words.add(_Word(b, ri, ci, parts[i], rects[i]));
          }
        }
      }
    }
    // lafz
    return words;
  }

  // dabbe ko lafzon ki lambai ke hisaab se baantna
  static List<Rect> _splitBox(Rect box, List<String> parts, int rotation) {
    // A sideways photo (90/270, or a tall line box when the page was read
    // as photographed): text runs vertically - keep the whole box for each
    // word rather than guessing.
    // tircha/khara text?
    final vertical = rotation % 180 != 0 || (parts.length > 1 && box.height > box.width * 1.5);
    // ek lafz ya khara = poora dabba
    if (parts.length == 1 || vertical) return [for (final _ in parts) box];
    // kul huroof + spaces
    final total = parts.fold<int>(0, (n, p) => n + p.length) + parts.length - 1;
    // hisse
    final rects = <Rect>[];
    // kahan tak
    var cum = 0;
    // har lafz
    for (final p in parts) {
      // shuru aur aakhir (fraction)
      final a = cum / total, e = (cum + p.length) / total;
      // aage
      cum += p.length + 1;
      // seedha ya ulta
      rects.add(rotation == 0
          // upright page: first word on the right
          ? Rect.fromLTRB(box.right - e * box.width, box.top, box.right - a * box.width, box.bottom)
          // upside-down photo: first word on the left
          : Rect.fromLTRB(box.left + a * box.width, box.top, box.left + e * box.width, box.bottom));
    }
    // hisse
    return rects;
  }

  // ----------------------------------------------------------- selection

  /// Word under (or nearest to) [p], in image coordinates.
  // ungli ke neeche (ya qareeb) wala lafz
  int? _wordAt(Offset p) {
    // koi lafz nahi
    if (_words.isEmpty) return null;
    // behtareen
    var best = 0;
    // faasla
    var bestDist = double.infinity;
    // har lafz
    for (var i = 0; i < _words.length; i++) {
      // dabba
      final r = _words[i].rect;
      // andar hai
      if (r.contains(p)) return i;
      // x faasla
      final dx = math.max(0.0, math.max(r.left - p.dx, p.dx - r.right));
      // y faasla
      final dy = math.max(0.0, math.max(r.top - p.dy, p.dy - r.bottom));
      // faasla (wahi line behtar)
      final d = dx * dx + dy * dy * 4; // prefer the same line
      // qareeb
      if (d < bestDist) {
        // yaad
        bestDist = d;
        // yaad
        best = i;
      }
    }
    // sab se qareeb
    return best;
  }

  /// Start handle sits before the first word, end handle after the last
  /// (reading direction right-to-left on an upright page).
  // shuru wala handle
  Offset _startHandle(double scale) {
    // pehla lafz
    final r = _words[_lo!].rect;
    // seedha page?
    final upright = (_result?.rotation ?? 0) != 180;
    // daayein upar ya bayein upar
    return (upright ? r.topRight : r.topLeft) * scale;
  }

  // aakhir wala handle
  Offset _endHandle(double scale) {
    // aakhri lafz
    final r = _words[_hi!].rect;
    // seedha page?
    final upright = (_result?.rotation ?? 0) != 180;
    // bayein neeche ya daayein neeche
    return (upright ? r.bottomLeft : r.bottomRight) * scale;
  }

  // drag shuru
  void _onPanStart(Offset local, double scale) {
    // kaunsa lafz
    final idx = _wordAt(local / scale);
    // koi nahi
    if (idx == null) return;
    // update
    setState(() {
      // ungli
      _finger = local;
      // shuru handle pakra
      if (_hasSelection && (local - _startHandle(scale)).distance < 36) {
        // aakhir ko anchor
        _anchor = _hi; // drag the start handle
        // shuru ko focus
        _focus = _lo;
      // aakhir handle pakra
      } else if (_hasSelection && (local - _endHandle(scale)).distance < 36) {
        // shuru ko anchor
        _anchor = _lo; // drag the end handle
        // aakhir ko focus
        _focus = _hi;
      // warna
      } else {
        // naya selection
        _anchor = _focus = idx; // new selection from the first word
      }
    });
  }

  // drag jaari
  void _onPanUpdate(Offset local, double scale) {
    // kaunsa lafz
    final idx = _wordAt(local / scale);
    // koi nahi
    if (idx == null) return;
    // update
    setState(() {
      // ungli
      _finger = local;
      // aakhir badalna
      _focus = idx;
    });
  }

  // tap
  void _onTap(Offset local, double scale) {
    // kaunsa lafz
    final idx = _wordAt(local / scale);
    // koi nahi
    if (idx == null) return;
    // update
    setState(() {
      // wahi akela lafz
      if (_selectedCount == 1 && _lo == idx) {
        // selection hatana
        _anchor = _focus = null;
      // warna
      } else {
        // sirf yeh lafz
        _anchor = _focus = idx;
      }
    });
  }

  // sab chunna
  void _selectAll() => setState(() {
        // pehla
        _anchor = 0;
        // aakhri
        _focus = _words.length - 1;
      });

  // selection hatana
  void _clear() => setState(() => _anchor = _focus = null);

  /// The page restricted to the selected words, keeping lines, blocks,
  /// bullets and table columns, so the book shows it with its structure.
  // sirf chune lafzon wala page (dhancha bacha kar)
  OcrResult _selectionResult() {
    // nateeja
    final r = _result!;
    // poora page
    if (_lo == 0 && _hi == _words.length - 1) return r; // whole page
    // chune lafz cell ke hisaab se
    final picked = <(int, int, int), List<String>>{};
    // har chuna lafz
    for (var i = _lo!; i <= _hi!; i++) {
      // lafz
      final w = _words[i];
      // cell mein jorna
      (picked[(w.block, w.row, w.cell)] ??= []).add(w.text);
    }
    // naye blocks
    final blocks = <OcrBlock>[];
    // har block
    for (var b = 0; b < r.blocks.length; b++) {
      // block
      final block = r.blocks[b];
      // nayi rows
      final rows = <OcrRow>[];
      // har row
      for (var ri = 0; ri < block.rows.length; ri++) {
        // row
        final row = block.rows[ri];
        // naye cells
        final cells = <OcrCell>[];
        // har cell
        for (var ci = 0; ci < row.cells.length; ci++) {
          // is cell ke chune lafz
          final words = picked[(b, ri, ci)];
          // koi nahi
          if (words == null) continue;
          // cell
          final c = row.cells[ci];
          // naya cell
          cells.add(OcrCell(
            // dabba
            bbox: c.bbox,
            // column
            column: c.column,
            // sirf chune lafz
            text: words.join(' '),
            // zuban
            language: c.language,
            // engine
            engine: c.engine,
            // confidence
            confidence: c.confidence,
            // doosre andaze
            candidates: c.candidates,
          ));
        }
        // cells hain to
        if (cells.isNotEmpty) {
          // row jorna
          rows.add(OcrRow(bbox: row.bbox, isBullet: row.isBullet, cells: cells));
        }
      }
      // rows hain to
      if (rows.isNotEmpty) {
        // block jorna
        blocks.add(OcrBlock(
            id: block.id,
            type: block.type,
            bbox: block.bbox,
            columns: block.columns,
            language: block.language,
            rows: rows));
      }
    }
    // naya nateeja
    return OcrResult(
      // id
      requestId: r.requestId,
      // chaudai
      imageWidth: r.imageWidth,
      // oonchai
      imageHeight: r.imageHeight,
      // ghumana
      rotation: r.rotation,
      // tirchapan
      skewAngle: r.skewAngle,
      // layout engine
      layoutEngine: r.layoutEngine,
      // blocks
      blocks: blocks,
      // text khaali
      formattedText: '',
      // waqt
      processingMs: r.processingMs,
      // kitne cells
      totalCells: picked.length,
    );
  }

  /// Text shown under the photo: the corrected page when the whole page
  /// is selected (that is what "Add to Book" saves), else the selected words.
  // neeche dikhne wala text
  String get _selectedText => _hasSelection ? _selectionResult().currentText() : '';

  // poora page chuna?
  bool get _wholePage => _lo == 0 && _hi == _words.length - 1;

  // Add to Book
  Future<void> _addToBook() async {
    // chuna hua page
    var result = _selectionResult();
    // Only when the server's whole-page correction failed. "off" (raw OCR
    // output) and "arabic: ..." (only the Arabic lines corrected, Urdu kept
    // as read) are added exactly as they are.
    if (!_wholePage &&
        !(_result?.isCorrected ?? false) &&
        (_result?.aiCorrection.startsWith('failed') ?? true)) {
      // A part of the page: its rough text is corrected by the vision model
      // too (the page's corrected Markdown cannot be split into boxes).
      setState(() => _adding = true);
      try {
        final (md, model) =
            await widget.settings.api.correctSelection(widget.image, result.currentText());
        result = OcrResult(
          requestId: result.requestId,
          imageWidth: result.imageWidth,
          imageHeight: result.imageHeight,
          rotation: result.rotation,
          skewAngle: result.skewAngle,
          layoutEngine: result.layoutEngine,
          blocks: result.blocks,
          formattedText: result.formattedText,
          processingMs: result.processingMs,
          totalCells: result.totalCells,
          aiCorrection: model,
          markdown: md,
        );
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text('Could not correct the selection - added as read. '
                  '${e is ApiException ? e.message : e}')));
        }
      }
      if (!mounted) return;
      setState(() => _adding = false);
    }
    // book mein page jorna
    final page = widget.session.addPage(result, widget.image.path);
    // favourite ho to
    if (_favorite) widget.session.toggleFavoritePage(page);
    // message
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('${page.header} added to the book')));
    // screen band, true
    Navigator.of(context).pop(true);
  }

  // ------------------------------------------------------------------ UI

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // screen
    return Scaffold(
      // body patti ke peeche
      extendBodyBehindAppBar: true,
      // upar ki patti
      appBar: AppBar(
        // title
        title: Text(_phase == _Phase.selecting ? 'Select text' : 'Finding text'),
        // buttons
        actions: [
          // chunte waqt
          if (_phase == _Phase.selecting)
            // Select all
            TextButton(onPressed: _selectAll, child: const Text('Select all')),
        ],
      ),
      // background
      body: HarfBackground(
        // safe area
        child: SafeArea(
          // column
          child: Column(
            // hisse
            children: [
              // photo ki jagah
              Expanded(
                // padding
                child: Padding(
                  // faasla
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                  // photo
                  child: Center(child: _buildPhoto()),
                ),
              ),
              // neeche ka panel
              _buildPanel(),
            ],
          ),
        ),
      ),
    );
  }

  // photo aur dabbe
  Widget _buildPhoto() {
    // nateeja
    final r = _result;
    // photo
    final photo = Image.file(widget.image, fit: BoxFit.fill, cacheWidth: 1600);
    // abhi size nahi pata
    if (r == null || r.imageWidth <= 0 || r.imageHeight <= 0) {
      // photo + scan line
      return Stack(alignment: Alignment.center, children: [
        // photo
        Image.file(widget.image, fit: BoxFit.contain, cacheWidth: 1600),
        // chalti line
        const _ScanSweep(),
      ]);
    }
    // photo ka tanasub
    return AspectRatio(
      // chaudai/oonchai
      aspectRatio: r.imageWidth / r.imageHeight,
      // jagah ke hisaab se
      child: LayoutBuilder(builder: (context, box) {
        // pixels se screen ka scale
        final scale = box.maxWidth / r.imageWidth;
        // chun rahe?
        final selecting = _phase == _Phase.selecting;
        // ek ke upar ek
        return Stack(
          // bahar bhi
          clipBehavior: Clip.none,
          // hisse
          children: [
            // photo
            Positioned.fill(
              // border
              child: DecoratedBox(
                // upar
                position: DecorationPosition.foreground,
                // border
                decoration: BoxDecoration(border: Border.all(color: HarfColors.gold, width: 1.2)),
                // photo
                child: photo,
              ),
            ),
            // dabbe
            Positioned.fill(
              // paint
              child: CustomPaint(
                // chunte waqt selection painter, warna reading painter
                painter: selecting
                    ? _SelectionPainter(
                        words: _words,
                        boxes: _boxes,
                        lo: _lo,
                        hi: _hi,
                        scale: scale,
                        start: _hasSelection ? _startHandle(scale) : null,
                        end: _hasSelection ? _endHandle(scale) : null,
                      )
                    : _ReadingPainter(result: r, scale: scale, read: r.readCells),
              ),
            ),
            // chunte waqt touch
            if (selecting)
              // poori jagah
              Positioned.fill(
                // touch
                child: GestureDetector(
                  // poora touch
                  behavior: HitTestBehavior.opaque,
                  // tap
                  onTapUp: (d) => _onTap(d.localPosition, scale),
                  // drag shuru
                  onPanStart: (d) => _onPanStart(d.localPosition, scale),
                  // drag jaari
                  onPanUpdate: (d) => _onPanUpdate(d.localPosition, scale),
                  // drag khatam
                  onPanEnd: (_) => setState(() => _finger = null),
                  // drag cancel
                  onPanCancel: () => setState(() => _finger = null),
                ),
              ),
            // ungli ho to magnifier
            if (_finger != null)
              // jagah
              Positioned(
                // bayein
                left: _finger!.dx - 55,
                // ungli ke upar
                top: _finger!.dy - 55 - 90,
                // touch na roke
                child: const IgnorePointer(
                  // magnifier
                  child: RawMagnifier(
                    // size
                    size: Size(110, 110),
                    // 2x
                    magnificationScale: 2,
                    // ungli ke neeche dikhaye
                    focalPointOffset: Offset(0, 90),
                    // shakal
                    decoration: MagnifierDecoration(
                      // gol
                      shape: CircleBorder(side: BorderSide(color: HarfColors.brightGold, width: 2)),
                      // saaya
                      shadows: [BoxShadow(color: Colors.black54, blurRadius: 10)],
                    ),
                  ),
                ),
              ),
          ],
        );
      }),
    );
  }

  // neeche ka panel
  Widget _buildPanel() {
    // dabba
    return Container(
      // poori chaudai
      width: double.infinity,
      // faasla
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      // shakal
      decoration: BoxDecoration(
        // rang
        color: HarfColors.navy.withValues(alpha: 0.92),
        // upar gol kone
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        // upar border
        border: Border(top: BorderSide(color: HarfColors.gold.withValues(alpha: 0.5))),
      ),
      // haal ke hisaab se panel
      child: switch (_phase) {
        // parh rahe
        _Phase.reading => _readingPanel(),
        // fail
        _Phase.failed => _failedPanel(),
        // chun rahe
        _Phase.selecting => _selectingPanel(),
      },
    );
  }

  // parhne ka panel
  Widget _readingPanel() {
    // nateeja
    final r = _result;
    // kul dabbe
    final total = r?.totalCells ?? 0;
    // parhe gaye
    final read = r?.readCells ?? 0;
    // column
    return Column(
      // jitni zaroorat
      mainAxisSize: MainAxisSize.min,
      // hisse
      children: [
        // progress bar
        LinearProgressIndicator(
          value: total == 0 || _stage == 'ai_correcting' ? null : read / total,
          // rang
          color: HarfColors.brightGold,
          // background
          backgroundColor: HarfColors.slate,
          // oonchai
          minHeight: 6,
          // gol kone
          borderRadius: BorderRadius.circular(3),
        ),
        // faasla
        const SizedBox(height: 10),
        // halat ka text
        Text(_stage == 'searching'
            ? 'Connecting to the server...'
            : 'Finding text...'),
        // faasla
        const SizedBox(height: 4),
        // Cancel
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
      ],
    );
  }

  // fail panel
  Widget _failedPanel() => Column(
        // jitni zaroorat
        mainAxisSize: MainAxisSize.min,
        // hisse
        children: [
          // icon
          const Icon(Icons.cloud_off, color: HarfColors.error),
          // faasla
          const SizedBox(height: 6),
          // error
          Text(_error, textAlign: TextAlign.center),
          // faasla
          const SizedBox(height: 10),
          // buttons
          Row(
            // hisse
            children: [
              // aadhi jagah
              Expanded(
                // Scan again
                child: OutlinedButton.icon(
                  // dobara scan
                  onPressed: () => Navigator.of(context).pop(SelectTextScreen.scanAgain),
                  // icon
                  icon: const Icon(Icons.photo_camera_outlined),
                  // label
                  label: const Text('Scan again'),
                  // oonchai
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
                ),
              ),
              // faasla
              const SizedBox(width: 10),
              // aadhi jagah
              Expanded(
                // Try again
                child: FilledButton.icon(
                  // dobara parhna
                  onPressed: _read,
                  // icon
                  icon: const Icon(Icons.refresh),
                  // label
                  label: const Text('Try again'),
                  // oonchai
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                ),
              ),
            ],
          ),
        ],
      );

  /// Copy / Share / Scan again / Favourite, under the selected text.
  // Copy/Share/Scan again/Favourite
  Widget _actions() {
    // chuna text
    final text = _selectedText;
    // ek chhota button
    Widget action(IconData icon, String label, VoidCallback? onTap, {bool on = false}) => Expanded(
          // tap
          child: InkWell(
            // tap
            onTap: onTap,
            // gol kone
            borderRadius: BorderRadius.circular(10),
            // padding
            child: Padding(
              // faasla
              padding: const EdgeInsets.symmetric(vertical: 6),
              // column
              child: Column(
                // hisse
                children: [
                  // icon
                  Icon(icon, size: 21, color: onTap == null ? HarfColors.disabled : (on ? HarfColors.green : HarfColors.text)),
                  // faasla
                  const SizedBox(height: 3),
                  // label
                  Text(label,
                      style: TextStyle(
                          fontSize: 11.5, color: onTap == null ? HarfColors.disabled : HarfColors.textMuted)),
                ],
              ),
            ),
          ),
        );
    // row
    return Row(
      // hisse
      children: [
        // Copy
        action(Icons.copy_rounded, 'Copy', text.isEmpty ? null : () {
          // clipboard
          Clipboard.setData(ClipboardData(text: text));
          // message
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Text copied')));
        }),
        // Share
        action(Icons.ios_share_rounded, 'Share',
            text.isEmpty ? null : () => SharePlus.instance.share(ShareParams(text: text))),
        // Scan again
        action(Icons.photo_camera_outlined, 'Scan again',
            () => Navigator.of(context).pop(SelectTextScreen.scanAgain)),
        // Favourite
        action(_favorite ? Icons.star_rounded : Icons.star_outline_rounded, 'Favorite',
            () => setState(() => _favorite = !_favorite), on: _favorite),
      ],
    );
  }

  // chunne ka panel
  Widget _selectingPanel() {
    // koi lafz nahi mila
    if (_words.isEmpty) {
      // column
      return Column(mainAxisSize: MainAxisSize.min, children: [
        // icon
        const Icon(Icons.search_off_rounded, color: HarfColors.textMuted),
        // faasla
        const SizedBox(height: 6),
        // message
        const Text('No text was found on this photo.'),
        // faasla
        const SizedBox(height: 4),
        // hidayat
        const Text('Try a sharper photo with the whole page in the frame.',
            style: TextStyle(color: HarfColors.textMuted, fontSize: 13)),
        // faasla
        const SizedBox(height: 10),
        // Scan again
        FilledButton.icon(
          // dobara
          onPressed: () => Navigator.of(context).pop(SelectTextScreen.scanAgain),
          // icon
          icon: const Icon(Icons.photo_camera_outlined),
          // label
          label: const Text('Scan again'),
        ),
      ]);
    }
    // agla page number
    final nextPage = widget.session.pageCount + 1;
    // column
    return Column(
      // jitni zaroorat
      mainAxisSize: MainAxisSize.min,
      // poori chaudai
      crossAxisAlignment: CrossAxisAlignment.stretch,
      // hisse
      children: [
        // kuch nahi chuna
        if (!_hasSelection)
          // hidayat
          const Row(
            // hisse
            children: [
              // icon
              Icon(Icons.touch_app, color: HarfColors.gold),
              // faasla
              SizedBox(width: 10),
              // baaki jagah
              Expanded(
                // text
                child: Text('Put your finger on the first word and drag to the last word.'),
              ),
            ],
          )
        // chuna hai
        else ...[
          // row
          Row(
            // hisse
            children: [
              // kitne lafz
              Text('$_selectedCount word${_selectedCount == 1 ? '' : 's'} selected',
                  style: const TextStyle(color: HarfColors.gold, fontWeight: FontWeight.w600)),
              // jagah
              const Spacer(),
              // Clear
              TextButton(onPressed: _clear, child: const Text('Clear')),
            ],
          ),
          // chuna text
          ConstrainedBox(
            // zyada se zyada oonchai
            constraints: const BoxConstraints(maxHeight: 96),
            // scroll
            child: SingleChildScrollView(
              // text
              child: Text(
                // tab ko | se
                _selectedText.replaceAll('\t', '  |  '),
                // right to left
                textDirection: TextDirection.rtl,
                // daayein
                textAlign: TextAlign.right,
                // font
                style: scriptStyle(widget.settings.language == OcrLanguage.arabic ? 'arabic' : 'urdu',
                    size: 17),
              ),
            ),
          ),
        ],
        // faasla
        const SizedBox(height: 6),
        // chhote buttons
        _actions(),
        // faasla
        const SizedBox(height: 8),
        // Add to Book button
        FilledButton.icon(
          onPressed: _hasSelection && !_adding ? _addToBook : null,
          icon: _adding
              ? const SizedBox(
                  width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5))
              : const Icon(Icons.auto_stories),
          label: Text(_adding ? 'Finding text...' : 'Add to Book as Page $nextPage'),
          // oonchai
          style: FilledButton.styleFrom(minimumSize: const Size(0, 54)),
        ),
      ],
    );
  }
}

// --------------------------------------------------------------------------
// Painters
// --------------------------------------------------------------------------

/// While reading: outlines of the boxes found on the page; gold once read
/// (no fill, the page stays readable).
// _ReadingPainter: parhte waqt dabbe
class _ReadingPainter extends CustomPainter {
  // constructor
  _ReadingPainter({required this.result, required this.scale, required this.read});

  // nateeja
  final OcrResult result;
  // scale
  final double scale;
  // kitne parhe
  final int read; // repaint as more boxes are read

  // paint
  @override
  // paint
  void paint(Canvas canvas, Size size) {
    // na parhe dabbe ka rang
    final pending = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = Colors.white54;
    // parhe hue ka rang
    final done = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..color = HarfColors.brightGold.withValues(alpha: 0.9);
    // har cell
    for (final c in result.cells) {
      // dabba
      final r = Rect.fromLTRB(c.bbox.x1, c.bbox.y1, c.bbox.x2, c.bbox.y2);
      // parha hua ya nahi ke rang se
      canvas.drawRect(Rect.fromLTRB(r.left * scale, r.top * scale, r.right * scale, r.bottom * scale),
          c.isRead ? done : pending);
    }
  }

  // dobara kab
  @override
  // badla ho
  bool shouldRepaint(covariant _ReadingPainter old) =>
      old.result != result || old.read != read || old.scale != scale;
}

/// The text boxes found on the page (gold outlines), the selectable words
/// and the selection (gold) with its two handles.
// _SelectionPainter: dabbe, lafz, selection aur handles
class _SelectionPainter extends CustomPainter {
  // constructor
  _SelectionPainter({
    required this.words,
    required this.boxes,
    required this.lo,
    required this.hi,
    required this.scale,
    required this.start,
    required this.end,
  });

  // lafz
  final List<_Word> words;
  // dabbe
  final List<Rect> boxes;
  // selection
  final int? lo, hi;
  // scale
  final double scale;
  // handles
  final Offset? start, end;

  // paint
  @override
  // paint
  void paint(Canvas canvas, Size size) {
    // dabbe ki lakeer
    final outline = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..color = HarfColors.brightGold.withValues(alpha: 0.85);
    // har dabba
    for (final r in boxes) {
      // gol kone wala dabba
      final rect = RRect.fromRectAndRadius(
          Rect.fromLTRB(r.left * scale, r.top * scale, r.right * scale, r.bottom * scale).inflate(1),
          const Radius.circular(3));
      // banana
      canvas.drawRRect(rect, outline);
    }
    // na chuna
    final idle = Paint()..color = Colors.transparent;
    // chuna hua rang
    final selected = Paint()..color = HarfColors.brightGold.withValues(alpha: 0.42);
    // har lafz
    for (var i = 0; i < words.length; i++) {
      // dabba
      final r = words[i].rect;
      // screen par
      final rect = Rect.fromLTRB(r.left * scale, r.top * scale, r.right * scale, r.bottom * scale);
      // chuna hai?
      final on = lo != null && i >= lo! && i <= hi!;
      // rangna
      canvas.drawRRect(RRect.fromRectAndRadius(rect.deflate(0.5), const Radius.circular(2)),
          on ? selected : idle);
    }
    // selection hai to
    if (start != null && end != null && lo != null) {
      // line ki oonchai
      final h = words[lo!].rect.height * scale;
      // shuru handle
      _handle(canvas, start!, h, up: true);
      // aakhir handle
      _handle(canvas, end!, words[hi!].rect.height * scale, up: false);
    }
  }

  // ek handle banana
  void _handle(Canvas canvas, Offset at, double lineHeight, {required bool up}) {
    // dandi
    final stem = Paint()
      ..color = HarfColors.brightGold
      ..strokeWidth = 2.5;
    // gol hissa
    final knob = Paint()..color = HarfColors.brightGold;
    // dandi ka doosra sira
    final other = up ? at.translate(0, lineHeight) : at.translate(0, -lineHeight);
    // dandi
    canvas.drawLine(at, other, stem);
    // gol
    canvas.drawCircle(up ? at.translate(0, -7) : at.translate(0, 7), 8, knob);
  }

  // dobara kab
  @override
  // kuch badla ho
  bool shouldRepaint(covariant _SelectionPainter old) =>
      old.lo != lo || old.hi != hi || old.words != words || old.boxes != boxes || old.scale != scale;
}

/// Gold line sweeping over the photo while the page structure is detected.
// _ScanSweep: photo par chalti line
class _ScanSweep extends StatefulWidget {
  // constructor
  const _ScanSweep();

  // state
  @override
  // state banana
  State<_ScanSweep> createState() => _ScanSweepState();
}

// animation ki state
class _ScanSweepState extends State<_ScanSweep> with SingleTickerProviderStateMixin {
  // 1.6 second, aage peeche
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1600))
        ..repeat(reverse: true);

  // band karte waqt
  @override
  // dispose
  void dispose() {
    // animation khatam
    _c.dispose();
    // parent
    super.dispose();
  }

  // UI
  @override
  // poori jagah
  Widget build(BuildContext context) => Positioned.fill(
        // animation
        child: AnimatedBuilder(
          // controller
          animation: _c,
          // jagah badalna
          builder: (context, _) => Align(
            // upar se neeche
            alignment: Alignment(0, _c.value * 2 - 1),
            // line
            child: Container(
              // oonchai
              height: 3,
              // shakal
              decoration: BoxDecoration(
                // rang
                color: HarfColors.green.withValues(alpha: 0.85),
              ),
            ),
          ),
        ),
      );
}
