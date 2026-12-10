// ebook_reader_screen.dart
//
// Reads an e-book made by HarfScan like a book: one page at a time, turned
// right to left (swipe from left to right for the next page, as in an Urdu
// or Arabic book), Nastaliq for Urdu lines and Naskh for Arabic ones, a
// bigger / smaller text button, the page number and a table of contents.

// Flutter widgets
import 'package:flutter/material.dart';
// phone ka key-value store (text size yaad rakhna)
import 'package:shared_preferences/shared_preferences.dart';

// SavedEbook
import 'ebook_shelf.dart';
// EPUB parhna
import 'export_service.dart';
// rang aur fonts
import 'theme.dart';

// EbookReaderScreen: e-book parhne wali screen
class EbookReaderScreen extends StatefulWidget {
  // constructor
  const EbookReaderScreen({super.key, required this.ebook});

  // kaunsi e-book
  final SavedEbook ebook;

  @override
  // state banana
  State<EbookReaderScreen> createState() => _EbookReaderScreenState();
}

// screen ki state
class _EbookReaderScreenState extends State<EbookReaderScreen> {
  // text size ki key
  static const _kSize = 'ebook_text_size';
  // text size ki hadd
  static const _minSize = 14.0, _maxSize = 34.0;

  // EPUB file parh kar pages nikaalna
  late final Future<List<EpubPage>> _pages = () async {
    // file ke bytes se book
    final book = readBookEpub(await widget.ebook.file.readAsBytes());
    // pages
    return book.pages;
  }();
  // page palatne ka controller
  final _pager = PageController();
  // abhi kaunsa page
  int _index = 0;
  // text ka size
  double _size = 20;

  // screen khulte waqt
  @override
  // shuru
  void initState() {
    // parent
    super.initState();
    // store kholna
    SharedPreferences.getInstance().then((p) {
      // pichla text size
      final s = p.getDouble(_kSize);
      // ho to lagana
      if (s != null && mounted) setState(() => _size = s);
    // ghalti ho to kuch nahi
    }).catchError((Object _) {});
  }

  // band karte waqt
  @override
  // dispose
  void dispose() {
    // controller khatam
    _pager.dispose();
    // parent
    super.dispose();
  }

  // text bara/chhota karna
  void _resize(double by) {
    // naya size (hadd ke andar)
    setState(() => _size = (_size + by).clamp(_minSize, _maxSize));
    // size yaad rakhna
    SharedPreferences.getInstance().then((p) => p.setDouble(_kSize, _size)).catchError((Object _) => false);
  }

  // fehrist (contents) dikhana
  void _contents(List<EpubPage> pages) {
    // neeche se sheet
    showModalBottomSheet<void>(
      // context
      context: context,
      // handle
      showDragHandle: true,
      // andar
      builder: (ctx) => SafeArea(
        // list
        child: ListView(
          // jitni zaroorat
          shrinkWrap: true,
          // hisse
          children: [
            // Contents heading
            const Padding(padding: EdgeInsets.fromLTRB(20, 0, 20, 8), child: SectionLabel('Contents')),
            // har page
            for (final (i, p) in pages.indexed)
              // row
              ListTile(
                // abhi wala page select
                selected: i == _index,
                // select ka rang
                selectedColor: HarfColors.green,
                // page number
                leading: Text('${i + 1}', style: const TextStyle(color: HarfColors.textMuted)),
                // page ka label
                title: Text(p.label,
                    // right to left
                    textDirection: TextDirection.rtl,
                    // font
                    style: scriptStyle('urdu', size: 16, color: i == _index ? HarfColors.green : HarfColors.text)),
                // tap par
                onTap: () {
                  // sheet band
                  Navigator.pop(ctx);
                  // us page par jana
                  _pager.jumpToPage(i);
                },
              ),
          ],
        ),
      ),
    );
  }

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // pages load hone ka intezar
    return FutureBuilder<List<EpubPage>>(
      // pages
      future: _pages,
      // jab mile
      builder: (context, snap) {
        // pages
        final pages = snap.data;
        // screen
        return Scaffold(
          // upar ki patti
          appBar: AppBar(
            // e-book ka naam
            title: Text(widget.ebook.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            // buttons
            actions: [
              // chhota text
              IconButton(
                // tooltip
                tooltip: 'Smaller text',
                // icon
                icon: const Icon(Icons.text_decrease_rounded),
                // hadd par band
                onPressed: _size > _minSize ? () => _resize(-2) : null,
              ),
              // bara text
              IconButton(
                // tooltip
                tooltip: 'Bigger text',
                // icon
                icon: const Icon(Icons.text_increase_rounded),
                // hadd par band
                onPressed: _size < _maxSize ? () => _resize(2) : null,
              ),
              // contents button
              IconButton(
                // tooltip
                tooltip: 'Contents',
                // icon
                icon: const Icon(Icons.toc_rounded),
                // load ke baad hi
                onPressed: pages == null ? null : () => _contents(pages),
              ),
            ],
          ),
          // body
          body: SafeArea(child: _body(snap)),
        );
      },
    );
  }

  // body banana
  Widget _body(AsyncSnapshot<List<EpubPage>> snap) {
    // ghalti
    if (snap.hasError) {
      // beech mein
      return Center(
        // padding
        child: Padding(
          // faasla
          padding: const EdgeInsets.all(32),
          // message
          child: Text('This e-book could not be opened.\n${snap.error}', textAlign: TextAlign.center),
        ),
      );
    }
    // pages
    final pages = snap.data;
    // abhi load ho rahe
    if (pages == null) return const Center(child: CircularProgressIndicator());
    // column
    return Column(
      // hisse
      children: [
        // baaki jagah
        Expanded(
          // page palatne wala view
          child: PageView.builder(
            // controller
            controller: _pager,
            // ulta: agla page bayein taraf
            reverse: true, // right to left: the next page lies to the left
            // kitne pages
            itemCount: pages.length,
            // page badla to number update
            onPageChanged: (i) => setState(() => _index = i),
            // har page
            itemBuilder: (context, i) => _page(pages[i]),
          ),
        ),
        // neeche ki row
        Padding(
          // faasla
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
          // row
          child: Row(
            // hisse
            children: [
              // Left arrow = next page (right-to-left book).
              // agla page button
              IconButton(
                // tooltip
                tooltip: 'Next page',
                // icon
                icon: const Icon(Icons.chevron_left_rounded),
                // aakhri page par band
                onPressed: _index < pages.length - 1
                    ? () => _pager.nextPage(duration: const Duration(milliseconds: 280), curve: Curves.easeOut)
                    : null,
              ),
              // beech mein
              Expanded(
                // page N / kul
                child: Text('${_index + 1} / ${pages.length}',
                    textAlign: TextAlign.center, style: const TextStyle(color: HarfColors.textMuted)),
              ),
              // pichla page button
              IconButton(
                // tooltip
                tooltip: 'Previous page',
                // icon
                icon: const Icon(Icons.chevron_right_rounded),
                // pehle page par band
                onPressed: _index > 0
                    ? () => _pager.previousPage(duration: const Duration(milliseconds: 280), curve: Curves.easeOut)
                    : null,
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ek page banana
  Widget _page(EpubPage page) {
    // cover page ho to
    if (page.cover) {
      // beech mein
      return Center(
        // padding
        child: Padding(
          // faasla
          padding: const EdgeInsets.all(32),
          // column
          child: Column(
            // jitni zaroorat
            mainAxisSize: MainAxisSize.min,
            // hisse
            children: [
              // logo
              const HarfLogo(size: 72, showTagline: false),
              // faasla
              const SizedBox(height: 40),
              // book ka naam
              Text(page.label,
                  // beech mein
                  textAlign: TextAlign.center,
                  // right to left
                  textDirection: TextDirection.rtl,
                  // bara font
                  style: scriptStyle('urdu', size: _size * 1.5, color: HarfColors.text)),
              // faasla
              const SizedBox(height: 12),
              // kitne pages
              Text('${widget.ebook.pages} pages', style: const TextStyle(color: HarfColors.textMuted)),
            ],
          ),
        ),
      );
    }
    // aam page: dabba
    return Container(
      // margin
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      // dabbe ki shakal
      decoration: BoxDecoration(
        // rang
        color: HarfColors.charcoal,
        // gol kone
        borderRadius: BorderRadius.circular(12),
        // border
        border: Border.all(color: HarfColors.border),
      ),
      // scroll
      child: ListView(
        // faasla
        padding: const EdgeInsets.fromLTRB(22, 18, 22, 28),
        // hisse
        children: [
          // page ka label
          Text(page.label,
              // beech mein
              textAlign: TextAlign.center,
              // right to left
              textDirection: TextDirection.rtl,
              // chhota font
              style: scriptStyle('urdu', size: 15, color: HarfColors.textMuted)),
          // lakeer
          const Divider(height: 24),
          // har line
          for (final line in page.lines)
            // padding
            Padding(
              // title ke neeche zyada faasla
              padding: EdgeInsets.only(bottom: line.kind == 'title' ? 10 : 2),
              // text
              child: Text(
                // bullet ho to nishaan
                line.kind == 'bullet' ? '•  ${line.text}' : line.text,
                // right to left
                textDirection: TextDirection.rtl,
                // title beech mein, baaqi daayein
                textAlign: line.kind == 'title' ? TextAlign.center : TextAlign.right,
                // Arabic ho to Naskh, warna Nastaliq
                style: scriptStyle(line.arabic ? 'arabic' : 'urdu',
                        size: line.kind == 'title' ? _size * 1.2 : _size, color: HarfColors.text)
                    .copyWith(fontWeight: line.kind == 'title' ? FontWeight.w700 : null),
              ),
            ),
        ],
      ),
    );
  }
}
