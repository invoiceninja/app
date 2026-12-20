import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/home_widgets/timer_surface.dart';
import 'package:admin/domain/home_widgets/watch_state.dart';
import 'package:admin/domain/home_widgets/widget_command.dart';
import 'package:admin/domain/home_widgets/widget_snapshot.dart';

/// The watch projection, the starts the phone offered the wrist, and the
/// results it relays back (docs/watch-apps.md). The golden fixtures here are
/// what the Apple Watch and Wear OS apps, and the phone's native relays,
/// decode in their own tests.
void main() {
  // UTC, so the fixture is the same in every time zone.
  final written = DateTime.utc(2026, 10, 14, 11, 30);
  final strings = {
    for (final k in kWatchStringKeys) k: 'T:$k',
    'widget_sign_in': 'Sign in',
  };

  TimerSurface block({bool names = true, bool faceNames = false}) =>
      TimerSurface(
        enabled: true,
        watch: true,
        names: names,
        lockScreenNames: faceNames,
        stillOnItAfter: const Duration(hours: 6),
        day: '2026-10-14',
        todayDone: 3600,
        todayStart: DateTime.utc(2026, 10, 14, 9),
        lastStartDay: '2026-10-14',
        runningCount: 1,
        timers: [
          TimerSurfaceTimer(
            companyId: 'co1',
            taskId: 't1',
            title: names ? 'Homepage hero redesign' : '',
            client: names ? 'Bramble & Oak Coffee' : '',
            project: names ? 'Website' : '',
            runningSince: DateTime.utc(2026, 10, 14, 10),
            workedSoFar: 7800,
            estimate: 10800,
            canStop: true,
            stillOnItAt: DateTime.utc(2026, 10, 14, 16),
          ),
        ],
        recent: [
          TimerSurfaceTask(
            companyId: 'co1',
            taskId: 't4',
            title: names ? 'Service call: 14 Elm St' : '',
            client: names ? "Dev's Electric" : '',
            // Under App Lock this is Resume last task: "stopped 5:40 PM".
            lastWorked: DateTime.utc(2026, 10, 13, 17, 40),
            booking: TimerSurfaceBooking(
              start: DateTime.utc(2026, 10, 14, 11),
              end: DateTime.utc(2026, 10, 14, 13),
            ),
            answers: [
              TimerSurfaceAnswer(
                answer: 'booking',
                startAt: DateTime.utc(2026, 10, 14, 11),
                wristUntil: DateTime.utc(2026, 10, 14, 13),
              ),
              TimerSurfaceAnswer(
                answer: 'now',
                wristUntil: DateTime.utc(2026, 10, 14, 13),
              ),
            ],
          ),
          TimerSurfaceTask(
            companyId: 'co1',
            taskId: 't2',
            title: names ? 'Logo refresh' : '',
            client: names ? 'Lumen Labs' : '',
            quickStartUntil: DateTime.utc(2026, 10, 14, 23),
            wristUntil: DateTime.utc(2026, 10, 15, 23),
            lastWorked: DateTime.utc(2026, 10, 13, 17, 40),
          ),
          TimerSurfaceTask(
            companyId: 'co1',
            taskId: 't3',
            title: names ? 'On-site install' : '',
            lastWorked: DateTime.utc(2026, 10, 12, 15),
          ),
        ],
        // The builder writes none under App Lock.
        pins: [
          if (names) ...[
            TimerSurfacePin(
              companyId: 'co1',
              taskId: 't5',
              pin: 'p5',
              title: 'Daily standup',
              wristUntil: DateTime.utc(2026, 10, 15, 23),
            ),
            const TimerSurfacePin(
              companyId: 'co1',
              taskId: 't6',
              pin: 'p6',
              title: 'Site visit',
            ),
          ],
        ],
      );

  WidgetSnapshot snapshot(TimerSurface timer) => WidgetSnapshot(
    signedIn: true,
    userId: 'u1',
    activeCompanyId: 'co1',
    strings: strings,
    companies: const [
      WidgetCompany(id: 'co1', name: "Dev's Electric", accent: '#2f7dc3'),
      WidgetCompany(id: 'co2', name: 'Globex'),
    ],
    timer: timer,
  );

  final results = [
    WatchCommandResult(
      id: 'cmd-applied',
      kind: 'quickStart',
      outcome: WatchOutcome.applied,
      at: DateTime.utc(2026, 10, 14, 10),
      companyId: 'co1',
      taskId: 't1',
      from: DateTime.utc(2026, 10, 14, 10),
      runningSince: DateTime.utc(2026, 10, 14, 10),
      handledAt: DateTime.utc(2026, 10, 14, 10, 1),
    ),
    WatchCommandResult(
      id: 'cmd-refused',
      kind: 'quickStart',
      outcome: WatchOutcome.refused,
      reason: WatchRefusal.changed,
      at: DateTime.utc(2026, 10, 14, 9, 14),
      companyId: 'co1',
      taskId: 't2',
      from: DateTime.utc(2026, 10, 14, 9, 14),
      handledAt: DateTime.utc(2026, 10, 14, 11, 6),
    ),
  ];

  Map<String, Map<String, Object?>> fixtures() => {
    'v1_watch.json': buildWatchState(
      snapshot: snapshot(block()),
      writtenAt: written,
      results: results,
      unsentTaskKeys: const {},
    ),
    'v1_watch_locked.json': buildWatchState(
      snapshot: snapshot(block(names: false)),
      writtenAt: written,
    ),
    'v1_watch_signed_out.json': buildWatchState(
      snapshot: const WidgetSnapshot.signedOut(),
      writtenAt: written,
    ),
  };

  group(
    'golden fixtures (decoded by the native relays and the watch apps)',
    () {
      for (final name in fixtures().keys) {
        test(name, () {
          final json = fixtures()[name]!;
          final file = File('test/fixtures/home_widgets/$name');
          final text = '${const JsonEncoder.withIndent('  ').convert(json)}\n';
          if (Platform.environment['UPDATE_WIDGET_FIXTURES'] == '1' ||
              !file.existsSync()) {
            file
              ..createSync(recursive: true)
              ..writeAsStringSync(text);
          }
          expect(
            file.readAsStringSync(),
            text,
            reason:
                'The watch projection changed. Regenerate with '
                'UPDATE_WIDGET_FIXTURES=1, then update docs/watch-apps.md and '
                'tell the watch apps.',
          );
          expect(
            utf8.encode(jsonEncode(json)).length,
            lessThan(kWatchStateMaxBytes),
          );
        });
      }
    },
  );

  group('the projection', () {
    test('carries the timer block, the user, names and the words', () {
      final s = buildWatchState(
        snapshot: snapshot(block(faceNames: true)),
        writtenAt: written,
      );
      expect(s['v'], kWatchContractVersion);
      expect(s['signedIn'], isTrue);
      expect(s['userId'], 'u1');
      expect(s['activeCompanyId'], 'co1');
      expect(s['names'], isTrue);
      expect(s['faceNames'], isTrue);
      expect(s['companies'], [
        {'id': 'co1', 'name': "Dev's Electric"},
        {'id': 'co2', 'name': 'Globex'},
      ]);
      final words = s['strings']! as Map;
      expect(words.keys.toSet(), kWatchStringKeys.toSet());
      expect(words, isNot(contains('widget_sign_in')));
      final timer = s['timer']! as Map;
      expect(timer['watch'], isTrue);
      expect((timer['recent']! as List).length, 3);
    });

    test('carries the pins, each with its one-tap start; none under App '
        'Lock, whatever the block holds', () {
      final timer =
          buildWatchState(
                snapshot: snapshot(block()),
                writtenAt: written,
              )['timer']!
              as Map;
      final pins = timer['pins']! as List;
      expect([for (final p in pins) (p as Map)['pin']], ['p5', 'p6']);
      expect(
        (pins.first as Map)['wristUntil'],
        DateTime.utc(2026, 10, 15, 23).millisecondsSinceEpoch,
      );
      expect((pins.first as Map)['title'], 'Daily standup');
      // A pin is known by its name: one that got into a locked block still
      // never reaches the watch.
      final b = block(names: false);
      final locked = TimerSurface(
        enabled: b.enabled,
        watch: b.watch,
        names: false,
        day: b.day,
        timers: b.timers,
        runningCount: b.runningCount,
        recent: b.recent,
        pins: const [
          TimerSurfacePin(
            companyId: 'co1',
            taskId: 't5',
            pin: 'p5',
            title: 'Daily standup',
          ),
        ],
      );
      final lockedTimer =
          buildWatchState(
                snapshot: snapshot(locked),
                writtenAt: written,
              )['timer']!
              as Map;
      expect(lockedTimer.containsKey('pins'), isFalse);
    });

    test('stays under kWatchStateMaxBytes: the pins go first, then the '
        'recent tasks from the end; the running timer stays', () {
      final b = block();
      final huge = TimerSurface(
        enabled: true,
        watch: true,
        names: true,
        day: b.day,
        timers: b.timers,
        runningCount: 1,
        recent: [
          for (var i = 0; i < 5; i++)
            TimerSurfaceTask(
              companyId: 'co1',
              taskId: 'r$i',
              title: 'r$i ${'x' * 12000}',
            ),
        ],
        pins: [
          for (var i = 0; i < 5; i++)
            TimerSurfacePin(
              companyId: 'co1',
              taskId: 'p$i',
              pin: 'p$i',
              title: 'y' * 4000,
            ),
        ],
      );
      final s = buildWatchState(snapshot: snapshot(huge), writtenAt: written);
      expect(utf8.encode(jsonEncode(s)).length, lessThan(kWatchStateMaxBytes));
      final timer = s['timer']! as Map;
      expect(timer.containsKey('pins'), isFalse);
      expect(
        [for (final r in timer['recent']! as List) (r as Map)['taskId']],
        ['r0', 'r1', 'r2'],
      );
      expect((timer['timers']! as List).single, containsPair('taskId', 't1'));
      // A projection that fits keeps everything.
      final fits = buildWatchState(
        snapshot: snapshot(block()),
        writtenAt: written,
      );
      expect(((fits['timer']! as Map)['pins']! as List), hasLength(2));
    });

    test('is measured as it is sent: with a 13-digit writtenAt it is '
        'still under the limit, right at the boundary (review R3)', () {
      WidgetSnapshot sized(int length) {
        final b = block();
        return snapshot(
          TimerSurface(
            enabled: true,
            watch: true,
            names: true,
            day: b.day,
            timers: b.timers,
            runningCount: 1,
            recent: [
              TimerSurfaceTask(
                companyId: 'co1',
                taskId: 'big',
                title: 'x' * length,
              ),
              ...b.recent,
            ],
          ),
        );
      }

      final epoch = DateTime.fromMillisecondsSinceEpoch(0);
      final base = utf8
          .encode(
            jsonEncode(buildWatchState(snapshot: sized(0), writtenAt: epoch)),
          )
          .length;
      final edge = kWatchStateMaxBytes - base;
      for (var length = edge - 80; length <= edge + 20; length++) {
        final s = buildWatchState(snapshot: sized(length), writtenAt: epoch);
        final sent = {...s, 'writtenAt': 1792000000000};
        expect(
          utf8.encode(jsonEncode(sent)).length,
          lessThan(kWatchStateMaxBytes),
          reason: 'title of $length',
        );
      }
    });

    test('trims the companies nothing in it names first, keeping the active '
        'one (review R6)', () {
      final many = WidgetSnapshot(
        signedIn: true,
        userId: 'u1',
        activeCompanyId: 'co1',
        strings: strings,
        companies: [
          const WidgetCompany(id: 'co1', name: "Dev's Electric"),
          for (var i = 0; i < 400; i++)
            WidgetCompany(id: 'c$i', name: 'Company $i ${'z' * 150}'),
        ],
        timer: block(),
      );
      final s = buildWatchState(snapshot: many, writtenAt: written);
      expect(utf8.encode(jsonEncode(s)).length, lessThan(kWatchStateMaxBytes));
      // A list of several never goes below two: both watches read "more
      // than one company" from its length (review round 3, F6).
      expect(
        [for (final c in s['companies']! as List) (c as Map)['id']],
        ['co1', 'c0'],
      );
      expect(((s['timer']! as Map)['pins']! as List), hasLength(2));
      // A company a result names stays too.
      final withResult = buildWatchState(
        snapshot: many,
        writtenAt: written,
        results: [
          WatchCommandResult(
            id: 'cmd-c7',
            kind: 'quickStart',
            outcome: WatchOutcome.applied,
            at: DateTime.utc(2026, 10, 14, 10),
            companyId: 'c7',
            taskId: 't7',
            from: DateTime.utc(2026, 10, 14, 10),
            runningSince: DateTime.utc(2026, 10, 14, 10),
            handledAt: DateTime.utc(2026, 10, 14, 10, 1),
          ),
        ],
      );
      expect(
        [for (final c in withResult['companies']! as List) (c as Map)['id']],
        ['co1', 'c7'],
      );
      // A small account keeps every company (the heading "Starts in …").
      final small = buildWatchState(
        snapshot: snapshot(block()),
        writtenAt: written,
      );
      expect((small['companies']! as List), hasLength(2));
    });

    test('names no figure and no money', () {
      final text = jsonEncode(
        buildWatchState(snapshot: snapshot(block()), writtenAt: written),
      );
      for (final word in ['figures', 'outstanding', 'accent', 'token']) {
        expect(text, isNot(contains(word)), reason: word);
      }
    });

    test('under App Lock: no names, the face too, and one start '
        '(Resume last task)', () {
      final s = buildWatchState(
        snapshot: snapshot(block(names: false, faceNames: true)),
        writtenAt: written,
      );
      expect(s['names'], isFalse);
      expect(s['faceNames'], isFalse);
      final recent = (s['timer']! as Map)['recent']! as List;
      expect(recent, hasLength(1));
      expect((recent.single as Map)['title'], '');
    });

    test('signed out, or with no watch content, says only that', () {
      final out = buildWatchState(
        snapshot: const WidgetSnapshot.signedOut(),
        writtenAt: written,
      );
      expect(out.keys.toSet(), {'v', 'writtenAt', 'signedIn'});
      expect(out['signedIn'], isFalse);
      final off = buildWatchState(
        snapshot: snapshot(const TimerSurface.off()),
        writtenAt: written,
      );
      expect(off.keys.toSet(), {'v', 'writtenAt', 'signedIn', 'userId'});
    });

    test('an applied result is saved once its task has nothing unsent', () {
      Map<Object?, Object?> first(Set<String> unsent) =>
          ((buildWatchState(
                        snapshot: snapshot(block()),
                        writtenAt: written,
                        results: results,
                        unsentTaskKeys: unsent,
                      )['results']!
                      as List)
                  .first
              as Map);
      expect(first({'co1|t1'})['saved'], isFalse);
      expect(first(const {})['saved'], isTrue);
      final refused =
          (buildWatchState(
                        snapshot: snapshot(block()),
                        writtenAt: written,
                        results: results,
                      )['results']!
                      as List)
                  .last
              as Map;
      expect(refused, isNot(contains('saved')));
      expect(refused['reason'], 'changed');
      expect(
        refused['from'],
        DateTime.utc(2026, 10, 14, 9, 14).millisecondsSinceEpoch,
      );
    });
  });

  group('the block for a watch', () {
    test('is filled with the Live Activity off, and still says enabled: '
        'false to older readers', () {
      final j = TimerSurface(
        enabled: false,
        watch: true,
        names: true,
        day: '2026-10-14',
      ).toJson();
      expect(j['enabled'], isFalse);
      expect(j['watch'], isTrue);
      expect(j, contains('timers'));
      expect(const TimerSurface.off().toJson(), {'v': 1, 'enabled': false});
    });
  });

  group('results', () {
    test('round-trip, the newest kept, and go after a day', () {
      final now = DateTime.utc(2026, 10, 14, 12);
      final old = WatchCommandResult(
        id: 'old',
        kind: 'stop',
        outcome: WatchOutcome.applied,
        at: now.subtract(const Duration(days: 2)),
        handledAt: now.subtract(const Duration(days: 2)),
      );
      final stored = parseWatchResults(recordWatchResults([old], results, now));
      expect(stored.map((r) => r.id), ['cmd-refused', 'cmd-applied']);
      expect(stored.first.reason, WatchRefusal.changed);
      expect(stored.last.runningSince, results.first.runningSince);
      final many = parseWatchResults(
        recordWatchResults(const [], [
          for (var i = 0; i < kWatchResultsKept + 5; i++)
            WatchCommandResult(
              id: 'r$i',
              kind: 'stop',
              outcome: WatchOutcome.skipped,
              at: now,
              handledAt: now.subtract(Duration(minutes: i)),
            ),
        ], now),
      );
      expect(many, hasLength(kWatchResultsKept));
      expect(many.first.id, 'r0');
    });

    test('anything unreadable is left out, never thrown', () {
      expect(parseWatchResults(''), isEmpty);
      expect(parseWatchResults('{'), isEmpty);
      expect(parseWatchResults('{"a":1}'), isEmpty);
      expect(
        parseWatchResults(
          '[1, {"id": 2}, {"id":"x","kind":"stop",'
          '"outcome":"applied","at":1e300}]',
        ),
        isEmpty,
      );
    });
  });

  group('offers and the start check', () {
    final now = DateTime.utc(2026, 10, 14, 11, 30);
    final offers = parseWatchOffers(recordWatchOffers(const {}, block(), now));

    WidgetCommand start(
      String taskId, {
      DateTime? at,
      String? answer,
      DateTime? bookedStart,
    }) => WidgetCommand(
      id: 'c',
      kind: WidgetCommandKind.quickStart,
      userId: 'u1',
      companyId: 'co1',
      taskId: taskId,
      at: at ?? now,
      source: kWidgetCommandSourceWatch,
      answer: answer,
      bookedStart: bookedStart,
    );

    test('a plain start the phone offered, tapped in time', () {
      expect(checkWatchStart(start('t2'), offers), isNull);
      expect(
        checkWatchStart(start('t2', at: DateTime.utc(2026, 10, 16)), offers),
        WatchRefusal.expired,
      );
      expect(checkWatchStart(start('t3'), offers), WatchRefusal.missing);
      expect(checkWatchStart(start('t9'), offers), WatchRefusal.missing);
    });

    test('a pin is offered as a plain start until its wristUntil; one '
        'without (running, booked) is not', () {
      expect(checkWatchStart(start('t5'), offers), isNull);
      expect(
        checkWatchStart(start('t5', at: DateTime.utc(2026, 10, 16)), offers),
        WatchRefusal.expired,
      );
      expect(checkWatchStart(start('t6'), offers), WatchRefusal.missing);
    });

    test('a booked answer names its booking, and only an offered one', () {
      final booked = DateTime.utc(2026, 10, 14, 11);
      expect(
        checkWatchStart(
          start('t4', answer: 'booking', bookedStart: booked),
          offers,
        ),
        isNull,
      );
      expect(
        checkWatchStart(
          start('t4', answer: 'now', bookedStart: booked),
          offers,
        ),
        isNull,
      );
      // The milliseconds the watch's own clock adds don't matter.
      expect(
        checkWatchStart(
          start(
            't4',
            answer: 'now',
            bookedStart: booked.add(const Duration(milliseconds: 600)),
          ),
          offers,
        ),
        isNull,
      );
      expect(
        checkWatchStart(
          start(
            't4',
            answer: 'now',
            bookedStart: DateTime.utc(2026, 10, 14, 9),
          ),
          offers,
        ),
        WatchRefusal.booking,
      );
      expect(checkWatchStart(start('t4'), offers), WatchRefusal.missing);
      expect(
        checkWatchStart(
          start('t2', answer: 'now', bookedStart: booked),
          offers,
        ),
        WatchRefusal.booking,
      );
    });

    test('an offer outlives the snapshot that made it, then goes', () {
      final later = recordWatchOffers(
        offers,
        const TimerSurface(enabled: true, watch: true),
        now.add(const Duration(hours: 2)),
      );
      expect(
        checkWatchStart(start('t2'), parseWatchOffers(later)),
        isNull,
        reason: 'tapped on the older snapshot, applied after a newer one',
      );
      final gone = recordWatchOffers(
        parseWatchOffers(later),
        const TimerSurface(enabled: true, watch: true),
        DateTime.utc(
          2026,
          10,
          15,
          23,
        ).add(kWatchOfferKeep).add(const Duration(minutes: 1)),
      );
      expect(parseWatchOffers(gone), isNot(contains(start('t2').taskId)));
      expect(checkWatchStart(start('t2'), parseWatchOffers(gone)), isNotNull);
    });

    test('a later offer of the same start keeps the later wristUntil', () {
      final longer = TimerSurface(
        enabled: true,
        watch: true,
        recent: [
          TimerSurfaceTask(
            companyId: 'co1',
            taskId: 't2',
            wristUntil: DateTime.utc(2026, 10, 16, 5),
          ),
        ],
      );
      final merged = parseWatchOffers(recordWatchOffers(offers, longer, now));
      expect(
        checkWatchStart(start('t2', at: DateTime.utc(2026, 10, 16, 1)), merged),
        isNull,
      );
    });

    test('unreadable offers are none', () {
      expect(parseWatchOffers('nope'), isEmpty);
      expect(parseWatchOffers('[{"companyId":1}]'), isEmpty);
    });
  });
}
