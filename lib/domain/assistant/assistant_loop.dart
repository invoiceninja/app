import 'dart:async';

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

/// One turn's events (`event`, `data`), and the way to stop it.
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
  const AssistantToolFailed(this.message);
  final String message;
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

class AssistantToolRunning extends AssistantLoopEvent {
  const AssistantToolRunning(this.id, this.name);
  final String id;
  final String name;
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

  /// A refusal, a `max_tokens` stop or an unknown stop reason: nothing was
  /// stored or run.
  discarded,

  /// The stream broke or reported an error: nothing was stored or run.
  interrupted,

  /// The server refused the turn ([AssistantLoop.lastRefusal] says why).
  refused,
}

/// Runs a conversation: model turns through [model], reads through [tools],
/// each tool call validated and mapped by `mapAssistantToolCall` and its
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
    AssistantTranscript? transcript,
    this.maxRounds = 12,
    this.maxParallelReads = 4,
  }) : transcript = transcript ?? AssistantTranscript();

  final AssistantModelPort model;
  final AssistantToolPort tools;
  final AssistantResultProjector projector;

  /// The tool set this conversation started with; pinned for its life.
  final String toolsHash;
  final AssistantPhase phase;
  final AssistantTranscript transcript;
  final int maxRounds;
  final int maxParallelReads;

  AssistantModelStream? _stream;
  bool _stopRequested = false;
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
    transcript.addUserTurn(
      text: text,
      context: context,
      unansweredReason: 'The user sent a new message instead.',
    );
    return _run(onEvent);
  }

  /// Runs another round after [AssistantLoopEnd.roundCap].
  Future<AssistantLoopEnd> resume({
    required void Function(AssistantLoopEvent) onEvent,
  }) => _run(onEvent);

  /// Stops the run: the stream is cancelled and no further call starts.
  void stop() {
    _stopRequested = true;
    _stream?.cancel();
  }

  Future<AssistantLoopEnd> _run(void Function(AssistantLoopEvent) emit) async {
    if (_running) throw StateError('A run is already in progress');
    _running = true;
    _stopRequested = false;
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

        final results = await _runTools(outcome.toolUses, emit);
        transcript.addUserTurn(results: results);
        if (_stopRequested) return AssistantLoopEnd.stopped;
      }
      return AssistantLoopEnd.roundCap;
    } finally {
      _running = false;
    }
  }

  Future<List<AssistantToolResult>> _runTools(
    List<AssistantToolUse> uses,
    void Function(AssistantLoopEvent) emit,
  ) async {
    final results = List<AssistantToolResult?>.filled(uses.length, null);
    var next = 0;

    Future<void> worker() async {
      while (next < uses.length) {
        final i = next++;
        results[i] = await _runTool(uses[i], emit);
      }
    }

    await Future.wait([
      for (var w = 0; w < maxParallelReads && w < uses.length; w++) worker(),
    ]);
    return [for (final r in results) r!];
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

    if (_stopRequested) return fail('The user stopped the reply.');
    emit(AssistantToolRunning(use.id, use.name));

    final McpCall call;
    try {
      call = mapAssistantToolCall(use.name, use.input, phase: phase);
    } on AssistantToolRefusal catch (e) {
      return fail(e.message);
    }
    if (assistantTool(use.name)!.isWrite) {
      // Phase 2 routes writes through the user's approval; until then a
      // write is never run, whatever the server offers.
      return fail('This change is not available here yet.');
    }

    final outcome = await tools.run(call);
    switch (outcome) {
      case AssistantToolFailed(:final message):
        return fail(message);
      case AssistantToolSucceeded(:final body):
        try {
          final projection = projector.project(call, body);
          emit(AssistantToolFinished(use.id, use.name, projection: projection));
          return AssistantToolResult(
            toolUseId: use.id,
            content: projection.modelJson,
          );
        } on FormatException {
          return fail('The result could not be read.');
        }
    }
  }
}
