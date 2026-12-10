import 'package:flutter/widgets.dart';

/// The argument Android's timer notification starts the app's engine with
/// when there is no app running to drain a Stop (`AppEngine.DRAIN_ARG`,
/// docs/timer-everywhere.md § An Android Stop drains through the app's one
/// engine).
const String kTimerDrainLaunchArg = '--timer-drain';

/// Whether `main`'s [args] say the app was started only to drain the timer
/// commands — no activity, no UI, nobody looking.
bool launchedForDrain(List<String> args) => args.contains(kTimerDrainLaunchArg);

/// A company activation (`AuthRepository.onActiveCompanyChanged`) that waits
/// for [gate]: until it opens, an activation only runs [meanwhile] (the
/// outbox may send — the drain's own rows), and [whenForeground] runs once
/// when it opens, for the company [current] says is active then — if that
/// is the one last activated. Once open, every activation goes straight
/// through.
void Function(String companyId) activationAfter(
  ForegroundGate gate, {
  required void Function(String companyId)? whenForeground,
  required void Function() meanwhile,
  required String? Function() current,
}) {
  String? deferred;
  return (companyId) {
    if (gate.isOpen) {
      whenForeground?.call(companyId);
      return;
    }
    meanwhile();
    final first = deferred == null;
    deferred = companyId;
    if (!first) return;
    gate.whenOpen(() {
      final now = current();
      if (now != null && now == deferred) whenForeground?.call(now);
    });
  };
}

/// Holds back the app's foreground work on a launch for a drain: the
/// `/refresh`, the realtime socket, the statics warm-up, each company
/// activation's prefetches, the widgets' fetches and the UI itself. They run
/// once the app is really opened — its activity attaches and it resumes — so
/// a Stop from the notification costs the commands and their outbox rows,
/// nothing else.
///
/// An ordinary launch is open from the start, and [whenOpen] runs at once.
class ForegroundGate {
  ForegroundGate({bool background = false}) : _open = !background;

  bool _open;
  final List<VoidCallback> _waiting = [];
  _OnResume? _listener;

  /// Whether foreground work may run.
  bool get isOpen => _open;

  /// Runs [work] now if open, else when [open] is called — in the order
  /// asked.
  void whenOpen(VoidCallback work) {
    if (_open) {
      work();
    } else {
      _waiting.add(work);
    }
  }

  /// The app is in front: runs everything held back, once.
  void open() {
    if (_open) return;
    _open = true;
    if (_listener case final listener?) {
      WidgetsBinding.instance.removeObserver(listener);
    }
    _listener = null;
    final waiting = List<VoidCallback>.of(_waiting);
    _waiting.clear();
    for (final work in waiting) {
      work();
    }
  }

  /// Opens at the first resume (the activity attached), or now if the app is
  /// already resumed. Needs a binding.
  ///
  /// A plain observer, not an `AppLifecycleListener`: an engine that outlived
  /// one activity reports `detached`, and the next one's attach goes straight
  /// on from there, which that listener asserts against.
  void openOnResume() {
    if (_open || _listener != null) return;
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      open();
      return;
    }
    final listener = _OnResume(open);
    _listener = listener;
    WidgetsBinding.instance.addObserver(listener);
  }
}

class _OnResume with WidgetsBindingObserver {
  _OnResume(this.onResume);

  final VoidCallback onResume;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) onResume();
  }
}
