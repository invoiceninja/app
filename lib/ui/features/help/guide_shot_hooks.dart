import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/router.dart';
import 'package:admin/app/guide_shot_flags.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/domain/appearance_sync.dart';
import 'package:admin/domain/help/help_dialogs.dart';
import 'package:admin/domain/release_notes.dart';
import 'package:admin/domain/welcome.dart';
import 'package:admin/ui/core/guide_keys.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/core/list/generic_list_view_model.dart';
import 'package:admin/ui/features/clients/widgets/detail/add_comment_dialog.dart';
import 'package:admin/ui/features/comments_inbox/comments_inbox_sheet.dart';
import 'package:admin/ui/features/feedback/contact_us_dialog.dart';
import 'package:admin/ui/features/help/guide_shot_dialogs.dart';
import 'package:admin/ui/features/help/guide_shot_tree.dart';
import 'package:admin/ui/features/help/open_help.dart';
import 'package:admin/ui/features/recurring_invoices/widgets/increase_prices_dialog.dart';
import 'package:admin/ui/features/shell/widgets/about_dialog.dart';
import 'package:admin/ui/features/shell/widgets/command_palette.dart';
import 'package:admin/ui/features/shell/widgets/health_check_dialog.dart';
import 'package:admin/ui/features/shell/widgets/keyboard_shortcuts_dialog.dart';
import 'package:admin/ui/features/shell/widgets/show_company_picker.dart';
import 'package:admin/ui/features/shell/widgets/switch_company_guarded.dart';
import 'package:admin/ui/features/tasks/timer_panel/timer_panel.dart';
import 'package:admin/ui/features/welcome/welcome_dialog.dart';
import 'package:admin/ui/features/whats_new/whats_new_dialog.dart';

/// The user guide's screenshot hooks — **capture builds only**
/// (`--dart-define=GUIDE_SHOTS=true`, a compile-time constant: every other
/// build, the store, release, demo and ordinary debug builds included,
/// compiles them out, and `guide_shot_hooks_test` proves each one inert
/// there). They let the guide's screenshot tool
/// (`~/Code/admin-guide-wt/tools/guide_shots`, not in this repo) put the app
/// where a shot needs it.
///
/// Every hook is a **command** that [run] runs with string parameters, reached
/// two ways: the capture entrypoint's web bridge (`globalThis.__guideShots`,
/// which forwards to [run]) and, on the iOS Simulator, one VM-service
/// extension `ext.guideShots.<command>` per command ([install]). Each answers
/// JSON.
///
/// No hook saves anything to the server, and none is reachable without the
/// define (docs/in-app-help.md).
abstract final class GuideShotHooks {
  /// Whether the hooks act: a capture build (`GuideShotFlags.enabled`).
  static bool get enabled => GuideShotFlags.enabled;

  // ---------------------------------------------------------------------------
  // What the commands act on
  // ---------------------------------------------------------------------------

  static GoRouter? _router;
  static Services? _services;
  static BuildContext? Function() _contextOf = _noContext;

  static BuildContext? _noContext() => null;

  /// Hands the hooks the app's router, services and a context under the root
  /// navigator. [install] does it at start-up; a test does it directly.
  static void bind({
    required GoRouter router,
    required Services services,
    required BuildContext? Function() contextOf,
  }) {
    if (!enabled) return;
    _router = router;
    _services = services;
    _contextOf = contextOf;
  }

  // ---------------------------------------------------------------------------
  // Commands
  // ---------------------------------------------------------------------------

  /// Every command, by name: what [run] accepts and the VM-service extensions
  /// [install] registers (`ext.guideShots.<name>`).
  static final Map<String, Future<Object?> Function(Map<String, String> p)>
  _commands = {
    'commands': (_) async => commandNames,
    'state': (_) async => state(),
    'signIn': (p) =>
        signIn(p['url'] ?? '', p['email'] ?? '', p['password'] ?? ''),
    'findText': (p) async => findText(p['text'] ?? ''),
    'scrollTo': (p) => scrollTo(key: p['key'], text: p['text']),
    'go': (p) async => _go(p['route'] ?? p['location'] ?? '/dashboard'),
    'setScheme': (p) => setScheme(p['scheme'] ?? p['palette'] ?? ''),
    'settle': (p) async {
      final ms = int.tryParse(p['timeoutMs'] ?? '') ?? 5000;
      await settle(timeout: Duration(milliseconds: ms));
      return true;
    },
    'countText': (p) async => countText(p['text'] ?? ''),
    'selectTab': (p) => selectTab(p['tab'] ?? p['id'] ?? ''),
    'openDialog': (p) =>
        openDialogFor(p['name'] ?? '', entity: p['entity'], id: p['id']),
    'dismiss': (_) => dismiss(),
    'openMenu': (p) => openMenu(p['key'] ?? ''),
    'openSearch': (p) => openSearch(p['text'] ?? ''),
    'selectRows': (p) => selectRows(p['entity'] ?? '', _list(p['ids'])),
    'keys': (_) async => GuideKeys.all,
    'rectOf': (p) async {
      final r = rectOf(p['key'] ?? '');
      return r == null ? null : GuideShotTree.rectJson(r);
    },
    'stayOffline': (p) async => setOffline(p['on'] == 'true'),
    'setOffline': (p) async => setOffline((p['on'] ?? 'true') == 'true'),
    'fillForm': (p) => fillForm(
      route: p['route'],
      fields: p['fields'] == null
          ? const {}
          : {
              for (final e
                  in (jsonDecode(p['fields']!) as Map<String, Object?>).entries)
                e.key: '${e.value}',
            },
    ),
    'switchCompany': (p) => switchCompany(
      p['id'] ?? p['name'] ?? '',
      discard: p['discard'] == 'true',
    ),
    'confirmPassword': (p) => confirmPassword(p['password'] ?? ''),
    'discardOutbox': (p) async {
      final services = _services;
      return services == null ? 0 : discardOutbox(services);
    },
  };

  /// The commands [run] knows, sorted.
  static List<String> get commandNames =>
      enabled ? (_commands.keys.toList()..sort()) : const [];

  /// Runs [command] with [params] and answers what it found or did, as a
  /// JSON-encodable value. Throws [ArgumentError] for an unknown command and
  /// [StateError] outside a capture build.
  static Future<Object?> run(String command, Map<String, String> params) async {
    if (!enabled) throw StateError('guide shots are off in this build');
    final handler = _commands[command];
    if (handler == null) throw ArgumentError.value(command, 'command');
    return handler(params);
  }

  /// A list parameter: a JSON array, or comma-separated.
  static List<String> _list(String? value) {
    if (value == null || value.trim().isEmpty) return const [];
    final v = value.trim();
    if (v.startsWith('[')) {
      return [for (final e in jsonDecode(v) as List<Object?>) '$e'];
    }
    return [
      for (final e in v.split(','))
        if (e.trim().isNotEmpty) e.trim(),
    ];
  }

  static Map<String, Object?> _go(String location) {
    final router = _router;
    if (router == null) return {'ok': false, 'why': 'no router yet'};
    router.go(location);
    return {'ok': true};
  }

  /// Where the app is: booted, signed in, the company, the route, the look.
  static Map<String, Object?> state() {
    if (!enabled) return const {};
    final services = _services;
    final session = services?.auth.session.value;
    return {
      'booted': services != null,
      'signedIn': services?.auth.isAuthenticated ?? false,
      'companyId': session?.currentCompanyId,
      'location': _router?.routerDelegate.currentConfiguration.uri.toString(),
      'themeMode': services?.theme.themeMode.name,
      'light': services?.theme.lightVariant.name,
      'dark': services?.theme.darkVariant.name,
    };
  }

  /// Signs in with email and password to a self-hosted server, as the login
  /// screen's Self-Hosted form does; the router then leaves `/login` by
  /// itself. A shot is not a first sign-in: no Welcome (the first-run
  /// schedule never hears of it, so nothing is told to the server) and the
  /// "install the app" strip as if dismissed, both on this device only.
  static Future<Map<String, Object?>> signIn(
    String url,
    String email,
    String password,
  ) async {
    if (!enabled) return {'ok': false};
    final services = _services;
    if (services == null) return {'ok': false, 'why': 'app not booted'};
    services.auth.onSigningIn = null;
    await services.webAppBanner.dismiss();
    try {
      await services.auth.login(
        baseUrl: url,
        isHosted: false,
        email: email,
        password: password,
      );
      return {'ok': true, ...state()};
    } on Object catch (e) {
      return {'ok': false, 'why': '$e'};
    }
  }

  /// Where the drawn texts whose whole text is [text] (trimmed, case
  /// ignored) sit inside the window, in logical (CSS) pixels: the boxes a
  /// ring is drawn around. A text is a `Text`, or the text a field shows (a
  /// picker's chosen value), each counted once (`GuideShotTree.texts`). Only
  /// boxes inside the window count; the caller decides what to do with none
  /// or several.
  static List<Map<String, double>> findText(String text) {
    if (!enabled) return const [];
    final want = GuideShotTree.plain(text).trim().toLowerCase();
    return [
      for (final t in GuideShotTree.texts())
        if (t.text.trim().toLowerCase() == want &&
            GuideShotTree.onScreen(t.rect))
          GuideShotTree.rectJson(t.rect),
    ];
  }

  /// Scrolls the control keyed [key] (`GuideKeys`), or else the first text
  /// reading [text] (case ignored), into view: a control under the first
  /// screenful (a client's Tax Exempt switch). Answers `{ok, rect}`, the box
  /// once it is in view.
  static Future<Map<String, Object?>> scrollTo({
    String? key,
    String? text,
  }) async {
    if (!enabled) return {'ok': false};
    Element? target;
    if (key != null && key.isNotEmpty) {
      target = GuideShotTree.keyed(_fullKey(key));
      target ??= GuideShotTree.keyed(key);
    }
    if (target == null && text != null && text.isNotEmpty) {
      final want = GuideShotTree.plain(text).trim().toLowerCase();
      for (final t in GuideShotTree.texts()) {
        if (t.text.trim().toLowerCase() == want) {
          target = t.element;
          break;
        }
      }
    }
    if (target == null) {
      return {'ok': false, 'why': 'nothing on screen is ${key ?? text}'};
    }
    await Scrollable.ensureVisible(target, alignment: 0.3);
    await GuideShotDialogs.frames();
    final found = target;
    final r = !found.mounted
        ? null
        : found.widget is EditableText
        // A field answers its text's box, as findText does.
        ? GuideShotTree.texts()
              .where((t) => identical(t.element, found))
              .firstOrNull
              ?.rect
        : GuideShotTree.rectOf(found);
    return {'ok': r != null, if (r != null) 'rect': GuideShotTree.rectJson(r)};
  }

  /// Applies the palette [scheme] (`sand`, `mist`, `paper`, `espresso`,
  /// `midnight`, `carbon`) on this device only: through
  /// `ThemeController.adoptSynced` with no stamp, so nothing is newer than the
  /// account and the appearance sync has nothing to upload.
  static Future<Map<String, Object?>> setScheme(String scheme) async {
    if (!enabled) return {'ok': false};
    final services = _services;
    if (services == null) return {'ok': false, 'why': 'app not booted'};
    final light = LightVariant.values.where((v) => v.name == scheme);
    final dark = DarkVariant.values.where((v) => v.name == scheme);
    if (light.isEmpty && dark.isEmpty) {
      return {'ok': false, 'why': 'unknown scheme $scheme'};
    }
    final theme = services.theme;
    // The device has met the account's settings: without this a first pass
    // that finds no copy anywhere would upload this look as the account's.
    await services.devicePrefs.write(DevicePrefKeys.appearanceSeeded, true);
    await theme.adoptSynced(
      AppearanceRecord(
        themeMode: light.isNotEmpty ? 'light' : 'dark',
        lightVariant: light.isNotEmpty ? scheme : theme.lightVariant.name,
        darkVariant: dark.isNotEmpty ? scheme : theme.darkVariant.name,
      ),
    );
    await _frame();
    return {'ok': true};
  }

  // ---------------------------------------------------------------------------
  // Record tabs
  // ---------------------------------------------------------------------------

  /// Shows the record tab [tab] (a `DetailTabIds` id) on the record on screen;
  /// failing that, the tab of any other strip on screen (an editor's, a
  /// gateway's) whose label reads [tab] (case ignored, `_` read as a space).
  /// Answers `{ok, tabs}`: the ids (or labels) it could choose from.
  static Future<Map<String, Object?>> selectTab(String tab) async {
    if (!enabled) return {'ok': false};
    final offered = <String>[];
    for (final strip in GuideShotFlags.tabStrips.reversed.toList()) {
      final ids = strip.tabIds.whereType<String>().toList();
      offered.addAll(ids);
      if (strip.selectTabById(tab)) {
        await _frame();
        return {'ok': true, 'via': 'record', 'tabs': ids};
      }
    }
    final want = _label(tab);
    for (final e in GuideShotTree.elements().toList().reversed) {
      final bar = e.widget;
      if (bar is! TabBar || GuideShotTree.rectOf(e) == null) continue;
      final labels = _tabLabels(e, bar);
      offered.addAll(labels);
      final index = labels.indexWhere((l) => _label(l) == want);
      if (index < 0) continue;
      final controller = bar.controller ?? DefaultTabController.maybeOf(e);
      if (controller == null) continue;
      controller.animateTo(index);
      await _frame();
      return {'ok': true, 'via': 'tab_bar', 'tabs': labels};
    }
    return {'ok': false, 'tabs': offered};
  }

  static String _label(String s) => s.replaceAll('_', ' ').trim().toLowerCase();

  /// The text of each of [bar]'s tabs, in order.
  static List<String> _tabLabels(Element barElement, TabBar bar) {
    final labels = List<String>.filled(bar.tabs.length, '');
    for (final e in GuideShotTree.below(barElement)) {
      final i = bar.tabs.indexWhere((t) => identical(t, e.widget));
      if (i >= 0 && labels[i].isEmpty) {
        labels[i] = GuideShotTree.textOf(e).trim();
      }
    }
    return labels;
  }

  static Future<void> _frame() async {
    SchedulerBinding.instance.scheduleFrame();
    await SchedulerBinding.instance.endOfFrame;
  }

  // ---------------------------------------------------------------------------
  // Dialogs by name
  // ---------------------------------------------------------------------------

  /// Openers a screen registers while it shows (a record's Send Email, its
  /// Run Template), by dialog name.
  static final Map<String, Future<void> Function(BuildContext)> _registered =
      {};

  /// [opener] opens [dialog] from the screen showing now; the returned
  /// callback unregisters it. Does nothing outside a capture build.
  static VoidCallback register(
    HelpDialog dialog,
    Future<void> Function(BuildContext) opener,
  ) {
    if (!enabled) return () {};
    _registered[dialog.name] = opener;
    return () {
      if (identical(_registered[dialog.name], opener)) {
        _registered.remove(dialog.name);
      }
    };
  }

  /// The dialogs the app can open on its own, wherever the user is.
  static final Map<String, Future<void> Function(BuildContext)> _builtIn = {
    'new_transaction_rule': (c) async =>
        _router?.go('/settings/bank_accounts/transaction_rules/new'),
    'company_menu': (c) async => openMenu(GuideKeys.companyMenu),
    HelpDialogs.welcome.name: (c) =>
        showWelcomeDialog(c, kind: WelcomeKind.newAccount),
    HelpDialogs.commandPalette.name: showCommandPalette,
    HelpDialogs.help.name: (c) => openHelp(c),
    HelpDialogs.whatsNew.name: (c) =>
        showWhatsNewDialog(c, releases: kReleaseNotes.take(1).toList()),
    HelpDialogs.contactUs.name: showContactUsDialog,
    HelpDialogs.about.name: showAppAboutDialog,
    HelpDialogs.commentsInbox.name: showCommentsInbox,
    HelpDialogs.keyboardShortcuts.name: showKeyboardShortcutsDialog,
    HelpDialogs.healthCheck.name: showHealthCheckDialog,
    HelpDialogs.timerPanel.name: showTimerPanel,
    HelpDialogs.addComment.name: showAddCommentDialog,
    HelpDialogs.increasePrices.name: showIncreasePricesDialog,
  };

  /// Every name [openDialog] knows: the guide's (`HelpDialogs`) and the ones
  /// proposed to it (`GuideShotDialogs.unclaimed`).
  static Set<String> get dialogNames => enabled
      ? {
          for (final d in HelpDialogs.all) d.name,
          ...GuideShotDialogs.unclaimed.keys,
        }
      : const {};

  /// The names [openDialog] can open wherever the user is, or from the
  /// screen showing now.
  static Set<String> get openable =>
      enabled ? {..._builtIn.keys, ..._registered.keys} : const {};

  /// Opens the dialog the guide calls [name] (`@whats_new` or `whats_new`):
  /// an opener the screen registered, then the record on screen's own action
  /// (`GuideShotDialogs.record`), then one the app opens anywhere. False when
  /// it is not a name the guide has or was offered, nothing can open it from
  /// here, or this is not a capture build.
  static Future<bool> openDialog(BuildContext context, String name) async {
    if (!enabled) return false;
    final bare = name.startsWith('@') ? name.substring(1) : name;
    if (!dialogNames.contains(bare)) return false;
    final registered = _registered[bare];
    if (registered != null) {
      unawaited(registered(context));
      return true;
    }
    final spec = GuideShotDialogs.record[bare];
    if (spec != null && await GuideShotDialogs.openFromRecord(context, spec)) {
      return true;
    }
    final builtIn = _builtIn[bare];
    if (builtIn == null || !context.mounted) return false;
    unawaited(builtIn(context));
    return true;
  }

  /// [openDialog] as the tool calls it: with [entity] and [id] (`invoices`,
  /// `VolejRejNm`) the record's page is opened first, and the dialog waits
  /// (up to 10 s) for the record's actions to arrive. Answers `{ok}` and,
  /// when it could not, `{why}`.
  static Future<Map<String, Object?>> openDialogFor(
    String name, {
    String? entity,
    String? id,
  }) async {
    if (!enabled) return {'ok': false};
    final bare = name.startsWith('@') ? name.substring(1) : name;
    if (!dialogNames.contains(bare)) {
      return {'ok': false, 'why': 'not a dialog name: $name'};
    }
    if (entity != null && entity.isNotEmpty && id != null && id.isNotEmpty) {
      _go('/$entity/$id');
      final spec = GuideShotDialogs.record[bare];
      for (var i = 0; i < 100; i++) {
        await _frame();
        if (spec == null || GuideShotDialogs.find(spec.kinds) != null) break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
    final context = _contextOf();
    if (context == null || !context.mounted) {
      return {'ok': false, 'why': 'app not booted'};
    }
    final ok = await openDialog(context, bare);
    await _frame();
    return ok ? {'ok': true} : {'ok': false, 'why': 'nothing opens $bare here'};
  }

  /// Closes every dialog, sheet and menu over the page, as Escape would: each
  /// gets no answer, so none of them acts. Answers how many it closed.
  static Future<int> dismiss() async {
    if (!enabled) return 0;
    final context = _contextOf();
    if (context == null) return 0;
    var closed = 0;
    // An open menu is an overlay, not a route.
    for (final e in GuideShotTree.elements()) {
      final w = e.widget;
      if (w is MenuAnchor && (w.controller?.isOpen ?? false)) {
        w.controller!.close();
        closed++;
      }
    }
    final navigator = Navigator.of(context, rootNavigator: true);
    while (true) {
      Route<Object?>? top;
      navigator.popUntil((route) {
        top = route;
        return true;
      });
      if (top == null || top is PageRoute || top!.isFirst) break;
      navigator.pop();
      closed++;
      await _frame();
    }
    await _frame();
    return closed;
  }

  // ---------------------------------------------------------------------------
  // Menus, search, selection
  // ---------------------------------------------------------------------------

  /// A `GuideKeys` key as the tool may give it: whole (`guide.row.<id>.menu`,
  /// `help_button`) or without its `guide.` prefix (`record_actions`).
  static String _fullKey(String key) =>
      GuideKeys.all.contains(key) || key.startsWith('guide.')
      ? key
      : 'guide.$key';

  /// Opens the menu of the control keyed [key] (`GuideKeys`; the `guide.`
  /// prefix may be left off): a record's actions (`record_actions`, its `⋮` or
  /// More; `record_actions.menu`, its `⋮` alone), a list row's `⋮`
  /// (`row.<id>.menu`), a list's bulk actions (`bulk_actions`), the company
  /// switcher (`company_menu`). The phone's menu button (`drawer_menu`) has no
  /// menu of its own, so it is tapped and the drawer opens. A control with a menu has it opened; any other keyed
  /// control is tapped once, as a finger would. The company switcher, which a
  /// phone keeps in its drawer, opens as the picker sheet there. Answers
  /// `{ok, via}` and, when it could not, `{why}`.
  static Future<Map<String, Object?>> openMenu(String key) async {
    if (!enabled) return {'ok': false};
    final full = _fullKey(key);
    final element = GuideShotTree.keyed(full);
    if (element == null) {
      final context = _contextOf();
      if (full == GuideKeys.companyMenu && context != null) {
        unawaited(showCompanyPicker(context));
        await GuideShotDialogs.frames();
        return {'ok': true, 'via': 'picker'};
      }
      return {'ok': false, 'why': 'no $full on screen'};
    }
    // The last menu in the control: on a record's spread bar, More (a group
    // spread as its own button comes before it).
    MenuController? menu;
    for (final e in GuideShotTree.below(element)) {
      final w = e.widget;
      if (w is MenuAnchor &&
          w.controller != null &&
          w.menuChildren.isNotEmpty &&
          GuideShotTree.hittable(e)) {
        menu = w.controller;
      }
    }
    if (menu != null) {
      menu.open();
      await GuideShotDialogs.frames();
      return {'ok': true, 'via': 'menu'};
    }
    await GuideShotDialogs.tap(element);
    await GuideShotDialogs.frames();
    return {'ok': true, 'via': 'tap'};
  }

  /// Opens Search (the command palette) with [text] typed into it, so its
  /// results list. Typing is all it does: nothing is chosen.
  static Future<Map<String, Object?>> openSearch(String text) async {
    if (!enabled) return {'ok': false};
    final context = _contextOf();
    if (context == null) return {'ok': false, 'why': 'app not booted'};
    var field = GuideShotTree.keyed(GuideKeys.searchField);
    if (field == null) {
      unawaited(showCommandPalette(context));
      for (var i = 0; i < 50 && field == null; i++) {
        await GuideShotDialogs.frames();
        field = GuideShotTree.keyed(GuideKeys.searchField);
      }
    }
    if (field == null) return {'ok': false, 'why': 'search did not open'};
    final typed = GuideShotDialogs.type(field, text);
    await GuideShotDialogs.frames();
    return {'ok': typed};
  }

  /// Selects the rows [ids] of the [entity] list on screen (`invoices` or
  /// `invoice`), as ticking their boxes does, replacing any selection.
  /// Answers `{ok, selected}`, and `{missing}`: the ids not among the rows
  /// loaded.
  static Future<Map<String, Object?>> selectRows(
    String entity,
    List<String> ids,
  ) async {
    if (!enabled) return {'ok': false};
    final vm = listOnScreen(entity);
    if (vm == null) return {'ok': false, 'why': 'no $entity list on screen'};
    vm.clearSelection();
    for (final id in ids) {
      if (!vm.isSelected(id)) vm.toggleSelected(id);
    }
    await GuideShotDialogs.frames();
    final loaded = {for (final item in vm.items) vm.idOf(item)};
    return {
      'ok': true,
      'selected': vm.countSelected,
      'missing': [
        for (final id in ids)
          if (!loaded.contains(id)) id,
      ],
    };
  }

  /// The view model of the [entity] list on screen, or null.
  static GenericListViewModel<Object?>? listOnScreen(String entity) {
    if (!enabled) return null;
    final want = _entityKey(entity);
    GenericListViewModel<Object?>? found;
    for (final e in GuideShotTree.elements()) {
      final w = e.widget;
      if (w is! ListenableBuilder) continue;
      final vm = w.listenable;
      if (vm is GenericListViewModel &&
          _entityKey(vm.entityType.name) == want) {
        found = vm;
      }
    }
    return found;
  }

  /// `recurring_invoices`, `recurringInvoice` and `Recurring Invoices` alike.
  static String _entityKey(String name) {
    var k = name.replaceAll(RegExp(r'[\s_-]'), '').toLowerCase();
    if (k.endsWith('ies')) {
      k = '${k.substring(0, k.length - 3)}y';
    } else if (k.endsWith('s') && k != 'status') {
      k = k.substring(0, k.length - 1);
    }
    return k;
  }

  // ---------------------------------------------------------------------------
  // Forms, the company, offline, the password prompt
  // ---------------------------------------------------------------------------

  /// Fills an editor without saving it: opens [route] when given (a `/new` or
  /// `/edit` screen), waits for its fields, and types each of [fields]' values
  /// into the text field it names — by the field's label (`Amount`), its
  /// placeholder, or a key on or above it — as the keyboard would, so the
  /// form's own `onChanged` runs and its Save lights up. Nothing is submitted
  /// and Save is never pressed; the draft lives on this device only, as any
  /// unsaved edit does. Answers `{ok, filled, missing}`.
  static Future<Map<String, Object?>> fillForm({
    String? route,
    Map<String, String> fields = const {},
  }) async {
    if (!enabled) return {'ok': false};
    if (route != null && route.isNotEmpty) _go(route);
    // Up to about 10 s for the editor and its data to arrive.
    var named = <String, Element>{};
    for (var i = 0; i < 100; i++) {
      await GuideShotDialogs.frames();
      named = _textFields();
      if (fields.keys.every((f) => named.containsKey(_fold(f)))) break;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final filled = <String>[];
    final missing = <String>[];
    for (final entry in fields.entries) {
      final field = named[_fold(entry.key)];
      if (field != null && GuideShotDialogs.type(field, entry.value)) {
        filled.add(entry.key);
      } else {
        missing.add(entry.key);
      }
    }
    await GuideShotDialogs.frames();
    return {'ok': missing.isEmpty, 'filled': filled, 'missing': missing};
  }

  static String _fold(String s) => s.replaceAll('*', '').trim().toLowerCase();

  /// The laid-out text fields on screen, by every name each goes by: its
  /// label, its placeholder, and the keys on or just above it.
  static Map<String, Element> _textFields() {
    final out = <String, Element>{};
    for (final e in GuideShotTree.elements()) {
      if (e.widget is! EditableText || GuideShotTree.rectOf(e) == null) {
        continue;
      }
      var depth = 0;
      var decorated = false;
      var labelled = false;
      e.visitAncestorElements((a) {
        final w = a.widget;
        final key = w.key;
        if (key is ValueKey<String>) out.putIfAbsent(_fold(key.value), () => e);
        if (!decorated && w is InputDecorator) {
          decorated = true;
          for (final name in [w.decoration.labelText, w.decoration.hintText]) {
            if (name != null && name.isNotEmpty) {
              out.putIfAbsent(_fold(name), () => e);
            }
          }
        }
        if (!labelled && w is LabeledField) {
          labelled = true;
          final label = w.label;
          if (label != null && label.isNotEmpty) {
            out.putIfAbsent(_fold(label), () => e);
          }
        }
        return ++depth < 24;
      });
    }
    return out;
  }

  /// Switches to the company [idOrName] (its id, or its name as the switcher
  /// shows it) the way the switcher does — the unsaved-changes and outbox
  /// guards included — and opens the same screen there. Answers `{ok,
  /// companyId}`, or `{ok: false, why}`.
  ///
  /// **Never waits on a question.** It used to await the switch, and the
  /// switch awaits its guards' dialogs, which nobody answers in a capture:
  /// a screen left holding a change (E-Invoicing with EN16931 picked, whose
  /// `after` steps could not reach PEPPOL again) hung the tool until it
  /// timed out. Now an unsaved change answers at once — or, with
  /// [discard], is thrown away as the dialog's Discard would — and any
  /// other dialog the switch puts up (unsynced Outbox changes, the AI
  /// assistant still writing) is dismissed, answered as a Cancel, and named
  /// in `why`. A switch still running after [waitTicks] tenths of a second
  /// answers too, and runs on.
  static Future<Map<String, Object?>> switchCompany(
    String idOrName, {
    bool discard = false,
    int waitTicks = 300,
  }) async {
    if (!enabled) return {'ok': false};
    final services = _services;
    final router = _router;
    final context = _contextOf();
    if (services == null || router == null || context == null) {
      return {'ok': false, 'why': 'app not booted'};
    }
    final session = services.auth.session.value;
    final want = idOrName.trim().toLowerCase();
    final company = session?.companies
        .where(
          (c) =>
              c.id == idOrName ||
              c.name.toLowerCase() == want ||
              c.displayName.toLowerCase() == want,
        )
        .firstOrNull;
    if (company == null) return {'ok': false, 'why': 'no company $idOrName'};
    if (company.id == session?.currentCompanyId) {
      return {'ok': true, 'companyId': company.id};
    }
    final guard = services.unsavedChangesGuard;
    if (guard.hasUnsaved) {
      if (!discard) {
        return {
          'ok': false,
          'why': 'unsaved changes on screen; pass discard=true to drop them',
        };
      }
      if (!guard.discardWithoutAsking()) {
        return {'ok': false, 'why': 'unsaved changes that cannot be discarded'};
      }
      await GuideShotDialogs.frames();
      if (!context.mounted) return {'ok': false, 'why': 'app not booted'};
    }
    final location = router.routerDelegate.currentConfiguration.uri.toString();
    final before = _topRoute(context);
    var done = false;
    SwitchCompanyResult? outcome;
    Object? failure;
    unawaited(
      switchCompanyGuarded(
        context,
        company.id,
        companyName: company.displayName,
      ).then(
        (v) {
          outcome = v;
          done = true;
        },
        onError: (Object e) {
          failure = e;
          done = true;
        },
      ),
    );
    for (var i = 0; !done; i++) {
      if (i >= waitTicks) {
        return {
          'ok': false,
          'why': 'the switch did not finish in ${waitTicks / 10} s',
        };
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (done) break;
      final nav = _contextOf();
      final top = nav == null || !nav.mounted ? null : _topRoute(nav);
      if (top != null && !identical(top, before) && top is! PageRoute) {
        final asked = _dialogText();
        await dismiss();
        // A dismissed guard answers as a Cancel; give it a moment to.
        for (var j = 0; j < 30 && !done; j++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        return {
          'ok': false,
          'why':
              'a dialog asked before the switch and was dismissed'
              '${asked == null ? '' : ': $asked'}',
        };
      }
    }
    if (failure != null) return {'ok': false, 'why': '$failure'};
    if (outcome != SwitchCompanyResult.ok) {
      return {'ok': false, 'why': '${outcome ?? 'cancelled at a guard'}'};
    }
    router.go(
      companySafeLocation(location, services.entityRegistry.uiRoutePaths),
    );
    await GuideShotDialogs.frames();
    return {'ok': true, 'companyId': company.id};
  }

  /// The root navigator's top route under [context].
  static Route<Object?>? _topRoute(BuildContext context) {
    Route<Object?>? top;
    Navigator.of(context, rootNavigator: true).popUntil((route) {
      top = route;
      return true;
    });
    return top;
  }

  /// The title (else the body) of the alert dialog on screen, if it has one
  /// in plain text.
  static String? _dialogText() {
    for (final e in GuideShotTree.elements()) {
      final w = e.widget;
      if (w is! AlertDialog) continue;
      for (final part in [w.title, w.content]) {
        if (part is Text && (part.data ?? '').isNotEmpty) return part.data;
      }
    }
    return null;
  }

  static bool _drainsHeld = false;

  /// Holds the app offline ([offline] true) or lets it back online. Offline,
  /// it reports no connection (the offline strip shows, a change waits in the
  /// Outbox as unsent) and the sync engine starts no pass, so nothing queued
  /// reaches the server; back online, both are lifted and what is still
  /// queued drains as after any reconnect — [discardOutbox] it first to keep
  /// it off the server. Answers whether it is now offline.
  static bool setOffline(bool offline) {
    if (!enabled) return false;
    final sync = _services?.sync;
    if (offline && !_drainsHeld && sync != null) {
      sync.holdDrains();
      _drainsHeld = true;
    } else if (!offline && _drainsHeld) {
      sync?.releaseDrains();
      _drainsHeld = false;
    }
    GuideShotFlags.stayOffline.value = offline;
    return offline;
  }

  /// Answers the password prompt on screen (a user's page asks for it again)
  /// with [password], as typing it and pressing Enter does: the app keeps it
  /// for its usual few minutes and the page goes on loading. Only a prompt
  /// already showing is answered — nothing is stored for a later one.
  static Future<Map<String, Object?>> confirmPassword(String password) async {
    if (!enabled) return {'ok': false};
    final field = GuideShotTree.keyed(GuideKeys.confirmPassword);
    if (field == null) return {'ok': false, 'why': 'no password prompt'};
    if (!GuideShotDialogs.type(field, password)) {
      return {'ok': false, 'why': 'the prompt has no field'};
    }
    await GuideShotDialogs.frames();
    for (final e in GuideShotTree.below(field)) {
      if (e is StatefulElement && e.state is EditableTextState) {
        (e.state as EditableTextState).performAction(TextInputAction.done);
        break;
      }
    }
    // Answered, the prompt closes (after its exit transition).
    var open = true;
    for (var i = 0; i < 30 && open; i++) {
      await GuideShotDialogs.frames();
      open = GuideShotTree.keyed(GuideKeys.confirmPassword) != null;
    }
    return {'ok': !open};
  }

  // ---------------------------------------------------------------------------
  // The outbox, controls, text, frames
  // ---------------------------------------------------------------------------

  /// Discards every pending change in the active company's outbox, through
  /// the sync engine as a user's Discard does. 0 outside a capture build.
  static Future<int> discardOutbox(Services services) async {
    if (!enabled) return 0;
    final companyId = services.auth.session.value?.currentCompanyId;
    if (companyId == null || companyId.isEmpty) return 0;
    final before = await services.sync.pendingCountFor(companyId);
    await services.sync.discardPendingFor(companyId);
    return before;
  }

  /// The global rectangle of the widget keyed [key] (`GuideKeys`), in logical
  /// pixels (CSS pixels on the web), or null.
  static Rect? rectOf(String key) {
    if (!enabled) return null;
    final e = GuideShotTree.keyed(key);
    return e == null ? null : GuideShotTree.rectOf(e);
  }

  /// How many drawn texts on screen contain [text] (each `Text` draws one
  /// `RichText`, and a field its own text: `GuideShotTree.texts`): a sign
  /// that a screen's data has arrived.
  static int countText(String text) {
    if (!enabled) return 0;
    final want = GuideShotTree.plain(text);
    var count = 0;
    for (final t in GuideShotTree.texts()) {
      if (t.text.contains(want)) count++;
    }
    return count;
  }

  /// Waits until no frame is scheduled and nothing animates (at most
  /// [timeout]).
  static Future<void> settle({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (!enabled) return;
    final end = DateTime.now().add(timeout);
    var quiet = 0;
    while (DateTime.now().isBefore(end) && quiet < 3) {
      await SchedulerBinding.instance.endOfFrame;
      final busy =
          SchedulerBinding.instance.hasScheduledFrame ||
          SchedulerBinding.instance.transientCallbackCount > 0;
      quiet = busy ? 0 : quiet + 1;
      if (!busy) await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  // ---------------------------------------------------------------------------
  // The VM-service extensions (the iOS Simulator)
  // ---------------------------------------------------------------------------

  static bool _installed = false;

  /// Binds the hooks ([bind]) and, off the web, registers one VM-service
  /// extension per command for the iOS Simulator tool. A capture build calls
  /// it once at start-up (`main.dart`); everywhere else it returns false and
  /// does nothing.
  static bool install({
    required GoRouter router,
    required Services services,
    required BuildContext? Function() contextOf,
  }) {
    if (!enabled || _installed) return false;
    _installed = true;
    bind(router: router, services: services, contextOf: contextOf);
    // The web capture drives [run] through the entrypoint's JS bridge; a web
    // build has no VM service to register with.
    if (kIsWeb) return true;
    for (final name in _commands.keys) {
      developer.registerExtension('ext.guideShots.$name', handleExtension);
    }
    return true;
  }

  /// Answers the VM-service call [method] (`ext.guideShots.<command>`):
  /// `{"result": <what the command answers>}`, or an extension error.
  static Future<developer.ServiceExtensionResponse> handleExtension(
    String method,
    Map<String, String> params,
  ) async {
    if (!enabled) {
      return developer.ServiceExtensionResponse.error(
        developer.ServiceExtensionResponse.extensionError,
        'guide shots are off in this build',
      );
    }
    const prefix = 'ext.guideShots.';
    final command = method.startsWith(prefix)
        ? method.substring(prefix.length)
        : method;
    try {
      final result = await run(command, params);
      return developer.ServiceExtensionResponse.result(
        jsonEncode({'result': result}),
      );
    } catch (e) {
      return developer.ServiceExtensionResponse.error(
        developer.ServiceExtensionResponse.extensionError,
        '$e',
      );
    }
  }
}
