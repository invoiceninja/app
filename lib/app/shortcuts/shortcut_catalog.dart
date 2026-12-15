import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:admin/app/shortcuts/key_binding.dart';
import 'package:admin/domain/entity_type.dart';

/// Where a shortcut is active. v1 makes only [global] shortcuts customizable;
/// the per-screen leaf shortcuts (list `N`/`E`, pane `F`/`J`/`K`, edit `⌘S`)
/// still live in their scaffolds as fixed `const` maps — they're enumerated
/// here for the help dialog only once migrated. Kept as an enum so the
/// controller's `activatorsFor(scope)` and the settings grouping can widen
/// later without a data-model change.
enum ShortcutScope { global }

/// Grouping in the settings screen + help dialog.
enum ShortcutGroup { general, create }

/// One entry in the shortcut catalog — the single source of truth feeding the
/// real key handling, the hold-modifier hint bar, and the `?` help dialog.
@immutable
class ShortcutDef {
  const ShortcutDef({
    required this.id,
    required this.labelKey,
    required this.group,
    required this.scope,
    this.defaultBinding,
    this.entityType,
  });

  /// Stable persistence key — stored verbatim in the keyboard-shortcuts
  /// device preference (`DevicePrefKeys.keyboardShortcuts`). **Never rename**
  /// (a rename orphans a user's saved override).
  final String id;

  /// Localization key for the human label.
  final String labelKey;

  final ShortcutGroup group;
  final ShortcutScope scope;

  /// The out-of-the-box binding, or null for an action that ships **unbound**
  /// (the 15 React "create X" actions — they fire only once the user assigns a
  /// key). A user override (including an explicit "cleared") layers over this in
  /// the controller.
  final KeyBinding? defaultBinding;

  /// Set for `create` actions — the shell resolves this to the entity's
  /// `newRoute` via the registry when the shortcut fires.
  final EntityType? entityType;
}

/// Stable action ids (also the persistence keys). Referenced by the shell when
/// it builds the `actionId → Intent` map for `activatorsFor`.
class ShortcutActionIds {
  static const openCompanyPicker = 'open_company_picker';
  static const openCommandPalette = 'open_command_palette';
  static const toggleSidebar = 'toggle_sidebar';
  static const openSettings = 'open_settings';
  static const openKeyboardShortcuts = 'open_keyboard_shortcuts';
  static const focusSearch = 'focus_search';
  static const openAssistant = 'open_assistant';
  static const openHelp = 'open_help';

  /// Stable snake-cased id for a create action (e.g. `create_recurring_invoice`,
  /// `create_transaction`). Snake-cased so it matches the app's wire/l10n
  /// conventions and never changes — it's a persistence key.
  static String create(EntityType type) => 'create_${_snakeEntityName(type)}';
}

/// camelCase [EntityType.name] → snake_case (`recurringInvoice` →
/// `recurring_invoice`). Matches the `new_*` / `create_*` key conventions.
String _snakeEntityName(EntityType type) => type.name.replaceAllMapped(
  RegExp('[A-Z]'),
  (m) => '_${m[0]!.toLowerCase()}',
);

/// Entity types that get a "create X" shortcut, in a sensible menu order. Every
/// one must have a `newRoute` in the entity registry (verified by the shell at
/// resolve time). `document` is excluded — no standalone create route.
const List<EntityType> kCreateShortcutEntities = <EntityType>[
  EntityType.client,
  EntityType.invoice,
  EntityType.quote,
  EntityType.credit,
  EntityType.payment,
  EntityType.recurringInvoice,
  EntityType.expense,
  EntityType.recurringExpense,
  EntityType.vendor,
  EntityType.purchaseOrder,
  EntityType.product,
  EntityType.project,
  EntityType.task,
  EntityType.transaction,
];

/// Localization key for a create action's entity (`new_client`,
/// `new_recurring_invoice`, `new_transaction`, …).
String _createLabelKey(EntityType type) => 'new_${_snakeEntityName(type)}';

/// The full catalog. Seven of the 8 general shortcuts carry a default binding
/// (Switch company ships unbound); the create actions ship unbound (`defaultBinding: null`).
/// Open AI assistant is listed only where the assistant is offered.
final List<ShortcutDef> kShortcutCatalog = <ShortcutDef>[
  // ⌘K / Ctrl+K is the convention for "search / jump to anything" (Slack,
  // Linear, GitHub, Notion, Discord), so it opens the palette. Switch company
  // ships unbound and is reached from the palette instead — every chord that
  // would suit it is taken by some browser (docs/keyboard.md).
  ShortcutDef(
    id: ShortcutActionIds.openCommandPalette,
    labelKey: 'search_everything',
    group: ShortcutGroup.general,
    scope: ShortcutScope.global,
    defaultBinding: KeyBinding.logical(
      LogicalKeyboardKey.keyK.keyId,
      usesPrimary: true,
    ),
  ),
  // ⌘J / Ctrl+J opens the AI assistant (docs/ai-assistant.md). Chrome and
  // Firefox on Windows and Linux keep Ctrl+J for their downloads page; it is
  // rebindable, and the sidebar row always opens the panel.
  ShortcutDef(
    id: ShortcutActionIds.openAssistant,
    labelKey: 'assistant',
    group: ShortcutGroup.general,
    scope: ShortcutScope.global,
    defaultBinding: KeyBinding.logical(
      LogicalKeyboardKey.keyJ.keyId,
      usesPrimary: true,
    ),
  ),
  const ShortcutDef(
    id: ShortcutActionIds.openCompanyPicker,
    labelKey: 'switch_company',
    group: ShortcutGroup.general,
    scope: ShortcutScope.global,
  ),
  ShortcutDef(
    id: ShortcutActionIds.toggleSidebar,
    labelKey: 'toggle_sidebar',
    group: ShortcutGroup.general,
    scope: ShortcutScope.global,
    defaultBinding: KeyBinding.logical(
      LogicalKeyboardKey.keyB.keyId,
      usesPrimary: true,
    ),
  ),
  ShortcutDef(
    id: ShortcutActionIds.openSettings,
    labelKey: 'settings',
    group: ShortcutGroup.general,
    scope: ShortcutScope.global,
    defaultBinding: KeyBinding.logical(
      LogicalKeyboardKey.comma.keyId,
      usesPrimary: true,
    ),
  ),
  const ShortcutDef(
    id: ShortcutActionIds.openKeyboardShortcuts,
    labelKey: 'keyboard_shortcuts',
    group: ShortcutGroup.general,
    scope: ShortcutScope.global,
    defaultBinding: KeyBinding.character('?'),
  ),
  // F1 opens help for the screen, or the dialog, the user is on — the
  // desktop convention. Bound above the router (`HelpShortcutHost`), not in
  // the shell, so it answers inside a dialog too.
  ShortcutDef(
    id: ShortcutActionIds.openHelp,
    labelKey: 'help',
    group: ShortcutGroup.general,
    scope: ShortcutScope.global,
    defaultBinding: KeyBinding.logical(LogicalKeyboardKey.f1.keyId),
  ),
  const ShortcutDef(
    id: ShortcutActionIds.focusSearch,
    labelKey: 'focus_search',
    group: ShortcutGroup.general,
    scope: ShortcutScope.global,
    defaultBinding: KeyBinding.character('/'),
  ),
  for (final type in kCreateShortcutEntities)
    ShortcutDef(
      id: ShortcutActionIds.create(type),
      labelKey: _createLabelKey(type),
      group: ShortcutGroup.create,
      scope: ShortcutScope.global,
      entityType: type,
      // defaultBinding: null — ships unbound (React parity).
    ),
];

/// Lookup by action id.
final Map<String, ShortcutDef> kShortcutCatalogById = {
  for (final d in kShortcutCatalog) d.id: d,
};
