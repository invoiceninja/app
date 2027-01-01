import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/domain/credit.dart';
import 'package:admin/domain/columns/column_definition.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/list/cell_slot.dart';
import 'package:admin/ui/core/list/documents_mark.dart';
import 'package:admin/ui/core/list/entity_actions_popup_button.dart';
import 'package:admin/ui/core/list/entity_list_constants.dart';
import 'package:admin/ui/core/list/selectable_list_row.dart';
import 'package:admin/ui/core/widgets/formatter_scope.dart';
import 'package:admin/ui/core/widgets/leading_select_slot.dart';
import 'package:admin/ui/core/widgets/client_name_label.dart';
import 'package:admin/ui/features/billing_shared/billing_row_identity.dart';
import 'package:admin/ui/core/widgets/party_money_cell.dart';
import 'package:admin/ui/features/credits/widgets/credit_actions.dart';
import 'package:admin/ui/features/credits/widgets/credit_status_pill.dart';
import 'package:admin/ui/features/billing_shared/peppol_status_icon.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';

/// Cached locale-only fallback for the narrow-tile amount when no
/// `FormatterScope` is in the tree (never allocate `NumberFormat` per build).
final NumberFormat _creditAmountFallback = NumberFormat.decimalPattern()
  ..minimumFractionDigits = 2
  ..maximumFractionDigits = 2;

class CreditListTile extends StatefulWidget {
  const CreditListTile({
    super.key,
    required this.credit,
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
  });

  final Credit credit;
  final List<ColumnDefinition<Credit>> columns;
  final VoidCallback onTap;
  final bool wide;

  /// False when the row is archived/soft-deleted; greys the wide-table
  /// standalone edit pencil. Sourced from `EntityListTileOptions.editable`.
  final bool editable;
  final ValueChanged<CreditAction>? onAction;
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

  /// The company has e-invoicing on, so the menu offers the XML.
  final bool eInvoiceEnabled;

  @override
  State<CreditListTile> createState() => _CreditListTileState();
}

class _CreditListTileState extends State<CreditListTile> {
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
              : EntityActionsPopupButton<CreditAction>(
                  splitEditAction: true,
                  editEnabled: w.editable,
                  items: CreditActions.itemsFor(
                    context,
                    w.credit,
                    w.onAction!,
                    eInvoiceEnabled: w.eInvoiceEnabled,
                  ),
                ),
        ),
        const SizedBox(width: kColActionsLeadingGap),
        _leading(),
        const SizedBox(width: kColCellGap),
        for (final col in w.columns) ...[
          CellSlot<Credit>(
            column: col,
            entity: w.credit,
            child: col.cellBuilder(w.credit, context),
          ),
          const SizedBox(width: kColCellGap),
        ],
        const SizedBox(width: kColWPillSlot),
      ],
    );
  }

  Widget _narrow(BuildContext context, InTheme tokens) {
    final w = widget;
    // Credit amounts are denominated in the *client's* currency — resolve it
    // per-row (Drift dedupes with the client name label's watch) and fall back
    // to locale-only when no FormatterScope is present.
    final amount = w.credit.amount;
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
              clientId: w.credit.clientId,
              builder: (context, currencyId) {
                final formatter = FormatterScope.maybeOf(context);
                final formatted = formatter?.money(
                  amount,
                  clientCurrencyId: currencyId,
                  codeWhenAmbiguous: true,
                );
                final amountText = (formatted != null && formatted.isNotEmpty)
                    ? formatted
                    : _creditAmountFallback.format(amount.toDouble());
                return LtrText(
                  amountText,
                  style: moneyTextStyle(color: tokens.ink),
                );
              },
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Ahead of the pill, so the pill keeps its right edge.
                DocumentsMark(
                  count: w.credit.documents.length,
                  padding: const EdgeInsetsDirectional.only(end: 6),
                ),
                PeppolStatusIcon(
                  clientId: w.credit.clientId,
                  backup: w.credit.backup,
                  isDraft: w.credit.isDraft,
                  isDeleted: w.credit.isDeleted,
                  isArchived: w.credit.archivedAt != null,
                  padding: const EdgeInsetsDirectional.only(end: 6),
                ),
                CreditStatusPill(
                  statusId: w.credit.calculatedStatusId,
                  hasBounce: w.credit.hasBouncedInvitation,
                ),
              ],
            ),
          ],
        ),
        if (w.onAction != null && !w.selecting) ...[
          const SizedBox(width: 4),
          EntityActionsPopupButton<CreditAction>(
            items: CreditActions.itemsFor(
              context,
              w.credit,
              w.onAction!,
              eInvoiceEnabled: w.eInvoiceEnabled,
            ),
          ),
        ],
      ],
    );
  }

  Widget _identity(BuildContext context, InTheme tokens) {
    final c = widget.credit;
    // "Acme Ltd" over "#0012 · 3 Nov 2026" — see `BillingRowIdentity`. The
    // credit's own date, bare; never its `due_date`, which is when it lapses
    // and which "Due" would misname. Not a link —
    // invoiceninja/app#128, see `InvoiceListTile`.
    return BillingRowIdentity(
      number: c.number,
      partyId: c.clientId,
      party: (style, maxLines) => ClientNameLabel(
        clientId: c.clientId,
        style: style,
        maxLines: maxLines,
      ),
      date: c.date,
      dateLabelKey: null,
      spokenDateLabel: context.tr('credit_date'),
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
