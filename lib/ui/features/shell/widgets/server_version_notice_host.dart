import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/app/version.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';

/// Tells the user, by a warning toast, when their self-hosted server is older
/// than this app supports ([AppVersion.kMinServerVersion]) — once per server
/// and version per launch, so a refresh does not repeat it. Without it a
/// feature the old server lacks just failed with the server's own error.
///
/// The version is the session's `account.current_version`, which every
/// sign-in and `/refresh` brings, else the last `x-app-version` header
/// (`Services.serverVersion`). Hosted, the demo and an unknown version are
/// never warned ([AppVersion.serverNeedsUpgrade]). Mounted in the
/// authenticated shell, so it never lands over `/login`. docs/server-too-old.md
class ServerVersionNoticeHost extends StatefulWidget {
  const ServerVersionNoticeHost({required this.child, super.key});

  final Widget child;

  /// What this launch already said: `<server url>|<version>`. Static, so a
  /// shell rebuilt (a company switch, a re-login) does not say it again.
  static final Set<String> _told = {};

  @visibleForTesting
  static void resetForTest() => _told.clear();

  @override
  State<ServerVersionNoticeHost> createState() =>
      _ServerVersionNoticeHostState();
}

class _ServerVersionNoticeHostState extends State<ServerVersionNoticeHost> {
  Services? _services;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_services != null) return;
    final services = context.read<Services>();
    _services = services;
    services.auth.session.addListener(_check);
    services.serverVersion.addListener(_check);
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void dispose() {
    _services?.auth.session.removeListener(_check);
    _services?.serverVersion.removeListener(_check);
    super.dispose();
  }

  void _check() {
    if (!mounted) return;
    final services = _services!;
    final AuthSession? session = services.auth.session.value;
    if (session == null || session.isDemo) return;
    final installed = session.serverCurrentVersion.trim();
    final version = installed.isNotEmpty
        ? installed
        : (services.serverVersion.value ?? '').trim();
    if (!AppVersion.serverNeedsUpgrade(version, isHosted: session.isHosted)) {
      return;
    }
    if (!ServerVersionNoticeHost._told.add('${session.baseUrl}|$version')) {
      return;
    }
    services.toasts.show(
      variant: NotifyVariant.warning,
      message: context.tr('server_needs_update', {
        'version': version,
        'minimum': AppVersion.kMinServerVersion,
      }),
      // Unasked, and maybe while the user is busy elsewhere, like a download
      // that just became ready.
      atLeast: const Duration(seconds: 30),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
