import 'package:flutter/foundation.dart';

import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/result_projector.dart';

/// The assistant panel's state for one conversation in one company
/// (docs/ai-assistant.md § ViewModel).
///
/// It owns the [AssistantLoop] and turns its events into the transcript the
/// panel draws: the user's messages, each reply as it streams with its tool
/// rows, and one notice when a run ends any way but answered. The panel's
/// controllers live with the panel; nothing here touches a widget.
class AssistantViewModel extends ChangeNotifier {
  AssistantViewModel({
    required AssistantLoop Function() newLoop,
    required this.contextBlock,
  }) : _newLoop = newLoop,
       _loop = newLoop();

  final AssistantLoop Function() _newLoop;
  AssistantLoop _loop;

  /// The `<context>` block for the next message (date, timezone, currency,
  /// locale, and the record on screen when the user kept that chip).
  final String Function() contextBlock;

  final List<AssistantItem> _items = [];
  bool _disposed = false;

  List<AssistantItem> get items => List.unmodifiable(_items);

  bool get isWorking => _loop.isRunning;

  /// The round cap paused the run; [continueRun] resumes it.
  bool get canContinue {
    final last = _items.lastOrNull;
    return last is AssistantReplyItem &&
        last.notice == AssistantNotice.roundCap;
  }

  /// Every result set the model read, by its `[[results:rN]]` ref.
  AssistantProjection? result(String ref) {
    for (final item in _items) {
      if (item is AssistantReplyItem) {
        final found = item.results[ref];
        if (found != null) return found;
      }
    }
    return null;
  }

  /// Sends [text]. Ignored while a run is going or for blank text.
  Future<void> send(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || isWorking) return;
    _items
      ..add(AssistantUserItem(trimmed))
      ..add(AssistantReplyItem());
    _changed();
    await _run(
      () => _loop.send(trimmed, context: contextBlock(), onEvent: _onEvent),
    );
  }

  /// Resumes after the round cap.
  Future<void> continueRun() async {
    if (!canContinue || isWorking) return;
    _items.add(AssistantReplyItem());
    _changed();
    await _run(() => _loop.resume(onEvent: _onEvent));
  }

  /// Stops the reply in flight. Closing the panel does not call this.
  void stop() => _loop.stop();

  /// Starts over: the old conversation is stopped and forgotten.
  void newChat() {
    _loop.stop();
    _loop = _newLoop();
    _items.clear();
    _changed();
  }

  Future<void> _run(Future<AssistantLoopEnd> Function() run) async {
    final reply = _items.last as AssistantReplyItem;
    AssistantLoopEnd end;
    try {
      end = await run();
    } catch (_) {
      end = AssistantLoopEnd.interrupted;
    }
    reply
      ..streaming = false
      ..notice = _noticeFor(end);
    for (final tool in reply.tools) {
      if (tool.state == AssistantToolState.running) {
        tool.state = AssistantToolState.failed;
      }
    }
    _changed();
  }

  AssistantNotice? _noticeFor(AssistantLoopEnd end) => switch (end) {
    AssistantLoopEnd.answered => null,
    AssistantLoopEnd.roundCap => AssistantNotice.roundCap,
    AssistantLoopEnd.stopped => AssistantNotice.stopped,
    AssistantLoopEnd.interrupted => AssistantNotice.interrupted,
    AssistantLoopEnd.discarded => switch (_loop.lastDiscardReason) {
      'refusal' => AssistantNotice.refusal,
      'max_tokens' => AssistantNotice.tooLong,
      _ => AssistantNotice.error,
    },
    AssistantLoopEnd.refused => _refusalNotice(_loop.lastRefusal?.code),
  };

  static AssistantNotice _refusalNotice(String? code) => switch (code) {
    'budget_exhausted' => AssistantNotice.limit,
    'rate_limited' ||
    'stream_in_progress' ||
    'upstream_busy' => AssistantNotice.busy,
    'assistant_disabled' => AssistantNotice.off,
    'consent_required' => AssistantNotice.consentRequired,
    'plan_required' => AssistantNotice.planRequired,
    'too_long' => AssistantNotice.tooLong,
    'client_too_old' => AssistantNotice.updateApp,
    'offline' => AssistantNotice.offline,
    'company_switched' => AssistantNotice.companySwitched,
    _ => AssistantNotice.error,
  };

  void _onEvent(AssistantLoopEvent event) {
    final reply = _items.last;
    if (reply is! AssistantReplyItem) return;
    switch (event) {
      case AssistantTurnStarted():
        reply.streaming = true;
      case AssistantTextArrived(:final delta):
        reply.text.write(delta);
      case AssistantFellBack():
        break;
      case AssistantToolRunning(:final id, :final name):
        reply.tools.add(AssistantToolRow(id: id, name: name));
      case AssistantToolFinished(:final id, :final projection, :final error):
        final row = reply.tools.where((t) => t.id == id).firstOrNull;
        if (row != null) {
          row
            ..state = error == null
                ? AssistantToolState.done
                : AssistantToolState.failed
            ..count = projection?.rows.length;
        }
        if (projection != null) reply.results[projection.ref] = projection;
    }
    _changed();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _loop.stop();
    super.dispose();
  }
}

sealed class AssistantItem {}

class AssistantUserItem extends AssistantItem {
  AssistantUserItem(this.text);
  final String text;
}

class AssistantReplyItem extends AssistantItem {
  final StringBuffer text = StringBuffer();
  final List<AssistantToolRow> tools = [];
  final Map<String, AssistantProjection> results = {};

  /// Waiting for, or receiving, the model's reply.
  bool streaming = true;

  /// Set when the run ended any way but answered.
  AssistantNotice? notice;
}

enum AssistantToolState { running, done, failed }

class AssistantToolRow {
  AssistantToolRow({required this.id, required this.name});
  final String id;

  /// The curated tool, for its "Looking up invoices…" / "Read 12 invoices".
  final String name;
  AssistantToolState state = AssistantToolState.running;

  /// Rows read, once done.
  int? count;
}

/// Why a run ended without an answer; each maps to one string of the copy
/// deck (`assistant_*`).
enum AssistantNotice {
  roundCap,
  stopped,
  interrupted,
  refusal,
  tooLong,
  limit,
  busy,
  off,
  consentRequired,
  planRequired,
  updateApp,
  offline,
  companySwitched,
  error,
}
