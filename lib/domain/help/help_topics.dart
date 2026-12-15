/// Help topic ids: the one place a screen's route becomes the id the user
/// guide answers (`/docs/go/<topic>`, the help panel's
/// `/docs/api/v1/help/<app>/<topic>.json`).
///
/// The rule (the guide's `structure.md` § 2) is derived from the route
/// *pattern* go_router matched, never from a hand list, so a new route gets an
/// id without an edit here:
///
/// * a literal segment is itself, lowercased, `-` read as `_` (`/too-old` →
///   `too_old`, `/sync/outbox` → `sync.outbox`);
/// * a record id (`:id`, `:userId`, …) is dropped, and as the last segment it
///   reads `view` (`/invoices/:id` → `invoices.view`, `/invoices/:id/edit` →
///   `invoices.edit`, `/payments/:id/refund` → `payments.refund`) — except on
///   a settings list whose `:id` *is* the form, where it reads `edit`
///   ([kHelpSettingsRecordViews]);
/// * a value segment (`:tab(...)`, `:report`) is the value it matched
///   (`/settings/client_portal/authorization`, `/reports/profitloss` →
///   `reports.profitloss`); a default tab has no slug, so it sends the bare
///   section;
/// * a view in the query string goes through a whitelist: `/tasks?view=weekly`
///   → `tasks.weekly` ([kHelpTasksViews]; `?view=full` is the pane flag and is
///   ignored);
/// * a record tab, which is not in the URL, is appended by the caller
///   (`invoices.view.email_history`), and so is a field
///   (`settings.task_settings.task_round_to_nearest`).
///
/// Dialogs have no route; their ids are explicit, in `help_dialogs.dart`.
///
/// **An id is never removed** — the guide keeps every id it was ever sent.
/// Renaming one means asking the guide for an alias first.
/// `test/app/help/help_topic_routes_test.dart` derives the id of every route,
/// record tab, settings field and dialog, checks each against
/// [isValidHelpTopic] and exports the list for the guide's
/// `content/docs/topics/admin.json`.
library;

import 'package:admin/domain/tasks/tasks_view_mode.dart';

/// The guide's id format (`structure.md` § 2): lowercase segments of
/// `[a-z0-9_@]`, at most six of them.
final RegExp kHelpTopicFormat = RegExp(r'^[a-z0-9_@]+(\.[a-z0-9_@]+){0,5}$');

/// The guide refuses a longer id.
const int kHelpTopicMaxLength = 120;

/// At most this many dot-separated segments.
const int kHelpTopicMaxSegments = 6;

/// Whether the guide accepts [topic].
bool isValidHelpTopic(String topic) =>
    topic.length <= kHelpTopicMaxLength && kHelpTopicFormat.hasMatch(topic);

/// The id the app sends when it has nothing better: the guide's front door.
const String kHelpTopicApp = 'app';

/// [raw] as one id segment: lowercased, `-` and spaces read as `_`, anything
/// else the format refuses dropped.
String helpTopicSegment(String raw) => raw
    .toLowerCase()
    .replaceAll(RegExp(r'[-\s]'), '_')
    .replaceAll(RegExp('[^a-z0-9_@]'), '');

/// Settings lists whose `/:id` is a read-only record with an `/:id/edit` form
/// beneath it, as an entity's is. Every other settings `/:id` *is* the form,
/// so its id ends in `edit` (`/settings/tax_rates/:id` →
/// `settings.tax_rates.edit`). Keyed by the path between `/settings/` and
/// `/:id`; `help_topic_routes_test` checks the set against the route tree.
const Set<String> kHelpSettingsRecordViews = {
  'bank_accounts',
  'company_gateways',
  'expense_categories',
  'group_settings',
  'payment_links',
  'users',
};

/// The Tasks layouts that have an id of their own. The list is the screen's
/// own default, so it sends the bare `tasks`.
final Set<String> kHelpTasksViews = {
  for (final mode in TasksViewMode.values)
    if (mode != TasksViewMode.list) mode.name,
};

/// Path parameters whose *value* is part of the id; every other parameter is
/// a record id.
const Set<String> _valueParameters = {'tab', 'report'};

/// The id of the screen go_router matched to [pattern] (its `fullPath`, e.g.
/// `/invoices/:id/edit`), with [pathParameters] and [query] from the same
/// match. [tab] is the active record tab's `EntityDetailTab.id` when it is not
/// the landing one; [field] a setting's key. Never throws; a route that yields
/// nothing gives [kHelpTopicApp].
String helpTopicForRoute(
  String pattern, {
  Map<String, String> pathParameters = const {},
  Map<String, String> query = const {},
  String? tab,
  String? field,
}) {
  final segments = pattern.split('/').where((s) => s.isNotEmpty).toList();
  final out = <String>[];
  for (var i = 0; i < segments.length; i++) {
    final segment = segments[i];
    if (!segment.startsWith(':')) {
      // A literal segment may carry several (`online_payments/payment_types`
      // is registered as one route path) — the split above already cut them.
      out.add(helpTopicSegment(segment));
      continue;
    }
    final name = segment.substring(1).split('(').first;
    if (_valueParameters.contains(name)) {
      final value = pathParameters[name];
      if (value != null && value.isNotEmpty) out.add(helpTopicSegment(value));
      continue;
    }
    final isRecordId = name == 'id' || name.endsWith('Id');
    if (!isRecordId || i != segments.length - 1) continue;
    out.add(_recordLeaf(segments.sublist(0, i)));
  }
  if (pattern == '/tasks') {
    final view = query['view'];
    if (view != null && kHelpTasksViews.contains(view)) out.add(view);
  }
  if (tab != null && tab.isNotEmpty) out.add(helpTopicSegment(tab));
  if (field != null && field.isNotEmpty) out.add(helpTopicSegment(field));
  return helpTopicJoin(out);
}

/// `view` for a record, `edit` for a settings record that is its own form.
String _recordLeaf(List<String> before) {
  if (before.isEmpty || before.first != 'settings') return 'view';
  final collection = before.skip(1).join('/');
  return kHelpSettingsRecordViews.contains(collection) ? 'view' : 'edit';
}

/// [segments] as an id: empty ones dropped, at most [kHelpTopicMaxSegments]
/// (the guide answers a longer one by its parent anyway, so the tail is what
/// goes), [kHelpTopicApp] when nothing is left.
String helpTopicJoin(Iterable<String> segments) {
  final kept = segments.where((s) => s.isNotEmpty).toList();
  if (kept.isEmpty) return kHelpTopicApp;
  final topic = kept.take(kHelpTopicMaxSegments).join('.');
  return topic.length <= kHelpTopicMaxLength ? topic : kHelpTopicApp;
}

/// The topic one level up: `a.b.c` → `a.b`, and [kHelpTopicApp] for a single
/// segment. The guide falls back this way, and so does the offline bundle.
String? helpTopicParent(String topic) {
  final dot = topic.lastIndexOf('.');
  return dot < 0 ? null : topic.substring(0, dot);
}

/// The record tabs each record screen can show, by route root, after the
/// shared Comments and Activity pair, in strip order. The first entry is the
/// landing tab, which sends the bare `<root>.view`; a tab that is neither is
/// appended (`invoices.view.email_history`). Pinned to the detail screens'
/// sources by `help_topic_routes_test`.
const Map<String, List<String>> kHelpRecordTabs = {
  '/clients': [
    'invoices',
    'quotes',
    'payments',
    'recurring_invoices',
    'credits',
    'projects',
    'tasks',
    'expenses',
    'ledger',
    'locations',
    'documents',
    'email_history',
    'system_logs',
  ],
  '/invoices': [
    'overview',
    'history',
    'documents',
    'email_history',
    'unapplied_payments',
    'payment_schedule',
    'quickbooks',
  ],
  '/quotes': ['overview', 'history', 'documents', 'email_history'],
  '/credits': ['overview', 'history', 'documents', 'email_history'],
  '/purchase_orders': ['overview', 'history', 'documents', 'email_history'],
  '/recurring_invoices': [
    'overview',
    'schedule',
    'history',
    'documents',
    'email_history',
  ],
  '/payments': ['invoices', 'documents'],
  '/expenses': ['documents'],
  '/recurring_expenses': ['documents', 'schedule'],
  '/tasks': ['time_log', 'documents'],
  '/projects': [
    'tasks',
    'invoices',
    'quotes',
    'expenses',
    'documents',
    'analytics',
  ],
  '/vendors': [
    'purchase_orders',
    'expenses',
    'recurring_expenses',
    'ledger',
    'documents',
  ],
  '/products': ['documents'],
  '/settings/bank_accounts': ['transactions'],
  '/settings/group_settings': ['overview', 'clients', 'documents'],
};

/// The two tabs every record strip leads with (`kCommentsTabIndex`,
/// `kActivityTabIndex`); never a record's landing tab.
const List<String> kHelpLeadingRecordTabs = ['comments', 'activity'];
