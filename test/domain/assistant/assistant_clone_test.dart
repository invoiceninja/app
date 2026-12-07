import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/assistant/assistant_clone.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';

/// An invoice as `invoices.show` returns it: paid, numbered, dated, with a
/// task line, an unpaid gateway fee and an expense line.
Map<String, Object?> _source({bool deleted = false}) => {
  'id': 'A1',
  'number': '0042',
  'client_id': 'C1',
  'status_id': '4',
  'amount': 230,
  'balance': 0,
  'paid_to_date': 230,
  'is_deleted': deleted,
  'date': '2026-11-01',
  'due_date': '2026-11-15',
  'partial': 50,
  'partial_due_date': '2026-11-08',
  'project_id': 'P1',
  'subscription_id': 'S1',
  'vendor_id': '',
  'auto_bill_enabled': true,
  'exchange_rate': 1.2,
  'e_invoice': {'Invoice': <String, Object?>{}},
  'backup': {'guid': 'g'},
  'documents': [
    {'id': 'D1'},
  ],
  'custom_surcharge_tax1': true,
  'public_notes': 'Thanks',
  'private_notes': 'Owner only',
  'terms': 'Net 14',
  'footer': '',
  'po_number': 'PO-9',
  'discount': 10,
  'is_amount_discount': false,
  'uses_inclusive_taxes': false,
  'tax_name1': 'VAT',
  'tax_rate1': 20,
  'tax_name2': '',
  'tax_rate2': 0,
  'custom_value1': 'Ref 7',
  'custom_surcharge1': 5,
  'design_id': 'Wpmbk5ezJn',
  'assigned_user_id': '',
  'line_items': [
    {
      'product_key': 'Consulting',
      'notes': 'October',
      'cost': 100,
      'product_cost': 60,
      'quantity': 2,
      'type_id': '2',
      'task_id': 'T1',
      'line_total': 200,
      'tax_amount': 40,
      '_id': 'x',
    },
    {'notes': 'Gateway fee', 'cost': 3, 'quantity': 1, 'type_id': '3'},
    {
      'notes': 'Hotel',
      'cost': 30,
      'quantity': 1,
      'type_id': '6',
      'expense_id': 'E1',
    },
  ],
  'invitations': [
    {'id': 'I1', 'key': 'k1', 'client_contact_id': 'K1', 'sent_date': 'x'},
    {'id': 'I2', 'key': 'k2', 'client_contact_id': 'K2'},
  ],
};

void main() {
  test('an optional line, which the invoice doesn\'t bill, isn\'t copied', () {
    final plan = planClone({
      'id': 'A',
      'client_id': 'C1',
      'amount': 80,
      'line_items': [
        {'notes': 'Hosting', 'cost': 80, 'quantity': 1, 'is_optional': false},
        {'notes': 'Extra', 'cost': 500, 'quantity': 1, 'is_optional': true},
      ],
    }, canCreateInvoice: true);
    expect(plan.lineCount, 1);
    expect(plan.data['line_items'], [
      {'notes': 'Hosting', 'cost': 80, 'quantity': 1},
    ]);
  });

  test('the copy carries the content, and none of the invoice\'s life', () {
    final data = assistantCloneData(_source());

    expect(data, {
      'client_id': 'C1',
      'line_items': [
        {
          'product_key': 'Consulting',
          'notes': 'October',
          'cost': 100,
          'quantity': 2,
          'type_id': '2',
          'product_cost': 60,
        },
        // The expense's line as a product line, its link gone.
        {'notes': 'Hotel', 'cost': 30, 'quantity': 1, 'type_id': '1'},
      ],
      'public_notes': 'Thanks',
      'private_notes': 'Owner only',
      'terms': 'Net 14',
      'po_number': 'PO-9',
      'discount': 10,
      'is_amount_discount': false,
      'uses_inclusive_taxes': false,
      'tax_name1': 'VAT',
      'tax_rate1': 20,
      'tax_rate2': 0,
      'custom_value1': 'Ref 7',
      'custom_surcharge1': 5,
      'design_id': 'Wpmbk5ezJn',
      // The same contacts, as new invitations.
      'invitations': [
        {'client_contact_id': 'K1'},
        {'client_contact_id': 'K2'},
      ],
    });
    // What the floor lets a copy send.
    expect(
      checkMcpFloor(
        McpCall(tool: 'invoices', operation: 'store', data: data),
        tool: 'clone_invoice',
      ),
      isNull,
    );
  });

  test('no invitations leaves the contacts to the server', () {
    final data = assistantCloneData({..._source(), 'invitations': const []});
    expect(data.containsKey('invitations'), isFalse);
  });

  test('a deleted invoice is not copied', () {
    final plan = planClone(_source(deleted: true), canCreateInvoice: true);
    expect(plan.skipReasonKey, 'assistant_skip_deleted');
  });

  test('nor by a user who may not create invoices', () {
    final plan = planClone(_source(), canCreateInvoice: false);
    expect(plan.skipReasonKey, 'assistant_no_create_permission');
  });

  test('the plan names the invoice and counts the lines the copy gets', () {
    final plan = planClone(_source(), canCreateInvoice: true);
    expect(plan.isSkipped, isFalse);
    expect(plan.source.number, '0042');
    expect(plan.source.amount, '230');
    expect(plan.lineCount, 2);
    expect(plan.callOn(null).operation, 'store');
    expect(plan.callOn(null).data, assistantCloneData(_source()));
  });

  test('a copy is the same only while the content it carries is', () {
    final a = planClone(_source(), canCreateInvoice: true);
    // Paid since: nothing the copy carries changed.
    final paid = planClone({
      ..._source(),
      'status_id': '1',
      'balance': 230,
    }, canCreateInvoice: true);
    final edited = planClone({
      ..._source(),
      'terms': 'Net 30',
    }, canCreateInvoice: true);
    expect(a.sameCopyAs(paid), isTrue);
    expect(a.sameCopyAs(edited), isFalse);
  });

  test('an invoice that is gone has nothing to copy', () {
    final plan = AssistantClonePlan.notFound('A1');
    expect(plan.skipReasonKey, 'assistant_skip_not_found');
    expect(plan.source.id, 'A1');
  });
}
