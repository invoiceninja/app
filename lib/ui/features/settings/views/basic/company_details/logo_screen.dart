import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/file_drop_zone.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/features/settings/views/basic/company_details/logo_crop_screen.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/view_models/settings_draft_view_model.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/ui/features/settings/widgets/settings_form_shell.dart';
import 'package:admin/utils/url_safety.dart';

/// Searchable label keys rendered by this tab. See
/// `kCompanyDetailsDetailsSearchKeys` for the colocation pattern.
const kCompanyDetailsLogoSearchKeys = <String>['logo'];

/// "Logo" tab — shows the current logo (if any), lets the user drop a file or
/// click to replace it, or remove it. Uploads go through the outbox so they
/// survive offline: the company's as an `update` row with `_action:
/// upload_logo`, a group's or a client's as a `logo_upload` row to its own
/// record (`POST /group_settings/{id}` / `/clients/{id}`, as React sends).
///
/// At group / client scope the tab shows the logo the scope prints: its own
/// when it has one, else the inherited one dimmed like any un-overridden
/// field. Remove drops the scope's own logo (the cascade's null, saved with
/// the page), which puts the inherited one back.
class CompanyDetailsLogoScreen extends StatelessWidget {
  const CompanyDetailsLogoScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<SettingsDraftHost>();
    final services = context.read<Services>();
    // The merged view: the scope's own logo, else the one it inherits.
    final logoUrl = vm.settings.companyLogo;
    final ownLogo = vm.draftSettings.companyLogo;
    final inherited = vm.isCascadeScope && (ownLogo == null || ownLogo.isEmpty);
    // Reject non-https / malformed URLs server-side could otherwise set — we
    // don't want a hostile server tracking renders or downgrading to plain
    // http. Cache-bust on `updatedAt` so replacing the logo invalidates
    // Flutter's image cache (the server reuses the same URL across uploads).
    // A group or client has no Company draft; its uploads get a fresh name
    // (`UploadAvatar` stores each under a new hash), so its URL needs none.
    final displayUrl = isSafeHttpsUrl(logoUrl)
        ? '$logoUrl${logoUrl!.contains('?') ? '&' : '?'}v=${vm.draft?.updatedAt ?? 0}'
        : null;
    final tokens = context.inTheme;
    // Remove only what this scope owns — an inherited logo is not its to drop.
    final hasLogo = vm.isCascadeScope
        ? !inherited
        : logoUrl != null && logoUrl.isNotEmpty;

    return SettingsFormShell(
      sections: [
        FormSection(
          title: context.tr('logo'),
          children: [
            FileDropZone(
              allowedExtensions: const ['png', 'jpg', 'jpeg', 'gif', 'webp'],
              idleLabelKey: 'drop_your_logo_here',
              preview: displayUrl != null
                  ? Opacity(
                      key: ValueKey(inherited ? 'logo-inherited' : 'logo-own'),
                      // OverridableField's dimming for an inherited value.
                      opacity: inherited ? 0.65 : 1,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 140),
                        child: Image.network(
                          displayUrl,
                          fit: BoxFit.contain,
                          errorBuilder: (context, error, stack) => Icon(
                            Icons.broken_image_outlined,
                            size: 48,
                            color: tokens.ink3,
                          ),
                        ),
                      ),
                    )
                  : null,
              onFiles: (sources) => _processLogo(context, services, sources),
            ),
            if (hasLogo) ...[
              SizedBox(height: InSpacing.md(context)),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(64, 40),
                  ),
                  icon: const Icon(Icons.delete_outline),
                  label: Text(context.tr('remove')),
                  // '' at company scope survives the settings PUT merge; at
                  // group / client scope the clear is the cascade's null
                  // (`SettingsDraftHost.isCascadeScope`).
                  onPressed: () => vm.updateSettings(
                    (s) =>
                        s.copyWith(companyLogo: vm.isCascadeScope ? null : ''),
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  /// Defence in depth: the picker filters to images at the OS level, but a
  /// re-check on the Dart side bounds file size and rejects formats the
  /// server can't render (e.g. HEIC on some pickers).
  static const _kMaxLogoBytes = 5 * 1024 * 1024;
  static const _kLogoExts = {'.png', '.jpg', '.jpeg', '.gif', '.webp'};

  /// Shared validate → crop → upload tail for both the dropped and the
  /// click-picked file (a logo is single-image, so we take the first source).
  Future<void> _processLogo(
    BuildContext context,
    Services services,
    List<UploadSource> sources,
  ) async {
    if (sources.isEmpty) return;
    // Captured before the awaits: the scope can't change under this mount
    // (`_SettingsLevelKeyed` remounts the page on a level flip).
    final level = context.read<SettingsLevelController?>();
    final companyId = services.auth.session.value?.currentCompanyId ?? '';
    final source = sources.first;
    final successText = context.tr('uploaded_logo');
    final invalidTypeText = context.tr('dropzone_invalid_file_type');
    final tooLargeText = context.tr('upload_too_large_with_size', {
      'size': '${_kMaxLogoBytes ~/ (1024 * 1024)}',
    });
    final uploadFailedTitle = context.tr('error_uploading_logo');
    try {
      final ext = p.extension(source.fileName).toLowerCase();
      if (!_kLogoExts.contains(ext)) {
        Notify.warning(context, invalidTypeText);
        return;
      }
      final size = await source.length();
      if (!context.mounted) return;
      if (size > _kMaxLogoBytes) {
        Notify.warning(context, tooLargeText);
        return;
      }
      final sourceBytes = await source.readRange(0, size);
      if (!context.mounted) return;
      // Crop step (React parity: logo is cropped before upload).
      final cropped = await showLogoCropScreen(context, sourceBytes);
      if (cropped == null || !context.mounted) return;
      // Re-validate the CROPPED output: `crop_your_image` re-encodes the crop
      // region as PNG (no downscale), which can exceed the limit even when the
      // source passed.
      if (cropped.lengthInBytes > _kMaxLogoBytes) {
        Notify.warning(context, tooLargeText);
        return;
      }
      // The cropped logo is already fully in memory, so carry the bytes
      // straight to the outbox (base64 in the mutation payload) on every
      // platform.
      await uploadScopedLogo(
        services,
        level: level,
        companyId: companyId,
        source: BytesUploadSource(cropped, 'logo.png'),
      );
      if (!context.mounted) return;
      Notify.success(context, successText);
    } catch (e) {
      if (!context.mounted) return;
      Notify.error(context, uploadFailedTitle, error: e);
    }
  }
}

/// Queue [source] as the logo of whatever the settings page is scoped to: the
/// company, or the group / client on [level]. Each goes to its own record's
/// endpoint — never the company's from a group or client page.
@visibleForTesting
Future<void> uploadScopedLogo(
  Services services, {
  required SettingsLevelController? level,
  required String companyId,
  required UploadSource source,
}) {
  final targetId = level?.targetId;
  if (level != null && level.isGroup && targetId != null) {
    return services.groupSettings.uploadLogo(
      companyId: companyId,
      entityId: targetId,
      source: source,
    );
  }
  if (level != null && level.isClient && targetId != null) {
    return services.clients.uploadLogo(
      companyId: companyId,
      entityId: targetId,
      source: source,
    );
  }
  return services.company.uploadLogo(companyId: companyId, source: source);
}
