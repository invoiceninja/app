import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'package:admin/app/menu_bar/ninja/ninja_cast.dart';
import 'package:admin/app/menu_bar/ninja/ninja_moves.dart';
import 'package:admin/app/menu_bar/ninja/ninja_pose.dart';
import 'package:admin/app/menu_bar/ninja/ninja_tray.dart' show TrayMark;
import 'package:admin/app/menu_bar/tray_host.dart';
import 'package:admin/app/menu_bar/tray_ninja.dart';
import 'package:admin/data/services/menu_bar_bridge.dart';
import 'package:admin/domain/menu_bar/tray_menu.dart';

/// [MenuBarBridge] for Windows and Linux, where the far end ([TrayHost]) only
/// draws an icon and a menu: what they say, the computer having slept, and the
/// ninja's moves ([TrayNinja]) are worked out here.
class TrayBridge implements MenuBarBridge {
  TrayBridge({
    required this.ask,
    required this.hintShown,
    required this.setHintShown,
    required TrayHost host,
    this.hintKey = 'trayHint',
    DateTime Function()? now,
    NinjaCast? cast,
    bool Function()? reducedMotion,
    bool ticking = true,
  }) : _host = host,
       _now = now ?? DateTime.now,
       _reducedMotion = reducedMotion {
    ninja = TrayNinja(
      show: host.icon,
      still: () => !_state.animated || _stillness(),
      cast: cast,
      ticking: ticking,
    );
  }

  /// The ninja on the icon.
  @visibleForTesting
  late final TrayNinja ninja;
  final bool Function()? _reducedMotion;

  /// Asks what to call a new task; null when that was cancelled.
  final Future<String?> Function({required String question, String note}) ask;

  /// Whether closing the window has been explained: while a timer runs, and
  /// again while automatic timesheets is on, which goes on with no timer.
  final bool Function({required bool recording}) hintShown;
  final Future<void> Function({required bool recording}) setHintShown;

  /// Which of the state's strings explains it.
  final String hintKey;
  final TrayHost _host;
  final DateTime Function() _now;

  Future<Object?> Function(String method, Map<String, Object?> arguments)?
  _choose;
  TrayState _state = TrayState(const {});
  final Map<String, TrayAction> _actions = {};

  /// A key for each thing chosen, and the same one each time: a menu on screen
  /// can be older than the last one made.
  final Map<String, String> _keys = {};
  bool _asking = false;
  Timer? _ticker;

  @override
  Future<void> update(Map<String, Object?> state) async {
    if (_askedSpec == null && state['visible'] == true) {
      _askedSpec = _askSpec();
    }
    // Every update waits here, so they keep their order.
    await _askedSpec;
    final old = _state;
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
      _ticker = Timer.periodic(
        Duration(seconds: _host.keeps ? 1 : 30),
        (_) => tick(),
      );
    }
    _announce(old);
    ninja
      ..mirrored = _state.rtl
      ..mark = !_state.recording
          ? null
          : _state.recordingPaused
          ? TrayMark.paused
          : TrayMark.recording;
    return _drawAll();
  }

  // The ninja's moves, cued as `NinjaMenuBarTimer.swift` cues them.

  /// What the icon is drawn at, asked once, as it first shows.
  Future<void>? _askedSpec;

  Future<void> _askSpec() async {
    try {
      ninja.spec = await _host.iconSpec();
    } catch (_) {
      // Where it can't be asked, the icon is the host's own.
    }
  }

  /// The last start or switch, and the last start (for the first of a day).
  DateTime? _began;
  DateTime? _lastStart;

  /// When each timer stopped from the menu was stopped at.
  final Map<String, DateTime> _chosenStops = {};

  /// Awake for a moment after a stop from the menu, before it nods off.
  Timer? _justStopped;
  DateTime? _menuOpened;
  int _menuTimes = 0;

  bool _stillness() =>
      _reducedMotion?.call() ??
      (ninja.spec?.reduceMotion == true ||
          PlatformDispatcher.instance.accessibilityFeatures.disableAnimations);

  NinjaPose get _restPose {
    if (!_state.visible) return NinjaPose.asleep;
    if (_state.timers.isEmpty) {
      return _justStopped == null ? NinjaPose.asleep : NinjaPose.awake;
    }
    return _sleptAt == null ? NinjaPose.awake : NinjaPose.wary;
  }

  void _clearJustStopped() {
    _justStopped?.cancel();
    _justStopped = null;
  }

  void _announce(TrayState old) {
    if (!_state.visible) {
      _clearJustStopped();
      return ninja.jumpTo(NinjaPose.asleep);
    }
    if (!old.visible || old.companyId != _state.companyId) {
      _clearJustStopped();
      _chosenStops.clear();
      if (old.visible) return;
      // Asleep, to wake with the timer that brought it here.
      ninja.jumpTo(NinjaPose.asleep);
      if (_state.timers.isNotEmpty) {
        ninja.play(const NinjaStarted(first: false));
      }
      return;
    }
    final before = {for (final t in old.timers) t['id']};
    final after = {for (final t in _state.timers) t['id']};
    if (after.difference(before).isNotEmpty) {
      _clearJustStopped();
      final now = _now();
      final began = _began;
      ninja.play(
        before.isEmpty
            ? NinjaStarted(first: _firstToday(now))
            : NinjaSwitched(
                began == null
                    ? double.infinity
                    : now.difference(began).inMilliseconds / 1000,
              ),
      );
      _began = now;
    } else if (before.difference(after).isNotEmpty && after.isEmpty) {
      final last = old.timers.first;
      final end = _chosenStops[last['id']];
      _chosenStops.clear();
      if (end != null) {
        final length = end.difference(TrayState.since(last));
        _justStopped = Timer(const Duration(seconds: 3), () {
          _justStopped = null;
          ninja.rest = _restPose;
        });
        ninja.play(
          NinjaStopped(math.max(0, length.inMilliseconds / 1000).toDouble()),
        );
      }
    }
    if (_state.animated && !old.animated) {
      ninja.playMove('hello', NinjaMoves.hello(_restPose));
    }
  }

  bool _firstToday(DateTime now) {
    final last = _lastStart;
    _lastStart = now;
    return last == null ||
        last.year != now.year ||
        last.month != now.month ||
        last.day != now.day;
  }

  /// A stop chosen from the menu, which the ninja answers once the timer is
  /// gone; a stop made anywhere else only sends it to sleep.
  void _choosing(TrayAction action) {
    final now = _now();
    if (action.method == 'stopAll') {
      for (final t in _state.timers) {
        _chosenStops['${t['id']}'] = now;
      }
    } else if (action.method == 'stop') {
      final each = action.choice == TrayChoice.sendEach
          ? [for (final a in action.args['each'] as List? ?? const []) a as Map]
          : [action.args];
      for (final args in each) {
        final at = args['at'];
        _chosenStops['${args['id']}'] = at is int
            ? DateTime.fromMillisecondsSinceEpoch(at)
            : now;
      }
    }
  }

  /// The menu opening, which the ninja notices; pestered, it says so.
  void _menuOpening() {
    if (!_state.visible) return;
    final now = _now();
    final last = _menuOpened;
    final again =
        last != null && now.difference(last) < const Duration(seconds: 8);
    _menuTimes = again ? _menuTimes + 1 : 1;
    _menuOpened = now;
    final pose = ninja.pose;
    if (!ninja.busy && (pose == NinjaPose.awake || pose == NinjaPose.asleep)) {
      ninja.play(
        NinjaMenuOpened(awake: pose == NinjaPose.awake, times: _menuTimes),
      );
    }
  }

  @override
  Future<void> showWindow() => _host.send('showWindow');

  @override
  Future<void> clearSleep() async {
    if (_sleptAt == null) return;
    _sleptAt = null;
    await _drawAll();
  }

  @override
  void listen(
    Future<Object?> Function(String method, Map<String, Object?> arguments)?
    onChoice,
  ) {
    _choose = onChoice;
    if (onChoice == null) {
      _ticker?.cancel();
      _ticker = null;
      _clearJustStopped();
      ninja.dispose();
    }
    _host.listen(onChoice == null ? null : _onCall);
  }

  Map<String, Object?>? _drawn;

  Future<void> _draw() async {
    final running = _state.timers.isNotEmpty;
    final next = <String, Object?>{
      'visible': _state.visible,
      // Closing the window must not end a recording unseen.
      'keepsRunning': running || _state.recording,
      'rtl': _state.rtl,
      'mood': !running
          ? 'asleep'
          : _sleptAt == null
          ? 'awake'
          : 'wary',
      'tip': _state.tip(_now()),
      if (_host.keeps) 'label': _state.label(_now()),
    };
    if (mapEquals(next, _drawn)) return;
    _drawn = next;
    try {
      await _host.send('tray', next);
    } catch (_) {
      _drawn = null;
      rethrow;
    }
  }

  Future<void> _drawAll() async {
    ninja.rest = _restPose;
    // So the icon is drawn before it is shown.
    await ninja.drawn;
    await _draw();
    if (_host.keeps && _state.visible) await _host.send('menuChanged');
  }

  Future<Object?> _onCall(String method, Object? arguments) async {
    switch (method) {
      case 'menu':
        // Windows asks as it opens.
        if (!_host.keeps) _menuOpening();
        return _menu();
      case 'opened':
        _menuOpening();
      case 'iconSpec':
        ninja.spec = TrayIconSpec.fromMap(arguments) ?? ninja.spec;
      case 'chosen':
        final action = _actions[arguments as String? ?? ''];
        if (action != null) await _run(action);
        // A timer started on a phone.
        await _choose?.call('refresh', const {});
      case 'closed':
        final recording = _state.recording;
        if (hintShown(recording: recording)) return null;
        await setHintShown(recording: recording);
        await _host.send(
          'notify',
          recording ? _state.recordingText(hintKey) : _state.text(hintKey),
        );
      case 'display':
        if (arguments == false) {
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
    Map<String, Object?> encode(TrayRow row) => {
      'separator': row.separator,
      'title': row.title,
      'time': row.time,
      'checkable': row.checkable,
      'checked': row.checked ?? false,
      'key': row.action == null ? '' : _keyFor(row.action!),
      if (row.rows case final rows?)
        'rows': [for (final child in rows) encode(child)],
    };
    return [
      for (final row in _state.menu(now: _now(), sleptAt: _sleptAt))
        encode(row),
    ];
  }

  String _keyFor(TrayAction action) {
    final content = jsonEncode([
      action.choice.name,
      action.method,
      action.args,
    ]);
    final key = _keys[content] ??= '${_keys.length + 1}';
    _actions[key] = action;
    return key;
  }

  Future<void> _run(TrayAction action) async {
    _choosing(action);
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
        await _drawAll();
      case TrayChoice.quit:
        await _host.send('quit');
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
    unawaited(_tick());
  }

  /// The menu says the time too, to the minute, and not every desktop asks for
  /// it as it opens.
  Future<void> _tick() async {
    final tip = _drawn?['tip'];
    await _draw();
    if (_drawn?['tip'] != tip && _host.keeps && _state.visible) {
      await _host.send('menuChanged');
    }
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
    unawaited(_drawAll());
    if (_state.visible) unawaited(_choose?.call('refresh', const {}));
  }
}
