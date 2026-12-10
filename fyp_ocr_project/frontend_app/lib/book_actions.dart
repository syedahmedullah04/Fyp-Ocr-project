// book_actions.dart
//
// Actions shared by the book workspace, the page review screen and the PDF
// screen:
//
//   * Khulasa (AI Summary) - a 3-4 point Urdu summary of a page or the whole
//     book, shown in a bottom sheet with "Copy Summary";
//   * the file-name dialog used by every export.

// Flutter widgets
import 'package:flutter/material.dart';
// Clipboard
import 'package:flutter/services.dart';

// ApiService
import 'api_service.dart';
// books
import 'book_session.dart';
// file ke naam ke helpers
import 'export_service.dart';
// Markdown
import 'page_markdown.dart';
// rang
import 'theme.dart';

/// Asks for the file name of an export (the book title and date are
/// suggested). Returns null if cancelled.
// export se pehle file ka naam poochna (book ka naam + tareekh pehle se likha)
Future<String?> askFileName(
  BuildContext context,
  BookSession session, {
  required String title,
  required String extension,
}) async {
  // text box mein default naam
  final controller = TextEditingController(
    text: ExportService.defaultFileName(session),
  );
  // poora naam select (foran naya likh sakein)
  controller.selection = TextSelection(
    baseOffset: 0,
    extentOffset: controller.text.length,
  );
  // dialog dikhana aur jawab ka intezar
  final name = await showDialog<String>(
    // context
    context: context,
    // dialog
    builder: (ctx) => AlertDialog(
      // background rang
      backgroundColor: HarfColors.slate,
      // title
      title: Text(title),
      // naam likhne ka box
      content: TextField(
        // controller
        controller: controller,
        // keyboard foran khule
        autofocus: true,
        // label aur extension
        decoration: InputDecoration(
          labelText: 'File name',
          suffixText: extension,
        ),
        // Enter dabane par naam wapas
        onSubmitted: (v) => Navigator.pop(ctx, v),
      ),
      // buttons
      actions: [
        // Cancel
        TextButton(
          // kuch wapas nahi
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
        // Save
        FilledButton(
          // likha hua naam wapas
          onPressed: () => Navigator.pop(ctx, controller.text),
          child: const Text('Save'),
        ),
      ],
    ),
  );
  // controller khatam
  controller.dispose();
  // cancel kiya
  if (name == null) return null;
  // naam se ghalat huroof hatana
  final safe = ExportService.safeFileName(name);
  // khaali ho gaya to default naam
  return safe.isEmpty ? ExportService.defaultFileName(session) : safe;
}

bool _khulasaOpen = false;

/// Shows the Khulasa of [text] in a bottom sheet. [what] names the source
/// ("Page 3", the book title).
///
/// The server is asked only here, i.e. only when the user taps خلاصہ, and
/// never retried by itself. A [saved] Khulasa made from this same [text] is
/// shown without asking the server; a new one is passed to [onSaved].
Future<void> showKhulasa(
  BuildContext context,
  ApiService api,
  String text, {
  required String what,
  Khulasa? saved,
  void Function(Khulasa khulasa)? onSaved,
}) async {
  if (_khulasaOpen) return; // a second tap while the sheet opens
  _khulasaOpen = true;
  try {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: HarfColors.slate,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _KhulasaSheet(
        api: api,
        text: text,
        what: what,
        saved: saved != null && saved.isFor(text) ? saved : null,
        onSaved: onSaved,
      ),
    );
  } finally {
    _khulasaOpen = false;
  }
}

/// The Khulasa of one page of [session], made from [text] (the page as it
/// is in the editor).
Future<void> showPageKhulasa(
        BuildContext context, ApiService api, BookSession session, BookPage page, String text) =>
    showKhulasa(
      context,
      api,
      text,
      what: '${page.header}  ·  ${session.title}',
      saved: page.khulasa,
      onSaved: (k) => session.saveKhulasa(k, page: page),
    );

class _KhulasaSheet extends StatefulWidget {
  const _KhulasaSheet({
    required this.api,
    required this.text,
    required this.what,
    this.saved,
    this.onSaved,
  });

  final ApiService api;
  final String text;
  final String what;
  final Khulasa? saved;
  final void Function(Khulasa khulasa)? onSaved;

  @override
  State<_KhulasaSheet> createState() => _KhulasaSheetState();
}

class _KhulasaSheetState extends State<_KhulasaSheet> {
  late String? _summary = widget.saved?.summary;
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    if (_summary == null) _load();
  }

  Future<void> _load() async {
    if (_loading) return; // never sent twice
    setState(() {
      _loading = true;
      _summary = null;
      _error = null;
    });
    try {
      final summary = await widget.api.summarize(widget.text);
      widget.onSaved?.call(Khulasa.of(summary, widget.text));
      if (mounted) setState(() => _summary = summary);
    } catch (e) {
      if (mounted) {
        setState(() => _error = e is ApiException ? e.message : '$e');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _copy() {
    Clipboard.setData(ClipboardData(text: markdownToPlain(_summary!)));
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Summary copied')));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.75,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: HarfColors.gold.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'خلاصہ',
                textDirection: TextDirection.rtl,
                style: scriptStyle('urdu', size: 24, color: HarfColors.brightGold),
              ),
              Text(widget.what, style: theme.textTheme.bodySmall),
              const Divider(color: HarfColors.gold, height: 20),
              Flexible(child: _body(theme)),
              const SizedBox(height: 12),
              Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Close'),
                  ),
                  const Spacer(),
                  if (_error != null)
                    FilledButton.icon(
                      onPressed: _loading ? null : _load,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Try again'),
                    ),
                  if (_summary != null) ...[
                    TextButton(
                      onPressed: _loading ? null : _load,
                      child: const Text('Make again'),
                    ),
                    const SizedBox(width: 6),
                  ],
                  if (_summary != null)
                    FilledButton.icon(
                      onPressed: _copy,
                      icon: const Icon(Icons.copy),
                      label: const Text('Copy Summary'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(ThemeData theme) {
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Text(
          'The summary could not be written.\n$_error',
          textAlign: TextAlign.center,
        ),
      );
    }
    if (_summary == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: HarfColors.gold),
            SizedBox(height: 16),
            Text('خلاصہ ban raha hai...'),
            SizedBox(height: 4),
            Text('This can take 10-15 seconds.', style: TextStyle(color: HarfColors.textMuted, fontSize: 12.5)),
          ],
        ),
      );
    }
    return SingleChildScrollView(
      child: MarkdownPage(markdown: _summary!, language: 'urdu'),
    );
  }
}

/// The Khulasa of the whole book (every page, in order).
Future<void> showBookKhulasa(BuildContext context, ApiService api, BookSession session) =>
    showKhulasa(
      context,
      api,
      session.khulasaText,
      what: '${session.title}  ·  ${session.pageCount} '
          '${session.pageCount == 1 ? 'page' : 'pages'}',
      saved: session.khulasa,
      onSaved: (k) => session.saveKhulasa(k),
    );

