import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/domain/tasks/task_schedule.dart' show TaskClaimFrom;
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';

/// The booking question for a booking whose window is open now: start it
/// **From the booking** (the booked entry keeps its start and bills the
/// minutes since) or **From now** (its start moves to the tap) —
/// docs/task-scheduling.md § A live booking starts from the booking or from
/// now. The same two answers the watch offers, so the wrist and the phone
/// agree.
///
/// A booking later today has one legal answer and never asks; a booking on
/// another day or a late one goes through `showConfirmStartScheduledDialog`.
///
/// [bookedAt] and [bookedUntil] are the booking's start and end and [nowAt]
/// the tap, each formatted by the caller. Null on Cancel, a barrier tap,
/// Escape or Android back: nothing is written.
Future<TaskClaimFrom?> showBookedStartDialog(
  BuildContext context, {
  required String bookedAt,
  required String bookedUntil,
  required String nowAt,
  String? subject,
}) => showDialog<TaskClaimFrom>(
  context: context,
  anchorPoint: foldAnchorPoint(context),
  builder: (ctx) {
    final tokens = ctx.inTheme;
    final body = Theme.of(ctx).textTheme.bodyMedium;
    final muted = Theme.of(
      ctx,
    ).textTheme.bodySmall?.copyWith(color: tokens.ink3);
    return AlertDialog(
      title: Text(ctx.tr('start_booked_time')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (subject != null && subject.trim().isNotEmpty) ...[
            Text(
              subject,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: body,
            ),
            SizedBox(height: InSpacing.xs),
          ],
          Text(
            ctx.tr('booked_from_to', {'start': bookedAt, 'end': bookedUntil}),
          ),
          SizedBox(height: InSpacing.sm),
          Text(
            '${ctx.tr('start_from_booking')}: '
            '${ctx.tr('start_from_booking_detail', {'time': bookedAt})}',
            style: muted,
          ),
          SizedBox(height: InSpacing.xs),
          Text(
            '${ctx.tr('start_from_now')}: '
            '${ctx.tr('start_from_now_detail', {'time': nowAt})}',
            style: muted,
          ),
        ],
      ),
      // One row (Cancel | From now | From the booking) where it fits; where
      // it doesn't, a stack of full-width buttons, the primary on top and
      // Cancel at the bottom — never three uneven widths, never Cancel on
      // top (docs/buttons-and-spacing.md).
      actions: [
        _RowOrStack(
          spacing: InSpacing.md(ctx),
          children: [
            OutlinedButton(
              // Autofocus the safe action, as every booking prompt does.
              autofocus: true,
              style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(ctx.tr('cancel')),
            ),
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
              onPressed: () => Navigator.of(ctx).pop(TaskClaimFrom.now),
              child: Text(ctx.tr('start_from_now')),
            ),
            PrimaryDialogAction(
              label: ctx.tr('start_from_booking'),
              autofocus: false,
              showEnterHint: false,
              onPressed: () => Navigator.of(ctx).pop(TaskClaimFrom.booking),
            ),
          ],
        ),
      ],
    );
  },
);

/// [children] side by side at their own widths and one height, end-aligned,
/// with [spacing] between, when they fit the width; else one above another, each the full
/// width and as tall as the tallest, in reverse order — so the last (the
/// primary) is on top and the first (Cancel) at the bottom.
class _RowOrStack extends MultiChildRenderObjectWidget {
  const _RowOrStack({required this.spacing, required super.children});

  final double spacing;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderRowOrStack(
    spacing: spacing,
    textDirection: Directionality.of(context),
  );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderRowOrStack renderObject,
  ) {
    renderObject
      ..spacing = spacing
      ..textDirection = Directionality.of(context);
  }
}

class _RowOrStackParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderRowOrStack extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _RowOrStackParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _RowOrStackParentData> {
  _RenderRowOrStack({
    required double spacing,
    required TextDirection textDirection,
  }) : _spacing = spacing,
       _textDirection = textDirection;

  double _spacing;
  set spacing(double value) {
    if (value == _spacing) return;
    _spacing = value;
    markNeedsLayout();
  }

  TextDirection _textDirection;
  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _RowOrStackParentData) {
      child.parentData = _RowOrStackParentData();
    }
  }

  List<RenderBox> get _children => getChildrenAsList();

  /// The width the children need side by side.
  double get _rowWidth {
    final kids = _children;
    if (kids.isEmpty) return 0;
    return kids.fold<double>(
          0,
          (w, c) => w + c.getMaxIntrinsicWidth(double.infinity),
        ) +
        _spacing * (kids.length - 1);
  }

  @override
  double computeMinIntrinsicWidth(double height) => _children.fold<double>(
    0,
    (w, c) => math.max(w, c.getMinIntrinsicWidth(double.infinity)),
  );

  @override
  double computeMaxIntrinsicWidth(double height) => _rowWidth;

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      _layout(constraints, dry: true);

  @override
  void performLayout() => size = _layout(constraints, dry: false);

  Size _layout(BoxConstraints constraints, {required bool dry}) {
    final kids = _children;
    if (kids.isEmpty) return constraints.smallest;
    final width = constraints.maxWidth.isFinite
        ? constraints.maxWidth
        : _rowWidth;
    Size measure(RenderBox c, BoxConstraints bc) {
      if (dry) return c.getDryLayout(bc);
      c.layout(bc, parentUsesSize: true);
      return c.size;
    }

    if (_rowWidth <= width) {
      // One height for the row, the tallest (the primary's 44): never uneven.
      final height = kids.fold<double>(
        0,
        (h, c) => math.max(h, c.getMaxIntrinsicHeight(double.infinity)),
      );
      final sizes = [
        for (final c in kids)
          measure(c, BoxConstraints.tightFor(height: height)),
      ];
      if (!dry) {
        final rtl = _textDirection == TextDirection.rtl;
        var x = width - _rowWidth;
        for (var i = 0; i < kids.length; i++) {
          final s = sizes[i];
          final dx = rtl ? width - x - s.width : x;
          (kids[i].parentData! as _RowOrStackParentData).offset = Offset(
            dx,
            (height - s.height) / 2,
          );
          x += s.width + _spacing;
        }
      }
      return constraints.constrain(Size(width, height));
    }
    final tallest = kids.fold<double>(
      0,
      (h, c) => math.max(h, c.getMaxIntrinsicHeight(width)),
    );
    final tight = BoxConstraints.tightFor(width: width, height: tallest);
    var y = 0.0;
    for (final c in kids.reversed) {
      measure(c, tight);
      if (!dry) {
        (c.parentData! as _RowOrStackParentData).offset = Offset(0, y);
      }
      y += tallest + _spacing;
    }
    return constraints.constrain(Size(width, y - _spacing));
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
