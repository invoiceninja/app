import 'dart:async';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_device_tools.dart';
import 'package:admin/domain/assistant/assistant_record.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_transcript.dart';
import 'package:admin/domain/assistant/result_projector.dart';

/// The model, through the server, which keeps the conversation: one per
/// conversation. Implemented over `AssistantApi`; the eval harness and tests
/// pass their own.
///
/// Each throws [AssistantModelRefused] when the server will not.
abstract interface class AssistantModelPort {
  /// Sends [request]; its reply, once the server has taken it.
  Future<AssistantModelStream> send(
    AssistantRequest request, {
    required String toolsHash,
  });

  /// The reply to the last request the server took: as it is if it finished
  /// after all or is still being written, written again if it stopped or
  /// failed.
  Future<AssistantModelStream> retry();

  /// Stops reply [messageId], another app's, so that this one may send.
  Future<void> stop(String messageId);

  /// Deletes the conversation, best effort.
  void forget();
}

/// A reply as the server writes it.
abstract interface class AssistantModelStream {
  /// Its text, as it arrives; closes when the reply ends.
  Stream<String> get text;

  /// How it ended. Fails with [AssistantModelRefused] when the server no
  /// longer has it; any other error means it could not be read.
  Future<AssistantModelReply> get reply;

  /// Ends it here at once, [AssistantReplyStatus.stopped], and completes when
  /// the server has stopped it too (best effort).
  Future<void> stop();
}

enum AssistantReplyStatus {
  done,

  /// By the user, or at the server's time limit: the text so far stands.
  stopped,
  failed,

  /// The model declined.
  refused,
}

/// A reply that ended.
class AssistantModelReply {
  const AssistantModelReply(
    this.status, {
    this.toolUses = const [],
    this.stopReason,
    this.errorType,
    this.retryAfter,
  });

  final AssistantReplyStatus status;

  /// The calls to run, in order, when [status] is done.
  final List<AssistantToolUse> toolUses;

  /// Why the model stopped, when it got that far.
  final String? stopReason;

  /// The server's reason for one that failed; null when the model's own
  /// reply could not be used.
  final String? errorType;
  final Duration? retryAfter;
}

/// The server refused a request; [code] is its `error_type`.
class AssistantModelRefused implements Exception {
  const AssistantModelRefused(
    this.code, {
    this.retryAfter,
    this.messageId,
    this.fromServer = true,
    this.mayHaveLanded = false,
  });
  final String code;
  final Duration? retryAfter;

  /// The reply in progress elsewhere, for `message_in_progress`.
  final String? messageId;

  /// The assistant's own answer, so the request was not taken. False when
  /// none came back, which says nothing of an earlier try at it.
  final bool fromServer;

  /// None came back, and this try may have been taken.
  final bool mayHaveLanded;

  @override
  String toString() => 'AssistantModelRefused($code)';
}

/// What a read port says for a record that does not exist (the server
/// answers 400 "No query results"), as opposed to one it could not read.
const String kAssistantNoSuchRecord = 'No such record.';

/// Runs one read through MCP. Implemented over `McpClient`.
abstract interface class AssistantToolPort {
  Future<AssistantToolOutcome> run(McpCall call);
}

sealed class AssistantToolOutcome {
  const AssistantToolOutcome();
}

/// The REST answer inside the MCP result.
class AssistantToolSucceeded extends AssistantToolOutcome {
  const AssistantToolSucceeded(this.body);
  final Object? body;
}

/// Why the call failed, in a sentence the model can explain.
class AssistantToolFailed extends AssistantToolOutcome {
  const AssistantToolFailed(this.message, {this.denied = false});
  final String message;

  /// The user may not see the record: asking again changes nothing.
  final bool denied;
}

/// What the loop reports while it runs, for the transcript view.
sealed class AssistantLoopEvent {
  const AssistantLoopEvent();
}

class AssistantTurnStarted extends AssistantLoopEvent {
  const AssistantTurnStarted(this.round);
  final int round;
}

class AssistantTextArrived extends AssistantLoopEvent {
  const AssistantTextArrived(this.delta);
  final String delta;
}

/// The turn's words are over and it calls tools, [changes] when one of them
/// is a change: said once, before any of them runs.
class AssistantToolsCalled extends AssistantLoopEvent {
  const AssistantToolsCalled({required this.changes});
  final bool changes;
}

class AssistantToolRunning extends AssistantLoopEvent {
  const AssistantToolRunning(this.id, this.name);
  final String id;
  final String name;
}

/// The model asked for a change; it waits for the user's approval
/// ([AssistantLoop.settleWrite]).
class AssistantWriteProposed extends AssistantLoopEvent {
  const AssistantWriteProposed(this.write);
  final AssistantPendingWrite write;
}

/// A change the model asked for, validated and mapped, not yet run.
class AssistantPendingWrite {
  const AssistantPendingWrite({
    required this.toolUseId,
    required this.name,
    required this.call,
    required this.tainted,
    this.input = const {},
  });

  final String toolUseId;

  /// What the model asked for, for what the app checks and never sends (the
  /// currency a payment came in).
  final Map<String, Object?> input;

  /// The curated tool (`create_invoice`, `mark_invoices_paid`, ...).
  final String name;
  final McpCall call;

  /// Emails, URLs and IBANs in the change that the user never typed; the
  /// card marks each "Found in a record, not typed by you".
  final Set<String> tainted;
}

class AssistantToolFinished extends AssistantLoopEvent {
  const AssistantToolFinished(
    this.id,
    this.name, {
    this.projection,
    this.error,
  });
  final String id;
  final String name;

  /// The rows the model read, for the result chips; null on an error.
  final AssistantProjection? projection;
  final String? error;
}

/// How a [AssistantLoop.send] or [AssistantLoop.resume] ended.
enum AssistantLoopEnd {
  /// The model answered.
  answered,

  /// The round cap: the UI asks "Continue?" and calls [AssistantLoop.resume].
  roundCap,

  /// The user pressed Stop.
  stopped,

  /// A refusal, a `max_tokens` stop, an unknown stop reason or an empty
  /// reply: nothing was run.
  discarded,

  /// The reply broke off, or could not be read: nothing was run.
  interrupted,

  /// The server refused the turn ([AssistantLoop.lastRefusal] says why).
  refused,

  /// The model asked for one or more changes: each waits in
  /// [AssistantLoop.pendingWrites] until the user approves or declines it.
  awaitingApproval,
}

/// Runs a conversation: model turns through [model], reads through [tools],
/// what the app answers itself through [device], each tool call validated and mapped by `mapAssistantToolCall` and its
/// result projected before the model reads it.
///
/// One loop per conversation and company; it is not reentrant — the UI sends
/// again only after a run ended.
class AssistantLoop {
  AssistantLoop({
    required this.model,
    required this.tools,
    required this.projector,
    required this.toolsHash,
    required this.phase,
    this.device,
    AssistantTranscript? transcript,
    this.maxRounds = 12,
    this.maxParallelReads = 4,
    Date Function()? today,
    AssistantPaymentTypes Function()? paymentTypes,
    AssistantCodes Function()? codes,
  }) : transcript = transcript ?? AssistantTranscript(),
       _today = today ?? Date.today,
       _paymentTypes = paymentTypes,
       _codes = codes;

  /// The ways a payment is made, by what the user calls them.
  final AssistantPaymentTypes Function()? _paymentTypes;

  /// Currencies and countries, by their codes.
  final AssistantCodes Function()? _codes;

  /// This device's day, which a change's dates are checked against.
  final Date Function() _today;

  final AssistantModelPort model;
  final AssistantToolPort tools;

  /// Runs the tools the app answers itself; null where it can't.
  final AssistantDevicePort? device;
  final AssistantResultProjector projector;

  /// The tool set this conversation started with; pinned for its life.
  final String toolsHash;
  final AssistantPhase phase;
  final AssistantTranscript transcript;
  final int maxRounds;
  final int maxParallelReads;

  AssistantModelStream? _stream;

  /// The last stop, until the server has made it: nothing is sent before.
  Future<void>? _stopping;

  /// What the server has not taken yet, which the next message carries
  /// ([send]) or [resume] sends: a message it refused, or results no reply
  /// has been asked for. Never dropped, as it may say how a change went.
  AssistantRequest? _unsent;

  /// The server may have taken [_unsent] after all.
  bool _mayHaveLanded = false;

  /// What goes after [_unsent], which must be settled first.
  AssistantRequest? _next;

  /// The user's words the server has not taken.
  String get unsentText => [
    _unsent?.text ?? '',
    _next?.text ?? '',
  ].where((t) => t.isNotEmpty).join('\n\n');

  /// Results for the last turn's tool calls, held while its changes wait
  /// (and, when every change was declined, until the user's next message).
  final List<AssistantToolResult> _held = [];
  final List<AssistantPendingWrite> _pending = [];
  final Set<String> _approved = {};

  /// The changes waiting for the user, in the order the model asked.
  List<AssistantPendingWrite> get pendingWrites => List.unmodifiable(_pending);
  bool _stopRequested = false;

  /// Why, as the calls it left open are answered.
  String _stopReason = _userStopped;
  static const String _userStopped = 'The user stopped the reply.';

  /// Completes when the user stops the run: a tool still at work is no longer
  /// waited for.
  Completer<void> _stopped = Completer<void>();
  bool _running = false;

  /// The server's refusal when a run ended [AssistantLoopEnd.refused].
  AssistantModelRefused? lastRefusal;

  /// The stop reason when a run ended [AssistantLoopEnd.discarded].
  String? lastDiscardReason;

  bool get isRunning => _running;

  /// Running the model's calls, rather than waiting for its reply.
  bool get isLookingUp => _lookingUp;
  bool _lookingUp = false;

  /// Sends the user's message and runs until the model answers.
  Future<AssistantLoopEnd> send(
    String text, {
    String? context,
    required void Function(AssistantLoopEvent) onEvent,
  }) {
    if (_running) throw StateError('A run is already in progress');
    // A change still waiting is declined by the new message (the composer
    // says so); results already held ride along before the text.
    final results = transcript.answer(
      _held,
      unansweredReason: 'Not done: the user sent a new message instead.',
    );
    _clearWrites();
    transcript.said(text);
    return _run(
      onEvent,
      AssistantRequest(text: text, context: context ?? '', results: results),
    );
  }

  /// Sends what the server has not taken yet (a message it refused, or the
  /// results the round cap held back); else asks for the last reply again.
  ///
  /// [stopping] first stops that reply, another app's.
  Future<AssistantLoopEnd> resume({
    required void Function(AssistantLoopEvent) onEvent,
    String? stopping,
  }) => _run(onEvent, null, stopping: stopping);

  /// Records what became of the pending change [toolUseId]: [result] is the
  /// outcome the model reads (done, failed, declined, opened in the editor).
  /// [approved] is true when the user approved it, whatever its outcome.
  ///
  /// Returns true once no change is left waiting.
  bool settleWrite(
    String toolUseId,
    AssistantToolResult result, {
    required bool approved,
  }) {
    final i = _pending.indexWhere((w) => w.toolUseId == toolUseId);
    if (i < 0 || result.toolUseId != toolUseId) {
      throw ArgumentError('No pending change $toolUseId');
    }
    _pending.removeAt(i);
    _held.add(result);
    if (approved) _approved.add(toolUseId);
    return _pending.isEmpty;
  }

  /// Whether the model should hear about the settled changes now: true when
  /// the user approved at least one. A decline costs no model call; its
  /// result rides with the next message.
  bool get continuesAfterWrites => _pending.isEmpty && _approved.isNotEmpty;

  /// Sends the settled changes' results and runs until the model answers
  /// (a sentence; the app shows its own receipt).
  Future<AssistantLoopEnd> continueAfterWrites({
    required void Function(AssistantLoopEvent) onEvent,
  }) {
    if (_running) throw StateError('A run is already in progress');
    if (!continuesAfterWrites) throw StateError('Nothing to continue');
    final results = transcript.answer(_held);
    _clearWrites();
    return _run(onEvent, AssistantRequest(results: results));
  }

  void _clearWrites() {
    _held.clear();
    _pending.clear();
    _approved.clear();
  }

  /// Gives the user's unsent words back, for a conversation that takes no
  /// more: nothing of it is sent again.
  String takeBack() {
    final text = unsentText;
    _unsent = _next = null;
    _mayHaveLanded = false;
    return text;
  }

  /// Deletes the conversation from the server.
  void forget() => model.forget();

  /// Stops the run: the reply is stopped and no further call starts.
  /// [reason] is what the model reads of the calls it leaves open, the user's
  /// own stop unless given.
  void stop({String? reason}) {
    _stopRequested = true;
    _stopReason = reason ?? _userStopped;
    if (!_stopped.isCompleted) _stopped.complete();
    _stopping = _stream?.stop() ?? _stopping;
  }

  Future<AssistantLoopEnd> _run(
    void Function(AssistantLoopEvent) emit,
    AssistantRequest? next, {
    String? stopping,
  }) async {
    if (_running) throw StateError('A run is already in progress');
    _running = true;
    _stopRequested = false;
    _stopped = Completer<void>();
    lastRefusal = null;
    lastDiscardReason = null;
    try {
      if (next != null) _next = _next?.followedBy(next) ?? next;
      final last = _stopping;
      if (last != null) {
        _stopping = null;
        if (await _stoppedDuring(last)) return AssistantLoopEnd.stopped;
      }
      if (stopping != null) await model.stop(stopping);
      if (await _stoppedDuring(_settle())) return AssistantLoopEnd.stopped;
      for (var round = 1; round <= maxRounds; round++) {
        if (_stopRequested) return AssistantLoopEnd.stopped;
        emit(AssistantTurnStarted(round));
        final asking = _ask();
        final stream = await Future.any<AssistantModelStream?>([
          asking,
          _stopped.future.then((_) => null),
        ]);
        // Stop pressed while it was being sent: that can't be cut short, but
        // need not be waited for. Once it has been, its reply is stopped.
        if (stream == null || _stopRequested) {
          _stopping = asking.then((s) => s.stop()).catchError((Object _) {});
          return AssistantLoopEnd.stopped;
        }
        _stream = stream;
        await for (final text in stream.text) {
          emit(AssistantTextArrived(text));
        }
        final reply = await stream.reply;
        _stream = null;
        if (_stopRequested) return AssistantLoopEnd.stopped;

        switch (reply.status) {
          case AssistantReplyStatus.done:
            break;
          case AssistantReplyStatus.stopped:
            return AssistantLoopEnd.interrupted;
          case AssistantReplyStatus.refused:
            transcript.declined();
            lastDiscardReason = 'refusal';
            return AssistantLoopEnd.discarded;
          case AssistantReplyStatus.failed:
            final error = reply.errorType;
            if (error == null) {
              lastDiscardReason = reply.stopReason;
              return AssistantLoopEnd.discarded;
            }
            // It broke off partway.
            if (error == 'upstream_unavailable' && reply.retryAfter == null) {
              return AssistantLoopEnd.interrupted;
            }
            lastRefusal = AssistantModelRefused(
              error,
              retryAfter: reply.retryAfter,
            );
            return AssistantLoopEnd.refused;
        }

        transcript.replied(reply.toolUses);
        if (reply.toolUses.isEmpty) return AssistantLoopEnd.answered;

        emit(
          AssistantToolsCalled(
            changes: reply.toolUses.any(
              (use) => assistantTool(use.name)?.isWrite ?? false,
            ),
          ),
        );
        final results = await _runTools(reply.toolUses, emit);
        if (_pending.isNotEmpty && !_stopRequested) {
          _held.addAll(results);
          for (final w in _pending) {
            emit(AssistantWriteProposed(w));
          }
          return AssistantLoopEnd.awaitingApproval;
        }
        // Stopped while the turn ran: nothing is proposed.
        _pending.clear();
        _unsent = AssistantRequest(
          results: transcript.answer(
            results,
            unansweredReason: 'Not done. $_stopReason',
          ),
        );
        if (_stopRequested) return AssistantLoopEnd.stopped;
      }
      return AssistantLoopEnd.roundCap;
    } on AssistantModelRefused catch (e) {
      if (_stopRequested) return AssistantLoopEnd.stopped;
      lastRefusal = e;
      return AssistantLoopEnd.refused;
    } catch (_) {
      if (_stopRequested) return AssistantLoopEnd.stopped;
      return AssistantLoopEnd.interrupted;
    } finally {
      _stream = null;
      _running = false;
    }
  }

  /// Waits for [work], or only for Stop: the rest of it is then the next
  /// run's to wait for.
  Future<bool> _stoppedDuring(Future<void> work) async {
    await Future.any([work, _stopped.future]);
    if (_stopRequested) _stopping = work.catchError((Object _) {});
    return _stopRequested;
  }

  /// Makes [_next] what is sent, with what the server has not taken yet. That
  /// first goes again on its own if it may have landed, so that the server
  /// never takes it twice.
  Future<void> _settle() async {
    if (_next == null) return;
    final earlier = _unsent;
    if (earlier != null && _mayHaveLanded) {
      try {
        final stream = await model.send(earlier, toolsHash: toolsHash);
        _unsent = null;
        // Moved on from: whatever it says is not waited for.
        await stream.stop();
      } on AssistantModelRefused catch (e) {
        // It never did, so it goes with [next]; or there is still no telling.
        if (!e.fromServer) rethrow;
      }
      _mayHaveLanded = false;
    }
    // As it is now: more may have been said meanwhile.
    final next = _next;
    if (next == null) return;
    _unsent = _unsent?.followedBy(next) ?? next;
    _next = null;
  }

  /// Sends what the server has not taken yet, or asks for the last reply
  /// again.
  Future<AssistantModelStream> _ask() async {
    final request = _unsent;
    if (request == null) return model.retry();
    try {
      final stream = await model.send(request, toolsHash: toolsHash);
      _unsent = null;
      _mayHaveLanded = false;
      return stream;
    } on AssistantModelRefused catch (e) {
      // A try that was never sent says nothing of an earlier one.
      _mayHaveLanded = e.mayHaveLanded || (_mayHaveLanded && !e.fromServer);
      rethrow;
    } catch (_) {
      _mayHaveLanded = true;
      rethrow;
    }
  }

  /// Runs the reads, and turns each valid write into a pending change
  /// (which has no result yet). Results come back in call order.
  Future<List<AssistantToolResult>> _runTools(
    List<AssistantToolUse> uses,
    void Function(AssistantLoopEvent) emit,
  ) async {
    _lookingUp = true;
    try {
      return await _runEach(uses, emit);
    } finally {
      _lookingUp = false;
    }
  }

  Future<List<AssistantToolResult>> _runEach(
    List<AssistantToolUse> uses,
    void Function(AssistantLoopEvent) emit,
  ) async {
    final results = List<AssistantToolResult?>.filled(uses.length, null);
    final reads = <int>[];
    for (final (i, use) in uses.indexed) {
      if (assistantTool(use.name)?.isWrite ?? false) {
        results[i] = _proposeWrite(use, emit);
      } else {
        reads.add(i);
      }
    }
    var next = 0;

    Future<void> worker() async {
      while (next < reads.length) {
        final i = reads[next++];
        results[i] = await _runTool(uses[i], emit);
      }
    }

    await Future.wait([
      for (var w = 0; w < maxParallelReads && w < reads.length; w++) worker(),
    ]);
    return [
      for (final r in results)
        if (r != null) r,
    ];
  }

  /// A write is validated and mapped now and run only after the user
  /// approves it. Returns its error result, or null when it is pending.
  AssistantToolResult? _proposeWrite(
    AssistantToolUse use,
    void Function(AssistantLoopEvent) emit,
  ) {
    final McpCall call;
    try {
      call = mapAssistantToolCall(
        use.name,
        use.input,
        phase: phase,
        today: _today(),
        paymentTypes: _paymentTypes?.call() ?? AssistantPaymentTypes.none,
        codes: _codes?.call() ?? AssistantCodes.none,
      );
    } on AssistantToolRefusal catch (e) {
      emit(AssistantToolFinished(use.id, use.name, error: e.message));
      return AssistantToolResult(
        toolUseId: use.id,
        content: e.message,
        isError: true,
      );
    }
    _pending.add(
      AssistantPendingWrite(
        toolUseId: use.id,
        name: use.name,
        call: call,
        input: switch (use.input) {
          final Map<Object?, Object?> map => map.cast<String, Object?>(),
          _ => const {},
        },
        tainted: taintedValues(
          candidate: assistantStringsIn(call.data),
          userText: transcript.userTypedText,
          strict: true,
        ),
      ),
    );
    return null;
  }

  Future<AssistantToolResult> _runTool(
    AssistantToolUse use,
    void Function(AssistantLoopEvent) emit,
  ) async {
    AssistantToolResult fail(String message) {
      emit(AssistantToolFinished(use.id, use.name, error: message));
      return AssistantToolResult(
        toolUseId: use.id,
        content: message,
        isError: true,
      );
    }

    if (_stopRequested) return fail(_stopReason);
    emit(AssistantToolRunning(use.id, use.name));

    // A stopped reply answers at once, whatever its tools are still doing: a
    // lookup takes seconds, a report a minute.
    final stopped = _stopped.future;
    final (projection, error) = await Future.any([
      _answer(use, stopped),
      stopped.then((_) => (null, _stopReason)),
    ]);
    if (projection == null) return fail(error!);
    emit(AssistantToolFinished(use.id, use.name, projection: projection));
    return AssistantToolResult(
      toolUseId: use.id,
      content: projection.modelJson,
    );
  }

  /// What [use] answers, projected, or why it doesn't. Never throws.
  Future<(AssistantProjection?, String?)> _answer(
    AssistantToolUse use,
    Future<void> stopped,
  ) async {
    try {
      if (assistantTool(use.name)?.isDevice ?? false) {
        final call = mapAssistantDeviceCall(use.name, use.input, phase: phase);
        return switch (await device?.run(call, stopped: stopped)) {
          null => (null, 'This app version cannot run it.'),
          // Like an answer's: it may quote what it read.
          AssistantDeviceRefused(:final message) => (
            null,
            assistantScrubText(
              message,
              max: AssistantResultProjector.maxMetaLength,
            ),
          ),
          AssistantDeviceAnswered(:final answer) => _project(
            () => projector.projectAnswer(answer),
          ),
        };
      }
      final call = mapAssistantToolCall(
        use.name,
        use.input,
        phase: phase,
        today: _today(),
      );
      return switch (await tools.run(call)) {
        AssistantToolFailed(:final message) => (null, message),
        AssistantToolSucceeded(:final body) => _project(
          () => projector.project(call, body, tool: use.name),
        ),
      };
    } on AssistantToolRefusal catch (e) {
      return (null, e.message);
    } catch (_) {
      // A port is meant to turn failures into outcomes; one that throws
      // must not end the run with this call unanswered.
      return (null, 'The lookup failed.');
    }
  }

  static (AssistantProjection?, String?) _project(
    AssistantProjection Function() read,
  ) {
    try {
      return (read(), null);
    } catch (_) {
      return (null, 'The result could not be read.');
    }
  }
}
