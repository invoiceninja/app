import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/menu_bar/ninja/ninja_icon_renderer.dart';
import 'package:admin/app/menu_bar/tray_bridge.dart';
import 'package:admin/app/menu_bar/tray_host.dart';
import 'package:admin/app/menu_bar/tray_ninja.dart';
import 'package:admin/domain/menu_bar/tray_menu.dart';

/// The Windows taskbar timer, from the state `buildMenuBarState` makes to what
/// the icon and its menu say, and back to what is chosen.

const _channel = MethodChannel('test/tray');
final _noon = DateTime.utc(2026, 12, 8, 12);

int _ms(DateTime at) => at.millisecondsSinceEpoch;

Map<String, Object?> _timer(
  String id, {
  DateTime? since,
  bool canStop = true,
  bool editing = false,
}) => {
  'id': id,
  'title': 'Task $id',
  'subtitle': 'Acme',
  'since': _ms(since ?? _noon.subtract(const Duration(minutes: 90))),
  'canStop': canStop,
  'editing': editing,
};

Map<String, Object?> _state({
  List<Map<String, Object?>> timers = const [],
  List<Map<String, Object?>> recents = const [],
  List<Map<String, Object?>> pins = const [],
  List<Map<String, Object?>> totals = const [],
  bool locked = false,
}) => {
  'visible': true,
  'companyId': 'co',
  'locked': locked,
  'rtl': false,
  'military': true,
  'locale': 'en',
  'canCreate': !locked,
  'timers': timers,
  'recents': recents,
  'pins': pins,
  'due': null,
  'totals': totals,
  'totalChoices': [
    {'id': 'today', 'title': 'Today', 'on': true},
  ],
  'compare': false,
  'canCompare': false,
  'strings': {
    for (final key in [
      'stop',
      'stopAll',
      'keepAllTime',
      'openToStop',
      'view',
      'switchTo',
      'startAnother',
      'pinned',
      'recent',
      'showTotals',
      'compare',
      'newTask',
      'question',
      'counting',
      'open',
      'settings',
      'unlock',
      'quit',
      'quitKeepRunning',
      'trayHint',
    ])
      key: key,
    'resume': 'resume {task}',
    'stops': 'stops {task}',
    'stopWhenComputerSlept': 'stop at {time}',
  },
};

class _KeepingHost implements TrayHost {
  final List<String> sent = [];
  Object? label;

  @override
  bool get keeps => true;

  @override
  void listen(
    Future<Object?> Function(String method, Object? arguments)? onCall,
  ) {}

  @override
  Future<void> send(String method, [Object? arguments]) async {
    sent.add(method);
    if (method == 'tray') label = (arguments! as Map)['label'];
  }

  @override
  Future<TrayIconSpec?> iconSpec() async => null;

  @override
  Future<void> icon(List<NinjaFrame> images) async {}
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late TrayBridge bridge;
  late List<MethodCall> sent;
  late List<(String, Map<String, Object?>)> chosen;
  late DateTime now;
  late String? answer;
  late List<String> notes;
  late String? started;
  late Set<bool> hinted;

  setUp(() {
    sent = [];
    chosen = [];
    now = _noon;
    answer = 'Named';
    notes = [];
    started = null;
    hinted = {};
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
      call,
    ) async {
      sent.add(call);
      return null;
    });
    bridge = TrayBridge(
      host: ChannelTrayHost(_channel),
      now: () => now,
      ask: ({required question, note = ''}) async {
        notes.add(note);
        return answer;
      },
      hintShown: ({required recording}) => hinted.contains(recording),
      setHintShown: ({required recording}) async => hinted.add(recording),
    );
  });

  tearDown(() {
    bridge.listen(null);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
  });

  void listen() => bridge.listen((method, args) async {
    chosen.add((method, args));
    return method == 'beginTask' ? started : null;
  });

  /// A call from the Windows side.
  Future<Object?> from(String method, [Object? arguments]) async {
    Object? reply;
    await binding.defaultBinaryMessenger.handlePlatformMessage(
      _channel.name,
      _channel.codec.encodeMethodCall(MethodCall(method, arguments)),
      (data) =>
          reply = data == null ? null : _channel.codec.decodeEnvelope(data),
    );
    return reply;
  }

  Future<List<Map<Object?, Object?>>> menu() async =>
      (await from('menu') as List).cast<Map<Object?, Object?>>();

  Future<List<Object?>> titles() async => [
    for (final row in await menu())
      row['separator'] == true ? '-' : row['title'],
  ];

  Future<void> choose(String title) async {
    final row = (await menu()).firstWhere((r) => r['title'] == title);
    await from('chosen', row['key']);
  }

  Map<Object?, Object?> icon() =>
      sent.lastWhere((c) => c.method == 'tray').arguments as Map;

  List<(String, Map<String, Object?>)> choices() => [
    for (final c in chosen)
      if (c.$1 != 'refresh') c,
  ];

  test('the icon: asleep, awake, and the time when hovered', () async {
    listen();
    await bridge.update(_state());
    expect(icon(), containsPair('mood', 'asleep'));
    expect(icon(), containsPair('keepsRunning', false));
    expect(icon(), containsPair('tip', 'Invoice Ninja'));

    await bridge.update(_state(timers: [_timer('a')]));
    expect(icon(), containsPair('mood', 'awake'));
    expect(icon(), containsPair('keepsRunning', true));
    expect(icon(), containsPair('tip', '1:30 · Task a'));

    now = now.add(const Duration(minutes: 1));
    bridge.tick();
    expect(icon(), containsPair('tip', '1:31 · Task a'));

    await bridge.update(const {'visible': false});
    expect(icon(), containsPair('visible', false));
    expect(await menu(), isEmpty);
  });

  test('a desktop that keeps the menu is told as its times change', () async {
    final host = _KeepingHost();
    bridge = TrayBridge(
      host: host,
      now: () => now,
      ask: ({required question, note = ''}) async => null,
      hintShown: ({required recording}) => true,
      setHintShown: ({required recording}) async {},
    );
    listen();
    await bridge.update(_state(timers: [_timer('a')]));
    expect(host.sent, ['tray', 'menuChanged']);
    expect(host.label, '1:30:00');

    now = now.add(const Duration(seconds: 1));
    bridge.tick();
    await pumpEventQueue();
    expect(host.sent.skip(2), ['tray'], reason: 'only the clock');
    expect(host.label, '1:30:01');

    now = now.add(const Duration(seconds: 59));
    bridge.tick();
    await pumpEventQueue();
    expect(host.sent.skip(3), ['tray', 'menuChanged']);
  });

  group('Automatic timesheets', () {
    Map<String, Object?> recording({
      bool paused = false,
      bool review = false,
    }) => {
      'paused': paused,
      'review': review,
      'strings': {
        for (final key in [
          'header',
          'pause15',
          'pause60',
          'pauseTomorrow',
          'resume',
        ])
          key: key,
        'status': paused ? 'Paused' : 'Recording',
        if (!review) 'reviewToday': 'Review today',
        'quit': 'quit and stop recording',
        'trayHint': 'still recording',
      },
    };

    test('records with no timer: the menu, the tip, and a close that only '
        'hides', () async {
      listen();
      await bridge.update({..._state(), 'recording': recording()});
      expect(icon(), containsPair('tip', 'Invoice Ninja · Recording'));
      expect(icon(), containsPair('mood', 'asleep'));
      expect(icon(), containsPair('keepsRunning', true));
      final t = await titles();
      expect(t.take(7), [
        'header',
        'Recording',
        'pause15',
        'pause60',
        'pauseTomorrow',
        'Review today',
        '-',
      ]);
      expect(t.last, 'quit and stop recording');
      expect((await menu())[1]['key'], '', reason: 'it only says so');

      await from('closed');
      expect(sent.last.arguments, 'still recording');
      final told = sent.length;
      await from('closed');
      expect(sent, hasLength(told), reason: 'once');

      // Told of the timer's before, one is told of this too.
      hinted = {false};
      await bridge.update({
        ..._state(timers: [_timer('a')]),
        'recording': recording(paused: true),
      });
      await from('closed');
      expect(sent.last.arguments, 'still recording');

      await bridge.update(_state());
      expect(icon(), containsPair('keepsRunning', false));
      expect(await titles(), isNot(contains('header')));
    });

    test('a pause says for how long; Resume and Review go back', () async {
      listen();
      await bridge.update({..._state(), 'recording': recording()});
      await choose('pause60');
      expect(choices().last.$1, 'recordingPause');
      expect(choices().last.$2, {'minutes': 60});
      await choose('Review today');
      expect(choices().last.$1, 'recordingReview');
      expect(sent.map((c) => c.method), contains('showWindow'));

      sent.clear();
      await bridge.update({..._state(), 'recording': recording(paused: true)});
      expect(await titles(), isNot(contains('pause15')));
      await choose('resume');
      expect(choices().last.$1, 'recordingResume');
      expect(sent.map((c) => c.method), isNot(contains('showWindow')));

      // Paused for review, it opens the day to review.
      await bridge.update({
        ..._state(),
        'recording': recording(paused: true, review: true),
      });
      await choose('resume');
      expect(sent.map((c) => c.method), contains('showWindow'));
    });

    test('it is on the locked menu, and on one with no company', () async {
      listen();
      await bridge.update({..._state(locked: true), 'recording': recording()});
      expect(await titles(), containsAllInOrder(['Recording', 'unlock']));

      await bridge.update({
        'visible': true,
        'companyId': '',
        'locked': false,
        'recording': recording(),
        'strings': {'open': 'open', 'quit': 'quit'},
      });
      expect((await titles()).skip(6), [
        '-',
        'open',
        '-',
        'quit and stop recording',
      ]);
    });
  });

  test('the same choice has the same key each time', () async {
    listen();
    await bridge.update(_state(timers: [_timer('a')]));
    Future<Object?> stop() async =>
        (await menu()).firstWhere((r) => r['title'] == 'stop')['key'];
    final key = await stop();
    now = now.add(const Duration(minutes: 5));
    expect(await stop(), key);

    // The menu that said Stop is still on screen.
    await bridge.update(_state());
    await menu();
    await from('chosen', key);
    expect(choices().single.$1, 'stop');
  });

  test('nothing is sent while nothing changes', () async {
    listen();
    await bridge.update(_state(timers: [_timer('a')]));
    final before = sent.length;
    bridge.tick();
    await bridge.update(_state(timers: [_timer('a')]));
    expect(sent, hasLength(before));
  });

  test('one timer: stop it, or switch from it', () async {
    listen();
    await bridge.update(
      _state(
        timers: [_timer('a')],
        recents: [
          {'id': 'b', 'title': 'Task b'},
        ],
      ),
    );
    expect(await titles(), [
      'Task a',
      'Acme',
      'stop',
      'view',
      '-',
      'switchTo',
      'newTask…',
      'Task b',
      '-',
      'showTotals',
      '-',
      'open',
      'settings…',
      '-',
      'quitKeepRunning',
    ]);
    expect((await menu()).first['time'], '1:30');
    expect((await menu()).first['key'], '', reason: 'not a choice');

    final since = _timer('a')['since'];
    await choose('stop');
    expect(choices().last.$1, 'stop');
    expect(choices().last.$2, {'id': 'a', 'companyId': 'co', 'since': since});

    await choose('Task b');
    expect(choices().last.$1, 'start');
    expect(choices().last.$2, {
      'id': 'b',
      'companyId': 'co',
      'stopId': 'a',
      'since': since,
    });
    expect(chosen.last.$1, 'refresh');
  });

  test('a pinned timer starts its task with the pin', () async {
    listen();
    await bridge.update(
      _state(
        timers: [_timer('a')],
        pins: [
          {'id': 'p', 'pin': 'pin1', 'title': 'Standup'},
        ],
        recents: [
          {'id': 'b', 'title': 'Task b'},
        ],
      ),
    );
    final t = await titles();
    expect(t.sublist(t.indexOf('pinned'), t.indexOf('pinned') + 2), [
      'pinned',
      'Standup',
    ]);
    expect(t.indexOf('pinned'), lessThan(t.indexOf('switchTo')));
    await choose('Standup');
    expect(choices().last.$1, 'start');
    expect(choices().last.$2, {
      'id': 'p',
      'companyId': 'co',
      'stopId': 'a',
      'since': _timer('a')['since'],
      'pin': 'pin1',
    });
  });

  test('Resume shows the global shortcut as its accelerator', () async {
    listen();
    await bridge.update({
      ..._state(
        recents: [
          {'id': 'b', 'title': 'Task b'},
        ],
      ),
      'resumeShortcut': 'ctrl+alt+shift+T',
    });
    final resume = (await menu()).firstWhere(
      (r) => '${r['title']}'.startsWith('resume'),
    );
    expect(resume['title'], 'resume Task b');
    expect(resume['time'], 'Ctrl+Alt+Shift+T');
  });

  test('several timers: each its own, and all at once', () async {
    listen();
    await bridge.update(
      _state(timers: [_timer('a'), _timer('b', canStop: false), _timer('c')]),
    );
    final rows = await menu();
    expect(
      [for (final r in rows[0]['rows']! as List) (r as Map)['title']],
      ['stop', 'view'],
    );
    expect(
      [for (final r in rows[1]['rows']! as List) (r as Map)['title']],
      ['view'],
    );
    expect(icon()['tip'], startsWith('1:30 +2'));
    await choose('stopAll (2)');
    expect(choices().single.$1, 'stopAll');
  });

  test('a task open in its editor is stopped there', () async {
    listen();
    await bridge.update(_state(timers: [_timer('a', editing: true)]));
    expect(await titles(), isNot(contains('stop')));
    await choose('openToStop');
    expect(sent.last.method, 'showWindow');
    expect(choices(), isEmpty);
  });

  test('locked, the icon and its menu name nothing', () async {
    listen();
    await bridge.update(_state(timers: [_timer('a')], locked: true));
    expect(icon()['tip'], '1:30');
    expect(await titles(), ['stop', '-', 'unlock', '-', 'quitKeepRunning']);
  });

  test('a new task is named in the app', () async {
    listen();
    await bridge.update(_state(timers: [_timer('a')]));
    await choose('newTask…');
    expect(notes.single, 'stops Task a');
    expect(choices().last.$1, 'newTask');
    expect(choices().last.$2, containsPair('name', 'Named'));
    expect(choices().last.$2, containsPair('stopId', 'a'));
  });

  test('cancelled, no task is made', () async {
    listen();
    answer = null;
    await bridge.update(_state());
    await choose('newTask…');
    expect(choices().map((c) => c.$1), ['beginTask']);
  });

  test('one that started itself is only named', () async {
    listen();
    started = 'tmp_1';
    await bridge.update(_state());
    await choose('newTask…');
    expect(notes.single, 'counting');
    expect(choices().last.$1, 'nameTask');
    expect(choices().last.$2, containsPair('id', 'tmp_1'));
  });

  test('Quit quits, and View comes forward first', () async {
    listen();
    await bridge.update(_state(timers: [_timer('a')]));
    await choose('view');
    expect(sent.last.method, 'showWindow');
    expect(choices().single.$1, 'view');
    await choose('quitKeepRunning');
    expect(sent.last.method, 'quit');
  });

  test('closing the window is explained once', () async {
    listen();
    await bridge.update(_state(timers: [_timer('a')]));
    await from('closed');
    expect(sent.last.method, 'notify');
    expect(sent.last.arguments, 'trayHint');
    final before = sent.length;
    await from('closed');
    expect(sent, hasLength(before));
  });

  group('the computer slept', () {
    test('its clock stood still: stop when it did, or keep it all', () async {
      listen();
      await bridge.update(_state(timers: [_timer('a')]));
      final slept = now;
      now = now.add(const Duration(hours: 9));
      bridge.tick();
      expect(icon(), containsPair('mood', 'wary'));
      final row = (await menu()).firstWhere(
        (r) => '${r['title']}'.startsWith('stop at'),
      );
      await from('chosen', row['key']);
      expect(choices().single.$2, containsPair('at', _ms(slept)));

      await choose('keepAllTime');
      expect(icon(), containsPair('mood', 'awake'));
    });

    test('so did its screen', () async {
      listen();
      await bridge.update(_state(timers: [_timer('a')]));
      await from('display', false);
      now = now.add(const Duration(minutes: 29));
      await from('display', true);
      expect(icon(), containsPair('mood', 'awake'));

      now = now.add(const Duration(hours: 1));
      await from('display', false);
      now = now.add(const Duration(minutes: 31));
      await from('display', true);
      expect(icon(), containsPair('mood', 'wary'));
    });

    test('a brief wake in the night is still one sleep', () async {
      listen();
      await bridge.update(_state(timers: [_timer('a')]));
      final slept = now;
      await from('display', false);
      now = now.add(const Duration(hours: 4));
      await from('display', true);
      now = now.add(const Duration(minutes: 2));
      await from('display', false);
      now = now.add(const Duration(hours: 4));
      await from('display', true);
      final row = (await menu()).firstWhere(
        (r) => '${r['title']}'.startsWith('stop at'),
      );
      await from('chosen', row['key']);
      expect(choices().single.$2, containsPair('at', _ms(slept)));
    });

    Future<Object?> offer() async {
      final row = (await menu()).firstWhere(
        (r) => '${r['title']}'.startsWith('stop at'),
      );
      await from('chosen', row['key']);
      return choices().last.$2['at'];
    }

    for (final screenFirst in [true, false]) {
      test('from when the screen went off, not hours later '
          '(${screenFirst ? 'screen' : 'clock'} first)', () async {
        listen();
        await bridge.update(_state(timers: [_timer('a')]));
        final off = now;
        await from('display', false);
        now = now.add(const Duration(hours: 3));
        bridge.tick();
        // Asleep; woken for an update with the screen still off; asleep again.
        now = now.add(const Duration(hours: 6));
        bridge.tick();
        now = now.add(const Duration(minutes: 15));
        bridge.tick();
        expect(icon(), containsPair('mood', 'awake'));
        now = now.add(const Duration(hours: 4));
        if (screenFirst) {
          await from('display', true);
          bridge.tick();
        } else {
          bridge.tick();
          await from('display', true);
        }
        expect(await offer(), _ms(off));
      });
    }

    test('one that says its screen went off only once it has woken', () async {
      listen();
      await bridge.update(_state(timers: [_timer('a')]));
      final slept = now;
      now = now.add(const Duration(hours: 9));
      await from('display', false);
      bridge.tick();
      await from('display', true);
      expect(await offer(), _ms(slept));
    });

    test('a task left open in its editor is offered once it closes', () async {
      listen();
      await bridge.update(_state(timers: [_timer('a', editing: true)]));
      final slept = now;
      now = now.add(const Duration(hours: 9));
      bridge.tick();
      await bridge.update(_state(timers: [_timer('a')]));
      expect(await offer(), _ms(slept));
    });

    test('nothing is fetched for someone with no icon', () async {
      listen();
      await bridge.update(const {'visible': false});
      await from('display', false);
      now = now.add(const Duration(hours: 9));
      await from('display', true);
      expect(chosen, isEmpty);
    });

    test('a timer started since is left alone', () async {
      listen();
      await bridge.update(_state(timers: [_timer('a')]));
      now = now.add(const Duration(hours: 9));
      bridge.tick();
      await bridge.update(_state(timers: [_timer('b', since: now)]));
      expect(icon(), containsPair('mood', 'awake'));
    });

    test('locked, every timer left on is offered', () async {
      listen();
      await bridge.update(
        _state(timers: [_timer('a'), _timer('b')], locked: true),
      );
      now = now.add(const Duration(hours: 9));
      bridge.tick();
      final row = (await menu()).firstWhere(
        (r) => '${r['title']}'.startsWith('stop at'),
      );
      await from('chosen', row['key']);
      expect(choices().map((c) => c.$2['id']).toSet(), {'a', 'b'});
    });
  });

  group('the totals', () {
    final midnight = DateTime.utc(2026, 12, 8);
    Map<String, Object?> today({int? seconds, List<int>? earlier}) => {
      'label': 'Today',
      'start': _ms(midnight),
      'end': _ms(midnight.add(const Duration(days: 1))),
      'ended': false,
      'seconds': seconds,
      'earlierLabel': earlier == null ? null : 'A week ago',
      'earlier': earlier,
    };

    String time(TrayState state, DateTime at, String label) =>
        state.menu(now: at).firstWhere((r) => r.title == label).time;

    test('count what is running, and start again at midnight', () {
      final state = TrayState(
        _state(timers: [_timer('a')], totals: [today(seconds: 3600)]),
      );
      expect(time(state, _noon, 'Today'), '2:30');
      expect(
        time(
          state,
          midnight.add(const Duration(hours: 24, minutes: 5)),
          'Today',
        ),
        '0:05',
      );
    });

    test('one not known is a dash, never a zero', () {
      final state = TrayState(_state(totals: [today()]));
      expect(time(state, _noon, 'Today'), '—');
    });

    test('the earlier one counts up to this point in it', () {
      final state = TrayState(
        _state(
          totals: [
            today(
              seconds: 0,
              earlier: [
                _ms(_noon.subtract(const Duration(hours: 1))),
                _ms(_noon.add(const Duration(hours: 1))),
              ],
            ),
          ],
        ),
      );
      expect(time(state, _noon, 'A week ago'), '1:00');
    });
  });
}
