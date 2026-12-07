import 'package:flutter/widgets.dart';

import 'package:admin/app/env.dart';

/// What Enter does next in a field that has nothing to submit — a date, a
/// time (invoiceninja/app#235): the caret moves to the next text field, as
/// Tab would but past the icons between (the date field's own × and calendar
/// among them). The field's own commit on Enter is the caller's.
///
/// At the last text field, and on touch, where Enter is the soft keyboard's
/// Done and means "put the keyboard away", the field is left unfocused — what
/// a `TextField` does by default.
void focusNextField(FocusNode from) {
  final scope = from.nearestScope;
  final context = from.context;
  if (Env.isTouchPrimary || scope == null || context == null) {
    from.unfocus();
    return;
  }
  // Focus moves are applied on a microtask, so this walk is never seen: the
  // scope knows its new child at once, and only where it ends takes effect.
  // Coming round to the scope's first stop is the wrap past its end.
  final first = FocusTraversalGroup.of(
    context,
  ).findFirstFocus(from, ignoreCurrentFocus: true);
  final seen = <FocusNode>{from};
  var at = from;
  while (at.nextFocus()) {
    final next = scope.focusedChild;
    if (next == null || identical(next, first) || !seen.add(next)) break;
    if (_isTextField(next)) return;
    at = next;
  }
  from
    ..requestFocus()
    ..unfocus();
}

bool _isTextField(FocusNode node) =>
    node.context?.findAncestorStateOfType<EditableTextState>() != null;
