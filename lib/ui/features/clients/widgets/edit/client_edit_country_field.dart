import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/value/country.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/searchable_dropdown_field.dart';

/// Country picker for the client edit screen. Backed by the cached statics
/// `services.statics.countries`. Users see country names; the underlying
/// value bound to the VM is the country **id** (the server's integer id as
/// a string).
class ClientEditCountryField extends StatelessWidget {
  const ClientEditCountryField({
    super.key,
    required this.initial,
    required this.onChanged,
    this.helper,
  });

  /// Country id (server id, e.g. `"840"` for US).
  final String initial;

  /// Fired with the selected country id (or `''` when cleared).
  final ValueChanged<String> onChanged;

  /// Under the field: a "From card" marker.
  final Widget? helper;

  @override
  Widget build(BuildContext context) {
    final statics = context.read<Services>().statics;
    final countries = statics.countries.values.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final current = statics.country(initial);

    return SearchableDropdownField<Country>(
      label: context.tr('country'),
      items: countries,
      initialValue: current,
      displayString: (c) => c.name,
      idOf: (c) => c.id,
      onChanged: (c) => onChanged(c?.id ?? ''),
      helper: helper,
    );
  }
}
