import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/design_api_model.dart';
import 'package:admin/data/models/gallery/gallery_models.dart';
import 'package:admin/data/repositories/design_repository.dart';
import 'package:admin/data/repositories/gallery_import_repository.dart';
import 'package:admin/data/services/designs_api.dart';
import 'package:admin/domain/design_picker_options.dart';
import 'package:admin/ui/features/gallery/view_models/gallery_add_view_model.dart';

/// `GET /api/v1/designs/{id}` for the designs the import just created, as the
/// server's `DesignTransformer` sends them.
class _DesignsApi implements DesignsApi {
  final List<String> asked = [];

  static final Map<String, Map<String, Object?>> _server = {
    'Wpmbk5ezJn': {
      'id': 'Wpmbk5ezJn',
      'name': 'Color statement',
      'is_custom': true,
      'is_template': true,
      'entities': 'client',
      'is_active': true,
      'is_deleted': false,
      'updated_at': 1765400000,
      'design': {
        'includes': '<style>table{width:100%}</style>',
        'header': '',
        'body': '<ninja><table></table></ninja>',
        'footer': '',
      },
    },
    'VolejRejNm': {
      'id': 'VolejRejNm',
      'name': 'Ledger',
      'is_custom': true,
      'is_template': false,
      'entities': '',
      'is_active': true,
      'is_deleted': false,
      'updated_at': 1765400000,
      'design': {
        'includes': '<style>body{margin:0}</style>',
        'header': '<div id="header"></div>',
        'body': '<div id="body"></div>',
        'footer': '<div id="footer"></div>',
      },
    },
  };

  @override
  Future<DesignItemApi> get(String id) async {
    asked.add(id);
    return DesignItemApi.fromJson({'data': _server[id]!});
  }

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Repo implements GalleryImportRepository {
  @override
  Future<GalleryImportOutcome> add(String id) async =>
      const GalleryImportAdded([
        GalleryImportItemResult(
          id: 'em4',
          added: false,
          code: 'not_a_design',
          message: 'Calm is an email or client portal style.',
        ),
        GalleryImportItemResult(
          id: 'ledger',
          added: true,
          kind: 'design',
          designId: 'VolejRejNm',
          name: 'Ledger',
        ),
        GalleryImportItemResult(
          id: 'ts2',
          added: true,
          kind: 'template',
          designId: 'Wpmbk5ezJn',
          name: 'Color statement',
        ),
      ]);
}

GalleryItem _item(String id, GalleryKind kind, String name) => GalleryItem(
  id: id,
  version: 3,
  kind: kind,
  name: name,
  url: 'https://x/$id',
  creator: const GalleryCreator(name: 'Invoice Ninja', official: true),
);

void main() {
  late AppDatabase db;
  late _DesignsApi api;
  late DesignRepository designs;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    api = _DesignsApi();
    designs = DesignRepository(db: db, api: api);
  });

  tearDown(() async => db.close());

  test('after adding, the new designs are fetched into the local store and '
      'the pickers list them', () async {
    final vm = GalleryAddViewModel(
      items: [
        _item('ledger', GalleryKind.design, 'Ledger'),
        _item('em4', GalleryKind.emailStyle, 'Calm'),
        _item('ts2', GalleryKind.template, 'Color statement'),
      ],
      set: const GallerySet(
        id: 's-nordic',
        name: 'Nordic',
        url: 'https://x/s-nordic',
        creator: GalleryCreator(name: 'Invoice Ninja'),
      ),
      repository: _Repo(),
      fetchDesigns: (ids) => designs.refreshByIds(companyId: 'co', ids: ids),
    );
    addTearDown(vm.dispose);

    expect(await designs.watchAll(companyId: 'co').first, isEmpty);
    await vm.add();
    await vm.designsFetched;

    expect(api.asked, unorderedEquals(['VolejRejNm', 'Wpmbk5ezJn']));
    final local = await designs.watchAll(companyId: 'co').first;
    expect(
      local.map((d) => d.name),
      unorderedEquals(['Ledger', 'Color statement']),
    );

    List<String> names(DesignPickerUse use) => [
      for (final o in designPickerOptions(use: use, designs: local)) o.name,
    ];
    expect(names(DesignPickerUse.invoice), contains('Ledger'));
    expect(names(DesignPickerUse.statement), contains('Color statement'));
    expect(
      names(DesignPickerUse.invoice),
      isNot(contains('Color statement')),
      reason: 'a statement template is offered only where it works',
    );
  });

  test('a failed fetch is left to the next refresh', () async {
    final vm = GalleryAddViewModel(
      items: [_item('ts2', GalleryKind.template, 'Color statement')],
      repository: _Repo(),
      fetchDesigns: (_) async => throw Exception('offline'),
    );
    addTearDown(vm.dispose);
    await vm.add();
    await vm.designsFetched;
    expect(vm.step, GalleryAddStep.added);
  });
}
