// dictionary.dart
//
// Offline word meanings (lughat) for a tapped word - no server, no AI.
// The data ships with the app (assets/dictionary/lughat.tsv.gz, made by
// tools/build_dictionary.py) from three sources:
//
//   q  Quran word by word: the meaning of each word form of the Quran (English)
//   a  Wiktionary, Arabic entries (English meanings)
//   u  Wiktionary, Urdu entries (English meanings)
//
// Each line: key TAB source TAB word TAB meanings ("; " between them),
// where key = the word without harakat, letter shapes unified
// (normalizeForSearch). A word that is not found as it is, is looked up
// again without the prefixes / endings Arabic and Urdu attach to it
// (و ف ب ل ال ..., ـهم ـكم ـنا ..., ـوں ـیں ...).

// UTF-8 encode/decode
import 'dart:convert' show utf8;
// gzip kholna
import 'dart:io' show gzip;
// byte lists
import 'dart:typed_data';

// app ke andar ki files (assets)
import 'package:flutter/services.dart' show rootBundle;

// normalizeForSearch
import 'book_search.dart';

/// Where a meaning comes from (shown under it, with the licence).
// DictionarySource: maani kahan se aaya
enum DictionarySource {
  // Quran lafz ba lafz
  quran('q', 'Quran word by word'),
  // Wiktionary Arabic
  arabic('a', 'Wiktionary · Arabic'),
  // Wiktionary Urdu
  urdu('u', 'Wiktionary · Urdu');

  // code aur naam
  const DictionarySource(this.code, this.label);
  // file mein code (q/a/u)
  final String code;
  // screen par naam
  final String label;

  // code se source dhoondna
  static DictionarySource? parse(String code) {
    // har source
    for (final s in values) {
      // mil gaya
      if (s.code == code) return s;
    }
    // nahi mila
    return null;
  }
}

// DictionaryEntry: ek lafz ka maani
class DictionaryEntry {
  // constructor
  const DictionaryEntry(this.source, this.word, this.meanings);

  // kahan se
  final DictionarySource source;

  /// The word as written in the source (with harakat where it has them).
  // lafz (harakat ke saath)
  final String word;
  // maani ki list
  final List<String> meanings;
}

/// What was found for a tapped word.
// Lookup: tap kiye lafz ka nateeja
class Lookup {
  // constructor
  const Lookup(this.tapped, this.foundAs, this.entries);

  /// The word as tapped (punctuation removed).
  // tap kiya lafz
  final String tapped;

  /// The form that was found, when it is not the tapped word itself
  /// (e.g. "الفرقان" for "وَالْفُرْقَانَ"); null for an exact find.
  // kis shakal mein mila (null = bilkul wahi)
  final String? foundAs;
  // maani
  final List<DictionaryEntry> entries;

  // kuch mila?
  bool get found => entries.isNotEmpty;
}

/// Letters (and digits) of a word; quotes, brackets, punctuation, ayah signs
/// and waqf marks around it are left out.
// lafz ke huroof ke ilawa sab (nuqte, brackets, ayat ke nishaan)
final _notWordPart = RegExp(r'[^ء-غف-ٰٟ-ۓەۺ-ۿ0-9A-Za-z]');

// lafz se faltu nishaan hatana
String cleanWord(String word) => word.replaceAll(_notWordPart, '');

// Normalised forms (see book_search.dart: ه -> ہ, ك -> ک, ي -> ی).
// shuru mein lagne wale huroof (wa, fa, bi, al ...)
const _prefixes = ['وبال', 'وال', 'فال', 'بال', 'کال', 'لل', 'ال', 'و', 'ف', 'ب', 'ل', 'ک', 'س'];
// aakhir mein lagne wale huroof (hum, kum, on, ein ...)
const _suffixes = ['ہما', 'ہم', 'ہن', 'کما', 'کم', 'کن', 'نا', 'ہا', 'ہ', 'ک', 'ی', 'وں', 'یں', 'ات', 'ون', 'ین'];

// OfflineDictionary: bina internet lughat
class OfflineDictionary {
  /// [data]: the UTF-8 lines, sorted by key (as tools/build_dictionary.py
  /// writes them). Looked up by binary search on the bytes - the 16 MB are
  /// not turned into a map, which would take seconds and much memory.
  // bytes se lughat banana
  OfflineDictionary.fromBytes(Uint8List data) : _data = data {
    // har line kahan shuru hoti hai
    final starts = <int>[0];
    // har byte
    for (var i = 0; i < data.length - 1; i++) {
      // newline ke baad nayi line
      if (data[i] == 10) starts.add(i + 1);
    }
    // khaali data
    if (data.isEmpty) starts.clear();
    // line starts ki list
    _starts = Int32List.fromList(starts);
  }

  // text se lughat (tests ke liye)
  OfflineDictionary.fromTsv(String tsv) : this.fromBytes(Uint8List.fromList(utf8.encode(tsv)));

  // lughat ki file
  static const asset = 'assets/dictionary/lughat.tsv.gz';
  // ek hi dafa load
  static Future<OfflineDictionary>? _loading;

  /// The dictionary of the app (read once, on first use).
  // pehli dafa file parh kar lughat banana
  static Future<OfflineDictionary> load() => _loading ??= () async {
        // file parhna
        final data = await rootBundle.load(asset);
        // gzip kholna
        final bytes = gzip.decode(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
        // lughat banana
        return OfflineDictionary.fromBytes(Uint8List.fromList(bytes));
      }();

  // saara data
  final Uint8List _data;
  // har line ka shuru
  late final Int32List _starts;

  /// Number of lines (word + source).
  // kitni lines
  int get size => _starts.length;

  /// -1 / 0 / 1: key of line [i] compared with [key] (bytes, like the sort).
  // line i ki key ko key se milana
  int _compare(int i, List<int> key) {
    // line ka shuru
    var p = _starts[i];
    // har byte
    for (var k = 0; k < key.length; k++, p++) {
      // line ka byte (khatam ho to tab)
      final b = p < _data.length ? _data[p] : 9;
      // line ki key chhoti
      if (b == 9) return -1; // line key is shorter
      // farq mila
      if (b != key[k]) return b < key[k] ? -1 : 1;
    }
    // barabar ya line ki key lambi
    return (p < _data.length && _data[p] == 9) ? 0 : 1;
  }

  // key ki saari entries dhoondna
  List<DictionaryEntry>? _get(String key) {
    // key bytes mein
    final k = utf8.encode(key);
    // binary search ki hadd
    var lo = 0, hi = _starts.length;
    // jab tak hadd hai
    while (lo < hi) {
      // beech
      final mid = (lo + hi) >> 1;
      // chhota hai
      if (_compare(mid, k) < 0) {
        // upar wala aadha
        lo = mid + 1;
      // warna
      } else {
        // neeche wala aadha
        hi = mid;
      }
    }
    // nateeje
    final out = <DictionaryEntry>[];
    // jab tak key wahi hai
    for (var i = lo; i < _starts.length && _compare(i, k) == 0; i++) {
      // line ka aakhir
      final end = i + 1 < _starts.length ? _starts[i + 1] - 1 : _data.length;
      // line ko tab se torna
      final f = utf8.decode(Uint8List.sublistView(_data, _starts[i], end)).split('	');
      // source
      final source = f.length >= 4 ? DictionarySource.parse(f[1]) : null;
      // entry jorna
      if (source != null) out.add(DictionaryEntry(source, f[2], f[3].trim().split('; ')));
    }
    // kuch na mila to null
    return out.isEmpty ? null : out;
  }

  /// Meanings of [word]: as written, else without its prefixes / endings
  /// (the longest remaining form that is in the dictionary).
  // lafz ka maani dhoondna
  Lookup lookup(String word) {
    // lafz saaf
    final tapped = cleanWord(word);
    // search wali shakal, bina space
    final key = normalizeForSearch(tapped).replaceAll(' ', '');
    // khaali
    if (key.isEmpty) return Lookup(tapped, null, const []);
    // pehle bilkul wahi lafz
    final exact = _get(key);
    // mil gaya
    if (exact != null) return Lookup(tapped, null, _ordered(exact));
    // aazmaye hue
    final tried = <String>{key};
    // aazmane wali shaklein
    final forms = <String>[];
    // har prefix (khaali bhi)
    for (final p in ['', ..._prefixes]) {
      // lafz is se shuru nahi
      if (!key.startsWith(p)) continue;
      // prefix hatana
      final stem = key.substring(p.length);
      // har suffix (khaali bhi)
      for (final s in ['', ..._suffixes]) {
        // lafz is par khatam nahi
        if (!stem.endsWith(s)) continue;
        // suffix hatana
        final core = stem.substring(0, stem.length - s.length);
        // bohat chhota ya pehle aazmaya
        if (core.length < 2 || !tried.add(core)) continue;
        // shakal jorna
        forms.add(core);
        // the article stays on a noun: و + الکتاب
        // al wala bhi
        if (p.endsWith('ال') && p.length > 2) forms.add('ال$core');
      }
    }
    // lambi shaklein pehle
    forms.sort((a, b) => b.length.compareTo(a.length));
    // har shakal
    for (final f in forms) {
      // dhoondna
      final hit = _get(f);
      // mil gaya
      if (hit != null) return Lookup(tapped, hit.first.word, _ordered(hit));
    }
    // kuch nahi mila
    return Lookup(tapped, null, const []);
  }

  /// Quran meanings first (they fit the books' Quran lines), then Arabic, Urdu.
  // Quran ke maani pehle, phir Arabic, phir Urdu
  static List<DictionaryEntry> _ordered(List<DictionaryEntry> e) =>
      [...e]..sort((a, b) => a.source.index.compareTo(b.source.index));
}
