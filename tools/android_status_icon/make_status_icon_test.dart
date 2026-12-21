// Draws the timer notification's small icon (docs/timer-everywhere.md): the
// logo's envelope as solid paper with the ninja's eyes and the folds cut out —
// the mask Android tints white in the status bar and colours in the shade, the
// way the Mac's menu bar draws it on a dark bar. The geometry is the tray
// icon's (tools/tray_icons/draw.swift), so it is the same ninja the Windows
// and Linux trays show, never a bare envelope.
//
//   flutter test tools/android_status_icon/make_status_icon_test.dart
//
// Writes android/app/src/main/res/drawable-*dpi/ic_stat_ninja.png, and the
// Quick Settings tile's idle icon ic_tile_ninja_doze.png (the same ninja with
// its eyes shut to slits; running, the tile uses ic_stat_ninja); commit them.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

typedef Pt = (double, double);

const List<Pt> flap = [
  (100, 205.7), (123, 214.1), (188, 232.3), (281, 256.3), (332, 267.4), //
  (383, 256.3), (476, 232.3), (541, 214.1), (564, 205.7),
];
const List<List<Pt>> sides = [
  [(96, 234), (253, 334.7), (271, 347.8), (273.5, 353), (96, 434)],
  [(574, 234), (412, 334.7), (395, 347.4), (391.3, 353), (574, 434)],
];
const List<Pt> front = [
  (104, 453.4), (165, 423.7), (262, 380.8), (307, 362.8), (323, 357.6), //
  (341, 357.6), (357, 362.8), (402, 380.8), (499, 423.7), (565, 453.4),
];
const List<Pt> visor = [
  (145, 238.5), (182, 248), (224.7, 262), (275, 275.7), (298, 283.6), //
  (324, 286.6), (344, 286.4), (364, 283.6), (389, 275.7), (438.5, 262),
  (498, 248), (520, 238.2), (503, 251.3), (452, 284), (400, 317),
  (377, 332.4), (364, 338.5), (354, 338.5), (335, 335.3), (324, 335.5),
  (306, 339), (299, 338.3), (277, 325.3), (264.5, 317.5), (211, 283.7),
  (161, 251.3),
];

/// The envelope, in the logo's units.
const left = 96.0, right = 574.0, top = 205.7, bottom = 453.4;

ui.Path poly(List<Pt> p) {
  final path = ui.Path()..moveTo(p.first.$1, p.first.$2);
  for (final q in p.skip(1)) {
    path.lineTo(q.$1, q.$2);
  }
  return path..close();
}

/// The 24 dp icon at [px] pixels: the envelope 22 dp wide, centred, a little
/// taller than the logo's (as the tray draws it) so the eyes read at 24 px.
Future<List<int>> draw(int px, {bool doze = false}) async {
  const stretch = 1.12, seam = 9.0, eye = 41.0;
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final paper = ui.Paint()..color = const ui.Color(0xFFFFFFFF);
  final cut = ui.Paint()..blendMode = ui.BlendMode.clear;
  canvas.scale(px / 24);
  canvas.saveLayer(const ui.Rect.fromLTWH(0, 0, 24, 24), ui.Paint());
  const unit = 22 / (right - left);
  canvas.translate(12, 12);
  canvas.scale(unit, unit * stretch);
  canvas.translate(-(left + right) / 2, -(top + bottom) / 2);
  canvas.clipRect(const ui.Rect.fromLTRB(left, top, right, bottom));
  // The paper…
  for (final p in <List<Pt>>[
    [(40, 205.7), (100, 205.7), ...flap.skip(1), (630, 205.7)],
    [(40, 200), ...sides[0], (40, 460)],
    [(630, 200), ...sides[1], (630, 460)],
    front,
    visor,
  ]) {
    canvas.drawPath(poly(p), paper);
  }
  // …with its folds and the eyes cut out of it.
  final fold = ui.Paint()
    ..blendMode = ui.BlendMode.clear
    ..style = ui.PaintingStyle.stroke
    ..strokeJoin = ui.StrokeJoin.round
    ..strokeWidth = seam;
  for (final p in [flap, front, ...sides]) {
    canvas.drawPath(poly(p), fold);
  }
  canvas.drawPath(poly(visor), fold..strokeWidth = seam * 0.4);
  for (final x in [246.0, 424.0]) {
    canvas.drawOval(
      ui.Rect.fromCenter(
        // Dozing: each eye a slit low in its socket, as the tray's asleep.
        center: ui.Offset(x, doze ? 300 : 290),
        width: 2 * eye,
        height: (doze ? 0.55 : 2) * eye / stretch,
      ),
      cut,
    );
  }
  canvas.restore();
  final image = recorder.endRecording().toImageSync(px, px);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  return png!.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('draws the timer notification and tile icons', () async {
    const densities = {
      'mdpi': 24,
      'hdpi': 36,
      'xhdpi': 48,
      'xxhdpi': 72,
      'xxxhdpi': 96,
    };
    for (final MapEntry(key: density, value: px) in densities.entries) {
      final file = File(
        'android/app/src/main/res/drawable-$density/ic_stat_ninja.png',
      );
      await file.writeAsBytes(await draw(px));
      await File(
        'android/app/src/main/res/drawable-$density/ic_tile_ninja_doze.png',
      ).writeAsBytes(await draw(px, doze: true));
    }
  });
}
