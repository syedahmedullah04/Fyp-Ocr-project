// my_books_screen.dart
//
// "My Books" (opened from the home page): every book of the user, most
// recently changed first. Tapping a book makes it the current book (new
// scans go into it) and opens it; a new book can be created here, and each
// book can be renamed or deleted. The search icon searches all books
// (search_screen.dart).

// Flutter widgets
import 'package:flutter/material.dart';

// settings
import 'app_settings.dart';
// books
import 'book_session.dart';
// book screen
import 'book_workspace_screen.dart';
// search screen
import 'search_screen.dart';
// rang
import 'theme.dart';

// MyBooksScreen: saari books
class MyBooksScreen extends StatefulWidget {
  // constructor
  const MyBooksScreen({super.key, required this.library, required this.settings});

  // library
  final BookLibrary library;
  // settings
  final AppSettings settings;

  @override
  // state
  State<MyBooksScreen> createState() => _MyBooksScreenState();
}

// screen ki state
class _MyBooksScreenState extends State<MyBooksScreen> {
  // chhota naam
  BookLibrary get _library => widget.library;

  // book kholna
  Future<void> _open(BookSession book) async {
    // active banana (naye scans is mein)
    await _library.setActive(book);
    // screen band
    if (!mounted) return;
    // book screen kholna
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => BookWorkspaceScreen(session: book, settings: widget.settings),
    ));
  }

  // book ka naam poochna
  Future<String?> _askTitle({required String title, String initial = ''}) async {
    // text box
    final controller = TextEditingController(text: initial);
    // dialog
    final result = await showDialog<String>(
      // context
      context: context,
      // dialog
      builder: (ctx) => AlertDialog(
        // background
        backgroundColor: HarfColors.slate,
        // title
        title: Text(title),
        // naam ka box
        content: TextField(
          // controller
          controller: controller,
          // keyboard foran
          autofocus: true,
          // pehla harf bara
          textCapitalization: TextCapitalization.sentences,
          // hint
          decoration: const InputDecoration(hintText: 'Book name'),
          // Enter par wapas
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        // buttons
        actions: [
          // Cancel
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          // Save
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: const Text('Save')),
        ],
      ),
    );
    // controller khatam
    controller.dispose();
    // khaali ho to null, warna saaf naam
    return result == null || result.trim().isEmpty ? null : result.trim();
  }

  // nayi book banana
  Future<void> _newBook() async {
    // naam poochna
    final title = await _askTitle(title: 'New book');
    // cancel
    if (title == null) return;
    // book banana
    await _library.create(title);
    // screen ho to
    if (mounted) {
      // message
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('"$title" created - new scans go into it')));
    }
  }

  // book ka menu (rename/delete)
  Future<void> _bookMenu(BookSession book, String action) async {
    // rename
    if (action == 'rename') {
      // naya naam
      final title = await _askTitle(title: 'Rename book', initial: book.title);
      // badalna
      if (title != null) book.rename(title);
    // delete
    } else if (action == 'delete') {
      // pehle poochna
      final ok = await showDialog<bool>(
        // context
        context: context,
        // dialog
        builder: (ctx) => AlertDialog(
          // background
          backgroundColor: HarfColors.slate,
          // title
          title: Text('Delete "${book.title}"?'),
          // tafseel
          content: Text('Its ${book.pageCount} page(s) will be deleted from this phone. '
              'Export it first if you need it.'),
          // buttons
          actions: [
            // Cancel
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            // Delete
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
          ],
        ),
      );
      // haan = delete
      if (ok == true) await _library.delete(book);
    }
  }

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // library badle to dobara
    return ListenableBuilder(
      // library
      listenable: _library,
      // build
      builder: (context, _) {
        // books
        final books = _library.books;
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
                // My Books
                const Text('My Books'),
                // kitni books
                Text('${books.length} ${books.length == 1 ? 'book' : 'books'}',
                    style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
            // buttons
            actions: [
              // search button
              IconButton(
                // tooltip
                tooltip: 'Search in all books',
                // icon
                icon: const Icon(Icons.search),
                // search screen kholna
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => SearchScreen(library: _library, settings: widget.settings),
                )),
              ),
            ],
          ),
          // New book button
          floatingActionButton: FloatingActionButton.extended(
            // dabane par
            onPressed: _newBook,
            // icon
            icon: const Icon(Icons.add),
            // label
            label: const Text('New book'),
          ),
          // background
          body: HarfBackground(
            // safe area
            child: SafeArea(
              // list
              child: ListView(
                // faasla
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                // hisse
                children: [
                  // har book
                  for (final book in books)
                    // row
                    _BookTile(
                      // book
                      book: book,
                      // active hai?
                      active: identical(book, _library.active),
                      // tap = kholna
                      onOpen: () => _open(book),
                      // menu
                      onMenu: (action) => _bookMenu(book, action),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

// _BookTile: ek book ki row
class _BookTile extends StatelessWidget {
  // constructor
  const _BookTile(
      {required this.book, required this.active, required this.onOpen, required this.onMenu});

  // book
  final BookSession book;
  // active?
  final bool active;
  // kholna
  final VoidCallback onOpen;
  // menu
  final ValueChanged<String> onMenu;

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // aakhri tabdeeli
    final d = book.updatedAt;
    // tareekh d/m/y
    final date = '${d.day}/${d.month}/${d.year}';
    // card
    return Card(
      // neeche faasla
      margin: const EdgeInsets.only(bottom: 10),
      // row
      child: ListTile(
        // tap = kholna
        onTap: onOpen,
        // active ho to khuli book ka icon
        leading: Icon(active ? Icons.auto_stories : Icons.book_outlined,
            color: active ? HarfColors.brightGold : HarfColors.gold),
        // naam
        title: Text(book.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        // pages, tareekh, current
        subtitle: Text('${book.pageCount} ${book.pageCount == 1 ? 'page' : 'pages'}  ·  $date'
            '${active ? '  ·  current' : ''}'),
        // daayein buttons
        trailing: Row(
          // jitni zaroorat
          mainAxisSize: MainAxisSize.min,
          // hisse
          children: [
            // star button
            IconButton(
              // tooltip
              tooltip: book.favorite ? 'Remove from favourites' : 'Add to favourites',
              // star icon
              icon: Icon(book.favorite ? Icons.star_rounded : Icons.star_outline_rounded,
                  color: book.favorite ? HarfColors.green : HarfColors.disabled),
              // favourite on/off
              onPressed: book.toggleFavorite,
            ),
            // menu
            PopupMenuButton<String>(
              // chunne par
              onSelected: onMenu,
              // options
              itemBuilder: (_) => const [
                // Rename
                PopupMenuItem(value: 'rename', child: Text('Rename')),
                // Delete
                PopupMenuItem(value: 'delete', child: Text('Delete')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
