import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/domain/switch_import/switch_import.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/settings/settings_actions.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/switch/switch_widgets.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/ui/features/settings/widgets/settings_form_shell.dart';
import 'package:admin/ui/features/settings/widgets/settings_screen_scaffold.dart';

/// Today's QuickBooks screen, which the QuickBooks tile opens until slice 2
/// brings QuickBooks into this flow.
const String kSwitchQuickbooksRoute =
    '/settings/account_management/integrations/quickbooks';

/// The QuickBooks screen's own gate (React's `usePaidOrSelfhost`).
bool switchQuickbooksOffered(AuthSession session) =>
    session.isSelfHosted || session.hasProAccess;

/// Creates a company and opens [landOn] in it. The default is
/// [SettingsActions.addCompany]; a test passes its own.
typedef SwitchAddCompany =
    Future<void> Function(BuildContext context, String landOn);

Future<void> _addCompany(BuildContext context, String landOn) =>
    SettingsActions.addCompany(context, landOn: landOn);

/// `/settings/import_export/switch`: "Where are you coming from?" One tile per
/// product, each saying how it comes over, what comes with it and what does
/// not, in words. FreshBooks, Wave and Another app are live; QuickBooks opens
/// today's QuickBooks screen, its tile shown only where the account may use
/// it; Xero shows only once [kSwitchXeroReady].
class SwitchSourceScreen extends StatefulWidget {
  const SwitchSourceScreen({
    super.key,
    this.addCompany = _addCompany,
    this.xeroReady = kSwitchXeroReady,
  });

  /// [kSwitchXeroReady], a parameter only so a test can try both.
  final bool xeroReady;

  final SwitchAddCompany addCompany;

  @override
  State<SwitchSourceScreen> createState() => _SwitchSourceScreenState();
}

class _SwitchSourceScreenState extends State<SwitchSourceScreen> {
  /// "Import into a new company": the company is created when a tile is
  /// picked, before any upload.
  bool _newCompany = false;

  /// A tile asked for the new company. It may land long after, from the
  /// error's Retry, so the session says when it did.
  bool _creating = false;
  late final ValueListenable<AuthSession?> _session;
  Set<String> _companies = const {};

  static Set<String> _idsOf(AuthSession? s) => {
    for (final c in s?.companies ?? const <AuthCompany>[]) c.id,
  };

  @override
  void initState() {
    super.initState();
    _session = context.read<Services>().auth.session;
    _session.addListener(_onSession);
  }

  @override
  void dispose() {
    _session.removeListener(_onSession);
    super.dispose();
  }

  /// Created: this screen stays under the upload, and another tile picked
  /// here later would create a second company. Until then the switch stays on,
  /// or a tile picked after backing out would import into the company the
  /// user avoided.
  void _onSession() {
    final current = _session.value?.currentCompanyId;
    if (!_creating || !mounted || current == null) return;
    // Created and switched to: while the old company is still the current
    // one, the switch stays on.
    if (_companies.contains(current)) return;
    _creating = false;
    setState(() => _newCompany = false);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AuthSession?>(
      valueListenable: context.read<Services>().auth.session,
      builder: (context, session, _) => SettingsScreenScaffold(
        titleKey: 'switch_to_invoice_ninja',
        body: SettingsFormShell(
          child: FormSectionSideLayout(
            enabled: false,
            child: _body(context, session),
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context, AuthSession? session) {
    final me = session?.currentCompany;
    final admin =
        me != null && maySwitchImport(isAdmin: me.isAdmin, isOwner: me.isOwner);
    if (!admin) {
      return SwitchNote(
        key: const ValueKey('switch_admins_only'),
        icon: Icons.lock_outline,
        text: context.tr('switch_admins_only'),
      );
    }
    final quickbooks = switchQuickbooksOffered(session!);
    final canAddCompany = session.canAddCompany == CanAddCompanyResult.ok;
    final tokens = context.inTheme;
    final tiles = <Widget>[
      // Shown only where React shows its QuickBooks integration (paid hosted
      // or self-hosted), never as coming soon.
      if (quickbooks)
        _SourceTile(
          source: SwitchSource.quickbooks,
          effort: context.tr('switch_effort_connect'),
          connect: true,
          kinds: const ['clients', 'products', 'switch_invoices_with_lines'],
          note: context.tr('switch_quickbooks_note'),
          onTap: () => _open(SwitchSource.quickbooks),
        ),
      _SourceTile(
        source: SwitchSource.freshbooks,
        effort: context.tr('switch_effort_upload_range', {
          'min': '2',
          'max': '4',
        }),
        kinds: const [
          'clients',
          'switch_invoices_with_lines',
          'payments',
          'products',
          'expenses',
        ],
        note: context.tr(switchSourceNoteKey(SwitchSource.freshbooks)),
        onTap: () => _open(SwitchSource.freshbooks),
      ),
      // Xero's exports go through the generic CSV, each with a proposed
      // column map.
      if (widget.xeroReady)
        _SourceTile(
          source: SwitchSource.xero,
          effort: context.tr('switch_effort_upload_range', {
            'min': '1',
            'max': '3',
          }),
          kinds: const [
            'clients',
            'switch_invoices_with_lines',
            'payments',
            'products',
          ],
          note: context.tr(switchSourceNoteKey(SwitchSource.xero)),
          onTap: () => _open(SwitchSource.xero),
        ),
      _SourceTile(
        source: SwitchSource.wave,
        effort: context.tr('switch_effort_upload', {'count': '2'}),
        kinds: const ['clients', 'invoices', 'payments', 'vendors', 'expenses'],
        note: context.tr(switchSourceNoteKey(SwitchSource.wave)),
        onTap: () => _open(SwitchSource.wave),
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SwitchStepBar(current: 0),
        SizedBox(height: InSpacing.lg(context)),
        SwitchHeading(context.tr('switch_where_from')),
        const SizedBox(height: InSpacing.xs),
        Text(
          context.tr('switch_intro'),
          style: TextStyle(fontSize: 14, color: tokens.ink2, height: 1.4),
        ),
        const SizedBox(height: InSpacing.sm),
        SwitchNote(
          icon: Icons.wifi_outlined,
          text: context.tr('switch_needs_connection'),
        ),
        SizedBox(height: InSpacing.lg(context)),
        LayoutBuilder(
          builder: (context, constraints) {
            final gap = InSpacing.md(context);
            if (constraints.maxWidth < 640) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final t in tiles) ...[t, SizedBox(height: gap)],
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < tiles.length; i += 2) ...[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: tiles[i]),
                      SizedBox(width: gap),
                      Expanded(
                        child: i + 1 < tiles.length
                            ? tiles[i + 1]
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                  SizedBox(height: gap),
                ],
              ],
            );
          },
        ),
        _SourceTile(
          source: SwitchSource.other,
          title: context.tr('switch_another_app'),
          effort: context.tr('switch_effort_upload_any'),
          note: context.tr('switch_another_app_body'),
          onTap: () => _open(SwitchSource.other),
        ),
        if (canAddCompany) ...[
          SizedBox(height: InSpacing.lg(context)),
          // Its own Material, so the tile's ink shows (a decorated box
          // between a ListTile and its Material hides it).
          Material(
            color: tokens.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(InRadii.r3),
              side: BorderSide(color: tokens.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: SwitchListTile(
              key: const ValueKey('switch_new_company'),
              value: _newCompany,
              onChanged: (v) => setState(() => _newCompany = v),
              title: Text(context.tr('switch_new_company')),
              subtitle: Text(context.tr('switch_new_company_help')),
            ),
          ),
        ],
        SizedBox(height: InSpacing.lg(context)),
        SwitchNote(
          icon: Icons.lock_outline,
          text:
              '${context.tr('switch_admins_only')} '
              '${context.tr('switch_quickbooks_desktop')}',
        ),
      ],
    );
  }

  Future<void> _open(SwitchSource source) async {
    final route = source == SwitchSource.quickbooks
        ? kSwitchQuickbooksRoute
        : switchSourceRoute(source);
    if (_newCompany) {
      _creating = true;
      _companies = _idsOf(_session.value);
      await widget.addCompany(context, route);
      return;
    }
    context.go(route);
  }
}

/// One product: its mark and name, how it comes over (Connect, or Upload with
/// the number of exports), what comes with it, and its limits in words. The
/// whole tile is the target; a tile with no [onTap] is not live yet.
class _SourceTile extends StatelessWidget {
  const _SourceTile({
    required this.source,
    required this.effort,
    required this.note,
    required this.onTap,
    this.title,
    this.kinds = const [],
    this.connect = false,
  });

  final SwitchSource source;
  final String? title;
  final String effort;
  final bool connect;
  final List<String> kinds;
  final String note;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final live = onTap != null;
    final radius = BorderRadius.circular(InRadii.r3);
    final name = title ?? source.brandName;
    return Semantics(
      button: live,
      enabled: live,
      child: Material(
        color: tokens.surface,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: tokens.border),
        ),
        child: InkWell(
          key: ValueKey('switch_tile_${source.slug}'),
          borderRadius: radius,
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.all(InSpacing.lg(context)),
            child: Opacity(
              opacity: live ? 1 : 0.7,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SwitchBrandMark(source),
                      const SizedBox(width: InSpacing.sm + InSpacing.xs),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              name,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                color: tokens.ink,
                              ),
                            ),
                            const SizedBox(height: InSpacing.xs),
                            _EffortBadge(
                              text: effort,
                              connect: connect && live,
                              live: live,
                            ),
                          ],
                        ),
                      ),
                      if (live)
                        // Mirrored in RTL (matchTextDirection).
                        Icon(Icons.chevron_right, color: tokens.ink3),
                    ],
                  ),
                  if (kinds.isNotEmpty) ...[
                    const SizedBox(height: InSpacing.sm + InSpacing.xs),
                    Wrap(
                      spacing: InSpacing.xs,
                      runSpacing: InSpacing.xs,
                      children: [
                        for (final k in kinds) _KindChip(context.tr(k)),
                      ],
                    ),
                  ],
                  const SizedBox(height: InSpacing.sm + InSpacing.xs),
                  SwitchNote(text: note),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EffortBadge extends StatelessWidget {
  const _EffortBadge({
    required this.text,
    required this.connect,
    required this.live,
  });

  final String text;
  final bool connect;
  final bool live;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: InSpacing.sm,
        vertical: 3,
      ),
      decoration: BoxDecoration(
        color: connect ? tokens.accentSoft : tokens.surfaceAlt,
        borderRadius: BorderRadius.circular(InRadii.r1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            !live
                ? Icons.schedule_outlined
                : connect
                ? Icons.link
                : Icons.upload_outlined,
            size: 14,
            color: connect ? tokens.accentInk : tokens.ink2,
          ),
          const SizedBox(width: InSpacing.xs),
          Flexible(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: connect ? tokens.accentInk : tokens.ink2,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _KindChip extends StatelessWidget {
  const _KindChip(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: InSpacing.sm,
        vertical: 3,
      ),
      decoration: BoxDecoration(
        border: Border.all(color: tokens.border),
        borderRadius: BorderRadius.circular(InRadii.r1),
      ),
      child: Text(label, style: TextStyle(fontSize: 13, color: tokens.ink2)),
    );
  }
}
