import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/router.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/terminal_controller.dart';
import 'package:admin/data/models/domain/billing/billing_doc_fields.dart';
import 'package:admin/data/models/domain/billing/invitation.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/domain/invoice_status.dart';
import 'package:admin/data/models/domain/payment.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/domain/billing/invoice_email_template.dart';
import 'package:admin/domain/billing/invoice_lock.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/terminal/terminal_eligibility.dart';
import 'package:admin/domain/upgrade/upgrade_launcher.dart';
import 'package:admin/domain/run_template.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/l10n/tap_to_pay_names.dart';
import 'package:admin/ui/core/list/entity_list_screen_scaffold.dart'
    show SelectionActionOutcome;
import 'package:admin/ui/core/detail/activity_note_actions.dart';
import 'package:admin/ui/core/detail/copy_entity_link.dart';
import 'package:admin/ui/core/detail/entity_detail_actions_row.dart';
import 'package:admin/ui/core/detail/entity_quick_actions.dart';
import 'package:admin/ui/core/utils/save_bytes.dart';
import 'package:admin/ui/features/assistant/ask_assistant.dart';
import 'package:admin/ui/features/billing_shared/billing_doc_portal_link.dart';
import 'package:admin/ui/features/billing_shared/detail/billing_doc_record_body.dart';
import 'package:admin/ui/core/detail/portal_link_action.dart';
import 'package:admin/ui/core/detail/standard_entity_action_items.dart';
import 'package:admin/ui/core/detail/standard_entity_actions.dart';
import 'package:admin/ui/core/sync/require_synced.dart';
import 'package:admin/ui/core/dialogs/confirm_action_dialog.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/features/terminal/tap_to_pay_icon.dart';
import 'package:admin/ui/features/terminal/views/collect_card_payment_screen.dart';
import 'package:admin/ui/features/billing_shared/billing_cross_clone.dart';
import 'package:admin/ui/features/billing_shared/convert_to_purchase_order_action.dart';
import 'package:admin/ui/features/billing_shared/edit/open_line_item_request.dart';
import 'package:admin/ui/features/billing_shared/einvoice_validation_dialog.dart';
import 'package:admin/ui/features/invoices/widgets/detail/mark_paid_confirm_dialog.dart';
import 'package:admin/ui/features/invoices/widgets/detail/run_template_dialog.dart';
import 'package:admin/ui/features/invoices/widgets/invoice_locked_dialog.dart';
import 'package:admin/ui/features/invoices/widgets/rectify_invoice.dart';
import 'package:admin/ui/features/payments/view_models/payment_edit_view_model.dart';
import 'package:admin/ui/features/settings/views/advanced/e_invoice/e_invoice_constants.dart'
    show eInvoiceTypeValidates, kEInvoiceTypePEPPOL, kEInvoiceTypeVERIFACTU;
import 'package:admin/ui/features/billing_shared/billing_doc_file_name.dart';
import 'package:admin/ui/features/billing_shared/save_e_document.dart';
import 'package:admin/utils/file_names.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/utils/number_label.dart';

/// Action set surfaced for an invoice.
///
/// M1 wired edit / clone / archive / restore / delete.
/// M2 wires viewPdf / downloadPdf / printPdf / sendEmail / scheduleEmail /
/// markSent / markPaid / autoBill / cancel (all enqueue outbox rows).
/// M3 adds clone-to-quote/credit/recurring/po + runTemplate.

/// Whether the per-invoice e-invoice send applies: the company transmits
/// e-invoices — VERIFACTU, or PEPPOL once registered as a sender
/// ([peppolSender], `companyIsPeppolSender`) — and the invoice is exactly
/// **Sent** (not draft, and not partial/paid which were already transmitted,
/// nor cancelled / reversed / deleted). Any other `e_invoice_type` (the
/// server's default is EN16931) has nothing to send to, and the server
/// refuses the send without a legal entity. Pure + unit-tested.
bool canSendEInvoice(
  Invoice invoice,
  String? eInvoiceType, {
  bool peppolSender = false,
}) =>
    (eInvoiceType == kEInvoiceTypeVERIFACTU ||
        (eInvoiceType == kEInvoiceTypePEPPOL && peppolSender)) &&
    invoice.statusId == InvoiceStatus.sent &&
    !invoice.isDeleted;

/// Whether the read-only **Validate** e-invoice pre-flight applies. Unlike
/// [canSendEInvoice] this is *not* Sent-only: validation is most useful on a
/// **draft** (check the document is compliant before sending) and is a safe
/// read-only call at any status. Requires a type the server validates
/// (PEPPOL or VERIFACTU — any other always "passes") and a non-deleted
/// invoice. Pure + unit-tested.
bool canValidateEInvoice(Invoice invoice, String? eInvoiceType) =>
    eInvoiceTypeValidates(eInvoiceType) && !invoice.isDeleted;

/// Whether the server will delete [invoice]: any invoice not yet deleted —
/// but with VERIFACTU on, only a draft (`ActionsInvoice::invoiceDeletable`; a
/// registered invoice is cancelled or rectified instead). React hides Delete
/// the same way. Pure + unit-tested.
bool canDeleteInvoiceFor(Invoice invoice, String? eInvoiceType) =>
    !invoice.isDeleted &&
    (eInvoiceType != kEInvoiceTypeVERIFACTU ||
        invoice.statusId == InvoiceStatus.draft);

enum InvoiceAction {
  edit,
  pdfGroup,
  viewPdf,
  downloadPdf,
  downloadEInvoice,
  printPdf,
  deliveryNote,
  sendEmail,
  scheduleEmail,
  markSent,
  markPaid,
  refund,
  autoBill,
  enterPayment,
  collectCardPayment,
  cloneGroup,
  clone,
  cloneToQuote,
  cloneToCredit,
  cloneToRecurring,
  cloneToPurchaseOrder,
  convertToPurchaseOrder,
  runTemplate,
  cancel,
  rectify,
  sendEInvoice,
  validateEInvoice,
  addComment,
  logCall,

  /// The AI assistant, with this record attached; only where it is offered.
  askAssistant,
  viewClient,

  /// The page the client opens with no login — beside [copyLink], the Internal
  /// Link, which needs a sign-in (`portal_link_action.dart`).
  portalLink,
  copyLink,
  archive,
  restore,
  delete,
}

/// Whether [session]'s user may edit [invoice] — the server's rule, not just
/// the permission: the record's creator or assignee may change it too
/// (`AuthSession.canEditRecord`). The Edit action and the record screen's
/// `E` shortcut (`isReadOnly`) both read it, so the key cannot open an
/// editor the menu does not offer.
bool mayEditInvoice(AuthSession? session, Invoice invoice) =>
    session?.canEditRecord(
      'invoice',
      createdBy: invoice.userId,
      assignedTo: invoice.assignedUserId,
      recordId: invoice.id,
    ) ??
    false;

class InvoiceActions {
  InvoiceActions._();

  /// SAVE-PARAM classifier (edit-screen action bar). Non-null => the
  /// action is performed *by* the create/update request via these query
  /// params (server creates/updates and acts atomically — no temp-id
  /// gap). Keys are invoice-specific (verified against admin-portal
  /// `invoice_repository.saveData`: `paid` / `mark_sent` / `cancel` /
  /// `auto_bill`). `sendEmail` is intentionally **not** here — it is an
  /// after-save separate request.
  static Map<String, String>? saveParamFor(InvoiceAction action) {
    switch (action) {
      case InvoiceAction.markPaid:
        return const {'paid': 'true'};
      case InvoiceAction.markSent:
        return const {'mark_sent': 'true'};
      case InvoiceAction.cancel:
        return const {'cancel': 'true'};
      case InvoiceAction.autoBill:
        return const {'auto_bill': 'true'};
      default:
        return null;
    }
  }

  /// Actions the old admin-portal hid on a brand-new (unsaved) record.
  /// Fed to `filterForEditScreen` so the create screen drops clone /
  /// archive / restore / delete (the clone group collapses as a whole).
  /// What a new document's editor offers beside Save: PDF and Send Email,
  /// which each save first and then run. React's create page offers Save
  /// alone; these two stay because "save and send" is what a new user came
  /// to do (`filterForEditScreen`).
  static bool offeredOnCreate(InvoiceAction action) => switch (action) {
    InvoiceAction.pdfGroup || InvoiceAction.sendEmail => true,
    _ => false,
  };

  static bool isLifecycle(InvoiceAction action) {
    switch (action) {
      case InvoiceAction.cloneGroup:
      case InvoiceAction.clone:
      case InvoiceAction.cloneToQuote:
      case InvoiceAction.cloneToCredit:
      case InvoiceAction.cloneToRecurring:
      case InvoiceAction.cloneToPurchaseOrder:
      case InvoiceAction.convertToPurchaseOrder:
      case InvoiceAction.archive:
      case InvoiceAction.restore:
      case InvoiceAction.delete:
        return true;
      default:
        return false;
    }
  }

  /// After-save actions whose [dispatch] navigates *unconditionally* (an
  /// immediate `context.go` after the tmp gate). The create-mode edit scaffold
  /// uses this to skip its default detail redirect so the action's navigation
  /// survives once the create has drained and the tmp id resolves. Only
  /// unconditional navigators belong here — actions that may not navigate (e.g.
  /// `refund`, which no-ops when there are no payments) would otherwise strand
  /// the user on the saved form.
  static bool navigatesOnCreate(InvoiceAction action) {
    switch (action) {
      case InvoiceAction.sendEmail:
      case InvoiceAction.scheduleEmail:
      case InvoiceAction.viewPdf:
      case InvoiceAction.deliveryNote:
      case InvoiceAction.enterPayment:
        return true;
      default:
        return false;
    }
  }

  /// Display label for the "Are you sure?" prompt, so a confirm fired
  /// from a long list says which record it's about. Blank is fine — the
  /// dialog just omits the line.
  static String _confirmSubject(Invoice invoice) =>
      invoice.number.isEmpty ? '' : numberLabel(invoice.number);

  /// [eInvoiceType] is the company's `e_invoice_type`. It gates Delete
  /// (VERIFACTU: drafts only) wherever it is passed, and Send / Validate
  /// e-invoice only with [eInvoiceActions] — the record screen, the one
  /// surface that watches for an already-queued send ([sendEInvoicePending]).
  /// A list row passes `eInvoiceActions: false`: a VERIFACTU send there could
  /// queue a second submission of an invoice to the tax agency.
  static List<EntityActionItem<InvoiceAction>> itemsFor(
    BuildContext context,
    Invoice invoice,
    void Function(InvoiceAction) onTap, {
    bool rectifyEligible = false,
    bool eInvoiceEnabled = false,
    String? eInvoiceType,
    bool eInvoiceActions = true,
    bool peppolSender = false,
    bool sendEInvoicePending = false,
    TerminalAvailability cardPayment = TerminalAvailability.hidden,
  }) {
    // Both require an e-invoice channel configured (PEPPOL or Verifactu).
    // Send is Sent-only (don't re-transmit an already-billed invoice);
    // Validate is a read-only compliance pre-flight available at any status
    // (most useful on a draft, before sending). React parity:
    // Verifactu.tsx surfaces send + validate.
    final canEInvoice =
        eInvoiceActions &&
        canSendEInvoice(invoice, eInvoiceType, peppolSender: peppolSender);
    final canValidate =
        eInvoiceActions && canValidateEInvoice(invoice, eInvoiceType);
    // Suppress the Send action while a `sendEInvoice` row is already
    // queued/in-flight for this invoice — prevents double-enqueue →
    // duplicate compliance transmissions (React uses a send cooldown).
    final canSend = canEInvoice && !sendEInvoicePending;
    final canArchive = invoice.archivedAt == null && !invoice.isDeleted;
    final canRestore = invoice.archivedAt != null || invoice.isDeleted;
    final me = context.read<Services>().auth.session.value?.currentCompany;
    // Permission gate, matching the linked name in the record's header.
    // Read lazily here (itemsFor runs per build) so it re-resolves on a
    // company switch.
    final canViewClient = me?.can('view_client') ?? false;
    // Permission gates. Admin / owner bypass `can(...)`; otherwise check
    // the comma-separated `permissions` string. Server enforces too — UI
    // gates just hide affordances the user can't action.
    final canEditInvoice = mayEditInvoice(
      context.read<Services>().auth.session.value,
      invoice,
    );
    final canCreateInvoice = me?.can('create_invoice') ?? false;
    // There is no `delete_*` permission in the product — the server authorizes
    // a destroy through `EntityPolicy::edit` (`DestroyInvoiceRequest` →
    // `can('edit', $invoice)`), and React gates delete on `edit_*` too. Asking
    // for a `delete_invoice` token could never be granted, so Delete was hidden
    // from every non-admin.
    final canDeleteInvoice = canEditInvoice;
    // `isLocked` (Verifactu) prevents *edits* but not status transitions —
    // marking sent / auto-billing a locked invoice is allowed; only
    // `markPaid` is gated because the synthetic payment it records is
    // itself an edit. (R4 fix.)
    final isLocked = invoice.isLocked;
    // Send → only meaningful for non-cancelled/non-reversed invoices.
    final canEmail =
        canEditInvoice &&
        (me?.maySendEmails ?? false) &&
        !invoice.isCancelled &&
        !invoice.isReversed;
    // Mark sent → only from Draft.
    final canMarkSent = canEditInvoice && invoice.isDraft;
    // Mark paid → only when there's still a balance.
    final canMarkPaid =
        canEditInvoice &&
        !invoice.isPaid &&
        !invoice.isCancelled &&
        !invoice.isReversed;
    // Auto-bill → invoice must be payable + not already paid.
    final canAutoBill = canMarkPaid && invoice.statusId != InvoiceStatus.draft;
    // Cancel → sent / partial only (NOT paid). `isSent` includes paid, so
    // exclude it explicitly; matches v1 (`isSent && !isPaid`) and React
    // (`Sent || Partial`). The server `cancel` path has no paid guard, so a
    // missing `!isPaid` here would let a paid invoice be cancelled.
    //
    // Never on a deleted invoice, nor an archived one unless the company
    // runs Verifactu: the server's `invoiceCancellable` (BulkInvoiceRequest)
    // needs `deleted_at` null and `is_deleted` false, Verifactu only the
    // latter, and answers "This invoice cannot be cancelled" otherwise.
    // Where [eInvoiceType] isn't passed (a list row's menu), an archived
    // invoice is left out.
    final canCancel =
        canEditInvoice &&
        invoice.isSent &&
        !invoice.isPaid &&
        !invoice.isCancelled &&
        !invoice.isReversed &&
        !invoice.isDeleted &&
        (invoice.archivedAt == null || eInvoiceType == kEInvoiceTypeVERIFACTU);
    // Enter Payment → record a (partial) payment against an unpaid invoice,
    // a draft included: v1 (`isPayable`) and React (`status_id < 4`) both
    // offer it, and the server takes a payment on a draft up to its amount
    // (`ValidPayableInvoicesRule` + `StorePaymentRequest`), marking it sent
    // on the way — a status change,
    // no email (`MarkSent`). Promoted to the primary action (demoting Edit to
    // a visible secondary) once the invoice is sent — recording payment is
    // the likely intent on a sent / past-due invoice; on a draft, Edit stays.
    final canEnterPayment =
        (me?.can('create_payment') ?? false) &&
        // A deleted invoice is read-only until restored: the server refuses a
        // payment against it, and a filled "Enter Payment" beside the banner
        // saying so was the one thing on the screen that contradicted it.
        !invoice.isDeleted &&
        !invoice.isPaid &&
        !invoice.isCancelled &&
        !invoice.isReversed;
    final paymentLeads = canEnterPayment && !invoice.isDraft;
    // On an iPhone the action is Tap to Pay on iPhone, in Apple's own name
    // and symbol (App Review 5.4, 5.5) — never the Material contactless icon.
    final tapToPayIPhone = _offersTapToPayIPhone(context, cardPayment);

    return [
      // Taking the card in person (docs/in-person-payments.md). Only the
      // record screen passes [cardPayment]; lists, the dashboard and the
      // editor never show it.
      if (cardPayment != TerminalAvailability.hidden)
        EntityActionItem(
          kind: InvoiceAction.collectCardPayment,
          icon: isIPhonePlatform()
              ? Icons.credit_card_outlined
              : Icons.contactless_outlined,
          iconBuilder: tapToPayIPhone
              ? (size, color) => TapToPayIcon(size: size, color: color)
              : null,
          label: tapToPayIPhone
              ? tapToPayName(context)
              : context.tr('collect_card_payment'),
          enabled: true,
          onTap: () => onTap(InvoiceAction.collectCardPayment),
        ),
      if (canEnterPayment)
        EntityActionItem(
          kind: InvoiceAction.enterPayment,
          icon: Icons.payments_outlined,
          label: context.tr('enter_payment'),
          enabled: true,
          isPrimary: paymentLeads,
          onTap: () => onTap(InvoiceAction.enterPayment),
        ),
      if (canEditInvoice)
        editActionItem(
          context: context,
          kind: InvoiceAction.edit,
          onTap: () => onTap(InvoiceAction.edit),
          isPrimary: !paymentLeads,
        ),
      pdfGroupActionItem(
        context: context,
        kind: InvoiceAction.pdfGroup,
        children: [
          EntityActionItem(
            kind: InvoiceAction.viewPdf,
            icon: Icons.picture_as_pdf_outlined,
            label: context.tr('view_pdf'),
            enabled: true,
            onTap: () => onTap(InvoiceAction.viewPdf),
          ),
          EntityActionItem(
            kind: InvoiceAction.downloadPdf,
            icon: Icons.download_outlined,
            label: context.tr('download_pdf'),
            enabled: true,
            onTap: () => onTap(InvoiceAction.downloadPdf),
          ),
          EntityActionItem(
            kind: InvoiceAction.printPdf,
            icon: Icons.print_outlined,
            label: context.tr('print_pdf'),
            enabled: true,
            onTap: () => onTap(InvoiceAction.printPdf),
          ),
          EntityActionItem(
            kind: InvoiceAction.deliveryNote,
            icon: Icons.local_shipping_outlined,
            label: context.tr('delivery_note'),
            enabled: true,
            onTap: () => onTap(InvoiceAction.deliveryNote),
          ),
        ],
      ),
      // The XML as the server generates it now. React offers it from the same
      // company switch, on the record and on every list row.
      if (eInvoiceEnabled && firstInvitationKey(invoice.invitations).isNotEmpty)
        EntityActionItem(
          kind: InvoiceAction.downloadEInvoice,
          icon: Icons.code_outlined,
          label: context.tr('download_e_invoice'),
          enabled: true,
          onTap: () => onTap(InvoiceAction.downloadEInvoice),
        ),
      EntityActionItem(
        kind: InvoiceAction.sendEmail,
        icon: Icons.mail_outline,
        label: context.tr('send_email'),
        enabled: canEmail,
        onTap: () => onTap(InvoiceAction.sendEmail),
      ),
      EntityActionItem(
        kind: InvoiceAction.markSent,
        confirm: true,
        confirmSubject: _confirmSubject(invoice),
        icon: Icons.send_outlined,
        label: context.tr('mark_sent'),
        enabled: canMarkSent,
        onTap: () => onTap(InvoiceAction.markSent),
      ),
      EntityActionItem(
        kind: InvoiceAction.markPaid,
        // The ticked one the list's bulk bar has, not Enter Payment's: the two
        // are tiles side by side.
        icon: Icons.price_check_outlined,
        label: context.tr('mark_paid'),
        enabled: canMarkPaid && !isLocked,
        onTap: () => onTap(InvoiceAction.markPaid),
      ),
      EntityActionItem(
        kind: InvoiceAction.refund,
        icon: Icons.undo_outlined,
        label: context.tr('refund_payment'),
        // Refunds operate on this invoice's payment(s); only meaningful
        // once it's (partially) paid. Dispatch resolves the actual
        // refundable payment(s) and routes to the existing refund screen.
        //
        // Admin-only, like the payment's own Refund: the server's
        // `RefundPaymentRequest::authorize` is `isAdmin()` and nothing else,
        // so edit rights on the invoice do not buy a refund.
        enabled:
            ((me?.isAdmin ?? false) || (me?.isOwner ?? false)) &&
            (invoice.isPaid || invoice.isPartial) &&
            !invoice.isReversed,
        onTap: () => onTap(InvoiceAction.refund),
      ),
      EntityActionItem(
        kind: InvoiceAction.autoBill,
        confirm: true,
        confirmSubject: _confirmSubject(invoice),
        icon: Icons.credit_card_outlined,
        label: context.tr('auto_bill'),
        enabled: canAutoBill,
        onTap: () => onTap(InvoiceAction.autoBill),
      ),
      EntityActionItem(
        kind: InvoiceAction.cancel,
        confirm: true,
        confirmSubject: _confirmSubject(invoice),
        icon: Icons.cancel_outlined,
        label: context.tr('cancel_invoice'),
        enabled: canCancel,
        onTap: () => onTap(InvoiceAction.cancel),
      ),
      // Verifactu rectify — hidden entirely unless every gate condition
      // holds (React parity: the action is conditionally rendered, not
      // merely disabled). The caller resolves client country + company
      // e_invoice_type and passes the composed `rectifyEligible`.
      if (rectifyEligible)
        EntityActionItem(
          kind: InvoiceAction.rectify,
          icon: Icons.swap_horiz,
          label: context.tr('rectify'),
          enabled: true,
          onTap: () => onTap(InvoiceAction.rectify),
        ),
      if (canSend)
        EntityActionItem(
          kind: InvoiceAction.sendEInvoice,
          confirm: true,
          confirmSubject: _confirmSubject(invoice),
          icon: Icons.send_outlined,
          label: context.tr('send_einvoice'),
          enabled: true,
          onTap: () => onTap(InvoiceAction.sendEInvoice),
        ),
      if (canValidate)
        EntityActionItem(
          kind: InvoiceAction.validateEInvoice,
          icon: Icons.fact_check_outlined,
          label: context.tr('validate'),
          enabled: true,
          onTap: () => onTap(InvoiceAction.validateEInvoice),
        ),
      if (canCreateInvoice)
        cloneGroupActionItem(
          context: context,
          kind: InvoiceAction.cloneGroup,
          children: [
            EntityActionItem(
              kind: InvoiceAction.clone,
              icon: Icons.copy_outlined,
              label: context.tr('clone_to_invoice'),
              enabled: true,
              onTap: () => onTap(InvoiceAction.clone),
            ),
            if (me?.moduleEnabled(EntityType.quote) ?? false)
              EntityActionItem(
                kind: InvoiceAction.cloneToQuote,
                icon: Icons.request_quote_outlined,
                label: context.tr('clone_to_quote'),
                enabled: true,
                onTap: () => onTap(InvoiceAction.cloneToQuote),
              ),
            if (me?.moduleEnabled(EntityType.credit) ?? false)
              EntityActionItem(
                kind: InvoiceAction.cloneToCredit,
                icon: Icons.assignment_return_outlined,
                label: context.tr('clone_to_credit'),
                enabled: true,
                onTap: () => onTap(InvoiceAction.cloneToCredit),
              ),
            if (me?.moduleEnabled(EntityType.recurringInvoice) ?? false)
              EntityActionItem(
                kind: InvoiceAction.cloneToRecurring,
                icon: Icons.event_repeat_outlined,
                label: context.tr('clone_to_recurring'),
                enabled: true,
                onTap: () => onTap(InvoiceAction.cloneToRecurring),
              ),
            if (me?.moduleEnabled(EntityType.purchaseOrder) ?? false)
              EntityActionItem(
                kind: InvoiceAction.cloneToPurchaseOrder,
                icon: Icons.shopping_bag_outlined,
                label: context.tr('clone_to_purchase_order_label'),
                enabled: true,
                onTap: () => onTap(InvoiceAction.cloneToPurchaseOrder),
              ),
          ],
        ),
      // What was sold → what to buy: product cost, blank notes, a link back
      // (React #3370). Not a clone, so not in the clone group.
      if ((me?.moduleEnabled(EntityType.purchaseOrder) ?? false) &&
          (me?.can('create_purchase_order') ?? false))
        EntityActionItem(
          kind: InvoiceAction.convertToPurchaseOrder,
          icon: Icons.shopping_cart_checkout_outlined,
          label: context.tr('convert_to_purchase_order'),
          enabled: !invoice.isDeleted,
          onTap: () => onTap(InvoiceAction.convertToPurchaseOrder),
        ),
      if (canEditInvoice) ...[
        EntityActionItem(
          kind: InvoiceAction.runTemplate,
          icon: Icons.article_outlined,
          label: context.tr('run_template'),
          enabled: true,
          onTap: () => onTap(InvoiceAction.runTemplate),
        ),
        addCommentActionItem(
          context: context,
          kind: InvoiceAction.addComment,
          onTap: () => onTap(InvoiceAction.addComment),
        ),
        logCallActionItem(
          context: context,
          kind: InvoiceAction.logCall,
          onTap: () => onTap(InvoiceAction.logCall),
        ),
      ],
      ?askAssistantActionItem(
        context: context,
        kind: InvoiceAction.askAssistant,
        record: (type: 'invoice', id: invoice.id),
        onTap: () => onTap(InvoiceAction.askAssistant),
      ),
      if (invoice.clientId.isNotEmpty && canViewClient)
        EntityActionItem(
          kind: InvoiceAction.viewClient,
          icon: Icons.person_outline,
          label: context.tr('view_client'),
          enabled: true,
          // Navigation only — must not reach the edit screen, where
          // `EntityEditScaffold._onAction` would save the dirty form (or
          // create the record) before dispatching it.
          isNavigationOnly: true,
          onTap: () => onTap(InvoiceAction.viewClient),
        ),
      ?portalLinkActionItem(
        context: context,
        kind: InvoiceAction.portalLink,
        vendor: false,
        // A deleted document's page is gone from the portal.
        hasLink: !invoice.isDeleted && billingDocHasPortalLink(invoice),
        onTap: () => onTap(InvoiceAction.portalLink),
      ),
      ?copyLinkActionItem(
        context: context,
        kind: InvoiceAction.copyLink,
        entityId: invoice.id,
        onTap: () => onTap(InvoiceAction.copyLink),
      ),
      if (canEditInvoice)
        ?archiveActionItem(
          context: context,
          subject: _confirmSubject(invoice),
          kind: InvoiceAction.archive,
          canArchive: canArchive,
          onTap: () => onTap(InvoiceAction.archive),
        ),
      if (canEditInvoice)
        ?restoreActionItem(
          context: context,
          kind: InvoiceAction.restore,
          canRestore: canRestore,
          onTap: () => onTap(InvoiceAction.restore),
        ),
      if (canDeleteInvoice)
        ?deleteActionItem(
          context: context,
          subject: _confirmSubject(invoice),
          kind: InvoiceAction.delete,
          canDelete: canDeleteInvoiceFor(invoice, eInvoiceType),
          onTap: () => onTap(InvoiceAction.delete),
        ),
    ];
  }

  /// The record screen's quick-action tiles, in the order a user most often
  /// wants them — a second render of [itemsFor], so a tile can never offer
  /// what the menu would refuse.
  ///
  /// What moves the invoice forward leads: taking a payment while something
  /// is owed, marking a draft sent. Then getting it to the client, then
  /// reading it. Each item's own `enabled` already encodes the status rules
  /// (Mark Sent only from draft, Refund only once paid), so a tile that does
  /// not apply simply yields its slot to the next.
  ///
  /// [hasPdfPane]: the PDF is already on screen beside the record, so a tile
  /// that opens it would be spending a slot on what the user is looking at.
  /// The card action is Tap to Pay on iPhone here: an iPhone, offered, and
  /// through Tap to Pay rather than a Bluetooth reader.
  static bool _offersTapToPayIPhone(
    BuildContext context,
    TerminalAvailability cardPayment,
  ) {
    if (cardPayment == TerminalAvailability.hidden || !isIPhonePlatform()) {
      return false;
    }
    final services = context.read<Services>();
    return services.terminal.offersTapToPayOnIPhone(
      services.auth.session.value?.currentCompanyId ?? '',
    );
  }

  static List<EntityQuickAction<InvoiceAction>> quickItemsFor(
    BuildContext context,
    Invoice invoice,
    void Function(InvoiceAction) onTap, {
    required bool hasPdfPane,
    TerminalAvailability cardPayment = TerminalAvailability.hidden,
  }) {
    final q = BillingDocQuickActions<InvoiceAction>(
      doc: invoice,
      items: itemsFor(context, invoice, onTap, cardPayment: cardPayment),
    );
    return [
      // On site, taking the card is what moves the invoice on — a draft
      // included (the server marks it sent).
      // On an iPhone, Apple's name in full beside its symbol — never "Card"
      // or "Tap to Pay" alone (App Review 5.4); the tile scales it to fit.
      ?q.pick(
        InvoiceAction.collectCardPayment,
        _offersTapToPayIPhone(context, cardPayment)
            ? tapToPayName(context)
            : context.tr('card'),
      ),
      // "+ Payment", as on the client screen: the noun is one word in every
      // bundled locale, where the verb phrase will not fit a tile.
      // A draft is payable (from the menu), but getting it out is what leads
      // there, so it spends no tile on a payment.
      ?q.pick(
        InvoiceAction.enterPayment,
        '+ ${context.tr('payment')}',
        applies: !invoice.isDraft,
      ),
      ?q.pick(InvoiceAction.markSent, context.tr('mark_sent')),
      ?q.pick(InvoiceAction.sendEmail, context.tr('email')),
      ?q.pick(InvoiceAction.viewPdf, context.tr('pdf'), onScreen: hasPdfPane),
      ?q.pick(InvoiceAction.markPaid, context.tr('mark_paid')),
      ?q.pick(InvoiceAction.downloadPdf, context.tr('download')),
      ?q.pick(InvoiceAction.refund, context.tr('refund')),
      ?q.pick(InvoiceAction.clone, context.tr('clone')),
    ];
  }

  /// Open [invoice]'s edit screen — on the line [openLineItem] names, when a
  /// line was tapped on the record screen.
  ///
  /// Hard-blocks editing a locked invoice (admin-portal parity). tmp_ rows
  /// are offline-created drafts — never locked, and there's no persisted
  /// cascade to resolve yet. Reason-specific dialog; the editor never opens.
  /// Other actions stay usable.
  static Future<void> edit(
    BuildContext context,
    Services services,
    String companyId,
    Invoice invoice, {
    OpenLineItemRequest? openLineItem,
  }) async {
    if (!invoice.id.startsWith('tmp_')) {
      final reason = await resolveInvoiceLockReason(
        settings: services.settings,
        companyId: companyId,
        invoice: invoice,
      );
      if (reason != InvoiceLockReason.none) {
        if (!context.mounted) return;
        await showInvoiceLockedDialog(context, reason);
        return;
      }
    }
    if (!context.mounted) return;
    goEntityEdit(context, '/invoices', invoice.id, extra: openLineItem);
  }

  /// Before another payment is recorded on [invoice]: see
  /// [cardPaymentsSettled].
  static Future<bool> cardPaymentSettled(
    BuildContext context,
    Services services,
    String companyId,
    Invoice invoice,
  ) => cardPaymentsSettled(context, services, companyId, [invoice.id]);

  /// Opens the payment editor on one payment for [invoices], each applied at
  /// what it owes ([paymentForInvoices]) — an invoice's Enter Payment, and
  /// the list's bulk Enter Payment beside Mark Paid (React's and v1's).
  /// Invoices of more than one client are refused with React's
  /// `multiple_client_error`, keeping the selection
  /// ([SelectionActionOutcome.cancelled]); so is a card charge still
  /// unanswered on one of them (the payment's Save warns about it).
  static Future<SelectionActionOutcome?> enterPayment(
    BuildContext context,
    Services services,
    String companyId,
    List<Invoice> invoices,
  ) async {
    final draft = paymentForInvoices(invoices);
    if (draft == null) {
      if (invoices.isNotEmpty) {
        Notify.error(context, context.tr('multiple_client_error'));
      }
      return SelectionActionOutcome.cancelled;
    }
    if (!await cardPaymentsSettled(context, services, companyId, [
      for (final i in invoices) i.id,
    ], warn: false)) {
      return SelectionActionOutcome.cancelled;
    }
    if (!context.mounted) return SelectionActionOutcome.cancelled;
    // `/payments/new` defaults to the slide-over sidebar (see
    // `_kEditDefaultsToSlide`); do not force `?view=full` here.
    services.stageCreateDraft('/payments', draft);
    context.go('/payments/new');
    return null;
  }

  /// Before another payment is recorded on any of [invoiceIds] (Mark Paid,
  /// Enter Payment, a bulk Mark Paid, a new payment allocated to them): a
  /// card payment taken on this device that may have been charged is
  /// checked with the server first. If it turns out to have been charged it
  /// is recorded now, and the user is told and stopped — the balance they
  /// were about to pay isn't owed any more. If it still can't be answered
  /// they are warned that recording a payment by hand could count it twice
  /// — unless [warn] is false: Enter Payment only opens the editor, and the
  /// warning comes at its Save, when the payment is actually recorded.
  /// False to stop.
  static Future<bool> cardPaymentsSettled(
    BuildContext context,
    Services services,
    String companyId,
    Iterable<String> invoiceIds, {
    bool warn = true,
  }) async {
    final terminal = services.terminal;
    final pending = [
      for (final id in invoiceIds.toSet())
        if (terminal.pendingFor(companyId, id) != null) id,
    ];
    if (pending.isEmpty) return true;
    var recorded = false;
    var unknown = false;
    for (final id in pending) {
      switch (await terminal.recoverPending(companyId, id)) {
        case PendingRecovery.none:
          break;
        case PendingRecovery.recorded:
          recorded = true;
        case PendingRecovery.unknown:
          unknown = true;
      }
    }
    if (!context.mounted) return false;
    if (recorded) {
      await showDialog<void>(
        context: context,
        anchorPoint: foldAnchorPoint(context),
        builder: (ctx) => AlertDialog(
          title: Text(ctx.tr('terminal_pending_recorded_title')),
          content: Text(ctx.tr('terminal_pending_recorded')),
          actions: [
            PrimaryDialogAction(
              label: ctx.tr('ok'),
              onPressed: () => Navigator.of(ctx).pop(),
            ),
          ],
        ),
      );
      return false;
    }
    if (!unknown || !warn) return true;
    return showConfirmActionDialog(
      context,
      title: context.tr('terminal_pending_title'),
      message: context.tr('terminal_pending_warning'),
      destructive: true,
    );
  }

  /// Opens "Collect card payment", after the invoice's own unsent changes
  /// have reached the server (the server charges what it has), or offers the
  /// upgrade on a plan below Pro.

  static Future<void> collectCardPayment(
    BuildContext context,
    Services services,
    String companyId,
    Invoice invoice,
  ) async {
    final availability = services.terminal.availabilityFor(companyId, invoice);
    if (availability == TerminalAvailability.upgrade) {
      final session = services.auth.session.value;
      final owner = session?.currentCompany?.isOwner ?? false;
      // The action's own name, Apple's on an iPhone.
      final title = _offersTapToPayIPhone(context, availability)
          ? tapToPayName(context)
          : context.tr('collect_card_payment');
      final planRequired = context.tr('terminal_server_plan_required');
      // A store build whose hosted service sells nothing to this account
      // says which plans have it, with Close only: nothing to upgrade.
      if (purchasesWithheld(context, session: session, listen: false)) {
        // A member is told the owner can upgrade once the store sells at all
        // (`purchases_open`); still nothing to tap.
        final message = !owner && inAppStoreOpenIn(context, listen: false)
            ? context.tr('terminal_plan_ask_owner')
            : planRequired;
        await showDialog<void>(
          context: context,
          anchorPoint: foldAnchorPoint(context),
          builder: (ctx) => AlertDialog(
            title: Text(title),
            content: Text(message),
            actions: [
              PrimaryDialogAction(
                buttonKey: const ValueKey('terminal_plan_close'),
                label: ctx.tr('close'),
                onPressed: () => Navigator.of(ctx).pop(),
              ),
            ],
          ),
        );
        return;
      }
      final upgrade = await showConfirmActionDialog(
        context,
        title: title,
        message: owner ? planRequired : context.tr('terminal_plan_ask_owner'),
      );
      if (upgrade && owner && context.mounted) await launchUpgrade(context);
      return;
    }
    var current = invoice;
    if (current.isDirty) {
      Notify.info(context, context.tr('terminal_syncing_first'));
      try {
        current = (await services.invoices
            .watch(companyId: companyId, id: invoice.id)
            .firstWhere((i) => i != null && !i.isDirty)
            .timeout(const Duration(seconds: 10)))!;
      } catch (_) {
        if (context.mounted) {
          Notify.warning(context, context.tr('terminal_sync_first'));
        }
        return;
      }
    }
    // The client's currency and email, and its group's currency, read once
    // from Drift. The screen shows the server's currency once it quotes.
    Client? client;
    var groupCurrencyId = '';
    try {
      client = await services.clients
          .watch(companyId: companyId, id: current.clientId)
          .first
          .timeout(const Duration(seconds: 2));
      final groupId = client?.groupSettingsId ?? '';
      if (groupId.isNotEmpty && (client?.currencyId ?? '').isEmpty) {
        final group = await services.groupSettings
            .watchByRealId(companyId: companyId, id: groupId)
            .first
            .timeout(const Duration(seconds: 2));
        groupCurrencyId = group?.currencyId ?? '';
      }
    } catch (_) {}
    if (!context.mounted) return;
    await showCollectCardPaymentScreen(
      context,
      companyId: companyId,
      invoice: current,
      client: client,
      groupCurrencyId: groupCurrencyId,
      // "Pay another way" on an invoice that can't be paid online: the
      // same Enter Payment as the invoice's own, checks included.
      enterPayment: (context, invoice) => dispatch(
        context,
        services,
        companyId,
        invoice,
        InvoiceAction.enterPayment,
      ),
    );
  }

  static Future<void> dispatch(
    BuildContext context,
    Services services,
    String companyId,
    Invoice invoice,
    InvoiceAction action,
  ) async {
    // Most server-bound actions require a real id. tmp_ rows live only in
    // the outbox until the create round-trips.
    bool tmpGate() => !requireSynced(context, invoice.id);

    switch (action) {
      case InvoiceAction.edit:
        await edit(context, services, companyId, invoice);

      case InvoiceAction.pdfGroup:
        break; // Submenu parent — never dispatched; children carry the action.

      case InvoiceAction.viewPdf:
        if (tmpGate()) return;
        // `go` (not `push`) so the inner Navigator resolves the full
        // `/invoices/:id` + `pdf` chain when the user invokes this from
        // the bare list — `push` drops the missing `:id` parent and the
        // pane never opens. See client_actions.dart#viewStatement.
        context.go('/invoices/${invoice.id}/pdf');

      case InvoiceAction.deliveryNote:
        if (tmpGate()) return;
        context.go('/invoices/${invoice.id}/pdf?delivery_note=true');

      case InvoiceAction.downloadPdf:
      case InvoiceAction.printPdf:
        if (tmpGate()) return;
        try {
          final bytes = await services.invoices.api.downloadPdf(
            entityJson: invoice.toApiJson(),
            designId: invoice.designId.isEmpty ? null : invoice.designId,
            storedPdfKey: invoice.storedPdfInvitationKey,
          );
          if (!context.mounted) return;
          // The server's name for the file when it gave one — the name the
          // document has in its email and the client portal — but never for a
          // document with no number, which the server names at random.
          final fileName =
              (invoice.number.isEmpty
                  ? null
                  : serverFileNameOf(bytes, extension: 'pdf')) ??
              '${sanitizeFileName(billingDocFileBase(context.tr('invoice'), invoice.number.isEmpty ? invoice.id : invoice.number))}.pdf';
          if (action == InvoiceAction.downloadPdf) {
            await downloadPdf(context, fileName: fileName)(bytes);
          } else {
            await Printing.layoutPdf(
              onLayout: (_) async => bytes,
              name: fileName,
            );
          }
        } catch (e) {
          if (!context.mounted) return;
          Notify.error(context, context.tr('error'), error: e);
        }

      case InvoiceAction.downloadEInvoice:
        if (tmpGate()) return;
        final invitationKey = firstInvitationKey(invoice.invitations);
        if (invitationKey.isEmpty) return;
        await saveEDocument(
          context,
          fetch: () => services.invoices.api.downloadEInvoice(
            invitationKey: invitationKey,
          ),
          typeLabel: context.tr('invoice'),
          number: invoice.number,
          id: invoice.id,
        );

      case InvoiceAction.sendEmail:
      case InvoiceAction.scheduleEmail:
        if (tmpGate()) return;
        // Full-screen Send Email surface (form + live preview + PDF +
        // History). The screen owns both immediate-send and scheduled
        // dispatch; bulk multi-select still uses showBillingDocEmailSheet.
        // It opens on the template the invoice's state calls for — the next
        // unsent reminder once it is past due (`invoiceEmailTemplateFor`).
        final template = invoiceEmailTemplateFor(invoice, today: Date.today());
        context.go(
          '/invoices/${invoice.id}/email?view=full'
          '${template == kInvoiceInitialTemplate ? '' : '&template=$template'}',
        );

      case InvoiceAction.markSent:
        if (tmpGate()) return;
        await services.invoices.markSent(companyId: companyId, id: invoice.id);
        if (!context.mounted) return;
        Notify.success(context, context.tr('marked_invoice_as_sent'));

      case InvoiceAction.markPaid:
        if (tmpGate()) return;
        if (!await cardPaymentSettled(context, services, companyId, invoice)) {
          return;
        }
        if (!context.mounted) return;
        final confirmed = await showMarkPaidConfirmDialog(context);
        if (!confirmed) return;
        await services.invoices.markPaid(companyId: companyId, id: invoice.id);
        if (!context.mounted) return;
        Notify.success(context, context.tr('marked_invoice_as_paid'));

      case InvoiceAction.refund:
        if (tmpGate()) return;
        // Refund operates on the invoice's payment(s) via the existing
        // refund screen. Resolve the refundable ones; route directly when
        // there's exactly one, otherwise let the user pick.
        final payments = await services.payments
            .watchForInvoice(companyId: companyId, invoiceId: invoice.id)
            .first;
        final refundable = payments.where((p) => p.canRefund).toList();
        if (!context.mounted) return;
        if (refundable.isEmpty) {
          Notify.info(context, context.tr('no_refundable_payment'));
        } else if (refundable.length == 1) {
          context.go('/payments/${refundable.first.id}/refund');
        } else {
          await showModalBottomSheet<void>(
            context: context,
            builder: (sheetContext) => SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: EdgeInsets.all(InSpacing.lg(sheetContext)),
                    child: Text(
                      sheetContext.tr('select_payment'),
                      style: Theme.of(sheetContext).textTheme.titleSmall,
                    ),
                  ),
                  for (final p in refundable)
                    ListTile(
                      leading: const Icon(Icons.undo_outlined),
                      title: Text(numberLabel(p.number)),
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        context.go('/payments/${p.id}/refund');
                      },
                    ),
                ],
              ),
            ),
          );
        }

      case InvoiceAction.autoBill:
        if (tmpGate()) return;
        await services.invoices.autoBill(companyId: companyId, id: invoice.id);
        if (!context.mounted) return;
        Notify.success(context, context.tr('auto_bill_queued'));

      case InvoiceAction.cancel:
        if (tmpGate()) return;
        await services.invoices.cancel(companyId: companyId, id: invoice.id);
        if (!context.mounted) return;
        Notify.success(context, context.tr('cancelled_invoice'));

      case InvoiceAction.collectCardPayment:
        if (tmpGate()) return;
        await collectCardPayment(context, services, companyId, invoice);

      case InvoiceAction.enterPayment:
        if (tmpGate()) return;
        await enterPayment(context, services, companyId, [invoice]);

      case InvoiceAction.cloneGroup:
        break; // Submenu parent — never dispatched; children carry the action.
      case InvoiceAction.clone:
        // Reset everything that must not carry over to a fresh draft (React
        // CloneOptionsModal parity). Critically `statusId` + `paidToDate`: a
        // clone of a Paid invoice must open as an unpaid Draft, not inherit
        // "paid" with a stale paid-to-date. Also drop dates (→ today / unset),
        // exchange rate, partial, party links, and the e-invoice / backup
        // blocks. (Documents aren't serialized on save, so they need no reset.)
        final draft = invoice.copyWith(
          id: '',
          number: '',
          statusId: InvoiceStatus.draft,
          date: Date.today(),
          dueDate: null,
          partialDueDate: null,
          partial: Decimal.zero,
          paidToDate: Decimal.zero,
          taxAmount: Decimal.zero,
          balance: invoice.amount,
          exchangeRate: Decimal.one,
          lastSentDate: null,
          projectId: '',
          vendorId: '',
          subscriptionId: '',
          eInvoice: null,
          backup: null,
          // The source's QuickBooks link — a fresh draft has none.
          sync: null,
          // Drop the source's per-send lifecycle state — see
          // `InvitationClone.freshClone`. Without this the fresh draft shows
          // the original's sent/viewed timestamps and bounce error, and its
          // contact link opens the ORIGINAL document's portal page.
          invitations: invoice.invitations.map((i) => i.freshClone()).toList(),
          // Sanitise the rows: drop the links back to the source task /
          // expense (else re-pointing the clone at another client dead-ends in
          // a `line_items` error with no field to fix) and drop any
          // server-generated unpaid-fee row (else the clone re-bills it).
          lineItems: clonedLineItems(invoice.lineItems),
          archivedAt: null,
          isDeleted: false,
          isDirty: false,
          updatedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
          createdAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        );
        goEntityCreateFullWidth(
          context,
          '/invoices',
          extra: draft,
          isClone: true,
        );

      case InvoiceAction.rectify:
        if (tmpGate()) return;
        final reason = await showRectifyReasonDialog(context);
        if (reason == null || !context.mounted) return;
        goEntityCreateFullWidth(
          context,
          '/invoices',
          extra: rectifiedDraft(invoice, reason),
          isClone: true,
        );

      case InvoiceAction.sendEInvoice:
        if (tmpGate()) return;
        await services.invoices.sendEInvoice(
          companyId: companyId,
          id: invoice.id,
        );
        if (!context.mounted) return;
        Notify.success(context, context.tr('sent_einvoice'));

      case InvoiceAction.validateEInvoice:
        if (tmpGate()) return;
        try {
          final result = await services.invoices.api.validateEInvoice(
            invoice.id,
          );
          if (!context.mounted) return;
          await showEInvoiceValidationDialog(context, result);
        } catch (e) {
          if (context.mounted) {
            Notify.error(context, context.tr('an_error_occurred'), error: e);
          }
        }

      case InvoiceAction.logCall:
        await promptLogCallFor(
          context,
          companyId: companyId,
          entityId: invoice.id,
          subject: _confirmSubject(invoice),
          clientId: invoice.clientId,
          submit: (text) => services.invoices.addComment(
            companyId: companyId,
            entityId: invoice.id,
            text: text,
          ),
        );
      case InvoiceAction.addComment:
        await promptAddCommentFor(
          context,
          entityId: invoice.id,
          submit: (text) => services.invoices.addComment(
            companyId: companyId,
            entityId: invoice.id,
            text: text,
          ),
        );
      case InvoiceAction.viewClient:
        if (invoice.clientId.isEmpty) return;
        goEntityFullDetail(context, '/clients', invoice.clientId);
      case InvoiceAction.portalLink:
        await shareBillingDocPortalLink(
          context,
          services,
          companyId,
          invoice,
          vendor: false,
        );
      case InvoiceAction.askAssistant:
        askAssistantAbout(context, (type: 'invoice', id: invoice.id));
      case InvoiceAction.copyLink:
        await copyEntityLink(context, EntityType.invoice, invoice.id);
      case InvoiceAction.archive:
        if (tmpGate()) return;
        await StandardEntityActions.archive(
          context: context,
          wireName: 'invoice',
          op: () =>
              services.invoices.archive(companyId: companyId, id: invoice.id),
          undoOp: () =>
              services.invoices.restore(companyId: companyId, id: invoice.id),
        );

      case InvoiceAction.restore:
        if (tmpGate()) return;
        await StandardEntityActions.restore(
          context: context,
          wireName: 'invoice',
          op: () =>
              services.invoices.restore(companyId: companyId, id: invoice.id),
        );

      case InvoiceAction.delete:
        if (tmpGate()) return;
        await StandardEntityActions.delete(
          context: context,
          wireName: 'invoice',
          op: () =>
              services.invoices.delete(companyId: companyId, id: invoice.id),
          undoOp: () =>
              services.invoices.restore(companyId: companyId, id: invoice.id),
        );

      // Cross-type clone is client-side: the local builder produces the same
      // draft, so the target is built here and opened in its create form
      // (navigation IS the feedback — no toast, and no tmp_ gate since it never
      // hits the server). invoice→quote joins this group because the server's
      // bulk clone_to_quote 500s (unsaved factory + a mutated transformer —
      // review #17 / BACKEND.md); the local path just works, exactly like
      // credit/recurring/PO. Same-type "clone" above does the equivalent for
      // invoices.
      case InvoiceAction.cloneToQuote:
        goEntityCreateFullWidth(
          context,
          '/quotes',
          extra: cloneToQuote(billingCloneFromInvoice(invoice)),
          isClone: true,
        );

      case InvoiceAction.cloneToCredit:
        var credit = cloneToCredit(billingCloneFromInvoice(invoice));
        // On PEPPOL a credit note must reference the invoice it reverses —
        // fill it in rather than leave the user to find the invoice again
        // (React #3290).
        final company = await services.company.watchCompany(companyId).first;
        if (!context.mounted) return;
        if (company?.settings.eInvoiceType == kEInvoiceTypePEPPOL &&
            invoice.number.isNotEmpty) {
          credit = credit.copyWith(
            eInvoice: peppolCreditBillingReference(
              invoiceNumber: invoice.number,
              issueDate: invoice.date?.toIso() ?? '',
            ),
          );
        }
        goEntityCreateFullWidth(
          context,
          '/credits',
          extra: credit,
          isClone: true,
        );

      case InvoiceAction.convertToPurchaseOrder:
        if (tmpGate()) return;
        await openConvertedPurchaseOrder(
          context,
          services,
          companyId: companyId,
          data: billingCloneFromInvoice(invoice),
          invoiceId: invoice.id,
        );

      case InvoiceAction.cloneToRecurring:
        goEntityCreateFullWidth(
          context,
          '/recurring_invoices',
          extra: cloneToRecurringInvoice(billingCloneFromInvoice(invoice)),
          isClone: true,
        );

      case InvoiceAction.cloneToPurchaseOrder:
        goEntityCreateFullWidth(
          context,
          '/purchase_orders',
          extra: cloneToPurchaseOrder(billingCloneFromInvoice(invoice)),
          isClone: true,
        );

      case InvoiceAction.runTemplate:
        if (tmpGate()) return;
        await runTemplate(
          context,
          entity: RunTemplateEntity.invoice,
          ids: [invoice.id],
          attachable: !invoice.isDeleted,
        );
    }
  }
}
