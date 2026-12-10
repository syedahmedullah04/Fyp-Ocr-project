// help_screen.dart
//
// Help & Feedback (from the navigation menu): how to digitise a page, tips
// for good photos, answers to common problems, and a short form whose text
// is sent to the server log.

// Flutter widgets
import 'package:flutter/material.dart';

// settings
import 'app_settings.dart';
// rang
import 'theme.dart';

// HelpScreen: Help & Feedback screen
class HelpScreen extends StatefulWidget {
  // constructor
  const HelpScreen({super.key, required this.settings});

  // settings
  final AppSettings settings;

  @override
  // state
  State<HelpScreen> createState() => _HelpScreenState();
}

// screen ki state
class _HelpScreenState extends State<HelpScreen> {
  // feedback ka text box
  final _feedback = TextEditingController();
  // bhej rahe hain?
  bool _sending = false;

  // band karte waqt
  @override
  // dispose
  void dispose() {
    // controller khatam
    _feedback.dispose();
    // parent
    super.dispose();
  }

  // feedback bhejna
  Future<void> _send() async {
    // likha hua text
    final text = _feedback.text.trim();
    // khaali ho to nahi
    if (text.isEmpty) return;
    // keyboard band
    FocusScope.of(context).unfocus();
    // loading
    setState(() => _sending = true);
    final ok = await widget.settings.api.sendFeedback(text);
    // screen band ho chuki
    if (!mounted) return;
    // loading band
    setState(() => _sending = false);
    // chala gaya to box khaali
    if (ok) _feedback.clear();
    // message dikhana
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(ok
            ? 'Thank you - your feedback was sent.'
            : 'Could not reach the server. Check that it is running and try again.')));
  }

  // page digitise karne ke 4 qadam
  static const _steps = [
    // script chunna
    ('Choose the script', 'Urdu, Arabic or Mixed - Mixed reads Arabic lines (Quran verses, duas) with the Arabic reader.'),
    // photo lena
    ('Photograph the page', 'Use the camera for one page, or pick up to 5 pages from the gallery. One page per photo.'),
    // text select karna
    ('Select the text', 'The text boxes appear on the photo. Drag from the first word to the last word you need.'),
    // book mein jorna
    ('Add it to your book', 'The selection becomes the next page. Review it beside the photo, search it and export the book.'),
  ];

  // aam sawal aur jawab
  static const _questions = [
    // server offline
    ('The server is shown as offline',
        'The phone and the computer running HarfScan must be on the same Wi-Fi. Open Settings and tap '
            '"Find server automatically", or type the address shown in the server window.'),
    // kuch lafz ghalat
    ('Some words are wrong',
        'Open the page in the book, compare it with the photo and correct the text; the corrected text is what '
            'is searched and exported.'),
    // Wi-Fi se door app chalana
    ('Using the app away from the Wi-Fi',
        'The server can be reached over the internet through a tunnel (start_tunnel.bat on the PC). It shows '
            'an https://...trycloudflare.com address - new every time it starts. Paste it in Settings > Server '
            'address and tap "Save & test". The PC and the server must stay on.'),
    // e-book PDF jaisi dikhe
    ('My e-book looks like a PDF in another app',
        'Some apps (for example CamScanner) show an EPUB like a PDF. For a real book look - pages you turn, '
            'bigger or smaller text - open it under E-books in this app, or share it to an e-book app such as '
            'Google Play Books or ReadEra.'),
    // lines kat gayin
    ('Lines are cut or missing',
        'Photograph the page flat and in focus, with the whole page in the frame and without strong shadows.'),
  ];

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // halka text style
    final muted = Theme.of(context).textTheme.bodyMedium?.copyWith(color: HarfColors.textMuted, height: 1.45);
    // screen
    return Scaffold(
      // upar ki patti
      appBar: AppBar(title: const Text('Help & Feedback')),
      // scroll list
      body: ListView(
        // faasla
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        // hisse
        children: [
          // heading
          const SectionLabel('How to digitise a page'),
          // qadmon ka card
          Card(
            // padding
            child: Padding(
              // faasla
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
              // column
              child: Column(
                // hisse
                children: [
                  // har qadam
                  for (final (i, (title, text)) in _steps.indexed)
                    // padding
                    Padding(
                      // neeche faasla
                      padding: const EdgeInsets.only(bottom: 12),
                      // row
                      child: Row(
                        // upar se
                        crossAxisAlignment: CrossAxisAlignment.start,
                        // hisse
                        children: [
                          // number ka gol nishaan
                          Container(
                            // chaudai
                            width: 26,
                            // oonchai
                            height: 26,
                            // beech mein
                            alignment: Alignment.center,
                            // shakal
                            decoration: BoxDecoration(
                              // halka hara
                              color: HarfColors.green.withValues(alpha: 0.14),
                              // gol
                              shape: BoxShape.circle,
                            ),
                            // number
                            child: Text('${i + 1}',
                                // style
                                style: const TextStyle(
                                    color: HarfColors.green, fontWeight: FontWeight.w700, fontSize: 13)),
                          ),
                          // faasla
                          const SizedBox(width: 12),
                          // baaki jagah
                          Expanded(
                            // column
                            child: Column(
                              // bayein se
                              crossAxisAlignment: CrossAxisAlignment.start,
                              // hisse
                              children: [
                                // qadam ka naam
                                Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
                                // faasla
                                const SizedBox(height: 2),
                                // tafseel
                                Text(text, style: muted),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          // faasla
          const SizedBox(height: 22),
          // heading
          const SectionLabel('Common questions'),
          // sawalon ka card
          Card(
            // kone kaatna
            clipBehavior: Clip.antiAlias,
            // column
            child: Column(
              // hisse
              children: [
                // har sawal
                for (final (i, (q, a)) in _questions.indexed) ...[
                  // pehle ke ilawa lakeer
                  if (i > 0) const Divider(height: 1, color: HarfColors.border),
                  // theme
                  Theme(
                    // andar ki lakeer chhupana
                    data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                    // khulne wali row
                    child: ExpansionTile(
                      // khula icon rang
                      iconColor: HarfColors.green,
                      // band icon rang
                      collapsedIconColor: HarfColors.textMuted,
                      // sawal
                      title: Text(q, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500)),
                      // faasla
                      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                      // jawab
                      children: [Align(alignment: Alignment.centerLeft, child: Text(a, style: muted))],
                    ),
                  ),
                ],
              ],
            ),
          ),
          // faasla
          const SizedBox(height: 22),
          // heading
          const SectionLabel('Send feedback'),
          // feedback card
          Card(
            // padding
            child: Padding(
              // faasla
              padding: const EdgeInsets.all(16),
              // column
              child: Column(
                // poori chaudai
                crossAxisAlignment: CrossAxisAlignment.stretch,
                // hisse
                children: [
                  // hidayat
                  Text('Tell us what worked, what did not, or what you would like to see.', style: muted),
                  // faasla
                  const SizedBox(height: 12),
                  // feedback box
                  TextField(
                    // controller
                    controller: _feedback,
                    // kam se kam 3 lines
                    minLines: 3,
                    // zyada se zyada 6
                    maxLines: 6,
                    // jumle ka pehla harf bara
                    textCapitalization: TextCapitalization.sentences,
                    // hint
                    decoration: const InputDecoration(hintText: 'Your feedback'),
                    // likhne par button update
                    onChanged: (_) => setState(() {}),
                  ),
                  // faasla
                  const SizedBox(height: 12),
                  // Send button
                  FilledButton.icon(
                    // bhejte waqt ya khaali ho to band
                    onPressed: _sending || _feedback.text.trim().isEmpty ? null : _send,
                    // bhejte waqt ghoomta nishaan, warna icon
                    icon: _sending
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: HarfColors.onGreen))
                        : const Icon(Icons.send_rounded, size: 18),
                    // label
                    label: const Text('Send feedback'),
                    // oonchai
                    style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
