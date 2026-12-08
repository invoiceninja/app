import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:admin/data/services/menu_bar_bridge.dart';
import 'package:admin/domain/menu_bar/tray_menu.dart';

/// [MenuBarBridge] for Windows, whose end of the channel
/// (`windows/runner/tray_timer.cpp`) only draws an icon and a menu: what they
/// say, and the computer having slept, are worked out here.
class TrayBridge implements MenuBarBridge {
  TrayBridge({
    required this.ask,
    required this.hintShown,
    required this.setHintShown,
    MethodChannel? channel,
    DateTime Function()? now,
  }) : _channel =
           channel ?? const MethodChannel('invoice_ninja/menu_bar_timer'),
       _now = now ?? DateTime.now;

  /// Asks what to call a new task; null when that was cancelled.
  final Future<String?> Function({required String question, String note}) ask;

  /// Whether closing the window has been explained.
  final bool Function() hintShown;
  final Future<void> Function() setHintShown;
  final MethodChannel _channel;
  final DateTime Function() _now;

  Future<Object?> Function(String method, Map<String, Object?> arguments)?
  _choose;
  TrayState _state = TrayState(const {});
  Map<String, TrayAction> _actions = const {};
  bool _asking = false;
  Timer? _ticker;

  @override
  Future<void> update(Map<String, Object?> state) {
    _state = TrayState(state);
    final slept = _sleptAt;
    if (slept != null &&
        !_state.timers.any((t) => TrayState.since(t).isBefore(slept))) {
      _sleptAt = null;
    }
    if (_state.timers.isEmpty) {
      _ticker?.cancel();
      _ticker = null;
    } else if (_ticker == null) {
      _lastTick = _now();
      _ticker = Timer.periodic(const Duration(seconds: 30), (_) => tick());
    }
    return _draw();
  }

  @override
  Future<void> showWindow() => _channel.invokeMethod<void>('showWindow');

  @override
  void listen(
    Future<Object?> Function(String method, Map<String, Object?> arguments)?
    onChoice,
  ) {
    _choose = onChoice;
    if (onChoice == null) {
      _ticker?.cancel();
      _ticker = null;
    }
    _channel.setMethodCallHandler(onChoice == null ? null : _onCall);
  }

  Map<String, Object?>? _drawn;

  Future<void> _draw() async {
    final running = _state.timers.isNotEmpty;
    final next = <String, Object?>{
      'visible': _state.visible,
      'keepsRunning': running,
      'rtl': _state.rtl,
      'mood': !running
          ? 'asleep'
          : _sleptAt == null
          ? 'awake'
          : 'wary',
      'tip': _state.tip(_now()),
    };
    if (mapEquals(next, _drawn)) return;
    _drawn = next;
    try {
      await _channel.invokeMethod<void>('tray', next);
    } catch (_) {
      _drawn = null;
      rethrow;
    }
  }

  Future<Object?> _onCall(MethodCall call) async {
    switch (call.method) {
      case 'menu':
        return _menu();
      case 'chosen':
        final action = _actions[call.arguments as String? ?? ''];
        if (action != null) await _run(action);
        // A timer started on a phone.
        await _choose?.call('refresh', const {});
      case 'closed':
        if (hintShown()) return null;
        await setHintShown();
        await _channel.invokeMethod<void>('notify', _state.text('trayHint'));
      case 'display':
        if (call.arguments == false) {
          _displayOff ??= _now();
        } else if (_displayOff case final off?) {
          _displayOff = null;
          _woke(off);
        }
    }
    return null;
  }

  List<Object?> _menu() {
    if (!_state.visible) return const [];
    final actions = <String, TrayAction>{};
    Map<String, Object?> encode(TrayRow row) {
      final action = row.action;
      var key = '';
      if (action != null) {
        key = '${actions.length + 1}';
        actions[key] = action;
      }
      return {
        'separator': row.separator,
        'title': row.title,
        'time': row.time,
        'checked': row.checked,
        'key': key,
        if (row.rows case final rows?)
          'rows': [for (final child in rows) encode(child)],
      };
    }

    final rows = [
      for (final row in _state.menu(now: _now(), sleptAt: _sleptAt))
        encode(row),
    ];
    _actions = actions;
    return rows;
  }

  Future<void> _run(TrayAction action) async {
    switch (action.choice) {
      case TrayChoice.open:
        await showWindow();
      case TrayChoice.send:
        await _choose?.call(action.method, action.args);
      case TrayChoice.sendEach:
        for (final args in action.args['each'] as List? ?? const []) {
          await _choose?.call(
            action.method,
            (args as Map).cast<String, Object?>(),
          );
        }
      case TrayChoice.openAndSend:
        await showWindow();
        await _choose?.call(action.method, action.args);
      case TrayChoice.newTask:
        await _newTask(action);
      case TrayChoice.keepAllTime:
        _sleptAt = null;
        await _draw();
      case TrayChoice.quit:
        await _channel.invokeMethod<void>('quit');
    }
  }

  Future<void> _newTask(TrayAction action) async {
    if (_asking) return showWindow();
    _asking = true;
    try {
      // With Auto Start Tasks on it is already running by the time it is named.
      final started = await _choose?.call('beginTask', action.args) as String?;
      await showWindow();
      final replaced = action.method;
      final name = await ask(
        question: _state.text('question'),
        note: started != null
            ? _state.text('counting')
            : replaced.isEmpty
            ? ''
            : _state.text('stops').replaceAll('{task}', replaced),
      );
      if (name == null) return;
      await _choose?.call(started == null ? 'newTask' : 'nameTask', {
        ...action.args,
        'id': started ?? '',
        'name': name,
      });
    } finally {
      _asking = false;
    }
  }

  // The computer having slept, as `NinjaMenuBarTimer.swift` has it.

  static const _minimumSleep = Duration(minutes: 30);

  /// A wake shorter than this (the lid bumped at 11pm) is still one sleep.
  static const _briefWake = Duration(minutes: 10);

  DateTime _lastTick = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? _displayOff;
  DateTime? _lastWake;
  DateTime? _lastSleepStart;

  /// When the computer last slept for [_minimumSleep] with a timer running.
  DateTime? _sleptAt;

  /// Keeps the time on the icon current, and notices one that stood still.
  @visibleForTesting
  void tick() {
    final last = _lastTick;
    _lastTick = _now();
    if (_lastTick.difference(last) >= _minimumSleep) {
      if (_displayOff case final off?) {
        // Woken with its screen still off, for an update: all one sleep, which
        // ends when the screen comes on.
        if (last.isBefore(off)) _displayOff = last;
      } else {
        _woke(last);
      }
    }
    unawaited(_draw());
  }

  void _woke(DateTime asleep) {
    final now = _now();
    var start = asleep;
    if (_lastWake case final woke? when asleep.difference(woke) < _briefWake) {
      final earlier = _lastSleepStart;
      if (earlier != null && earlier.isBefore(start)) start = earlier;
    }
    _lastWake = now;
    _lastSleepStart = start;
    // From the first of the merged sleeps, or, for a timer started since, from
    // this one.
    for (final candidate in [start, asleep]) {
      if (now.difference(candidate) < _minimumSleep) continue;
      if (!_state.timers.any(
        // Open in its editor too: it can be stopped once that is closed.
        (t) => t['canStop'] == true && TrayState.since(t).isBefore(candidate),
      )) {
        continue;
      }
      _sleptAt = candidate;
      break;
    }
    unawaited(_draw());
    if (_state.visible) unawaited(_choose?.call('refresh', const {}));
  }
}
