import 'dart:async';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, VoidCallback, compute, defaultTargetPlatform, kIsWeb;

import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/domain/transaction_rule.dart';
import 'package:admin/data/models/value/currency.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/_repository_helpers.dart';
import 'package:admin/data/repositories/expense_repository.dart';
import 'package:admin/data/repositories/document_bearing_repository.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/expenses/expense_defaults.dart';
import 'package:admin/domain/expenses/expense_value_sources.dart';
import 'package:admin/domain/expenses/mileage.dart';
import 'package:admin/domain/expenses/duplicate_expenses.dart';
import 'package:admin/domain/expenses/receipt_checks.dart';
import 'package:admin/domain/expenses/receipt_fill.dart';
import 'package:admin/domain/expenses/receipt_parser.dart';
import 'package:admin/domain/expenses/receipt_scanner.dart';
import 'package:admin/ui/features/expenses/view_models/expense_split_draft.dart';
import 'package:admin/ui/core/edit/generic_edit_view_model.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/domain/validation/server_save_rules.dart';

/// Drives the Expense edit + create screen. Optimistic — `save()` lands the
/// draft in Drift via the repo, returns the saved entity, and the outbox
/// handles the server round-trip.
class ExpenseEditViewModel extends GenericEditViewModel<Expense> {
  ExpenseEditViewModel({
    required this.repo,
    required this.companyId,
    Expense? existing,
    Expense? cloneFrom,
    super.sync,
    super.connectivity,
    super.useCommaAsDecimalPlace,
    super.initialDocuments,
    super.onlineSaveTimeout,
    Iterable<UploadSource> laterReceipts = const [],
    Future<void> Function(Iterable<String> paths)? discardFiles,
    VoidCallback Function(
      String companyId,
      bool Function(List<UploadSource>) attach,
    )?
    registerShareTarget,
    ReceiptScanner? receiptScanner,
    Future<ReceiptFillContext> Function()? receiptFillContext,
    ExpenseHistoryLookup? history,
    DuplicateLookup? duplicateLookup,
    Future<Uint8List> Function(String documentId)? downloadDocument,
    void Function(Iterable<String> fingerprints, String expenseId)?
    recordFingerprints,
    void Function(String expenseId, Iterable<String> keptWith)? recordKeptBoth,
    Stream<ExpenseBankOrigin?>? bankOrigin,
  }) : _laterReceipts = existing == null ? [...laterReceipts] : [],
       _duplicateLookup = existing == null ? duplicateLookup : null,
       _recordFingerprints = recordFingerprints,
       _recordKeptBoth = recordKeptBoth,
       _history = existing == null ? history : null,
       _receiptScanner = receiptScanner,
       _downloadDocument = downloadDocument,
       _receiptFillContext = receiptFillContext,
       super(
         initialDraft: cloneFrom ?? existing ?? emptyExpense(),
         original: existing,
         companyId: companyId,
         prefilled: existing == null && cloneFrom != null,
         discardDocumentFiles: discardFiles,
       ) {
    // While a new expense is open, a file shared into the app joins it rather
    // than replacing it (`SharedFileIntake.registerAttachTarget`).
    if (isCreate) {
      _unregisterShareTarget = registerShareTarget?.call(
        companyId,
        addDocuments,
      );
    }
    // A form opened on files (the share sheet, Scan Receipt, a drop or a
    // paste) checks them on their own: where no read fills anything (no
    // engine, or nothing found) nothing else would set the check off.
    if (documents.isNotEmpty) _scheduleDuplicateCheck();
    final scanner = _receiptScanner;
    if (scanner != null) {
      unawaited(
        scanner.isSupported().then((ok) {
          if (!ok || isDisposed) return;
          _receiptSupported = true;
          notifyListeners();
        }),
      );
    }
    _bankOriginSub = bankOrigin?.listen((origin) {
      _bankOrigin = origin;
      notifyListeners();
    }, onError: (Object _) {});
  }

  // ── Where the values came from (docs/expense-value-sources.md) ──────

  StreamSubscription<ExpenseBankOrigin?>? _bankOriginSub;
  ExpenseBankOrigin? _bankOrigin;

  /// The From bank / From rule / From history label each field carries
  /// now: a pure function of the draft, so an edited value loses its label.
  /// A rule wins over history. From receipt is the field's receipt marker,
  /// which the form draws in preference to these.
  Map<ExpenseSourcedField, SourcedValue> get valueSources {
    final now = _currentValueSources();
    // A field the user is in shows the label it had when they went in, and
    // only that, as a receipt marker does: dropping it on the first key, or
    // gaining one mid-typing, would shift the form under the finger. The
    // field shows what it holds once they leave it.
    return {
      for (final f in ExpenseSourcedField.values)
        if ((_focused.contains(_receiptFieldOf(f)) &&
                    _heldSources.containsKey(f)
                ? _heldSources[f]
                : now[f])
            case final v?)
          f: v,
    };
  }

  /// The label each focused field had when focus went in (null: none).
  final Map<ExpenseSourcedField, SourcedValue?> _heldSources = {};

  static ReceiptFillField? _receiptFieldOf(ExpenseSourcedField f) =>
      switch (f) {
        ExpenseSourcedField.amount => ReceiptFillField.amount,
        ExpenseSourcedField.date => ReceiptFillField.date,
        ExpenseSourcedField.currency => ReceiptFillField.currency,
        ExpenseSourcedField.vendor => ReceiptFillField.vendor,
        ExpenseSourcedField.category => null,
        ExpenseSourcedField.shouldBeInvoiced => null,
      };

  Map<ExpenseSourcedField, SourcedValue> _currentValueSources() {
    final bank = bankSourcesFor(draft, _bankOrigin);
    final category = bank.containsKey(ExpenseSourcedField.category)
        ? null
        : _predictedCategorySource;
    final billable = _predictedBillableSource;
    if (category == null && billable == null) return bank;
    return {
      ...bank,
      ExpenseSourcedField.category: ?category,
      ExpenseSourcedField.shouldBeInvoiced: ?billable,
    };
  }

  /// The category's label while it holds the predicted one: From history
  /// with its evidence, or From rule for a vendor with no history.
  SourcedValue? get _predictedCategorySource {
    final p = _categoryPrediction;
    if (p == null ||
        !isCategoryFromVendor ||
        draft.vendorId != _categoryVendorId) {
      return null;
    }
    return switch (p.kind) {
      CategoryPredictionKind.mostUsed => SourcedValue(
        ExpenseValueSource.history,
        history: HistoryEvidence(
          kind: HistoryEvidenceKind.mostUsed,
          name: _categoryVendorName,
          count: p.uses,
          outOf: p.outOf,
        ),
      ),
      CategoryPredictionKind.last => SourcedValue(
        ExpenseValueSource.history,
        history: HistoryEvidence(
          kind: HistoryEvidenceKind.lastUsed,
          name: _categoryVendorName,
        ),
      ),
      CategoryPredictionKind.rule => SourcedValue(
        ExpenseValueSource.rule,
        ruleName: p.ruleName.isEmpty ? null : p.ruleName,
      ),
    };
  }

  /// Should be invoiced's label while it holds the client's history.
  SourcedValue? get _predictedBillableSource {
    final p = _billablePrediction;
    if (p == null ||
        !isCreate ||
        _userTouchedBillable ||
        draft.clientId != _billableClientId ||
        draft.shouldBeInvoiced != p.shouldBeInvoiced) {
      return null;
    }
    return SourcedValue(
      ExpenseValueSource.history,
      history: HistoryEvidence(
        kind: p.shouldBeInvoiced
            ? HistoryEvidenceKind.billed
            : HistoryEvidenceKind.notBilled,
        name: _billableClientName,
        count: p.agreeing,
        outOf: p.outOf,
      ),
    );
  }

  final ExpenseRepository repo;
  final String companyId;

  @override
  PendingUploadsRepository get documentUploadRepository => repo;

  /// An existing record's form shows its own documents, live
  /// (invoiceninja/app#205).
  @override
  SavedDocumentsBinding<Expense>? get savedDocumentsBinding {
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

  VoidCallback? _unregisterShareTarget;

  /// A file attached on the form, or shared in, is offered to the receipt
  /// reader.
  @override
  void onDocumentsAdded(List<UploadSource> added) {
    unawaited(autoReadReceipt(added));
    _scheduleDuplicateCheck();
  }

  @override
  void onDocumentRemoved(UploadSource source) {
    if (_readingSource == source) cancelReceiptRead();
    // Its fingerprint goes with it: never recorded against this expense.
    _fingerprints.remove(source);
    _scheduleDuplicateCheck();
  }

  // ── Duplicate check (docs/expense-duplicates.md) ─────────────────────

  final DuplicateLookup? _duplicateLookup;
  final void Function(Iterable<String> fingerprints, String expenseId)?
  _recordFingerprints;
  final void Function(String expenseId, Iterable<String> keptWith)?
  _recordKeptBoth;
  final Map<UploadSource, String?> _fingerprints = {};
  final Set<String> _keptBoth = {};
  bool _attaching = false;
  List<DuplicateMatch> _duplicates = const [];
  int _duplicateGeneration = 0;
  Timer? _duplicateTimer;

  /// The field set the last check ran on, so a draft change that touches
  /// none of vendor, amount, date or currency runs nothing.
  Object? _duplicateKey;

  /// The saved expenses this new one may duplicate, most likely first —
  /// a prompt, never a block.
  List<DuplicateMatch> get possibleDuplicates =>
      isCreate && acceptsDocuments && !isSaving ? _duplicates : const [];

  /// Whether a match can take this form's files: there are some.
  bool get canAttachToDuplicate =>
      documents.isNotEmpty && !isSaving && !isReadingReceipt && !_attaching;

  /// Whether attaching would throw away values the user typed: a field
  /// that differs from the untouched form and that no receipt read filled
  /// as it now stands. Typed before a read or after it, it counts.
  bool get attachDiscardsTypedValues {
    if (draft == createBaseline) return false;
    var fromReads = createBaseline;
    // The form as the reads alone would have left it: each read's filled
    // fields, as the form holds them now when they still hold its value.
    // A field that moves with a filled one (the category with the vendor,
    // the payment date with the date, the other tax slots with a tax) is
    // the read's only where the read changed it and the form still holds
    // that, so an edit to it before or after the read still counts as typed.
    for (final r in _reads) {
      final a = r.after;
      final b = r.before;
      T kept<T>(T now, T read, T pre, T was) =>
          now == read && read != pre ? now : was;
      for (final f in r.filled.keys) {
        if (_value(draft, f) != _value(a, f)) continue;
        final w = fromReads;
        fromReads = switch (f) {
          ReceiptFillField.amount => w.copyWith(
            amount: draft.amount,
            foreignAmount: kept(
              draft.foreignAmount,
              a.foreignAmount,
              b.foreignAmount,
              w.foreignAmount,
            ),
          ),
          ReceiptFillField.date => w.copyWith(
            date: draft.date,
            paymentDate: kept(
              draft.paymentDate,
              a.paymentDate,
              b.paymentDate,
              w.paymentDate,
            ),
          ),
          ReceiptFillField.vendor => w.copyWith(
            vendorId: draft.vendorId,
            categoryId: kept(
              draft.categoryId,
              a.categoryId,
              b.categoryId,
              w.categoryId,
            ),
          ),
          ReceiptFillField.currency => w.copyWith(
            currencyId: draft.currencyId,
            exchangeRate: kept(
              draft.exchangeRate,
              a.exchangeRate,
              b.exchangeRate,
              w.exchangeRate,
            ),
          ),
          ReceiptFillField.tax1 ||
          ReceiptFillField.tax2 ||
          ReceiptFillField.tax3 => w.copyWith(
            taxName1: kept(draft.taxName1, a.taxName1, b.taxName1, w.taxName1),
            taxRate1: kept(draft.taxRate1, a.taxRate1, b.taxRate1, w.taxRate1),
            taxAmount1: kept(
              draft.taxAmount1,
              a.taxAmount1,
              b.taxAmount1,
              w.taxAmount1,
            ),
            taxName2: kept(draft.taxName2, a.taxName2, b.taxName2, w.taxName2),
            taxRate2: kept(draft.taxRate2, a.taxRate2, b.taxRate2, w.taxRate2),
            taxAmount2: kept(
              draft.taxAmount2,
              a.taxAmount2,
              b.taxAmount2,
              w.taxAmount2,
            ),
            taxName3: kept(draft.taxName3, a.taxName3, b.taxName3, w.taxName3),
            taxRate3: kept(draft.taxRate3, a.taxRate3, b.taxRate3, w.taxRate3),
            taxAmount3: kept(
              draft.taxAmount3,
              a.taxAmount3,
              b.taxAmount3,
              w.taxAmount3,
            ),
            calculateTaxByAmount: kept(
              draft.calculateTaxByAmount,
              a.calculateTaxByAmount,
              b.calculateTaxByAmount,
              w.calculateTaxByAmount,
            ),
            usesInclusiveTaxes: kept(
              draft.usesInclusiveTaxes,
              a.usesInclusiveTaxes,
              b.usesInclusiveTaxes,
              w.usesInclusiveTaxes,
            ),
          ),
          // A read appends its note to whatever the notes held, so the
          // notes are the read's only when they held nothing typed then.
          ReceiptFillField.notes =>
            b.privateNotes == w.privateNotes
                ? w.copyWith(privateNotes: draft.privateNotes)
                : w,
        };
      }
    }
    return draft != fromReads;
  }

  /// Keep both: hide the prompt for these matches while the form is open.
  void keepBothDuplicates() {
    _keptBoth.addAll(_duplicates.map((m) => m.expense.id));
    _duplicates = const [];
    notifyListeners();
  }

  /// Attach this form's files to [match] instead of saving a new expense:
  /// one queued upload each (offline too), the fingerprints recorded against
  /// it, and the files handed over so leaving the form keeps them. The caller
  /// closes the form. Returns false when nothing was attached.
  Future<bool> attachToDuplicate(DuplicateMatch match) async {
    if (!canAttachToDuplicate) return false;
    // A second tap while the uploads queue would queue every file twice.
    _attaching = true;
    notifyListeners();
    final files = documents;
    try {
      for (final f in files) {
        await repo.uploadDocument(
          companyId: companyId,
          entityId: match.expense.id,
          source: f,
        );
      }
    } finally {
      _attaching = false;
      // Shows the Attach button again when an upload throws.
      if (!isDisposed) notifyListeners();
    }
    final fps = [
      for (final f in files)
        if (_fingerprints[f] case final fp?) fp,
    ];
    if (fps.isNotEmpty) _recordFingerprints?.call(fps, match.expense.id);
    _receiptGeneration++;
    handOverDocuments();
    return true;
  }

  /// The split being worked on, kept while the form is open so that Back
  /// from the Split receipt dialog loses nothing; null before one is started
  /// and after it is cancelled.
  ExpenseSplitDraft? get splitDraft => _splitDraft;
  ExpenseSplitDraft? _splitDraft;
  set splitDraft(ExpenseSplitDraft? value) {
    _splitDraft = value;
    if (!isDisposed) notifyListeners();
  }

  /// Whether a split was begun and left: the form says so, since its Save
  /// still makes one expense.
  bool get splitPending => offersSplit && (_splitDraft?.touched ?? false);

  /// Whether the form can be split now (docs/splitting-an-expense.md): a new
  /// expense with an amount, with nothing else working on it. Not once a save
  /// of it failed: what that save queued would be left behind.
  bool get canSplit =>
      offersSplit &&
      acceptsDocuments &&
      draft.grossAmount != Decimal.zero &&
      !isSaving &&
      !isReadingReceipt &&
      !_attaching;

  /// Whether the form has a split to offer at all.
  bool get offersSplit => isCreate && recoveryTempId == null;

  /// Whether the dialog is open or on its way: a second tap opens no second.
  bool get splitting => _splitting;
  bool _splitting = false;
  set splitting(bool value) {
    _splitting = value;
    if (!isDisposed) notifyListeners();
  }

  /// Creates [parts] in place of this form's one expense, each with its files
  /// attached, and empties the form in the same step: left as it was, its Save
  /// would make the whole expense again. False, with nothing made, when the
  /// form can't be split now. What was made is [takeSplitResult]'s.
  Future<bool> createSplit(List<Expense> parts) async {
    if (!canSplit || parts.isEmpty) return false;
    // A second tap would make every part twice.
    _attaching = true;
    notifyListeners();
    final files = List.of(documents);
    final List<Expense> made;
    try {
      made = await repo.createSplit(
        companyId: companyId,
        parts: parts,
        files: files,
      );
    } finally {
      _attaching = false;
      if (!isDisposed) notifyListeners();
    }
    _rememberSavedFingerprints(made.first.id);
    if (_keptBoth.isNotEmpty) {
      for (final other in made.skip(1)) {
        _recordKeptBoth?.call(other.id, _keptBoth);
      }
    }
    if (isDisposed) return true;
    // Shared in while they were being made: the next expense's.
    final late = [
      for (final d in documents)
        if (!files.contains(d)) d,
    ];
    handOverDocuments();
    _splitResult = (made: made, later: [...late, ...takeLaterReceipts()]);
    resetToEmpty();
    return true;
  }

  /// The expenses a split just made, and the receipts still to come; once.
  ({List<Expense> made, List<UploadSource> later})? takeSplitResult() {
    final result = _splitResult;
    _splitResult = null;
    return result;
  }

  ({List<Expense> made, List<UploadSource> later})? _splitResult;

  /// Records this form's fingerprints against the expense its save made, so
  /// the same file shared again is recognised.
  void _rememberSavedFingerprints(String expenseId) {
    final fps = [
      for (final f in documents)
        if (_fingerprints[f] case final fp?) fp,
    ];
    if (fps.isNotEmpty) _recordFingerprints?.call(fps, expenseId);
    // Keep both on the form is kept for the saved expense too, or its list
    // row and record would ask the same question straight away.
    if (_keptBoth.isNotEmpty) _recordKeptBoth?.call(expenseId, _keptBoth);
  }

  /// Run the check soon: after a receipt read, a file added or removed, or
  /// a change to vendor, amount, date or currency that the user has
  /// finished — never while the amount or the date is being typed, so the
  /// prompt doesn't flicker with each key.
  void _scheduleDuplicateCheck() {
    if (_duplicateLookup == null || !isCreate || isDisposed) return;
    _duplicateTimer?.cancel();
    _duplicateTimer = Timer(
      const Duration(milliseconds: 300),
      () => unawaited(checkDuplicates()),
    );
  }

  /// Looks for matches now; the newest call wins.
  Future<void> checkDuplicates() async {
    final lookup = _duplicateLookup;
    if (lookup == null || !isCreate || isDisposed) return;
    if (_focused.contains(ReceiptFillField.amount) ||
        _focused.contains(ReceiptFillField.date)) {
      return;
    }
    final generation = ++_duplicateGeneration;
    final files = <DuplicateFileProbe>[];
    for (final f in documents) {
      if (!_fingerprints.containsKey(f)) {
        _fingerprints[f] = await _fingerprintOf(f);
        if (generation != _duplicateGeneration || isDisposed) return;
      }
      int size;
      try {
        size = await f.length();
      } catch (_) {
        size = 0;
      }
      files.add(
        DuplicateFileProbe(
          name: f.fileName,
          size: size,
          fingerprint: _fingerprints[f],
        ),
      );
    }
    final d = draft;
    _duplicateKey = (d.vendorId, d.amount, d.date, d.currencyId);
    List<DuplicateMatch> found;
    try {
      // This form's own earlier attempt (a create the server refused, still
      // on the device) is no duplicate of it.
      found = await lookup(d, files, {..._keptBoth, ?recoveryTempId});
    } catch (_) {
      found = const [];
    }
    if (generation != _duplicateGeneration || isDisposed) return;
    // A Save tapped while the lookup ran may have written this form's create
    // (and its files' fingerprints) since: that is no duplicate either.
    final ownCreate = recoveryTempId;
    if (ownCreate != null) {
      found = [
        for (final m in found)
          if (m.expense.id != ownCreate) m,
      ];
    }
    final changed =
        found.length != _duplicates.length ||
        [
          for (var i = 0; i < found.length; i++)
            found[i].expense.id != _duplicates[i].expense.id ||
                found[i].reason != _duplicates[i].reason,
        ].any((x) => x);
    if (!changed) return;
    _duplicates = found;
    notifyListeners();
  }

  /// 32 MB at most: a bigger file is a scan nobody shares twice, and hashing
  /// it would hold the form.
  static Future<String?> _fingerprintOf(UploadSource f) async {
    try {
      final length = await f.length();
      if (length <= 0 || length > 32 * 1024 * 1024) return null;
      final bytes = await f.readRange(0, length);
      // Off the UI isolate past a photo's size, as `photoBytesToSend` does:
      // a 30 MB scan hashed inline holds the form for a visible moment.
      return length > 256 * 1024
          ? await compute(receiptFingerprint, bytes)
          : receiptFingerprint(bytes);
    } catch (_) {
      return null;
    }
  }

  @override
  void updateDraft(Expense next) {
    super.updateDraft(next);
    if (_duplicateLookup == null) return;
    final key = (next.vendorId, next.amount, next.date, next.currencyId);
    if (key != _duplicateKey) _scheduleDuplicateCheck();
  }

  // ── An expense for each receipt (invoiceninja/invoiceninja#2505) ─────

  /// Receipts for expenses of their own, entered one by one after this one:
  /// its Save opens New Expense on the first of them, with the rest behind it
  /// ([takeLaterReceipts]). One form each rather than a batch made in one go,
  /// so what was read from a receipt is seen before it is saved.
  final List<UploadSource> _laterReceipts;
  List<UploadSource> get laterReceipts => List.unmodifiable(_laterReceipts);

  @override
  Iterable<UploadSource> get documentsSetAside => _laterReceipts;

  bool get _mayMoveReceipts => isCreate && acceptsDocuments && !isSaving;

  /// Whether there are files here to make separate expenses of.
  bool get canSeparateReceipts => _mayMoveReceipts && documents.length > 1;

  /// Whether [joinReceipts] can take the [laterReceipts] back.
  bool get canJoinReceipts => _mayMoveReceipts && _laterReceipts.isNotEmpty;

  /// An expense for each file: this form keeps one — the one it was read
  /// from, else the first.
  void separateReceipts() {
    if (!canSeparateReceipts) return;
    final all = documents;
    final kept =
        readingReceipt ?? all.firstWhereOrNull(receiptWasRead) ?? all.first;
    final rest = [
      for (final source in all)
        if (source != kept) source,
    ];
    _laterReceipts.insertAll(0, rest);
    setDocumentsAside(rest);
  }

  /// Takes [separateReceipts] back: all of them are this expense's documents.
  void joinReceipts() {
    if (!canJoinReceipts) return;
    final rest = List.of(_laterReceipts);
    _laterReceipts.clear();
    addDocuments(rest);
  }

  /// Hands [laterReceipts] over to the next form.
  List<UploadSource> takeLaterReceipts() {
    final rest = List.of(_laterReceipts);
    _laterReceipts.clear();
    return rest;
  }

  /// Receipts still to enter are unsaved work, after this expense's own Save
  /// too: leaving for anywhere but the next one asks first.
  @override
  bool get isDirty => super.isDirty || _laterReceipts.isNotEmpty;

  // ── Receipt reading (docs/receipt-ocr.md) ───────────────────────────

  final ReceiptScanner? _receiptScanner;
  final Future<ReceiptFillContext> Function()? _receiptFillContext;
  bool _receiptSupported = false;

  /// Bumped by every new read, cancel, reset and dispose. Native OCR can't
  /// be stopped, so a result whose generation is stale is dropped instead.
  int _receiptGeneration = 0;
  UploadSource? _readingSource;
  bool _autoReadPending = false;
  bool _receiptFailed = false;

  /// Bumped as each save starts: a read that began before one never lands.
  int _saveCount = 0;

  /// Every read that changed the form, oldest first. Undo takes back the
  /// newest only; the markers come from whichever read filled a field.
  final List<_AppliedReceiptRead> _reads = [];
  bool _receiptBannerVisible = false;

  /// Fields the user has focus in — a half-typed value isn't in the draft
  /// yet, so a read must leave it alone ([noteReceiptFieldFocus]).
  final Set<ReceiptFillField> _focused = {};

  /// How many focus scopes report each field as focused
  /// ([noteReceiptFieldFocus]).
  final Map<ReceiptFillField, int> _focusScopes = {};

  /// Whether this form can read receipts: a device with an engine, a new
  /// expense, and a form not locked by a save.
  bool get canReadReceipt =>
      _receiptSupported && isCreate && !isSaving && acceptsDocuments;

  /// The file being read now, if any.
  UploadSource? get readingReceipt => _readingSource;
  bool get isReadingReceipt => _readingSource != null;

  /// Whether [source] has been read into the form (its row's Read button
  /// hides; Undo brings it back).
  bool receiptWasRead(UploadSource source) =>
      _reads.any((r) => r.source == source);

  /// Identifies the read the strip is about, so a screen reader hears each
  /// state of each read once.
  int get receiptReadId => _receiptGeneration;

  /// What the strip above the form says, if anything. Gone once the form
  /// can no longer take a receipt (saved, or the record already exists).
  ReceiptBannerState get receiptBannerState {
    if (!_receiptUiLive) return ReceiptBannerState.none;
    if (_downloadingDocument != null) return ReceiptBannerState.downloading;
    if (_readingSource != null) return ReceiptBannerState.reading;
    if (_receiptFailed) return ReceiptBannerState.failed;
    final last = _reads.lastOrNull;
    if (last == null && unreadSavedReceipt != null) {
      return ReceiptBannerState.unread;
    }
    if (!_receiptBannerVisible || last == null) return ReceiptBannerState.none;
    return last.filled.isEmpty
        ? ReceiptBannerState.vendorOnly
        : ReceiptBannerState.filled;
  }

  bool get showsReceiptBanner => receiptBannerState != ReceiptBannerState.none;
  bool get receiptReadFailed => receiptBannerState == ReceiptBannerState.failed;

  /// The newest read, while the strip shows it.
  ReceiptRead? get lastReceiptRead =>
      showsReceiptBanner && !isReadingReceipt ? _reads.lastOrNull?.read : null;

  /// What the newest read filled, and the form as that read left it — the
  /// strip shows these, not the live draft the user may have changed since.
  Map<ReceiptFillField, ReceiptConfidence> get receiptFilledFields =>
      _reads.lastOrNull?.filled ?? const {};
  Expense? get receiptFilledDraft => _reads.lastOrNull?.after;

  /// The receipt's vendor line when it matched none of the company's
  /// vendors — offered as a create at the vendor field until one is picked.
  String? get unmatchedReceiptVendor {
    if (!_receiptUiLive) return null;
    final read = _reads.lastOrNull?.read;
    final name = read?.scan.vendorName;
    if (name == null || read?.vendorId != null) return null;
    return draft.vendorId.isEmpty ? name : null;
  }

  /// "From receipt" on [field] while it still holds what the read put there
  /// (or the user is still in it), with how sure the read was.
  ReceiptConfidence? receiptMarker(ReceiptFillField field) {
    if (!_receiptUiLive) return null;
    final read = _reads.lastWhereOrNull((r) => r.filled.containsKey(field));
    if (read == null) return null;
    final confidence = read.filled[field];
    if (_focused.contains(field)) return confidence;
    return _value(draft, field) == _value(read.after, field)
        ? confidence
        : null;
  }

  /// Why [field]'s marker asks to be checked, and the read behind it — for
  /// the reason line under the field (`docs/receipt-ocr.md`). Null when [receiptMarker] is, or the read was sure.
  ({ReceiptCheckReason reason, ReceiptRead read, ReceiptArithmetic? sums})?
  receiptCheck(ReceiptFillField field) {
    if (receiptMarker(field) != ReceiptConfidence.check) return null;
    final r = _reads.lastWhereOrNull((r) => r.filled.containsKey(field));
    final reason = r?.reasons[field];
    if (r == null || reason == null) return null;
    return (reason: reason, read: r.read, sums: r.arithmetic);
  }

  /// The newest read's cross-checks, for the strip's one line: totals that
  /// match, or how many values to check and taxes not filled.
  ReceiptArithmetic? get receiptArithmetic =>
      showsReceiptBanner && !isReadingReceipt
      ? _reads.lastOrNull?.arithmetic
      : null;

  /// Taxes the newest read found and did not fill because they failed a
  /// check, offered under the taxes with Use — while the form can still
  /// take one.
  List<OfferedReceiptTax> get receiptOfferedTaxes {
    if (!_receiptUiLive || isReadingReceipt) return const [];
    final r = _reads.lastOrNull;
    if (r == null || r.offered.isEmpty || _freeTaxSlot(r) == null) {
      return const [];
    }
    return List.unmodifiable(r.offered);
  }

  /// Every tax the newest read found and did not fill, whether or not a
  /// slot is free for a Use: the strip names them, so a tax with nowhere to
  /// go (every enabled tier taken) is never dropped without a word.
  List<OfferedReceiptTax> get receiptTaxesNotFilled {
    if (!_receiptUiLive || isReadingReceipt) return const [];
    return List.unmodifiable(_reads.lastOrNull?.offered ?? const []);
  }

  /// The tax slot under which [receiptOfferedTaxes] are drawn: the one a
  /// Use fills.
  ReceiptFillField? get receiptOfferSlot {
    if (receiptOfferedTaxes.isEmpty) return null;
    return _freeTaxSlot(_reads.last);
  }

  ReceiptFillField? _freeTaxSlot(_AppliedReceiptRead r) {
    final d = draft;
    final slots = [
      (ReceiptFillField.tax1, d.taxName1, d.taxRate1, d.taxAmount1),
      (ReceiptFillField.tax2, d.taxName2, d.taxRate2, d.taxAmount2),
      (ReceiptFillField.tax3, d.taxName3, d.taxRate3, d.taxAmount3),
    ].take(r.taxTiers);
    for (final (slot, name, rate, amount) in slots) {
      if (name.isEmpty && rate == Decimal.zero && amount == Decimal.zero) {
        return slot;
      }
    }
    return null;
  }

  /// Puts [offer] in the first empty tax slot, By amount as printed, marked
  /// From receipt; Undo takes it back with the rest of the read.
  void useReceiptOfferedTax(OfferedReceiptTax offer) {
    if (isSaving) return;
    final r = _reads.lastOrNull;
    if (r == null || !r.offered.contains(offer)) return;
    final slot = _freeTaxSlot(r);
    final amount = offer.tax.amount;
    if (slot == null || amount == null) return;
    final was = draft;
    var d = was;
    // The receipt's total includes its tax, as the read itself would have —
    // while the amount is still the one it read. Set before any By rate tax
    // is frozen into an amount, so that amount is what the tax comes to on
    // the total as it now reads.
    if (!_userTouchedInclusive &&
        r.filled.containsKey(ReceiptFillField.amount) &&
        d.amount == r.after.amount) {
      d = d.copyWith(usesInclusiveTaxes: true);
    }
    if (!d.calculateTaxByAmount) {
      // A tax already in By rate keeps what it comes to, as an amount.
      d = d.copyWith(
        calculateTaxByAmount: true,
        taxAmount1: d.taxAmount1Computed,
        taxAmount2: d.taxAmount2Computed,
        taxAmount3: d.taxAmount3Computed,
        taxRate1: Decimal.zero,
        taxRate2: Decimal.zero,
        taxRate3: Decimal.zero,
      );
    }
    d = switch (slot) {
      ReceiptFillField.tax1 => d.copyWith(
        taxName1: offer.label,
        taxAmount1: amount,
      ),
      ReceiptFillField.tax2 => d.copyWith(
        taxName2: offer.label,
        taxAmount2: amount,
      ),
      _ => d.copyWith(taxName3: offer.label, taxAmount3: amount),
    };
    r.offered = [...r.offered]..remove(offer);
    r.filled[slot] = ReceiptConfidence.sure;
    // What Undo takes back: the slot Use filled, the read's own slots the
    // user left alone (as Use converted them), and the mode and switch.
    // A slot the user typed into keeps its own value in `after`, so Undo
    // sees it as theirs and leaves it.
    var after = r.after.copyWith(
      calculateTaxByAmount: d.calculateTaxByAmount,
      usesInclusiveTaxes: d.usesInclusiveTaxes,
    );
    for (final f in const [
      ReceiptFillField.tax1,
      ReceiptFillField.tax2,
      ReceiptFillField.tax3,
    ]) {
      final ours =
          f == slot ||
          (r.filled.containsKey(f) && _value(was, f) == _value(r.after, f));
      if (!ours) continue;
      after = switch (f) {
        ReceiptFillField.tax1 => after.copyWith(
          taxName1: d.taxName1,
          taxRate1: d.taxRate1,
          taxAmount1: d.taxAmount1,
        ),
        ReceiptFillField.tax2 => after.copyWith(
          taxName2: d.taxName2,
          taxRate2: d.taxRate2,
          taxAmount2: d.taxAmount2,
        ),
        _ => after.copyWith(
          taxName3: d.taxName3,
          taxRate3: d.taxRate3,
          taxAmount3: d.taxAmount3,
        ),
      };
    }
    r.after = after;
    // The form either side of the first Use: the one that may turn the
    // user's own By rate taxes into amounts and switch inclusive on, which
    // Undo puts back with the read.
    if (r.beforeUse == null) {
      r.beforeUse = was;
      r.afterUse = d;
    }
    updateDraft(d);
  }

  static Object? _value(Expense e, ReceiptFillField f) => switch (f) {
    ReceiptFillField.amount => e.amount,
    ReceiptFillField.date => e.date,
    ReceiptFillField.vendor => e.vendorId,
    ReceiptFillField.currency => e.currencyId,
    ReceiptFillField.tax1 => (e.taxName1, e.taxRate1, e.taxAmount1),
    ReceiptFillField.tax2 => (e.taxName2, e.taxRate2, e.taxAmount2),
    ReceiptFillField.tax3 => (e.taxName3, e.taxRate3, e.taxAmount3),
    ReceiptFillField.notes => e.privateNotes,
  };

  /// A field gained or lost focus. A read leaves a focused field alone, and
  /// its marker stays until the user leaves it — so the form doesn't shift
  /// under a finger mid-edit.
  ///
  /// Counted per field, because one field can be reported by more than one
  /// scope: the Amount card's amount and taxes are one field for a read but
  /// sit in two scopes (the date is drawn between them). Focus moving from
  /// one scope to the other reports the gain before the loss, so a plain set
  /// would end with the field forgotten while the user is still in it.
  void noteReceiptFieldFocus(ReceiptFillField field, bool focused) {
    final before = _focusScopes[field] ?? 0;
    final after = focused ? before + 1 : (before - 1).clamp(0, before);
    _focusScopes[field] = after;
    final changed = focused
        ? (after > 0 && _focused.add(field))
        : (after == 0 && _focused.remove(field));
    final sourced = ExpenseSourcedField.values.where(
      (f) => _receiptFieldOf(f) == field,
    );
    // Leaving a field whose held label is not what it holds now redraws it.
    var heldOne = false;
    if (changed) {
      final now = _currentValueSources();
      for (final f in sourced) {
        heldOne |= !focused && _heldSources[f] != now[f];
        if (focused) {
          _heldSources[f] = now[f];
        } else {
          _heldSources.remove(f);
        }
      }
    }
    if (changed &&
        !focused &&
        (_reads.any((r) => r.filled.containsKey(field)) || heldOne)) {
      notifyListeners();
    }
    if (changed &&
        !focused &&
        (field == ReceiptFillField.amount || field == ReceiptFillField.date)) {
      _scheduleDuplicateCheck();
    }
  }

  /// Whether the engine still answers; a later "unsupported" (no OCR
  /// language after all) hides the Read buttons.
  Future<bool> _engineReady(ReceiptScanner scanner) async {
    final ok = await scanner.isSupported();
    if (isDisposed) return false;
    if (ok != _receiptSupported) {
      _receiptSupported = ok;
      notifyListeners();
    }
    return ok;
  }

  /// Read the first readable file of [added] when nobody has typed into the
  /// form yet — however the file arrived (Scan Receipt, a share, a drop, the
  /// tiles). A form already holding the user's content, a clone, a prefilled
  /// draft, or one that has read a receipt already waits for the Read button.
  Future<void> autoReadReceipt(Iterable<UploadSource> added) async {
    final scanner = _receiptScanner;
    if (scanner == null || _autoReadPending) return;
    // Two batches arriving together (a share and a drop) read one file, not
    // two racing each other into the same blank fields.
    _autoReadPending = true;
    try {
      // The engine's answer may not be in yet when the form opens with a file.
      if (!await _engineReady(scanner)) return;
      bool pristine() =>
          !isDisposed &&
          canReadReceipt &&
          _readingSource == null &&
          _reads.isEmpty &&
          !prefilled &&
          draft == createBaseline;
      if (!pristine()) return;
      for (final source in added) {
        if (await ReceiptScanner.isReadable(source)) {
          if (!pristine() || !documents.contains(source)) return;
          await readReceipt(source);
          return;
        }
      }
    } finally {
      _autoReadPending = false;
    }
  }

  // ── Reading a saved expense's receipt ──────────────────────────────

  final Future<Uint8List> Function(String documentId)? _downloadDocument;

  /// The saved document being fetched to read, for the strip.
  Document? _downloadingDocument;

  bool _unreadDismissed = false;

  /// The date a saved expense's receipt printed, when it isn't the date the
  /// expense holds: offered under the date with Use, never filled — the
  /// expense's own date was set by a person or the mailbox.
  Date? _offeredDate;

  bool get _receiptUiLive => isCreate ? acceptsDocuments : !isDisposed;

  /// Whether this saved expense's own receipts can be read here: a device
  /// with an engine and a way to fetch the file.
  bool get canReadSavedReceipt =>
      _receiptSupported &&
      !isCreate &&
      !isSaving &&
      _downloadDocument != null &&
      _readingSource == null &&
      _downloadingDocument == null;

  /// Whether [doc] looks like a receipt the engine reads (by its type or
  /// name; the bytes decide once fetched).
  /// HEIC only where the engine reads it (`ReceiptScanner.isReadable`: not
  /// on Windows), or the button would offer a read that always fails.
  static bool isReadableDocument(Document doc) {
    final heic = kIsWeb || defaultTargetPlatform != TargetPlatform.windows
        ? '|heic|heif'
        : '';
    final t = '${doc.type} ${doc.name}'.toLowerCase();
    return RegExp('\\b(jpe?g|png|gif|webp$heic|pdf)\\b').hasMatch(t) ||
        RegExp(
          '\\.(jpe?g|png|gif|webp$heic|pdf)\$',
        ).hasMatch(doc.name.toLowerCase());
  }

  /// The document being fetched, for its row.
  Document? get downloadingDocument => _downloadingDocument;

  /// Whether [doc] was read into this form: only a read that landed, and
  /// not one undone since — a cancel, a read that found nothing or an Undo
  /// leaves the file to try again.
  bool savedReceiptWasRead(Document doc) =>
      _reads.any((r) => r.savedDocumentId == doc.id);

  /// The saved receipt the strip offers to read: on an expense with no
  /// amount yet (one the mailbox made, say), the first readable file not
  /// read here, until the user hides the offer.
  Document? get unreadSavedReceipt {
    if (_unreadDismissed || !canReadSavedReceipt || _reads.isNotEmpty) {
      return null;
    }
    if (draft.amount != Decimal.zero) return null;
    return draft.documents
        .where((d) => isReadableDocument(d) && !savedReceiptWasRead(d))
        .firstOrNull;
  }

  /// Close the offer to read an unread receipt.
  void dismissUnreadReceipt() {
    _unreadDismissed = true;
    notifyListeners();
  }

  /// The receipt's date when it differs from the saved expense's (see
  /// [_offeredDate]), while the field still holds what it held.
  Date? get offeredReceiptDate =>
      _receiptUiLive && _offeredDate != draft.date ? _offeredDate : null;

  /// Takes the receipt's date: the date field, From receipt.
  void useOfferedReceiptDate() {
    final date = _offeredDate;
    final r = _reads.lastOrNull;
    if (date == null || r == null || isSaving) return;
    _offeredDate = null;
    var d = draft.copyWith(date: date);
    if (_paymentDateFollowsDate && d.paymentDate != null) {
      d = d.copyWith(paymentDate: date);
    }
    r.filled[ReceiptFillField.date] = ReceiptConfidence.sure;
    r.after = r.after.copyWith(date: date, paymentDate: d.paymentDate);
    updateDraft(d);
  }

  /// Fetch [doc] and read it into this saved expense's blank, untouched
  /// fields. Needs a connection: the outbox keeps no copy of an uploaded
  /// file. Nothing is saved until Save.
  Future<void> readSavedReceipt(Document doc) async {
    final scanner = _receiptScanner;
    final download = _downloadDocument;
    if (scanner == null || download == null || isCreate) return;
    // The engine's answer first: it is what [canReadSavedReceipt] reads.
    if (!await _engineReady(scanner) || !canReadSavedReceipt) return;
    final generation = ++_receiptGeneration;
    // A Save tapped while the file downloads stops the read, as one tapped
    // while the engine reads does.
    final saves = _saveCount;
    _downloadingDocument = doc;
    _receiptFailed = false;
    _receiptBannerVisible = false;
    notifyListeners();
    Uint8List bytes;
    try {
      bytes = await download(doc.id);
    } catch (e) {
      if (generation != _receiptGeneration || isDisposed) return;
      _downloadingDocument = null;
      _receiptFailed = true;
      // Only a fetch that never reached the server is "needs a connection";
      // a refusal (a deleted file, a 403) is a read that failed.
      _savedReadOffline = e is NetworkException;
      notifyListeners();
      return;
    }
    if (generation != _receiptGeneration || isDisposed) return;
    _downloadingDocument = null;
    _savedReadOffline = false;
    final source = BytesUploadSource(bytes, doc.name);
    if (!await ReceiptScanner.isReadable(source)) {
      if (generation != _receiptGeneration || isDisposed) return;
      _receiptFailed = true;
      notifyListeners();
      return;
    }
    await _read(source, saved: true, savedDocumentId: doc.id, saves: saves);
  }

  /// The last fetch of a saved receipt failed, most likely offline.
  bool _savedReadOffline = false;
  bool get savedReceiptNeedsConnection =>
      _savedReadOffline && receiptBannerState == ReceiptBannerState.failed;

  /// Read [source] and fill the form's blank, untouched fields from it.
  Future<void> readReceipt(UploadSource source) => _read(source, saved: false);

  Future<void> _read(
    UploadSource source, {
    required bool saved,
    String? savedDocumentId,
    int? saves,
  }) async {
    final scanner = _receiptScanner;
    if (scanner == null || !await _engineReady(scanner)) return;
    if (saved ? isCreate : !canReadReceipt) return;
    final generation = ++_receiptGeneration;
    saves ??= _saveCount;
    _readingSource = source;
    _receiptFailed = false;
    // The strip is about this read now, not the one before it.
    _receiptBannerVisible = false;
    notifyListeners();
    final read = await scanner.scan(source, companyId);
    ReceiptFillContext? ctx;
    if (read != null) {
      try {
        ctx = await _receiptFillContext?.call();
      } catch (_) {
        ctx = null;
      }
    }
    if (generation != _receiptGeneration || isDisposed) return;
    _readingSource = null;
    // The form moved on while the engine read: a save started (or is done),
    // the record turned out to exist, the file was removed. Nothing lands.
    if (isSaving ||
        _saveCount != saves ||
        (!saved && (!acceptsDocuments || !documents.contains(source)))) {
      notifyListeners();
      return;
    }
    if (read == null || ctx == null) {
      // A read that found nothing may be the engine latching off.
      if (read == null) await _engineReady(scanner);
      if (generation != _receiptGeneration || isDisposed) return;
      _receiptFailed = true;
      notifyListeners();
      return;
    }
    final before = draft;
    final result = fillExpenseFromReceipt(
      draft: before,
      baseline: createBaseline,
      // A saved expense's date is never replaced: it is offered instead.
      prefilled: saved || prefilled,
      read: read,
      ctx: ctx,
      paymentDateFollowsDate: _paymentDateFollowsDate,
      userChoseInclusive: _userTouchedInclusive,
      busy: _focused,
    );
    final datePrinted = read.scan.date?.value;
    if (result.filled.isEmpty &&
        result.offeredTaxes.isEmpty &&
        !(saved && datePrinted != null && datePrinted != before.date) &&
        _unmatchedVendorOf(read, before) == null) {
      _receiptFailed = true;
      notifyListeners();
      return;
    }
    _reads.add(
      _AppliedReceiptRead(
        source: source,
        read: read,
        filled: result.filled,
        before: before,
        after: result.draft,
        inclusiveTouchedBefore: _userTouchedInclusive,
        reasons: result.reasons,
        offered: result.offeredTaxes,
        arithmetic: result.arithmetic,
        taxTiers: ctx.enabledTaxTiers.clamp(0, 3),
        savedDocumentId: savedDocumentId,
      ),
    );
    // A saved read whose one finding is another date has nothing for the
    // strip to say (no value, no Undo): the date's own offer says it.
    _receiptBannerVisible =
        result.filled.isNotEmpty ||
        result.offeredTaxes.isNotEmpty ||
        _unmatchedVendorOf(read, before) != null;
    final printed = read.scan.date?.value;
    _offeredDate = saved && printed != null && printed != before.date
        ? printed
        : null;
    if (result.draft != before) {
      // Through updateDraft, not seedCreateDefault: what a receipt says is
      // the user's content, and makes the form dirty.
      updateDraft(result.draft);
      if (result.draft.vendorId != before.vendorId) {
        unawaited(_followVendorCategory());
      }
    } else {
      notifyListeners();
    }
  }

  /// The vendor line [read] offers to create on [d], if any.
  static String? _unmatchedVendorOf(ReceiptRead read, Expense d) =>
      read.vendorId == null && d.vendorId.isEmpty ? read.scan.vendorName : null;

  /// Stop waiting for the read in progress; its result will be dropped.
  void cancelReceiptRead() {
    _receiptGeneration++;
    _readingSource = null;
    _downloadingDocument = null;
    notifyListeners();
  }

  /// Close the strip; the fields keep their values and markers.
  void dismissReceiptBanner() {
    _receiptBannerVisible = false;
    _receiptFailed = false;
    notifyListeners();
  }

  /// Put back what the newest read changed — each field only while it still
  /// holds the read's value, so an edit made since is kept — together with
  /// what came with it (tax mode, the inclusive switch, the exchange rate,
  /// a payment date that followed the date). An earlier read stays.
  void undoReceiptRead() {
    if (isSaving || _reads.isEmpty) return;
    final r = _reads.removeLast();
    _offeredDate = null;
    final before = r.before;
    final after = r.after;
    var d = draft;
    bool same(ReceiptFillField f) =>
        r.filled.containsKey(f) && _value(d, f) == _value(after, f);
    if (same(ReceiptFillField.amount)) {
      d = d.copyWith(amount: before.amount);
      if (d.invoiceCurrencyId.isNotEmpty) {
        d = d.copyWith(foreignAmount: d.amount * d.exchangeRate);
      }
    }
    if (same(ReceiptFillField.date)) {
      d = d.copyWith(date: before.date);
      if (d.paymentDate == after.paymentDate) {
        d = d.copyWith(paymentDate: before.paymentDate);
      }
    }
    if (same(ReceiptFillField.vendor)) {
      d = d.copyWith(vendorId: before.vendorId);
    }
    if (same(ReceiptFillField.currency)) {
      d = d.copyWith(currencyId: before.currencyId);
      // The rate the read moved goes back only if nobody set one since; the
      // converted amount follows whatever amount the form holds now.
      if (d.exchangeRate == after.exchangeRate) {
        d = d.copyWith(exchangeRate: before.exchangeRate);
      }
      if (d.invoiceCurrencyId.isNotEmpty) {
        d = d.copyWith(foreignAmount: d.amount * d.exchangeRate);
      }
    }
    // A Use froze the user's own By rate taxes into amounts worked out on
    // the total as read, and may have switched inclusive on. With the read
    // going, each such tax the user hasn't changed since goes back to its
    // rate, and once all have, the mode and the switch go back to what the
    // read left — so no amount is left over a total that is gone.
    var modeAfter = after;
    final preUse = r.beforeUse;
    final postUse = r.afterUse;
    if (preUse != null && postUse != null) {
      var allBack = true;
      for (final f in const [
        ReceiptFillField.tax1,
        ReceiptFillField.tax2,
        ReceiptFillField.tax3,
      ]) {
        if (r.filled.containsKey(f)) continue;
        if (_value(preUse, f) == _value(postUse, f)) continue;
        if (_value(d, f) != _value(postUse, f)) {
          allBack = false;
          continue;
        }
        d = switch (f) {
          ReceiptFillField.tax1 => d.copyWith(
            taxName1: preUse.taxName1,
            taxRate1: preUse.taxRate1,
            taxAmount1: preUse.taxAmount1,
          ),
          ReceiptFillField.tax2 => d.copyWith(
            taxName2: preUse.taxName2,
            taxRate2: preUse.taxRate2,
            taxAmount2: preUse.taxAmount2,
          ),
          _ => d.copyWith(
            taxName3: preUse.taxName3,
            taxRate3: preUse.taxRate3,
            taxAmount3: preUse.taxAmount3,
          ),
        };
      }
      if (allBack) {
        if (d.calculateTaxByAmount == postUse.calculateTaxByAmount) {
          d = d.copyWith(calculateTaxByAmount: preUse.calculateTaxByAmount);
        }
        if (_userTouchedInclusive == r.inclusiveTouchedBefore &&
            d.usesInclusiveTaxes == postUse.usesInclusiveTaxes) {
          d = d.copyWith(usesInclusiveTaxes: preUse.usesInclusiveTaxes);
        }
        modeAfter = preUse;
      }
    }
    final taxSlots = [
      ReceiptFillField.tax1,
      ReceiptFillField.tax2,
      ReceiptFillField.tax3,
    ].where(r.filled.containsKey).toList();
    if (taxSlots.isNotEmpty) {
      // Every slot the read filled still as it left it: the whole tax block
      // goes back, mode and switch with it. One slot edited since: only the
      // untouched slots clear, and the mode the user is working in stays.
      final untouched = taxSlots.where(same).toList();
      for (final slot in untouched) {
        d = switch (slot) {
          ReceiptFillField.tax1 => d.copyWith(
            taxName1: before.taxName1,
            taxRate1: before.taxRate1,
            taxAmount1: before.taxAmount1,
          ),
          ReceiptFillField.tax2 => d.copyWith(
            taxName2: before.taxName2,
            taxRate2: before.taxRate2,
            taxAmount2: before.taxAmount2,
          ),
          _ => d.copyWith(
            taxName3: before.taxName3,
            taxRate3: before.taxRate3,
            taxAmount3: before.taxAmount3,
          ),
        };
      }
      // A tax of the user's own (a slot the read didn't fill that differs
      // from before it) is in the mode it is in now — Use may have turned
      // its rate into an amount — so the mode stays.
      final ownTax =
          [
            ReceiptFillField.tax1,
            ReceiptFillField.tax2,
            ReceiptFillField.tax3,
          ].any(
            (f) =>
                !r.filled.containsKey(f) && _value(d, f) != _value(before, f),
          );
      if (untouched.length == taxSlots.length && !ownTax) {
        if (d.calculateTaxByAmount == modeAfter.calculateTaxByAmount) {
          d = d.copyWith(calculateTaxByAmount: before.calculateTaxByAmount);
        }
        if (_userTouchedInclusive == r.inclusiveTouchedBefore &&
            d.usesInclusiveTaxes == modeAfter.usesInclusiveTaxes) {
          d = d.copyWith(usesInclusiveTaxes: before.usesInclusiveTaxes);
        }
      }
    }
    if (same(ReceiptFillField.notes)) {
      d = d.copyWith(privateNotes: before.privateNotes);
    }
    _receiptBannerVisible = false;
    _receiptFailed = false;
    final vendorChanged = d.vendorId != draft.vendorId;
    updateDraft(d);
    if (vendorChanged) unawaited(_followVendorCategory());
  }

  void _clearReceiptRead() {
    _reads.clear();
    _receiptBannerVisible = false;
    _receiptFailed = false;
    _offeredDate = null;
  }

  /// After Save on a form that stays open (After Saving: Edit Record), the
  /// read is history: its strip, markers, Undo and date offer go, as they
  /// would on a reopened form.
  @override
  void adoptSavedRecord(Expense stored) {
    _receiptGeneration++;
    _readingSource = null;
    _downloadingDocument = null;
    _clearReceiptRead();
    super.adoptSavedRecord(stored);
  }

  @override
  Future<Expense?> save({bool background = false}) async {
    _saveCount++;
    return super.save(background: background);
  }

  @override
  void dispose() {
    _receiptGeneration++;
    _duplicateGeneration++;
    _duplicateTimer?.cancel();
    unawaited(_bankOriginSub?.cancel());
    _unregisterShareTarget?.call();
    discardFiles(_laterReceipts);
    _laterReceipts.clear();
    super.dispose();
  }

  /// Dirty is "differs from what the untouched form held", for every field
  /// at once — the billing view models' rule. The hand-kept list this
  /// replaced missed the date, the number and the assignee, so a new expense
  /// holding only those left without the Discard prompt. A form opened on a
  /// staged draft (a clone, a "New expense" from a vendor) holds unsaved
  /// content from the start. (Attached files count too — the base adds them.)
  @override
  bool draftIsNonEmpty() => draft != createBaseline || prefilled;

  /// The attached files are queued behind the create by the base
  /// ([GenericEditViewModel.save]), for every document-bearing entity.
  @override
  Future<SaveResult<Expense>> performSave() async {
    if (savesAsCreate) {
      final result = await repo.create(
        companyId: companyId,
        draft: draft,
        existingTempId: recoveryTempId,
      );
      rememberCreateTempId(result.entity.id);
      _rememberSavedFingerprints(result.entity.id);
      return result;
    }
    // The record the form opened on: a form opened before a link landed
    // sends the link's fields only where the user changed them.
    return repo.save(companyId: companyId, expense: draft, original: original);
  }

  void resetToEmpty() => reset(emptyDraft: emptyExpense());

  @override
  void reset({required Expense emptyDraft}) {
    _userTouchedInclusive = false;
    _splitDraft = null;
    _receiptGeneration++;
    _readingSource = null;
    _clearReceiptRead();
    discardFiles(_laterReceipts);
    _laterReceipts.clear();
    _duplicateGeneration++;
    _duplicateTimer?.cancel();
    _duplicates = const [];
    _keptBoth.clear();
    _fingerprints.clear();
    // Discard forgets the predictions and the user's own Should be invoiced:
    // the blank form predicts afresh from the vendor and client picked next.
    _vendorCategoryRequest++;
    _vendorCategoryId = '';
    _categoryPrediction = null;
    _billableRequest++;
    _billablePrediction = null;
    _billableClientId = '';
    _userTouchedBillable = false;
    super.reset(emptyDraft: emptyDraft);
    // The only way a rebased blank draft carries a payment date is the
    // company's mark-paid default being re-applied, which follows the date.
    // An edit form's reset restores the stored record, whose payment date is
    // the user's and never follows.
    _paymentDateFollowsDate = isCreate && draft.paymentDate != null;
  }

  bool _userTouchedInclusive = false;

  /// Whether [setDate] also moves the payment date. Set whenever the app fills
  /// the payment date in from the expense date — [markPaid], the company's
  /// mark-paid default in [seedCompanyDefaults], and that default's
  /// re-application on Discard ([reset]) — so never for a stored payment date
  /// on an existing expense. Cleared the moment the user edits the payment
  /// date themselves ([setPaymentDate]) or unticks Mark paid.
  bool _paymentDateFollowsDate = false;

  /// Seed a new expense from the company's Expense Settings — what React's
  /// `Create.tsx` and admin-portal's `ExpenseEntity` constructor do, and what
  /// the server does NOT do for a manually created expense (it applies these
  /// only in bank matching and the recurring cron). Without it every one of
  /// those settings toggles was inert here.
  ///
  /// The edit screen calls this only for a genuine new expense — never for a
  /// clone, which copies its source. Each default goes through
  /// [seedCreateDefault], so an untouched form stays clean and a Discard
  /// re-applies it, and each is skipped once the user has changed the field
  /// it would set.
  void seedCompanyDefaults(Company company) {
    final base = createBaseline;
    // An amount is net or gross by the mode it was typed in, so the mode is
    // the user's once there is one.
    if (!_userTouchedInclusive && draft.amount == Decimal.zero) {
      seedCreateDefault(
        (d) => d.copyWith(usesInclusiveTaxes: company.expenseInclusiveTaxes),
      );
    }
    // Same reasoning for rate vs amount entry: once a tax is entered, the
    // mode it was entered in is what it means.
    if (draft.calculateTaxByAmount == base.calculateTaxByAmount &&
        !_hasTaxEntered(draft)) {
      seedCreateDefault(
        (d) => d.copyWith(
          calculateTaxByAmount: company.calculateExpenseTaxByAmount,
        ),
      );
    }
    // The client's history, when it already landed, stands in place of the
    // company's default; the default is what a later client with no clear
    // history goes back to.
    if (_billablePrediction != null) {
      _billableBeforeHistory = company.markExpensesInvoiceable;
    } else if (draft.shouldBeInvoiced == base.shouldBeInvoiced) {
      seedCreateDefault(
        (d) => d.copyWith(shouldBeInvoiced: company.markExpensesInvoiceable),
      );
    }
    if (draft.invoiceDocuments == base.invoiceDocuments) {
      seedCreateDefault(
        (d) => d.copyWith(invoiceDocuments: company.invoiceExpenseDocuments),
      );
    }
    if (company.markExpensesPaid && !draft.isPaid) {
      final typeId = _usablePaymentTypeId(
        company.settings.defaultExpensePaymentTypeId,
      );
      final applied = seedCreateDefault((d) => _markedPaid(d, typeId));
      if (applied) _paymentDateFollowsDate = true;
    }
    _companyDefaultsSeeded = true;
    // A form opened on a vendor or client ("New expense" from one) predicts
    // from it now, over the company's defaults.
    if (draft.vendorId.isNotEmpty &&
        draft.categoryId.isEmpty &&
        _vendorCategoryId.isEmpty) {
      unawaited(_followVendorCategory());
    }
    if (draft.clientId.isNotEmpty && _billablePrediction == null) {
      unawaited(_followClientBillable());
    }
  }

  /// Seed a new expense entered from inside an invoice
  /// (docs/invoice-task-lines.md): it is [clientId]'s and will be invoiced, whatever the
  /// company's default or the client's history says. A default, not an edit,
  /// so the form stays clean and a receipt still fills it. Call it after
  /// [seedCompanyDefaults].
  void seedForInvoice({required String clientId}) {
    _userTouchedBillable = true;
    _billableRequest++;
    _billablePrediction = null;
    seedCreateDefault(
      (d) => d.copyWith(clientId: clientId, shouldBeInvoiced: true),
    );
  }

  /// Convert the expense into the currency it will be invoiced in, from the
  /// currency it holds now. The short form has no conversion fields, so this
  /// runs at each save; blank currencies are the company's, as on the server.
  /// The same currency, or a rate that can't be worked out, converts nothing.
  void convertForInvoice({
    required String invoiceCurrencyId,
    required String companyCurrencyId,
    required Map<String, Currency> currencies,
  }) {
    final from = draft.currencyId.isEmpty
        ? companyCurrencyId
        : draft.currencyId;
    final to = invoiceCurrencyId.isEmpty
        ? companyCurrencyId
        : invoiceCurrencyId;
    final rate = from == to
        ? null
        : crossCurrencyRate(
            currencies,
            fromExpenseCurrencyId: from,
            toInvoiceCurrencyId: to,
          );
    if (rate == null) {
      if (draft.invoiceCurrencyId.isNotEmpty) setInvoiceCurrencyId('');
      return;
    }
    updateDraft(
      draft.copyWith(
        invoiceCurrencyId: to,
        exchangeRate: rate,
        foreignAmount: draft.amount * rate,
      ),
    );
  }

  /// Tick "Mark paid": the payment date defaults to the expense's own date
  /// (today when it has none) — a receipt back-dated to last week was paid
  /// last week far more often than today — and the payment type to the
  /// company's default expense payment type. Until the user edits the
  /// payment date, changing the expense date moves it too ([setDate]).
  void markPaid({String? defaultPaymentTypeId}) {
    if (draft.paymentDate == null) _paymentDateFollowsDate = true;
    updateDraft(_markedPaid(draft, _usablePaymentTypeId(defaultPaymentTypeId)));
  }

  /// Untick "Mark paid": clears the whole payment-metadata triple.
  void unmarkPaid() {
    _paymentDateFollowsDate = false;
    updateDraft(
      draft.copyWith(
        paymentDate: null,
        paymentTypeId: '',
        transactionReference: '',
      ),
    );
  }

  static Expense _markedPaid(Expense d, String defaultPaymentTypeId) =>
      d.copyWith(
        paymentDate: d.paymentDate ?? d.date ?? Date.today(),
        paymentTypeId: d.paymentTypeId.isEmpty
            ? defaultPaymentTypeId
            : d.paymentTypeId,
      );

  /// The server's "no default" is `'0'` (`CompanySettings::
  /// $default_expense_payment_type_id`), not an empty string.
  static String _usablePaymentTypeId(String? id) =>
      (id == null || id.isEmpty || id == '0') ? '' : id;

  static bool _hasTaxEntered(Expense d) => [
    d.taxRate1,
    d.taxRate2,
    d.taxRate3,
    d.taxAmount1,
    d.taxAmount2,
    d.taxAmount3,
  ].any((v) => v != Decimal.zero);

  // ── Field setters ──────────────────────────────────────────────────

  void setVendorId(String v) {
    updateDraft(draft.copyWith(vendorId: v));
    unawaited(_followVendorCategory());
  }

  void setTagIds(List<String> ids) => updateDraft(draft.copyWith(tagIds: ids));
  void setClientId(String v) {
    updateDraft(draft.copyWith(clientId: v));
    unawaited(_followClientBillable());
  }

  /// The client picked for the expense, from its Client field or the Mileage
  /// dialog's Trip to client: one path, so both seed the same. Mirroring
  /// admin-portal, the invoice currency follows the client's currency when
  /// the form hasn't picked one yet (the expense is invoiced to the client in
  /// their currency), with the exchange rate from the expense's currency to
  /// it, so the converted amount is right at once. The rate is left as it is
  /// when it can't be resolved.
  void selectClient(
    Client? client, {
    required Map<String, Currency> currencies,
  }) {
    setClientId(client?.id ?? '');
    if (client == null ||
        client.currencyId.isEmpty ||
        draft.invoiceCurrencyId.isNotEmpty) {
      return;
    }
    setInvoiceCurrencyId(client.currencyId);
    final rate = crossCurrencyRate(
      currencies,
      fromExpenseCurrencyId: draft.currencyId,
      toInvoiceCurrencyId: client.currencyId,
    );
    if (rate != null) setExchangeRate(rate.toString());
  }

  void setProjectId(String v) => updateDraft(draft.copyWith(projectId: v));

  /// The user's own category: from here on the vendor doesn't change it.
  void setCategoryId(String v) {
    _vendorCategoryRequest++;
    _vendorCategoryId = '';
    _categoryPrediction = null;
    updateDraft(draft.copyWith(categoryId: v));
  }

  // ── Smarter defaults (docs/expense-value-sources.md) ─────────────────

  /// What the predictions read; null on an existing expense, which never
  /// predicts.
  final ExpenseHistoryLookup? _history;

  /// The category [_followVendorCategory] filled in, '' for none.
  String _vendorCategoryId = '';

  /// The prediction behind [_vendorCategoryId], the vendor it was made for
  /// and that vendor's name (for the label).
  CategoryPrediction? _categoryPrediction;
  String _categoryVendorId = '';
  String _categoryVendorName = '';

  /// Bumped by every vendor or category change, so an answer about a vendor
  /// the user has moved on from is dropped.
  int _vendorCategoryRequest = 0;

  /// The category prediction the form holds now, while the category is
  /// still the predicted one.
  CategoryPrediction? get categoryPrediction =>
      isCategoryFromVendor ? _categoryPrediction : null;

  /// Whether the category shown was predicted from the vendor (its history,
  /// or a bank rule matching its name).
  bool get isCategoryFromVendor =>
      isCreate &&
      _vendorCategoryId.isNotEmpty &&
      draft.categoryId == _vendorCategoryId;

  /// Fills a new expense's category from the vendor's history
  /// (`predictExpenseCategory`: the most used, else the last, else a bank
  /// rule matching the vendor's name). Only a blank category, or one
  /// predicted here before: never the user's own. Predicts from the device
  /// at once, then again once the vendor's newest page is fetched, changing
  /// the field only while it still holds the device's answer.
  Future<void> _followVendorCategory() async {
    final lookup = _history;
    if (lookup == null || !isCreate) return;
    final request = ++_vendorCategoryRequest;
    final vendorId = draft.vendorId;
    bool mayFill() =>
        !isDisposed &&
        request == _vendorCategoryRequest &&
        draft.vendorId == vendorId &&
        (draft.categoryId.isEmpty || draft.categoryId == _vendorCategoryId);
    if (!mayFill()) return;
    if (vendorId.isEmpty) {
      _applyVendorCategory(vendorId, null, '');
      return;
    }
    final first = await _predictVendorCategory(
      lookup,
      vendorId,
      lookup.vendorExpenses,
    );
    if (!mayFill()) return;
    _applyVendorCategory(vendorId, first.found, first.name);
    final fetched = lookup.fetchedVendorExpenses;
    if (fetched == null) return;
    final held = draft.categoryId;
    bool stillHeld() => mayFill() && draft.categoryId == held;
    List<Expense>? fresh;
    try {
      fresh = await fetched(vendorId);
    } catch (_) {
      fresh = null;
    }
    if (fresh == null || !stillHeld()) return;
    final history = fresh;
    final second = await _predictVendorCategory(
      lookup,
      vendorId,
      (_) async => history,
    );
    if (!stillHeld()) return;
    _applyVendorCategory(vendorId, second.found, second.name);
  }

  /// [_followVendorCategory]'s prediction from [history]; null when a lookup
  /// fails (a convenience: it fills nothing in).
  Future<({CategoryPrediction? found, String name})> _predictVendorCategory(
    ExpenseHistoryLookup lookup,
    String vendorId,
    Future<List<Expense>> Function(String vendorId) history,
  ) async {
    var name = '';
    try {
      final usable = await lookup.usableCategoryIds?.call();
      name = (await lookup.vendorName?.call(vendorId) ?? '').trim();
      final expenses = await history(vendorId);
      CategoryPrediction? predict({
        String last = '',
        List<TransactionRule> rules = const [],
      }) => predictExpenseCategory(
        vendorExpenses: expenses,
        isUsableCategory: usable?.contains,
        vendorId: vendorId,
        vendorName: name,
        lastCategoryId: last,
        rules: rules,
      );
      // The vendor's last category over all time, then the rules, are
      // read only when the past year holds no usable category.
      var found = predict();
      if (found == null) {
        final last = await lookup.lastVendorCategory?.call(vendorId) ?? '';
        found = predict(last: last);
        final rules = lookup.rules;
        if (found == null && rules != null) {
          found = predict(last: last, rules: await rules());
        }
      }
      return (found: found, name: name);
    } catch (_) {
      return (found: null, name: name);
    }
  }

  void _applyVendorCategory(
    String vendorId,
    CategoryPrediction? found,
    String name,
  ) {
    final id = found?.categoryId ?? '';
    final before = (
      _vendorCategoryId,
      _categoryPrediction,
      _categoryVendorId,
      _categoryVendorName,
    );
    _vendorCategoryId = id;
    _categoryPrediction = found;
    _categoryVendorId = vendorId;
    _categoryVendorName = name;
    if (draft.categoryId == id) {
      // The same category, on new evidence: only the label changes.
      notifyListeners();
      return;
    }
    // A default, not an edit: picking the vendor is what made the form dirty.
    final filled = seedCreateDefault(
      (d) => d.copyWith(categoryId: id),
      rememberForReset: false,
    );
    if (!filled) {
      _vendorCategoryId = before.$1;
      _categoryPrediction = before.$2;
      _categoryVendorId = before.$3;
      _categoryVendorName = before.$4;
    }
  }

  /// The prediction Should be invoiced holds, the client it was made for and
  /// that client's name (for the label).
  BillablePrediction? _billablePrediction;
  String _billableClientId = '';
  String _billableClientName = '';

  /// What the switch held before the client's history set it: where a later
  /// client with no clear history puts it back.
  bool _billableBeforeHistory = false;

  /// The user flipped Should be invoiced: no prediction moves it again.
  bool _userTouchedBillable = false;

  /// [seedCompanyDefaults] ran: the switch is where the company's default
  /// left it. A clone never gets there, so it keeps its source's value.
  bool _companyDefaultsSeeded = false;

  int _billableRequest = 0;

  /// The billable prediction the switch holds now.
  BillablePrediction? get billablePrediction =>
      _predictedBillableSource == null ? null : _billablePrediction;

  bool get _billableMayFollow =>
      isCreate &&
      !_userTouchedBillable &&
      (!prefilled || _companyDefaultsSeeded);

  /// Sets a new expense's Should be invoiced from the client's history
  /// (`predictBillable`: at least 3 expenses, 3 in 4 agreeing), never over
  /// the user's own choice. A client with no clear history puts back what
  /// the switch held before history set it. Predicts from the device at
  /// once, then again once the client's newest page is fetched, moving the
  /// switch only while it still holds the device's answer.
  Future<void> _followClientBillable() async {
    final lookup = _history;
    if (lookup == null || !_billableMayFollow) return;
    final request = ++_billableRequest;
    final clientId = draft.clientId;
    bool mayFill() =>
        !isDisposed &&
        request == _billableRequest &&
        draft.clientId == clientId &&
        _billableMayFollow;
    if (clientId.isEmpty) {
      if (mayFill()) _applyClientBillable(clientId, null, '');
      return;
    }
    final first = await _predictClientBillable(
      lookup,
      clientId,
      lookup.clientExpenses,
    );
    if (!mayFill()) return;
    _applyClientBillable(clientId, first.found, first.name);
    final fetched = lookup.fetchedClientExpenses;
    if (fetched == null) return;
    final held = draft.shouldBeInvoiced;
    bool stillHeld() => mayFill() && draft.shouldBeInvoiced == held;
    List<Expense>? fresh;
    try {
      fresh = await fetched(clientId);
    } catch (_) {
      fresh = null;
    }
    if (fresh == null || !stillHeld()) return;
    final history = fresh;
    final second = await _predictClientBillable(
      lookup,
      clientId,
      (_) async => history,
    );
    if (!stillHeld()) return;
    _applyClientBillable(clientId, second.found, second.name);
  }

  Future<({BillablePrediction? found, String name})> _predictClientBillable(
    ExpenseHistoryLookup lookup,
    String clientId,
    Future<List<Expense>> Function(String clientId) history,
  ) async {
    try {
      final found = predictBillable(await history(clientId));
      if (found == null) return (found: null, name: '');
      final name = (await lookup.clientName?.call(clientId) ?? '').trim();
      return (found: found, name: name);
    } catch (_) {
      return (found: null, name: '');
    }
  }

  void _applyClientBillable(
    String clientId,
    BillablePrediction? found,
    String name,
  ) {
    if (found == null) {
      final prediction = _billablePrediction;
      if (prediction == null) return;
      final predictedFor = _billableClientId;
      _billablePrediction = null;
      _billableClientId = '';
      final back = _billableBeforeHistory;
      if (draft.shouldBeInvoiced == back) {
        notifyListeners();
        return;
      }
      if (!seedCreateDefault(
        (d) => d.copyWith(shouldBeInvoiced: back),
        rememberForReset: false,
      )) {
        // Refused (a save under way): the switch still holds the
        // prediction, so it is still the history's, and a later client
        // with none puts back the default.
        _billablePrediction = prediction;
        _billableClientId = predictedFor;
        notifyListeners();
      }
      return;
    }
    final before = (
      _billablePrediction,
      _billableClientId,
      _billableClientName,
      _billableBeforeHistory,
    );
    if (_billablePrediction == null) {
      _billableBeforeHistory = draft.shouldBeInvoiced;
    }
    _billablePrediction = found;
    _billableClientId = clientId;
    _billableClientName = name;
    if (draft.shouldBeInvoiced == found.shouldBeInvoiced) {
      notifyListeners();
      return;
    }
    final value = found.shouldBeInvoiced;
    final filled = seedCreateDefault(
      (d) => d.copyWith(shouldBeInvoiced: value),
      rememberForReset: false,
    );
    if (!filled) {
      _billablePrediction = before.$1;
      _billableClientId = before.$2;
      _billableClientName = before.$3;
      _billableBeforeHistory = before.$4;
    }
  }

  void setCurrencyId(String v) => updateDraft(draft.copyWith(currencyId: v));

  /// Set the invoice currency. Clearing it resets the conversion (rate → 1,
  /// foreign → 0); setting it recomputes the foreign amount from the current
  /// rate. Mirrors React `AdditionalInfo` useEffect on `invoice_currency_id`.
  /// The edit screen separately seeds the exchange rate from the two
  /// currencies' base rates via [setExchangeRate].
  void setInvoiceCurrencyId(String v) {
    if (v.isEmpty) {
      updateDraft(
        draft.copyWith(
          invoiceCurrencyId: '',
          exchangeRate: Decimal.one,
          foreignAmount: Decimal.zero,
        ),
      );
      return;
    }
    final d = draft.copyWith(invoiceCurrencyId: v);
    updateDraft(d.copyWith(foreignAmount: d.amount * d.exchangeRate));
  }

  void setAssignedUserId(String v) =>
      updateDraft(draft.copyWith(assignedUserId: v));

  /// `number` is unique per company (`StoreExpenseRequest` / `UpdateExpenseRequest`).
  @override
  Map<String, String> uniqueNumbersOf(Expense record) => {
    'number': record.number,
  };

  /// `amount` is capped at `max:99999999999999` (`Store/UpdateExpenseRequest`).
  @override
  Map<String, SaveRuleError> serverRuleErrors() =>
      overServerMax({'amount': draft.amount});

  void setNumber(String v) => updateDraft(draft.copyWith(number: v));
  void setDate(Date? d) {
    var next = draft.copyWith(date: d);
    if (_paymentDateFollowsDate && d != null && next.paymentDate != null) {
      next = next.copyWith(paymentDate: d);
    }
    updateDraft(next);
  }

  /// The user's own payment date — from here on it no longer follows the
  /// expense date.
  void setPaymentDate(Date? d) {
    _paymentDateFollowsDate = false;
    updateDraft(draft.copyWith(paymentDate: d));
  }

  void setPaymentTypeId(String v) =>
      updateDraft(draft.copyWith(paymentTypeId: v));
  void setTransactionReference(String v) =>
      updateDraft(draft.copyWith(transactionReference: v));
  // No setters for `transaction_id` / `bank_id`: the link is made from the
  // transaction (Transactions → Convert / Link), and the form shows it read
  // only (`ExpenseEditBankingSection`).
  void setAmount(String input) {
    final amount =
        parseDecimal(input, useCommaAsDecimalPlace: useCommaAsDecimalPlace) ??
        Decimal.zero;
    var d = draft.copyWith(amount: amount);
    // Keep the converted (foreign) amount in step with the entered amount.
    if (d.invoiceCurrencyId.isNotEmpty) {
      d = d.copyWith(foreignAmount: amount * d.exchangeRate);
    }
    updateDraft(d);
  }

  /// The notes line the last [applyMileage] wrote, which the next one replaces
  /// while it is still there.
  String? _mileageNote;

  /// A trip worked out by distance: its cost is the amount, and [note] a line
  /// of the public notes — the ones that print where the expense is billed.
  void applyMileage({required Decimal amount, required String note}) {
    var d = draft.copyWith(
      amount: amount,
      publicNotes: notesWithMileage(
        draft.publicNotes,
        note,
        previous: _mileageNote,
      ),
    );
    if (d.invoiceCurrencyId.isNotEmpty) {
      d = d.copyWith(foreignAmount: amount * d.exchangeRate);
    }
    _mileageNote = note;
    updateDraft(d);
  }

  /// Editing the foreign amount back-computes the exchange rate
  /// (`foreign / amount`) — mirrors React's `foreign_amount` onChange.
  void setForeignAmount(String input) {
    final foreign =
        parseDecimal(input, useCommaAsDecimalPlace: useCommaAsDecimalPlace) ??
        Decimal.zero;
    var d = draft.copyWith(foreignAmount: foreign);
    if (d.amount != Decimal.zero) {
      d = d.copyWith(
        exchangeRate: (foreign / d.amount).toDecimal(
          scaleOnInfinitePrecision: 10,
        ),
      );
    }
    updateDraft(d);
  }

  void setExchangeRate(String input) {
    final rate =
        parseDecimal(
          input,
          zeroIsNull: true,
          useCommaAsDecimalPlace: useCommaAsDecimalPlace,
        ) ??
        Decimal.one;
    var d = draft.copyWith(exchangeRate: rate);
    if (d.invoiceCurrencyId.isNotEmpty) {
      d = d.copyWith(foreignAmount: d.amount * rate);
    }
    updateDraft(d);
  }

  void setTaxName1(String v) => updateDraft(draft.copyWith(taxName1: v));
  void setTaxName2(String v) => updateDraft(draft.copyWith(taxName2: v));
  void setTaxName3(String v) => updateDraft(draft.copyWith(taxName3: v));
  void setTaxRate1(String input) => updateDraft(
    draft.copyWith(
      taxRate1:
          parseDecimal(input, useCommaAsDecimalPlace: useCommaAsDecimalPlace) ??
          Decimal.zero,
    ),
  );
  void setTaxRate2(String input) => updateDraft(
    draft.copyWith(
      taxRate2:
          parseDecimal(input, useCommaAsDecimalPlace: useCommaAsDecimalPlace) ??
          Decimal.zero,
    ),
  );
  void setTaxRate3(String input) => updateDraft(
    draft.copyWith(
      taxRate3:
          parseDecimal(input, useCommaAsDecimalPlace: useCommaAsDecimalPlace) ??
          Decimal.zero,
    ),
  );
  void setTaxAmount1(String input) => updateDraft(
    draft.copyWith(
      taxAmount1:
          parseDecimal(input, useCommaAsDecimalPlace: useCommaAsDecimalPlace) ??
          Decimal.zero,
    ),
  );
  void setTaxAmount2(String input) => updateDraft(
    draft.copyWith(
      taxAmount2:
          parseDecimal(input, useCommaAsDecimalPlace: useCommaAsDecimalPlace) ??
          Decimal.zero,
    ),
  );
  void setTaxAmount3(String input) => updateDraft(
    draft.copyWith(
      taxAmount3:
          parseDecimal(input, useCommaAsDecimalPlace: useCommaAsDecimalPlace) ??
          Decimal.zero,
    ),
  );
  void setUsesInclusiveTaxes(bool v) {
    _userTouchedInclusive = true;
    updateDraft(draft.copyWith(usesInclusiveTaxes: v));
  }

  void setCalculateTaxByAmount(bool v) =>
      updateDraft(draft.copyWith(calculateTaxByAmount: v));

  /// A restored unsaved draft holds what the user had: its category and
  /// Should be invoiced are theirs, so nothing predicts over them and no
  /// history label claims them.
  @override
  void onUnsavedDraftRestored() {
    _vendorCategoryRequest++;
    _vendorCategoryId = '';
    _categoryPrediction = null;
    _billableRequest++;
    _billablePrediction = null;
    _billableClientId = '';
    _userTouchedBillable = true;
  }

  /// The user's own choice: from here on the client doesn't change it.
  void setShouldBeInvoiced(bool v) {
    _userTouchedBillable = true;
    _billableRequest++;
    updateDraft(draft.copyWith(shouldBeInvoiced: v));
  }

  void setInvoiceDocuments(bool v) =>
      updateDraft(draft.copyWith(invoiceDocuments: v));
  void setPublicNotes(String v) => updateDraft(draft.copyWith(publicNotes: v));
  void setPrivateNotes(String v) =>
      updateDraft(draft.copyWith(privateNotes: v));
  void setCustomValue1(String v) =>
      updateDraft(draft.copyWith(customValue1: v));
  void setCustomValue2(String v) =>
      updateDraft(draft.copyWith(customValue2: v));
  void setCustomValue3(String v) =>
      updateDraft(draft.copyWith(customValue3: v));
  void setCustomValue4(String v) =>
      updateDraft(draft.copyWith(customValue4: v));
}

/// What New Expense's smarter defaults read (`docs/expense-value-sources.md`):
/// the vendor's and client's recent expenses, the bank rules, the categories
/// that can still be picked and the names the labels say. All from the
/// device, bar the one fetch per session of a vendor's or client's newest
/// page, whose answer replaces the device's while the field still holds it.
class ExpenseHistoryLookup {
  const ExpenseHistoryLookup({
    required this.vendorExpenses,
    required this.clientExpenses,
    this.fetchedVendorExpenses,
    this.fetchedClientExpenses,
    this.lastVendorCategory,
    this.rules,
    this.usableCategoryIds,
    this.vendorName,
    this.clientName,
  });

  /// The vendor's recent expenses, newest first
  /// (`ExpenseRepository.expenseHistoryForVendor`).
  final Future<List<Expense>> Function(String vendorId) vendorExpenses;

  /// The client's (`ExpenseRepository.expenseHistoryForClient`).
  final Future<List<Expense>> Function(String clientId) clientExpenses;

  /// The vendor's recent expenses read again after the server's newest page
  /// of them landed (`ExpenseRepository.fetchedExpenseHistoryForVendor`);
  /// null when nothing was fetched, which leaves the device's answer.
  final Future<List<Expense>?> Function(String vendorId)? fetchedVendorExpenses;

  /// The client's (`ExpenseRepository.fetchedExpenseHistoryForClient`).
  final Future<List<Expense>?> Function(String clientId)? fetchedClientExpenses;

  /// The category of the vendor's newest expense that has one still in use,
  /// over all time (`ExpenseRepository.lastCategoryForVendor`): asked only
  /// when the past year holds none, so a vendor used once a year still
  /// fills.
  final Future<String?> Function(String vendorId)? lastVendorCategory;

  /// The company's bank rules, asked only for a vendor with no history.
  final Future<List<TransactionRule>> Function()? rules;

  /// The ids of the categories that can still be picked; null: any.
  final Future<Set<String>> Function()? usableCategoryIds;

  final Future<String> Function(String vendorId)? vendorName;
  final Future<String> Function(String clientId)? clientName;
}

/// Empty draft for new expenses. Defaults match admin-portal's create
/// factory: `exchange_rate = 1`, `date = today`, and the rest are zero /
/// empty until the user picks values. Currency cascades are seeded in the
/// edit screen's identity section: the vendor's currency → `currencyId` and
/// the client's currency → `invoiceCurrencyId` (each only when still empty).
Expense emptyExpense() => Expense(
  id: '',
  userId: '',
  assignedUserId: '',
  vendorId: '',
  invoiceId: '',
  clientId: '',
  bankId: '',
  invoiceCurrencyId: '',
  expenseCurrencyId: '',
  currencyId: '',
  categoryId: '',
  paymentTypeId: '',
  recurringExpenseId: '',
  privateNotes: '',
  publicNotes: '',
  transactionReference: '',
  transactionId: '',
  date: Date.today(),
  number: '',
  paymentDate: null,
  customValue1: '',
  customValue2: '',
  customValue3: '',
  customValue4: '',
  taxName1: '',
  taxName2: '',
  taxName3: '',
  projectId: '',
  entityType: '',
  amount: Decimal.zero,
  foreignAmount: Decimal.zero,
  exchangeRate: Decimal.one,
  taxAmount1: Decimal.zero,
  taxAmount2: Decimal.zero,
  taxAmount3: Decimal.zero,
  taxRate1: Decimal.zero,
  taxRate2: Decimal.zero,
  taxRate3: Decimal.zero,
  isDeleted: false,
  shouldBeInvoiced: false,
  invoiceDocuments: false,
  usesInclusiveTaxes: false,
  calculateTaxByAmount: false,
  updatedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
  createdAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
  archivedAt: null,
);

/// What the strip above New Expense says about a receipt read.
enum ReceiptBannerState {
  none,

  /// A saved expense's receipt is being fetched to read.
  downloading,
  reading,

  /// The read filled fields.
  filled,

  /// The read filled nothing but found a vendor the company doesn't have.
  vendorOnly,

  /// Nothing could be read.
  failed,

  /// A saved expense with no amount has a receipt nobody read here:
  /// offered.
  unread,
}

/// One read that changed the form: what it filled, and the form either side
/// of it, for the markers, the strip and Undo.
class _AppliedReceiptRead {
  _AppliedReceiptRead({
    required this.source,
    required this.read,
    required this.filled,
    required this.before,
    required this.after,
    required this.inclusiveTouchedBefore,
    this.reasons = const {},
    this.offered = const [],
    this.arithmetic,
    this.taxTiers = 0,
    this.savedDocumentId,
  });

  /// The saved document this read came from (Read receipt on a saved
  /// expense), else null.
  final String? savedDocumentId;

  final UploadSource source;
  final ReceiptRead read;
  final Map<ReceiptFillField, ReceiptConfidence> filled;
  final Expense before;

  /// What the read left — moved on by a Use of an offered tax, so Undo and
  /// the markers treat that tax as the read's.
  Expense after;

  final Map<ReceiptFillField, ReceiptCheckReason> reasons;

  /// Taxes the read found and didn't fill, still not used.
  List<OfferedReceiptTax> offered;

  /// The form just before and just after the first Use of an offered tax,
  /// for Undo to put back the user's own taxes that Use turned into amounts.
  Expense? beforeUse;
  Expense? afterUse;
  final ReceiptArithmetic? arithmetic;

  /// The company's expense tax tiers when the read landed.
  final int taxTiers;

  /// Whether the user had set the inclusive switch when the read landed —
  /// a change since means Undo leaves the switch alone.
  final bool inclusiveTouchedBefore;
}

/// Finds the saved expenses a new one may duplicate
/// (`ExpenseRepository.possibleDuplicates`, wired by the screen).
typedef DuplicateLookup =
    Future<List<DuplicateMatch>> Function(
      Expense candidate,
      List<DuplicateFileProbe> files,
      Set<String> dismissed,
    );
