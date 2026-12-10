// home_screen.dart
//
// Main page after sign-in. Header: menu (drawer on phones, hover rail on
// wide screens), the HarfScan mark and search. Body: "Every page has a
// story." with the Scan a Page button, the book to continue, shortcuts to
// the library and recent scans, the script of the page (Urdu / Arabic /
// Mixed - choosing one opens the scan page) and recent activity.
//
// ScanScreen (below) is the scan page of the chosen script: Camera Scan and
// Gallery Upload into the current book.

// File aur Platform
import 'dart:io';

// Flutter widgets
import 'package:flutter/material.dart';
// camera/gallery
import 'package:image_picker/image_picker.dart';

// settings
import 'app_settings.dart';
// login
import 'auth_service.dart';
// books
import 'book_session.dart';
// book screen
import 'book_workspace_screen.dart';
// e-book shelf
import 'ebook_shelf.dart';
// e-books screen
import 'ebooks_screen.dart';
// menu
import 'harf_navigation.dart';
// help screen
import 'help_screen.dart';
// history/favourites
import 'library_screens.dart';
// my books
import 'my_books_screen.dart';
// search
import 'search_screen.dart';
// text select
import 'select_text_screen.dart';
// settings screen
import 'settings_screen.dart';
// rang aur logo
import 'theme.dart';

/// The three scripts: language, sample in its script, name of the style.
// teen scripts: zuban, namoona, style
const harfScripts = [
  // Urdu
  (OcrLanguage.urdu, 'اردو', 'Nastaliq'),
  // Arabic
  (OcrLanguage.arabic, 'العربية', 'Naskh, with harakat'),
  // dono
  (OcrLanguage.mixed, 'اردو + عربی', 'Urdu and Arabic together'),
];

// HomeScreen: login ke baad pehli screen
class HomeScreen extends StatefulWidget {
  // constructor
  const HomeScreen({super.key, required this.library, required this.settings, required this.auth});

  // library
  final BookLibrary library;
  // settings
  final AppSettings settings;
  // login
  final AuthService auth;

  // state
  @override
  // state banana
  State<HomeScreen> createState() => _HomeScreenState();
}

// screen ki state (animation ke saath)
class _HomeScreenState extends State<HomeScreen> with SingleTickerProviderStateMixin {
  // fade in animation (350 ms)
  late final AnimationController _fadeIn =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 350))..forward();

  // chhota naam
  BookLibrary get _library => widget.library;
  // chhota naam
  AppSettings get _settings => widget.settings;

  // Live server status while the app is on screen (see AppSettings.startWatching).
  // app ke khulne/chhupne ko sunna
  late final AppLifecycleListener _lifecycle;

  // shuru
  @override
  // initState
  void initState() {
    // parent
    super.initState();
    // server dhoondna
    _settings.ensureServer(); // finds the server again if the PC's IP changed
    // server ki halat dekhte rehna
    _settings.startWatching();
    // app lifecycle
    _lifecycle = AppLifecycleListener(
      // app dikhi to
      onShow: () {
        // server check
        _settings.checkServer();
        // dekhna shuru
        _settings.startWatching();
      },
      // chhupi to dekhna band
      onHide: _settings.stopWatching,
    );
    // A fresh start of the app always opens here (the first page after
    // login); minimising and coming back keeps the screen the user was on.
    // pehle frame ke baad gumi hui photo wapas lena
    WidgetsBinding.instance.addPostFrameCallback((_) => _recoverLostPhoto());
  }

  // band karte waqt
  @override
  // dispose
  void dispose() {
    // lifecycle khatam
    _lifecycle.dispose();
    // dekhna band
    _settings.stopWatching();
    // animation khatam
    _fadeIn.dispose();
    // parent
    super.dispose();
  }

  /// Android may kill the app while the camera is open (low memory); the
  /// photo is then delivered on the next launch via retrieveLostData().
  // camera ke dauran app band hui ho to photo wapas
  Future<void> _recoverLostPhoto() async {
    // sirf Android
    if (!Platform.isAndroid) return;
    // gumi hui photo
    final lost = await ImagePicker().retrieveLostData();
    // kuch nahi
    if (lost.isEmpty || lost.file == null || !mounted) return;
    // Object: the screen pops true (page added) or SelectTextScreen.scanAgain.
    // text select screen kholna
    final added = await Navigator.of(context).push<Object>(MaterialPageRoute(
      // screen
      builder: (_) => SelectTextScreen(
          image: File(lost.file!.path), session: _library.active, settings: _settings),
    ));
    // page jur gaya
    if (added == true) {
      // book kholna
      _openWorkspace();
    // dobara scan
    } else if (added == SelectTextScreen.scanAgain) {
      // scan page
      _scan();
    }
  }

  /// Opens the scan page for [language] (default: the script chosen last).
  // scan page kholna
  Future<void> _scan([OcrLanguage? language]) async {
    // zuban di ho to save
    if (language != null) _settings.language = language;
    // scan screen
    final added = await Navigator.of(context).push<bool>(MaterialPageRoute(
      // screen
      builder: (_) => ScanScreen(library: _library, settings: _settings),
    ));
    // page jura to book kholna
    if (added == true) _openWorkspace();
  }

  // book screen kholna
  Future<void> _openWorkspace([BookSession? book]) async {
    // book di ho to active
    if (book != null) await _library.setActive(book);
    // screen band
    if (!mounted) return;
    // book screen
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => BookWorkspaceScreen(session: _library.active, settings: _settings),
    ));
  }

  /// Names the (still empty) current book, then opens the scan page.
  // pehli book ka naam rakh kar scan
  Future<void> _createFirstBook() async {
    // text box
    final controller = TextEditingController();
    // naam poochna
    final title = await showDialog<String>(
      // context
      context: context,
      // dialog
      builder: (ctx) => AlertDialog(
        // title
        title: const Text('Create your first book'),
        // naam ka box
        content: TextField(
          // controller
          controller: controller,
          // keyboard foran
          autofocus: true,
          // pehla harf bara
          textCapitalization: TextCapitalization.sentences,
          // hint
          decoration: const InputDecoration(hintText: 'Book name, e.g. Tafseer Juz 1'),
          // Enter par wapas
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        // buttons
        actions: [
          // Cancel
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          // Create
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: const Text('Create')),
        ],
      ),
    );
    // controller khatam
    controller.dispose();
    // khaali ho to nahi
    if (title == null || title.trim().isEmpty) return;
    // naam rakhna
    _library.active.rename(title);
    // scan page
    if (mounted) _scan();
  }

  // nayi screen kholna
  void _push(Widget screen) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));

  // menu se jagah chuni
  void _navigate(HarfDestination d) {
    // kaunsi
    switch (d) {
      // Home
      case HarfDestination.home:
        // yahin hain
        break;
      // My Library
      case HarfDestination.library:
        // my books
        _push(MyBooksScreen(library: _library, settings: _settings));
      // History
      case HarfDestination.history:
        // history screen
        _push(ScanHistoryScreen(
          // library
          library: _library,
          // settings
          settings: _settings,
          // khaali ho to scan button
          onScan: () {
            // history band
            Navigator.of(context).pop();
            // scan
            _scan();
          },
        ));
      // Favorites
      case HarfDestination.favorites:
        // favourites screen
        _push(FavoritesScreen(library: _library, settings: _settings));
      // E-books
      case HarfDestination.ebooks:
        // shelf khol kar
        EbookShelf.open(_library.userId).then((shelf) {
          // e-books screen
          if (mounted) _push(EbooksScreen(shelf: shelf));
        });
      // Settings
      case HarfDestination.settings:
        // settings screen
        _push(SettingsScreen(settings: _settings, auth: widget.auth, library: _library));
      // Help
      case HarfDestination.help:
        // help screen
        _push(HelpScreen(settings: _settings));
    }
  }

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // bari screen?
    final wide = isWideLayout(context);
    // page
    final page = ListenableBuilder(
      // library ya settings badle to dobara
      listenable: Listenable.merge([_library, _settings]),
      // screen
      builder: (context, _) => Scaffold(
        // phone par drawer
        drawer: wide ? null : HarfDrawer(current: HarfDestination.home, onSelect: _navigate),
        // upar ki patti
        appBar: AppBar(
          // khud back button nahi
          automaticallyImplyLeading: false,
          // title ka faasla
          titleSpacing: wide ? 20 : 4,
          // phone par menu button
          leading: wide
              ? null
              : Builder(
                  builder: (context) => IconButton(
                    tooltip: 'Menu',
                    icon: const Icon(Icons.menu_rounded),
                    onPressed: () => Scaffold.of(context).openDrawer(),
                  ),
                ),
          // phone par logo
          title: wide ? null : const HarfLogo(size: 26, row: true, showTagline: false),
          // buttons
          actions: [
            // search button
            IconButton(
              // tooltip
              tooltip: 'Search in all books',
              // icon
              icon: const Icon(Icons.search_rounded),
              // search screen
              onPressed: () => _push(SearchScreen(library: _library, settings: _settings)),
            ),
            // faasla
            const SizedBox(width: 6),
          ],
        ),
        // fade in
        body: FadeTransition(
          // animation
          opacity: CurvedAnimation(parent: _fadeIn, curve: Curves.easeOut),
          // upar beech mein
          child: Align(
            // align
            alignment: Alignment.topCenter,
            // zyada se zyada chaudai
            child: ConstrainedBox(
              // 720
              constraints: const BoxConstraints(maxWidth: 720),
              // list
              child: ListView(
                // faasla
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
                // hisse
                children: [
                  // upar ka bara card
                  _hero(),
                  // faasla
                  const SizedBox(height: 28),
                  // heading
                  const SectionLabel('Continue reading'),
                  // jaari book
                  _currentBook(),
                  // faasla
                  const SizedBox(height: 28),
                  // heading
                  const SectionLabel('Script of the page'),
                  // har script
                  for (final (lang, sample, style) in harfScripts)
                    // script card
                    ScriptCard(
                      // zuban
                      language: lang,
                      // namoona
                      sample: sample,
                      // style
                      subtitle: style,
                      // chuni hui?
                      selected: _settings.language == lang,
                      // tap = scan page
                      onTap: () => _scan(lang),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    // phone par sirf page
    if (!wide) return page;
    // bari screen par rail + page
    return Row(children: [
      // side rail
      HarfNavRail(current: HarfDestination.home, onSelect: _navigate),
      // page
      Expanded(child: page),
    ]);
  }

  // upar ka bara card
  Widget _hero() {
    // text styles
    final t = Theme.of(context).textTheme;
    // dabba
    return Container(
      // faasla
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
      // shakal
      decoration: BoxDecoration(
        // rang
        color: HarfColors.charcoal,
        // gol kone
        borderRadius: BorderRadius.circular(18),
        // border
        border: Border.all(color: HarfColors.border),
      ),
      // column
      child: Column(
        // bayein se
        crossAxisAlignment: CrossAxisAlignment.start,
        // hisse
        children: [
          // bari line
          Text('Every page has a story.',
              style: t.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700, color: HarfColors.text, letterSpacing: -0.3, height: 1.2)),
          // faasla
          const SizedBox(height: 8),
          // tafseel
          Text('Digitize Urdu and Arabic texts and preserve knowledge for generations.',
              style: t.bodyMedium?.copyWith(color: HarfColors.textMuted, height: 1.45)),
          // faasla
          const SizedBox(height: 18),
          // button ka size
          SizedBox(
            // poori chaudai
            width: double.infinity,
            // oonchai
            height: 52,
            // Scan a Page button
            child: FilledButton.icon(
              // scan page
              onPressed: _scan,
              // icon
              icon: const Icon(Icons.document_scanner_outlined, size: 22),
              // label
              label: const Text('Scan a Page', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ),
          ),
        ],
      ),
    );
  }

  /// The book to continue: the current book, or the most recent one that has
  /// pages; an empty state when no page has been added yet.
  // jaari book ka card
  Widget _currentBook() {
    // active book
    final active = _library.active;
    // khaali ho to pages wali pehli book
    final book = active.isEmpty
        ? _library.books.firstWhere((b) => !b.isEmpty, orElse: () => active)
        : active;
    // koi page nahi
    if (book.isEmpty) {
      // khaali card
      return Card(
        // padding
        child: Padding(
          // faasla
          padding: const EdgeInsets.all(18),
          // column
          child: Column(
            // bayein se
            crossAxisAlignment: CrossAxisAlignment.start,
            // hisse
            children: [
              // row
              const Row(
                // hisse
                children: [
                  // icon
                  _IconTile(icon: Icons.auto_stories_outlined),
                  // faasla
                  SizedBox(width: 14),
                  // baaki jagah
                  Expanded(
                    // column
                    child: Column(
                      // bayein se
                      crossAxisAlignment: CrossAxisAlignment.start,
                      // hisse
                      children: [
                        // title
                        Text('Your library is empty',
                            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15.5)),
                        // faasla
                        SizedBox(height: 2),
                        // tafseel
                        Text('Name a book and scan its first page.',
                            style: TextStyle(color: HarfColors.textMuted, fontSize: 13)),
                      ],
                    ),
                  ),
                ],
              ),
              // faasla
              const SizedBox(height: 14),
              // pehli book button
              OutlinedButton.icon(
                // naam aur scan
                onPressed: _createFirstBook,
                // icon
                icon: const Icon(Icons.add_rounded, size: 18, color: HarfColors.green),
                // label
                label: const Text('Create Your First Book'),
              ),
            ],
          ),
        ),
      );
    }
    // kitne pages
    final pages = '${book.pageCount} ${book.pageCount == 1 ? 'page' : 'pages'}';
    // aakhri tabdeeli ka din
    final day = dayLabel(book.updatedAt);
    // card
    return Card(
      // tap
      child: InkWell(
        // book kholna
        onTap: () => _openWorkspace(book),
        // gol kone
        borderRadius: BorderRadius.circular(14),
        // padding
        child: Padding(
          // faasla
          padding: const EdgeInsets.fromLTRB(14, 14, 10, 14),
          // row
          child: Row(
            // hisse
            children: [
              // aakhri page ki photo
              PageThumb(page: book.pages.last, size: 46),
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
                    // book ka naam
                    Text(book.title,
                        // ek line
                        maxLines: 1,
                        // lamba ho to ...
                        overflow: TextOverflow.ellipsis,
                        // style
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                    // faasla
                    const SizedBox(height: 2),
                    // pages aur din
                    Text('$pages  ·  last edited ${day == 'Today' || day == 'Yesterday' ? day.toLowerCase() : day}',
                        style: const TextStyle(color: HarfColors.textMuted, fontSize: 13)),
                    // faasla
                    const SizedBox(height: 8),
                    // Continue Reading row
                    const Row(
                      // jitni zaroorat
                      mainAxisSize: MainAxisSize.min,
                      // hisse
                      children: [
                        // text
                        Text('Continue Reading',
                            style: TextStyle(color: HarfColors.green, fontWeight: FontWeight.w600, fontSize: 13.5)),
                        // faasla
                        SizedBox(width: 4),
                        // teer
                        Icon(Icons.arrow_forward_rounded, size: 16, color: HarfColors.green),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// --------------------------------------------------------------------------
// Scan page (after choosing the script)
// --------------------------------------------------------------------------

/// Camera Scan / Gallery Upload into the current book, for the script the
/// user chose. Pops `true` when a page was added.
// ScanScreen: camera/gallery wala scan page
class ScanScreen extends StatelessWidget {
  // constructor
  const ScanScreen({super.key, required this.library, required this.settings});

  // library
  final BookLibrary library;
  // settings
  final AppSettings settings;

  // har zuban ki tafseel
  static const _descriptions = {
    // Urdu
    OcrLanguage.urdu: 'Digitize pages printed in Urdu (Nastaliq).',
    // Arabic
    OcrLanguage.arabic: 'Digitize pages printed in Arabic, including harakat and Quranic marks.',
    // dono
    OcrLanguage.mixed: 'Digitize pages containing both Urdu and Arabic text.',
  };

  // photo le kar text select karna
  Future<void> _scan(BuildContext context, ImageSource source) async {
    // navigator pehle rakh lo
    final navigator = Navigator.of(context);
    // photo aur select screen
    final added = await SelectTextScreen.pickAndSelect(context,
        source: source, session: library.active, settings: settings);
    // page jura to wapas true
    if (added) navigator.pop(true);
  }

  // upar ka menu
  void _menu(BuildContext context, String action) {
    // kya chuna
    switch (action) {
      // book kholna
      case 'book':
        // book screen
        Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => BookWorkspaceScreen(session: library.active, settings: settings),
        ));
      // warna
      default:
        // zuban badalna
        settings.language = OcrLanguage.parse(action);
    }
  }

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // settings ya library badle to dobara
    return ListenableBuilder(
      // dono
      listenable: Listenable.merge([settings, library]),
      // build
      builder: (context, _) {
        // zuban
        final lang = settings.language;
        // zuban ka namoona
        final sample = harfScripts.firstWhere((s) => s.$1 == lang).$2;
        // active book
        final book = library.active;
        // screen
        return Scaffold(
          // upar ki patti
          appBar: AppBar(
            // Urdu Script waghera
            title: Text('${lang.label} Script'),
            // buttons
            actions: [
              // menu
              PopupMenuButton<String>(
                // tooltip
                tooltip: 'More',
                // icon
                icon: const Icon(Icons.more_vert_rounded),
                // chunne par
                onSelected: (a) => _menu(context, a),
                // options
                itemBuilder: (_) => [
                  // har script
                  for (final (l, _, _) in harfScripts)
                    // abhi wali ke ilawa
                    if (l != lang)
                      PopupMenuItem(value: l.apiValue, child: Text('Switch to ${l.label}')),
                  // lakeer
                  const PopupMenuDivider(),
                  // book kholna
                  const PopupMenuItem(value: 'book', child: Text('Open current book')),
                ],
              ),
            ],
          ),
          // upar beech mein
          body: Align(
            // align
            alignment: Alignment.topCenter,
            // zyada se zyada chaudai
            child: ConstrainedBox(
              // 720
              constraints: const BoxConstraints(maxWidth: 720),
              // list
              child: ListView(
                // faasla
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
                // hisse
                children: [
                  // zuban ki tafseel
                  Text(_descriptions[lang]!,
                      style: Theme.of(context)
                          .textTheme
                          .bodyLarge
                          ?.copyWith(color: HarfColors.textMuted, height: 1.4)),
                  // faasla
                  const SizedBox(height: 14),
                  // row
                  Row(
                    // hisse
                    children: [
                      // namoone ka dabba
                      Container(
                        // faasla
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                        // shakal
                        decoration: BoxDecoration(
                          // rang
                          color: HarfColors.surface,
                          // gol kone
                          borderRadius: BorderRadius.circular(10),
                          // border
                          border: Border.all(color: HarfColors.border),
                        ),
                        // namoona
                        child: Text(sample,
                            // right to left
                            textDirection: TextDirection.rtl,
                            // Arabic ya Urdu font
                            style: scriptStyle(lang == OcrLanguage.arabic ? 'arabic' : 'urdu',
                                size: 22, color: HarfColors.green)),
                      ),
                      // faasla
                      const SizedBox(width: 12),
                      // baaki jagah
                      Expanded(
                        // naya page kis book mein
                        child: Text('New pages go into "${book.title}" as page ${book.pageCount + 1}',
                            style: const TextStyle(color: HarfColors.textMuted, fontSize: 13)),
                      ),
                    ],
                  ),
                  // faasla
                  const SizedBox(height: 24),
                  // heading
                  const SectionLabel('Add a page'),
                  // dono cards ek oonchai
                  IntrinsicHeight(
                    // row
                    child: Row(
                      // poori oonchai
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      // hisse
                      children: [
                        // aadhi jagah
                        Expanded(
                          // camera card
                          child: _ActionCard(
                            // khaas (hara)
                            primary: true,
                            // icon
                            icon: Icons.photo_camera_outlined,
                            // title
                            title: 'Camera Scan',
                            // tafseel
                            subtitle: 'Photograph the page now',
                            // camera se scan
                            onTap: () => _scan(context, ImageSource.camera),
                          ),
                        ),
                        // faasla
                        const SizedBox(width: 12),
                        // aadhi jagah
                        Expanded(
                          // gallery card
                          child: _ActionCard(
                            // icon
                            icon: Icons.photo_library_outlined,
                            // title
                            title: 'Gallery Upload',
                            // tafseel
                            subtitle: 'Choose up to 5 photos',
                            // gallery se
                            onTap: () => _scan(context, ImageSource.gallery),
                          ),
                        ),
                      ],
                    ),
                  ),
                  // faasla
                  const SizedBox(height: 24),
                  // tips
                  const _ScanTips(),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

// --------------------------------------------------------------------------
// Widgets
// --------------------------------------------------------------------------

/// Icon in a small rounded tile; [filled] = pastel green with a dark icon.
// _IconTile: chhote dabbe mein icon
class _IconTile extends StatelessWidget {
  // constructor
  const _IconTile({required this.icon, this.filled = false, this.size = 44});

  // icon
  final IconData icon;
  // bhara hua?
  final bool filled;
  // size
  final double size;

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // dabba
    return Container(
      // chaudai
      width: size,
      // oonchai
      height: size,
      // shakal
      decoration: BoxDecoration(
        // hara ya gehra
        color: filled ? HarfColors.green : HarfColors.charcoal,
        // gol kone
        borderRadius: BorderRadius.circular(12),
        // border
        border: filled ? null : Border.all(color: HarfColors.border),
      ),
      // icon
      child: Icon(icon, size: size * 0.5, color: filled ? HarfColors.onGreen : HarfColors.greenDeep),
    );
  }
}

// ScriptCard: script chunne ka card
class ScriptCard extends StatelessWidget {
  // constructor
  const ScriptCard({
    super.key,
    required this.language,
    required this.sample,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  // zuban
  final OcrLanguage language;
  // namoona
  final String sample;
  // tafseel
  final String subtitle;
  // chuni hui?
  final bool selected;
  // tap
  final VoidCallback onTap;

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // kone
    final radius = BorderRadius.circular(14);
    // padding
    return Padding(
      // neeche faasla
      padding: const EdgeInsets.only(bottom: 10),
      // material
      child: Material(
        // chuni ho to halka hara
        color: selected ? HarfColors.green.withValues(alpha: 0.07) : HarfColors.surface,
        // shakal
        shape: RoundedRectangleBorder(
          // kone
          borderRadius: radius,
          // border
          side: BorderSide(color: selected ? HarfColors.greenDeep : HarfColors.border, width: selected ? 1.4 : 1),
        ),
        // kone kaatna
        clipBehavior: Clip.antiAlias,
        // tap
        child: InkWell(
          // tap
          onTap: onTap,
          // tap ka rang
          splashColor: HarfColors.green.withValues(alpha: 0.12),
          // padding
          child: Padding(
            // faasla
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            // row
            child: Row(
              // hisse
              children: [
                // baaki jagah
                Expanded(
                  // column
                  child: Column(
                    // bayein se
                    crossAxisAlignment: CrossAxisAlignment.start,
                    // hisse
                    children: [
                      // zuban ka naam
                      Text(language.label,
                          // style
                          style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: selected ? HarfColors.green : HarfColors.text)),
                      // tafseel
                      Text(subtitle, style: const TextStyle(color: HarfColors.textMuted, fontSize: 12.5)),
                    ],
                  ),
                ),
                // namoona
                Text(sample,
                    // right to left
                    textDirection: TextDirection.rtl,
                    // font
                    style: scriptStyle(language == OcrLanguage.arabic ? 'arabic' : 'urdu',
                        size: 22, color: selected ? HarfColors.text : HarfColors.textMuted)),
                // faasla
                const SizedBox(width: 12),
                // tick ya teer
                Icon(selected ? Icons.check_circle_rounded : Icons.chevron_right_rounded,
                    color: selected ? HarfColors.green : HarfColors.disabled),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Camera / Gallery choice. [primary] (the camera) has a filled green icon.
// _ActionCard: camera/gallery card
class _ActionCard extends StatelessWidget {
  // constructor
  const _ActionCard(
      {required this.icon, required this.title, required this.subtitle, required this.onTap, this.primary = false});

  // icon
  final IconData icon;
  // title
  final String title;
  // tafseel
  final String subtitle;
  // tap
  final VoidCallback onTap;
  // khaas?
  final bool primary;

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // material
    return Material(
      // rang
      color: primary ? HarfColors.surface : HarfColors.charcoal,
      // shakal
      shape: RoundedRectangleBorder(
        // kone
        borderRadius: BorderRadius.circular(14),
        // border
        side: BorderSide(color: primary ? HarfColors.greenDeep.withValues(alpha: 0.6) : HarfColors.border),
      ),
      // kone kaatna
      clipBehavior: Clip.antiAlias,
      // tap
      child: InkWell(
        // tap
        onTap: onTap,
        // tap ka rang
        splashColor: HarfColors.green.withValues(alpha: 0.12),
        // padding
        child: Padding(
          // faasla
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
          // column
          child: Column(
            // bayein se
            crossAxisAlignment: CrossAxisAlignment.start,
            // hisse
            children: [
              // icon
              _IconTile(icon: icon, filled: primary, size: 46),
              // faasla
              const SizedBox(height: 14),
              // title
              Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15.5)),
              // faasla
              const SizedBox(height: 2),
              // tafseel
              Text(subtitle, style: const TextStyle(color: HarfColors.textMuted, fontSize: 12.5)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Tips for a photo the OCR reads well - a compact, collapsible section.
// _ScanTips: achhi photo ke mashware
class _ScanTips extends StatelessWidget {
  // constructor
  const _ScanTips();

  // mashware
  static const _tips = [
    // roshni
    (Icons.wb_sunny_outlined, 'Use even lighting.'),
    // page seedha
    (Icons.straighten_rounded, 'Keep the page flat.'),
    // focus
    (Icons.center_focus_strong_outlined, 'Ensure the text is in focus.'),
  ];

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // A Material (not a coloured box) so the tile's tap ripple shows.
    // material
    return Material(
      // rang
      color: HarfColors.charcoal,
      // shakal
      shape: RoundedRectangleBorder(
        // kone
        borderRadius: BorderRadius.circular(14),
        // border
        side: const BorderSide(color: HarfColors.border),
      ),
      // kone kaatna
      clipBehavior: Clip.antiAlias,
      // theme
      child: Theme(
        // andar ki lakeer chhupana
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        // khulne wala hissa
        child: ExpansionTile(
          // icon
          leading: const Icon(Icons.lightbulb_outline_rounded, color: HarfColors.greenDeep, size: 20),
          // title
          title: const Text('Tips for a clearer scan',
              style: TextStyle(color: HarfColors.text, fontSize: 14.5, fontWeight: FontWeight.w600)),
          // khula icon rang
          iconColor: HarfColors.green,
          // band icon rang
          collapsedIconColor: HarfColors.textMuted,
          // faasla
          tilePadding: const EdgeInsets.symmetric(horizontal: 14),
          // andar faasla
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          // hisse
          children: [
            // har mashwara
            for (final (icon, text) in _tips)
              // padding
              Padding(
                // faasla
                padding: const EdgeInsets.only(bottom: 10),
                // row
                child: Row(
                  // hisse
                  children: [
                    // icon
                    Icon(icon, size: 18, color: HarfColors.greenDeep),
                    // faasla
                    const SizedBox(width: 12),
                    // text
                    Expanded(
                        child: Text(text, style: const TextStyle(color: HarfColors.textMuted, fontSize: 13.5))),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
