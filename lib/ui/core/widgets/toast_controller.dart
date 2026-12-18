import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:logging/logging.dart';

final _log = Logger('ToastController');

/// How many lines of [ToastData.detail] the card actually renders. Shared with
/// `toast_host.dart` so the trim in [ToastController.show] and the widget's
/// `maxLines` can't drift apart.
const int kToastDetailMaxLines = 3;

/// The four toast flavors. Promoted out of `notify.dart` so the rendering
/// host ([ToastHost]) and the public facade ([Notify]) share one enum.
enum NotifyVariant { success, error, warning, info }

extension NotifyVariantTiming on NotifyVariant {
  /// Auto-dismiss window per variant — errors linger longest so they're
  /// readable; quick confirmations clear fast.
  Duration get duration {
    switch (this) {
      case NotifyVariant.success:
      case NotifyVariant.info:
        return const Duration(seconds: 3);
      case NotifyVariant.warning:
        return const Duration(seconds: 5);
      case NotifyVariant.error:
        return const Duration(seconds: 6);
    }
  }
}

/// Where the app is, for a toast's timer ([ToastController.foreground]).
enum ToastForeground {
  /// In front.
  active,

  /// On a desktop, with another window in front of it and this one still seen.
  behind,

  /// Hidden, or in the background.
  away,
}

/// Action button rendered to the right of the toast text.
///
/// Defined here (not in `notify.dart`) so [ToastData] can hold one without an
/// import cycle; `notify.dart` re-exports it, so existing call sites that
/// `import '…/notify.dart'` and use `NotifyAction` keep working unchanged.
class NotifyAction {
  const NotifyAction(this.label, this.onPressed, {this.undo = false});
  final String label;
  final VoidCallback onPressed;

  /// The action reverses what the toast reports (an archive's Undo). ⌘Z /
  /// Ctrl+Z runs the newest such action, for a while
  /// ([ToastController.runNewestUndo]) — a keyboard user's way to it, since
  /// the button sits in a toast focus never reaches.
  final bool undo;
}

/// One live toast. Immutable; the controller swaps the instance to mutate
/// (e.g. [bump] for the dedup `×N` badge), keeping a stable [id] so the
/// rendered widget animates in place instead of from scratch.
@immutable
class ToastData {
  const ToastData({
    required this.id,
    required this.variant,
    required this.message,
    required this.duration,
    this.detail,
    this.action,
    this.count = 1,
    this.untilDismissed = false,
  });

  final int id;
  final NotifyVariant variant;
  final String message;
  final String? detail;
  final NotifyAction? action;
  final Duration duration;

  /// How many identical toasts have coalesced into this one (see dedup in
  /// [ToastController.show]). Rendered as a `×N` badge when > 1.
  final int count;

  /// No timer: the toast stays until the user dismisses it or acts on it —
  /// for a failure that arrives unasked, after the user moved on (a save that
  /// died once its form had closed).
  final bool untilDismissed;

  /// Offers to take back what it reports ([NotifyAction.undo]).
  bool get isUndo => action?.undo ?? false;

  /// Whether the two are shown as one card: Undos of the same thing, done to
  /// several records in turn. Each is still its own toast, with its own Undo.
  bool groupsWith(ToastData other) =>
      id == other.id ||
      (isUndo &&
          other.isUndo &&
          variant == other.variant &&
          message == other.message &&
          detail == other.detail);

  /// One more identical toast coalesced into this one. The toast stands for
  /// the newest occurrence, so it takes that one's [action] when it has one,
  /// and keeps whichever asks for longer: the longer [duration], and no timer
  /// if either asked for none.
  ToastData bump({
    NotifyAction? action,
    Duration? duration,
    bool untilDismissed = false,
  }) => ToastData(
    id: id,
    variant: variant,
    message: message,
    duration: duration != null && duration > this.duration
        ? duration
        : this.duration,
    detail: detail,
    action: action ?? this.action,
    count: count + 1,
    untilDismissed: untilDismissed || this.untilDismissed,
  );
}

/// App-wide toast queue. A context-free [ChangeNotifier] held on `Services`
/// and rendered by a single global [ToastHost] mounted near the app root, so
/// it outlives any route/sheet and every `Notify.*` call lands regardless of
/// where it fired (replacing the old `ScaffoldMessenger`/`SnackBar` backend).
///
/// Behavior tuned for the offline-first app:
/// * **Stacking** — multiple distinct toasts are visible at once (desktop
///   stacks them in the corner) instead of the old replace-latest model.
/// * **Dedup** — a toast identical to the newest still-visible one bumps its
///   `×N` count and restarts its timer rather than stacking a duplicate, so a
///   sync-failure flurry doesn't flood the corner. Never an Undo toast: each
///   undoes one record, so each stays its own.
///   They share a card instead ([ToastData.groupsWith]) and its timer.
/// * **Cap** — at most [maxVisible]; past it the oldest goes, an Undo or one
///   that waits to be dismissed last.
/// * **Pause/resume** — no toast times out while the pointer is over one
///   (desktop), so an error can't vanish mid-read, nor a button move away.
class ToastController extends ChangeNotifier {
  ToastController({this.maxVisible = 10, DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final DateTime Function() _now;

  /// Hard cap on simultaneously-queued toasts. The host paints fewer, and one
  /// card for a run of Undos; this bounds the controller's own list.
  final int maxVisible;

  final List<ToastData> _toasts = [];
  final Map<int, Timer> _timers = {};
  int _nextId = 0;

  /// Live toasts, oldest first. The host renders newest-nearest-the-corner.
  List<ToastData> get toasts => List.unmodifiable(_toasts);

  /// How far a bottom toast (and, on a wide layout, the floating timer pill)
  /// is lifted so it never covers bars pinned to the bottom of the screen: the
  /// SUM of what every mounted, visible `ToastBottomInset` reports. A sum,
  /// because those bars stack — a billing editor's totals bar sits on top of
  /// the phone's running-timer dock — and the tallest alone would leave the
  /// toast over the upper one. A notifier of its own, so a change never
  /// rebuilds anything that listens for toasts.
  ValueListenable<double> get bottomInset => _bottomInset;
  final ValueNotifier<double> _bottomInset = ValueNotifier(0);
  final Map<Object, double> _bottomInsets = {};

  /// [owner] reserves [height] at the bottom, or gives it up (null, 0).
  ///
  /// Called mid-frame — a `ToastBottomInset` giving its height up from
  /// `dispose`, while the tree is being finalized — the sum is published after
  /// the frame instead: a listener that calls `setState` (the shell's timer
  /// pill) would otherwise trip "setState() called when the widget tree was
  /// locked".
  void setBottomInset(Object owner, double? height) {
    if (_disposed) return;
    if (height == null || height <= 0) {
      if (_bottomInsets.remove(owner) == null) return;
    } else {
      if (_bottomInsets[owner] == height) return;
      _bottomInsets[owner] = height;
    }
    _scheduleInsets();
  }

  void _scheduleInsets() {
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (_insetsScheduled) return;
      _insetsScheduled = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _insetsScheduled = false;
        _publishInsets();
      });
      return;
    }
    _publishInsets();
  }

  /// How much further up a wide layout's toasts start, over what floats in the
  /// same corner (a FAB, the running-timer pill), and how far in from the edge,
  /// beside a panel docked there.
  ValueListenable<Offset> get cornerInset => _cornerInset;
  final ValueNotifier<Offset> _cornerInset = ValueNotifier(Offset.zero);
  final Map<Object, Offset> _cornerInsets = {};

  /// [owner] takes up [size] of the corner, or gives it up (null).
  void setCornerInset(Object owner, Offset? size) {
    if (_disposed) return;
    if (size == null || size == Offset.zero) {
      if (_cornerInsets.remove(owner) == null) return;
    } else {
      if (_cornerInsets[owner] == size) return;
      _cornerInsets[owner] = size;
    }
    _scheduleInsets();
  }

  bool _insetsScheduled = false;

  void _publishInsets() {
    if (_disposed) return;
    _bottomInset.value = _bottomInsets.values.fold(0, (a, b) => a + b);
    _cornerInset.value = _cornerInsets.values.fold(
      Offset.zero,
      (a, b) => Offset(math.max(a.dx, b.dx), math.max(a.dy, b.dy)),
    );
  }

  // Convenience variants — used by callers that captured the controller
  // before an `await` (via `Notify.capture`) so they can show a toast after
  // the gap without a stale `BuildContext`.
  void success(
    String message, {
    String? detail,
    NotifyAction? action,
    Duration? atLeast,
  }) => show(
    variant: NotifyVariant.success,
    message: message,
    detail: detail,
    atLeast: atLeast,
    action: action,
  );

  void error(
    String message, {
    String? detail,
    NotifyAction? action,
    bool untilDismissed = false,
  }) => show(
    variant: NotifyVariant.error,
    message: message,
    detail: detail,
    action: action,
    untilDismissed: untilDismissed,
  );

  void warning(String message, {String? detail, NotifyAction? action}) => show(
    variant: NotifyVariant.warning,
    message: message,
    detail: detail,
    action: action,
  );

  void info(String message, {String? detail, NotifyAction? action}) => show(
    variant: NotifyVariant.info,
    message: message,
    detail: detail,
    action: action,
  );

  /// Enqueue a toast. Returns its id (stable across a dedup bump), or `null`
  /// when there was nothing to say and no toast was queued — see the
  /// normalization note above [_normalizeMessage].
  int? show({
    required NotifyVariant variant,
    required String message,
    String? detail,
    NotifyAction? action,
    // Keeps the toast up at least this long — for a notice that arrives
    // unasked, while the user is busy elsewhere (a download that just became
    // ready), where the usual few seconds would let it slip past unseen.
    Duration? atLeast,
    // No timer at all ([ToastData.untilDismissed]).
    bool untilDismissed = false,
  }) {
    var text = _normalizeMessage(message);
    var sub = _normalizeDetail(detail);
    // A toast with no title still carries information when it has a detail —
    // promote it into the title rather than dropping the whole notice.
    if (text.isEmpty && sub != null) {
      text = _normalizeMessage(sub);
      sub = null;
    }
    if (text.isEmpty) {
      // Nothing renderable. Painting anyway gives the blank, vertically
      // stretched card of invoiceninja/app#30. Name the caller in debug so
      // the producer is identifiable from the diagnostics log.
      if (kDebugMode) {
        _log.warning(
          'Suppressed a $variant toast with no message or detail',
          null,
          StackTrace.current,
        );
      }
      return null;
    }
    // An empty label renders as a zero-width button that still eats padding.
    final act = action != null && action.label.trim().isEmpty ? null : action;

    // Dedup against the newest still-visible toast: an identical message
    // bumps its count + restarts its timer instead of stacking a duplicate.
    // Never an Undo, on either side: an Undo takes back ONE record's change
    // while the message is the same for every record (`archived_invoice`),
    // so a merge left the later archive with no Undo at all — and Undo is an
    // archive's only guard. Each stays its own toast, and Cmd/Ctrl+Z walks
    // them back newest first.
    if (_toasts.isNotEmpty) {
      final last = _toasts.last;
      if (last.variant == variant &&
          last.message == text &&
          last.detail == sub &&
          !last.isUndo &&
          !(act?.undo ?? false)) {
        final bumped = last.bump(
          action: act,
          duration: _atLeast(_durationFor(variant, act, text, sub), atLeast),
          untilDismissed: untilDismissed,
        );
        _toasts[_toasts.length - 1] = bumped;
        _armTimer(bumped.id, bumped.duration);
        notifyListeners();
        return bumped.id;
      }
    }

    final id = _nextId++;
    final data = ToastData(
      id: id,
      variant: variant,
      message: text,
      duration: _atLeast(_durationFor(variant, act, text, sub), atLeast),
      detail: sub,
      action: act,
      untilDismissed: untilDismissed,
    );
    _toasts.add(data);
    if (data.isUndo) _undos.add((toast: data, at: _now()));
    // A card of several Undos has one timer, from the last of them.
    _armGroup(data);

    // Cap: drop the oldest beyond the limit, a plain confirmation before an
    // Undo or a failure nobody has seen.
    while (_toasts.length > maxVisible) {
      final plain = _toasts.indexWhere((t) => !t.isUndo && !t.untilDismissed);
      _removeAt(plain < 0 ? 0 : plain);
    }
    notifyListeners();
    return id;
  }

  /// Remove a toast now (acted on, or a swipe). Id-tolerant — a double-dismiss
  /// for an already-gone id is a no-op.
  void dismiss(int id) {
    _undos.removeWhere((u) => u.toast.id == id);
    final idx = _toasts.indexWhere((e) => e.id == id);
    if (idx == -1) {
      _timers.remove(id)?.cancel();
      return;
    }
    final data = _toasts[idx];
    _removeAt(idx);
    // The rest of its card has as long again.
    for (final t in _toasts.where(data.groupsWith)) {
      _armTimer(t.id, t.duration);
    }
    notifyListeners();
  }

  /// Remove all that toast [id] shares a card with: its close button, or with
  /// [timedOut] its timer.
  void dismissGroup(int id, {bool timedOut = false}) {
    final idx = _toasts.indexWhere((e) => e.id == id);
    if (idx == -1) return;
    final data = _toasts[idx];
    final group = _toasts.where(data.groupsWith).toList();
    for (final t in group) {
      if (!timedOut) _undos.removeWhere((u) => u.toast.id == t.id);
      _removeAt(_toasts.indexOf(t));
    }
    notifyListeners();
  }

  /// Every Undo offered lately, oldest first, with when: one that has timed out
  /// can still be taken by its chord ([availableUndo]).
  final List<({ToastData toast, DateTime at})> _undos = [];

  /// How long an Undo's chord works, its toast there or not. A keyboard or
  /// screen-reader user on a desktop is told of the chord rather than left a
  /// toast that waits for them: nothing there says that one is in use
  /// (docs/toast-messages.md).
  static const Duration undoChordFor = Duration(seconds: 30);

  /// Another company is open: the chord is for what is showing only.
  void forgetUndos() =>
      _undos.removeWhere((u) => !_toasts.any((t) => t.id == u.toast.id));

  /// Whether a toast offering an Undo ([NotifyAction.undo]) waits to be
  /// dismissed instead of timing out. The host sets it while a screen reader
  /// or switch access is known to be on: such a user reaches the toast's button
  /// long after the few seconds a timer gives, and for an archive that Undo is
  /// the only guard there is. Only an Undo: a View or Retry can be reached
  /// another way, and holding every actionable toast piled them up unread.
  bool get holdActionable => _holdActionable;
  bool _holdActionable = false;
  set holdActionable(bool value) {
    if (value == _holdActionable) return;
    _holdActionable = value;
    for (final t in _toasts) {
      if (t.isUndo) _armTimer(t.id, t.duration);
    }
  }

  /// The newest showing toast whose action is an Undo ([NotifyAction.undo]).
  ToastData? get newestUndo {
    for (final t in _toasts.reversed) {
      if (t.isUndo) return t;
    }
    return null;
  }

  /// [newestUndo], or one whose toast has timed out within [undoChordFor].
  ToastData? get availableUndo {
    if (newestUndo case final showing?) return showing;
    final now = _now();
    _undos.removeWhere((u) => now.difference(u.at) >= undoChordFor);
    return _undos.lastOrNull?.toast;
  }

  /// Runs the newest Undo ([availableUndo]) and dismisses its toast, as a tap
  /// on its button does. False when there is none.
  bool runNewestUndo() {
    final t = availableUndo;
    if (t == null) return false;
    dismiss(t.id);
    t.action!.onPressed();
    return true;
  }

  /// The pointer moved over toast [id]: none of them times out, so nothing
  /// slides under it, until it leaves.
  void pause(int id) {
    _hovered = id;
    _cancelTimers();
  }

  /// It left: each has its full duration again.
  void resume(int id) {
    if (_hovered != id) return;
    _hovered = null;
    _armAll();
  }

  /// The toast the pointer is over.
  int? _hovered;

  void _cancelTimers() {
    for (final t in _timers.values) {
      t.cancel();
    }
    _timers.clear();
  }

  /// Those that aren't running.
  void _armAll() {
    for (final t in _toasts) {
      if (!_timers.containsKey(t.id)) _armTimer(t.id, t.duration);
    }
  }

  void _armGroup(ToastData data) {
    for (final t in _toasts.where(data.groupsWith)) {
      _armTimer(t.id, t.duration);
    }
  }

  /// Where the app is, which the host sets from its lifecycle. Away, no toast
  /// times out, and on return every showing toast gets its full duration again:
  /// a toast said just before the app switches away (the store's subscription
  /// page opening over it) ran out while the user was in the other app, unread.
  /// Behind another window on a desktop, where it can still be seen, a
  /// confirmation does: otherwise each click into another window and back
  /// started them all again (invoiceninja/app#239).
  ToastForeground get foreground => _foreground;
  ToastForeground _foreground = ToastForeground.active;
  set foreground(ToastForeground value) {
    if (value == _foreground) return;
    _foreground = value;
    for (final t in _toasts) {
      if (!_runs(t)) _timers.remove(t.id)?.cancel();
    }
    _armAll();
  }

  bool get appActive => _foreground == ToastForeground.active;
  set appActive(bool value) =>
      foreground = value ? ToastForeground.active : ToastForeground.away;

  bool _runs(ToastData t) => switch (_foreground) {
    ToastForeground.active => true,
    ToastForeground.behind =>
      t.variant == NotifyVariant.success || t.variant == NotifyVariant.info,
    ToastForeground.away => false,
  };

  /// Drop everything (e.g. on logout / company switch) and cancel all timers.
  void clearAll() {
    _hovered = null;
    _undos.clear();
    if (_toasts.isEmpty && _timers.isEmpty) return;
    _cancelTimers();
    _toasts.clear();
    notifyListeners();
  }

  // An actionable toast (Undo / Retry / View …) gets at least this long so the
  // user can read it and act before it auto-dismisses.
  static const Duration _kActionableMin = Duration(seconds: 6);

  // And an Undo, which is gone for good when it goes.
  static const Duration _kUndoMin = Duration(seconds: 8);

  static Duration _atLeast(Duration d, Duration? floor) =>
      (floor != null && floor > d) ? floor : d;

  /// How long a toast of [variant] saying [message] with [action] stays up
  /// before it times out (pausing on hover and holds aside): what a change
  /// parked for its toast's Undo waits for (the review inbox's Confirm).
  Duration durationOf(
    NotifyVariant variant,
    String message, {
    NotifyAction? action,
    String? detail,
  }) => _durationFor(variant, action, message, detail);

  Duration _durationFor(
    NotifyVariant variant,
    NotifyAction? action,
    String message,
    String? detail,
  ) {
    var base = variant.duration;
    if (action != null && base < _kActionableMin) base = _kActionableMin;
    if ((action?.undo ?? false) && base < _kUndoMin) base = _kUndoMin;
    return _atLeast(base, readingTime(message, detail));
  }

  /// How long a toast needs to be read: a beat to notice it, then about 16
  /// characters a second, capped. A short confirmation stays at its
  /// variant's few seconds; a two-sentence notice outlasts them.
  @visibleForTesting
  static Duration readingTime(String message, String? detail) {
    final chars = message.length + (detail?.length ?? 0);
    final ms = 1500 + chars * 60;
    return Duration(milliseconds: ms > 15000 ? 15000 : ms);
  }

  void _armTimer(int id, Duration d) {
    _timers.remove(id)?.cancel();
    if (_hovered != null) return;
    for (final t in _toasts) {
      if (t.id != id) continue;
      if (t.untilDismissed || !_runs(t)) return;
      if (_holdActionable && t.isUndo) return;
    }
    _timers[id] = Timer(d, () => dismissGroup(id, timedOut: true));
  }

  void _removeAt(int idx) {
    final t = _toasts.removeAt(idx);
    _timers.remove(t.id)?.cancel();
    // A card closed under the pointer is never said to have been left.
    if (_hovered == t.id) {
      _hovered = null;
      _armAll();
    }
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _bottomInset.dispose();
    _cornerInset.dispose();
    _cancelTimers();
    super.dispose();
  }
}

final _whitespaceRun = RegExp(r'\s+');
final _lineBreak = RegExp(r'\r\n|\r|\n');

/// Collapse a toast title to a single trimmed line.
///
/// The card wraps the title across two lines by *width*, which is the intended
/// behavior; hard line breaks only ever arrive from a string that leaked in
/// from elsewhere — a raw server body (`ApiClient._raiseFromResponse` splices
/// 240 bytes of a 5xx page into the message), a joined error list, a
/// whitespace-only field error. Those paint as empty rows and stretch the card
/// (invoiceninja/app#30), so flatten them here rather than at each caller.
String _normalizeMessage(String value) =>
    value.replaceAll(_whitespaceRun, ' ').trim();

/// Trim a toast detail to the non-blank lines the card can actually show.
///
/// The widget renders at most [kToastDetailMaxLines]; anything past that is
/// invisible either way, and a blank line paints as an empty row that makes
/// the card taller with nothing in it. Keep the real content, drop the filler,
/// and return `null` when nothing survives so the card's own guard hides the
/// detail slot entirely.
String? _normalizeDetail(String? value) {
  if (value == null) return null;
  final lines = <String>[];
  for (final raw in value.split(_lineBreak)) {
    // `\s+` can't match a newline here — we already split on them.
    final line = raw.replaceAll(_whitespaceRun, ' ').trim();
    if (line.isEmpty) continue;
    lines.add(line);
    if (lines.length == kToastDetailMaxLines) break;
  }
  return lines.isEmpty ? null : lines.join('\n');
}
