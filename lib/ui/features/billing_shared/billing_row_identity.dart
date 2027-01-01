import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/ui/core/list/embedded_list_parent_scope.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/billing_shared/billing_row_subtitle.dart';
import 'package:admin/utils/number_label.dart';

/// Builds the party's name label (`ClientNameLabel` / `VendorNameLabel`) in
/// the [style] and [maxLines] [BillingRowIdentity] hands it. Never
/// `link: true` — invoiceninja/app#128, `no_list_tile_name_link_test`.
typedef BillingPartyLabelBuilder =
    Widget Function(TextStyle style, int maxLines);

/// The identity column of a narrow billing-document row: **who** first, then
/// the number and the deadline —
///
/// ```
/// Emy Bergstrom-Halvorsen          $15.00  ⋮
/// #R2235 · Due 12/18/2026          ● Sent
/// ```
///
/// The party leads because it is what a phone user scans an invoice list for;
/// the number is something they look up, and search finds it. At ~180 px the
/// old "#R2235" / "Emy Be… · Due 12/18/…" layout left the name about twelve
/// characters (user feedback, Dec 2026). The name takes up to two lines, as a
/// client or vendor row's does, so a short one costs no height and a long one
/// shows in full; the row's floor is a `minHeight`, never fixed. This is also
/// the old app's phone row (admin-portal `invoice_list_item.dart`).
///
/// The number leads instead when there is no party, or when the party *is*
/// the record the list is embedded in — a client's own Invoices tab would
/// otherwise open every row with the same name ([EmbeddedListParentScope]).
///
/// [date] / [dateLabelKey] / [spokenDateLabel] / [late] / [lateText] go to
/// [BillingRowSubtitle]; a null [date] leaves the second line the number
/// alone.
class BillingRowIdentity extends StatelessWidget {
  const BillingRowIdentity({
    super.key,
    required this.number,
    required this.partyId,
    required this.party,
    this.date,
    this.dateLabelKey = 'due_on_date_label',
    this.spokenDateLabel,
    this.late = false,
    this.lateText,
  });

  /// The document number, without the `#`; empty draws an em dash.
  final String number;

  /// The party's id; empty means the document has none.
  final String partyId;

  /// Builds the party's name label; see [BillingPartyLabelBuilder].
  final BillingPartyLabelBuilder party;

  final Date? date;
  final String? dateLabelKey;
  final String? spokenDateLabel;
  final bool late;
  final String? lateText;

  /// The first line's style — the number's, before the party took the line.
  static const TextStyle titleStyle = TextStyle(fontWeight: FontWeight.w600);

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final ident = number.isEmpty ? '—' : numberLabel(number);
    final showParty =
        partyId.isNotEmpty &&
        EmbeddedListParentScope.maybeOf(context)?.parentId != partyId;

    if (!showParty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          LtrText(
            ident,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: titleStyle,
          ),
          if (date != null) ...[
            const SizedBox(height: 2),
            _subtitle(lead: null),
          ],
        ],
      );
    }

    final numberText = LtrText(
      ident,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      style: BillingRowSubtitle.styleFor(
        tokens,
      ).copyWith(fontWeight: FontWeight.w500),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        party(titleStyle.copyWith(color: tokens.ink), 2),
        const SizedBox(height: 2),
        _subtitle(lead: numberText),
      ],
    );
  }

  Widget _subtitle({required Widget? lead}) => BillingRowSubtitle(
    party: lead,
    date: date,
    dateLabelKey: dateLabelKey,
    spokenDateLabel: spokenDateLabel,
    late: late,
    lateText: lateText,
  );
}
