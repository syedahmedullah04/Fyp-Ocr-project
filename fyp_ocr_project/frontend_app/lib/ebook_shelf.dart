// ebook_shelf.dart
//
// E-books (EPUB) the user made, kept inside the app: one folder per user
// (`ebooks/<user id>/` in the app's documents folder), each e-book with a
// small JSON file beside it (title, pages, language, date). Nothing is
// shared when an e-book is made; sharing is done from the E-books screen.

// JSON
import 'dart:convert';
// files aur folders
import 'dart:io';
// byte lists
import 'dart:typed_data';

// app ke andar ki files (fonts)
import 'package:flutter/services.dart' show rootBundle;
// app ka documents folder
import 'package:path_provider/path_provider.dart';

// books
import 'book_session.dart';
// EPUB banana
import 'export_service.dart';

// SavedEbook: phone par save ek e-book
class SavedEbook {
  // constructor
  const SavedEbook(
      {required this.file,
      required this.title,
      required this.pages,
      required this.language,
      required this.createdAt,
      required this.size});

  // EPUB file
  final File file;
  // naam
  final String title;
  // kitne pages
  final int pages;

  /// "ur" or "ar".
  // zuban: ur ya ar
  final String language;
  // kab bani
  final DateTime createdAt;

  /// Bytes.
  // file ka size (bytes)
  final int size;

  // saath wali JSON info file
  File get _info => File('${file.path}.json');
}

// EbookShelf: ek user ki e-books ka folder
class EbookShelf {
  // constructor
  EbookShelf(this.dir);

  // folder
  final Directory dir;

  /// The e-books of user [userId].
  // user ki shelf kholna
  static Future<EbookShelf> open(String userId) async {
    // documents folder
    final docs = await getApplicationDocumentsDirectory();
    // ebooks/<user id>
    return EbookShelf(Directory('${docs.path}/ebooks/$userId'));
  }

  /// Newest first.
  // saari e-books, nayi pehle
  Future<List<SavedEbook>> list() async {
    // folder hi nahi
    if (!await dir.exists()) return [];
    // list
    final books = <SavedEbook>[];
    // folder ki har cheez
    await for (final f in dir.list()) {
      // sirf .epub files
      if (f is! File || !f.path.endsWith('.epub')) continue;
      // info
      Map<String, dynamic> info = {};
      // koshish
      try {
        // JSON info parhna
        info = jsonDecode(await File('${f.path}.json').readAsString()) as Map<String, dynamic>;
      // info file nahi ya kharab
      } catch (_) {
        // no or unreadable info file: the file name and date are shown
      }
      // file ka size aur tareekh
      final stat = await f.stat();
      // e-book jorna
      books.add(SavedEbook(
        // file
        file: f,
        // naam (info na ho to file ka naam)
        title: info['title'] as String? ?? f.uri.pathSegments.last.replaceAll('.epub', ''),
        // pages
        pages: info['pages'] as int? ?? 0,
        // zuban
        language: info['language'] as String? ?? 'ur',
        // tareekh (info ya file ki)
        createdAt: DateTime.tryParse(info['created_at'] as String? ?? '') ?? stat.modified,
        // size
        size: stat.size,
      ));
    }
    // nayi pehle
    books.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    // list wapas
    return books;
  }

  /// Saves [bytes] as `<name>.epub` ("name (2).epub" when taken).
  // EPUB bytes ko file mein save karna
  Future<SavedEbook> save(Uint8List bytes,
      {required String name, required String title, required int pages, required String language}) async {
    // folder banana
    await dir.create(recursive: true);
    // file ka raasta
    var file = File('${dir.path}/$name.epub');
    // naam pehle se ho to (2), (3) ...
    for (var i = 2; await file.exists(); i++) {
      // naya naam
      file = File('${dir.path}/$name ($i).epub');
    }
    // bytes likhna
    await file.writeAsBytes(bytes, flush: true);
    // abhi ka waqt
    final now = DateTime.now();
    // info JSON likhna
    await File('${file.path}.json').writeAsString(jsonEncode(
        {'title': title, 'pages': pages, 'language': language, 'created_at': now.toIso8601String()}));
    // e-book wapas
    return SavedEbook(
        file: file, title: title, pages: pages, language: language, createdAt: now, size: bytes.length);
  }

  // e-book delete karna
  Future<void> delete(SavedEbook book) async {
    // EPUB file mitana
    if (await book.file.exists()) await book.file.delete();
    // info file mitana
    if (await book._info.exists()) await book._info.delete();
  }

  /// Makes the e-book of [session] and saves it here.
  // book se EPUB bana kar save karna
  Future<SavedEbook> saveBook(BookSession session, {String? fileName}) async {
    // har page export ke liye
    final pages = session.pages.map(ExportPage.of).toList();
    // zuban pehchanna
    final language = epubLanguage(pages);
    // EPUB bytes banana
    final bytes = buildBookEpub(pages,
        // naam
        title: session.title,
        // zuban
        language: language,
        // Naskh regular font
        regularFont: await rootBundle.load('assets/fonts/NotoNaskhArabic-Regular.ttf'),
        // Naskh bold font
        boldFont: await rootBundle.load('assets/fonts/NotoNaskhArabic-Bold.ttf'));
    // file ka naam saaf
    final base = ExportService.safeFileName(fileName ?? '');
    // save
    return save(bytes,
        // naam (khaali ho to default)
        name: base.isEmpty ? ExportService.defaultFileName(session) : base,
        // title
        title: session.title,
        // pages
        pages: pages.length,
        // zuban
        language: language);
  }
}
