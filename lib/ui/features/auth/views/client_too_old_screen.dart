import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/app_reload.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/install_channel.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/repositories/local_data_disposer.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/dialogs/confirm_sign_out_dialog.dart';

/// Rendered when the server's `x-minimum-client-version` exceeds our
/// `kClientVersion`. No Retry — the next request would just bounce the same
/// way. The user's only useful actions are "update the app" (out of band,
/// except on the web, where Reload loads the build the server now serves)
/// and "sign out" (in case they want to point at a different server).
class ClientTooOldScreen extends StatelessWidget {
  const ClientTooOldScreen({
    this.isWeb = kIsWeb,
    this.reload = reloadApp,
    super.key,
  });

  /// Whether to show the web's Reload button and instruction — a parameter
  /// so a test can render both.
  final bool isWeb;

  /// Reloads the page — web only. Injectable for tests.
  final void Function() reload;

  @override
  Widget build(BuildContext context) {
    final services = context.read<Services>();
    final instructionKey = updateRequiredInstructionKeyForThisBuild(
      isWeb: isWeb,
    );
    return Scaffold(
      body: SafeArea(
        child: ValueListenableBuilder<({String minRequired, String current})?>(
          valueListenable: services.clientTooOld,
          builder: (context, info, _) {
            final theme = Theme.of(context);
            final min = info?.minRequired ?? '?';
            final current = info?.current ?? '?';
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Icon(
                        Icons.system_update_alt,
                        size: 72,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        context.tr('update_required_title'),
                        style: theme.textTheme.headlineSmall,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        context.tr('update_required_versions', {
                          'current': current,
                          'min': min,
                        }),
                        style: theme.textTheme.bodyMedium,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 8),
                      // Where this build updates from: its own store only,
                      // so an Apple build never names another (2.3.10).
                      Text(
                        context.tr(instructionKey),
                        style: theme.textTheme.bodyMedium,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 24),
                      // Side by side, each half the width; on native Sign
                      // out is alone and spans it, as it always has.
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(64, 40),
                              ),
                              icon: const Icon(Icons.logout),
                              label: Text(context.tr('sign_out')),
                              onPressed: () async {
                                // Same rule as the 401 path: a destructive
                                // logout wipes the outbox, so preserve the
                                // local DB while unsynced edits are still
                                // queued. Resolved once, up front, because it
                                // picks the copy as well as the call.
                                final preserve = await services.sync
                                    .hasUnsyncedWork();
                                if (!context.mounted) return;
                                // On the preserve path nothing is cleared, so
                                // the default warning would be false in
                                // exactly the case that matters.
                                if (!await showConfirmSignOutDialog(
                                  context,
                                  message: preserve
                                      ? context.tr(
                                          'sign_out_keep_unsynced_warning',
                                        )
                                      : null,
                                )) {
                                  return;
                                }
                                if (!context.mounted) return;
                                // Only now. `clientTooOld` sits in the
                                // router's refreshListenable, so clearing it
                                // redirects off /too-old on the next frame —
                                // do it before the prompt and a CANCEL strands
                                // the user on the dashboard of a server that
                                // rejects every request.
                                services.clientTooOld.value = null;
                                await services.auth.logout(
                                  data: preserve
                                      ? LocalDataPolicy.keep
                                      : LocalDataPolicy.destroy,
                                );
                              },
                            ),
                          ),
                          if (isWeb) ...[
                            SizedBox(width: InSpacing.md(context)),
                            Expanded(
                              child: FilledButton.icon(
                                key: const ValueKey('client_too_old_reload'),
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size(64, 44),
                                ),
                                icon: const Icon(Icons.refresh),
                                label: Text(context.tr('reload')),
                                onPressed: reload,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
