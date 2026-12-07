import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/import_api.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/e_invoice_file.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/file_drop_zone.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';

/// Import & Export → Import E-Invoices: suppliers' e-invoices, added as
/// expenses (React's Expenses → Import, `XMLImport.tsx`).
///
/// Offered to admins only, as on the server (`EDocumentRequest::authorize`).
/// The picked files belong to [companyId], so the caller keys the section by
/// it and a company switch starts over.
class EInvoiceImportSection extends StatefulWidget {
  const EInvoiceImportSection({super.key, required this.companyId});

  final String companyId;

  @override
  State<EInvoiceImportSection> createState() => _EInvoiceImportState();
}

class _EInvoiceImportState extends State<EInvoiceImportSection> {
  final List<UploadSource> _files = [];
  bool _busy = false;

  Future<void> _onFiles(List<UploadSource> sources) async {
    final accepted = <UploadSource>[];
    String? refused;
    for (final source in sources) {
      var ok = false;
      try {
        ok = await looksLikeEInvoice(source);
      } on Object {
        // Unreadable: refused below, by name.
      }
      if (ok) {
        accepted.add(source);
      } else {
        refused ??= source.fileName;
      }
    }
    if (!mounted) return;
    if (refused != null) {
      Notify.warning(
        context,
        context.tr('not_an_e_invoice', {'name': refused}),
      );
    }
    if (accepted.isNotEmpty) setState(() => _files.addAll(accepted));
  }

  /// Uploads the files one by one, dropping each from the list as the server
  /// takes it. A failure stops there, leaving the rest to try again.
  Future<void> _import() async {
    if (_busy || _files.isEmpty) return;
    final services = context.read<Services>();
    final api = ImportApi(services.apiClient);
    setState(() => _busy = true);
    try {
      while (_files.isNotEmpty) {
        final source = _files.first;
        final part = await source.toMultipartFile('documents[]');
        // The request goes out under the active company's token.
        if (!mounted ||
            services.auth.session.value?.currentCompanyId != widget.companyId) {
          return;
        }
        await api.importEInvoice(part);
        if (!mounted) return;
        setState(() => _files.remove(source));
      }
      Notify.success(context, context.tr('e_invoice_import_started'));
    } on Object catch (e) {
      if (mounted) Notify.error(context, _message(context, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _message(BuildContext context, Object e) {
    if (e is ValidationException) {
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

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return FormSection(
      title: context.tr('import_e_invoices'),
      description: context.tr('import_e_invoices_help'),
      children: [
        FileDropZone(
          allowedExtensions: kEInvoiceFileExtensions,
          allowMultiple: true,
          enabled: !_busy,
          onFiles: _onFiles,
        ),
        if (_files.isNotEmpty)
          Column(
            children: [
              for (final file in _files)
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        file.fileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: tokens.ink2),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, size: 18),
                      tooltip: context.tr('remove'),
                      onPressed: _busy
                          ? null
                          : () => setState(() => _files.remove(file)),
                    ),
                  ],
                ),
            ],
          ),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(120, 44)),
            onPressed: _busy || _files.isEmpty ? null : _import,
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
}
