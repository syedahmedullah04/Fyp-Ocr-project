// pdf_viewer_screen.dart
//
// Opens an exported PDF inside the app right after it is saved: the pages
// are shown as they are in the file (zoomable), with a Share button for
// sending it on (WhatsApp, Drive, email ...) and a Khulasa (AI Summary)
// button for the whole book.

// File
import 'dart:io';
// byte lists
import 'dart:typed_data';

// Flutter widgets
import 'package:flutter/material.dart';
// PDF ko image banana
import 'package:printing/printing.dart';

// share
import 'export_service.dart';
// rang
import 'theme.dart';

// PdfViewerScreen: PDF dikhane wali screen
class PdfViewerScreen extends StatefulWidget {
  const PdfViewerScreen({super.key, required this.file, required this.savedTo, this.onKhulasa});

  /// The PDF in the app's folder (shown and shared).
  // PDF file
  final File file;

  /// Where the copy in the phone's Downloads is ("Download/HarfScan/...").
  // phone ke Downloads mein kahan save
  final String savedTo;

  /// Shows the Khulasa of the book in the PDF (no button when null).
  final void Function(BuildContext context)? onKhulasa;

  // state
  @override
  // state banana
  State<PdfViewerScreen> createState() => _PdfViewerScreenState();
}

// screen ki state
class _PdfViewerScreenState extends State<PdfViewerScreen> {
  // pages ki images
  final _pages = <Uint8List>[];
  // ghalti
  Object? _error;
  // sab load ho gaye?
  bool _done = false;

  // file ka naam
  String get _name => widget.file.uri.pathSegments.last;

  // shuru
  @override
  // initState
  void initState() {
    // parent
    super.initState();
    // load
    _load();
  }

  // PDF pages load karna
  Future<void> _load() async {
    // koshish
    try {
      // file parhna
      final bytes = await widget.file.readAsBytes();
      // har page image
      await for (final page in Printing.raster(bytes, dpi: 144)) {
        // PNG
        final png = await page.toPng();
        // screen band
        if (!mounted) return;
        // page dikhana
        setState(() => _pages.add(png));
      }
    // ghalti
    } catch (e) {
      // yaad rakhna
      _error = e;
    }
    // khatam
    if (mounted) setState(() => _done = true);
  }

  // PDF share karna
  Future<void> _share() => ExportService.share(widget.file, _name);

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // screen
    return Scaffold(
      // background
      backgroundColor: HarfColors.charcoal,
      // upar ki patti
      appBar: AppBar(
        // do lines
        title: Column(
          // bayein se
          crossAxisAlignment: CrossAxisAlignment.start,
          // hisse
          children: [
            // file ka naam
            Text(_name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16)),
            // kahan save hui
            Text('Saved to ${widget.savedTo}',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, color: Colors.white70)),
          ],
        ),
        // buttons
        actions: [
          if (widget.onKhulasa != null)
            IconButton(
              tooltip: 'خلاصہ',
              icon: const Icon(Icons.summarize),
              onPressed: () => widget.onKhulasa!(context),
            ),
          // Share button
          IconButton(tooltip: 'Share', icon: const Icon(Icons.share), onPressed: _share),
        ],
      ),
      // ghalti aur koi page nahi
      body: _error != null && _pages.isEmpty
          // message
          ? Center(
              // padding
              child: Padding(
                // faasla
                padding: const EdgeInsets.all(24),
                // text
                child: Text('The PDF was saved but cannot be shown here:\n$_error',
                    textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)),
              ),
            )
          // warna zoom ho sakne wala view
          : InteractiveViewer(
              // kam se kam
              minScale: 1,
              // zyada se zyada 4x
              maxScale: 4,
              // list
              child: ListView.builder(
                // faasla
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
                // pages + loading
                itemCount: _pages.length + (_done ? 0 : 1),
                // har row
                itemBuilder: (context, i) {
                  // aakhri = loading
                  if (i == _pages.length) {
                    // ghoomta nishaan
                    return const Padding(
                      padding: EdgeInsets.all(32),
                      child: Center(child: CircularProgressIndicator(color: HarfColors.gold)),
                    );
                  }
                  // page
                  return Padding(
                    // neeche faasla
                    padding: const EdgeInsets.only(bottom: 12),
                    // dabba
                    child: DecoratedBox(
                      // shakal
                      decoration: const BoxDecoration(
                        // safed
                        color: Colors.white,
                        // saaya
                        boxShadow: [BoxShadow(color: Colors.black38, blurRadius: 6)],
                      ),
                      // page ki image
                      child: Image.memory(_pages[i], fit: BoxFit.fitWidth, gaplessPlayback: true),
                    ),
                  );
                },
              ),
            ),
      // neeche buttons
      floatingActionButton: Column(
        // jitni zaroorat
        mainAxisSize: MainAxisSize.min,
        // daayein
        crossAxisAlignment: CrossAxisAlignment.end,
        // hisse
        children: [
          if (widget.onKhulasa != null) ...[
            FloatingActionButton.extended(
              heroTag: 'khulasa',
              onPressed: () => widget.onKhulasa!(context),
              backgroundColor: HarfColors.slate,
              foregroundColor: HarfColors.brightGold,
              icon: const Icon(Icons.summarize),
              label: Text('خلاصہ', textDirection: TextDirection.rtl, style: scriptStyle('urdu', size: 18, color: HarfColors.brightGold)),
            ),
            const SizedBox(height: 12),
          ],
          // Share button
          FloatingActionButton.extended(
            // tag
            heroTag: 'share',
            // share
            onPressed: _share,
            // rang
            backgroundColor: HarfColors.gold,
            // text rang
            foregroundColor: Colors.black,
            // icon
            icon: const Icon(Icons.share),
            // label
            label: const Text('Share'),
          ),
        ],
      ),
    );
  }
}
