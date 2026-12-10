import 'dart:math' as math;

import 'package:admin/app/menu_bar/ninja/ninja_cast.dart';
import 'package:flutter_test/flutter_test.dart';

/// `NinjaCast` is `NinjaMenuBarCast` (macos/Runner/NinjaMenuBarMoves.swift):
/// ninja_parity_test.dart replays the Swift's own picks; these pin the rules
/// those picks follow (docs/menu-bar-timer.md).
void main() {
  final june = DateTime(2027, 6, 15, 14);

  Map<String, int> tally(
    NinjaCast cast,
    NinjaEvent event,
    int times,
    DateTime at,
  ) {
    final counts = <String, int>{};
    for (var i = 0; i < times; i++) {
      final name = cast.next(event, at: at).name;
      counts[name] = (counts[name] ?? 0) + 1;
    }
    return counts;
  }

  test('favourites most often, a blue moon under one time in a hundred', () {
    final cast = NinjaCast(random: math.Random(7));
    final counts = tally(cast, const NinjaStarted(first: false), 20000, june);
    final byOdds = <NinjaOdds, List<int>>{};
    for (final part in NinjaCast.usual(const NinjaStarted(first: false))) {
      byOdds.putIfAbsent(part.odds, () => []).add(counts[part.name] ?? 0);
    }
    double mean(NinjaOdds odds) =>
        byOdds[odds]!.reduce((a, b) => a + b) / byOdds[odds]!.length;
    expect(mean(NinjaOdds.favourite), greaterThan(mean(NinjaOdds.common)));
    expect(mean(NinjaOdds.common), greaterThan(mean(NinjaOdds.occasional)));
    expect(mean(NinjaOdds.occasional), greaterThan(mean(NinjaOdds.rare)));
    expect(mean(NinjaOdds.rare), greaterThan(mean(NinjaOdds.blueMoon)));
    // Wake up and Crack neck share the top tier (Shalom's picks): each beats
    // every move outside it.
    final others = byOdds.entries
        .where((e) => e.key != NinjaOdds.favourite)
        .expand((e) => e.value)
        .reduce(math.max);
    expect(counts['wake'], greaterThan(others));
    expect(counts['neck'], greaterThan(others));
    expect(counts['parkour']! / 20000, lessThan(0.01));
    expect(counts['parkour'], greaterThan(0));
  });

  test('none again until three others have played', () {
    for (final event in const <NinjaEvent>[
      NinjaStarted(first: false),
      NinjaSwitched(600),
      NinjaStopped(3600),
      NinjaNap(),
      NinjaMenuOpened(awake: true, times: 1),
      NinjaMenuOpened(awake: false, times: 1),
    ]) {
      final cast = NinjaCast(random: math.Random(3));
      final picks = [
        for (var i = 0; i < 400; i++) cast.next(event, at: june).name,
      ];
      for (var i = 3; i < picks.length; i++) {
        expect(
          picks.sublist(i - 3, i + 1).toSet(),
          hasLength(4),
          reason: '$event: ${picks.sublist(i - 3, i + 1)}',
        );
      }
    }
    // With three to choose from, only the last is left out.
    final cast = NinjaCast(random: math.Random(3));
    final picks = [
      for (var i = 0; i < 200; i++)
        cast.next(const NinjaSlept(), at: june).name,
    ];
    for (var i = 1; i < picks.length; i++) {
      expect(picks[i], isNot(picks[i - 1]));
    }
    expect(picks.toSet(), {'suspect', 'doubleTake', 'tap'});
  });

  test('the first start of a new year is always fireworks', () {
    final cast = NinjaCast(random: math.Random(1));
    for (final hour in [0, 9, 15, 23]) {
      for (var i = 0; i < 5; i++) {
        expect(
          cast
              .next(
                const NinjaStarted(first: true),
                at: DateTime(2027, 1, 1, hour),
              )
              .name,
          'fireworks',
        );
      }
    }
    // Not a later start that day.
    expect(
      tally(
        NinjaCast(random: math.Random(1)),
        const NinjaStarted(first: false),
        200,
        DateTime(2027, 1, 1, 15),
      ).keys,
      isNot(contains('fireworks')),
    );
  });

  test(
    'a late start is moonlight about half the time, never twice in four',
    () {
      for (final hour in [23, 0, 4]) {
        final cast = NinjaCast(random: math.Random(hour));
        final picks = [
          for (var i = 0; i < 2000; i++)
            cast
                .next(
                  const NinjaStarted(first: false),
                  at: DateTime(2027, 6, 15, hour),
                )
                .name,
        ];
        final moon = picks.where((p) => p == 'moonlight').length / picks.length;
        // Half the time when it is free to, and it isn't for three after: one
        // in five.
        expect(moon, inInclusiveRange(0.15, 0.25), reason: 'hour $hour');
        for (var i = 1; i < picks.length; i++) {
          if (picks[i] != 'moonlight') continue;
          expect(
            picks.sublist(math.max(0, i - 3), i),
            isNot(contains('moonlight')),
          );
        }
      }
      expect(
        tally(
          NinjaCast(random: math.Random(1)),
          const NinjaStarted(first: false),
          500,
          DateTime(2027, 6, 15, 5),
        ).keys,
        isNot(contains('moonlight')),
      );
    },
  );

  test('sunrise is only for the first start, and only in the morning', () {
    final morning = tally(
      NinjaCast(random: math.Random(2)),
      const NinjaStarted(first: true),
      1000,
      DateTime(2027, 6, 15, 8),
    );
    expect(morning['sunrise']! / 1000, inInclusiveRange(0.15, 0.25));
    expect(
      tally(
        NinjaCast(random: math.Random(2)),
        const NinjaStarted(first: true),
        500,
        DateTime(2027, 6, 15, 12),
      ).keys,
      isNot(contains('sunrise')),
    );
    expect(
      tally(
        NinjaCast(random: math.Random(2)),
        const NinjaStarted(first: false),
        500,
        DateTime(2027, 6, 15, 8),
      ).keys,
      isNot(contains('sunrise')),
    );
  });

  test('quick switches, quick stops and long days have moves of their own', () {
    (int, String) special(NinjaEvent event) {
      final (chance, parts) = NinjaCast.special(
        event,
        month: 6,
        day: 15,
        hour: 14,
      );
      return (chance, [for (final p in parts) p.name].join(', '));
    }

    expect(special(const NinjaSwitched(14.9)), (65, 'dizzy'));
    expect(special(const NinjaSwitched(15)), (0, ''));
    expect(special(const NinjaSwitched(double.infinity)), (0, ''));
    expect(special(const NinjaStopped(9.9)), (65, 'shrug'));
    expect(special(const NinjaStopped(10)), (0, ''));
    expect(special(const NinjaStopped(4 * 3600)), (75, 'exhale, shades'));
    expect(special(const NinjaStopped(4 * 3600 - 1)), (0, ''));
    expect(special(const NinjaNap()), (0, ''));
    expect(special(const NinjaSlept()), (0, ''));
  });

  test('pestered with the menu, it says so once at each count, then not', () {
    final cast = NinjaCast(random: math.Random(4));
    final awake = [
      for (var times = 1; times <= 10; times++)
        cast.next(NinjaMenuOpened(awake: true, times: times), at: june).name,
    ];
    expect(awake.sublist(5, 8), ['stare', 'eyeRoll', 'coldShoulder']);
    final usual = {
      for (final p in NinjaCast.usual(
        const NinjaMenuOpened(awake: true, times: 1),
      ))
        p.name,
    };
    expect([
      ...awake.sublist(0, 5),
      ...awake.sublist(8),
    ], everyElement(isIn(usual)));
    final asleep = [
      for (var times = 1; times <= 8; times++)
        cast.next(NinjaMenuOpened(awake: false, times: times), at: june).name,
    ];
    expect(asleep[5], 'notNow');
    expect(asleep.where((p) => p == 'notNow'), hasLength(1));
  });

  test('on International Ninja Day, anything goes', () {
    final counts = tally(
      NinjaCast(random: math.Random(5)),
      const NinjaStopped(3600),
      10000,
      DateTime(2027, 12, 5, 14),
    );
    final usual = NinjaCast.usual(const NinjaStopped(3600));
    expect(counts.keys.toSet(), {for (final p in usual) p.name});
    // Equal odds among those not just played: about one in seven each.
    for (final count in counts.values) {
      expect(count / 10000, inInclusiveRange(0.07, 0.13));
    }
  });

  test('the clock decides the moment when no time is given', () {
    final cast = NinjaCast(
      random: math.Random(1),
      clock: () => DateTime(2027, 1, 1, 10),
    );
    expect(cast.next(const NinjaStarted(first: true)).name, 'fireworks');
    expect(cast.played, ['fireworks']);
  });

  test('every move has one name, and the cast knows all sixty', () {
    final moves = NinjaCast.everyMove;
    expect(moves, hasLength(60));
    expect(
      moves.keys,
      containsAll(['wake', 'boomerang', 'boat', 'undercover']),
    );
    expect(moves.keys, containsAll(['sunrise', 'moonlight', 'fireworks']));
    expect(moves.keys, contains('hello'));
    for (final move in moves.values) {
      expect(move.duration, lessThanOrEqualTo(2.5));
    }
  });
}
