// main.dart
//
// HarfScan - Bilingual (Urdu & Arabic) OCR Scanner for historical books.
//
// Pages:
//   1. LoginScreen          - sign in / create account (stays signed in)
//   2. HomeScreen           - welcome, Camera Scan / Gallery Upload, my books
//   3. SelectTextScreen     - drag from the first word to the last word
//   4. BookWorkspaceScreen  - the book's pages, review highlights, export
//   +  SettingsScreen       - script, how it works, server, review, account
//
// Books are saved on the phone per user (book_session.dart) and the app
// reopens where the user left off.

// Flutter widgets
import 'package:flutter/material.dart';

// settings
import 'app_settings.dart';
// login
import 'auth_service.dart';
// books
import 'book_session.dart';
// home screen
import 'home_screen.dart';
// login screen
import 'login_screen.dart';
// theme
import 'theme.dart';

// app yahan se shuru hoti hai
Future<void> main() async {
  // Flutter tayyar karna
  WidgetsFlutterBinding.ensureInitialized();
  // settings load
  final settings = await AppSettings.load();
  // login ki maloomat load
  final auth = await AuthService.load();
  // app chalana
  runApp(HarfScanApp(settings: settings, auth: auth));
}

// HarfScanApp: poori app
class HarfScanApp extends StatelessWidget {
  // constructor
  const HarfScanApp({super.key, required this.settings, required this.auth});

  // settings
  final AppSettings settings;
  // login
  final AuthService auth;

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // Material app
    return MaterialApp(
      // app ka naam
      title: 'HarfScan',
      // debug wala nishaan band
      debugShowCheckedModeBanner: false,
      // app ka theme
      theme: buildHarfTheme(),
      // pehli screen: login ya home
      home: _AuthGate(settings: settings, auth: auth),
    );
  }
}

/// Login page when signed out; the user's library and home page when
/// signed in.
// _AuthGate: login ho to home, warna login screen
class _AuthGate extends StatefulWidget {
  // constructor
  const _AuthGate({required this.settings, required this.auth});

  // settings
  final AppSettings settings;
  // login
  final AuthService auth;

  // state
  @override
  // state banana
  State<_AuthGate> createState() => _AuthGateState();
}

// gate ki state
class _AuthGateState extends State<_AuthGate> {
  // user ki library
  BookLibrary? _library;
  // library khul rahi hai
  Future<BookLibrary>? _opening;
  // app background/band hone ko sunna
  late final AppLifecycleListener _lifecycle = AppLifecycleListener(
    // Write pending changes before Android may stop the app.
    // background mein jaate waqt save
    onPause: () => _library?.flush(),
    // band hote waqt save
    onDetach: () => _library?.flush(),
  );

  // shuru
  @override
  // initState
  void initState() {
    // parent
    super.initState();
    // listener shuru
    _lifecycle; // start listening
    // user badle to batana
    widget.auth.addListener(_userChanged);
    // abhi ka user dekhna
    _userChanged(rebuild: false);
  }

  // band karte waqt
  @override
  // dispose
  void dispose() {
    // listener hatana
    widget.auth.removeListener(_userChanged);
    // lifecycle khatam
    _lifecycle.dispose();
    // library khatam
    _library?.dispose();
    // parent
    super.dispose();
  }

  // user badla (sign in/out)
  void _userChanged({bool rebuild = true}) {
    // abhi ka user
    final user = widget.auth.user;
    // kuch nahi badla
    if (user?.id == _library?.userId && (user == null) == (_library == null)) return;
    // purani library save
    _library?.flush();
    // khatam
    _library?.dispose();
    // hatana
    _library = null;
    // naye user ki library kholna
    _opening = user == null ? null : BookLibrary.open(user.id);
    // screen update
    if (rebuild) setState(() {});
  }

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // library khul rahi?
    final opening = _opening;
    // koi user nahi = login screen
    if (opening == null) return LoginScreen(auth: widget.auth);
    // library ka intezar
    return FutureBuilder<BookLibrary>(
      // future
      future: opening,
      // jab mile
      builder: (context, snap) {
        // ghalti
        if (snap.hasError) {
          // error message
          return Scaffold(body: Center(child: Text('Could not open your books: ${snap.error}')));
        }
        // library
        final library = snap.data;
        // abhi load ho rahi
        if (library == null) {
          // loading screen
          return const Scaffold(
            body: HarfBackground(child: Center(child: CircularProgressIndicator(color: HarfColors.gold))),
          );
        }
        // library rakhna
        _library = library;
        // home screen
        return HomeScreen(library: library, settings: widget.settings, auth: widget.auth);
      },
    );
  }
}
