// batch_scan_screen.dart
//
// Several pages from the gallery at once (up to 5). The photos are listed in
// page order (drag to reorder, edit or remove before starting), then read
// strictly one after the other with the same request as a single scan. Each
// row shows only real states: Waiting / Reading... / Done / Failed. A failed
// page does not stop the others and is read again only when the user taps
// "Try again". No Khulasa is asked for here. Finished pages are added to the
// current book in list order.

// File
import 'dart:io';

// sha1 hash (duplicate photo pakarne ke liye)
import 'package:crypto/crypto.dart';
// Flutter widgets
import 'package:flutter/material.dart';
// ImageSource (gallery)
import 'package:image_picker/image_picker.dart';

// OcrResult aur ApiException
import 'api_service.dart';
// settings
import 'app_settings.dart';
// books
import 'book_session.dart';
// page ka Markdown dikhana
import 'page_markdown.dart';
// photo crop/rotate screen
import 'photo_preview_screen.dart';
// rang aur style
import 'theme.dart';

/// Most photos read in one go.
// ek dafa mein zyada se zyada 5 photos
const maxBatchPages = 5;

// har photo ki halat: intezar, parh rahe, ho gaya, fail
enum BatchStatus { waiting, reading, done, failed }

// BatchItem: list ki ek photo
class BatchItem {
  // photo se banana
  BatchItem(this.image);

  // photo ki file
  File image;
  // shuru mein intezar
  BatchStatus status = BatchStatus.waiting;
  // server ka nateeja (jab parh li jaye)
  OcrResult? result;
  // fail ho to error message
  String? error;
}

/// Reads the photos of a batch one at a time. [read] is one OCR request.
// BatchScanner: photos ko ek ek karke parhne wala
class BatchScanner extends ChangeNotifier {
  // photos se items banana
  BatchScanner(List<File> images, {required this.read})
      : items = [for (final f in images) BatchItem(f)];

  // ek photo parhne ka function (ek OCR request)
  final Future<OcrResult> Function(File image) read;
  // saari photos
  final List<BatchItem> items;

  // abhi parh raha hai?
  bool _running = false;
  // user ne cancel kiya?
  bool _cancelled = false;
  // parhna shuru ho chuka?
  bool _started = false;

  // parh raha hai?
  bool get running => _running;

  /// Reading has begun (photos can no longer be edited, removed or moved).
  // shuru ho gaya? (ab edit/remove nahi)
  bool get started => _started;
  // kitni ho gayin
  int get doneCount => items.where((i) => i.status == BatchStatus.done).length;
  // jo ho gayin un ki list
  List<BatchItem> get done => [for (final i in items) if (i.status == BatchStatus.done) i];

  /// Drops photos with the same bytes as an earlier one; returns how many.
  // ek jaisi photos (same bytes) hatana
  Future<int> removeDuplicates() async {
    // dekhe hue hashes
    final seen = <String>{};
    // duplicate items
    final dupes = <BatchItem>[];
    // har photo
    for (final item in items) {
      // photo ke bytes ka sha1 hash
      final hash = sha1.convert(await item.image.readAsBytes()).toString();
      // pehle dekha hua hash = duplicate
      if (!seen.add(hash)) dupes.add(item);
    }
    // duplicates list se hatana
    items.removeWhere(dupes.contains);
    // kuch hataya to screen update
    if (dupes.isNotEmpty) notifyListeners();
    // kitne hataye
    return dupes.length;
  }

  /// Moves a photo; [to] is its index after the move.
  // photo ki jagah badalna (drag)
  void reorder(int from, int to) {
    // shuru ho gaya to nahi
    if (_started) return;
    // purani jagah se nikaal kar nayi jagah
    items.insert(to, items.removeAt(from));
    // screen update
    notifyListeners();
  }

  // photo hatana
  void remove(BatchItem item) {
    // shuru ho gaya to nahi
    if (_started) return;
    // list se hatana
    items.remove(item);
    // update
    notifyListeners();
  }

  // photo badalna (crop ke baad nayi file)
  void replace(BatchItem item, File image) {
    // nayi file
    item.image = image;
    // update
    notifyListeners();
  }

  /// Reads every waiting photo, in list order, one at a time.
  // saari intezar wali photos list ki tarteeb se ek ek karke parhna
  Future<void> start() async {
    // pehle se chal raha ho to nahi
    if (_running) return;
    // shuru ho gaya
    _started = true;
    // chal raha hai
    _running = true;
    // cancel band
    _cancelled = false;
    // update
    notifyListeners();
    // har photo (copy par loop)
    for (final item in List.of(items)) {
      // cancel hua to ruk jao
      if (_cancelled) break;
      // sirf intezar wali
      if (item.status != BatchStatus.waiting) continue;
      // ek parhna aur intezar karna (ek waqt mein ek)
      await _readOne(item);
    }
    // khatam
    _running = false;
    // update
    notifyListeners();
  }

  /// Reads one failed photo again (only when the user asks).
  // fail hui photo dobara (sirf user ke kehne par)
  Future<void> retry(BatchItem item) async {
    // kuch chal raha ho ya fail na ho to nahi
    if (_running || item.status != BatchStatus.failed) return;
    // chal raha
    _running = true;
    // update
    notifyListeners();
    // parhna
    await _readOne(item);
    // khatam
    _running = false;
    // update
    notifyListeners();
  }

  /// Photos not sent yet are not sent; the one being read finishes.
  // cancel: jo abhi nahi gayi woh nahi bheji jayegi
  void cancel() {
    // cancel
    _cancelled = true;
    // update
    notifyListeners();
  }

  // cancel hua?
  bool get cancelled => _cancelled;

  // ek photo parhna
  Future<void> _readOne(BatchItem item) async {
    // halat: parh rahe hain, error khaali
    item
      ..status = BatchStatus.reading
      ..error = null;
    // update
    notifyListeners();
    // koshish
    try {
      // nateeja lo aur halat done
      item
        ..result = await read(item.image)
        ..status = BatchStatus.done;
    // ghalti
    } catch (e) {
      // error message aur halat failed
      item
        ..error = e is ApiException ? e.message : '$e'
        ..status = BatchStatus.failed;
    }
    // update
    notifyListeners();
  }

  /// Adds the finished pages to [book] in list order; returns them.
  // ho chuki photos ko list ki tarteeb se book mein jorna
  List<BookPage> addTo(BookSession book) =>
      // har ek ka page banana
      [for (final i in done) book.addPage(i.result!, i.image.path)];
}

/// One OCR request for [image], as a single scan makes it.
Future<OcrResult> readPage(AppSettings settings, File image) async {
  OcrResult? result;
  await for (final event in settings.api
      .scanStream(image, language: settings.language.apiValue, aiCorrect: settings.aiCorrect)) {
    if (event is DoneEvent) result = event.result;
  }
  if (result == null) throw ApiException('The server ended without sending the page.');
  return result;
}

// BatchScanScreen: kai photos wali screen
class BatchScanScreen extends StatefulWidget {
  // constructor
  const BatchScanScreen({super.key, required this.images, required this.session, required this.settings, this.read});

  // photos
  final List<File> images;
  // kis book mein jorna hai
  final BookSession session;
  // settings
  final AppSettings settings;

  /// Replaces the OCR request (tests).
  // tests ke liye OCR ka nakli function
  final Future<OcrResult> Function(File image)? read;

  // state banana
  @override
  State<BatchScanScreen> createState() => _BatchScanScreenState();
}

// screen ki state
class _BatchScanScreenState extends State<BatchScanScreen> {
  // scanner banana (asal ya test wala read)
  late final BatchScanner _scanner = BatchScanner(widget.images,
      read: widget.read ?? (f) => readPage(widget.settings, f));

  /// Duplicates are removed before reading can start.
  // duplicate check ho gaya?
  bool _checked = false;

  // screen khulte waqt
  @override
  // shuru
  void initState() {
    // parent
    super.initState();
    // duplicates hatana
    _scanner.removeDuplicates().then((n) {
      // screen band ho chuki
      if (!mounted) return;
      // check ho gaya
      setState(() => _checked = true);
      // kuch hataye
      if (n > 0) {
        // user ko batana
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('$n duplicate ${n == 1 ? 'photo' : 'photos'} skipped - '
                'each photo is read only once')));
      }
    });
  }

  // screen band hote waqt
  @override
  // close
  void dispose() {
    // cancel
    _scanner.cancel();
    // scanner khatam
    _scanner.dispose();
    // parent
    super.dispose();
  }

  // photo edit karna (crop/rotate)
  Future<void> _edit(BatchItem item) async {
    // preview screen kholna
    final edited = await Navigator.of(context).push<File>(MaterialPageRoute(
      builder: (_) => PhotoPreviewScreen(image: item.image, source: ImageSource.gallery),
    ));
    // nayi photo mili to badal do
    if (edited != null) _scanner.replace(item, edited);
  }

  // ho chuke pages book mein jorna
  void _add() {
    // jorna
    final pages = _scanner.addTo(widget.session);
    // message dikhana
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('${pages.length} ${pages.length == 1 ? 'page' : 'pages'} added to '
            '"${widget.session.title}"')));
    // screen band, true wapas (book khulegi)
    Navigator.of(context).pop(true);
  }

  /// Back while reading, or with read pages not added: ask first.
  // parhte waqt ya bina jore wapas jane se pehle poochna
  Future<void> _confirmLeave() async {
    // abhi parh raha hai?
    final reading = _scanner.running;
    // kitne ho chuke (jore nahi)
    final unsaved = _scanner.doneCount;
    // dialog
    final leave = await showDialog<bool>(
      // context
      context: context,
      // dialog ka andar
      builder: (ctx) => AlertDialog(
        // title
        title: Text(reading ? 'Pages are still being read' : 'Leave without adding?'),
        // tafseel
        content: Text(reading
            ? 'Keep the app open until reading has finished. If you leave now, the pages '
                'not sent yet are not read${unsaved > 0 ? ' and the $unsaved finished ones are not added' : ''}.'
            : 'The $unsaved finished ${unsaved == 1 ? 'page is' : 'pages are'} not added to the book.'),
        // buttons
        actions: [
          // ruko
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Stay')),
          // chale jao
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Leave')),
        ],
      ),
    );
    // jana hai
    if (leave == true && mounted) {
      // cancel
      _scanner.cancel();
      // screen band
      Navigator.of(context).pop(false);
    }
  }

  // UI banana
  @override
  // build
  Widget build(BuildContext context) {
    // scanner badle to dobara banao
    return ListenableBuilder(
      // kis cheez ko sunna
      listenable: _scanner,
      // UI
      builder: (context, _) {
        // scanner
        final s = _scanner;
        // kul photos
        final total = s.items.length;
        // kya baghair pooche wapas ja sakte hain
        final canLeave = !s.running && s.doneCount == 0;
        // back button ko rokna/sunna
        return PopScope(
          // wapas ja sakta hai?
          canPop: canLeave,
          // back dabaya
          onPopInvokedWithResult: (didPop, _) {
            // ruka to poochna
            if (!didPop) _confirmLeave();
          },
          // screen
          child: Scaffold(
            // upar ki patti
            appBar: AppBar(
              // kitne pages
              title: Text('$total ${total == 1 ? 'page' : 'pages'}'),
              // buttons
              actions: [
                // parh raha hai to
                if (s.running && !s.cancelled)
                  // Cancel button
                  TextButton(onPressed: s.cancel, child: const Text('Cancel')),
              ],
            ),
            // safe area
            body: SafeArea(
              // upar se neeche
              child: Column(
                // hisse
                children: [
                  // upar ki line
                  Padding(
                    // padding
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                    // text
                    child: Text(
                      !s.started
                          ? 'Drag to change the page order. Pages are added to '
                              '"${widget.session.title}" in this order.'
                          : '${s.doneCount} of $total done'
                              '${s.running ? '  ·  keep the app open' : ''}',
                      // style
                      style: TextStyle(
                          color: s.started ? HarfColors.text : HarfColors.textMuted,
                          fontWeight: s.started ? FontWeight.w600 : FontWeight.normal),
                    ),
                  ),
                  // baaki jagah list
                  Expanded(
                    // drag se tarteeb badalne wali list
                    child: ReorderableListView.builder(
                      // padding
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      // drag sirf handle se
                      buildDefaultDragHandles: false,
                      // kitni rows
                      itemCount: total,
                      // drag par jagah badalna
                      onReorderItem: s.reorder,
                      // har row
                      itemBuilder: (context, i) => _row(s.items[i], i),
                    ),
                  ),
                  // neeche button
                  Padding(
                    // padding
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    // poori chaudai ka button
                    child: SizedBox(width: double.infinity, height: 52, child: _primary(s)),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  // neeche wala bara button
  Widget _primary(BatchScanner s) {
    // abhi shuru nahi
    if (!s.started) {
      // Extract button
      return FilledButton.icon(
        // check se pehle band
        onPressed: s.items.isEmpty || !_checked ? null : s.start,
        // icon
        icon: const Icon(Icons.document_scanner_outlined),
        // label
        label: Text('Extract text from ${s.items.length} ${s.items.length == 1 ? 'page' : 'pages'}'),
      );
    }
    // kitne ho gaye
    final n = s.doneCount;
    // Add button
    return FilledButton.icon(
      // parhte waqt ya 0 ho to band
      onPressed: s.running || n == 0 ? null : _add,
      // icon
      icon: const Icon(Icons.library_add_outlined),
      // label
      label: Text(n == 0 ? 'No pages read yet' : 'Add $n ${n == 1 ? 'page' : 'pages'} to ${widget.session.title}',
          maxLines: 1, overflow: TextOverflow.ellipsis),
    );
  }

  // list ki ek row
  Widget _row(BatchItem item, int index) {
    // scanner
    final s = _scanner;
    // halat ke hisaab se icon, rang aur label
    final (icon, color, label) = switch (item.status) {
      // intezar
      BatchStatus.waiting => (Icons.schedule_rounded, HarfColors.textMuted, 'Waiting'),
      // parh rahe
      BatchStatus.reading => (Icons.sync_rounded, HarfColors.greenDeep, 'Reading...'),
      // ho gaya
      BatchStatus.done => (Icons.check_circle_rounded, HarfColors.green, 'Done - tap to see the text'),
      // fail
      BatchStatus.failed => (Icons.error_outline_rounded, HarfColors.error, 'Failed'),
    };
    // row
    return Padding(
      // drag ke liye pehchan
      key: ObjectKey(item),
      // neeche faasla
      padding: const EdgeInsets.only(bottom: 8),
      // card
      child: Card(
        // margin
        margin: EdgeInsets.zero,
        // tap
        child: InkWell(
          // gol kone
          borderRadius: BorderRadius.circular(14),
          // ho chuka ho to tap par page dikhana
          onTap: item.status == BatchStatus.done
              ? () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => _BatchPageView(item: item, number: index + 1, settings: widget.settings),
                  ))
              // warna tap nahi
              : null,
          // andar padding
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 4, 10),
            // row
            child: Row(
              // upar se
              crossAxisAlignment: CrossAxisAlignment.start,
              // hisse
              children: [
                // photo ka chhota thumbnail
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.file(item.image, width: 52, height: 68, fit: BoxFit.cover, cacheWidth: 160),
                ),
                // faasla
                const SizedBox(width: 14),
                // beech ka hissa
                Expanded(
                  // upar se neeche
                  child: Column(
                    // bayein se
                    crossAxisAlignment: CrossAxisAlignment.start,
                    // hisse
                    children: [
                      // Page N
                      Text('Page ${index + 1}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                      // faasla
                      const SizedBox(height: 4),
                      // halat ki line
                      Row(children: [
                        // parh raha ho to ghoomta nishaan
                        if (item.status == BatchStatus.reading)
                          const SizedBox(
                              width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                        // warna icon
                        else
                          Icon(icon, size: 16, color: color),
                        // faasla
                        const SizedBox(width: 6),
                        // halat ka text
                        Flexible(child: Text(label, style: TextStyle(color: color, fontSize: 13))),
                      ]),
                      // fail ho to error message
                      if (item.status == BatchStatus.failed && item.error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(item.error!,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: HarfColors.textMuted, fontSize: 12.5)),
                        ),
                      // fail ho to Try again
                      if (item.status == BatchStatus.failed)
                        // button
                        TextButton.icon(
                          // kuch chal raha ho to band
                          onPressed: s.running ? null : () => s.retry(item),
                          // icon
                          icon: const Icon(Icons.refresh, size: 18),
                          // label
                          label: const Text('Try again'),
                        ),
                    ],
                  ),
                ),
                // shuru se pehle hi edit/remove/drag
                if (!s.started) ...[
                  // edit
                  IconButton(
                    tooltip: 'Edit photo',
                    icon: const Icon(Icons.crop_rotate_rounded),
                    onPressed: () => _edit(item),
                  ),
                  // remove
                  IconButton(
                    tooltip: 'Remove',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => s.remove(item),
                  ),
                  // drag handle
                  ReorderableDragStartListener(
                    index: index,
                    child: const SizedBox(
                      width: 40,
                      height: 48,
                      child: Icon(Icons.drag_handle_rounded, color: HarfColors.textMuted),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A finished page of the batch: its photo above, its text below.
// _BatchPageView: ho chuke page ki photo aur text
class _BatchPageView extends StatelessWidget {
  // constructor
  const _BatchPageView({required this.item, required this.number, required this.settings});

  // item
  final BatchItem item;
  // page number
  final int number;
  // settings
  final AppSettings settings;

  @override
  // UI
  Widget build(BuildContext context) {
    // nateeja
    final result = item.result!;
    // screen
    return Scaffold(
      // Page N
      appBar: AppBar(title: Text('Page $number')),
      // safe area
      body: SafeArea(
        // upar se neeche
        child: Column(
          // hisse
          children: [
            // photo (2 hisse)
            Expanded(
              flex: 2,
              child: Container(
                color: HarfColors.charcoal,
                width: double.infinity,
                // zoom ho sakne wali photo
                child: InteractiveViewer(
                  maxScale: 5,
                  child: Image.file(item.image, fit: BoxFit.contain),
                ),
              ),
            ),
            // text (3 hisse)
            Expanded(
              flex: 3,
              // scroll
              child: SingleChildScrollView(
                // padding
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                // Markdown text (Arabic ho to Naskh, warna Nastaliq)
                child: MarkdownPage(markdown: displayMarkdown(result), language: settings.language == OcrLanguage.arabic ? 'arabic' : 'urdu'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
