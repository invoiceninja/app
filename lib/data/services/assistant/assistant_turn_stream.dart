import 'dart:async';

import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/assistant/assistant_api.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';

/// The socket event a reply's parts arrive under (the server's
/// `broadcastAs`), on the user's own channel.
const String kAssistantTurnEvent = 'assistant.turn';

/// News of a reply on the socket (docs/ai-assistant.md § Streaming): some of
/// its text, or that it ended. One with neither says it was begun.
class AssistantReplyPart {
  const AssistantReplyPart({
    required this.messageId,
    this.attempt = 1,
    this.offset = 0,
    this.text = '',
    this.done = false,
  });

  final String messageId;

  /// Which try at the reply it is of.
  final int attempt;

  /// The characters (code points) of the reply before [text].
  final int offset;
  final String text;

  /// It ended: the reply is fetched.
  final bool done;

  /// Reads a part, or null when it isn't one.
  static AssistantReplyPart? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['message_id'];
    final attempt = json['attempt'];
    final offset = json['offset'];
    if (id is! String || id.isEmpty) return null;
    return AssistantReplyPart(
      messageId: id,
      attempt: attempt is num ? attempt.toInt() : 1,
      offset: offset is num ? offset.toInt() : 0,
      text: json['text'] is String ? json['text'] as String : '',
      done: json['done'] == true,
    );
  }
}

/// The socket side of a reply's delivery: the user channel's `assistant.turn`
/// parts. Implemented by `RealtimeService`; absent where there is no socket
/// (self-hosted, tests), and then every reply is polled.
abstract interface class AssistantTurnSocket {
  /// Every `assistant.turn` part on the user's channel, any reply's.
  Stream<AssistantReplyPart> get assistantTurns;

  /// Whether [channel] (the one a message's 202 named) is joined right now,
  /// so its parts can be expected on the socket. An empty [channel] asks
  /// about the user channel, whichever it is.
  bool carries(String channel);
}

/// How long a reply waits before it stops trusting the socket, and before it
/// is given up. Injectable for tests.
class AssistantTurnTimings {
  const AssistantTurnTimings({
    this.firstPart = const Duration(seconds: 4),
    this.silence = const Duration(seconds: 10),
    this.pollEvery = const Duration(seconds: 1),
    this.pollEveryQuiet = const Duration(seconds: 5),
    this.deadline = const Duration(seconds: 240),
  });

  /// Nothing this long after the message was sent, with the channel joined:
  /// poll. The job's first part says it picked the message up; the wait
  /// covers a queue that takes a moment to start it.
  final Duration firstPart;

  /// Nothing this long since the last part: poll.
  final Duration silence;

  /// The poll's pace.
  final Duration pollEvery;

  /// The poll's pace where the socket may only be quiet: the model can think
  /// for a while before it says anything.
  final Duration pollEveryQuiet;

  /// Still unfinished this long after it was sent: given up, as the server
  /// has long ended it. Only once a fetch sent after it says so, so a phone put
  /// away for an hour comes back to the reply.
  final Duration deadline;
}

/// Holds the socket's parts from before a reply's id is known (they can beat
/// the 202 back) until a [AssistantTurnStream] takes them.
class AssistantTurnInbox {
  AssistantTurnInbox(Stream<AssistantReplyPart> socket) {
    _sub = socket.listen((m) {
      final target = _target;
      if (target == null) {
        _early.add(m);
      } else {
        target(m);
      }
    });
  }

  late final StreamSubscription<AssistantReplyPart> _sub;
  final List<AssistantReplyPart> _early = [];
  void Function(AssistantReplyPart)? _target;

  void _attach(void Function(AssistantReplyPart) target) {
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

/// A reply read from the socket and the fetch (docs/ai-assistant.md
/// § Streaming), as the loop's [AssistantModelStream].
///
/// The server's copy is what counts. A part that follows on from what is
/// held is shown; one that doesn't, or that says the reply ended, is a reason
/// to fetch. With no socket, or a quiet one, it is polled until it ends.
class AssistantTurnStream implements AssistantModelStream {
  AssistantTurnStream({
    required this.messageId,
    this.attempt = 1,
    required Future<AssistantReplyState> Function() fetch,
    required Future<void> Function() stop,
    AssistantTurnInbox? inbox,
    bool socketLive = false,
    AssistantTurnTimings timings = const AssistantTurnTimings(),
    DateTime Function()? now,
  }) : _fetch = fetch,
       _stop = stop,
       _inbox = inbox,
       _socketLive = socketLive,
       _timings = timings,
       _now = now ?? DateTime.now {
    // Read only once the text closed; until then it is nobody's to handle.
    _reply.future.ignore();
    _giveUpAt = _now().add(_timings.deadline);
    inbox?._attach(_onSocket);
    if (_ended) return;
    if (socketLive) {
      // Unless a part already came (its silence watch is running).
      _next ??= Timer(_timings.firstPart, _poll);
    } else {
      _poll();
    }
  }

  final String messageId;
  final int attempt;
  final Future<AssistantReplyState> Function() _fetch;
  final Future<void> Function() _stop;
  final AssistantTurnInbox? _inbox;
  final bool _socketLive;
  final AssistantTurnTimings _timings;
  final DateTime Function() _now;
  late final DateTime _giveUpAt;

  final _out = StreamController<String>();
  final _reply = Completer<AssistantModelReply>();

  /// The characters (code points) handed on.
  int _length = 0;

  bool get _ended => _reply.isCompleted;
  bool _fetching = false;
  bool _fetchAgain = false;

  /// The fetches that failed since one answered. Past the deadline a few are
  /// borne: one that was out as a phone was put away fails as it comes back.
  int _failures = 0;
  static const int _failuresBorne = 3;

  bool get _givenUp => ++_failures > _failuresBorne && _isLate;
  bool get _isLate => !_now().isBefore(_giveUpAt);

  /// The next fetch, unless a part comes first.
  Timer? _next;

  @override
  Stream<String> get text => _out.stream;

  @override
  Future<AssistantModelReply> get reply => _reply.future;

  @override
  Future<void> stop() async {
    if (_ended) return;
    _end(const AssistantModelReply(AssistantReplyStatus.stopped));
    try {
      await _stop();
    } catch (_) {
      // Best effort: it ends on its own, and the next message stops it.
    }
  }

  void _onSocket(AssistantReplyPart part) {
    if (_ended || part.messageId != messageId) return;
    // One still on its way from a try that was stopped.
    if (part.attempt != attempt) return;
    if (part.done || part.offset > _length) {
      // It ended, or a part went missing.
      _poll();
      return;
    }
    _take(part.text, from: part.offset);
    // Each part re-arms the silence watch.
    _schedule(_timings.silence);
  }

  /// Hands on what [text], which starts at [from], adds to what is held.
  void _take(String text, {int from = 0}) {
    final added = text.runes.skip(_length - from).toList();
    if (added.isEmpty) return;
    _length += added.length;
    _out.add(String.fromCharCodes(added));
  }

  void _schedule(Duration after) {
    _next?.cancel();
    _next = Timer(after, _poll);
  }

  void _poll() {
    if (_ended) return;
    if (_fetching) {
      _fetchAgain = true;
      return;
    }
    unawaited(_read());
  }

  Future<void> _read() async {
    _next?.cancel();
    _fetching = true;
    _fetchAgain = false;
    // One sent before the deadline tells of then: the reply may have finished
    // while the phone was put away with the answer still on its way.
    final sentLate = _isLate;
    try {
      final state = await _fetch();
      if (_ended) return;
      _failures = 0;
      _take(state.text);
      final end = state.end;
      if (end != null) return _end(end);
      if (sentLate) return _fail('deadline');
    } on AssistantRefusal catch (e) {
      if (_ended) return;
      if (e.type == AssistantErrorType.conversationNotFound) {
        return _failWith(AssistantModelRefused(e.type.wire));
      }
      // A throttle or a server hiccup is worth another try.
      if (e.statusCode != 429 && e.statusCode < 500) return _fail('refused');
      if (_givenUp) return _fail('deadline');
    } on NetworkException {
      if (_ended) return;
      if (_givenUp) return _fail('offline');
    } catch (e) {
      // The session ended, or a company switch.
      if (_ended) return;
      return _fail('${e.runtimeType}');
    } finally {
      _fetching = false;
    }
    if (_fetchAgain) {
      unawaited(_read());
    } else {
      _schedule(_socketLive ? _timings.pollEveryQuiet : _timings.pollEvery);
    }
  }

  void _fail(String reason) => _failWith(AssistantTurnInterrupted(reason));

  void _failWith(Object error) {
    if (_ended) return;
    _reply.completeError(error);
    _close();
  }

  void _end(AssistantModelReply reply) {
    if (_ended) return;
    _reply.complete(reply);
    _close();
  }

  void _close() {
    _next?.cancel();
    _inbox?.close();
    unawaited(_out.close());
  }
}

/// A reply that could not be read to its end.
class AssistantTurnInterrupted implements Exception {
  const AssistantTurnInterrupted(this.reason);
  final String reason;

  @override
  String toString() => 'AssistantTurnInterrupted($reason)';
}
