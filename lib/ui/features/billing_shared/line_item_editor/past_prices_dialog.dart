import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/domain/billing/past_prices.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/core/widgets/party_money_cell.dart';

/// Whose past prices a line editor offers: the document's client.
@immutable
class PastPricesSource {
  const PastPricesSource._({
    required this.companyId,
    required this.clientId,
    required this.documentId,
  });

  /// Null where there are none to offer: no client yet, one the server has not
  /// heard of, or a user who may not see invoices.
  static PastPricesSource? of(
    Services services, {
    required String companyId,
    required String clientId,
    required String documentId,
  }) {
    if (clientId.isEmpty || clientId.startsWith('tmp_')) return null;
    final company = services.auth.session.value?.currentCompany;
    if (!(company?.can('view_invoice') ?? false)) return null;
    return PastPricesSource._(
      companyId: companyId,
      clientId: clientId,
      documentId: documentId,
    );
  }

  final String companyId;
  final String clientId;

  /// The document being edited, whose own price is not a past one.
  final String documentId;

  /// Shows what the client was charged for [productKey], and returns the price
  /// picked, or null.
  Future<Decimal?> pick(BuildContext context, String productKey) =>
      showDialog<Decimal>(
        context: context,
        anchorPoint: foldAnchorPoint(context),
        builder: (_) => _PastPricesDialog(source: this, productKey: productKey),
      );

  @override
  bool operator ==(Object other) =>
      other is PastPricesSource &&
      other.companyId == companyId &&
      other.clientId == clientId &&
      other.documentId == documentId;

  @override
  int get hashCode => Object.hash(companyId, clientId, documentId);
}

/// Hands the line editors beneath it their [PastPricesSource].
class PastPricesScope extends InheritedWidget {
  const PastPricesScope({
    super.key,
    required this.source,
    required super.child,
  });

  final PastPricesSource? source;

  /// Read when a menu or a dialog opens, so nothing rebuilds for it.
  static PastPricesSource? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PastPricesScope>()?.source;

  @override
  bool updateShouldNotify(PastPricesScope old) => old.source != source;
}

class _PastPricesDialog extends StatefulWidget {
  const _PastPricesDialog({required this.source, required this.productKey});

  final PastPricesSource source;
  final String productKey;

  @override
  State<_PastPricesDialog> createState() => _PastPricesDialogState();
}

class _PastPricesDialogState extends State<_PastPricesDialog> {
  static const _states = {EntityState.active, EntityState.archived};

  late final Services _services = context.read<Services>();
  late final Stream<List<Invoice>> _invoices = _services.invoices
      .watchForClient(
        companyId: widget.source.companyId,
        clientId: widget.source.clientId,
        states: _states,
      );
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  /// The client's latest page of invoices, over the ones already here.
  Future<void> _load() async {
    var failed = false;
    try {
      await _services.invoices.ensurePageLoaded(
        companyId: widget.source.companyId,
        page: 1,
        states: _states,
        extraFilters: {
          'client_id': {widget.source.clientId},
        },
      );
    } catch (_) {
      failed = true;
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _failed = failed;
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(context.tr('past_prices')),
      content: SizedBox(
        width: 420,
        child: StreamBuilder<List<Invoice>>(
          stream: _invoices,
          builder: (context, snap) {
            final prices = pastPrices(
              snap.data ?? const [],
              productKey: widget.productKey,
              exceptId: widget.source.documentId,
            );
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.productKey,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: context.inTheme.ink2),
                ),
                const SizedBox(height: InSpacing.sm),
                if (prices.isNotEmpty)
                  Flexible(
                    child: SingleChildScrollView(
                      child: PartyCurrencyBuilder(
                        clientId: widget.source.clientId,
                        builder: (context, currencyId) => Column(
                          children: [
                            for (final p in prices)
                              _row(context, p, currencyId),
                          ],
                        ),
                      ),
                    ),
                  )
                else if (_loading || !snap.hasData)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: InSpacing.xl),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else
                  Text(
                    context.tr(
                      _failed ? 'could_not_load_label' : 'past_prices_none',
                    ),
                  ),
              ],
            );
          },
        ),
      ),
      actions: [
        OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.tr('cancel')),
        ),
      ],
    );
  }

  Widget _row(BuildContext context, PastPrice p, String? currencyId) {
    final formatter = _services.formatterIfReady(widget.source.companyId);
    // Blank until the currencies are here.
    final money = formatter?.money(p.price, currencyId: currencyId) ?? '';
    final date = p.date;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: InSpacing.sm),
      title: LtrText(money.isEmpty ? '${p.price}' : money),
      subtitle: Text(
        [
          if (p.number.isNotEmpty) p.number,
          if (date != null) formatter?.date(date.toIso()) ?? '',
          '${context.tr('quantity')}: ${p.quantity}',
        ].where((s) => s.isNotEmpty).join(' · '),
      ),
      onTap: () => Navigator.of(context).pop(p.price),
    );
  }
}
