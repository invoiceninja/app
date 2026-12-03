/// Each edit screen's `carryEdit` (docs/after-saving.md): an edit typed
/// while a new record's create was out, laid over the record the server
/// made by [carryChangedFields]. What a record's wire JSON leaves out — its
/// local state, timestamps, documents — and every list the edit did not
/// touch come from the stored record, as its repository's decode overlays
/// them. Invitations are matched by contact ([keepStoredInvitations]),
/// contacts by place when their number is unchanged ([CarriedList]), and line
/// items carry no identity: the server drops theirs.
library;

import 'package:admin/ui/core/edit/carry_edit.dart';
import 'package:admin/ui/core/edit/edit_draft_codec.dart';
import 'package:admin/data/models/api/bank_transaction_api_model.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/credit_api_model.dart';
import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/api/expense_category_api_model.dart';
import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/models/api/payment_api_model.dart';
import 'package:admin/data/models/api/product_api_model.dart';
import 'package:admin/data/models/api/project_api_model.dart';
import 'package:admin/data/models/api/purchase_order_api_model.dart';
import 'package:admin/data/models/api/quote_api_model.dart';
import 'package:admin/data/models/api/recurring_expense_api_model.dart';
import 'package:admin/data/models/api/recurring_invoice_api_model.dart';
import 'package:admin/data/models/api/subscription_api_model.dart';
import 'package:admin/data/models/api/task_api_model.dart';
import 'package:admin/data/models/api/vendor_api_model.dart';
import 'package:admin/data/models/domain/bank_transaction.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/credit.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/domain/expense_category.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/domain/payment.dart';
import 'package:admin/data/models/domain/payment_link.dart';
import 'package:admin/data/models/domain/product.dart';
import 'package:admin/data/models/domain/project.dart';
import 'package:admin/data/models/domain/purchase_order.dart';
import 'package:admin/data/models/domain/quote.dart';
import 'package:admin/data/models/domain/recurring_expense.dart';
import 'package:admin/data/models/domain/recurring_invoice.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/vendor.dart';

/// [carryChangedFields] for a Invoice.
CarriedEdit<Invoice> carryInvoiceEdit(
  Invoice sent,
  Invoice edited,
  Invoice stored,
) => carryChangedFields(
  sent: sent,
  edited: edited,
  stored: stored,
  toJson: invoiceDraftCodec.toJson,
  fromJson: invoiceDraftCodec.fromJson,
  keepStored: (merged, stored, changed) => merged.copyWith(
    id: stored.id,
    isDirty: stored.isDirty,
    isDeleted: stored.isDeleted,
    archivedAt: stored.archivedAt,
    createdAt: stored.createdAt,
    updatedAt: stored.updatedAt,
    documents: stored.documents,
    schedule: stored.schedule,
    lastSentDate: stored.lastSentDate,
    // Read-only on the wire (`toApiJson` omits them), so the stored record's.
    taxInfo: stored.taxInfo,
    backup: stored.backup,
    sync: stored.sync,
    reminder1Sent: stored.reminder1Sent,
    reminder2Sent: stored.reminder2Sent,
    reminder3Sent: stored.reminder3Sent,
    reminderLastSent: stored.reminderLastSent,
    isLocked: stored.isLocked,
    lineItems: changed.contains('line_items')
        ? merged.lineItems
        : stored.lineItems,
    invitations: changed.contains('invitations')
        ? keepStoredInvitations(merged.invitations, stored.invitations)
        : stored.invitations,
  ),
);

/// [carryChangedFields] for a Quote.
CarriedEdit<Quote> carryQuoteEdit(Quote sent, Quote edited, Quote stored) =>
    carryChangedFields(
      sent: sent,
      edited: edited,
      stored: stored,
      toJson: quoteDraftCodec.toJson,
      fromJson: quoteDraftCodec.fromJson,
      keepStored: (merged, stored, changed) => merged.copyWith(
        id: stored.id,
        isDirty: stored.isDirty,
        isDeleted: stored.isDeleted,
        archivedAt: stored.archivedAt,
        createdAt: stored.createdAt,
        updatedAt: stored.updatedAt,
        documents: stored.documents,
        lastSentDate: stored.lastSentDate,
        lineItems: changed.contains('line_items')
            ? merged.lineItems
            : stored.lineItems,
        invitations: changed.contains('invitations')
            ? keepStoredInvitations(merged.invitations, stored.invitations)
            : stored.invitations,
      ),
    );

/// [carryChangedFields] for a Credit.
CarriedEdit<Credit> carryCreditEdit(
  Credit sent,
  Credit edited,
  Credit stored,
) => carryChangedFields(
  sent: sent,
  edited: edited,
  stored: stored,
  toJson: creditDraftCodec.toJson,
  fromJson: creditDraftCodec.fromJson,
  keepStored: (merged, stored, changed) => merged.copyWith(
    id: stored.id,
    isDirty: stored.isDirty,
    isDeleted: stored.isDeleted,
    archivedAt: stored.archivedAt,
    createdAt: stored.createdAt,
    updatedAt: stored.updatedAt,
    documents: stored.documents,
    lineItems: changed.contains('line_items')
        ? merged.lineItems
        : stored.lineItems,
    invitations: changed.contains('invitations')
        ? keepStoredInvitations(merged.invitations, stored.invitations)
        : stored.invitations,
  ),
);

/// [carryChangedFields] for a RecurringInvoice.
CarriedEdit<RecurringInvoice> carryRecurringInvoiceEdit(
  RecurringInvoice sent,
  RecurringInvoice edited,
  RecurringInvoice stored,
) => carryChangedFields(
  sent: sent,
  edited: edited,
  stored: stored,
  toJson: recurringInvoiceDraftCodec.toJson,
  fromJson: recurringInvoiceDraftCodec.fromJson,
  keepStored: (merged, stored, changed) => merged.copyWith(
    id: stored.id,
    isDirty: stored.isDirty,
    isDeleted: stored.isDeleted,
    archivedAt: stored.archivedAt,
    createdAt: stored.createdAt,
    updatedAt: stored.updatedAt,
    documents: stored.documents,
    lineItems: changed.contains('line_items')
        ? merged.lineItems
        : stored.lineItems,
    invitations: changed.contains('invitations')
        ? keepStoredInvitations(merged.invitations, stored.invitations)
        : stored.invitations,
  ),
);

/// [carryChangedFields] for a PurchaseOrder.
CarriedEdit<PurchaseOrder> carryPurchaseOrderEdit(
  PurchaseOrder sent,
  PurchaseOrder edited,
  PurchaseOrder stored,
) => carryChangedFields(
  sent: sent,
  edited: edited,
  stored: stored,
  toJson: purchaseOrderDraftCodec.toJson,
  fromJson: purchaseOrderDraftCodec.fromJson,
  keepStored: (merged, stored, changed) => merged.copyWith(
    id: stored.id,
    isDirty: stored.isDirty,
    isDeleted: stored.isDeleted,
    archivedAt: stored.archivedAt,
    createdAt: stored.createdAt,
    updatedAt: stored.updatedAt,
    documents: stored.documents,
    lineItems: changed.contains('line_items')
        ? merged.lineItems
        : stored.lineItems,
    invitations: changed.contains('invitations')
        ? keepStoredInvitations(merged.invitations, stored.invitations)
        : stored.invitations,
  ),
);

/// [carryChangedFields] for a Task.
CarriedEdit<Task> carryTaskEdit(Task sent, Task edited, Task stored) =>
    carryChangedFields(
      sent: sent,
      edited: edited,
      stored: stored,
      toJson: taskDraftCodec.toJson,
      fromJson: taskDraftCodec.fromJson,
      keepStored: (merged, stored, changed) => merged.copyWith(
        id: stored.id,
        isDirty: stored.isDirty,
        isDeleted: stored.isDeleted,
        archivedAt: stored.archivedAt,
        createdAt: stored.createdAt,
        updatedAt: stored.updatedAt,
        documents: stored.documents,
      ),
    );

/// [carryChangedFields] for a Expense.
CarriedEdit<Expense> carryExpenseEdit(
  Expense sent,
  Expense edited,
  Expense stored,
) => carryChangedFields(
  sent: sent,
  edited: edited,
  stored: stored,
  toJson: expenseDraftCodec.toJson,
  fromJson: expenseDraftCodec.fromJson,
  keepStored: (merged, stored, changed) => merged.copyWith(
    id: stored.id,
    isDirty: stored.isDirty,
    isDeleted: stored.isDeleted,
    archivedAt: stored.archivedAt,
    createdAt: stored.createdAt,
    updatedAt: stored.updatedAt,
    documents: stored.documents,
  ),
);

/// [carryChangedFields] for a RecurringExpense.
CarriedEdit<RecurringExpense> carryRecurringExpenseEdit(
  RecurringExpense sent,
  RecurringExpense edited,
  RecurringExpense stored,
) => carryChangedFields(
  sent: sent,
  edited: edited,
  stored: stored,
  toJson: recurringExpenseDraftCodec.toJson,
  fromJson: recurringExpenseDraftCodec.fromJson,
  keepStored: (merged, stored, changed) => merged.copyWith(
    id: stored.id,
    isDirty: stored.isDirty,
    isDeleted: stored.isDeleted,
    archivedAt: stored.archivedAt,
    createdAt: stored.createdAt,
    updatedAt: stored.updatedAt,
    documents: stored.documents,
  ),
);

/// [carryChangedFields] for a Project.
CarriedEdit<Project> carryProjectEdit(
  Project sent,
  Project edited,
  Project stored,
) => carryChangedFields(
  sent: sent,
  edited: edited,
  stored: stored,
  toJson: projectDraftCodec.toJson,
  fromJson: projectDraftCodec.fromJson,
  keepStored: (merged, stored, changed) => merged.copyWith(
    id: stored.id,
    isDirty: stored.isDirty,
    isDeleted: stored.isDeleted,
    archivedAt: stored.archivedAt,
    createdAt: stored.createdAt,
    updatedAt: stored.updatedAt,
    currentHours: stored.currentHours,
    documents: stored.documents,
  ),
);

/// [carryChangedFields] for a Client.
CarriedEdit<Client> carryClientEdit(
  Client sent,
  Client edited,
  Client stored,
) => carryChangedFields(
  sent: sent,
  edited: edited,
  stored: stored,
  toJson: clientDraftCodec.toJson,
  lists: const {'contacts': CarriedList.byPosition},
  fromJson: clientDraftCodec.fromJson,
  keepStored: (merged, stored, changed) => merged.copyWith(
    id: stored.id,
    isDirty: stored.isDirty,
    isDeleted: stored.isDeleted,
    archivedAt: stored.archivedAt,
    createdAt: stored.createdAt,
    updatedAt: stored.updatedAt,
    documents: stored.documents,
    locations: stored.locations,
    contacts: changed.contains('contacts') ? merged.contacts : stored.contacts,
  ),
);

/// [carryChangedFields] for a Vendor.
CarriedEdit<Vendor> carryVendorEdit(
  Vendor sent,
  Vendor edited,
  Vendor stored,
) => carryChangedFields(
  sent: sent,
  edited: edited,
  stored: stored,
  toJson: vendorDraftCodec.toJson,
  lists: const {'contacts': CarriedList.byPosition},
  fromJson: vendorDraftCodec.fromJson,
  keepStored: (merged, stored, changed) => merged.copyWith(
    id: stored.id,
    isDirty: stored.isDirty,
    isDeleted: stored.isDeleted,
    archivedAt: stored.archivedAt,
    createdAt: stored.createdAt,
    updatedAt: stored.updatedAt,
    documents: stored.documents,
    contacts: changed.contains('contacts') ? merged.contacts : stored.contacts,
  ),
);

/// [carryChangedFields] for a Payment.
CarriedEdit<Payment> carryPaymentEdit(
  Payment sent,
  Payment edited,
  Payment stored,
) => carryChangedFields(
  sent: sent,
  edited: edited,
  stored: stored,
  toJson: paymentDraftCodec.toJson,
  fromJson: paymentDraftCodec.fromJson,
  keepStored: (merged, stored, changed) => merged.copyWith(
    id: stored.id,
    isDirty: stored.isDirty,
    isDeleted: stored.isDeleted,
    archivedAt: stored.archivedAt,
    createdAt: stored.createdAt,
    updatedAt: stored.updatedAt,
    documents: stored.documents,
    paymentables: stored.paymentables,
    invoices: stored.invoices,
    credits: stored.credits,
  ),
);

/// [carryChangedFields] for a Product.
CarriedEdit<Product> carryProductEdit(
  Product sent,
  Product edited,
  Product stored,
) => carryChangedFields(
  sent: sent,
  edited: edited,
  stored: stored,
  toJson: productDraftCodec.toJson,
  fromJson: productDraftCodec.fromJson,
  keepStored: (merged, stored, changed) => merged.copyWith(
    id: stored.id,
    isDirty: stored.isDirty,
    isDeleted: stored.isDeleted,
    archivedAt: stored.archivedAt,
    createdAt: stored.createdAt,
    updatedAt: stored.updatedAt,
    documents: stored.documents,
  ),
);

/// [carryChangedFields] for a BankTransaction.
CarriedEdit<BankTransaction> carryBankTransactionEdit(
  BankTransaction sent,
  BankTransaction edited,
  BankTransaction stored,
) => carryChangedFields(
  sent: sent,
  edited: edited,
  stored: stored,
  toJson: bankTransactionDraftCodec.toJson,
  fromJson: bankTransactionDraftCodec.fromJson,
  keepStored: (merged, stored, changed) => merged.copyWith(
    id: stored.id,
    isDirty: stored.isDirty,
    isDeleted: stored.isDeleted,
    archivedAt: stored.archivedAt,
    createdAt: stored.createdAt,
    updatedAt: stored.updatedAt,
  ),
);

/// [carryChangedFields] for a ExpenseCategory.
CarriedEdit<ExpenseCategory> carryExpenseCategoryEdit(
  ExpenseCategory sent,
  ExpenseCategory edited,
  ExpenseCategory stored,
) => carryChangedFields(
  sent: sent,
  edited: edited,
  stored: stored,
  toJson: expenseCategoryDraftCodec.toJson,
  fromJson: expenseCategoryDraftCodec.fromJson,
  keepStored: (merged, stored, changed) => merged.copyWith(
    id: stored.id,
    isDirty: stored.isDirty,
    isDeleted: stored.isDeleted,
    archivedAt: stored.archivedAt,
  ),
);

/// [carryChangedFields] for a PaymentLink.
CarriedEdit<PaymentLink> carryPaymentLinkEdit(
  PaymentLink sent,
  PaymentLink edited,
  PaymentLink stored,
) => carryChangedFields(
  sent: sent,
  edited: edited,
  stored: stored,
  toJson: paymentLinkDraftCodec.toJson,
  fromJson: paymentLinkDraftCodec.fromJson,
  keepStored: (merged, stored, changed) => merged.copyWith(
    id: stored.id,
    isDirty: stored.isDirty,
    isDeleted: stored.isDeleted,
    archivedAt: stored.archivedAt,
  ),
);

/// How a Invoice editor's draft is kept on the device and read back
/// (docs/unsaved-edit-drafts.md): the record as the save sends it.
final EditDraftCodec<Invoice> invoiceDraftCodec = EditDraftCodec<Invoice>(
  toJson: (r) => r.toApiJson(preserveTempId: true),
  fromJson: (json) => Invoice.fromApi(InvoiceApi.fromJson(json)),
);

/// How a Quote editor's draft is kept on the device and read back
/// (docs/unsaved-edit-drafts.md): the record as the save sends it.
final EditDraftCodec<Quote> quoteDraftCodec = EditDraftCodec<Quote>(
  toJson: (r) => r.toApiJson(preserveTempId: true),
  fromJson: (json) => Quote.fromApi(QuoteApi.fromJson(json)),
);

/// How a Credit editor's draft is kept on the device and read back
/// (docs/unsaved-edit-drafts.md): the record as the save sends it.
final EditDraftCodec<Credit> creditDraftCodec = EditDraftCodec<Credit>(
  toJson: (r) => r.toApiJson(preserveTempId: true),
  fromJson: (json) => Credit.fromApi(CreditApi.fromJson(json)),
);

/// How a RecurringInvoice editor's draft is kept on the device and read back
/// (docs/unsaved-edit-drafts.md): the record as the save sends it.
final EditDraftCodec<RecurringInvoice> recurringInvoiceDraftCodec =
    EditDraftCodec<RecurringInvoice>(
      toJson: (r) => r.toApiJson(preserveTempId: true),
      fromJson: (json) =>
          RecurringInvoice.fromApi(RecurringInvoiceApi.fromJson(json)),
    );

/// How a PurchaseOrder editor's draft is kept on the device and read back
/// (docs/unsaved-edit-drafts.md): the record as the save sends it.
final EditDraftCodec<PurchaseOrder> purchaseOrderDraftCodec =
    EditDraftCodec<PurchaseOrder>(
      toJson: (r) => r.toApiJson(preserveTempId: true),
      fromJson: (json) =>
          PurchaseOrder.fromApi(PurchaseOrderApi.fromJson(json)),
    );

/// How a Task editor's draft is kept on the device and read back
/// (docs/unsaved-edit-drafts.md): the record as the save sends it.
final EditDraftCodec<Task> taskDraftCodec = EditDraftCodec<Task>(
  toJson: (r) => r.toApiJson(preserveTempId: true),
  fromJson: (json) => Task.fromApi(TaskApi.fromJson(json)),
);

/// How a Expense editor's draft is kept on the device and read back
/// (docs/unsaved-edit-drafts.md): the record as the save sends it.
final EditDraftCodec<Expense> expenseDraftCodec = EditDraftCodec<Expense>(
  toJson: (r) => r.toApiJson(preserveTempId: true),
  fromJson: (json) => Expense.fromApi(ExpenseApi.fromJson(json)),
);

/// How a RecurringExpense editor's draft is kept on the device and read back
/// (docs/unsaved-edit-drafts.md): the record as the save sends it.
final EditDraftCodec<RecurringExpense> recurringExpenseDraftCodec =
    EditDraftCodec<RecurringExpense>(
      toJson: (r) => r.toApiJson(preserveTempId: true),
      fromJson: (json) =>
          RecurringExpense.fromApi(RecurringExpenseApi.fromJson(json)),
    );

/// How a Project editor's draft is kept on the device and read back
/// (docs/unsaved-edit-drafts.md): the record as the save sends it.
final EditDraftCodec<Project> projectDraftCodec = EditDraftCodec<Project>(
  toJson: (r) => r.toApiJson(preserveTempId: true),
  fromJson: (json) => Project.fromApi(ProjectApi.fromJson(json)),
);

/// How a Client editor's draft is kept on the device and read back
/// (docs/unsaved-edit-drafts.md): the record as the save sends it.
final EditDraftCodec<Client> clientDraftCodec = EditDraftCodec<Client>(
  toJson: (r) => r.toApiJson(preserveTempId: true),
  fromJson: (json) => Client.fromApi(ClientApi.fromJson(json)),
);

/// How a Vendor editor's draft is kept on the device and read back
/// (docs/unsaved-edit-drafts.md): the record as the save sends it.
final EditDraftCodec<Vendor> vendorDraftCodec = EditDraftCodec<Vendor>(
  toJson: (r) => r.toApiJson(preserveTempId: true),
  fromJson: (json) => Vendor.fromApi(VendorApi.fromJson(json)),
);

/// How a Payment editor's draft is kept on the device and read back
/// (docs/unsaved-edit-drafts.md): the record as the save sends it.
final EditDraftCodec<Payment> paymentDraftCodec = EditDraftCodec<Payment>(
  toJson: (r) => r.toApiJson(preserveTempId: true),
  fromJson: (json) => Payment.fromApi(PaymentApi.fromJson(json)),
);

/// How a Product editor's draft is kept on the device and read back
/// (docs/unsaved-edit-drafts.md): the record as the save sends it.
final EditDraftCodec<Product> productDraftCodec = EditDraftCodec<Product>(
  toJson: (r) => r.toApiJson(preserveTempId: true),
  fromJson: (json) => Product.fromApi(ProductApi.fromJson(json)),
);

/// How a BankTransaction editor's draft is kept on the device and read back
/// (docs/unsaved-edit-drafts.md): the record as the save sends it.
final EditDraftCodec<BankTransaction> bankTransactionDraftCodec =
    EditDraftCodec<BankTransaction>(
      toJson: (r) => r.toApiJson(preserveTempId: true),
      fromJson: (json) =>
          BankTransaction.fromApi(BankTransactionApi.fromJson(json)),
    );

/// How a ExpenseCategory editor's draft is kept on the device and read back
/// (docs/unsaved-edit-drafts.md): the record as the save sends it.
final EditDraftCodec<ExpenseCategory> expenseCategoryDraftCodec =
    EditDraftCodec<ExpenseCategory>(
      toJson: (r) => r.toApiJson(preserveTempId: true),
      fromJson: (json) =>
          ExpenseCategory.fromApi(ExpenseCategoryApi.fromJson(json)),
    );

/// How a PaymentLink editor's draft is kept on the device and read back
/// (docs/unsaved-edit-drafts.md): the record as the save sends it.
final EditDraftCodec<PaymentLink> paymentLinkDraftCodec =
    EditDraftCodec<PaymentLink>(
      toJson: (r) => r.toApiJson(preserveTempId: true),
      fromJson: (json) => PaymentLink.fromApi(SubscriptionApi.fromJson(json)),
    );
