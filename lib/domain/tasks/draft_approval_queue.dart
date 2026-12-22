import 'package:flutter/foundation.dart';

import 'package:admin/data/models/value/date.dart';

/// Rows of one company's day being approved.
typedef ApprovalUnderWay = ({String companyId, Date day, List<int> keys});

/// What changes the drafts' time runs here one at a time, over every Day view:
/// one closed while its approval waits, and opened again, would otherwise
/// offer the draft again, and two could each find the hour free
/// (docs/automatic-timesheets.md).
class DraftApprovalQueue extends ChangeNotifier {
  Future<void> _tail = Future.value();
  final List<ApprovalUnderWay> _underWay = [];

  Future<T> inTurn<T>(Future<T> Function() job) {
    final done = _tail.then((_) => job());
    _tail = done.then((_) {}, onError: (_) {});
    return done;
  }

  void begin(ApprovalUnderWay approval) {
    _underWay.add(approval);
    notifyListeners();
  }

  void end(ApprovalUnderWay approval) {
    _underWay.removeWhere((a) => identical(a.keys, approval.keys));
    notifyListeners();
  }

  /// Whether the draft [key] of [companyId]'s [day] is being approved.
  bool holds(String companyId, Date? day, int key) => _underWay.any(
    (a) => a.companyId == companyId && a.day == day && a.keys.contains(key),
  );
}
