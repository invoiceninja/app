import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/home_widgets/widget_command.dart';

/// The queued-command format, as the watch extends it (docs/watch-apps.md):
/// every shape the watch sends parses, and anything malformed, old, unknown or
/// nested parses to null — never a throw, since native code writes these.
void main() {
  DateTime ms(int v) => DateTime.fromMillisecondsSinceEpoch(v, isUtc: true);
  const at = 1791977000000;
  Map<String, Object?> base(
    String kind, [
    Map<String, Object?> more = const {},
  ]) => {'v': 1, 'id': 'c1', 'kind': kind, 'userId': 'u1', 'at': at, ...more};
  const timer = {
    'companyId': 'co1',
    'taskId': 't1',
    'runningSince': 1791972000000,
  };

  test('a pinned timer\'s launcher shortcut start says where it came from', () {
    final c = WidgetCommand.tryParse(
      base('start', {
        'companyId': 'co1',
        'taskId': 't1',
        'pin': 'p1',
        'source': 'shortcut',
      }),
    )!;
    expect(c.kind, WidgetCommandKind.start);
    expect(c.pin, 'p1');
    expect(c.fromShortcut, isTrue);
    expect(c.fromIntent, isFalse);
    expect(
      WidgetCommand.tryParse(
        base('start', {'companyId': 'co1', 'taskId': 't1', 'pin': 'p1'}),
      )!.fromShortcut,
      isFalse,
    );
  });

  test('a Resume from the Quick Settings tile', () {
    final c = WidgetCommand.tryParse(
      base('quickStart', {
        'companyId': 'co1',
        'taskId': 't1',
        'source': kWidgetCommandSourceTile,
      }),
    )!;
    expect(c.kind, WidgetCommandKind.quickStart);
    expect(c.fromTile, isTrue);
    expect(c.fromIntent, isFalse);
    expect(c.fromWatch, isFalse);
    expect(c.toJson()['source'], 'tile');
  });

  test('a stop at an earlier time', () {
    final c = WidgetCommand.tryParse(
      base('stop', {...timer, 'stopAt': at - 60000, 'source': 'watch'}),
    )!;
    expect(c.kind, WidgetCommandKind.stop);
    expect(c.stopAt, ms(at - 60000));
    expect(c.fromWatch, isTrue);
  });

  // Clamped, never dropped (review fix 5): a relay clamps a tap from a watch
  // clock ahead of the phone's, and a stopAt then lands after it.
  test('"Stopped at…" and "Switched at…" never look ahead of the tap', () {
    expect(
      WidgetCommand.tryParse(
        base('stop', {...timer, 'stopAt': at + 40000}),
      )!.stopAt,
      ms(at),
    );
    expect(
      WidgetCommand.tryParse(
        base('switch', {
          'from': timer,
          'to': {'companyId': 'co1', 'taskId': 't2'},
          'switchAt': at + 1,
        }),
      )!.startsAt,
      ms(at),
    );
  });

  test("a watch's command it can't read is still an answerable one", () {
    final raw = base('stop', {'source': 'watch'});
    expect(WidgetCommand.tryParse(raw), isNull);
    final c = WidgetCommand.read(raw, 'c1.json')!;
    expect(c.kind, WidgetCommandKind.unreadable);
    expect(c.id, 'c1');
    expect(c.sentKind, 'stop');
    expect(c.fromWatch, isTrue);
    expect(WidgetCommand.read({'v': 1, 'source': 'watch'}, 'x.json'), isNull);
    expect(
      WidgetCommand.read(base('stop'), 'c1.json'),
      isNull,
      reason: "not the watch's: dropped as before",
    );
    expect(
      WidgetCommand.tryParse({...base('stop', timer), 'kind': ''}),
      isNull,
      reason: 'the internal kind is never on the wire',
    );
  });

  test('a booked answer names its booking, and is one of two', () {
    final c = WidgetCommand.tryParse(
      base('quickStart', {
        'companyId': 'co1',
        'taskId': 't4',
        'answer': 'booking',
        'bookedStart': 1791975600000,
      }),
    )!;
    expect(c.answer, 'booking');
    expect(c.bookedStart, ms(1791975600000));
    expect(
      WidgetCommand.tryParse(
        base('quickStart', {
          'companyId': 'co1',
          'taskId': 't4',
          'answer': 'now',
        }),
      ),
      isNull,
      reason: 'no booking named',
    );
    expect(
      WidgetCommand.tryParse(
        base('quickStart', {
          'companyId': 'co1',
          'taskId': 't4',
          'answer': 'later',
          'bookedStart': 1,
        }),
      ),
      isNull,
    );
  });

  test('a switch: the start in `to`, the stop in `from`, and back', () {
    final c = WidgetCommand.tryParse(
      base('switch', {
        'source': 'watch',
        'from': timer,
        'to': {
          'companyId': 'co1',
          'taskId': 't4',
          'answer': 'now',
          'bookedStart': 1791975600000,
        },
        'switchAt': at - 1000,
      }),
    )!;
    expect(c.kind, WidgetCommandKind.switchTo);
    expect(c.taskId, 't4');
    expect(c.from?.taskId, 't1');
    expect(c.from?.runningSince, ms(1791972000000));
    expect(c.startsAt, ms(at - 1000));
    expect(c.answer, 'now');
    final again = WidgetCommand.tryParse(c.toJson())!;
    expect(again.toJson(), c.toJson());
    expect(
      WidgetCommand.tryParse(
        base('switch', {
          'to': {'companyId': 'co1', 'taskId': 't2'},
        }),
      ),
      isNull,
      reason: 'no from',
    );
  });

  test('a cancelStart, with the booking it puts back', () {
    final c = WidgetCommand.tryParse(
      base('cancelStart', {
        ...timer,
        'bookedStart': 1791975600000,
        'bookedEnd': 1791982800000,
      }),
    )!;
    expect(c.kind, WidgetCommandKind.cancelStart);
    expect(c.bookedEnd, ms(1791982800000));
    expect(
      WidgetCommand.tryParse(
        base('cancelStart', {'companyId': 'co1', 'taskId': 't1'}),
      ),
      isNull,
      reason: 'no session named',
    );
  });

  test('a batch: its members are its user\'s, from its source, in order', () {
    final c = WidgetCommand.tryParse(
      base('batch', {
        'source': 'watch',
        'commands': [
          {'id': 'm1', 'kind': 'cancelStart', ...timer, 'at': at},
          {
            'id': 'm2',
            'kind': 'quickStart',
            'companyId': 'co1',
            'taskId': 't3',
            'at': at - 8000,
            // A member can't speak for another user.
            'userId': 'u2',
          },
        ],
      }),
    )!;
    expect(c.commands.map((m) => m.id), ['m1', 'm2']);
    expect(c.commands.every((m) => m.userId == 'u1' && m.fromWatch), isTrue);
    final again = WidgetCommand.tryParse(c.toJson())!;
    expect(again.toJson(), c.toJson());
  });

  test('a start names its pin; other kinds carry none', () {
    final pinned = {'companyId': 'co1', 'taskId': 't1', 'pin': 'p1'};
    for (final kind in ['start', 'quickStart']) {
      final c = WidgetCommand.tryParse(base(kind, pinned))!;
      expect(c.pin, 'p1');
      expect(WidgetCommand.tryParse(c.toJson())!.pin, 'p1');
    }
    final plain = WidgetCommand.tryParse(
      base('quickStart', {'companyId': 'co1', 'taskId': 't1'}),
    )!;
    expect(plain.pin, isEmpty);
    expect(plain.toJson().containsKey('pin'), isFalse);
    // Not a string: read as no pin, never a refusal of the start.
    expect(
      WidgetCommand.tryParse(base('quickStart', {...pinned, 'pin': 7}))!.pin,
      isEmpty,
    );
    final stop = WidgetCommand.tryParse(base('stop', {...timer, 'pin': 'p1'}))!;
    expect(stop.pin, isEmpty);
    expect(stop.toJson().containsKey('pin'), isFalse);
  });

  test('nothing unreadable throws', () {
    for (final raw in <Object?>[
      null,
      1,
      'x',
      <Object?>[],
      {'v': 1},
      base('stop', {...timer, 'at': double.nan}),
      base('stop', {...timer, 'at': 1e300}),
      base('stop', {...timer, 'runningSince': 'x'}),
      base('batch', {'commands': 'x'}),
      base('batch', {
        'commands': [1, 2],
      }),
      base('switch', {'from': 'x', 'to': 'y'}),
    ]) {
      expect(WidgetCommand.tryParse(raw), isNull, reason: '$raw');
    }
  });

  // The relay's envelope check and this parser agree on the cases they share
  // (the fixture is also run by the Swift and Kotlin relay tests).
  test('the relay cases: whatever the relay queues, the app can read', () {
    final cases =
        jsonDecode(
              File(
                'test/fixtures/home_widgets/watch_relay_cases.json',
              ).readAsStringSync(),
            )
            as Map<String, Object?>;
    for (final c in (cases['cases']! as List).cast<Map<String, Object?>>()) {
      final payload = c['payload'];
      if (payload is! Map) continue;
      final expected = c['expect'];
      final parsed = WidgetCommand.tryParse({...payload, 'source': 'watch'});
      if (expected == 'queued' || expected == 'duplicate') {
        expect(parsed, isNotNull, reason: c['name'] as String);
      } else if (expected == 'version' ||
          expected == 'unknownKind' ||
          (expected == 'malformed' &&
              c['name'] != 'an id that could name a path')) {
        expect(parsed, isNull, reason: c['name'] as String);
      }
    }
  });
}
