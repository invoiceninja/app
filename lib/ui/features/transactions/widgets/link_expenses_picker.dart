import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/domain/expenses/bank_link_claims.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/transactions/widgets/multi_pick_sheet.dart';
import 'package:admin/utils/bidi.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/utils/number_label.dart';

/// The expenses a transaction may be linked to ([pickLinkExpenses]): live,
/// with no transaction of their own, and not spoken for by a queued bank
/// change ([BankLinkClaims]). As React's picker, which lists
/// `expenses?match_transactions=true`.
List<Expense> linkableExpenses(
  Iterable<Expense> expenses,
  BankLinkClaims claims,
) => [
  for (final e in expenses)
    if (!e.isDeleted &&
        e.archivedAt == null &&
        e.transactionId.isEmpty &&
        !claims.expenseIds.contains(e.id))
      e,
];

/// [expenses] with those of [first] ahead of the rest, in [first]'s order;
/// the rest as they were.
List<Expense> expensesListedFirst(List<Expense> expenses, List<String> first) {
  if (first.isEmpty) return expenses;
  final byId = {for (final e in expenses) e.id: e};
  final ahead = [
    for (final id in first)
      if (byId[id] case final e?) e,
  ];
  final aheadIds = {for (final e in ahead) e.id};
  return [
    ...ahead,
    for (final e in expenses)
      if (!aheadIds.contains(e.id)) e,
  ];
}

/// A picker row's title: the expense's vendor, else "Expense" — never an
/// id, which for one not yet synced is a `tmp_` token.
String linkExpenseTitle(
  Expense e, {
  required Map<String, String> vendorNames,
  required String fallback,
}) {
  final vendor = vendorNames[e.vendorId] ?? '';
  return vendor.trim().isEmpty ? fallback : vendor;
}

/// A picker row's subtitle: `#number` (only once it has one), the date and
/// the gross amount (what the bank charged), each through [formatter] and
/// held left to right in a right-to-left layout ([rtl]).
String linkExpenseSubtitle(
  Expense e, {
  required Formatter? formatter,
  bool rtl = false,
}) {
  String value(String v) => rtl && v.isNotEmpty ? ltrIsolate(v) : v;
  final date = e.date;
  final amount =
      formatter?.money(
        e.grossAmount,
        currencyId: e.currencyId.isEmpty ? null : e.currencyId,
      ) ??
      e.grossAmount.toString();
  return [
    if (e.number.isNotEmpty && !e.number.startsWith('tmp_'))
      value(numberLabel(e.number)),
    if (date != null) value(formatter?.date(date.toIso()) ?? date.toIso()),
    if (amount.isNotEmpty) value(amount),
  ].join(' · ');
}

/// Whether a link picker is open: a second tap before the first sheet covers
/// the screen opens nothing.
bool _picking = false;

/// The multi-select picker of expenses to link to a transaction, shared by
/// the Transactions panel's Link expense and the review inbox's Choose
/// another… (docs/expense-review-inbox.md § Choose another). As React: a
/// multi-select with a running total, on each expense's gross amount (what
/// the bank charged). It opens at once on what the device holds, less the
/// claimed ([linkableExpenses]), and takes in the server's unlinked expenses
/// (`match_transactions=true`, page one) when they arrive. Null when the
/// user backs out, or when a picker is already open. [first] lists those
/// expenses ahead of the rest, in its order, none of them ticked (the review
/// inbox's runner-up, "1 other possible match").
Future<List<String>?> pickLinkExpenses(
  BuildContext context, {
  required String companyId,
  Formatter? formatter,
  List<String> initialSelected = const [],
  List<String> first = const [],
}) async {
  if (_picking) return null;
  _picking = true;
  final services = context.read<Services>();
  final title = context.tr('select_expenses');
  final fallbackTitle = context.tr('expense');
  final rtl = Directionality.of(context) == TextDirection.rtl;
  var vendorNames = const <String, String>{};
  final rows = ValueNotifier<List<Expense>>(const []);
  var open = true;
  const unlinked = {
    'match_transactions': {'true'},
  };
  Future<List<Expense>> read() async {
    final expenses = await services.expenses
        .watchPage(
          companyId: companyId,
          // A wide slice; the sheet's search filters it on the device.
          loadedPages: 20,
          states: const {EntityState.active},
          extraFilters: unlinked,
        )
        .first;
    final claims = await services.bankTransactions.linkClaims(
      companyId: companyId,
    );
    vendorNames = await services.vendors.headingNames(companyId: companyId);
    return expensesListedFirst(linkableExpenses(expenses, claims), first);
  }

  try {
    rows.value = await read();
    // The server's page, merged in once it lands; offline or refused, the
    // device's rows stand.
    unawaited(
      services.expenses
          .ensurePageLoaded(
            companyId: companyId,
            page: 1,
            extraFilters: unlinked,
          )
          .then((_) => read())
          .then((fresh) {
            if (open) rows.value = fresh;
          })
          .catchError((Object _) {}),
    );
    if (!context.mounted) return null;
    return await showMultiPickSheet<Expense>(
      context: context,
      title: title,
      items: rows.value,
      liveItems: rows,
      idOf: (e) => e.id,
      displayString: (e) => linkExpenseTitle(
        e,
        vendorNames: vendorNames,
        fallback: fallbackTitle,
      ),
      subtitleOf: (e) => linkExpenseSubtitle(e, formatter: formatter, rtl: rtl),
      amountOf: (e) => e.grossAmount,
      currencyOf: (e) => e.currencyId,
      formatter: formatter,
      initialSelected: initialSelected,
      addSelectAllButton: true,
    );
  } finally {
    open = false;
    _picking = false;
    rows.dispose();
  }
}
