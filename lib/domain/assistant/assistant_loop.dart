import 'dart:async';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_device_tools.dart';
import 'package:admin/domain/assistant/assistant_record.dart';
import 'package:admin/domain/assistant/assistant_stream_assembler.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_transcript.dart';
import 'package:admin/domain/assistant/result_projector.dart';

/// Opens one model turn on the server's proxy. Implemented over
/// `AssistantApi`; the eval harness and tests pass their own.
abstract interface class AssistantModelPort {
  /// Throws [AssistantModelRefused] when the server will not start the turn.
  Future<AssistantModelStream> open({
    required String messagesJson,
    required String toolsHash,
  });
}

/// One turn's events (`event`, `data`), and the way to stop it. The events
/// may fail with [AssistantModelRefused] (refused after it was accepted, read
/// like a refused [AssistantModelPort.open]); any other error interrupts the
/// turn.
abstract interface class AssistantModelStream {
  Stream<({String? event, String data})> get events;
  void cancel();
}

/// The server refused to start a turn; [code] is its `error_type`.
class AssistantModelRefused implements Exception {
  const AssistantModelRefused(this.code, {this.retryAfter});
  final String code;
  final Duration? retryAfter;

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

/// The reply restarted on a fallback model; text shown so far stays.
class AssistantFellBack extends AssistantLoopEvent {
  const AssistantFellBack();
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
  /// reply: nothing was stored or run.
  discarded,

  /// The stream broke or reported an error: nothing was stored or run.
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

  /// Sends the user's message and runs until the model answers.
  Future<AssistantLoopEnd> send(
    String text, {
    String? context,
    required void Function(AssistantLoopEvent) onEvent,
  }) {
    if (_running) throw StateError('A run is already in progress');
    // A change still waiting is declined by the new message (the composer
    // says so); results already held ride along before the text.
    transcript.addUserTurn(
      text: text,
      context: context,
      results: List.of(_held),
      unansweredReason: 'Not done: the user sent a new message instead.',
    );
    _clearWrites();
    return _run(onEvent);
  }

  /// Runs another round after [AssistantLoopEnd.roundCap].
  Future<AssistantLoopEnd> resume({
    required void Function(AssistantLoopEvent) onEvent,
  }) => _run(onEvent);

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
    transcript.addUserTurn(results: List.of(_held));
    _clearWrites();
    return _run(onEvent);
  }

  void _clearWrites() {
    _held.clear();
    _pending.clear();
    _approved.clear();
  }

  /// Stops the run: the stream is cancelled and no further call starts.
  /// [reason] is what the model reads of the calls it leaves open, the user's
  /// own stop unless given.
  void stop({String? reason}) {
    _stopRequested = true;
    _stopReason = reason ?? _userStopped;
    if (!_stopped.isCompleted) _stopped.complete();
    _stream?.cancel();
  }

  Future<AssistantLoopEnd> _run(void Function(AssistantLoopEvent) emit) async {
    if (_running) throw StateError('A run is already in progress');
    _running = true;
    _stopRequested = false;
    _stopped = Completer<void>();
    lastRefusal = null;
    lastDiscardReason = null;
    try {
      for (var round = 1; round <= maxRounds; round++) {
        if (_stopRequested) return AssistantLoopEnd.stopped;
        emit(AssistantTurnStarted(round));
        final assembler = AssistantStreamAssembler();
        try {
          _stream = await model.open(
            messagesJson: transcript.encodeMessages(),
            toolsHash: toolsHash,
          );
        } on AssistantModelRefused catch (e) {
          lastRefusal = e;
          return AssistantLoopEnd.refused;
        }
        // Stop pressed while the turn was opening: there was no stream to
        // cancel then, so cancel it now rather than read and pay for it.
        if (_stopRequested) {
          _stream?.cancel();
          _stream = null;
          return AssistantLoopEnd.stopped;
        }
        try {
          await for (final e in _stream!.events) {
            final update = assembler.add(e.event, e.data);
            switch (update) {
              case AssistantTextDelta(:final delta):
                emit(AssistantTextArrived(delta));
              case AssistantFallbackStarted():
                emit(const AssistantFellBack());
              case AssistantToolStarted():
              case AssistantThinkingDelta():
              case AssistantStreamFailed():
              case null:
                break;
            }
          }
        } on AssistantModelRefused catch (e) {
          // The turn was accepted, then refused upstream before it streamed
          // (the server's `refused` outcome): the same as a refused open.
          if (_stopRequested) return AssistantLoopEnd.stopped;
          lastRefusal = e;
          return AssistantLoopEnd.refused;
        } catch (_) {
          if (_stopRequested) return AssistantLoopEnd.stopped;
          return AssistantLoopEnd.interrupted;
        } finally {
          _stream = null;
        }
        if (_stopRequested) return AssistantLoopEnd.stopped;
        if (!assembler.isComplete) return AssistantLoopEnd.interrupted;

        final outcome = transcript.addAssistantTurn(
          assembler.blocks,
          stopReason: assembler.stopReason,
        );
        if (!outcome.stored) {
          lastDiscardReason = assembler.stopReason;
          return AssistantLoopEnd.discarded;
        }
        if (outcome.toolUses.isEmpty) return AssistantLoopEnd.answered;

        emit(
          AssistantToolsCalled(
            changes: outcome.toolUses.any(
              (use) => assistantTool(use.name)?.isWrite ?? false,
            ),
          ),
        );
        final results = await _runTools(outcome.toolUses, emit);
        if (_pending.isNotEmpty) {
          if (_stopRequested) {
            // Stop while the turn ran: nothing is proposed.
            _pending.clear();
            transcript.addUserTurn(
              results: results,
              unansweredReason: 'Not done. $_stopReason',
            );
            return AssistantLoopEnd.stopped;
          }
          _held.addAll(results);
          for (final w in _pending) {
            emit(AssistantWriteProposed(w));
          }
          return AssistantLoopEnd.awaitingApproval;
        }
        transcript.addUserTurn(results: results);
        if (_stopRequested) return AssistantLoopEnd.stopped;
      }
      return AssistantLoopEnd.roundCap;
    } finally {
      _running = false;
    }
  }

  /// Runs the reads, and turns each valid write into a pending change
  /// (which has no result yet). Results come back in call order.
  Future<List<AssistantToolResult>> _runTools(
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
