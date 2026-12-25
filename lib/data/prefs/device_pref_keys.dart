/// Whether a device preference belongs to the device or to whoever is signed
/// in — which decides whether wiping local data forgets it.
enum PrefScope {
  /// Kept when local data is wiped (a deliberate sign-out, or another identity
  /// signing in): how the app looks and responds on this device.
  device,

  /// Forgotten with the signed-in user's data: it describes their account —
  /// its entities, roster, dashboard or companies — and the next person to
  /// sign in on this device must not inherit it.
  account,
}

/// How a preference's value is written to its `device_prefs` row.
sealed class PrefCodec<T extends Object> {
  const PrefCodec();

  static const PrefCodec<String> string = _StringCodec();
  static const PrefCodec<bool> boolean = _BoolCodec();
  static const PrefCodec<double> decimal = _DoubleCodec();

  String encode(T value);

  /// Null when [raw] isn't a [T] — written by a newer build, say — which reads
  /// exactly like a preference that was never set.
  T? decode(String raw);
}

final class _StringCodec extends PrefCodec<String> {
  const _StringCodec();

  @override
  String encode(String value) => value;

  @override
  String decode(String raw) => raw;
}

/// `'1'` / `'0'` — also what SQLite made of the `nav_state` BOOLEAN columns
/// when v12 copied them into the TEXT `value` column.
final class _BoolCodec extends PrefCodec<bool> {
  const _BoolCodec();

  @override
  String encode(bool value) => value ? '1' : '0';

  @override
  bool? decode(String raw) => switch (raw) {
    '1' || 'true' => true,
    '0' || 'false' => false,
    _ => null,
  };
}

final class _DoubleCodec extends PrefCodec<double> {
  const _DoubleCodec();

  @override
  String encode(double value) => value.toString();

  @override
  double? decode(String raw) => double.tryParse(raw);
}

/// One device preference: the name of its `device_prefs` row, how its value
/// is encoded there, and whether a data wipe forgets it.
final class PrefKey<T extends Object> {
  const PrefKey(this.name, this.codec, this.scope);

  final String name;
  final PrefCodec<T> codec;
  final PrefScope scope;

  @override
  String toString() => 'PrefKey($name)';
}

/// A reserved `device_prefs` row: present once the store's `nav_state`
/// preference columns have been copied into `device_prefs`
/// (`carryNavStatePrefs`). Never a preference, and never wiped.
const String kPrefsCarriedFromNavState = '_carried_from_nav_state';

/// Every device preference. Adding one is adding a key here — no schema
/// change, no migration. A name is a row on installed devices, so it is never
/// renamed or reused (`test/data/prefs/device_pref_keys_test.dart`).
abstract final class DevicePrefKeys {
  // The seventeen that were `nav_state` columns through schema v11. Each row
  // is named after its column, so v12 could copy them across by name.
  static const locale = PrefKey<String>(
    'locale',
    PrefCodec.string,
    PrefScope.device,
  );
  static const themeMode = PrefKey<String>(
    'theme_mode',
    PrefCodec.string,
    PrefScope.device,
  );
  static const lightVariant = PrefKey<String>(
    'light_variant',
    PrefCodec.string,
    PrefScope.device,
  );
  static const darkVariant = PrefKey<String>(
    'dark_variant',
    PrefCodec.string,
    PrefScope.device,
  );
  static const customTheme = PrefKey<String>(
    'custom_theme_json',
    PrefCodec.string,
    PrefScope.device,
  );
  static const textScale = PrefKey<double>(
    'text_scale',
    PrefCodec.decimal,
    PrefScope.device,
  );
  static const keyboardShortcuts = PrefKey<String>(
    'keyboard_shortcuts_json',
    PrefCodec.string,
    PrefScope.device,
  );
  static const sidebarBadgeModes = PrefKey<String>(
    'sidebar_badge_modes_json',
    PrefCodec.string,
    PrefScope.account,
  );
  static const confirmActions = PrefKey<bool>(
    'confirm_actions',
    PrefCodec.boolean,
    PrefScope.account,
  );
  static const statusTabs = PrefKey<bool>(
    'status_tabs',
    PrefCodec.boolean,
    PrefScope.device,
  );
  static const contactsSync = PrefKey<String>(
    'contacts_sync_json',
    PrefCodec.string,
    PrefScope.account,
  );
  static const phoneActions = PrefKey<String>(
    'phone_actions_json',
    PrefCodec.string,
    PrefScope.device,
  );
  static const sidebarMenu = PrefKey<String>(
    'sidebar_menu_json',
    PrefCodec.string,
    PrefScope.account,
  );
  static const tasksView = PrefKey<String>(
    'tasks_view',
    PrefCodec.string,
    PrefScope.account,
  );

  /// How the kanban board is drawn — card fields, lane grouping, collapsed
  /// columns — as `KanbanPrefs` JSON (docs/tasks-views.md). The collapsed set
  /// names this account's statuses, so a sign-out forgets it, like
  /// [tasksView].
  static const kanban = PrefKey<String>(
    'kanban_json',
    PrefCodec.string,
    PrefScope.account,
  );
  static const hideUnverifiedUsers = PrefKey<bool>(
    'hide_unverified_users',
    PrefCodec.boolean,
    PrefScope.account,
  );
  static const hideEmptyPanels = PrefKey<bool>(
    'hide_empty_panels',
    PrefCodec.boolean,
    PrefScope.account,
  );
  static const sidebarCollapsed = PrefKey<bool>(
    'sidebar_collapsed',
    PrefCodec.boolean,
    PrefScope.device,
  );

  /// Which items tab (`products` / `tasks`) a billing document opens on when
  /// its lines don't decide (React #3355's `default_tab`). The user's habit,
  /// so it follows the account.
  static const defaultItemsTab = PrefKey<String>(
    'default_items_tab',
    PrefCodec.string,
    PrefScope.account,
  );

  /// List row density (`normal` / `compact`) — how tightly entity lists pack
  /// their rows. How the app looks on this screen, like [textScale], so it
  /// stays with the device.
  static const listDensity = PrefKey<String>(
    'list_density',
    PrefCodec.string,
    PrefScope.device,
  );

  /// How the Tasks weekly view and the reports show hours (`decimal` /
  /// `hh_mm`, React's `preferences.duration_format`, ui#3422). The user's
  /// habit, so it follows the account, as React's per-user setting does.
  static const hoursFormat = PrefKey<String>(
    'hours_format',
    PrefCodec.string,
    PrefScope.account,
  );

  /// Hide the PEPPOL sent / failed icon on the invoice and credit lists
  /// (React's `preferences.hide_peppol_sent_status`, ui#3410). Per user in
  /// React, so it follows the account here.
  static const hidePeppolStatus = PrefKey<bool>(
    'hide_peppol_status',
    PrefCodec.boolean,
    PrefScope.account,
  );

  /// Server certificates the user chose to trust although this device
  /// refused them — each pinned by its SHA-256 to one self-hosted host:port
  /// (`CertificateTrustStore`). It describes the servers this device talks
  /// to, not an account, and it is made at the login screen before any
  /// account exists: an identity-change wipe runs inside that same sign-in,
  /// so an account scope would forget the pin halfway through it.
  static const trustedCertificates = PrefKey<String>(
    'trusted_certificates_json',
    PrefCodec.string,
    PrefScope.device,
  );

  /// Why the last session ended on its own — `{reason, detail?}` JSON, shown
  /// once on the sign-in screen (`SignOutNotice`). Written just before the
  /// logout it explains, which may wipe local data, so it belongs to the
  /// device: an account scope would forget it in the same breath.
  static const signOutNotice = PrefKey<String>(
    'sign_out_notice_json',
    PrefCodec.string,
    PrefScope.device,
  );

  /// The "get the mobile app" promo's schedule — `{closes, nextAt, done,
  /// engaged, daysSeen, lastDay}` JSON (`MobileAppPromoController`). It is
  /// "this machine has been told", not a fact about an account, so a
  /// sign-out keeps it and the next user of the same desktop isn't re-pitched.
  static const mobileAppPromo = PrefKey<String>(
    'mobile_app_promo_json',
    PrefCodec.string,
    PrefScope.device,
  );

  /// The "What's new" dialog's record — `{seenVersion, shownAt, attempts,
  /// attemptedVersion}` JSON (`WhatsNewController`). It is "this install has
  /// shown these notes", so a sign-out keeps it: the next person signing in
  /// here is not told about the same update again (docs/whats-new-dialog.md).
  static const whatsNew = PrefKey<String>(
    'whats_new_json',
    PrefCodec.string,
    PrefScope.device,
  );

  /// Underline spelling (and, on macOS, grammar) mistakes in a line item's
  /// name and description (docs/spell-check.md). Whether this device's
  /// checker is worth the noise of flagged SKUs is a judgement about the
  /// machine and its language, like [listDensity], so it stays with the
  /// device.
  static const spellCheck = PrefKey<bool>(
    'spell_check',
    PrefCodec.boolean,
    PrefScope.device,
  );

  /// Show seconds on the Tasks surfaces that leave them out by default — the
  /// kanban cards, a timer past a day, a time entry's start and end
  /// (docs/tasks-views.md). How the app reads on this device, like
  /// [listDensity], so it stays with the device.
  static const showSeconds = PrefKey<bool>(
    'show_seconds',
    PrefCodec.boolean,
    PrefScope.device,
  );

  /// Draw a document's photo or first PDF page as a thumbnail in document
  /// lists (invoiceninja/app#206, docs/document-thumbnails.md). Each one is a
  /// download, so it follows this device's connection, not the user.
  static const documentThumbnails = PrefKey<bool>(
    'document_thumbnails',
    PrefCodec.boolean,
    PrefScope.device,
  );

  /// The folder a desktop download is written to; empty is the OS Downloads
  /// folder (docs/file-downloads.md). A path on this machine, so it stays
  /// with the device.
  static const downloadsFolder = PrefKey<String>(
    'downloads_folder',
    PrefCodec.string,
    PrefScope.device,
  );

  /// The review prompt's schedule — install age, days of use, wins, asks
  /// (`ReviewPromptController`, docs/review-prompt.md). Like
  /// [mobileAppPromo] it is "this device has been asked": a sign-out keeps
  /// it, so the install age survives and the next person here isn't asked
  /// the day after someone else declined.
  static const reviewPrompt = PrefKey<String>(
    'review_prompt_json',
    PrefCodec.string,
    PrefScope.device,
  );

  /// The first-run experience's record (`WelcomeController`,
  /// docs/first-run-welcome.md): which users this device has greeted, keyed
  /// by server and user, and each company's setup checklist. Device scope so
  /// a sign-out does not greet the same person again; per user because the
  /// JSON is keyed by user.
  static const welcome = PrefKey<String>(
    'welcome_json',
    PrefCodec.string,
    PrefScope.device,
  );

  /// A Bluetooth card reader has been connected in this app, so invoices
  /// offer "Collect card payment" on a phone without Tap to Pay
  /// (`TerminalController`, docs/in-person-payments.md). Account scope: it
  /// follows the Stripe account that reader was used with.
  static const cardReaderUsed = PrefKey<bool>(
    'card_reader_used',
    PrefCodec.boolean,
    PrefScope.account,
  );

  /// Apple's "How to Tap" explainer has been shown before this account's
  /// first Tap to Pay on iPhone collection (App Review requires it;
  /// `showHowToTap`, docs/in-person-payments.md). Account scope: each merchant
  /// signing in on this phone sees it once.
  static const howToTapShown = PrefKey<bool>(
    'how_to_tap_shown',
    PrefCodec.boolean,
    PrefScope.account,
  );

  /// Card payments that may have been charged and that the server hadn't
  /// answered for when the app last knew: `{paymentIntentId: {company,
  /// invoice}}` (`TerminalController`). Checked when the invoice opens, and
  /// before another payment is entered on it. Account scope: the next person
  /// to sign in can't check another account's payments.
  static const pendingCardPayments = PrefKey<String>(
    'pending_card_payments_json',
    PrefCodec.string,
    PrefScope.account,
  );

  /// Tap to Pay on iPhone has been turned on, or announced, for this account:
  /// the enable screen reached Ready (and, later, the awareness modal was
  /// seen). Account scope, like [howToTapShown].
  static const tapToPayAnnounced = PrefKey<bool>(
    'tap_to_pay_announced',
    PrefCodec.boolean,
    PrefScope.account,
  );

  /// The companies whose admins have seen the "Contact links now ask to sign
  /// in" notice on this device, comma-separated
  /// (docs/viewing-the-portal-as-a-contact.md). Account scope, like
  /// [tapToPayAnnounced]: the next person to sign in has not seen it.
  static const portalLinksNoticeSeen = PrefKey<String>(
    'portal_links_notice_seen',
    PrefCodec.string,
    PrefScope.account,
  );

  /// The web build's "other apps" banner was dismissed in this browser
  /// (`WebAppBannerController`). "This browser has been told", like
  /// [mobileAppPromo], so a sign-out keeps it — the web's idle timeout signs
  /// people out on its own, and the banner must not come back each time.
  static const webAppBannerDismissed = PrefKey<bool>(
    'web_app_banner_dismissed',
    PrefCodec.boolean,
    PrefScope.device,
  );

  /// What Save on an edit screen does next: stay in the editor (`true`) or go
  /// to the record (`false`) — Device Settings → Forms → After Saving
  /// (`AfterSavingController`, docs/after-saving.md, invoiceninja/app#202).
  /// No row means automatic: the editor on a tablet or a desktop, the record
  /// on a phone. Device scope: it is how this device's editors behave, like
  /// the theme, not something the account chose.
  static const afterSaving = PrefKey<bool>(
    'after_saving',
    PrefCodec.boolean,
    PrefScope.device,
  );

  /// When the appearance this device shows ([themeMode], the palettes,
  /// [customTheme]) was last changed here or adopted from the account, in
  /// epoch ms — the stamp `flutter_appearance` is ordered by
  /// (`lib/domain/appearance_sync.dart`, invoiceninja/app#199). Owned by
  /// `ThemeController`. Account scope: the look itself stays with the device,
  /// but whose choice it was goes with a sign-out, so the next person to sign
  /// in adopts their own.
  static const appearanceSyncedAt = PrefKey<String>(
    'appearance_synced_at',
    PrefCodec.string,
    PrefScope.account,
  );

  /// This device has met an account's synced appearance once, so a look
  /// nobody stamped is never uploaded again (`AppearanceSyncController`).
  /// Device scope: the upload-once migration is for this install, and must
  /// not hand the last user's look to the next one on a shared device.
  static const appearanceSeeded = PrefKey<bool>(
    'appearance_seeded',
    PrefCodec.boolean,
    PrefScope.device,
  );

  /// The "get the desktop app" promo's schedule on a phone — the same JSON
  /// as [mobileAppPromo], kept by the same `MobileAppPromoController`
  /// (docs/desktop-app-promo.md). A key of its own, so "this phone has been
  /// told about the desktop app" never reads as an answer to the other promo.
  static const desktopAppPromo = PrefKey<String>(
    'desktop_app_promo_json',
    PrefCodec.string,
    PrefScope.device,
  );

  /// Column widths the user dragged on the wide entity lists, as JSON
  /// `{"<entityType>": {"<columnId>": <width>}}` (`ListColumnWidthsController`,
  /// docs/entity-lists.md). Device scope: the right width depends on this
  /// screen, like [listDensity] — a laptop and a wide monitor want different
  /// ones, so they do not follow the account.
  static const listColumnWidths = PrefKey<String>(
    'list_column_widths_json',
    PrefCodec.string,
    PrefScope.device,
  );

  /// A signed-out user's account preferences ([keptForReturningUser]), kept
  /// aside per identity so the same user signing back in gets them back
  /// (`DevicePrefsStore.keepForReturningUser`, invoiceninja/app#209). JSON
  /// `{"<identity hash>": {"<key name>": "<stored value>"}}`, at most five
  /// identities. Device scope, or the sign-out that fills it would empty it.
  static const accountPrefsKept = PrefKey<String>(
    'account_prefs_kept_json',
    PrefCodec.string,
    PrefScope.device,
  );

  /// Which teammates' comments this user has seen, per company and per
  /// record (`CommentsInboxController`, docs/comments-and-activity.md § A
  /// teammate's comment is new until you have seen it): JSON naming its
  /// `user`, and per company id a `base` (when tracking started), a `feed`
  /// (the inbox last opened) and `records` (`wire:id` → the newest comment its
  /// card showed), all in epoch seconds — `CommentReads.encode`. Account
  /// scope: what one person has read says nothing about the next; and the
  /// blob names its user, so a copy that outlives a kept-data session end is
  /// never read by someone else.
  static const commentReads = PrefKey<String>(
    'comment_reads_json',
    PrefCodec.string,
    PrefScope.account,
  );

  /// Minutes of inactivity after which the app locks behind the device's own
  /// authentication without signing out; `0` (or no row) is Never
  /// (`LockAfterInactivityController`, docs/soft-lock.md). Device scope: the
  /// lock proves the person holding *this device* is its owner — Face ID, a
  /// fingerprint, the device passcode — not who is signed in, and a sign-out
  /// that forgot it would quietly drop a security choice the next sign-in on
  /// the same device never made.
  static const lockAfterInactivity = PrefKey<double>(
    'lock_after_inactivity_minutes',
    PrefCodec.decimal,
    PrefScope.device,
  );

  /// Keep every scroll bar's thumb on screen instead of fading it once the
  /// scrolling stops — Device Settings → Appearance, pointer platforms only
  /// (`AlwaysShowScrollbarsController`, docs/scrollbars.md). How this
  /// device's screen reads, like [listDensity], so it stays with the device.
  static const alwaysShowScrollbars = PrefKey<bool>(
    'always_show_scrollbars',
    PrefCodec.boolean,
    PrefScope.device,
  );

  /// Whether a plain Save of a billing document that can be printed
  /// (invoice, quote, credit, recurring invoice, purchase order) also prints
  /// it, with the print dispatch the editor menu's Print PDF runs — Device
  /// Settings → Forms → Print After Saving (`PrintAfterSavingController`,
  /// docs/after-saving.md). Off by default. Device scope: whether this
  /// device has a printer worth sending every save to is the device's
  /// business, like [afterSaving].
  static const printAfterSaving = PrefKey<bool>(
    'print_after_saving',
    PrefCodec.boolean,
    PrefScope.device,
  );

  /// The custom-field columns the billing-doc editor's desktop line-item
  /// table hides, per company and per table kind
  /// (`LineItemHiddenColumnsController`, docs/line-item-columns.md § Which
  /// custom fields the desktop table shows is a device preference): JSON
  /// `{"<companyId>": {"product": [1, 3], "task": [2]}}`, the hidden 1-based
  /// slots. No row shows every defined custom field, as React does. Account
  /// scope: it names the account's companies and their fields, so the next
  /// person to sign in starts with every column — and it is kept for the same
  /// user's return.
  static const lineItemHiddenColumns = PrefKey<String>(
    'line_item_hidden_columns_json',
    PrefCodec.string,
    PrefScope.account,
  );

  /// The tone of a record's private-notes callout (`PrivateNotesTone` by
  /// name; unset = amber), owned by `PrivateNotesToneController`. Device
  /// scope and never synced, like text size and density.
  static const privateNotesTone = PrefKey<String>(
    'private_notes_tone',
    PrefCodec.string,
    PrefScope.device,
  );

  /// Whether this user opened the AI assistant here, which retires the
  /// sidebar row's "new" dot. Account scope: the next person to sign in sees
  /// the dot.
  static const assistantSeen = PrefKey<bool>(
    'assistant_seen',
    PrefCodec.boolean,
    PrefScope.account,
  );

  /// The consent text version this user agreed to on this install. Apple
  /// builds ask on each install as well as recording consent on the server,
  /// until legal says the server record is enough (docs/ai-assistant.md
  /// § Consent); per user, so the next person here is asked themselves.
  static const assistantInstallConsent = PrefKey<String>(
    'assistant_install_consent',
    PrefCodec.string,
    PrefScope.account,
  );

  /// The Debug Panel's New features switches (`FeatureTrials`): the AI
  /// assistant with its changes, and the template gallery's preview. Account
  /// scope, and not kept for a return: they were turned on for one server, and
  /// the next sign-in may be to another.
  static const trialAssistant = PrefKey<bool>(
    'trial_assistant',
    PrefCodec.boolean,
    PrefScope.account,
  );
  static const trialGallery = PrefKey<bool>(
    'trial_gallery',
    PrefCodec.boolean,
    PrefScope.account,
  );

  /// The wide shell's floating running-timer pill, drawn minimized: the live
  /// duration, Stop and Stop all only (docs/tasks-views.md). Where it sits
  /// on this screen, so it stays with the device.
  static const timerPillMinimized = PrefKey<bool>(
    'timer_pill_minimized',
    PrefCodec.boolean,
    PrefScope.device,
  );

  /// The same pill moved to the content's bottom-start corner (the
  /// bottom-end one when unset), out of the way of what the user is editing.
  static const timerPillAtStart = PrefKey<bool>(
    'timer_pill_at_start',
    PrefCodec.boolean,
    PrefScope.device,
  );

  /// Keep every browsable record of the active company on this device: a
  /// full Sync pass runs on its own whenever the company has not had one for
  /// a day ([FullDownloadScheduler], docs/sync.md). How this device is used,
  /// so it stays with the device.
  static const keepAllData = PrefKey<bool>(
    'keep_all_data',
    PrefCodec.boolean,
    PrefScope.device,
  );

  /// When each company last finished a clean full Sync pass on this device,
  /// as JSON `{companyId: epochMs}` — what [keepAllData] compares against.
  /// It names the account's companies, so it goes with the account's data.
  static const fullDownloadAt = PrefKey<String>(
    'full_download_at_json',
    PrefCodec.string,
    PrefScope.account,
  );

  /// What Add Items lists its products by: a product column id
  /// (`ProductFieldIds`), the item itself when unset. It can name one of the
  /// company's custom fields, so it goes with the account's data.
  static const productPickerSort = PrefKey<String>(
    'product_picker_sort',
    PrefCodec.string,
    PrefScope.account,
  );

  /// The running timer in the Mac's menu bar (docs/menu-bar-timer.md); on when
  /// unset. How this Mac's menu bar is arranged, so it stays with the device.
  static const menuBarTimer = PrefKey<bool>(
    'menu_bar_timer',
    PrefCodec.boolean,
    PrefScope.device,
  );

  /// The ISO day this account last ran a timer here: the menu bar keeps its
  /// idle icon for a fortnight after, and nobody else ever sees one.
  static const menuBarTimerUsedOn = PrefKey<String>(
    'menu_bar_timer_used_on',
    PrefCodec.string,
    PrefScope.account,
  );

  /// Whether that timer's icon moves (docs/menu-bar-timer.md); on when unset.
  static const menuBarAnimations = PrefKey<bool>(
    'menu_bar_animations',
    PrefCodec.boolean,
    PrefScope.device,
  );

  /// The time totals in that timer's menu (`TimeTotalsChoice.stored`); today's
  /// and this week's when unset.
  static const menuBarTotals = PrefKey<String>(
    'menu_bar_totals',
    PrefCodec.string,
    PrefScope.device,
  );

  /// How far back each company's tasks were last read for them, and when: JSON
  /// `{companyId: [reachMs, atMs]}`. It goes with the tasks.
  static const menuBarTotalsFetch = PrefKey<String>(
    'menu_bar_totals_fetch_json',
    PrefCodec.string,
    PrefScope.account,
  );

  /// Whether closing the window on Windows has been explained: it stays in the
  /// taskbar while a timer runs (docs/menu-bar-timer.md).
  static const trayHintShown = PrefKey<bool>(
    'tray_hint_shown',
    PrefCodec.boolean,
    PrefScope.device,
  );

  /// The same, said again the first time it is closed while automatic
  /// timesheets is on.
  static const trayRecordingHintShown = PrefKey<bool>(
    'tray_recording_hint_shown',
    PrefCodec.boolean,
    PrefScope.device,
  );

  /// The running timer outside the app — the iPhone's Live Activity, the
  /// Android timer notification (docs/timer-everywhere.md); on when unset. How
  /// this phone shows things, so it stays with the device.
  static const timerEverywhere = PrefKey<bool>(
    'timer_everywhere',
    PrefCodec.boolean,
    PrefScope.device,
  );

  /// Show task names on the iPhone's Lock Screen (decision D2: hidden when
  /// unset). Forgotten at a sign-out, so the next person starts hidden.
  static const timerLockScreenNames = PrefKey<bool>(
    'timer_lock_screen_names',
    PrefCodec.boolean,
    PrefScope.account,
  );

  /// "Ask if a timer is still running after" (`StillOnItAfter.stored`); six
  /// hours when unset.
  static const timerStillOnItAfter = PrefKey<String>(
    'timer_still_on_it_after',
    PrefCodec.string,
    PrefScope.device,
  );

  /// Each running session's last Keep going, as JSON `{key: epochMs}`
  /// (`keepGoingKey`). It names the account's tasks, so it goes with them.
  static const timerKeepGoing = PrefKey<String>(
    'timer_keep_going_json',
    PrefCodec.string,
    PrefScope.account,
  );

  /// The running sessions started on this device, as a JSON list of
  /// `timerStartKey`s, the newest twenty. The phone's timer panel
  /// and the Lock Screen show such a timer even on a teammate's task, until it
  /// stops (docs/mobile-timer-panel.md). It names the account's tasks.
  static const timerStartedHere = PrefKey<String>(
    'timer_started_here_json',
    PrefCodec.string,
    PrefScope.account,
  );

  /// Stops made in the timer panel for a company that wasn't the active one,
  /// as a JSON list (`QueuedTimerStop`), applied at the tap's time once that
  /// company is opened. Unsynced work, so kept for the same user's return.
  static const timerQueuedStops = PrefKey<String>(
    'timer_queued_stops_json',
    PrefCodec.string,
    PrefScope.account,
  );

  /// Whether the first timer start on Android has offered the timer
  /// notification (and so asked for notifications): offered once per device,
  /// and only Device Settings asks again (docs/timer-everywhere.md).
  static const timerNotificationOffered = PrefKey<bool>(
    'timer_notification_offered',
    PrefCodec.boolean,
    PrefScope.device,
  );

  /// How tasks added to an invoice become lines (`TaskLineGrouping.id`); one
  /// line per task when unset. Remembered from the last choice.
  static const invoiceTaskLines = PrefKey<String>(
    'invoice_task_lines',
    PrefCodec.string,
    PrefScope.device,
  );

  /// How expenses added to an invoice become lines
  /// (`ExpenseLineGrouping.id`); one line per expense when unset. Remembered
  /// from the last choice, as [invoiceTaskLines] is.
  static const invoiceExpenseLines = PrefKey<String>(
    'invoice_expense_lines',
    PrefCodec.string,
    PrefScope.device,
  );

  /// Fingerprints of receipts this device attached to expenses, as JSON
  /// `{companyId: [[sha256, expenseId], ...]}`, newest last
  /// (`recordReceiptFingerprints`). The server's document hash is a random
  /// name, so this is how New Expense knows a file was attached before
  /// (docs/expense-duplicates.md). It names the account's expenses.
  static const receiptFingerprints = PrefKey<String>(
    'receipt_fingerprints_json',
    PrefCodec.string,
    PrefScope.account,
  );

  /// Expenses the user chose to keep though they looked like duplicates, as
  /// JSON `{companyId: ["idA|idB", ...]}` (`recordKeptBoth`), so a saved
  /// expense's prompt stays hidden. It names the account's expenses.
  static const expenseDuplicatesKept = PrefKey<String>(
    'expense_duplicates_kept_json',
    PrefCodec.string,
    PrefScope.account,
  );

  /// Rows added to a week of the weekly timesheet without time, per week
  /// (`WeeklyAddedRows`). They name the account's tasks.
  static const weeklyAddedRows = PrefKey<String>(
    'weekly_added_rows_json',
    PrefCodec.string,
    PrefScope.account,
  );

  /// The weekly timesheet's saved templates (`WeeklyTemplate`): which tasks,
  /// never hours. They name the account's tasks.
  static const weeklyTemplates = PrefKey<String>(
    'weekly_templates_json',
    PrefCodec.string,
    PrefScope.account,
  );

  /// Device Settings → Time Tracking → Budget alerts (`BudgetAlertPrefs`):
  /// on, and at which percentages; on at 80 % and 100 % when unset.
  static const budgetAlerts = PrefKey<String>(
    'budget_alerts_json',
    PrefCodec.string,
    PrefScope.device,
  );

  /// The budget thresholds already announced (`BudgetAlertLedger`), so each
  /// is announced once. It names the account's tasks and projects.
  static const budgetAlertsAnnounced = PrefKey<String>(
    'budget_alerts_announced_json',
    PrefCodec.string,
    PrefScope.account,
  );

  /// Device Settings → Time Tracking → Time check (`TimeCheckPrefs`): on,
  /// flagging entries over 10 h, over the last 14 days, when unset.
  static const timeCheck = PrefKey<String>(
    'time_check_json',
    PrefCodec.string,
    PrefScope.device,
  );

  /// The Time check issues marked "Looks right" (`TimeCheckDismissals`), by
  /// company. They name the account's tasks.
  static const timeCheckDismissed = PrefKey<String>(
    'time_check_dismissed_json',
    PrefCodec.string,
    PrefScope.account,
  );

  /// Device Settings → Time Tracking → Meetings from your calendar
  /// (`DeviceMeetingsPrefs`): the switch, the calendars on, and the teaser's
  /// and the refused line's ×. This device's calendars, so a device
  /// preference.
  static const deviceMeetings = PrefKey<String>(
    'device_meetings_json',
    PrefCodec.string,
    PrefScope.device,
  );

  /// The calendar meetings the user hid or logged on this device
  /// (`MeetingsRecord`). It names the account's tasks.
  static const deviceMeetingsRecord = PrefKey<String>(
    'device_meetings_record_json',
    PrefCodec.string,
    PrefScope.account,
  );

  /// Device Settings → Time Tracking → Reminders (`ReminderPrefs`): both
  /// off when unset.
  static const trackingReminders = PrefKey<String>(
    'tracking_reminders_json',
    PrefCodec.string,
    PrefScope.device,
  );

  /// What the reminders did today and what is scheduled (`ReminderLog`).
  static const trackingReminderLog = PrefKey<String>(
    'tracking_reminder_log_json',
    PrefCodec.string,
    PrefScope.device,
  );

  /// Device Settings → Time Tracking → Idle time: ask about idle time after
  /// this many minutes with a timer running; `0` never. Five when unset.
  static const idleMinutes = PrefKey<String>(
    'idle_minutes',
    PrefCodec.string,
    PrefScope.device,
  );

  /// Every start the phone offered a watch app (`WatchOffer`: a plain quick
  /// start or a booked answer, with its `wristUntil`), as JSON, kept 36 hours
  /// past each so a start tapped on the wrist with the phone away is checked
  /// against what it was offered (docs/watch-apps.md). Names the account's
  /// tasks.
  static const timerWatchOffers = PrefKey<String>(
    'timer_watch_offers_json',
    PrefCodec.string,
    PrefScope.account,
  );

  /// The results of the watch's commands (`WatchCommandResult`), as JSON, the
  /// last day's: relayed back so the watch says where its time is and names
  /// a span the phone refused (docs/watch-apps.md).
  static const timerWatchResults = PrefKey<String>(
    'timer_watch_results_json',
    PrefCodec.string,
    PrefScope.account,
  );

  /// Pinned timers (`PinnedTimers`): a task and a description per pin,
  /// started in one tap from the timer panel and the menu bar. They name the
  /// account's tasks.
  static const pinnedTimers = PrefKey<String>(
    'pinned_timers_json',
    PrefCodec.string,
    PrefScope.account,
  );

  /// The Day view's List | Timeline and the Calendar's Month | Week, as
  /// `TimeViewLayouts` (`daily:timeline;calendar:week`). Unset means each
  /// view's own default (docs/timeline-lane.md).
  static const timeViewLayouts = PrefKey<String>(
    'time_view_layouts',
    PrefCodec.string,
    PrefScope.account,
  );

  /// The desktop-wide shortcuts (`GlobalHotkeyPrefs`: an action's chord,
  /// "off", or nothing for the default), registered with the system by the
  /// runner (docs/global-hotkeys.md). How this device responds, so kept on a
  /// sign-out, like the in-app shortcuts.
  static const globalHotkeys = PrefKey<String>(
    'global_hotkeys',
    PrefCodec.string,
    PrefScope.device,
  );

  /// What this desktop does once an invoice it sent by email has been sent:
  /// print it (to a chosen printer, or through the print dialog) and / or
  /// save its PDF to a chosen folder — `AfterEmailingPrefs` as JSON, owned by
  /// `AfterEmailingController` (docs/after-emailing.md). The printer and the
  /// folder are this computer's, so a sign-out keeps them.
  static const afterEmailing = PrefKey<String>(
    'after_emailing_json',
    PrefCodec.string,
    PrefScope.device,
  );

  /// The expense review inbox's dismissed cards ("Not a pair", "No receipt
  /// needed"), as JSON `{companyId: [cardKey, ...]}`, oldest first, at most
  /// 500 per company (`recordReviewDismissal`; docs/expense-review-inbox.md
  /// § The inbox screen and its controller). It names the account's expenses
  /// and transactions, so it is account-scoped, and kept for a returning user:
  /// a pair they said was not one stays that way.
  static const reviewDismissals = PrefKey<String>(
    'review_dismissals_json',
    PrefCodec.string,
    PrefScope.account,
  );

  /// Automatic timesheets' rules and learned choices, by company
  /// (`TimesheetLearningStore`, docs/automatic-timesheets.md). They name the
  /// account's tasks, projects and clients, so account-scoped, and kept for a
  /// returning user: what they taught the drafts is how they work.
  static const autoTimesheetsLearning = PrefKey<String>(
    'auto_timesheets_learning_json',
    PrefCodec.string,
    PrefScope.account,
  );

  /// Automatic timesheets' tracking on this device (docs/automatic-timesheets.md
  /// § The Mac recorder); off when unset. Account-scoped and not kept for a
  /// returning user: the consent was this person's, so a sign-out ends it and
  /// nobody else ever inherits it.
  static const autoTimesheetsRecording = PrefKey<bool>(
    'auto_timesheets_recording',
    PrefCodec.boolean,
    PrefScope.account,
  );

  /// When automatic timesheets' pause ends, ms since the epoch, or blank.
  static const autoTimesheetsPausedUntil = PrefKey<String>(
    'auto_timesheets_paused_until',
    PrefCodec.string,
    PrefScope.account,
  );

  /// Device Settings → Data → "Show records in Spotlight" (iPhone, iPad and
  /// Mac; docs/system-search.md): off when unset. Account-scoped, so a sign-out
  /// that wipes forgets it and the next person to sign in starts off, and left
  /// out of [keptForReturningUser], as contacts sync is: the sign-out emptied
  /// the index, and switching it back on unasked would put the user's client
  /// names back in the device's search.
  static const systemSearch = PrefKey<bool>(
    'system_search',
    PrefCodec.boolean,
    PrefScope.account,
  );

  /// What the app did with the Focus filter's current activation
  /// (`FocusFilterController`, docs/focus-filter.md): `{seq, companyId,
  /// paused, offered}`, `FocusFilterHandled.encode`. Applied or paused, it is
  /// never switched again, so a restart under the same Focus restores where
  /// the user left off; offered, it is only ever offered. Account scope: it
  /// names one of the account's companies; kept for a returning user, who
  /// already decided about this Focus.
  static const focusFilterHandled = PrefKey<String>(
    'focus_filter_handled_json',
    PrefCodec.string,
    PrefScope.account,
  );

  /// Automatic timesheets' consent record (`AutoTimesheetsConsent`): what
  /// the user agreed to, and when. Recording never starts without it
  /// (docs/automatic-timesheets.md § Recording starts only after consent).
  /// The consent was this person's, so a sign-out forgets it, like tracking.
  static const autoTimesheetsConsent = PrefKey<String>(
    'auto_timesheets_consent_json',
    PrefCodec.string,
    PrefScope.account,
  );

  /// Whether automatic timesheets reads window titles (and macOS allows it
  /// with Screen Recording); off until the user says so. Part of what was
  /// consented to, so forgotten with it.
  static const autoTimesheetsTitles = PrefKey<bool>(
    'auto_timesheets_titles',
    PrefCodec.boolean,
    PrefScope.account,
  );

  /// The apps automatic timesheets never records, as JSON `[{id, name}]`
  /// (`decodeExcludedApps`); blank is the password managers. The user's own
  /// privacy choice, so kept for their return.
  static const autoTimesheetsExcludedApps = PrefKey<String>(
    'auto_timesheets_excluded_apps_json',
    PrefCodec.string,
    PrefScope.account,
  );

  /// How many days an unreviewed day's record is kept (7 / 30 / 90); blank
  /// is 30 (`retentionDaysOf`). Kept for the user's return.
  static const autoTimesheetsRetentionDays = PrefKey<String>(
    'auto_timesheets_retention_days',
    PrefCodec.string,
    PrefScope.account,
  );

  /// The Day view's "Draft your timesheet automatically" card: `dismissed`
  /// (×), or until when Not now hides it, ms since the epoch
  /// (`discoveryCardHidden`). Kept for the user's return: they said no.
  static const autoTimesheetsDiscoveryHidden = PrefKey<String>(
    'auto_timesheets_discovery_hidden',
    PrefCodec.string,
    PrefScope.account,
  );

  /// The time already approved or marked "Not work" on a day's drafts
  /// (`HandledTime`): times only, by day, and a task's id where the
  /// server rounded its entry up. It goes with the record it is about, so a
  /// sign-out and Delete everything recorded forget it.
  static const autoTimesheetsHandled = PrefKey<String>(
    'auto_timesheets_handled_json',
    PrefCodec.string,
    PrefScope.account,
  );

  /// The entries logged on this device while automatic timesheets is on
  /// (`recordLoggedHere`): company, task and start, so that time on a task
  /// that isn't the user's own is known for theirs. A sign-out forgets it.
  static const autoTimesheetsLoggedHere = PrefKey<String>(
    'auto_timesheets_logged_here_json',
    PrefCodec.string,
    PrefScope.account,
  );

  /// When automatic timesheets reminds of a day left to review
  /// (`reviewReminderOf`): minutes of the day, blank while off. It goes with
  /// the consent, so a sign-out forgets it.
  static const autoTimesheetsReminder = PrefKey<String>(
    'auto_timesheets_reminder',
    PrefCodec.string,
    PrefScope.account,
  );

  /// The day that reminder was last shown on, as `yyyy-mm-dd`.
  static const autoTimesheetsReminded = PrefKey<String>(
    'auto_timesheets_reminded',
    PrefCodec.string,
    PrefScope.account,
  );

  /// In the order they were added; append new keys at the end.
  static const List<PrefKey<Object>> all = [
    locale,
    themeMode,
    lightVariant,
    darkVariant,
    customTheme,
    textScale,
    keyboardShortcuts,
    sidebarBadgeModes,
    confirmActions,
    statusTabs,
    contactsSync,
    phoneActions,
    sidebarMenu,
    tasksView,
    kanban,
    hideUnverifiedUsers,
    hideEmptyPanels,
    sidebarCollapsed,
    defaultItemsTab,
    listDensity,
    hoursFormat,
    hidePeppolStatus,
    trustedCertificates,
    signOutNotice,
    mobileAppPromo,
    whatsNew,
    spellCheck,
    showSeconds,
    downloadsFolder,
    reviewPrompt,
    welcome,
    cardReaderUsed,
    pendingCardPayments,
    howToTapShown,
    tapToPayAnnounced,
    portalLinksNoticeSeen,
    webAppBannerDismissed,
    afterSaving,
    appearanceSyncedAt,
    appearanceSeeded,
    desktopAppPromo,
    documentThumbnails,
    listColumnWidths,
    accountPrefsKept,
    commentReads,
    lockAfterInactivity,
    alwaysShowScrollbars,
    printAfterSaving,
    lineItemHiddenColumns,
    privateNotesTone,
    assistantSeen,
    assistantInstallConsent,
    timerPillMinimized,
    timerPillAtStart,
    keepAllData,
    fullDownloadAt,
    productPickerSort,
    menuBarTimer,
    menuBarTimerUsedOn,
    menuBarAnimations,
    menuBarTotals,
    menuBarTotalsFetch,
    trayHintShown,
    trayRecordingHintShown,
    timerEverywhere,
    timerLockScreenNames,
    timerStillOnItAfter,
    timerKeepGoing,
    timerStartedHere,
    timerQueuedStops,
    timerNotificationOffered,
    invoiceTaskLines,
    invoiceExpenseLines,
    receiptFingerprints,
    expenseDuplicatesKept,
    weeklyAddedRows,
    weeklyTemplates,
    budgetAlerts,
    budgetAlertsAnnounced,
    timeCheck,
    timeCheckDismissed,
    deviceMeetings,
    deviceMeetingsRecord,
    trackingReminders,
    trackingReminderLog,
    idleMinutes,
    timerWatchOffers,
    timerWatchResults,
    pinnedTimers,
    timeViewLayouts,
    globalHotkeys,
    afterEmailing,
    reviewDismissals,
    autoTimesheetsLearning,
    autoTimesheetsRecording,
    autoTimesheetsPausedUntil,
    systemSearch,
    focusFilterHandled,
    autoTimesheetsConsent,
    autoTimesheetsTitles,
    autoTimesheetsExcludedApps,
    autoTimesheetsRetentionDays,
    autoTimesheetsDiscoveryHidden,
    autoTimesheetsHandled,
    autoTimesheetsLoggedHere,
    autoTimesheetsReminder,
    autoTimesheetsReminded,
    trialAssistant,
    trialGallery,
  ];

  /// The account preferences a sign-out keeps aside for the SAME user's
  /// return ([accountPrefsKept]) — choices about how this user works: the
  /// sidebar counters, menu, Tasks layout, dashboard, confirmations. Left out
  /// on purpose: contacts sync (the sign-out removed its contacts from the
  /// address book, and turning it back on silently would re-add them), the
  /// card-payment state, and the appearance sync stamp.
  static final Set<String> keptForReturningUser = {
    sidebarBadgeModes.name,
    productPickerSort.name,
    confirmActions.name,
    sidebarMenu.name,
    tasksView.name,
    kanban.name,
    hideUnverifiedUsers.name,
    hideEmptyPanels.name,
    defaultItemsTab.name,
    hoursFormat.name,
    hidePeppolStatus.name,
    howToTapShown.name,
    tapToPayAnnounced.name,
    portalLinksNoticeSeen.name,
    commentReads.name,
    lineItemHiddenColumns.name,
    menuBarTimerUsedOn.name,
    timerLockScreenNames.name,
    timerQueuedStops.name,
    weeklyAddedRows.name,
    weeklyTemplates.name,
    pinnedTimers.name,
    timeViewLayouts.name,
    reviewDismissals.name,
    timeCheckDismissed.name,
    deviceMeetingsRecord.name,
    autoTimesheetsLearning.name,
    focusFilterHandled.name,
    autoTimesheetsExcludedApps.name,
    autoTimesheetsRetentionDays.name,
    autoTimesheetsDiscoveryHidden.name,
  };

  /// The rows a data wipe leaves in place: the [PrefScope.device] keys and the
  /// carry marker. Anything else — an account key, or a key this build does
  /// not know (written by a newer one) — is forgotten, the safe answer when
  /// the next person to sign in may be someone else.
  static final Set<String> keptOnWipe = {
    for (final key in all)
      if (key.scope == PrefScope.device) key.name,
    kPrefsCarriedFromNavState,
  };
}
