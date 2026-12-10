import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend_app/api_service.dart';
import 'package:frontend_app/app_settings.dart';
import 'package:frontend_app/book_search.dart';
import 'package:frontend_app/book_session.dart';
import 'package:frontend_app/search_screen.dart';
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

final _empty = OcrResult.fromJson({
  'request_id': 'r1',
  'image': {'width': 100, 'height': 200},
  'rotation': 0,
  'skew_angle': 0,
  'layout_engine': 'gemini',
  'ai_correction': 'gemini',
  'formatted_text': '',
  'processing_ms': 1,
  'blocks': <dynamic>[],
});

/// A book whose pages have the given text (as the user's saved edit).
BookSession _book(String title, List<String> pages) {
  final book = BookSession(title: title);
  for (final text in pages) {
    book.editPage(book.addPage(_empty, ''), text);
  }
  return book;
}

void main() {
  setUpAll(() => harfUseGoogleFonts = false);

  group('normalizeForSearch', () {
    test('harakat and Quranic marks are left out', () {
      expect(normalizeForSearch('بِسْمِ اللّٰهِ الرَّحْمٰنِ'), normalizeForSearch('بسم الله الرحمن'));
      expect(normalizeForSearch('عَذَابٌ شَدِيْدٌ ۭ'), 'عذاب شدید');
    });

    test('shapes of alif, ye, he and kaf are one letter', () {
      expect(normalizeForSearch('أإآٱا'), 'ااااا');
      expect(normalizeForSearch('يىیے'), 'یییی');
      expect(normalizeForSearch('ہهةۃ'), 'ہہہہ');
      expect(normalizeForSearch('كک'), 'کک');
      expect(normalizeForSearch('كِتَابٌ'), normalizeForSearch('کتاب'));
    });

    test('Arabic and Urdu digits, spaces and tatweel', () {
      expect(normalizeForSearch('آیت ٤ اور ۵'), 'ایت 4 اور 5');
      expect(normalizeForSearch('  ایک   دو  '), 'ایک دو');
      expect(normalizeForSearch('بـــسم'), 'بسم');
    });
  });

  group('NormalizedText.find', () {
    test('finds a word written with harakat and returns it with its marks', () {
      const line = 'اِنَّ اللّٰهَ لَا يَخْفٰى عَلَيْهِ';
      final ranges = NormalizedText.of(line).find(normalizeForSearch('اللہ'));
      expect(ranges, hasLength(1));
      final (s, e) = ranges.single;
      expect(line.substring(s, e), 'اللّٰهَ');
    });

    test('finds every occurrence and a phrase', () {
      const line = 'هُوَ الَّذِيْ اَنْزَلَ هُوَ الْعَزِيْزُ';
      expect(NormalizedText.of(line).find(normalizeForSearch('ھو')), hasLength(2));
      expect(NormalizedText.of(line).find(normalizeForSearch('الذی انزل')), hasLength(1));
    });

    test('nothing for a word that is not there', () {
      expect(NormalizedText.of('اردو ادب').find(normalizeForSearch('کتاب')), isEmpty);
    });
  });

  group('searchBooks', () {
    test('page header is just "Page N"', () {
      final book = _book('B', ['ایک', 'دو']);
      expect(book.pages.last.header, 'Page 2');
      expect(book.masterText, 'Page 1\nایک\n\nPage 2\nدو');
    });

    final quran = _book('Quran', ['بِسْمِ اللّٰهِ\nاِنَّ اللّٰهَ عَزِيْزٌ', 'هُوَ الْعَزِيْزُ الْحَكِيْمُ']);
    final urdu = _book('Urdu Book', ['اللہ بے پناہ طاقت کا مالک ہے', 'یہ کتاب']);

    test('every line of every book, with book and page', () {
      final hits = searchBooks([quran, urdu], 'اللہ');
      expect([for (final h in hits) '${h.book.title} ${h.page.number} ${h.lineIndex}'],
          ['Quran 1 0', 'Quran 1 1', 'Urdu Book 1 0']);
    });

    test('Arabic shapes found from an Urdu query', () {
      final hits = searchBooks([quran, urdu], 'عزیز');
      expect([for (final h in hits) h.page.number], [1, 2]);
    });

    test('too short a query finds nothing', () {
      expect(searchBooks([quran], 'ا'), isEmpty);
      expect(searchBooks([quran], ' َ '), isEmpty);
    });
  });

  test('snippet keeps the match and marks the cut', () {
    final line = '${List.filled(30, 'لفظ').join(' ')} اللہ ${List.filled(30, 'لفظ').join(' ')}';
    final ranges = NormalizedText.of(line).find(normalizeForSearch('اللہ'));
    final (text, moved) = snippet(line, ranges, width: 40);
    expect(text.startsWith('… '), isTrue);
    expect(text.endsWith(' …'), isTrue);
    final (s, e) = moved.single;
    expect(text.substring(s, e), 'اللہ');
  });

  testWidgets('result page highlights every match', (tester) async {
    final book = _book('B', ['اللہ ایک ہے اور اللّٰهُ رحیم ہے']);
    final hit = searchBooks([book], 'اللہ').single;
    final span = highlightSpan(hit.line, hit.ranges, const TextStyle());
    final marked = span.children!
        .whereType<TextSpan>()
        .where((s) => s.style?.backgroundColor != null)
        .map((s) => s.text)
        .toList();
    expect(marked, ['اللہ', 'اللّٰهُ']);
  });

  testWidgets('search screen: type, see the result, open the page', (tester) async {
    PathProviderPlatform.instance = _FakePaths(Directory.systemTemp.createTempSync('harf_search').path);
    SharedPreferences.setMockInitialValues({'server_url': 'http://127.0.0.1:9'});
    late BookLibrary library;
    late AppSettings settings;
    await tester.runAsync(() async {
      settings = await AppSettings.load();
      library = await BookLibrary.open('u1');
    });
    final book = library.active..rename('Tafseer');
    book.editPage(book.addPage(_empty, ''), 'پہلا صفحہ');
    book.editPage(book.addPage(_empty, ''), 'اِنَّ اللّٰهَ عَزِيْزٌ\nاللہ بے پناہ طاقت کا مالک ہے');

    await tester.pumpWidget(MaterialApp(home: SearchScreen(library: library, settings: settings)));
    expect(find.textContaining('Type at least'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'اللہ');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('2 lines on 1 page'), findsOneWidget);
    expect(find.text('Tafseer  ·  Page 2'), findsNWidgets(2));

    await tester.tap(find.text('Tafseer  ·  Page 2').first);
    await tester.pumpAndSettle();
    expect(find.text('Page 2  ·  Tafseer'), findsOneWidget);
    expect(find.text('"اللہ" found 2 times on this page'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'کتاب');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Not found in any book'), findsOneWidget);
    await tester.runAsync(() => library.flush());
  });
}
