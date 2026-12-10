import 'dart:async';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/services/templates_api.dart';
import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_device_records.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_markup.dart';
import 'package:admin/domain/assistant/assistant_preamble.dart';
import 'package:admin/domain/assistant/assistant_record.dart';
import 'package:admin/domain/assistant/assistant_suggestions.dart';
import 'package:admin/domain/assistant/assistant_transcript.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/ui/core/utils/haptics.dart';
import 'package:flutter/foundation.dart';

/// Reads the email [plan] sends [record]'s client, as the server renders it:
/// nothing is sent, saved or marked, and the model isn't asked.
typedef AssistantEmailReader =
    Future<TemplatePreview> Function(
      AssistantBulkPlan plan,
      AssistantDocFacts record,
    );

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
    this.onRefused,
    this.runWrite,
    this.loadCard,
    this.readEmail,
    this.loadRecords,
  }) : _newLoop = newLoop,
       _loop = newLoop();

  /// Told the server's `error_type` when it refuses a turn, so the app can
  /// follow it (a withdrawn consent brings the consent sheet back).
  final void Function(String code)? onRefused;

  /// Runs a change the user approved; null where this build makes none.
  final AssistantWriteRunner? runWrite;

  /// Reads what a proposed change's card shows.
  final AssistantCardLoader? loadCard;

  /// Reads an email a card would send, for its Preview.
  final AssistantEmailReader? readEmail;

  /// Reads records from this device (`type:id` to what it knows), to name
  /// the ones a reply links; `fetchMissing` asks the server for the rest.
  final Future<Map<String, AssistantRecordInfo>> Function(
    Set<AssistantRecordRef> refs, {
    bool fetchMissing,
  })?
  loadRecords;

  final AssistantLoop Function() _newLoop;
  AssistantLoop _loop;

  /// The `<context>` block for the next message (date, timezone, currency,
  /// locale, and the record on screen when the user kept that chip).
  final String Function(String? screen) contextBlock;

  final List<AssistantItem> _items = [];
  bool _disposed = false;

  List<AssistantItem> get items => List.unmodifiable(_items);

  /// A reply is streaming, or an approved change is being made — the
  /// composer waits either way.
  bool get isWorking => _loop.isRunning || _writing > 0;

  /// A reply is streaming — the one thing Stop stops. A change being made
  /// can't be stopped.
  bool get isStreaming => _loop.isRunning;

  /// An approved change is being made: New chat waits for it, so its
  /// outcome is never dropped.
  bool get isWriting => _writing > 0;

  int _writing = 0;

  /// A change waits for the user: sending a message now declines it.
  bool get hasWaitingChange =>
      _cards().any((c) => c.state == AssistantWriteState.waiting);

  Iterable<AssistantWriteCard> _cards() sync* {
    for (final item in _items) {
      if (item is AssistantReplyItem) yield* item.writes;
    }
  }

  /// What the user is typing: it outlives the composer, which the panel
  /// rebuilds (dock ↔ sheet, the sheet closed and opened, the phone page).
  String draft = '';

  /// The record the user asked about from its menu ("Ask about this"), which
  /// the next messages are about until they take its chip away or go on to
  /// another record.
  AssistantRecordRef? get attached => _attached;
  AssistantRecordRef? _attached;

  /// It was attached and nothing has been said since: what there is to ask
  /// about it is offered.
  bool get isAttachedNew => _attached != null && _attachedNew;
  bool _attachedNew = false;

  /// What was on screen then.
  AssistantRecordRef? _attachedOver;

  /// Attaches [record], asked about while [over] was on screen.
  void attach(AssistantRecordRef record, {AssistantRecordRef? over}) {
    if (_closed) return;
    _attached = record;
    _attachedOver = over;
    _attachedNew = true;
    _changed();
    unawaited(readRecords({record}));
  }

  /// The user is looking at [onScreen] now: another record than the one they
  /// asked about, or than they were on then, is what they mean from here on.
  void look(AssistantRecordRef? onScreen) {
    if (onScreen == null ||
        onScreen == _attached ||
        onScreen == _attachedOver) {
      return;
    }
    detach();
  }

  void detach() {
    if (_attached == null) return;
    _attached = null;
    _changed();
  }

  /// Where the transcript was left, which outlives it: the panel is closed
  /// and opened, and another chat is come back from ([undoNewChat]).
  AssistantReadingPlace? place;

  bool _retired = false;

  /// This conversation is going (a company switch, a sign-out) once the
  /// change it is making settles: that change finishes and is logged, but
  /// nothing more is asked of the model.
  void retire() {
    _retired = true;
    _putAway = null;
    _loop.stop();
  }

  /// Retired or disposed: nothing new starts (a composer or card still
  /// mounted for a frame can't send, approve, retry or continue).
  bool get _closed => _retired || _disposed;

  /// Set by the app while a company switch or sign-out is under way: no
  /// change may start, since it would run under a token about to go.
  bool Function()? changesHeld;

  /// Whether a change may start now (the card's button reads this too).
  bool get mayApprove => !_closed && !(changesHeld?.call() ?? false);

  /// Set by the mounted composer: puts the caret in it (Cmd/Ctrl+J).
  VoidCallback? focusComposer;

  /// Set by the mounted composer: puts [text] in it, caret at the end, for
  /// the user to finish (the "Create an invoice for…" starter).
  void Function(String text)? fillComposer;

  /// Whether this conversation can propose changes (create, mark paid,
  /// email) — what the empty state and "What can it do?" describe.
  bool get proposesChanges => runWrite != null;

  /// Messages sent; the transcript scrolls to the newest on each.
  int get sends => _sends;
  int _sends = 0;

  /// The newest change still waiting, which Cmd/Ctrl+Enter in the composer
  /// approves (the button shows that chord).
  AssistantWriteCard? get latestWaitingCard {
    for (final card in _cards().toList().reversed) {
      if (card.state == AssistantWriteState.waiting) return card;
    }
    return null;
  }

  /// The tool set this conversation pins, for a support report.
  String get toolsHash => _loop.toolsHash;

  /// The user's last message, which ↑ in an empty composer brings back.
  String? get lastUserText {
    for (final item in _items.reversed) {
      if (item is AssistantUserItem) return item.text;
    }
    return null;
  }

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

  /// A message is waiting for the reply it stops to end.
  bool get isInterrupting => _interrupting;
  bool _interrupting = false;

  /// Sends [text], about [screen] (`invoice <id>`) when the user kept the
  /// chip for the record on screen. Ignored for blank text, while a change is
  /// being made, and while a reply is written, unless it [interrupts] that:
  /// the reply is stopped first. Where this chat takes no more, it starts
  /// another.
  Future<void> send(
    String text, {
    String? screen,
    bool interrupts = false,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || isWriting || _interrupting || _closed) return;
    if (isStreaming) {
      if (!interrupts) return;
      final loop = _loop;
      _interrupting = true;
      loop.stop();
      _changed();
      await _lastRun;
      _interrupting = false;
      if (_closed) return;
      if (!identical(loop, _loop)) {
        // New chat meanwhile: what was typed waits there.
        _giveBack(trimmed);
        return;
      }
    }
    if (identical(_over, _loop)) newChat();
    // The loop answers a change still waiting as declined by this message; one
    // that couldn't be approved is answered with why.
    for (final card in _cards()) {
      if (card.state == AssistantWriteState.waiting) {
        card.state = AssistantWriteState.declined;
        if (card.blockedText != null) {
          _loop.settleWrite(
            card.write.toolUseId,
            _declined(card),
            approved: false,
          );
        }
      }
    }
    final reply = AssistantReplyItem();
    _sends++;
    _attachedNew = false;
    _putAway?.loop.forget();
    _putAway = null;
    _items
      ..add(AssistantUserItem(trimmed))
      ..add(reply);
    _changed();
    final loop = _loop;
    await _run(
      reply,
      loop,
      () => loop.send(
        trimmed,
        context: contextBlock(screen),
        onEvent: (e) => _onEvent(e, reply, loop),
      ),
    );
  }

  /// Whether the last reply failed in a way a second try can fix (the
  /// connection, a busy server): its notice offers Retry.
  bool get canRetry {
    final last = _items.lastOrNull;
    return last is AssistantReplyItem &&
        !isWorking &&
        const {
          AssistantNotice.interrupted,
          AssistantNotice.busy,
          AssistantNotice.paused,
          AssistantNotice.error,
          AssistantNotice.offline,
        }.contains(last.notice);
  }

  /// Tries the last message again: sent again if the server never took it,
  /// else its reply is asked for once more.
  Future<void> retry() async {
    if (!canRetry || _closed) return;
    await _retry();
  }

  /// Whether the last message waits for a reply written elsewhere (another
  /// device), which [stopOtherAndSend] stops.
  bool get canStopOther {
    final last = _items.lastOrNull;
    return last is AssistantReplyItem &&
        !isWorking &&
        last.notice == AssistantNotice.otherReply;
  }

  /// Stops that reply and sends the message.
  Future<void> stopOtherAndSend() async {
    final other = _loop.lastRefusal?.messageId;
    if (!canStopOther || _closed || other == null) return;
    await _retry(stopping: other);
  }

  Future<void> _retry({String? stopping}) async {
    final loop = _loop;
    final reply = AssistantReplyItem();
    final mayBeEmpty = switch (_items.lastOrNull) {
      AssistantReplyItem(:final mayBeEmpty) => mayBeEmpty,
      _ => false,
    };
    _items.add(reply);
    _changed();
    await _run(
      reply,
      loop,
      () => loop.resume(
        onEvent: (e) => _onEvent(e, reply, loop),
        stopping: stopping,
      ),
      mayBeEmpty: mayBeEmpty,
    );
  }

  /// Resumes after the round cap.
  Future<void> continueRun() async {
    if (!canContinue || isWorking || _closed) return;
    final reply = AssistantReplyItem();
    _items.add(reply);
    _changed();
    final loop = _loop;
    await _run(
      reply,
      loop,
      () => loop.resume(onEvent: (e) => _onEvent(e, reply, loop)),
    );
  }

  /// Makes the change on [card], which the user approved. A create passes
  /// [expectedTotal], the total its card showed.
  Future<void> approve(AssistantWriteCard card, {String? expectedTotal}) async {
    // One change at a time: the server locks a bulk action per company.
    if (card.state != AssistantWriteState.waiting ||
        _loop.isRunning ||
        _writing > 0 ||
        !mayApprove) {
      return;
    }
    // What the card's button allows, whatever approves it (the button or
    // the composer's chord).
    if (!card.approvable) return;
    final loop = _loop;
    final runner = runWrite;
    card.state = AssistantWriteState.running;
    _writing++;
    _changed();
    AssistantWriteOutcome outcome;
    try {
      outcome = runner == null
          ? const AssistantWriteOutcome(
              status: AssistantWriteStatus.notDone,
              modelText: 'This change is not available here.',
              reasonKey: 'assistant_update_app',
            )
          : await runner(
              card.write,
              card: card.data,
              expectedTotal: expectedTotal ?? card.expectedTotal,
            );
    } catch (_) {
      // The runner reports failures as outcomes; anything it throws came
      // after the request may have left, so it is settled as unknown.
      outcome = const AssistantWriteOutcome(
        status: AssistantWriteStatus.unknown,
        modelText: 'The result of this change could not be confirmed.',
      );
    } finally {
      _writing--;
    }
    if (_disposed || !identical(loop, _loop)) return;
    if (outcome.status == AssistantWriteStatus.done) {
      unawaited(InHaptics.success());
    }
    card
      ..outcome = outcome
      ..state = switch (outcome.status) {
        AssistantWriteStatus.done => AssistantWriteState.done,
        AssistantWriteStatus.notDone => AssistantWriteState.notDone,
        AssistantWriteStatus.unknown => AssistantWriteState.unknown,
      };
    loop.settleWrite(
      card.write.toolUseId,
      outcome.resultFor(card.write.toolUseId),
      approved: true,
    );
    _changed();
    await _continueAfterWrites(loop);
  }

  /// Reads a card's invoices again after they could not be read.
  Future<void> reloadCard(AssistantWriteCard card) async {
    if (!card.dataFailed || card.state != AssistantWriteState.waiting) return;
    card.dataFailed = false;
    _changed();
    await _load(card);
  }

  Future<void> _load(AssistantWriteCard card) async {
    final loader = loadCard;
    if (loader == null) return;
    final loop = _loop;
    try {
      card.data = await loader(card.write);
    } catch (_) {
      card.dataFailed = true;
    }
    if (_disposed || !identical(loop, _loop)) return;
    _changed();
  }

  /// The user took the new document into its editor instead: nothing is
  /// saved here, and the model hears so with the next message.
  Future<void> openedInEditor(AssistantWriteCard card) async {
    if (card.state != AssistantWriteState.waiting) return;
    final loop = _loop;
    card.state = AssistantWriteState.openedInEditor;
    loop.settleWrite(
      card.write.toolUseId,
      AssistantToolResult(
        toolUseId: card.write.toolUseId,
        content: assistantOpenedInEditor(card.doc),
      ),
      approved: false,
    );
    _changed();
    await _continueAfterWrites(loop);
  }

  /// The user declined the change on [card]: nothing is sent, and the
  /// model hears about it with the next message.
  Future<void> decline(AssistantWriteCard card) async {
    if (card.state != AssistantWriteState.waiting) return;
    final loop = _loop;
    card.state = AssistantWriteState.declined;
    loop.settleWrite(card.write.toolUseId, _declined(card), approved: false);
    _changed();
    await _continueAfterWrites(loop);
  }

  /// What the model reads of a change the user declined.
  static AssistantToolResult _declined(AssistantWriteCard card) =>
      AssistantToolResult(
        toolUseId: card.write.toolUseId,
        content: switch (card.blockedText) {
          null => kAssistantDeclined,
          final why => '$kAssistantDeclined It could not be approved: $why.',
        },
        isError: true,
      );

  /// Once every change of a turn is settled and one was approved, the model
  /// hears the results and answers in a sentence.
  Future<void> _continueAfterWrites(AssistantLoop loop) async {
    if (_retired || _disposed) return;
    if (!loop.continuesAfterWrites || loop.isRunning) return;
    final reply = AssistantReplyItem();
    _items.add(reply);
    _changed();
    await _run(
      reply,
      loop,
      () => loop.continueAfterWrites(onEvent: (e) => _onEvent(e, reply, loop)),
      mayBeEmpty: true,
    );
  }

  /// Bumped whenever the conversation's result sets change: what is derived
  /// from them (record labels) is worked out once per change, not on every
  /// streamed word.
  int _resultsStamp = 0;
  final Map<String, (int, Object)> _memo = {};

  /// [compute], cached under [key] until the result sets change.
  T fromResults<T extends Object>(String key, T Function() compute) {
    final hit = _memo[key];
    if (hit != null && hit.$1 == _resultsStamp) return hit.$2 as T;
    final value = compute();
    _memo[key] = (_resultsStamp, value);
    return value;
  }

  // -- Records -------------------------------------------------------------

  /// What the device says of each record asked for, `type:id`; null where it
  /// knows nothing of it.
  final Map<String, AssistantRecordInfo?> _records = {};
  final Set<String> _recordsLoading = {};

  /// What the device knows of a record, once read ([readRecords]).
  AssistantRecordInfo? recordInfo(AssistantRecordRef ref) =>
      _records['${ref.type}:${ref.id}'];

  /// What a link to a record reads: its label in the rows this conversation
  /// read, else the device's, [loading] while that is being read; null when
  /// neither knows it. Never its id.
  String? recordLabel(String type, String id, {String? loading = '…'}) {
    final key = '$type:$id';
    final read = fromResults('labels', _rowLabels)[key];
    if (read != null) return read;
    final label = _records[key]?.label ?? '';
    if (label.isNotEmpty) return label;
    return _recordsLoading.contains(key) ? loading : null;
  }

  /// Reads [refs] from the device (again, when already read), then asks the
  /// server once for those it lacks. Best effort, and never blocks a frame.
  Future<void> readRecords(Set<AssistantRecordRef> refs) async {
    final load = loadRecords;
    if (load == null || _closed) return;
    final wanted = {
      for (final r in refs)
        if (!_recordsLoading.contains('${r.type}:${r.id}')) r,
    };
    if (wanted.isEmpty) return;
    final keys = {for (final r in wanted) '${r.type}:${r.id}': r};
    _recordsLoading.addAll(keys.keys);
    try {
      final held = await load(wanted);
      _records.addAll(held);
      final missing = {
        for (final e in keys.entries)
          if (!held.containsKey(e.key)) e.value,
      };
      if (missing.isNotEmpty && !_closed) {
        _recordsLoading.removeAll(held.keys);
        _changed();
        _records.addAll(await load(missing, fetchMissing: true));
      }
    } catch (_) {
      // A name is a nicety: the link falls back to other words.
    } finally {
      _recordsLoading.removeAll(keys.keys);
      for (final key in keys.keys) {
        _records.putIfAbsent(key, () => null);
      }
      _changed();
    }
  }

  /// Reads the records [reply] links that nothing can name yet.
  void _nameRecords(AssistantReplyItem reply) {
    if (loadRecords == null) return;
    final read = fromResults('labels', _rowLabels);
    final refs = {
      for (final s in parseAssistantMarkup(reply.text.toString()))
        if (s is AssistantRecordSpan &&
            !read.containsKey('${s.type}:${s.id}') &&
            !_records.containsKey('${s.type}:${s.id}'))
          (type: s.type, id: s.id),
    };
    if (refs.isNotEmpty) unawaited(readRecords(refs));
  }

  /// Record labels from the rows read in this conversation, keyed
  /// `type:id` — an id alone is not unique across record types (invoice #1
  /// and client #1 share a hashed id).
  Map<String, String> _rowLabels() {
    final out = <String, String>{};
    for (final item in _items) {
      if (item is! AssistantReplyItem) continue;
      for (final p in item.results.values) {
        for (final r in p.rows) {
          final id = r['id'];
          if (id is! String) continue;
          // A client the model names only through its invoices or
          // payments is labelled by the name those rows carry.
          final clientId = r['client_id'];
          final clientName = r['client_name'];
          if (clientId is String &&
              clientName is String &&
              clientName.isNotEmpty) {
            out.putIfAbsent('client:$clientId', () => clientName);
          }
          if ((r['project_id'], r['project_name']) case (
            final String id,
            final String name,
          ) when name.isNotEmpty) {
            out.putIfAbsent('project:$id', () => name);
          }
          if ((r['vendor_id'], r['vendor_name']) case (
            final String id,
            final String name,
          ) when name.isNotEmpty) {
            out.putIfAbsent('vendor:$id', () => name);
          }
          final (type, label) = switch (p.entity) {
            'invoices' || 'quotes' => (
              p.entity == 'quotes' ? 'quote' : 'invoice',
              [
                r['number'],
                r['client_name'],
              ].where((v) => v != null && '$v'.isNotEmpty).join(' · '),
            ),
            'recurring_invoices' => (
              'recurring_invoice',
              [
                r['number'],
                r['client_name'],
              ].where((v) => v != null && '$v'.isNotEmpty).join(' · '),
            ),
            'clients' => ('client', '${r['name'] ?? ''}'),
            'payments' => (
              'payment',
              '${r['number'] ?? ''}'.isEmpty
                  ? ''
                  : [
                      r['number'],
                      r['client_name'],
                    ].where((v) => v != null && '$v'.isNotEmpty).join(' · '),
            ),
            'products' => ('product', '${r['product_key'] ?? ''}'),
            'tasks' => (
              'task',
              [
                r['number'],
                r['description'],
              ].where((v) => v != null && '$v'.isNotEmpty).join(' · '),
            ),
            'vendors' => ('vendor', '${r['name'] ?? ''}'),
            'projects' => ('project', '${r['name'] ?? ''}'),
            'expenses' => (
              'expense',
              '${r['number'] ?? ''}'.isEmpty
                  ? ''
                  : [
                      r['number'],
                      r['vendor_name'],
                    ].where((v) => v != null && '$v'.isNotEmpty).join(' · '),
            ),
            _ => (p.entity, ''),
          };
          if (label.isNotEmpty) out['$type:$id'] = label;
        }
      }
    }
    return out;
  }

  // -- Follow-ups ----------------------------------------------------------

  /// The next steps under [item]: only the newest item, a reply that answered
  /// and proposed nothing (a change's own next steps are on its receipt).
  List<AssistantSuggestion> followUpsFor(
    AssistantItem item,
    AssistantAbilities can,
  ) {
    if (item is! AssistantReplyItem ||
        !_offersNext(item) ||
        item.writes.isNotEmpty) {
      return const [];
    }
    // Only what was read: an answer the app draws carries its own ways on.
    return assistantFollowUps(
      text: item.text.toString(),
      results: [
        for (final p in item.results.values)
          if (p.answer == null) p,
      ],
      resultOf: (ref) => switch (result(ref)) {
        final p? when p.answer == null => p,
        _ => null,
      },
      can: can,
      today: Date.today(),
    );
  }

  /// The next steps on [card]'s receipt: only the newest change, until the
  /// user says something else. [clientName] names who a new invoice is for.
  List<AssistantSuggestion> receiptFollowUps(
    AssistantWriteCard card,
    AssistantAbilities can, {
    String clientName = '',
    bool findsSettings = false,
  }) {
    final outcome = card.outcome;
    if (outcome == null ||
        card.state != AssistantWriteState.done ||
        card.draftDeleted ||
        card.undone ||
        !identical(card, _cards().lastOrNull)) {
      return const [];
    }
    final reply = _items.lastWhere(
      (i) => i is AssistantReplyItem && i.writes.contains(card),
    );
    // Only the model's own word on it may have come since.
    final since = _items.skip(_items.indexOf(reply) + 1).toList();
    if (since.any((i) => i is AssistantUserItem) || !_offersNext(_items.last)) {
      return const [];
    }
    return assistantReceiptFollowUps(
      tool: card.write.name,
      outcome: outcome,
      can: can,
      clientName: clientName,
      receiptEmailed: card.data?.payment?.emailsReceipt ?? false,
      timerStarted: card.data?.record?.draft.startsTimer ?? false,
      more: _moreAfter(outcome),
      remindersOff: card.data?.remindersOff ?? false,
      findsSettings: findsSettings,
    );
  }

  /// How many come next in the list a change dealt with a whole page of.
  int _moreAfter(AssistantWriteOutcome outcome) {
    final ids = {...outcome.recordIds, ...outcome.skipped.keys};
    for (final item in _items.reversed) {
      if (item is! AssistantReplyItem) continue;
      for (final p in item.results.values) {
        if (p.next > 0 &&
            p.entity == 'invoices' &&
            p.rows.every((r) => ids.contains(r['id']))) {
          return p.next;
        }
      }
    }
    return 0;
  }

  /// Whether a suggestion can be tapped under [item] now: it is the newest,
  /// it ended well, and nothing is running or waiting for the user.
  bool _offersNext(AssistantItem item) =>
      identical(item, _items.lastOrNull) &&
      item is AssistantReplyItem &&
      !item.streaming &&
      item.notice == null &&
      !isWorking &&
      !hasWaitingChange &&
      !_closed;

  /// Stops the reply in flight. Closing the panel does not call this.
  void stop() => _loop.stop();

  /// Set while a reply is ended from outside (the app went to the
  /// background): it reads Interrupted, with Retry, not Stopped.
  /// The run ended from outside: only that loop's stop reads Interrupted,
  /// never a run New chat replaced finishing late.
  AssistantLoop? _interrupted;

  /// Ends the lookups a reply asked for as Interrupted; nothing when none
  /// run. A reply still being written is the server's to finish.
  void interrupt() {
    if (!_loop.isLookingUp) return;
    _interrupted = _loop;
    // Retry asks again: nobody said no to what it was looking up.
    _loop.stop(
      reason:
          'Interrupted before it finished; call it again if it is still '
          'needed.',
    );
  }

  /// The chat New chat replaced, for [undoNewChat] until something is said in
  /// the new one, which forgets it. In memory, as every chat is.
  ({
    AssistantLoop loop,
    List<AssistantItem> items,
    AssistantRecordRef? attached,
  })?
  _putAway;

  bool get canUndoNewChat => _putAway != null && _items.isEmpty && !_closed;

  /// Starts over: the old conversation is stopped, and kept only until
  /// something is said in the new one.
  void newChat() {
    if (_writing > 0) return;
    _loop.stop();
    if (_items.isNotEmpty) {
      _putAway = (loop: _loop, items: List.of(_items), attached: _attached);
    }
    _loop = _newLoop();
    _items.clear();
    _attached = null;
    _resultsStamp++;
    _changed();
  }

  /// Back to the chat New chat replaced, as it was left.
  void undoNewChat() {
    final was = _putAway;
    if (was == null || !canUndoNewChat) return;
    _putAway = null;
    _loop = was.loop;
    _items.addAll(was.items);
    _attached ??= was.attached;
    _resultsStamp++;
    _changed();
  }

  /// The run in progress, or the last one.
  Future<void> _lastRun = Future.value();

  Future<void> _run(
    AssistantReplyItem reply,
    AssistantLoop loop,
    Future<AssistantLoopEnd> Function() run, {
    bool mayBeEmpty = false,
  }) => _lastRun = _runOne(reply, loop, run, mayBeEmpty: mayBeEmpty);

  /// Runs one send or resume. Its events and its ending belong to [reply]
  /// and [loop] only: a run New chat replaced still ends, in the chat its Undo
  /// brings back, but changes nothing the user now sees. One that says nothing
  /// is an error, unless it [mayBeEmpty] (a change's own card says what became of it) or drew an
  /// answer.
  Future<void> _runOne(
    AssistantReplyItem reply,
    AssistantLoop loop,
    Future<AssistantLoopEnd> Function() run, {
    bool mayBeEmpty = false,
  }) async {
    reply.mayBeEmpty = mayBeEmpty;
    AssistantLoopEnd end;
    try {
      end = await run();
    } catch (_) {
      end = AssistantLoopEnd.interrupted;
    }
    if (identical(_interrupted, loop)) {
      _interrupted = null;
      if (end == AssistantLoopEnd.stopped) end = AssistantLoopEnd.interrupted;
    }
    final items = identical(loop, _loop)
        ? _items
        : identical(loop, _putAway?.loop)
        ? _putAway?.items
        : null;
    if (_disposed || items == null) return;
    if (end == AssistantLoopEnd.refused) {
      final code = loop.lastRefusal?.code;
      if (code != null) onRefused?.call(code);
      // The chat takes no more: what was said goes back where it can be said
      // again.
      if (_endsChat.contains(code) && identical(loop, _loop)) {
        _over = loop;
        _giveBack(loop.takeBack());
      }
    }
    reply
      ..showHeld()
      ..streaming = false;
    final saidNothing =
        end == AssistantLoopEnd.discarded &&
        const {'end_turn', 'stop_sequence'}.contains(loop.lastDiscardReason);
    if (saidNothing &&
        mayBeEmpty &&
        reply.text.isEmpty &&
        reply.tools.isEmpty) {
      items.remove(reply);
      _changed();
      return;
    }
    reply.notice = saidNothing && reply.unplacedAnswers.isNotEmpty
        ? null
        : _noticeFor(end, loop);
    _nameRecords(reply);
    final refusal = loop.lastRefusal;
    if (end == AssistantLoopEnd.refused &&
        const {'budget_exhausted', 'paused'}.contains(refusal?.code) &&
        refusal?.retryAfter != null) {
      // Counted from when it was answered: without the moment that took, a
      // reset at midnight would be named as the day before.
      reply.resetsAt = DateTime.now().add(
        refusal!.retryAfter! + const Duration(seconds: 30),
      );
    }
    for (final tool in reply.tools) {
      if (tool.state == AssistantToolState.running) {
        tool.state = AssistantToolState.failed;
      }
    }
    _changed();
  }

  /// The chat that takes no more, if this one is: what is said next goes in
  /// another.
  AssistantLoop? _over;

  /// The refusals after which a chat takes nothing more.
  static const _endsChat = {
    'conversation_not_found',
    'invalid_request',
    'tools_changed',
    'too_long',
  };

  /// Puts [text] back in the composer, ahead of anything typed since.
  void _giveBack(String text) {
    if (text.isEmpty) return;
    draft = draft.trim().isEmpty ? text : '$text\n\n$draft';
    fillComposer?.call(draft);
    _changed();
  }

  static AssistantNotice? _noticeFor(
    AssistantLoopEnd end,
    AssistantLoop loop,
  ) => switch (end) {
    AssistantLoopEnd.answered || AssistantLoopEnd.awaitingApproval => null,
    AssistantLoopEnd.roundCap => AssistantNotice.roundCap,
    AssistantLoopEnd.stopped => AssistantNotice.stopped,
    AssistantLoopEnd.interrupted => AssistantNotice.interrupted,
    AssistantLoopEnd.discarded => switch (loop.lastDiscardReason) {
      'refusal' => AssistantNotice.refusal,
      'max_tokens' => AssistantNotice.tooLong,
      _ => AssistantNotice.error,
    },
    AssistantLoopEnd.refused => _refusalNotice(loop.lastRefusal?.code),
  };

  static AssistantNotice _refusalNotice(String? code) => switch (code) {
    'budget_exhausted' => AssistantNotice.limit,
    'rate_limited' || 'upstream_busy' => AssistantNotice.busy,
    'paused' => AssistantNotice.paused,
    'message_in_progress' => AssistantNotice.otherReply,
    'assistant_disabled' => AssistantNotice.off,
    'consent_required' => AssistantNotice.consentRequired,
    'plan_required' => AssistantNotice.planRequired,
    'too_long' => AssistantNotice.tooLong,
    'client_too_old' => AssistantNotice.updateApp,
    'offline' => AssistantNotice.offline,
    'company_switched' => AssistantNotice.companySwitched,
    'tools_changed' => AssistantNotice.toolsChanged,
    'invalid_request' || 'conversation_not_found' => AssistantNotice.chatEnded,
    _ => AssistantNotice.error,
  };

  void _onEvent(
    AssistantLoopEvent event,
    AssistantReplyItem reply,
    AssistantLoop loop,
  ) {
    if (!identical(loop, _loop) || _disposed) return;
    switch (event) {
      case AssistantTurnStarted():
        reply
          ..streaming = true
          ..startTurn();
      case AssistantTextArrived(:final delta):
        reply.addText(delta);
        // A link just closed: find what to call its record.
        if (delta.contains(']')) _nameRecords(reply);
      case AssistantToolsCalled(:final changes):
        reply.dropPreamble(changes: changes);
      case AssistantWriteProposed(:final write):
        final card = AssistantWriteCard(write);
        reply.writes.add(card);
        _load(card);
      case AssistantToolRunning(:final id, :final name):
        reply.tools.add(AssistantToolRow(id: id, name: name));
      case AssistantToolFinished(
        :final id,
        :final name,
        :final projection,
        :final error,
      ):
        final row = reply.tools.where((t) => t.id == id).firstOrNull;
        if (row != null) {
          row
            ..state = error == null
                ? AssistantToolState.done
                : AssistantToolState.failed
            ..count = projection?.rows.length;
        }
        if (projection != null) {
          reply.addResult(projection, tool: name);
          _resultsStamp++;
        }
    }
    _changed();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  /// A card changed outside the run (its draft deleted from the receipt).
  void cardChanged() => _changed();

  @override
  void dispose() {
    _disposed = true;
    _loop.stop();
    super.dispose();
  }
}

/// Where the user was in the transcript when it was last on screen.
class AssistantReadingPlace {
  const AssistantReadingPlace({
    required this.following,
    required this.anchor,
    required this.floor,
    required this.offset,
    required this.length,
  });

  /// Held on [anchor] as a reply came in, or scrolled to [offset].
  final bool following;
  final Object? anchor;
  final double floor;
  final double offset;

  /// How many items there were; null while one was still being written.
  final int? length;
}

sealed class AssistantItem {
  /// Whether it has appeared on screen (its arrival animates once).
  bool shown = false;
}

class AssistantUserItem extends AssistantItem {
  AssistantUserItem(this.text);
  final String text;
}

class AssistantReplyItem extends AssistantItem {
  /// The answer as shown.
  final StringBuffer text = StringBuffer();

  /// The current turn's first words, not shown yet: they may turn out to be
  /// small talk before a lookup ([dropPreamble]), which must never flash by.
  final StringBuffer _held = StringBuffer();

  /// Where the current turn's shown text starts in [text]; null until it
  /// shows any.
  int? _turnStart;

  /// It need say nothing: a change's own card says what became of it.
  bool mayBeEmpty = false;

  /// The model's turn is still being written.
  bool _turnOpen = false;

  /// [text] as drawn: a token still being written waits until it is whole or
  /// the turn ends.
  String get shownText => streaming && _turnOpen && _turnStart != null
      ? assistantSettledText(text.toString())
      : text.toString();

  /// A model turn begins: its text is held until it proves to be an answer.
  void startTurn() {
    showHeld();
    _turnOpen = true;
    _turnStart = null;
    _turn++;
  }

  void addText(String delta) {
    if (_turnStart != null) {
      text.write(delta);
      return;
    }
    _held.write(delta);
    final held = _held.toString();
    if (held.length > kAssistantPreambleMax || hasAssistantMarkup(held)) {
      showHeld();
    }
  }

  /// Shows what is held: the turn ended, so it was the answer.
  void showHeld() {
    if (_held.isEmpty) return;
    var held = _held.toString();
    _held.clear();
    final before = text.toString();
    _turnStart = before.length;
    // What an earlier turn said stays a paragraph of its own.
    if (before.trim().isNotEmpty) {
      held = held.trimLeft();
      if (!before.endsWith('\n\n')) text.write('\n\n');
    }
    text.write(held);
  }

  /// The turn calls tools, [changes] when one is a change: what it said first
  /// goes if it only announced the lookup ([isAssistantPreamble]); an answer
  /// stays. Nothing is drawn in between, so what goes was never seen.
  void dropPreamble({required bool changes}) {
    showHeld();
    _turnOpen = false;
    final start = _turnStart;
    if (start == null) return;
    final all = text.toString();
    // It can be saying something about the change, or what this reply read.
    final mayAnswer = changes || results.isNotEmpty;
    if (!isAssistantPreamble(all.substring(start), mayAnswer: mayAnswer)) {
      return;
    }
    text
      ..clear()
      ..write(all.substring(0, start));
    _turnStart = null;
  }

  final List<AssistantToolRow> tools = [];
  final Map<String, AssistantProjection> results = {};

  /// The model's turn, and the one each result came in.
  int _turn = 0;
  final Map<String, int> _turnOf = {};

  /// The tool each result is of.
  final Map<String, String> _toolOf = {};

  void addResult(AssistantProjection projection, {required String tool}) {
    results[projection.ref] = projection;
    _turnOf[projection.ref] = _turn;
    _toolOf[projection.ref] = tool;
  }

  /// The answers drawn under the words, once those are all there.
  List<AssistantProjection> get unplacedAnswers => streaming
      ? const []
      : assistantUnplacedAnswers(
          results.values,
          turnOf: (ref) => _turnOf[ref] ?? 0,
          toolOf: (ref) => _toolOf[ref] ?? '',
          placed: {
            for (final span in parseAssistantMarkup(text.toString()))
              if (span is AssistantResultsSpan) span.ref,
          },
        );

  /// The changes this reply proposed, each a card the user approves or
  /// declines.
  final List<AssistantWriteCard> writes = [];

  /// Waiting for, or receiving, the model's reply.
  bool streaming = true;

  /// What a screen reader was told while the user waited, each once.
  final Set<String> waitsHeard = {};

  /// Set when the run ended any way but answered.
  AssistantNotice? notice;

  /// Result sets the user expanded (Show all), by ref: kept on the item so a
  /// row scrolled away and back, or the panel reopened, stays as it was.
  final Set<String> expandedResults = {};

  /// When the allowance this reply ran out of resets (its `Retry-After`).
  DateTime? resetsAt;
}

enum AssistantToolState { running, done, failed }

enum AssistantWriteState {
  /// Waiting for the user.
  waiting,

  /// Approved; being made.
  running,
  done,

  /// Approved, and refused or failed: nothing changed.
  notDone,

  /// Approved, and its result could not be confirmed.
  unknown,

  /// Declined (or superseded by a new message): nothing was sent.
  declined,

  /// Taken into the editor instead; nothing was saved here.
  openedInEditor,
}

/// A change the model proposed, and what became of it.
class AssistantWriteCard {
  AssistantWriteCard(this.write);

  /// Whether it has appeared on screen (its arrival animates once).
  bool shown = false;

  /// Whether it was offered focus on arrival (once, ever).
  bool focusOffered = false;

  /// The document it saves or changes.
  AssistantDoc get doc =>
      AssistantDoc.ofChange(write.name, write.call.tool) ??
      AssistantDoc.invoice;

  /// The draft it created was deleted from its receipt.
  bool draftDeleted = false;

  /// What it archived or restored that was taken back from its receipt; null
  /// until some was.
  AssistantUndone? undo;
  bool get undone => undo != null;

  /// It is being taken back.
  bool undoing = false;

  /// Whether its notes past the first few are shown ("+2 notes"), kept
  /// across a rebuild of the row.
  bool notesExpanded = false;
  final AssistantPendingWrite write;
  AssistantWriteState state = AssistantWriteState.waiting;

  /// Set once an approved change finished.
  AssistantWriteOutcome? outcome;

  /// What the card shows besides the change; null while it loads.
  AssistantCardData? data;

  /// A create card's total as drawn from its data, which the receipt checks
  /// the saved one against (whatever approves it: the button or the chord).
  String? expectedTotal;

  /// Whether the card's own state allows approving it: its data read, not
  /// everything skipped, the client not deleted. (One change at a time and
  /// being online are the view's and the view model's to add.)
  /// The data the card was last drawn from: a keyboard approval acts only
  /// on figures the user could have seen ([drawnAsLoaded]).
  AssistantCardData? drawnData;

  /// Whether it was drawn with a note to read before it is approved.
  bool drawnWithNotes = false;

  /// Whether the card has been drawn from its current data.
  bool get drawnAsLoaded => data != null && identical(drawnData, data);

  /// Why its card can't be approved, for the model, which then proposes
  /// something that can be; null when it can, or the reason says nothing it
  /// could act on.
  String? get blockedText {
    final payment = data?.payment;
    if (payment != null && payment.isBlocked) return payment.problemText;
    if (data?.blockedKey == 'assistant_client_missing') {
      return 'there is no such client; look it up again with find_clients';
    }
    if (data?.blockedKey == 'assistant_recurring_client_archived') {
      return kAssistantClientArchived;
    }
    return data?.record?.problem?.text ?? data?.project?.problem?.text;
  }

  bool get approvable {
    final d = data;
    if (state != AssistantWriteState.waiting || d == null) return false;
    if (d.blockedKey != null) return false;
    if (d.plan != null && d.plan!.isEmpty) return false;
    if (d.create?.clientDeleted ?? false) return false;
    // A duplicate whose invoice wasn't read, is gone, or may not be copied.
    if (write.name == 'clone_invoice' && (d.clone?.isSkipped ?? true)) {
      return false;
    }
    // Nor a recurring invoice.
    if (const {
          'create_recurring_invoice',
          'make_invoice_recurring',
        }.contains(write.name) &&
        (d.recurring?.isSkipped ?? true)) {
      return false;
    }
    // A payment that wasn't read, or can't be recorded as it is.
    if (write.name == 'enter_payment' && (d.payment?.isBlocked ?? true)) {
      return false;
    }
    // Nor a project to bill.
    if (write.name == 'invoice_project' && (d.project?.isBlocked ?? true)) {
      return false;
    }
    // Nor a record to add.
    if (kAssistantRecords.containsKey(write.name) &&
        (d.record?.isBlocked ?? true)) {
      return false;
    }
    return true;
  }

  bool dataFailed = false;
}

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

  /// Everyone's: the server's limit on what all accounts spend together.
  paused,

  /// One is being written for this user elsewhere (another device).
  otherReply,
  off,
  consentRequired,
  planRequired,
  updateApp,
  offline,
  companySwitched,
  toolsChanged,

  /// The server no longer has this chat, or will take nothing more for it.
  chatEnded,
  error,
}
