import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart';

import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/domain/expenses/expense_split.dart';

/// What a field holds: its value as typed, and whether it is empty.
class _Typed {
  const _Typed(this.value, {this.blank = false});
  final Decimal value;
  final bool blank;
}

/// One expense of a split while it is being filled in.
class ExpenseSplitRow {
  ExpenseSplitRow._(this.id);

  /// Its key in the dialog: the row's own, whatever is removed above it.
  final int id;

  /// As typed; null until it is, when the row may take what is left.
  _Typed? _amount;

  /// The same for each of the expense's taxes.
  final List<_Typed?> _taxes = List.filled(kExpenseTaxTiers, null);

  String clientId = '';
  String projectId = '';
  String categoryId = '';
  String publicNotes = '';
  bool shouldBeInvoiced = false;
  bool showReceipt = false;

  /// Whether Should be invoiced is the user's own, so that a client picked
  /// or cleared leaves it alone.
  bool _invoicedIsTheirs = false;

  /// The picked client's own currency; null while the client is the form's.
  String? _clientCurrencyId;
}

/// What a split still needs, or [ready].
enum ExpenseSplitStatus {
  ready,

  /// An expense has no amount.
  amounts,

  /// [ExpenseSplitDraft.difference] is in no expense.
  left,

  /// The expenses come to [ExpenseSplitDraft.difference] more.
  over,

  /// Two taxes, and an expense whose own is not entered.
  taxesNeeded,

  /// An expense's tax is more than its amount.
  taxOver,

  /// The expenses' taxes don't come to the receipt's.
  taxLeft,
}

/// The Split receipt dialog's state: [whole], as the form has it, shared out
/// over [rows] and what is left out (docs/splitting-an-expense.md).
///
/// An amount nobody typed is the first such row's to fill: with one typed,
/// the other is what remains. Never a guess beyond that.
class ExpenseSplitDraft extends ChangeNotifier {
  ExpenseSplitDraft({
    required Expense whole,
    int precision = 2,
    Decimal? Function({required String from, required String to})? rateBetween,
  }) : _rateBetween = rateBetween {
    _take(whole, precision);
    _seed();
  }

  /// The form's expense, rounded to its currency ([roundedForSplit]).
  Expense get whole => _whole;
  late Expense _whole;
  late int _precision;
  late bool _sharesTax;
  final Decimal? Function({required String from, required String to})?
  _rateBetween;

  void _take(Expense whole, int precision) {
    _precision = precision;
    // Asked before the rounding, which makes a tax by rate one by amount.
    _sharesTax = sharesTaxByAmount(whole);
    _whole = roundedForSplit(whole, precision: precision);
  }

  final List<ExpenseSplitRow> _rows = [];
  List<ExpenseSplitRow> get rows => List.unmodifiable(_rows);
  int _nextId = 0;

  bool _leavesOut = false;
  _Typed? _leftOut;

  /// Whether the user has changed anything: Cancel asks first when so.
  bool get touched => _touched;
  bool _touched = false;

  int _seededId = 0;

  void _seed() {
    _rows.clear();
    _seededId = _nextId;
    _rows.add(
      ExpenseSplitRow._(_nextId++)
        ..clientId = _whole.clientId
        ..projectId = _whole.projectId
        ..categoryId = _whole.categoryId
        ..publicNotes = _whole.publicNotes
        ..shouldBeInvoiced = _whole.shouldBeInvoiced
        .._invoicedIsTheirs =
            _whole.shouldBeInvoiced || _whole.clientId.isNotEmpty,
    );
    _rows.add(ExpenseSplitRow._(_nextId++));
  }

  /// The form may have changed since the dialog was last open. A split nobody
  /// touched starts over from it; in one that was, the first expense follows
  /// the form where it still held the form's own value.
  void reopenOn(Expense whole, {int precision = 2}) {
    final before = _whole;
    _take(whole, precision);
    if (!_touched) {
      _seed();
    } else {
      if (_rows.first.id == _seededId) _follow(_rows.first, before);
      final tiers = taxTiers;
      for (final r in _rows) {
        for (var t = 0; t < kExpenseTaxTiers; t++) {
          // Its field is gone, so nothing could correct it.
          if (!tiers.contains(t)) r._taxes[t] = null;
        }
      }
      // The currency may be a coarser one now.
      settle();
    }
    notifyListeners();
  }

  void _follow(ExpenseSplitRow row, Expense before) {
    if (row.clientId == before.clientId && row.projectId == before.projectId) {
      row
        ..clientId = _whole.clientId
        ..projectId = _whole.projectId
        .._clientCurrencyId = null;
    } else {
      // Still the form's client of before: invoiced as the form had it then.
      row._clientCurrencyId ??= before.invoiceCurrencyId;
    }
    if (row.categoryId == before.categoryId) row.categoryId = _whole.categoryId;
    if (row.publicNotes == before.publicNotes) {
      row.publicNotes = _whole.publicNotes;
    }
    if (row.shouldBeInvoiced == before.shouldBeInvoiced) {
      row.shouldBeInvoiced = _whole.shouldBeInvoiced;
    }
  }

  void _changed() {
    _touched = true;
    notifyListeners();
  }

  // ── Rows ─────────────────────────────────────────────────────────────

  bool get canAddRow => _rows.length < kExpenseSplitMaxParts;

  void addRow() {
    if (!canAddRow) return;
    _rows.add(ExpenseSplitRow._(_nextId++));
    _changed();
  }

  /// Two expenses, or one beside what is left out, is the least a split is.
  bool get canRemoveRow => _rows.length > (_leavesOut ? 1 : 2);

  void removeRow(ExpenseSplitRow row) {
    if (!canRemoveRow) return;
    _rows.remove(row);
    _changed();
  }

  /// [value] as typed, or null for an emptied field. Empty is zero while the
  /// field is being typed in, so that it isn't filled under the user's hands;
  /// [settle] makes it one nobody typed.
  void setAmount(ExpenseSplitRow row, Decimal? value) {
    row._amount = _typed(value);
    _changed();
  }

  void setTax(ExpenseSplitRow row, int tier, Decimal? value) {
    row._taxes[tier] = _typed(value);
    _changed();
  }

  static _Typed _typed(Decimal? value) =>
      _Typed(value ?? Decimal.zero, blank: value == null);

  /// The user has left a field: an empty one takes what is left again, and
  /// one finer than the currency (63.965, from 127.93/2) shows what will be
  /// saved. Whether an empty one was filled, which the user hasn't seen yet.
  bool settle() {
    var changed = false;
    var filled = false;
    _Typed? settled(_Typed? t) {
      if (t == null) return null;
      if (t.blank) {
        changed = filled = true;
        return null;
      }
      if (t.value.scale <= _precision) return t;
      changed = true;
      return _Typed(_rounded(t.value));
    }

    for (final r in _rows) {
      r._amount = settled(r._amount);
      for (var i = 0; i < kExpenseTaxTiers; i++) {
        r._taxes[i] = settled(r._taxes[i]);
      }
    }
    _leftOut = settled(_leftOut);
    if (changed) notifyListeners();
    return filled;
  }

  Decimal _rounded(Decimal d) => d.round(scale: _precision);

  /// [currencyId] is the client's own currency. Another client's project goes:
  /// the server would move the expense back to that project's client.
  void setClient(
    ExpenseSplitRow row,
    String clientId, {
    String currencyId = '',
  }) {
    if (clientId != row.clientId) row.projectId = '';
    row.clientId = clientId;
    row._clientCurrencyId = currencyId;
    if (!row._invoicedIsTheirs) row.shouldBeInvoiced = clientId.isNotEmpty;
    _changed();
  }

  /// The currency [row] is invoiced in, where the form's own can't be the
  /// answer: it has none, or it is another client's.
  ({String currencyId, Decimal rate})? _invoiceIn(ExpenseSplitRow row) {
    final currency = row._clientCurrencyId;
    if (currency == null ||
        row.clientId.isEmpty ||
        row.clientId == _whole.clientId ||
        (_whole.clientId.isEmpty && _whole.invoiceCurrencyId.isNotEmpty)) {
      return null;
    }
    return (
      currencyId: currency,
      // As the form does: a rate that can't be worked out stays 1.
      rate: currency.isEmpty
          ? Decimal.one
          : _rateBetween?.call(from: _whole.currencyId, to: currency) ??
                Decimal.one,
    );
  }

  void setProject(ExpenseSplitRow row, String projectId) {
    row.projectId = projectId;
    _changed();
  }

  void setCategory(ExpenseSplitRow row, String categoryId) {
    row.categoryId = categoryId;
    _changed();
  }

  void setPublicNotes(ExpenseSplitRow row, String notes) {
    row.publicNotes = notes;
    _changed();
  }

  void setShouldBeInvoiced(ExpenseSplitRow row, {required bool value}) {
    row.shouldBeInvoiced = value;
    row._invoicedIsTheirs = true;
    _changed();
  }

  void setShowReceipt(ExpenseSplitRow row, {required bool value}) {
    row.showReceipt = value;
    _changed();
  }

  // ── What is left out ─────────────────────────────────────────────────

  bool get leavesOut => _leavesOut;

  void startLeavingOut() {
    _leavesOut = true;
    _changed();
  }

  /// Only while two expenses remain without it.
  bool get canStopLeavingOut => _rows.length > 1;

  void stopLeavingOut() {
    if (!canStopLeavingOut) return;
    _leavesOut = false;
    _leftOut = null;
    _changed();
  }

  void setLeftOut(Decimal? value) {
    _leftOut = _typed(value);
    _changed();
  }

  /// As its field holds it, like [amountOf].
  Decimal get leftOut => _leftOut?.value ?? _amounts().leftOut;

  // ── The numbers ──────────────────────────────────────────────────────

  Decimal get total => _whole.grossAmount;

  /// [row]'s amount as its field holds it: what was typed, else worked out.
  Decimal amountOf(ExpenseSplitRow row) =>
      row._amount?.value ?? _amounts().rows[_rows.indexOf(row)];

  ({List<Decimal> rows, Decimal leftOut}) _amounts() {
    final typed = [
      for (final t in [
        for (final r in _rows) r._amount,
        if (_leavesOut) _leftOut,
      ])
        t == null ? null : _rounded(t.value),
    ];
    final rest = typed.fold(total, (a, t) => a - (t ?? Decimal.zero));
    final holder = typed.any((t) => t != null) && rest.sign == total.sign
        ? typed.indexOf(null)
        : -1;
    final all = [
      for (final (i, t) in typed.indexed)
        i == holder ? rest : t ?? Decimal.zero,
    ];
    return (
      rows: all.sublist(0, _rows.length),
      leftOut: _leavesOut ? all.last : Decimal.zero,
    );
  }

  /// The taxes the expense has, by their place among its three.
  List<int> get taxTiers => [
    for (final (i, t) in expenseTaxAmounts(_whole).indexed)
      if (t != Decimal.zero) i,
  ];

  String taxName(int tier) =>
      [_whole.taxName1, _whole.taxName2, _whole.taxName3][tier];

  Decimal get taxTotal =>
      expenseTaxAmounts(_whole).fold(Decimal.zero, (a, b) => a + b);

  bool get sharesTax => _sharesTax;

  /// Whether every tax is still the one worked out, none typed over.
  bool get taxIsShared =>
      sharesTax && _rows.every((r) => r._taxes.every((t) => t == null));

  /// The tax [row] has now, or null while it has to be entered.
  Decimal? taxOf(ExpenseSplitRow row, int tier) =>
      row._taxes[tier]?.value ?? _taxes(tier)[_rows.indexOf(row)];

  /// Whether [row]'s tax is one of those [ExpenseSplitStatus.taxesNeeded] is
  /// waiting for.
  bool taxMissing(ExpenseSplitRow row, int tier) =>
      status == ExpenseSplitStatus.taxesNeeded && taxOf(row, tier) == null;

  List<Decimal?> _taxes(int tier) {
    final typed = [
      for (final r in _rows)
        switch (r._taxes[tier]) {
          null => null,
          final t => _rounded(t.value),
        },
    ];
    final rest = typed.fold(
      expenseTaxAmounts(_whole)[tier],
      (a, t) => a - (t ?? Decimal.zero),
    );
    final open = typed.where((t) => t == null).length;
    if (open == 0) return typed;
    if (!sharesTax) {
      // Only the receipt says which tax is whose, but the last one is what
      // the others leave.
      return open == 1 && !_leavesOut && rest.sign != -total.sign
          ? [for (final t in typed) t ?? rest]
          : typed;
    }
    final amounts = _amounts();
    final shares = shareByWeight(rest, [
      for (final (i, t) in typed.indexed)
        t == null ? amounts.rows[i] : Decimal.zero,
      amounts.leftOut,
    ], precision: _precision);
    return [for (final (i, t) in typed.indexed) t ?? shares[i]];
  }

  List<ExpenseSplitPart> _parts() {
    final amounts = _amounts().rows;
    final taxes = [for (var t = 0; t < kExpenseTaxTiers; t++) _taxes(t)];
    return [
      for (final (i, r) in _rows.indexed)
        ExpenseSplitPart(
          gross: amounts[i],
          taxes: [for (final tier in taxes) tier[i] ?? Decimal.zero],
          clientId: r.clientId,
          projectId: r.projectId,
          categoryId: r.categoryId,
          publicNotes: r.publicNotes,
          shouldBeInvoiced: r.shouldBeInvoiced,
          invoiceDocuments: r.shouldBeInvoiced && r.showReceipt,
          invoiceIn: _invoiceIn(r),
        ),
    ];
  }

  ExpenseSplitCheck get _check => checkExpenseSplit(
    _whole,
    _parts(),
    leftOut: _amounts().leftOut,
    precision: _precision,
  );

  /// How far the expenses are from the whole, for [ExpenseSplitStatus.left]
  /// and [ExpenseSplitStatus.over].
  Decimal get difference => _check.left.abs();

  ExpenseSplitStatus get status {
    final check = _check;
    if (check.left.sign == -total.sign && total != Decimal.zero) {
      return ExpenseSplitStatus.over;
    }
    switch (check.problem) {
      case ExpenseSplitProblem.nothingToSplit:
      case ExpenseSplitProblem.partAmount:
        return ExpenseSplitStatus.amounts;
      case ExpenseSplitProblem.leftOver:
        return ExpenseSplitStatus.left;
      case ExpenseSplitProblem.partTax:
      case ExpenseSplitProblem.taxLeftOver:
      case null:
        break;
    }
    if (taxTiers.any((t) => _taxes(t).any((v) => v == null))) {
      return ExpenseSplitStatus.taxesNeeded;
    }
    // More typed than the receipt has leaves another expense less than none:
    // the sum is what is wrong, not that expense.
    final overdrawn = taxTiers.any((tier) {
      final taxes = _taxes(tier);
      return _rows.indexed.any(
        (r) => r.$2._taxes[tier] == null && taxes[r.$1]!.sign == -total.sign,
      );
    });
    return switch (check.problem) {
      ExpenseSplitProblem.partTax when overdrawn => ExpenseSplitStatus.taxLeft,
      ExpenseSplitProblem.partTax => ExpenseSplitStatus.taxOver,
      ExpenseSplitProblem.taxLeftOver => ExpenseSplitStatus.taxLeft,
      _ => ExpenseSplitStatus.ready,
    };
  }

  /// The expenses to make. Only once [status] is ready.
  List<Expense> build({String Function(int part, int of)? partNote}) =>
      splitExpense(
        _whole,
        _parts(),
        leftOut: _amounts().leftOut,
        precision: _precision,
        partNote: partNote,
      );
}
