import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/billing/billing_doc_fields.dart';
import 'package:admin/data/models/domain/location.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/searchable_dropdown_field.dart';
import 'package:admin/ui/features/billing_shared/view_models/billing_doc_edit_view_model.dart';

/// Which of the client's locations the document is for, under its client
/// picker (invoiceninja/flutter#227): the PDF prints that address in place of
/// the client's own. Admin-portal and React both offer it.
///
/// **Owns its leading [gap].** Nothing is drawn, the gap included, until the
/// client has a location.
class BillingDocLocationField<T extends BillingDocFields>
    extends StatefulWidget {
  const BillingDocLocationField({
    super.key,
    required this.vm,
    required this.gap,
  });

  final BillingDocEditViewModel<T> vm;

  /// Space above the field, drawn only with it.
  final double gap;

  @override
  State<BillingDocLocationField<T>> createState() =>
      _BillingDocLocationFieldState<T>();
}

/// Holds the client watch, so a rebuild (every keystroke on the form) re-reads
/// it instead of re-subscribing — as `BillingDocPartyNotes` does.
class _BillingDocLocationFieldState<T extends BillingDocFields>
    extends State<BillingDocLocationField<T>> {
  String? _clientId;
  Stream<List<Location>>? _locations;

  @override
  Widget build(BuildContext context) {
    final vm = widget.vm;
    final clientId = vm.draft.clientId;
    if (clientId.isEmpty) {
      // Forgotten with the StreamBuilder it fed: an unsynced client's watch
      // can be listened to once.
      _clientId = null;
      _locations = null;
      return const SizedBox.shrink();
    }
    if (clientId != _clientId) {
      _clientId = clientId;
      _locations = context
          .read<Services>()
          .clients
          .watch(companyId: vm.companyId, id: clientId)
          .map(
            (c) => [
              for (final l in c?.locations ?? const <Location>[])
                if (!l.isDeleted && l.id.isNotEmpty) l,
            ],
          );
    }
    return StreamBuilder<List<Location>>(
      key: ValueKey(clientId),
      stream: _locations,
      builder: (context, snapshot) {
        final locations = snapshot.data ?? const <Location>[];
        final selectedId = vm.draft.locationId;
        if (locations.isEmpty) return const SizedBox.shrink();
        Location? selected;
        for (final l in locations) {
          if (l.id == selectedId) selected = l;
        }
        return Padding(
          key: const ValueKey('billing-location'),
          padding: EdgeInsetsDirectional.only(top: widget.gap),
          child: SearchableDropdownField<Location>(
            label: context.tr('location'),
            items: locations,
            initialValue: selected,
            displayString: locationLabel,
            idOf: (l) => l.id,
            onChanged: (l) => vm.setLocationId(l?.id ?? ''),
            errorText: vm.fieldErrorFor('location_id'),
          ),
        );
      },
    );
  }
}

/// A location by its name, or its address when it was saved without one.
String locationLabel(Location l) {
  if (l.name.trim().isNotEmpty) return l.name.trim();
  return [
    l.address1,
    l.city,
  ].map((s) => s.trim()).where((s) => s.isNotEmpty).join(', ');
}
