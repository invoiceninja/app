import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:admin/app/menu_bar/ninja/ninja_pose.dart';

/// Which bar the icon is on. The eyes are dark on both, as the logo's are: on
/// a dark one they are cut out of a solid envelope, on a light one the
/// envelope is drawn in lines and the eyes filled in.
enum NinjaBar { dark, light }

/// How a tray icon draws the Mac's picture: in a box of another shape, moved
/// down, and with what a tray's few pixels need (docs/menu-bar-timer.md). The
/// Mac's own drawing is [NinjaDrawing.mac].
class NinjaDrawing {
  const NinjaDrawing({
    this.width = NinjaIconRenderer.width,
    this.height = NinjaIconRenderer.height,
    this.drop = 0,
    this.pixelsPerPoint,
    this.simpler = false,
    this.cupsWithoutEyes = false,
  });

  static const mac = NinjaDrawing();

  /// The canvas, in points; the picture is in the middle of it.
  final double width;
  final double height;

  /// Points the envelope is moved down (up when less than 0), with nothing
  /// clipped: a tray's crouch, which never squashes it.
  final double drop;

  /// The pixels a point is drawn at, when they are few enough that the eyes
  /// are put on whole pixels.
  final double? pixelsPerPoint;

  /// At 16 and 20 pixels: a letter's writing is one line, and the slot, a
  /// barbell's bar and a sword's cut are a whole pixel.
  final bool simpler;

  /// The shell game's cups, with no room for faces.
  final bool cupsWithoutEyes;
}

/// One drawn frame: straight (not premultiplied) RGBA, row by row.
class NinjaFrame {
  const NinjaFrame(this.width, this.height, this.rgba);
  final int width;
  final int height;
  final Uint8List rgba;
}

/// Draws a [NinjaPose]: a port of `NinjaMenuBarIcon.image(_:darkBar:)`
/// (macos/Runner/NinjaMenuBarIcon.swift), shape for shape and in the same
/// order, onto a `dart:ui` canvas. The Swift is the reference; the parity test
/// compares the two frame by frame (docs/menu-bar-timer.md).
abstract final class NinjaIconRenderer {
  /// The canvas, in points: the same for every pose, or the time beside it
  /// would move, with room in it for a hop.
  static const width = 34.0;
  static const height = 22.0;

  /// The pixel height of a frame [pixelSize] wide.
  static int heightFor(int pixelSize) => (pixelSize * height / width).round();

  /// Paints [pose] on [canvas], in the 34 x 22 point box at its origin, in
  /// [color] (the Mac tints a template image: white on a dark bar, black on a
  /// light one). Draws straight onto what is there: some shapes cut out
  /// (`BlendMode.dstOut`), so give it a clear layer of its own.
  static void paint(
    ui.Canvas canvas,
    NinjaPose pose,
    NinjaBar bar, {
    ui.Color? color,
    NinjaDrawing drawing = NinjaDrawing.mac,
  }) {
    _Drawing(
      canvas,
      pose,
      bar == NinjaBar.dark,
      color ?? defaultColor(bar),
      drawing,
    ).draw();
  }

  static ui.Color defaultColor(NinjaBar bar) => bar == NinjaBar.dark
      ? const ui.Color(0xFFFFFFFF)
      : const ui.Color(0xFF000000);

  /// [pose] as an image [pixelSize] wide, and [heightFor] it high.
  static ui.Image image(
    NinjaPose pose,
    int pixelSize,
    NinjaBar bar, {
    ui.Color? color,
  }) {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.scale(pixelSize / width);
    paint(canvas, pose, bar, color: color);
    final picture = recorder.endRecording();
    try {
      return picture.toImageSync(pixelSize, heightFor(pixelSize));
    } finally {
      picture.dispose();
    }
  }

  /// [pose] as straight RGBA bytes, for a tray icon or a window.
  static Future<NinjaFrame> render(
    NinjaPose pose,
    int pixelSize,
    NinjaBar bar, {
    ui.Color? color,
  }) async {
    final image = NinjaIconRenderer.image(pose, pixelSize, bar, color: color);
    try {
      final data = await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      return NinjaFrame(
        image.width,
        image.height,
        data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
    } finally {
      image.dispose();
    }
  }
}

typedef _Point = (double, double);

/// NSAffineTransform: each step applies before the ones already in it, as a
/// canvas's do.
class _Affine {
  _Affine();
  _Affine.copy(_Affine o)
    : a = o.a,
      b = o.b,
      c = o.c,
      d = o.d,
      tx = o.tx,
      ty = o.ty;

  double a = 1, b = 0, c = 0, d = 1, tx = 0, ty = 0;

  void translate(double x, double y) {
    tx += a * x + c * y;
    ty += b * x + d * y;
  }

  void rotate(double radians) {
    final (cos, sin) = (math.cos(radians), math.sin(radians));
    final (na, nb) = (a * cos + c * sin, b * cos + d * sin);
    final (nc, nd) = (-a * sin + c * cos, -b * sin + d * cos);
    a = na;
    b = nb;
    c = nc;
    d = nd;
  }

  void scale(double sx, [double? sy]) {
    a *= sx;
    b *= sx;
    c *= sy ?? sx;
    d *= sy ?? sx;
  }

  ui.Offset apply(double x, double y) =>
      ui.Offset(a * x + c * y + tx, b * x + d * y + ty);

  Float64List get matrix4 => Float64List.fromList([
    a, b, 0, 0, //
    c, d, 0, 0, //
    0, 0, 1, 0, //
    tx, ty, 0, 1, //
  ]);

  ui.Path transform(ui.Path path) => path.transform(matrix4);
}

/// A closed polygon through [points].
ui.Path _path(List<_Point> points) {
  final path = ui.Path();
  for (var i = 0; i < points.length; i++) {
    final (x, y) = points[i];
    if (i == 0) {
      path.moveTo(x, y);
    } else {
      path.lineTo(x, y);
    }
  }
  return path..close();
}

ui.Path _oval(double x, double y, double w, double h) =>
    ui.Path()..addOval(ui.Rect.fromLTWH(x, y, w, h));

ui.Path _circle(double x, double y, double r, [_Affine? at]) {
  final path = _oval(x - r, y - r, 2 * r, 2 * r);
  return at == null ? path : at.transform(path);
}

ui.Path _roundedRect(
  double x,
  double y,
  double w,
  double h,
  double rx,
  double ry,
) =>
    ui.Path()
      ..addRRect(ui.RRect.fromRectXY(ui.Rect.fromLTWH(x, y, w, h), rx, ry));

class _Drawing {
  _Drawing(this.canvas, this.pose, this.darkBar, this.color, this.drawing);

  final ui.Canvas canvas;
  final NinjaPose pose;
  final bool darkBar;
  final ui.Color color;
  final NinjaDrawing drawing;

  late final double _w = drawing.width;
  late final double _h = drawing.height;

  /// [v] points as a whole number of pixels, at least [least], where the
  /// drawing is [NinjaDrawing.simpler]; as the Mac has it otherwise.
  double _pixels(double v, {double least = 0}) {
    final m = drawing.pixelsPerPoint;
    if (m == null || !drawing.simpler) return v;
    return swiftMax(least, (v * m).roundToDouble()) / m;
  }

  // The graphics state: the compositing operation is a part of it, saved and
  // restored with the clip, as NSGraphicsContext's is.
  ui.BlendMode _op = ui.BlendMode.srcOver;
  final List<ui.BlendMode> _ops = [];

  void _save() {
    canvas.save();
    _ops.add(_op);
  }

  void _restore() {
    canvas.restore();
    _op = _ops.removeLast();
  }

  void _clip(ui.Path path) => canvas.clipPath(path);

  ui.Paint _paint() => ui.Paint()
    ..color = color
    ..blendMode = _op
    ..isAntiAlias = true;

  void _fill(ui.Path path) => canvas.drawPath(path, _paint());

  void _stroke(
    ui.Path path,
    double width, {
    ui.StrokeCap cap = ui.StrokeCap.butt,
    ui.StrokeJoin join = ui.StrokeJoin.miter,
  }) {
    // Skia draws a hairline for 0, where Quartz draws nothing worth seeing.
    if (!(width > 0)) return;
    canvas.drawPath(
      path,
      _paint()
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = cap
        ..strokeJoin = join
        // NSBezierPath's default; Flutter's is 4.
        ..strokeMiterLimit = 10,
    );
  }

  late final ui.BlendMode paper = darkBar
      ? ui.BlendMode.srcOver
      : ui.BlendMode.dstOut;
  late final ui.BlendMode ink = darkBar
      ? ui.BlendMode.dstOut
      : ui.BlendMode.srcOver;

  // It stands on its bottom edge, tips onto a corner, and goes no further than
  // there is room.
  late final double scale = darkBar ? 28 / 470 : 26.6 / 478;
  late final ui.Rect body = darkBar
      ? const ui.Rect.fromLTWH(100, 209.7, 470, 239.7)
      : const ui.Rect.fromLTWH(75, 185, 520, 289);

  late final double floor = _h / 2 + (body.bottom - 329.5) * scale;
  late final double around = math.cos(pose.turn * 2 * math.pi);
  late final double over = math.cos(pose.flip * 2 * math.pi);
  late final double shrunk = swiftMax(0.36, 1 - 1.28 * pose.folded);
  late final double wide =
      swiftMax(0.09, around.abs()) *
      swiftMin(1.13, 1 / math.sqrt(pose.tall)) *
      shrunk;
  late final double lean = swiftMax(0, 16.5 - 14.5 * wide) / 16;
  late final double tilt = swiftMin(
    lean,
    swiftMax(-lean, pose.tilt * math.pi / 180),
  );
  late final double high = swiftMax(
    0.1,
    swiftMax(0.12, over.abs()) * pose.tall * shrunk,
  );
  late final double room =
      floor - 0.9 - body.height * scale * pose.tall - 28 * math.sin(tilt).abs();
  late final double lift = swiftMax(0, swiftMin(pose.lift, room));
  late final double sway = swiftMax(
    0,
    16.2 - 14.5 * wide - 16 * math.sin(tilt).abs() - 2 * pose.split,
  );
  late final double corner = tilt < 0 ? -14 * wide : 14 * wide;
  late final _Affine stage = _Affine()
    ..translate(
      _w / 2 + corner + swiftMin(sway, swiftMax(-sway, pose.side)),
      floor - lift + pose.sink + drawing.drop,
    )
    ..rotate(tilt)
    ..translate(-corner, (329.5 - body.bottom) * scale * pose.tall)
    ..scale(scale * wide, scale * (over < 0 ? -high : high))
    ..translate(-335, -329.5);

  // The flap's edge is the brow, which stays however far the flap is thrown
  // open above it: without one, it is somebody else.
  late final double lifted = swiftMin(1, swiftMax(0, pose.flap));
  late final double raised = swiftMin(1, swiftMax(0, (pose.flap - 1) / 0.5));

  // How squashed it is, whatever its size: it keeps its face until it is too
  // thin for one, or the moves that shrink it blink.
  late final double slim = wide / shrunk;
  late final double flat = high / shrunk;
  late final bool edgeOn =
      around.abs() < 0.24 || over.abs() < 0.3 || flat < 0.26;
  late final double thrown = around < 0 || edgeOn
      ? 0
      : swiftMin(
          swiftMax(0, pose.flap - 1.5) * 64,
          swiftMax(0, room - lift) / scale / pose.tall,
        );
  late final List<_Point> brow = [
    for (final f in _folds)
      (
        f.x,
        f.shut + (f.brow - f.shut) * lifted - (f.brow - 205.7) * 0.55 * raised,
      ),
  ];
  late final List<_Point> roof = thrown == 0
      ? const [(100, 205.7), (564, 205.7)]
      : [
          for (final f in _folds)
            (f.x, 205.7 - (f.brow - 205.7) / 61.7 * thrown),
        ];

  // Each piece of paper is cut back all round, or at this size the lines
  // between look lighter than the logo's; less when squashed, or they fill it.
  late final double trim =
      swiftMin(1, swiftMax(0, (swiftMin(slim, flat) - 0.6) / 0.35)) *
      scale *
      shrunk;

  void lay(List<_Point> points, {double back = 4, bool sides = false}) {
    final shape = stage.transform(_path(points));
    _op = paper;
    _fill(shape);
    _op = ink;
    if (trim > 0) _stroke(shape, 2 * back * trim, join: ui.StrokeJoin.round);
    // They keep their weight, however it is squashed.
    for (var i = 0; i < points.length; i++) {
      final a = points[i];
      final b = points[(i + 1) % points.length];
      final (dx, dy) = (b.$1 - a.$1, b.$2 - a.$2);
      final edge =
          a.$2 == b.$2 && (a.$2 == 205.7 || a.$2 == 453.4) ||
          a.$1 == b.$1 && (a.$1 - 335).abs() > 230;
      final across = swiftMax(
        0.55,
        slim *
            flat *
            _hypot(dx, dy) /
            swiftMax(0.01, _hypot(dx * slim, dy * flat)),
      );
      if (!((edge ? !darkBar : sides) && across < 0.97 && _hypot(dx, dy) > 1)) {
        continue;
      }
      _stroke(
        stage.transform(_path([a, b])),
        2 * back * trim + 2.2 * (1 - across) * shrunk,
        cap: ui.StrokeCap.round,
      );
    }
  }

  // Pen, for what isn't the envelope: a shape in paper, a line, and a blot.
  void sheet(ui.Path shape) {
    _op = ui.BlendMode.dstOut;
    _fill(shape);
    _stroke(shape, 2.2);
    _op = ui.BlendMode.srcOver;
    if (darkBar) {
      _fill(shape);
    } else {
      _stroke(shape, 1.3, join: ui.StrokeJoin.round);
    }
  }

  void line(List<_Point> points, double width, _Affine at) {
    _op = ink;
    final path = ui.Path();
    for (var i = 0; i < points.length; i++) {
      final p = at.apply(points[i].$1, points[i].$2);
      if (i == 0) {
        path.moveTo(p.dx, p.dy);
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    _stroke(path, width, cap: ui.StrokeCap.round, join: ui.StrokeJoin.round);
  }

  void blot(ui.Path shape) {
    _op = ink;
    _fill(shape);
  }

  void small(double width, double look, _Affine at, {bool eyes = true}) {
    final (w, h) = (width / 2, width * 0.28);
    sheet(at.transform(_path([(-w, -h), (w, -h), (w, h), (-w, h)])));
    line([(-w, -h), (0, -h * 0.1), (w, -h)], 0.8, at);
    if (!eyes) return;
    for (final side in const [-1.0, 1.0]) {
      blot(
        _circle(side * w * 0.36 + look * w * 0.12, h * 0.2, width * 0.085, at),
      );
    }
  }

  _Affine spot(double x, double y, {double turn = 0, double size = 1}) =>
      _Affine()
        ..translate(_w / 2 + x, _h / 2 - y)
        ..rotate(turn * 2 * math.pi)
        ..scale(swiftMax(0.01, size));

  // On its face, coming up from the bottom edge.
  void wear() {
    _save();
    _clip(_outline(body, stage));
    final at = _Affine.copy(stage)..translate(0, 130 * (1 - pose.propSize));
    for (final side in const [-1.0, 1.0]) {
      if (pose.prop == NinjaProp.shades) {
        blot(
          at.transform(
            _path([
              (332 + side * 22, 262),
              (332 + side * 146, 254),
              (332 + side * 138, 312),
              (332 + side * 110, 330),
              (332 + side * 58, 330),
              (332 + side * 30, 312),
            ]),
          ),
        );
        line(const [(300, 268), (364, 268)], 1.1, at);
        continue;
      }
      final lens = _circle(332 + side * 87.8, 288, 52, at);
      _op = paper;
      _fill(lens);
      _op = ink;
      _stroke(lens, 1);
      final pupil = pose.withPart(NinjaPart.eyes, 0.8);
      final open = side < 0 ? pose.left : pose.right;
      _fill(at.transform(_eye(332 + side * 87.8, open, pupil)));
      line(const [(318, 282), (346, 282)], 1, at);
    }
    if (pose.prop == NinjaProp.disguise) {
      const half = <_Point>[
        (44, 346),
        (92, 372),
        (134, 352),
        (112, 404),
        (56, 410),
      ];
      final whole = at.transform(
        _path([
          (332, 362),
          for (final p in half) (332 + p.$1, p.$2),
          (332, 388),
          for (final p in half.reversed) (332 - p.$1, p.$2),
        ]),
      );
      _op = paper;
      _stroke(whole, 2);
      blot(whole);
    }
    _restore();
  }

  void envelope() {
    if (!darkBar) {
      _op = ui.BlendMode.srcOver;
      _fill(_outline(body, stage));
      if (thrown > 0) {
        _stroke(
          stage.transform(_path(roof)),
          40 * scale,
          join: ui.StrokeJoin.round,
        );
      }
      final above = [for (final p in roof.reversed) (p.$1, p.$2 - 20.7)];
      _clip(
        stage.transform(
          _path([(75, 474), (595, 474), (595, 185), ...above, (75, 185)]),
        ),
      );
    }
    const back = <_Point>[(96, 205.7), (574, 205.7), (574, 453.4), (96, 453.4)];
    // No room for a face.
    if (edgeOn) return lay(back);
    if (around < 0) {
      lay(back);
      if (pose.prop == NinjaProp.tick && pose.propSize > 0) {
        final k = pose.propSize;
        line(
          [
            (335 - 85 * k, 335),
            (335 - 25 * k, 335 + 55 * k),
            (335 + 95 * k, 335 - 75 * k),
          ],
          3 * k,
          stage,
        );
      } else {
        _op = ink;
        for (final r in _address) {
          _fill(stage.transform(ui.Path()..addRect(r)));
        }
      }
      return;
    }
    final hair = 0.8 / scale;
    final face = <_Point>[
      for (var i = 0; i < _folds.length; i++)
        () {
          final (b, f) = (brow[i], _folds[i]);
          final gap = (f.under - f.brow) / swiftMin(1, flat);
          final open = f.shut - b.$2;
          return (
            b.$1,
            b.$2 +
                swiftMin(
                  open,
                  swiftMax(hair, swiftMin(gap, open * (0.6 + 0.4 * lifted))),
                ),
          );
        }(),
    ];
    lay([...face, for (final f in _folds.reversed) (f.x, f.shut)], back: 1.5);
    _op = ink;
    _fill(_placedEye(244.2, pose.left));
    _fill(_placedEye(419.8, pose.right));
    // Over the eyes, which look out from between them.
    lay([...roof.reversed, ...brow]);
    for (var i = 0; i < _panels.length; i++) {
      lay(_panels[i], sides: i < 2);
    }
    if ((pose.prop == NinjaProp.shades || pose.prop == NinjaProp.disguise) &&
        pose.propSize > 0.02) {
      wear();
    }
  }

  void letter() {
    final top = swiftMax(
      345 - 190 * pose.propSize,
      body.bottom - (floor - lift - 1) / scale / pose.tall,
    );
    _save();
    _clip(
      stage.transform(
        _path([for (final f in _folds) (f.x, f.shut), (564, 60), (100, 60)]),
      ),
    );
    sheet(
      stage.transform(_path([(196, top), (474, top), (474, 400), (196, 400)])),
    );
    const ends = [424.0, 442.0, 396.0];
    // Three lines a pixel apart are one grey bar: one dark line reads.
    final simpler = drawing.simpler && drawing.pixelsPerPoint != null;
    for (var i = simpler ? 1 : 0; i < (simpler ? 2 : ends.length); i++) {
      final y = top + 46 + 36 * i;
      line([(240, y), (ends[i], y)], _pixels(1.1, least: 1), stage);
    }
    _restore();
  }

  void behind() {
    final at = spot(
      pose.propX,
      pose.propY,
      turn: pose.propTurn,
      size: pose.propSize,
    );
    _op = ui.BlendMode.srcOver;
    switch (pose.prop) {
      case NinjaProp.sun:
        _fill(_circle(0, 0, 3.1, at));
        for (var i = 0; i < 8; i++) {
          final angle = i / 8 * 2 * math.pi;
          final ray = at.transform(
            _path([
              (4.6 * math.cos(angle - 0.13), 4.6 * math.sin(angle - 0.13)),
              (6.6 * math.cos(angle), 6.6 * math.sin(angle)),
              (4.6 * math.cos(angle + 0.13), 4.6 * math.sin(angle + 0.13)),
            ]),
          );
          _fill(ray);
          _stroke(ray, 0.5);
        }
      case NinjaProp.moon:
        _fill(_circle(0, 0, 3.9, at));
        _op = ui.BlendMode.dstOut;
        _fill(_circle(1.9 * pose.facing, -1.3, 3.5, at));
      case NinjaProp.fireworks:
        const xs = [-9.0, 8.0, 0.0];
        for (var i = 0; i < xs.length; i++) {
          final t = pose.propWay - i * 0.8;
          if (!(t > 0 && t < 1)) continue;
          for (var j = 0; j < 8; j++) {
            final angle = (j + 0.5) / 8 * 2 * math.pi;
            final (near, far) = (4.4 * t * t, 4.4 * t * (2 - t));
            final from = spot(xs[i], 5.9);
            final a = from.apply(
              near * math.cos(angle),
              near * math.sin(angle),
            );
            final b = from.apply(far * math.cos(angle), far * math.sin(angle));
            _stroke(
              ui.Path()
                ..moveTo(a.dx, a.dy)
                ..lineTo(b.dx, b.dy),
              1.3 * (1 - 0.5 * t),
              cap: ui.StrokeCap.round,
            );
          }
        }
      case NinjaProp.bubble:
        _stroke(_circle(0, 0, 3.7, at), 1.2);
        final r = 2 * pose.propSize;
        final c = at.apply(0, 0);
        _stroke(
          ui.Path()..addArc(
            ui.Rect.fromCircle(center: c, radius: r),
            195 * math.pi / 180,
            65 * math.pi / 180,
          ),
          0.8,
        );
      case NinjaProp.ears:
        for (final side in const [-1.0, 1.0]) {
          final at = spot(
            pose.propX + side * 2.6,
            pose.propY,
            turn: pose.propTurn + side * 0.025,
          );
          sheet(at.transform(_oval(-1.7, -9, 3.4, 10)));
          blot(at.transform(_oval(-0.5, -7, 1, 6)));
        }
      case NinjaProp.barbell:
        final size = swiftMax(0.01, pose.propSize);
        for (final (x, w, h) in [
          // A bar a pixel thick with plates of two, at 16 and 20.
          (0.0, 29.0, _pixels(1.4 * size, least: 1) / size),
          (-12.0, _pixels(2.6 * size, least: 2) / size, 6.0),
          (12.0, _pixels(2.6 * size, least: 2) / size, 6.0),
          (-14.4, 1.8, 4.0),
          (14.4, 1.8, 4.0),
        ]) {
          _fill(at.transform(_roundedRect(x - w / 2, -h / 2, w, h, 0.7, 0.7)));
        }
      case NinjaProp.dart:
        sheet(at.transform(_path(_glint(0, 0, 3.4, turn: 0, waist: 0.38))));
      case NinjaProp.child:
        small(10, pose.propWay * pose.facing, at);
      default:
        _fill(_props(pose, _w, _h));
    }
    // Behind it, with a little air between.
    _op = ui.BlendMode.dstOut;
    for (final shape in [_outline(body, stage), stage.transform(_path(roof))]) {
      _fill(shape);
      _stroke(shape, 1.6);
    }
  }

  void slice(double width, double way) {
    _clip(_outline(body, stage));
    _op = ink;
    _stroke(
      stage.transform(_path([(400, 142), (400 - 115 * way, 142 + 332 * way)])),
      _pixels(width, least: 1),
    );
  }

  void folded() {
    final k = 1.3 * pose.folded - 0.3;
    final at = spot(pose.formX, pose.formY, turn: pose.formTurn, size: k);
    switch (pose.form) {
      case NinjaForm.star:
        sheet(at.transform(_path(_glint(0, 0, 9.7, turn: 0, waist: 0.4))));
        for (var i = 0; i < 4; i++) {
          final angle = (i / 4 + 0.125) * 2 * math.pi;
          line([(0, 0), (4 * math.sin(angle), -4 * math.cos(angle))], 1.1, at);
        }
        blot(_circle(0, 0, 1.5, at));
      case NinjaForm.plane:
        at.scale(pose.facing, 1);
        sheet(
          at.transform(
            _path(const [(8.4, 0), (-7, -5), (-4, 0.4), (-5.4, 4.6)]),
          ),
        );
        line(const [(7.6, 0.1), (-4, 0.4)], 1.1, at);
      case NinjaForm.crane:
        at.scale(pose.facing, 1);
        final beat = math.cos(pose.formWay * 2 * math.pi);
        sheet(
          at.transform(
            _path(const [
              (-11, -3.4),
              (-3.2, 0.8),
              (3, 0.8),
              (6.8, -6.4),
              (11, -4),
              (8.2, -4),
              (2.6, 4.6),
              (0, 6.4),
              (-2.6, 4.8),
            ]),
          ),
        );
        sheet(
          at.transform(
            _path([(-3.6, 1.6), (-0.6, 0.4 - 8 * beat), (3.4, 1.4)]),
          ),
        );
      case NinjaForm.ball:
        sheet(
          at.transform(
            _path([
              for (var i = 0; i < _crumple.length; i++)
                (
                  _crumple[i] * math.cos(i / _crumple.length * 2 * math.pi),
                  _crumple[i] * math.sin(i / _crumple.length * 2 * math.pi),
                ),
            ]),
          ),
        );
        line(const [(-4.5, -3), (-0.5, -1), (1, -5)], 1.1, at);
        line(const [(-0.5, -1), (-2, 3.6), (-5.4, 3)], 1.1, at);
        line(const [(2.4, 4.8), (2, 1), (5.8, -0.8)], 1.1, at);
      case NinjaForm.log:
        final bark = _roundedRect(-12, -5, 24, 10, 3, 4);
        sheet(
          at.transform(
            _path(const [(-4, -2), (-6, -7.4), (-3.6, -8), (-0.4, -2)]),
          ),
        );
        _op = ui.BlendMode.dstOut;
        if (!darkBar) _fill(at.transform(bark));
        _op = ui.BlendMode.srcOver;
        final log = at.transform(bark);
        if (darkBar) {
          _fill(log);
        } else {
          _stroke(log, 1.3);
        }
        _op = ink;
        _stroke(at.transform(_oval(6, -4.2, 5, 8.4)), 0.9);
        _fill(_circle(8.5, 0, 1, at));
        line(const [(-9, -1.6), (-2, -1.6)], 1.1, at);
        line(const [(-6, 1.6), (3.4, 1.6)], 1.1, at);
      case NinjaForm.trio:
        for (final p in _trio(pose.formWay)) {
          small(
            9.6,
            0,
            spot(pose.facing * p.$1 * k, p.$2),
            eyes: !drawing.cupsWithoutEyes,
          );
        }
      case NinjaForm.boat:
        sheet(at.transform(_path(const [(-4.6, 1.6), (0, -8), (4.6, 1.6)])));
        sheet(
          at.transform(
            _path(const [
              (-12, -2.8),
              (-4.4, 1.4),
              (4.4, 1.4),
              (12, -2.8),
              (6.6, 5),
              (-6.6, 5),
            ]),
          ),
        );
        final sea = ui.Path();
        for (var i = 0; i <= 60; i++) {
          final x = (i / 2 - 15) * k;
          final y =
              6.3 +
              math.sin((x / 7.5 + pose.facing * pose.formWay) * 2 * math.pi);
          if (i == 0) {
            sea.moveTo(_w / 2 + x, _h / 2 + y);
          } else {
            sea.lineTo(_w / 2 + x, _h / 2 + y);
          }
        }
        _op = ui.BlendMode.dstOut;
        _stroke(sea, 3.6, cap: ui.StrokeCap.round);
        _op = ui.BlendMode.srcOver;
        _stroke(sea, 1.4, cap: ui.StrokeCap.round);
      case NinjaForm.battery:
        // As the one along the bar has it, whichever side the time is.
        ui.Path box(double x, double y, double w, double h, double r) =>
            at.transform(_roundedRect(x, y, w, h, r, r));
        _op = ui.BlendMode.srcOver;
        _stroke(box(-12, -6, 23.6, 12, 3.6), 1.2);
        _fill(box(12.8, -2, 1.7, 4, 0.85));
        // Its eyes are dark: cut out of the charge, or with that run down.
        final charge = 19.6 * (darkBar ? 1 : 1 - pose.formWay);
        if (charge > 0.5) {
          _fill(box(-10, -4, charge, 8, swiftMin(2, charge / 2)));
        }
        if (!(pose.formWay > 0.05)) break;
        for (final side in const [-1.0, 1.0]) {
          final high = 2 * pose.formWay;
          blot(
            at.transform(
              _oval(
                side * 4.2 - 2.2 + 1.4 * pose.look,
                0.4 - high,
                4,
                2 * high,
              ),
            ),
          );
          line(
            [(side * 6.8 + pose.look, -2.6), (side * 2 + pose.look, -1.3)],
            1.1 * pose.formWay,
            at,
          );
        }
      case NinjaForm.runner:
        final p = _lap(pose.formWay);
        final near = (k - 0.35) / 0.65;
        small(
          10.2,
          pose.facing,
          spot(
            pose.facing * p.$1 * near,
            p.$2 * near,
            turn: pose.facing * p.$3,
          ),
        );
    }
  }

  void draw() {
    _save();
    _op = ui.BlendMode.srcOver;

    if (pose.prop.isBehind &&
        pose.propSize > (pose.prop == NinjaProp.sparks ? 0.6 : 0.2)) {
      behind();
    }

    _save();
    if (pose.sink > 0) {
      _clip(ui.Path()..addRect(ui.Rect.fromLTWH(0, 0, _w, _h / 2 + 7.9)));
    }
    if (pose.folded >= 0.5) {
      folded();
    } else if (pose.split > 0) {
      for (final half in const [-1.0, 1.0]) {
        _save();
        canvas.translate(half * pose.split * 1.5, -half * pose.split * 1.2);
        final (near, far) = (darkBar ? half * 13 : 0.0, half * 900);
        _clip(
          stage.transform(
            _path([
              (454 + near, -14),
              (216 + near, 674),
              (335 + far, 674),
              (335 + far, -14),
            ]),
          ),
        );
        envelope();
        if (!darkBar) slice(2.7, 1);
        _restore();
      }
    } else {
      _save();
      envelope();
      if (pose.blade > 0) slice(1.5, pose.blade);
      _restore();
      if (pose.prop == NinjaProp.letter &&
          pose.propSize > 0 &&
          !edgeOn &&
          around > 0) {
        letter();
      }
    }
    _restore();

    if (!pose.prop.isBehind && pose.propSize > 0.12) {
      switch (pose.prop) {
        case NinjaProp.smoke:
          for (final (x, y, r) in _smoke) {
            if (!(r * pose.propSize > 2.6)) continue;
            sheet(
              _circle(
                0,
                0,
                r * pose.propSize,
                spot(
                  x * pose.propWay,
                  y * pose.propWay + 22 * swiftMax(0, pose.propWay - 1),
                ),
              ),
            );
          }
        case NinjaProp.slot:
          _op = ui.BlendMode.srcOver;
          final w = 16 * pose.propSize;
          // A bar a pixel thick, on whole pixels, at 16 and 20.
          final m = drawing.pixelsPerPoint;
          final y = drawing.simpler && m != null
              ? ((_h / 2 + 8.7) * m).roundToDouble() / m
              : _h / 2 + 8.7;
          final high = _pixels(1.8, least: 1);
          _fill(_roundedRect(_w / 2 - w, y, 2 * w, high, high / 2, high / 2));
        default:
          break;
      }
    }
    _restore();
  }
}

double _hypot(double x, double y) => math.sqrt(x * x + y * y);

extension on _Drawing {
  /// An eye on the stage: on the Mac as it falls, and in a tray, facing
  /// front and upright, a whole number of pixels across and on the pixel
  /// grid, or at 16 pixels the logo's two eyes and brow run together.
  ui.Path _placedEye(double x, double open) {
    final m = drawing.pixelsPerPoint;
    final upright =
        m != null &&
        pose.tilt == 0 &&
        (wide - 1).abs() < 1e-9 &&
        (high - 1).abs() < 1e-9 &&
        over > 0;
    if (!upright) return stage.transform(_eye(x, open, pose));
    // Pixels per logo unit, either way.
    final s = scale * m;
    final radius = 34.5 * pose.eyes;
    final opened = swiftMin(1, swiftMax(0, open));
    final smile = swiftMax(0, -open);
    final cx = x + pose.look * 24;
    final cy = 287 + 90 * (1 - pose.rise) + 6 * (1 - opened);
    final at = stage.apply(cx, cy);
    final (dx, dy) = (at.dx * m, at.dy * m);
    final across = swiftMax(2, (2 * radius * s).roundToDouble());
    final snapX = across % 2 == 0
        ? dx.roundToDouble()
        : (dx - 0.5).roundToDouble() + 0.5;
    final snapY = (dy * 2).roundToDouble() / 2;
    final k = across / (2 * radius * s);
    // Shut, it is still a whole row of pixels.
    final half = swiftMax(
      (9 + (radius - 9) * opened + 3 * smile) * k,
      opened < 0.15 && smile == 0 ? 0.5 / s : 0,
    );
    return stage.transform(
      _eyeShape(
        cx + (snapX - dx) / s,
        cy + (snapY - dy) / s,
        radius * k,
        half,
        opened,
        smile * k,
      ),
    );
  }
}

/// A round eye, flattened to a line as it shuts, that can bend into a smile.
ui.Path _eye(double x, double open, NinjaPose pose) {
  final radius = 34.5 * pose.eyes;
  final smile = swiftMax(0, -open);
  final opened = swiftMin(1, swiftMax(0, open));
  final y = 287 + 90 * (1 - pose.rise) + 6 * (1 - opened);
  final half = 9 + (radius - 9) * opened + 3 * smile;
  return _eyeShape(x + pose.look * 24, y, radius, half, opened, smile);
}

/// The eye about ([x], [y]): [radius] across, [half] high, as square as
/// [opened] makes it and bent by [smile].
ui.Path _eyeShape(
  double x,
  double y,
  double radius,
  double half,
  double opened,
  double smile,
) {
  // From a circle to a bar with round ends.
  final square = 1 - 0.35 * (1 - opened);
  double round(double v) =>
      v < 0 ? -math.pow(-v, square).toDouble() : math.pow(v, square).toDouble();
  return _path([
    for (var i = 0; i < 48; i++)
      () {
        final angle = i * (math.pi / 24);
        final dx = round(math.cos(angle));
        return (
          x + dx * radius,
          y + round(math.sin(angle)) * half + 36 * smile * (dx * dx - 0.65),
        );
      }(),
  ]);
}

ui.Path _props(NinjaPose pose, double width, double height) {
  final (size, out) = (pose.propSize, pose.propWay);
  final middle = (x: width / 2, y: height / 2);
  if (pose.prop == NinjaProp.sparks) {
    final shape = ui.Path();
    for (final x in const [-10.5, 0.0, 10.5]) {
      shape.addPath(
        _path(
          _glint(
            middle.x + x,
            middle.y - 1 - 6.7 * out,
            2.9 * size,
            turn: (out - 1) / 8,
          ),
        ),
        ui.Offset.zero,
      );
    }
    return shape;
  }
  final (x, y) = (middle.x + 4 + 5 * out, middle.y - 2 - 5.8 * out);
  final (w, h, bar) = (2.2 * size, 2.5 * size, 1.15 * size);
  return _path([
    (x - w, y - h),
    (x + w, y - h),
    (x + w, y - h + bar),
    (x - w + 1.4 * bar, y + h - bar),
    (x + w, y + h - bar),
    (x + w, y + h),
    (x - w, y + h),
    (x - w, y + h - bar),
    (x + w - 1.4 * bar, y - h + bar),
    (x - w, y - h + bar),
  ]);
}

/// A star of four points.
List<_Point> _glint(
  double x,
  double y,
  double radius, {
  required double turn,
  double waist = 0.345,
}) => [
  for (var i = 0; i < 8; i++)
    () {
      final angle = (i / 8 + turn) * 2 * math.pi;
      final r = i.isEven ? radius : radius * waist;
      return (x + r * math.sin(angle), y - r * math.cos(angle));
    }(),
];

const _crumple = [8.0, 6.6, 8.2, 7.0, 8.4, 7.4, 6.6, 8.2, 7.0, 8.3, 6.8, 7.8];
const _smoke = <(double, double, double)>[
  (-11, 3.8, 4.6),
  (11, 3.8, 4.6),
  (-11, -3.8, 4.8),
  (11, -3.8, 4.8),
  (-4.6, 3.6, 5.2),
  (4.6, 3.6, 5.2),
  (0, -2.4, 6.2),
];

/// Three cups and a ball: after each whole number, two of them have swapped.
List<_Point> _trio(double way) {
  final order = [0, 1, 2];
  const swaps = [(0, 2), (1, 2), (0, 1), (0, 2)];
  // Swift's Int(way) truncates towards zero.
  final done = math.min(swaps.length, math.max(0, way.truncate()));
  for (final (a, b) in swaps.take(done)) {
    final t = order[a];
    order[a] = order[b];
    order[b] = t;
  }
  final places = <_Point>[for (final o in order) ((o - 1) * 11.0, 0)];
  if (done < swaps.length) {
    final t = way - done;
    final (a, b) = swaps[done];
    final (from, to) = (places[a].$1, places[b].$1);
    places[a] = (from + (to - from) * t, 5.5 * math.sin(math.pi * t));
    places[b] = (to + (from - to) * t, -5.5 * math.sin(math.pi * t));
  }
  return places;
}

/// Once round the inside of the box, feet to the wall: the floor, up and over
/// the ceiling, and down again.
(double, double, double) _lap(double way) {
  const flat = 5.9, r = 5.4;
  const bend = math.pi * r;
  var left = swiftMin(1, swiftMax(0, way)) * (4 * flat + 2 * bend);
  if (left < flat) return (left, -r, 0);
  left -= flat;
  if (left < bend) {
    return (
      flat + r * math.sin(left / r),
      -r * math.cos(left / r),
      -left / bend / 2,
    );
  }
  left -= bend;
  if (left < 2 * flat) return (flat - left, r, -0.5);
  left -= 2 * flat;
  if (left < bend) {
    return (
      -flat - r * math.sin(left / r),
      r * math.cos(left / r),
      -0.5 - left / bend / 2,
    );
  }
  return (left - bend - flat, -r, -1);
}

/// Its corners stay round, however it is squashed: NSBezierPath's
/// `appendArc(from:to:radius:)` round each corner of [body] once [stage] has
/// placed it.
ui.Path _outline(ui.Rect body, _Affine stage) {
  final corners = [
    stage.apply(body.left, body.top),
    stage.apply(body.right, body.top),
    stage.apply(body.right, body.bottom),
    stage.apply(body.left, body.bottom),
  ];
  final path = ui.Path();
  var current = (corners[3] + corners[0]) / 2;
  path.moveTo(current.dx, current.dy);
  final high = (corners[3] - corners[0]).distance;
  final wide = (corners[1] - corners[0]).distance;
  final radius = swiftMin(swiftMin(0.89, high / 2), wide / 2);
  for (var i = 0; i < 4; i++) {
    current = _arcTo(path, current, corners[i], corners[(i + 1) % 4], radius);
  }
  return path..close();
}

/// Quartz's `addArc(tangent1End:tangent2End:radius:)`: a line towards [p1],
/// turning onto the way to [p2] along a circle of [radius]. Returns where it
/// ends.
ui.Offset _arcTo(
  ui.Path path,
  ui.Offset current,
  ui.Offset p1,
  ui.Offset p2,
  double radius,
) {
  final v1 = current - p1;
  final v2 = p2 - p1;
  final (l1, l2) = (v1.distance, v2.distance);
  final cross = v1.dx * v2.dy - v1.dy * v2.dx;
  if (radius <= 0 || l1 == 0 || l2 == 0 || cross.abs() < 1e-12 * l1 * l2) {
    path.lineTo(p1.dx, p1.dy);
    return p1;
  }
  final (u1, u2) = (v1 / l1, v2 / l2);
  final cos = (u1.dx * u2.dx + u1.dy * u2.dy).clamp(-1.0, 1.0);
  final angle = math.acos(cos);
  final d = radius / math.tan(angle / 2);
  final t1 = p1 + u1 * d;
  final t2 = p1 + u2 * d;
  path.lineTo(t1.dx, t1.dy);
  path.arcToPoint(t2, radius: ui.Radius.circular(radius), clockwise: cross < 0);
  return t2;
}

// Traced from the 666 x 666 logo. The brow is the gap between the flap and
// the strip the eyes look out of.
const _shut = <_Point>[
  (100, 205.7), (145, 238.5), (161, 251.3), (211, 283.7), (264.5, 317.5), //
  (277, 325.3), (299, 338.3), (306, 339), (324, 335.5), (335, 335.3), //
  (354, 338.5), (364, 338.5), (377, 332.4), (400, 317), (452, 284), //
  (503, 251.3), (520, 238.2), (564, 205.7),
];
const _brow = <_Point>[
  (100, 205.7), (123, 214.1), (188, 232.3), (281, 256.3), (320, 265.6), //
  (332, 267.4), (344, 265.6), (383, 256.3), (476, 232.3), (541, 214.1), //
  (564, 205.7),
];
const _underBrow = <_Point>[
  (100, 205.7), (145, 238.5), (182, 248), (224.7, 262), (275, 275.7), //
  (298, 283.6), (324, 286.6), (344, 286.4), (364, 283.6), (389, 275.7), //
  (438.5, 262), (482, 248), (520, 238.2), (564, 205.7),
];
const _panels = <List<_Point>>[
  [(96, 234), (253, 334.7), (271, 347.8), (273.5, 353), (96, 434)],
  [(574, 234), (412, 334.7), (395, 347.4), (391.3, 353), (574, 434)],
  [
    (104, 453.4), (165, 423.7), (262, 380.8), (307, 362.8), (323, 357.6), //
    (341, 357.6), (357, 362.8), (402, 380.8), (499, 423.7), (565, 453.4),
  ],
];

/// The other side: a stamp, and where it's going.
const _address = [
  ui.Rect.fromLTWH(474, 238, 64, 74),
  ui.Rect.fromLTWH(215, 333, 190, 25),
  ui.Rect.fromLTWH(215, 382, 140, 25),
];

typedef _Fold = ({double x, double shut, double brow, double under});

/// The edge of the flap from corner to corner, at every x where any of its
/// shapes turns, so that it can move from one to another.
final List<_Fold> _folds = () {
  double y(List<_Point> points, double x) {
    var i = points.indexWhere((p) => p.$1 >= x);
    if (i < 0) i = points.length - 1;
    i = math.max(1, i);
    final (a, b) = (points[i - 1], points[i]);
    return a.$2 + (b.$2 - a.$2) * (x - a.$1) / (b.$1 - a.$1);
  }

  final xs = {
    for (final p in [..._shut, ..._brow, ..._underBrow]) p.$1,
  }.toList()..sort();
  return [
    for (final x in xs)
      (x: x, shut: y(_shut, x), brow: y(_brow, x), under: y(_underBrow, x)),
  ];
}();
