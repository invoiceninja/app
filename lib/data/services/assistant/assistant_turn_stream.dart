import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/assistant/assistant_api.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';

/// The socket event a turn's messages arrive under (the server's
/// `broadcastAs`), on the user's own channel.
const String kAssistantTurnEvent = 'assistant.turn';

/// One message of a model turn (docs/ai-assistant.md § Streaming): a batch
/// of the upstream stream's events, numbered per turn from 1 with no gaps.
/// The same shape arrives on the socket and from `GET /assistant/turns/{id}`.
class AssistantTurnMessage {
  const AssistantTurnMessage({
    required this.turnId,
    required this.seq,
    this.events = const [],
    this.done = false,
    this.status,
    this.errorType,
    this.retryAfter,
    this.overflow = false,
  });

  final String turnId;
  final int seq;

  /// The upstream events, in order; each `data` is the event's data line
  /// exactly as Anthropic sent it.
  final List<({String? event, String data})> events;

  /// The turn's last message; [status] says how it ended.
  final bool done;

  /// `completed`, `refused`, `failed`, `cancelled` or `replaced`.
  final String? status;
  final String? errorType;
  final Duration? retryAfter;

  /// On the socket: the message was too big to send, so it carries no
  /// events and is fetched instead. From the fetch it carries them.
  final bool overflow;

  /// Reads a message, or null when it isn't one (no turn id or sequence).
  static AssistantTurnMessage? fromJson(Object? json) {
    if (json is! Map) return null;
    final turnId = json['turn_id'];
    final seq = _int(json['seq']);
    if (turnId is! String || turnId.isEmpty || seq == null || seq < 1) {
      return null;
    }
    final raw = json['events'];
    final retryAfter = _int(json['retry_after']);
    return AssistantTurnMessage(
      turnId: turnId,
      seq: seq,
      events: [
        if (raw is List)
          for (final e in raw)
            if (e is Map)
              (
                event: e['event'] is String ? e['event'] as String : null,
                // A string, byte for byte; anything else was re-encoded on
                // the way and is passed on as JSON text.
                data: switch (e['data']) {
                  final String s => s,
                  null => '',
                  final other => jsonEncode(other),
                },
              ),
      ],
      done: json['done'] == true,
      status: json['status'] is String ? json['status'] as String : null,
      errorType: json['error_type'] is String
          ? (json['error_type'] as String).toLowerCase()
          : null,
      retryAfter: retryAfter == null || retryAfter < 0
          ? null
          : Duration(seconds: retryAfter),
      overflow: json['overflow'] == true,
    );
  }

  static int? _int(Object? v) => switch (v) {
    final int i => i,
    final num n => n.toInt(),
    final String s => int.tryParse(s),
    _ => null,
  };
}

/// What `GET /assistant/turns/{id}?after=` answered: the stored messages
/// after the asked-for sequence, in order, and whether the turn has ended.
class AssistantTurnPage {
  const AssistantTurnPage({required this.messages, required this.done});

  final List<AssistantTurnMessage> messages;
  final bool done;
}

/// The socket side of turn delivery: the user channel's `assistant.turn`
/// messages. Implemented by `RealtimeService`; absent where there is no
/// socket (self-hosted, tests), and then every turn is polled.
abstract interface class AssistantTurnSocket {
  /// Every `assistant.turn` message on the user's channel, any turn.
  Stream<AssistantTurnMessage> get assistantTurns;

  /// Whether [channel] (the one a turn's 202 named) is joined right now,
  /// so its messages can be expected on the socket. An empty [channel]
  /// asks about the user channel, whichever it is.
  bool carries(String channel);
}

/// How long a turn waits before it stops trusting the socket, and its
/// deadline. Injectable for tests.
class AssistantTurnTimings {
  const AssistantTurnTimings({
    this.firstMessage = const Duration(seconds: 4),
    this.silence = const Duration(seconds: 10),
    this.pollEvery = const Duration(seconds: 1),
    this.deadline = const Duration(seconds: 200),
  });

  /// No message this long after the turn started, with the channel joined:
  /// poll. The job's empty first message says it picked the turn up; the
  /// wait covers a queue that takes a moment to start it.
  final Duration firstMessage;

  /// No message this long mid-turn: poll.
  final Duration silence;

  /// The poll's pace.
  final Duration pollEvery;

  /// The turn as a whole; past it, the turn is interrupted.
  final Duration deadline;
}

/// A turn ended in a way the loop reads as interrupted: the job failed, a
/// newer turn replaced it, it ran past its deadline or it can't be fetched.
class AssistantTurnInterrupted implements Exception {
  const AssistantTurnInterrupted(this.reason);
  final String reason;

  @override
  String toString() => 'AssistantTurnInterrupted($reason)';
}

/// Holds a turn's socket messages from before its id is known (they can
/// beat the 202 back) until a [AssistantTurnStream] takes them.
class AssistantTurnInbox {
  AssistantTurnInbox(Stream<AssistantTurnMessage> socket) {
    _sub = socket.listen((m) {
      final target = _target;
      if (target == null) {
        _early.add(m);
      } else {
        target(m);
      }
    });
  }

  late final StreamSubscription<AssistantTurnMessage> _sub;
  final List<AssistantTurnMessage> _early = [];
  void Function(AssistantTurnMessage)? _target;

  void _attach(void Function(AssistantTurnMessage) target) {
    _target = target;
    final early = List.of(_early);
    _early.clear();
    early.forEach(target);
  }

  void close() {
    _target = null;
    _early.clear();
    unawaited(_sub.cancel());
  }
}

/// One model turn read from the socket and the turn fetch (docs/ai-assistant.md
/// § Streaming), as the loop's [AssistantModelStream].
///
/// Messages are merged by sequence: a duplicate is dropped, a gap or an
/// overflow message is fetched (`after` the last contiguous one). With no
/// socket, no first message within [AssistantTurnTimings.firstMessage] or
/// silence for [AssistantTurnTimings.silence], the turn is polled every
/// [AssistantTurnTimings.pollEvery] — until it ends, or until a socket
/// message arrives that leaves no gap, which hands the turn back to the
/// socket (and its silence watch). Without a socket it is polled to the end.
///
/// The last message decides how the stream ends: `completed` and
/// `cancelled` close it; `refused` fails it with [AssistantModelRefused],
/// which the loop reads exactly as a refused request; anything else
/// (`failed`, `replaced`) fails it with [AssistantTurnInterrupted].
class AssistantTurnStream implements AssistantModelStream {
  AssistantTurnStream({
    required this.turnId,
    required Future<AssistantTurnPage> Function(int after) fetch,
    required Future<void> Function() stop,
    AssistantTurnInbox? inbox,
    bool socketLive = false,
    AssistantTurnTimings timings = const AssistantTurnTimings(),
  }) : _fetch = fetch,
       _stop = stop,
       _inbox = inbox,
       _timings = timings {
    _out = StreamController<({String? event, String data})>(
      onCancel: () {
        // The reader went away before the turn ended: nobody will read the
        // rest, so stop paying for it.
        if (!_finished) cancel();
      },
    );
    _deadline = Timer(_timings.deadline, () {
      _fail(const AssistantTurnInterrupted('deadline'));
      _stopQuietly();
    });
    inbox?._attach(_onSocket);
    if (_finished) return;
    if (socketLive) {
      // Unless a message already came (its silence watch is running).
      _watchdog ??= Timer(_timings.firstMessage, _startPolling);
    } else {
      _startPolling();
    }
  }

  final String turnId;
  final Future<AssistantTurnPage> Function(int after) _fetch;
  final Future<void> Function() _stop;
  final AssistantTurnInbox? _inbox;
  final AssistantTurnTimings _timings;

  late final StreamController<({String? event, String data})> _out;

  /// The next sequence to hand on.
  int _next = 1;

  /// Messages past [_next], waiting for the gap before them to fill.
  final SplayTreeMap<int, AssistantTurnMessage> _held = SplayTreeMap();

  bool _finished = false;
  bool _polling = false;
  bool _fetching = false;
  bool _fetchAgain = false;

  Timer? _deadline;
  Timer? _watchdog;
  Timer? _poll;

  @override
  Stream<({String? event, String data})> get events => _out.stream;

  /// The user's stop: ends the stream now and asks the server to stop the
  /// turn, best effort.
  @override
  void cancel() {
    if (_finished) return;
    _finish();
    _stopQuietly();
  }

  void _stopQuietly() {
    unawaited(_stop().then((_) {}, onError: (Object _) {}));
  }

  void _onSocket(AssistantTurnMessage m) {
    if (_finished || m.turnId != turnId) return;
    _take(m, fetched: false);
    _drain();
    if (_finished) return;
    if (_polling && !_hasGap) {
      // The socket is delivering again, in order (a long silence, such as
      // the wait for the reply's first byte, had sent the turn to polling):
      // trust it again rather than poll to the end.
      _polling = false;
      _poll?.cancel();
      _poll = null;
    }
    if (!_polling) {
      // Each message re-arms the silence watch.
      _watchdog?.cancel();
      _watchdog = Timer(_timings.silence, _startPolling);
    }
    if (!_hasGap) return;
    // A message went missing on the socket, or one was too big for it.
    if (_fetching) {
      _fetchAgain = true;
    } else {
      unawaited(_runFetch());
    }
  }

  void _take(AssistantTurnMessage m, {required bool fetched}) {
    if (m.turnId != turnId || m.seq < _next) return;
    final held = _held[m.seq];
    // The first copy wins, except that a fetched one replaces the socket's
    // overflow placeholder.
    if (held != null && !(fetched && _isPlaceholder(held))) return;
    // A fetched message is the stored one, events and all, whatever its
    // overflow flag says.
    _held[m.seq] = fetched && m.overflow
        ? AssistantTurnMessage(
            turnId: m.turnId,
            seq: m.seq,
            events: m.events,
            done: m.done,
            status: m.status,
            errorType: m.errorType,
            retryAfter: m.retryAfter,
          )
        : m;
  }

  /// A socket message too big to send: its events must be fetched.
  static bool _isPlaceholder(AssistantTurnMessage m) => m.overflow;

  /// Hands on every message that is next in line.
  void _drain() {
    while (!_finished) {
      final m = _held[_next];
      if (m == null || _isPlaceholder(m)) return;
      _held.remove(_next);
      _next++;
      for (final e in m.events) {
        _out.add(e);
      }
      if (m.done) _end(m);
    }
  }

  bool get _hasGap => _held.isNotEmpty;

  void _end(AssistantTurnMessage last) {
    switch (last.status) {
      case 'completed' || 'cancelled':
        _finish();
      case 'refused':
        final type = AssistantErrorType.fromWire(last.errorType);
        _fail(
          AssistantModelRefused(
            // Refused upstream before it streamed: an unnamed reason is the
            // upstream's, as an unreadable 502–504 was.
            type == AssistantErrorType.unknown
                ? AssistantErrorType.upstreamUnavailable.wire
                : type.wire,
            retryAfter: last.retryAfter,
          ),
        );
      default:
        _fail(AssistantTurnInterrupted(last.status ?? 'unknown'));
    }
  }

  void _startPolling() {
    if (_finished || _polling) return;
    _polling = true;
    _watchdog?.cancel();
    _watchdog = null;
    if (!_fetching) unawaited(_runFetch());
  }

  Future<void> _runFetch() async {
    _fetching = true;
    _fetchAgain = false;
    var failed = false;
    try {
      final page = await _fetch(_next - 1);
      if (_finished) return;
      for (final m in page.messages) {
        _take(m, fetched: true);
      }
      _drain();
      if (_finished) return;
      if (page.done) {
        // The server says the turn ended, yet what it returned didn't end
        // it here: its last message is lost.
        _fail(const AssistantTurnInterrupted('lost'));
        return;
      }
    } catch (e) {
      if (_finished) return;
      if (!_transient(e)) {
        _fail(AssistantTurnInterrupted(_describe(e)));
        return;
      }
      failed = true;
    } finally {
      _fetching = false;
    }
    if (_finished) return;
    if (_fetchAgain && !failed) {
      unawaited(_runFetch());
      return;
    }
    // A gap the fetch didn't fill, or a fetch that failed: stop relying on
    // the socket and poll.
    if (_hasGap || failed) _polling = true;
    if (_polling) {
      _poll?.cancel();
      _poll = Timer(_timings.pollEvery, () {
        _poll = null;
        if (!_finished && !_fetching) unawaited(_runFetch());
      });
    }
  }

  /// A fetch worth trying again: the link, a throttle or a server hiccup.
  /// Anything else (the turn is gone, the session ended, a company switch)
  /// ends the turn.
  static bool _transient(Object e) =>
      e is NetworkException ||
      (e is AssistantRefusal && (e.statusCode == 429 || e.statusCode >= 500));

  static String _describe(Object e) => switch (e) {
    AssistantRefusal(:final type, :final statusCode) =>
      '${type == AssistantErrorType.unknown ? 'http' : type.wire} $statusCode',
    _ => e.runtimeType.toString(),
  };

  void _fail(Object error) {
    if (_finished) return;
    _out.addError(error);
    _finish();
  }

  void _finish() {
    if (_finished) return;
    _finished = true;
    _deadline?.cancel();
    _watchdog?.cancel();
    _poll?.cancel();
    _deadline = _watchdog = _poll = null;
    _held.clear();
    _inbox?.close();
    unawaited(_out.close());
  }
}
