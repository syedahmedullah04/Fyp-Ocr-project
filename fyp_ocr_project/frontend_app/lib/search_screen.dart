// search_screen.dart
//
// "Search in all books" (opened from My Books): type an Urdu or Arabic word
// or phrase; every line of every saved page that contains it is listed with
// its book and page number. Tapping a result opens that page with the word
// highlighted (SearchPageScreen); its words can be tapped for their meaning,
// and the page can be opened with its photo. Works offline, on the saved text (see book_search.dart).

// Timer
import 'dart:async';

// Flutter widgets
import 'package:flutter/material.dart';

// settings
import 'app_settings.dart';
// search ka kaam
import 'book_search.dart';
// books
import 'book_session.dart';
// Markdown helpers
import 'page_markdown.dart';
// page review screen
import 'page_review_screen.dart';
// rang aur fonts
import 'theme.dart';
// tap wali line
import 'word_meaning.dart';

/// Gold background behind the found word.
// mile hue lafz ka rang
const _found = HarfColors.highlight;

/// [text] with the [ranges] highlighted.
// text mein mili jagahon ko highlight karna
TextSpan highlightSpan(String text, List<(int, int)> ranges, TextStyle style) {
  // hisse
  final spans = <TextSpan>[];
  // kahan tak ho chuka
  var at = 0;
  // har mili jagah
  for (final (s, e) in ranges) {
    // ghalat range chhodo
    if (s < at || e > text.length) continue;
    // pehle ka saada text
    if (s > at) spans.add(TextSpan(text: text.substring(at, s)));
    // mila hua hissa
    spans.add(TextSpan(
        // text
        text: text.substring(s, e),
        // rangeen
        style: const TextStyle(backgroundColor: _found, color: HarfColors.text)));
    // aage
    at = e;
  }
  // baaki text
  if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
  // nateeja
  return TextSpan(style: style, children: spans);
}

// SearchScreen: saari books mein dhoondna
class SearchScreen extends StatefulWidget {
  // constructor
  const SearchScreen({super.key, required this.library, required this.settings});

  // library
  final BookLibrary library;
  // settings
  final AppSettings settings;

  // state
  @override
  // state banana
  State<SearchScreen> createState() => _SearchScreenState();
}

// screen ki state
class _SearchScreenState extends State<SearchScreen> {
  // search box
  final _query = TextEditingController();
  // likhne ke baad intezar ka timer
  Timer? _debounce;
  // nateeje
  List<SearchHit> _hits = [];
  // kya dhoonda
  String _searched = '';

  // band karte waqt
  @override
  // dispose
  void dispose() {
    // timer band
    _debounce?.cancel();
    // controller khatam
    _query.dispose();
    // parent
    super.dispose();
  }

  // likha badla
  void _changed(String text) {
    // purana timer band
    _debounce?.cancel();
    // 250 ms baad dhoondna
    _debounce = Timer(const Duration(milliseconds: 250), () => _search(text));
  }

  // dhoondna
  void _search(String text) {
    // screen band
    if (!mounted) return;
    // update
    setState(() {
      // query
      _searched = text.trim();
      // saari books mein
      _hits = searchBooks(widget.library.books, _searched);
    });
  }

  // nateeja kholna
  void _open(SearchHit hit) => Navigator.of(context).push(MaterialPageRoute<void>(
        // page screen
        builder: (_) => SearchPageScreen(hit: hit, query: _searched, settings: widget.settings),
      ));

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // kitne alag pages
    final pages = {for (final h in _hits) '${h.book.id}/${h.page.number}'}.length;
    // query bohat chhoti?
    final tooShort = normalizeForSearch(_searched).replaceAll(' ', '').length < minSearchLength;
    // screen
    return Scaffold(
      // body patti ke peeche
      extendBodyBehindAppBar: true,
      // upar ki patti
      appBar: AppBar(title: const Text('Search in all books')),
      // background
      body: HarfBackground(
        // safe area
        child: SafeArea(
          // column
          child: Column(
            // hisse
            children: [
              // search box
              Padding(
                // faasla
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                // text box
                child: TextField(
                  // controller
                  controller: _query,
                  // keyboard foran
                  autofocus: true,
                  // right to left
                  textDirection: TextDirection.rtl,
                  // keyboard par search button
                  textInputAction: TextInputAction.search,
                  // font
                  style: scriptStyle('arabic', size: 18),
                  // likhte hi
                  onChanged: _changed,
                  // Enter par foran
                  onSubmitted: _search,
                  // shakal
                  decoration: InputDecoration(
                    // hint
                    hintText: 'Urdu / Arabic word or phrase',
                    // hint left to right
                    hintTextDirection: TextDirection.ltr,
                    // search icon
                    prefixIcon: const Icon(Icons.search, color: HarfColors.gold),
                    // kuch likha ho to clear button
                    suffixIcon: _query.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear',
                            icon: const Icon(Icons.clear),
                            onPressed: () {
                              _query.clear();
                              _search('');
                            },
                          ),
                    // bhara hua
                    filled: true,
                    // rang
                    fillColor: HarfColors.navy.withValues(alpha: 0.6),
                    // border
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                ),
              ),
              // query theek ho to ginti
              if (!tooShort)
                // padding
                Padding(
                  // faasla
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
                  // align
                  child: Align(
                    // bayein
                    alignment: Alignment.centerLeft,
                    // text
                    child: Text(
                      // kuch na mila ya kitni lines
                      _hits.isEmpty
                          ? 'Not found in any book'
                          : '${_hits.length} ${_hits.length == 1 ? 'line' : 'lines'} '
                              'on $pages ${pages == 1 ? 'page' : 'pages'}',
                      // chhota text
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ),
              // baaki jagah
              Expanded(
                // chhoti query ho to hidayat
                child: tooShort
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(32),
                          child: Text(
                            'Type at least $minSearchLength letters.\n'
                            'Harakat are not needed: "اللہ" also finds "اللّٰهُ".',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ),
                      )
                    // warna nateejon ki list
                    : ListView.builder(
                        // faasla
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                        // kitne
                        itemCount: _hits.length,
                        // har nateeja
                        itemBuilder: (context, i) => _HitTile(hit: _hits[i], onTap: () => _open(_hits[i])),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// _HitTile: ek nateeja
class _HitTile extends StatelessWidget {
  // constructor
  const _HitTile({required this.hit, required this.onTap});

  // nateeja
  final SearchHit hit;
  // tap
  final VoidCallback onTap;

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // line ka chhota hissa
    final (text, ranges) = snippet(hit.line, hit.ranges);
    // zuban
    final language = looksArabic(hit.line) ? 'arabic' : 'urdu';
    // card
    return Card(
      // neeche faasla
      margin: const EdgeInsets.only(bottom: 8),
      // tap
      child: InkWell(
        // tap
        onTap: onTap,
        // gol kone
        borderRadius: BorderRadius.circular(18),
        // padding
        child: Padding(
          // faasla
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
          // column
          child: Column(
            // poori chaudai
            crossAxisAlignment: CrossAxisAlignment.stretch,
            // hisse
            children: [
              // book aur page
              Text('${hit.book.title}  ·  Page ${hit.page.number}',
                  // ek line
                  maxLines: 1,
                  // lamba ho to ...
                  overflow: TextOverflow.ellipsis,
                  // style
                  style: const TextStyle(color: HarfColors.brightGold, fontWeight: FontWeight.w600)),
              // line highlight ke saath
              Text.rich(
                // highlight
                highlightSpan(text, ranges, scriptStyle(language, size: 17)),
                // right to left
                textDirection: TextDirection.rtl,
                // daayein
                textAlign: TextAlign.right,
                // 2 lines tak
                maxLines: 2,
                // lamba ho to ...
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One page of a search result: its printed lines, every match highlighted,
/// scrolled to the line that was tapped.
// SearchPageScreen: nateeje wala poora page
class SearchPageScreen extends StatefulWidget {
  // constructor
  const SearchPageScreen({super.key, required this.hit, required this.query, required this.settings});

  // nateeja
  final SearchHit hit;
  // query
  final String query;
  // settings
  final AppSettings settings;

  // state
  @override
  // state banana
  State<SearchPageScreen> createState() => _SearchPageScreenState();
}

// screen ki state
class _SearchPageScreenState extends State<SearchPageScreen> {
  // tap ki hui line ki key
  final _tapped = GlobalKey();

  // shuru
  @override
  // initState
  void initState() {
    // parent
    super.initState();
    // pehle frame ke baad
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // tap ki hui line
      final target = _tapped.currentContext;
      // mili to
      if (target != null) {
        // us tak scroll
        Scrollable.ensureVisible(target, alignment: 0.3, duration: const Duration(milliseconds: 300));
      }
    });
  }

  // photo ke saath kholna
  void _withPhoto() {
    // book
    final book = widget.hit.book;
    // review screen
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => PageReviewScreen(
          session: book, settings: widget.settings, initialIndex: book.pages.indexOf(widget.hit.page)),
    ));
  }

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // nateeja
    final hit = widget.hit;
    // saaf query
    final query = normalizeForSearch(widget.query);
    // page ki lines
    final lines = printedLines(hit.page.markdown);
    // har line mein dhoondna
    final found = [for (final l in lines) NormalizedText.of(l).find(query)];
    // kul kitni dafa
    final count = found.fold<int>(0, (n, r) => n + r.length);
    // screen
    return Scaffold(
      // body patti ke peeche
      extendBodyBehindAppBar: true,
      // upar ki patti
      appBar: AppBar(
        // do lines
        title: Column(
          // bayein se
          crossAxisAlignment: CrossAxisAlignment.start,
          // hisse
          children: [
            // page aur book
            Text('Page ${hit.page.number}  ·  ${hit.book.title}', maxLines: 1, overflow: TextOverflow.ellipsis),
            // kitni dafa mila
            Text('"${widget.query}" found $count ${count == 1 ? 'time' : 'times'} on this page',
                style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
        // buttons
        actions: [
          // photo button
          IconButton(
            // tooltip
            tooltip: 'Open with the photo',
            // icon
            icon: const Icon(Icons.compare),
            // dabane par
            onPressed: _withPhoto,
          ),
        ],
      ),
      // background
      body: HarfBackground(
        // safe area
        child: SafeArea(
          // scroll
          child: SingleChildScrollView(
            // faasla
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            // card
            child: Card(
              // padding
              child: Padding(
                // faasla
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                // column
                child: Column(
                  // poori chaudai
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  // hisse
                  children: [
                    // har line
                    for (var i = 0; i < lines.length; i++)
                      // tap wali line
                      TappableLine(
                        // text
                        lines[i],
                        // tap ki hui line ko key
                        key: i == hit.lineIndex ? _tapped : null,
                        // font
                        style: scriptStyle(looksArabic(lines[i]) ? 'arabic' : 'urdu', size: 18),
                        // highlight
                        highlight: found[i],
                        // rang
                        highlightColor: _found,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
