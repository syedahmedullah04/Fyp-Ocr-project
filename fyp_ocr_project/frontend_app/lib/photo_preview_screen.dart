// photo_preview_screen.dart
//
// Shown after a photo is taken or picked, before it is read: the photo with
// Retake / Replace, Rotate and Crop, and "Extract Text" as the next step.
// Pops the photo to read (a new, edited file when it was rotated or
// cropped), or null when the user goes back.

// File
import 'dart:io';

// compute (alag thread)
import 'package:flutter/foundation.dart';
// Flutter widgets
import 'package:flutter/material.dart';
// image edit library
import 'package:image/image.dart' as img;
// camera/gallery
import 'package:image_picker/image_picker.dart';

// rang
import 'theme.dart';

/// Rotates ([turns] quarter turns clockwise) and crops ([crop] = left, top,
/// right, bottom as fractions of the rotated photo) the JPEG at [path];
/// writes the result next to it and returns its path. Runs in an isolate.
// sirf tests ke liye bahar
@visibleForTesting
// photo ghumana/crop alag thread mein
Future<String> editPhoto(String path, int turns, List<double> crop) => compute(_edit, (path, turns, crop));

// asal edit ka kaam
String _edit((String, int, List<double>) args) {
  // path, ghumana, crop
  final (path, turns, crop) = args;
  // photo kholna aur EXIF orientation lagana
  var image = img.bakeOrientation(img.decodeImage(File(path).readAsBytesSync())!);
  // ghumana ho to
  if (turns % 4 != 0) image = img.copyRotate(image, angle: 90 * (turns % 4));
  // crop ka bayein
  final x = (crop[0] * image.width).round().clamp(0, image.width - 1);
  // crop ka upar
  final y = (crop[1] * image.height).round().clamp(0, image.height - 1);
  // crop ki chaudai
  final w = ((crop[2] - crop[0]) * image.width).round().clamp(1, image.width - x);
  // crop ki oonchai
  final h = ((crop[3] - crop[1]) * image.height).round().clamp(1, image.height - y);
  // chhota ho to kaatna
  if (w < image.width || h < image.height) image = img.copyCrop(image, x: x, y: y, width: w, height: h);
  // nayi file ka naam (_edit + waqt)
  final out = '${path.replaceAll(RegExp(r'\.[^./\\]+$'), '')}_edit${DateTime.now().millisecondsSinceEpoch}.jpg';
  // JPEG likhna
  File(out).writeAsBytesSync(img.encodeJpg(image, quality: 92));
  // nayi file ka raasta
  return out;
}

// PhotoPreviewScreen: photo dekhna aur theek karna
class PhotoPreviewScreen extends StatefulWidget {
  // constructor
  const PhotoPreviewScreen({super.key, required this.image, required this.source});

  // photo
  final File image;

  /// Where the photo came from: "Retake" opens the camera, "Replace" the gallery.
  // camera se ya gallery se
  final ImageSource source;

  // state
  @override
  // state banana
  State<PhotoPreviewScreen> createState() => _PhotoPreviewScreenState();
}

// screen ki state
class _PhotoPreviewScreenState extends State<PhotoPreviewScreen> {
  // abhi ki photo
  late File _file = widget.image;
  // photo ka size
  Size? _size; // of the photo as stored (before rotation)
  // kitni dafa ghumaya
  int _turns = 0;
  // crop mode on?
  bool _cropping = false;
  // crop ka hissa
  Rect _crop = const Rect.fromLTRB(0, 0, 1, 1); // fractions of the rotated photo
  // kaam chal raha?
  bool _working = false;

  // poori photo
  static const _full = Rect.fromLTRB(0, 0, 1, 1);

  // kuch badla?
  bool get _edited => _turns % 4 != 0 || _crop != _full;

  // shuru
  @override
  // initState
  void initState() {
    // parent
    super.initState();
    // photo ka size naapna
    _measure();
  }

  // photo ka size naapna
  Future<void> _measure() async {
    // bytes
    final bytes = await _file.readAsBytes();
    // image banana
    final image = await decodeImageFromList(bytes);
    // screen band
    if (!mounted) return;
    // size rakhna
    setState(() => _size = Size(image.width.toDouble(), image.height.toDouble()));
    // khatam
    image.dispose();
  }

  // nayi photo lena
  Future<void> _retake() async {
    // picker kholna
    final photo = await ImagePicker().pickImage(
      // camera ya gallery
      source: widget.source,
      // peeche wala camera
      preferredCameraDevice: CameraDevice.rear,
      // extra maloomat nahi
      requestFullMetadata: false,
      // zyada se zyada chaudai
      maxWidth: 2400,
      // zyada se zyada oonchai
      maxHeight: 2400,
      // quality
      imageQuality: 92,
    );
    // na li
    if (photo == null || !mounted) return;
    // sab reset
    setState(() {
      // nayi file
      _file = File(photo.path);
      // size dobara
      _size = null;
      // ghumana nahi
      _turns = 0;
      // crop nahi
      _crop = _full;
      // crop mode band
      _cropping = false;
    });
    // size naapna
    _measure();
  }

  // 90 darje ghumana
  void _rotate() => setState(() {
        // ek aur chakkar
        _turns = (_turns + 1) % 4;
        // keep the crop on the same part of the page: rotate the rectangle too
        // crop bhi saath ghumana
        _crop = Rect.fromLTRB(1 - _crop.bottom, _crop.left, 1 - _crop.top, _crop.right);
      });

  // Extract Text dabaya
  Future<void> _extract() async {
    // kuch nahi badla
    if (!_edited) {
      // wahi photo wapas
      Navigator.of(context).pop(_file);
      // khatam
      return;
    }
    // loading
    setState(() => _working = true);
    // koshish
    try {
      // photo edit karna
      final out = await editPhoto(_file.path, _turns, [_crop.left, _crop.top, _crop.right, _crop.bottom]);
      // nayi photo wapas
      if (mounted) Navigator.of(context).pop(File(out));
    // ghalti
    } catch (e) {
      // screen band
      if (!mounted) return;
      // loading band
      setState(() => _working = false);
      // message
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not edit the photo: $e')));
    }
  }

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // camera se?
    final camera = widget.source == ImageSource.camera;
    // screen
    return Scaffold(
      // upar ki patti
      appBar: AppBar(
        // Crop ya Preview
        title: Text(_cropping ? 'Crop' : 'Preview'),
        // buttons
        actions: [
          // crop mode mein
          if (_cropping)
            // Reset button
            TextButton(
              // poori photo wapas
              onPressed: _crop == _full ? null : () => setState(() => _crop = _full),
              // label
              child: const Text('Reset'),
            ),
        ],
      ),
      // safe area
      body: SafeArea(
        // column
        child: Column(
          // hisse
          children: [
            // photo ki jagah
            Expanded(
              // padding
              child: Padding(
                // faasla
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                // photo
                child: Center(child: _photo()),
              ),
            ),
            // neeche ki bar
            Container(
              // faasla
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              // shakal
              decoration: const BoxDecoration(
                // rang
                color: HarfColors.charcoal,
                // upar border
                border: Border(top: BorderSide(color: HarfColors.border)),
              ),
              // column
              child: Column(
                // hisse
                children: [
                  // tools ki row
                  Row(
                    // barabar faasla
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    // hisse
                    children: [
                      // Retake/Replace
                      _Tool(
                        // icon
                        icon: camera ? Icons.photo_camera_outlined : Icons.photo_library_outlined,
                        // label
                        label: camera ? 'Retake' : 'Replace',
                        // kaam ke waqt band
                        onTap: _working ? null : _retake,
                      ),
                      // Rotate
                      _Tool(icon: Icons.rotate_right_rounded, label: 'Rotate', onTap: _working ? null : _rotate),
                      // Crop/Done
                      _Tool(
                        // icon
                        icon: _cropping ? Icons.check_rounded : Icons.crop_rounded,
                        // label
                        label: _cropping ? 'Done' : 'Crop',
                        // on hai?
                        selected: _cropping,
                        // crop mode on/off
                        onTap: _working || _size == null ? null : () => setState(() => _cropping = !_cropping),
                      ),
                    ],
                  ),
                  // faasla
                  const SizedBox(height: 14),
                  // Extract button
                  SizedBox(
                    // poori chaudai
                    width: double.infinity,
                    // oonchai
                    height: 52,
                    // button
                    child: FilledButton.icon(
                      // kaam ya crop ke waqt band
                      onPressed: _working || _cropping ? null : _extract,
                      // loading ho to ghoomta nishaan
                      icon: _working
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2.4, color: HarfColors.onGreen))
                          : const Icon(Icons.text_snippet_outlined),
                      // label
                      label: Text(_working ? 'Preparing photo...' : 'Extract Text',
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // photo dikhana
  Widget _photo() {
    // size
    final size = _size;
    // abhi naapa nahi
    if (size == null) return const CircularProgressIndicator();
    // ghumane ke baad size
    final rotated = _turns.isOdd ? Size(size.height, size.width) : size;
    // tanasub
    return AspectRatio(
      // chaudai/oonchai
      aspectRatio: rotated.width / rotated.height,
      // jagah ka size
      child: LayoutBuilder(builder: (context, box) {
        // view ka size
        final view = Size(box.maxWidth, box.maxHeight);
        // ek ke upar ek
        return Stack(
          // poori jagah
          fit: StackFit.expand,
          // hisse
          children: [
            // gol kone
            ClipRRect(
              // kone
              borderRadius: BorderRadius.circular(6),
              // ghumi hui photo
              child: RotatedBox(quarterTurns: _turns, child: Image.file(_file, fit: BoxFit.fill, cacheWidth: 1600)),
            ),
            // crop mode mein frame
            if (_cropping)
              _CropFrame(crop: _crop, view: view, onChanged: (r) => setState(() => _crop = r))
            // crop ho chuka to bahar ka hissa dhundla
            else if (_crop != _full)
              CustomPaint(painter: _Shade(_crop)),
          ],
        );
      }),
    );
  }
}

/// A tool button of the bottom bar.
// _Tool: neeche ka ek tool button
class _Tool extends StatelessWidget {
  // constructor
  const _Tool({required this.icon, required this.label, required this.onTap, this.selected = false});

  // icon
  final IconData icon;
  // label
  final String label;
  // tap
  final VoidCallback? onTap;
  // on hai?
  final bool selected;

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // rang (band, on, aam)
    final color = onTap == null ? HarfColors.disabled : (selected ? HarfColors.green : HarfColors.text);
    // tap
    return InkWell(
      // tap
      onTap: onTap,
      // gol kone
      borderRadius: BorderRadius.circular(12),
      // size
      child: SizedBox(
        // chaudai
        width: 84,
        // oonchai
        height: 58,
        // column
        child: Column(
          // beech mein
          mainAxisAlignment: MainAxisAlignment.center,
          // hisse
          children: [
            // icon
            Icon(icon, color: color),
            // faasla
            const SizedBox(height: 4),
            // label
            Text(label, style: TextStyle(color: color, fontSize: 12.5, fontWeight: FontWeight.w500)),
          ],
        ),
      ),
    );
  }
}

/// Darkens what lies outside the crop rectangle (fractions of the view).
// _Shade: crop ke bahar dhundla
class _Shade extends CustomPainter {
  // constructor
  _Shade(this.crop, {this.border = false});

  // crop
  final Rect crop;
  // border bhi?
  final bool border;

  // paint
  @override
  // paint
  void paint(Canvas canvas, Size size) {
    // crop ka asal rect
    final r = Rect.fromLTRB(crop.left * size.width, crop.top * size.height, crop.right * size.width,
        crop.bottom * size.height);
    // bahar ka hissa
    final outside = Path()
      ..addRect(Offset.zero & size)
      ..addRect(r)
      ..fillType = PathFillType.evenOdd;
    // kaala parda
    canvas.drawPath(outside, Paint()..color = Colors.black.withValues(alpha: 0.6));
    // border ho to
    if (border) {
      // hara border
      canvas.drawRect(
          r,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = HarfColors.green);
      // rule of thirds
      // teen hisson ki lakeerein
      final thin = Paint()
        ..color = HarfColors.green.withValues(alpha: 0.35)
        ..strokeWidth = 1;
      // 1/3 aur 2/3
      for (final f in [1 / 3, 2 / 3]) {
        // khari lakeer
        canvas.drawLine(Offset(r.left + r.width * f, r.top), Offset(r.left + r.width * f, r.bottom), thin);
        // pari lakeer
        canvas.drawLine(Offset(r.left, r.top + r.height * f), Offset(r.right, r.top + r.height * f), thin);
      }
    }
  }

  // dobara paint kab
  @override
  // crop ya border badle
  bool shouldRepaint(covariant _Shade old) => old.crop != crop || old.border != border;
}

/// The crop rectangle with a handle at every corner; dragging inside moves it.
// _CropFrame: crop ka dabba aur kone
class _CropFrame extends StatelessWidget {
  // constructor
  const _CropFrame({required this.crop, required this.view, required this.onChanged});

  // crop
  final Rect crop;
  // view ka size
  final Size view;
  // badalne par
  final ValueChanged<Rect> onChanged;

  // sab se chhota hissa
  static const _min = 0.12; // smallest side, as a fraction

  // crop ko hadd mein rakhna
  Rect _clamp(Rect r) {
    // bayein aur upar
    var l = r.left.clamp(0.0, 1.0), t = r.top.clamp(0.0, 1.0);
    // daayein aur neeche
    var rt = r.right.clamp(0.0, 1.0), b = r.bottom.clamp(0.0, 1.0);
    // chaudai kam ho to barhao
    if (rt - l < _min) rt = (l + _min).clamp(0.0, 1.0);
    // phir bhi kam
    if (rt - l < _min) l = rt - _min;
    // oonchai kam ho to barhao
    if (b - t < _min) b = (t + _min).clamp(0.0, 1.0);
    // phir bhi kam
    if (b - t < _min) t = b - _min;
    // nateeja
    return Rect.fromLTRB(l, t, rt, b);
  }

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // pixels se fraction
    Offset frac(Offset d) => Offset(d.dx / view.width, d.dy / view.height);

    // kone ka handle
    Widget handle(Alignment corner) {
      // x
      final x = corner.x < 0 ? crop.left : crop.right;
      // y
      final y = corner.y < 0 ? crop.top : crop.bottom;
      // jagah
      return Positioned(
        // bayein
        left: x * view.width - 22,
        // upar
        top: y * view.height - 22,
        // drag
        child: GestureDetector(
          // poora touch
          behavior: HitTestBehavior.opaque,
          // drag par
          onPanUpdate: (d) {
            // kitna hila
            final f = frac(d.delta);
            // naya crop
            onChanged(_clamp(Rect.fromLTRB(
              corner.x < 0 ? crop.left + f.dx : crop.left,
              corner.y < 0 ? crop.top + f.dy : crop.top,
              corner.x > 0 ? crop.right + f.dx : crop.right,
              corner.y > 0 ? crop.bottom + f.dy : crop.bottom,
            )));
          },
          // touch area
          child: SizedBox(
            // chaudai
            width: 44,
            // oonchai
            height: 44,
            // beech mein
            child: Center(
              // gol handle
              child: Container(
                // chaudai
                width: 18,
                // oonchai
                height: 18,
                // shakal
                decoration: BoxDecoration(
                  // hara
                  color: HarfColors.green,
                  // gol
                  shape: BoxShape.circle,
                  // border
                  border: Border.all(color: HarfColors.onGreen, width: 2),
                ),
              ),
            ),
          ),
        ),
      );
    }

    // ek ke upar ek
    return Stack(
      // bahar bhi dikhe
      clipBehavior: Clip.none,
      // hisse
      children: [
        // dhundla aur border
        Positioned.fill(child: CustomPaint(painter: _Shade(crop, border: true))),
        // crop ka andar
        Positioned(
          // bayein
          left: crop.left * view.width,
          // upar
          top: crop.top * view.height,
          // chaudai
          width: crop.width * view.width,
          // oonchai
          height: crop.height * view.height,
          // drag
          child: GestureDetector(
            // poora touch
            behavior: HitTestBehavior.opaque,
            // drag par
            onPanUpdate: (d) {
              // kitna hila
              final f = frac(d.delta);
              // x hadd mein
              final dx = f.dx.clamp(-crop.left, 1 - crop.right);
              // y hadd mein
              final dy = f.dy.clamp(-crop.top, 1 - crop.bottom);
              // crop khiskana
              onChanged(crop.shift(Offset(dx, dy)));
            },
          ),
        ),
        // chaaron kone
        for (final c in const [Alignment.topLeft, Alignment.topRight, Alignment.bottomLeft, Alignment.bottomRight])
          // handle
          handle(c),
      ],
    );
  }
}
