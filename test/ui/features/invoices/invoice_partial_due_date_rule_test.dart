import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/invoice_repository.dart';
import 'package:admin/data/repositories/settings_repository.dart';
import 'package:admin/data/services/invoices_api.dart';
import 'package:admin/domain/validation/server_save_rules.dart';
import 'package:admin/ui/features/invoices/view_models/invoice_edit_view_model.dart';

class _FakeInvoicesApi implements InvoicesApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// `due_date` is `required_if` a partial due date is set, but
/// `UpdateInvoiceRequest::prepareForValidation` fills a blank one from the
/// client's payment terms when the stored invoice has none either — so only
/// clearing a due date the invoice HAS is refused (docs/form-fields.md § A
/// save the server would refuse is refused on the device).
void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() async => db.close());

  InvoiceEditViewModel vm(Date? storedDueDate) => InvoiceEditViewModel(
    repo: InvoiceRepository(
      db: db,
      api: _FakeInvoicesApi(),
      settings: SettingsRepository(db: db),
    ),
    companyId: 'co',
    clientRequiredMessage: '',
    crossClientLineItemsMessage: '',
    partialInvalidMessage: '',
    existing: emptyInvoice().copyWith(
      id: 'i1',
      partial: Decimal.parse('10'),
      partialDueDate: const Date(2026, 1, 5),
      dueDate: storedDueDate,
    ),
  );

  test('stored and sent due dates both blank: the server fills it', () {
    expect(vm(null).serverRuleErrors(), isNot(contains('due_date')));
  });

  test('clearing the due date the invoice has is refused', () {
    final m = vm(const Date(2026, 2, 1));
    m.updateDraft(m.draft.copyWith(dueDate: null));
    expect(m.serverRuleErrors()['due_date'], SaveRuleError.required);
  });
}
