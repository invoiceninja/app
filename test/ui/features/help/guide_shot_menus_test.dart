import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/guide_shot_flags.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/repositories/user_settings_repository.dart';
import 'package:admin/domain/columns/column_definition.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/ui/core/list/generic_list_view_model.dart';
import 'package:admin/ui/core/detail/entity_detail_actions_row.dart';
import 'package:admin/ui/core/guide_keys.dart';
import 'package:admin/ui/features/help/guide_shot_hooks.dart';

import '../../../_localization_helper.dart';
import 'guide_shot_test_support.dart';

enum _Action { edit, viewPdf, copyLink, archive }

/// `openMenu(key)`, `openSearch(text)` and `selectRows(entity, ids)` the way
/// the capture tool calls them.
void main() {
  setUp(() => GuideShotFlags.debugEnabled = true);
  tearDown(() => GuideShotFlags.debugEnabled = false);

  for (final width in const [1400.0, 400.0]) {
    testWidgets('a record\'s actions menu opens by its key at $width px', (
      tester,
    ) async {
      await _pump(tester, width: width);
      expect(find.text('Archive'), findsNothing);
      final result = await drive(
        tester,
        GuideShotHooks.run('openMenu', {'key': 'record_actions'}),
      );
      await tester.pumpAndSettle();
      expect((result! as Map)['ok'], isTrue);
      expect((result as Map)['via'], 'menu');
      expect(find.text('Archive'), findsOneWidget);

      // Closed again without choosing anything.
      await drive(tester, GuideShotHooks.run('dismiss', {}));
      await tester.pumpAndSettle();
      expect(find.text('Archive'), findsNothing);
    });
  }

  testWidgets('a keyed control with no menu is tapped once', (tester) async {
    var taps = 0;
    await _pump(
      tester,
      extra: TextButton(
        key: const ValueKey(GuideKeys.companyMenu),
        onPressed: () => taps++,
        child: const Text('Oakridge Electrical'),
      ),
    );
    final result = await drive(
      tester,
      GuideShotHooks.run('openMenu', {'key': GuideKeys.companyMenu}),
    );
    expect(result, {'ok': true, 'via': 'tap'});
    expect(taps, 1);
    expect(
      await drive(tester, GuideShotHooks.run('openMenu', {'key': 'nothing'})),
      {'ok': false, 'why': 'no guide.nothing on screen'},
    );
  });

  testWidgets('search: the palette field is typed into, and nothing is '
      'submitted', (tester) async {
    final typed = <String>[];
    var submitted = false;
    await _pump(
      tester,
      extra: SizedBox(
        width: 300,
        child: TextField(
          key: const ValueKey(GuideKeys.searchField),
          onChanged: typed.add,
          onSubmitted: (_) => submitted = true,
        ),
      ),
    );
    final result = await drive(
      tester,
      GuideShotHooks.run('openSearch', {'text': 'Maple'}),
    );
    await tester.pumpAndSettle();
    expect(result, {'ok': true});
    expect(typed, ['Maple']);
    expect(find.text('Maple'), findsOneWidget);
    expect(submitted, isFalse);
  });

  testWidgets('rows are selected by id on the list on screen', (tester) async {
    late AppDatabase db;
    late _Vm vm;
    await tester.runAsync(() async {
      db = AppDatabase(NativeDatabase.memory());
      vm = _Vm(
        companyId: 'co',
        navStateDao: db.navStateDao,
        userSettings: UserSettingsRepository(db: db),
      );
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    addTearDown(() async {
      vm.dispose();
      await tester.runAsync(db.close);
    });
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ListenableBuilder(
          listenable: vm,
          builder: (_, _) => Text('${vm.countSelected} selected'),
        ),
      ),
    );
    vm.toggleSelected('c');
    final result = await drive(
      tester,
      GuideShotHooks.run('selectRows', {
        'entity': 'invoices',
        'ids': '["a","b","zz"]',
      }),
    );
    expect(result, {
      'ok': true,
      'selected': 3,
      'missing': ['zz'],
    });
    expect(vm.isSelected('a') && vm.isSelected('b'), isTrue);
    expect(vm.isSelected('c'), isFalse, reason: 'the selection is replaced');
    expect(find.text('3 selected'), findsOneWidget);
    expect(
      (await drive(
            tester,
            GuideShotHooks.run('selectRows', {'entity': 'clients', 'ids': 'a'}),
          )
          as Map)['ok'],
      isFalse,
    );
  });

  test('the keys are stable strings, each once', () {
    expect(GuideKeys.all.toSet(), hasLength(GuideKeys.all.length));
    expect(GuideKeys.all, contains('guide.record_actions'));
  });
}

Future<void> _pump(
  WidgetTester tester, {
  double width = 1400,
  Widget? extra,
}) async {
  await tester.binding.setSurfaceSize(Size(width, 800));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final navigatorKey = GlobalKey<NavigatorState>();
  EntityActionItem<_Action> item(_Action kind, String label) =>
      EntityActionItem<_Action>(
        kind: kind,
        icon: Icons.circle,
        label: label,
        enabled: true,
        isPrimary: kind == _Action.edit,
        isEdit: kind == _Action.edit,
        onTap: () {},
      );
  final router = GoRouter(
    navigatorKey: navigatorKey,
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => Scaffold(
          body: Column(
            children: [
              SizedBox(
                width: width,
                child: EntityDetailActionsRow<_Action>(
                  items: [
                    item(_Action.edit, 'Edit'),
                    item(_Action.viewPdf, 'View PDF'),
                    item(_Action.copyLink, 'Copy Link'),
                    for (var i = 0; i < 6; i++)
                      EntityActionItem<_Action>(
                        kind: _Action.copyLink,
                        icon: Icons.circle,
                        label: 'Other $i',
                        enabled: true,
                        onTap: () {},
                      ),
                    item(_Action.archive, 'Archive'),
                  ],
                ),
              ),
              ?extra,
            ],
          ),
        ),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    Provider<Services>.value(
      value: _NoServices(),
      child: MaterialApp.router(
        theme: buildInTheme(InTheme.lightSand),
        routerConfig: router,
        localizationsDelegates: kTestLocalizationsDelegates,
      ),
    ),
  );
  await tester.pumpAndSettle();
  GuideShotHooks.bind(
    router: router,
    services: _NoServices(),
    contextOf: () => navigatorKey.currentContext,
  );
}

class _NoServices implements Services {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('touched ${invocation.memberName}');
}

class _Row {
  const _Row(this.id);
  final String id;
}

class _Vm extends GenericListViewModel<_Row> {
  _Vm({
    required super.companyId,
    required super.navStateDao,
    required super.userSettings,
  });

  @override
  EntityType get entityType => EntityType.invoice;
  @override
  List<ColumnDefinition<_Row>> get allColumns => [
    ColumnDefinition<_Row>(
      id: 'name',
      labelKey: 'name',
      cellBuilder: (r, _) => Text(r.id),
    ),
  ];
  @override
  List<String> get defaultColumnIds => const ['name'];
  @override
  String get defaultSortField => 'name';
  @override
  bool isValidColumnId(String field) => field == 'name';
  @override
  String idOf(_Row item) => item.id;
  @override
  bool isArchived(_Row item) => false;
  @override
  bool isDeleted(_Row item) => false;
  @override
  Stream<List<_Row>> watchPage() =>
      Stream.value(const [_Row('a'), _Row('b'), _Row('c')]);
  @override
  Future<bool> fetchPage({
    required int page,
    required String? search,
    required Set<EntityState> states,
    required Map<String, Set<String>> extraFilters,
    required bool ignoreCursor,
  }) async => false;
  @override
  Future<void> refreshAll() async {}
  @override
  Iterable<BulkAction<_Row>> get bulkActions => const [];
}
