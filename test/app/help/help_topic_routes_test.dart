import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' show Icons, ValueNotifier;

import 'package:admin/app/entity_modules.dart';
import 'package:admin/app/help_topic.dart';
import 'package:admin/app/router.dart' show buildRouter;
import 'package:admin/domain/entity_registry.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/help/help_dialogs.dart';
import 'package:admin/domain/help/help_topics.dart';
import 'package:admin/domain/reports/report_registry.dart';
import 'package:admin/domain/run_template.dart';
import 'package:admin/ui/features/settings/settings_search_catalog.dart';

/// Every route, record tab, settings field and dialog gives a help topic the
/// guide accepts, and the full list is the one the guide was sent.
///
/// The list is the guide's `content/docs/topics/admin.json`. To export it:
///
/// ```sh
/// HELP_TOPICS_OUT=/path/to/admin.json flutter test test/app/help/help_topic_routes_test.dart
/// ```
///
/// An id is **never removed** (the guide keeps every id it was sent); a
/// renamed route needs an alias in the guide first. The snapshot beside this
/// test holds the list: regenerate it with `HELP_TOPICS_UPDATE=1`.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  EntityHandlers nonSpecHandlers(EntityType type, String routePath) =>
      EntityHandlers(
        type: type,
        wireName: type.name,
        apiPath: '/api/v1/${type.name}s',
        routePath: routePath,
        icon: Icons.business,
        dispatcher: DisabledEntityDispatcher(type),
      );

  // Mirrors `lib/app/services.dart`, as `settings_search_route_test` does.
  EntityRegistry realRegistry() => EntityRegistry({
    for (final m in [...kWiredEntityModules, ...kDisabledEntityModules])
      m.type: m.toHandlers(DisabledEntityDispatcher(m.type)),
    EntityType.company: nonSpecHandlers(
      EntityType.company,
      '/settings/company_details',
    ),
    EntityType.user: nonSpecHandlers(EntityType.user, '/settings/account'),
  }, branchOrder: kBranchOrder);

  late GoRouter router;
  late List<_Screen> screens;

  setUpAll(() {
    router = buildRouter(
      isAuthenticated: () => true,
      postLoginRoute: () => '/clients',
      refreshListenable: ValueNotifier<int>(0),
      registry: realRegistry(),
    );
    screens = _screens(router.configuration.routes, '').toList();
  });
  tearDownAll(() => router.dispose());

  test('the walk reaches every kind of route', () {
    final patterns = screens.map((s) => s.pattern).toSet();
    for (final p in const [
      '/dashboard',
      '/invoices',
      '/invoices/new',
      '/invoices/:id',
      '/invoices/:id/edit',
      '/reports/:report',
      '/sync/outbox',
      '/too-old',
      '/settings/company_details',
      '/settings/tax_rates/:id',
    ]) {
      expect(patterns, contains(p));
    }
    expect(screens.length, greaterThan(250));
  });

  test('every route gives a valid topic', () {
    final bad = [
      for (final s in screens)
        if (!isValidHelpTopic(s.topic)) '${s.pattern} ${s.params} → ${s.topic}',
    ];
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('the topics the guide expects from the routes', () {
    final topics = screens.map((s) => s.topic).toSet();
    for (final t in const [
      'dashboard',
      'invoices',
      'invoices.new',
      'invoices.view',
      'invoices.edit',
      'reports.profitloss',
      'sync.outbox',
      'too_old',
      'settings.task_settings',
      'settings.client_portal.authorization',
      'settings.company_details.address',
    ]) {
      expect(topics, contains(t));
    }
  });

  test('the settings records that read "view" are the ones with a record '
      'screen and an edit form beneath it', () {
    final withView = <String>{};
    final formAtId = <String>{};
    for (final s in screens.where(
      (s) => s.pattern.startsWith('/settings/') && s.pattern.endsWith('/:id'),
    )) {
      final collection = s.pattern.substring(
        '/settings/'.length,
        s.pattern.length - '/:id'.length,
      );
      final hasEdit = screens.any((o) => o.pattern == '${s.pattern}/edit');
      (hasEdit ? withView : formAtId).add(collection);
    }
    expect(withView, kHelpSettingsRecordViews);
    expect(formAtId, isNotEmpty);
  });

  test('every record tab gives a valid topic, and the tabs are the ones each '
      'record screen builds', () {
    for (final entry in kHelpRecordTabs.entries) {
      final view = helpTopicForRoute('${entry.key}/:id');
      for (final tab in entry.value) {
        final topic = helpTopicForRoute('${entry.key}/:id', tab: tab);
        expect(isValidHelpTopic(topic), isTrue, reason: topic);
        expect(topic, '$view.$tab');
      }
      final sources = _recordTabSources[entry.key];
      expect(sources, isNotNull, reason: entry.key);
      final built = <String>{};
      for (final path in sources!) {
        built.addAll(_tabIdsIn(File(path).readAsStringSync()));
      }
      built.removeAll(kHelpLeadingRecordTabs);
      expect(built, entry.value.toSet(), reason: entry.key);
    }
  });

  test('every settings field gives a valid topic', () {
    final bad = [
      for (final t in _settingsFieldTopics())
        if (!isValidHelpTopic(t)) t,
    ];
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('every dialog gives a valid topic', () {
    final bad = [
      for (final d in HelpDialogs.all)
        for (final t in d.exportedTopics())
          if (!isValidHelpTopic(t)) t,
    ];
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('a dialog named per record lists the records it opens on', () {
    expect(HelpDialogs.runTemplate.roots, {
      for (final e in RunTemplateEntity.values) e.path,
    });
    expect(HelpDialogs.addComment.roots, {
      for (final root in kHelpRecordTabs.keys)
        if (_hasLeadingTabs(root).contains('comments')) root.substring(1),
    });
  });

  test('topicFor reads the dialog over the screen', () {
    expect(
      topicForRoute(
        '/invoices/:id',
        tab: 'email_history',
        dialog: HelpDialogs.sendEmail,
      ),
      'invoices.view.@send_email',
    );
  });

  test('the exported list matches the snapshot, and no id was removed', () {
    final topics = _allTopics(screens).toList()..sort();
    final out = Platform.environment['HELP_TOPICS_OUT'];
    if (out != null && out.isNotEmpty) {
      final sha = Process.runSync('git', [
        'rev-parse',
        'HEAD',
      ]).stdout.toString().trim();
      File(out).writeAsStringSync(
        '${const JsonEncoder.withIndent('  ').convert({'app': 'admin', 'sha': sha, 'topics': topics})}\n',
      );
    }
    final snapshot = File('test/app/help/help_topics_snapshot.txt');
    if (Platform.environment['HELP_TOPICS_UPDATE'] == '1') {
      final kept = snapshot.existsSync()
          ? snapshot
                .readAsLinesSync()
                .where((l) => l.isNotEmpty && !topics.contains(l))
                .toList()
          : const <String>[];
      expect(
        kept,
        isEmpty,
        reason:
            'These ids would be removed. The guide never forgets an id: ask '
            'it for an alias, then remove them from the snapshot by hand.',
      );
      snapshot.writeAsStringSync('${topics.join('\n')}\n');
    }
    final pinned = snapshot
        .readAsLinesSync()
        .where((l) => l.isNotEmpty)
        .toList();
    final removed = pinned.where((t) => !topics.contains(t)).toList();
    expect(
      removed,
      isEmpty,
      reason:
          'A help topic the guide was sent is gone. Ask the guide for an '
          'alias from the old id to the new one first:\n${removed.join('\n')}',
    );
    final added = topics.where((t) => !pinned.contains(t)).toList();
    expect(
      added,
      isEmpty,
      reason:
          'New help topics: regenerate the snapshot with HELP_TOPICS_UPDATE=1 '
          'and send the guide the export:\n${added.join('\n')}',
    );
  });
}

/// One page a route can show: its pattern, the values its value parameters
/// can take, and the topic.
class _Screen {
  _Screen(this.pattern, this.params, this.query)
    : topic = topicForRoute(pattern, pathParameters: params, query: query);

  final String pattern;
  final Map<String, String> params;
  final Map<String, String> query;
  final String topic;
}

/// Every route that draws a page, with each `:tab(a|b)` alternative and each
/// report spelled out.
Iterable<_Screen> _screens(List<RouteBase> routes, String parent) sync* {
  for (final route in routes) {
    if (route is GoRoute) {
      final path = route.path.startsWith('/')
          ? route.path
          : parent.endsWith('/')
          ? '$parent${route.path}'
          : '$parent/${route.path}';
      final draws = route.builder != null || route.pageBuilder != null;
      if (draws) {
        for (final params in _expand(path)) {
          yield _Screen(path, params, const {});
          if (path == '/tasks') {
            for (final view in kHelpTasksViews) {
              yield _Screen('/tasks', const {}, {'view': view});
            }
          }
        }
      }
      yield* _screens(route.routes, path);
    } else if (route is ShellRouteBase) {
      yield* _screens(route.routes, parent);
    }
  }
}

final _valueParam = RegExp(r':(tab|report)(\(([^)]*)\))?');

/// Every set of value-parameter values [path] can match.
List<Map<String, String>> _expand(String path) {
  final match = _valueParam.firstMatch(path);
  if (match == null) return [const {}];
  final name = match.group(1)!;
  final values = name == 'report'
      ? kReportDefinitions.map((d) => d.identifier).toList()
      : (match.group(3) ?? '').split('|').where((v) => v.isNotEmpty).toList();
  return [
    for (final v in values) {name: v},
  ];
}

/// The leading tabs (Comments, Activity) the record screen at [root] builds.
Set<String> _hasLeadingTabs(String root) => {
  for (final path in _recordTabSources[root]!)
    ..._tabIdsIn(File(path).readAsStringSync()),
}.intersection(kHelpLeadingRecordTabs.toSet());

/// `settings.<slug>[.<tab>].<key>` for every field the settings search knows.
Iterable<String> _settingsFieldTopics() sync* {
  for (final entry in kSettingsSearchCatalog.entries) {
    for (final tab in entry.value) {
      for (final key in tab.keys) {
        yield helpTopicJoin([
          'settings',
          helpTopicSegment(entry.key),
          for (final p in tab.path.split('/')) helpTopicSegment(p),
          helpTopicSegment(key),
        ]);
      }
    }
  }
}

Iterable<String> _allTopics(List<_Screen> screens) => {
  for (final s in screens) s.topic,
  for (final entry in kHelpRecordTabs.entries)
    for (final tab in [
      ...kHelpLeadingRecordTabs.where(_hasLeadingTabs(entry.key).contains),
      // The first is the landing tab, which sends the bare view.
      ...entry.value.skip(1),
    ])
      helpTopicForRoute('${entry.key}/:id', tab: tab),
  ..._settingsFieldTopics(),
  for (final d in HelpDialogs.all) ...d.exportedTopics(),
};

/// The files that build each record screen's tab strip.
const Map<String, List<String>> _recordTabSources = {
  '/clients': [
    'lib/ui/features/clients/widgets/detail/client_detail_tabs.dart',
  ],
  '/invoices': ['lib/ui/features/invoices/views/invoice_detail_screen.dart'],
  '/quotes': ['lib/ui/features/quotes/views/quote_detail_screen.dart'],
  '/credits': ['lib/ui/features/credits/views/credit_detail_screen.dart'],
  '/purchase_orders': [
    'lib/ui/features/purchase_orders/views/purchase_order_detail_screen.dart',
  ],
  '/recurring_invoices': [
    'lib/ui/features/recurring_invoices/views/recurring_invoice_detail_screen.dart',
  ],
  '/payments': ['lib/ui/features/payments/views/payment_detail_screen.dart'],
  '/expenses': ['lib/ui/features/expenses/views/expense_detail_screen.dart'],
  '/recurring_expenses': [
    'lib/ui/features/recurring_expenses/views/recurring_expense_detail_screen.dart',
  ],
  '/tasks': ['lib/ui/features/tasks/views/task_detail_screen.dart'],
  '/projects': [
    'lib/ui/features/projects/widgets/detail/project_detail_tabs.dart',
  ],
  '/vendors': ['lib/ui/features/vendors/views/vendor_detail_screen.dart'],
  '/products': ['lib/ui/features/products/views/product_detail_screen.dart'],
  '/settings/bank_accounts': [
    'lib/ui/features/bank_accounts/views/bank_account_detail_screen.dart',
  ],
  '/settings/group_settings': [
    'lib/ui/features/group_settings/group_settings_detail_screen.dart',
  ],
};

/// The tab ids a detail screen's source builds: `id: DetailTabIds.x`, its own
/// `_k…TabId` constants, and the shared Documents and History builders.
Set<String> _tabIdsIn(String source) {
  String snake(String camel) =>
      camel.replaceAllMapped(RegExp('[A-Z]'), (m) => '_${m[0]!.toLowerCase()}');
  final ids = <String>{
    for (final m in RegExp(r'id: DetailTabIds\.(\w+)').allMatches(source))
      snake(m.group(1)!),
  };
  final privateIds = {
    for (final m in RegExp(
      r"const String (_k\w+TabId) = '(\w+)';",
    ).allMatches(source))
      m.group(1)!: m.group(2)!,
  };
  for (final m in RegExp(r'id: (_k\w+TabId)').allMatches(source)) {
    final id = privateIds[m.group(1)];
    if (id != null) ids.add(id);
  }
  if (RegExp(r'build(Standard|Billing)DocumentsTab\(').hasMatch(source)) {
    ids.add('documents');
  }
  if (source.contains('buildDocumentHistoryTab(')) ids.add('history');
  return ids;
}
