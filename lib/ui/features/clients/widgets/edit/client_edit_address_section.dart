import 'package:material_ui/material_ui.dart';

import 'package:admin/domain/clients/business_card_parser.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/clients/view_models/client_edit_view_model.dart';
import 'package:admin/ui/features/clients/widgets/edit/business_card_button.dart';
import 'package:admin/ui/features/clients/widgets/edit/client_edit_country_field.dart';
import 'package:admin/ui/core/edit/entity_edit_field.dart';
import 'package:admin/ui/features/clients/widgets/edit/client_edit_field_pair.dart';
import 'package:admin/ui/features/dashboard/widgets/card_shell.dart';

/// "Address" card on the client edit screen. Fields pair on wide widths and
/// stack on narrow.
class ClientEditAddressSection extends StatelessWidget {
  const ClientEditAddressSection({
    super.key,
    required this.vm,
    this.besideShipping = false,
  });

  final ClientEditViewModel vm;

  /// True where this card sits in a row with the Shipping Address card. That
  /// card's header carries a "Copy Billing" button and is taller for it, so
  /// this one reserves the same button's height, unseen, and the two cards'
  /// fields line up row for row.
  final bool besideShipping;

  @override
  Widget build(BuildContext context) {
    final draft = vm.draft;
    return DashboardCardShell(
      title: context.tr('address'),
      trailing: besideShipping
          ? ExcludeSemantics(
              child: Visibility(
                visible: false,
                maintainSize: true,
                maintainAnimation: true,
                maintainState: true,
                child: TextButton.icon(
                  onPressed: null,
                  icon: const Icon(Icons.copy_all_outlined, size: 18),
                  label: const Text(''),
                ),
              ),
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          CardFieldFocus(
            vm: vm,
            field: CardField.address1,
            child: EntityEditField(
              label: context.tr('address1'),
              initial: draft.address1,
              onChanged: vm.setAddress1,
              textCapitalization: TextCapitalization.words,
              helper: cardFieldMarker(vm, CardField.address1),
            ),
          ),
          CardFieldFocus(
            vm: vm,
            field: CardField.address2,
            child: EntityEditField(
              label: context.tr('address2'),
              initial: draft.address2,
              onChanged: vm.setAddress2,
              textCapitalization: TextCapitalization.words,
              helper: cardFieldMarker(vm, CardField.address2),
            ),
          ),
          ClientEditFieldPair(
            minPairWidth: kAddressPairWidth,
            left: CardFieldFocus(
              vm: vm,
              field: CardField.city,
              child: EntityEditField(
                label: context.tr('city'),
                initial: draft.city,
                onChanged: vm.setCity,
                textCapitalization: TextCapitalization.words,
                helper: cardFieldMarker(vm, CardField.city),
              ),
            ),
            right: CardFieldFocus(
              vm: vm,
              field: CardField.state,
              child: EntityEditField(
                label: context.tr('state'),
                initial: draft.state,
                onChanged: vm.setState,
                helper: cardFieldMarker(vm, CardField.state),
              ),
            ),
          ),
          ClientEditFieldPair(
            minPairWidth: kAddressPairWidth,
            left: CardFieldFocus(
              vm: vm,
              field: CardField.postalCode,
              child: EntityEditField(
                label: context.tr('postal_code'),
                initial: draft.postalCode,
                onChanged: vm.setPostalCode,
                textCapitalization: TextCapitalization.characters,
                autocorrect: false,
                helper: cardFieldMarker(vm, CardField.postalCode),
              ),
            ),
            right: CardFieldFocus(
              vm: vm,
              field: CardField.country,
              child: ClientEditCountryField(
                initial: draft.countryId,
                onChanged: vm.setCountryId,
                helper: cardFieldMarker(vm, CardField.country),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
