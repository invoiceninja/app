import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';

/// A dashed (or dotted, or solid) 1.5 px rounded outline on a fill, with an optional
/// 2 px ring 2 px outside it.
class DashedOutline extends CustomPainter {
  DashedOutline({
    required this.color,
    required this.fill,
    required this.dotted,
    this.solid = false,
    this.ring,
  });

  final Color color;
  final Color fill;
  final bool dotted;
  final bool solid;
  final Color? ring;

  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(InRadii.r1),
    );
    canvas.drawRRect(r, Paint()..color = fill);
    if (ring != null) {
      canvas.drawRRect(
        r.inflate(3),
        Paint()
          ..color = ring!
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    if (solid) {
      canvas.drawRRect(r.deflate(0.75), paint);
      return;
    }
    final dash = dotted ? 2.0 : 6.0;
    final gap = dotted ? 3.0 : 4.0;
    final path = Path()..addRRect(r.deflate(0.75));
    for (final metric in path.computeMetrics()) {
      var d = 0.0;
      while (d < metric.length) {
        canvas.drawPath(metric.extractPath(d, d + dash), paint);
        d += dash + gap;
      }
    }
  }

  @override
  bool shouldRepaint(DashedOutline old) =>
      old.color != color ||
      old.fill != fill ||
      old.dotted != dotted ||
      old.solid != solid ||
      old.ring != ring;
}
