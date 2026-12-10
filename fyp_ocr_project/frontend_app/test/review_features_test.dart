// The page review (edits) and the Khulasa: edits round-trip and reach every
// export, and the summary request is shaped like the backend expects
// (backend_api/main.py).

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:frontend_app/api_service.dart';
import 'package:frontend_app/book_session.dart';
import 'package:frontend_app/export_service.dart';
import 'package:frontend_app/page_markdown.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Through JSON, so the maps have the types the server's answer has.
OcrResult _corrected() => OcrResult.fromJson(jsonDecode(jsonEncode({
      'image': {'width': 1000, 'height': 1500},
      'rotation': 0,
      'ai_correction': 'gemini-3.6-flash',
      'markdown': '## عنوان\n\nپہلی سطر  \nدوسری سطر\n',
      'blocks': [
        for (final (type, text, y) in [('Title', 'عنوان', 100), ('Text', 'پہلی سطر', 200), ('Text', 'دوسری سطر', 260)])
          {
            'id': 0,
            'type': type,
            'bbox': [100, y, 900, y + 50],
            'columns': 1,
            'language': 'urdu',
            'text': text,
            'rows': [
              {
                'bbox': [100, y, 900, y + 50],
                'is_bullet': false,
                'text': text,
                'cells': [
                  {
                    'bbox': [100, y, 900, y + 50],
                    'column': 0,
                    'text': text,
                    'language': 'urdu',
                    'engine': 'Gemini',
                    'confidence': 99.0,
                    'candidates': {},
                  }
                ],
              }
            ],
          },
      ],
      'formatted_text': 'عنوان\n\nپہلی سطر\nدوسری سطر',
    })) as Map<String, dynamic>);

void main() {
  test('Edited text keeps the book line breaks and comes back unchanged', () {
    const md = '## عنوان\n\nپہلی سطر  \nدوسری سطر\n\n- نکتہ\n- دوسرا نکتہ\n';
    final editable = markdownToEditable(md);
    expect(editable, '## عنوان\n\nپہلی سطر\nدوسری سطر\n\n- نکتہ\n- دوسرا نکتہ');
    expect(editableToMarkdown(editable), md);
    expect(editableToMarkdown('  \n\n'), '');
  });

  test('An edit is what the page shows, copies and exports, and is saved', () {
    final book = BookSession(title: 'کتاب');
    final page = book.addPage(_corrected(), '/photo.jpg');
    expect(page.isEdited, isFalse);
    expect(page.markdown, displayMarkdown(_corrected())); // built from the corrected blocks

    book.editPage(page, '## عنوان\n\nدرست سطر\n');
    expect(page.text, 'عنوان\n\nدرست سطر');
    expect(ExportPage.of(page).blocks.map((b) => b.type), ['Title', 'Text']);

    final back = BookSession.fromJson(jsonDecode(jsonEncode(book.toJson())) as Map<String, dynamic>);
    expect(back.pages.single.editedMarkdown, '## عنوان\n\nدرست سطر\n');

    book.editPage(page, null);
    expect(page.text, _corrected().currentText());
  });

  test('Printed lines of a page: the same text as everywhere else, one per line', () {
    final page = BookSession().addPage(_corrected(), '/photo.jpg');
    expect(printedLines(page.markdown), ['عنوان', 'پہلی سطر', 'دوسری سطر']);
    page.editedMarkdown = '## عنوان\n\nپہلی سطر  \nنئی سطر\n';
    expect(printedLines(page.markdown), ['عنوان', 'پہلی سطر', 'نئی سطر']);
  });

  test('Khulasa request matches the backend', () async {
    String? sentJson;
    final client = MockClient((request) async {
      expect(request.url.path, '/api/v1/summarize');
      sentJson = request.body;
      return http.Response(jsonEncode({'summary': '- خلاصہ'}), 200,
          headers: {'content-type': 'application/json; charset=utf-8'});
    });
    final api = ApiService(baseUrl: 'http://pc:8000', client: client);
    expect(await api.summarize('اردو متن'), '- خلاصہ');
    expect(jsonDecode(sentJson!), {'text': 'اردو متن'});
  });

  test('A failed summary gives the server message', () async {
    final api = ApiService(
        baseUrl: 'http://pc:8000',
        client: MockClient((_) async => http.Response(
            jsonEncode({'detail': 'Summary is not available (no GEMINI_API_KEY)'}), 503)));
    expect(
        () => api.summarize('متن'),
        throwsA(isA<ApiException>()
            .having((e) => e.message, 'message', contains('not available'))
            .having((e) => e.statusCode, 'statusCode', 503)));
  });
}
