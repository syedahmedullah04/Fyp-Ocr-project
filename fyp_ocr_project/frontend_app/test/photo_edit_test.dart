// Rotating and cropping a photo before it is read (photo_preview_screen.dart).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:frontend_app/photo_preview_screen.dart';
import 'package:image/image.dart' as img;

void main() {
  test('editPhoto rotates a quarter turn, then crops by fractions', () async {
    final dir = await Directory.systemTemp.createTemp('harf_edit');
    final src = File('${dir.path}/page.jpg');
    await src.writeAsBytes(img.encodeJpg(img.Image(width: 400, height: 200)));

    final out = await editPhoto(src.path, 1, [0, 0, 1, 0.5]);
    final edited = img.decodeJpg(await File(out).readAsBytes())!;
    expect(out, isNot(src.path)); // the original photo is kept
    expect(edited.width, 200); // rotated: 200 x 400 ...
    expect(edited.height, 200); // ... then the top half kept

    await dir.delete(recursive: true);
  });
}
