import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/domain/bank_account.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/features/bank_accounts/widgets/bank_connect.dart';

/// The provider a stale account reconnects through + (GoCardless only) its
/// known institution id.
typedef ReconnectArgs = ({BankFeedProvider provider, String? institutionId});

/// Map a [BankAccount]'s integration type to the provider to reconnect
/// through and, for GoCardless (Nordigen) only, its known institution id, so
/// the user isn't re-prompted to pick a bank — mirrors React
/// `handleConnectNordigen`. Enable Banking passes none: its connect page
/// ignores `institution_id` and shows its bank picker again (React does the
/// same).
///
/// **Throws** [ArgumentError] for an unrecognised type, so the caller
/// surfaces an error rather than opening some other provider's page. Pure +
/// top-level so the derivation is unit-testable without widget scaffolding
/// (the `buildPeppolSetupPayload` pattern).
ReconnectArgs bankReconnectArgs(BankAccount a) {
  final provider = BankFeedProvider.fromWire(a.integrationType);
  if (provider == null) {
    throw ArgumentError('Unsupported bank integration: ${a.integrationType}');
  }
  return (
    provider: provider,
    institutionId: provider == BankFeedProvider.nordigen
        ? a.nordigenInstitutionId
        : null,
  );
}

/// Inline warning rendered when the bank integration's upstream provider
/// has dropped the connection (`disabledUpstream == true` + an
/// integration type set). Reconnect re-triggers the existing hosted
/// connect flow (`one_time_token` → provider page → browser) — there is no
/// separate reconnect endpoint; React does the same. For GoCardless the
/// stale link's institution id is passed so the user isn't re-prompted to
/// pick a bank; an expired consent (`EXPIRED`) says so, since a bank asks
/// for it to be renewed every few months and "connection lost" reads as a
/// fault.
///
/// The provider + server own the OAuth/credential exchange; the app opens
/// the page and confirms the result on return (`BankConnectReturnWatch`).
/// Mirrors the Peppol-CorpPass precedent: a
/// one-shot external-auth redirect, launched directly (not an outbox
/// mutation — you can't relink a bank offline).
///
/// Shared by `BankAccountEditScreen` and `BankAccountDetailScreen`.
class ReconnectBanner extends StatefulWidget {
  const ReconnectBanner({super.key, required this.account});

  final BankAccount account;

  @override
  State<ReconnectBanner> createState() => _ReconnectBannerState();
}

class _ReconnectBannerState extends State<ReconnectBanner> {
  bool _busy = false;

  Future<void> _reconnect() async {
    if (_busy) return;
    final account = widget.account;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final ReconnectArgs args;
    try {
      args = bankReconnectArgs(account);
    } catch (_) {
      Notify.error(
        context,
        context.tr('an_error_occurred'),
        messenger: messenger,
      );
      return;
    }
    setState(() => _busy = true);
    try {
      await startBankConnect(
        context,
        provider: args.provider,
        institutionId: args.institutionId,
        // The bank's own name only: when the server had none for it (blank,
        // or Enable Banking's fallback `EnableBanking`) the generic "finish
        // in your browser" reads right, and "choose Enable Banking" would not.
        reconnectBankName: BankFeedProvider.fromWire(account.provider) == null
            ? account.provider
            : null,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.account.needsReconnect) return const SizedBox.shrink();
    final tokens = context.inTheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tokens.overdueSoft,
        borderRadius: BorderRadius.circular(InRadii.r2),
        border: Border.all(color: tokens.overdue.withValues(alpha: 0.4)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(Icons.link_off, color: tokens.overdue, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              context.tr(
                widget.account.status.trim().toUpperCase() == 'EXPIRED'
                    ? 'bank_access_expired_help'
                    : 'reconnect_bank_account_help',
              ),
              style: TextStyle(color: tokens.ink, fontSize: 13),
            ),
          ),
          const SizedBox(width: 12),
          OutlinedButton.icon(
            onPressed: _busy ? null : _reconnect,
            icon: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh, size: 16),
            label: Text(context.tr('reconnect')),
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
          ),
        ],
      ),
    );
  }
}
