import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/scheduler.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/guide_shot_flags.dart';
import 'package:admin/app/services.dart';
import 'package:admin/domain/help/help_dialogs.dart';
import 'package:admin/domain/release_notes.dart';
import 'package:admin/domain/welcome.dart';
import 'package:admin/ui/features/clients/widgets/detail/add_comment_dialog.dart';
import 'package:admin/ui/features/comments_inbox/comments_inbox_sheet.dart';
import 'package:admin/ui/features/feedback/contact_us_dialog.dart';
import 'package:admin/ui/features/help/open_help.dart';
import 'package:admin/ui/features/recurring_invoices/widgets/increase_prices_dialog.dart';
import 'package:admin/ui/features/shell/widgets/about_dialog.dart';
import 'package:admin/ui/features/shell/widgets/command_palette.dart';
import 'package:admin/ui/features/shell/widgets/health_check_dialog.dart';
import 'package:admin/ui/features/shell/widgets/keyboard_shortcuts_dialog.dart';
import 'package:admin/ui/features/tasks/timer_panel/timer_panel.dart';
import 'package:admin/ui/features/welcome/welcome_dialog.dart';
import 'package:admin/ui/features/whats_new/whats_new_dialog.dart';

/// The user guide's screenshot hooks — **demo builds only**
/// (`Env.isDemoBuild`, a compile-time constant: every other build, the store
/// and release builds included, compiles them out, and
/// `guide_shot_hooks_test` proves each one inert there). They let the guide's
/// screenshot tool (`~/Code/admin-guide-wt/tools/guide_shots`, not in this
/// repo) put the app where a shot needs it:
///
/// * `?tab=<EntityDetailTab.id>` on a record route opens that tab
///   (`EntityDetailTabs`);
/// * a dialog opens by the name the guide gives it ([openDialog]; the names
///   are `HelpDialogs`');
/// * on the iOS Simulator, where a URL reaches only records, VM-service
///   extensions drive the rest ([install]: `ext.guideShots.go`, `setScheme`,
///   `settle`, `countText`, `openDialog`, `selectTab`, `rectOf`,
///   `stayOffline`, `discardOutbox`);
/// * `GuideShotFlags.stayOffline` holds the app offline
///   (`GuideShotConnectivity`), and
///   [discardOutbox] empties the outbox, for running-timer, draft and offline
///   shots;
/// * [rectOf] finds a control by its stable key (`GuideKeys`), for a ring
///   around it now and "Show me" later.
abstract final class GuideShotHooks {
  /// Whether the hooks act: a demo build (`GuideShotFlags.enabled`).
  static bool get enabled => GuideShotFlags.enabled;

  /// Openers a screen registers while it shows (a record's Send Email, its
  /// Run Template), by dialog name.
  static final Map<String, Future<void> Function(BuildContext)> _registered =
      {};

  /// [opener] opens [dialog] from the screen showing now; the returned
  /// callback unregisters it. Does nothing outside a demo build.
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

  /// The names [openDialog] can open now.
  static Set<String> get openable =>
      enabled ? {..._builtIn.keys, ..._registered.keys} : const {};

  /// Opens the dialog the guide calls [name] (`@whats_new` or `whats_new`).
  /// False when it is not a guide name, nothing can open it from here, or
  /// this is not a demo build.
  static Future<bool> openDialog(BuildContext context, String name) async {
    if (!enabled) return false;
    final dialog = HelpDialogs.byName(name);
    if (dialog == null) return false;
    final opener = _registered[dialog.name] ?? _builtIn[dialog.name];
    if (opener == null) return false;
    unawaited(opener(context));
    return true;
  }

  /// Discards every pending change in the active company's outbox, through
  /// the sync engine as a user's Discard does. 0 outside a demo build.
  static Future<int> discardOutbox(Services services) async {
    if (!enabled) return 0;
    final companyId = services.auth.session.value?.currentCompanyId;
    if (companyId == null || companyId.isEmpty) return 0;
    final before = await services.sync.pendingCountFor(companyId);
    await services.sync.discardPendingFor(companyId);
    return before;
  }

  /// The global rectangle of the widget keyed [key] (`GuideKeys`), or null.
  static Rect? rectOf(String key) {
    if (!enabled) return null;
    Rect? found;
    void visit(Element e) {
      if (found != null) return;
      final k = e.widget.key;
      if (k is ValueKey && k.value == key) {
        final box = e.renderObject;
        if (box is RenderBox && box.hasSize && box.attached) {
          found = box.localToGlobal(Offset.zero) & box.size;
          return;
        }
      }
      e.visitChildren(visit);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(visit);
    return found;
  }

  /// How many `Text` / `RichText` widgets on screen read exactly [text].
  static int countText(String text) {
    if (!enabled) return 0;
    var count = 0;
    void visit(Element e) {
      final w = e.widget;
      if (w is Text && (w.data ?? w.textSpan?.toPlainText()) == text) count++;
      if (w is RichText && w.text.toPlainText() == text) count++;
      e.visitChildren(visit);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(visit);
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

  static bool _installed = false;

  /// Registers the VM-service extensions the iOS Simulator tool drives. A
  /// demo build calls it once at start-up (`main.dart`); everywhere else it
  /// returns false and registers nothing.
  static bool install({
    required GoRouter router,
    required Services services,
    required BuildContext? Function() contextOf,
  }) {
    if (!enabled || _installed) return false;
    _installed = true;

    Future<developer.ServiceExtensionResponse> ok(Object? result) async =>
        developer.ServiceExtensionResponse.result(
          jsonEncode({'result': result}),
        );

    void add(
      String name,
      FutureOr<Object?> Function(Map<String, String> params) run,
    ) {
      developer.registerExtension('ext.guideShots.$name', (_, params) async {
        try {
          return await ok(await run(params));
        } catch (e) {
          return developer.ServiceExtensionResponse.error(
            developer.ServiceExtensionResponse.extensionError,
            '$e',
          );
        }
      });
    }

    add('go', (p) {
      router.go(p['route'] ?? '/dashboard');
      return true;
    });
    add('selectTab', (p) {
      GuideShotFlags.requestTab(p['tab'] ?? '');
      return true;
    });
    add('setScheme', (p) async {
      final theme = services.theme;
      final mode = switch (p['mode']) {
        'dark' => ThemeMode.dark,
        'light' => ThemeMode.light,
        _ => ThemeMode.system,
      };
      await theme.setThemeMode(mode);
      final palette = p['palette'];
      for (final v in LightVariant.values) {
        if (v.name == palette) await theme.setLightVariant(v);
      }
      for (final v in DarkVariant.values) {
        if (v.name == palette) await theme.setDarkVariant(v);
      }
      return true;
    });
    add('settle', (p) async {
      await settle();
      return true;
    });
    add('countText', (p) => countText(p['text'] ?? ''));
    add('openDialog', (p) async {
      final context = contextOf();
      if (context == null) return false;
      return openDialog(context, p['name'] ?? '');
    });
    add('rectOf', (p) {
      final r = rectOf(p['key'] ?? '');
      return r == null
          ? null
          : {
              'left': r.left,
              'top': r.top,
              'width': r.width,
              'height': r.height,
            };
    });
    add('stayOffline', (p) {
      GuideShotFlags.stayOffline.value = p['on'] == 'true';
      return GuideShotFlags.stayOffline.value;
    });
    add('discardOutbox', (p) => discardOutbox(services));
    return true;
  }
}

/// Stable keys on the controls the guide's screenshots ring (and "Show me"
/// will point at). Never rename one: the guide refers to it by this string.
abstract final class GuideKeys {
  /// Every screen's **?** (`HelpButton`).
  static const helpButton = 'help_button';

  /// The running-timer bar (phone) and pill (desktop).
  static const timerBar = 'guide.timer_bar';

  /// A list's "New …" button.
  static const newRecord = 'guide.new_record';

  /// The sidebar's User Guide.
  static const sidebarUserGuide = 'guide.sidebar.user_guide';
}
