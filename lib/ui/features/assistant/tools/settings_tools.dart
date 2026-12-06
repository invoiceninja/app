import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/assistant_device_tools.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_device_tools.dart';
import 'package:admin/domain/assistant/assistant_links_answer.dart';
import 'package:admin/domain/assistant/assistant_screens.dart';
import 'package:admin/domain/plan_gate.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/settings/settings_search_catalog.dart';
import 'package:admin/ui/features/settings/widgets/settings_search_result.dart';
import 'package:admin/utils/search_fold.dart';

/// `find_setting` and `open_screen`: where in the app something is, as links
/// the user taps (docs/ai-assistant.md § Tools run on the device). Both answer
/// from the app's own catalogs — the settings search's and the sidebar's — so
/// they find what those do and offer nothing those wouldn't.
///
/// [contextOf] is the root navigator's: the app's words and the search's
/// gates are read from it.
Map<String, AssistantDeviceHandler> assistantSettingsTools(
  BuildContext? Function() contextOf,
) => {
  'find_setting': (companyId, call, {required stopped}) async {
    final services = contextOf()?.read<Services>();
    if (services == null) return _notReady;
    // Read for the gates only it can answer, as the settings search does.
    final company = await services.company.watchCompany(companyId).first;
    final context = contextOf();
    if (context == null || !context.mounted) return _notReady;
    final l10n = Localization.of(context);
    if (l10n == null) return _notReady;
    return AssistantDeviceAnswered(
      findSettingAnswer(
        '${call.input['query']}',
        l10n,
        scope: settingsSearchScopeOf(
          context,
          level: services.settingsLevel,
          company: company,
        ),
        session: services.auth.session.value,
      ),
    );
  },
  'open_screen': (companyId, call, {required stopped}) async {
    final context = contextOf();
    final l10n = context == null ? null : Localization.of(context);
    final screen = AssistantScreen.byId(call.input['screen']);
    if (context == null || l10n == null || screen == null) return _notReady;
    final services = context.read<Services>();
    return AssistantDeviceAnswered(
      openScreenAnswer(
        screen,
        l10n,
        session: services.auth.session.value,
        editingCompany: services.settingsLevel.isCompany,
      ),
    );
  },
};

const _notReady = AssistantDeviceRefused('The app is not ready yet.');

/// The most links one search shows: the best match, and two in case it isn't.
const int kAssistantMaxLinks = 3;

/// The settings matching [query] that [scope] lets this user open, or, where
/// none does, why not and a place to look.
AssistantLinksAnswer findSettingAnswer(
  String query,
  Localization l10n, {
  required SettingsSearchScope scope,
  AuthSession? session,
}) {
  final hits = findSettings(query, l10n, scope: scope);
  if (hits.isEmpty) {
    return _noSetting(query, l10n, scope: scope, session: session);
  }
  // The catalog also finds a page by its help text, which names nothing.
  final named = [
    for (final hit in hits)
      if (l10n.lookup(hit.fieldKey).length <= _kLongestName) hit,
  ];
  final shown = (named.isEmpty ? hits : named)
      .take(kAssistantMaxLinks)
      .toList();
  return AssistantLinksAnswer(
    [for (final hit in shown) _linkTo(hit, l10n, session)],
    // Anyone can open the page; the server saves it only for an admin.
    note:
        !_mayChangeCompany(session) &&
            shown.any((h) => !_ownSections.contains(h.section.slug))
        ? 'This user can look, but only an admin can change it: say so.'
        : null,
  );
}

/// The longest label that still reads as a field's name.
const int _kLongestName = 60;

/// The settings every user changes for themselves.
const _ownSections = {'user_details', 'device_settings', 'keyboard_shortcuts'};

/// `CompanyPolicy::edit`.
bool _mayChangeCompany(AuthSession? session) =>
    session?.currentCompany?.can('edit_company') ?? true;

AssistantLink _linkTo(
  SettingsSearchHit hit,
  Localization l10n,
  AuthSession? session,
) => AssistantLink(
  title: l10n.lookup(hit.fieldKey),
  crumb: [
    l10n.lookup('settings'),
    if (!hit.isSection) settingsHitSubtitle(hit, l10n),
  ].join(' › '),
  route: hit.route,
  revealKey: hit.revealsField ? hit.revealKey : null,
  plan: planGateFor(session, settingsSlug: hit.section.slug),
  companyOnly: !hit.clientEditable,
);

extension on SettingsSearchHit {
  /// Whether a client's or a group's own settings have it.
  bool get clientEditable =>
      section.clientEditable && (tab?.clientEditable ?? true);
}

AssistantLink _settingsHome(Localization l10n) => AssistantLink(
  title: l10n.lookup('settings'),
  route: AssistantScreen.settings.route,
);

/// Where a part of the app is turned on, for a user who can, and who isn't
/// editing a client's or a group's settings: those switches are everybody's.
AssistantLink? _modulesLink(
  Localization l10n,
  AuthSession? session, {
  required bool editingCompany,
}) => editingCompany && _mayChangeCompany(session)
    ? AssistantLink(
        title: l10n.lookup('modules'),
        crumb: [
          l10n.lookup('settings'),
          l10n.lookup('account_management'),
        ].join(' › '),
        route: '/settings/account_management/enabled_modules',
        companyOnly: true,
      )
    : null;

AssistantLinksAnswer _noSetting(
  String query,
  Localization l10n, {
  required SettingsSearchScope scope,
  AuthSession? session,
}) {
  final home = _settingsHome(l10n);
  // Is there one this user can't open? Its reason beats "no such thing".
  final hidden = findSettings(query, l10n).firstOrNull;
  if (hidden == null) {
    return AssistantLinksAnswer.notFound(
      [home],
      note:
          'No setting matched. Try once more with one other word for it; if '
          'that finds nothing either, say so: the link opens Settings.',
    );
  }
  final section = hidden.section;
  final tab = hidden.tab;
  if (section.adminOnly && !scope.isAdminOrOwner) {
    return AssistantLinksAnswer.notFound([
      home,
    ], note: 'Only an admin of this company can open that setting.');
  }
  // First: a module is turned on for the whole company too.
  if (scope.isCascade && !hidden.clientEditable) {
    return AssistantLinksAnswer.notFound([home], note: _companysOwn);
  }
  if (!section.isVisibleFor(scope.enabledModules) ||
      !(tab?.isVisibleFor(scope.enabledModules) ?? true)) {
    final modules = _modulesLink(
      l10n,
      session,
      editingCompany: !scope.isCascade,
    );
    return AssistantLinksAnswer.notFound([
      modules ?? home,
    ], note: _moduleOff(canTurnOn: modules != null));
  }
  return AssistantLinksAnswer.notFound([
    home,
  ], note: 'That setting is not available on this device or server.');
}

const _companysOwn =
    'That is a setting of the whole company, and the user is editing one '
    "client's or group's settings: they leave those first.";

String _moduleOff({required bool canTurnOn}) =>
    'That part of the app is turned off for this company. '
    '${canTurnOn ? 'The link opens where it is turned on.' : 'An admin can turn it on.'}';

/// The link to [screen], or why this user has none. [editingCompany] is false
/// while they edit a client's or a group's settings.
AssistantLinksAnswer openScreenAnswer(
  AssistantScreen screen,
  Localization l10n, {
  AuthSession? session,
  bool editingCompany = true,
}) {
  switch (screen.blockFor(session?.currentCompany)) {
    case AssistantScreenBlock.moduleOff:
      final modules = _modulesLink(
        l10n,
        session,
        editingCompany: editingCompany,
      );
      return AssistantLinksAnswer.notFound([
        ?modules,
      ], note: _moduleOff(canTurnOn: modules != null));
    case AssistantScreenBlock.noPermission:
      return const AssistantLinksAnswer.notFound(
        [],
        note: 'This user may not see that; an admin can give them access.',
      );
    case null:
      return AssistantLinksAnswer([
        AssistantLink(
          title: l10n.lookup(screen.id),
          route: screen.route,
          plan: screen.feature == null
              ? null
              : planGateFor(session, feature: screen.feature),
        ),
      ]);
  }
}

/// What a person types around the words that name a setting. English: the
/// tool asks for the name itself, in any language.
const _filler = {
  ...{'a', 'an', 'and', 'for', 'how', 'in', 'my', 'of', 'on', 'or', 'our'},
  ...{'the', 'to', 'where', 'your', 'add', 'change', 'edit', 'find', 'set'},
  ...{'setting', 'settings', 'page', 'screen', 'option', 'options'},
};

/// The settings search, forgiving of the words a question puts around a
/// setting's name: every word, as the user's own search; else every word that
/// says something; else the settings most of them are about, of the rarest
/// word first ("payment reminders": no page says both, few say "reminder").
List<SettingsSearchHit> findSettings(
  String query,
  Localization l10n, {
  SettingsSearchScope? scope,
}) {
  List<SettingsSearchHit> search(String q) =>
      searchSettings(q, l10n, scope: scope);

  final exact = search(query);
  if (exact.isNotEmpty) return exact;

  final words = [
    for (final w in foldedSearchWords(query))
      if (w.length > 1 && !_filler.contains(w)) w,
  ];
  if (words.isEmpty) return const [];
  final said = search(words.join(' '));
  if (said.isNotEmpty) return said;

  // Each word on its own, and without its plural.
  final found = [
    for (final w in words)
      switch (search(w)) {
        [] when w.length > 3 && w.endsWith('s') => search(
          w.substring(0, w.length - 1),
        ),
        final hits => hits,
      },
  ]..removeWhere((hits) => hits.isEmpty);
  // Words no setting knows: it is about something else.
  if (found.length * 2 <= words.length) return const [];
  found.sort((a, b) => a.length.compareTo(b.length));

  String key(SettingsSearchHit h) => '${h.route} ${h.kind.name} ${h.fieldKey}';
  final count = <String, int>{};
  for (final hits in found) {
    for (final k in hits.map(key).toSet()) {
      count[k] = (count[k] ?? 0) + 1;
    }
  }
  final best = count.values.reduce((a, b) => a > b ? a : b);
  if (best == 1 && words.length > 1) {
    // No two words meet: the rarest decides, if it says anything.
    return found.length < words.length || found.first.length > _kRareHits
        ? const []
        : found.first;
  }
  final seen = <String>{};
  return [
    for (final hits in found)
      for (final hit in hits)
        if (count[key(hit)] == best && seen.add(key(hit))) hit,
  ];
}

/// A word this few settings answer to says which is meant.
const int _kRareHits = 15;
