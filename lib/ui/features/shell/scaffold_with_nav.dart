import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/recording_platform.dart';
import 'package:admin/ui/core/widgets/last_frame_boundary.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/entity_modules.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/nav_history_controller.dart';
import 'package:admin/app/shell_mounted_notifier.dart';
import 'package:admin/app/assistant_controller.dart';
import 'package:admin/app/help_panel_controller.dart';
import 'package:admin/ui/features/help/open_help.dart';
import 'package:admin/app/services.dart';
import 'package:admin/ui/features/assistant/assistant_host.dart';
import 'package:admin/ui/features/assistant/assistant_return.dart';
import 'package:admin/app/shortcut_hint_controller.dart';
import 'package:admin/app/shortcuts/keyboard_shortcuts_controller.dart';
import 'package:admin/app/shortcuts/shortcut_catalog.dart';
import 'package:admin/data/models/domain/enabled_modules.dart';
import 'package:admin/domain/entity_registry.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/leader_shortcuts.dart';
import 'package:admin/domain/quick_create.dart';
import 'package:admin/domain/tasks/tasks_view_mode.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/utils/history_back.dart';
import 'package:admin/ui/core/utils/find_chord.dart';
import 'package:admin/ui/core/utils/undo_chord.dart';
import 'package:admin/ui/core/utils/platform_modifier.dart';
import 'package:admin/ui/core/utils/text_input_focus.dart';
import 'package:admin/ui/core/widgets/cloudflare_banner.dart';
import 'package:admin/data/prefs/device_pref.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/ui/core/widgets/certificate_banner.dart';
import 'package:admin/ui/core/widgets/focus_owner_keeper.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/offline_banner.dart';
import 'package:admin/ui/core/widgets/session_expiry_banner.dart';
import 'package:admin/ui/core/widgets/web_app_banner.dart';
import 'package:admin/ui/features/settings/views/advanced/debug_panel_section.dart';
import 'package:admin/ui/features/shell/branch_company_gate.dart';
import 'package:admin/ui/features/shell/widgets/focus_filter_banner.dart';
import 'package:admin/ui/features/shell/widgets/in_sidebar.dart';
import 'package:admin/ui/features/shell/widgets/shell_banners.dart';
import 'package:admin/ui/features/shell/widgets/command_palette.dart';
import 'package:admin/ui/features/shell/widgets/keyboard_shortcuts_dialog.dart';
import 'package:admin/ui/features/shell/widgets/nav_history_buttons.dart';
import 'package:admin/ui/features/shell/widgets/window_caption_strip.dart';
import 'package:admin/ui/features/shell/widgets/show_company_picker.dart';
import 'package:admin/ui/features/shell/widgets/system_back_gate.dart';
import 'package:admin/ui/features/shell/widgets/sync_event_listener.dart';
import 'package:admin/data/services/local_notifications.dart';
import 'package:admin/ui/features/tasks/widgets/budget_alert_host.dart';
import 'package:admin/ui/features/tasks/widgets/idle_host.dart';
import 'package:admin/ui/features/tasks/widgets/reminder_host.dart';
import 'package:admin/ui/features/tasks/widgets/running_timer_pill.dart';
import 'package:admin/ui/core/utils/router_state.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/toast_host.dart';
import 'package:admin/ui/features/clients/widgets/client_limit.dart';
import 'package:admin/ui/core/guide_keys.dart';
import 'package:admin/ui/features/tasks/widgets/timesheets_reminder_host.dart';

/// Persistent shell for the authenticated app.
///
/// Hosts the active [StatefulNavigationShell] branch and renders
/// width-appropriate navigation: the v2 design `InSidebar` on wide layouts,
/// and on narrow ones a passthrough where each top-level screen supplies its
/// own `Scaffold` with `drawer: AppDrawer()` + a `DrawerHamburger`.
///
/// There is **no bottom navigation bar** — `NavigationBar` /
/// `BottomNavigationBar` / `NavigationRail` appear nowhere in `lib/`. Mobile
/// navigation is drawer-only. (This doc and `adaptive.dart` both used to
/// claim a bottom bar that never shipped; the `MobileTopBar` it named was
/// deprecated, unreferenced, and has been deleted.)
///
/// Global keyboard shortcuts live here:
/// - `⌘K` / `Ctrl+K` opens the global command palette (the convention in
///   Slack, Linear, GitHub, Notion); Switch company ships unbound and is
///   reached from the palette.
/// - `⌘B` / `Ctrl+B` toggles the wide-layout sidebar.
/// - `⌘,` / `Ctrl+,` opens Settings (macOS Preferences convention).
/// - `?` opens the Keyboard Shortcuts helper dialog.
/// - `/` focuses the active list screen's token search field (no-op on
///   screens without one).
/// - `G` followed by a letter (`D`/`C`/`I`/`P`/`S`/`T`) jumps to the
///   matching sidebar branch (Dashboard / Clients / Invoices / Products
///   / Settings / Tasks). Leader-key sequence with a 1.5 s window.
///
/// `?` and `/` use [CharacterActivator] so they fire on the produced
/// character, layout-independently — `Shift+/` on US, `Shift+Comma` on
/// AZERTY, etc. Letter activators (`⌘B`, `G + letter`) use
/// [SingleActivator] on logical keys (no layout ambiguity).
///
/// All of it — the map, the leader, and every per-screen `Shortcuts` below —
/// is reachable only while primary focus stays at or below the shell's own
/// focus node, which is why the whole subtree is wrapped in a
/// [FocusOwnerKeeper]. Read that class before changing anything about focus
/// here: the failure it prevents is app-wide, silent, and un-recoverable
/// without a mouse click.
class ScaffoldWithNav extends StatefulWidget {
  const ScaffoldWithNav({required this.navigationShell, super.key});

  final StatefulNavigationShell navigationShell;

  @override
  State<ScaffoldWithNav> createState() => _ScaffoldWithNavState();
}

class _ScaffoldWithNavState extends State<ScaffoldWithNav> {
  // Leader-key state. `_leaderTimer != null` means "G was pressed; the
  // next plain letter within the timeout is interpreted as a branch
  // selector." Timeout matches GitHub's leader-key convention; users get
  // 1.5 s to complete the sequence before it resets silently.
  Timer? _leaderTimer;
  static const Duration _kLeaderTimeout = Duration(milliseconds: 1500);

  /// The shell's resting focus owner — the node the leader `Focus` below is
  /// built with. Retained (rather than the anonymous one `Focus` would create)
  /// so [FocusOwnerKeeper] can put focus back on it. `autofocus: true` seeds it
  /// once and can never re-seed it, and every shortcut in the app is dead while
  /// primary focus sits above this node, because Flutter walks *up* from
  /// primary focus and never down. See [FocusOwnerKeeper] for the four ways
  /// that happens.
  final FocusNode _shellFocus = FocusNode(debugLabel: 'shell');

  /// Shared with `AppDrawer` via Provider — resets a branch's preserved
  /// stack when it is re-entered under a different company (see
  /// [BranchCompanyGate]).
  final BranchCompanyGate _branchGate = BranchCompanyGate();

  /// Token + captured controller for the always-available global
  /// shortcut-hint scope (registered in [initState], removed in [dispose]).
  /// Registered imperatively rather than via a build-tree `ShortcutHintScope`
  /// so we don't wrap the entire shell subtree.
  final Object _globalHintToken = Object();
  late final ShortcutHintController _shortcutHints;
  late final KeyboardShortcutsController _keyboardShortcuts;
  late final ShellMountedNotifier _shellMounted;

  /// Null in a test that provides none.
  late final AssistantController? _assistant;
  bool _assistantOffered = false;

  /// Which bottom corner of the content the floating timer pill sits in — the
  /// user moves it (`RunningTimerPill`'s grip), and the pill writes the same
  /// device preference.
  late final DevicePref<bool> _timerPillAtStart;

  @override
  void initState() {
    super.initState();
    _timerPillAtStart = DevicePref<bool>(
      context.read<Services>().devicePrefs,
      DevicePrefKeys.timerPillAtStart,
      fallback: false,
    );
    // Stamp every branch with the mount-time company so branches first
    // entered outside _goBranch (the boot branch, cross-branch go()) still
    // reset correctly on their first re-entry after a company switch.
    _branchGate.seedAll(
      branchCount: kBranchOrder.length,
      companyId:
          context.read<Services>().auth.session.value?.currentCompanyId ?? '',
    );
    _shortcutHints = context.read<Services>().shortcutHints;
    _keyboardShortcuts = context.read<Services>().keyboardShortcuts;
    // Tell the frameless Windows/Linux title bar that the sidebar rail exists,
    // so its leading segment can match the rail's width and colour. Held as a
    // field because `dispose` must not touch inherited widgets. The notifier
    // defers its own notification, which is load-bearing: the listener sits
    // ABOVE the router and has already been built this frame.
    _shellMounted = context.read<Services>().shellMounted;
    _shellMounted.value = true;
    // The first registration is [didChangeDependencies]' — the history arrows'
    // glyphs need the reading direction, which `initState` may not depend on.
    // Re-register when a binding changes so the hold-modifier bar always shows
    // the user's current chords (unified with the live Shortcuts map + dialog).
    _keyboardShortcuts.addListener(_refreshGlobalHints);
    // The assistant's chord is listed only while it is offered, which a
    // refresh or a company switch can change.
    _assistant = context.read<AssistantController?>();
    _assistantOffered = _assistant?.entry.offersShortcut ?? false;
    _assistant?.addListener(_onAssistant);
  }

  void _onAssistant() {
    final offered = _assistant?.entry.offersShortcut ?? false;
    if (offered == _assistantOffered) return;
    _assistantOffered = offered;
    _refreshGlobalHints();
  }

  /// The reading direction [_globalShortcutHints] last drew the history arrows
  /// for. Null until [didChangeDependencies] first runs.
  TextDirection? _hintDirection;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Back is ⌘/Alt+→ in a right-to-left locale (see [historyArrowGoesBack]),
    // so a direction change — a language switch, or the debug Force RTL
    // switch — redraws the hint bar's arrows.
    final direction = Directionality.of(context);
    if (direction == _hintDirection) return;
    _hintDirection = direction;
    _shortcutHints.register(_globalHintToken, _globalShortcutHints());
  }

  void _refreshGlobalHints() {
    if (!mounted) return;
    _shortcutHints.register(_globalHintToken, _globalShortcutHints());
  }

  /// The global modifier shortcuts surfaced in the hold-modifier hint bar.
  /// Built from the resolved bindings (override → catalog default) so it stays
  /// in lock-step with the live `Shortcuts` map + the `?` dialog. Only chords
  /// that use the platform primary modifier belong in a ⌘/Ctrl bar; the bare
  /// `?` / `/` shortcuts and unbound create actions are omitted.
  List<ShortcutHint> _globalShortcutHints() {
    final mod = platformModifierLabel();
    final hints = <ShortcutHint>[];
    for (final def in kShortcutCatalog) {
      if (def.scope != ShortcutScope.global) continue;
      if (def.id == ShortcutActionIds.openAssistant && !_assistantOffered) {
        continue;
      }
      final binding = _keyboardShortcuts.effectiveBinding(def.id);
      if (binding == null || !binding.usesPrimary) continue;
      hints.add(
        ShortcutHint(keys: binding.displayGlyphs(mod), labelKey: def.labelKey),
      );
    }
    // History back/forward is ⌘+Arrow on Apple but Alt+Arrow on
    // Windows/Linux — a *different* modifier — so only surface it in a
    // ⌘/Ctrl bar when it matches the platform modifier (macOS/iOS). Fixed +
    // non-remappable, so it's appended directly rather than via the catalog.
    if (platformHistoryModifierLabel() == mod) {
      final direction = _hintDirection ?? TextDirection.ltr;
      hints.add(
        ShortcutHint(
          keys: [
            mod,
            historyArrowGlyph(back: true, direction: direction),
          ],
          labelKey: 'go_back',
        ),
      );
      hints.add(
        ShortcutHint(
          keys: [
            mod,
            historyArrowGlyph(back: false, direction: direction),
          ],
          labelKey: 'go_forward',
        ),
      );
    }
    return hints;
  }

  /// Backs `⌘,`. The leader jumps resolve their branch through
  /// [kLeaderTargets] instead, so there is no per-destination field here.
  late final int? _settingsIndex = _indexOfFixed(FixedBranchKind.settings);

  static int? _indexOfFixed(FixedBranchKind kind) {
    final i = kBranchOrder.indexWhere(
      (b) => b is FixedBranch && b.kind == kind,
    );
    return i < 0 ? null : i;
  }

  static int? _indexOfEntity(EntityType type) {
    final i = kBranchOrder.indexWhere(
      (b) => b is EntityBranch && b.type == type,
    );
    return i < 0 ? null : i;
  }

  @override
  void dispose() {
    _timerPillAtStart.dispose();
    _leaderTimer?.cancel();
    // Clear the global latch if the shell unmounts mid-sequence (e.g. logout
    // during the leader window) so it can't strand single-key shortcuts off.
    leaderModeArmed = false;
    _keyboardShortcuts.removeListener(_refreshGlobalHints);
    _assistant?.removeListener(_onAssistant);
    _shortcutHints.unregister(_globalHintToken);
    _shellMounted.value = false;
    // `Focus` only disposes the node it created itself, never one handed in.
    _shellFocus.dispose();
    super.dispose();
  }

  // Last `module_off` label we surfaced a notice for. The router appends
  // `?module_off=<labelKey>` when it bounces a deep link / restored route off
  // a disabled module; we show a one-time, non-blocking notice on landing so
  // the user learns *why* they didn't resume where they left off, instead of a
  // silent teleport. Debounced because `build` re-runs on every navigation.
  String? _moduleOffNoticeShownFor;

  void _maybeNotifyModuleDisabled(BuildContext context) {
    final label = routerUriOf(context).queryParameters['module_off'];
    if (label == null || label.isEmpty) {
      _moduleOffNoticeShownFor = null;
      return;
    }
    if (_moduleOffNoticeShownFor == label) return;
    _moduleOffNoticeShownFor = label;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!context.mounted) return;
      Notify.info(
        context,
        context.tr('module_disabled_notice', {'module': context.tr(label)}),
      );
    });
  }

  Future<void> _goBranch(int index) async {
    final services = context.read<Services>();
    // Don't navigate into an entity branch whose module is disabled for the
    // active company (leader-key jump / saved-view shortcut). The router
    // redirect would bounce it anyway — this avoids the flash. Defensive:
    // index out of range falls through to the normal guard.
    if (index >= 0 && index < kBranchOrder.length) {
      final branch = kBranchOrder[index];
      if (branch is EntityBranch) {
        final me = services.auth.session.value?.currentCompany;
        final modules = me?.enabledModules ?? 0;
        if (!isEntityModuleEnabledForCompany(branch.type, modules)) return;
        // Nor one the sidebar draws no row for on permissions.
        if (!(me?.mayBrowse(branch.type) ?? true)) return;
      }
      // Reports is the one fixed branch the sidebar can omit outright, on
      // `view_reports` — so a leader jump has to honour the same permission or
      // `G R` reaches a screen the user has no row for. (The Pro lock beside
      // that row is only a hint; the row itself still navigates.)
      if (branch is FixedBranch && branch.kind == FixedBranchKind.reports) {
        final me = services.auth.session.value?.currentCompany;
        if (!(me?.can('view_reports') ?? false)) return;
      }
      // DocuNinja is hosted-only, and the sidebar draws no row for it on a
      // self-hosted server.
      if (branch is FixedBranch &&
          branch.kind == FixedBranchKind.docuninja &&
          !(services.auth.session.value?.isHosted ?? false)) {
        return;
      }
    }
    final guard = services.unsavedChangesGuard;
    if (!await guard.confirmIfDirty(context)) return;
    if (!context.mounted) return;
    // Re-entering a branch last visited under a different company must drop
    // its preserved stack (see [BranchCompanyGate]).
    final staleCompanyStack = _branchGate.shouldResetOnEnter(
      index: index,
      companyId: services.auth.session.value?.currentCompanyId ?? '',
    );
    widget.navigationShell.goBranch(
      index,
      initialLocation:
          staleCompanyStack ||
          index == widget.navigationShell.currentIndex ||
          entersAtInitialLocation(kBranchOrder.elementAtOrNull(index)),
    );
    announceBranchEntry(kBranchOrder.elementAtOrNull(index));
  }

  /// Whether [primary] is parked inside a branch that is no longer on screen.
  /// `StatefulShellRoute.indexedStack` keeps every visited branch mounted
  /// behind an `Offstage`, and `Offstage` does not move focus — so after a
  /// switch the outgoing branch can still hold focus, and being leaf-first, its
  /// `Shortcuts` then service a bare `N` / `E` / arrow aimed at the screen the
  /// user is actually looking at. Asked positively (is it in a *hidden* branch)
  /// rather than as "not in the active one", which would also catch the shell's
  /// own chrome — a tabbed-to sidebar row is in no branch at all.
  bool _focusInHiddenBranch(FocusNode? primary) {
    if (primary == null) return false;
    final shell = widget.navigationShell;
    final branches = shell.route.branches;
    for (var i = 0; i < branches.length; i++) {
      if (i == shell.currentIndex) continue;
      final node = branches[i].navigatorKey.currentState?.focusNode;
      if (node == null) continue;
      if (identical(primary, node) || primary.ancestors.contains(node)) {
        return true;
      }
    }
    return false;
  }

  void _enterLeaderMode() {
    _leaderTimer?.cancel();
    // Arm the global latch so descendant single-key shortcuts (list `N`, pane
    // `F`/`J`/`K`, Tasks `S`) stand down and the second key reaches this
    // handler instead of being consumed leaf-first (U3).
    leaderModeArmed = true;
    _leaderTimer = Timer(_kLeaderTimeout, () {
      _leaderTimer = null;
      leaderModeArmed = false;
    });
  }

  void _exitLeaderMode() {
    _leaderTimer?.cancel();
    _leaderTimer = null;
    leaderModeArmed = false;
  }

  /// The branch a leader second key jumps to, or null if the letter is
  /// unbound. Resolved through [kLeaderTargets] — the one copy of the table,
  /// shared with the sidebar's per-row hints and the `?` dialog.
  ///
  /// Matching on `keyLabel` rather than on `LogicalKeyboardKey` constants keeps
  /// the table free of a `flutter/services` import; for a letter the two are
  /// the same thing, since a logical key already *is* the character the user's
  /// layout produces.
  int? _leaderTarget(LogicalKeyboardKey key) {
    final target = leaderTargetForKey(key.keyLabel);
    if (target == null) return null;
    final entity = target.entity;
    return entity != null
        ? _indexOfEntity(entity)
        : _indexOfFixed(target.fixed!);
  }

  /// Leader-key key handler attached to the shell's focus node. Sees the
  /// raw event before the surrounding `Shortcuts` widget so `G` doesn't
  /// also feed back into a future single-letter activator if one is ever
  /// added.
  KeyEventResult _handleLeaderKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    final armed = _leaderTimer?.isActive ?? false;

    // Typing inside a text field always wins — the field types `g` etc. If the
    // leader was armed, the user has started typing instead of completing the
    // sequence, so cancel it now (don't leave `leaderModeArmed` set until the
    // timeout, which would keep single-key shortcuts stood down after they blur).
    if (isTextInputFocused()) {
      if (armed) _exitLeaderMode();
      return KeyEventResult.ignored;
    }

    // Modifier keys (Ctrl / Alt / Meta) suppress leader handling so
    // shortcuts like `⌘S` can pass through. Shift is allowed — capital
    // `G` is still semantically the letter `G`. A modifier combo mid-sequence
    // likewise abandons the leader, so cancel it rather than letting it linger.
    final hk = HardwareKeyboard.instance;
    if (hk.isControlPressed || hk.isAltPressed || hk.isMetaPressed) {
      if (armed) _exitLeaderMode();
      return KeyEventResult.ignored;
    }

    if (armed) {
      final index = _leaderTarget(event.logicalKey);
      _exitLeaderMode();
      if (index != null) {
        _goBranch(index);
        return KeyEventResult.handled;
      }
      // Invalid second key — silently cancel leader mode and let the
      // event bubble up so the user's normal binding (if any) runs.
      return KeyEventResult.ignored;
    }

    if (event.logicalKey == LogicalKeyboardKey.keyG) {
      _enterLeaderMode();
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  /// action id → the Intent to fire, handed to the controller's
  /// `activatorsFor`. Data only — the behavior lives in the Actions map below;
  /// built once. Create actions carry their entity type.
  static final Map<String, Intent> _globalIntents = <String, Intent>{
    ShortcutActionIds.openCompanyPicker: const _OpenCompanyPickerIntent(),
    ShortcutActionIds.openCommandPalette: const _OpenCommandPaletteIntent(),
    ShortcutActionIds.openAssistant: const _OpenAssistantIntent(),
    ShortcutActionIds.toggleSidebar: const _ToggleSidebarIntent(),
    ShortcutActionIds.openSettings: const _OpenSettingsIntent(),
    ShortcutActionIds.openKeyboardShortcuts:
        const _OpenKeyboardShortcutsIntent(),
    ShortcutActionIds.focusSearch: const _FocusSearchIntent(),
    for (final type in kCreateShortcutEntities)
      ShortcutActionIds.create(type): _CreateEntityIntent(type),
  };

  static final Map<String, Intent> _globalIntentsWithoutAssistant = {
    for (final MapEntry(:key, :value) in _globalIntents.entries)
      if (key != ShortcutActionIds.openAssistant) key: value,
  };

  /// Non-remappable global combos merged in after the catalog map: browser
  /// history back/forward. macOS uses ⌘+Arrow, Windows/Linux Alt+Arrow;
  /// registering all four is harmless (a ⌘ combo won't fire on Windows and
  /// vice-versa). Kept out of the catalog because one binding can't express
  /// the per-OS modifier split.
  ///
  /// The map names the physical arrow, not the direction through history: in
  /// a right-to-left locale Back is ⌘/Alt+→, following the `arrow_back` icon,
  /// which mirrors. The action resolves it against `Directionality` at
  /// invoke time ([historyArrowGoesBack]), so this map stays const.
  static const Map<ShortcutActivator, Intent> _fixedGlobalShortcuts =
      <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.arrowLeft, meta: true):
            _HistoryArrowIntent(AxisDirection.left),
        SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true):
            _HistoryArrowIntent(AxisDirection.left),
        SingleActivator(LogicalKeyboardKey.arrowRight, meta: true):
            _HistoryArrowIntent(AxisDirection.right),
        SingleActivator(LogicalKeyboardKey.arrowRight, alt: true):
            _HistoryArrowIntent(AxisDirection.right),
      };

  /// ⌘F / Ctrl+F where nothing below answers it: focus the screen's search
  /// field, as `/` does. A record or an editor with line items binds the same
  /// chord lower down to its own find, and that one wins; where its find is
  /// disabled (no line items), the chord falls through to here. Listed after
  /// the catalog, so a user who bound ⌘F to an action before it was reserved
  /// keeps it. Built once — see [findChordShortcuts].
  late final Map<ShortcutActivator, Intent> _findChordFallback =
      findChordShortcuts(intent: const FindFocusSearchIntent());

  /// ⌘Z / Ctrl+Z outside a text field runs the newest toast's Undo — the
  /// keyboard's way to an archive's only guard. Built once.
  late final Map<ShortcutActivator, Intent> _undoChord = undoChordShortcuts();

  /// Navigate to an entity's create route (fired by a `create_<entity>`
  /// shortcut). No-op when the entity has no create route, its module is
  /// disabled for the active company (mirrors [_goBranch] — avoids the flash of
  /// a router redirect), or the user lacks the `create_<entity>` permission
  /// (`mayCreateEntity`, the gate behind every `+`).
  Future<void> _createEntity(EntityType type) async {
    // A modal sheet lives in THIS navigator (`showModalBottomSheet` defaults to
    // `useRootNavigator: false`, and all but one call site takes that default),
    // so it sits inside this `Shortcuts` subtree and a bare-letter binding would
    // still fire — swapping the route out from under the open sheet. Dialogs
    // use the root navigator and are unaffected either way.
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
    final services = context.read<Services>();
    final route = services.entityRegistry[type]?.newRoute;
    if (route == null || route.isEmpty) return;
    // Don't navigate into an entity whose module is disabled for the active
    // company (mirrors [_goBranch] — avoids the flash of a router redirect).
    final me = services.auth.session.value?.currentCompany;
    final modules = me?.enabledModules ?? 0;
    if (!isEntityModuleEnabledForCompany(type, modules)) return;
    // Nor into a create form whose save the server would refuse: the list's
    // `+` and the dashboard's create menu ask for `create_<entity>` too.
    final mayCreate = mayCreateEntity(
      type,
      can: (p) => me?.can(p) ?? false,
      isAdmin: me?.isAdmin == true || me?.isOwner == true,
    );
    if (!mayCreate) return;
    // Same guard every other shell-level navigation runs: leaving a dirty
    // editor must prompt, not silently discard. Async like [_goBranch], which
    // is likewise invoked fire-and-forget from a shortcut action.
    if (!await services.unsavedChangesGuard.confirmIfDirty(context)) return;
    // `State.mounted` (not `context.mounted`) — `context` below is this
    // State's, and the analyzer only accepts the matching guard.
    if (!mounted) return;
    // The Free plan's client cap (docs/free-plan-limits.md).
    if (route == kNewClientRoute && interceptNewClientAtLimit(context)) return;
    context.go(route);
  }

  /// Whether the screen currently on stage mounts its create FAB regardless of
  /// pane width, which `runningTimerPillBottom` cannot tell from the width alone.
  ///
  /// Only the Tasks daily / weekly / calendar views do
  /// (`tasksViewAlwaysShowsFab`). Resolved the same way the Tasks screen resolves
  /// its own body — URL first, then the remembered preference — because a view
  /// restored from `nav_state` carries no `?view=` at all, and reading just the
  /// URL would leave the pill back on top of the FAB on exactly the path
  /// invoiceninja/app#133 exists to support.
  /// [remembered] is passed in rather than read off `Services` so the caller can
  /// supply it from a `ValueListenableBuilder`: the Tasks view toggle changes the
  /// preference **without a router notification** (it `go`s an unchanged
  /// location, which go_router treats as a no-op), so a `.value` read here would
  /// never be recomputed and the pill would stay where it was — leaving it on top
  /// of the FAB on the commonest route into those three views.
  bool _activeScreenAlwaysHasFab(
    BuildContext context,
    TasksViewMode? remembered,
  ) {
    final uri = routerUriOf(context);
    if (uri.path != '/tasks') return false;
    return tasksViewAlwaysShowsFab(
      resolveTasksViewMode(
        urlView: tasksViewModeFromQuery(uri.queryParameters['view']),
        remembered: remembered,
        // Deliberately not tracked, and deliberately erring one way. The bare
        // `/tasks` path IS locked to the plain list in two cases the URL path
        // does not show — a dashboard card's `ListFilterIntent` route `extra`,
        // and `?client_id=` — so this can answer "has a FAB" when the screen is
        // showing the list. That direction is the safe one: the cost is the pill
        // sitting 112 px up with nothing beneath it, where the opposite mistake
        // is a swallowed tap on `+`. Reading `extra` here would couple the shell
        // to the list's intent type for a purely cosmetic gain.
        locked: false,
      ),
    );
  }

  /// How far up the button back to the assistant sits: above the safe area and
  /// whatever the screen pins to its bottom (a totals bar, the phone's timer
  /// dock), as a toast does, and above the timer pill where it is in this
  /// corner ([abovePill]). With a pointer, low enough to leave the last row of a
  /// list its buttons.
  double _assistantReturnBottom(
    BuildContext context, {
    bool abovePill = false,
  }) =>
      (Env.isTouchPrimary ? 16 : 8) +
      MediaQuery.paddingOf(context).bottom +
      context.read<Services>().toasts.bottomInset.value +
      (abovePill ? 64 : 0);

  @override
  Widget build(BuildContext context) {
    // Outermost, and outside `_buildShell`'s LayoutBuilder so it covers the
    // wide and narrow branches alike: binds Android's back gesture to the same
    // history the sidebar arrows walk. `ScaffoldWithNav` is the
    // `StatefulShellRoute` page — the root navigator's route — which is exactly
    // where a last-resort back handler belongs (issue #39).
    // `FocusOwnerKeeper` sits here for the same reason: it is the one spot that
    // covers every branch of the shell, and its guards read the shell page's
    // own `ModalRoute`. Without it the whole keyboard layer below switches off
    // — silently, and until the user clicks — whenever primary focus escapes
    // above this subtree.
    return SystemBackGate(
      child: FocusOwnerKeeper(
        node: _shellFocus,
        revision: widget.navigationShell.currentIndex,
        focusIsStale: _focusInHiddenBranch,
        // Budget alerts as their thresholds are crossed, on every branch.
        child: AssistantReturnScope(
          child: BudgetAlertHost(
            child: _reminders(IdleHost(child: _buildShell(context))),
          ),
        ),
      ),
    );
  }

  Widget _reminders(Widget child) {
    final shell = kRemindersShipped ? ReminderHost(child: child) : child;
    return kAutoTimesheetsShipped && autoTimesheetsPlatformSupported
        ? TimesheetsReminderHost(child: shell)
        : shell;
  }

  Widget _buildShell(BuildContext context) {
    _maybeNotifyModuleDisabled(context);
    // Remappable global shortcuts come from the keyboard-shortcuts controller
    // (user override → catalog default); the map rebuilds only when a binding
    // changes. The browser-history ⌘/Alt+Arrow combos stay fixed — their
    // per-OS asymmetric modifier isn't expressible as one portable binding —
    // and the `G`+letter leader sequence is handled by the Focus below, not
    // here. Full model: `lib/app/shortcuts/`.
    final shortcutsController = context.read<Services>().keyboardShortcuts;
    final assistant = context.read<AssistantController?>();
    return ListenableBuilder(
      listenable: Listenable.merge([shortcutsController, ?assistant]),
      builder: (context, child) => Shortcuts(
        shortcuts: <ShortcutActivator, Intent>{
          ...shortcutsController.activatorsFor(
            ShortcutScope.global,
            // The assistant's chord claims its key only where it is
            // offered: a disabled binding would stop the key reaching
            // another action bound to it.
            assistant?.entry.offersShortcut ?? false
                ? _globalIntents
                : _globalIntentsWithoutAssistant,
          ),
          ..._fixedGlobalShortcuts,
          ..._findChordFallback,
          ..._undoChord,
        },
        child: child!,
      ),
      // Built once — a binding change only re-wraps `Shortcuts`, never this
      // Actions/Focus subtree.
      child: Actions(
        actions: <Type, Action<Intent>>{
          // These four are now remappable (the recorder accepts bare keys), so
          // they use `GuardedShortcutAction` — same as `?`/`/` and the create
          // actions below. It disables the action (isEnabled + consumesKey)
          // while a text field is focused or the leader is armed, so a bare-key
          // rebind falls through to the field / leader handler instead of being
          // swallowed. A plain CallbackAction would consume the key even while
          // no-op'ing, making a rebound letter un-typeable app-wide.
          _OpenCompanyPickerIntent:
              GuardedShortcutAction<_OpenCompanyPickerIntent>(
                onInvoke: (_) {
                  showCompanyPicker(context);
                  return null;
                },
              ),
          // The palette is the one action that also fires from inside a
          // text field — on its ⌘/Ctrl chord only, which types nothing; a
          // bare-key rebind keeps the guard (`docs/keyboard.md`).
          // The AI assistant: the panel on a wide window, its page on a
          // phone; nothing for a user it is not offered to.
          _OpenAssistantIntent: GuardedShortcutAction<_OpenAssistantIntent>(
            offered: () =>
                context.read<AssistantController?>()?.entry.offersShortcut ??
                false,
            firesInTextInput: () => chordFiresInTextInput(
              shortcutsController.resolvedBinding(
                ShortcutActionIds.openAssistant,
              ),
            ),
            onInvoke: (_) {
              final assistant = context.read<AssistantController?>();
              if (assistant == null || !assistant.entry.offersShortcut) {
                return null;
              }
              // A landscape phone takes the page, as from the row.
              if (Breakpoints.isGlobalNavVisible(context) &&
                  !Breakpoints.isPhone(context)) {
                assistant.toggle();
              } else if (!assistant.isOnPage) {
                AssistantPhonePage.open(context, assistant);
              }
              // Straight into the composer: the panel sits in the shell's
              // focus scope, where its field's autofocus never fires.
              if (assistant.isOpen) {
                WidgetsBinding.instance.addPostFrameCallback(
                  (_) => assistant.focus(),
                );
              }
              return null;
            },
          ),
          _OpenCommandPaletteIntent:
              GuardedShortcutAction<_OpenCommandPaletteIntent>(
                firesInTextInput: () => chordFiresInTextInput(
                  shortcutsController.resolvedBinding(
                    ShortcutActionIds.openCommandPalette,
                  ),
                ),
                onInvoke: (_) {
                  showCommandPalette(context);
                  return null;
                },
              ),
          // `?` and `/` are *unmodified* character activators — they
          // collide with typing in a field. Disable the action (via
          // `GuardedShortcutAction`, which overrides isEnabled +
          // consumesKey) while text input has focus so the keystroke
          // falls through to the field instead of being swallowed.
          _OpenKeyboardShortcutsIntent:
              GuardedShortcutAction<_OpenKeyboardShortcutsIntent>(
                onInvoke: (_) {
                  showKeyboardShortcutsDialog(context);
                  return null;
                },
              ),
          _FocusSearchIntent: GuardedShortcutAction<_FocusSearchIntent>(
            onInvoke: (_) {
              context.read<Services>().searchFocus.activate();
              return null;
            },
          ),
          FindFocusSearchIntent: FindFocusSearchAction(
            context.read<Services>().searchFocus,
          ),
          UndoToastIntent: UndoToastAction(context.read<Services>().toasts),
          _ToggleSidebarIntent: GuardedShortcutAction<_ToggleSidebarIntent>(
            onInvoke: (_) {
              context.read<Services>().sidebar.toggle();
              return null;
            },
          ),
          _OpenSettingsIntent: GuardedShortcutAction<_OpenSettingsIntent>(
            onInvoke: (_) {
              final idx = _settingsIndex;
              if (idx != null) _goBranch(idx);
              return null;
            },
          ),
          _HistoryArrowIntent: _TextFieldAwareAction<_HistoryArrowIntent>(
            onInvoke: (intent) {
              // Cmd/Alt+Arrow are caret/word motions inside a text field —
              // the action doesn't consume the key there (see
              // _TextFieldAwareAction), so the field handles the motion.
              if (isTextInputFocused()) return null;
              if (historyArrowGoesBack(
                intent.arrow,
                Directionality.of(context),
              )) {
                historyBack(context);
              } else {
                context.read<NavHistoryController>().forward();
              }
              return null;
            },
          ),
          // One shared action for every "create X" shortcut — the invoked
          // intent carries the entity type, resolved to its `/…/new` route.
          // `GuardedShortcutAction` stands the key down while a field is
          // focused (or a leader sequence is armed), so an unmodified-letter
          // binding still types normally in a text field.
          _CreateEntityIntent: GuardedShortcutAction<_CreateEntityIntent>(
            onInvoke: (intent) {
              unawaited(_createEntity(intent.type));
              return null;
            },
          ),
        },
        child: Focus(
          // Retained node (see [_shellFocus]) — the plain `Focus(focusNode:)`
          // constructor, never `Focus.withExternalFocusNode`, which would stop
          // applying `onKeyEvent` to it.
          focusNode: _shellFocus,
          autofocus: true,
          onKeyEvent: _handleLeaderKey,
          child: MultiProvider(
            // Expose the shell so descendants (notably `AppDrawer` on each
            // top-level mobile screen) can call `goBranch` without
            // re-receiving it through a constructor chain — plus the shared
            // [BranchCompanyGate] so every branch-switch site applies the
            // same stale-company stack reset.
            providers: [
              Provider<StatefulNavigationShell>.value(
                value: widget.navigationShell,
              ),
              Provider<BranchCompanyGate>.value(value: _branchGate),
            ],
            child: SyncEventListener(
              // Mouse back/forward thumb buttons walk the same history as
              // Cmd/Alt+←/→ — exactly what a browser does with them.
              child: NavHistoryMouseListener(
                // Book posture on a foldable (half-open, a vertical fold),
                // debounced; collapses the rail while it lasts and lets the
                // master-detail and settings layouts split at the fold
                // (docs/foldables.md).
                child: FoldPostureHost(
                  onChanged: context.read<Services>().sidebar.setFoldCollapsed,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      if (Breakpoints.isWide(constraints)) {
                        final services = context.read<Services>();
                        // Built once; passed through the ValueListenableBuilder's
                        // `child` so a collapse toggle re-runs only the Positioned
                        // wrapper (snapping the inset) and never rebuilds the page
                        // body / RunningTimerPill subtree.
                        final content = RepaintBoundary(
                          child: Column(
                            children: [
                              Expanded(
                                child: ShellBanners(
                                  banners: [
                                    // macOS's traffic lights stay at the window's
                                    // physical left. Left-to-right that is the rail's
                                    // top, whose own caption strip reserves them; in a
                                    // right-to-left locale the rail is at the right and
                                    // the lights sit over the content, which then needs
                                    // the band itself. Renders nothing off macOS.
                                    if (Directionality.of(context) ==
                                        TextDirection.rtl)
                                      WindowCaptionStrip(
                                        controller: services.screenshotWindow,
                                      ),
                                    const OfflineBanner(
                                      key: ValueKey(GuideKeys.offlineStrip),
                                    ),
                                    const CertificateBanner(),
                                    const CloudflareBanner(),
                                    const SessionExpiryBanner(),
                                    const WebAppBanner(),
                                    // The Focus filter's offer
                                    // (docs/focus-filter.md); iPhone, iPad
                                    // and the Mac only.
                                    const FocusFilterBanner(),
                                  ],
                                  child: Stack(
                                    children: [
                                      widget.navigationShell,
                                      // Pinned bottom-end above the active route's
                                      // body. Hidden when no task is running — see
                                      // `RunningTimerPill`. Lifted clear of a FAB
                                      // whenever the pane may show one, which
                                      // depends on the rail's width, so the offset
                                      // follows the collapse toggle.
                                      // Two listeners, because the offset depends on
                                      // two things that change independently: the
                                      // rail's width (collapse toggle) and whether
                                      // the screen under it shows a FAB (the Tasks
                                      // view toggle, which changes no route). The
                                      // pill itself rides through `child` so neither
                                      // rebuild reaches it.
                                      ValueListenableBuilder<TasksViewMode?>(
                                        valueListenable: services.tasksView,
                                        // Leaves out the task whose edit
                                        // screen is open (invoiceninja/app#204).
                                        child: KeyedSubtree(
                                          // A stable key the user guide's
                                          // screenshots ring (`GuideKeys`).
                                          key: const ValueKey(
                                            GuideKeys.timerBar,
                                          ),
                                          child: RunningTimerPill(
                                            hiddenTaskId: taskIdBeingEdited(
                                              routerUriOf(context),
                                            ),
                                            // The one the shell places it by.
                                            atStart: _timerPillAtStart,
                                          ),
                                        ),
                                        builder: (context, remembered, pill) {
                                          final alwaysHasFab =
                                              _activeScreenAlwaysHasFab(
                                                context,
                                                remembered,
                                              );
                                          // A third input: the height of a bar
                                          // the screen pins to its bottom (the
                                          // billing totals, a selection bar),
                                          // published through `ToastBottomInset`
                                          // — the mechanism that lifts toasts.
                                          return ListenableBuilder(
                                            listenable: Listenable.merge([
                                              services.sidebar.effective,
                                              services.toasts.bottomInset,
                                              _timerPillAtStart,
                                            ]),
                                            child: pill,
                                            builder: (context, inner) {
                                              final collapsed = services
                                                  .sidebar
                                                  .effectiveValue;
                                              final atStart =
                                                  _timerPillAtStart.value;
                                              final paneWidth =
                                                  constraints.maxWidth -
                                                  (collapsed
                                                      ? kInSidebarCollapsedWidth
                                                      : kInSidebarWidth);
                                              return PositionedDirectional(
                                                start: atStart ? 16 : null,
                                                end: atStart ? null : 16,
                                                bottom: runningTimerPillBottom(
                                                  atStart: atStart,
                                                  paneWidth: paneWidth,
                                                  isPhone: Breakpoints.isPhone(
                                                    context,
                                                  ),
                                                  screenAlwaysHasFab:
                                                      alwaysHasFab,
                                                  bottomBar: services
                                                      .toasts
                                                      .bottomInset
                                                      .value,
                                                ),
                                                // One edge is set, so nothing
                                                // else bounds it: wider than a
                                                // narrow pane, the pill's grip
                                                // or Stop was clipped away.
                                                child: ConstrainedBox(
                                                  constraints: BoxConstraints(
                                                    maxWidth: math.max(
                                                      0,
                                                      paneWidth - 32,
                                                    ),
                                                  ),
                                                  // Toasts come up in this
                                                  // corner, over a FAB and it.
                                                  child: ToastBottomInset.corner(
                                                    controller: services.toasts,
                                                    lift:
                                                        runningTimerPillBottom(
                                                          paneWidth: paneWidth,
                                                          isPhone:
                                                              Breakpoints.isPhone(
                                                                context,
                                                              ),
                                                          screenAlwaysHasFab:
                                                              alwaysHasFab,
                                                        ) -
                                                        16,
                                                    inCorner: !atStart,
                                                    child: inner!,
                                                  ),
                                                ),
                                              );
                                            },
                                          );
                                        },
                                      ),
                                      // Over the timer pill, where that is in
                                      // the same corner.
                                      ListenableBuilder(
                                        listenable: Listenable.merge([
                                          services.toasts.bottomInset,
                                          _timerPillAtStart,
                                        ]),
                                        child: const AssistantReturnButton(),
                                        builder: (context, button) =>
                                            PositionedDirectional(
                                              start: 16,
                                              bottom: _assistantReturnBottom(
                                                context,
                                                abovePill:
                                                    _timerPillAtStart.value,
                                              ),
                                              child: button!,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              _DebugPanelBand(),
                            ],
                          ),
                        );
                        final assistant = context.read<AssistantController?>();
                        final help = context.read<HelpPanelController?>();
                        return ListenableBuilder(
                          listenable: Listenable.merge([
                            assistant ?? _noAssistant,
                            ?help,
                          ]),
                          builder: (context, _) {
                            final windowWidth = MediaQuery.sizeOf(
                              context,
                            ).width;
                            // The end edge holds one panel at a time: help
                            // when it is open there (opening it closes the
                            // assistant, and the other way round), else the
                            // assistant. Both dock by the same breakpoint.
                            final helpDocked = help?.isDocked ?? false;
                            final assistantMode = helpDocked
                                ? null
                                : assistantPanelMode(assistant, windowWidth);
                            final endMode = helpDocked
                                ? (windowWidth >= Breakpoints.assistantDock
                                      ? AssistantPanelMode.docked
                                      : AssistantPanelMode.sheet)
                                : assistantMode;
                            // Docked, the content narrows by the panel; as a
                            // sheet it keeps its width under the panel.
                            final dockWidth =
                                endMode == AssistantPanelMode.docked
                                ? Breakpoints.assistantPanelWidth
                                : 0.0;
                            return Scaffold(
                              body: Stack(
                                children: [
                                  // Surface backstop behind the rail: during an
                                  // expand the content inset has already snapped to
                                  // 232 while the sidebar is still mid-grow, so this
                                  // strip reads as sidebar chrome rather than blank
                                  // page for the ≤150 ms tween.
                                  PositionedDirectional(
                                    start: 0,
                                    top: 0,
                                    bottom: 0,
                                    width: kInSidebarWidth,
                                    child: ColoredBox(
                                      color: context.inTheme.surface,
                                    ),
                                  ),
                                  // Content layer — its start inset SNAPS to the
                                  // target rail width (one relayout per toggle, never
                                  // per animation frame). The sidebar animates on top
                                  // of it.
                                  ValueListenableBuilder<bool>(
                                    valueListenable: services.sidebar.effective,
                                    child: content,
                                    builder: (context, collapsed, child) {
                                      final targetWidth = collapsed
                                          ? kInSidebarCollapsedWidth
                                          : kInSidebarWidth;
                                      // A fold's bounds are in window coordinates;
                                      // the content starts past the rail. Re-base
                                      // them so the master-detail split, a sheet's
                                      // DisplayFeatureSubScreen on a nested
                                      // navigator and a menu on the nested overlay
                                      // all find the fold where it really is. Always
                                      // wrapped, so a fold appearing never changes
                                      // the tree's shape (docs/foldables.md).
                                      // rtl: physical — the rail sits at the right
                                      // in RTL, so the content starts at x = 0.
                                      final rtl =
                                          Directionality.of(context) ==
                                          TextDirection.rtl;
                                      final window = MediaQuery.of(context);
                                      return PositionedDirectional(
                                        start: targetWidth,
                                        top: 0,
                                        end: dockWidth,
                                        bottom: 0,
                                        child: MediaQuery(
                                          // Docked, the content measures what it
                                          // has left, so no layout below plans for
                                          // the panel's 400 (docs/ai-assistant.md).
                                          data: rebaseDisplayFeatures(
                                            window.copyWith(
                                              size: Size(
                                                window.size.width - dockWidth,
                                                window.size.height,
                                              ),
                                            ),
                                            rtl ? -dockWidth : -targetWidth,
                                          ),
                                          child: child!,
                                        ),
                                      );
                                    },
                                  ),
                                  // Sidebar layer — overlays the content; its own
                                  // RepaintBoundary + AnimatedContainer run the
                                  // 150 ms width tween in isolation.
                                  //
                                  // The rail is at the start side — the right in a
                                  // right-to-left locale, the side the phone drawer
                                  // opens from.
                                  //
                                  // Intentionally no `width`/`end` on this
                                  // Positioned: the child self-sizes to the
                                  // *current* (animating) rail width via its
                                  // non-null `AnimatedContainer.width`. A fixed
                                  // width here would force-expand the rail (collapse
                                  // can't shrink) and make the full 232 band hit-test
                                  // as sidebar, swallowing content taps when
                                  // collapsed. `InSidebar` here must keep a non-null
                                  // `width` (defaults to `kInSidebarWidth`).
                                  PositionedDirectional(
                                    start: 0,
                                    top: 0,
                                    bottom: 0,
                                    child: InSidebar(
                                      currentBranch:
                                          widget.navigationShell.currentIndex,
                                      onSelectBranch: _goBranch,
                                    ),
                                  ),
                                  // The AI assistant, at the end edge: docked
                                  // beside the content or as a sheet over it.
                                  if (assistantMode != null)
                                    PositionedDirectional(
                                      end: 0,
                                      top: 0,
                                      bottom: 0,
                                      width: Breakpoints.assistantPanelWidth,
                                      child: ToastBottomInset.end(
                                        controller: services.toasts,
                                        child: AssistantPanelHost(
                                          controller: assistant!,
                                          mode: assistantMode,
                                        ),
                                      ),
                                    ),
                                  // The help panel, in the same slot.
                                  if (helpDocked && endMode != null)
                                    PositionedDirectional(
                                      end: 0,
                                      top: 0,
                                      bottom: 0,
                                      width: Breakpoints.assistantPanelWidth,
                                      child: ToastBottomInset.end(
                                        controller: services.toasts,
                                        child: HelpPanelHost(
                                          controller: help!,
                                          overContent:
                                              endMode ==
                                              AssistantPanelMode.sheet,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            );
                          },
                        );
                      }
                      // Narrow: passthrough — each top-level screen renders its
                      // own Scaffold with `drawer: AppDrawer()` + a hamburger.
                      // No outer Scaffold avoids `Scaffold.of(context)` ambiguity.
                      // The banner stacks above the per-screen Scaffold here;
                      // `OfflineBanner` handles its own top inset when shown so
                      // it doesn't disappear behind the status bar / notch.
                      final services = context.read<Services>();
                      return Column(
                        children: [
                          Expanded(
                            child: ShellBanners(
                              banners: [
                                // Desktop hidden-title-bar caption strip — macOS today. No
                                // sidebar in the narrow layout, so this top strip keeps the
                                // window controls from overlapping each screen's AppBar.
                                WindowCaptionStrip(
                                  controller: services.screenshotWindow,
                                ),
                                const OfflineBanner(
                                  key: ValueKey(GuideKeys.offlineStrip),
                                ),
                                const CertificateBanner(),
                                const CloudflareBanner(),
                                const SessionExpiryBanner(),
                                const WebAppBanner(),
                                // The Focus filter's offer
                                // (docs/focus-filter.md).
                                const FocusFilterBanner(),
                              ],
                              // Narrow: the running timer DOCKS under the content
                              // as a full-width bar rather than floating over it —
                              // the floating pill covered a field or a row on most
                              // phone screens. The dock owns the bottom safe inset
                              // (it is the last thing on screen), hides while the
                              // keyboard is up and lifts toasts above itself, so
                              // no screen carries code for it. Renders only
                              // [widget.navigationShell] when nothing is running.
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  RunningTimerDock(
                                    // Leaves out the task whose edit screen is open
                                    // (invoiceninja/app#204).
                                    hiddenTaskId: taskIdBeingEdited(
                                      routerUriOf(context),
                                    ),
                                    // The screen a record leaves behind when it opens
                                    // from another branch (a dashboard row): the
                                    // record slides in over this boundary's last
                                    // frame (`MasterDetailLayout`,
                                    // docs/page-transitions.md).
                                    child: LastFrameBoundary(
                                      child: widget.navigationShell,
                                    ),
                                  ),
                                  // Opposite a screen's FAB.
                                  ValueListenableBuilder<double>(
                                    valueListenable:
                                        services.toasts.bottomInset,
                                    child: const AssistantReturnButton(),
                                    builder: (context, _, button) =>
                                        PositionedDirectional(
                                          start: 16,
                                          bottom: _assistantReturnBottom(
                                            context,
                                          ),
                                          child: button!,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          _DebugPanelBand(),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OpenCompanyPickerIntent extends Intent {
  const _OpenCompanyPickerIntent();
}

class _OpenCommandPaletteIntent extends Intent {
  const _OpenCommandPaletteIntent();
}

class _OpenAssistantIntent extends Intent {
  const _OpenAssistantIntent();
}

class _OpenKeyboardShortcutsIntent extends Intent {
  const _OpenKeyboardShortcutsIntent();
}

class _FocusSearchIntent extends Intent {
  const _FocusSearchIntent();
}

class _ToggleSidebarIntent extends Intent {
  const _ToggleSidebarIntent();
}

class _OpenSettingsIntent extends Intent {
  const _OpenSettingsIntent();
}

/// A [CallbackAction] that does NOT consume the key when a text field is
/// focused. The history-nav shortcuts bind Cmd/Alt+Arrow — caret/word motions
/// inside a text field — so returning null from `onInvoke` isn't enough: the
/// shortcut still *consumes* the key, swallowing the motion. Overriding
/// `consumesKey` lets the event fall through to the field. (`onInvoke` still
/// fires but its own `isTextInputFocused()` guard no-ops it.)
class _TextFieldAwareAction<T extends Intent> extends CallbackAction<T> {
  _TextFieldAwareAction({required super.onInvoke});

  @override
  bool consumesKey(T intent) => !isTextInputFocused();
}

/// ⌘/Alt + a horizontal arrow. Carries the physical [arrow] (left or right),
/// because which way through history it walks depends on the reading
/// direction — see [historyArrowGoesBack].
class _HistoryArrowIntent extends Intent {
  const _HistoryArrowIntent(this.arrow);
  final AxisDirection arrow;
}

/// Fires the "create X" shortcut for [type]. One shared action resolves it to
/// the entity's `/…/new` route (see [_createEntity]); the [type] rides on the
/// intent so a single Actions entry covers every create shortcut.
class _CreateEntityIntent extends Intent {
  const _CreateEntityIntent(this.type);
  final EntityType type;
}

/// The hidden Debug Panel band, pinned at the bottom of the authenticated
/// shell. Listens to `Services.debugPanelRevealed` so once the user reveals
/// the panel (About dialog → "Debug Panel") it stays visible across
/// navigation between routes. Hidden = renders `SizedBox.shrink()`,
/// taking no layout space.
class _DebugPanelBand extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final services = context.read<Services>();
    return ValueListenableBuilder<bool>(
      valueListenable: services.debugPanelRevealed,
      builder: (context, revealed, _) {
        if (!revealed) return const SizedBox.shrink();
        // ~45 % of viewport, clamped so toolbar + tabs + a few rows always
        // fit on small windows and the panel never devours the whole screen
        // on tall ones. Matches what System Logs previously used. The bottom
        // safe-area inset rides on top: the panel's own SafeArea consumes it
        // on phones, so the clamped height stays all content.
        final h = MediaQuery.of(context).size.height;
        final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
        return ListenableBuilder(
          listenable: services.screenshotWindow,
          child: SizedBox(
            height: (h * 0.45).clamp(320.0, 480.0) + bottomInset,
            child: DebugPanelSection(
              store: services.debugCaptureStore,
              windowController: services.screenshotWindow,
              onHide: () => services.debugPanelRevealed.value = false,
              forceRtl: services.forceRtl,
              simulateFold: services.simulateFold,
              assistantSelfHosted: services.assistantSelfHosted,
              assistantWrites: services.assistantWrites,
            ),
          ),
          // While a screenshot is being taken the band goes Offstage: it leaves
          // the layout (so the content above fills the window) and isn't painted
          // (so it's excluded from the capture), but stays mounted — the panel
          // keeps its tab / filter / scroll state across the shot.
          builder: (context, child) => Offstage(
            offstage: services.screenshotWindow.capturing,
            child: child,
          ),
        );
      },
    );
  }
}

/// What the wide layout listens to when no assistant is provided (tests).
final Listenable _noAssistant = ValueNotifier<int>(0);
