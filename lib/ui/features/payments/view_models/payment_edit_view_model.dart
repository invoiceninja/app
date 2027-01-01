import 'package:decimal/decimal.dart';
import 'package:logging/logging.dart';

import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/domain/payment.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/_repository_helpers.dart';
import 'package:admin/data/repositories/payment_repository.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/ui/core/edit/generic_edit_view_model.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart'
    show emptyExpense;
import 'package:admin/ui/features/billing_shared/view_models/billing_doc_edit_view_model.dart'
    show isPercentInput;
import 'package:admin/utils/formatting.dart';
import 'package:admin/data/repositories/document_bearing_repository.dart';
import 'package:admin/domain/validation/server_save_rules.dart';

final _log = Logger('PaymentEdit');

/// Translation key surfaced as a toast when [PaymentEditViewModel
/// .validateForSave] detects credits exceed invoices.
const String kPaymentValidationCreditExceedsInvoice = 'credit_payment_error';

/// Translation key surfaced when a payment is created with no allocations
/// while the company's `enable_applying_payments` flag is false.
const String kPaymentValidationMissingAllocations =
    'please_select_an_invoice_or_credit';

/// Translation key surfaced when a new payment leaves money unapplied while the
/// company has Manual Overpayments (`enable_applying_payments`) off — v1 hid
/// the amount field in that state, so a payment could only ever be the sum of
/// what it applied.
const String kPaymentValidationOverpaymentsDisabled = 'over_payments_disabled';

/// Translation key surfaced when the invoices are allocated more than the
/// payment amount plus its credits — the server's `PaymentAmountsBalanceRule`
/// rejects that save with this same message.
const String kPaymentValidationAmountsDoNotBalance = 'amounts_do_not_balance';

/// Drives the Payment edit + create screen. Optimistic — `save()` lands the
/// draft in Drift via the repo, returns the saved entity, and the outbox
/// handles the server round-trip.
///
/// [sendEmail] is a transient UI-only flag passed straight to the repository
/// (never persisted), and only on a CREATE: the server reads `email_receipt`
/// on nothing else, so an existing payment's receipt goes through the record's
/// Send Email action (`PaymentRepository.emailReceipt`). Its default is the
/// settings cascade's `client_manual_payment_notification` ([seedSendEmail]).
///
/// [enableApplyingPayments] is the active company's `enable_applying_payments`
/// ("Manual Overpayments"), set once the company is read. When false, a new
/// payment must apply all of its amount ([validateForSave]).
class PaymentEditViewModel extends GenericEditViewModel<Payment> {
  PaymentEditViewModel({
    required this.repo,
    required this.companyId,
    Payment? existing,
    Payment? cloneFrom,
    bool defaultSendEmail = false,
    bool enableApplyingPayments = true,
    String Function(String key)? translate,
    Future<void> Function(Expense fee)? recordFee,
    super.sync,
    super.connectivity,
    super.useCommaAsDecimalPlace,
  }) : _sendEmail = defaultSendEmail,
       _enableApplyingPayments = enableApplyingPayments,
       // Lock the dirty flag for both edit (`existing`) and clone-from
       // (`cloneFrom`) entry points — either carries a user-meaningful
       // amount we must not auto-sync over.
       _amountDirty =
           ((existing ?? cloneFrom)?.amount ?? Decimal.zero) != Decimal.zero,
       _translate = translate ?? _identity,
       _recordFee = recordFee,
       super(
         initialDraft:
             (existing == null ? _withAppliedAmount(cloneFrom) : cloneFrom) ??
             existing ??
             emptyPayment(),
         original: existing,
         companyId: companyId,
       ) {
    // A staged create — an invoice's Enter Payment — arrives with its invoice
    // allocated what is open on it and no amount of its own. Take that as the
    // open amount, so a partial amount typed over it follows: the form's
    // invoice list reports the real balance when it loads, but it leaves out
    // an archived invoice and may not have loaded before the user types.
    final staged = cloneFrom;
    if (existing == null && staged != null && staged.amount == Decimal.zero) {
      for (final p in staged.paymentables) {
        if (p.invoiceId.isNotEmpty && p.amount > Decimal.zero) {
          _invoiceOpenAmounts[p.invoiceId] = p.amount;
        }
      }
    }
  }

  final PaymentRepository repo;

  /// Files picked on the create form upload under the new record's id on
  /// Save (docs/attaching-documents.md).
  @override
  PendingUploadsRepository get documentUploadRepository => repo;

  /// An existing record's form shows its own documents, live
  /// (invoiceninja/app#205).
  @override
  SavedDocumentsBinding<Payment>? get savedDocumentsBinding {
    final id = original?.id;
    if (id == null) return null;
    return SavedDocumentsBinding(
      id: id,
      watch: () => repo
          .watch(companyId: companyId, id: id)
          .map((saved) => saved?.documents),
      withDocuments: (entity, documents) =>
          entity.copyWith(documents: documents),
    );
  }

  final String companyId;

  bool get enableApplyingPayments => _enableApplyingPayments;
  bool _enableApplyingPayments;

  /// The company's Manual Overpayments setting, read after construction.
  set enableApplyingPayments(bool value) {
    if (_enableApplyingPayments == value || isDisposed) return;
    _enableApplyingPayments = value;
    notifyListeners();
  }

  /// Localizer used by [performSave] to throw a `ValidationException` whose
  /// `message` is already translated — the scaffold's "Could not save"
  /// toast shows the friendly text without round-tripping through
  /// `BuildContext` at error time. Callers pass `(key) => context.tr(key)`;
  /// tests can leave it null (defaults to identity).
  final String Function(String key) _translate;

  bool _sendEmail;

  bool get sendEmail => _sendEmail;

  /// The user's own choice — from then on [seedSendEmail] leaves it alone.
  set sendEmail(bool value) {
    _userTouchedSendEmail = true;
    if (_sendEmail == value) return;
    _sendEmail = value;
    notifyListeners();
  }

  bool _userTouchedSendEmail = false;

  /// The Email receipt switch's default — the settings cascade's
  /// `client_manual_payment_notification` for the chosen client (React's
  /// default too). Ignored once the user has flipped the switch, and on
  /// anything but a new payment.
  void seedSendEmail(bool value) {
    if (_userTouchedSendEmail || !isCreate || isDisposed) return;
    if (_sendEmail == value) return;
    _sendEmail = value;
    notifyListeners();
  }

  /// `true` once the user (or a non-allocations code path) has touched the
  /// amount field. While false, [replacePaymentables] auto-syncs
  /// `draft.amount` to `invoiceTotal - creditTotal` so a user can pick
  /// invoices and have the payment amount follow without typing.
  bool _amountDirty;

  bool get isAmountDirty => _amountDirty;

  /// The amount the auto-fill cap may be measured against — `draft.amount`
  /// once the user has fixed it, `Decimal.zero` (= "no cap") while it is still
  /// auto-syncing to the allocation total.
  ///
  /// This distinction is the whole point: while [isAmountDirty] is false,
  /// `draft.amount` **equals** the allocated total by construction, so a cap
  /// built from it leaves zero headroom and every allocation after the first
  /// auto-fills 0.00 — a payment that silently applies nothing to the second
  /// invoice. Hand this to `PaymentAllocationsSection.paymentAmount`, never
  /// `draft.amount` directly.
  Decimal get autoFillCap => _amountDirty ? draft.amount : Decimal.zero;

  /// Open amount (balance) of each invoice the allocations editor has offered,
  /// keyed by invoice id — the most a following allocation may grow to. Fed by
  /// [noteInvoiceOpenAmounts] / [startFromInvoice]; an invoice missing here
  /// (a clone, a restored draft) switches [setAmount]'s follow off.
  final Map<String, Decimal> _invoiceOpenAmounts = {};

  /// `true` once the user has typed an invoice allocation's own amount. From
  /// then on the allocations are theirs and [setAmount] leaves them alone.
  bool _allocationsEdited = false;

  /// Record the open amounts of invoices the allocations editor knows.
  void noteInvoiceOpenAmounts(Map<String, Decimal> openAmounts) =>
      _invoiceOpenAmounts.addAll(openAmounts);

  /// Sum of allocation amounts (invoices + credits). The footer surfaces
  /// the running total + a "$Y remaining" hint so the user catches a
  /// mismatch before the server rejects it.
  Decimal get allocatedTotal => draft.paymentables.fold<Decimal>(
    Decimal.zero,
    (sum, p) => sum + p.amount,
  );

  /// Sum of allocation amounts for invoice-linked rows only.
  Decimal get invoiceAllocatedTotal => draft.paymentables
      .where((p) => p.invoiceId.isNotEmpty)
      .fold<Decimal>(Decimal.zero, (sum, p) => sum + p.amount);

  /// Sum of allocation amounts for credit-linked rows only. Credits SUBTRACT
  /// from the payment amount on the wire — they offset invoices.
  Decimal get creditAllocatedTotal => draft.paymentables
      .where((p) => p.creditId.isNotEmpty)
      .fold<Decimal>(Decimal.zero, (sum, p) => sum + p.amount);

  /// Difference between the payment amount and the running allocation total.
  /// Positive = under-allocated (more to spread); negative = over-allocated
  /// (the form should flag this red).
  Decimal get allocationRemainder => draft.amount - allocatedTotal;

  /// What the invoices take, net of the credits that pay them too — the
  /// form's Applied figure.
  Decimal get netApplied => invoiceAllocatedTotal - creditAllocatedTotal;

  /// What the amount received leaves unapplied — the form's Unapplied figure.
  /// Zero while the amount follows the allocations, and never below zero (an
  /// over-allocation is [kPaymentValidationAmountsDoNotBalance]'s to report).
  Decimal get unappliedAmount {
    final left = draft.amount - netApplied;
    return left > Decimal.zero ? left : Decimal.zero;
  }

  @override
  bool draftIsNonEmpty() {
    final d = draft;
    return d.clientId.isNotEmpty ||
        d.amount != Decimal.zero ||
        d.transactionReference.isNotEmpty ||
        d.privateNotes.isNotEmpty ||
        d.paymentables.isNotEmpty ||
        _feeInput.isNotEmpty;
  }

  /// Returns a translation key if the draft fails a hard validation rule,
  /// or null when save can proceed. Mirrors admin-portal's
  /// `payment_edit_vm.dart:90-116`. The layout calls this *before*
  /// `vm.save()` so the toast text is owned by the UI layer (avoids the
  /// `Exception: …` wrapping that throwing from `performSave` produces).
  String? validateForSave() {
    // Credit total exceeding invoice total flips the wire-side amount math
    // negative on the server. Independent of `draft.amount`.
    if (creditAllocatedTotal > invoiceAllocatedTotal) {
      return kPaymentValidationCreditExceedsInvoice;
    }
    // When the workspace doesn't allow "payment without allocations", a
    // create payment must touch at least one invoice or credit.
    if (isCreate && !enableApplyingPayments && draft.paymentables.isEmpty) {
      return kPaymentValidationMissingAllocations;
    }
    // ...nor money left over on it: "Manual Overpayments" off means a payment
    // is what it applies (v1 hid the amount field).
    if (isCreate && !enableApplyingPayments && unappliedAmount > Decimal.zero) {
      return kPaymentValidationOverpaymentsDisabled;
    }
    // The server's balance rule: a zero amount is derived from the
    // allocations, anything else must cover the invoices with the credits —
    // compared, as the server does, at two decimals (a 3-decimal currency's
    // 99.999 covers 100.00 there).
    if (savesAsCreate &&
        draft.amount != Decimal.zero &&
        invoiceAllocatedTotal.round(scale: 2) >
            (draft.amount + creditAllocatedTotal).round(scale: 2)) {
      return kPaymentValidationAmountsDoNotBalance;
    }
    return null;
  }

  @override
  Future<SaveResult<Payment>> performSave() async {
    final errorKey = validateForSave();
    if (errorKey != null) {
      // ValidationException routes through GenericEditViewModel.save's
      // catch block — `_submitError` becomes the (already-translated)
      // message and the scaffold surfaces it via Notify.error.
      throw ValidationException(_translate(errorKey), const {});
    }
    if (savesAsCreate) {
      final result = await repo.create(
        companyId: companyId,
        draft: draft,
        // Only the new-payment form shows the switch; a failed create re-saved
        // from its record sends none (its Send Email action does).
        sendEmail: isCreate && _sendEmail,
        existingTempId: recoveryTempId,
      );
      rememberCreateTempId(result.entity.id);
      return result;
    }
    // Never `true` on an update: the server ignores it there, and the edit
    // screen's Send Email action sends the receipt after this save.
    return repo.save(companyId: companyId, payment: draft, sendEmail: false);
  }

  void resetToEmpty() {
    _feeInput = '';
    reset(emptyDraft: emptyPayment());
  }

  // ── What the payment cost to take (invoiceninja/invoiceninja#7788) ──

  final Future<void> Function(Expense fee)? _recordFee;
  String _feeInput = '';
  String _feeCategoryId = '';
  bool _feeRecorded = false;

  /// Whether the form takes a fee: a new payment, for a user who may add
  /// expenses.
  bool get offersFee => isCreate && _recordFee != null;

  /// The fee as it was typed.
  String get feeInput => _feeInput;

  /// What the bank or card company kept, typed as an amount, as a share of the
  /// payment (`2.9%`), or as both (`2.9%+0.30`). Never negative.
  Decimal get fee {
    // An invoice's Enter Payment leaves the amount to what is applied.
    final paid = draft.amount == Decimal.zero ? netApplied : draft.amount;
    var fee =
        parseDecimal(
          _feeInput,
          useCommaAsDecimalPlace: useCommaAsDecimalPlace,
          percentOf: paid,
        ) ??
        Decimal.zero;
    if (isPercentInput(_feeInput)) fee = (paid * fee).shift(-2);
    return fee > Decimal.zero ? fee.round(scale: 2) : Decimal.zero;
  }

  String get feeCategoryId => _feeCategoryId;

  void setFee(String input) {
    _feeInput = input;
    notifyListeners();
  }

  void setFeeCategoryId(String id) {
    _feeCategoryId = id;
    notifyListeners();
  }

  /// The fee as an expense: paid, the day and the way the payment was, and not
  /// for the client to be billed.
  Expense _feeExpense(Decimal amount) => emptyExpense().copyWith(
    amount: amount,
    date: draft.date ?? Date.today(),
    paymentDate: draft.date ?? Date.today(),
    paymentTypeId: draft.typeId,
    transactionReference: draft.transactionReference,
    currencyId: draft.currencyId,
    clientId: draft.clientId,
    categoryId: _feeCategoryId,
    privateNotes: _translate('payment_fee'),
  );

  /// A payment with a fee waits for the server's answer (online), so that one
  /// it turns down leaves no expense behind.
  @override
  bool needsServerReply() => offersFee && !_feeRecorded && fee > Decimal.zero;

  /// The fee is recorded once the payment is in, or offline once it is queued,
  /// and once only.
  @override
  Future<Payment?> save({bool background = false}) async {
    final amount = fee;
    final expense = offersFee && !_feeRecorded && amount > Decimal.zero
        ? _feeExpense(amount)
        : null;
    final saved = await super.save(background: background);
    if (saved != null && expense != null && !_feeRecorded) {
      _feeRecorded = true;
      try {
        await _recordFee!(expense);
      } catch (e, st) {
        // The payment stands; only its fee has to be entered by hand.
        _log.warning('Could not save the payment fee', e, st);
      }
    }
    return saved;
  }

  // ── Field setters ──────────────────────────────────────────────────

  /// Update the client id. Silent when the new value matches the current
  /// id (avoids a notify-loop when a picker stream re-emits during rebuild).
  void setClientId(String v) {
    if (draft.clientId == v) return;
    updateDraft(draft.copyWith(clientId: v));
  }

  /// Atomic "switch client + drop existing allocations" used by the edit
  /// layout after the user confirms in the "Change client?" dialog.
  void replaceClientAndClearPaymentables(String newClientId) {
    if (draft.clientId == newClientId && draft.paymentables.isEmpty) return;
    updateDraft(
      draft.copyWith(
        clientId: newClientId,
        paymentables: const <Paymentable>[],
      ),
    );
  }

  /// Switch to client [clientId], whose own currency is [clientCurrencyId]
  /// (`''` when it has none, leaving the client → group → company cascade to
  /// decide), dropping the allocations when [clearAllocations] (the layout
  /// asks first). The payment's currency follows the client, as React's
  /// does: it used to be seeded only while empty, so a payment begun for a
  /// EUR client and moved to a USD one was saved in EUR.
  void switchClient(
    String clientId, {
    required String clientCurrencyId,
    bool clearAllocations = false,
  }) {
    if (draft.clientId == clientId &&
        (!clearAllocations || draft.paymentables.isEmpty)) {
      return;
    }
    updateDraft(
      draft.copyWith(
        clientId: clientId,
        currencyId: _currencyOnClientSwitch(clientCurrencyId),
        paymentables: clearAllocations
            ? const <Paymentable>[]
            : draft.paymentables,
      ),
    );
  }

  /// The currency a switch to a client of [clientCurrencyId] leaves: that
  /// client's — except on a first pick, from no client, where a currency the
  /// user already chose is kept.
  String _currencyOnClientSwitch(String clientCurrencyId) =>
      draft.clientId.isEmpty && draft.currencyId.isNotEmpty
      ? draft.currencyId
      : clientCurrencyId;

  void setClientContactId(String v) =>
      updateDraft(draft.copyWith(clientContactId: v));
  void setVendorId(String v) => updateDraft(draft.copyWith(vendorId: v));
  void setProjectId(String v) => updateDraft(draft.copyWith(projectId: v));
  void setCurrencyId(String v) => updateDraft(draft.copyWith(currencyId: v));
  void setExchangeCurrencyId(String v) =>
      updateDraft(draft.copyWith(exchangeCurrencyId: v));
  void setTypeId(String v) {
    _userTouchedType = true;
    _typeSeedSource = PaymentTypeSeedSource.none;
    updateDraft(draft.copyWith(typeId: v));
  }

  bool _userTouchedType = false;

  /// Where the type a create form holds came from, while the user has not
  /// picked one — drives the "Last used for this client" hint under the Type
  /// field (docs/payment-types.md).
  PaymentTypeSeedSource get typeSeedSource => _typeSeedSource;
  PaymentTypeSeedSource _typeSeedSource = PaymentTypeSeedSource.none;

  /// Whether the payment type may still be seeded — from the client's last
  /// payment or the settings cascade's `payment_type_id` (Settings → Online
  /// Payments → Default Payment Type): a create form whose Type the user
  /// never picked. A form that opened on a staged draft already carrying a
  /// type (a clone) never seeds — see `seedPaymentCreateDefaults`.
  bool get canSeedTypeId => isCreate && !_userTouchedType;

  /// Seed the payment type under [canSeedTypeId], without making an untouched
  /// form dirty. [source] says where it came from (the hint reads it).
  /// [companyLevel]: the value came from the company layer alone (no client
  /// chosen), so a Discard — which clears the client — re-applies it.
  void seedTypeId(
    String typeId, {
    required bool companyLevel,
    PaymentTypeSeedSource source = PaymentTypeSeedSource.settings,
  }) {
    if (!canSeedTypeId) return;
    if (draft.typeId == typeId) {
      // Same value, maybe a different reason for it — the hint follows the
      // reason.
      if (_typeSeedSource != source && !isDisposed) {
        _typeSeedSource = source;
        notifyListeners();
      }
      return;
    }
    // Set before the seed, whose notify is the one the hint rebuilds on.
    final previous = _typeSeedSource;
    _typeSeedSource = source;
    if (!seedCreateDefault(
      (d) => d.copyWith(typeId: typeId),
      rememberForReset: companyLevel,
    )) {
      _typeSeedSource = previous;
    }
  }

  @override
  void reset({required Payment emptyDraft}) {
    _userTouchedType = false;
    _userTouchedSendEmail = false;
    _typeSeedSource = PaymentTypeSeedSource.none;
    super.reset(emptyDraft: emptyDraft);
  }

  void setStatusId(String v) => updateDraft(draft.copyWith(statusId: v));
  void setAssignedUserId(String v) =>
      updateDraft(draft.copyWith(assignedUserId: v));

  /// `number` is unique per company (`StorePaymentRequest` / `UpdatePaymentRequest`).
  @override
  Map<String, String> uniqueNumbersOf(Payment record) => {
    'number': record.number,
  };

  /// A new payment's `StorePaymentRequest` rules the device can decide: a
  /// client (`client_id` required), an amount under the cap, and no invoice
  /// row paying more than that invoice still owes. An update sends no
  /// allocations (they go through Apply), so only the cap applies there.
  @override
  Map<String, SaveRuleError> serverRuleErrors() {
    final rows = [
      for (final p in draft.paymentables)
        if (p.invoiceId.isNotEmpty && p.amount > Decimal.zero)
          (invoiceId: p.invoiceId, amount: p.amount),
    ];
    return {
      ...overServerMax({'amount': draft.amount}),
      if (savesAsCreate) ...{
        if (draft.clientId.isEmpty) 'client_id': SaveRuleError.required,
        ...paymentOverpaysInvoices(rows, _invoiceOpenAmounts),
      },
    };
  }

  void setNumber(String v) => updateDraft(draft.copyWith(number: v));
  void setTagIds(List<String> ids) => updateDraft(draft.copyWith(tagIds: ids));
  void setDate(Date? d) => updateDraft(draft.copyWith(date: d));
  void setTransactionReference(String v) =>
      updateDraft(draft.copyWith(transactionReference: v));
  void setPrivateNotes(String v) =>
      updateDraft(draft.copyWith(privateNotes: v));
  void setIsManual(bool v) => updateDraft(draft.copyWith(isManual: v));

  /// Manual amount edit. Flips `_amountDirty` so the auto-sync from
  /// allocations stops — the user has made their intent explicit.
  ///
  /// The invoice allocations follow the typed amount (see
  /// [_allocationsFollowing]): pick a $1,250 invoice, type 625, and the
  /// invoice is allocated 625 — a partial payment, not a save the server
  /// rejects because the invoices outweigh the payment.
  void setAmount(String input) {
    _amountDirty = true;
    final amount =
        parseDecimal(input, useCommaAsDecimalPlace: useCommaAsDecimalPlace) ??
        Decimal.zero;
    updateDraft(
      draft.copyWith(
        amount: amount,
        paymentables:
            _allocationsFollowing(amount, draft.paymentables) ??
            draft.paymentables,
      ),
    );
  }

  /// The Amount field was cleared and left: it follows the allocations again,
  /// whose sum is what the server takes a zero amount as. No-op while there is
  /// an amount, or nothing is applied.
  void followAppliedAmount() {
    if (!isCreate || draft.amount != Decimal.zero) return;
    final applied = _appliedTotal(draft.paymentables);
    if (applied <= Decimal.zero) return;
    _amountDirty = false;
    updateDraft(draft.copyWith(amount: applied));
  }

  /// The invoice allocations re-spread over [amount] (plus the credits, which
  /// pay invoices too): in list order, each up to its invoice's open amount,
  /// any excess left unapplied. Null — leave them as they are — on an edit,
  /// once the user has typed an allocation themselves, while any invoice's
  /// open amount is unknown, or for an amount that is not positive.
  ///
  /// The last is load-bearing: an emptied Amount field parses to zero, which
  /// the server reads as "derive the amount from the allocations" — and
  /// `Payment.toApiJson` drops zero-amount rows, so zeroed allocations would
  /// save an unapplied $0 payment instead of paying the invoice.
  List<Paymentable>? _allocationsFollowing(
    Decimal amount,
    List<Paymentable> paymentables,
  ) {
    if (!isCreate || _allocationsEdited || amount <= Decimal.zero) {
      return null;
    }
    final invoices = paymentables.where((p) => p.invoiceId.isNotEmpty);
    if (invoices.isEmpty ||
        invoices.any((p) => !_invoiceOpenAmounts.containsKey(p.invoiceId))) {
      return null;
    }
    var left = paymentables
        .where((p) => p.creditId.isNotEmpty)
        .fold<Decimal>(amount, (sum, p) => sum + p.amount);
    final next = <Paymentable>[];
    for (final p in paymentables) {
      if (p.invoiceId.isEmpty) {
        next.add(p);
        continue;
      }
      final open = _invoiceOpenAmounts[p.invoiceId]!;
      final share = left <= Decimal.zero
          ? Decimal.zero
          : (left < open ? left : open);
      left -= share;
      next.add(p.copyWith(amount: share));
    }
    return List<Paymentable>.unmodifiable(next);
  }

  void setExchangeRate(String input) => updateDraft(
    draft.copyWith(
      exchangeRate:
          parseDecimal(
            input,
            zeroIsNull: true,
            useCommaAsDecimalPlace: useCommaAsDecimalPlace,
          ) ??
          Decimal.one,
    ),
  );

  /// The converted amount, typed. The payment stores only the rate, so this
  /// sets the rate that turns [Payment.amount] into it — what React and v1
  /// both do. Beta feedback: with the converted figure read-only, a user
  /// holding the bank's settled amount had to work the rate out by hand.
  ///
  /// The rate is rounded to the six places the server keeps
  /// (`decimal(20,6)`), so the amount × rate the payment shows afterwards can
  /// differ from what was typed by a cent only on very large amounts. A blank
  /// or zero entry, or a zero amount to divide by, leaves the rate alone.
  void setConvertedAmount(String input) {
    final amount = draft.amount;
    if (amount == Decimal.zero) return;
    final converted = parseDecimal(
      input,
      zeroIsNull: true,
      useCommaAsDecimalPlace: useCommaAsDecimalPlace,
    );
    if (converted == null) return;
    final rate = (converted / amount)
        .toDecimal(scaleOnInfinitePrecision: 12)
        .round(scale: 6);
    if (rate <= Decimal.zero) return;
    updateDraft(draft.copyWith(exchangeRate: rate));
  }

  void setCustomValue1(String v) =>
      updateDraft(draft.copyWith(customValue1: v));
  void setCustomValue2(String v) =>
      updateDraft(draft.copyWith(customValue2: v));
  void setCustomValue3(String v) =>
      updateDraft(draft.copyWith(customValue3: v));
  void setCustomValue4(String v) =>
      updateDraft(draft.copyWith(customValue4: v));

  /// Start the payment from one invoice — the form's Invoice picker, React's
  /// "client *or* invoice". Sets the invoice's client and makes [allocation]
  /// the payment's only invoice; the amount follows it as any allocation does
  /// (see [replacePaymentables]).
  ///
  /// Credits stay while the client does. A different client starts the
  /// allocations afresh and seeds the currency from [clientCurrencyId] when
  /// none is set, as picking the client directly does. (The picker lists only
  /// the chosen client's invoices, so in practice "different" means "none
  /// yet".)
  void startFromInvoice({
    required String clientId,
    required String clientCurrencyId,
    required Paymentable allocation,
    Decimal? openAmount,
  }) {
    if (openAmount != null) {
      _invoiceOpenAmounts[allocation.invoiceId] = openAmount;
    }
    final sameClient = draft.clientId == clientId;
    if (!sameClient) {
      updateDraft(
        draft.copyWith(
          clientId: clientId,
          currencyId: _currencyOnClientSwitch(clientCurrencyId),
          paymentables: const <Paymentable>[],
        ),
      );
    }
    replacePaymentables([
      allocation,
      ...draft.paymentables.where((p) => p.creditId.isNotEmpty),
    ]);
    // A fresh pick replaces the invoice allocations, so the amount may lead
    // them again — even when it re-picked the same invoice.
    _allocationsEdited = false;
  }

  /// Make [invoiceRows] the payment's invoice allocations exactly as given,
  /// keeping the credits — the Apply table's Auto-apply, which has already
  /// fitted them to the amount (partials first, oldest first). Unlike
  /// [replacePaymentables] the amount neither follows them nor re-spreads
  /// them; a later typed amount still does.
  void setInvoiceAllocations(List<Paymentable> invoiceRows) {
    _allocationsEdited = false;
    updateDraft(
      draft.copyWith(
        paymentables: List<Paymentable>.unmodifiable([
          ...invoiceRows,
          ...draft.paymentables.where((p) => p.creditId.isNotEmpty),
        ]),
      ),
    );
  }

  /// Drop every invoice allocation, keeping credits — the Invoice picker
  /// cleared.
  void clearInvoiceAllocations() => replacePaymentables([
    ...draft.paymentables.where((p) => p.invoiceId.isEmpty),
  ]);

  /// An invoice's Enter Payment stages its rows with no amount of their own.
  /// The Amount field shows what they add up to from the first frame, as it
  /// would had the user ticked them here: left at zero it was drawn empty
  /// beside a ticked invoice, though the save worked (the server derives a
  /// zero amount from the rows). It still follows the rows until typed over.
  static Payment? _withAppliedAmount(Payment? staged) {
    if (staged == null || staged.amount != Decimal.zero) return staged;
    final applied = _appliedTotal(staged.paymentables);
    return applied > Decimal.zero ? staged.copyWith(amount: applied) : staged;
  }

  /// What [rows] take from the payment: invoices less the credits that help
  /// pay them.
  static Decimal _appliedTotal(List<Paymentable> rows) => rows.fold(
    Decimal.zero,
    (sum, p) => p.invoiceId.isNotEmpty
        ? sum + p.amount
        : p.creditId.isNotEmpty
        ? sum - p.amount
        : sum,
  );

  /// Replace the entire paymentables list. Auto-syncs `draft.amount` to
  /// `invoiceTotal - creditTotal` while the user hasn't touched the amount
  /// field — the visible amount stays in lockstep with the allocations
  /// without forcing the user to type the same number twice.
  void replacePaymentables(List<Paymentable> next) {
    final unmodifiable = List<Paymentable>.unmodifiable(next);
    _trackAllocationEdits(unmodifiable);
    if (_amountDirty) {
      // The amount is fixed, so a credit added, changed or removed (or an
      // invoice dropped) re-spreads the invoices over it — else the save
      // stops balancing until the amount is retyped.
      updateDraft(
        draft.copyWith(
          paymentables:
              _allocationsFollowing(draft.amount, unmodifiable) ?? unmodifiable,
        ),
      );
      return;
    }
    updateDraft(
      draft.copyWith(
        paymentables: unmodifiable,
        amount: _appliedTotal(unmodifiable),
      ),
    );
  }

  /// A kept invoice whose amount changed was typed by the user — stop the
  /// amount leading the allocations. Adding, removing or swapping an invoice
  /// is not that. Allocations starting from none — however the last ones
  /// went (dropped here, a client change, a reset) — hand the lead back.
  void _trackAllocationEdits(List<Paymentable> next) {
    final before = {
      for (final p in draft.paymentables)
        if (p.invoiceId.isNotEmpty) p.invoiceId: p.amount,
    };
    final invoices = next.where((p) => p.invoiceId.isNotEmpty);
    if (invoices.isEmpty || before.isEmpty) {
      _allocationsEdited = false;
    } else if (invoices.any(
      (p) => before.containsKey(p.invoiceId) && before[p.invoiceId] != p.amount,
    )) {
      _allocationsEdited = true;
    }
  }
}

String _identity(String key) => key;

/// Why a new payment's Type holds the value it does — see
/// [PaymentEditViewModel.typeSeedSource].
enum PaymentTypeSeedSource {
  /// Nothing seeded it, or the user picked it.
  none,

  /// The settings cascade's Default Payment Type (client → group → company),
  /// or the client's last payment type where it is the same value.
  settings,

  /// The client's last manual payment, where it differs from the settings
  /// default — the case the hint explains.
  lastPayment,
}

/// Empty draft for new payments. Defaults: `exchange_rate = 1`, `date = today`,
/// `is_manual = true` (gateway-paid payments come back from server-side
/// callbacks, not user creates).
Payment emptyPayment() => Payment(
  id: '',
  number: '',
  statusId: '',
  typeId: '',
  clientId: '',
  clientContactId: '',
  companyGatewayId: '',
  gatewayTypeId: '',
  projectId: '',
  vendorId: '',
  invitationId: '',
  currencyId: '',
  exchangeCurrencyId: '',
  transactionReference: '',
  transactionId: '',
  privateNotes: '',
  customValue1: '',
  customValue2: '',
  customValue3: '',
  customValue4: '',
  userId: '',
  createdUserId: '',
  assignedUserId: '',
  date: Date.today(),
  amount: Decimal.zero,
  applied: Decimal.zero,
  refunded: Decimal.zero,
  exchangeRate: Decimal.one,
  isManual: true,
  isDeleted: false,
  updatedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
  createdAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
  archivedAt: null,
);

/// A new payment for [invoices], applying what each one owes — what an
/// invoice's Enter Payment opens, from its record or over a list selection
/// (React's `useEnterPayment`, v1's `EntityAction.newPayment`). The user can
/// lower an amount for a part payment; the form's Amount follows the rows.
/// Null for no invoices, or for invoices of more than one client: a payment
/// has one.
Payment? paymentForInvoices(Iterable<Invoice> invoices) {
  final clientIds = {for (final i in invoices) i.clientId};
  if (clientIds.length != 1) return null;
  return emptyPayment().copyWith(
    clientId: clientIds.single,
    paymentables: [
      for (final i in invoices)
        Paymentable(
          invoiceId: i.id,
          // A draft's `balance` is still zero on the server; what is owed on
          // it is its amount.
          amount: i.balanceOrAmount,
          refunded: Decimal.zero,
        ),
    ],
  );
}
