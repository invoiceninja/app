import 'package:material_ui/material_ui.dart';

import 'package:admin/domain/switch_import/switch_import.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/switch/switch_other_app_screen.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/switch/switch_source_screen.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/switch/switch_upload_screen.dart';

/// The screen at `/settings/import_export/switch/<slug>`: a product's upload
/// flow, Another app, or (for a source not live here, or an unknown slug)
/// the source picker.
Widget switchScreenFor(String? slug) {
  final source = SwitchSource.fromSlug(slug);
  if (source == SwitchSource.other) return const SwitchOtherAppScreen();
  if (source != null && source.isUpload) {
    return SwitchUploadScreen(source: source);
  }
  return const SwitchSourceScreen();
}
