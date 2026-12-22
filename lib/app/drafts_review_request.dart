import 'package:flutter/foundation.dart';

import 'package:admin/data/models/value/date.dart';

/// Asks the Day view to show a day's drafts, with the keys on them: the
/// evening reminder's click (docs/automatic-timesheets.md § The evening
/// reminder shows only when time is left to review). Taken once, and soon:
/// one nothing took would move a Day view opened by hand later on.
class DraftsReviewRequest extends ChangeNotifier {
  DraftsReviewRequest({DateTime Function()? now}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  Date? _day;
  DateTime? _asked;

  void ask(Date day) {
    _day = day;
    _asked = _now();
    notifyListeners();
  }

  /// Says it once more, while one waits: what lay over the Day view is gone.
  void again() {
    if (_day != null) notifyListeners();
  }

  Date? take() {
    final day = _day;
    final asked = _asked;
    _day = _asked = null;
    return asked != null &&
            _now().difference(asked).abs() < const Duration(minutes: 1)
        ? day
        : null;
  }
}
