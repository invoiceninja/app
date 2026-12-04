import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/assistant/assistant_api.dart';
import 'package:admin/data/services/assistant/assistant_turn_stream.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';

/// Short real timings: the reader's own timers drive these tests.
const _timings = AssistantTurnTimings(
  firstMessage: Duration(milliseconds: 60),
  silence: Duration(milliseconds: 120),
  pollEvery: Duration(milliseconds: 20),
  deadline: Duration(seconds: 3),
);

AssistantTurnMessage _msg(
  int seq, {
  String turn = 't1',
  List<String> events = const [],
  bool done = false,
  String? status,
  String? errorType,
  Duration? retryAfter,
  bool overflow = false,
}) => AssistantTurnMessage(
  turnId: turn,
  seq: seq,
  events: [for (final e in events) (event: e, data: '{"n":"$e"}')],
  done: done,
  status: status ?? (done ? 'completed' : null),
  errorType: errorType,
  retryAfter: retryAfter,
  overflow: overflow,
);

/// A turn over a fake socket and a scripted fetch.
class _Turn {
  _Turn({
    bool socket = true,
    bool live = true,
    this.timings = _timings,
    List<AssistantTurnMessage> early = const [],
  }) : _socket = socket
           ? StreamController<AssistantTurnMessage>.broadcast(sync: true)
           : null {
    final inbox = _socket == null ? null : AssistantTurnInbox(_socket.stream);
    early.forEach(push);
    stream = AssistantTurnStream(
      turnId: 't1',
      fetch: (after) async {
        // A turn without a socket fetches from its constructor: let the test
        // script [onFetch] first.
        await Future<void>.value();
        afters.add(after);
        return onFetch(after);
      },
      stop: () async => stops++,
      inbox: inbox,
      socketLive: socket && live,
      timings: timings,
    );
  }

  final StreamController<AssistantTurnMessage>? _socket;
  final AssistantTurnTimings timings;
  late final AssistantTurnStream stream;

  final afters = <int>[];
  var stops = 0;

  /// What the fetch answers for `after`; by default, nothing yet.
  FutureOr<AssistantTurnPage> Function(int after) onFetch = (_) =>
      const AssistantTurnPage(messages: [], done: false);

  void push(AssistantTurnMessage m) => _socket!.add(m);

  /// Every event name handed on, then how the stream ended.
  Future<(List<String?>, Object?)> read() async {
    final names = <String?>[];
    Object? error;
    try {
      await for (final e in stream.events) {
        names.add(e.event);
      }
    } catch (e) {
      error = e;
    }
    return (names, error);
  }
}

Future<void> _wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  test('over the socket alone: in order, nothing fetched', () async {
    final t = _Turn();
    final read = t.read();
    t.push(_msg(1, events: ['message_start', 'content_block_start']));
    t.push(_msg(2, events: ['content_block_delta']));
    t.push(_msg(3, events: ['message_stop'], done: true));
    final (names, error) = await read;
    expect(names, [
      'message_start',
      'content_block_start',
      'content_block_delta',
      'message_stop',
    ]);
    expect(error, isNull);
    expect(t.afters, isEmpty);
    expect(t.stops, 0);
  });

  test('the data is handed on exactly as it came', () async {
    final t = _Turn();
    final events = <({String? event, String data})>[];
    final done = t.stream.events.forEach(events.add);
    const data = '{"type":"x","signature":"a/b+c==","text":"\\u00e9 é"}';
    t.push(
      const AssistantTurnMessage(
        turnId: 't1',
        seq: 1,
        events: [(event: 'x', data: data)],
        done: true,
        status: 'completed',
      ),
    );
    await done;
    expect(events.single.data, data);
  });

  test('with no socket, the turn is polled from the start, after the last '
      'message it has', () async {
    final t = _Turn(socket: false);
    t.onFetch = (after) => switch (after) {
      0 => AssistantTurnPage(
        messages: [
          _msg(1, events: ['message_start']),
        ],
        done: false,
      ),
      1 => const AssistantTurnPage(messages: [], done: false),
      _ => AssistantTurnPage(
        messages: [
          _msg(2, events: ['message_stop'], done: true),
        ],
        done: true,
      ),
    };
    var calls = 0;
    final inner = t.onFetch;
    t.onFetch = (after) {
      calls++;
      // The second poll finds nothing new; the third finds the end.
      return calls == 3 ? inner(2) : inner(after);
    };
    final (names, error) = await t.read();
    expect(names, ['message_start', 'message_stop']);
    expect(error, isNull);
    expect(t.afters, [0, 1, 1]);
  });

  test('a channel not joined polls at once', () async {
    final t = _Turn(live: false);
    t.onFetch = (_) => AssistantTurnPage(
      messages: [
        _msg(1, events: ['message_stop'], done: true),
      ],
      done: true,
    );
    final (names, _) = await t.read();
    expect(names, ['message_stop']);
    expect(t.afters, [0]);
  });

  test('no first message within the wait: polled', () async {
    final t = _Turn();
    final read = t.read();
    await _wait(30);
    expect(t.afters, isEmpty, reason: 'still waiting for the socket');
    t.onFetch = (_) => AssistantTurnPage(
      messages: [
        _msg(1, events: ['message_stop'], done: true),
      ],
      done: true,
    );
    final (names, _) = await read;
    expect(names, ['message_stop']);
    expect(t.afters, [0]);
  });

  test('silence mid-turn: polled after the last message', () async {
    final t = _Turn();
    final read = t.read();
    t.push(_msg(1, events: ['message_start']));
    await _wait(60);
    expect(t.afters, isEmpty, reason: 'not silent long enough yet');
    t.onFetch = (after) => AssistantTurnPage(
      messages: [
        _msg(2, events: ['message_stop'], done: true),
      ],
      done: true,
    );
    final (names, _) = await read;
    expect(names, ['message_start', 'message_stop']);
    expect(t.afters, [1]);
  });

  test('with the channel joined, the first message is waited for four '
      'seconds by default', () {
    // The job's empty "started" message, after a queue that may take a
    // moment to start it.
    expect(
      const AssistantTurnTimings().firstMessage,
      const Duration(seconds: 4),
    );
  });

  test('polling hands back to the socket once it delivers in order, and '
      'polls again on the next silence', () async {
    final t = _Turn();
    final read = t.read();
    // The job's "started" message, then a long wait for the first byte.
    t.push(_msg(1));
    await _wait(200);
    expect(t.afters, isNotEmpty, reason: 'polled after the silence');
    expect(t.afters.toSet(), {1});
    // The reply starts on the socket: no more polls.
    t.push(_msg(2, events: ['message_start']));
    await _wait(10);
    final polls = t.afters.length;
    await _wait(80);
    expect(t.afters.length, polls, reason: 'back on the socket');
    // Silent again past the watch: polled again, after the last message.
    await _wait(120);
    expect(t.afters.length, greaterThan(polls));
    expect(t.afters.last, 2);
    t.push(_msg(3, events: ['message_stop'], done: true));
    final (names, error) = await read;
    expect(names, ['message_start', 'message_stop']);
    expect(error, isNull);
  });

  test('a socket message that leaves a gap keeps the turn polling', () async {
    final t = _Turn();
    final read = t.read();
    t.push(_msg(1));
    await _wait(200);
    final before = t.afters.length;
    expect(before, greaterThan(0));
    // 2 never came on the socket, so 3 can't be trusted to be all of it.
    t.push(_msg(3, events: ['c']));
    await _wait(80);
    expect(t.afters.length, greaterThan(before + 1), reason: 'still polling');
    t.onFetch = (after) => AssistantTurnPage(
      messages: [
        _msg(2, events: ['b']),
        _msg(3, events: ['c']),
        _msg(4, events: ['end'], done: true),
      ],
      done: true,
    );
    final (names, _) = await read;
    expect(names, ['b', 'c', 'end']);
  });

  test('with no socket, polled to the end', () async {
    final t = _Turn(socket: false);
    var calls = 0;
    t.onFetch = (after) {
      calls++;
      return calls < 4
          ? const AssistantTurnPage(messages: [], done: false)
          : AssistantTurnPage(
              messages: [
                _msg(1, events: ['message_stop'], done: true),
              ],
              done: true,
            );
    };
    final (names, _) = await t.read();
    expect(names, ['message_stop']);
    expect(t.afters, [0, 0, 0, 0]);
  });

  test('gaps are fetched, duplicates dropped, an overflow fetched for its '
      'events', () async {
    final t = _Turn();
    t.onFetch = (after) => switch (after) {
      1 => AssistantTurnPage(
        messages: [
          _msg(2, events: ['b']),
          _msg(3, events: ['c']),
        ],
        done: false,
      ),
      3 => AssistantTurnPage(
        messages: [
          // Stored with its events, whatever its flag says.
          _msg(4, events: ['big'], overflow: true),
        ],
        done: false,
      ),
      _ => throw StateError('unexpected after=$after'),
    };
    final read = t.read();
    t.push(_msg(1, events: ['a']));
    t.push(_msg(1, events: ['a']));
    // 2 is lost on the socket.
    t.push(_msg(3, events: ['c']));
    await _wait(10);
    t.push(_msg(3, events: ['c']));
    // Too big for the socket.
    t.push(_msg(4, overflow: true));
    await _wait(10);
    t.push(_msg(5, events: ['end'], done: true));
    final (names, error) = await read;
    expect(names, ['a', 'b', 'c', 'big', 'end']);
    expect(error, isNull);
    expect(t.afters, [1, 3]);
  });

  test('messages of another turn are ignored', () async {
    final t = _Turn();
    final read = t.read();
    t.push(_msg(1, turn: 'other', events: ['theirs']));
    t.push(_msg(2, turn: 'other', events: ['theirs'], done: true));
    t.push(_msg(1, events: ['ours'], done: true));
    final (names, error) = await read;
    expect(names, ['ours']);
    expect(error, isNull);
  });

  test('messages that beat the 202 back are kept', () async {
    final t = _Turn(
      early: [
        _msg(1, events: ['message_start']),
        _msg(1, turn: 'old', events: ['stale'], done: true),
      ],
    );
    final read = t.read();
    t.push(_msg(2, events: ['message_stop'], done: true));
    final (names, _) = await read;
    expect(names, ['message_start', 'message_stop']);
  });

  group('how the turn ended', () {
    Future<Object?> end(AssistantTurnMessage last) async {
      final t = _Turn();
      final read = t.read();
      t.push(last);
      return (await read).$2;
    }

    test('completed and cancelled close the stream', () async {
      expect(await end(_msg(1, done: true, status: 'completed')), isNull);
      expect(await end(_msg(1, done: true, status: 'cancelled')), isNull);
    });

    test('refused is the refusal the server named, with its wait', () async {
      final error = await end(
        _msg(
          1,
          done: true,
          status: 'refused',
          errorType: 'upstream_busy',
          retryAfter: const Duration(seconds: 30),
        ),
      );
      expect(
        error,
        isA<AssistantModelRefused>()
            .having((e) => e.code, 'code', 'upstream_busy')
            .having(
              (e) => e.retryAfter,
              'retryAfter',
              const Duration(seconds: 30),
            ),
      );
      final tooLong = await end(
        _msg(1, done: true, status: 'refused', errorType: 'too_long'),
      );
      expect((tooLong! as AssistantModelRefused).code, 'too_long');
    });

    test('refused for no reason it names is the upstream being unavailable, '
        'as an unreadable 502 was', () async {
      final error = await end(_msg(1, done: true, status: 'refused'));
      expect((error! as AssistantModelRefused).code, 'upstream_unavailable');
    });

    test('failed and replaced interrupt the turn', () async {
      for (final status in ['failed', 'replaced']) {
        final error = await end(
          _msg(
            1,
            done: true,
            status: status,
            errorType: 'upstream_unavailable',
          ),
        );
        expect(error, isA<AssistantTurnInterrupted>(), reason: status);
        expect(error, isNot(isA<AssistantModelRefused>()));
      }
    });
  });

  test('cancel ends the stream at once and asks the server to stop', () async {
    final t = _Turn();
    final read = t.read();
    t.push(_msg(1, events: ['message_start']));
    await _wait(5);
    t.stream.cancel();
    t.stream.cancel();
    final (names, error) = await read;
    expect(names, ['message_start']);
    expect(error, isNull);
    expect(t.stops, 1);
    // Nothing after the stop reaches the reader.
    t.push(_msg(2, events: ['late'], done: true));
  });

  test('a stop that fails is swallowed', () async {
    final stream = AssistantTurnStream(
      turnId: 't1',
      fetch: (_) async => const AssistantTurnPage(messages: [], done: false),
      stop: () async => throw const NetworkException('down'),
      socketLive: true,
      timings: _timings,
    );
    final read = stream.events.toList();
    stream.cancel();
    expect(await read, isEmpty);
  });

  test('past the deadline the turn is interrupted and stopped', () async {
    final t = _Turn(
      timings: const AssistantTurnTimings(
        firstMessage: Duration(milliseconds: 20),
        silence: Duration(milliseconds: 40),
        pollEvery: Duration(milliseconds: 20),
        deadline: Duration(milliseconds: 150),
      ),
    );
    final read = t.read();
    t.push(_msg(1, events: ['message_start']));
    final (names, error) = await read;
    expect(names, ['message_start']);
    expect(error, isA<AssistantTurnInterrupted>());
    expect(t.stops, 1);
    final polls = t.afters.length;
    await _wait(60);
    expect(t.afters.length, polls, reason: 'no poll after the end');
  });

  test('a fetch that fails on the link is tried again', () async {
    final t = _Turn(socket: false);
    var calls = 0;
    t.onFetch = (_) {
      calls++;
      if (calls == 1) throw const NetworkException('down');
      if (calls == 2) {
        throw const AssistantRefusal(
          AssistantErrorType.rateLimited,
          statusCode: 429,
        );
      }
      return AssistantTurnPage(
        messages: [
          _msg(1, events: ['message_stop'], done: true),
        ],
        done: true,
      );
    };
    final (names, error) = await t.read();
    expect(names, ['message_stop']);
    expect(error, isNull);
    expect(t.afters, [0, 0, 0]);
  });

  test('a turn the server no longer has is interrupted', () async {
    final t = _Turn(socket: false);
    t.onFetch = (_) => throw const AssistantRefusal(
      AssistantErrorType.turnNotFound,
      statusCode: 404,
    );
    final (_, error) = await t.read();
    expect(error, isA<AssistantTurnInterrupted>());
  });

  test('a fetch that says done but brings no end is interrupted', () async {
    final t = _Turn(socket: false);
    t.onFetch = (_) => const AssistantTurnPage(messages: [], done: true);
    final (_, error) = await t.read();
    expect(error, isA<AssistantTurnInterrupted>());
  });

  test('a turn message is read from its JSON, or not at all', () {
    final m = AssistantTurnMessage.fromJson({
      'turn_id': 't1',
      'seq': '2',
      'events': [
        {'event': 'ping', 'data': '{}'},
        {
          'event': 'x',
          'data': {'a': 1},
        },
        'junk',
      ],
      'done': true,
      'status': 'refused',
      'error_type': 'BUDGET_EXHAUSTED',
      'retry_after': 60.0,
      'overflow': false,
    })!;
    expect(m.seq, 2);
    expect(m.events, [
      (event: 'ping', data: '{}'),
      (event: 'x', data: '{"a":1}'),
    ]);
    expect(m.errorType, 'budget_exhausted');
    expect(m.retryAfter, const Duration(seconds: 60));
    expect(AssistantTurnMessage.fromJson({'seq': 1}), isNull);
    expect(AssistantTurnMessage.fromJson({'turn_id': 't', 'seq': 0}), isNull);
    expect(AssistantTurnMessage.fromJson('nope'), isNull);
  });
}
