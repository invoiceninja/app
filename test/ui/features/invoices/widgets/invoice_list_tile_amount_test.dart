import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/domain/invoice_status.dart';
import 'package:admin/ui/features/invoices/view_models/invoice_edit_view_model.dart';
import 'package:admin/ui/features/invoices/widgets/invoice_list_tile.dart';

import '../../shell/_shell_test_helpers.dart';

/// A paid invoice's phone row read `£0.00` — its balance — next to the Paid
/// pill, which looked like an error on a £1,296 invoice. v1 showed the amount
/// once the balance was 0 (admin-portal `invoice_list_item.dart`:
/// `invoice.balance != 0 ? invoice.balance : invoice.amount`).
Invoice _invoice(InvoiceStatus status, String amount, String balance) =>
    emptyInvoice().copyWith(
      id: 'inv1',
      number: '0012',
      statusId: status,
      amount: Decimal.parse(amount),
      balance: Decimal.parse(balance),
    );

void main() {
  group('listRowAmount', () {
    test('a paid invoice shows its amount, not the zero balance', () {
      expect(
        _invoice(InvoiceStatus.paid, '1296', '0').listRowAmount,
        Decimal.parse('1296'),
      );
    });

    test('a partly paid invoice shows what is still owed', () {
      expect(
        _invoice(InvoiceStatus.partial, '1296', '500').listRowAmount,
        Decimal.parse('500'),
      );
    });

    test('a draft shows its amount (the server keeps its balance at 0)', () {
      expect(
        _invoice(InvoiceStatus.draft, '80', '0').listRowAmount,
        Decimal.parse('80'),
      );
    });

    test('a cancelled invoice shows its amount, as in v1', () {
      expect(
        _invoice(InvoiceStatus.cancelled, '80', '0').listRowAmount,
        Decimal.parse('80'),
      );
    });

    test('payment pickers still see nothing left on a paid invoice', () {
      expect(
        _invoice(InvoiceStatus.paid, '1296', '0').balanceOrAmount,
        Decimal.zero,
      );
    });
  });

  testWidgets('the narrow row of a paid invoice shows its amount', (
    tester,
  ) async {
    final fixture = await buildFixture(
      companies: [const FakeCompany(id: 'co1', name: 'Co')],
    );
    addTearDown(fixture.dispose);

    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        InvoiceListTile(
          invoice: _invoice(InvoiceStatus.paid, '1296', '0'),
          columns: const [],
          wide: false,
          onTap: () {},
        ),
      ),
    );
    // A single pump, never `pumpAndSettle` — the fixture keeps timers pending.
    await tester.pump();

    // Digits only: the separators are the formatter's, not this test's.
    final figures = [
      for (final t in tester.widgetList<Text>(find.byType(Text)))
        (t.data ?? '').replaceAll(RegExp(r'[^0-9]'), ''),
    ];
    expect(figures, contains('129600'), reason: '$figures');
    expect(figures, isNot(contains('000')), reason: 'never 0.00');
  });
}
