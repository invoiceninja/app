import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/guide_shot_flags.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/detail/entity_detail_actions_row.dart';
import 'package:admin/ui/core/detail/entity_quick_actions.dart';
import 'package:admin/ui/core/dialogs/confirm_action_dialog.dart';
import 'package:admin/ui/features/help/guide_shot_tree.dart';

/// How a record-bound dialog is opened: through the action the record on
/// screen already offers, so the shot shows exactly what a tap shows.
class GuideRecordDialog {
  const GuideRecordDialog(this.kinds, {this.submenu = false});

  /// The `EntityActionItem.kind`s that open it, by enum name (`runTemplate`)
  /// or a bulk action's id (`run_template`).
  final Set<String> kinds;

  /// The action is a group (Clone's fly-out): its sub-menu is opened.
  final bool submenu;
}

/// The dialogs the screenshot tool opens through a record's own actions, and
/// how — the record-bound half of `GuideShotHooks.openDialog`'s registry.
/// Capture builds only (`GuideShotFlags.enabled`).
///
/// Keys are the guide's `@name`s without the `@`. The ones in `HelpDialogs`
/// are claimed by the guide (`prompt-flutter.md` item 3); [unclaimed] are
/// proposed and **not** help topics until the guide claims them, so they stay
/// out of `HelpDialogs` and its export.
abstract final class GuideShotDialogs {
  /// Proposed names the guide has not claimed yet, with the help topic each
  /// would take (`<root>.@<name>`).
  static const Map<String, String> unclaimed = {
    'enter_payment': 'invoices.@enter_payment',
    'apply_payment': 'payments.@apply_payment',
    'apply_credit': 'credits.@apply_credit',
    'refund': 'payments.@refund',
    'clone': '*.@clone',
    'convert_to_invoice': 'quotes.@convert_to_invoice',
    'convert_to_project': 'quotes.@convert_to_project',
    'convert_to_purchase_order': '*.@convert_to_purchase_order',
    'convert_to_expense': 'purchase_orders.@convert_to_expense',
    'new_transaction_rule': 'transaction_rules.@new_transaction_rule',
    'company_menu': 'app.@company_menu',
  };

  /// The record-bound dialogs, by name.
  static const Map<String, GuideRecordDialog> record = {
    // Claimed.
    'run_template': GuideRecordDialog({'runTemplate', 'run_template'}),
    'merge': GuideRecordDialog({'merge'}),
    'merge_into': GuideRecordDialog({'merge'}),
    // The guided send: the record's Send Email screen.
    'send_email': GuideRecordDialog({'sendEmail'}),
    'add_comment': GuideRecordDialog({'addComment'}),
    'bulk_update': GuideRecordDialog({'bulk_update'}),
    // Proposed.
    'enter_payment': GuideRecordDialog({'enterPayment', 'enter_payment'}),
    'apply_payment': GuideRecordDialog({'apply'}),
    'apply_credit': GuideRecordDialog({'applyToInvoice'}),
    'refund': GuideRecordDialog({'refund'}),
    'clone': GuideRecordDialog({'cloneGroup', 'clone'}, submenu: true),
    'convert_to_invoice': GuideRecordDialog({'convertToInvoice'}),
    'convert_to_project': GuideRecordDialog({'convertToProject'}),
    'convert_to_purchase_order': GuideRecordDialog({'convertToPurchaseOrder'}),
    'convert_to_expense': GuideRecordDialog({'convertToExpense'}),
  };

  // ---------------------------------------------------------------------------
  // The record's actions
  // ---------------------------------------------------------------------------

  /// The action surfaces on screen, the record's own first (its header bar
  /// and quick actions), then an editor's bar, then a list selection's.
  static List<({Element element, List<EntityActionItem<Object?>> items})>
  surfaces() {
    final record =
        <({Element element, List<EntityActionItem<Object?>> items})>[];
    final bars = <({Element element, List<EntityActionItem<Object?>> items})>[];
    for (final e in GuideShotTree.elements()) {
      final w = e.widget;
      if (w is EntityDetailActionsRow) {
        record.add((element: e, items: [...w.items]));
      } else if (w is EntityQuickActions) {
        record.add((element: e, items: [for (final q in w.priority) q.item]));
      } else if (w is EntityOverflowActionBar) {
        bars.add((element: e, items: [...w.items]));
      }
    }
    return [...record, ...bars];
  }

  /// The name an item's kind goes by: an enum's name, a bulk action's id.
  static String kindName(Object? kind) => kind is Enum ? kind.name : '$kind';

  /// The first item, anywhere on [surfaces] (group fly-outs included), whose
  /// kind is one of [kinds] and that can run now. [groupsOnly] takes only a
  /// group (an item with a fly-out).
  static ({Element element, EntityActionItem<Object?> item})? find(
    Set<String> kinds, {
    bool groupsOnly = false,
  }) {
    for (final s in surfaces()) {
      final item = _findIn(s.items, kinds, groupsOnly);
      if (item != null) return (element: s.element, item: item);
    }
    return null;
  }

  /// What [spec] opens from: for a fly-out ([GuideRecordDialog.submenu]) the
  /// group on any surface first — an invoice's quick actions show the Clone
  /// group's plain `clone` as a tile, and that tile, ahead of the bar in the
  /// tree, would open the clone editor instead of the fly-out — then any item
  /// of its kinds (a client's Clone has no fly-out).
  static ({Element element, EntityActionItem<Object?> item})? findFor(
    GuideRecordDialog spec,
  ) =>
      (spec.submenu ? find(spec.kinds, groupsOnly: true) : null) ??
      find(spec.kinds);

  static EntityActionItem<Object?>? _findIn(
    List<EntityActionItem<Object?>> items,
    Set<String> kinds,
    bool groupsOnly,
  ) {
    for (final item in items) {
      if (kinds.contains(kindName(item.kind)) &&
          item.enabled &&
          (!groupsOnly || item.hasChildren)) {
        return item;
      }
      final children = item.children;
      if (children != null) {
        final nested = _findIn(children, kinds, groupsOnly);
        if (nested != null) return nested;
      }
    }
    return null;
  }

  /// Opens [spec] from the record on screen. A confirmed verb (Convert to
  /// Invoice) shows only its "Are you sure?" dialog — its answer is thrown
  /// away, so nothing runs whatever the dialog is closed with. Any other runs
  /// the item's own tap, which opens a dialog or a screen and saves nothing
  /// until its own button is pressed. False when no such action is on
  /// screen.
  static Future<bool> openFromRecord(
    BuildContext context,
    GuideRecordDialog spec,
  ) async {
    if (!GuideShotFlags.enabled) return false;
    final found = findFor(spec);
    if (found == null) return false;
    final item = found.item;
    if (item.hasChildren) {
      return spec.submenu && await openGroup(found.element, item);
    }
    if (item.confirm) {
      unawaited(
        showConfirmActionDialog(
          context,
          title: item.label,
          message: item.confirmMessageKey == null
              ? null
              : context.tr(item.confirmMessageKey!),
          subject: item.confirmSubject,
          destructive: item.isDestructive,
        ),
      );
      return true;
    }
    // Unconfirmed, so this is the item's own tap.
    final tap = guardedOnTap(context, item);
    if (tap == null) return false;
    tap();
    return true;
  }

  /// Opens [group]'s fly-out: the menu on [surface] holding it, then the
  /// group itself; or, where the bar spreads the group as its own button, that
  /// button's menu.
  static Future<bool> openGroup(
    Element surface,
    EntityActionItem<Object?> group,
  ) async {
    if (!GuideShotFlags.enabled) return false;
    // The children drawn: a phone lists them in the menu itself, in place of
    // the group (`EntityActionItem.menuChildrenFor`), and a hidden one (a
    // module turned off) is not among them.
    final childLabels = {
      for (final c in group.children!)
        if (c.isVisible) c.label,
    };
    for (final e in GuideShotTree.below(surface)) {
      final anchor = e.widget;
      if (anchor is! MenuAnchor ||
          anchor.controller == null ||
          !GuideShotTree.hittable(e)) {
        continue;
      }
      final labels = anchor.menuChildren.map(_menuLabel).toSet();
      if (labels.containsAll(childLabels)) {
        anchor.controller!.open();
        await frames();
        return true;
      }
      if (labels.contains(group.label)) {
        anchor.controller!.open();
        await frames();
        final sub = _onScreen(
          (w) => w is SubmenuButton && _menuLabel(w) == group.label,
        );
        if (sub == null) return false;
        await tap(sub);
        await frames();
        return true;
      }
    }
    return false;
  }

  static String? _menuLabel(Widget w) {
    final child = switch (w) {
      SubmenuButton(:final child) => child,
      MenuItemButton(:final child) => child,
      _ => null,
    };
    return child is Text ? child.data : null;
  }

  static Element? _onScreen(bool Function(Widget w) test) {
    Element? found;
    for (final e in GuideShotTree.elements()) {
      if (test(e.widget) && GuideShotTree.rectOf(e) != null) found = e;
    }
    return found;
  }

  // ---------------------------------------------------------------------------
  // Taps
  // ---------------------------------------------------------------------------

  /// Types [text] into the field [field] is or holds, replacing what is
  /// there, as the keyboard would: the field's own `onChanged` runs. Never
  /// submits it.
  static bool type(Element field, String text) {
    if (!GuideShotFlags.enabled) return false;
    for (final e in GuideShotTree.below(field)) {
      if (e is StatefulElement && e.state is EditableTextState) {
        (e.state as EditableTextState).userUpdateTextEditingValue(
          TextEditingValue(
            text: text,
            selection: TextSelection.collapsed(offset: text.length),
          ),
          SelectionChangedCause.keyboard,
        );
        return true;
      }
    }
    return false;
  }

  static int _pointer = 7000;

  /// Taps the middle of [element], as a finger would.
  static Future<bool> tap(Element element) async {
    if (!GuideShotFlags.enabled) return false;
    final rect = GuideShotTree.rectOf(element);
    if (rect == null) return false;
    final at = rect.center;
    final pointer = _pointer++;
    GestureBinding.instance.handlePointerEvent(
      PointerDownEvent(
        pointer: pointer,
        position: at,
        kind: PointerDeviceKind.touch,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    GestureBinding.instance.handlePointerEvent(
      PointerUpEvent(
        pointer: pointer,
        position: at,
        kind: PointerDeviceKind.touch,
      ),
    );
    return true;
  }

  static Future<void> frames() async {
    for (var i = 0; i < 3; i++) {
      SchedulerBinding.instance.scheduleFrame();
      await SchedulerBinding.instance.endOfFrame;
    }
  }
}
