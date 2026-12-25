import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/after_emailing.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/default_items_tab_controller.dart';
import 'package:admin/app/hours_format_controller.dart';
import 'package:admin/app/list_density_controller.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/sign_out_notice.dart';
import 'package:admin/app/shortcuts/key_binding.dart';
import 'package:admin/app/shortcuts/shortcut_catalog.dart';
import 'package:admin/app/text_scale_controller.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/services/tls/certificate_facts.dart';
import 'package:admin/domain/contacts_sync/contacts_sync_types.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/private_notes_tone.dart';
import 'package:admin/domain/sidebar_badge_modes.dart';
import 'package:admin/domain/sidebar_menu.dart';
import 'package:admin/domain/tasks/kanban_prefs.dart';
import 'package:admin/domain/tasks/tasks_view_mode.dart';

import '../ui/features/shell/_shell_test_helpers.dart';

/// Every device preference moved off its default through the controller that
/// owns it, then the session ends. A deliberate sign-out must leave the
/// device preferences alone and put every account preference back on its
/// default — in memory, where the UI reads it, and on disk, where the next
/// launch does; an end that keeps local data (a 401, or an idle timeout while
/// there is unsynced work) must leave both alone. An idle timeout with nothing
/// unsynced is a sign-out, `LocalDataPolicy.destroy`, like the first case.
///
/// This replaces a source scan that could only check that each controller's
/// `resetInMemory()` was *called* from the wipe hook, and that missed the
/// controllers that had never been given one. Here nothing is wired by hand:
/// the controllers follow `DevicePrefsStore`, and a key added without a probe
/// fails the first test.
class _Probe {
  const _Probe(this.change, this.isDefault);

  /// Moves the preference off its default through its owner.
  final Future<void> Function(Services s) change;

  /// Reads the owner's in-memory value.
  final bool Function(Services s) isDefault;
}

final _customInk = const Color(0xFF445566);
// Not toggle_sidebar's catalog default (⌘B): an override equal to the
// default is no override, so a probe bound to it would read "wiped" already.
final _binding = KeyBinding.logical(
  LogicalKeyboardKey.keyB.keyId,
  usesPrimary: true,
  shift: true,
);

/// In insertion order, which matters once: the light variant is changed
/// before the custom theme, because a new preset clears its side's overrides.
final Map<PrefKey<Object>, _Probe> _probes = {
  DevicePrefKeys.locale: _Probe(
    (s) => s.locale.set(const Locale('de')),
    (s) => s.locale.value == null,
  ),
  DevicePrefKeys.themeMode: _Probe(
    (s) => s.theme.setThemeMode(ThemeMode.dark),
    (s) => s.theme.themeMode == ThemeMode.system,
  ),
  DevicePrefKeys.lightVariant: _Probe(
    (s) => s.theme.setLightVariant(LightVariant.mist),
    (s) => s.theme.lightVariant == LightVariant.sand,
  ),
  DevicePrefKeys.darkVariant: _Probe(
    (s) => s.theme.setDarkVariant(DarkVariant.carbon),
    (s) => s.theme.darkVariant == DarkVariant.espresso,
  ),
  DevicePrefKeys.customTheme: _Probe(
    (s) =>
        s.theme.setCustomOverride(Brightness.dark, CustomToken.ink, _customInk),
    (s) => s.theme.customTheme == defaultCustomTheme,
  ),
  DevicePrefKeys.textScale: _Probe(
    (s) => s.textScale.set(kTextScaleLarge),
    (s) => s.textScale.value == kTextScaleNormal,
  ),
  DevicePrefKeys.keyboardShortcuts: _Probe(
    (s) async => s.keyboardShortcuts.setBinding(
      ShortcutActionIds.toggleSidebar,
      _binding,
    ),
    (s) => !s.keyboardShortcuts.isOverridden(ShortcutActionIds.toggleSidebar),
  ),
  DevicePrefKeys.sidebarBadgeModes: _Probe(
    (s) => s.sidebarBadgeModes.set(EntityType.invoice, kBadgeModeTotal),
    (s) =>
        s.sidebarBadgeModes.modeFor(EntityType.invoice) ==
        defaultBadgeModeFor(EntityType.invoice),
  ),
  DevicePrefKeys.confirmActions: _Probe(
    (s) => s.confirmActions.set(false),
    (s) => s.confirmActions.value,
  ),
  DevicePrefKeys.statusTabs: _Probe(
    (s) => s.statusTabs.set(false),
    (s) => s.statusTabs.value,
  ),
  DevicePrefKeys.contactsSync: _Probe(
    (s) => s.contactsSync.setScope(ContactsSyncScope.assignedToMe),
    (s) => s.contactsSync.scope == ContactsSyncScope.all,
  ),
  DevicePrefKeys.phoneActions: _Probe(
    (s) => s.phoneActions.setConfirmBeforeCall(true),
    (s) => !s.phoneActions.value.confirmBeforeCall,
  ),
  DevicePrefKeys.sidebarMenu: _Probe(
    (s) => s.sidebarMenu.setLayout(SidebarMenuLayout.grid),
    (s) => s.sidebarMenu.layout == SidebarMenuLayout.list,
  ),
  DevicePrefKeys.tasksView: _Probe(
    (s) => s.tasksView.set(TasksViewMode.kanban),
    (s) => s.tasksView.value == null,
  ),
  // The collapsed columns name one account's task statuses, so the board's
  // arrangement goes with the account, like the Tasks view above.
  DevicePrefKeys.kanban: _Probe(
    (s) =>
        s.kanbanPrefs.set(const KanbanPrefs(collapsedStatusIds: {'status_1'})),
    (s) => s.kanbanPrefs.value == const KanbanPrefs(),
  ),
  DevicePrefKeys.hideUnverifiedUsers: _Probe(
    (s) => s.hideUnverifiedUsers.set(true),
    (s) => !s.hideUnverifiedUsers.value,
  ),
  DevicePrefKeys.hideEmptyPanels: _Probe(
    (s) => s.hideEmptyPanels.set(false, isPhone: true),
    (s) => s.hideEmptyPanels.value == null,
  ),
  DevicePrefKeys.sidebarCollapsed: _Probe(
    (s) => s.sidebar.set(true),
    (s) => !s.sidebar.value,
  ),
  DevicePrefKeys.defaultItemsTab: _Probe(
    (s) => s.defaultItemsTab.set(kItemsTabTasks),
    (s) => s.defaultItemsTab.value == kItemsTabProducts,
  ),
  DevicePrefKeys.listDensity: _Probe(
    (s) => s.listDensity.set(kListDensityCompact),
    (s) => s.listDensity.value == kListDensityNormal,
  ),
  DevicePrefKeys.hoursFormat: _Probe(
    (s) => s.hoursFormat.set(kHoursFormatHoursMinutes),
    (s) => s.hoursFormat.value == kHoursFormatDecimal,
  ),
  DevicePrefKeys.hidePeppolStatus: _Probe(
    (s) => s.hidePeppolStatus.set(true),
    (s) => !s.hidePeppolStatus.value,
  ),
  DevicePrefKeys.trustedCertificates: _Probe(
    (s) => s.certificateTrust.trust('pay.example.com', 443, _certificate),
    (s) => s.certificateTrust.pins.isEmpty,
  ),
  // Written just before the logout it explains — which may wipe — so it has
  // to survive one.
  DevicePrefKeys.signOutNotice: _Probe(
    (s) => s.signOutNotice.record(SignOutReason.inactivity),
    (s) => s.signOutNotice.pending == null,
  ),
  // "This machine has been told" — the next person to sign in on it isn't
  // pitched the phone app again.
  // One controller runs both promos, under the key the platform picks (the
  // desktop-app promo on a phone), so each key is probed through the store.
  DevicePrefKeys.mobileAppPromo: _Probe(
    (s) => s.devicePrefs.write(DevicePrefKeys.mobileAppPromo, '{"done":true}'),
    (s) => s.devicePrefs.read(DevicePrefKeys.mobileAppPromo) == null,
  ),
  DevicePrefKeys.desktopAppPromo: _Probe(
    (s) => s.devicePrefs.write(DevicePrefKeys.desktopAppPromo, '{"done":true}'),
    (s) => s.devicePrefs.read(DevicePrefKeys.desktopAppPromo) == null,
  ),
  // "This install has shown these notes" — the next person to sign in isn't
  // told about the same update again, and the promo's day-long hold after the
  // dialog survives the sign-out too.
  DevicePrefKeys.whatsNew: _Probe(
    (s) => s.whatsNew.noteOpened(DateTime.utc(2026, 10, 14, 12)),
    (s) => s.whatsNew.state.shownAt == null,
  ),
  // Whether this machine's checker is worth the noise of flagged SKUs.
  DevicePrefKeys.spellCheck: _Probe(
    (s) => s.spellCheck.set(false),
    (s) => s.spellCheck.value,
  ),
  // How the Tasks surfaces read on this screen, like list density.
  DevicePrefKeys.showSeconds: _Probe(
    (s) => s.showSeconds.set(true),
    (s) => !s.showSeconds.value,
  ),
  // How this screen's scroll views read, like list density.
  DevicePrefKeys.alwaysShowScrollbars: _Probe(
    (s) => s.alwaysShowScrollbars.set(true),
    (s) => !s.alwaysShowScrollbars.value,
  ),
  // Whether this device spends a download per file on a thumbnail.
  DevicePrefKeys.documentThumbnails: _Probe(
    (s) => s.documentThumbnails.set(false),
    (s) => s.documentThumbnails.value,
  ),
  // How wide this screen shows each list column.
  DevicePrefKeys.listColumnWidths: _Probe(
    (s) => s.listColumnWidths.setWidth('invoice', 'client_id', 320),
    (s) => s.listColumnWidths.value.isEmpty,
  ),
  // Which of the account's custom fields its line-item tables hide.
  DevicePrefKeys.lineItemHiddenColumns: _Probe(
    (s) => s.lineItemHiddenColumns.setHidden(
      'co1',
      task: false,
      slot: 2,
      hidden: true,
    ),
    (s) => s.lineItemHiddenColumns.value.isEmpty,
  ),
  DevicePrefKeys.privateNotesTone: _Probe(
    (s) => s.privateNotesTone.setTone(PrivateNotesTone.blue),
    (s) => s.privateNotesTone.tone == PrivateNotesTone.amber,
  ),
  // What a signed-out user gets back on their return — the sign-out that
  // fills it must not empty it.
  DevicePrefKeys.accountPrefsKept: _Probe(
    (s) => s.devicePrefs.write(
      DevicePrefKeys.accountPrefsKept,
      '{"someone":{"tasks_view":"kanban"}}',
    ),
    (s) => s.devicePrefs.read(DevicePrefKeys.accountPrefsKept) == null,
  ),
  // A security choice about this device's owner, not the signed-in account.
  DevicePrefKeys.lockAfterInactivity: _Probe(
    (s) => s.lockAfterInactivity.set(5),
    (s) => s.lockAfterInactivity.value == 0,
  ),
  DevicePrefKeys.downloadsFolder: _Probe(
    (s) => s.downloadsFolder.set('/x'),
    (s) => s.downloadsFolder.value == '',
  ),
  // "This device has been asked" — and its install age — survive a sign-out,
  // so the next person here isn't asked the day after someone declined.
  DevicePrefKeys.reviewPrompt: _Probe(
    (s) => s.reviewPrompt.noteRatedManually(),
    (s) => !s.reviewPrompt.state.done,
  ),
  // "This device has greeted this person" — a sign-out must not make the
  // Welcome greet them again, and the promo's hold after it survives too.
  DevicePrefKeys.welcome: _Probe(
    (s) => s.welcome.noteOpened(),
    (s) => s.welcome.state.shownAt == null,
  ),
  // A reader used with one account doesn't offer card payments to the next.
  DevicePrefKeys.cardReaderUsed: _Probe(
    (s) => s.terminal.noteReaderUsed(),
    (s) => !s.terminal.readerUsed,
  ),
  // Each merchant signing in sees Apple's "How to Tap" once.
  DevicePrefKeys.howToTapShown: _Probe(
    (s) => s.terminal.markHowToTapShown(),
    (s) => s.terminal.howToTapDue,
  ),
  // Each merchant turns Tap to Pay on iPhone on for themselves.
  DevicePrefKeys.tapToPayAnnounced: _Probe(
    (s) => s.terminal.markTapToPayAnnounced(),
    (s) => !s.terminal.tapToPayAnnounced,
  ),
  // Each admin is told once per company that contact links changed.
  DevicePrefKeys.portalLinksNoticeSeen: _Probe(
    (s) => s.portalLinksNotice.markSeen('co'),
    (s) => !s.portalLinksNotice.isSeen('co'),
  ),
  // A payment still being checked belongs to the account that took it.
  DevicePrefKeys.pendingCardPayments: _Probe(
    (s) => s.terminal.notePending(
      companyId: 'co',
      invoiceId: 'inv',
      paymentIntentId: 'pi_probe',
    ),
    (s) => s.terminal.pendingFor('co', 'inv') == null,
  ),
  // "This browser has been told" — the web's idle timeout signs people out
  // on its own, and the banner must not come back each time.
  DevicePrefKeys.webAppBannerDismissed: _Probe(
    (s) => s.webAppBanner.dismiss(),
    (s) => !s.webAppBanner.dismissed,
  ),
  // How this device's editors behave after a Save — a look-and-feel choice
  // of the device, kept across a sign-out like the theme.
  DevicePrefKeys.afterSaving: _Probe(
    (s) => s.afterSaving.set(false, isPhone: false),
    (s) => s.afterSaving.value == null,
  ),
  // Whether a Save of a billing document also prints it — whether this
  // device has a printer to send it to, kept across a sign-out like After
  // Saving.
  DevicePrefKeys.printAfterSaving: _Probe(
    (s) => s.printAfterSaving.set(true),
    (s) => !s.printAfterSaving.value,
  ),
  // This computer's printer and folder for a sent invoice: kept across a
  // sign-out, like Print After Saving.
  DevicePrefKeys.afterEmailing: _Probe(
    (s) => s.afterEmailing.update(
      const AfterEmailingPrefs(print: true, save: true, folder: '/tmp/x'),
    ),
    (s) => !s.afterEmailing.prefs.any,
  ),
  // Whose choice the appearance was: a sign-out forgets it — the look itself
  // stays (the theme probes above) — so the next person to sign in adopts
  // their own synced one rather than racing it.
  DevicePrefKeys.appearanceSyncedAt: _Probe(
    (s) => s.theme.setThemeMode(ThemeMode.light),
    (s) => s.theme.syncedAt == null,
  ),
  // This install has met an account's synced appearance: a shared device
  // never uploads the last user's unstamped look as the next one's.
  DevicePrefKeys.appearanceSeeded: _Probe(
    (s) => s.devicePrefs.write(DevicePrefKeys.appearanceSeeded, true),
    (s) => s.devicePrefs.read(DevicePrefKeys.appearanceSeeded) != true,
  ),
  // Which teammates' comments this user has read: the next person to sign in
  // has read nothing, and the returning user gets it back.
  DevicePrefKeys.commentReads: _Probe(
    (s) => s.devicePrefs.write(
      DevicePrefKeys.commentReads,
      '{"user":"u1","companies":{"co":{"base":1}}}',
    ),
    (s) => s.devicePrefs.read(DevicePrefKeys.commentReads) == null,
  ),
  // The AI assistant: this install's session id stays with the device;
  // whether the user opened it is theirs, so the next person sees the "new"
  // dot.
  DevicePrefKeys.assistantSeen: _Probe(
    (s) => s.devicePrefs.write(DevicePrefKeys.assistantSeen, true),
    (s) => s.devicePrefs.read(DevicePrefKeys.assistantSeen) == null,
  ),
  // An Apple install's own consent is the user's: the next person is asked.
  DevicePrefKeys.assistantInstallConsent: _Probe(
    (s) => s.devicePrefs.write(DevicePrefKeys.assistantInstallConsent, '1'),
    (s) => s.devicePrefs.read(DevicePrefKeys.assistantInstallConsent) == null,
  ),
  // Turned on for one server's features: the next sign-in may be to another.
  DevicePrefKeys.trialAssistant: _Probe(
    (s) => s.trials.assistant.set(true),
    (s) => !s.trials.assistant.value,
  ),
  DevicePrefKeys.trialGallery: _Probe(
    (s) => s.trials.gallery.set(true),
    (s) => !s.trials.gallery.value,
  ),
  // Where the floating timer sits on this screen, like list density.
  DevicePrefKeys.timerPillMinimized: _Probe(
    (s) => s.devicePrefs.write(DevicePrefKeys.timerPillMinimized, true),
    (s) => s.devicePrefs.read(DevicePrefKeys.timerPillMinimized) == null,
  ),
  DevicePrefKeys.timerPillAtStart: _Probe(
    (s) => s.devicePrefs.write(DevicePrefKeys.timerPillAtStart, true),
    (s) => s.devicePrefs.read(DevicePrefKeys.timerPillAtStart) == null,
  ),
  // How this device is used: the next person to sign in keeps it downloaded
  // too. Probed through the store, so turning it on starts no Sync pass.
  DevicePrefKeys.keepAllData: _Probe(
    (s) => s.devicePrefs.write(DevicePrefKeys.keepAllData, true),
    (s) => s.devicePrefs.read(DevicePrefKeys.keepAllData) == null,
  ),
  // Names the account's companies: forgotten with its data.
  DevicePrefKeys.fullDownloadAt: _Probe(
    (s) => s.devicePrefs.write(DevicePrefKeys.fullDownloadAt, '{"co":1}'),
    (s) => s.devicePrefs.read(DevicePrefKeys.fullDownloadAt) == null,
  ),
  // How this Mac's menu bar is arranged.
  DevicePrefKeys.menuBarTimer: _Probe(
    (s) => s.menuBarTimer.set(false),
    (s) => s.menuBarTimer.value,
  ),
  DevicePrefKeys.menuBarTotals: _Probe(
    (s) => s.devicePrefs.write(DevicePrefKeys.menuBarTotals, 'today'),
    (s) => s.devicePrefs.read(DevicePrefKeys.menuBarTotals) == null,
  ),
  // What the tasks on this device are known to hold: gone with them.
  DevicePrefKeys.menuBarTotalsFetch: _Probe(
    (s) =>
        s.devicePrefs.write(DevicePrefKeys.menuBarTotalsFetch, '{"co":[0,0]}'),
    (s) => s.devicePrefs.read(DevicePrefKeys.menuBarTotalsFetch) == null,
  ),
  DevicePrefKeys.trayHintShown: _Probe(
    (s) => s.devicePrefs.write(DevicePrefKeys.trayHintShown, true),
    (s) => s.devicePrefs.read(DevicePrefKeys.trayHintShown) == null,
  ),
  DevicePrefKeys.trayRecordingHintShown: _Probe(
    (s) => s.devicePrefs.write(DevicePrefKeys.trayRecordingHintShown, true),
    (s) => s.devicePrefs.read(DevicePrefKeys.trayRecordingHintShown) == null,
  ),
  DevicePrefKeys.menuBarAnimations: _Probe(
    (s) => s.menuBarAnimations.set(false),
    (s) => s.menuBarAnimations.value,
  ),
  // When this account last ran a timer: the next person's menu bar stays
  // empty until they run one.
  DevicePrefKeys.menuBarTimerUsedOn: _Probe(
    (s) => s.devicePrefs.write(DevicePrefKeys.menuBarTimerUsedOn, '2026-12-08'),
    (s) => s.devicePrefs.read(DevicePrefKeys.menuBarTimerUsedOn) == null,
  ),
  // How this phone shows its timer outside the app (docs/timer-everywhere.md).
  DevicePrefKeys.timerEverywhere: _Probe(
    (s) => s.timerEverywhere.set(false),
    (s) => s.timerEverywhere.value,
  ),
  DevicePrefKeys.timerStillOnItAfter: _Probe(
    (s) => s.timerStillOnItAfter.set('2'),
    (s) => s.timerStillOnItAfter.value == '6',
  ),
  // Names on a locked phone: the next person starts hidden.
  DevicePrefKeys.timerLockScreenNames: _Probe(
    (s) => s.timerLockScreenNames.set(true),
    (s) => !s.timerLockScreenNames.value,
  ),
  // How this device likes its task lines: nobody's data, so it stays.
  DevicePrefKeys.invoiceTaskLines: _Probe(
    (s) => s.devicePrefs.write(DevicePrefKeys.invoiceTaskLines, 'per_day'),
    (s) => s.devicePrefs.read(DevicePrefKeys.invoiceTaskLines) == null,
  ),
  // And its expense lines.
  DevicePrefKeys.invoiceExpenseLines: _Probe(
    (s) => s.devicePrefs.write(DevicePrefKeys.invoiceExpenseLines, 'by_date'),
    (s) => s.devicePrefs.read(DevicePrefKeys.invoiceExpenseLines) == null,
  ),
  // Both name the account's tasks.
  DevicePrefKeys.weeklyAddedRows: _Probe(
    (s) => s.devicePrefs.write(
      DevicePrefKeys.weeklyAddedRows,
      '{"2026-03-09":["t1"]}',
    ),
    (s) => s.devicePrefs.read(DevicePrefKeys.weeklyAddedRows) == null,
  ),
  DevicePrefKeys.weeklyTemplates: _Probe(
    (s) => s.devicePrefs.write(
      DevicePrefKeys.weeklyTemplates,
      '[{"id":"1","name":"n","tasks":["t1"]}]',
    ),
    (s) => s.devicePrefs.read(DevicePrefKeys.weeklyTemplates) == null,
  ),
  DevicePrefKeys.pinnedTimers: _Probe(
    (s) => s.devicePrefs.write(
      DevicePrefKeys.pinnedTimers,
      '[{"id":"1","company":"co1","task":"t1"}]',
    ),
    (s) => s.devicePrefs.read(DevicePrefKeys.pinnedTimers) == null,
  ),
  DevicePrefKeys.globalHotkeys: _Probe(
    (s) =>
        s.devicePrefs.write(DevicePrefKeys.globalHotkeys, 'toggle_timer=off'),
    (s) => s.devicePrefs.read(DevicePrefKeys.globalHotkeys) == null,
  ),
  DevicePrefKeys.timeViewLayouts: _Probe(
    (s) => s.devicePrefs.write(
      DevicePrefKeys.timeViewLayouts,
      'daily:timeline;calendar:week',
    ),
    (s) => s.devicePrefs.read(DevicePrefKeys.timeViewLayouts) == null,
  ),
  // How this device wants budget alerts: nobody's data.
  DevicePrefKeys.budgetAlerts: _Probe(
    (s) => s.devicePrefs.write(
      DevicePrefKeys.budgetAlerts,
      '{"enabled":false,"thresholds":[100]}',
    ),
    (s) => s.devicePrefs.read(DevicePrefKeys.budgetAlerts) == null,
  ),
  // It names the account's tasks and projects.
  DevicePrefKeys.budgetAlertsAnnounced: _Probe(
    (s) => s.devicePrefs.write(
      DevicePrefKeys.budgetAlertsAnnounced,
      '{"task:t1:estimate":80}',
    ),
    (s) => s.devicePrefs.read(DevicePrefKeys.budgetAlertsAnnounced) == null,
  ),
  // How this device checks time: nobody's data.
  DevicePrefKeys.timeCheck: _Probe(
    (s) => s.devicePrefs.write(
      DevicePrefKeys.timeCheck,
      '{"enabled":false,"longHours":12,"range":"thisWeek"}',
    ),
    (s) => s.devicePrefs.read(DevicePrefKeys.timeCheck) == null,
  ),
  // It names the account's tasks.
  DevicePrefKeys.timeCheckDismissed: _Probe(
    (s) => s.devicePrefs.write(
      DevicePrefKeys.timeCheckDismissed,
      '{"co1":["zero|t1@1-1"]}',
    ),
    (s) => s.devicePrefs.read(DevicePrefKeys.timeCheckDismissed) == null,
  ),
  // This device's calendars: the device's, not the account's.
  DevicePrefKeys.deviceMeetings: _Probe(
    (s) => s.devicePrefs.write(
      DevicePrefKeys.deviceMeetings,
      '{"enabled":true,"calendars_on":["cal1"]}',
    ),
    (s) => s.devicePrefs.read(DevicePrefKeys.deviceMeetings) == null,
  ),
  // It names the account's tasks.
  DevicePrefKeys.deviceMeetingsRecord: _Probe(
    (s) => s.devicePrefs.write(
      DevicePrefKeys.deviceMeetingsRecord,
      '{"logged":{"device:e1@1":"t1"}}',
    ),
    (s) => s.devicePrefs.read(DevicePrefKeys.deviceMeetingsRecord) == null,
  ),
  // When this device's owner works: nobody's data.
  DevicePrefKeys.trackingReminders: _Probe(
    (s) => s.devicePrefs.write(
      DevicePrefKeys.trackingReminders,
      '{"startOn":true}',
    ),
    (s) => s.devicePrefs.read(DevicePrefKeys.trackingReminders) == null,
  ),
  DevicePrefKeys.trackingReminderLog: _Probe(
    (s) => s.devicePrefs.write(
      DevicePrefKeys.trackingReminderLog,
      '{"day":"2026-03-09","silenced":true}',
    ),
    (s) => s.devicePrefs.read(DevicePrefKeys.trackingReminderLog) == null,
  ),
  DevicePrefKeys.idleMinutes: _Probe(
    (s) => s.devicePrefs.write(DevicePrefKeys.idleMinutes, '15'),
    (s) => s.devicePrefs.read(DevicePrefKeys.idleMinutes) == null,
  ),
  // Offered once per device, whoever signs in.
  DevicePrefKeys.timerNotificationOffered: _Probe(
    (s) => s.devicePrefs.write(DevicePrefKeys.timerNotificationOffered, true),
    (s) => s.devicePrefs.read(DevicePrefKeys.timerNotificationOffered) == null,
  ),
  // It names the account's tasks.
  DevicePrefKeys.timerKeepGoing: _Probe(
    (s) => s.timerKeepGoing.set('{"co|t|0":1}'),
    (s) => s.timerKeepGoing.value.isEmpty,
  ),
  // Both name the account's tasks.
  DevicePrefKeys.timerStartedHere: _Probe(
    (s) => s.timerStartedHere.set('["co|t|0"]'),
    (s) => s.timerStartedHere.value.isEmpty,
  ),
  DevicePrefKeys.timerQueuedStops: _Probe(
    (s) => s.timerQueuedStops.set('[]'),
    (s) => s.timerQueuedStops.value.isEmpty,
  ),
  // Both name the account's expenses.
  DevicePrefKeys.receiptFingerprints: _Probe(
    (s) => s.receiptFingerprints.set('{"co":[["fp","e1"]]}'),
    (s) => s.receiptFingerprints.value.isEmpty,
  ),
  DevicePrefKeys.expenseDuplicatesKept: _Probe(
    (s) => s.expenseDuplicatesKept.set('{"co":["a|b"]}'),
    (s) => s.expenseDuplicatesKept.value.isEmpty,
  ),
  // The review inbox's dismissals name the account's expenses and
  // transactions (docs/expense-review-inbox.md).
  DevicePrefKeys.reviewDismissals: _Probe(
    (s) => s.reviewDismissals.set('{"co":["pair:t|e"]}'),
    (s) => s.reviewDismissals.value.isEmpty,
  ),
  // Automatic timesheets' rules and learned choices name the account's
  // tasks and clients (docs/automatic-timesheets.md).
  DevicePrefKeys.autoTimesheetsHandled: _Probe(
    (s) => s.autoTimesheetsHandled.set('{"2027-03-16":[[1,2]]}'),
    (s) => s.autoTimesheetsHandled.value.isEmpty,
  ),
  // The entries logged here name the account's tasks.
  DevicePrefKeys.autoTimesheetsLoggedHere: _Probe(
    (s) => s.autoTimesheetsLoggedHere.set('[["co","t",1,0]]'),
    (s) => s.autoTimesheetsLoggedHere.value.isEmpty,
  ),
  // It goes with the consent it reminds under.
  DevicePrefKeys.autoTimesheetsReminder: _Probe(
    (s) => s.autoTimesheetsReminder.set('1050'),
    (s) => s.autoTimesheetsReminder.value.isEmpty,
  ),
  DevicePrefKeys.autoTimesheetsReminded: _Probe(
    (s) => s.autoTimesheetsReminded.set('2027-03-16'),
    (s) => s.autoTimesheetsReminded.value.isEmpty,
  ),
  DevicePrefKeys.autoTimesheetsLearning: _Probe(
    (s) => s.autoTimesheetsLearning.set(
      '{"co":{"rules":[],"learned":[{"app":"a","key":"k","to":{"t":"t1"}}]}}',
    ),
    (s) => s.autoTimesheetsLearning.value.isEmpty,
  ),
  // Automatic timesheets' tracking was this person's consent; nobody after
  // them inherits it, or its pause.
  DevicePrefKeys.autoTimesheetsRecording: _Probe(
    (s) => s.autoTimesheetsRecording.set(true),
    (s) => !s.autoTimesheetsRecording.value,
  ),
  DevicePrefKeys.autoTimesheetsPausedUntil: _Probe(
    (s) => s.autoTimesheetsPausedUntil.set('1800000000000'),
    (s) => s.autoTimesheetsPausedUntil.value.isEmpty,
  ),
  // The consent, like tracking, was this person's; what it covered (titles)
  // goes with it. The exclusions, retention and the discovery card's "no"
  // are the user's own choices, kept for their return only.
  DevicePrefKeys.autoTimesheetsConsent: _Probe(
    (s) => s.autoTimesheetsConsent.set('{"v":1,"at":1800000000000}'),
    (s) => s.autoTimesheetsConsent.value.isEmpty,
  ),
  DevicePrefKeys.autoTimesheetsTitles: _Probe(
    (s) => s.autoTimesheetsTitles.set(true),
    (s) => !s.autoTimesheetsTitles.value,
  ),
  DevicePrefKeys.autoTimesheetsExcludedApps: _Probe(
    (s) => s.autoTimesheetsExcludedApps.set('[{"id":"com.apple.MobileSMS"}]'),
    (s) => s.autoTimesheetsExcludedApps.value.isEmpty,
  ),
  DevicePrefKeys.autoTimesheetsRetentionDays: _Probe(
    (s) => s.autoTimesheetsRetentionDays.set('90'),
    (s) => s.autoTimesheetsRetentionDays.value.isEmpty,
  ),
  DevicePrefKeys.autoTimesheetsDiscoveryHidden: _Probe(
    (s) => s.autoTimesheetsDiscoveryHidden.set('dismissed'),
    (s) => s.autoTimesheetsDiscoveryHidden.value.isEmpty,
  ),
  // The watch apps' offers and results name the account's tasks
  // (docs/watch-apps.md).
  DevicePrefKeys.timerWatchOffers: _Probe(
    (s) =>
        s.timerWatchOffers.set('[{"companyId":"co","taskId":"t","until":1}]'),
    (s) => s.timerWatchOffers.value.isEmpty,
  ),
  DevicePrefKeys.timerWatchResults: _Probe(
    (s) => s.timerWatchResults.set(
      '[{"id":"c","kind":"stop","outcome":"applied","at":1}]',
    ),
    (s) => s.timerWatchResults.value.isEmpty,
  ),
  // It puts the account's client names into the device's search; the next
  // person to sign in starts with it off (docs/system-search.md).
  DevicePrefKeys.systemSearch: _Probe(
    (s) => s.systemSearchEnabled.set(true),
    (s) => !s.systemSearchEnabled.value,
  ),
  // The Focus filter's record names one of the account's companies
  // (docs/focus-filter.md).
  DevicePrefKeys.focusFilterHandled: _Probe(
    (s) => s.devicePrefs.write(
      DevicePrefKeys.focusFilterHandled,
      '{"seq":1,"companyId":"co","paused":false}',
    ),
    (s) => s.devicePrefs.read(DevicePrefKeys.focusFilterHandled) == null,
  ),
  DevicePrefKeys.productPickerSort: _Probe(
    (s) => s.devicePrefs.write(DevicePrefKeys.productPickerSort, 'custom2'),
    (s) => s.devicePrefs.read(DevicePrefKeys.productPickerSort) == null,
  ),
};

final _certificate = CertificateFacts(
  sha256: 'ab' * 32,
  subject: '/CN=pay.example.com',
  issuer: '/CN=pay.example.com',
  notBefore: DateTime.utc(2026, 1, 1, 12),
  notAfter: DateTime.utc(2027, 1, 1, 12),
);

void main() {
  test('every device preference has a probe', () {
    expect(
      {for (final k in DevicePrefKeys.all) k.name},
      {for (final k in _probes.keys) k.name},
      reason:
          'a new DevicePrefKeys entry needs a probe here, so its behaviour '
          'across a sign-out is decided and pinned',
    );
  });

  Future<ShellFixture> changedEverything() async {
    final fixture = await buildFixture(
      companies: const [FakeCompany(id: 'co1', name: 'Acme')],
    );
    for (final MapEntry(:key, value: probe) in _probes.entries) {
      await probe.change(fixture.services);
      expect(
        probe.isDefault(fixture.services),
        isFalse,
        reason: 'the ${key.name} probe must move it off its default',
      );
    }
    // The shortcut write is fire-and-forget; let it land.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return fixture;
  }

  test('a deliberate sign-out keeps the device preferences and forgets the '
      'account ones, in memory and on disk', () async {
    final fixture = await changedEverything();
    addTearDown(fixture.dispose);

    await fixture.services.auth.logout(data: LocalDataPolicy.destroy);

    final rows = await fixture.db.devicePrefsDao.readAll();
    for (final MapEntry(:key, value: probe) in _probes.entries) {
      final kept = key.scope == PrefScope.device;
      expect(
        probe.isDefault(fixture.services),
        !kept,
        reason: kept
            ? '${key.name} belongs to the device — a sign-out keeps it'
            : '${key.name} belongs to the account — the next person to sign '
                  'in must not inherit it',
      );
      expect(rows.containsKey(key.name), kept, reason: '${key.name} on disk');
    }
  });

  test('an end that keeps local data keeps every preference', () async {
    final fixture = await changedEverything();
    addTearDown(fixture.dispose);

    await fixture.services.auth.logout(data: LocalDataPolicy.keep);

    final rows = await fixture.db.devicePrefsDao.readAll();
    for (final MapEntry(:key, value: probe) in _probes.entries) {
      expect(probe.isDefault(fixture.services), isFalse, reason: key.name);
      expect(rows.containsKey(key.name), isTrue, reason: key.name);
    }
  });
}
