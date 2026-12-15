import 'package:flutter/widgets.dart';

import 'package:admin/app/env.dart';

/// Whether a create form's first field takes the focus as the form opens, so
/// a keyboard user can type straight away (invoiceninja/app#250).
///
/// **Pointer devices only.** On a phone or tablet the focus raises the soft
/// keyboard over half of a form the user has not looked at yet, and on a
/// picker it would do that for a field the user may mean to tap through
/// instead. Gated on the platform, not the viewport, like every other touch
/// decision (`Env.isTouchPrimary`): a narrow desktop window still has a
/// keyboard. **Never on edit.** Docs: `docs/create-form-focus.md`.
bool createAutofocus(bool isCreate) => isCreate && !Env.isTouchPrimary;

/// Whether a field that focuses itself late — after its data loads, rather
/// than as it mounts — may still take [node] the focus: only while the focus
/// is at rest above it (nothing focused, or an ancestor such as the edit
/// form's own resting owner), never from a dialog, the command palette, the
/// AI assistant or a field the user has already moved to. The same test
/// `Focus.autofocus` makes by asking whether its scope has focused anything,
/// stated for a request that comes after the scope's owner has claimed.
bool focusIsAtRestAbove(FocusNode node) {
  final primary = FocusManager.instance.primaryFocus;
  return primary == null || node.ancestors.contains(primary);
}
