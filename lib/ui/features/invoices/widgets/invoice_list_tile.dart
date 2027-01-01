import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/columns/column_definition.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/list/cell_slot.dart';
import 'package:admin/ui/core/list/documents_mark.dart';
import 'package:admin/ui/core/list/entity_actions_popup_button.dart';
import 'package:admin/ui/core/list/entity_list_constants.dart';
import 'package:admin/ui/core/list/selectable_list_row.dart';
import 'package:admin/ui/core/widgets/leading_select_slot.dart';
import 'package:admin/ui/core/widgets/client_name_label.dart';
import 'package:admin/ui/core/widgets/formatter_scope.dart';
import 'package:admin/ui/core/widgets/party_money_cell.dart';
import 'package:admin/ui/features/invoices/widgets/invoice_actions.dart';
import 'package:admin/ui/features/invoices/widgets/invoice_status_pill.dart';
import 'package:admin/ui/features/billing_shared/billing_row_identity.dart';
import 'package:admin/ui/features/billing_shared/peppol_status_icon.dart';
import 'package:admin/ui/features/dashboard/helpers/when_text.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';

/// Cached locale-only fallback for the narrow-tile amount when no
/// `FormatterScope` is in the tree (mirrors the Phase-1.1 cached-formatter
/// pattern — never allocate `NumberFormat` per build).
final NumberFormat _invoiceAmountFallback = NumberFormat.decimalPattern()
  ..minimumFractionDigits = 2
  ..maximumFractionDigits = 2;

/// One row in the invoices list. Wide-mode mirrors `ExpenseListTile`'s
/// anatomy. Narrow-mode shows the invoice number + client as identity, with
/// the balance (the amount once nothing is owed) + status pill on the
/// trailing side.
class InvoiceListTile extends StatefulWidget {
  const InvoiceListTile({
    super.key,
    required this.invoice,
    required this.columns,
    required this.onTap,
    this.wide = true,
    this.editable = true,
    this.onAction,
    this.onSelectTap,
    this.onLongPress,
    this.selected = false,
    this.urlSelected = false,
    this.selecting = false,
    this.hideBottomDivider = false,
    this.eInvoiceEnabled = false,
    this.eInvoiceType,
  });

  final Invoice invoice;
  final List<ColumnDefinition<Invoice>> columns;
  final VoidCallback onTap;
  final bool wide;

  /// False when the row is archived/soft-deleted; greys the wide-table
  /// standalone edit pencil. Sourced from `EntityListTileOptions.editable`.
  final bool editable;
  final ValueChanged<InvoiceAction>? onAction;
  final VoidCallback? onSelectTap;
  final VoidCallback? onLongPress;
  final bool selected;

  /// True when this row matches the URL's `:id` (active in master-detail
  /// split view). Distinct from [selected] (multi-select) so the tile
  /// can render an unmistakable accent stripe on the left edge for
  /// URL-active rows without conflating with the bulk-select chip.
  final bool urlSelected;
  final bool selecting;

  /// Suppresses the bottom hairline (last row, the selected row, or the row
  /// directly above the selected one). Computed by the list scaffold and
  /// passed straight to [SelectableListRow.hideBottomDivider].
  final bool hideBottomDivider;

  /// The company's `e_invoice_type`, handed to the row's actions for the
  /// Delete gate only: Send / Validate e-invoice stay on the record screen,
  /// which knows whether a send is already queued.
  final String? eInvoiceType;

  /// The company has e-invoicing on, so the menu offers the XML.
  final bool eInvoiceEnabled;

  @override
  State<InvoiceListTile> createState() => _InvoiceListTileState();
}

class _InvoiceListTileState extends State<InvoiceListTile> {
  @override
  Widget build(BuildContext context) {
    final w = widget;
    final tokens = context.inTheme;
    return SelectableListRow(
      selected: w.selected,
      urlSelected: w.urlSelected,
      hideBottomDivider: w.hideBottomDivider,
      onTap: () => (w.selecting ? w.onSelectTap : w.onTap)?.call(),
      onLongPress: w.onLongPress,
      child: Padding(
        padding: listRowPadding(
          context,
          narrow: !w.wide,
          endsInTarget: w.onAction != null && !w.selecting,
        ),
        child: w.wide ? _wide(context, tokens) : _narrow(context, tokens),
      ),
    );
  }

  Widget _wide(BuildContext context, InTheme tokens) {
    final w = widget;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: colWMoreMenu(),
          child: (w.onAction == null || w.selecting)
              ? const SizedBox.shrink()
              : EntityActionsPopupButton<InvoiceAction>(
                  splitEditAction: true,
                  editEnabled: w.editable,
                  items: InvoiceActions.itemsFor(
                    context,
                    w.invoice,
                    w.onAction!,
                    eInvoiceType: w.eInvoiceType,
                    eInvoiceEnabled: w.eInvoiceEnabled,
                    eInvoiceActions: false,
                  ),
                ),
        ),
        const SizedBox(width: kColActionsLeadingGap),
        _leading(),
        const SizedBox(width: kColCellGap),
        for (final col in w.columns) ...[
          CellSlot<Invoice>(
            column: col,
            entity: w.invoice,
            child: col.cellBuilder(w.invoice, context),
          ),
          const SizedBox(width: kColCellGap),
        ],
        const SizedBox(width: kColWPillSlot),
      ],
    );
  }

  Widget _narrow(BuildContext context, InTheme tokens) {
    final w = widget;
    // Invoice amounts are denominated in the *client's* currency — resolve it
    // per-row (Drift dedupes with the client name label's watch) and fall back
    // to locale-only when no FormatterScope is in the tree.
    final amount = w.invoice.listRowAmount;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (LeadingSelectSlot.reservedOnNarrow(selecting: w.selecting)) ...[
          _leading(),
          const SizedBox(width: 12),
        ],
        Expanded(child: _identity(context, tokens)),
        const SizedBox(width: 12),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            PartyCurrencyBuilder(
              clientId: w.invoice.clientId,
              builder: (context, currencyId) {
                final formatter = FormatterScope.maybeOf(context);
                final formatted = formatter?.money(
                  amount,
                  clientCurrencyId: currencyId,
                  codeWhenAmbiguous: true,
                );
                final amountText = (formatted != null && formatted.isNotEmpty)
                    ? formatted
                    : _invoiceAmountFallback.format(amount.toDouble());
                return LtrText(
                  amountText,
                  style: moneyTextStyle(
                    color: w.invoice.isPastDue ? tokens.overdue : tokens.ink,
                  ),
                );
              },
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Ahead of the pill, so the pill keeps its right edge.
                DocumentsMark(
                  count: w.invoice.documents.length,
                  padding: const EdgeInsetsDirectional.only(end: 6),
                ),
                PeppolStatusIcon(
                  clientId: w.invoice.clientId,
                  backup: w.invoice.backup,
                  isDraft: w.invoice.isDraft,
                  isDeleted: w.invoice.isDeleted,
                  isArchived: w.invoice.archivedAt != null,
                  padding: const EdgeInsetsDirectional.only(end: 6),
                ),
                InvoiceStatusPill(
                  statusId: w.invoice.calculatedStatusId,
                  hasBounce: w.invoice.hasBouncedInvitation,
                ),
              ],
            ),
          ],
        ),
        if (w.onAction != null && !w.selecting) ...[
          const SizedBox(width: 4),
          EntityActionsPopupButton<InvoiceAction>(
            items: InvoiceActions.itemsFor(
              context,
              w.invoice,
              w.onAction!,
              eInvoiceType: w.eInvoiceType,
              eInvoiceEnabled: w.eInvoiceEnabled,
              eInvoiceActions: false,
            ),
          ),
        ],
      ],
    );
  }

  Widget _identity(BuildContext context, InTheme tokens) {
    final i = widget.invoice;
    final today = Date.today();
    final isLate = i.isPastDueOn(today);
    final due = i.partialDueDate ?? i.dueDate;
    // "Acme Ltd" over "#0012 · Due 3 Nov 2026" — see `BillingRowIdentity`.
    // The active due date is the partial's while one is set (the date
    // `isPastDueOn` measures from), in the overdue ink exactly when the Past
    // Due pill shows. With no due date the row shows the invoice's own, bare:
    // the word "Due" is what sets a deadline apart.
    //
    // Deliberately NOT `link: true` — invoiceninja/app#128. A narrow row
    // has exactly one destination; a nested `LinkText` is
    // `HitTestBehavior.opaque`, so it stole every tap that landed on the name
    // (including, in multi-select, the toggle). The client is reached from
    // `⋮ → View client`, from the detail header's cued link, and from the wide
    // table's labelled Client column. Pinned by
    // `test/lint/no_list_tile_name_link_test.dart`.
    return BillingRowIdentity(
      number: i.number,
      partyId: i.clientId,
      party: (style, maxLines) => ClientNameLabel(
        clientId: i.clientId,
        style: style,
        maxLines: maxLines,
      ),
      date: due ?? i.date,
      dateLabelKey: due == null ? null : 'due_on_date_label',
      spokenDateLabel: due == null ? context.tr('invoice_date') : null,
      late: isLate,
      lateText: isLate ? lateText(context, today.differenceInDays(due!)) : null,
    );
  }

  Widget _leading() {
    final w = widget;
    return LeadingSelectSlot(
      selecting: w.selecting,
      selected: w.selected,
      onSelectTap: w.onSelectTap,
      defaultChild: const SizedBox.shrink(),
    );
  }
}
