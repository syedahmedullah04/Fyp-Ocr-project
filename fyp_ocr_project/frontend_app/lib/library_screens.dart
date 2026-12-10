// library_screens.dart
//
// Two views of the user's library, opened from the navigation menu:
//   * ScanHistoryScreen - the pages added most recently, across all books,
//     grouped by day; tapping one opens it beside its photo.
//   * FavoritesScreen   - the scans (pages) and books marked with a star.
// Both show only what is saved on the phone; with nothing saved they show
// an empty state.

// File
import 'dart:io';

// Flutter widgets
import 'package:flutter/material.dart';

// settings
import 'app_settings.dart';
// books
import 'book_session.dart';
// book screen
import 'book_workspace_screen.dart';
// Markdown helpers
import 'page_markdown.dart';
// page review screen
import 'page_review_screen.dart';
// text select screen
import 'select_text_screen.dart';
// rang
import 'theme.dart';

/// "Today", "Yesterday" or the date.
// tareekh ko Today/Yesterday/date banana
String dayLabel(DateTime d, [DateTime? now]) {
  // aaj (sirf tareekh)
  final today = DateUtils.dateOnly(now ?? DateTime.now());
  // page ki tareekh
  final day = DateUtils.dateOnly(d);
  // kitne din ka farq
  final diff = today.difference(day).inDays;
  // aaj
  if (diff == 0) return 'Today';
  // kal
  if (diff == 1) return 'Yesterday';
  // mahinon ke naam
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  // jaise 5 Jan 2026
  return '${d.day} ${months[d.month - 1]} ${d.year}';
}

/// "today" / "yesterday" / the date, inside a sentence.
// jumle ke andar wali tareekh
String _day(DateTime d) {
  // label
  final s = dayLabel(d);
  // today/yesterday chhote huroof mein
  return s == 'Today' || s == 'Yesterday' ? s.toLowerCase() : s;
}

// waqt HH:MM
String timeLabel(DateTime d) =>
    // ghante aur minute do digit
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

/// Centred icon, title, text and an optional action - for empty lists.
// EmptyState: khaali list ka message
class EmptyState extends StatelessWidget {
  // constructor
  const EmptyState({super.key, required this.icon, required this.title, required this.text, this.action});

  // icon
  final IconData icon;
  // title
  final String title;
  // tafseel
  final String text;
  // button (agar ho)
  final Widget? action;

  // UI
  @override
  // build
  Widget build(BuildContext context) {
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
            // icon ka gol dabba
            Container(
              // faasla
              padding: const EdgeInsets.all(16),
              // shakal
              decoration: BoxDecoration(
                // rang
                color: HarfColors.surface,
                // gol
                shape: BoxShape.circle,
                // border
                border: Border.all(color: HarfColors.border),
              ),
              // icon
              child: Icon(icon, size: 30, color: HarfColors.greenDeep),
            ),
            // faasla
            const SizedBox(height: 16),
            // title
            Text(title,
                // beech mein
                textAlign: TextAlign.center,
                // style
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: HarfColors.text)),
            // faasla
            const SizedBox(height: 6),
            // tafseel
            Text(text, textAlign: TextAlign.center, style: const TextStyle(color: HarfColors.textMuted, height: 1.4)),
            // button ho to
            if (action != null) ...[const SizedBox(height: 18), action!],
          ],
        ),
      ),
    );
  }
}

/// Small photo of a page (or a placeholder when the photo is gone).
// PageThumb: page ki chhoti photo
class PageThumb extends StatelessWidget {
  // constructor
  const PageThumb({super.key, required this.page, this.size = 52});

  // page
  final BookPage page;
  // size
  final double size;

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // photo ki file
    final file = File(page.imagePath);
    // photo maujood hai?
    final has = page.imagePath.isNotEmpty && file.existsSync();
    // gol kone
    return ClipRRect(
      // kone
      borderRadius: BorderRadius.circular(8),
      // dabba
      child: Container(
        // chaudai
        width: size,
        // oonchai
        height: size * 1.3,
        // rang
        color: HarfColors.charcoal,
        // photo ho to
        child: has
            // chhoti photo
            ? Image.file(file, fit: BoxFit.cover, cacheWidth: 160)
            // warna icon
            : const Icon(Icons.description_outlined, color: HarfColors.disabled),
      ),
    );
  }
}

// ScanHistoryScreen: haal ke scans
class ScanHistoryScreen extends StatelessWidget {
  // constructor
  const ScanHistoryScreen({super.key, required this.library, required this.settings, this.onScan});

  // library
  final BookLibrary library;
  // settings
  final AppSettings settings;

  /// Starts a new scan (offered in the empty state).
  // naya scan (khaali list mein button)
  final VoidCallback? onScan;

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // library badle to dobara
    return ListenableBuilder(
      // library
      listenable: library,
      // build
      builder: (context, _) {
        // aakhri 100 pages
        final recent = library.recentPages(limit: 100);
        // list ke hisse
        final children = <Widget>[];
        // pichla din
        String? lastDay;
        // har page
        for (final (book, page) in recent) {
          // us ka din
          final day = dayLabel(page.createdAt);
          // naya din ho to
          if (day != lastDay) {
            // din ki heading
            children.add(Padding(
              // faasla
              padding: EdgeInsets.only(top: lastDay == null ? 4 : 18, bottom: 8),
              // heading
              child: SectionLabel(day),
            ));
            // din yaad
            lastDay = day;
          }
          // page ki row
          children.add(RecentPageTile(
            // book
            book: book,
            // page
            page: page,
            // tap = kholna
            onTap: () => _open(context, book, page),
            // menu
            trailing: _menu(context, book, page),
          ));
        }
        // screen
        return Scaffold(
          // upar ki patti
          appBar: AppBar(title: const Text('Scan History')),
          // khaali ho to message
          body: recent.isEmpty
              // khaali state
              ? EmptyState(
                  // icon
                  icon: Icons.history_rounded,
                  // title
                  title: 'No scans yet',
                  // tafseel
                  text: 'Pages you add to your books appear here, newest first.',
                  // scan button (agar ho)
                  action: onScan == null
                      ? null
                      : FilledButton.icon(
                          onPressed: onScan,
                          icon: const Icon(Icons.document_scanner_outlined),
                          label: const Text('Scan a Page'),
                        ),
                )
              // warna list
              : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: children),
        );
      },
    );
  }

  // page ko review screen mein kholna
  void _open(BuildContext context, BookSession book, BookPage page) {
    // nayi screen
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) =>
          PageReviewScreen(session: book, settings: settings, initialIndex: book.pages.indexOf(page)),
    ));
  }

  // page ka menu
  Widget _menu(BuildContext context, BookSession book, BookPage page) {
    // photo maujood hai?
    final hasPhoto = page.imagePath.isNotEmpty && File(page.imagePath).existsSync();
    // menu button
    return PopupMenuButton<String>(
      // tooltip
      tooltip: 'Scan options',
      // chunne par
      onSelected: (v) async {
        // kya chuna
        switch (v) {
          // Open
          case 'open':
            // kholna
            _open(context, book, page);
          // favourite
          case 'fav':
            // on/off
            book.toggleFavoritePage(page);
          // dobara parhna
          case 'again':
            // Reads the same photo again; the result is added as a new page.
            // text select screen
            await Navigator.of(context).push<Object>(MaterialPageRoute(
              builder: (_) => SelectTextScreen(image: File(page.imagePath), session: book, settings: settings),
            ));
          // delete
          case 'delete':
            // pehle poochna
            final ok = await showDialog<bool>(
              // context
              context: context,
              // dialog
              builder: (ctx) => AlertDialog(
                // title
                title: const Text('Delete this scan?'),
                // tafseel
                content: Text('Page ${page.number} will be removed from "${book.title}". '
                    'The pages after it move up by one.'),
                // buttons
                actions: [
                  // Cancel
                  TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                  // Delete
                  FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
                ],
              ),
            );
            // haan = page hatana
            if (ok == true) book.removePage(page);
        }
      },
      // menu ke options
      itemBuilder: (_) => [
        // Open
        const PopupMenuItem(value: 'open', child: Text('Open')),
        // favourite
        PopupMenuItem(
            value: 'fav', child: Text(page.favorite ? 'Remove from favourites' : 'Add to favourites')),
        // photo ho to dobara parhna
        if (hasPhoto) const PopupMenuItem(value: 'again', child: Text('Read this photo again')),
        // Delete
        const PopupMenuItem(value: 'delete', child: Text('Delete')),
      ],
    );
  }
}

/// A page in the scan history: photo, page and book, first line, time.
// RecentPageTile: history ki ek row
class RecentPageTile extends StatelessWidget {
  // constructor
  const RecentPageTile(
      {super.key, required this.book, required this.page, required this.onTap, this.trailing});

  // book
  final BookSession book;
  // page
  final BookPage page;
  // tap
  final VoidCallback onTap;

  /// Shown instead of the chevron (e.g. a menu or a star).
  // daayein taraf (menu ya star)
  final Widget? trailing;

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // page ki lines
    final lines = printedLines(page.markdown);
    // pehli line
    final first = lines.isEmpty ? '' : lines.first;
    // padding
    return Padding(
      // neeche faasla
      padding: const EdgeInsets.only(bottom: 8),
      // card
      child: Card(
        // tap
        child: InkWell(
          // tap
          onTap: onTap,
          // gol kone
          borderRadius: BorderRadius.circular(14),
          // padding
          child: Padding(
            // faasla
            padding: const EdgeInsets.all(10),
            // row
            child: Row(
              // hisse
              children: [
                // chhoti photo
                PageThumb(page: page),
                // faasla
                const SizedBox(width: 14),
                // baaki jagah
                Expanded(
                  // column
                  child: Column(
                    // bayein se
                    crossAxisAlignment: CrossAxisAlignment.start,
                    // hisse
                    children: [
                      // Page N · book
                      Text('Page ${page.number}  ·  ${book.title}',
                          // ek line
                          maxLines: 1,
                          // lamba ho to ...
                          overflow: TextOverflow.ellipsis,
                          // style
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      // pehli line ho to
                      if (first.isNotEmpty)
                        // pehli line
                        Text(first,
                            // ek line
                            maxLines: 1,
                            // lamba ho to ...
                            overflow: TextOverflow.ellipsis,
                            // right to left
                            textDirection: TextDirection.rtl,
                            // Arabic ya Urdu font
                            style: scriptStyle(looksArabic(first) ? 'arabic' : 'urdu',
                                size: 15, color: HarfColors.textMuted)),
                      // neeche ki row
                      Row(children: [
                        // favourite ho to
                        if (page.favorite) ...[
                          // star
                          const Icon(Icons.star_rounded, size: 14, color: HarfColors.green),
                          // faasla
                          const SizedBox(width: 4),
                        ],
                        // waqt
                        Text(timeLabel(page.createdAt),
                            style: const TextStyle(color: HarfColors.disabled, fontSize: 12)),
                      ]),
                    ],
                  ),
                ),
                // daayein: menu ya teer
                trailing ?? const Icon(Icons.chevron_right, color: HarfColors.disabled),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// FavoritesScreen: favourite scans aur books
class FavoritesScreen extends StatelessWidget {
  // constructor
  const FavoritesScreen({super.key, required this.library, required this.settings});

  // library
  final BookLibrary library;
  // settings
  final AppSettings settings;

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // library badle to dobara
    return ListenableBuilder(
      // library
      listenable: library,
      // build
      builder: (context, _) {
        // favourite books
        final books = library.favorites;
        // favourite pages
        final pages = library.favoritePages;
        // screen
        return Scaffold(
          // upar ki patti
          appBar: AppBar(title: const Text('Favorites')),
          // kuch nahi to khaali message
          body: books.isEmpty && pages.isEmpty
              // khaali state
              ? const EmptyState(
                  // icon
                  icon: Icons.star_outline_rounded,
                  // title
                  title: 'No favourites yet',
                  // tafseel
                  text: 'Tap the star on a scan, or next to a book in My Library, to keep it here.',
                )
              // warna list
              : ListView(
                  // faasla
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  // hisse
                  children: [
                    // scans hain to
                    if (pages.isNotEmpty) ...[
                      // Scans heading
                      const Padding(padding: EdgeInsets.only(top: 4, bottom: 8), child: SectionLabel('Scans')),
                      // har scan
                      for (final (book, page) in pages)
                        // row
                        RecentPageTile(
                          // book
                          book: book,
                          // page
                          page: page,
                          // tap = review screen
                          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                            builder: (_) => PageReviewScreen(
                                session: book, settings: settings, initialIndex: book.pages.indexOf(page)),
                          )),
                          // star button
                          trailing: IconButton(
                            // tooltip
                            tooltip: 'Remove from favourites',
                            // icon
                            icon: const Icon(Icons.star_rounded, color: HarfColors.green),
                            // favourite hatana
                            onPressed: () => book.toggleFavoritePage(page),
                          ),
                        ),
                    ],
                    // books hain to
                    if (books.isNotEmpty)
                      // Books heading
                      Padding(
                          // faasla
                          padding: EdgeInsets.only(top: pages.isEmpty ? 4 : 18, bottom: 8),
                          // heading
                          child: const SectionLabel('Books')),
                    // har book
                    for (final book in books)
                      // padding
                      Padding(
                        // neeche faasla
                        padding: const EdgeInsets.only(bottom: 8),
                        // card
                        child: Card(
                          // row
                          child: ListTile(
                            // faasla
                            contentPadding: const EdgeInsets.fromLTRB(16, 4, 6, 4),
                            // icon
                            leading: const Icon(Icons.menu_book_outlined, color: HarfColors.greenDeep),
                            // naam
                            title: Text(book.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                            // pages aur tareekh
                            subtitle: Text(
                                '${book.pageCount} ${book.pageCount == 1 ? 'page' : 'pages'}  ·  '
                                'edited ${_day(book.updatedAt)}'),
                            // star button
                            trailing: IconButton(
                              // tooltip
                              tooltip: 'Remove from favourites',
                              // icon
                              icon: const Icon(Icons.star_rounded, color: HarfColors.green),
                              // favourite hatana
                              onPressed: book.toggleFavorite,
                            ),
                            // tap par
                            onTap: () async {
                              // active book banana
                              await library.setActive(book);
                              // screen band
                              if (!context.mounted) return;
                              // book kholna
                              Navigator.of(context).push(MaterialPageRoute<void>(
                                builder: (_) => BookWorkspaceScreen(session: book, settings: settings),
                              ));
                            },
                          ),
                        ),
                      ),
                  ],
                ),
        );
      },
    );
  }
}
