// book_session.dart
//
// Books and the user's library. A BookSession is one book: its pages, in
// order. BookLibrary holds all books of the signed-in user, remembers which
// one was open, and saves every change to the phone right away, so the app
// opens where the user left off.

// Timer
import 'dart:async';
// JSON
import 'dart:convert';
// files aur folders
import 'dart:io';

// ChangeNotifier aur debugPrint
import 'package:flutter/foundation.dart';
// app ka documents folder
import 'package:path_provider/path_provider.dart';
// phone ka key-value store
import 'package:shared_preferences/shared_preferences.dart';

// OcrResult
import 'api_service.dart';
// Markdown helpers
import 'page_markdown.dart';

/// Script of the book (sent to the backend as "language").
// OcrLanguage: page ka script
enum OcrLanguage {
  // Urdu
  urdu('urdu', 'Urdu'),
  // Arabic
  arabic('arabic', 'Arabic'),
  // dono
  mixed('mixed', 'Mixed');

  // server wali value aur dikhane wala naam
  const OcrLanguage(this.apiValue, this.label);

  /// Value of the backend's `language` form field.
  // server ko bheji jaane wali value
  final String apiValue;
  // screen par naam
  final String label;

  // text se OcrLanguage (na mile to mixed)
  static OcrLanguage parse(String? value) =>
      values.firstWhere((l) => l.apiValue == value, orElse: () => mixed);
}

/// Short fingerprint of a text (FNV-1a + length): tells whether a saved
/// Khulasa was made from the text as it is now.
String textFingerprint(String text) {
  var h = 0x811c9dc5;
  for (final c in text.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xffffffff;
  }
  return '${text.length}-${h.toRadixString(16)}';
}

/// A Khulasa the server wrote, kept with the page or book so it is shown
/// again without asking the server.
class Khulasa {
  const Khulasa({required this.summary, required this.source, required this.createdAt});

  factory Khulasa.of(String summary, String sourceText) =>
      Khulasa(summary: summary, source: textFingerprint(sourceText), createdAt: DateTime.now());

  factory Khulasa.fromJson(Map<String, dynamic> json) => Khulasa(
        summary: json['summary'] as String,
        source: json['source'] as String? ?? '',
        createdAt: DateTime.tryParse(json['created_at'] as String? ?? '') ?? DateTime.now(),
      );

  final String summary;

  /// [textFingerprint] of the text it was made from.
  final String source;
  final DateTime createdAt;

  /// Made from exactly this text (not edited since)?
  bool isFor(String text) => source == textFingerprint(text);

  Map<String, dynamic> toJson() =>
      {'summary': summary, 'source': source, 'created_at': createdAt.toIso8601String()};
}

/// One digitised page of a book.
// BookPage: book ka ek digitise kiya hua page
class BookPage {
  // constructor
  BookPage(
      {required this.number,
      required this.result,
      required this.imagePath,
      this.editedMarkdown,
      this.favorite = false,
      this.khulasa,
      DateTime? createdAt})
      // tareekh na di ho to abhi
      : createdAt = createdAt ?? DateTime.now();

  // saved JSON se page
  factory BookPage.fromJson(Map<String, dynamic> json) => BookPage(
        // page number
        number: json['number'] as int,
        // server ka nateeja
        result: OcrResult.fromJson(json['result'] as Map<String, dynamic>),
        // photo ka raasta
        imagePath: json['image_path'] as String? ?? '',
        // user ka edit (agar ho)
        editedMarkdown: json['edited_markdown'] as String?,
        // favourite
        favorite: json['favorite'] as bool? ?? false,
        khulasa: json['khulasa'] == null ? null : Khulasa.fromJson(json['khulasa'] as Map<String, dynamic>),
        // banane ki tareekh
        createdAt: DateTime.tryParse(json['created_at'] as String? ?? ''),
      );

  /// 1-based page number in the book.
  // book mein page number (1 se)
  int number;
  // OCR ka nateeja
  final OcrResult result;
  // photo ki file
  final String imagePath;
  // kab bana
  final DateTime createdAt;

  /// The page as the user corrected it in the review screen (Markdown);
  /// null = not edited. When set, it is what is shown, copied and exported.
  // user ka theek kiya hua text (null = edit nahi)
  String? editedMarkdown;

  /// Marked as a favourite scan by the user (Favorites screen).
  // favourite hai?
  bool favorite;

  /// The page's Khulasa, once the user asked for it.
  Khulasa? khulasa;

  // edit hua?
  bool get isEdited => editedMarkdown != null;

  /// The page as Markdown: the user's edit, else the extracted page.
  // page Markdown mein: edit ho to woh, warna OCR wala
  String get markdown => editedMarkdown ?? displayMarkdown(result);

  /// Page text with paragraphs, bullets and table columns (TAB) preserved:
  /// the user's edit, else from the corrected Markdown or the rough draft.
  // page ka saada text
  String get text => isEdited ? markdownToPlain(editedMarkdown!) : result.currentText();

  /// Header line used in the master document ("Page 3").
  // Page 3 jaisa heading
  String get header => 'Page $number';

  // page ko JSON mein (save ke liye)
  Map<String, dynamic> toJson() => {
        'number': number,
        'result': result.toJson(),
        'image_path': imagePath,
        if (editedMarkdown != null) 'edited_markdown': editedMarkdown,
        if (favorite) 'favorite': true,
        if (khulasa != null) 'khulasa': khulasa!.toJson(),
        'created_at': createdAt.toIso8601String(),
      };
}

/// One book: its pages in order.
// BookSession: ek book aur us ke pages
class BookSession extends ChangeNotifier {
  // constructor
  BookSession(
      {String? id, this.title = 'My Book', this.favorite = false, DateTime? createdAt, DateTime? updatedAt})
      // id na di ho to waqt se nayi id
      : id = id ?? DateTime.now().microsecondsSinceEpoch.toRadixString(36),
        // banane ki tareekh
        createdAt = createdAt ?? DateTime.now(),
        // aakhri tabdeeli
        updatedAt = updatedAt ?? DateTime.now();

  // saved JSON se book
  factory BookSession.fromJson(Map<String, dynamic> json) {
    // book banana
    final book = BookSession(
      // id
      id: json['id'] as String,
      // naam
      title: json['title'] as String? ?? 'My Book',
      // favourite
      favorite: json['favorite'] as bool? ?? false,
      // banane ki tareekh
      createdAt: DateTime.tryParse(json['created_at'] as String? ?? ''),
      // tabdeeli ki tareekh
      updatedAt: DateTime.tryParse(json['updated_at'] as String? ?? ''),
    );
    // pages jorna
    book._pages.addAll((json['pages'] as List<dynamic>? ?? [])
        .map((p) => BookPage.fromJson(p as Map<String, dynamic>)));
    if (json['khulasa'] != null) book.khulasa = Khulasa.fromJson(json['khulasa'] as Map<String, dynamic>);
    // book wapas
    return book;
  }

  // book ki id
  final String id;
  // book ka naam
  String title;

  /// Marked as a favourite by the user (Favorites screen).
  // favourite?
  bool favorite;

  /// Khulasa of the whole book, once the user asked for it.
  Khulasa? khulasa;

  /// Id of the user whose library holds this book (set by [BookLibrary]).
  // kis user ki book
  String? ownerId;
  // kab bani
  final DateTime createdAt;
  // kab badli
  DateTime updatedAt;
  // pages (private list)
  final List<BookPage> _pages = [];

  // pages ki copy (bahar se badal na sakein)
  List<BookPage> get pages => List.unmodifiable(_pages);
  // kitne pages
  int get pageCount => _pages.length;
  // khaali book?
  bool get isEmpty => _pages.isEmpty;

  // kuch badla: tareekh update aur screens/save ko batana
  void _changed() {
    // abhi ka waqt
    updatedAt = DateTime.now();
    // batana
    notifyListeners();
  }

  /// Appends an extracted page as the next page of the book.
  // naya page aakhir mein jorna
  BookPage addPage(OcrResult result, String imagePath) {
    // agla page number
    final page = BookPage(number: _pages.length + 1, result: result, imagePath: imagePath);
    // list mein
    _pages.add(page);
    // save aur update
    _changed();
    // naya page wapas
    return page;
  }

  /// Removes a page and renumbers the following ones.
  // page hatana aur baad wale pages ke number theek karna
  void removePage(BookPage page) {
    // hatana
    _pages.remove(page);
    // har page
    for (var i = 0; i < _pages.length; i++) {
      // naya number
      _pages[i].number = i + 1;
    }
    // save
    _changed();
  }

  /// Removes every page.
  // saare pages hatana
  void clear() {
    // khaali
    _pages.clear();
    // save
    _changed();
  }

  /// Saves the user's correction of a page (null = back to the extracted text).
  // page ka edit save karna (null = wapas OCR text)
  void editPage(BookPage page, String? markdown) {
    // edit
    page.editedMarkdown = markdown;
    // save
    _changed();
  }

  // book favourite on/off
  void toggleFavorite() {
    // ulta
    favorite = !favorite;
    // batana
    notifyListeners(); // not a content change: the book keeps its place in "recent"
  }

  /// Marks / unmarks a page of this book as a favourite scan.
  // page favourite on/off
  void toggleFavoritePage(BookPage page) {
    // ulta
    page.favorite = !page.favorite;
    // batana
    notifyListeners();
  }

  /// Keeps a Khulasa the server wrote: of [page], or of the book when null.
  void saveKhulasa(Khulasa value, {BookPage? page}) {
    if (page == null) {
      khulasa = value;
    } else {
      page.khulasa = value;
    }
    notifyListeners(); // saved, but not a content change
  }

  /// All page texts in order: what the book's Khulasa is made from.
  String get khulasaText => _pages.map((p) => p.text).join('\n\n');

  // book ka naam badalna
  void rename(String newTitle) {
    // khaali naya naam ho to purana hi
    title = newTitle.trim().isEmpty ? title : newTitle.trim();
    // save
    _changed();
  }

  /// The whole book as one document:
  ///
  ///     Page 1
  ///     [text of page 1]
  ///
  ///     Page 2
  ///     [text of page 2]
  // poori book ek document: Page 1 + text, Page 2 + text
  String get masterText => _pages.map((p) => '${p.header}\n${p.text}').join('\n\n');

  /// Number of words (cells) read with confidence below [threshold] (0-100).
  // kitne lafz highlight ki hadd se kam confidence ke hain
  int lowConfidenceCount(double threshold) => _pages
      .expand((p) => p.result.cells)
      .where((c) => c.isRead && c.text.isNotEmpty && c.confidence < threshold)
      .length;

  // book ko JSON mein (save ke liye)
  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        if (favorite) 'favorite': true,
        if (khulasa != null) 'khulasa': khulasa!.toJson(),
        'created_at': createdAt.toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
        'pages': [for (final p in _pages) p.toJson()],
      };
}

/// All books of one user, saved as JSON files in the app's documents folder
/// (`books/<user id>/<book id>.json`).
// BookLibrary: ek user ki saari books (phone par JSON files)
class BookLibrary extends ChangeNotifier {
  // private constructor
  BookLibrary._(this._dir, this._prefs, this.userId);

  /// Loads the user's books; creates a first book if there is none.
  // user ki books kholna; koi na ho to pehli book banana
  static Future<BookLibrary> open(String userId) async {
    // app ka documents folder
    final docs = await getApplicationDocumentsDirectory();
    // books/<user id> folder
    final dir = Directory('${docs.path}/books/$userId');
    // folder bana dena
    await dir.create(recursive: true);
    // library banana
    final library = BookLibrary._(dir, await SharedPreferences.getInstance(), userId);
    // books load
    await library._load();
    // wapas
    return library;
  }

  // books ka folder
  final Directory _dir;
  // settings store
  final SharedPreferences _prefs;
  // user id
  final String userId;
  // saari books
  final List<BookSession> _books = [];
  // jis book mein naye pages jaate hain
  BookSession? _active;
  // har book ka save timer
  final Map<String, Timer> _pendingSaves = {};

  // active book ki key (har user ki alag)
  String get _kActive => 'active_book_$userId';

  /// Most recently changed first.
  // books, aakhri badli hui pehle
  List<BookSession> get books =>
      List.unmodifiable(_books..sort((a, b) => b.updatedAt.compareTo(a.updatedAt)));

  /// Pages marked as favourite scans, newest first.
  // favourite pages, naye pehle
  List<(BookSession, BookPage)> get favoritePages {
    // har book ke favourite pages
    final all = [for (final b in _books) for (final p in b.pages) if (p.favorite) (b, p)]
      // naye pehle
      ..sort((x, y) => y.$2.createdAt.compareTo(x.$2.createdAt));
    // wapas
    return all;
  }

  /// Books marked as favourites, most recently changed first.
  // favourite books
  List<BookSession> get favorites => books.where((b) => b.favorite).toList();

  /// The most recently added pages of all books, newest first (scan history).
  // scan history: saari books ke naye pages pehle
  List<(BookSession, BookPage)> recentPages({int limit = 50}) {
    // har book ka har page
    final all = [for (final b in _books) for (final p in b.pages) (b, p)]
      // naye pehle
      ..sort((x, y) => y.$2.createdAt.compareTo(x.$2.createdAt));
    // pehle 'limit' pages
    return all.take(limit).toList();
  }

  /// The book that new pages are added to.
  // active book
  BookSession get active => _active!;

  // folder se saari books load karna
  Future<void> _load() async {
    // har file
    await for (final f in _dir.list()) {
      // sirf .json
      if (f is! File || !f.path.endsWith('.json')) continue;
      // koshish
      try {
        // JSON parh kar book banana aur list mein
        _track(BookSession.fromJson(jsonDecode(await f.readAsString()) as Map<String, dynamic>));
      // kharab file
      } catch (e) {
        // chhod kar aage
        debugPrint('Skipping unreadable book ${f.path}: $e');
      }
    }
    // koi book nahi
    if (_books.isEmpty) {
      // pehli book banana
      await create('My First Book');
      // khatam
      return;
    }
    // pichli dafa kaunsi book khuli thi
    final activeId = _prefs.getString(_kActive);
    // woh active, warna sab se nayi
    _active = _books.firstWhere((b) => b.id == activeId, orElse: () => books.first);
  }

  // book ko list mein lena aur us ki tabdeeli par save lagana
  void _track(BookSession book) {
    // kis user ki
    book.ownerId = userId;
    // list mein
    _books.add(book);
    // book badle to
    book.addListener(() {
      // thodi der baad save
      _scheduleSave(book);
      // screens ko batana
      notifyListeners();
    });
  }

  // book ki file ka raasta
  File _file(BookSession book) => File('${_dir.path}/${book.id}.json');

  /// Saves shortly after the last change (several quick changes = one write).
  // aakhri tabdeeli ke 300 ms baad save (kai tabdeeliyan = ek save)
  void _scheduleSave(BookSession book) {
    // purana timer cancel
    _pendingSaves[book.id]?.cancel();
    // naya timer
    _pendingSaves[book.id] = Timer(const Duration(milliseconds: 300), () => _save(book));
  }

  // book ko file mein likhna
  Future<void> _save(BookSession book) async {
    // timer hatana
    _pendingSaves.remove(book.id)?.cancel();
    // book delete ho chuki
    if (!_books.contains(book)) return;
    // asal file
    final file = _file(book);
    // temporary file
    final tmp = File('${file.path}.tmp');
    // pehle .tmp mein likhna
    await tmp.writeAsString(jsonEncode(book.toJson()), flush: true);
    // phir rename (atomic: adhoori book kabhi nahi)
    await tmp.rename(file.path); // atomic: a crash never leaves half a book
  }

  /// Writes every pending change now (e.g. when the app goes to background).
  // abhi saare baqi saves kar dena (app band/background)
  Future<void> flush() async {
    // jin ka save baqi hai
    for (final book in _books.where((b) => _pendingSaves.containsKey(b.id)).toList()) {
      // save
      await _save(book);
    }
  }

  // nayi book banana
  Future<BookSession> create(String title) async {
    // naam (khaali ho to Untitled Book)
    final book = BookSession(title: title.trim().isEmpty ? 'Untitled Book' : title.trim());
    // list mein
    _track(book);
    // save
    await _save(book);
    // active
    await setActive(book);
    // wapas
    return book;
  }

  // active book badalna
  Future<void> setActive(BookSession book) async {
    // nayi active
    _active = book;
    // yaad rakhna
    await _prefs.setString(_kActive, book.id);
    // batana
    notifyListeners();
  }

  // book delete karna
  Future<void> delete(BookSession book) async {
    // save timer band
    _pendingSaves.remove(book.id)?.cancel();
    // list se hatana
    _books.remove(book);
    // file
    final file = _file(book);
    // file mitana
    if (await file.exists()) await file.delete();
    // koi book na bachi
    if (_books.isEmpty) {
      // nayi pehli book
      await create('My First Book');
    // active book delete hui
    } else if (identical(_active, book)) {
      // doosri active
      await setActive(books.first);
    }
    // batana
    notifyListeners();
  }

  @override
  // band karte waqt
  void dispose() {
    // har timer
    for (final t in _pendingSaves.values) {
      // band
      t.cancel();
    }
    // baaki safai
    super.dispose();
  }
}
