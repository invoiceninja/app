import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/data/models/domain/bank_account.dart';
import 'package:admin/data/models/domain/import_preview.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/import_api.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/dialogs/confirm_action_dialog.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/core/widgets/file_drop_zone.dart';
import 'package:admin/ui/core/widgets/form_field_pair.dart';
import 'package:admin/ui/core/widgets/in_date_field.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/searchable_dropdown_field.dart';
import 'package:admin/ui/features/clients/widgets/client_limit.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/e_invoice_import_section.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/ui/features/settings/widgets/settings_form_shell.dart';
import 'package:admin/ui/features/settings/widgets/settings_screen_scaffold.dart';

/// Search keys for the settings search catalog. Every entry must be rendered
/// as a `context.tr('<key>')` label somewhere in this screen — enforced by
/// `search_catalog_consistency_test`.
const kImportExportSearchKeys = <String>[
  'import',
  'import_e_invoices',
  'export',
  'import_type',
  'company_migration',
  'column_mapping',
  'import_settings',
  'import_data',
];

enum _Step { pick, map, done }

/// CSV-export entity → the `date_key`s the server accepts for date filtering
/// (empty = no date filter offered). Ported from React `Export.tsx`.
const _kExportDates = <String, List<String>>{
  'clients': ['created_at'],
  'client_contacts': ['created_at'],
  'invoices': ['date', 'due_date', 'partial_due_date'],
  'invoice_items': ['date', 'due_date', 'partial_due_date'],
  'quotes': ['date', 'due_date', 'partial_due_date'],
  'quote_items': ['date', 'due_date', 'partial_due_date'],
  'credits': ['date', 'due_date', 'partial_due_date'],
  'recurring_invoices': ['date', 'due_date', 'partial_due_date'],
  'expenses': ['date', 'payment_date'],
  'payments': ['date'],
  'documents': ['created_at'],
  'products': ['created_at'],
  'tasks': ['created_at'],
  'activities': <String>[],
  'purchase_orders': <String>[],
  'purchase_order_items': <String>[],
  'vendors': <String>[],
};

/// CSV-export types that carry document attachments (old-Flutter
/// `hasDocuments`) — only these expose the "Attach Documents" toggle.
const _kExportHasDocuments = <String>{
  'clients',
  'invoices',
  'invoice_items',
  'quotes',
  'quote_items',
  'credits',
  'expenses',
  'payments',
  'products',
  'tasks',
  'vendors',
  'purchase_orders',
  'purchase_order_items',
};

/// `date_range` identifier → localization key. Ported from React `Export.tsx`.
///
/// `all_time` leads and is the default once a date column is picked (React
/// #3373; the server reads it as "no bound", `BaseExport`). Choosing a date
/// column used to narrow the export silently to the last 7 days — picking
/// *which* date to filter on is not a request to filter by a week.
const _kDefaultExportDateRange = 'all_time';
const _kDateRanges = <(String, String)>[
  ('all_time', 'all_time'),
  ('last7', 'last_7_days'),
  ('last30', 'last_30_days'),
  ('this_month', 'this_month'),
  ('last_month', 'last_month'),
  ('this_quarter', 'this_quarter'),
  ('last_quarter', 'last_quarter'),
  ('this_year', 'this_year'),
  ('last_year', 'last_year'),
  ('custom', 'custom'),
];

/// Third-party importer → required upload groups. Ported from React `Import.tsx`.
const _kThirdPartyImports = <String, List<String>>{
  'freshbooks': ['clients', 'invoices'],
  'invoice2go': ['invoices'],
  'invoicely': ['clients', 'invoices'],
  'waveaccounting': ['clients', 'accounting'],
  'zoho': ['contacts', 'invoices'],
  'quickbooks': ['backup'],
};

/// Upload group → the multipart `files[<key>]` name the server expects.
const _kThirdPartyFileKey = <String, String>{
  'clients': 'client',
  'invoices': 'invoice',
  'accounting': 'invoice',
  'contacts': 'client',
  'backup': 'backup',
};

/// `/settings/import_export` — CSV data import. Three-stage flow mirroring
/// React/admin-portal: pick entity + file → `/api/v1/preimport` → map each
/// CSV column to an entity field → `/api/v1/import`. The server runs the
/// import asynchronously and emails the user on completion.
class ImportExportScreen extends StatefulWidget {
  const ImportExportScreen({super.key});

  @override
  State<ImportExportScreen> createState() => _ImportExportScreenState();
}

class _ImportExportScreenState extends State<ImportExportScreen> {
  /// Export report types — mirrors React's `Export.tsx` `ExportType` union
  /// (`POST /api/v1/reports/<type>`). Every entry has a localized label in
  /// `en.json` already.
  static const List<String> _exportTypes = [
    'clients',
    'client_contacts',
    'invoices',
    'invoice_items',
    'quotes',
    'quote_items',
    'credits',
    'recurring_invoices',
    'payments',
    'expenses',
    'products',
    'vendors',
    'purchase_orders',
    'purchase_order_items',
    'tasks',
    'documents',
    'activities',
  ];

  _Step _step = _Step.pick;
  String _entity = kImportableEntities.first;
  String _exportType = 'clients';
  bool _exporting = false;
  String? _fileName;
  Uint8List? _bytes;
  bool _busy = false;
  bool _skipHeader = true;
  // Required only when [_entity] == 'bank_transaction' — the server needs a
  // target bank integration to attach imported transactions to.
  String? _bankIntegrationId;

  ImportPreview? _preview;
  // Column index → selected field path ('' = skip).
  final Map<int, String> _map = {};

  // Company-migration (import_json) state — independent of the CSV flow.
  UploadSource? _migrationSource;
  String? _migrationFileName;
  // Both off until the user turns one on, as React's `UploadCompanyImport`
  // starts them, so Import does nothing the user did not choose: Import
  // Settings overwrites the company's settings and logo, and Import Data
  // deletes the company's existing records before it imports the backup's
  // (`CompanyImport::purgeCompanyData`).
  bool _migrationImportSettings = false;
  bool _migrationImportData = false;
  bool _migrationBusy = false;

  // CSV-export date filter (mirrors React Export.tsx). Null key = no filter.
  String? _exportDateKey;
  String _exportDateRange = _kDefaultExportDateRange;
  DateTime? _exportStart;
  DateTime? _exportEnd;
  // CSV-export option toggles (old-Flutter parity). `_exportDocuments` is only
  // offered for document-bearing types (see `_kExportHasDocuments`).
  bool _exportDocuments = false;
  bool _exportIncludeDeleted = false;

  // Third-party importer state (freshbooks / wave / zoho / …). Each required
  // group holds the bytes + display name of one picked file.
  String _thirdPartyType = 'freshbooks';
  final Map<String, ({Uint8List bytes, String name})> _thirdPartyFiles = {};
  bool _thirdPartyBusy = false;

  ImportApi get _api => ImportApi(context.read<Services>().apiClient);

  Future<void> _onCsvFiles(List<UploadSource> sources) async {
    if (sources.isEmpty) return;
    final source = sources.first;
    final bytes = await source.readRange(0, await source.length());
    if (!mounted) return;
    if (bytes.isEmpty) {
      Notify.warning(context, context.tr('dropzone_invalid_file_type'));
      return;
    }
    setState(() {
      _fileName = source.fileName;
      _bytes = bytes;
    });
  }

  Future<void> _runPreImport() async {
    if (_busy) return;
    final bytes = _bytes;
    if (bytes == null) return;
    setState(() => _busy = true);
    try {
      final preview = await _api.preImport(
        entity: _entity,
        fileName: _fileName ?? 'import.csv',
        bytes: bytes,
      );
      if (!mounted) return;
      _map.clear();
      // Seed from server hints (index into `available`, -1 = no guess).
      for (var i = 0; i < preview.columns.length; i++) {
        final hint = i < preview.hints.length ? preview.hints[i] : -1;
        if (hint >= 0 && hint < preview.available.length) {
          _map[i] = preview.available[hint];
        } else {
          _map[i] = '';
        }
      }
      setState(() {
        _preview = preview;
        _step = _Step.map;
      });
    } on Object catch (e) {
      // The Free plan's client cap: Upgrade, not a dead-end toast.
      if (mounted && !showImportClientLimit(context, e)) {
        Notify.error(context, _msg(context, e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runImport() async {
    if (_busy) return;
    final preview = _preview;
    if (preview == null) return;
    setState(() => _busy = true);
    try {
      await _api.runImport(
        hash: preview.hash,
        entity: _entity,
        skipHeader: _skipHeader,
        columnMap: _map,
        bankIntegrationId: _bankIntegrationId,
      );
      if (!mounted) return;
      setState(() => _step = _Step.done);
    } on Object catch (e) {
      // The Free plan's client cap: Upgrade, not a dead-end toast.
      if (mounted && !showImportClientLimit(context, e)) {
        Notify.error(context, _msg(context, e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _reset() {
    setState(() {
      _step = _Step.pick;
      _fileName = null;
      _bytes = null;
      _preview = null;
      _map.clear();
      _skipHeader = true;
      _bankIntegrationId = null;
    });
  }

  String _msg(BuildContext context, Object e) {
    if (e is ValidationException) {
      // `·`, not `\n`: this is the toast *title*, which the toast controller
      // flattens to a single line — a newline join would run the messages
      // together with no separator. `trim()` because a whitespace-only entry
      // passes `isNotEmpty` and contributes a blank segment.
      final flat = e.fieldErrors.values
          .expand((v) => v)
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .join(' · ');
      if (flat.isNotEmpty) return flat;
    }
    if (e is DemoModeException) return context.tr('not_available');
    // `ApiException.message` is non-nullable but comes straight off the server
    // body, so `{"message":""}` arrives blank.
    if (e is ApiException && e.message.trim().isNotEmpty) return e.message;
    return context.tr('an_error_occurred');
  }

  /// `POST /api/v1/reports/<type>` — queues a CSV export of the selected
  /// entity type and emails the user a download link. Mirrors React's
  /// `Export.tsx` (`send_email: true`, no `report_keys` filter = all rows,
  /// no date filter = all-time). Same email-link contract as Backup.
  Future<void> _runExport() async {
    if (_exporting) return;
    final services = context.read<Services>();
    final messenger = ScaffoldMessenger.maybeOf(context);
    final tr = context.tr;
    setState(() => _exporting = true);
    try {
      // Date filter (mirrors React Export.tsx): omit entirely when no date key
      // is chosen → server defaults to an all-time export.
      final body = <String, dynamic>{
        'send_email': true,
        'report_keys': <String>[],
        if (_exportDateKey != null) ...{
          'date_key': _exportDateKey,
          'date_range': _exportDateRange,
          if (_exportDateRange == 'custom') ...{
            'start_date': _isoOrEmpty(_exportStart),
            'end_date': _isoOrEmpty(_exportEnd),
          },
        },
        if (_exportDocuments && _kExportHasDocuments.contains(_exportType))
          'document_email_attachment': true,
        if (_exportIncludeDeleted) 'include_deleted': true,
      };
      await services.apiClient.postJson(
        '/api/v1/reports/$_exportType',
        body: body,
      );
      if (!mounted) return;
      Notify.success(context, tr('exported_data'), messenger: messenger);
    } on Object catch (e) {
      if (mounted) {
        Notify.error(context, _msg(context, e), messenger: messenger);
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  String _isoOrEmpty(DateTime? d) =>
      d == null ? '' : Date(d.year, d.month, d.day).toIso();

  Future<void> _onMigrationFiles(List<UploadSource> sources) async {
    if (sources.isEmpty) return;
    final source = sources.first;
    // A company backup is a `.zip`; the server refuses any other name
    // (`ImportJsonRequest`: "Import filename must end with .zip"). React says
    // the same thing here.
    if (!source.fileName.toLowerCase().endsWith('.zip')) {
      if (!mounted) return;
      Notify.warning(context, context.tr('company_backup_file_help'));
      return;
    }
    int length = 0;
    try {
      length = await source.length();
    } catch (_) {
      length = 0;
    }
    if (!mounted) return;
    if (length <= 0) {
      Notify.warning(context, context.tr('dropzone_invalid_file_type'));
      return;
    }
    setState(() {
      _migrationSource = source;
      _migrationFileName = source.fileName;
    });
  }

  Future<void> _runMigration() async {
    if (_migrationBusy) return;
    final source = _migrationSource;
    if (source == null) return;
    final importData = _migrationImportData;
    if (!_migrationImportSettings && !importData) return;
    // Always asked, whatever the Confirm actions preference: this one deletes
    // the company's data and can't be undone.
    if (importData) {
      final ok = await showConfirmActionDialog(
        context,
        title: context.tr('import_data'),
        message: context.tr('migration_import_data_warning'),
        destructive: true,
        confirmLabel: context.tr('import'),
      );
      if (!ok || !mounted) return;
    }
    setState(() => _migrationBusy = true);
    try {
      await _api.runMigration(
        source: source,
        importSettings: _migrationImportSettings,
        importData: importData,
      );
      if (!mounted) return;
      Notify.success(context, context.tr('import_started'));
      setState(() {
        _migrationSource = null;
        _migrationFileName = null;
      });
    } on Object catch (e) {
      if (mounted) Notify.error(context, _msg(context, e));
    } finally {
      if (mounted) setState(() => _migrationBusy = false);
    }
  }

  Widget _migrationSection(BuildContext context) {
    return FormSection(
      title: context.tr('company_migration'),
      children: [
        Text(
          context.tr('migration_import_help'),
          style: TextStyle(fontSize: 13, color: context.inTheme.ink3),
        ),
        SizedBox(height: InSpacing.md(context)),
        FileDropZone(
          allowedExtensions: const ['zip'],
          enabled: !_migrationBusy,
          onFiles: _onMigrationFiles,
        ),
        if (_migrationFileName != null) ...[
          const SizedBox(height: InSpacing.sm),
          Text(
            _migrationFileName!,
            style: TextStyle(fontSize: 13, color: context.inTheme.ink2),
          ),
        ],
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          value: _migrationImportSettings,
          onChanged: _migrationBusy
              ? null
              : (v) => setState(() => _migrationImportSettings = v),
          title: Text(context.tr('import_settings')),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          value: _migrationImportData,
          onChanged: _migrationBusy
              ? null
              : (v) => setState(() => _migrationImportData = v),
          title: Text(context.tr('import_data')),
          subtitle: Text(context.tr('migration_import_data_warning')),
        ),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(120, 44)),
            // As React's: nothing to import with both switches off.
            onPressed:
                (_migrationSource == null ||
                    _migrationBusy ||
                    (!_migrationImportSettings && !_migrationImportData))
                ? null
                : _runMigration,
            child: _migrationBusy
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

  Widget _exportSection(BuildContext context) {
    final services = context.read<Services>();
    final companyId = services.auth.session.value?.currentCompanyId ?? '';
    final formatter = services.formatterIfReady(companyId);
    final dateKeys = _kExportDates[_exportType] ?? const <String>[];
    // A "custom" range needs both ends — otherwise the server 422s on the
    // required_if. Disable the action rather than surface that error.
    final customIncomplete =
        _exportDateKey != null &&
        _exportDateRange == 'custom' &&
        (_exportStart == null ||
            _exportEnd == null ||
            _exportEnd!.isBefore(_exportStart!));
    return FormSection(
      title: context.tr('export'),
      children: [
        LabeledField(
          label: context.tr('export_type'),
          child: DropdownButtonFormField<String>(
            initialValue: _exportType,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: context.tr('export_type'),
              border: const InFieldOutlineBorder(),
              isDense: true,
            ),
            onChanged: _exporting
                ? null
                : (v) => setState(() {
                    _exportType = v ?? _exportType;
                    // Reset the date filter when the entity changes (React parity).
                    _exportDateKey = null;
                    _exportDateRange = _kDefaultExportDateRange;
                    _exportStart = null;
                    _exportEnd = null;
                    // Drop a stale "attach documents" choice when switching to a
                    // type that doesn't support it.
                    _exportDocuments = false;
                  }),
            items: [
              // No module filter here: this State persists across a company
              // switch (the settings shell keys its subtree by level, not
              // company), so a filtered list could omit the stale `_exportType`
              // and trip DropdownButtonFormField's value-in-items assertion.
              // React's Export.tsx lists every type unconditionally too.
              for (final t in _exportTypes)
                DropdownMenuItem(value: t, child: Text(context.tr(t))),
            ],
          ),
        ),
        if (dateKeys.isNotEmpty) ...[
          SizedBox(height: InSpacing.md(context)),
          LabeledField(
            label: context.tr('date'),
            child: DropdownButtonFormField<String?>(
              initialValue: _exportDateKey,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: context.tr('date'),
                border: const InFieldOutlineBorder(),
                isDense: true,
              ),
              onChanged: _exporting
                  ? null
                  : (v) => setState(() {
                      _exportDateKey = v;
                      if (v != null) {
                        _exportDateRange = _kDefaultExportDateRange;
                      }
                    }),
              items: [
                DropdownMenuItem(value: null, child: Text(context.tr('all'))),
                for (final k in dateKeys)
                  DropdownMenuItem(value: k, child: Text(context.tr(k))),
              ],
            ),
          ),
        ],
        if (_exportDateKey != null) ...[
          SizedBox(height: InSpacing.md(context)),
          LabeledField(
            label: context.tr('date_range'),
            child: DropdownButtonFormField<String>(
              // Re-created per date column: `initialValue` is read once, so a
              // switch between two columns would otherwise keep showing the
              // old range while the reset one is what gets sent.
              key: ValueKey(_exportDateKey),
              initialValue: _exportDateRange,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: context.tr('date_range'),
                border: const InFieldOutlineBorder(),
                isDense: true,
              ),
              onChanged: _exporting
                  ? null
                  : (v) => setState(
                      () => _exportDateRange = v ?? _exportDateRange,
                    ),
              items: [
                for (final (id, label) in _kDateRanges)
                  DropdownMenuItem(value: id, child: Text(context.tr(label))),
              ],
            ),
          ),
        ],
        if (_exportDateKey != null && _exportDateRange == 'custom') ...[
          SizedBox(height: InSpacing.md(context)),
          InDateField(
            value: _exportStart,
            formatter: formatter,
            labelText: context.tr('start_date'),
            clearable: true,
            onChanged: (d) => setState(() => _exportStart = d),
          ),
          SizedBox(height: InSpacing.md(context)),
          InDateField(
            value: _exportEnd,
            formatter: formatter,
            labelText: context.tr('end_date'),
            clearable: true,
            onChanged: (d) => setState(() => _exportEnd = d),
          ),
        ],
        if (_kExportHasDocuments.contains(_exportType)) ...[
          SizedBox(height: InSpacing.md(context)),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: _exportDocuments,
            onChanged: _exporting
                ? null
                : (v) => setState(() => _exportDocuments = v),
            title: Text(context.tr('attach_documents')),
          ),
        ],
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          value: _exportIncludeDeleted,
          onChanged: _exporting
              ? null
              : (v) => setState(() => _exportIncludeDeleted = v),
          title: Text(context.tr('include_deleted')),
        ),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(120, 44)),
            onPressed: (_exporting || customIncomplete) ? null : _runExport,
            icon: _exporting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.download_outlined, size: 18),
            label: Text(context.tr('export')),
          ),
        ),
      ],
    );
  }

  /// Direct third-party importers (FreshBooks / Wave / Zoho / …). Fixed-schema
  /// formats → no preimport/column-map; a multipart POST straight to
  /// `/api/v1/import`. Mirrors React `Import.tsx`.
  ///
  /// The apps are cards (one tap, every app visible), built from
  /// [_kThirdPartyImports] so a new importer is one map entry; the picked
  /// app's file slots come from the same map — each a labelled drop zone, two
  /// to a row where the card has the width.
  Widget _thirdPartySection(BuildContext context) {
    final groups = _kThirdPartyImports[_thirdPartyType] ?? const <String>[];
    final ready = groups.every(_thirdPartyFiles.containsKey);
    return FormSection(
      // Distinct from the CSV column-map import card above (also titled
      // "Import") so the two stacked sections aren't indistinguishable.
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
              for (final t in _kThirdPartyImports.keys)
                _ImporterCard(
                  label: context.tr(t),
                  selected: t == _thirdPartyType,
                  onTap: _thirdPartyBusy
                      ? null
                      : () => setState(() {
                          if (t == _thirdPartyType) return;
                          _thirdPartyType = t;
                          _thirdPartyFiles.clear();
                        }),
                ),
            ],
          ),
        ),
        SizedBox(height: InSpacing.md(context)),
        ...pairFields([
          for (final group in groups) _thirdPartySlot(context, group),
        ]),
        SizedBox(height: InSpacing.md(context)),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(120, 44)),
            onPressed: (!ready || _thirdPartyBusy) ? null : _runThirdParty,
            child: _thirdPartyBusy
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

  /// One file the picked importer needs ("Clients", "Invoices", "Backup"):
  /// its name over a drop zone, then the picked file's name.
  Widget _thirdPartySlot(BuildContext context, String group) {
    final picked = _thirdPartyFiles[group];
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
            allowedExtensions: group == 'backup'
                ? const ['zip']
                : const ['csv'],
            enabled: !_thirdPartyBusy,
            onFiles: (sources) => _onThirdPartyFiles(group, sources),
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

  Future<void> _onThirdPartyFiles(
    String group,
    List<UploadSource> sources,
  ) async {
    if (sources.isEmpty) return;
    final source = sources.first;
    final bytes = await source.readRange(0, await source.length());
    if (!mounted) return;
    if (bytes.isEmpty) {
      Notify.warning(context, context.tr('dropzone_invalid_file_type'));
      return;
    }
    setState(() {
      _thirdPartyFiles[group] = (bytes: bytes, name: source.fileName);
    });
  }

  Future<void> _runThirdParty() async {
    if (_thirdPartyBusy) return;
    final groups = _kThirdPartyImports[_thirdPartyType] ?? const <String>[];
    setState(() => _thirdPartyBusy = true);
    try {
      await _api.runThirdPartyImport(
        importType: _thirdPartyType,
        files: [
          for (final group in groups)
            if (_thirdPartyFiles[group] != null)
              (
                key: _kThirdPartyFileKey[group] ?? group,
                bytes: _thirdPartyFiles[group]!.bytes,
                fileName: _thirdPartyFiles[group]!.name,
              ),
        ],
      );
      if (!mounted) return;
      Notify.success(context, context.tr('import_started'));
      setState(() => _thirdPartyFiles.clear());
    } on Object catch (e) {
      // The Free plan's client cap: Upgrade, not a dead-end toast.
      if (mounted && !showImportClientLimit(context, e)) {
        Notify.error(context, _msg(context, e));
      }
    } finally {
      if (mounted) setState(() => _thirdPartyBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Listened to, since this State outlives a company switch.
    return ValueListenableBuilder(
      valueListenable: context.read<Services>().auth.session,
      builder: (context, session, _) => _buildScreen(
        context,
        companyId: session?.currentCompanyId ?? '',
        admin: session?.currentCompany?.isAdmin ?? false,
      ),
    );
  }

  Widget _buildScreen(
    BuildContext context, {
    required String companyId,
    required bool admin,
  }) {
    return SettingsScreenScaffold(
      titleKey: 'import_export',
      body: SettingsFormShell(
        subtitle: context.tr('import_export_subtitle'),
        sections: [
          switch (_step) {
            _Step.pick => _pickSection(context),
            _Step.map => _mapSection(context),
            _Step.done => _doneSection(context),
          },
          if (_step == _Step.pick && admin)
            EInvoiceImportSection(
              key: ValueKey('e-invoices-$companyId'),
              companyId: companyId,
            ),
          if (_step == _Step.pick) _thirdPartySection(context),
          if (_step == _Step.pick) _migrationSection(context),
          if (_step == _Step.pick) _exportSection(context),
        ],
      ),
    );
  }

  /// Bank-account picker, shown only for `bank_transaction` imports — the
  /// `/api/v1/import` endpoint requires a `bank_integration_id` so imported
  /// rows attach to a target account.
  Widget _bankAccountField(BuildContext context) {
    final services = context.read<Services>();
    final companyId = services.auth.session.value?.currentCompanyId ?? '';
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: StreamBuilder<List<BankAccount>>(
        stream: services.bankAccounts.watchAll(companyId: companyId),
        builder: (context, snap) {
          final accounts = (snap.data ?? const <BankAccount>[])
              .where((a) => !a.isDeleted)
              .toList();
          if (accounts.isEmpty) {
            // Nothing to attach imported transactions to — explain why the
            // Continue button stays disabled instead of showing an empty,
            // unselectable dropdown.
            return Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                context.tr('no_bank_accounts'),
                style: TextStyle(fontSize: 13, color: context.inTheme.ink3),
              ),
            );
          }
          // Guard against a stale id carried over from another company (this
          // State persists across a company switch) — an `initialValue` absent
          // from `items` trips DropdownButtonFormField's value-in-items assert.
          final selected = accounts.any((a) => a.id == _bankIntegrationId)
              ? _bankIntegrationId
              : null;
          return LabeledField(
            label: context.tr('bank_account'),
            child: DropdownButtonFormField<String>(
              initialValue: selected,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: context.tr('bank_account'),
                border: const InFieldOutlineBorder(),
                isDense: true,
              ),
              onChanged: _busy
                  ? null
                  : (v) => setState(() => _bankIntegrationId = v),
              items: [
                for (final a in accounts)
                  DropdownMenuItem(
                    value: a.id,
                    child: Text(a.name.isEmpty ? a.id : a.name),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _pickSection(BuildContext context) {
    return FormSection(
      title: context.tr('import'),
      children: [
        LabeledField(
          label: context.tr('import_type'),
          child: DropdownButtonFormField<String>(
            initialValue: _entity,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: context.tr('import_type'),
              border: const InFieldOutlineBorder(),
              isDense: true,
            ),
            onChanged: _busy
                ? null
                : (v) => setState(() {
                    _entity = v ?? _entity;
                    _bankIntegrationId = null;
                  }),
            items: [
              // List every importable entity unconditionally (no module filter):
              // this State persists across a company switch, so a filtered list
              // could omit the stale `_entity` and trip DropdownButtonFormField's
              // value-in-items assertion. Mirrors the export picker above.
              for (final e in kImportableEntities)
                DropdownMenuItem(value: e, child: Text(context.tr(e))),
            ],
          ),
        ),
        if (_entity == 'bank_transaction') _bankAccountField(context),
        FileDropZone(
          allowedExtensions: const ['csv'],
          enabled: !_busy,
          onFiles: _onCsvFiles,
        ),
        if (_fileName != null) ...[
          const SizedBox(height: InSpacing.sm),
          Text(
            _fileName!,
            style: TextStyle(fontSize: 13, color: context.inTheme.ink2),
          ),
        ],
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(120, 44)),
            onPressed:
                (_bytes == null ||
                    _busy ||
                    (_entity == 'bank_transaction' &&
                        (_bankIntegrationId ?? '').isEmpty))
                ? null
                : _runPreImport,
            child: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(context.tr('continue')),
          ),
        ),
      ],
    );
  }

  Widget _mapSection(BuildContext context) {
    final preview = _preview!;
    final tokens = context.inTheme;
    return FormSection(
      title: context.tr('column_mapping'),
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          value: _skipHeader,
          onChanged: _busy ? null : (v) => setState(() => _skipHeader = v),
          title: Text(context.tr('skip_header')),
        ),
        const Divider(height: 1),
        // One full-width searchable field per CSV column — the column name is
        // the field label, the first sample value a caption beneath it. `''`
        // is a sentinel "skip" entry so the picker still reads "Skip" for an
        // unmapped column while staying type-to-search (an entity's field list
        // can run 50+ deep). Full-width (not a 2-column row) so it stacks
        // cleanly on phones with no overflow.
        for (var i = 0; i < preview.columns.length; i++)
          Padding(
            padding: EdgeInsets.symmetric(vertical: InSpacing.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SearchableDropdownField<String>(
                  label: preview.columns[i],
                  items: ['', ...preview.available],
                  initialValue: _map[i] ?? '',
                  displayString: (f) => f.isEmpty ? context.tr('skip') : f,
                  idOf: (f) => f,
                  onChanged: (f) {
                    if (_busy) return;
                    setState(() => _map[i] = f ?? '');
                  },
                ),
                if (i < preview.sample.length && preview.sample[i].isNotEmpty)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(top: 4, start: 4),
                    child: Text(
                      preview.sample[i],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: tokens.ink3),
                    ),
                  ),
              ],
            ),
          ),
        const Divider(height: 1),
        Row(
          children: [
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(96, 44)),
              onPressed: _busy ? null : _reset,
              child: Text(context.tr('back')),
            ),
            SizedBox(width: InSpacing.md(context)),
            Expanded(
              child: FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(120, 44)),
                onPressed: (_busy || _map.values.every((v) => v.isEmpty))
                    ? null
                    : _runImport,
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
        ),
      ],
    );
  }

  Widget _doneSection(BuildContext context) {
    return FormSection(
      title: context.tr('import'),
      children: [
        Row(
          children: [
            Icon(Icons.check_circle, color: context.inTheme.accent),
            SizedBox(width: InSpacing.md(context)),
            Expanded(child: Text(context.tr('import_started'))),
          ],
        ),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(120, 44)),
            onPressed: _reset,
            child: Text(context.tr('done')),
          ),
        ),
      ],
    );
  }
}

/// One app in the "Import from another app" chooser: a rounded card, the
/// selected one outlined in the accent. A whole-card tap target, at least
/// 44 px tall on every platform.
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
