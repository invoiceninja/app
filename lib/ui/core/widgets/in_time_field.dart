import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/example_hint.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/core/widgets/focus_next_field.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/ui/core/fold_geometry.dart';

/// Single time-of-day input with typed shortcuts + a clock-picker
/// fallback.
///
/// Wraps a `TextField` whose [InputDecoration.suffixIcon] opens the
/// standard Material `showTimePicker`. The user can also type values
/// directly: full `HH:mm` / `h:mm a` forms, bare hour `9` → 9:00,
/// compact `930` → 9:30, AM/PM suffix `9p` → 21:00. While it has the
/// focus, the up / down keys and the mouse wheel change the hour or the
/// minutes under them. Parsing rules live
/// in `parseTimeInput` (`lib/utils/formatting.dart`).
///
/// **Always use this** for single time-of-day inputs in the app's UI.
/// Don't reach for `showTimePicker` directly. Commit-on-blur + Enter;
/// silent revert on parse failure so the user can keep typing without
/// "errored field" noise.
class InTimeField extends StatefulWidget {
  const InTimeField({
    super.key,
    required this.value,
    required this.onChanged,
    this.formatter,
    this.labelText,
    this.hintText,
    this.enabled = true,
    this.autofocus = false,
    this.focusNode,
    this.clearable = false,
  });

  /// The currently-set time-of-day. Null renders the placeholder hint.
  final TimeOfDay? value;

  /// Fires with the committed time-of-day. Pass `null` when the user
  /// clears the field (only reachable when [clearable] is true).
  final ValueChanged<TimeOfDay?> onChanged;

  /// Active company `Formatter`. When provided, the placeholder hint
  /// follows the company's `enableMilitaryTime` setting (`HH:MM` vs
  /// `h:MM AM`).
  final Formatter? formatter;

  /// Floating label rendered above the field via `InputDecoration.labelText`.
  /// Pass this instead of wrapping the widget in an outer `InputDecorator`
  /// — nesting two decorations stacks borders and breaks the visual.
  final String? labelText;

  /// Override the placeholder hint. Defaults to a worked example time —
  /// `13:45` (military) or `1:45 PM` (12-hour) — based on the formatter.
  final String? hintText;

  final bool enabled;
  final bool autofocus;
  final FocusNode? focusNode;

  /// When true and [value] is non-null, render a trailing `×` to clear
  /// the field (fires `onChanged(null)`).
  ///
  /// Adds ~28 px of width to the trailing suffix when a value is set
  /// (clear + picker buttons side-by-side). Avoid in tight table cells
  /// where the suffix would crowd the value.
  final bool clearable;

  @override
  State<InTimeField> createState() => _InTimeFieldState();
}

class _InTimeFieldState extends State<InTimeField> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;
  bool _ownsFocusNode = false;
  String _externalText = '';

  @override
  void initState() {
    super.initState();
    _externalText = _format(widget.value);
    _controller = TextEditingController(text: _externalText);
    if (widget.focusNode != null) {
      _focusNode = widget.focusNode!;
    } else {
      _focusNode = FocusNode();
      _ownsFocusNode = true;
    }
    _focusNode.addListener(_onFocusChange);
  }

  @override
  void didUpdateWidget(covariant InTimeField old) {
    super.didUpdateWidget(old);
    final next = _format(widget.value);
    if (next != _externalText && next != _controller.text) {
      _externalText = next;
      _controller.text = next;
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChange);
    if (_ownsFocusNode) _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  bool get _military => widget.formatter?.settings.enableMilitaryTime ?? true;

  String _format(TimeOfDay? value) {
    if (value == null) return '';
    return formatTimeOfDay(value.hour, value.minute, military: _military);
  }

  /// Placeholder for an empty field: a worked example clock time, not a
  /// format pattern — the sibling of `InDateField`'s example hint
  /// (invoiceninja/app#127). Shares [formatTimeOfDay] with [_format], so
  /// the hint is exactly the shape a committed value takes.
  ///
  /// Worded as an example ("e.g. 13:45", `exampleHint`), so an empty
  /// field never reads as one already holding a time.
  String _hint(BuildContext context) =>
      widget.hintText ??
      exampleHint(context, timeFormatSample(military: _military));

  void _onFocusChange() {
    if (_focusNode.hasFocus) return;
    _commitTyped();
  }

  void _commitTyped() {
    if (_controller.text.isEmpty && widget.clearable && widget.value != null) {
      _externalText = '';
      widget.onChanged(null);
      return;
    }
    // Nothing typed since the last commit — skip the parse + `onChanged`
    // round-trip. Without this, a focus-loss after `+ Add time` (or any
    // blur without a real edit) fires a no-op `onChanged`, the parent
    // VM rebuilds, and the row's `×` IconButton is torn down between
    // pointer-down and pointer-up → the tap is lost and the user has
    // to click twice.
    if (_controller.text == _externalText) return;
    final parsed = parseTimeInput(_controller.text);
    if (parsed == null) {
      _controller.text = _externalText;
      return;
    }
    _externalText = _format(parsed);
    // Refresh the visible field to the canonical render. The cursor-
    // stable guard in `didUpdateWidget` would otherwise short-circuit
    // the re-seed (since `_externalText == next`) and leave the user's
    // raw input (`20`) on screen instead of the formatted `20:00`.
    _controller.text = _externalText;
    widget.onChanged(parsed);
  }

  /// Enter: take what was typed, and on to the next field (invoiceninja/app#235).
  void _onEnter() {
    _controller.clearComposing();
    _commitTyped();
    focusNextField(_focusNode);
  }

  /// Wheel or up / down key over part of the time: changes the hour, the
  /// minutes or AM / PM by one, and leaves that part selected so the next one
  /// changes it too (invoiceninja/app#273). Like typing, it is taken on Enter
  /// or on leaving the field.
  void _step(int delta, {int? offset}) {
    final parsed = parseTimeInput(_controller.text) ?? widget.value;
    // An empty field starts where the clock picker would.
    final from = parsed ?? TimeOfDay.now();
    final text = _format(from);
    final at = offset ?? _controller.selection.extentOffset;
    final part = parsed == null
        ? _TimePart.hour
        : _TimePart.at(text, at < 0 ? 0 : at);
    final to = parsed == null ? from : part.step(from, delta);
    final next = _format(to);
    final (start, end) = part.rangeIn(next);
    _controller.value = TextEditingValue(
      text: next,
      selection: TextSelection(baseOffset: start, extentOffset: end),
    );
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || !widget.enabled) return KeyEventResult.ignored;
    final delta = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => 1,
      LogicalKeyboardKey.arrowDown => -1,
      _ => 0,
    };
    final keyboard = HardwareKeyboard.instance;
    if (delta == 0 ||
        !_focusNode.hasFocus ||
        keyboard.isShiftPressed ||
        keyboard.isAltPressed ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        _controller.value.isComposingRangeValid) {
      return KeyEventResult.ignored;
    }
    _step(delta);
    return KeyEventResult.handled;
  }

  /// Wheel travel not yet spent on a step, and when it last moved.
  double _wheel = 0;
  Duration _wheelAt = Duration.zero;

  /// Only in the field being edited: over any other the page scrolls, or a
  /// time would change under someone reading down a form.
  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent ||
        !widget.enabled ||
        !_focusNode.hasFocus ||
        event.scrollDelta.dy == 0) {
      return;
    }
    GestureBinding.instance.pointerSignalResolver.register(event, (event) {
      final scroll = event as PointerScrollEvent;
      // A wheel's first notch is always a step; a smooth wheel sends one notch
      // as many small moves, which then add up to the next.
      final rested =
          scroll.timeStamp - _wheelAt > const Duration(milliseconds: 150);
      _wheelAt = scroll.timeStamp;
      _wheel = rested ? 0 : _wheel + scroll.scrollDelta.dy;
      if (!rested && _wheel.abs() < _kWheelStep) return;
      _wheel = 0;
      _step(
        scroll.scrollDelta.dy < 0 ? 1 : -1,
        offset: _offsetAt(scroll.position),
      );
    });
  }

  /// The place in the text under [global].
  int? _offsetAt(Offset global) {
    EditableTextState? editable;
    void visit(Element element) {
      if (editable != null) return;
      if (element is StatefulElement && element.state is EditableTextState) {
        editable = element.state as EditableTextState;
        return;
      }
      element.visitChildren(visit);
    }

    (context as Element).visitChildren(visit);
    return editable?.renderEditable.getPositionForPoint(global).offset;
  }

  Future<void> _openPicker() async {
    if (!widget.enabled) return;
    final picked = await showTimePicker(
      context: context,
      anchorPoint: foldAnchorPoint(context),
      initialTime: widget.value ?? TimeOfDay.now(),
    );
    // The form may have gone while the picker was open.
    if (picked == null || !mounted) return;
    _externalText = _format(picked);
    _controller.text = _externalText;
    widget.onChanged(picked);
  }

  @override
  Widget build(BuildContext context) {
    final suffixChildren = <Widget>[];
    if (widget.clearable && widget.value != null && widget.enabled) {
      suffixChildren.add(
        IconButton(
          iconSize: 16,
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          icon: const Icon(Icons.close),
          tooltip: context.tr('clear'),
          onPressed: () {
            _controller.clear();
            _externalText = '';
            widget.onChanged(null);
          },
        ),
      );
    }
    suffixChildren.add(
      IconButton(
        iconSize: 16,
        visualDensity: VisualDensity.compact,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
        icon: const Icon(Icons.schedule),
        tooltip: context.tr('select_time'),
        onPressed: widget.enabled ? _openPicker : null,
      ),
    );

    final field = LabeledField(
      label: widget.labelText,
      child: TextField(
        controller: _controller,
        focusNode: _focusNode,
        enabled: widget.enabled,
        autofocus: widget.autofocus,
        textAlignVertical: TextAlignVertical.center,
        // The size and padding of [InDateField], which it nearly always sits
        // beside: at its own smaller ones it came out 12 px shorter.
        style: const TextStyle(fontSize: 14),
        decoration: InputDecoration(
          isDense: true,
          labelText: widget.labelText,
          hintText: _hint(context),
          contentPadding: EdgeInsets.symmetric(
            horizontal: InSpacing.md(context),
            vertical: InSizes.fieldPadV,
          ),
          border: inFieldBorder(context.inTheme, radius: InRadii.r1),
          suffixIcon: Row(
            mainAxisSize: MainAxisSize.min,
            children: suffixChildren,
          ),
          suffixIconConstraints: const BoxConstraints(
            minWidth: 28,
            minHeight: 28,
          ),
        ),
        onEditingComplete: _onEnter,
      ),
    );
    return Listener(
      onPointerSignal: _onPointerSignal,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: field,
      ),
    );
  }
}

/// How far a smooth wheel travels for one step.
const double _kWheelStep = 20;

/// One part of a time as `formatTimeOfDay` writes it: `13:45`, `1:45 PM`.
enum _TimePart {
  hour,
  minute,
  period;

  /// The part [offset] falls in.
  static _TimePart at(String text, int offset) {
    if (offset <= text.indexOf(':')) return hour;
    final space = text.indexOf(' ');
    return space < 0 || offset <= space ? minute : period;
  }

  (int, int) rangeIn(String text) {
    final colon = text.indexOf(':');
    final space = text.indexOf(' ');
    return switch (this) {
      hour => (0, colon),
      minute => (colon + 1, space < 0 ? text.length : space),
      period => (space + 1, text.length),
    };
  }

  /// Minutes carry into the hour, so 13:59 goes on to 14:00; the day wraps.
  TimeOfDay step(TimeOfDay from, int delta) {
    final minutes = switch (this) {
      hour => 60 * delta,
      minute => delta,
      period => 12 * 60 * delta,
    };
    final total = (from.hour * 60 + from.minute + minutes) % (24 * 60);
    return TimeOfDay(hour: total ~/ 60, minute: total % 60);
  }
}
