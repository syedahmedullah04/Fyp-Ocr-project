// book_search.dart
//
// Search in every book of the library, on the phone (offline): the saved
// text of every page is searched line by line. Urdu / Arabic are compared
// without harakat and with the different shapes of a letter taken as one
// (أ إ آ ٱ = ا, ي ى ے = ی, ه ة ۃ ھ = ہ, ك = ک, Arabic-Indic digits = 0-9),
// so "اللہ" also finds "اللّٰهُ".

// books aur pages
import 'book_session.dart';
// page ki printed lines
import 'page_markdown.dart';

/// Harakat, Quranic marks, tatweel and invisible direction / joining marks:
/// left out when comparing.
// harakat, Quran ke nishaan, tatweel aur chhupe nishaan - search mein nazar andaaz
final _ignored = RegExp('[\u0610-\u061A\u064B-\u065F\u0670\u06D6-\u06ED\u0640'
    '\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFEFF]');

// ek harf ki mukhtalif shaklein ek shakal mein
const _sameLetter = {
  // alif
  'أ': 'ا', 'إ': 'ا', 'آ': 'ا', 'ٱ': 'ا', 'ٲ': 'ا', 'ٳ': 'ا',
  // ye
  'ي': 'ی', 'ى': 'ی', 'ے': 'ی', 'ۓ': 'ی', 'ئ': 'ی', 'ې': 'ی', 'ۍ': 'ی',
  // he / ta marbuta
  'ه': 'ہ', 'ة': 'ہ', 'ۃ': 'ہ', 'ھ': 'ہ', 'ۀ': 'ہ', 'ە': 'ہ',
  // kaf
  'ك': 'ک', 'ڪ': 'ک',
  // waw with hamza
  'ؤ': 'و',
};

// space pehchanne ka pattern
final _space = RegExp(r'\s');

/// [text] made comparable, and for every character of it the index of the
/// character of [original] it came from.
// NormalizedText: search ke liye saaf kiya text + har harf asal mein kahan tha
class NormalizedText {
  // private constructor
  NormalizedText._(this.original, this.text, this.origin);

  // asal text se saaf text banana
  factory NormalizedText.of(String original) {
    // saaf text
    final out = StringBuffer();
    // har saaf harf ka asal index
    final origin = <int>[];
    // shuru mein space nahi
    var lastSpace = true; // no space at the start
    // Unicode huroof
    final units = original.runes.toList();
    // asal text mein index
    var i = 0; // UTF-16 index of the current rune in [original]
    // har harf
    for (final rune in units) {
      // harf
      var ch = String.fromCharCode(rune);
      // us ki asal jagah
      final at = i;
      // agla index
      i += ch.length;
      // harakat waghera chhodo
      if (_ignored.hasMatch(ch)) continue;
      // space ho to
      if (_space.hasMatch(ch)) {
        // lagatar space ek hi
        if (lastSpace) continue;
        // ek space
        out.write(' ');
        // us ki asal jagah
        origin.add(at);
        // pichla space tha
        lastSpace = true;
        // agla
        continue;
      }
      // harf ki aam shakal
      ch = _sameLetter[ch] ?? ch;
      // Arabic digits 0-9 mein
      if (rune >= 0x0660 && rune <= 0x0669) ch = String.fromCharCode(rune - 0x0660 + 0x30);
      // Urdu/Persian digits 0-9 mein
      if (rune >= 0x06F0 && rune <= 0x06F9) ch = String.fromCharCode(rune - 0x06F0 + 0x30);
      // chhote huroof mein likhna
      out.write(ch.toLowerCase());
      // har likhe harf ke liye
      for (var k = 0; k < ch.length; k++) {
        // asal jagah
        origin.add(at);
      }
      // space nahi tha
      lastSpace = false;
    }
    // saaf text
    var text = out.toString();
    // aakhir mein space ho to
    if (text.endsWith(' ')) {
      // hata do
      text = text.substring(0, text.length - 1);
      // us ki jagah bhi
      origin.removeLast();
    }
    // nateeja
    return NormalizedText._(original, text, origin);
  }

  // asal text
  final String original;
  // saaf text
  final String text;
  // har saaf harf ka asal index
  final List<int> origin;

  /// Where [query] (already normalised) is found, as [start, end) ranges of
  /// [original]; a range takes in the harakat written after its last letter.
  // query kahan kahan mili (asal text ki ranges)
  List<(int, int)> find(String query) {
    // ranges
    final ranges = <(int, int)>[];
    // khaali query
    if (query.isEmpty) return ranges;
    // kahan se dhoondna
    var from = 0;
    // baar baar
    while (true) {
      // agli jagah
      final at = text.indexOf(query, from);
      // nahi mili
      if (at < 0) break;
      // asal shuru
      final start = origin[at];
      // aakhri harf
      final lastAt = at + query.length - 1;
      // asal aakhir
      var end = origin[lastAt] + 1;
      // the letter may be a surrogate pair, then its marks follow
      // aakhri harf ke baad ke harakat bhi shamil
      while (end < original.length) {
        // agla harf
        final ch = original[end];
        // haraka ho (space nahi)
        if (_ignored.hasMatch(ch) && !_space.hasMatch(ch)) {
          // shamil
          end++;
        // surrogate pair ka doosra hissa
        } else if (end > 0 && _isHighSurrogate(original.codeUnitAt(end - 1))) {
          // shamil
          end++;
        // warna
        } else {
          // ruk jao
          break;
        }
      }
      // range jorna
      ranges.add((start, end));
      // aage dhoondna
      from = at + query.length;
    }
    // ranges
    return ranges;
  }
}

// UTF-16 surrogate ka pehla hissa?
bool _isHighSurrogate(int unit) => unit >= 0xD800 && unit <= 0xDBFF;

/// The search text in its comparable form.
// query ko saaf karna
String normalizeForSearch(String text) => NormalizedText.of(text).text;

/// One printed line of a page in which the query was found.
// SearchHit: ek mili hui line
class SearchHit {
  // constructor
  SearchHit({required this.book, required this.page, required this.lineIndex, required this.line,
      required this.ranges});

  // kis book mein
  final BookSession book;
  // kis page par
  final BookPage page;

  /// Index of the line among the page's printed lines (0 = first).
  // page ki kaunsi line
  final int lineIndex;
  // line ka text
  final String line;

  /// Where the query is in [line] ([start, end) of its characters).
  // line mein kahan mili
  final List<(int, int)> ranges;
}

/// Shortest query that is searched (in letters, after normalising).
// kam se kam 2 huroof ki query
const minSearchLength = 2;

/// Every line of every page of [books] that contains [query]; books in the
/// given order, pages and lines in book order.
// saari books mein query dhoondna
List<SearchHit> searchBooks(Iterable<BookSession> books, String query) {
  // query saaf
  final q = normalizeForSearch(query);
  // bohat chhoti
  if (q.replaceAll(' ', '').length < minSearchLength) return [];
  // nateeje
  final hits = <SearchHit>[];
  // har book
  for (final book in books) {
    // har page
    for (final page in book.pages) {
      // page ki printed lines
      final lines = printedLines(page.markdown);
      // har line
      for (var i = 0; i < lines.length; i++) {
        // line mein dhoondna
        final ranges = NormalizedText.of(lines[i]).find(q);
        // mili
        if (ranges.isNotEmpty) {
          // nateeja jorna
          hits.add(SearchHit(book: book, page: page, lineIndex: i, line: lines[i], ranges: ranges));
        }
      }
    }
  }
  // nateeje
  return hits;
}

/// A short part of [line] around its first match (for the results list):
/// at most [width] characters, "…" where it was cut. Returns the text and
/// the match ranges moved into it.
// line ka chhota hissa match ke aas paas (results list ke liye)
(String, List<(int, int)>) snippet(String line, List<(int, int)> ranges, {int width = 70}) {
  // chhoti line ya match nahi
  if (line.length <= width || ranges.isEmpty) return (line, ranges);
  // pehla match
  final (s, e) = ranges.first;
  // match beech mein aaye
  var from = (s - (width - (e - s)) ~/ 2).clamp(0, line.length);
  // aakhir
  var to = (from + width).clamp(0, line.length);
  // shuru dobara (aakhir ke hisaab se)
  from = (to - width).clamp(0, line.length);
  // do not cut inside a word
  // lafz ke beech na katay - peeche jao
  while (from > 0 && from < s && line[from - 1] != ' ') {
    // peeche
    from--;
  }
  // aage bhi
  while (to < line.length && to > e && line[to] != ' ') {
    // aage
    to++;
  }
  // shuru kata to …
  final pre = from > 0 ? '… ' : '';
  // aakhir kata to …
  final post = to < line.length ? ' …' : '';
  // ranges nayi jagah par
  final moved = [
    for (final (a, b) in ranges)
      if (a >= from && b <= to) (a - from + pre.length, b - from + pre.length)
  ];
  // chhota text aur ranges
  return ('$pre${line.substring(from, to)}$post', moved);
}
