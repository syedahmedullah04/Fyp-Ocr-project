// ebooks_screen.dart
//
// The e-books the user made (Export > E-book in a book): read them in the
// app, share them (WhatsApp, Drive, an e-book app ...) or delete them.

// Flutter widgets
import 'package:flutter/material.dart';
// share karna
import 'package:share_plus/share_plus.dart';

// e-book reader
import 'ebook_reader_screen.dart';
// shelf
import 'ebook_shelf.dart';
// EmptyState aur dayLabel
import 'library_screens.dart';
// rang
import 'theme.dart';

// EbooksScreen: e-books ki list
class EbooksScreen extends StatefulWidget {
  // constructor
  const EbooksScreen({super.key, required this.shelf});

  // shelf
  final EbookShelf shelf;

  @override
  // state banana
  State<EbooksScreen> createState() => _EbooksScreenState();
}

// screen ki state
class _EbooksScreenState extends State<EbooksScreen> {
  // e-books load karna
  late Future<List<SavedEbook>> _books = widget.shelf.list();

  // list dobara load
  void _reload() => setState(() => _books = widget.shelf.list());

  // size KB ya MB mein
  static String _size(int b) => b < 1024 * 1024
      // 1 MB se kam = KB
      ? '${(b / 1024).toStringAsFixed(0)} KB'
      // warna MB
      : '${(b / (1024 * 1024)).toStringAsFixed(1)} MB';

  // e-book delete karna
  Future<void> _delete(SavedEbook book) async {
    // pehle poochna
    final ok = await showDialog<bool>(
      // context
      context: context,
      // dialog
      builder: (ctx) => AlertDialog(
        // title
        title: const Text('Delete this e-book?'),
        // book aur pages bache rahenge
        content: Text('"${book.title}" is removed from this phone. The book itself and its pages stay.'),
        // buttons
        actions: [
          // Cancel
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          // Delete
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    // na kaha
    if (ok != true) return;
    // delete
    await widget.shelf.delete(book);
    // list update
    if (mounted) _reload();
  }

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // screen
    return Scaffold(
      // upar ki patti
      appBar: AppBar(title: const Text('E-books')),
      // load hone ka intezar
      body: FutureBuilder<List<SavedEbook>>(
        // e-books
        future: _books,
        // jab mile
        builder: (context, snap) {
          // list
          final books = snap.data;
          // abhi load ho rahi
          if (books == null) return const Center(child: CircularProgressIndicator());
          // koi e-book nahi
          if (books.isEmpty) {
            // khaali message
            return const EmptyState(
              // icon
              icon: Icons.auto_stories_outlined,
              // title
              title: 'No e-books yet',
              // kaise banayein
              text: 'Open a book, tap Export and choose E-book (EPUB). It is kept here to read and share.',
            );
          }
          // e-books ki list
          return ListView(
            // faasla
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            // hisse
            children: [
              // har e-book
              for (final book in books)
                // neeche faasla
                Padding(
                  // faasla
                  padding: const EdgeInsets.only(bottom: 10),
                  // card
                  child: Card(
                    // margin nahi
                    margin: EdgeInsets.zero,
                    // padding
                    child: Padding(
                      // faasla
                      padding: const EdgeInsets.fromLTRB(14, 12, 6, 8),
                      // upar se neeche
                      child: Column(
                        // bayein se
                        crossAxisAlignment: CrossAxisAlignment.start,
                        // hisse
                        children: [
                          // icon + naam
                          Row(children: [
                            // icon
                            const Icon(Icons.auto_stories_rounded, color: HarfColors.greenDeep),
                            // faasla
                            const SizedBox(width: 12),
                            // baaki jagah
                            Expanded(
                              // naam
                              child: Text(book.title,
                                  // 2 lines tak
                                  maxLines: 2,
                                  // lamba ho to ...
                                  overflow: TextOverflow.ellipsis,
                                  // style
                                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15.5)),
                            ),
                          ]),
                          // pages, tareekh, size
                          Padding(
                            // faasla
                            padding: const EdgeInsets.only(left: 36, top: 2),
                            // text
                            child: Text(
                                '${book.pages} ${book.pages == 1 ? 'page' : 'pages'}  ·  '
                                '${dayLabel(book.createdAt)}  ·  ${_size(book.size)}',
                                // style
                                style: const TextStyle(color: HarfColors.textMuted, fontSize: 13)),
                          ),
                          // faasla
                          const SizedBox(height: 6),
                          // buttons ki row
                          Row(
                            // hisse
                            children: [
                              // faasla
                              const SizedBox(width: 28),
                              // Read button
                              FilledButton.icon(
                                // reader kholna
                                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                                  builder: (_) => EbookReaderScreen(ebook: book),
                                )),
                                // icon
                                icon: const Icon(Icons.menu_book_rounded, size: 18),
                                // label
                                label: const Text('Read'),
                              ),
                              // beech mein jagah
                              const Spacer(),
                              // Share button
                              IconButton(
                                // tooltip
                                tooltip: 'Share',
                                // icon
                                icon: const Icon(Icons.share_outlined),
                                // EPUB file share karna
                                onPressed: () => SharePlus.instance.share(ShareParams(
                                    // file aur type
                                    files: [XFile(book.file.path, mimeType: 'application/epub+zip')],
                                    // subject
                                    subject: book.title)),
                              ),
                              // Delete button
                              IconButton(
                                // tooltip
                                tooltip: 'Delete',
                                // icon
                                icon: const Icon(Icons.delete_outline_rounded),
                                // delete
                                onPressed: () => _delete(book),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
