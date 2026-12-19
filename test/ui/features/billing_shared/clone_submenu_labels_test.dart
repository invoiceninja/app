import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/api/credit_api_model.dart';
import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/models/api/purchase_order_api_model.dart';
import 'package:admin/data/models/api/quote_api_model.dart';
import 'package:admin/data/models/api/recurring_invoice_api_model.dart';
import 'package:admin/data/models/domain/credit.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/domain/purchase_order.dart';
import 'package:admin/data/models/domain/quote.dart';
import 'package:admin/data/models/domain/recurring_invoice.dart';
import 'package:admin/ui/core/detail/entity_detail_actions_row.dart';
import 'package:admin/ui/features/credits/widgets/credit_actions.dart';
import 'package:admin/ui/features/invoices/widgets/invoice_actions.dart';
import 'package:admin/ui/features/purchase_orders/widgets/purchase_order_actions.dart';
import 'package:admin/ui/features/quotes/widgets/quote_actions.dart';
import 'package:admin/ui/features/recurring_invoices/widgets/recurring_invoice_actions.dart';

import '../shell/_shell_test_helpers.dart';

/// The five billing documents' Clone submenus read alike: "Clone to" and a type
/// for every child, the document's own type included. An invoice's read
/// "Clone To Invoice" (`clone_invoice`) above "Clone to Quote" (the user
/// guide's shots, 2026-12-18); React's Clone To dialog lists every type the
/// same way.
void main() {
  Future<List<String>> cloneLabels(
    WidgetTester tester,
    List<EntityActionItem<Object?>> Function(BuildContext context) itemsFor,
  ) async {
    final fixture = await buildFixture(
      companies: [
        FakeCompany(id: 'co1', name: 'Co', isOwner: true, isAdmin: true),
      ],
    );
    addTearDown(fixture.dispose);
    late List<EntityActionItem<Object?>> items;
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        Builder(
          builder: (context) {
            items = itemsFor(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    final group = items.singleWhere(
      (i) => i.label == 'Clone' && i.children != null,
    );
    return [for (final c in group.children!) c.label];
  }

  final cases =
      <
        String,
        (String, List<EntityActionItem<Object?>> Function(BuildContext))
      >{
        'invoice': (
          'Clone to Invoice',
          (c) => InvoiceActions.itemsFor(
            c,
            Invoice.fromApi(const InvoiceApi(id: 'i1', statusId: '1')),
            (_) {},
          ),
        ),
        'quote': (
          'Clone to Quote',
          (c) => QuoteActions.itemsFor(
            c,
            Quote.fromApi(const QuoteApi(id: 'q1', statusId: '1')),
            (_) {},
          ),
        ),
        'credit': (
          'Clone to Credit',
          (c) => CreditActions.itemsFor(
            c,
            Credit.fromApi(const CreditApi(id: 'c1', statusId: '1')),
            (_) {},
          ),
        ),
        'purchase order': (
          'Clone to Purchase Order',
          (c) => PurchaseOrderActions.itemsFor(
            c,
            PurchaseOrder.fromApi(
              const PurchaseOrderApi(id: 'p1', statusId: '1'),
            ),
            (_) {},
          ),
        ),
        'recurring invoice': (
          'Clone to Recurring',
          (c) => RecurringInvoiceActions.itemsFor(
            c,
            RecurringInvoice.fromApi(
              const RecurringInvoiceApi(id: 'r1', statusId: '1'),
            ),
            (_) {},
          ),
        ),
      };

  for (final MapEntry(key: name, value: (own, itemsFor)) in cases.entries) {
    testWidgets('a $name\'s Clone submenu reads "Clone to …" throughout', (
      tester,
    ) async {
      final labels = await cloneLabels(tester, itemsFor);
      expect(labels.first, own);
      expect(labels.length, greaterThan(1));
      for (final label in labels) {
        expect(label, startsWith('Clone to '), reason: labels.join(' / '));
      }
    });
  }

  // The guide's phone run, December 2026: an invoice's `⋮` read "Clone to PO"
  // right above "Convert to Purchase Order". React names the type "Purchase
  // Order" in both its Clone To and Convert dialogs.
  testWidgets('an invoice names a purchase order alike in Clone and Convert', (
    tester,
  ) async {
    final fixture = await buildFixture(
      companies: [
        FakeCompany(id: 'co1', name: 'Co', isOwner: true, isAdmin: true),
      ],
    );
    addTearDown(fixture.dispose);
    late List<EntityActionItem<InvoiceAction>> items;
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        Builder(
          builder: (context) {
            items = InvoiceActions.itemsFor(
              context,
              Invoice.fromApi(const InvoiceApi(id: 'i1', statusId: '1')),
              (_) {},
            );
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    final clone = items
        .expand((i) => i.children ?? const <EntityActionItem<InvoiceAction>>[])
        .singleWhere((i) => i.kind == InvoiceAction.cloneToPurchaseOrder);
    final convert = items.singleWhere(
      (i) => i.kind == InvoiceAction.convertToPurchaseOrder,
    );
    expect(clone.label, 'Clone to Purchase Order');
    expect(convert.label, 'Convert to Purchase Order');
  });
}
