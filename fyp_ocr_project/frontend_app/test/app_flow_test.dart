import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend_app/app_settings.dart';
import 'package:frontend_app/auth_service.dart';
import 'package:frontend_app/main.dart';
import 'package:frontend_app/settings_screen.dart';
import 'package:frontend_app/theme.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePaths extends Fake with MockPlatformInterfaceMixin implements PathProviderPlatform {
  _FakePaths(this.dir);
  final String dir;

  @override
  Future<String?> getApplicationDocumentsPath() async => dir;
}

/// Lets real file I/O run (the library is read and written with dart:io)
/// and pumps frames until [finder] finds something.
Future<void> pumpUntil(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 40 && finder.evaluate().isEmpty; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUpAll(() => harfUseGoogleFonts = false);

  testWidgets('Create account -> home -> new book -> settings -> sign out', (tester) async {
    final docs = Directory.systemTemp.createTempSync('harfscan_test');
    PathProviderPlatform.instance = _FakePaths(docs.path);
    SharedPreferences.setMockInitialValues({'server_url': 'http://127.0.0.1:9'});

    late AppSettings settings;
    late AuthService auth;
    await tester.runAsync(() async {
      settings = await AppSettings.load();
      auth = await AuthService.load();
    });
    await tester.pumpWidget(HarfScanApp(settings: settings, auth: auth));
    await tester.pump(const Duration(seconds: 2));

    // 1. Login page.
    expect(find.text('Sign in to continue'), findsOneWidget);
    await tester.tap(find.text('New to HarfScan? Create an account'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.widgetWithText(TextFormField, 'Full name'), 'Ayan Atiq');
    await tester.enterText(find.widgetWithText(TextFormField, 'Email'), 'ayan@example.com');
    await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'secret12');
    await tester.enterText(find.widgetWithText(TextFormField, 'Confirm password'), 'secret12');
    await tester.runAsync(() async {
      await tester.tap(find.text('Create account'));
      await Future<void>.delayed(const Duration(seconds: 2)); // hashing + opening the library
    });
    await tester.pump(const Duration(seconds: 3));

    // 2. Home page: hero, empty library, scripts.
    await pumpUntil(tester, find.text('Every page has a story.'));
    await tester.pump(const Duration(seconds: 1)); // fade-in
    expect(find.text('Scan a Page'), findsOneWidget);
    expect(find.byIcon(Icons.settings), findsNothing); // no settings gear in the header
    expect(find.byType(ServerStatusDot), findsNothing); // the status dot is in Settings
    expect(find.text('Your library is empty'), findsOneWidget); // no page scanned yet
    expect(find.text('Create Your First Book'), findsOneWidget);
    expect(find.text('Recent Scans'), findsNothing); // library and history are in the menu only
    // Scripts are on the home page; Camera / Gallery only after choosing one.
    expect(find.text('Camera Scan'), findsNothing);
    await tester.scrollUntilVisible(find.text('Arabic'), 200);
    await tester.ensureVisible(find.text('Arabic'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Arabic'));
    await pumpUntil(tester, find.text('Camera Scan'));
    expect(find.text('Arabic Script'), findsOneWidget);
    expect(find.text('Gallery Upload'), findsOneWidget);
    expect(find.text('Keep the page flat.'), findsNothing); // tips are collapsed
    await tester.ensureVisible(find.text('Tips for a clearer scan'));
    await tester.tap(find.text('Tips for a clearer scan'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Keep the page flat.'), findsOneWidget);
    expect(settings.language.apiValue, 'arabic');
    await tester.pageBack();
    await pumpUntil(tester, find.text('Every page has a story.'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget); // Arabic is now the chosen script

    Future<void> openMenu(String item) async {
      await tester.tap(find.byTooltip('Menu'));
      await pumpUntil(tester, find.text('Help & Feedback'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text(item).last);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100)); // drawer closes, page opens
      }
    }

    // Menu: scan history and favourites are empty.
    await openMenu('Scan History');
    await pumpUntil(tester, find.text('No scans yet'));
    expect(find.text('Scan a Page'), findsOneWidget);
    await tester.pageBack();
    await pumpUntil(tester, find.text('Every page has a story.'));
    await tester.pump(const Duration(milliseconds: 500));
    await openMenu('Favorites');
    await pumpUntil(tester, find.text('No favourites yet'));
    await tester.pageBack();
    await pumpUntil(tester, find.text('Every page has a story.'));
    await tester.pump(const Duration(milliseconds: 500));

    // My Library: the books, a new book, a favourite.
    await openMenu('My Library');
    await pumpUntil(tester, find.text('New book'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('My First Book'), findsOneWidget);
    await tester.tap(find.text('New book'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.enterText(find.byType(TextField).last, 'Qawaid');
    await tester.runAsync(() async {
      await tester.tap(find.text('Save'));
      await Future<void>.delayed(const Duration(milliseconds: 800));
    });
    await pumpUntil(tester, find.text('"Qawaid" created - new scans go into it'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Qawaid'), findsOneWidget);
    expect(find.text('2 books'), findsOneWidget);
    expect(Directory('${docs.path}/books/${auth.user!.id}').listSync().length, 2); // saved on "disk"
    await tester.tap(find.byTooltip('Add to favourites').first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byTooltip('Remove from favourites'), findsOneWidget);
    await tester.pageBack();
    await pumpUntil(tester, find.text('CONTINUE READING'));
    await tester.pump(const Duration(milliseconds: 500));
    await openMenu('Favorites');
    await pumpUntil(tester, find.byTooltip('Remove from favourites'));
    await tester.pageBack();
    await pumpUntil(tester, find.text('Every page has a story.'));
    await tester.pump(const Duration(milliseconds: 500));

    // 3. Settings (from the menu): default script, storage, account; no API name.
    await openMenu('Settings');
    await pumpUntil(tester, find.text('SCANNING'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100)); // transition done
    }
    expect(find.text('Default script'), findsOneWidget);
    await tester.tap(find.text('Urdu').last);
    await tester.pump(const Duration(milliseconds: 300));
    expect(settings.language.apiValue, 'urdu'); // the default script is saved
    expect(find.textContaining('UTRNet'), findsNothing);
    expect(find.byType(ServerStatusDot), findsOneWidget);
    expect(find.textContaining('Gemini'), findsNothing);
    await tester.scrollUntilVisible(find.text('2 books  ·  0 pages'), 300, scrollable: find.byType(Scrollable).first);
    await tester.scrollUntilVisible(find.text('Sign out'), 300, scrollable: find.byType(Scrollable).first);
    await tester.runAsync(() async {
      await tester.tap(find.text('Sign out'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100)); // settings closes
    }
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 600));
    });
    await pumpUntil(tester, find.text('Sign in to continue'));
    expect(find.text('Sign in to continue'), findsOneWidget);
    await tester.pumpWidget(const SizedBox()); // stop the home page animations
    await tester.pump(const Duration(seconds: 10)); // let snack bar timers finish
  });
}
