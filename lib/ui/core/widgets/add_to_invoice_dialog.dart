import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/expense_lines_pref.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/task_lines_pref.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/domain/group_setting.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/domain/billing/invoice_line_grouping.dart';
import 'package:admin/domain/billing/invoice_lock.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/core/widgets/searchable_dropdown_field.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/form_save_scope.dart';
import 'package:admin/ui/features/billing_shared/add_unbilled/expense_billing.dart';
import 'package:admin/ui/features/billing_shared/add_unbilled/expense_line_descriptions.dart';
import 'package:admin/ui/features/billing_shared/add_unbilled/expense_lines_choice.dart';
import 'package:admin/ui/features/billing_shared/add_unbilled/task_lines_choice.dart';
import 'package:admin/ui/features/billing_shared/add_unbilled/unbilled_line_items.dart';
import 'package:admin/utils/number_label.dart';

/// Pick an existing editable invoice for the active [clientId] so a task /
/// expense / project's line items can be appended to it. Returns the chosen
/// [Invoice] (the caller appends the line items and routes to its edit screen,
/// where the normal outbox update applies) or null on cancel.
///
/// Mirrors `showMergeClientDialog` — a `SearchableDropdownField` inside an
/// `AlertDialog`. Offline-first, but not offline-*only*: it kicks off one
/// client-scoped page fetch on open, because the underlying stream is pure
/// Drift (`InvoiceRepository.watchForClient`) and a user who has never browsed
/// this client's invoices would otherwise be told "no records found".
Future<Invoice?> showAddToInvoiceDialog(
  BuildContext context, {
  required Services services,
  required String companyId,
  required String clientId,
  required Formatter formatter,

  /// The tasks being added, when they are: the dialog then asks how they
  /// become lines, and remembers the choice (`TaskLinesPref`) for the caller
  /// to read once it returns.
  List<Task>? tasks,
}) async {
  final choice = await showDialog<_AddToInvoiceChoice>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    builder: (ctx) => _AddToInvoiceDialog(
      services: services,
      companyId: companyId,
      clientId: clientId,
      formatter: formatter,
      tasks: tasks,
    ),
  );
  return choice?.invoice;
}

/// What the Add To Invoice dialog answers when expenses are being added: the
/// invoice, the markup to bill them at, and the line text typed for an
/// expense, by its id (a blank one was cleared; one not there is untouched).
/// How they become lines is remembered on the device (`ExpenseLinesPref`),
/// written on Add.
typedef AddExpensesToInvoiceChoice = ({
  Invoice invoice,
  Decimal markup,
  Map<String, String> descriptions,
});

/// [showAddToInvoiceDialog] for [expenses]: the dialog also asks how they
/// become lines and at what markup, seeded from the user's default
/// (Expense Settings) and changeable for this bill only.
Future<AddExpensesToInvoiceChoice?> showAddExpensesToInvoiceDialog(
  BuildContext context, {
  required Services services,
  required String companyId,
  required String clientId,
  required Formatter formatter,
  required List<Expense> expenses,
}) async {
  final defaultMarkup = await readExpenseMarkupDefault(services, companyId);
  if (!context.mounted) return null;
  final choice = await showDialog<_AddToInvoiceChoice>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    builder: (ctx) => _AddToInvoiceDialog(
      services: services,
      companyId: companyId,
      clientId: clientId,
      formatter: formatter,
      tasks: null,
      expenses: expenses,
      defaultMarkup: defaultMarkup,
    ),
  );
  if (choice == null) return null;
  return (
    invoice: choice.invoice,
    markup: choice.markup,
    descriptions: choice.descriptions,
  );
}

class _AddToInvoiceChoice {
  const _AddToInvoiceChoice(this.invoice, this.markup, this.descriptions);
  final Invoice invoice;
  final Decimal markup;
  final Map<String, String> descriptions;
}

/// [tasks] less those already on [invoice]: adding leaves those out, so the
/// line counts the choice shows leave them out too.
@visibleForTesting
List<Task> tasksNotOnInvoice(List<Task> tasks, Invoice? invoice) {
  if (invoice == null) return tasks;
  final on = {
    for (final l in invoice.lineItems)
      if ((l.taskId ?? '').isNotEmpty) l.taskId!,
  };
  return [
    for (final t in tasks)
      if (!on.contains(t.id)) t,
  ];
}

/// [expenses] less those already on [invoice]: adding leaves those out, so
/// the count, total and headings the dialog shows leave them out too.
@visibleForTesting
List<Expense> expensesNotOnInvoice(List<Expense> expenses, Invoice? invoice) {
  if (invoice == null) return expenses;
  final on = {
    for (final l in invoice.lineItems)
      if ((l.expenseId ?? '').isNotEmpty) l.expenseId!,
  };
  return [
    for (final e in expenses)
      if (!on.contains(e.id)) e,
  ];
}

class _AddToInvoiceDialog extends StatefulWidget {
  const _AddToInvoiceDialog({
    required this.services,
    required this.companyId,
    required this.clientId,
    required this.formatter,
    required this.tasks,
    this.expenses,
    this.defaultMarkup,
  });

  final Services services;
  final String companyId;
  final String clientId;
  final Formatter formatter;
  final List<Task>? tasks;

  /// The expenses being added, when they are: the dialog then asks how they
  /// become lines and at what markup.
  final List<Expense>? expenses;

  /// The user's default markup, which the markup starts from.
  final Decimal? defaultMarkup;

  @override
  State<_AddToInvoiceDialog> createState() => _AddToInvoiceDialogState();
}

class _AddToInvoiceDialogState extends State<_AddToInvoiceDialog> {
  Invoice? _selected;

  late TaskLineGrouping _taskLines = TaskLinesPref.read(widget.services);

  late ExpenseLineGrouping _expenseLines = ExpenseLinesPref.read(
    widget.services,
  );
  late String _markupText = expenseMarkupInputText(
    widget.defaultMarkup,
    widget.formatter,
  );

  /// What the user typed for a line, by expense id.
  final Map<String, String> _descriptions = {};

  /// For the headings each grouping prints; null until loaded.
  ({Map<String, String> categories, Map<String, String> vendors})?
  _expenseNames;

  /// The client and its group, for the currency the summary's total is in
  /// (client, then group, then company, as the Add items sheet has it).
  Client? _client;
  GroupSetting? _group;

  bool get _hasExpenses => widget.expenses?.isNotEmpty ?? false;

  Decimal? get _markup => expenseMarkupFromText(_markupText, widget.formatter);

  /// Every expense being added is already on the picked invoice: adding
  /// would add nothing, so Add waits and a line says why.
  bool get _nothingNew =>
      _hasExpenses &&
      _selected != null &&
      expensesNotOnInvoice(widget.expenses!, _selected).isEmpty;

  bool get _canAdd =>
      _selected != null && (!_hasExpenses || (_markup != null && !_nothingNew));

  void _add() {
    final selected = _selected;
    if (selected == null || !_canAdd) return;
    if (widget.tasks?.isNotEmpty ?? false) {
      TaskLinesPref.write(widget.services, _taskLines);
    }
    if (_hasExpenses) ExpenseLinesPref.write(widget.services, _expenseLines);
    Navigator.of(context).pop(
      _AddToInvoiceChoice(
        selected,
        _hasExpenses ? _markup! : Decimal.zero,
        Map.of(_descriptions),
      ),
    );
  }

  /// Hoisted, never rebuilt in `build`. `StreamBuilder` compares streams by
  /// identity, so a fresh `watchForClient(...)` per build resubscribes to the
  /// Drift query on every `setState` — and this widget has three sources of
  /// those (the lock cascade, the prefetch finishing, each selection). Every
  /// resubscribe re-enters `waiting` with null data, which empties `items`,
  /// and an empty list makes `SearchableDropdownField` unmount its
  /// `RawAutocomplete` entirely (`searchable_dropdown_field.dart`) — the open
  /// options list and whatever the user had typed vanish mid-interaction.
  /// The app-wide stable-stream rule; see CLAUDE.md.
  late final Stream<List<Invoice>> _invoices = widget.services.invoices
      .watchForClient(companyId: widget.companyId, clientId: widget.clientId);

  /// Null until the settings cascade resolves. Held as the two resolved inputs
  /// rather than per-invoice `resolveInvoiceLockReason` calls: the dialog is
  /// scoped to a single client, so the cascade is identical for every row and
  /// one read covers the list.
  String? _lockInvoicesSetting;
  bool _veriFactuActive = false;
  bool _settingsLoaded = false;

  /// Purely cosmetic: the list renders from Drift immediately and the fetch
  /// only widens it, so this drives a spinner, never a gate.
  bool _fetching = true;

  @override
  void initState() {
    super.initState();
    _loadLockSettings();
    _prefetchInvoices();
    if (_hasExpenses) _loadExpenseContext();
  }

  Future<void> _loadExpenseContext() async {
    final names = await loadExpenseLineNames(widget.services, widget.companyId);
    Client? client;
    GroupSetting? group;
    try {
      client = await widget.services.clients
          .watchByRealId(companyId: widget.companyId, id: widget.clientId)
          .first;
      final groupId = client?.groupSettingsId ?? '';
      if (groupId.isNotEmpty) {
        group = await widget.services.groupSettings
            .watchByRealId(companyId: widget.companyId, id: groupId)
            .first;
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _expenseNames = names;
      _client = client;
      _group = group;
    });
  }

  /// "4 expenses → 4 lines, $952.27.": the lines the expenses become on the
  /// picked invoice, at the markup typed. Expenses in more than one currency
  /// have no one total to give ("4 expenses → 4 lines."), as the markup toast
  /// has it.
  String _expenseSummary(BuildContext context, List<Expense> expenses) {
    final summary = expenseLinesSummary(context, expenses.length);
    if (expensesInMixedCurrencies(expenses)) {
      return context.tr('expense_lines_summary_sentence', {'summary': summary});
    }
    final total = _expenseTotal(expenses);
    // No currency to show it in (the statics not loaded yet): no total.
    if (total.isEmpty) {
      return context.tr('expense_lines_summary_sentence', {'summary': summary});
    }
    return context.tr('expense_lines_summary_total', {
      'summary': summary,
      'total': ltrValue(context, total),
    });
  }

  /// What [e]'s line says when it has no public notes and none are typed. A
  /// grouped line with nothing to suggest falls back to the expense's number
  /// (`expenseToLineItem`), so that is what its field shows.
  String _suggestedLine(Expense e) {
    final text = suggestedExpenseLine(
      e,
      grouping: _expenseLines,
      categoryNames: _expenseNames?.categories ?? const {},
      vendorNames: _expenseNames?.vendors ?? const {},
      formatter: widget.formatter,
    );
    final grouped = _expenseLines != ExpenseLineGrouping.perExpense;
    return text.isEmpty && grouped && e.number.isNotEmpty
        ? numberLabel(e.number)
        : text;
  }

  /// What [expenses]' lines come to at the markup typed, in the client's
  /// currency; empty with no currency to show it in.
  String _expenseTotal(List<Expense> expenses) => widget.formatter.money(
    expensesToLineItems(
      expenses,
      invoiceInclusive: _selected?.usesInclusiveTaxes ?? false,
      markupPercent: _markup ?? Decimal.zero,
      precision: widget.formatter.precisionFor(
        clientCurrencyId: _client?.currencyId,
        groupCurrencyId: _group?.currencyId,
      ),
    ).fold<Decimal>(Decimal.zero, (sum, li) => sum + li.gross),
    clientCurrencyId: _client?.currencyId,
    groupCurrencyId: _group?.currencyId,
  );

  Future<void> _loadLockSettings() async {
    try {
      final resolved = await widget.services.settings.resolved(
        companyId: widget.companyId,
        clientId: widget.clientId.isEmpty ? null : widget.clientId,
      );
      if (!mounted) return;
      setState(() {
        _lockInvoicesSetting = resolved['lock_invoices'] as String?;
        _veriFactuActive = resolved['e_invoice_type'] == 'VERIFACTU';
        _settingsLoaded = true;
      });
    } catch (_) {
      // Can't resolve the cascade → fall back to the server's own `isLocked`
      // flag (still honoured by `invoiceLockReason`). Better than hiding
      // everything or offering everything.
      if (mounted) setState(() => _settingsLoaded = true);
    }
  }

  Future<void> _prefetchInvoices() async {
    try {
      await widget.services.invoices.ensurePageLoaded(
        companyId: widget.companyId,
        page: 1,
        states: const {EntityState.active},
        extraFilters: {
          'client_id': {widget.clientId},
        },
        // Client-scoped fetch: never touch the browsable list's shared cursor.
        ignoreCursor: true,
      );
    } catch (_) {
      // Offline / server hiccup — the Drift rows we already have still show.
    }
    if (mounted) setState(() => _fetching = false);
  }

  /// Invoices that can still take a new line. Excludes paid / cancelled
  /// (appending silently reopens a settled balance — matches legacy
  /// admin-portal) and **locked** ones: `InvoiceRepository.save` re-checks the
  /// lock and the edit screen bounces the user straight back out, so offering
  /// a sent invoice under `lock_invoices = when_sent` would let them watch the
  /// lines land and then lose the work at Save.
  List<Invoice> _selectable(List<Invoice> all) {
    final rows =
        all
            .where(
              (i) =>
                  !i.isDeleted &&
                  i.archivedAt == null &&
                  !i.isPaid &&
                  !i.isCancelled &&
                  (!_settingsLoaded ||
                      invoiceLockReason(
                            invoice: i,
                            lockInvoicesSetting: _lockInvoicesSetting,
                            veriFactuActive: _veriFactuActive,
                          ) ==
                          InvoiceLockReason.none),
            )
            .toList()
          ..sort((a, b) => b.number.compareTo(a.number));
    // Rows render before the lock cascade resolves, so a pick made in that
    // window can stop being selectable a moment later. Leaving `_selected`
    // pointing at it would keep the primary enabled on an invoice that
    // `InvoiceRepository.save` will refuse — the exact "watch the lines land,
    // then lose them at Save" flow the lock filter exists to prevent — and
    // hand `SearchableDropdownField` an `initialValue` absent from `items`.
    final picked = _selected;
    if (picked != null && !rows.any((i) => i.id == picked.id)) {
      // Deferred: this runs inside a `StreamBuilder` build.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _selected?.id != picked.id) return;
        setState(() => _selected = null);
      });
    }
    return rows;
  }

  /// `#0042 · Mar 2, 2026 · $1,250.00` — number alone is thin when a client
  /// has a dozen open invoices.
  String _label(BuildContext context, Invoice invoice) {
    final number = invoice.number.isEmpty
        ? context.tr('pending')
        : invoice.number;
    final date = invoice.date == null
        ? ''
        : widget.formatter.date(invoice.date!.toIso());
    return [
      number,
      if (date.isNotEmpty) date,
      widget.formatter.money(invoice.balanceOrAmount),
    ].join('  ·  ');
  }

  @override
  Widget build(BuildContext context) {
    // `action_add_to_invoice` ("Add To Invoice"), never `add_to_invoice` —
    // the latter is "Add to invoice :invoice" and this surface fires *before*
    // an invoice is picked, so the token has nothing to fill it. Mirrors
    // admin-portal (`EntityAction.toString()`) and React's expense action.
    final label = context.tr('action_add_to_invoice');
    return AlertDialog(
      title: Text(label),
      // The task or expense lines' four choices can outgrow a landscape
      // phone.
      scrollable: (widget.tasks?.isNotEmpty ?? false) || _hasExpenses,
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        // Enter in the markup adds, as the primary does.
        child: FormSaveScope(
          onSubmit: _add,
          enabled: _canAdd,
          child: StreamBuilder<List<Invoice>>(
            stream: _invoices,
            builder: (context, snapshot) {
              final invoices = _selectable(snapshot.data ?? const <Invoice>[]);
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SearchableDropdownField<Invoice>(
                    label: context.tr('invoice'),
                    items: invoices,
                    initialValue: _selected,
                    emptyHintKey: 'no_records_found',
                    displayString: (i) => _label(context, i),
                    idOf: (i) => i.id,
                    onChanged: (i) => setState(() => _selected = i),
                  ),
                  if (_fetching) ...[
                    const SizedBox(height: 12),
                    const LinearProgressIndicator(minHeight: 2),
                  ],
                  if (widget.tasks case final tasks? when tasks.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Text(
                      context.tr('task_lines'),
                      style: LabeledField.textStyle(context),
                    ),
                    TaskLinesRadioGroup(
                      grouping: _taskLines,
                      lineCountFor: (g) =>
                          taskLineCount(tasksNotOnInvoice(tasks, _selected), g),
                      onChanged: (g) => setState(() => _taskLines = g),
                    ),
                  ],
                  if (widget.expenses case final all? when all.isNotEmpty)
                    // What the picked invoice doesn't already hold.
                    for (final expenses in [
                      expensesNotOnInvoice(all, _selected),
                    ])
                      if (expenses.isEmpty) ...[
                        const SizedBox(height: 16),
                        ExpenseLinesNote(
                          key: const Key('expenses_on_this_invoice'),
                          text: context.tr(
                            all.length == 1
                                ? 'expense_on_this_invoice'
                                : 'expenses_on_this_invoice',
                          ),
                        ),
                      ] else ...[
                        const SizedBox(height: 16),
                        Text(
                          context.tr('expense_lines'),
                          style: LabeledField.textStyle(context),
                        ),
                        ExpenseLinesRadioGroup(
                          grouping: _expenseLines,
                          headingCountFor: switch (_expenseNames) {
                            final names? => (g) => expenseLineHeadingCount(
                              expenses,
                              g,
                              categoryNames: names.categories,
                              vendorNames: names.vendors,
                            ),
                            null => null,
                          },
                          onChanged: (g) => setState(() => _expenseLines = g),
                        ),
                        const SizedBox(height: 8),
                        ExpenseMarkupBlock(
                          text: _markupText,
                          formatter: widget.formatter,
                          defaultMarkup: widget.defaultMarkup,
                          onChanged: (t) => setState(() => _markupText = t),
                        ),
                        const SizedBox(height: 16),
                        ExpenseLineDescriptions(
                          expenses: expenses,
                          suggestionFor: _suggestedLine,
                          // In two currencies the client's own would be the
                          // wrong one for some of them.
                          amountFor: (e) =>
                              _markup == null || expensesInMixedCurrencies(all)
                              ? ''
                              : _expenseTotal([e]),
                          edited: _descriptions,
                          // Put back as it was: untouched again, so it
                          // follows a change of grouping.
                          onChanged: (e, text) => setState(
                            () => text == expenseLineSeed(e, _suggestedLine(e))
                                ? _descriptions.remove(e.id)
                                : _descriptions[e.id] = text,
                          ),
                        ),
                        const SizedBox(height: 8),
                        ExpenseLinesNote(
                          text: [
                            if (_markup != null)
                              _expenseSummary(context, expenses),
                            context.tr('expense_lines_note'),
                          ].join('\n'),
                        ),
                      ],
                ],
              );
            },
          ),
        ),
      ),
      actions: [
        OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.tr('cancel')),
        ),
        PrimaryDialogAction(
          label: label,
          enabled: _canAdd,
          // Dropdown picker: Enter selects an option (SearchableDropdownField
          // never fires the primary), so no Enter hint.
          autofocus: false,
          showEnterHint: false,
          onPressed: _add,
        ),
      ],
    );
  }
}
