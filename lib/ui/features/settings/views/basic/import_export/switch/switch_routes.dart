import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/domain/switch_import/switch_import.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/switch/switch_other_app_screen.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/switch/switch_source_screen.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/switch/switch_upload_screen.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/switch/switch_widgets.dart';

/// The screen at `/settings/import_export/switch/<slug>`: a product's upload
/// flow, Another app, or (for a source not live here, or an unknown slug)
/// the source picker.
Widget switchScreenFor(String? slug) {
  final source = SwitchSource.fromSlug(slug);
  if (source == SwitchSource.other) return const SwitchOtherAppScreen();
  if (source != null && source.isUpload && switchSourceLive(source)) {
    return SwitchUploadScreen(source: source);
  }
  return const SwitchSourceScreen();
}

/// `GoRoute.onExit` for `switch/:source`: no leaving while its files are
/// being sent, for a `go()` that asked nobody first (a deep link). A session
/// that ended leaves at once.
Future<bool> confirmLeaveSwitchImport(
  BuildContext context,
  GoRouterState state,
) async {
  final services = context.read<Services>();
  if (services.auth.session.value == null) return true;
  final guard = services.unsavedChangesGuard;
  return !guard.isBlocked || await guard.confirmIfDirty(context);
}
