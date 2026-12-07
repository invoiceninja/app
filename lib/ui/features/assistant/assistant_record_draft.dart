import 'package:decimal/decimal.dart';

import 'package:admin/data/models/domain/vendor.dart';
import 'package:admin/data/models/domain/vendor_contact.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_card_spec.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_record.dart';
import 'package:admin/ui/features/clients/view_models/client_edit_view_model.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart';
import 'package:admin/ui/features/products/view_models/product_edit_view_model.dart';
import 'package:admin/ui/features/projects/view_models/project_edit_view_model.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart';

/// The draft a record's own form opens with (Edit in form): what its card
/// would save. Null for a document, whose card draws its draft.
Object? assistantRecordDraft(AssistantRecordPlan plan) {
  final data = plan.draft.data;
  String text(String path) => assistantFieldValue(data, path);
  Decimal number(String path) => Decimal.tryParse(text(path)) ?? Decimal.zero;
  bool flag(String path) => data[path] == true;

  switch (plan.doc) {
    case AssistantDoc.client:
      final base = emptyClient();
      return base.copyWith(
        name: text('name'),
        displayName: text('name'),
        vatNumber: text('vat_number'),
        address1: text('address1'),
        address2: text('address2'),
        city: text('city'),
        state: text('state'),
        postalCode: text('postal_code'),
        countryId: text('country_id'),
        currencyId: text('settings.currency_id'),
        paymentTerms: text('settings.payment_terms'),
        contacts: [
          base.contacts.single.copyWith(
            firstName: text('contacts.0.first_name'),
            lastName: text('contacts.0.last_name'),
            email: text('contacts.0.email'),
            phone: text('contacts.0.phone'),
          ),
        ],
      );
    case AssistantDoc.vendor:
      return emptyVendor().copyWith(
        name: text('name'),
        vatNumber: text('vat_number'),
        address1: text('address1'),
        address2: text('address2'),
        city: text('city'),
        state: text('state'),
        postalCode: text('postal_code'),
        countryId: text('country_id'),
        currencyId: text('currency_id'),
        contacts: [
          if (data['contacts'] != null)
            VendorContact(
              id: '',
              firstName: text('contacts.0.first_name'),
              lastName: text('contacts.0.last_name'),
              email: text('contacts.0.email'),
              phone: text('contacts.0.phone'),
              password: '',
              sendEmail: true,
              isPrimary: true,
              customValue1: '',
              customValue2: '',
              customValue3: '',
              customValue4: '',
              updatedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
              isDeleted: false,
            ),
        ],
      );
    case AssistantDoc.product:
      return emptyProduct().copyWith(
        productKey: text('product_key'),
        notes: text('notes'),
        price: number('price'),
        cost: number('cost'),
        quantity: number('quantity'),
        taxName1: text('tax_name1'),
        taxRate1: number('tax_rate1'),
        taxName2: text('tax_name2'),
        taxRate2: number('tax_rate2'),
        taxName3: text('tax_name3'),
        taxRate3: number('tax_rate3'),
      );
    case AssistantDoc.expense:
      return emptyExpense().copyWith(
        amount: number('amount'),
        currencyId: text('currency_id'),
        date: Date.tryParse(text('date')),
        vendorId: text('vendor_id'),
        categoryId: text('category_id'),
        clientId: text('client_id'),
        projectId: text('project_id'),
        shouldBeInvoiced: flag('should_be_invoiced'),
        invoiceDocuments: flag('invoice_documents'),
        usesInclusiveTaxes: flag('uses_inclusive_taxes'),
        taxName1: text('tax_name1'),
        taxRate1: number('tax_rate1'),
        taxName2: text('tax_name2'),
        taxRate2: number('tax_rate2'),
        taxName3: text('tax_name3'),
        taxRate3: number('tax_rate3'),
        paymentDate: Date.tryParse(text('payment_date')),
        paymentTypeId: text('payment_type_id'),
        transactionReference: text('transaction_reference'),
        publicNotes: text('public_notes'),
      );
    case AssistantDoc.task:
      return emptyTask().copyWith(
        description: text('description'),
        clientId: text('client_id'),
        projectId: text('project_id'),
        rate: number('rate'),
        statusId: text('status_id'),
        assignedUserId: text('assigned_user_id'),
        dueDate: Date.tryParse(text('due_date')),
        // A timer it would start runs in the form, as its own Start does.
        timeLog: plan.draft.startsTimer
            ? [TimeEntry(start: DateTime.now(), stop: null)]
            : TimeEntry.parseLog(text('time_log')),
      );
    case AssistantDoc.project:
      return emptyProject().copyWith(
        name: text('name'),
        clientId: text('client_id'),
        dueDate: Date.tryParse(text('due_date')),
        budgetedHours: number('budgeted_hours').toDouble(),
        taskRate: number('task_rate'),
        privateNotes: text('private_notes'),
      );
    case AssistantDoc.invoice ||
        AssistantDoc.quote ||
        AssistantDoc.recurringInvoice ||
        AssistantDoc.payment:
      return null;
  }
}
