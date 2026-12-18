import 'dart:convert';

/// Pinned timers: a task and a description, started in one tap from the
/// timer panel and the menu bar (docs/pinned-timers.md). Kept on the device
/// per company (`DevicePrefKeys.pinnedTimers`, account scope, kept for the
/// same user's return), like the weekly sheet's templates.
class PinnedTimer {
  const PinnedTimer({
    required this.id,
    required this.companyId,
    required this.taskId,
    this.description = '',
    this.billable = true,
    this.label = '',
  });

  final String id;
  final String companyId;
  final String taskId;

  /// The new entry's description.
  final String description;
  final bool billable;

  /// Its own name, or blank for the task's.
  final String label;

  Map<String, Object> toJson() => {
    'id': id,
    'company': companyId,
    'task': taskId,
    'description': description,
    'billable': billable,
    'label': label,
  };

  static PinnedTimer? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final company = json['company'];
    final task = json['task'];
    if (id is! String || id.isEmpty) return null;
    if (company is! String || company.isEmpty) return null;
    if (task is! String || task.isEmpty) return null;
    final description = json['description'];
    final billable = json['billable'];
    final label = json['label'];
    return PinnedTimer(
      id: id,
      companyId: company,
      taskId: task,
      description: description is String ? description : '',
      billable: billable is bool ? billable : true,
      label: label is String ? label : '',
    );
  }

  PinnedTimer copyWith({
    String? taskId,
    String? description,
    bool? billable,
    String? label,
  }) => PinnedTimer(
    id: id,
    companyId: companyId,
    taskId: taskId ?? this.taskId,
    description: description ?? this.description,
    billable: billable ?? this.billable,
    label: label ?? this.label,
  );

  /// The same task and description: pinning it again is no new pin.
  bool sameAs(PinnedTimer other) =>
      companyId == other.companyId &&
      taskId == other.taskId &&
      description.trim() == other.description.trim();
}

/// Every company's pins, in the user's order.
class PinnedTimers {
  PinnedTimers([List<PinnedTimer> all = const []]) : _all = [...all];

  /// The most a company keeps: the panel shows them all.
  static const int maxPerCompany = 8;

  final List<PinnedTimer> _all;

  List<PinnedTimer> get all => List.unmodifiable(_all);

  static PinnedTimers decode(String? raw) {
    if (raw == null || raw.isEmpty) return PinnedTimers();
    try {
      final json = jsonDecode(raw);
      if (json is! List) return PinnedTimers();
      return PinnedTimers([
        for (final p in json)
          if (PinnedTimer.fromJson(p) case final pin?) pin,
      ]);
    } on FormatException {
      return PinnedTimers();
    }
  }

  String encode() => jsonEncode([for (final p in _all) p.toJson()]);

  List<PinnedTimer> forCompany(String companyId) => [
    for (final p in _all)
      if (p.companyId == companyId) p,
  ];

  /// The pin a start from outside the app named ([pinId]), only when it is
  /// still this company's pin for this task: a pin since deleted, or moved to
  /// another task, starts the task plainly.
  PinnedTimer? named(
    String pinId, {
    required String companyId,
    required String taskId,
  }) {
    if (pinId.isEmpty) return null;
    for (final p in _all) {
      if (p.id == pinId) {
        return p.companyId == companyId && p.taskId == taskId ? p : null;
      }
    }
    return null;
  }

  bool isFull(String companyId) =>
      forCompany(companyId).length >= maxPerCompany;

  /// Adds [pin] at the end of its company's pins. False when it is pinned
  /// already (the same task and description) or the company has
  /// [maxPerCompany].
  bool pin(PinnedTimer pin) {
    if (_all.any((p) => p.sameAs(pin))) return false;
    if (isFull(pin.companyId)) return false;
    _all.add(pin);
    return true;
  }

  void remove(String id) => _all.removeWhere((p) => p.id == id);

  void update(PinnedTimer pin) {
    final i = _all.indexWhere((p) => p.id == pin.id);
    if (i >= 0) _all[i] = pin;
  }

  /// Moves a company's pin from [from] to [to], both within that company's
  /// own order; other companies' pins keep their places.
  void reorder(String companyId, int from, int to) {
    final mine = forCompany(companyId);
    if (from < 0 || from >= mine.length || to < 0 || to >= mine.length) {
      return;
    }
    final moved = mine.removeAt(from);
    mine.insert(to, moved);
    var k = 0;
    for (var i = 0; i < _all.length; i++) {
      if (_all[i].companyId == companyId) _all[i] = mine[k++];
    }
  }

  /// A task created offline got its real id: its pins follow it.
  bool renameTask(String companyId, String from, String to) {
    var changed = false;
    for (var i = 0; i < _all.length; i++) {
      final p = _all[i];
      if (p.companyId == companyId && p.taskId == from) {
        _all[i] = p.copyWith(taskId: to);
        changed = true;
      }
    }
    return changed;
  }

  /// Drops the pins of tasks that are gone (deleted, or no longer this
  /// user's to start). Returns whether any went.
  bool keepTasks(String companyId, bool Function(String taskId) exists) {
    final before = _all.length;
    _all.removeWhere((p) => p.companyId == companyId && !exists(p.taskId));
    return _all.length != before;
  }
}
