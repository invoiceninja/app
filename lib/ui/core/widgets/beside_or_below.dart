import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// The two children of a [BesideOrBelow].
enum BesideOrBelowSlot { lead, rest }

/// [lead] at the start edge at its own width, and [rest] beside it taking what
/// is left of the line — or, when that would leave [rest] less than
/// [minRestShare] of the line (or less than its own width, if that is
/// smaller), on a line of its own below.
///
/// Built for the phone task row's second line: the status chip keeps its whole
/// name and the client name beside it ellipsizes, which is how a 390 px phone
/// reads "● In progress  George Harr…" on one line. A `Row` with two
/// `Flexible`s split the line 50/50 and cut both ("Ba…", "Re…" at 1.4x text);
/// a `Wrap` kept both whole but put the client on its own line whenever the
/// two did not fit exactly, which at a phone's width was nearly always. Here
/// the rest drops below only when what it would be left is too little to
/// read — at a large text scale, or beside a long custom status.
///
/// [rest] is measured by its max intrinsic width (a `Text` answers that
/// exactly). Both children are vertically centred on the line when beside.
///
/// A render object rather than a `LayoutBuilder`: the decision needs the
/// lead's laid-out width, which changes when its status loads, and a
/// `LayoutBuilder` only rebuilds for a change of its own constraints.
class BesideOrBelow
    extends SlottedMultiChildRenderObjectWidget<BesideOrBelowSlot, RenderBox> {
  const BesideOrBelow({
    required this.lead,
    required this.rest,
    this.gap = 8,
    this.runGap = 2,
    this.minRestShare = 0.4,
    super.key,
  });

  final Widget? lead;
  final Widget? rest;

  /// The space between [lead] and [rest] when they share the line.
  final double gap;

  /// The space between [lead] and [rest] when [rest] drops below.
  final double runGap;

  /// The least share of the line [rest] keeps beside [lead].
  final double minRestShare;

  @override
  Iterable<BesideOrBelowSlot> get slots => BesideOrBelowSlot.values;

  @override
  Widget? childForSlot(BesideOrBelowSlot slot) => switch (slot) {
    BesideOrBelowSlot.lead => lead,
    BesideOrBelowSlot.rest => rest,
  };

  @override
  RenderBesideOrBelow createRenderObject(BuildContext context) =>
      RenderBesideOrBelow(
        gap: gap,
        runGap: runGap,
        minRestShare: minRestShare,
        textDirection: Directionality.of(context),
      );

  @override
  void updateRenderObject(
    BuildContext context,
    RenderBesideOrBelow renderObject,
  ) {
    renderObject
      ..gap = gap
      ..runGap = runGap
      ..minRestShare = minRestShare
      ..textDirection = Directionality.of(context);
  }
}

/// The render object behind [BesideOrBelow].
class RenderBesideOrBelow extends RenderBox
    with SlottedContainerRenderObjectMixin<BesideOrBelowSlot, RenderBox> {
  RenderBesideOrBelow({
    required double gap,
    required double runGap,
    required double minRestShare,
    required TextDirection textDirection,
  }) : _gap = gap,
       _runGap = runGap,
       _minRestShare = minRestShare,
       _textDirection = textDirection;

  double _gap;
  set gap(double value) {
    if (value == _gap) return;
    _gap = value;
    markNeedsLayout();
  }

  double _runGap;
  set runGap(double value) {
    if (value == _runGap) return;
    _runGap = value;
    markNeedsLayout();
  }

  double _minRestShare;
  set minRestShare(double value) {
    if (value == _minRestShare) return;
    _minRestShare = value;
    markNeedsLayout();
  }

  TextDirection _textDirection;
  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsLayout();
  }

  /// Whether the last layout put the rest beside the lead.
  bool get restIsBeside => _restIsBeside;
  bool _restIsBeside = false;

  RenderBox? get _lead => childForSlot(BesideOrBelowSlot.lead);
  RenderBox? get _rest => childForSlot(BesideOrBelowSlot.rest);

  @override
  Iterable<RenderBox> get children => [?_lead, ?_rest];

  static Offset _offsetOf(RenderBox child) =>
      (child.parentData! as BoxParentData).offset;

  static void _place(RenderBox child, Offset offset) =>
      (child.parentData! as BoxParentData).offset = offset;

  /// Whether [rest] goes beside a lead [leadWidth] wide on a [width] line.
  bool _fitsBeside(double width, double leadWidth, RenderBox rest) {
    if (!width.isFinite) return true;
    final room = width - leadWidth - _gap;
    if (room <= 0) return false;
    final wanted = rest.getMaxIntrinsicWidth(double.infinity);
    return room >= math.min(wanted, width * _minRestShare);
  }

  @override
  double computeMinIntrinsicWidth(double height) => math.max(
    _lead?.getMinIntrinsicWidth(height) ?? 0,
    _rest?.getMinIntrinsicWidth(height) ?? 0,
  );

  @override
  double computeMaxIntrinsicWidth(double height) {
    final lead = _lead?.getMaxIntrinsicWidth(height) ?? 0;
    final rest = _rest?.getMaxIntrinsicWidth(height) ?? 0;
    return _lead != null && _rest != null ? lead + _gap + rest : lead + rest;
  }

  double _intrinsicHeight(
    double width,
    double Function(RenderBox child, double width) height,
  ) {
    final lead = _lead;
    final rest = _rest;
    if (lead == null || rest == null) {
      final only = lead ?? rest;
      return only == null ? 0 : height(only, width);
    }
    final leadWidth = math.min(
      lead.getMaxIntrinsicWidth(double.infinity),
      width,
    );
    if (_fitsBeside(width, leadWidth, rest)) {
      return math.max(
        height(lead, leadWidth),
        height(rest, width - leadWidth - _gap),
      );
    }
    return height(lead, width) + _runGap + height(rest, width);
  }

  @override
  double computeMinIntrinsicHeight(double width) =>
      _intrinsicHeight(width, (c, w) => c.getMinIntrinsicHeight(w));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _intrinsicHeight(width, (c, w) => c.getMaxIntrinsicHeight(w));

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final width = constraints.maxWidth;
    final lead = _lead?.getDryLayout(BoxConstraints(maxWidth: width));
    final rest = _rest;
    if (rest == null) {
      return constraints.constrain(lead ?? Size.zero);
    }
    if (lead == null) {
      return constraints.constrain(
        rest.getDryLayout(BoxConstraints(maxWidth: width)),
      );
    }
    if (_fitsBeside(width, lead.width, rest)) {
      final restSize = rest.getDryLayout(
        BoxConstraints(maxWidth: width - lead.width - _gap),
      );
      return constraints.constrain(
        Size(
          lead.width + _gap + restSize.width,
          math.max(lead.height, restSize.height),
        ),
      );
    }
    final restSize = rest.getDryLayout(BoxConstraints(maxWidth: width));
    return constraints.constrain(
      Size(
        math.max(lead.width, restSize.width),
        lead.height + _runGap + restSize.height,
      ),
    );
  }

  @override
  void performLayout() {
    final constraints = this.constraints;
    final width = constraints.maxWidth;
    final rtl = _textDirection == TextDirection.rtl;
    final lead = _lead;
    final rest = _rest;
    _restIsBeside = false;

    final leadSize = lead == null
        ? Size.zero
        : (lead..layout(BoxConstraints(maxWidth: width), parentUsesSize: true))
              .size;

    if (rest == null) {
      size = constraints.constrain(leadSize);
      if (lead != null) {
        _place(lead, Offset(rtl ? size.width - leadSize.width : 0, 0));
      }
      return;
    }

    if (lead == null) {
      rest.layout(BoxConstraints(maxWidth: width), parentUsesSize: true);
      size = constraints.constrain(rest.size);
      _place(rest, Offset(rtl ? size.width - rest.size.width : 0, 0));
      return;
    }

    if (_fitsBeside(width, leadSize.width, rest)) {
      _restIsBeside = true;
      final room = width.isFinite
          ? width - leadSize.width - _gap
          : double.infinity;
      rest.layout(BoxConstraints(maxWidth: room), parentUsesSize: true);
      final restSize = rest.size;
      final height = math.max(leadSize.height, restSize.height);
      size = constraints.constrain(
        Size(leadSize.width + _gap + restSize.width, height),
      );
      final leadY = (height - leadSize.height) / 2;
      final restY = (height - restSize.height) / 2;
      if (rtl) {
        _place(lead, Offset(size.width - leadSize.width, leadY));
        _place(
          rest,
          Offset(size.width - leadSize.width - _gap - restSize.width, restY),
        );
      } else {
        _place(lead, Offset(0, leadY));
        _place(rest, Offset(leadSize.width + _gap, restY));
      }
      return;
    }

    rest.layout(BoxConstraints(maxWidth: width), parentUsesSize: true);
    final restSize = rest.size;
    size = constraints.constrain(
      Size(
        math.max(leadSize.width, restSize.width),
        leadSize.height + _runGap + restSize.height,
      ),
    );
    _place(lead, Offset(rtl ? size.width - leadSize.width : 0, 0));
    _place(
      rest,
      Offset(rtl ? size.width - restSize.width : 0, leadSize.height + _runGap),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final child in children) {
      context.paintChild(child, offset + _offsetOf(child));
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final child in [?_rest, ?_lead]) {
      final hit = result.addWithPaintOffset(
        offset: _offsetOf(child),
        position: position,
        hitTest: (result, transformed) =>
            child.hitTest(result, position: transformed),
      );
      if (hit) return true;
    }
    return false;
  }
}
