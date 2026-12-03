import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/gallery/gallery_models.dart';
import 'package:admin/data/repositories/gallery_import_repository.dart';
import 'package:admin/domain/gallery/gallery_add.dart';
import 'package:admin/ui/features/gallery/view_models/gallery_add_view_model.dart';

GalleryItem _item(
  String id, {
  GalleryKind kind = GalleryKind.template,
  List<String> worksFor = const ['statement'],
  String minVersion = '5.14.0',
}) => GalleryItem(
  id: id,
  version: 1,
  kind: kind,
  name: 'Item $id',
  url: 'https://x/templates/$id/x',
  creator: const GalleryCreator(name: 'Invoice Ninja', official: true),
  worksFor: worksFor,
  minVersion: minVersion,
);

FakeGalleryImportRepository _fake({
  bool planAllows = true,
  String serverVersion = '5.15.0',
  Set<String> rejectIds = const {},
  Map<GalleryUseTarget, int> overriddenBelow = const {},
}) => FakeGalleryImportRepository(
  planAllows: planAllows,
  serverVersion: serverVersion,
  rejectIds: rejectIds,
  overriddenBelow: overriddenBelow,
  latency: Duration.zero,
  currentValuesOf: (level) async => {
    GalleryUseTarget.statement: level is GalleryCompanyLevel
        ? 'Plain'
        : 'Plain\u0000company',
  },
);

GalleryAddViewModel _vm(
  List<GalleryItem> items,
  FakeGalleryImportRepository repo, {
  bool canAdd = true,
  String? setId,
}) {
  items.forEach(repo.knowItem);
  return GalleryAddViewModel(
    items: items,
    repository: repo,
    canAdd: canAdd,
    setId: setId,
    setName: setId == null ? null : 'Studio',
    serverVersion: repo.serverVersion,
  );
}

void main() {
  test('opens on the main purpose, with what it uses now', () async {
    final repo = _fake();
    final vm = _vm([_item('ts2')], repo);
    await vm.load();
    expect(vm.phase, GalleryAddPhase.ready);
    expect(vm.useForOf('ts2'), {GalleryUseTarget.statement});
    expect(
      vm.infoOf('ts2')!.currentValues[GalleryUseTarget.statement],
      'Plain',
    );
    expect(vm.canSubmit, isTrue);
  });

  test('a design for every document opens on invoices only, and offers to '
      'restyle documents', () async {
    final vm = _vm([
      _item(
        'ledger',
        kind: GalleryKind.design,
        worksFor: ['invoice', 'quote', 'credit', 'purchase_order'],
      ),
    ], _fake());
    await vm.load();
    expect(vm.useForOf('ledger'), {GalleryUseTarget.invoice});
    expect(vm.offersRestyle, isTrue);
  });

  test(
    'a group or client level drops purchase orders (company-wide only)',
    () async {
      final item = _item(
        'ledger',
        kind: GalleryKind.design,
        worksFor: ['invoice', 'purchase_order'],
      );
      final vm = _vm([item], _fake());
      await vm.load();
      vm.toggleTarget('ledger', GalleryUseTarget.purchaseOrder, true);
      vm.setLevel(const GalleryClientLevel('c1', 'Harlow'));
      await Future<void>.delayed(Duration.zero);
      expect(vm.targetsOf(item), [GalleryUseTarget.invoice]);
      expect(vm.useForOf('ledger'), {GalleryUseTarget.invoice});
      expect(
        vm.infoOf('ledger')!.currentValues[GalleryUseTarget.statement],
        'Plain\u0000company',
      );
    },
  );

  test('blocking states replace Add', () async {
    final denied = _vm([_item('ts2')], _fake(), canAdd: false);
    await denied.load();
    expect(denied.block, GalleryAddBlock.noPermission);
    expect(denied.canSubmit, isFalse);

    final free = _vm([_item('ts2')], _fake(planAllows: false));
    await free.load();
    expect(free.block, GalleryAddBlock.proRequired);

    final old = _vm([
      _item('ts9', minVersion: '5.16.0'),
    ], _fake(serverVersion: '5.15.2'));
    await old.load();
    expect(old.block, GalleryAddBlock.needsNewerServer);
    expect(old.requiredVersion, '5.16');
  });

  test('added, then Undo', () async {
    final repo = _fake();
    final vm = _vm([_item('ts2')], repo);
    await vm.load();
    await vm.submit();
    expect(vm.phase, GalleryAddPhase.done);
    expect(vm.added.single.id, 'ts2');
    final request = repo.requests.single.toJson();
    expect(request['ids'], ['ts2']);
    expect(request['use_for'], {
      'ts2': ['statement'],
    });
    expect(request['level'], 'company');
    expect(request.containsKey('set_id'), isFalse);
    await vm.undo();
    expect(vm.undone, isTrue);
    expect(repo.undone, hasLength(1));
    expect(repo.addedItems, isEmpty);
  });

  test('already added: says when, and can add another copy', () async {
    final repo = _fake()
      ..markAdded(
        'ts2',
        GalleryAlreadyAdded(addedAt: DateTime.utc(2027, 3, 12), version: 3),
      );
    final vm = _vm([_item('ts2')], repo);
    await vm.load();
    expect(vm.alreadyAdded?.version, 3);
    expect(vm.canSubmit, isFalse);
    vm.addAnotherCopy();
    expect(vm.alreadyAdded, isNull);
    expect(vm.canSubmit, isTrue);
  });

  test(
    'a set: every item ticked; the server may add some and not others',
    () async {
      final repo = _fake(rejectIds: {'bad'});
      final vm = _vm(
        [
          _item('ts2'),
          _item('calm', kind: GalleryKind.emailStyle, worksFor: ['email']),
          _item('bad'),
        ],
        repo,
        setId: 's-studio',
      );
      await vm.load();
      expect(vm.chosen.map((i) => i.id), ['ts2', 'calm', 'bad']);
      await vm.submit();
      expect(repo.requests.single.toJson()['set_id'], 's-studio');
      expect(vm.added.map((r) => r.id), ['ts2', 'calm']);
      expect(vm.notAdded.single.errorCode, 'rejected');
    },
  );

  test('a portal style for a group needs the sign-in tick first', () async {
    final vm = _vm([
      _item('airy', kind: GalleryKind.portalStyle, worksFor: ['portal']),
    ], _fake());
    await vm.load();
    expect(vm.needsPortalAck, isFalse);
    vm.setLevel(const GalleryGroupLevel('g1', 'Retail'));
    await Future<void>.delayed(Duration.zero);
    expect(vm.needsPortalAck, isTrue);
    expect(vm.canSubmit, isFalse);
    vm.setPortalAck(true);
    expect(vm.canSubmit, isTrue);
  });

  test(
    'clients with their own value are counted, and can be changed too',
    () async {
      final repo = _fake(overriddenBelow: {GalleryUseTarget.statement: 3});
      final vm = _vm([_item('ts2')], repo);
      await vm.load();
      expect(vm.overridesBelow, 3);
      vm.setChangeOverrides(true);
      await vm.submit();
      expect(repo.requests.single.toJson()['change_overrides'], isTrue);
    },
  );

  test('Attach PDF rides the request as a setting', () async {
    final repo = _fake();
    final vm = _vm([
      _item('tp6', worksFor: ['payment_receipt']),
    ], repo);
    await vm.load();
    vm.setTurnOnAttachPdf(true);
    await vm.submit();
    expect(repo.requests.single.toJson()['settings'], {
      'pdf_email_attachment': true,
    });
  });

  test('a report offers no Use it for: it is found where it runs', () async {
    final vm = _vm([
      _item('rpsales', worksFor: ['report']),
    ], _fake());
    await vm.load();
    expect(vm.targetsOf(vm.items.single), isEmpty);
    expect(vm.useForOf('rpsales'), isEmpty);
    expect(vm.canSubmit, isTrue);
  });

  test('A group without a group named is no level to add to', () async {
    final vm = _vm([_item('ts2')], _fake());
    await vm.load();
    vm.setLevel(const GalleryGroupLevel('', ''));
    expect(vm.levelChosen, isFalse);
    expect(vm.canSubmit, isFalse);
    vm.setLevel(const GalleryGroupLevel('g1', 'Retail'));
    await Future<void>.delayed(Duration.zero);
    expect(vm.canSubmit, isTrue);
  });

  test('a tick the dialog no longer shows is never sent', () async {
    final repo = _fake(overriddenBelow: {GalleryUseTarget.paymentReceipt: 2});
    final vm = _vm([
      _item('tp6', worksFor: ['payment_receipt']),
    ], repo);
    await vm.load();
    vm.setTurnOnAttachPdf(true);
    vm.setChangeOverrides(true);
    vm.toggleTarget('tp6', GalleryUseTarget.paymentReceipt, false);
    expect(vm.offersAttachPdf, isFalse);
    expect(vm.offersChangeOverrides, isFalse);
    await vm.submit();
    final json = repo.requests.single.toJson();
    expect(json.containsKey('settings'), isFalse);
    expect(json['change_overrides'], isFalse);
  });

  test(
    'an Undo that fails partway is finished by a retry, never repeated',
    () async {
      final repo = _FlakyUndo();
      final vm = GalleryAddViewModel(
        items: [_item('a1'), _item('b2'), _item('c3')],
        repository: repo,
        canAdd: true,
        setId: 's-x',
        setName: 'X',
      );
      await vm.load();
      await vm.submit();
      expect(vm.added, hasLength(3));
      repo.failOn = 'imp_2';
      await vm.undo();
      expect(vm.undone, isFalse);
      expect(vm.added.map((r) => r.id), ['b2', 'c3']);
      repo.failOn = null;
      await vm.undo();
      expect(vm.undone, isTrue);
      expect(repo.undone, ['imp_1', 'imp_2', 'imp_3']);
    },
  );

  test('a failed Undo says so', () async {
    final repo = _FlakyUndo();
    final vm = GalleryAddViewModel(
      items: [_item('a1')],
      repository: repo,
      canAdd: true,
    );
    await vm.load();
    await vm.submit();
    repo.failOn = 'imp_1';
    await vm.undo();
    expect(vm.undoFailed, isTrue);
    expect(vm.canUndo, isTrue);
  });

  test("a new level's 'now' values are never the old level's", () async {
    final vm = _vm([_item('ts2')], _fake());
    await vm.load();
    expect(vm.currentValueOf('ts2', GalleryUseTarget.statement), 'Plain');
    vm.setLevel(const GalleryClientLevel('', ''));
    expect(vm.currentValueOf('ts2', GalleryUseTarget.statement), isNull);
  });
}

class _FlakyUndo extends FakeGalleryImportRepository {
  _FlakyUndo() : super(latency: Duration.zero);

  String? failOn;

  @override
  Future<void> undo(String importId) async {
    if (importId == failOn) throw const GalleryImportException('network');
    await super.undo(importId);
  }
}
