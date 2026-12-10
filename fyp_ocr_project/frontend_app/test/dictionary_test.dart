import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend_app/api_service.dart';
import 'package:frontend_app/app_settings.dart';
import 'package:frontend_app/book_session.dart';
import 'package:frontend_app/dictionary.dart';
import 'package:frontend_app/theme.dart';
import 'package:frontend_app/page_review_screen.dart';
import 'package:frontend_app/word_meaning.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Sorted by key (code points: ف < ل < ک), like tools/build_dictionary.py writes it.
const _tsv = 'الفرقان\tq\tٱلْفُرْقَانَ\tthe Criterion\n'
    'اللہ\tq\tاللَّهِ\t(of) Allah\n'
    'اللہ\ta\tاللّٰه\tGod, Allah\n'
    'الکتاب\ta\tالْكِتَاب\t(form of كِتَاب) book\n'
    'کتاب\ta\tكِتَاب\tbook; letter\n'
    'کتاب\tu\tکتاب\tbook\n';

void main() {
  setUpAll(() => harfUseGoogleFonts = false);
  final dict = OfflineDictionary.fromTsv(_tsv);

  test('exact word, with harakat and other letter shapes', () {
    final r = dict.lookup('اللّٰهِ');
    expect(r.found, isTrue);
    expect(r.foundAs, isNull);
    expect([for (final e in r.entries) e.source], [DictionarySource.quran, DictionarySource.arabic]);
    expect(dict.lookup('كِتَابٌ').entries.first.meanings, ['book', 'letter']);
  });

  test('punctuation and ayah marks around the word are left out', () {
    expect(dict.lookup('(کتاب)،').found, isTrue);
    expect(dict.lookup('ٱلْفُرْقَانَ ۗ').found, isTrue);
  });

  test('prefixes and endings: و + ال, ب, pronoun endings', () {
    final r = dict.lookup('وَالْفُرْقَانَ');
    expect(r.found, isTrue);
    expect(r.foundAs, 'ٱلْفُرْقَانَ');
    expect(dict.lookup('بِالْكِتَابِ').found, isTrue);
    expect(dict.lookup('كِتَابُهُمْ').entries.first.word, 'كِتَاب');
  });

  test('a word that is not there', () {
    final r = dict.lookup('زززز');
    expect(r.found, isFalse);
    expect(dict.lookup('').found, isFalse);
    expect(dict.lookup('۝').found, isFalse);
  });

  test('the dictionary shipped with the app', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final real = await OfflineDictionary.load();
    expect(real.size, greaterThan(100000));
    expect(real.lookup('اللّٰهِ').found, isTrue);
    expect(real.lookup('الْفُرْقَانَ').entries.first.source, DictionarySource.quran);
    expect(real.lookup('عَذَابٌ').found, isTrue);
    expect(real.lookup('کتاب').entries.map((e) => e.source), contains(DictionarySource.urdu));
    expect(real.lookup('حلال').found, isTrue);
  });

  testWidgets('tapping a word opens its meaning', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TappableLine('یہ کتاب ہے',
              style: const TextStyle(fontSize: 18),
              onWord: (w) => showWordMeaning(context, w, dictionary: dict)),
        ),
      ),
    ));
    await tester.tapOnText(find.textRange.ofSubstring('کتاب'));
    await tester.pumpAndSettle();
    expect(find.text('Wiktionary · Urdu'), findsOneWidget);
    expect(find.text('•  book'), findsWidgets);
    Navigator.of(tester.element(find.text('Wiktionary · Urdu'))).pop();
    await tester.pumpAndSettle();
    await tester.tapOnText(find.textRange.ofSubstring('ہے'));
    await tester.pumpAndSettle();
    expect(find.text('Maani nahi mila'), findsOneWidget);
  });

  testWidgets('review screen: book icon, then a tapped word shows its meaning', (tester) async {
    SharedPreferences.setMockInitialValues({'server_url': 'http://127.0.0.1:9'});
    late AppSettings settings;
    await tester.runAsync(() async => settings = await AppSettings.load());
    final empty = OcrResult.fromJson({
      'request_id': 'r', 'image': {'width': 1, 'height': 1}, 'rotation': 0, 'skew_angle': 0,
      'layout_engine': 'gemini', 'ai_correction': 'x', 'formatted_text': '', 'processing_ms': 1,
      'blocks': <dynamic>[],
    });
    final book = BookSession(title: 'B');
    book.editPage(book.addPage(empty, ''), 'یہ اچھی کتاب ہے');
    await tester.pumpWidget(MaterialApp(home: PageReviewScreen(session: book, settings: settings)));
    expect(find.byType(TappableLine), findsNothing);
    await tester.tap(find.byTooltip('Word meanings (tap a word)'));
    await tester.pump();
    expect(find.text('Tap a word to see its meaning'), findsOneWidget);
    await tester.tapOnText(find.textRange.ofSubstring('کتاب'));
    await tester.pump();
    expect(find.byType(BottomSheet), findsOneWidget);
    // The dictionary is read from the app's assets (real I/O).
    for (var i = 0; i < 30 && find.text('Quran word by word').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    final shown = [
      for (final t in tester.widgetList<Text>(
          find.descendant(of: find.byType(BottomSheet), matching: find.byType(Text))))
        t.data ?? t.textSpan?.toPlainText()
    ];
    // Quran meanings come first (the Urdu one is further down the panel).
    expect(shown, containsAll(['کتاب', 'Quran word by word', '•  (the) Book']), reason: '$shown');
  });
}
