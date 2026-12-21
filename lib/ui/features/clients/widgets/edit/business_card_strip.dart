import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/domain/clients/business_card_parser.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/clients/view_models/client_edit_view_model.dart';
import 'package:admin/ui/features/clients/widgets/edit/business_card_review.dart';

/// "Filled from business card" over New Client (`docs/business-card-ocr.md`),
/// the receipt strip's twin: the company and the person the card filled,
/// Undo (per field: anything typed since is kept) and Hide. In the edit
/// scaffold's banner slot, beside the client-limit banner.
///
/// Never moves focus or scrolls. Hidden on a phone while the keyboard is up;
/// announced once per fill, whether or not it is on screen.
class BusinessCardStrip extends StatefulWidget {
  const BusinessCardStrip({super.key, required this.vm});

  final ClientEditViewModel vm;

  @override
  State<BusinessCardStrip> createState() => _BusinessCardStripState();
}

class _BusinessCardStripState extends State<BusinessCardStrip>
    with WidgetsBindingObserver {
  int? _announced;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.vm.addListener(_announce);
  }

  @override
  void didUpdateWidget(BusinessCardStrip old) {
    super.didUpdateWidget(old);
    if (old.vm != widget.vm) {
      old.vm.removeListener(_announce);
      widget.vm.addListener(_announce);
    }
  }

  @override
  void dispose() {
    widget.vm.removeListener(_announce);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// The keyboard came or went.
  @override
  void didChangeMetrics() {
    if (mounted) setState(() {});
  }

  void _announce() {
    if (!mounted || !widget.vm.showsCardStrip) return;
    final id = widget.vm.cardReadId;
    if (_announced == id) return;
    _announced = id;
    final message = [
      context.tr('filled_from_card'),
      ?_summary(widget.vm),
    ].join(', ');
    final view = View.of(context);
    final direction = Directionality.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      SemanticsService.sendAnnouncement(view, message, direction);
    });
  }

  /// The company and the person as the fill left them.
  static String? _summary(ClientEditViewModel vm) {
    final filled = vm.lastCardFill?.filled ?? const {};
    final person = [
      ?filled[CardField.firstName],
      ?filled[CardField.lastName],
    ].join(' ');
    final parts = [?filled[CardField.name], if (person.isNotEmpty) person];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.vm,
      builder: (context, _) {
        final vm = widget.vm;
        if (!vm.showsCardStrip) return const SizedBox.shrink();
        // The window's own inset: a Scaffold strips the keyboard from its
        // body's MediaQuery, and this strip sits in one.
        final keyboardUp = View.of(context).viewInsets.bottom > 0;
        if (keyboardUp && MediaQuery.sizeOf(context).shortestSide < 600) {
          return const SizedBox.shrink();
        }
        final tokens = context.inTheme;
        final idle = !vm.isSaving;
        final summary = _summary(vm);
        return Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: tokens.accentSoft,
            border: Border(bottom: BorderSide(color: tokens.border)),
          ),
          padding: EdgeInsetsDirectional.fromSTEB(
            InSpacing.lg(context),
            InSpacing.sm,
            InSpacing.md(context),
            InSpacing.sm,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                spacing: InSpacing.md(context),
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(kBusinessCardIcon, size: 18, color: tokens.ink2),
                      const SizedBox(width: InSpacing.sm),
                      Flexible(
                        child: Text(
                          context.tr('filled_from_card'),
                          style: TextStyle(
                            color: tokens.ink,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  Wrap(
                    children: [
                      TextButton(
                        onPressed: idle ? vm.undoBusinessCard : null,
                        child: Text(context.tr('undo')),
                      ),
                      TextButton(
                        onPressed: idle ? vm.dismissCardStrip : null,
                        child: Text(context.tr('hide')),
                      ),
                    ],
                  ),
                ],
              ),
              if (summary != null)
                Padding(
                  padding: const EdgeInsetsDirectional.only(
                    start: 26,
                    bottom: InSpacing.xs,
                  ),
                  child: Text(
                    summary,
                    style: TextStyle(color: tokens.ink2, fontSize: 13),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
