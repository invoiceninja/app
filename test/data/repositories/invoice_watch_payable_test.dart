import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/repositories/invoice_repository.dart';
import 'package:admin/data/repositories/settings_repository.dart';
import 'package:admin/data/services/invoices_api.dart';

/// The payment form's invoice picker (`InvoiceRepository.watchPayable`): its
/// row limit counts only invoices a payment can be applied to.
class _NoApi implements InvoicesApi {
  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw StateError('unexpected API call: ${invocation.memberName}');
}

InvoiceApi _inv(
  String id, {
  required String date,
  String status = '2',
  String amount = '100',
  String balance = '100',
}) => InvoiceApi(
  id: id,
  number: id,
  clientId: 'c1',
  statusId: status,
  amount: amount,
  balance: balance,
  date: date,
  updatedAt: 1700000000,
);

void main() {
  late AppDatabase db;
  late InvoiceRepository repo;
  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = InvoiceRepository(
      db: db,
      api: _NoApi(),
      settings: SettingsRepository(db: db),
    );
  });
  tearDown(() => db.close());

  test('an invoice with nothing owed takes no place in the limit', () async {
    await repo.applyRefreshDelta(
      companyId: 'co',
      bundle: [
        // Newer, but nothing to pay: a sent invoice with a zero balance and
        // an empty draft.
        _inv('zero', date: '2026-03-03', balance: '0'),
        _inv('empty', date: '2026-03-02', status: '1', amount: '0'),
        _inv('owing', date: '2026-01-01', balance: '40'),
        _inv('draft', date: '2026-01-02', status: '1', balance: '0'),
      ],
    );
    final payable = await repo
        .watchPayable(companyId: 'co', clientId: 'c1', limit: 2)
        .first;
    expect(payable.map((i) => i.id), ['draft', 'owing']);
  });

  test('nor does one created offline', () async {
    await repo.applyRefreshDelta(
      companyId: 'co',
      bundle: [
        _inv('tmp_new', date: '2026-03-03'),
        _inv('owing', date: '2026-01-01'),
      ],
    );
    final payable = await repo
        .watchPayable(companyId: 'co', clientId: 'c1', limit: 1)
        .first;
    expect(payable.map((i) => i.id), ['owing']);
  });
}
