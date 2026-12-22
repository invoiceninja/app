import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/assistant/assistant_api.dart';
import 'package:admin/data/services/assistant/assistant_turn_stream.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_transcript.dart';

const _timings = AssistantTurnTimings(
  firstPart: Duration(milliseconds: 40),
  silence: Duration(milliseconds: 80),
  pollEvery: Duration(milliseconds: 10),
  pollEveryQuiet: Duration(milliseconds: 30),
);

const _done = AssistantModelReply(
  AssistantReplyStatus.done,
  toolUses: [AssistantToolUse(id: 'tu', name: 'find_invoices', input: {})],
);

AssistantReplyState _running(String text) => AssistantReplyState(text: text);
AssistantReplyState _ended(String text, [AssistantModelReply end = _done]) =>
    AssistantReplyState(text: text, end: end);

AssistantReplyPart _part(int offset, String text, {bool done = false}) =>
    AssistantReplyPart(messageId: 'm1', offset: offset, text: text, done: done);

/// A reply being read: what the server has of it is [state].
class _Reading {
  _Reading({
    bool socket = true,
    bool live = true,
    this.onFetch,
    List<AssistantReplyPart> early = const [],
  }) {
    _socket = socket
        ? StreamController<AssistantReplyPart>.broadcast(sync: true)
        : null;
    final inbox = switch (_socket) {
      null => null,
      final s => AssistantTurnInbox(s.stream),
    };
    addTearDown(() => _socket?.close());
    early.forEach(push);
    stream = AssistantTurnStream(
      messageId: 'm1',
      fetch: () async {
        fetches++;
        return onFetch?.call() ?? state;
      },
      stop: () async {
        stops++;
        final gate = stopGate;
        if (gate != null) await gate.future;
      },
      inbox: inbox,
      socketLive: socket && live,
      timings: _timings,
      now: () => now,
    );
    stream.text.listen(parts.add, onDone: closed.complete);
    addTearDown(stream.stop);
  }

  late final StreamController<AssistantReplyPart>? _socket;
  late final AssistantTurnStream stream;
  AssistantReplyState Function()? onFetch;
  AssistantReplyState state = _running('');
  DateTime now = DateTime(2026, 12, 8, 12);
  int fetches = 0;
  int stops = 0;
  Completer<void>? stopGate;
  final parts = <String>[];
  final closed = Completer<void>();

  String get text => parts.join();
  void push(AssistantReplyPart p) => _socket!.add(p);
}

Future<void> _wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  test('the socket\'s parts are shown as they come, and the end is fetched '
      'once', () async {
    final r = _Reading();
    r.push(_part(0, ''));
    r.push(_part(0, 'Acmé 💶'));
    // Counted as the server counts: the emoji is one character.
    r.push(_part(6, ' owes'));
    r.state = _ended('Acmé 💶 owes 42');
    r.push(_part(11, '', done: true));

    final reply = await r.stream.reply;
    await r.closed.future;
    expect(r.parts, ['Acmé 💶', ' owes', ' 42']);
    expect(reply.status, AssistantReplyStatus.done);
    expect(reply.toolUses.single.id, 'tu');
    expect(r.fetches, 1);
    expect(r.stops, 0);
  });

  test('parts that beat the 202 back are kept', () async {
    final r = _Reading(early: [_part(0, 'Hi')]);
    await _wait(5);
    expect(r.text, 'Hi');
  });

  test(
    'a part again, or partly, is shown once; another reply\'s never',
    () async {
      final r = _Reading();
      r.push(_part(0, 'Hello'));
      r.push(_part(0, 'Hello'));
      r.push(_part(3, 'lo you'));
      r.push(const AssistantReplyPart(messageId: 'm2', text: 'no'));
      // Nor one of another try at it.
      r.push(
        const AssistantReplyPart(
          messageId: 'm1',
          attempt: 2,
          offset: 9,
          text: 'no',
        ),
      );
      await _wait(5);
      expect(r.text, 'Hello you');
      expect(r.fetches, 0);
    },
  );

  test('a part that went missing is fetched', () async {
    final r = _Reading();
    r.state = _running('Hello you');
    r.push(_part(0, 'Hel'));
    r.push(_part(6, 'you'));
    await _wait(5);
    expect(r.text, 'Hello you');
    expect(r.fetches, 1);
    // And on from there.
    r.push(_part(9, '!'));
    await _wait(5);
    expect(r.text, 'Hello you!');
    expect(r.fetches, 1);
  });

  test('with no socket it is polled to its end', () async {
    for (final r in [_Reading(socket: false), _Reading(live: false)]) {
      r.state = _running('Hel');
      await _wait(25);
      expect(r.text, 'Hel');
      expect(r.fetches, greaterThan(1));
      r.state = _ended('Hello');
      await r.closed.future;
      expect(r.text, 'Hello');
      final fetches = r.fetches;
      await _wait(40);
      expect(r.fetches, fetches);
    }
  });

  // On the test's own clock (`pump`): counted at real moments, a few
  // milliseconds apart, it failed on a busy machine.
  testWidgets('a socket that says nothing, or falls silent, is polled gently', (
    tester,
  ) async {
    Future<void> pass(int ms) => tester.pump(Duration(milliseconds: ms));
    final r = _Reading();
    await pass(39);
    expect(r.fetches, 0);
    await pass(1);
    expect(r.fetches, 1);
    // Gently: `pollEveryQuiet`, not `pollEvery`.
    await pass(29);
    expect(r.fetches, 1);
    await pass(1);
    expect(r.fetches, 2);
    // A part hands it back to the socket.
    r.push(_part(0, 'Hi'));
    await pass(79);
    expect(r.fetches, 2);
    await pass(1);
    expect(r.fetches, 3);
    // Or its next poll is a timer left running.
    await r.stream.stop();
  });

  test('an end heard while a fetch is out is fetched for after it', () async {
    final first = Completer<void>();
    var n = 0;
    final s = StreamController<AssistantReplyPart>.broadcast(sync: true);
    addTearDown(s.close);
    final stream = AssistantTurnStream(
      messageId: 'm1',
      fetch: () async {
        if (n++ == 0) {
          await first.future;
          return _running('H');
        }
        return _ended('Hi');
      },
      stop: () async {},
      inbox: AssistantTurnInbox(s.stream),
      timings: _timings,
    );
    final text = stream.text.join();
    s.add(_part(0, '', done: true));
    first.complete();
    expect((await stream.reply).status, AssistantReplyStatus.done);
    expect(await text, 'Hi');
    expect(n, 2);
  });

  test('a hiccup is tried again', () async {
    final errors = <Object>[
      const NetworkException('down'),
      const AssistantRefusal(AssistantErrorType.rateLimited, statusCode: 429),
      const AssistantRefusal(
        AssistantErrorType.upstreamUnavailable,
        statusCode: 502,
      ),
    ];
    final r = _Reading(
      socket: false,
      onFetch: () => errors.isEmpty ? _ended('Hi') : throw errors.removeAt(0),
    );
    expect((await r.stream.reply).status, AssistantReplyStatus.done);
    expect(r.text, 'Hi');
  });

  test('a conversation that was deleted is refused; anything else '
      'interrupts', () async {
    Future<Object?> error(Object thrown) async {
      final r = _Reading(socket: false, onFetch: () => throw thrown);
      try {
        await r.stream.reply;
      } catch (e) {
        await r.closed.future;
        return e;
      }
      return null;
    }

    expect(
      await error(
        const AssistantRefusal(
          AssistantErrorType.conversationNotFound,
          statusCode: 404,
        ),
      ),
      isA<AssistantModelRefused>().having(
        (e) => e.code,
        'code',
        'conversation_not_found',
      ),
    );
    expect(
      await error(
        const AssistantRefusal(AssistantErrorType.unknown, statusCode: 403),
      ),
      isA<AssistantTurnInterrupted>(),
    );
    expect(
      await error(StateError('signed out')),
      isA<AssistantTurnInterrupted>(),
    );
  });

  test(
    'it is given up only once a fetch, long after, finds it unfinished',
    () async {
      final late = const Duration(minutes: 10);
      // A phone put away: the reply finished meanwhile.
      final back = _Reading(socket: false)..state = _running('Hel');
      await _wait(15);
      back
        ..now = back.now.add(late)
        ..state = _ended('Hello');
      expect((await back.stream.reply).status, AssistantReplyStatus.done);
      await back.closed.future;
      expect(back.text, 'Hello');

      // The fetch that was out as it was put away failed, as they do.
      var failures = 3;
      final shaken = _Reading(
        socket: false,
        onFetch: () => failures-- > 0
            ? throw const NetworkException('cut')
            : _ended('Hello'),
      );
      shaken.now = shaken.now.add(late);
      expect((await shaken.stream.reply).status, AssistantReplyStatus.done);

      // Never: not finished, nor reachable.
      for (final offline in [false, true]) {
        final r = _Reading(
          socket: false,
          onFetch: () =>
              offline ? throw const NetworkException('down') : _running(''),
        );
        r.now = r.now.add(late);
        await expectLater(
          r.stream.reply,
          throwsA(isA<AssistantTurnInterrupted>()),
        );
        expect(r.stops, 0);
      }
    },
  );

  test('an unfinished answer sent for before the deadline does not give it up, '
      'however late it comes', () async {
    var now = DateTime(2026, 12, 8, 12);
    final early = Completer<AssistantReplyState>();
    var fetches = 0;
    final stream = AssistantTurnStream(
      messageId: 'm1',
      fetch: () async => fetches++ == 0 ? early.future : _ended('Hello'),
      stop: () async {},
      timings: _timings,
      now: () => now,
    );
    addTearDown(stream.stop);
    final text = stream.text.join();
    // The phone is put away with the fetch out, and comes back to its answer.
    now = now.add(const Duration(minutes: 10));
    early.complete(_running('Hel'));
    expect((await stream.reply).status, AssistantReplyStatus.done);
    expect(await text, 'Hello');
    expect(fetches, 2);
  });

  test('a stop ends it here at once, and waits for the server', () async {
    final r = _Reading()..stopGate = Completer<void>();
    r.push(_part(0, 'Hel'));
    var stopped = false;
    final stop = r.stream.stop().then((_) => stopped = true);
    expect((await r.stream.reply).status, AssistantReplyStatus.stopped);
    await r.closed.future;
    expect(stopped, isFalse);
    r.stopGate!.complete();
    await stop;

    // Nothing more is heard, or asked.
    r.push(_part(3, 'lo'));
    await _wait(100);
    expect(r.text, 'Hel');
    expect(r.fetches, 0);
    await r.stream.stop();
    expect(r.stops, 1);
  });

  test('a stop the server never hears is still a stop', () async {
    final stream = AssistantTurnStream(
      messageId: 'm1',
      fetch: () async => _running(''),
      stop: () async => throw const NetworkException('down'),
      timings: _timings,
    );
    final text = stream.text.join();
    await stream.stop();
    expect(await text, '');
    expect((await stream.reply).status, AssistantReplyStatus.stopped);
  });

  test('the wait for a first part outlasts a queue that is slow to start', () {
    expect(
      const AssistantTurnTimings().firstPart,
      greaterThanOrEqualTo(const Duration(seconds: 3)),
    );
    // The server ends a reply within 210 seconds.
    expect(
      const AssistantTurnTimings().deadline,
      greaterThan(const Duration(seconds: 210)),
    );
  });

  test('reads a part', () {
    final p = AssistantReplyPart.fromJson({
      'message_id': 'm1',
      'offset': 3,
      'text': 'x',
      'done': true,
      'status': 'done',
    })!;
    expect((p.messageId, p.offset, p.text, p.done), ('m1', 3, 'x', true));
    expect(AssistantReplyPart.fromJson({'offset': 1}), isNull);
    expect(AssistantReplyPart.fromJson({'turn_id': 't', 'seq': 1}), isNull);
    expect(AssistantReplyPart.fromJson('nope'), isNull);
  });
}
