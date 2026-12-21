import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:admin/data/models/domain/import_preview.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/import_api.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/switch_import/switch_column_map.dart';
import 'package:admin/domain/switch_import/switch_import.dart';

/// The upload flow's steps after the source is picked.
enum SwitchStep { upload, check, result }

/// What can be counted back from the server once an import lands.
enum SwitchCountEntity {
  clients,
  invoices,
  payments,
  vendors,
  expenses,
  products;

  /// The en.json label key.
  String get labelKey => name;
}

/// The one HTTP call the flow makes to import:
/// `ImportApi.startThirdPartyImport`. [skipReminders] is null for a server
/// without `ServerFeatures.importStatusAndSkipReminders`, and then not sent.
typedef SwitchImportRunner =
    Future<({String message, String? hash})> Function({
      required String importType,
      required List<({String key, Uint8List bytes, String fileName})> files,
      bool? skipReminders,
    });

/// `ImportApi.preImportAll`: the generic CSV import's first call, which
/// uploads every entity's file under one `hash` and answers, per entity, its
/// columns and the server's fields. It imports nothing.
typedef SwitchPreImporter =
    Future<Map<String, ImportPreview>> Function(
      List<({String entity, String fileName, Uint8List bytes})> files,
    );

/// `ImportApi.runImportAll`: the generic CSV import's second call, `hash`,
/// `column_map` (every entity), `skip_header` and `import_type=csv`, in
/// React's shape. The server imports the entities in one job, in its own
/// order (`CSVIngest::handle`), so no part of it races another.
typedef SwitchCsvImporter =
    Future<String> Function({
      required String hash,
      required bool skipHeader,
      required Map<String, Map<int, String>> columnMaps,
      bool? skipReminders,
    });

/// `ImportApi.importStatus`: null once the server no longer has the import.
typedef SwitchStatusReader = Future<ImportStatus?> Function(String hash);

/// A server list total, or null when it can't be had.
typedef SwitchCounter = Future<int?> Function(SwitchCountEntity entity);

/// How a file is read: [readSwitchFile], off the UI isolate where it is big.
typedef SwitchFileReader =
    Future<SwitchFileReading> Function(
      String fileName,
      Uint8List bytes,
      int size,
    );

Future<SwitchFileReading> _defaultReader(
  String fileName,
  Uint8List bytes,
  int size,
) {
  final args = (fileName: fileName, bytes: bytes, size: size);
  // A file of a few hundred rows reads in a frame; a big one would not.
  if (bytes.length < 256 * 1024) return SynchronousFuture(_read(args));
  return compute(_read, args);
}

SwitchFileReading _read(({String fileName, Uint8List bytes, int size}) a) =>
    readSwitchFile(fileName: a.fileName, bytes: a.bytes, size: a.size);

/// Where a file stands for the source being imported.
enum SwitchFileStatus {
  /// Recognised, and one of the files this import sends.
  ready,

  /// Recognised as another product's export.
  wrongSource,

  /// This product's, but a file its importer does not take.
  notNeeded,

  /// A second file of a kind already added; only the first is sent.
  duplicate,

  /// Not readable as an export: see [SwitchFileReading.problem].
  problem,
}

class SwitchUploadedFile {
  SwitchUploadedFile({
    required this.id,
    required this.name,
    required this.size,
    required this.bytes,
    required this.reading,
  });

  final int id;
  final String name;
  final int size;

  /// Null for a file not read (too large), or not one to send.
  final Uint8List? bytes;

  /// What the file was read as; a kind the user gave an unrecognised file
  /// ([SwitchImportViewModel.assign]) replaces it.
  SwitchFileReading reading;
}

/// Why the import call failed.
sealed class SwitchImportFailure {
  const SwitchImportFailure();
}

/// The device was offline: nothing was sent.
class SwitchOffline extends SwitchImportFailure {
  const SwitchOffline();
}

/// The files may have reached the server and the import may have started: a
/// connection that dropped mid-send ([dropped]), a timeout, a 5xx, a 3xx, or
/// an answer that isn't Invoice Ninja's. The flow then locks: no second
/// Import goes out (the server ignores `Idempotency-Key`, and an import has
/// no duplicate check for every row).
class SwitchOutcomeUnknown extends SwitchImportFailure {
  const SwitchOutcomeUnknown({this.dropped = false});
  final bool dropped;
}

/// The server refused it with a 4xx: its own words, or none. Nothing was
/// imported, so another try may go out.
class SwitchRefused extends SwitchImportFailure {
  const SwitchRefused(this.error);
  final Object error;
}

/// A generic import call that failed after it was sent.
class _Sent {
  const _Sent(this.error);
  final Object error;
}

/// After a preimport again, a required field is unmatched: not sent.
class _Incomplete implements Exception {
  const _Incomplete();
}

/// A file of a [SwitchFileKind.generic] kind, uploaded by preimport: the
/// server's columns and fields, and the column map proposed for it, which
/// the user may change on Check.
class SwitchCsvPlan {
  SwitchCsvPlan({
    required this.entity,
    required this.preview,
    required this.map,
    required this.at,
  });

  /// The generic import's entity (`client`, `invoice`, `product`,
  /// `expense`).
  final String entity;

  /// What preimport answered: its `hash` names the uploaded files on the
  /// server, which keeps them for 20 minutes.
  ImportPreview preview;

  /// Column index → server field, `''` for none.
  final Map<int, String> map;

  /// When [preview] was had: an older one is had again before Import.
  DateTime at;

  int get matched => switchMatchedColumns(map);
  int get columns => preview.columns.length;

  /// The required fields left unmatched: Import is off while any is.
  List<List<String>> get unmatched => switchUnmatchedRequired(entity, map);
}

/// Where one part of an import ended up: the source's own importer call
/// ([kinds] its files), or the one generic CSV import ([kinds] its files).
enum SwitchPartState {
  /// The server answered: the import of this part started.
  started,

  /// The server refused it ([SwitchPartOutcome.failure] says why), or it
  /// could not be got ready: nothing of it was imported.
  refused,

  /// It may have reached the server: wait for the email.
  unknown,

  /// Not sent, as an earlier part failed or the device went offline.
  notSent,
}

class SwitchPartOutcome {
  const SwitchPartOutcome(this.kinds, this.state, [this.failure]);

  final List<SwitchFileKind> kinds;
  final SwitchPartState state;
  final SwitchImportFailure? failure;
}

/// The order the generic files are listed and sent in: clients, invoices,
/// products, expenses. The server imports them in its own order, in one job.
const _kCsvEntityOrder = ['client', 'invoice', 'product', 'expense'];

/// The "Switch to Invoice Ninja" upload flow for one source (FreshBooks,
/// Wave or Xero): the files and what each holds, the Check, the import
/// calls, and the best-effort read-back of what arrived.
///
/// It never transforms a row. Recognising and counting are for display; the
/// files go to the server byte for byte, as React's `Import.tsx` and
/// `UploadImport.tsx` send them. For a generic CSV file the device only
/// proposes the column map, which the user may change.
class SwitchImportViewModel extends ChangeNotifier {
  SwitchImportViewModel({
    required SwitchSource source,
    required SwitchImportRunner runImport,
    SwitchPreImporter? preImport,
    SwitchCsvImporter? runCsvImport,
    DateTime Function()? now,
    this.previewMaxAge = const Duration(minutes: 5),
    required SwitchCounter count,
    required Future<bool> Function() isOnline,
    SwitchFileReader? read,
    bool tracksImports = false,
    SwitchStatusReader? readStatus,
    this.pollEvery = const Duration(seconds: 20),
    this.maxPolls = 90,
    this.stableReads = 4,
    this.statusEvery = const Duration(seconds: 5),
    this.maxStatusReads = 2160,
    this.maxStatusFailures = 3,
  }) : _tracks = tracksImports && readStatus != null,
       _readStatus = readStatus,
       _source = source,
       _runImport = runImport,
       _preImport = preImport,
       _runCsvImport = runCsvImport,
       _now = now ?? DateTime.now,
       _count = count,
       _isOnline = isOnline,
       _readFile = read ?? _defaultReader;

  final SwitchImportRunner _runImport;
  final SwitchPreImporter? _preImport;
  final SwitchCsvImporter? _runCsvImport;
  final DateTime Function() _now;

  /// The server keeps preimported files for 20 minutes
  /// (`ImportController::preimport`); older than this, they are uploaded
  /// again, importing nothing, before the import goes.
  final Duration previewMaxAge;
  final SwitchCounter _count;
  final Future<bool> Function() _isOnline;
  final SwitchFileReader _readFile;

  /// How often, and how many times (30 minutes), the totals are read back
  /// after Import (a server that can't report the import, or whose report
  /// went away).
  final Duration pollEvery;
  final int maxPolls;

  /// How many reads in a row must agree (3 intervals: a minute) before the
  /// read-back stops. The server imports clients, then invoices, then
  /// vendors, then expenses, and pauses between them.
  final int stableReads;

  /// How often, and how many times (3 hours, the job's own timeout), the
  /// import's status is read (a server that can).
  final Duration statusEvery;
  final int maxStatusReads;

  /// Errors in a row (other than a 404) after which the status is given up
  /// for the read-back.
  final int maxStatusFailures;

  /// The server takes `skip_reminders` and reports the import by its hash
  /// (`ServerFeatures.importStatusAndSkipReminders`).
  final bool _tracks;
  final SwitchStatusReader? _readStatus;

  /// Whether Check offers "Don't schedule reminders for imported invoices".
  bool get offersSkipReminders => _tracks;

  bool _skipReminders = true;

  /// On by default where offered.
  bool get skipReminders => _skipReminders;
  set skipReminders(bool value) {
    if (_busy || value == _skipReminders) return;
    _skipReminders = value;
    _notify();
  }

  bool _remindersSkipped = false;

  /// The import was sent with `skip_reminders` on.
  bool get remindersSkipped => _remindersSkipped;

  SwitchSource _source;
  SwitchSource get source => _source;

  /// The route changed the source in place (a "Switch to FreshBooks?" fix):
  /// the files stay and are judged again for the new one.
  set source(SwitchSource value) {
    if (value == _source || _step == SwitchStep.result || sending) return;
    _source = value;
    _step = SwitchStep.upload;
    _failure = null;
    _notify();
  }

  SwitchStep _step = SwitchStep.upload;
  SwitchStep get step => _step;

  final List<SwitchUploadedFile> _files = [];
  List<SwitchUploadedFile> get files => List.unmodifiable(_files);
  int _nextId = 0;

  bool _reading = false;
  bool get reading => _reading;

  bool _busy = false;
  bool get busy => _busy;

  SwitchImportFailure? _failure;
  SwitchImportFailure? get failure => _failure;

  bool _locked = false;

  /// An import may have reached the server: no other goes out from this
  /// flow, whatever the step.
  bool get locked => _locked;

  /// Whether Import may be pressed now: on Check, and every generic file's
  /// map has its required fields.
  bool get canImport =>
      _step == SwitchStep.check && !_busy && !_locked && _plansComplete;

  bool _disposed = false;

  /// What [file] is to this import.
  SwitchFileStatus statusOf(SwitchUploadedFile file) {
    final kind = file.reading.kind;
    if (kind == null) return SwitchFileStatus.problem;
    if (kind.source != _source) return SwitchFileStatus.wrongSource;
    if (!kind.isUsedBy(_source)) return SwitchFileStatus.notNeeded;
    // One file a slot: Wave's accounting and invoices exports both fill
    // `files[invoice]`, so the second of them is left out.
    final first = _files.firstWhere(
      (f) =>
          f.reading.kind?.source == _source &&
          f.reading.kind?.slot == kind.slot,
    );
    return identical(first, file)
        ? SwitchFileStatus.ready
        : SwitchFileStatus.duplicate;
  }

  /// The file this import sends as `files[<slot>]`, if one was added.
  SwitchUploadedFile? fileForSlot(String slot) {
    for (final f in _files) {
      if (f.reading.kind?.slot == slot &&
          statusOf(f) == SwitchFileStatus.ready) {
        return f;
      }
    }
    return null;
  }

  /// The files still needed, as the export asked for in each empty slot.
  List<SwitchFileKind> get missingKinds => [
    for (final k in _source.requiredKinds)
      if (fileForSlot(k.slot!) == null) k,
  ];

  /// The optional exports not added yet.
  List<SwitchFileKind> get missingOptionalKinds => [
    for (final k in _source.optionalKinds)
      if (fileForSlot(k.slot!) == null) k,
  ];

  bool get canContinue =>
      _source.isUpload &&
      missingKinds.isEmpty &&
      _files.any((f) => statusOf(f) == SwitchFileStatus.ready) &&
      !_reading &&
      !_busy &&
      !_preparing;

  /// The ready files that go through the generic CSV import, in the order
  /// they are imported: clients, invoices, products, expenses.
  List<SwitchUploadedFile> get csvFiles {
    final ready = [
      for (final f in _files)
        if ((f.reading.kind?.generic ?? false) &&
            statusOf(f) == SwitchFileStatus.ready)
          f,
    ];
    int rank(SwitchUploadedFile f) =>
        _kCsvEntityOrder.indexOf(f.reading.kind!.slot!);
    return ready..sort((a, b) => rank(a).compareTo(rank(b)));
  }

  /// Whether the source's own importer takes files in this import.
  bool get sendsImporterPart =>
      _source.importType != null && _source.requiredKinds.isNotEmpty;

  /// The preimport answer and column map of a generic file, once Continue
  /// has had it.
  SwitchCsvPlan? planFor(SwitchUploadedFile file) => _plans[file.id];
  final Map<int, SwitchCsvPlan> _plans = {};

  /// Sends column [column] of [file] to [field] (`''` for none): the user's
  /// review of the proposed map, on Check.
  void setColumn(SwitchUploadedFile file, int column, String field) {
    final plan = _plans[file.id];
    if (plan == null || _busy || _locked || _step != SwitchStep.check) return;
    if (plan.map[column] == field) return;
    plan.map[column] = field;
    _notify();
  }

  bool _preparing = false;

  /// Continue is uploading the generic files for their columns.
  bool get preparing => _preparing;

  /// Files are going up (Continue's preimport, or Import): the page can't be
  /// left until they have.
  bool get sending => _busy || _preparing;

  ({SwitchUploadedFile? file, SwitchImportFailure failure})? _prepareFailure;

  /// Why Continue couldn't get a generic file's columns ([file] null: the
  /// device is offline). Nothing was imported.
  ({SwitchUploadedFile? file, SwitchImportFailure failure})?
  get prepareFailure => _prepareFailure;

  /// Clients in the clients file, as the server would group them.
  int get clientsInFiles => fileForSlot('client')?.reading.clients ?? 0;

  SwitchFileReading? get invoiceReading => fileForSlot('invoice')?.reading;

  /// The kinds the files promise at least one of: the read-back keeps going
  /// while one of them has not risen yet.
  Set<SwitchCountEntity> get promised {
    final inv = invoiceReading;
    final products = fileForSlot('product')?.reading.products ?? 0;
    final expenses =
        (inv?.expenses ?? 0) + (fileForSlot('expense')?.reading.expenses ?? 0);
    return {
      if (clientsInFiles > 0) SwitchCountEntity.clients,
      if ((inv?.invoices ?? 0) > 0) SwitchCountEntity.invoices,
      if (_source == SwitchSource.freshbooks && (inv?.paid ?? 0) > 0)
        SwitchCountEntity.payments,
      if (expenses > 0) SwitchCountEntity.expenses,
      if (products > 0) SwitchCountEntity.products,
    };
  }

  /// What the server can count back for what this import sends.
  List<SwitchCountEntity> get countedEntities => switch (_source) {
    SwitchSource.wave => const [
      SwitchCountEntity.clients,
      SwitchCountEntity.invoices,
      SwitchCountEntity.payments,
      SwitchCountEntity.vendors,
      SwitchCountEntity.expenses,
    ],
    _ => [
      SwitchCountEntity.clients,
      SwitchCountEntity.invoices,
      SwitchCountEntity.payments,
      if (fileForSlot('product') != null) SwitchCountEntity.products,
      if (fileForSlot('expense') != null) SwitchCountEntity.expenses,
    ],
  };

  Future<void> addSources(List<UploadSource> sources) async {
    if (sources.isEmpty || _busy || _preparing || _step != SwitchStep.upload) {
      return;
    }
    _reading = true;
    _notify();
    try {
      for (final s in sources) {
        var size = 0;
        try {
          size = await s.length();
        } catch (_) {
          size = 0;
        }
        Uint8List? bytes;
        SwitchFileReading reading;
        if (size > kSwitchMaxFileBytes) {
          reading = const SwitchFileReading.problem(SwitchFileProblem.tooLarge);
        } else {
          try {
            bytes = size <= 0 ? Uint8List(0) : await s.readRange(0, size);
            reading = await _readFile(s.fileName, bytes, size);
          } catch (_) {
            bytes = null;
            reading = const SwitchFileReading.problem(
              SwitchFileProblem.unreadable,
            );
          }
        }
        if (_disposed) return;
        _files.add(
          SwitchUploadedFile(
            id: _nextId++,
            name: s.fileName,
            size: size,
            // Kept for a CSV not recognised, which the user may say is an
            // export of an assignable kind.
            bytes:
                reading.kind != null ||
                    reading.problem == SwitchFileProblem.unknownCsv
                ? bytes
                : null,
            reading: reading,
          ),
        );
      }
    } finally {
      _reading = false;
      _notify();
    }
  }

  /// The kinds the user may give [file], a CSV the app could not recognise,
  /// for this source (FreshBooks: items, expenses), leaving out a kind
  /// already added.
  List<SwitchFileKind> assignableTo(SwitchUploadedFile file) {
    if (file.reading.problem != SwitchFileProblem.unknownCsv ||
        file.bytes == null) {
      return const [];
    }
    return [
      for (final k in SwitchFileKind.assignable(_source))
        if (fileForSlot(k.slot!) == null) k,
    ];
  }

  /// The user says [file], a CSV the app could not recognise, is an export
  /// of [kind]: it goes through the generic CSV import as one, with the map
  /// the server's hints propose for review.
  void assign(SwitchUploadedFile file, SwitchFileKind kind) {
    if (_busy || _preparing || _step != SwitchStep.upload) return;
    if (!assignableTo(file).contains(kind)) return;
    file.reading = file.reading.as(kind);
    _notify();
  }

  void remove(SwitchUploadedFile file) {
    if (_busy || _preparing || _step != SwitchStep.upload) return;
    _files.removeWhere((f) => f.id == file.id);
    _plans.remove(file.id);
    _preparedIds = const {};
    if (_prepareFailure?.file?.id == file.id) _prepareFailure = null;
    _notify();
  }

  // ── Check ────────────────────────────────────────────────────────────

  /// The server's totals just before the files went, the baseline the
  /// arrivals are measured from. Null per entity where they could not be
  /// had: that kind is then not counted, and says so.
  final Map<SwitchCountEntity, int?> _before = {};

  /// Whether [e]'s total was read before Import, so its arrivals can be
  /// counted.
  bool counts(SwitchCountEntity e) => _before[e] != null;

  /// The file ids the last preimport uploaded, under one hash.
  Set<int> _preparedIds = const {};

  /// When that preimport was had.
  DateTime? _preparedAt;

  /// Continue: the generic files are first uploaded together by one
  /// preimport (which imports nothing) for their columns and the server's
  /// fields, and each map proposed; then Check. With no generic file, Check
  /// at once.
  Future<void> toCheck() async {
    if (!canContinue || _locked) return;
    _failure = null;
    _prepareFailure = null;
    final ids = {for (final f in csvFiles) f.id};
    if (ids.isEmpty || setEquals(ids, _preparedIds)) {
      _step = SwitchStep.check;
      _notify();
      return;
    }
    _preparing = true;
    _notify();
    try {
      if (!await _isOnline()) {
        _prepareFailure = (file: null, failure: const SwitchOffline());
        return;
      }
      try {
        await _prepare();
      } on Object catch (e) {
        if (_disposed) return;
        _prepareFailure = (file: null, failure: _classifyPreImport(e));
        return;
      }
      if (_disposed) return;
      _step = SwitchStep.check;
    } finally {
      _preparing = false;
      _notify();
    }
  }

  /// Preimports every generic file in one request and proposes each map,
  /// keeping a map the user already had for the same columns (an upload
  /// again for a stale hash).
  Future<void> _prepare() async {
    final pre = _preImport;
    if (pre == null) throw StateError('No preimport');
    final files = csvFiles;
    final previews = await pre([
      for (final f in files)
        (entity: f.reading.kind!.slot!, fileName: f.name, bytes: f.bytes!),
    ]);
    final at = _now();
    final next = <int, SwitchCsvPlan>{};
    for (final f in files) {
      final kind = f.reading.kind!;
      final entity = kind.slot!;
      final preview = previews[entity];
      if (preview == null ||
          preview.hash.trim().isEmpty ||
          preview.columns.isEmpty) {
        throw const UnexpectedResponseException(200);
      }
      final old = _plans[f.id];
      if (old != null && listEquals(old.preview.columns, preview.columns)) {
        next[f.id] = old
          ..preview = preview
          ..at = at;
        continue;
      }
      next[f.id] = SwitchCsvPlan(
        entity: entity,
        preview: preview,
        map: proposeSwitchColumnMap(
          kind: kind,
          columns: preview.columns,
          available: preview.available,
          hints: preview.hints,
        ),
        at: at,
      );
    }
    _plans
      ..clear()
      ..addAll(next);
    _preparedIds = {for (final f in files) f.id};
    _preparedAt = at;
  }

  /// Preimport imports nothing, so its failure is never "may have started":
  /// offline, or a refusal another try may follow.
  static SwitchImportFailure _classifyPreImport(Object e) => switch (e) {
    RequestNotSentException() => const SwitchOffline(),
    _ => SwitchRefused(e),
  };

  void backToUpload() {
    if (_busy || _preparing || _locked || _step != SwitchStep.check) return;
    _step = SwitchStep.upload;
    _failure = null;
    _notify();
  }

  /// Every total at once, awaited before the POST: a baseline read after
  /// the import began would count its records as already there.
  Future<void> _readBaseline() async {
    final entities = countedEntities;
    final totals = await Future.wait([for (final e in entities) _safeCount(e)]);
    for (var i = 0; i < entities.length; i++) {
      _before[entities[i]] = totals[i];
    }
  }

  Future<int?> _safeCount(SwitchCountEntity e) async {
    try {
      return await _count(e).timeout(const Duration(seconds: 10));
    } catch (_) {
      return null;
    }
  }

  // ── Import ───────────────────────────────────────────────────────────

  /// The files as the server's importer reads them: `files[client]` and
  /// `files[invoice]`, as React's `FILE_KEY` names them.
  List<({String key, Uint8List bytes, String fileName})> get _payload => [
    for (final slot in _source.requiredSlots)
      if (fileForSlot(slot) case final f?)
        (key: slot, bytes: f.bytes!, fileName: f.name),
  ];

  List<SwitchPartOutcome> _outcomes = const [];

  /// Each part of the import and where it ended up, in the order sent:
  /// the source's importer call, then the one generic CSV import.
  List<SwitchPartOutcome> get outcomes => List.unmodifiable(_outcomes);

  /// Runs the import: the source's own importer call (FreshBooks, Wave), then,
  /// once that was answered, the one generic CSV import of every file in
  /// [csvFiles]. Returns the failure, also held in
  /// [failure], when the FIRST part failed (Check stays, and another try may
  /// go only if nothing may have started); null once anything started (a
  /// later part's failure is in [outcomes], on Result).
  Future<SwitchImportFailure?> runImport() async {
    // Synchronous up to the first await: a second tap finds [busy] set.
    if (!canImport) return null;
    final type = _source.importType;
    final csv = csvFiles;
    final parts = <List<SwitchFileKind>>[
      if (sendsImporterPart)
        [
          for (final slot in _source.requiredSlots)
            if (fileForSlot(slot)?.reading.kind case final k?) k,
        ],
      if (csv.isNotEmpty) [for (final f in csv) f.reading.kind!],
    ];
    if (parts.isEmpty) return null;
    _busy = true;
    _failure = null;
    _notify();
    try {
      if (!await _isOnline()) {
        return _failure = const SwitchOffline();
      }
      // Files the server may no longer hold are uploaded again first, and
      // what would be sent is checked again: nothing goes with a required
      // field unmatched.
      if (csv.isNotEmpty) {
        try {
          await _freshen();
        } on Object catch (e) {
          if (_disposed) return null;
          return _failure = _classifyPreImport(e);
        }
        if (_disposed) return null;
        if (!_plansComplete) {
          _notify();
          return null;
        }
      }
      await _readBaseline();
      if (_disposed) return null;
      final skip = _tracks ? _skipReminders : null;
      final outcomes = <SwitchPartOutcome>[];
      String? hash;
      for (var i = 0; i < parts.length; i++) {
        final importer = sendsImporterPart && i == 0;
        SwitchImportFailure? failure;
        // A preimport again that got no refusal: this part never went.
        var neverSent = false;
        if (i > 0 && !await _isOnline()) {
          failure = const SwitchOffline();
        } else {
          try {
            if (importer) {
              final started = await _runImport(
                importType: type!,
                files: _payload,
                skipReminders: skip,
              );
              hash = started.hash;
            } else {
              // The server reads the files when the job runs, which may be
              // behind the importer's own, and says nothing of one it no
              // longer has: after the importer's call they always go again,
              // for the whole 20 minutes.
              if (i > 0) await _prepare();
              if (!_plansComplete) throw const _Incomplete();
              final run = _runCsvImport;
              if (run == null) throw StateError('No CSV import');
              final plans = [for (final f in csvFiles) _plans[f.id]!];
              final csvHash = plans.first.preview.hash;
              try {
                await run(
                  hash: csvHash,
                  skipHeader: true,
                  columnMaps: {for (final p in plans) p.entity: Map.of(p.map)},
                  skipReminders: skip,
                );
              } on Object catch (e) {
                throw _Sent(e);
              }
              hash = csvHash;
            }
          } on _Sent catch (sent) {
            failure = _classify(sent.error);
          } on Object catch (e) {
            // The importer's own call, or a preimport again, which imports
            // nothing.
            failure = importer ? _classify(e) : _classifyPreImport(e);
            neverSent = !importer && _classify(e) is! SwitchRefused;
          }
        }
        if (_disposed) return null;
        if (failure == null) {
          outcomes.add(SwitchPartOutcome(parts[i], SwitchPartState.started));
          continue;
        }
        if (i == 0) {
          // Nothing started: Check stays, as for a single import, and only
          // a part that may have reached the server locks the flow.
          if (failure is SwitchOutcomeUnknown) _locked = true;
          _outcomes = [
            SwitchPartOutcome(parts[0], _stateOf(failure), failure),
            for (final p in parts.skip(1))
              SwitchPartOutcome(p, SwitchPartState.notSent),
          ];
          return _failure = failure;
        }
        outcomes.add(
          SwitchPartOutcome(
            parts[i],
            neverSent ? SwitchPartState.notSent : _stateOf(failure),
            failure,
          ),
        );
        for (final p in parts.skip(i + 1)) {
          outcomes.add(SwitchPartOutcome(p, SwitchPartState.notSent));
        }
        break;
      }
      // Answered: whatever happens next, this flow imports no more.
      _locked = true;
      _outcomes = outcomes;
      _step = SwitchStep.result;
      _remindersSkipped = skip ?? false;
      // The server's report follows one import only: a flow of one part.
      if (_tracks && hash != null && parts.length == 1) {
        _hash = hash;
        _startStatus();
      } else {
        _startReadBack();
      }
      return null;
    } finally {
      _busy = false;
      _notify();
    }
  }

  /// Every generic file has its plan, with its required fields matched.
  bool get _plansComplete => csvFiles.every((f) {
    final plan = _plans[f.id];
    return plan != null && plan.unmatched.isEmpty;
  });

  /// Uploads the generic files again (importing nothing) when the server
  /// may no longer hold them ([previewMaxAge]).
  Future<void> _freshen() async {
    final at = _preparedAt;
    if (at != null && _now().difference(at) < previewMaxAge) return;
    await _prepare();
  }

  static SwitchPartState _stateOf(SwitchImportFailure f) => switch (f) {
    SwitchOutcomeUnknown() => SwitchPartState.unknown,
    SwitchOffline() => SwitchPartState.notSent,
    SwitchRefused() => SwitchPartState.refused,
  };

  /// What a failed import call means. Only a 4xx the server answered (or a
  /// request that never left) leaves another try open; anything that may
  /// have reached the importer is an unknown outcome.
  static SwitchImportFailure _classify(Object e) => switch (e) {
    RequestNotSentException() => const SwitchOffline(),
    NetworkException() => const SwitchOutcomeUnknown(dropped: true),
    DemoModeException() ||
    UploadCancelledException() ||
    ValidationException() ||
    ConflictException() ||
    PasswordRequiredException() ||
    PlanRequiredException() ||
    UnauthorizedException() ||
    RateLimitedException() => SwitchRefused(e),
    ServerRedirectException() ||
    UnexpectedResponseException() => const SwitchOutcomeUnknown(),
    ServerException(:final statusCode)
        when statusCode >= 400 && statusCode < 500 =>
      SwitchRefused(e),
    ClientTooOldException(:final statusCode?)
        when statusCode >= 400 && statusCode < 500 =>
      SwitchRefused(e),
    // A 5xx, a 2xx whose body won't parse, a timeout, anything else.
    _ => const SwitchOutcomeUnknown(),
  };

  // ── Result: the server's own status ─────────────────────────────────

  String? _hash;

  /// Whether Result follows the server's status for this import (else the
  /// read-back below).
  bool get followsStatus => _hash != null;

  ImportStatus? _status;

  /// The last status read; null before the first.
  ImportStatus? get status => _status;

  bool _statusGone = false;

  /// The server no longer has the import (kept 24 hours), or never answered
  /// within [maxStatusReads]: Result falls back to the email.
  bool get statusGone => _statusGone;

  Timer? _statusTimer;
  int _statusReads = 0;
  int _statusFailures = 0;
  bool _statusReading = false;

  void _startStatus() {
    unawaited(_readStatusOnce());
    _statusTimer = Timer.periodic(
      statusEvery,
      (_) => unawaited(_readStatusOnce()),
    );
  }

  Future<void> _readStatusOnce() async {
    final hash = _hash;
    final read = _readStatus;
    if (hash == null || read == null || _statusReading || _disposed) return;
    if (_statusGone || (_status?.isFinal ?? false)) return;
    _statusReading = true;
    try {
      _statusReads++;
      ImportStatus? next;
      var answered = true;
      try {
        next = await read(hash).timeout(const Duration(seconds: 15));
      } catch (_) {
        answered = false;
      }
      if (_disposed) return;
      if (answered) {
        _statusFailures = 0;
        if (next == null) {
          _giveUpStatus();
          return;
        }
        _status = next;
        _notify();
        if (next.isFinal) _statusTimer?.cancel();
      } else {
        _statusFailures++;
      }
      // A refusal or an outage that persists, or no final state in time:
      // follow the totals instead, as a server without the report does.
      if (_statusFailures >= maxStatusFailures ||
          _statusReads >= maxStatusReads) {
        _giveUpStatus();
      }
    } finally {
      _statusReading = false;
    }
  }

  void _giveUpStatus() {
    _statusTimer?.cancel();
    if (_statusGone) return;
    _statusGone = true;
    _notify();
    _startReadBack();
  }

  // ── Result: what arrived, read back ─────────────────────────────────

  final Map<SwitchCountEntity, int> _arrived = {};

  /// How many of each have arrived since Import, for the kinds whose total
  /// could be read before it ([counts]) and has risen. A read-back of the
  /// list totals, not the server's word: another user's records count too.
  Map<SwitchCountEntity, int> get arrived => Map.unmodifiable(_arrived);

  bool _landed = false;

  /// The totals held still for [stableReads] reads in a row, with every kind
  /// the files promised risen: the read-back has stopped.
  bool get landed => _landed;

  bool _readBackOver = false;

  /// The read-back has stopped, landed or out of reads, or never ran (no
  /// total could be read before Import).
  bool get readBackOver => _readBackOver;

  Timer? _poll;
  int _polls = 0;
  int _same = 0;

  void _startReadBack() {
    if (_poll != null) return;
    if (!_before.values.any((v) => v != null)) {
      _readBackOver = true;
      _notify();
      return;
    }
    _poll = Timer.periodic(pollEvery, (_) => unawaited(_readBack()));
  }

  bool _polling = false;

  Future<void> _readBack() async {
    if (_polling || _disposed || _readBackOver) return;
    _polling = true;
    try {
      _polls++;
      final now = <SwitchCountEntity, int>{};
      for (final e in countedEntities) {
        final before = _before[e];
        if (before == null) continue;
        final total = await _safeCount(e);
        if (_disposed) return;
        if (total == null) {
          // Unread this time: keep what it said last.
          if (_arrived[e] case final n?) now[e] = n;
          continue;
        }
        final delta = total - before;
        if (delta > 0) now[e] = delta;
      }
      _same = mapEquals(now, _arrived) ? _same + 1 : 1;
      if (!mapEquals(now, _arrived)) {
        _arrived
          ..clear()
          ..addAll(now);
      }
      final waiting = promised.any(
        (e) => counts(e) && !_arrived.containsKey(e),
      );
      if (_arrived.isNotEmpty && !waiting && _same >= stableReads) {
        _landed = true;
      }
      if (_landed || _polls >= maxPolls) {
        _readBackOver = true;
        _poll?.cancel();
      }
      _notify();
    } finally {
      _polling = false;
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _poll?.cancel();
    _statusTimer?.cancel();
    super.dispose();
  }
}
