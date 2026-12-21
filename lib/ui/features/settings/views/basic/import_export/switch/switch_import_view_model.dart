import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/import_api.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/switch_import/switch_import.dart';

/// The upload flow's steps after the source is picked.
enum SwitchStep { upload, check, result }

/// What can be counted back from the server once an import lands.
enum SwitchCountEntity {
  clients,
  invoices,
  payments,
  vendors,
  expenses;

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

  /// Null for a file not read (too large).
  final Uint8List? bytes;
  final SwitchFileReading reading;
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

/// The "Switch to Invoice Ninja" upload flow for one source (FreshBooks or
/// Wave): the files and what each holds, the Check, the one import call, and
/// the best-effort read-back of what arrived.
///
/// It never transforms a row. Recognising and counting are for display; the
/// files go to the server byte for byte, as React's `Import.tsx` sends them.
class SwitchImportViewModel extends ChangeNotifier {
  SwitchImportViewModel({
    required SwitchSource source,
    required SwitchImportRunner runImport,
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
       _count = count,
       _isOnline = isOnline,
       _readFile = read ?? _defaultReader;

  final SwitchImportRunner _runImport;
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
    if (value == _source || _step == SwitchStep.result) return;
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

  /// Whether Import may be pressed now.
  bool get canImport => _step == SwitchStep.check && !_busy && !_locked;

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

  bool get canContinue =>
      _source.isUpload && missingKinds.isEmpty && !_reading && !_busy;

  /// Clients in the clients file, as the server would group them.
  int get clientsInFiles => fileForSlot('client')?.reading.clients ?? 0;

  SwitchFileReading? get invoiceReading => fileForSlot('invoice')?.reading;

  /// The kinds the files promise at least one of: the read-back keeps going
  /// while one of them has not risen yet.
  Set<SwitchCountEntity> get promised {
    final inv = invoiceReading;
    return {
      if (clientsInFiles > 0) SwitchCountEntity.clients,
      if ((inv?.invoices ?? 0) > 0) SwitchCountEntity.invoices,
      if (_source == SwitchSource.freshbooks && (inv?.paid ?? 0) > 0)
        SwitchCountEntity.payments,
      if ((inv?.expenses ?? 0) > 0) SwitchCountEntity.expenses,
    };
  }

  /// What the server can count back for this source's importer.
  List<SwitchCountEntity> get countedEntities => switch (_source) {
    SwitchSource.wave => SwitchCountEntity.values,
    _ => const [
      SwitchCountEntity.clients,
      SwitchCountEntity.invoices,
      SwitchCountEntity.payments,
    ],
  };

  Future<void> addSources(List<UploadSource> sources) async {
    if (sources.isEmpty || _busy || _step != SwitchStep.upload) return;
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
            bytes: reading.kind == null ? null : bytes,
            reading: reading,
          ),
        );
      }
    } finally {
      _reading = false;
      _notify();
    }
  }

  void remove(SwitchUploadedFile file) {
    if (_busy || _step != SwitchStep.upload) return;
    _files.removeWhere((f) => f.id == file.id);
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

  void toCheck() {
    if (!canContinue || _locked) return;
    _step = SwitchStep.check;
    _failure = null;
    _notify();
  }

  void backToUpload() {
    if (_busy || _locked || _step != SwitchStep.check) return;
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

  /// Runs the import. Returns the failure, also held in [failure], or null
  /// once the server has started it.
  Future<SwitchImportFailure?> runImport() async {
    final type = _source.importType;
    if (!canImport || type == null) return null;
    _busy = true;
    _failure = null;
    _notify();
    try {
      if (!await _isOnline()) {
        return _failure = const SwitchOffline();
      }
      await _readBaseline();
      if (_disposed) return null;
      final skip = _tracks ? _skipReminders : null;
      final ({String message, String? hash}) started;
      try {
        started = await _runImport(
          importType: type,
          files: _payload,
          skipReminders: skip,
        );
      } on Object catch (e) {
        final failure = _classify(e);
        if (failure is SwitchOutcomeUnknown) _locked = true;
        return _failure = failure;
      }
      // Answered: whatever happens next, this flow imports no more.
      _locked = true;
      if (_disposed) return null;
      _step = SwitchStep.result;
      _remindersSkipped = skip ?? false;
      final hash = started.hash;
      if (_tracks && hash != null) {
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
