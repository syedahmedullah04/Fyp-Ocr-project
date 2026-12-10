// settings_screen.dart
//
// Settings: scanning preferences, server connection, storage, privacy,
// account and About. Only settings that really change something are shown;
// everything is remembered between launches (see app_settings.dart).

// File
import 'dart:io';

// Flutter widgets
import 'package:flutter/material.dart';

// settings
import 'app_settings.dart';
// login
import 'auth_service.dart';
// books
import 'book_session.dart';
// help screen
import 'help_screen.dart';
// rang
import 'theme.dart';

/// Shown in About; keep in step with `version:` in pubspec.yaml.
// app ka version (pubspec ke saath barabar rakhna)
const appVersion = '4.12.1';

// SettingsScreen: settings ki screen
class SettingsScreen extends StatefulWidget {
  // constructor
  const SettingsScreen({super.key, required this.settings, required this.auth, this.library});

  // settings
  final AppSettings settings;
  // login
  final AuthService auth;

  /// For the storage summary (hidden when null).
  // storage ke liye library
  final BookLibrary? library;

  // state
  @override
  // state banana
  State<SettingsScreen> createState() => _SettingsScreenState();
}

// screen ki state
class _SettingsScreenState extends State<SettingsScreen> {
  // server address ka box
  late final TextEditingController _url = TextEditingController(text: widget.settings.serverUrl);
  // save ho raha?
  bool _saving = false;

  // chhota naam
  AppSettings get _settings => widget.settings;

  // band karte waqt
  @override
  // dispose
  void dispose() {
    // controller khatam
    _url.dispose();
    // parent
    super.dispose();
  }

  // address save karke check karna
  Future<void> _saveAndTest() async {
    // keyboard band
    FocusScope.of(context).unfocus();
    // loading
    setState(() => _saving = true);
    // naya address save aur check
    await _settings.setServerUrl(_url.text);
    // screen band
    if (!mounted) return;
    // saaf address box mein
    _url.text = _settings.serverUrl;
    // loading band
    setState(() => _saving = false);
    // server mila?
    final ok = _settings.serverOnline == true;
    // message
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(ok
            ? 'Connected to the server'
            : _settings.internetServer
                ? 'Not answering yet - an internet server can take 1-2 minutes to wake up'
                : 'Server not reachable at ${_settings.serverUrl}')));
  }

  // Wi-Fi par server khud dhoondna
  Future<void> _findServer() async {
    // internet server hai?
    final internet = _settings.internetServer;
    // dhoondna
    final ok = await _settings.discoverServer();
    // screen band
    if (!mounted) return;
    // address box mein
    _url.text = _settings.serverUrl;
    // message
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(internet
            ? (ok
                ? 'The internet server is online'
                : 'The internet server is not answering yet - it may be waking up (1-2 minutes)')
            : ok
                ? 'Server found at ${_settings.serverUrl}'
                : 'No HarfScan server found on this Wi-Fi')));
  }

  // sign out
  Future<void> _signOut() async {
    // Back to the home page first; once its transition has finished, the
    // home page is replaced by the login page.
    // pehli screen tak wapas
    Navigator.of(context).popUntil((route) => route.isFirst);
    // animation khatam hone tak ruko
    await Future<void>.delayed(const Duration(milliseconds: 450));
    // sign out (login screen aayegi)
    await widget.auth.signOut();
  }

  // password badalna
  Future<void> _changePassword() async {
    // purana password box
    final current = TextEditingController();
    // naya password box
    final next = TextEditingController();
    // error
    String? error;
    // dialog
    await showDialog<void>(
      // context
      context: context,
      // dialog ke andar update ho sake
      builder: (ctx) => StatefulBuilder(
        // dialog
        builder: (ctx, setDialog) => AlertDialog(
          // background
          backgroundColor: HarfColors.slate,
          // title
          title: const Text('Change password'),
          // column
          content: Column(
            // jitni zaroorat
            mainAxisSize: MainAxisSize.min,
            // hisse
            children: [
              // purana password
              TextField(
                  controller: current,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Current password')),
              // naya password
              TextField(
                  controller: next,
                  obscureText: true,
                  decoration: const InputDecoration(
                      labelText: 'New password', helperText: 'At least 6 characters, with a number')),
              // error ho to
              if (error != null)
                // padding
                Padding(
                  // faasla
                  padding: const EdgeInsets.only(top: 10),
                  // laal text
                  child: Text(error!, style: const TextStyle(color: Colors.redAccent)),
                ),
            ],
          ),
          // buttons
          actions: [
            // Cancel
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            // Change button
            FilledButton(
              // dabane par
              onPressed: () async {
                // password badalna
                final problem = await widget.auth.changePassword(current.text, next.text);
                // masla hua
                if (problem != null) {
                  // error dikhana
                  setDialog(() => error = problem);
                  // ruk jao
                  return;
                }
                // dialog band
                if (ctx.mounted) Navigator.pop(ctx);
                // screen ho to
                if (mounted) {
                  // message
                  ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text('Password changed')));
                }
              },
              // label
              child: const Text('Change'),
            ),
          ],
        ),
      ),
    );
    // controller khatam
    current.dispose();
    // controller khatam
    next.dispose();
  }

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // screen
    return Scaffold(
      // body patti ke peeche
      extendBodyBehindAppBar: true,
      // upar ki patti
      appBar: AppBar(
        // title
        title: const Text('Settings'),
        // buttons
        actions: [
          // Live server status (green = online, red = offline; tap = search again).
          // server badle to dot update
          ListenableBuilder(
            // settings
            listenable: _settings,
            // build
            builder: (context, _) =>
                ServerStatusDot(online: _settings.serverOnline, onTap: _settings.ensureServer),
          ),
        ],
      ),
      // background
      body: HarfBackground(
        // safe area
        child: SafeArea(
          // settings ya login badle to dobara
          child: ListenableBuilder(
            // dono ko sunna
            listenable: Listenable.merge([_settings, widget.auth]),
            // list
            builder: (context, _) => ListView(
              // faasla
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              // hisse
              children: [
                // Scanning
                const SectionLabel('Scanning'),
                // script card
                _scanCard(),
                // faasla
                const SizedBox(height: 24),
                // Review
                const SectionLabel('Review'),
                // highlight card
                _reviewCard(),
                // faasla
                const SizedBox(height: 24),
                // Server
                const SectionLabel('Server'),
                // server card
                _serverCard(),
                // library ho to
                if (widget.library != null) ...[
                  // faasla
                  const SizedBox(height: 24),
                  // Storage
                  const SectionLabel('Storage'),
                  // storage card
                  _StorageCard(library: widget.library!),
                ],
                // faasla
                const SizedBox(height: 24),
                // Privacy
                const SectionLabel('Privacy & permissions'),
                // privacy card
                _privacyCard(),
                // faasla
                const SizedBox(height: 24),
                // Account
                const SectionLabel('Account'),
                // account card
                _accountCard(),
                // faasla
                const SizedBox(height: 24),
                // About
                const SectionLabel('About'),
                // about card
                _aboutCard(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // server card
  Widget _serverCard() {
    // online?
    final online = _settings.serverOnline;
    // rang aur halat
    final (color, status) = switch (online) {
      // abhi check ho raha
      null => (HarfColors.disabled, 'Checking...'),
      // mil gaya
      true => (HarfColors.green, 'Connected'),
      // nahi mila
      false => (HarfColors.error, 'Not reachable'),
    };
    // card
    return Card(
      // margin nahi
      margin: EdgeInsets.zero,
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
            // halat ki row
            Row(children: [
              // rangeen dot
              Icon(Icons.circle, size: 12, color: color),
              // faasla
              const SizedBox(width: 8),
              // halat
              Text(status, style: TextStyle(color: color, fontWeight: FontWeight.w600)),
              // beech mein jagah
              const Spacer(),
              // Check button
              TextButton.icon(
                // dhoondte waqt band
                onPressed: _settings.discovering ? null : _settings.checkServer,
                // icon
                icon: const Icon(Icons.refresh, size: 18),
                // label
                label: const Text('Check'),
              ),
            ]),
            // faasla
            const SizedBox(height: 8),
            // address box
            TextField(
              // controller
              controller: _url,
              // URL keyboard
              keyboardType: TextInputType.url,
              // autocorrect band
              autocorrect: false,
              // shakal
              decoration: InputDecoration(
                // label
                labelText: 'Server address',
                // hint
                hintText: 'https://... or http://192.168.x.x:8000',
                // border
                border: const OutlineInputBorder(),
                // focus border
                focusedBorder: const OutlineInputBorder(
                    borderSide: BorderSide(color: HarfColors.gold, width: 1.5)),
                // icon
                prefixIcon: const Icon(Icons.dns_outlined),
                // save ke waqt ghoomta nishaan
                suffixIcon: _saving
                    ? const Padding(
                        padding: EdgeInsets.all(14),
                        child: SizedBox(
                            width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                      )
                    : null,
              ),
              // Enter par save
              onSubmitted: (_) => _saveAndTest(),
            ),
            // faasla
            const SizedBox(height: 12),
            // Save & test button
            FilledButton.icon(
              // save ke waqt band
              onPressed: _saving ? null : _saveAndTest,
              // icon
              icon: const Icon(Icons.save),
              // label
              label: const Text('Save & test connection'),
              // oonchai
              style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
            ),
            // faasla
            const SizedBox(height: 8),
            // Find server button
            OutlinedButton.icon(
              // dhoondte waqt band
              onPressed: _settings.discovering ? null : _findServer,
              // dhoondte waqt ghoomta nishaan
              icon: _settings.discovering
                  ? const SizedBox(
                      width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.wifi_find),
              // label
              label: Text(_settings.discovering ? 'Searching the Wi-Fi...' : 'Find server automatically'),
              // oonchai
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
            ),
            // faasla
            const SizedBox(height: 10),
            // hidayat (internet ya Wi-Fi server)
            Text(
              _settings.internetServer
                  ? 'An internet server (https://) works on any network. After a pause it sleeps; '
                      'the first request then wakes it up, which can take 1-2 minutes.'
                  : 'The server runs on your PC (start_server.bat). Keep the phone on the same Wi-Fi; '
                      'the app finds the server by itself if its address changes. '
                      'An internet server can also be entered (https://...).',
              // chhota text
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  // script card
  Widget _scanCard() => Card(
        // margin nahi
        margin: EdgeInsets.zero,
        // padding
        child: Padding(
          // faasla
          padding: const EdgeInsets.all(16),
          // column
          child: Column(
            // bayein se
            crossAxisAlignment: CrossAxisAlignment.start,
            // hisse
            children: [
              // heading
              const Text('Default script', style: TextStyle(fontWeight: FontWeight.w600)),
              // faasla
              const SizedBox(height: 4),
              // tafseel
              Text('Used by "Scan a Page". You can still pick another script on the home page.',
                  style: Theme.of(context).textTheme.bodySmall),
              // faasla
              const SizedBox(height: 12),
              // poori chaudai
              SizedBox(
                // chaudai
                width: double.infinity,
                // Urdu/Arabic/Mixed buttons
                child: SegmentedButton<OcrLanguage>(
                  // options
                  segments: [
                    // har zuban
                    for (final l in OcrLanguage.values) ButtonSegment(value: l, label: Text(l.label)),
                  ],
                  // chuni hui
                  selected: {_settings.language},
                  // tick nahi
                  showSelectedIcon: false,
                  // chunne par save
                  onSelectionChanged: (s) => _settings.language = s.first,
                ),
              ),
              // faasla
              const SizedBox(height: 10),
              // note
              Text('Urdu and Arabic text is always shown right to left.',
                  style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      );

  // privacy card
  Widget _privacyCard() => Card(
        // margin nahi
        margin: EdgeInsets.zero,
        // padding
        child: Padding(
          // faasla
          padding: const EdgeInsets.all(16),
          // column
          child: Column(
            // bayein se
            crossAxisAlignment: CrossAxisAlignment.start,
            // hisse
            children: [
              // har note (icon + text)
              for (final (icon, text) in const [
                (Icons.phone_android, 'Your books, scans and favourites are saved only on this phone.'),
                (
                  Icons.wifi,
                  'A photo is sent to your HarfScan server only when you scan it. The server reads it, '
                      'and may use an online language service to tidy the text and write a summary.'
                ),
                (
                  Icons.photo_camera_outlined,
                  'Camera and photo access are asked for the first time you scan. You can change them '
                      'in the phone\'s Settings > Apps > HarfScan > Permissions.'
                ),
              ])
                // padding
                Padding(
                  // faasla
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  // row
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    // icon
                    Icon(icon, size: 20, color: HarfColors.greenDeep),
                    // faasla
                    const SizedBox(width: 12),
                    // text
                    Expanded(child: Text(text, style: Theme.of(context).textTheme.bodyMedium)),
                  ]),
                ),
            ],
          ),
        ),
      );

  // highlight card
  Widget _reviewCard() {
    // hadd
    final t = _settings.lowConfidenceThreshold;
    // card
    return Card(
      // margin nahi
      margin: EdgeInsets.zero,
      // padding
      child: Padding(
        // faasla
        padding: const EdgeInsets.symmetric(vertical: 8),
        // column
        child: Column(
          // hisse
          children: [
            // highlight on/off
            SwitchListTile(
              // value
              value: _settings.highlightLowConfidence,
              // badalne par save
              onChanged: (v) => _settings.highlightLowConfidence = v,
              // rang
              activeThumbColor: HarfColors.gold,
              // icon
              secondary: const Icon(Icons.highlight, color: HarfColors.gold),
              // title
              title: const Text('Highlight uncertain words'),
              // tafseel
              subtitle: const Text('Tinted background on words the reader is unsure about'),
            ),
            // hadd ki row
            ListTile(
              // highlight on ho to hi
              enabled: _settings.highlightLowConfidence,
              // icon
              leading: const Icon(Icons.tune, color: HarfColors.gold),
              // title
              title: Text('Highlight below ${t.round()}% confidence'),
              // slider
              subtitle: Slider(
                // value
                value: t,
                // kam se kam 50
                min: 50,
                // zyada se zyada 95
                max: 95,
                // 9 qadam
                divisions: 9,
                // label
                label: '${t.round()}%',
                // rang
                activeColor: HarfColors.gold,
                // on ho to hi badle
                onChanged: _settings.highlightLowConfidence
                    ? (v) => _settings.lowConfidenceThreshold = v
                    : null,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // account card
  Widget _accountCard() {
    // user
    final user = widget.auth.user;
    // card
    return Card(
      // margin nahi
      margin: EdgeInsets.zero,
      // column
      child: Column(
        // hisse
        children: [
          // user ki row
          ListTile(
            // gol avatar
            leading: CircleAvatar(
              // rang
              backgroundColor: HarfColors.gold,
              // text rang
              foregroundColor: HarfColors.navy,
              // naam ka pehla harf
              child: Text((user?.name.isNotEmpty ?? false) ? user!.name[0].toUpperCase() : '?'),
            ),
            // naam
            title: Text(user?.name ?? ''),
            // email
            subtitle: Text(user?.email ?? ''),
          ),
          // lakeer
          const Divider(height: 1),
          // Change password
          ListTile(
            // icon
            leading: const Icon(Icons.password, color: HarfColors.gold),
            // title
            title: const Text('Change password'),
            // tap
            onTap: _changePassword,
          ),
          // Sign out
          ListTile(
            // icon
            leading: const Icon(Icons.logout, color: HarfColors.gold),
            // title
            title: const Text('Sign out'),
            // tafseel
            subtitle: const Text('Your books stay saved on this phone'),
            // tap
            onTap: _signOut,
          ),
        ],
      ),
    );
  }

  // about card
  Widget _aboutCard() => Card(
        // margin nahi
        margin: EdgeInsets.zero,
        // column
        child: Column(
          // poori chaudai
          crossAxisAlignment: CrossAxisAlignment.stretch,
          // hisse
          children: [
            // padding
            Padding(
              // faasla
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              // column
              child: Column(
                // bayein se
                crossAxisAlignment: CrossAxisAlignment.start,
                // hisse
                children: [
                  // logo
                  const Center(child: HarfLogo(size: 56, showTagline: false)),
                  // faasla
                  const SizedBox(height: 12),
                  // tafseel
                  const Text('Urdu & Arabic OCR scanner for books',
                      style: TextStyle(fontWeight: FontWeight.w600)),
                  // faasla
                  const SizedBox(height: 4),
                  // version
                  Text('Version $appVersion', style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
            // How it works (khulne wala)
            const ExpansionTile(
              // shakal
              shape: Border(),
              // band shakal
              collapsedShape: Border(),
              // icon
              leading: Icon(Icons.info_outline, color: HarfColors.greenDeep),
              // title
              title: Text('How it works'),
              // faasla
              childrenPadding: EdgeInsets.fromLTRB(4, 0, 4, 8),
              // qadam
              children: [_HowItWorks()],
            ),
            // lakeer
            const Divider(height: 1),
            // Help row
            ListTile(
              // icon
              leading: const Icon(Icons.help_outline, color: HarfColors.greenDeep),
              // title
              title: const Text('Help & Feedback'),
              // teer
              trailing: const Icon(Icons.chevron_right, color: HarfColors.disabled),
              // help screen kholna
              onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => HelpScreen(settings: _settings))),
            ),
          ],
        ),
      );
}

/// Books, pages and the space their photos and text take on the phone.
// _StorageCard: kitni books, pages aur jagah
class _StorageCard extends StatelessWidget {
  // constructor
  const _StorageCard({required this.library});

  // library
  final BookLibrary library;

  // photos ka kul size
  static Future<int> _bytes(List<String> paths) async {
    // kul
    var total = 0;
    // har photo
    for (final p in paths) {
      // koshish
      try {
        // size jorna
        total += await File(p).length();
      // file nahi
      } catch (_) {
        // photo deleted outside the app
      }
    }
    // kul
    return total;
  }

  // KB ya MB
  static String _size(int b) => b < 1024 * 1024
      ? '${(b / 1024).toStringAsFixed(0)} KB'
      : '${(b / (1024 * 1024)).toStringAsFixed(1)} MB';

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
        // books
        final books = library.books;
        // saare pages
        final pages = [for (final b in books) ...b.pages];
        // saari photos
        final photos = [for (final p in pages) if (p.imagePath.isNotEmpty) p.imagePath];
        // card
        return Card(
          // margin nahi
          margin: EdgeInsets.zero,
          // row
          child: ListTile(
            // icon
            leading: const Icon(Icons.sd_storage_outlined, color: HarfColors.greenDeep),
            // books aur pages
            title: Text('${books.length} ${books.length == 1 ? 'book' : 'books'}  ·  '
                '${pages.length} ${pages.length == 1 ? 'page' : 'pages'}'),
            // size (naapne ke baad)
            subtitle: FutureBuilder<int>(
              // naapna
              future: _bytes(photos),
              // text
              builder: (context, s) => Text(s.hasData
                  ? 'Page photos use ${_size(s.data!)} on this phone'
                  : 'Measuring page photos...'),
            ),
          ),
        );
      },
    );
  }
}

// _HowItWorks: app kaise chalti hai
class _HowItWorks extends StatelessWidget {
  // constructor
  const _HowItWorks();

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // qadam
    const steps = [
      // script
      (Icons.translate, 'Choose the script of the page'),
      // photo
      (Icons.photo_camera, 'Take or choose a photo, then crop or rotate it'),
      // select
      (Icons.touch_app, 'Drag from the first word to the last word'),
      // book mein
      (Icons.auto_stories, 'Add it to the book, then scan the next page'),
      // export
      (Icons.ios_share, 'Export the whole book as PDF, Word or EPUB'),
    ];
    // padding
    return Padding(
        // faasla
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 14),
        // column
        child: Column(
          // hisse
          children: [
            // har qadam
            for (final (i, (icon, text)) in steps.indexed)
              // padding
              Padding(
                // faasla
                padding: const EdgeInsets.symmetric(vertical: 6),
                // row
                child: Row(children: [
                  // number ka gol
                  CircleAvatar(
                    // size
                    radius: 13,
                    // rang
                    backgroundColor: HarfColors.gold.withValues(alpha: 0.2),
                    // number
                    child: Text('${i + 1}',
                        style: const TextStyle(
                            fontSize: 12, color: HarfColors.brightGold, fontWeight: FontWeight.w700)),
                  ),
                  // faasla
                  const SizedBox(width: 12),
                  // icon
                  Icon(icon, size: 20, color: HarfColors.gold),
                  // faasla
                  const SizedBox(width: 10),
                  // text
                  Expanded(child: Text(text, style: Theme.of(context).textTheme.bodyMedium)),
                ]),
              ),
          ],
        ),
    );
  }
}

/// Green / red / grey dot: is the server reachable right now?
// ServerStatusDot: server ka hara/laal dot
class ServerStatusDot extends StatelessWidget {
  // constructor
  const ServerStatusDot({super.key, required this.online, required this.onTap});

  // online?
  final bool? online;
  // tap
  final VoidCallback onTap;

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // rang aur label
    final (color, label) = switch (online) {
      // check ho raha
      null => (HarfColors.disabled, 'Connecting...'),
      // online
      true => (HarfColors.green, 'Server online'),
      // offline
      false => (HarfColors.error, 'Server offline - tap to search again'),
    };
    // button
    return IconButton(
      // tooltip
      tooltip: label,
      // tap = dobara dhoondna
      onPressed: onTap,
      // dot
      icon: Icon(Icons.circle, size: 14, color: color),
    );
  }
}
