// page_review_screen.dart
//
// Side-by-side verification of the pages of a book ("human in the loop"),
// one page at a time - swipe (or ◀ ▶) to go through all pages:
//
//   top half     the original photo - pinch to zoom, drag to pan
//   middle       ◀   خلاصہ (Khulasa, Urdu summary of the page)   ▶
//   bottom half  the extracted text, editable, right-to-left
//
// The text is edited as page Markdown without the hard-break spaces:
// "## " starts a heading, "- " a bullet, "| a | b |" a table row; every line
// is a printed line. Saved edits are what the book shows, copies and exports.
// The book icon switches the text to reading mode: tap a word to see its
// meaning from the offline dictionary (word_meaning.dart).

// File
import 'dart:io';

// Flutter widgets
import 'package:flutter/material.dart';

// settings
import 'app_settings.dart';
import 'book_actions.dart';
// books
import 'book_session.dart';
// Markdown helpers
import 'page_markdown.dart';
// rang aur fonts
import 'theme.dart';
// lafz ka maani
import 'word_meaning.dart';

// PageReviewScreen: page aur photo saath saath
class PageReviewScreen extends StatefulWidget {
  // constructor
  const PageReviewScreen({
    super.key,
    required this.session,
    required this.settings,
    this.initialIndex = 0,
  });

  // book
  final BookSession session;
  // settings
  final AppSettings settings;

  /// The page shown first (0 = page 1).
  // pehle kaunsa page
  final int initialIndex;

  // state
  @override
  // state banana
  State<PageReviewScreen> createState() => _PageReviewScreenState();
}

// screen ki state
class _PageReviewScreenState extends State<PageReviewScreen> {
  // book ke pages
  late final List<BookPage> _pages = widget.session.pages;
  // page palatne ka controller
  late final PageController _pager = PageController(initialPage: _index);
  // abhi ka page (hadd ke andar)
  late int _index = widget.initialIndex.clamp(0, _pages.length - 1);

  // The text of every page opened so far, and the text last saved; kept
  // here so edits stay while swiping between pages.
  // har khule page ka text box
  final _texts = <int, TextEditingController>{};
  // aakhri save kiya text
  final _saved = <int, String>{};

  /// Reading mode: words can be tapped for their meaning (no editing).
  // maani wala mode on?
  bool _meanings = false;

  // abhi ka page
  BookPage get _page => _pages[_index];

  // page ka text box (pehli dafa banana)
  TextEditingController _text(int i) => _texts.putIfAbsent(i, () {
        // save wala text yaad
        _saved[i] = markdownToEditable(_pages[i].markdown);
        // text box, badle to screen update
        return TextEditingController(text: _saved[i])..addListener(() => setState(() {}));
      });

  // page badla hai (save nahi hua)?
  bool _isDirty(int i) => _texts[i] != null && _texts[i]!.text != _saved[i];

  // badle hue pages
  List<int> get _dirtyPages => [for (final i in _texts.keys) if (_isDirty(i)) i]..sort();

  // band karte waqt
  @override
  // dispose
  void dispose() {
    // har text box
    for (final t in _texts.values) {
      // khatam
      t.dispose();
    }
    // controller khatam
    _pager.dispose();
    // parent
    super.dispose();
  }

  /// Saves every changed page; text equal to the extracted page clears the edit.
  // saare badle pages save karna
  void _saveAll() {
    // badle pages
    final pages = _dirtyPages;
    // har page
    for (final i in pages) {
      // text se Markdown
      final md = editableToMarkdown(_texts[i]!.text);
      // nikala hua asal text
      final extracted = markdownToEditable(displayMarkdown(_pages[i].result));
      // asal jaisa ho to edit hatao, warna save
      widget.session.editPage(_pages[i], markdownToEditable(md) == extracted ? null : md);
      // save ho gaya
      _saved[i] = _texts[i]!.text;
    }
    // screen update
    setState(() {});
    // kuch nahi tha
    if (pages.isEmpty) return;
    // message
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(pages.length == 1
            ? '${_pages[pages.single].header} saved'
            : 'Pages ${pages.map((i) => i + 1).join(', ')} saved')));
  }

  // asal nikala hua text wapas lana
  Future<void> _restore() async {
    // pehle poochna
    final ok = await showDialog<bool>(
      // context
      context: context,
      // dialog
      builder: (ctx) => AlertDialog(
        // background
        backgroundColor: HarfColors.slate,
        // title
        title: Text('Restore the extracted text of page ${_index + 1}?'),
        // tafseel
        content: const Text('Your changes to this page are removed.'),
        // buttons
        actions: [
          // Cancel
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          // Restore
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Restore')),
        ],
      ),
    );
    // na kaha
    if (ok != true || !mounted) return;
    // edit hatana
    widget.session.editPage(_page, null);
    // save wala text
    _saved[_index] = markdownToEditable(_page.markdown);
    // box mein
    _text(_index).text = _saved[_index]!;
  }

  /// Leaving with unsaved changes: save, discard or stay.
  // bina save jaane lage to poochna
  Future<void> _confirmLeave() async {
    // badle pages
    final pages = _dirtyPages.map((i) => i + 1).join(', ');
    // dialog
    final choice = await showDialog<String>(
      // context
      context: context,
      // dialog
      builder: (ctx) => AlertDialog(
        // background
        backgroundColor: HarfColors.slate,
        // title
        title: const Text('Save your changes?'),
        // kaunse pages
        content: Text('Changed: page $pages'),
        // buttons
        actions: [
          // Cancel
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          // Discard
          TextButton(onPressed: () => Navigator.pop(ctx, 'discard'), child: const Text('Discard')),
          // Save
          FilledButton(onPressed: () => Navigator.pop(ctx, 'save'), child: const Text('Save')),
        ],
      ),
    );
    // cancel
    if (choice == null || !mounted) return;
    // save chuna
    if (choice == 'save') {
      // save
      _saveAll();
    // discard
    } else {
      // har badla page
      for (final i in _dirtyPages) {
        // purana text wapas
        _texts[i]!.text = _saved[i]!;
      }
    }
    // PopScope lets the screen go once it has rebuilt with nothing changed.
    // agle frame mein
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // screen band
      if (mounted) Navigator.of(context).pop();
    });
  }

  // kisi page par jana
  void _go(int index) =>
      // animation ke saath
      _pager.animateToPage(index, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);

  void _khulasa(int i) => showPageKhulasa(context, widget.settings.api, widget.session, _pages[i],
      markdownToPlain(editableToMarkdown(_text(i).text)));

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // kuch badla hai?
    final dirty = _dirtyPages.isNotEmpty;
    // back button rokna
    return PopScope(
      // badla ho to rok lo
      canPop: !dirty,
      // back dabaya
      onPopInvokedWithResult: (didPop, _) {
        // ruka to poochna
        if (!didPop) _confirmLeave();
      },
      // screen
      child: Scaffold(
        // upar ki patti
        appBar: AppBar(
          // do lines
          title: Column(
            // bayein se
            crossAxisAlignment: CrossAxisAlignment.start,
            // hisse
            children: [
              // Page N of M
              Text('Page ${_index + 1} of ${_pages.length}'),
              // neeche ki line
              Text(
                // edited ya swipe
                _page.isEdited ? 'Edited  ·  swipe for the other pages' : 'Swipe for the other pages',
                // chhota text
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          // buttons
          actions: [
            // maani mode button
            IconButton(
              // tooltip
              tooltip: _meanings ? 'Edit the text' : 'Word meanings (tap a word)',
              // icon
              icon: Icon(_meanings ? Icons.edit_note : Icons.menu_book),
              // mode on/off
              onPressed: () => setState(() => _meanings = !_meanings),
            ),
            // favourite button
            IconButton(
              // tooltip
              tooltip: _page.favorite ? 'Remove from favourites' : 'Add to favourites',
              // star icon
              icon: Icon(_page.favorite ? Icons.star_rounded : Icons.star_outline_rounded,
                  color: _page.favorite ? HarfColors.green : null),
              // favourite on/off
              onPressed: () => setState(() => widget.session.toggleFavoritePage(_page)),
            ),
            // Save button
            TextButton.icon(
              // badla ho to on
              onPressed: dirty ? _saveAll : null,
              // icon
              icon: const Icon(Icons.check),
              // label
              label: const Text('Save'),
            ),
            // menu
            PopupMenuButton<String>(
              // rang
              color: HarfColors.slate,
              // restore
              onSelected: (_) => _restore(),
              // options
              itemBuilder: (_) => [
                // Restore
                PopupMenuItem(
                  // value
                  value: 'restore',
                  // edit ho to hi
                  enabled: _page.isEdited || _isDirty(_index),
                  // label
                  child: const Text('Restore extracted text'),
                ),
              ],
            ),
          ],
        ),
        // background
        body: HarfBackground(
          // safe area
          child: SafeArea(
            // upar nahi
            top: false,
            // pages swipe
            child: PageView.builder(
              // controller
              controller: _pager,
              // kitne pages
              itemCount: _pages.length,
              // page badla to number
              onPageChanged: (i) => setState(() => _index = i),
              // har page
              itemBuilder: (context, i) => Column(
                // hisse
                children: [
                  // upar photo
                  Expanded(child: _PhotoPane(page: _pages[i])),
                  // beech ki bar
                  _PageBar(
                    // pichla page
                    onPrevious: i > 0 ? () => _go(i - 1) : null,
                    // agla page
                    onNext: i < _pages.length - 1 ? () => _go(i + 1) : null,
                    onKhulasa: () => _khulasa(i),
                  ),
                  // neeche text (maani mode ya edit)
                  Expanded(child: _meanings ? _readingPane(i) : _textPane(i)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The page's lines, every word tappable for its meaning.
  // maani mode: har lafz tap ho sakta hai
  Widget _readingPane(int i) {
    // page ki lines
    final lines = printedLines(editableToMarkdown(_text(i).text));
    // font
    final style = scriptStyle(pageLanguage(_pages[i].result), size: 18, color: HarfColors.ink);
    // dabba
    return Container(
      // margin
      margin: const EdgeInsets.fromLTRB(8, 4, 8, 8),
      // shakal
      decoration: BoxDecoration(
        // rang
        color: HarfColors.navy.withValues(alpha: 0.6),
        // gol kone
        borderRadius: BorderRadius.circular(12),
        // border
        border: Border.all(color: HarfColors.brightGold.withValues(alpha: 0.6)),
      ),
      // list
      child: ListView(
        // faasla
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
        // hisse
        children: [
          // hidayat
          const Text('Tap a word to see its meaning',
              style: TextStyle(color: Colors.white54, fontSize: 11)),
          // har line
          for (final line in lines)
            // tap wali line (Arabic ho to Naskh)
            TappableLine(line, style: looksArabic(line) ? scriptStyle('arabic', size: 18) : style),
        ],
      ),
    );
  }

  // edit wala text box
  Widget _textPane(int i) => Padding(
        // faasla
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
        // text box
        child: TextFormField(
          // controller
          controller: _text(i),
          // poori jagah
          expands: true,
          // lines ki hadd nahi
          maxLines: null,
          // kam ki bhi nahi
          minLines: null,
          // kai lines wala keyboard
          keyboardType: TextInputType.multiline,
          // right to left
          textDirection: TextDirection.rtl,
          // daayein
          textAlign: TextAlign.right,
          // upar se
          textAlignVertical: TextAlignVertical.top,
          // font
          style: scriptStyle(pageLanguage(_pages[i].result), size: 18, color: HarfColors.ink),
          // shakal
          decoration: InputDecoration(
            // bhara hua
            filled: true,
            // rang
            fillColor: HarfColors.navy.withValues(alpha: 0.6),
            // hidayat
            helperText: '## heading   ·   - bullet   ·   one line = one printed line',
            // hidayat style
            helperStyle: const TextStyle(color: Colors.white54, fontSize: 11),
            // border
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            // aam border
            enabledBorder: OutlineInputBorder(
              // gol
              borderRadius: BorderRadius.circular(12),
              // rang
              borderSide: BorderSide(color: HarfColors.gold.withValues(alpha: 0.4)),
            ),
            // focus border
            focusedBorder: OutlineInputBorder(
              // gol
              borderRadius: BorderRadius.circular(12),
              // rang
              borderSide: const BorderSide(color: HarfColors.brightGold),
            ),
          ),
        ),
      );
}

/// The original photo, upright (as the server turned it), zoomable. It can
/// be dragged only when zoomed in, so a swipe on it turns the page.
// _PhotoPane: asal photo (zoom)
class _PhotoPane extends StatefulWidget {
  // constructor
  const _PhotoPane({required this.page});

  // page
  final BookPage page;

  // state
  @override
  // state banana
  State<_PhotoPane> createState() => _PhotoPaneState();
}

// photo ki state
class _PhotoPaneState extends State<_PhotoPane> {
  // zoom controller
  final _zoom = TransformationController();
  // zoom hai?
  bool _zoomed = false;

  // band karte waqt
  @override
  // dispose
  void dispose() {
    // khatam
    _zoom.dispose();
    // parent
    super.dispose();
  }

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // page
    final page = widget.page;
    // photo ki file
    final file = File(page.imagePath);
    // photo nahi
    if (page.imagePath.isEmpty || !file.existsSync()) {
      // message
      return const Center(child: Text('The photo of this page is no longer on the phone.'));
    }
    // dabba
    return Container(
      // margin
      margin: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      // shakal
      decoration: BoxDecoration(
        // kaala
        color: Colors.black,
        // gol kone
        borderRadius: BorderRadius.circular(12),
        // border
        border: Border.all(color: HarfColors.gold.withValues(alpha: 0.4)),
      ),
      // kone kaatna
      clipBehavior: Clip.antiAlias,
      // ek ke upar ek
      child: Stack(
        // hisse
        children: [
          // poori jagah
          Positioned.fill(
            // zoom view
            child: InteractiveViewer(
              // controller
              transformationController: _zoom,
              // kam se kam
              minScale: 1,
              // zyada se zyada 6x
              maxScale: 6,
              // zoom ho to hi drag (warna swipe = page)
              panEnabled: _zoomed,
              // zoom khatam hone par
              onInteractionEnd: (_) {
                // zoom hai?
                final zoomed = _zoom.value.getMaxScaleOnAxis() > 1.01;
                // badla to update
                if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
              },
              // beech mein
              child: Center(
                // ghumana
                child: RotatedBox(
                  // rotation = degrees counter-clockwise that make the page upright
                  // page seedha karne ke liye ghumana
                  quarterTurns: (4 - (page.result.rotation ~/ 90) % 4) % 4,
                  // photo
                  child: Image.file(file, fit: BoxFit.contain),
                ),
              ),
            ),
          ),
          // Pinch to zoom label
          const Positioned(
            // daayein
            right: 8,
            // neeche
            bottom: 8,
            // touch na roke
            child: IgnorePointer(
              // dabba
              child: DecoratedBox(
                // shakal
                decoration:
                    BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.all(Radius.circular(12))),
                // padding
                child: Padding(
                  // faasla
                  padding: EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  // text
                  child: Text('Pinch to zoom', style: TextStyle(color: Colors.white70, fontSize: 11)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// ◀  خلاصہ (Khulasa of this page)  ▶
class _PageBar extends StatelessWidget {
  const _PageBar({required this.onPrevious, required this.onNext, required this.onKhulasa});

  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback onKhulasa;

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // padding
    return Padding(
      // faasla
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 2),
      // row
      child: Row(
        // hisse
        children: [
          // pichla page button
          IconButton(
            // tooltip
            tooltip: 'Previous page',
            // rang
            color: HarfColors.brightGold,
            // dabane par
            onPressed: onPrevious,
            // icon
            icon: const Icon(Icons.chevron_left),
          ),
          Expanded(
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: HarfColors.brightGold,
                side: BorderSide(color: HarfColors.gold.withValues(alpha: 0.6)),
                visualDensity: VisualDensity.compact,
              ),
              onPressed: onKhulasa,
              child: Text('خلاصہ',
                  textDirection: TextDirection.rtl,
                  style: scriptStyle('urdu', size: 17, color: HarfColors.brightGold)),
            ),
          ),
          // agla page button
          IconButton(
            // tooltip
            tooltip: 'Next page',
            // rang
            color: HarfColors.brightGold,
            // dabane par
            onPressed: onNext,
            // icon
            icon: const Icon(Icons.chevron_right),
          ),
        ],
      ),
    );
  }
}
