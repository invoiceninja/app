import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:store_services/store_services.dart';

import 'package:admin/app/version.dart';
import 'package:admin/domain/companion_apps.dart';
import 'package:admin/domain/entity_type.dart';

/// The release notes the "What's new" dialog shows after an update
/// (docs/whats-new-dialog.md), bundled so they read offline and match the
/// build exactly. Newest first; one entry per release, written in the same
/// pass as the GitHub notes (docs/release-notes.md).

/// Where a build runs, as far as which notes it may show is concerned.
///
/// Every build is exactly one *platform* ([ios] to [web], see
/// [kReleaseNotePlatforms]), which a note names in `onlyOn`. The rest are
/// traits several platforms share, which a note names in `hiddenOn`.
enum ReleaseNoteSurface {
  /// The iPhone and iPad app.
  ios,

  /// The Mac app.
  mac,

  /// The Android app from a store: it carries the store SDKs.
  android,

  /// The Android app without the store SDKs (F-Droid): no receipt, business
  /// card or barcode reading, no in-person payments.
  fdroid,

  windows,
  linux,

  /// Any browser, whatever the device.
  web,

  /// Native iOS or macOS — an App Store build, which may not name another
  /// mobile platform or app marketplace (Apple guideline 2.3.10,
  /// docs/mobile-app-promo.md § Store-policy review).
  appleStore,

  /// Native iOS or Android — already the phone app, and touch-first.
  nativePhone,

  /// Every build with no home-screen widgets (docs/home-screen-widgets.md):
  /// web, Windows and Linux. A note about the widgets is `hiddenOn` this, so
  /// it is read only where it can be used. (iOS below 17 and macOS below 14
  /// have none either, but can't be told apart here.)
  withoutHomeWidgets,

  /// Every build that can't take a card in person
  /// (docs/in-person-payments.md): the web, the desktop apps and the F-Droid
  /// build, which has no Stripe SDK. A note about in-person card payments is
  /// `hiddenOn` this.
  withoutCardPayments,

  /// A session on the hosted service (invoicing.co). Unlike the build
  /// surfaces above, this one is decided by who is signed in: it is added
  /// only by [releaseNoteServerSurfaces]. A note about something only a
  /// self-hosted server has is `hiddenOn` this.
  hosted,

  /// A session on a self-hosted server — the session-side twin of [hosted].
  /// A note about a hosted-only feature (plans, purchases, a hosted
  /// integration) is `hiddenOn` this.
  selfHosted,
}

/// The platforms: a build has exactly one of these.
const Set<ReleaseNoteSurface> kReleaseNotePlatforms = {
  ReleaseNoteSurface.ios,
  ReleaseNoteSurface.mac,
  ReleaseNoteSurface.android,
  ReleaseNoteSurface.fdroid,
  ReleaseNoteSurface.windows,
  ReleaseNoteSurface.linux,
  ReleaseNoteSurface.web,
};

/// Both Android builds.
const Set<ReleaseNoteSurface> kOnAndroid = {
  ReleaseNoteSurface.android,
  ReleaseNoteSurface.fdroid,
};

/// The desktop apps.
const Set<ReleaseNoteSurface> kOnDesktop = {
  ReleaseNoteSurface.mac,
  ReleaseNoteSurface.windows,
  ReleaseNoteSurface.linux,
};

/// Whether a note may be shown on [surfaces]: none of them is in [hiddenOn],
/// and the build's platform is in [onlyOn], when the note has one.
///
/// Surfaces that name no platform (the session's server alone,
/// [releasesForServer]) leave [onlyOn] to the pass that does know the build.
bool releaseNoteShownOn(
  Set<ReleaseNoteSurface> surfaces, {
  required Set<ReleaseNoteSurface>? onlyOn,
  required Set<ReleaseNoteSurface> hiddenOn,
}) {
  if (hiddenOn.any(surfaces.contains)) return false;
  if (onlyOn == null || !surfaces.any(kReleaseNotePlatforms.contains)) {
    return true;
  }
  return onlyOn.any(surfaces.contains);
}

/// The session's server surface — [ReleaseNoteSurface.hosted] or
/// [ReleaseNoteSurface.selfHosted] — or none before anyone has signed in,
/// when a note limited to one kind of server is shown to neither.
Set<ReleaseNoteSurface> releaseNoteServerSurfaces({required bool? isHosted}) =>
    switch (isHosted) {
      true => const {ReleaseNoteSurface.hosted},
      false => const {ReleaseNoteSurface.selfHosted},
      null => const {ReleaseNoteSurface.hosted, ReleaseNoteSurface.selfHosted},
    };

/// [releases] as a session on this server may read them, leaving out any
/// release with nothing left to show.
List<ReleaseNotes> releasesForServer(
  List<ReleaseNotes> releases, {
  required bool? isHosted,
}) {
  final server = releaseNoteServerSurfaces(isHosted: isHosted);
  return [
    for (final r in releases)
      if (r.visibleOn(server) case final v
          when v.items.isNotEmpty || v.highlights.isNotEmpty)
        v,
  ];
}

/// The surfaces this build belongs to. [storeBuild] is false for the F-Droid
/// build (`StripeTerminal.isStoreBuild`).
Set<ReleaseNoteSurface> releaseNoteSurfaces({
  required bool isWeb,
  required TargetPlatform platform,
  bool storeBuild = true,
}) {
  if (isWeb) {
    return const {
      ReleaseNoteSurface.web,
      ReleaseNoteSurface.withoutHomeWidgets,
      ReleaseNoteSurface.withoutCardPayments,
    };
  }
  return switch (platform) {
    TargetPlatform.iOS => const {
      ReleaseNoteSurface.ios,
      ReleaseNoteSurface.appleStore,
      ReleaseNoteSurface.nativePhone,
    },
    TargetPlatform.macOS => const {
      ReleaseNoteSurface.mac,
      ReleaseNoteSurface.appleStore,
      ReleaseNoteSurface.withoutCardPayments,
    },
    TargetPlatform.android => {
      storeBuild ? ReleaseNoteSurface.android : ReleaseNoteSurface.fdroid,
      ReleaseNoteSurface.nativePhone,
      if (!storeBuild) ReleaseNoteSurface.withoutCardPayments,
    },
    TargetPlatform.windows => const {
      ReleaseNoteSurface.windows,
      ReleaseNoteSurface.withoutHomeWidgets,
      ReleaseNoteSurface.withoutCardPayments,
    },
    _ => const {
      ReleaseNoteSurface.linux,
      ReleaseNoteSurface.withoutHomeWidgets,
      ReleaseNoteSurface.withoutCardPayments,
    },
  };
}

/// The live build's surfaces — [releaseNoteSurfaces] for this build.
Set<ReleaseNoteSurface> currentReleaseNoteSurfaces() => releaseNoteSurfaces(
  isWeb: kIsWeb,
  platform: defaultTargetPlatform,
  storeBuild: StripeTerminal.isStoreBuild,
);

/// Which heading a bullet sits under, from its house-style prefix.
enum ReleaseNoteKind { added, updated, fixed }

/// One house-style bullet (`Added: …` / `Updated: …` / `Fixed: …`), pasted
/// verbatim from the GitHub notes.
@immutable
class ReleaseNoteItem {
  const ReleaseNoteItem(
    this.text, {
    this.inApp,
    this.onlyOn,
    this.hiddenOn = const {},
  });

  /// The GitHub bullet, which every reader of the release page sees, so it
  /// names its platforms ("On iPhone and iPad, ...").
  final String text;

  /// The same bullet as the app prints it, without the platforms: whoever
  /// reads it is on one of them. Null prints [text]. It also lets an App
  /// Store build show a feature it shares with Android.
  final String? inApp;

  /// The platforms ([kReleaseNotePlatforms]) this applies to; null is every
  /// one. A bullet whose text names a platform must set it
  /// (`release_notes_test`), with [kReleaseNotePlatforms] when it really is
  /// for everyone.
  final Set<ReleaseNoteSurface>? onlyOn;

  /// Surfaces that must not show it — [ReleaseNoteSurface.appleStore] for
  /// anything whose printed text names Android, Google Play, F-Droid or
  /// another store.
  final Set<ReleaseNoteSurface> hiddenOn;

  static final _prefix = RegExp(r'^(Added|Updated|Fixed):\s*');

  /// Null when the bullet has no known prefix — a catalog test rejects it.
  ReleaseNoteKind? get kind => switch (_prefix.firstMatch(text)?.group(1)) {
    'Added' => ReleaseNoteKind.added,
    'Updated' => ReleaseNoteKind.updated,
    'Fixed' => ReleaseNoteKind.fixed,
    _ => null,
  };

  /// What the dialog prints: [releaseNoteDisplayText] of [inApp], else of
  /// the bullet.
  String get displayText => releaseNoteDisplayText(inApp ?? text);
}

/// A bullet as the dialog prints it: no `Added:` prefix, no issue links (a
/// bare "#176" means nothing to most readers, and the dialog never links out
/// — the GitHub release page names the Android builds), other links reduced
/// to their text, and no code backticks.
String releaseNoteDisplayText(String text) => text
    .replaceFirst(ReleaseNoteItem._prefix, '')
    .replaceAll(RegExp(r'\s*\[#\d+\]\([^)]*\)'), '')
    .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]*\)'), (m) => m.group(1)!)
    .replaceAll('`', '')
    .trim();

/// Where tapping a highlight goes.
sealed class ReleaseHighlightTarget {
  const ReleaseHighlightTarget();
}

/// A screen in the app. The highlight is shown only when the active company
/// can open it: [module] enabled and, when set, [permission] held — the rules
/// the sidebar applies to the same row.
final class ReleaseHighlightRoute extends ReleaseHighlightTarget {
  const ReleaseHighlightRoute(
    this.path, {
    this.module,
    this.permission,
    this.setting,
    this.adminOnly = false,
  });

  final String path;

  /// Only an owner or admin can use the screen.
  final bool adminOnly;

  /// On a settings page ([path] is the section's), the localization key of the
  /// setting's label: the page opens on that setting's tab, scrolled to it.
  final String? setting;
  final EntityType? module;
  final String? permission;
}

/// The "get the mobile app" promo (docs/mobile-app-promo.md). The highlight is
/// shown only where the promo itself may open.
final class ReleaseHighlightMobileApp extends ReleaseHighlightTarget {
  const ReleaseHighlightMobileApp();
}

/// One of Invoice Ninja's other apps (docs/companion-apps.md). Shown only
/// where the app is offered to this session (`companionAppOffered`), and it
/// opens their in-app home — Account Management → Integrations — never the
/// store page: the dialog never links out.
final class ReleaseHighlightCompanionApp extends ReleaseHighlightTarget {
  const ReleaseHighlightCompanionApp(this.app);

  final CompanionApp app;
}

/// The AI assistant (docs/ai-assistant.md). Shown only where it is the user's
/// to use or turn on (`AssistantEntry.isOffered`), and it opens right there.
final class ReleaseHighlightAssistant extends ReleaseHighlightTarget {
  const ReleaseHighlightAssistant();
}

/// A headline change, shown above the full list.
@immutable
class ReleaseHighlight {
  const ReleaseHighlight({
    required this.icon,
    required this.title,
    required this.body,
    this.target,
    this.onlyOn,
    this.hiddenOn = const {},
    this.major = false,
  });

  /// The destination's own sidebar icon where it has one, so the row also
  /// says where the feature lives.
  final IconData icon;
  final String title;

  /// One line.
  final String body;
  final ReleaseHighlightTarget? target;

  /// The platforms it applies to, as [ReleaseNoteItem.onlyOn].
  final Set<ReleaseNoteSurface>? onlyOn;
  final Set<ReleaseNoteSurface> hiddenOn;

  /// A key feature — a new screen or a rebuilt one — that someone catching up
  /// across several releases should still be shown. In a catch-up these lead,
  /// ahead of every newer highlight that isn't one ([whatsNewHighlights]).
  final bool major;
}

@immutable
class ReleaseNotes {
  const ReleaseNotes({
    required this.version,
    required this.items,
    this.highlights = const [],
  });

  /// `MAJOR.MINOR.PATCH`, as in `AppVersion.kClientVersion`.
  final String version;

  /// At most [kMaxReleaseHighlights]. A release without any — fixes only —
  /// opens on its full list.
  final List<ReleaseHighlight> highlights;
  final List<ReleaseNoteItem> items;

  /// This release as [surfaces] may show it.
  ReleaseNotes visibleOn(Set<ReleaseNoteSurface> surfaces) => ReleaseNotes(
    version: version,
    highlights: [
      for (final h in highlights)
        if (releaseNoteShownOn(
          surfaces,
          onlyOn: h.onlyOn,
          hiddenOn: h.hiddenOn,
        ))
          h,
    ],
    items: [
      for (final i in items)
        if (releaseNoteShownOn(
          surfaces,
          onlyOn: i.onlyOn,
          hiddenOn: i.hiddenOn,
        ))
          i,
    ],
  );
}

/// The most highlights a release — or a catch-up across several — leads with.
const int kMaxReleaseHighlights = 5;

/// The most releases a catch-up shows.
const int kMaxReleasesShown = 5;

/// The highlights the dialog leads with for [releases] (newest first): every
/// [ReleaseHighlight.major] one first, then the rest, each group newest
/// release first, leaving out any whose target isn't [reachable] — at most
/// [kMaxReleaseHighlights].
///
/// A catch-up merges several releases' highlights into one short list, so
/// taking them newest first would fill it with the latest release's small
/// changes and drop the key features of the releases before it.
List<ReleaseHighlight> whatsNewHighlights(
  List<ReleaseNotes> releases, {
  required bool Function(ReleaseHighlightTarget target) reachable,
}) {
  final open = [
    for (final release in releases)
      for (final h in release.highlights)
        if (h.target == null || reachable(h.target!)) h,
  ];
  return [
    ...open.where((h) => h.major),
    ...open.where((h) => !h.major),
  ].take(kMaxReleaseHighlights).toList();
}

/// The releases to show after an update from [seen] to [current], newest
/// first, each filtered to [surfaces]; a release that filtering empties is
/// dropped.
///
/// [seen] null is an install that predates the record (docs/whats-new-dialog.md
/// § An update is told apart from an install by the store, not the session):
/// it gets the newest release this build carries, not the whole history.
List<ReleaseNotes> releasesToShow({
  required String? seen,
  required String current,
  required Set<ReleaseNoteSurface> surfaces,
  List<ReleaseNotes> catalog = kReleaseNotes,
}) {
  final inRange = [
    for (final r in catalog)
      if (compareSemver(r.version, current) <= 0 &&
          (seen == null || compareSemver(r.version, seen) > 0))
        r.visibleOn(surfaces),
  ].where((r) => r.items.isNotEmpty || r.highlights.isNotEmpty).toList();
  if (seen == null) return inRange.take(1).toList();
  return inRange.take(kMaxReleasesShown).toList();
}

const List<ReleaseNotes> kReleaseNotes = [
  ReleaseNotes(
    version: '5.1.49',
    highlights: [
      ReleaseHighlight(
        icon: Icons.rule_outlined,
        title: 'Time check',
        body:
            'Finds overlapping, very long and empty time entries, and fixes '
            'most with one tap.',
        target: ReleaseHighlightRoute('/tasks', module: EntityType.task),
        major: true,
      ),
      ReleaseHighlight(
        icon: Icons.badge_outlined,
        title: 'Scan a business card',
        body: 'New Client reads a card with your camera and fills the form.',
        target: ReleaseHighlightRoute(
          '/clients/new',
          module: EntityType.client,
          permission: 'create_client',
        ),
        onlyOn: {ReleaseNoteSurface.ios, ReleaseNoteSurface.android},
      ),
      ReleaseHighlight(
        icon: Icons.search,
        title: 'Find records in Spotlight',
        body:
            'Search your device for a client or an invoice number. Turn it on '
            'here.',
        target: ReleaseHighlightRoute(
          '/settings/device_settings',
          setting: 'show_records_in_spotlight',
        ),
        onlyOn: {ReleaseNoteSurface.ios, ReleaseNoteSurface.mac},
      ),
      ReleaseHighlight(
        icon: Icons.timer_outlined,
        title: 'Your timer in Quick Settings',
        body: 'Stop your timer or resume your last task from the shade.',
        target: ReleaseHighlightRoute(
          '/settings/device_settings',
          setting: 'quick_settings_tile',
        ),
        onlyOn: kOnAndroid,
      ),
      ReleaseHighlight(
        icon: Icons.move_down_outlined,
        title: 'Switch to Invoice Ninja',
        body:
            'A guided import brings your clients, invoices and payments from '
            'FreshBooks or Wave, and products and expenses from FreshBooks.',
        target: ReleaseHighlightRoute(
          '/settings/import_export/switch',
          adminOnly: true,
        ),
      ),
    ],
    items: [
      ReleaseNoteItem(
        'Added: Time check finds overlapping, very long and empty time '
        'entries, and fixes most of them with one tap, with Undo',
      ),
      ReleaseNoteItem(
        'Added: Switch to Invoice Ninja, a guided import from FreshBooks or '
        'Wave in Import | Export. From FreshBooks, products and expenses can '
        'come over too, from their own exports',
      ),
      ReleaseNoteItem(
        'Added: On iPhone, iPad and Android, scan a business card to create a '
        'client. The card is read on your device',
        inApp:
            'Added: Scan a business card to create a client. The card is read '
            'on your device',
        onlyOn: {ReleaseNoteSurface.ios, ReleaseNoteSurface.android},
      ),
      ReleaseNoteItem(
        'Added: On iPhone, iPad and Mac, find clients, invoices and other '
        'records with Spotlight. Turn it on in Device Settings > Data',
        inApp:
            'Added: Find clients, invoices and other records with Spotlight. '
            'Turn it on in Device Settings > Data',
        onlyOn: {ReleaseNoteSurface.ios, ReleaseNoteSurface.mac},
      ),
      ReleaseNoteItem(
        'Added: On iPhone, iPad and Mac, a Focus filter picks which company '
        'the app shows',
        inApp: 'Added: A Focus filter picks which company the app shows',
        onlyOn: {ReleaseNoteSurface.ios, ReleaseNoteSurface.mac},
      ),
      ReleaseNoteItem(
        'Added: On Android, a Task timer tile in Quick Settings, and your '
        'pinned timers when you long-press the app icon',
        inApp:
            'Added: A Task timer tile in Quick Settings, and your pinned '
            'timers when you long-press the app icon',
        onlyOn: kOnAndroid,
      ),
      ReleaseNoteItem(
        'Added: Download E-Invoice for invoices, credits and quotes, on the '
        'record and in the list, when e-invoicing is on',
      ),
      ReleaseNoteItem(
        'Added: Split a receipt into two or more expenses, each with its own '
        'client, project, category and amount, and leave out what was personal',
      ),
      ReleaseNoteItem(
        'Added: Tasks added to an invoice fill in its date of service with the '
        'first and last day worked, in the EU or with e-invoicing on',
      ),
      ReleaseNoteItem(
        "Added: The CC field of an email offers the client's other contacts",
      ),
      ReleaseNoteItem(
        'Added: The main menu says how many rows are hidden on this device. '
        'Tap it to bring them back',
      ),
      ReleaseNoteItem(
        'Updated: The tabs above a list now count only what matches your '
        'search and filters',
      ),
      ReleaseNoteItem(
        "Updated: The product list on an invoice line now shows each product's "
        'price, when Show Product Details is on',
      ),
      ReleaseNoteItem(
        'Updated: The Tasks list now shows Invoiced as the status of a task '
        'that is on an invoice',
      ),
      ReleaseNoteItem(
        'Updated: An expense with no public notes now says what it was on the '
        'invoice, such as Parking (City Parking, Dec 12, 2026). Add To Invoice '
        'shows each description, so you can change it first',
      ),
      ReleaseNoteItem(
        'Updated: Setting how long a new time entry took now moves its start '
        'and keeps its end, and the duration menu goes up to 12 hours',
      ),
      ReleaseNoteItem(
        'Updated: Deleting an invoice, client or other record asks whether you '
        'are sure, no longer for your password',
      ),
      ReleaseNoteItem(
        'Updated: On small screens, Items is the second tab when editing an '
        'invoice, and a saved one opens there. On phones the totals take one '
        'line until you tap them',
      ),
      ReleaseNoteItem(
        "Updated: On phones, Include Drafts is now in the dashboard's date "
        'picker',
      ),
      ReleaseNoteItem(
        'Updated: On phones, the create button steps aside while you scroll '
        'down a list, and opens on eight choices with the rest under More',
        onlyOn: {ReleaseNoteSurface.ios, ...kOnAndroid, ReleaseNoteSurface.web},
      ),
      ReleaseNoteItem(
        'Updated: Amounts show their currency code when two currencies share a '
        'symbol',
      ),
      ReleaseNoteItem(
        'Updated: The dashboard says "Not converted: no exchange rates" when '
        'amounts in different currencies were only added together',
      ),
      ReleaseNoteItem(
        "Updated: The dashboard says so when it couldn't refresh, and grey text "
        'is easier to read across the app',
      ),
      ReleaseNoteItem(
        'Updated: On Android, the home screen widgets use all their space and '
        'keep amounts whole at large text sizes, and the app icon follows your '
        'themed icons',
        inApp:
            'Updated: The home screen widgets use all their space and keep '
            'amounts whole at large text sizes, and the app icon follows your '
            'themed icons',
        onlyOn: kOnAndroid,
      ),
      ReleaseNoteItem(
        'Updated: On Android, the running timer shows while the phone is '
        'locked, without changing a setting, and the app tells you when '
        'Android blocks its notification',
        inApp:
            'Updated: The running timer shows while the phone is locked, '
            'without changing a setting, and the app tells you when Android '
            'blocks its notification',
        onlyOn: kOnAndroid,
      ),
      ReleaseNoteItem(
        'Updated: On iPhone, iPad and Android, the running timer settings are '
        'now in Device Settings > Time',
        inApp:
            'Updated: The running timer settings are now in Device Settings > '
            'Time',
        onlyOn: {ReleaseNoteSurface.ios, ...kOnAndroid},
      ),
      ReleaseNoteItem(
        'Fixed: A task whose logged time is zero or not billable is no longer '
        'billed as one hour',
      ),
      ReleaseNoteItem(
        'Fixed: An invoiced task can now be edited, and its status changed, '
        'unless Lock Invoiced Tasks is on',
      ),
      ReleaseNoteItem(
        'Fixed: Sorting invoices and other records by Number now ignores a '
        'prefix, so recurring invoices with numbers like R00814 no longer all '
        'come first',
      ),
      ReleaseNoteItem(
        'Fixed: Long dropdowns such as Country and Currency list every choice '
        'when you scroll, not only the first 20',
      ),
      ReleaseNoteItem(
        'Fixed: Saving a task that was just invoiced on another device no '
        'longer takes it off its invoice',
      ),
      ReleaseNoteItem(
        'Fixed: Pressing Enter to pick a product on an invoice now moves the '
        'cursor to the next field again',
      ),
      ReleaseNoteItem(
        'Fixed: Pressing Enter very quickly after typing a product on an '
        'invoice, as a barcode scanner does, no longer adds the wrong one',
      ),
      ReleaseNoteItem(
        'Fixed: The box that asks for your password is now translated',
      ),
      ReleaseNoteItem(
        'Fixed: On the desktop, You were away now asks only about timers '
        'started on that computer, not one running on your phone',
        onlyOn: kOnDesktop,
      ),
      ReleaseNoteItem(
        "Fixed: Today in the timer widget now counts all of the day's work",
        hiddenOn: {ReleaseNoteSurface.withoutHomeWidgets},
      ),
      ReleaseNoteItem(
        'Fixed: The Start button in the Tasks table is less often cut off by '
        'the edge of the table',
      ),
      ReleaseNoteItem(
        'Fixed: Edit User on your own record now opens User Details, where '
        'you can change your email',
      ),
      ReleaseNoteItem(
        'Fixed: Editing a bank transaction no longer breaks its link to an '
        'expense',
      ),
      ReleaseNoteItem(
        'Fixed: A line could be missing from view when editing a long invoice '
        'on a wide screen',
      ),
      ReleaseNoteItem(
        'Fixed: Splitting a time entry, or undoing a change on the timeline, '
        'now works on tasks whose time is rounded',
      ),
      ReleaseNoteItem(
        'Fixed: In Arabic, Persian and Hebrew, times such as 11:45 AM to '
        '1:15 PM now read in the right order across Tasks',
      ),
      ReleaseNoteItem(
        'Fixed: A bank transaction already converted elsewhere now says so, and '
        'linking one finds older expenses too',
      ),
      ReleaseNoteItem(
        'Fixed: Scan Receipt reads the tax from the VAT table at the foot of a '
        'receipt, and no longer takes a "Total Taxes" line for the total',
        // Where receipts can be read (docs/receipt-ocr.md): not on F-Droid,
        // Linux or the web.
        onlyOn: {
          ReleaseNoteSurface.ios,
          ReleaseNoteSurface.mac,
          ReleaseNoteSurface.android,
          ReleaseNoteSurface.windows,
        },
      ),
      ReleaseNoteItem(
        'Fixed: List and Timeline in the Day view, and Month and Week in the '
        'Calendar, now switch as soon as you tap them',
      ),
      ReleaseNoteItem(
        "Fixed: A vendor with no name no longer shows its contact's name or "
        'email on an invoice',
      ),
      ReleaseNoteItem(
        'Fixed: On desktop and web, a new payment or task opened beside the '
        'list starts with the cursor in Client, and pressing Enter on a '
        "payment's client moves to the amount",
        inApp:
            'Fixed: A new payment or task opened beside the list starts with '
            "the cursor in Client, and pressing Enter on a payment's client "
            'moves to the amount',
        onlyOn: {
          ReleaseNoteSurface.mac,
          ReleaseNoteSurface.windows,
          ReleaseNoteSurface.linux,
          ReleaseNoteSurface.web,
        },
      ),
      ReleaseNoteItem(
        'Fixed: Expense and import screens are easier to read at large text '
        'sizes and in Arabic and Hebrew, and work better with a screen reader',
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.48',
    highlights: [
      ReleaseHighlight(
        icon: Icons.fact_check_outlined,
        title: 'Review expenses',
        body:
            'One list pairs receipts with the bank payments they match and '
            'shows what still needs you.',
        target: ReleaseHighlightRoute(
          '/expenses/review',
          module: EntityType.expense,
        ),
        major: true,
      ),
      ReleaseHighlight(
        icon: Icons.event_available_outlined,
        title: 'Log your meetings',
        body:
            'The Day and Week views offer the meetings from your calendar to '
            'log as time.',
        target: ReleaseHighlightRoute('/tasks', module: EntityType.task),
        onlyOn: {ReleaseNoteSurface.ios, ReleaseNoteSurface.mac, ...kOnAndroid},
      ),
      ReleaseHighlight(
        icon: Icons.mic_none_outlined,
        title: 'Siri and Shortcuts',
        body:
            'On iPhone, start and stop your timer by voice, or ask what is '
            'outstanding.',
        onlyOn: {ReleaseNoteSurface.ios},
      ),
      ReleaseHighlight(
        icon: Icons.watch_outlined,
        title: 'A new Apple Watch app',
        body:
            'A bigger clock, Undo when you stop, and your pinned timers on '
            'your wrist.',
        onlyOn: {ReleaseNoteSurface.ios},
      ),
    ],
    items: [
      ReleaseNoteItem(
        'Added: Review expenses: receipts paired with the bank payments they '
        'match, and the payments and receipts that still need you, with a '
        'count in the menu and a dashboard panel',
      ),
      ReleaseNoteItem(
        'Added: The Day and Week views offer the meetings from your device\'s '
        'calendar to log as time, on iPhone, iPad, Mac and Android',
        inApp:
            'Added: The Day and Week views offer the meetings from your '
            'device\'s calendar to log as time',
        onlyOn: {ReleaseNoteSurface.ios, ReleaseNoteSurface.mac, ...kOnAndroid},
      ),
      ReleaseNoteItem(
        'Added: On iPhone, start and stop your timer with Siri, Shortcuts or '
        'the Task Timer control, and ask Siri what is outstanding, what you '
        'spent this month and how long you worked today',
        onlyOn: {ReleaseNoteSurface.ios},
      ),
      ReleaseNoteItem(
        'Updated: The Apple Watch app is redesigned, with your pinned timers '
        'ready to start from the wrist',
        onlyOn: {ReleaseNoteSurface.ios},
      ),
      ReleaseNoteItem(
        'Added: Resume on the timer panel\'s Just stopped card, so a break is '
        'not billed',
      ),
      ReleaseNoteItem(
        'Added: Country, Currency, Language, Group and Classification columns '
        'on the Clients list '
        '([#254](https://github.com/invoiceninja/app/issues/254)), and an Is '
        'Viewed column on invoices, quotes, credits and purchase orders',
      ),
      ReleaseNoteItem('Updated: Translations refreshed in every language'),
    ],
  ),
  ReleaseNotes(
    version: '5.1.47',
    highlights: [
      ReleaseHighlight(
        icon: Icons.view_timeline_outlined,
        title: 'Log time on a timeline',
        body:
            'The Day view shows your day by the hour: drag to log time, move '
            'or resize an entry, and Undo.',
        target: ReleaseHighlightRoute('/tasks', module: EntityType.task),
        major: true,
      ),
      ReleaseHighlight(
        icon: Icons.bolt_outlined,
        title: 'Log time in plain words',
        body:
            'Type "2h acme homepage" in the timer panel, and pin the timers '
            'you start most.',
        target: ReleaseHighlightRoute('/tasks', module: EntityType.task),
      ),
      ReleaseHighlight(
        icon: Icons.directions_car_outlined,
        title: 'Mileage vehicles',
        body:
            'Each vehicle keeps its own rate and start address, and billed '
            'expenses can carry your markup.',
        target: ReleaseHighlightRoute('/expenses', module: EntityType.expense),
      ),
      ReleaseHighlight(
        icon: Icons.print_outlined,
        title: 'Print and save after emailing',
        body:
            'Print each invoice you email and save its PDF to a folder, '
            'automatically.',
        target: ReleaseHighlightRoute(
          '/settings/device_settings',
          setting: 'after_emailing_invoice',
        ),
        onlyOn: kOnDesktop,
      ),
    ],
    items: [
      ReleaseNoteItem(
        'Added: A Timeline on the Day view: drag across the hours to log '
        'time, move or resize an entry, and drag a day\'s time to another '
        'day on the calendar or the weekly timesheet',
      ),
      ReleaseNoteItem(
        'Added: Log time in plain words, such as "2h acme homepage", and pin '
        'the timers you start most, also in the Mac menu bar and the Windows '
        'and Linux tray',
        inApp:
            'Added: Log time in plain words, such as "2h acme homepage", and '
            'pin the timers you start most',
        onlyOn: kReleaseNotePlatforms,
      ),
      ReleaseNoteItem(
        'Added: Global shortcuts on the Mac and Windows start or stop the '
        'timer and log time from any app',
        onlyOn: {ReleaseNoteSurface.mac, ReleaseNoteSurface.windows},
      ),
      ReleaseNoteItem(
        'Added: Choose time entries in a task or across tasks on the Day view '
        'and change them together: billable, description, shift, merge, '
        'split, or move them to another task',
      ),
      ReleaseNoteItem(
        'Added: Mileage vehicles with their own rates (or the IRS, HMRC, CRA '
        'or French rate), a markup on billed expenses, and smarter category '
        'and Should be invoiced defaults on New Expense',
      ),
      ReleaseNoteItem(
        'Added: After emailing an invoice, the desktop app can print it on a '
        'chosen printer and save its PDF to a chosen folder',
        onlyOn: kOnDesktop,
      ),
      ReleaseNoteItem(
        'Added: The Payments report can show the invoices each payment paid',
      ),
      ReleaseNoteItem(
        'Fixed: The timer stays in reach on the task form '
        '([#252](https://github.com/invoiceninja/app/issues/252), '
        '[#253](https://github.com/invoiceninja/app/issues/253)), new forms '
        'open with the cursor in the first field '
        '([#250](https://github.com/invoiceninja/app/issues/250)), a new '
        'contact stays open while you type, and many fixes across invoices, '
        'payments, e-invoicing and settings',
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.46',
    highlights: [
      ReleaseHighlight(
        icon: Icons.watch_outlined,
        title: 'Your timer on your wrist',
        body:
            'The new Apple Watch app starts, stops and switches your timer, '
            'and shows how long it has run.',
        onlyOn: {ReleaseNoteSurface.ios},
      ),
      ReleaseHighlight(
        icon: Icons.content_copy_outlined,
        title: 'Copy last week',
        body:
            'The weekly timesheet copies last week\'s rows, adds any task as a '
            'row, and saves rows as templates.',
        target: ReleaseHighlightRoute('/tasks', module: EntityType.task),
      ),
      ReleaseHighlight(
        icon: Icons.receipt_long_outlined,
        title: 'No more duplicate expenses',
        body:
            'New Expense spots one you already have and checks a scanned '
            'receipt before it fills the form.',
        target: ReleaseHighlightRoute('/expenses', module: EntityType.expense),
      ),
    ],
    items: [
      ReleaseNoteItem(
        'Added: An Apple Watch app: start, stop and switch your timer from '
        'your wrist',
        onlyOn: {ReleaseNoteSurface.ios},
      ),
      ReleaseNoteItem(
        'Added: Copy last week on the weekly timesheet, add any task as a row, '
        'save rows as templates, and see what\'s left of a task\'s estimate or '
        'project\'s budget wherever you log time',
      ),
      ReleaseNoteItem(
        'Added: Choose how tasks become invoice lines: one per task, one per '
        'day, or grouped by project or by person',
      ),
      ReleaseNoteItem(
        'Updated: Starting a booked task asks whether to count from the '
        'booking or from now',
      ),
      ReleaseNoteItem(
        'Added: On the desktop, coming back to a running timer after time away '
        'asks what to do with that time',
        onlyOn: kOnDesktop,
      ),
      ReleaseNoteItem(
        'Added: New Expense spots likely duplicates and checks a scanned '
        'receipt before it fills the form, plus an Expense Tax report and '
        'Mark paid on recurring expenses',
      ),
      ReleaseNoteItem(
        'Added: Create Global tags in the app, a setup step for payment terms '
        'and reminders, and the payment form keeps Type beside Transaction '
        'Reference ([#248](https://github.com/invoiceninja/app/issues/248))',
      ),
      ReleaseNoteItem(
        'Fixed: Client and vendor pickers show every record, reminders turned '
        'on later reach invoices already sent, and Run Template says what '
        'it\'s waiting for '
        '([#249](https://github.com/invoiceninja/app/issues/249))',
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.45',
    highlights: [
      ReleaseHighlight(
        icon: Icons.payments_outlined,
        title: 'Pay several invoices at once',
        body:
            'Select invoices in the Invoices list and choose Enter Payment to '
            'record one payment for all of them.',
        target: ReleaseHighlightRoute('/invoices', module: EntityType.invoice),
      ),
      ReleaseHighlight(
        icon: Icons.format_size,
        title: 'Headings in your notes',
        body:
            'Notes, terms and footers have a format menu with headings and '
            'preformatted text.',
      ),
      ReleaseHighlight(
        icon: Icons.table_chart_outlined,
        title: 'Tables in your notes',
        body:
            'A table made in the web app shows in your notes as a table, '
            'and deleting one offers Undo.',
      ),
    ],
    items: [
      ReleaseNoteItem(
        'Added: Enter Payment for several invoices at once from the Invoices '
        'list, beside Mark Paid',
      ),
      ReleaseNoteItem(
        'Added: A format menu in notes, terms and footers (Paragraph, Heading 1 '
        'to 4 and Preformatted), with headings at the web app\'s sizes',
      ),
      ReleaseNoteItem(
        'Updated: A table made in the web app shows in notes as a table '
        'instead of as HTML source, deleting one offers Undo, and notes use '
        'the app\'s font and the field\'s full width',
      ),
      ReleaseNoteItem(
        'Fixed: The Linux Flatpak and Snap now open where the sandbox can\'t '
        'reach the keyring (such as Linux Mint 20), and the keyring screen '
        'offers Try again',
        onlyOn: {ReleaseNoteSurface.linux},
      ),
      ReleaseNoteItem(
        'Fixed: A client\'s tabs keep the list\'s sort and open an invoice '
        'beside the list, a new invoice sorts first by Number, and the '
        'Invoices list no longer keeps the last client opened from a client\'s '
        'tab',
      ),
      ReleaseNoteItem(
        'Fixed: A day\'s payments list newest first, a product saved with '
        'quantity 0 keeps its 0 on the line, and Add Items is translated in '
        'every language',
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.44',
    highlights: [
      ReleaseHighlight(
        icon: Icons.lock_clock_outlined,
        title: 'Your timer on the Lock Screen',
        body:
            'See your running timer on your phone\'s Lock Screen and status '
            'bar, and in the Dynamic Island on iPhone, with Stop right there.',
        onlyOn: {ReleaseNoteSurface.ios, ...kOnAndroid},
      ),
      ReleaseHighlight(
        icon: Icons.timer_outlined,
        title: 'All your timers in one panel',
        body:
            'Tap the timer bar to stop, switch or start a timer, with Undo '
            'Stop.',
        target: ReleaseHighlightRoute('/tasks', module: EntityType.task),
      ),
      ReleaseHighlight(
        icon: Icons.qr_code_scanner,
        title: 'Scan a barcode',
        body:
            'Scan a product\'s barcode with your phone\'s camera when adding '
            'items.',
        onlyOn: {ReleaseNoteSurface.ios, ReleaseNoteSurface.android},
      ),
    ],
    items: [
      ReleaseNoteItem(
        'Added: Your running timer on your phone\'s Lock Screen and status '
        'bar, and in the Dynamic Island on iPhone, with Stop right there',
        onlyOn: {ReleaseNoteSurface.ios, ...kOnAndroid},
      ),
      ReleaseNoteItem(
        'Added: See all your running timers in one panel, and stop, switch or '
        'start one, with Undo Stop',
      ),
      ReleaseNoteItem(
        'Added: Scan a product\'s barcode with your phone\'s camera when '
        'adding items',
        onlyOn: {ReleaseNoteSurface.ios, ReleaseNoteSurface.android},
      ),
      ReleaseNoteItem(
        'Added: The timer icon in the Windows taskbar and Linux tray comes '
        'alive, like the Mac\'s',
        onlyOn: {ReleaseNoteSurface.windows, ReleaseNoteSurface.linux},
      ),
      ReleaseNoteItem(
        'Updated: The Tasks list on a phone is easier to read, and the Timer '
        'widget shows the current session\'s time',
      ),
      ReleaseNoteItem(
        'Updated: Self-hosted servers can open Invoice Ninja Web instead of '
        'this app',
        hiddenOn: {ReleaseNoteSurface.hosted},
      ),
      ReleaseNoteItem(
        'Fixed: A new invoice saved while you keep editing keeps its terms '
        '([#246](https://github.com/invoiceninja/app/issues/246)), and the '
        'Clients list sorted A to Z no longer misses clients',
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.43',
    highlights: [
      ReleaseHighlight(
        icon: Icons.timer_outlined,
        title: 'Your timer, always in view',
        body:
            'Stop, switch or start a task from the Mac menu bar, the Windows '
            'taskbar or the Linux system tray.',
        target: ReleaseHighlightRoute('/tasks', module: EntityType.task),
        onlyOn: kOnDesktop,
      ),
      ReleaseHighlight(
        icon: Icons.content_paste_outlined,
        title: 'Paste into documents',
        body:
            'Paste a screenshot or copied files straight into a record\'s '
            'documents.',
      ),
      ReleaseHighlight(
        icon: Icons.notifications_none_outlined,
        title: 'Messages out of the way',
        body:
            'Messages now appear in the bottom corner, clear of your buttons.',
        hiddenOn: {ReleaseNoteSurface.nativePhone},
      ),
    ],
    items: [
      ReleaseNoteItem(
        'Added: See and control your running timer from the Mac menu bar, the '
        'Windows taskbar or the Linux system tray',
        onlyOn: kOnDesktop,
      ),
      ReleaseNoteItem(
        'Added: Paste a screenshot or copied files into a record\'s documents, '
        'and add a template\'s PDF to the record it was run on',
      ),
      ReleaseNoteItem(
        'Updated: Messages appear in the bottom corner, clear of your buttons '
        '([#239](https://github.com/invoiceninja/app/issues/239))',
        hiddenOn: {ReleaseNoteSurface.nativePhone},
      ),
      ReleaseNoteItem(
        'Updated: Workflow Settings explains what each option does, and a '
        'project\'s number can be changed '
        '([#243](https://github.com/invoiceninja/app/issues/243))',
      ),
      ReleaseNoteItem(
        'Updated: The date of service shows only for companies that need it '
        '([#224](https://github.com/invoiceninja/app/issues/224))',
      ),
      ReleaseNoteItem(
        'Fixed: Moving a line item to the top or bottom keeps the others in '
        'place ([#217](https://github.com/invoiceninja/app/issues/217))',
      ),
      ReleaseNoteItem(
        'Fixed: Crashes and freezes on Windows, and Windows now saves what you '
        'just typed before it closes',
        onlyOn: {ReleaseNoteSurface.windows},
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.42',
    items: [
      ReleaseNoteItem('Updated: Simpler sign-up and login screens'),
      ReleaseNoteItem(
        'Updated: Deleting your account shows what will be deleted, and lets '
        'you export your data first',
      ),
      ReleaseNoteItem(
        'Updated: The getting started checklist takes up less of the '
        'dashboard',
      ),
      ReleaseNoteItem(
        'Updated: A new client, vendor or project opens on its own page once '
        'you save it',
      ),
      ReleaseNoteItem(
        'Fixed: An account deletion that failed could be tried again later, '
        'even after you cancelled it',
      ),
      ReleaseNoteItem(
        'Fixed: Opening another settings page could take you back to the one '
        'you left',
      ),
      ReleaseNoteItem(
        'Fixed: Links keep the hand cursor on a record\'s page',
        hiddenOn: {ReleaseNoteSurface.nativePhone},
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.41',
    highlights: [
      ReleaseHighlight(
        icon: Icons.receipt_outlined,
        title: 'Mileage and receipts',
        body:
            'Work out an expense from the distance driven, or make one for '
            'each receipt.',
        target: ReleaseHighlightRoute('/expenses', module: EntityType.expense),
      ),
      ReleaseHighlight(
        icon: Icons.payments_outlined,
        title: 'Expected Payments',
        body: 'See what your unpaid invoices should bring in, week by week.',
        target: ReleaseHighlightRoute(
          '/dashboard',
          permission: 'view_dashboard',
        ),
      ),
      ReleaseHighlight(
        icon: Icons.history,
        title: 'Past Prices',
        body:
            'See what a client paid for a product before, from the line\'s '
            'menu.',
        target: ReleaseHighlightRoute('/invoices', module: EntityType.invoice),
      ),
      ReleaseHighlight(
        icon: Icons.merge_outlined,
        title: 'Merge tasks and move time',
        body:
            'Make several tasks into one, or move time logged on the wrong '
            'task.',
        target: ReleaseHighlightRoute('/tasks', module: EntityType.task),
      ),
    ],
    items: [
      ReleaseNoteItem(
        'Added: Enter an expense from mileage, from several receipts at '
        'once, or from a supplier\'s e-invoice',
      ),
      ReleaseNoteItem(
        'Added: Past Prices shows what a client paid for a product before, '
        'and invoices and quotes can show their profit',
      ),
      ReleaseNoteItem(
        'Added: Expected Payments on the dashboard estimates what your '
        'unpaid invoices will bring in, week by week',
      ),
      ReleaseNoteItem(
        'Added: Merge tasks, move time between tasks, and sort tasks by '
        'End Date [#233](https://github.com/invoiceninja/app/issues/233)',
      ),
      ReleaseNoteItem(
        'Added: Record a payment\'s fee, set a deposit as a percentage, and '
        'type sums in amount fields',
      ),
      ReleaseNoteItem(
        'Added: Save email messages to use again, preview notes written in '
        'HTML, and Shift-click to select several rows',
      ),
      ReleaseNoteItem(
        'Updated: Faster keyboard entry on invoices, where Tab keeps what '
        'you typed and Enter picks a product or moves on '
        '[#235](https://github.com/invoiceninja/app/issues/235) '
        '[#236](https://github.com/invoiceninja/app/issues/236) '
        '[#238](https://github.com/invoiceninja/app/issues/238)',
        hiddenOn: {ReleaseNoteSurface.nativePhone},
      ),
      ReleaseNoteItem(
        'Updated: The location is removed from photos you upload, and '
        'changes that fail to send are retried sooner '
        '[#228](https://github.com/invoiceninja/app/issues/228)',
      ),
      ReleaseNoteItem(
        'Fixed: A product picked on the Tasks tab stays there as an hourly '
        'line and keeps the task\'s custom fields '
        '[#232](https://github.com/invoiceninja/app/issues/232) '
        '[#234](https://github.com/invoiceninja/app/issues/234)',
      ),
      ReleaseNoteItem(
        'Fixed: Leaving a group\'s or client\'s settings on a phone, and '
        'What\'s New opens the right settings tab',
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.40',
    highlights: [
      ReleaseHighlight(
        icon: Icons.download_for_offline_outlined,
        title: 'Keep all data on this device',
        body:
            'Download everything in the background, so search and records are '
            'fast on large accounts.',
        target: ReleaseHighlightRoute(
          '/settings/device_settings',
          setting: 'keep_all_data',
        ),
      ),
      ReleaseHighlight(
        icon: Icons.place_outlined,
        title: 'Client locations',
        body:
            'Choose which of a client\'s locations an invoice, quote or credit '
            'is for.',
        target: ReleaseHighlightRoute('/invoices', module: EntityType.invoice),
      ),
      ReleaseHighlight(
        icon: Icons.label_outline,
        title: 'Task statuses from the list',
        body:
            'Change a task\'s status from its menu, and sort tasks by status, '
            'date or due date.',
        target: ReleaseHighlightRoute('/tasks', module: EntityType.task),
      ),
    ],
    items: [
      ReleaseNoteItem(
        'Added: Keep all data on this device, in Device Settings, and lists '
        'and search are faster on large accounts',
      ),
      ReleaseNoteItem(
        'Added: Choose a client\'s location on invoices, quotes, credits and '
        'recurring invoices '
        '[#227](https://github.com/invoiceninja/app/issues/227)',
      ),
      ReleaseNoteItem(
        'Added: Change a task\'s status from its menu, and sort tasks by '
        'status, date or due date '
        '[#229](https://github.com/invoiceninja/app/issues/229)',
      ),
      ReleaseNoteItem(
        'Added: Sort Add Items by price or a custom field, and filter reports '
        'and lists by Yesterday',
      ),
      ReleaseNoteItem(
        'Updated: Invoices and recurring invoices always have a Tasks tab '
        '[#231](https://github.com/invoiceninja/app/issues/231), and the '
        'floating timer can be minimized and moved',
      ),
      ReleaseNoteItem(
        'Fixed: Typing in the notes, terms and footer fields '
        '[#230](https://github.com/invoiceninja/app/issues/230)',
      ),
      ReleaseNoteItem(
        'Fixed: Line totals in the editor include the discount, long menus '
        'scroll to their last item, and a crash when quitting the app',
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.39',
    highlights: [
      ReleaseHighlight(
        icon: Icons.restore_outlined,
        title: 'Unsaved edits come back',
        body:
            'Changes in an open editor are kept if the app closes or crashes, '
            'and offered back when you return.',
      ),
      ReleaseHighlight(
        icon: Icons.inventory_2_outlined,
        title: 'Optional products',
        body:
            'Mark a product Optional and it goes onto quotes as an optional '
            'line.',
        target: ReleaseHighlightRoute('/products', module: EntityType.product),
      ),
      ReleaseHighlight(
        icon: Icons.lock_outline,
        title: 'Safer portal links',
        body:
            'View Portal signs in with a short-lived link, and Portal Links '
            'settings choose what a link alone can open.',
      ),
    ],
    items: [
      ReleaseNoteItem(
        'Added: Unsaved changes in any editor are kept if the app closes or '
        'crashes, and offered back when you open the record again',
      ),
      ReleaseNoteItem(
        'Added: Products can be marked Optional, so they go onto quotes as '
        'optional lines (with server 5.14.2 or later)',
      ),
      ReleaseNoteItem(
        'Updated: View Portal signs in with a short-lived link, and new Portal '
        'Links settings choose what a link alone can open',
      ),
      ReleaseNoteItem(
        'Updated: On a phone, opening and closing a record slides as one page',
      ),
      ReleaseNoteItem(
        'Updated: The sidebar leaves out what you can\'t view, create or edit, '
        'and the clients Outstanding tab reads With balance',
      ),
      ReleaseNoteItem(
        'Fixed: Lists page in the order you sort them, and bank transaction '
        'descriptions on several lines read as one line',
      ),
      ReleaseNoteItem(
        'Fixed: Connecting to a server behind Cloudflare\'s Bot Fight Mode',
        hiddenOn: {ReleaseNoteSurface.hosted},
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.38',
    highlights: [
      ReleaseHighlight(
        icon: Icons.storefront_outlined,
        title: 'A brand per group or client',
        body:
            'A group or a client can override Company Details: name, IDs, '
            'contact, address, logo and default terms.',
        target: ReleaseHighlightRoute('/settings/group_settings'),
      ),
      ReleaseHighlight(
        icon: Icons.event_outlined,
        title: 'Date of service',
        body:
            'Every invoice and credit has a date of service on its Details '
            'card, as one date or a period.',
        target: ReleaseHighlightRoute('/invoices', module: EntityType.invoice),
      ),
      ReleaseHighlight(
        icon: Icons.keyboard_outlined,
        title: 'Type dates your way',
        body:
            'A date typed with commas or dots, like 30,11,2026 or 1.12, works.',
      ),
    ],
    items: [
      ReleaseNoteItem(
        'Added: A group or a client can override Company Details (name, IDs, '
        'contact, address, logo and default terms), so one company can serve '
        'several brands '
        '[#13499](https://github.com/invoiceninja/invoiceninja/discussions/13499)',
      ),
      ReleaseNoteItem(
        'Added: The date of service on the Details card of every invoice and '
        'credit, as one date or a service period '
        '[#224](https://github.com/invoiceninja/app/issues/224)',
      ),
      ReleaseNoteItem(
        'Updated: Dates can be typed with commas or dots, like 30,11,2026 or '
        '1.12 [#223](https://github.com/invoiceninja/app/issues/223)',
      ),
      ReleaseNoteItem(
        'Updated: The number field follows the fields you fill on invoices, '
        'quotes, credits, purchase orders, clients and vendors, and the task '
        'form leads with Client, Project and Description again '
        '[#225](https://github.com/invoiceninja/app/issues/225)',
      ),
      ReleaseNoteItem(
        'Updated: Phone lists lead with the client or vendor, on up to two '
        'lines, and notices stay up long enough to read',
      ),
      ReleaseNoteItem(
        'Fixed: A self-hosted sign-in that the server redirects says where it '
        'went',
        hiddenOn: {ReleaseNoteSurface.hosted},
      ),
      ReleaseNoteItem(
        'Fixed: Two crashes, one after closing an invoice editor',
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.37',
    highlights: [
      ReleaseHighlight(
        icon: Icons.speed_outlined,
        title: 'Faster on large accounts',
        body:
            'Lists, counts, search and switching screens respond sooner, and '
            'saving no longer waits for the server.',
      ),
      ReleaseHighlight(
        icon: Icons.bolt_outlined,
        title: 'Changes show at once',
        body:
            'A payment, Mark Sent, Mark Paid or Cancel shows its result right '
            'away, offline too.',
        target: ReleaseHighlightRoute('/invoices', module: EntityType.invoice),
      ),
      ReleaseHighlight(
        icon: Icons.undo,
        title: 'Undo instead of a prompt',
        body: 'Archive no longer asks first. Its notice offers Undo instead.',
      ),
    ],
    items: [
      ReleaseNoteItem(
        'Updated: Faster on large accounts. Lists, counts, search and '
        'switching screens respond sooner, editors open at once, and saving '
        'no longer waits for the server',
      ),
      ReleaseNoteItem(
        'Updated: A payment, Mark Sent, Mark Paid, Cancel and Approve show '
        'their result at once, offline too, and a payment updates its '
        "invoices and the client's balance right away",
      ),
      ReleaseNoteItem(
        'Updated: Archive no longer asks first. Its notice offers Undo, and '
        'Ctrl+Z / Cmd+Z undoes the latest one',
      ),
      ReleaseNoteItem(
        'Added: A number already in use is caught while you type it, and '
        'more of the server\'s save rules are checked before you save',
      ),
      ReleaseNoteItem(
        'Added: A default description for new tasks in Task Settings, and '
        "creating a project from a task's project picker",
      ),
      ReleaseNoteItem(
        'Fixed: A tall sheet no longer runs under the status bar, the upgrade '
        'sheet closes from its header, and a failed save always names its '
        'record and opens it',
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.36',
    highlights: [
      ReleaseHighlight(
        icon: Icons.payments_outlined,
        title: 'The next payment, prefilled',
        body:
            'Enter Payment from a payment opens a new one for the same client, '
            'with the invoices that still owe filled in.',
        target: ReleaseHighlightRoute('/payments', module: EntityType.payment),
      ),
      ReleaseHighlight(
        icon: Icons.palette_outlined,
        title: 'Private notes colour',
        body: 'Show private notes in amber, blue, green or red.',
        target: ReleaseHighlightRoute(
          '/settings/device_settings',
          setting: 'private_notes_color',
        ),
      ),
      ReleaseHighlight(
        icon: Icons.timer_outlined,
        title: 'Rounded timers continue',
        body:
            'With task rounding on, starting again just after a stop '
            'continues the entry instead of overlapping it.',
        target: ReleaseHighlightRoute('/tasks', module: EntityType.task),
      ),
    ],
    items: [
      ReleaseNoteItem(
        "Added: Enter Payment from a payment's record, menu or editor opens "
        'the next payment for the same client, with each invoice it paid that '
        'still owes something filled in',
      ),
      ReleaseNoteItem(
        'Added: Choose the private notes colour (amber, blue, green or red) '
        'in Device Settings > Appearance',
      ),
      ReleaseNoteItem(
        'Updated: With task rounding on, Start or Resume just after stopping '
        'a timer continues that entry instead of being refused for an overlap '
        '[#220](https://github.com/invoiceninja/app/issues/220)',
      ),
      ReleaseNoteItem(
        "Updated: On a wide screen the dashboard shows the period's figures "
        'and chart first, with Needs Attention below, the splash screen shows '
        'the envelope mark alone, and the Welcome card has Basics and '
        "What's changed tabs",
      ),
      ReleaseNoteItem(
        'Added: Ctrl+F / Cmd+F focuses the search field on lists and other '
        'screens without a find',
        hiddenOn: {ReleaseNoteSurface.nativePhone},
      ),
      ReleaseNoteItem(
        'Fixed: A crash clicking a report chart right after a re-run, errors '
        'on the dashboard after returning to the app and in the invoice '
        'editors, and the session-ended notice no longer shows the request '
        'behind it',
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.35',
    highlights: [
      ReleaseHighlight(
        icon: Icons.rocket_launch_outlined,
        title: 'Out of beta',
        body:
            'Invoice Ninja is now the public app. Thank you for testing it; '
            "keep telling us what you'd change.",
      ),
      ReleaseHighlight(
        icon: Icons.lock_clock_outlined,
        title: 'Lock after inactivity',
        body:
            "Lock the app after a quiet spell and unlock it with your device's "
            'own sign-in, without signing out.',
        target: ReleaseHighlightRoute(
          '/settings/device_settings',
          setting: 'lock_after_inactivity',
        ),
      ),
      ReleaseHighlight(
        icon: Icons.mark_chat_unread_outlined,
        title: 'New comments flagged',
        body:
            "Teammates' new comments are marked on the record, and admins get "
            'a Comments inbox in the menu.',
      ),
      ReleaseHighlight(
        icon: Icons.view_column_outlined,
        title: 'Line item columns',
        body:
            "The line items table follows your Invoice Design's columns, and "
            'you choose which custom fields it shows.',
        target: ReleaseHighlightRoute('/invoices', module: EntityType.invoice),
      ),
    ],
    items: [
      ReleaseNoteItem(
        'Updated: The app is out of beta, and is called Invoice Ninja on your '
        'home screen and dock',
      ),
      ReleaseNoteItem(
        'Added: Lock after inactivity (Device Settings > Security), unlocked '
        "with your device's own sign-in, and teammates' new comments flagged "
        'on the record with a Comments inbox for admins',
      ),
      ReleaseNoteItem(
        'Added: Print After Saving (Device Settings > Forms), and Ctrl+P / '
        'Cmd+P saves and prints in the invoice, quote, credit, recurring '
        'invoice and purchase order editors',
      ),
      ReleaseNoteItem(
        "Updated: The line items table shows your Invoice Design's columns, "
        'Edit Columns picks the custom fields it shows, Move Top and Bottom '
        'reach the whole document, More Fields opens the full line, and Find '
        'works in the editor too '
        '[#216](https://github.com/invoiceninja/app/issues/216) '
        '[#217](https://github.com/invoiceninja/app/issues/217)',
      ),
      ReleaseNoteItem(
        'Updated: Private notes stand out near the top of a record, a new '
        "payment's invoice list follows the client "
        '[#213](https://github.com/invoiceninja/app/issues/213), Log time '
        'in the daily and weekly task views can add to an existing task, and '
        'scroll bars are easier to find on desktop',
      ),
      ReleaseNoteItem(
        'Fixed: Dates in English (UK) and other languages use the right '
        'language, a quote with confirmed optional lines saves again, the '
        'template editor copies a whole selection '
        '[#212](https://github.com/invoiceninja/app/issues/212), the SEPA '
        'QR code shows in email previews on web and Linux, and the app icon '
        'stays white in Dark icon mode '
        '[#218](https://github.com/invoiceninja/app/issues/218)',
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.34',
    highlights: [
      ReleaseHighlight(
        icon: Icons.view_column_outlined,
        title: 'Resizable columns',
        body: "Drag a column header's edge to make it wider or narrower.",
        target: ReleaseHighlightRoute('/invoices', module: EntityType.invoice),
      ),
      ReleaseHighlight(
        icon: Icons.find_in_page_outlined,
        title: 'Find in line items',
        body: 'Search the lines of a long invoice, quote or purchase order.',
        target: ReleaseHighlightRoute('/invoices', module: EntityType.invoice),
      ),
      ReleaseHighlight(
        icon: Icons.description_outlined,
        title: 'Document thumbnails',
        body:
            'See photos and PDFs at a glance, rename them, and manage them '
            'while you edit.',
        target: ReleaseHighlightRoute(
          '/documents',
          module: EntityType.document,
        ),
      ),
    ],
    items: [
      ReleaseNoteItem(
        "Added: Drag a list column header's edge to resize it (saved on this "
        'device, double-click to reset), and on a wide window the client, '
        'description and notes columns take the spare room',
      ),
      ReleaseNoteItem(
        'Added: Find in line items on invoices, quotes, credits, recurring '
        'invoices and purchase orders (Ctrl+F / Cmd+F or the Find button), '
        'and an Expense column on purchase orders',
      ),
      ReleaseNoteItem(
        "Added: An existing record's edit screen shows its documents, "
        'documents can be renamed, and photos and PDFs show thumbnails '
        '(Device Settings > Show Document Preview) '
        '[#205](https://github.com/invoiceninja/app/issues/205) '
        '[#206](https://github.com/invoiceninja/app/issues/206)',
      ),
      ReleaseNoteItem(
        "Updated: The Free plan's 5-client limit is shown up front, and a "
        'sixth client is stopped before it is saved instead of failing to '
        'sync',
        hiddenOn: {ReleaseNoteSurface.selfHosted},
      ),
      ReleaseNoteItem(
        'Updated: Self-hosted sign-in accepts an address copied from the '
        'browser and plain http://, says what is wrong with a mistyped '
        'address, and gets past a Cloudflare check',
        hiddenOn: {ReleaseNoteSurface.hosted},
      ),
      ReleaseNoteItem(
        'Updated: Email previews fit the screen and can be zoomed, and lists '
        'scroll more smoothly, especially in the browser',
      ),
      ReleaseNoteItem(
        'Fixed: A paid and archived invoice now leaves Unpaid and Outstanding '
        '[#208](https://github.com/invoiceninja/app/issues/208), Add to '
        'invoice reaches an invoice already open in the editor '
        '[#207](https://github.com/invoiceninja/app/issues/207), a '
        'restarted timer starts a blank time entry '
        '[#210](https://github.com/invoiceninja/app/issues/210), signing '
        'out keeps your preferences for when you sign back in '
        '[#209](https://github.com/invoiceninja/app/issues/209), and on '
        'Linux with an NVIDIA GPU the app draws on the GPU again',
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.33',
    highlights: [
      ReleaseHighlight(
        icon: Icons.devices_outlined,
        title: 'Stay in the editor',
        body:
            'Choose whether Save keeps the editor open or goes to the record.',
        target: ReleaseHighlightRoute(
          '/settings/device_settings',
          setting: 'after_saving',
        ),
      ),
      ReleaseHighlight(
        icon: Icons.palette_outlined,
        title: 'Your look follows you',
        body: 'Theme, palettes and custom colours sync with your account.',
        target: ReleaseHighlightRoute('/settings/device_settings'),
      ),
      ReleaseHighlight(
        icon: Icons.search,
        title: 'Smarter search',
        body:
            'Results are ranked and grouped, with top hits and a category bar.',
        target: ReleaseHighlightRoute(
          '/dashboard',
          permission: 'view_dashboard',
        ),
      ),
      ReleaseHighlight(
        icon: Icons.receipt_outlined,
        title: 'Client notes while you write',
        body:
            "See the client's notes under the picker on invoices, quotes and "
            'more.',
        target: ReleaseHighlightRoute('/invoices', module: EntityType.invoice),
      ),
    ],
    items: [
      ReleaseNoteItem(
        'Added: Device Settings > Forms > After Saving chooses whether Save '
        'keeps the editor open or goes to the record. Tablets and desktops '
        'stay in the editor by default, phones go to the record '
        '[#202](https://github.com/invoiceninja/app/issues/202)',
      ),
      ReleaseNoteItem(
        'Added: Your theme, palettes and custom colours sync with your '
        'account, so they follow you to every device '
        '[#199](https://github.com/invoiceninja/app/issues/199)',
      ),
      ReleaseNoteItem(
        'Added: The invoice, quote, credit, recurring invoice and purchase '
        "order editors show the client's (or vendor's) notes under the "
        'picker [#201](https://github.com/invoiceninja/app/issues/201)',
      ),
      ReleaseNoteItem(
        'Updated: Search ranks and groups its results, with top hits and a '
        'category bar, and finds an invoice by part of its number or a '
        'contact by email',
      ),
      ReleaseNoteItem(
        'Updated: With Calculate Taxes on, each line item takes a tax '
        'category instead of tax rates, so taxes no longer vanish on save. '
        'Quotes always offer the Tasks table, and the expense picker lists '
        'only billable expenses',
      ),
      ReleaseNoteItem(
        'Fixed: Typing into the new item row no longer drops keys, and a '
        'two-digit year such as 20.11.26 now reads as 2026 '
        '[#203](https://github.com/invoiceninja/app/issues/203) '
        '[#200](https://github.com/invoiceninja/app/issues/200)',
      ),
      ReleaseNoteItem(
        "Fixed: When a sign-in elsewhere replaces this device's session, the "
        'app signs out cleanly and keeps your data and unsynced changes',
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.32',
    highlights: [
      ReleaseHighlight(
        icon: Icons.description_outlined,
        title: 'Run Template, improved',
        body:
            'Get the PDF back, see only the templates that fit, and run them '
            'on clients, payments and tasks.',
        target: ReleaseHighlightRoute('/invoices', module: EntityType.invoice),
      ),
      ReleaseHighlight(
        icon: Icons.drive_file_rename_outline,
        title: 'PDF file names',
        body:
            'Choose how invoice, quote, credit and purchase order PDFs are '
            'named.',
        target: ReleaseHighlightRoute('/settings/generated_numbers/file_names'),
      ),
      ReleaseHighlight(
        icon: Icons.search,
        title: 'Search from anywhere',
        body:
            'A Search button on the dashboard opens the command palette, which '
            'finds records and settings.',
        target: ReleaseHighlightRoute(
          '/dashboard',
          permission: 'view_dashboard',
        ),
      ),
      ReleaseHighlight(
        icon: Icons.bookmark_outline,
        title: 'Saved views sync',
        body:
            'Your saved list views are kept with your account, so signing out '
            'keeps them.',
        target: ReleaseHighlightRoute('/invoices', module: EntityType.invoice),
      ),
    ],
    items: [
      ReleaseNoteItem(
        'Added: Run Template returns the PDF, offers only the templates that '
        'match the record, and runs on clients, payments and tasks too '
        '[#197](https://github.com/invoiceninja/app/issues/197)',
      ),
      ReleaseNoteItem(
        'Added: Settings > Generated Numbers > File Names sets how invoice, '
        'quote, credit and purchase order PDFs are named, and downloads use '
        "the server's file name",
      ),
      ReleaseNoteItem(
        'Added: A Search button on the dashboard, and Cmd/Ctrl+K opens search '
        'from anywhere, even while typing in a field',
      ),
      ReleaseNoteItem(
        'Updated: Saved views are kept with your account, so signing out no '
        'longer loses them',
      ),
      ReleaseNoteItem(
        'Updated: On a foldable the app keeps your place when you fold or '
        'unfold it, and splits at the fold when it is half open',
      ),
      ReleaseNoteItem(
        'Updated: Expense lists show the gross amount, Inclusive Taxes moves '
        "to the document's Settings tab, the privacy policy and terms are "
        'linked inside the app, and on the web Firefox and Safari run the '
        'faster WebAssembly build',
      ),
      ReleaseNoteItem(
        'Fixed: Accent colours stay legible (white included), unapplied '
        'payment amounts leave out refunds, and many smaller fixes',
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.31',
    highlights: [
      ReleaseHighlight(
        icon: Icons.dashboard_outlined,
        title: 'A refreshed design',
        body:
            'The dashboard, lists, records, editors and settings are cleaner '
            'and easier to scan.',
        target: ReleaseHighlightRoute(
          '/dashboard',
          permission: 'view_dashboard',
        ),
        major: true,
      ),
      ReleaseHighlight(
        icon: Icons.receipt_outlined,
        title: 'Totals on every list',
        body:
            'Money lists show what is outstanding, open or unapplied, per '
            'currency.',
        target: ReleaseHighlightRoute('/invoices', module: EntityType.invoice),
      ),
      ReleaseHighlight(
        icon: Icons.receipt_long,
        title: 'More bulk actions',
        body:
            'Change the category of many expenses at once, and more bulk '
            'actions across the lists.',
        target: ReleaseHighlightRoute('/expenses', module: EntityType.expense),
      ),
      ReleaseHighlight(
        icon: Icons.devices_outlined,
        title: 'Device Settings, redesigned',
        body:
            'Every preference on one tidy row, with the same pickers throughout.',
        target: ReleaseHighlightRoute('/settings/device_settings'),
        major: true,
      ),
    ],
    items: [
      ReleaseNoteItem(
        'Updated: A refreshed design across the app: the dashboard, the '
        'lists, record screens, editors and settings, with field labels above '
        'the fields and money in a fixed-width font. Compact density keeps '
        'everything tighter',
      ),
      ReleaseNoteItem(
        'Added: Money lists show their total per currency (outstanding, '
        'open, unapplied, uninvoiced), and a client balance is red only when '
        'one of their invoices is overdue',
      ),
      ReleaseNoteItem(
        'Added: Bulk actions to change the category of expenses, assign '
        'clients to a group, set the tax category of products, cancel '
        'invoices, convert quotes to projects, mark credits paid and email '
        'payment receipts',
      ),
      ReleaseNoteItem(
        'Updated: Device Settings are redesigned, Payment Settings opens with '
        'your gateways and payment types, and a group opens on an overview of '
        'the settings it overrides',
      ),
      ReleaseNoteItem(
        'Updated: Contacts show the email and phone under each name, the '
        "client's local time and a quick way to add a contact, and creating "
        'a product from a line item can set its cost',
      ),
      ReleaseNoteItem(
        'Fixed: On Linux with NVIDIA graphics the window showed the app in '
        'its lower-left quarter, and WOFF fonts went missing when the app '
        'rebuilt its font cache '
        '[#196](https://github.com/invoiceninja/app/issues/196) '
        '[#194](https://github.com/invoiceninja/app/issues/194)',
        hiddenOn: {ReleaseNoteSurface.appleStore},
      ),
      ReleaseNoteItem(
        'Fixed: Many smaller issues, including payment link steps showing '
        'blank, a gap in field borders, the record pane squeezing the list, '
        'and settings that a free plan cannot save now saying so',
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.30',
    items: [
      ReleaseNoteItem(
        'Updated: The task Kanban board shows the project and assignee on '
        'each card, and adds collapsible columns, lanes by client, project '
        'or assignee, column time totals, a choice of card fields and an '
        'inline add '
        '[#195](https://github.com/invoiceninja/app/issues/195)',
      ),
      ReleaseNoteItem(
        'Fixed: The app could freeze when leaving a record, for example '
        'when opening a client and then going back to the Clients list',
      ),
      ReleaseNoteItem(
        'Updated: On Linux, the window now appears after five seconds even '
        'when the app has drawn nothing, and starting the app with '
        'INVOICENINJA_NO_IMPELLER=1 uses the older renderer '
        '[#194](https://github.com/invoiceninja/app/issues/194)',
        hiddenOn: {ReleaseNoteSurface.appleStore},
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.29',
    items: [
      ReleaseNoteItem(
        'Updated: On Linux, the window now appears after five seconds even '
        'when the app has drawn nothing, so a launch that fails to draw is no '
        'longer invisible, and starting the app with '
        'INVOICENINJA_NO_IMPELLER=1 uses the older renderer '
        '[#194](https://github.com/invoiceninja/app/issues/194)',
        hiddenOn: {ReleaseNoteSurface.appleStore},
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.28',
    items: [
      ReleaseNoteItem(
        'Fixed: On Linux, the app closed at launch without showing a window '
        'when it could not reach the system keyring. It now opens on the '
        'screen that explains how to fix the keyring '
        '[#194](https://github.com/invoiceninja/app/issues/194)',
        hiddenOn: {ReleaseNoteSurface.appleStore},
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.27',
    highlights: [
      ReleaseHighlight(
        icon: Icons.copy_outlined,
        title: 'Copy numbers and names',
        body:
            'Document numbers, client and vendor names and item names '
            'copy with one click or tap.',
      ),
    ],
    items: [
      ReleaseNoteItem(
        'Added: More values copy with a click: the number on an invoice, '
        'quote, credit, purchase order and recurring invoice, the name or '
        'number at the top of a client, vendor, product, payment, expense, '
        "project and task, a client or vendor's name on another record, and "
        'item names in a line item list. Hover for the copy icon with a '
        'mouse, tap or long-press on a phone.',
      ),
      ReleaseNoteItem(
        'Fixed: The copy icon beside a client, vendor, project or other '
        "related record's name in a list copies the name. It used to copy "
        'an internal id.',
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.26',
    highlights: [
      ReleaseHighlight(
        icon: Icons.dashboard_outlined,
        title: 'Invoices and Quotes, side by side',
        body: 'Two dashboard panels, each with its own status tabs.',
        target: ReleaseHighlightRoute(
          '/dashboard',
          permission: 'view_dashboard',
        ),
      ),
      ReleaseHighlight(
        icon: Icons.density_medium_outlined,
        title: 'A denser dashboard',
        body: 'Compact density now covers the dashboard too.',
        target: ReleaseHighlightRoute(
          '/dashboard',
          permission: 'view_dashboard',
        ),
      ),
      ReleaseHighlight(
        icon: Icons.inventory_2_outlined,
        title: 'Purchase orders use cost',
        body: 'A product added to a purchase order fills in its cost.',
        target: ReleaseHighlightRoute(
          '/purchase_orders',
          module: EntityType.purchaseOrder,
        ),
      ),
    ],
    items: [
      ReleaseNoteItem(
        'Updated: The dashboard shows Invoices and Quotes as two panels side '
        'by side, each with its own status tabs, and Overdue is back on '
        'Invoices. Every panel has a menu to hide it or open Customize.',
      ),
      ReleaseNoteItem(
        'Updated: Compact density now covers the dashboard too: fewer gaps, '
        'figures on one line and more rows on the first screen. The setting '
        'is now called Density (Device Settings > Appearance), and it is also '
        "in the dashboard's Customize panel.",
      ),
      ReleaseNoteItem(
        'Updated: Your dashboard layout syncs between your devices on its '
        "own, and no longer changes the web app's dashboard.",
      ),
      ReleaseNoteItem(
        'Fixed: A product added to a purchase order fills in its cost, not '
        'its sale price.',
      ),
      ReleaseNoteItem(
        'Fixed: An item name too long for its space can be read in full: on '
        'hover in the line item table, and over two lines in the product '
        'picker and on a phone.',
      ),
      ReleaseNoteItem(
        'Fixed: Creating a product while typing a line item asks for its '
        'name, price and description, where it used to save a name only.',
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.25',
    highlights: [
      ReleaseHighlight(
        icon: Icons.mail_outline,
        title: 'Show us what you see',
        body: 'Contact Us can attach a marked-up screenshot of the app.',
      ),
      ReleaseHighlight(
        icon: Icons.payments,
        title: "Each client's payment type",
        body: 'A new payment starts with the type the client last paid by.',
        target: ReleaseHighlightRoute('/payments', module: EntityType.payment),
      ),
      ReleaseHighlight(
        icon: Icons.credit_card_outlined,
        title: 'Your payment types',
        body: 'Hide the types you never use, and rename any of them.',
        target: ReleaseHighlightRoute(
          '/settings/online_payments/payment_types',
          module: EntityType.payment,
        ),
      ),
    ],
    items: [
      ReleaseNoteItem(
        'Added: Contact Us can attach a screenshot of the app and up to two '
        'of your own images, each marked up with a box, a pen or a redaction '
        '(server 5.13.53 or newer). It is also on the collapsed sidebar, in '
        'the command palette and in About.',
      ),
      ReleaseNoteItem(
        "Added: A new payment's type defaults to the client's last payment "
        'type, then to the Default Payment Type setting '
        '[#191](https://github.com/invoiceninja/app/issues/191).',
      ),
      ReleaseNoteItem(
        'Added: Settings > Payment Types hides the types you never use and '
        'renames any of them. A new name also shows on PDFs, the client '
        'portal and emails.',
      ),
      ReleaseNoteItem(
        "Fixed: A partial payment entered from an invoice's Enter Payment no "
        'longer fails with "Amounts do not balance correctly".',
      ),
      ReleaseNoteItem(
        "Fixed: A sent invoice's list menu offers Enter Payment again, and "
        "the row's pencil edits the invoice.",
      ),
      ReleaseNoteItem(
        'Fixed: A self-hosted install at a sub-path (such as '
        'example.com/ninja) can sign in.',
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.24',
    highlights: [
      ReleaseHighlight(
        icon: Icons.search,
        title: 'Search by any words',
        body: 'Every word you type is matched, in any order, across fields.',
      ),
      ReleaseHighlight(
        icon: Icons.payments,
        title: 'Apply a payment to many invoices',
        body: "Tick the client's open invoices and see what is left to apply.",
        target: ReleaseHighlightRoute('/payments', module: EntityType.payment),
      ),
      ReleaseHighlight(
        icon: Icons.storefront_outlined,
        title: 'Invoice Ninja for WordPress',
        body: 'Add a store, quote requests and client accounts to your site.',
        target: ReleaseHighlightCompanionApp(CompanionApp.wordPress),
      ),
      // Apple guideline 2.3.10: no Chrome Web Store on an App Store build,
      // and a phone has no Chrome extensions (docs/companion-apps.md).
      ReleaseHighlight(
        icon: Icons.extension_outlined,
        title: 'Track time from Chrome',
        body:
            'Our new extension creates tasks and runs timers in your browser.',
        target: ReleaseHighlightCompanionApp(CompanionApp.chromeExtension),
        hiddenOn: {
          ReleaseNoteSurface.appleStore,
          ReleaseNoteSurface.nativePhone,
        },
      ),
    ],
    items: [
      ReleaseNoteItem(
        'Added: DocuNinja e-signatures for hosted accounts: send documents '
        'for signature, manage templates, users and settings, sign your own '
        'invitations, and see when an invoice, quote or purchase order has '
        'been signed.',
      ),
      ReleaseNoteItem(
        'Added: A setup wizard and a "Start getting paid" checklist for new '
        "accounts, and a Welcome that shows what's changed for anyone coming "
        'from the previous app.',
      ),
      // Hidden on Apple builds by the 2.3.10 word check (it bans "google");
      // TestFlight testers read it in What to Test, whose filter allows it.
      ReleaseNoteItem(
        'Added: Sign in with Google on iOS and macOS.',
        hiddenOn: {ReleaseNoteSurface.appleStore},
      ),
      ReleaseNoteItem(
        'Added: Settings > Account Management > Integrations links to our '
        'WordPress plugin, for admins on a Pro, Enterprise or self-hosted '
        'account, and API Tokens shows how to connect it.',
      ),
      ReleaseNoteItem(
        'Added: Integrations and Task Settings link to the Invoice Ninja: '
        'Tasks extension for Chrome.',
        hiddenOn: {
          ReleaseNoteSurface.appleStore,
          ReleaseNoteSurface.nativePhone,
        },
      ),
      ReleaseNoteItem(
        'Updated: Search matches every word you type, in any order and across '
        'fields, so "s22 120hz" finds "Samsung Galaxy S22 5G OLED 120Hz".',
      ),
      ReleaseNoteItem(
        "Updated: Entering a payment shows each invoice's open amount in full, "
        "a Select Invoices checklist applies it across the client's open "
        'invoices, and the converted amount can be edited.',
      ),
      ReleaseNoteItem(
        'Updated: Share Link is now Share Internal Link, and documents, '
        'clients and vendors can share their Client or Vendor Portal Link. '
        "Lists on a record's tabs show the columns chosen on the main list, "
        'payments gain an Invoice Number column, and exported or emailed '
        'reports keep your column order.',
      ),
      ReleaseNoteItem(
        'Updated: Android 8 or newer is now required.',
        hiddenOn: {ReleaseNoteSurface.appleStore},
      ),
      ReleaseNoteItem(
        'Fixed: The AppImage opens again, and a running timer no longer keeps '
        'the Linux app busy in the background '
        '[#189](https://github.com/invoiceninja/app/issues/189) '
        '[#190](https://github.com/invoiceninja/app/issues/190)',
        hiddenOn: {ReleaseNoteSurface.appleStore},
      ),
      ReleaseNoteItem(
        "Fixed: Share Link from a list row's menu on a phone, two crashes in "
        'the notes editor, and the filter sheet freezing on a key typed after '
        'other words. Connecting Stripe, PayPal, WePay, GoCardless or Square '
        'no longer adds a second, unconnected gateway.',
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.23',
    highlights: [
      ReleaseHighlight(
        icon: Icons.attach_file,
        title: 'Attach files as you create',
        body: 'Add documents to any new record before you save it.',
      ),
      ReleaseHighlight(
        icon: Icons.receipt_outlined,
        title: 'Your saved tax rates',
        body: "Pick the company's tax rates on documents and line items.",
        target: ReleaseHighlightRoute('/invoices', module: EntityType.invoice),
      ),
      ReleaseHighlight(
        icon: Icons.bar_chart_outlined,
        title: 'More report columns',
        body: "Add fields from each row's client, contact or vendor.",
        target: ReleaseHighlightRoute('/reports', permission: 'view_reports'),
      ),
      ReleaseHighlight(
        icon: Icons.devices_outlined,
        title: 'Device Settings in tabs',
        body:
            'Appearance, Security, Phone, Forms and Data, each on its own tab.',
        target: ReleaseHighlightRoute('/settings/device_settings'),
      ),
    ],
    items: [
      ReleaseNoteItem(
        'Added: Passkeys. Sign in with your face, fingerprint or screen lock '
        'instead of your password, and add or remove passkeys in User Details '
        '> Two-Factor. They appear on a device once it is supported there.',
      ),
      ReleaseNoteItem(
        'Added: Documents can be attached while creating any record, not just '
        'an expense, and upload when it is saved '
        '[#173](https://github.com/invoiceninja/app/issues/173)',
      ),
      ReleaseNoteItem(
        "Added: A report can add fields from each row's client, contact or "
        "vendor, such as a payment's client city.",
      ),
      ReleaseNoteItem(
        'Updated: Taxes on invoices, quotes and other documents are picked from '
        "the company's saved tax rates, on a phone's line items too.",
      ),
      ReleaseNoteItem(
        'Updated: Record screens are denser on phones, and their text can be '
        'selected and copied with a long-press '
        '[#187](https://github.com/invoiceninja/app/issues/187) '
        '[#188](https://github.com/invoiceninja/app/issues/188)',
      ),
      ReleaseNoteItem(
        'Updated: Device Settings is split into tabs: Appearance, Security, '
        'Phone, Forms and Data.',
      ),
      ReleaseNoteItem(
        'Fixed: Invoices and quotes can be found by their line items again, '
        "and selecting records on a client's screen shows the bulk actions "
        '[#185](https://github.com/invoiceninja/app/issues/185) '
        '[#186](https://github.com/invoiceninja/app/issues/186)',
      ),
      ReleaseNoteItem(
        "Fixed: A phone's task list shows the full duration, and a designer "
        'image block set to the company logo now prints on the invoice '
        '[#183](https://github.com/invoiceninja/app/issues/183) '
        '[#184](https://github.com/invoiceninja/app/issues/184)',
      ),
      ReleaseNoteItem(
        "Fixed: A payment for less than an invoice's balance saves instead of "
        'failing to balance, and a price typed as 3,00 no longer saves as 300.',
      ),
      ReleaseNoteItem(
        'Fixed: A time entry keeps its description when its editor is closed, '
        "and a task's project can be picked before its client.",
      ),
      ReleaseNoteItem(
        'Fixed: A plan bought in the app completes only once the server has '
        'recorded it.',
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.22',
    highlights: [
      ReleaseHighlight(
        icon: Icons.widgets_outlined,
        title: 'Home-screen widgets',
        body:
            'Outstanding, past-due invoices and your running timer at a glance.',
        target: ReleaseHighlightRoute(
          '/settings/device_settings',
          setting: 'widget_settings_section',
        ),
        hiddenOn: {ReleaseNoteSurface.withoutHomeWidgets},
        major: true,
      ),
      ReleaseHighlight(
        icon: Icons.payment_outlined,
        title: 'Pay a draft invoice',
        body:
            'Apply a payment or credit to a draft. It is marked sent, not emailed.',
        target: ReleaseHighlightRoute('/invoices', module: EntityType.invoice),
      ),
    ],
    items: [
      ReleaseNoteItem(
        'Added: Home-screen widgets on phones, tablets and Macs: a business '
        'snapshot, the invoices that need attention, and a task timer you can '
        'stop or start with one tap. Set them up in Device Settings.',
        hiddenOn: {ReleaseNoteSurface.withoutHomeWidgets},
      ),
      ReleaseNoteItem(
        'Added: A payment or credit can be applied to a draft invoice, which '
        'marks it sent without emailing it.',
      ),
      ReleaseNoteItem(
        'Fixed: Text is readable again on Intel Macs. Since 5.1.17 much of it '
        'rendered as garbled, smeared glyphs.',
      ),
      ReleaseNoteItem(
        'Fixed: Deleted records no longer appear in the dashboard lists, such '
        'as Upcoming Recurring Invoices '
        '[#181](https://github.com/invoiceninja/app/issues/181)',
      ),
      ReleaseNoteItem(
        "Fixed: Invoicing a task keeps its project's name on the line, even "
        "for an archived project or one the app hasn't loaded yet.",
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.21',
    highlights: [
      ReleaseHighlight(
        icon: Icons.edit_outlined,
        title: 'Tap a line to edit it',
        body: "A line item on a document's record screen opens its editor.",
        target: ReleaseHighlightRoute('/invoices', module: EntityType.invoice),
      ),
      ReleaseHighlight(
        icon: Icons.receipt_long_outlined,
        title: 'Last Sent Date column',
        body: 'See when each invoice or quote was last sent.',
        target: ReleaseHighlightRoute('/invoices', module: EntityType.invoice),
      ),
      ReleaseHighlight(
        icon: Icons.picture_as_pdf_outlined,
        title: 'A PDF that keeps up',
        body: 'The PDF preview refreshes as soon as the document changes.',
      ),
      ReleaseHighlight(
        icon: Icons.timer_outlined,
        title: 'Show seconds',
        body: 'Task timers and time entries can show seconds.',
        target: ReleaseHighlightRoute(
          '/settings/device_settings',
          setting: 'show_seconds',
        ),
      ),
    ],
    items: [
      ReleaseNoteItem(
        'Added: A self-hosted server can be updated from the app. An admin '
        'sees Update Available in the sidebar when a newer version is out, '
        'and About offers Update App.',
      ),
      ReleaseNoteItem(
        'Added: Tap a line item on an invoice, quote, credit, purchase order '
        "or recurring invoice's record screen to edit that line straight away.",
      ),
      ReleaseNoteItem(
        'Added: An optional Last Sent Date column on the invoice and quote '
        'lists.',
      ),
      ReleaseNoteItem(
        'Added: Show Seconds in Device Settings adds seconds to task timers, '
        'durations and time entries.',
      ),
      ReleaseNoteItem(
        'Updated: On desktop, downloads save straight to the downloads folder, '
        'with an Open button. Windows and Linux can choose the folder in '
        'Device Settings.',
      ),
      ReleaseNoteItem(
        "Fixed: A billing document's PDF preview now refreshes after an edit, "
        'instead of showing the document as first opened.',
      ),
      ReleaseNoteItem(
        'Fixed: An invoice or quote with a negative total can be saved, an '
        'expense with only a payment type shows as Paid, and a new logo block '
        "in the invoice designer starts at the stock designs' size "
        '[#179](https://github.com/invoiceninja/app/issues/179)',
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.20',
    highlights: [
      ReleaseHighlight(
        icon: Icons.receipt_outlined,
        title: 'Read a receipt',
        body: 'Attach a receipt to a new expense and its fields fill in.',
        target: ReleaseHighlightRoute(
          '/expenses/new',
          module: EntityType.expense,
          permission: 'create_expense',
        ),
        major: true,
      ),
      ReleaseHighlight(
        icon: Icons.language_outlined,
        title: '36 more languages',
        body: 'Every language Invoice Ninja offers, including right-to-left.',
        major: true,
      ),
      ReleaseHighlight(
        icon: Icons.dashboard_outlined,
        title: 'Your dashboard, everywhere',
        body: 'Its cards and layout follow you to other devices.',
        target: ReleaseHighlightRoute(
          '/dashboard',
          permission: 'view_dashboard',
        ),
      ),
      ReleaseHighlight(
        icon: Icons.add_circle_outline,
        title: 'Create from a picker',
        body: 'Add a vendor, category or client without leaving the form.',
      ),
      ReleaseHighlight(
        icon: Icons.bar_chart_outlined,
        title: 'Three new reports',
        body: 'Credit Items, Recurring Expenses and Transactions.',
        target: ReleaseHighlightRoute('/reports', permission: 'view_reports'),
      ),
    ],
    items: [
      ReleaseNoteItem(
        'Added: Receipt reading. A photo or PDF attached to a new expense '
        'fills in its amount, date, vendor, currency and taxes, read on the '
        'device, with Undo. Not available on web or Linux.',
      ),
      ReleaseNoteItem(
        'Added: On a phone or tablet, documents can be added from the camera '
        'or Photos, and Scan Receipt in the create menu takes a photo straight '
        'into a new expense.',
      ),
      ReleaseNoteItem(
        'Added: 36 more languages, so the app now speaks every language '
        'Invoice Ninja offers. Arabic, Hebrew and Persian lay out '
        'right-to-left.',
      ),
      ReleaseNoteItem(
        'Added: Create a vendor, expense category or client right from its '
        'picker, without leaving the form.',
      ),
      ReleaseNoteItem(
        'Added: Credit Items, Recurring Expenses and Transactions reports, and '
        'right-click a chart bar or point to see its rows or copy its value.',
      ),
      ReleaseNoteItem(
        'Added: Spell check on line item names and descriptions, with a switch '
        'in Device Settings.',
      ),
      ReleaseNoteItem(
        'Added: On a phone, Add Text puts a line of plain text (no price or '
        'quantity) on an invoice, quote or other document, written in a '
        'full-screen editor.',
      ),
      ReleaseNoteItem(
        "Updated: The dashboard's cards, chart grouping and panel arrangement "
        'now follow you to your other devices and the web app.',
      ),
      ReleaseNoteItem(
        'Updated: New invoices, quotes, credits, purchase orders and recurring '
        'invoices start with the default tax rates, and show the default '
        'terms, footer and payment terms '
        '[#178](https://github.com/invoiceninja/app/issues/178)',
      ),
      ReleaseNoteItem(
        'Updated: The list search box has a button to clear what is typed, the '
        "product picker's filter sits just above the phone keyboard, and a line "
        "item's description grows as you type.",
      ),
      ReleaseNoteItem(
        'Fixed: A notes field low in a form scrolls clear of the phone '
        "keyboard, Activity's Load more no longer gets stuck, a blank client "
        "or group setting no longer hides the company's terms, and an edit "
        'screen no longer shows the record through it as it slides in.',
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.19',
    highlights: [
      ReleaseHighlight(
        icon: Icons.search,
        title: 'Search that ignores accents',
        body: 'Case and accents are ignored, so "mu" finds "Müller".',
      ),
      ReleaseHighlight(
        icon: Icons.web_outlined,
        title: 'Client portal QR codes',
        body: 'Print a QR code for the portal login and registration links.',
      ),
    ],
    items: [
      ReleaseNoteItem(
        'Added: Client Portal settings show a QR code for the login and '
        'registration links, with a print-ready PNG download, and a notice '
        'when the client portal is turned off.',
      ),
      ReleaseNoteItem(
        'Updated: List search ignores case and accents in every language, so '
        '"mu" or "MÜ" finds "Müller".',
      ),
      ReleaseNoteItem(
        'Updated: Recurring invoices no longer offer Send Email, which always '
        'failed. Send Now on a draft sends its first invoice '
        '[#13368](https://github.com/invoiceninja/invoiceninja/issues/13368)',
      ),
      ReleaseNoteItem(
        'Fixed: Self-hosted Client Portal settings lead with the short portal '
        'address again, and a hosted account on a subdomain no longer gets a '
        'registration link that 404s.',
      ),
      ReleaseNoteItem(
        'Fixed: Custom invoice designs and tax rates save again.',
      ),
      ReleaseNoteItem(
        "Fixed: On a phone, dragging on an invoice's notes scrolls the page, "
        'and the invoice QuickBooks tab shows its content again.',
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.18',
    items: [
      ReleaseNoteItem(
        'Updated: The F-Droid APKs now number each CPU architecture the way '
        'F-Droid expects, so a new version always installs over the previous '
        'one.',
        hiddenOn: {ReleaseNoteSurface.appleStore},
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.17',
    highlights: [
      ReleaseHighlight(
        icon: Icons.history,
        title: 'An Activity timeline',
        body: 'Tap or drag a period to filter, or narrow it by category.',
        target: ReleaseHighlightRoute('/activity'),
        major: true,
      ),
      ReleaseHighlight(
        icon: Icons.event_repeat_outlined,
        title: 'Comments on recurring expenses',
        body: 'Recurring expenses now have comments and activity.',
        target: ReleaseHighlightRoute(
          '/recurring_expenses',
          module: EntityType.recurringExpense,
        ),
      ),
    ],
    items: [
      ReleaseNoteItem(
        'Added: An Activity timeline. Tap or drag a period to filter the feed, '
        'narrow it by date range or category with a count beside each, and use '
        'Load more to reach further back. Repeated events are folded together.',
      ),
      ReleaseNoteItem('Added: Comments and activity on recurring expenses.'),
      ReleaseNoteItem(
        'Updated: List density is now set only in Device Settings, which gives '
        "each list's search field more room.",
      ),
      ReleaseNoteItem(
        'Fixed: Contacts sync on Android could delete or change contacts of '
        'your own. It now only changes contacts it created, and leaves alone '
        'any that Android merged with one of yours.',
        hiddenOn: {ReleaseNoteSurface.appleStore},
      ),
      ReleaseNoteItem(
        'Fixed: Typing on the Expenses tab of an invoice no longer saves a '
        'duplicate line at every pause.',
      ),
      ReleaseNoteItem(
        "Fixed: Users who can't create a record no longer see New buttons, the "
        '+ button or create shortcuts for it.',
      ),
      ReleaseNoteItem(
        'Fixed: Dashboard Invoices, Payments and Expenses figures for a period '
        'still in progress now run to today, matching their trend and '
        'drill-down.',
      ),
      ReleaseNoteItem(
        'Fixed: A list no longer misses its newest records until the next full '
        'Sync, Apply to oldest invoice picks the oldest unpaid invoice, and a '
        'past-due project no longer reads "On track".',
      ),
    ],
  ),
  ReleaseNotes(
    version: '5.1.16',
    highlights: [
      ReleaseHighlight(
        icon: Icons.bar_chart_outlined,
        title: 'Reports, rebuilt',
        body:
            'Open a report to run it, with charts, saved views and PDF / CSV '
            'export.',
        target: ReleaseHighlightRoute('/reports', permission: 'view_reports'),
        major: true,
      ),
      ReleaseHighlight(
        icon: Icons.description_outlined,
        title: 'A Documents list',
        body: 'Every file uploaded to the company, on the main menu.',
        target: ReleaseHighlightRoute(
          '/documents',
          module: EntityType.document,
        ),
        major: true,
      ),
      ReleaseHighlight(
        icon: Icons.work_outline,
        title: 'Project analytics',
        body: 'A forecast finish date, the burn-up chart and a health score.',
        target: ReleaseHighlightRoute('/projects', module: EntityType.project),
        major: true,
      ),
      ReleaseHighlight(
        icon: Icons.search,
        title: 'Smarter list search',
        body: 'Finds records not loaded yet and understands "this month".',
      ),
      ReleaseHighlight(
        icon: Icons.smartphone_outlined,
        title: 'Get the phone app',
        body: 'Open it here to install it on your phone.',
        target: ReleaseHighlightMobileApp(),
        hiddenOn: {ReleaseNoteSurface.nativePhone},
      ),
    ],
    items: [
      ReleaseNoteItem(
        'Added: Reports are rebuilt. Open a report to run it, with charts, '
        'totals per currency, saved views and PDF / CSV export. A new Task Items '
        'report lists every time entry in a date range, and the Tasks report '
        'shows one row per task instead of one per time entry.',
      ),
      ReleaseNoteItem(
        'Added: Project analytics, with a forecast finish date, the burn-up '
        'chart, money, time and expense breakdowns, and a health score.',
      ),
      ReleaseNoteItem(
        'Added: A Documents list on the main menu with every file uploaded to '
        'the company, to preview, download, rename, make public or private, '
        'and delete.',
      ),
      ReleaseNoteItem(
        'Added: Custom fields on line items, bulk update for tasks, expenses '
        'and recurring invoices, Check VAT and PEPPOL delivery on clients, and '
        'comments and logged calls on tasks and projects.',
      ),
      ReleaseNoteItem(
        'Added: Custom labels now apply throughout the app, not just on '
        'documents [#84](https://github.com/invoiceninja/app/issues/84)',
      ),
      ReleaseNoteItem(
        'Added: F-Droid builds, reproducible and signed by Invoice Ninja '
        '[#175](https://github.com/invoiceninja/app/issues/175)',
        hiddenOn: {ReleaseNoteSurface.appleStore},
      ),
      ReleaseNoteItem(
        'Added: Get the phone app from the desktop app or the web: scan a QR '
        "code, or tap a store button in a phone's browser.",
        hiddenOn: {ReleaseNoteSurface.nativePhone},
      ),
      ReleaseNoteItem(
        "Added: When a self-hosted server's certificate is refused, sign-in "
        'explains why and lets you trust that exact certificate.',
      ),
      ReleaseNoteItem(
        'Updated: Smarter list search. It finds clients, vendors and projects '
        'not loaded yet, understands periods like "this month", keeps your '
        'search when you add a filter, reads pasted queries, and says when '
        'archived records are hidden, with Show archived under the last row.',
      ),
      ReleaseNoteItem(
        'Updated: Settings search opens the tab that holds the field and '
        'highlights it, and finds a section by its name or a keyword like '
        '"smtp" or "2fa".',
      ),
      ReleaseNoteItem(
        'Updated: A Compact list density, totals for selected rows, faster '
        'invoice editing, line breaks in line item descriptions, an API '
        "token's full value on its Edit screen, and saved invoices and quotes "
        "show the server's PDF, signatures included.",
      ),
      ReleaseNoteItem(
        'Fixed: A delivered email no longer shows the red bounced badge.',
      ),
      ReleaseNoteItem(
        "Fixed: Starting or stopping a timer on a task you can't edit no "
        'longer signs you out, the sign-in screen says why a session ended, '
        "and on the web you're warned before an idle sign-out.",
      ),
      ReleaseNoteItem(
        'Fixed: Very large amounts no longer lose cents when shown '
        '[#176](https://github.com/invoiceninja/app/issues/176)',
      ),
    ],
  ),
];
