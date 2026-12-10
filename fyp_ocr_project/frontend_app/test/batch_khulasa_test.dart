// Several pages from the gallery (batch_scan_screen.dart) and the Khulasa
// made only on demand and saved (book_actions.dart).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend_app/api_service.dart';
import 'package:frontend_app/app_settings.dart';
import 'package:frontend_app/batch_scan_screen.dart';
import 'package:frontend_app/book_actions.dart';
import 'package:frontend_app/book_session.dart';
import 'package:frontend_app/book_workspace_screen.dart';
import 'package:frontend_app/page_review_screen.dart';
import 'package:frontend_app/select_text_screen.dart';
import 'package:frontend_app/theme.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

// Through JSON, so the maps have the types the server's answer has.
OcrResult _page(String text) => OcrResult.fromJson(jsonDecode(jsonEncode({
      'image': {'width': 1000, 'height': 1500},
      'rotation': 0,
      'ai_correction': 'model',
      'markdown': '$text\n',
      'blocks': [
        {
          'id': 0,
          'type': 'Text',
          'bbox': [100, 100, 900, 150],
          'columns': 1,
          'language': 'urdu',
          'text': text,
          'rows': [
            {
              'bbox': [100, 100, 900, 150],
              'is_bullet': false,
              'text': text,
              'cells': [
                {
                  'bbox': [100, 100, 900, 150],
                  'column': 0,
                  'text': text,
                  'language': 'urdu',
                  'engine': 'x',
                  'confidence': 99.0,
                  'candidates': {},
                }
              ],
            }
          ],
        },
      ],
      'formatted_text': text,
    })) as Map<String, dynamic>);

/// Counts the requests per path; /summarize answers with a fixed Khulasa.
class _Server {
  final calls = <String, int>{};
  int get summaries => calls['/api/v1/summarize'] ?? 0;

  late final api = ApiService(
    baseUrl: 'http://test',
    client: MockClient((req) async {
      calls.update(req.url.path, (n) => n + 1, ifAbsent: () => 1);
      if (req.url.path == '/api/v1/summarize') {
        return http.Response.bytes(utf8.encode(jsonEncode({'summary': '- نکتہ $summaries'})), 200,
            headers: {'content-type': 'application/json; charset=utf-8'});
      }
      return http.Response('{}', 404);
    }),
  );
}

void main() {
  setUpAll(() => harfUseGoogleFonts = false);
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('harf_batch'));
  tearDown(() => dir.deleteSync(recursive: true));

  File photo(String name, [String bytes = '']) =>
      File('${dir.path}/$name.jpg')..writeAsStringSync(bytes.isEmpty ? name : bytes);

  test('Gallery: none, one photo (single flow) or several (batch, at most 5)', () {
    expect(galleryRoute(<String>[]).$1, GalleryRoute.none);
    expect(galleryRoute(['a']).$1, GalleryRoute.single);
    expect(galleryRoute(['a']).$2, ['a']);
    expect(galleryRoute(['a', 'b']).$1, GalleryRoute.batch);
    final (route, files) = galleryRoute(['1', '2', '3', '4', '5', '6', '7']);
    expect(route, GalleryRoute.batch);
    expect(files, ['1', '2', '3', '4', '5']); // the first five
  });

  test('Pages are read one at a time, in list order; a failure does not stop the others', () async {
    final order = <String>[];
    var busy = false;
    final scanner = BatchScanner([photo('a'), photo('b'), photo('c')], read: (f) async {
      expect(busy, isFalse, reason: 'two pages read at once');
      busy = true;
      final name = f.uri.pathSegments.last;
      order.add(name);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      busy = false;
      if (name == 'b.jpg' && order.length < 4) throw ApiException('Quota used up for today');
      return _page(name);
    });
    scanner.reorder(2, 0); // c, a, b
    await scanner.start();

    expect(order, ['c.jpg', 'a.jpg', 'b.jpg']);
    expect(scanner.items.map((i) => i.status), [BatchStatus.done, BatchStatus.done, BatchStatus.failed]);
    expect(scanner.items.last.error, 'Quota used up for today'); // the server's message
    expect(scanner.doneCount, 2);
    expect(order.length, 3); // never retried by itself

    await scanner.retry(scanner.items.last); // the user taps "Try again"
    expect(order, ['c.jpg', 'a.jpg', 'b.jpg', 'b.jpg']);
    expect(scanner.items.last.status, BatchStatus.done);

    final book = BookSession(title: 'Kitab');
    scanner.addTo(book);
    expect(book.pages.map((p) => p.imagePath.split(Platform.pathSeparator).last.split('/').last),
        ['c.jpg', 'a.jpg', 'b.jpg']); // added in list order
    expect(book.pages.map((p) => p.number), [1, 2, 3]);
    expect(book.pages.every((p) => p.khulasa == null), isTrue); // no Khulasa made
  });

  test('Cancel: pages not sent yet are not sent', () async {
    final sent = <String>[];
    late BatchScanner scanner;
    scanner = BatchScanner([photo('a'), photo('b'), photo('c')], read: (f) async {
      sent.add(f.uri.pathSegments.last);
      scanner.cancel(); // while the first page is being read
      return _page('x');
    });
    await scanner.start();
    expect(sent, ['a.jpg']);
    expect(scanner.items.map((i) => i.status), [BatchStatus.done, BatchStatus.waiting, BatchStatus.waiting]);
  });

  test('The same photo twice is read only once', () async {
    final scanner = BatchScanner([photo('a', 'same'), photo('b', 'other'), photo('c', 'same')], read: (_) async => _page('x'));
    expect(await scanner.removeDuplicates(), 1);
    expect(scanner.items.map((i) => i.image.uri.pathSegments.last), ['a.jpg', 'b.jpg']);
  });

  testWidgets('Khulasa: made on tap, saved, reused without the server, made again after an edit',
      (tester) async {
    final server = _Server();
    final book = BookSession(title: 'Kitab');
    final page = book.addPage(_page('پہلی سطر'), '');
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showPageKhulasa(context, server.api, book, page, page.text),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    expect(server.summaries, 0);

    Future<void> open() async {
      await tester.runAsync(() async {
        await tester.tap(find.text('open'));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
    }

    Future<void> close() async {
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
    }

    await open();
    expect(server.summaries, 1);
    expect(find.text('Make again'), findsOneWidget);
    expect(page.khulasa?.summary, '- نکتہ 1');
    await close();

    await open(); // the saved one, no request
    expect(server.summaries, 1);
    await close();

    // Saved with the book (library JSON).
    final back = BookSession.fromJson(jsonDecode(jsonEncode(book.toJson())) as Map<String, dynamic>);
    expect(back.pages.single.khulasa?.isFor(page.text), isTrue);

    book.editPage(page, 'نئی سطر\n'); // edited after the Khulasa was made
    await open();
    expect(server.summaries, 2);

    await tester.runAsync(() async {
      await tester.tap(find.text('Make again'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(server.summaries, 3);
    await close();
  });

  testWidgets('Batch screen: extract, see the counter, add the pages to the book', (tester) async {
    SharedPreferences.setMockInitialValues({'server_url': 'http://127.0.0.1:9'});
    late AppSettings settings;
    final files = [
      for (final (i, shade) in [(1, 10), (2, 200)])
        File('${dir.path}/p$i.jpg')
          ..writeAsBytesSync(img.encodeJpg(img.fill(img.Image(width: 40, height: 60), color: img.ColorRgb8(shade, shade, shade)))),
    ];
    await tester.runAsync(() async => settings = await AppSettings.load());
    final book = BookSession(title: 'Kitab');
    final read = Completer<void>();
    // In real async: the duplicate check reads the files when the screen opens.
    await tester.runAsync(() => tester.pumpWidget(MaterialApp(
      home: BatchScanScreen(
        images: files,
        session: book,
        settings: settings,
        read: (f) async {
          await read.future;
          return _page(f.uri.pathSegments.last);
        },
      ),
    )));
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100))); // duplicate check
      await tester.pump();
    }
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNotNull);
    expect(find.text('Page 1'), findsOneWidget);
    expect(find.text('Page 2'), findsOneWidget);

    await tester.tap(find.text('Extract text from 2 pages'));
    await tester.pump();
    expect(find.text('Reading...'), findsOneWidget); // only one at a time
    expect(find.text('Waiting'), findsOneWidget);
    expect(find.text('0 of 2 done  ·  keep the app open'), findsOneWidget);

    read.complete();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(find.text('2 of 2 done'), findsOneWidget);
    await tester.tap(find.text('Add 2 pages to Kitab'));
    await tester.pump();
    expect(book.pageCount, 2);
    expect(book.pages.first.imagePath, files.first.path);
  });

  testWidgets('No Khulasa is asked for when pages are added or a page / book is opened', (tester) async {
    final server = _Server();
    SharedPreferences.setMockInitialValues({'server_url': 'http://127.0.0.1:9'});
    late AppSettings settings;
    await tester.runAsync(() async => settings = await AppSettings.load());
    settings.apiForTest = server.api;

    final book = BookSession(title: 'Kitab');
    await tester.runAsync(() => BatchScanner([photo('a'), photo('b')], read: (_) async => _page('متن')).start());
    book.addPage(_page('پہلا صفحہ'), '');
    book.addPage(_page('دوسرا صفحہ'), '');

    await tester.pumpWidget(MaterialApp(home: BookWorkspaceScreen(session: book, settings: settings)));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(MaterialApp(home: PageReviewScreen(session: book, settings: settings)));
    await tester.pump(const Duration(seconds: 1));
    expect(server.summaries, 0);
    expect(server.calls.keys.where((p) => p.contains('summar')), isEmpty);
  });
}
