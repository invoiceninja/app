import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/import_api.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/core/widgets/file_drop_zone.dart';
import 'package:admin/ui/core/widgets/form_field_pair.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/features/clients/widgets/client_limit.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';

/// The fixed-format importers reached under "Switch to Invoice Ninja" >
/// Another app → the upload groups each requires (React's `IMPORTS`).
/// FreshBooks and Wave have their own steps in the switch flow.
const kOtherAppImports = <String, List<String>>{
  'zoho': ['contacts', 'invoices'],
  'invoicely': ['clients', 'invoices'],
  'invoice2go': ['invoices'],
};

/// Upload group → the multipart `files[<key>]` name the server expects
/// (React's `FILE_KEY`).
const kThirdPartyFileKey = <String, String>{
  'clients': 'client',
  'invoices': 'invoice',
  'accounting': 'invoice',
  'contacts': 'client',
  'backup': 'backup',
};

/// Direct third-party importers (Zoho / Invoicely / Invoice2go). Fixed-schema
/// formats → no preimport/column-map; a multipart POST straight to
/// `/api/v1/import`. Mirrors React `Import.tsx`.
///
/// The apps are cards (one tap, every app visible), built from
/// [kOtherAppImports] so a new importer is one map entry; the picked app's
/// file slots come from the same map — each a labelled drop zone, two to a
/// row where the card has the width.
class ThirdPartyImportSection extends StatefulWidget {
  const ThirdPartyImportSection({super.key});

  @override
  State<ThirdPartyImportSection> createState() =>
      _ThirdPartyImportSectionState();
}

class _ThirdPartyImportSectionState extends State<ThirdPartyImportSection> {
  String _type = kOtherAppImports.keys.first;
  final Map<String, ({Uint8List bytes, String name})> _files = {};
  bool _busy = false;

  ImportApi get _api => ImportApi(context.read<Services>().apiClient);

  @override
  Widget build(BuildContext context) {
    final groups = kOtherAppImports[_type] ?? const <String>[];
    final ready = groups.every(_files.containsKey);
    return FormSection(
      title: context.tr('import_third_party'),
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(bottom: kLabelGap),
          child: ExcludeSemantics(
            child: Text(
              context.tr('import_type'),
              style: LabeledField.textStyle(context),
            ),
          ),
        ),
        Semantics(
          label: context.tr('import_type'),
          container: true,
          child: Wrap(
            spacing: InSpacing.sm,
            runSpacing: InSpacing.sm,
            children: [
              for (final t in kOtherAppImports.keys)
                _ImporterCard(
                  label: context.tr(t),
                  selected: t == _type,
                  onTap: _busy
                      ? null
                      : () => setState(() {
                          if (t == _type) return;
                          _type = t;
                          _files.clear();
                        }),
                ),
            ],
          ),
        ),
        SizedBox(height: InSpacing.md(context)),
        ...pairFields([for (final group in groups) _slot(context, group)]),
        SizedBox(height: InSpacing.md(context)),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(120, 44)),
            onPressed: (!ready || _busy) ? null : _run,
            child: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(context.tr('import')),
          ),
        ),
      ],
    );
  }

  /// One file the picked importer needs ("Clients", "Invoices"): its name
  /// over a drop zone, then the picked file's name.
  Widget _slot(BuildContext context, String group) {
    final picked = _files[group];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: kFieldVerticalGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(bottom: kLabelGap),
            child: Text(
              context.tr(group),
              style: LabeledField.textStyle(context),
            ),
          ),
          FileDropZone(
            allowedExtensions: const ['csv'],
            enabled: !_busy,
            onFiles: (sources) => _onFiles(group, sources),
          ),
          if (picked != null) ...[
            const SizedBox(height: InSpacing.sm),
            Text(
              picked.name,
              style: TextStyle(fontSize: 13, color: context.inTheme.ink2),
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _onFiles(String group, List<UploadSource> sources) async {
    if (sources.isEmpty) return;
    final source = sources.first;
    final bytes = await source.readRange(0, await source.length());
    if (!mounted) return;
    if (bytes.isEmpty) {
      Notify.warning(context, context.tr('dropzone_invalid_file_type'));
      return;
    }
    setState(() => _files[group] = (bytes: bytes, name: source.fileName));
  }

  Future<void> _run() async {
    if (_busy) return;
    final groups = kOtherAppImports[_type] ?? const <String>[];
    setState(() => _busy = true);
    try {
      await _api.runThirdPartyImport(
        importType: _type,
        files: [
          for (final group in groups)
            if (_files[group] != null)
              (
                key: kThirdPartyFileKey[group] ?? group,
                bytes: _files[group]!.bytes,
                fileName: _files[group]!.name,
              ),
        ],
      );
      if (!mounted) return;
      Notify.success(context, context.tr('import_started'));
      setState(_files.clear);
    } on Object catch (e) {
      // The Free plan's client cap: Upgrade, not a dead-end toast.
      if (mounted && !showImportClientLimit(context, e)) {
        Notify.error(context, _msg(context, e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _msg(BuildContext context, Object e) {
    if (e is ValidationException) {
      // `·`, not `\n`: a toast title is one line.
      final flat = e.fieldErrors.values
          .expand((v) => v)
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .join(' · ');
      if (flat.isNotEmpty) return flat;
    }
    if (e is DemoModeException) return context.tr('not_available');
    if (e is ApiException && e.message.trim().isNotEmpty) return e.message;
    return context.tr('an_error_occurred');
  }
}

/// One app in the chooser: a rounded card, the selected one outlined in the
/// accent. A whole-card tap target, at least 44 px tall on every platform.
class _ImporterCard extends StatelessWidget {
  const _ImporterCard({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final radius = BorderRadius.circular(InRadii.r2);
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? tokens.accentSoft : tokens.surface,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
            color: selected ? tokens.accent : tokens.border,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44, minWidth: 120),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: InSpacing.lg(context),
                vertical: InSpacing.sm,
              ),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                widthFactor: 1,
                heightFactor: 1,
                child: Text(
                  label,
                  style: TextStyle(
                    color: tokens.ink,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
