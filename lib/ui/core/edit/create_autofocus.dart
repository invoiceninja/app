import 'package:flutter/widgets.dart';

import 'package:admin/app/env.dart';
import 'package:admin/ui/core/widgets/focus_owner_keeper.dart';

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
///
/// Focus resting on a surface *beside* the field counts as at rest too: a form
/// in the slide-over pane opens next to its list, and until the pane's own
/// owner claims, the list's resting node still holds the focus
/// (invoiceninja/app#276). Only for a field on stage — a form left behind in a
/// hidden branch must not take the keyboard from the list the user is on.
bool focusIsAtRestAbove(FocusNode node) {
  final primary = FocusManager.instance.primaryFocus;
  if (primary == null || node.ancestors.contains(primary)) return true;
  final context = node.context;
  return context != null &&
      FocusOwnerKeeper.isRestingOwner(primary) &&
      TickerMode.getValuesNotifier(context).value.enabled;
}
