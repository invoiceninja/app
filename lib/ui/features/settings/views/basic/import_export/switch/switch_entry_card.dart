import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/domain/switch_import/switch_import.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/switch/switch_source_screen.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/switch/switch_widgets.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';

/// The top card of Settings > Import | Export: the way into "Switch to
/// Invoice Ninja". Shown to owners and admins only (the caller gates it).
class SwitchEntryCard extends StatelessWidget {
  const SwitchEntryCard({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<AuthSession?>(
    valueListenable: context.read<Services>().auth.session,
    builder: (context, session, _) => _card(context, session),
  );

  Widget _card(BuildContext context, AuthSession? session) {
    final tokens = context.inTheme;
    // QuickBooks only where the source screen shows its tile.
    final quickbooks = session != null && switchQuickbooksOffered(session);
    final marks = Wrap(
      spacing: InSpacing.xs,
      runSpacing: InSpacing.xs,
      children: [
        for (final s in const [
          SwitchSource.quickbooks,
          SwitchSource.freshbooks,
          SwitchSource.xero,
          SwitchSource.wave,
        ])
          if (switchSourceLive(s) &&
              (quickbooks || s != SwitchSource.quickbooks))
            SwitchBrandMark(s, size: 36),
      ],
    );
    final text = Text(
      context.tr(
        !quickbooks
            ? 'switch_intro'
            : kSwitchXeroReady
            ? 'switch_card_body'
            : 'switch_card_body_no_xero',
      ),
      style: TextStyle(fontSize: 14, color: tokens.ink2, height: 1.4),
    );
    final start = FilledButton(
      key: const ValueKey('switch_start'),
      style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
      onPressed: () => context.go(kSwitchRoute),
      child: Text(context.tr('start')),
    );
    // A FormSection like every card on the page, with Start as its own action
    // in the header (docs/settings-screens.md: nothing sits between the intro
    // row and the first card).
    return FormSection(
      title: context.tr('switch_to_invoice_ninja'),
      trailing: start,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth < 480) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  marks,
                  const SizedBox(height: InSpacing.sm + InSpacing.xs),
                  text,
                ],
              );
            }
            return Row(
              children: [
                marks,
                SizedBox(width: InSpacing.lg(context)),
                Expanded(child: text),
              ],
            );
          },
        ),
      ],
    );
  }
}
