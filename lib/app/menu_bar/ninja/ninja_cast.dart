import 'dart:math' as math;

import 'package:admin/app/menu_bar/ninja/ninja_moves.dart';
import 'package:admin/app/menu_bar/ninja/ninja_pose.dart';
import 'package:flutter/foundation.dart';

/// Something that has just happened, for [NinjaCast] to answer with a move: a
/// port of `NinjaMenuBarCast.Event` (macos/Runner/NinjaMenuBarMoves.swift).
sealed class NinjaEvent {
  const NinjaEvent();
}

/// A timer started; [first] of the day.
class NinjaStarted extends NinjaEvent {
  const NinjaStarted({required this.first});
  final bool first;
}

/// Changed to another task, [seconds] after the last start or switch
/// (`double.infinity` when there was none).
class NinjaSwitched extends NinjaEvent {
  const NinjaSwitched(this.seconds);
  final double seconds;
}

/// A timer stopped after running [seconds].
class NinjaStopped extends NinjaEvent {
  const NinjaStopped(this.seconds);
  final double seconds;
}

/// Nothing left to time.
class NinjaNap extends NinjaEvent {
  const NinjaNap();
}

/// The menu opened, [times] in a row, with a timer running when [awake].
class NinjaMenuOpened extends NinjaEvent {
  const NinjaMenuOpened({required this.awake, required this.times});
  final bool awake;
  final int times;
}

/// The computer slept with a timer on.
class NinjaSlept extends NinjaEvent {
  const NinjaSlept();
}

/// How likely a move is, beside the others for the same event.
enum NinjaOdds {
  blueMoon(1),
  rare(6),
  occasional(25),
  common(60),
  favourite(180);

  const NinjaOdds(this.weight);
  final int weight;
}

/// A move in a cast, by the name the Swift gives it.
@immutable
class NinjaCastPart {
  const NinjaCastPart(this.name, this.odds, this.move);
  final String name;
  final NinjaOdds odds;
  final NinjaMove move;

  @override
  String toString() => 'NinjaCastPart($name, ${odds.name})';
}

/// Chooses what the icon does from what has happened, when, and chance: a
/// port of `NinjaMenuBarCast`, draw for draw, so that with the same random
/// numbers it picks what the Swift picks (`ninja_parity_test.dart`).
class NinjaCast {
  NinjaCast({math.Random? random, DateTime Function()? clock})
    : _random = random ?? math.Random(),
      _clock = clock ?? DateTime.now;

  final math.Random _random;
  final DateTime Function() _clock;

  /// Newest last.
  final List<String> _played = [];

  /// What has played, newest last (at most 41).
  List<String> get played => List.unmodifiable(_played);

  /// The move for [event], at [at] (the clock's now when left out), in local
  /// time: the hour and the day decide the special moments.
  NinjaCastPart next(NinjaEvent event, {DateTime? at}) {
    final now = at ?? _clock();
    var (chance, special) = NinjaCast.special(
      event,
      month: now.month,
      day: now.day,
      hour: now.hour,
    );
    // Once is charming.
    final recent = _played.skip(math.max(0, _played.length - 3)).toSet();
    if (chance < 100) {
      special = special.where((p) => !recent.contains(p.name)).toList();
    }
    if (special.isEmpty) chance = 0;
    final usual = NinjaCast.usual(event);
    // Not one of the last few.
    final mine = _played
        .where((name) => usual.any((p) => p.name == name))
        .toList();
    final keep = math.min(3, usual.length - 2);
    final tired = mine.skip(math.max(0, mine.length - keep)).toSet();
    final parts = _random.nextInt(100) < chance
        ? special
        : usual.where((p) => !tired.contains(p.name)).toList();
    // On International Ninja Day, anything goes.
    final ninjaDay = now.month == 12 && now.day == 5;
    final odds = [for (final p in parts) ninjaDay ? 1 : p.odds.weight];
    var draw = _random.nextInt(odds.fold(0, (a, b) => a + b));
    var pick = 0;
    for (; pick < odds.length; pick++) {
      draw -= odds[pick];
      if (draw < 0) break;
    }
    final played = _played.skip(math.max(0, _played.length - 40)).toList();
    _played
      ..clear()
      ..addAll(played)
      ..add(parts[pick].name);
    return parts[pick];
  }

  /// What suits the moment, and how often, in a hundred, it is seen.
  static (int, List<NinjaCastPart>) special(
    NinjaEvent event, {
    required int month,
    required int day,
    required int hour,
  }) {
    switch (event) {
      case NinjaStarted(first: true) when month == 1 && day == 1:
        return (
          100,
          [_p('fireworks', NinjaOdds.favourite, NinjaMoves.fireworks)],
        );
      case NinjaStarted() when hour >= 23 || hour < 5:
        return (
          50,
          [_p('moonlight', NinjaOdds.favourite, NinjaMoves.moonlight)],
        );
      case NinjaStarted(first: true) when hour < 12:
        return (50, [_p('sunrise', NinjaOdds.favourite, NinjaMoves.sunrise)]);
      case NinjaSwitched(:final seconds) when seconds < 15:
        return (65, [_p('dizzy', NinjaOdds.favourite, NinjaMoves.dizzy)]);
      case NinjaStopped(:final seconds) when seconds < 10:
        return (65, [_p('shrug', NinjaOdds.favourite, NinjaMoves.shrug)]);
      case NinjaStopped(:final seconds) when seconds >= 4 * 3600:
        return (
          75,
          [
            _p('exhale', NinjaOdds.common, NinjaMoves.exhale),
            _p('shades', NinjaOdds.common, NinjaMoves.shades),
          ],
        );
      // Pestered, it says so once, and then puts up with it: someone clicking
      // to see what it does next saw its back every time.
      case NinjaMenuOpened(awake: true, :final times)
          when times >= 6 && times <= 8:
        final cross = [
          _p('stare', NinjaOdds.common, NinjaMoves.stare),
          _p('eyeRoll', NinjaOdds.common, NinjaMoves.eyeRoll),
          _p('coldShoulder', NinjaOdds.common, NinjaMoves.coldShoulder),
        ];
        return (100, [cross[times - 6]]);
      case NinjaMenuOpened(awake: false, times: 6):
        return (100, [_p('notNow', NinjaOdds.common, NinjaMoves.notNow)]);
      default:
        return (0, const []);
    }
  }

  /// The moves for [event] the rest of the time.
  static List<NinjaCastPart> usual(NinjaEvent event) => switch (event) {
    NinjaStarted() => [
      _p('wake', NinjaOdds.favourite, NinjaMoves.wake),
      _p('rattle', NinjaOdds.common, NinjaMoves.rattle),
      _p('periscope', NinjaOdds.common, NinjaMoves.periscope),
      _p('neck', NinjaOdds.favourite, NinjaMoves.neck),
      _p('letter', NinjaOdds.occasional, NinjaMoves.letter),
      _p('poof', NinjaOdds.occasional, NinjaMoves.poof),
      _p('barbell', NinjaOdds.occasional, NinjaMoves.barbell),
      _p('rabbit', NinjaOdds.rare, NinjaMoves.rabbit),
      _p('parkour', NinjaOdds.blueMoon, NinjaMoves.parkour),
    ],
    NinjaSwitched() => [
      _p('spin', NinjaOdds.favourite, NinjaMoves.spin),
      _p('somersault', NinjaOdds.favourite, NinjaMoves.somersault),
      _p('posted', NinjaOdds.common, NinjaMoves.posted),
      _p('whoops', NinjaOdds.occasional, NinjaMoves.whoops),
      _p('star', NinjaOdds.occasional, NinjaMoves.star),
      _p('crumpled', NinjaOdds.occasional, NinjaMoves.crumpled),
      _p('shells', NinjaOdds.rare, NinjaMoves.shells),
      _p('log', NinjaOdds.blueMoon, NinjaMoves.log),
    ],
    NinjaStopped() => [
      _p('wink', NinjaOdds.favourite, NinjaMoves.wink),
      _p('glee', NinjaOdds.common, NinjaMoves.glee),
      _p('stamped', NinjaOdds.common, NinjaMoves.stamped),
      _p('chop', NinjaOdds.common, NinjaMoves.chop),
      _p('nod', NinjaOdds.common, NinjaMoves.nod),
      _p('slash', NinjaOdds.occasional, NinjaMoves.slash),
      _p('shades', NinjaOdds.occasional, NinjaMoves.shades),
      _p('boomerang', NinjaOdds.occasional, NinjaMoves.boomerang),
      _p('airmail', NinjaOdds.rare, NinjaMoves.airmail),
      _p('crane', NinjaOdds.blueMoon, NinjaMoves.crane),
    ],
    NinjaNap() => [
      _p('doze', NinjaOdds.favourite, NinjaMoves.doze),
      _p('yawn', NinjaOdds.common, NinjaMoves.yawn),
      _p('faint', NinjaOdds.common, NinjaMoves.faint),
      _p('bubble', NinjaOdds.occasional, NinjaMoves.bubble),
      _p('deflate', NinjaOdds.occasional, NinjaMoves.deflate),
      _p('boat', NinjaOdds.rare, NinjaMoves.boat),
    ],
    NinjaMenuOpened(awake: true) => [
      _p('notice', NinjaOdds.favourite, NinjaMoves.notice),
      _p('salute', NinjaOdds.favourite, NinjaMoves.salute),
      _p('peer', NinjaOdds.common, NinjaMoves.peer),
      _p('innocent', NinjaOdds.favourite, NinjaMoves.innocent),
      _p('closeUp', NinjaOdds.favourite, NinjaMoves.closeUp),
      _p('disguise', NinjaOdds.rare, NinjaMoves.disguise),
      _p('child', NinjaOdds.blueMoon, NinjaMoves.child),
    ],
    NinjaMenuOpened(awake: false) => [
      _p('peek', NinjaOdds.favourite, NinjaMoves.peek),
      _p('oneEye', NinjaOdds.common, NinjaMoves.oneEye),
      _p('startle', NinjaOdds.common, NinjaMoves.startle),
      _p('snore', NinjaOdds.common, NinjaMoves.snore),
      _p('note', NinjaOdds.occasional, NinjaMoves.note),
      _p('undercover', NinjaOdds.rare, NinjaMoves.undercover),
    ],
    NinjaSlept() => [
      _p('suspect', NinjaOdds.favourite, NinjaMoves.suspect),
      _p('doubleTake', NinjaOdds.common, NinjaMoves.doubleTake),
      _p('tap', NinjaOdds.common, NinjaMoves.tap),
    ],
  };

  static NinjaCastPart _p(String name, NinjaOdds odds, NinjaMove move) =>
      NinjaCastPart(name, odds, move);

  /// Every move a cast can pick, by name, and `hello` (to the logo), which
  /// plays when animation is switched on.
  static final Map<String, NinjaMove> everyMove = {
    for (final event in const <NinjaEvent>[
      NinjaStarted(first: false),
      NinjaSwitched(double.infinity),
      NinjaStopped(60),
      NinjaNap(),
      NinjaMenuOpened(awake: true, times: 1),
      NinjaMenuOpened(awake: false, times: 1),
      NinjaSlept(),
    ])
      for (final part in usual(event)) part.name: part.move,
    for (final (event, month, hour) in const <(NinjaEvent, int, int)>[
      (NinjaStarted(first: true), 1, 12),
      (NinjaStarted(first: false), 6, 3),
      (NinjaStarted(first: true), 6, 9),
      (NinjaSwitched(1), 6, 12),
      (NinjaStopped(1), 6, 12),
      (NinjaStopped(5 * 3600), 6, 12),
      (NinjaMenuOpened(awake: true, times: 6), 6, 12),
      (NinjaMenuOpened(awake: true, times: 7), 6, 12),
      (NinjaMenuOpened(awake: true, times: 8), 6, 12),
      (NinjaMenuOpened(awake: false, times: 6), 6, 12),
    ])
      for (final part in special(event, month: month, day: 1, hour: hour).$2)
        part.name: part.move,
    'hello': NinjaMoves.hello(NinjaPose.awake),
  };
}
