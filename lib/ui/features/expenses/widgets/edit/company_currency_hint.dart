import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/ui/core/widgets/formatter_host_mixin.dart';

/// Hands [builder] what an empty Currency field on an expense (or a
/// recurring one) stands for: the company's own currency, as `USD · US
/// Dollar`. Null until the company's settings and the currencies are read.
///
/// For the field's placeholder, never its value. The server saves a blank
/// currency as the company's, so the placeholder is what will be stored; a
/// value would keep the vendor's own currency from filling the field and make
/// an untouched draft count as edited.
class CompanyCurrencyHint extends StatefulWidget {
  const CompanyCurrencyHint({
    required this.companyId,
    required this.builder,
    super.key,
  });

  final String companyId;
  final Widget Function(BuildContext context, String? hint) builder;

  @override
  State<CompanyCurrencyHint> createState() => _CompanyCurrencyHintState();
}

class _CompanyCurrencyHintState extends State<CompanyCurrencyHint>
    with FormatterHostMixin {
  @override
  void initState() {
    super.initState();
    loadFormatter(context.read<Services>(), widget.companyId);
  }

  @override
  void didUpdateWidget(CompanyCurrencyHint oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.companyId == widget.companyId) return;
    clearFormatter();
    loadFormatter(context.read<Services>(), widget.companyId);
  }

  @override
  Widget build(BuildContext context) {
    final f = formatter;
    final currency = f?.currencies[f.settings.currencyId];
    return widget.builder(
      context,
      currency == null ? null : '${currency.code} · ${currency.name}',
    );
  }
}
