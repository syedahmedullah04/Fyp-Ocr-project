// A page wider than the screen opens at its RIGHT edge, where Urdu/Arabic
// lines begin, so the reader does not have to scroll to find the text.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend_app/page_markdown.dart';
import 'package:frontend_app/theme.dart';

void main() {
  setUpAll(() => harfUseGoogleFonts = false);

  testWidgets('A wide page opens at the right edge', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const line = 'پہلی سطر جو اسکرین سے بہت زیادہ لمبی ہے اور اس میں بہت سارے الفاظ ہیں';
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: MarkdownPage(markdown: '$line $line $line', language: 'urdu')),
    ));
    await tester.pump();

    final position = tester.state<ScrollableState>(find.byType(Scrollable)).position;
    expect(position.maxScrollExtent, greaterThan(0)); // wider than the screen
    expect(position.pixels, 0);
    expect(position.axisDirection, AxisDirection.left); // scroll offset 0 = right edge

    // The start of the line (its right end) is on the screen.
    final text = tester.getRect(find.textContaining('پہلی سطر').first);
    expect(text.right, lessThanOrEqualTo(400));
    expect(text.right, greaterThan(300));
  });
}
