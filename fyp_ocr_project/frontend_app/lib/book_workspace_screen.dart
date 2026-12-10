// book_workspace_screen.dart
//
// Book Workspace & Exporter for one book of the library.
// Every extracted page is appended to the book:
//
//     Page 1
//     [text]
//     Page 2
//     [text] ...
//
// Words read with low confidence (threshold in Settings) are highlighted in
// gold for review. Tapping a page opens it side by side with its photo
// (PageReviewScreen) to check and correct it.
// "Scan Next Page" adds the next page; the toolbar exports the whole book
// as PDF (searchable), Word (.docx) or e-book (EPUB) and writes its Khulasa
// (AI Summary).

// Flutter widgets
import 'package:flutter/material.dart';
// Clipboard
import 'package:flutter/services.dart';
// camera/gallery se photo
import 'package:image_picker/image_picker.dart';

// settings
import 'app_settings.dart';
// file name dialog
import 'book_actions.dart';
// e-book parhne wali screen
import 'ebook_reader_screen.dart';
// e-books ki shelf
import 'ebook_shelf.dart';
// books aur pages
import 'book_session.dart';
// text select karne wali screen
import 'select_text_screen.dart';
// PDF/Word export
import 'export_service.dart';
// Markdown dikhana
import 'page_markdown.dart';
// page photo ke saath review
import 'page_review_screen.dart';
// PDF dikhane wali screen
import 'pdf_viewer_screen.dart';
// rang aur style
import 'theme.dart';

// BookWorkspaceScreen: ek book ki screen
class BookWorkspaceScreen extends StatefulWidget {
  // constructor
  const BookWorkspaceScreen({super.key, required this.session, required this.settings});

  // kaunsi book
  final BookSession session;
  // settings
  final AppSettings settings;

  @override
  // state banana
  State<BookWorkspaceScreen> createState() => _BookWorkspaceScreenState();
}

// screen ki state
class _BookWorkspaceScreenState extends State<BookWorkspaceScreen> {
  // export chal raha hai?
  bool _exporting = false;

  // chhota naam book ke liye
  BookSession get _session => widget.session;

  // book ka naam badalna
  Future<void> _rename() async {
    // text box mein purana naam
    final controller = TextEditingController(text: _session.title);
    // dialog dikha kar naya naam lena
    final title = await showDialog<String>(
      // context
      context: context,
      // dialog
      builder: (ctx) => AlertDialog(
        // background
        backgroundColor: HarfColors.slate,
        // title
        title: const Text('Rename book'),
        // naam ka box
        content: TextField(
          // controller
          controller: controller,
          // keyboard foran
          autofocus: true,
          // Enter par naam wapas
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
    // naam mila to badal do
    if (title != null) _session.rename(title);
  }

  // agla page scan karna
  Future<void> _scanNextPage() async {
    // neeche se sheet: camera ya gallery
    final source = await showModalBottomSheet<ImageSource>(
      // context
      context: context,
      // background
      backgroundColor: HarfColors.slate,
      // sheet ka andar
      builder: (ctx) => SafeArea(
        // column
        child: Column(
          // jitni zaroorat utni oonchai
          mainAxisSize: MainAxisSize.min,
          // hisse
          children: [
            // title ke gird faasla
            Padding(
              // padding
              padding: const EdgeInsets.all(16),
              // Add page N
              child: Text('Add page ${_session.pageCount + 1}',
                  style: Theme.of(ctx).textTheme.titleMedium?.copyWith(color: HarfColors.gold)),
            ),
            // Camera option
            ListTile(
              // icon
              leading: const Icon(Icons.photo_camera, color: HarfColors.gold),
              // label
              title: const Text('Camera Scan'),
              // camera chuna
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
            // Gallery option
            ListTile(
              // icon
              leading: const Icon(Icons.photo_library, color: HarfColors.gold),
              // label
              title: const Text('Gallery Upload'),
              // gallery chuna
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
            // neeche faasla
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    // kuch na chuna ya screen band
    if (source == null || !mounted) return;
    // photo le kar text select screen kholna
    await SelectTextScreen.pickAndSelect(context,
        source: source, session: _session, settings: widget.settings);
  }

  // book export karna (PDF, Word ya EPUB)
  Future<void> _export(ExportFormat format) async {
    // khaali book export nahi
    if (_session.isEmpty) return;
    // file ka naam poochna
    final fileName = await askFileName(context, _session,
        // format ke hisaab se title
        title: switch (format) {
          // PDF
          ExportFormat.pdf => 'Save PDF',
          // Word
          ExportFormat.docx => 'Save Word file',
          // EPUB
          ExportFormat.epub => 'Save e-book (EPUB)',
        },
        // extension
        extension: '.${format.extension}');
    // cancel ya screen band
    if (fileName == null || !mounted) return;
    // progress bar dikhana
    setState(() => _exporting = true);
    final api = widget.settings.api;
    // koshish
    try {
      // EPUB ho to
      if (format == ExportFormat.epub) {
        // Kept in the app (E-books); shared from there, not now.
        // user ki e-book shelf kholna
        final shelf = await EbookShelf.open(_session.ownerId ?? 'local');
        // book EPUB bana kar shelf mein save
        final book = await shelf.saveBook(_session, fileName: fileName);
        // screen band ho chuki
        if (!mounted) return;
        // message dikhana
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          // 6 second
          duration: const Duration(seconds: 6),
          // text
          content: const Text('E-book saved'),
          // OPEN button
          action: SnackBarAction(
            // label
            label: 'OPEN',
            // dabane par e-book reader kholna
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => EbookReaderScreen(ebook: book),
            )),
          ),
        ));
        // yahin khatam
        return;
      }
      // PDF ya Word file banana
      final (saved, file) = await ExportService.exportBook(context, _session, format,
          fileName: fileName, report: (where, error) => api.reportError(where, error));
      // screen band ho chuki
      if (!mounted) return;
      // PDF ho to
      if (format == ExportFormat.pdf) {
        // Open the PDF in the app; it is shared (and the book summarised) from there.
        // PDF app ke andar kholna
        Navigator.of(context).push(MaterialPageRoute<void>(
            // PDF screen
            builder: (_) => PdfViewerScreen(
                // file
                file: file,
                // kahan save hui
                savedTo: saved,
                onKhulasa: (ctx) => showBookKhulasa(ctx, widget.settings.api, _session))));
        // khatam
        return;
      }
      // Word: message dikhana
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        // 8 second
        duration: const Duration(seconds: 8),
        // kahan save hui
        content: Text('Saved to $saved'),
        // SHARE button
        action: SnackBarAction(
          // label
          label: 'SHARE',
          // file share karna
          onPressed: () => ExportService.share(file, _session.title),
        ),
      ));
    // ghalti aayi
    } catch (e, st) {
      api.reportError('export-${format.name}', '$e\n${st.toString().split('\n').take(10).join('\n')}');
      // screen band ho chuki
      if (!mounted) return;
      // error dialog
      showDialog<void>(
        // context
        context: context,
        // dialog
        builder: (ctx) => AlertDialog(
          // background
          backgroundColor: HarfColors.slate,
          // title
          title: const Text('Export failed'),
          // error ka text (copy ho sake)
          content: SelectableText('$e'),
          // OK button
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
        ),
      );
    // aakhir mein hamesha
    } finally {
      // progress bar band
      if (mounted) setState(() => _exporting = false);
    }
  }

  // page hatane se pehle poochna
  Future<void> _confirmRemove(BookPage page) async {
    // dialog ka jawab
    final ok = await showDialog<bool>(
      // context
      context: context,
      // dialog
      builder: (ctx) => AlertDialog(
        // background
        backgroundColor: HarfColors.slate,
        // Remove Page N?
        title: Text('Remove ${page.header}?'),
        // baad ke pages ke number badlenge
        content: const Text('The following pages are renumbered.'),
        // buttons
        actions: [
          // Cancel = false
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          // Remove = true
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
        ],
      ),
    );
    // haan kaha to page hatana
    if (ok == true) _session.removePage(page);
  }

  // page ko photo ke saath review screen mein kholna
  void _review(BookPage page) => Navigator.of(context).push(MaterialPageRoute<void>(
      // review screen
      builder: (_) => PageReviewScreen(
          session: _session, settings: widget.settings, initialIndex: _session.pages.indexOf(page))));

  // UI banana
  @override
  // build
  Widget build(BuildContext context) {
    // book ya settings badle to dobara banao
    return ListenableBuilder(
      // dono ko sunna
      listenable: Listenable.merge([_session, widget.settings]),
      // screen
      builder: (context, _) => Scaffold(
        // body upar ki patti ke peeche bhi
        extendBodyBehindAppBar: true,
        // upar ki patti
        appBar: AppBar(
          // title par tap = naam badalna
          title: GestureDetector(
            // tap
            onTap: _rename,
            // do lines
            child: Column(
              // bayein se
              crossAxisAlignment: CrossAxisAlignment.start,
              // hisse
              children: [
                // book ka naam
                Text(_session.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                // kitne pages + tap to rename
                Text('${_session.pageCount} ${_session.pageCount == 1 ? 'page' : 'pages'}  ·  tap to rename',
                    style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
          // upar ke buttons
          actions: [
            // export menu
            PopupMenuButton<ExportFormat>(
              // tooltip
              tooltip: 'Export the book',
              // download icon
              icon: const Icon(Icons.file_download),
              // khaali ya export chal raha ho to band
              enabled: !_session.isEmpty && !_exporting,
              // menu ka rang
              color: HarfColors.slate,
              // chunne par export
              onSelected: _export,
              // menu ke options
              itemBuilder: (_) => const [
                // PDF
                PopupMenuItem(
                  // value
                  value: ExportFormat.pdf,
                  // row
                  child: ListTile(leading: Icon(Icons.picture_as_pdf), title: Text('PDF')),
                ),
                // Word
                PopupMenuItem(
                  // value
                  value: ExportFormat.docx,
                  // row
                  child: ListTile(leading: Icon(Icons.description), title: Text('Word (.docx)')),
                ),
                // EPUB
                PopupMenuItem(
                  // value
                  value: ExportFormat.epub,
                  // row
                  child: ListTile(leading: Icon(Icons.auto_stories), title: Text('E-book (EPUB)')),
                ),
              ],
            ),
            // poori book copy button
            IconButton(
              // tooltip
              tooltip: 'Copy whole book',
              // icon
              icon: const Icon(Icons.copy_all),
              // khaali ho to band
              onPressed: _session.isEmpty
                  ? null
                  // warna
                  : () {
                      // poora text clipboard mein
                      Clipboard.setData(ClipboardData(text: _session.masterText));
                      // message
                      ScaffoldMessenger.of(context)
                          .showSnackBar(const SnackBar(content: Text('Book copied to clipboard')));
                    },
            ),
            IconButton(
              tooltip: 'خلاصہ',
              icon: const Icon(Icons.summarize),
              onPressed: _session.isEmpty || _exporting
                  ? null
                  : () => showBookKhulasa(context, widget.settings.api, _session),
            ),
          ],
        ),
        // neeche wala Scan Next Page button
        floatingActionButton: FloatingActionButton.extended(
          // export ke waqt band
          onPressed: _exporting ? null : _scanNextPage,
          // icon
          icon: const Icon(Icons.add),
          // label
          label: const Text('Scan Next Page'),
        ),
        // background
        body: HarfBackground(
          // safe area
          child: SafeArea(
            // upar se neeche
            child: Column(
              // hisse
              children: [
                // export ke waqt progress bar
                if (_exporting) const LinearProgressIndicator(color: HarfColors.brightGold),
                // baaki jagah: khaali message ya pages
                Expanded(child: _session.isEmpty ? _buildEmpty() : _buildPages()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // khaali book ka message
  Widget _buildEmpty() => Center(
        // padding
        child: Padding(
          // faasla
          padding: const EdgeInsets.all(32),
          // text
          child: Text('No pages yet.\nTap "Scan Next Page" to add page 1.',
              textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
        ),
      );

  // pages ki list
  Widget _buildPages() {
    // settings
    final s = widget.settings;
    // kam confidence wale lafz kitne (highlight on ho to)
    final low = s.highlightLowConfidence ? _session.lowConfidenceCount(s.lowConfidenceThreshold) : 0;
    // scroll hone wali list
    return ListView(
      // neeche button ke liye jagah
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 96),
      // hisse
      children: [
        // kam confidence ho to upar legend
        if (low > 0) _ReviewLegend(count: low, threshold: s.lowConfidenceThreshold),
        // har page ka card
        for (final page in _session.pages)
          // card
          _PageCard(
              // page
              page: page,
              // kam confidence check
              isLow: s.isLowConfidence,
              // tap = review
              onReview: () => _review(page),
              // remove
              onRemove: () => _confirmRemove(page)),
      ],
    );
  }
}

// _ReviewLegend: kam confidence lafzon ki line
class _ReviewLegend extends StatelessWidget {
  // constructor
  const _ReviewLegend({required this.count, required this.threshold});

  // kitne lafz
  final int count;
  // hadd
  final double threshold;

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // padding
    return Padding(
      // faasla
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
      // row
      child: Row(
        // hisse
        children: [
          // chhota rangeen dabba
          Container(
            // chaudai
            width: 18,
            // oonchai
            height: 18,
            // rang aur kone
            decoration: BoxDecoration(
                color: HarfColors.lowConfidence, borderRadius: BorderRadius.circular(4)),
          ),
          // faasla
          const SizedBox(width: 8),
          // baaki jagah
          Expanded(
            // text
            child: Text(
                // kitne lafz kam confidence ke
                '$count word(s) read with < ${threshold.round()}% confidence - please review',
                style: Theme.of(context).textTheme.bodySmall),
          ),
        ],
      ),
    );
  }
}

/// One page of the master document: "Page N" + the page rendered
/// as Markdown, like the printed page (headings, line breaks, bullets, tables).
/// Tapping it opens the page side by side with its photo.
// _PageCard: ek page ka card
class _PageCard extends StatelessWidget {
  // constructor
  const _PageCard(
      {required this.page, required this.isLow, required this.onReview, required this.onRemove});

  // page
  final BookPage page;
  // confidence check function
  final bool Function(double confidence) isLow;
  // tap par review
  final VoidCallback onReview;
  // remove
  final VoidCallback onRemove;

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // page ke text blocks
    final blocks = page.result.blocks;
    // card
    return Card(
      // upar neeche faasla
      margin: const EdgeInsets.symmetric(vertical: 8),
      // kone kaatna
      clipBehavior: Clip.antiAlias,
      // tap
      child: InkWell(
        // tap = review
        onTap: onReview,
        // padding
        child: Padding(
            // faasla
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 16),
            // upar se neeche
            child: Column(
              // poori chaudai
              crossAxisAlignment: CrossAxisAlignment.stretch,
              // hisse
              children: [
                // upar ki row
                Row(
                  // hisse
                  children: [
                    // Page N
                    Text(page.header,
                        // style
                        style: const TextStyle(
                            color: HarfColors.brightGold, fontWeight: FontWeight.w700, letterSpacing: 1)),
                    // edit hua ho to
                    if (page.isEdited)
                      // edited label
                      const Padding(
                        // faasla
                        padding: EdgeInsets.only(left: 8),
                        // text
                        child: Text('edited', style: TextStyle(color: HarfColors.gold, fontSize: 12)),
                      ),
                    // beech mein khaali jagah
                    const Spacer(),
                    // review button
                    IconButton(
                      // tooltip
                      tooltip: 'Review with the photo',
                      // icon
                      icon: const Icon(Icons.compare, size: 20),
                      // tap = review
                      onPressed: onReview,
                    ),
                    // copy button
                    IconButton(
                      // tooltip
                      tooltip: 'Copy page',
                      // icon
                      icon: const Icon(Icons.copy, size: 20),
                      // dabane par
                      onPressed: () {
                        // page clipboard mein
                        Clipboard.setData(ClipboardData(text: '${page.header}\n${page.text}'));
                        // message
                        ScaffoldMessenger.of(context)
                            .showSnackBar(SnackBar(content: Text('${page.header} copied')));
                      },
                    ),
                    // remove button
                    IconButton(
                      // tooltip
                      tooltip: 'Remove page',
                      // icon
                      icon: const Icon(Icons.delete_outline, size: 20),
                      // dabane par
                      onPressed: onRemove,
                    ),
                  ],
                ),
                // lakeer
                const Divider(color: HarfColors.gold, height: 8),
                // text na mila ho
                if (blocks.isEmpty)
                  // message
                  const Padding(
                    // padding
                    padding: EdgeInsets.all(12),
                    // text
                    child: Text('- no text found on this page -'),
                  )
                // warna
                else
                  // padding
                  Padding(
                    // upar faasla
                    padding: const EdgeInsets.only(top: 6),
                    // page Markdown mein
                    child: MarkdownPage(
                      // Markdown
                      markdown:
                          // edit ho to woh, warna OCR (kam confidence highlight)
                          page.isEdited ? page.editedMarkdown! : displayMarkdown(page.result, isLow: isLow),
                      // page ki zuban (font ke liye)
                      language: pageLanguage(page.result),
                    ),
                  ),
              ],
            ),
          ),
      ),
    );
  }
}
