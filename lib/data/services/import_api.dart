import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import 'package:admin/data/models/domain/import_preview.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/upload_source.dart';

/// Entities the CSV importer supports. Wire keys match React's
/// `import_type` / multipart `files[<entity>]` naming.
const kImportableEntities = <String>[
  'client',
  'invoice',
  'quote',
  'recurring_invoice',
  'payment',
  'product',
  'vendor',
  'expense',
  'task',
  'purchase_order',
  'bank_transaction',
];

/// Thin HTTP service for the two-call CSV import flow:
/// - [preImport]: multipart `POST /api/v1/preimport` → `{hash, mappings}`
///   so the UI can render a column-mapping table.
/// - [runImport]: `POST /api/v1/import` with the user's column map; the
///   server queues the import and emails the user on completion.
class ImportApi {
  ImportApi(this.client);

  final ApiClient client;
  final _uuid = const Uuid();

  /// Upload the CSV and get back the header/sample/available-field mapping
  /// metadata for [entity]. Mirrors React's multipart shape:
  /// `files[<entity>]` + an `import_type` field.
  Future<ImportPreview> preImport({
    required String entity,
    required String fileName,
    required Uint8List bytes,
  }) async {
    final raw = await client.uploadMultipart(
      path: '/api/v1/preimport',
      fields: {'import_type': entity},
      files: [
        http.MultipartFile.fromBytes(
          'files[$entity]',
          bytes,
          filename: fileName,
        ),
      ],
      idempotencyKey: _uuid.v4(),
    );
    final json = raw is Map<String, dynamic>
        ? raw
        : (raw is Map
              ? raw.map((k, v) => MapEntry('$k', v))
              : <String, dynamic>{});
    return ImportPreview.fromJson(json, entity);
  }

  /// [preImport] for several entities at once, under one `hash`: one
  /// `files[<entity>]` part each, as the server's `preimport` loops over
  /// them (at most 6). `import_type` is the first entity, as React sends a
  /// single one (the server only requires it, and a non-`csv` value leaves
  /// the client-cap check to the import, as React's preimport does). Answers
  /// each entity's preview; they share the hash.
  Future<Map<String, ImportPreview>> preImportAll(
    List<({String entity, String fileName, Uint8List bytes})> files,
  ) async {
    final raw = await client.uploadMultipart(
      path: '/api/v1/preimport',
      fields: {'import_type': files.first.entity},
      files: [
        for (final f in files)
          http.MultipartFile.fromBytes(
            'files[${f.entity}]',
            f.bytes,
            filename: f.fileName,
          ),
      ],
      idempotencyKey: _uuid.v4(),
    );
    final json = raw is Map<String, dynamic>
        ? raw
        : (raw is Map
              ? raw.map((k, v) => MapEntry('$k', v))
              : <String, dynamic>{});
    return {
      for (final f in files) f.entity: ImportPreview.fromJson(json, f.entity),
    };
  }

  /// Submit the finalized column map. [columnMap] is
  /// `{columnIndex: 'entity.field'}`; the server expects string keys nested
  /// under `column_map[<entity>].mapping`. Returns the server's message.
  ///
  /// A column mapped to nothing is left out, where React sends it as `''`:
  /// the server skips a `''` destination (`BaseImport::preTransformCsv`),
  /// so the two read the same.
  Future<String> runImport({
    required String hash,
    required String entity,
    required bool skipHeader,
    required Map<int, String> columnMap,
    String? bankIntegrationId,
    bool? skipReminders,
  }) => runImportAll(
    hash: hash,
    skipHeader: skipHeader,
    columnMaps: {entity: columnMap},
    bankIntegrationId: bankIntegrationId,
    skipReminders: skipReminders,
  );

  /// [runImport] for every entity [preImportAll] uploaded under [hash]: one
  /// `column_map` entry per entity, in React's shape. The server imports them
  /// in one job, clients, products and invoices first (`CSVIngest::handle`).
  Future<String> runImportAll({
    required String hash,
    required bool skipHeader,
    required Map<String, Map<int, String>> columnMaps,
    String? bankIntegrationId,
    bool? skipReminders,
  }) async {
    final body = <String, dynamic>{
      'hash': hash,
      // Server `CSVIngest::bootEngine()` switches on `import_type` to choose
      // the provider — for a column-mapped CSV it must be the literal 'csv',
      // NOT the entity name (an entity name hits `default` → null engine →
      // the queued import job fatals). The entity is carried by the
      // `column_map` key below. `preImport()` deliberately still sends the
      // entity (the server keys its file cache off `files[<entity>]` there).
      // Mirrors React's `/api/v1/import` call.
      'import_type': 'csv',
      'skip_header': skipHeader,
      'column_map': {
        for (final m in columnMaps.entries)
          m.key: {
            'mapping': <String, String>{
              for (final e in m.value.entries)
                if (e.value.isNotEmpty) '${e.key}': e.value,
            },
          },
      },
      if (bankIntegrationId != null && bankIntegrationId.isNotEmpty)
        'bank_integration_id': bankIntegrationId,
      // Only for a server with `ServerFeatures.importStatusAndSkipReminders`
      // (the "Switch to Invoice Ninja" flow); a JSON boolean here.
      'skip_reminders': ?skipReminders,
    };
    final raw = await client.postJson('/api/v1/import', body: body);
    if (raw is Map && raw['message'] is String) {
      return raw['message'] as String;
    }
    return '';
  }

  /// Company / competitor migration: upload an Invoice Ninja migration
  /// archive (the JSON/zip a v1 instance or the IN migration tool produces
  /// from FreshBooks / Wave / etc.) to `POST /api/v1/import_json`. The
  /// server parses + queues the import asynchronously and emails the user on
  /// completion — same async contract as the CSV [runImport].
  ///
  /// Reuses the existing chunked uploader (already transport-tested): the
  /// archive is streamed in 2 MB chunks under one idempotency key, with each
  /// truthy toggle echoed into the query string, as React's
  /// `UploadCompanyImport` sends them (mirrors
  /// `api_client_chunked_upload_test`). [importSettings] imports the
  /// company's settings; [importData] imports its records, and the server
  /// **deletes the company's existing records first**
  /// (`CompanyImport::purgeCompanyData`), so it is the user's explicit
  /// choice, never a default.
  Future<void> runMigration({
    required UploadSource source,
    required bool importSettings,
    required bool importData,
  }) async {
    await client.uploadMultipartChunked(
      path: '/api/v1/import_json',
      source: source,
      commonFields: {
        'import_settings': '$importSettings',
        'import_data': '$importData',
      },
      commonQueryTrue: {
        'import_settings': '$importSettings',
        'import_data': '$importData',
      },
      idempotencyKey: _uuid.v4(),
    );
  }

  /// Direct import from a third-party system (FreshBooks / Invoice2Go /
  /// Invoicely / Wave / Zoho / QuickBooks). These formats have fixed schemas,
  /// so there's NO preimport / column-map step — just a multipart `POST
  /// /api/v1/import` with `import_type` = the provider name (the server's
  /// `CSVIngest::bootEngine()` switches on it) plus one `files[<key>]` per
  /// uploaded group. Mirrors React's `Import.tsx`. Returns the server message.
  Future<String> runThirdPartyImport({
    required String importType,
    required List<({String key, Uint8List bytes, String fileName})> files,
  }) async => (await startThirdPartyImport(
    importType: importType,
    files: files,
  )).message;

  /// [runThirdPartyImport], with the server's answer whole: its message and,
  /// from a server that has `ServerFeatures.importStatusAndSkipReminders`,
  /// the import's `hash` for [importStatus].
  ///
  /// [skipReminders] is sent only when given, so only to such a server
  /// (`skip_reminders`, validated `sometimes|boolean`: a multipart field is a
  /// string, and Laravel's boolean rule takes `1` / `0`, not `true`).
  Future<({String message, String? hash})> startThirdPartyImport({
    required String importType,
    required List<({String key, Uint8List bytes, String fileName})> files,
    bool? skipReminders,
  }) async {
    final raw = await client.uploadMultipart(
      path: '/api/v1/import',
      fields: {
        'import_type': importType,
        if (skipReminders != null) 'skip_reminders': skipReminders ? '1' : '0',
      },
      files: [
        for (final f in files)
          http.MultipartFile.fromBytes(
            'files[${f.key}]',
            f.bytes,
            filename: f.fileName,
          ),
      ],
      idempotencyKey: _uuid.v4(),
    );
    final message = raw is Map && raw['message'] is String
        ? raw['message'] as String
        : '';
    final hash = raw is Map && raw['hash'] is String
        ? (raw['hash'] as String).trim()
        : '';
    return (message: message, hash: hash.isEmpty ? null : hash);
  }

  /// `GET /api/v1/import/{hash}`: how the import started with [hash] is
  /// going. Only for a server with
  /// `ServerFeatures.importStatusAndSkipReminders` — never a probe, since an
  /// older server's missing route answers 404 as an unknown hash does. Null
  /// when the server no longer has it (kept 24 hours, company-scoped).
  Future<ImportStatus?> importStatus(String hash) async {
    try {
      final raw = await client.getOne(
        '/api/v1/import/${Uri.encodeComponent(hash)}',
      );
      return raw is Map ? ImportStatus.fromJson(raw) : null;
    } on NotFoundException {
      return null;
    } on ServerException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    }
  }

  /// Imports one e-invoice ([file], its part named `documents[]`): `PUT
  /// /api/v1/edocument/upload`, the shape React's `XMLImport.tsx` sends. The
  /// server queues it and answers at once. It becomes an expense, or an
  /// invoice when it is one the client raised for us (self-billed).
  ///
  /// One file a request, where React sends them all in one, so a file that is
  /// refused or too large for the server's limit leaves the others imported.
  Future<void> importEInvoice(http.MultipartFile file) async {
    await client.uploadMultipart(
      path: '/api/v1/edocument/upload',
      fields: const {'import_type': 'expense', '_method': 'PUT'},
      files: [file],
      idempotencyKey: _uuid.v4(),
    );
  }
}

/// Where an import stands, as `GET /api/v1/import/{hash}` says.
enum ImportState { queued, running, completed, failed, unknown }

/// `GET /api/v1/import/{hash}`: the state, and once completed the records
/// created per entity (`entity_count`, plural keys: `clients`), the rows
/// refused per entity (`error_count`, singular keys: `client`) and the first
/// 100 refusals' reasons (`errors.<entity>[].error`).
class ImportStatus {
  const ImportStatus({
    required this.state,
    this.created = const {},
    this.errorCounts = const {},
    this.errors = const {},
  });

  factory ImportStatus.fromJson(Map<dynamic, dynamic> json) {
    final state = switch ('${json['status']}') {
      'queued' => ImportState.queued,
      'running' => ImportState.running,
      'completed' => ImportState.completed,
      'failed' => ImportState.failed,
      _ => ImportState.unknown,
    };
    Map<String, int> counts(Object? raw) => {
      if (raw is Map)
        for (final e in raw.entries)
          if (int.tryParse('${e.value}') case final n?) '${e.key}': n,
    };
    final errors = <String, List<String>>{};
    final rawErrors = json['errors'];
    if (rawErrors is Map) {
      for (final e in rawErrors.entries) {
        final list = e.value;
        if (list is! List) continue;
        errors['${e.key}'] = [
          for (final item in list)
            if (item is Map)
              ...switch (item['error']) {
                final String s when s.trim().isNotEmpty => [s.trim()],
                final List<dynamic> l => [
                  for (final m in l)
                    if ('$m'.trim().isNotEmpty) '$m'.trim(),
                ],
                // A validator's bag: field → messages.
                final Map<dynamic, dynamic> m => [
                  for (final v in m.values)
                    for (final x in (v is List ? v : [v]))
                      if ('$x'.trim().isNotEmpty) '$x'.trim(),
                ],
                _ => const <String>[],
              },
        ];
      }
    }
    return ImportStatus(
      state: state,
      created: counts(json['entity_count']),
      errorCounts: counts(json['error_count']),
      errors: errors,
    );
  }

  final ImportState state;
  final Map<String, int> created;
  final Map<String, int> errorCounts;
  final Map<String, List<String>> errors;

  bool get isFinal =>
      state == ImportState.completed || state == ImportState.failed;
}
