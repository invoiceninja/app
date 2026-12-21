import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/env.dart';
import 'package:admin/domain/clients/business_card_parser.dart';
import 'package:admin/domain/clients/business_card_scanner.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/filled_from_marker.dart';
import 'package:admin/ui/features/clients/view_models/client_edit_view_model.dart';
import 'package:admin/ui/features/clients/widgets/edit/business_card_review.dart';

/// "Scan business card" in New Client's Details header
/// (`docs/business-card-ocr.md`): a native phone or tablet whose engine
/// answers, on a create only. Desktop, web, Linux and F-Droid show nothing —
/// on F-Droid the engine is missing, so `isSupported` is false.
class ScanBusinessCardButton extends StatefulWidget {
  const ScanBusinessCardButton({super.key, required this.vm});

  final ClientEditViewModel vm;

  @override
  State<ScanBusinessCardButton> createState() => _ScanBusinessCardButtonState();
}

class _ScanBusinessCardButtonState extends State<ScanBusinessCardButton> {
  Future<bool>? _supported;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!Env.isMobile) return;
    final scanner = context.read<BusinessCardScanner?>();
    _supported ??= scanner?.isSupported() ?? Future.value(false);
  }

  @override
  Widget build(BuildContext context) {
    final supported = _supported;
    if (!widget.vm.isCreate || supported == null) {
      return const SizedBox.shrink();
    }
    return FutureBuilder<bool>(
      future: supported,
      builder: (context, snapshot) {
        if (snapshot.data != true) return const SizedBox.shrink();
        return TextButton.icon(
          onPressed: widget.vm.isSaving
              ? null
              : () => scanBusinessCard(context, widget.vm),
          icon: const Icon(kBusinessCardIcon, size: 18),
          label: Text(context.tr('scan_business_card')),
        );
      },
    );
  }
}

/// The "From card" marker for [field] on [vm] — for a contact field, the
/// contact at [contactIndex] — or null. Goes in the field's helper slot.
Widget? cardFieldMarker(
  ClientEditViewModel vm,
  CardField field, {
  int? contactIndex,
}) {
  final marker = vm.cardMarker(field, contactIndex: contactIndex);
  if (marker == null) return null;
  return Builder(
    builder: (context) => FilledFromMarker(
      text: context.tr(marker.needsCheck ? 'from_card_check' : 'from_card'),
      icon: kBusinessCardIcon,
      check: marker.needsCheck,
      note: switch (marker.note) {
        CardNote.countryInferred => context.tr('card_country_inferred'),
        CardNote.nameSplit => context.tr('card_name_split'),
        null => null,
      },
    ),
  );
}

/// Tells [vm] while the user is in [field], so its marker stays until they
/// leave it changed. Always in the tree (a focused field must not change
/// its place); takes no focus itself.
class CardFieldFocus extends StatelessWidget {
  const CardFieldFocus({
    super.key,
    required this.vm,
    required this.field,
    required this.child,
    this.contactIndex,
  });

  final ClientEditViewModel vm;
  final CardField field;
  final int? contactIndex;
  final Widget child;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onFocusChange: (focused) =>
        vm.noteCardFieldFocus(field, focused, contactIndex: contactIndex),
    child: child,
  );
}
