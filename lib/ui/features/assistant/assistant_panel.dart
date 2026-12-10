import 'dart:async';
import 'dart:math' as math;

import 'package:admin/app/assistant_controller.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_availability.dart';
import 'package:admin/domain/assistant/assistant_card_spec.dart';
import 'package:admin/domain/assistant/assistant_device_records.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_record_in_view.dart';
import 'package:admin/domain/assistant/assistant_suggestions.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/dialogs/confirm_action_dialog.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/app_selection_area.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/assistant/answers/assistant_answer_view.dart';
import 'package:admin/ui/features/assistant/assistant_card_body.dart';
import 'package:admin/ui/features/assistant/assistant_motion.dart';
import 'package:admin/ui/features/assistant/assistant_reply.dart';
import 'package:admin/ui/features/assistant/assistant_style.dart';
import 'package:admin/ui/features/assistant/assistant_suggestion_chips.dart';
import 'package:admin/ui/features/assistant/assistant_view_model.dart';
import 'package:admin/ui/features/assistant/assistant_welcome.dart';
import 'package:admin/ui/features/assistant/assistant_write_card.dart';
import 'package:admin/utils/formatting.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// The AI assistant's panel: the same widget docked beside the content,
/// in the end sheet, and as the phone's page (docs/ai-assistant.md § Shell).
class AssistantPanel extends StatelessWidget {
  const AssistantPanel({
    super.key,
    required this.controller,
    required this.formatter,
    required this.onOpenRecord,
    required this.onClose,
    this.showClose = true,
    this.onEditDraft,
    this.onBack,
    this.onDeleteDraft,
    this.onOpenLink,
  });

  /// Goes to a place in the app a reply links.
  final void Function(AssistantLink link)? onOpenLink;

  /// Deletes a draft the assistant created, from its receipt; true once
  /// deleted.
  final Future<bool> Function(AssistantDoc doc, String id)? onDeleteDraft;

  /// The phone page's back, shown in the header.
  final VoidCallback? onBack;

  final AssistantController controller;
  final Formatter? formatter;
  final AssistantOpenRecord onOpenRecord;
  final VoidCallback onClose;
  final bool showClose;

  /// Opens a new document in its editor, pre-filled from a create card.
  final Future<bool> Function(AssistantDoc doc, Object draft)? onEditDraft;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return Material(
      color: theme.assistantPage,
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final entry = controller.entry;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Header(
                controller: controller,
                showClose: showClose,
                onClose: onClose,
                onBack: onBack,
              ),
              Divider(height: 1, color: theme.border),
              Expanded(
                child: switch (entry) {
                  // One widget for all three, so turning it on flows into the
                  // user's own consent in place.
                  AssistantEntry.optIn ||
                  AssistantEntry.consent ||
                  AssistantEntry.upsell => AssistantWelcome(
                    key: ValueKey(controller.companyId),
                    controller: controller,
                    formatter: formatter,
                    onNotNow: onClose,
                    onWhatCan: () => _showWhatItCanDo(context, controller),
                  ),
                  AssistantEntry.chat => _ChatView(
                    controller: controller,
                    formatter: formatter,
                    onOpenRecord: onOpenRecord,
                    onEditDraft: onEditDraft,
                    onDeleteDraft: onDeleteDraft,
                    onOpenLink: onOpenLink,
                  ),
                  AssistantEntry.updateApp => _Message(
                    context.tr('assistant_update_app_panel'),
                    controller: controller,
                  ),
                  AssistantEntry.hidden => _Message(
                    context.tr('assistant_off'),
                    controller: controller,
                  ),
                },
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.controller,
    required this.showClose,
    required this.onClose,
    this.onBack,
  });

  final AssistantController controller;
  final bool showClose;
  final VoidCallback onClose;

  /// The phone page's way back, in the header rather than a row of its own.
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final chat = controller.entry == AssistantEntry.chat;
    return Padding(
      padding: EdgeInsetsDirectional.only(
        // The arrow has room of its own.
        start: onBack == null ? kAssistantPad : 6,
        end: InSpacing.sm,
        top: InSpacing.sm,
        bottom: InSpacing.sm,
      ),
      child: Row(
        children: [
          if (onBack != null) BackButton(onPressed: onBack),
          // The title takes the free space, so the actions sit at the end edge.
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  headingLevel: 1,
                  child: Text(
                    context.tr('assistant'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: theme.ink,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (controller.companyLabel case final company?)
                  Text(
                    company,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: theme.ink2, fontSize: 12),
                  ),
              ],
            ),
          ),
          if (chat) _NewChat(vm: controller.conversation),
          if (chat)
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert),
              onSelected: (value) async {
                if (value == 'what') {
                  await _showWhatItCanDo(context, controller);
                  return;
                }
                if (value != 'off') return;
                final sure = await showConfirmActionDialog(
                  context,
                  title: context.tr('assistant_turn_off_me'),
                );
                if (!sure) return;
                try {
                  await controller.withdrawConsent();
                } catch (e) {
                  if (context.mounted) {
                    Notify.error(
                      context,
                      context.tr('assistant_error'),
                      error: e,
                    );
                  }
                }
              },
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: 'what',
                  child: Text(context.tr('assistant_what_can')),
                ),
                // Not while a change is being made: turning off forgets the
                // conversation, and the change must finish and be logged
                // under its session first.
                PopupMenuItem(
                  enabled: !controller.conversation.isWriting,
                  value: 'off',
                  child: Text(context.tr('assistant_turn_off_me')),
                ),
              ],
            ),
          if (showClose)
            IconButton(
              tooltip: context.tr('close'),
              icon: const Icon(Icons.close),
              onPressed: onClose,
            ),
        ],
      ),
    );
  }
}

/// Starts a new chat, once there is one to leave; until something is said in
/// the new one, its place holds the way back.
class _NewChat extends StatelessWidget {
  const _NewChat({required this.vm});

  final AssistantViewModel vm;

  /// The button pressed goes: the keyboard goes on to what is typed next.
  void _then(VoidCallback act) {
    act();
    if (!Env.isTouchPrimary) vm.focusComposer?.call();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: vm,
    builder: (context, _) {
      if (vm.items.isNotEmpty) {
        return IconButton(
          tooltip: context.tr('assistant_new_chat'),
          icon: const Icon(Icons.add),
          onPressed: vm.isWriting ? null : () => _then(vm.newChat),
        );
      }
      if (!vm.canUndoNewChat) return const SizedBox.shrink();
      return TextButton.icon(
        icon: const Icon(Icons.undo, size: 18),
        label: Text(context.tr('undo')),
        onPressed: () => _then(vm.undoNewChat),
      );
    },
  );
}

/// Why there is no chat here (off, an old app), never as a dead
/// end: it says what the assistant could do.
class _Message extends StatelessWidget {
  const _Message(this.text, {required this.controller});
  final String text;
  final AssistantController controller;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(kAssistantPad),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(color: context.inTheme.ink2),
          ),
          const SizedBox(height: InSpacing.sm),
          AssistantWhatCanButton(
            onPressed: () => _showWhatItCanDo(context, controller),
          ),
        ],
      ),
    ),
  );
}

class _ChatView extends StatelessWidget {
  const _ChatView({
    required this.controller,
    required this.formatter,
    required this.onOpenRecord,
    this.onEditDraft,
    this.onDeleteDraft,
    this.onOpenLink,
  });

  final AssistantController controller;
  final Formatter? formatter;
  final AssistantOpenRecord onOpenRecord;
  final Future<bool> Function(AssistantDoc doc, Object draft)? onEditDraft;
  final Future<bool> Function(AssistantDoc doc, String id)? onDeleteDraft;
  final void Function(AssistantLink link)? onOpenLink;

  @override
  Widget build(BuildContext context) {
    final vm = controller.conversation;
    return _RecordInView(
      vm: vm,
      builder: (context, record, dismissRecord) =>
          _chat(context, vm, record, dismissRecord),
    );
  }

  /// [record] is the record on screen, unless the user dismissed its chip.
  Widget _chat(
    BuildContext context,
    AssistantViewModel vm,
    AssistantRecordRef? record,
    VoidCallback dismissRecord,
  ) {
    final theme = context.inTheme;
    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) {
        final items = vm.items;
        final can = controller.abilities;
        void Function(String)? send = controller.isOnline
            ? (text) => unawaited(vm.send(text))
            : null;
        final clientsRead = vm.fromResults('clients', () => _clientsRead(vm));
        // One change at a time, and none offline, nor while the company is
        // being left.
        final changesHeld =
            vm.isWriting || !controller.isOnline || controller.sessionChanging;
        final transcript = items.isEmpty
            ? _EmptyState(
                // Another conversation (a company switch) reads its
                // own starters.
                key: ObjectKey(vm),
                controller: controller,
                formatter: formatter,
                record: record,
              )
            : _FollowingList(
                // Another conversation has its own place.
                key: ObjectKey(vm),
                vm: vm,
                items: items,
                waiting: vm.hasWaitingChange,
                sends: vm.sends,
                padding: kAssistantPad,
                dock: (card, onReview) => _ReviewDock(
                  vm: vm,
                  card: card,
                  formatter: formatter,
                  busy: changesHeld,
                  onReview: onReview,
                ),
                builder: (scroll, list) => ListView.builder(
                  controller: scroll,
                  // Each row keeps its own state (announcements, a
                  // result set's Show all) when a message is added
                  // below it, rather than inheriting its neighbour's.
                  findChildIndexCallback: (key) {
                    final i = items.indexOf(
                      (key as ObjectKey).value as AssistantItem,
                    );
                    return i < 0 ? null : items.length - 1 - i;
                  },
                  // Newest at the bottom, and the list follows it; only as
                  // tall as the chat, until that fills it.
                  reverse: true,
                  shrinkWrap: true,
                  addAutomaticKeepAlives: false,
                  padding: const EdgeInsets.all(kAssistantPad),
                  itemCount: items.length,
                  itemBuilder: (context, i) {
                    final item = items[items.length - 1 - i];
                    return KeyedSubtree(
                      key: ObjectKey(item),
                      // Every row measured, only the newest reported:
                      // the same tree whichever row is newest.
                      child: _OnHeightChange(
                        onChange: i == 0 ? list._newestGrew : null,
                        onLayout: (row) => list._laidOut(item, row),
                        child: AssistantAppear(
                          seen: item.shown,
                          onShown: () => item.shown = true,
                          child: Padding(
                            padding: const EdgeInsets.only(
                              top: InSpacing.sm + 4,
                            ),
                            child: switch (item) {
                              AssistantUserItem(:final text) => _UserBubble(
                                text,
                              ),
                              AssistantReplyItem() => _AnnouncedReply(
                                reply: item,
                                formatter: formatter,
                                text: () => _plain(
                                  context,
                                  vm,
                                  item,
                                  AssistantAnswerWords.heard,
                                ),
                                child: AssistantReplyView(
                                  reply: item,
                                  results: vm.result,
                                  labels: vm.recordLabel,
                                  onWhatCan: () =>
                                      _showWhatItCanDo(context, controller),
                                  onOpenLink: onOpenLink,
                                  onSay: send,
                                  // As its follow-ups are: never over a
                                  // reply being written, and a change
                                  // waiting is not declined unasked.
                                  busy: vm.isWorking || vm.hasWaitingChange,
                                  onNewChat: identical(item, items.last)
                                      ? vm.newChat
                                      : null,
                                  // Show all brings the next page's chip.
                                  onExpand: vm.cardChanged,
                                  followUps: switch ([
                                    for (final s in vm.followUpsFor(item, can))
                                      if (s.labelKey != kAssistantNextPage ||
                                          !assistantHidesRows(item))
                                        s,
                                  ]) {
                                    [] => null,
                                    final next => AssistantFollowUpChips(
                                      suggestions: next,
                                      onSend: send,
                                    ),
                                  },
                                  formatter: formatter,
                                  onOpenRecord: onOpenRecord,
                                  onContinue:
                                      controller.isOnline &&
                                          identical(item, items.last)
                                      ? vm.continueRun
                                      : null,
                                  onRetry:
                                      !controller.isOnline ||
                                          !identical(item, items.last)
                                      ? null
                                      : vm.canRetry
                                      ? vm.retry
                                      : vm.canStopOther
                                      ? vm.stopOtherAndSend
                                      : null,
                                  onCopy: () => _copy(context, vm, item),
                                  onReport: controller.canReport
                                      ? () => _report(context, vm, item)
                                      : null,
                                  cardBuilder: (card) => AssistantWriteCardView(
                                    key: list._cardKey(card),
                                    card: card,
                                    formatter: formatter,
                                    onOpenRecord: onOpenRecord,
                                    onApprove: (total) =>
                                        vm.approve(card, expectedTotal: total),
                                    chordTarget: identical(
                                      card,
                                      vm.latestWaitingCard,
                                    ),
                                    companyLabel: controller.companyLabel,
                                    otherClients: clientsRead,
                                    followUps: (context, card) =>
                                        AssistantFollowUpChips(
                                          padding:
                                              const EdgeInsetsDirectional.only(
                                                start: 26,
                                                top: InSpacing.sm,
                                              ),
                                          suggestions: vm.receiptFollowUps(
                                            card,
                                            can,
                                            clientName: _clientOf(card),
                                            findsSettings: controller.offers(
                                              'find_setting',
                                            ),
                                          ),
                                          onSend: send,
                                          onFill: vm.fillComposer,
                                        ),
                                    // Focus stays where the user left
                                    // it: a card that took it would turn
                                    // the next typed space into Cancel.
                                    // The arrival is announced instead.
                                    // One change at a time, and none offline.
                                    // A company switch or sign-out under
                                    // way holds changes back too.
                                    busy: changesHeld,
                                    onDecline: () => vm.decline(card),
                                    onRetry: () => vm.reloadCard(card),
                                    readEmail: vm.readEmail,
                                    onEditInForm: onEditDraft == null
                                        ? null
                                        : (draft) async {
                                            // Kept, where the user
                                            // goes on with what they
                                            // were editing.
                                            final opened = await onEditDraft!(
                                              card.doc,
                                              draft,
                                            );
                                            if (opened) {
                                              unawaited(
                                                vm.openedInEditor(card),
                                              );
                                            }
                                          },
                                    onDeleteDraft:
                                        controller.isOnline &&
                                            onDeleteDraft != null
                                        ? (id) => onDeleteDraft!(card.doc, id)
                                        : null,
                                    onUndo:
                                        controller.isOnline &&
                                            !controller.sessionChanging
                                        ? () async {
                                            final undone = await controller
                                                .undoArchive(card);
                                            if (undone != null &&
                                                undone.ids.isNotEmpty) {
                                              return undone;
                                            }
                                            if (context.mounted) {
                                              // Why, where it is the
                                              // same for all.
                                              final why = {
                                                ...?undone?.left.values,
                                              };
                                              Notify.info(
                                                context,
                                                context.tr(
                                                  why.contains(
                                                        'assistant_restore_charges',
                                                      )
                                                      ? 'assistant_restore_charges'
                                                      : 'assistant_undo_failed',
                                                ),
                                              );
                                            }
                                            return null;
                                          }
                                        : null,
                                    onChanged: vm.cardChanged,
                                  ),
                                ),
                              ),
                            },
                          ),
                        ),
                      ),
                    );
                  },
                ),
              );
        return LayoutBuilder(
          builder: (context, box) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    transcript,
                    // What scrolls goes under the composer.
                    PositionedDirectional(
                      start: 0,
                      end: 0,
                      bottom: 0,
                      child: IgnorePointer(
                        child: Container(
                          height: 20,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                theme.assistantPage.withValues(alpha: 0),
                                theme.assistantPage,
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              // A landscape phone with its keyboard up, or very large text, has
              // less room than these take: they scroll, the composer in view.
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: box.maxHeight),
                child: SingleChildScrollView(
                  primary: false,
                  reverse: true,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Asked about from its menu, mid-conversation: what there is to
                      // ask, as the empty chat would offer it.
                      if (record != null &&
                          items.isNotEmpty &&
                          vm.isAttachedNew &&
                          !vm.isWorking &&
                          !vm.hasWaitingChange)
                        AssistantFollowUpChips(
                          padding: const EdgeInsetsDirectional.fromSTEB(
                            kAssistantPad,
                            InSpacing.sm + 4,
                            kAssistantPad,
                            0,
                          ),
                          suggestions: [
                            for (final s in assistantRecordStarters(
                              record,
                              vm.recordInfo(record),
                              can,
                              offers: controller.offers,
                            ))
                              // Those that are whole as they are.
                              if (!s.fills) s,
                          ],
                          onSend: controller.isOnline
                              ? (text) => unawaited(
                                  vm.send(
                                    text,
                                    screen: '${record.type} ${record.id}',
                                  ),
                                )
                              : null,
                        ),
                      _Composer(
                        vm: vm,
                        offline: !controller.isOnline,
                        record: record,
                        onDismissRecord: dismissRecord,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// The client a create's new document is for (a copy's is the copied
  /// invoice's), or the new client or vendor, for its receipt's next steps.
  static String _clientOf(AssistantWriteCard card) {
    if (card.data?.record case final record?) return record.name;
    final id =
        card.data?.clone?.source.clientId ??
        card.data?.recurring?.source?.clientId ??
        card.data?.project?.clientId ??
        '${card.write.call.data['client_id'] ?? ''}';
    // What a chip says is sent: the client's own name, never its contact's.
    return card.data?.clients[id]?.name ?? '';
  }

  String _plain(
    BuildContext context,
    AssistantViewModel vm,
    AssistantReplyItem item,
    AssistantAnswerWords words,
  ) {
    String answer(AssistantProjection? p) =>
        assistantAnswerText(context, p?.answer, words, formatter: formatter);
    return [
      assistantPlainText(
        item.text.toString(),
        // Read aloud, copied or reported once: never as still being read.
        labels: (type, id) => vm.recordLabel(type, id, loading: null),
        formatter: formatter,
        unnamed: (type) => assistantUnnamedRecord(context, type),
        answers: (ref) => answer(vm.result(ref)),
      ),
      for (final p in item.unplacedAnswers) answer(p),
    ].where((t) => t.isNotEmpty).join('\n');
  }

  void _copy(
    BuildContext context,
    AssistantViewModel vm,
    AssistantReplyItem item,
  ) {
    final text = _plain(context, vm, item, AssistantAnswerWords.copied);
    Clipboard.setData(ClipboardData(text: text));
    Notify.success(context, context.tr('assistant_copied'));
  }

  Future<void> _report(
    BuildContext context,
    AssistantViewModel vm,
    AssistantReplyItem item,
  ) async {
    final confirmed = await showConfirmActionDialog(
      context,
      title: context.tr('assistant_report_title'),
      message: context.tr('assistant_report_body'),
    );
    if (!confirmed || !context.mounted) return;
    final items = vm.items;
    final at = items.indexOf(item);
    final question = [
      for (final i in items.take(at < 0 ? 0 : at).toList().reversed)
        if (i is AssistantUserItem) i.text,
    ].firstOrNull;
    try {
      await controller.report(
        question: question ?? '',
        reply: _plain(context, vm, item, AssistantAnswerWords.reported),
      );
      if (context.mounted) {
        Notify.success(context, context.tr('assistant_report_sent'));
      }
    } catch (e) {
      if (context.mounted) {
        Notify.error(context, context.tr('assistant_error'), error: e);
      }
    }
  }

  /// The clients this conversation read — their names, and their emails
  /// where a row carries one — by client id.
  static Map<String, Set<String>> _clientsRead(AssistantViewModel vm) {
    final out = <String, Set<String>>{};
    void add(Object? id, Object? value) {
      if (id is String && value is String && value.trim().isNotEmpty) {
        out.putIfAbsent(id, () => {}).add(value);
      }
    }

    for (final item in vm.items) {
      if (item is! AssistantReplyItem) continue;
      for (final p in item.results.values) {
        for (final r in p.rows) {
          switch (p.entity) {
            case 'clients':
              add(r['id'], r['name']);
            case 'invoices' || 'quotes' || 'recurring_invoices' || 'payments':
              add(r['client_id'], r['client_name']);
          }
        }
      }
    }
    return out;
  }
}

class _UserBubble extends StatelessWidget {
  const _UserBubble(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    // A screen reader hears who said it: the bubble's side says so on screen.
    return Semantics(
      container: true,
      label: context.tr('assistant_you_said'),
      child: Align(
        alignment: AlignmentDirectional.centerEnd,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: theme.accent,
              // Its corner by the edge it comes from.
              borderRadius: const BorderRadiusDirectional.only(
                topStart: Radius.circular(kAssistantRadius),
                topEnd: Radius.circular(kAssistantRadius),
                bottomStart: Radius.circular(kAssistantRadius),
                bottomEnd: Radius.circular(InRadii.r0),
              ),
            ),
            // Selectable, like the replies: part of a question can be copied.
            child: AppSelectionArea(
              child: Text(
                text,
                // Follows the text, not the locale: an English question in an
                // Arabic UI still reads left to right.
                textDirection: assistantTextDirection(text),
                style: TextStyle(
                  color: theme.onAccent,
                  fontSize: 15,
                  height: 1.4,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Send and Stop are rounded rectangles, never circles (CLAUDE.md § Design
/// system: no pills).
final ButtonStyle _squareish = IconButton.styleFrom(
  shape: RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(InRadii.r3),
  ),
);

/// Follows the record on screen (the route), reading it from the device so
/// the chip and the starters can name it.
class _RecordInView extends StatefulWidget {
  const _RecordInView({required this.vm, required this.builder});

  final AssistantViewModel vm;
  final Widget Function(
    BuildContext context,
    AssistantRecordRef? record,
    VoidCallback dismiss,
  )
  builder;

  @override
  State<_RecordInView> createState() => _RecordInViewState();
}

class _RecordInViewState extends State<_RecordInView> {
  /// The router's location, followed so the chip changes with the page.
  GoRouteInformationProvider? _route;
  AssistantRecordRef? _record;

  /// The record the user dismissed the chip for; the chip comes back for any
  /// other.
  AssistantRecordRef? _dismissed;

  /// The record asked about from its menu, before the one on screen: a list's
  /// menu has none on screen.
  AssistantRecordRef? _attached;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = GoRouter.maybeOf(context)?.routeInformationProvider;
    if (identical(route, _route)) return;
    _route?.removeListener(_onRoute);
    _route = route?..addListener(_onRoute);
    _record = _onScreen();
    _read();
    // They may have moved on while the panel was closed. After the frame: it
    // tells this one.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.vm.look(_record);
    });
  }

  @override
  void initState() {
    super.initState();
    widget.vm.addListener(_onConversation);
    _attached = widget.vm.attached;
  }

  @override
  void didUpdateWidget(_RecordInView old) {
    super.didUpdateWidget(old);
    if (identical(old.vm, widget.vm)) return;
    old.vm.removeListener(_onConversation);
    widget.vm.addListener(_onConversation);
    _attached = widget.vm.attached;
    _read();
  }

  /// "Ask about this" put a record in the conversation, or it was taken out.
  void _onConversation() {
    if (!mounted || widget.vm.attached == _attached) return;
    setState(() => _attached = widget.vm.attached);
  }

  AssistantRecordRef? _onScreen() {
    final path = _route?.value.uri.path;
    return path == null ? null : assistantRecordInView(path);
  }

  void _read() {
    final record = _record;
    if (record != null) unawaited(widget.vm.readRecords({record}));
  }

  void _onRoute() {
    final record = _onScreen();
    if (!mounted || record == _record) return;
    setState(() => _record = record);
    widget.vm.look(record);
    _read();
  }

  @override
  void dispose() {
    _route?.removeListener(_onRoute);
    widget.vm.removeListener(_onConversation);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(
    context,
    _attached ?? (_record == _dismissed ? null : _record),
    // Neither the one asked about nor the one it was in front of.
    () {
      setState(() => _dismissed = _record);
      widget.vm.detach();
    },
  );
}

class _EmptyState extends StatefulWidget {
  const _EmptyState({
    super.key,
    required this.controller,
    required this.formatter,
    this.record,
  });

  final AssistantController controller;
  final Formatter? formatter;

  /// The record on screen, whose own starters are offered instead.
  final AssistantRecordRef? record;

  @override
  State<_EmptyState> createState() => _EmptyStateState();
}

class _EmptyStateState extends State<_EmptyState> {
  @override
  void initState() {
    super.initState();
    // After the frame: the read tells the panel above this one.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(widget.controller.refreshStarters());
    });
  }

  List<AssistantSuggestion> _starters() {
    final controller = widget.controller;
    final record = widget.record;
    final f = widget.formatter;
    return assistantStarters(
      can: controller.abilities,
      today: Date.today(),
      overdue: controller.overdue,
      isNew: controller.isNewAccount,
      offers: controller.offers,
      money: f == null
          ? null
          : (amount, currencyId) => f.money(amount, currencyId: currencyId),
      record: record,
      recordInfo: record == null
          ? null
          : controller.conversation.recordInfo(record),
    );
  }

  void _start(AssistantSuggestion s) {
    final vm = widget.controller.conversation;
    // A change needs its details: the starter is filled in for the user to
    // finish, never sent.
    if (s.fills) {
      vm.fillComposer?.call('${s.text(context)} ');
      return;
    }
    final record = s.aboutScreen ? widget.record : null;
    unawaited(
      vm.send(
        s.text(context),
        screen: record == null ? null : '${record.type} ${record.id}',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    // Nothing is sent offline.
    final online = widget.controller.isOnline;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(kAssistantPad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            headingLevel: 2,
            child: Text(
              context.tr('assistant_empty_heading'),
              style: TextStyle(
                color: theme.ink,
                fontSize: 22,
                fontWeight: FontWeight.w700,
                height: 1.2,
                letterSpacing: -0.4,
              ),
            ),
          ),
          const SizedBox(height: InSpacing.sm),
          Text(
            context.tr(
              widget.controller.offersChanges
                  ? 'assistant_empty_body'
                  : 'assistant_empty_read',
            ),
            style: TextStyle(color: theme.ink2, fontSize: 16, height: 1.5),
          ),
          const SizedBox(height: kAssistantPad),
          for (final s in _starters())
            _Starter(
              icon: s.icon,
              text: s.label(context),
              onTap: online || s.fills ? () => _start(s) : null,
            ),
          // On a phone the disclaimer is here rather than under the
          // composer, where it would cost the transcript a line.
          if (_isPhone(context)) ...[
            const SizedBox(height: kAssistantPad),
            Text(
              context.tr('assistant_disclaimer'),
              textAlign: TextAlign.center,
              style: TextStyle(color: theme.ink2, fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }
}

/// What is typed, and what the chat says.
const double _kTyped = 16;

class _Composer extends StatefulWidget {
  const _Composer({
    required this.vm,
    required this.onDismissRecord,
    this.record,
    this.offline = false,
  });

  final AssistantViewModel vm;

  /// The record on screen, which goes with the message until its chip is
  /// dismissed.
  final AssistantRecordRef? record;
  final VoidCallback onDismissRecord;

  /// Nothing can be sent offline; what's typed waits.
  final bool offline;

  @override
  State<_Composer> createState() => _ComposerState();
}

class _ComposerState extends State<_Composer> {
  late final TextEditingController _text = TextEditingController(
    text: widget.vm.draft,
  )..addListener(() => widget.vm.draft = _text.text);
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    widget.vm
      ..focusComposer = _focusField
      ..fillComposer = _fill;
  }

  void _focusField() {
    if (mounted) _focus.requestFocus();
  }

  /// Whether Cmd/Ctrl+Enter in the composer approves [card]: only from an
  /// empty composer (a user typing "no, don't…" who sends by habit must not
  /// approve), never what emails a client (it can't be unsent: its own
  /// button, or the chord on the focused card), and only figures the card has
  /// drawn.
  bool _chordApproves(AssistantWriteCard card) =>
      !widget.offline &&
      card.drawnAsLoaded &&
      _text.text.trim().isEmpty &&
      assistantComposerApproves(card.write.name, card.data);

  void _fill(String text) {
    if (!mounted) return;
    _text.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _focus.requestFocus();
  }

  @override
  void didUpdateWidget(_Composer old) {
    super.didUpdateWidget(old);
    // Another conversation (a company switch): its own draft, never the
    // last one's. The field stays mounted — only its text changes.
    if (!identical(old.vm, widget.vm)) {
      if (identical(old.vm.focusComposer, _focusField)) {
        old.vm.focusComposer = null;
      }
      if (identical(old.vm.fillComposer, _fill)) old.vm.fillComposer = null;
      widget.vm
        ..focusComposer = _focusField
        ..fillComposer = _fill;
      _text.value = TextEditingValue(
        text: widget.vm.draft,
        selection: TextSelection.collapsed(offset: widget.vm.draft.length),
      );
    }
  }

  @override
  void dispose() {
    if (identical(widget.vm.focusComposer, _focusField)) {
      widget.vm.focusComposer = null;
    }
    if (identical(widget.vm.fillComposer, _fill)) {
      widget.vm.fillComposer = null;
    }
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Whether a message can go now: one that arrives while a reply is being
  /// written stops it, but nothing stops a change being made.
  bool get _canSend =>
      !widget.vm.isWriting && !widget.vm.isInterrupting && !widget.offline;

  void _send() {
    final text = _text.text;
    if (text.trim().isEmpty || !_canSend) return;
    final record = widget.record;
    _text.clear();
    widget.vm.send(
      text,
      screen: record == null ? null : '${record.type} ${record.id}',
      interrupts: true,
    );
    _focus.requestFocus();
  }

  /// On a hardware keyboard Enter sends and Shift+Enter is a new line — the
  /// one multi-line field that submits on Enter (docs/ai-assistant.md
  /// § Composer). An Enter that ends an IME composition is the IME's.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    final chord = keys.isMetaPressed || keys.isControlPressed;
    if (chord &&
        (event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.numpadEnter)) {
      // Cmd/Ctrl+Enter approves the waiting change, as its button shows;
      // it never sends the text (which would decline that change).
      final card = widget.vm.latestWaitingCard;
      if (card == null) {
        // Nothing waits: the chord sends, as it does in most chat apps.
        if (_text.value.composing.isValid) return KeyEventResult.ignored;
        _send();
      } else if (_chordApproves(card)) {
        unawaited(widget.vm.approve(card));
      }
      return KeyEventResult.handled;
    }
    // ↑ in an empty composer brings the last message back to edit.
    if (event.logicalKey == LogicalKeyboardKey.arrowUp && _text.text.isEmpty) {
      final last = widget.vm.lastUserText;
      if (last == null) return KeyEventResult.ignored;
      _text.value = TextEditingValue(
        text: last,
        selection: TextSelection.collapsed(offset: last.length),
      );
      return KeyEventResult.handled;
    }
    final enter =
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    if (!enter || HardwareKeyboard.instance.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    if (_text.value.composing.isValid) return KeyEventResult.ignored;
    _send();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final streaming = widget.vm.isStreaming;
    final pending = widget.vm.hasWaitingChange;
    final drafting =
        pending &&
        assistantSavesDraft(widget.vm.latestWaitingCard?.write.name ?? '');
    // On a hardware keyboard Enter sends and Shift+Enter is a new line; on
    // touch Enter is a new line and the button sends.
    final field = TextField(
      controller: _text,
      focusNode: _focus,
      minLines: 1,
      maxLines: 6,
      // ⌘J lands here on a desktop; on touch the keyboard waits for a tap.
      autofocus: !Env.isTouchPrimary,
      textCapitalization: TextCapitalization.sentences,
      style: TextStyle(color: theme.ink, fontSize: _kTyped),
      decoration: InputDecoration(
        hintStyle: TextStyle(color: theme.ink3, fontSize: _kTyped),
        // A second line would leave the field taller than what is typed.
        hintMaxLines: 1,
        hintText: context.tr(
          drafting
              ? 'assistant_hint_draft'
              : pending
              ? 'assistant_hint_pending'
              : 'assistant_hint_dictate',
        ),
        filled: false,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(vertical: 8),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        kAssistantPad,
        InSpacing.xs,
        kAssistantPad,
        InSpacing.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.record case final record?)
            Padding(
              padding: const EdgeInsets.only(bottom: InSpacing.sm),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: InputChip(
                  // "Invoice 0042 · Acme": the record's own name follows its
                  // type, isolated so its digits never reorder the type.
                  label: Text(
                    [
                      context.tr(record.type),
                      if (widget.vm.recordInfo(record)?.label ?? ''
                          case final label when label.isNotEmpty)
                        '\u2068$label\u2069',
                    ].join(' '),
                  ),
                  onDeleted: widget.onDismissRecord,
                  deleteButtonTooltipMessage: context.tr('remove'),
                ),
              ),
            ),
          ValueListenableBuilder(
            valueListenable: _text,
            builder: (context, value, _) {
              final note = widget.offline
                  ? 'assistant_offline'
                  : drafting
                  ? 'assistant_pending_draft'
                  : pending
                  ? 'assistant_pending_replaces'
                  : streaming && value.text.trim().isNotEmpty
                  ? 'assistant_sending_stops'
                  : null;
              if (note == null) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(bottom: InSpacing.xs),
                child: Text(
                  context.tr(note),
                  style: TextStyle(fontSize: 12, color: theme.ink2),
                ),
              );
            },
          ),
          Container(
            padding: const EdgeInsetsDirectional.only(
              start: 16,
              end: 6,
              top: 6,
              bottom: 6,
            ),
            decoration: BoxDecoration(
              color: theme.assistantCard,
              border: Border.all(color: theme.borderStrong),
              borderRadius: BorderRadius.circular(kAssistantRadius),
              boxShadow: theme.shadow1,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  // As tall as Send, so that one line is level with its arrow.
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: Env.isTouchPrimary ? 48 : 40,
                    ),
                    child: Center(
                      heightFactor: 1,
                      child: Env.isTouchPrimary
                          ? field
                          : Focus(
                              canRequestFocus: false,
                              skipTraversal: true,
                              onKeyEvent: _onKey,
                              child: field,
                            ),
                    ),
                  ),
                ),
                const SizedBox(width: InSpacing.sm),
                TextFieldTapRegion(
                  child: ValueListenableBuilder(
                    valueListenable: _text,
                    builder: (context, value, _) {
                      final typed = value.text.trim().isNotEmpty;
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: InSpacing.xs,
                        children: [
                          if (streaming)
                            IconButton.outlined(
                              style: _squareish,
                              tooltip: context.tr('assistant_stop'),
                              icon: const Icon(Icons.stop_rounded, size: 18),
                              onPressed: widget.vm.stop,
                            ),
                          if (!streaming || typed)
                            IconButton.filled(
                              style: _squareish,
                              tooltip: context.tr('assistant_send'),
                              icon: const Icon(Icons.arrow_upward, size: 18),
                              onPressed: typed && _canSend ? _send : null,
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          // On a phone it would cost the transcript a line under the
          // keyboard: it sits in the empty state instead.
          if (!_isPhone(context)) ...[
            const SizedBox(height: InSpacing.sm),
            Text(
              context.tr('assistant_disclaimer'),
              textAlign: TextAlign.center,
              style: TextStyle(color: theme.ink2, fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }
}

bool _isPhone(BuildContext context) =>
    Env.isTouchPrimary && MediaQuery.sizeOf(context).shortestSide < 600;

/// The transcript's list, which follows a reply as it comes in until the
/// user's own message reaches the top of the view, and holds there, so that
/// what they read is the start of the answer; or until the top of a change's
/// card does, so that nobody approves one without seeing who it is for
/// (docs/ai-assistant.md § Composer). The user scrolling takes over.
///
/// Away from the newest, it offers the way there: "Jump to latest", or, while
/// a change waits below, "Waiting for your approval · Review" — which only
/// scrolls, never approves.
class _FollowingList extends StatefulWidget {
  const _FollowingList({
    super.key,
    required this.vm,
    required this.items,
    required this.waiting,
    required this.padding,
    required this.builder,
    required this.dock,
    this.sends = 0,
  });

  final AssistantViewModel vm;
  final List<AssistantItem> items;
  final bool waiting;

  /// What says that [card] waits, while it is out of view.
  final Widget Function(AssistantWriteCard card, VoidCallback onReview) dock;

  /// The list's own, below the newest row.
  final double padding;

  /// Messages sent: each brings the newest into view, the user's own
  /// message with it.
  final int sends;

  /// Builds the list, whose rows and cards tell [list] how tall they are.
  final Widget Function(ScrollController scroll, _FollowingListState list)
  builder;

  @override
  State<_FollowingList> createState() => _FollowingListState();
}

class _FollowingListState extends State<_FollowingList> {
  late final _PlacedScrollController _scroll;
  bool _away = false;

  /// Whether the list places itself, or the user scrolled.
  bool _following = true;

  /// What goes no higher than the top of the view: the user's last message,
  /// or a [AssistantWriteCard].
  Object? _anchor;

  /// How far above the top (below zero) the anchor may stay: where a view
  /// made smaller at the end of the chat (the keyboard) left it.
  double _floor = 0;

  /// The view's height, and the anchor's extent when it was last placed.
  double _room = 0;
  bool _roomChanged = false;
  double? _lastExtent;

  /// Each row and its height when last laid out: one far away isn't any more.
  final Map<AssistantItem, _RenderOnHeightChange> _rows = {};
  final Map<AssistantItem, double> _heights = {};

  /// Where each card is, and how far down its row it was.
  final Map<AssistantWriteCard, GlobalKey> _cardKeys = {};
  final Map<AssistantWriteCard, double> _cardTops = {};

  GlobalKey _cardKey(AssistantWriteCard card) =>
      _cardKeys.putIfAbsent(card, GlobalKey.new);

  void _laidOut(AssistantItem item, _RenderOnHeightChange row) {
    _rows[item] = row;
    _heights[item] = row.size.height;
  }

  @override
  void initState() {
    super.initState();
    _anchor = _question;
    var offset = 0.0;
    // As it was left, unless more was said since.
    final place = widget.vm.place;
    if (place != null &&
        place.length == widget.items.length &&
        _holds(place.anchor)) {
      _following = place.following;
      _anchor = place.anchor;
      _floor = place.floor;
      if (!_following) offset = place.offset;
    }
    _scroll = _PlacedScrollController(_place, initialScrollOffset: offset)
      ..addListener(_onScroll);
  }

  @override
  void deactivate() {
    if (_scroll.hasClients) {
      final last = widget.items.lastOrNull;
      widget.vm.place = AssistantReadingPlace(
        following: _following,
        anchor: _anchor,
        floor: _floor,
        offset: _scroll.offset,
        length: last is AssistantReplyItem && last.streaming
            ? null
            : widget.items.length,
      );
    }
    super.deactivate();
  }

  @override
  void didUpdateWidget(_FollowingList old) {
    super.didUpdateWidget(old);
    if (widget.sends != old.sends) {
      _hold(_question);
      // A fling still going would take it away again.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            _scroll.hasClients &&
            _scroll.position.isScrollingNotifier.value) {
          _scroll.jumpTo(_scroll.offset);
          _following = true;
        }
      });
    }
    if (!old.waiting && widget.waiting) {
      // Back at the end after a long answer: the card from its top, too.
      if (!_following && !_away) _hold(_waitingCard);
      // On a phone a card arrives under the keyboard: close it, so that its
      // buttons can be reached.
      // Only the keyboard the chat raised: on a tablet the panel sits beside a
      // form, and a card arriving must not close the keyboard on that.
      if (Breakpoints.isPhone(context)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final focus = FocusManager.instance.primaryFocus;
          if (focus != null && focus.context != null) {
            final inPanel =
                focus.context!.findAncestorStateOfType<_FollowingListState>() !=
                    null ||
                focus.context!
                        .findAncestorWidgetOfExactType<AssistantPanel>() !=
                    null;
            if (inPanel) focus.unfocus();
          }
        });
      }
    }
  }

  AssistantUserItem? get _question =>
      widget.items.whereType<AssistantUserItem>().lastOrNull;

  /// The first change the newest reply waits on.
  AssistantWriteCard? get _waitingCard => switch (widget.items.lastOrNull) {
    AssistantReplyItem(:final writes) =>
      writes.where((c) => c.state == AssistantWriteState.waiting).firstOrNull,
    _ => null,
  };

  bool _holds(Object? anchor) => widget.items.any(
    (i) =>
        identical(i, anchor) ||
        (i is AssistantReplyItem && i.writes.contains(anchor)),
  );

  void _hold(Object? anchor) {
    _following = true;
    _anchor = anchor;
    _floor = 0;
    _lastExtent = null;
  }

  /// From the top of [anchor] to the end of the list. A row never laid out
  /// counts for nothing, which brings the list near enough to lay it out.
  double _extentOf(Object? anchor) {
    var below = widget.padding;
    for (final item in widget.items.reversed) {
      final height = _heights[item] ?? 0;
      if (identical(item, anchor)) {
        // A question as long as the view would keep its answer out of it.
        return below + math.min(height, _room / 3);
      }
      if (anchor is AssistantWriteCard &&
          item is AssistantReplyItem &&
          item.writes.contains(anchor)) {
        // Clear of the header's line.
        return below + height - (_topOf(anchor, item) ?? 0) + InSpacing.sm;
      }
      below += height;
    }
    return below;
  }

  /// How far down [reply]'s row [card] was when last laid out (the rise it
  /// arrives with is only painted, so no part of it); null before it ever was.
  double? _topOf(AssistantWriteCard card, AssistantItem reply) {
    final row = _rows[reply];
    if (row == null || !row.attached) return _cardTops[card];
    RenderObject? node = _cardKeys[card]?.currentContext?.findRenderObject();
    if (node == null) return null;
    var top = 0.0;
    while (node != null && !identical(node, row)) {
      if (node.parentData case BoxParentData(:final offset)) top += offset.dy;
      node = node.parent;
    }
    return _cardTops[card] = top;
  }

  /// Where the list is put as it is laid out (its offset is from the newest);
  /// null where the user scrolled it.
  double? _place(double pixels) {
    final to = _following ? _followed(pixels) : null;
    _roomChanged = false;
    if (_isAway(to ?? pixels) != _away) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncAway());
    }
    return to;
  }

  double _followed(double pixels) {
    // At the end of the chat, a smaller view stays there (the keyboard opens
    // to answer what it asks); what comes next holds still from there.
    if (_lastExtent case final was? when _roomChanged && pixels < 1) {
      _floor = math.min(0, _room - was);
    }
    // A change goes before what led to it, unless that is long.
    final card = _waitingCard;
    if (card != null && !identical(card, _anchor)) {
      final toCard = _extentOf(card);
      if (_cardTops[card] != null && _extentOf(_anchor) - toCard <= _room / 2) {
        _hold(card);
      }
    }
    final extent = _lastExtent = _extentOf(_anchor);
    return math.max(0, extent - _room + _floor);
  }

  /// The newest row grew (a reply streaming, a card folding into its
  /// receipt). Where the user scrolled up, the offset (measured from the
  /// bottom) moves by the same amount, so what they went back to read stays
  /// where it is.
  void _newestGrew(double delta) {
    if (_following || !_away || !mounted || !_scroll.hasClients) return;
    final position = _scroll.position;
    _scroll.jumpTo(
      (position.pixels + delta).clamp(
        position.minScrollExtent,
        position.maxScrollExtent + delta.abs(),
      ),
    );
  }

  /// Scrolled, by the user or on their behalf. Back at the end, with what is
  /// being answered still in view, the list follows again.
  void _onScroll() {
    _following =
        _scroll.offset.abs() < 1 && _extentOf(_anchor) <= _room && _room > 0;
    if (_following) _floor = 0;
    _syncAway();
  }

  // Reversed: offset 0 is the newest message.
  /// Short of the end by a little, the way there would only cover what is
  /// left; but never what the user is asked to approve.
  bool _isAway(double offset) =>
      offset >
      (_waitingCard == null
          ? _kNear
          : _following
          ? widget.padding
          : 48);

  static const double _kNear = 140;

  void _syncAway() {
    if (!mounted || !_scroll.hasClients) return;
    final away = _isAway(_scroll.offset);
    if (away != _away) setState(() => _away = away);
  }

  /// To the newest; or, from above a change that waits, to the top of its
  /// card, where that is taller than the view.
  Future<void> _toLatest() async {
    if (!_scroll.hasClients) return;
    final card = _waitingCard;
    final top = card == null ? 0.0 : math.max(0.0, _extentOf(card) - _room);
    final toCard = card != null && _scroll.offset > top + 1;
    // One that came while the user was far above it was never laid out.
    if (!toCard || _cardTops[card] != null) {
      final to = toCard ? top : 0.0;
      final duration = InMotion.of(context)(InMotion.base);
      if (duration == Duration.zero) {
        _scroll.jumpTo(to);
      } else {
        await _scroll.animateTo(to, duration: duration, curve: InMotion.out);
      }
      if (!mounted || !_scroll.hasClients) return;
      // The user took over.
      if ((_scroll.offset - to).abs() > 1) return;
    }
    if (toCard && identical(card, _waitingCard)) {
      _scroll.layOut();
      _hold(card);
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        LayoutBuilder(
          builder: (context, box) {
            if (box.maxHeight != _room) {
              _roomChanged = _room > 0;
              _room = box.maxHeight;
            }
            // A short chat starts at the top.
            return Align(
              alignment: AlignmentDirectional.topStart,
              child: widget.builder(_scroll, this),
            );
          },
        ),
        if (_away)
          PositionedDirectional(
            start: 0,
            end: 0,
            bottom: 0,
            child: switch (_waitingCard) {
              final card? when widget.waiting => widget.dock(card, _toLatest),
              _ => _JumpButton(onPressed: _toLatest),
            },
          ),
      ],
    );
  }
}

/// Down to the newest: small, in the middle, where a row's words and its
/// amount are not.
class _JumpButton extends StatelessWidget {
  const _JumpButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final size = Env.isTouchPrimary ? InSizes.touchTarget : 36.0;
    return Padding(
      padding: const EdgeInsets.only(bottom: InSpacing.sm),
      child: Center(
        heightFactor: 1,
        child: IconButton(
          tooltip: context.tr('assistant_jump_latest'),
          onPressed: onPressed,
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.standard,
          constraints: BoxConstraints.tightFor(width: size, height: size),
          style: IconButton.styleFrom(
            backgroundColor: theme.surface,
            foregroundColor: theme.accentInk,
            side: BorderSide(color: theme.borderStrong),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(InRadii.r2),
            ),
          ),
          icon: const Icon(Icons.arrow_downward, size: 18),
        ),
      ),
    );
  }
}

/// A change waits out of view: whom it is for, what it comes to, and the way to
/// it. A new draft that has been drawn, with nothing to look out for, can be
/// saved from here; anything else is looked at first.
class _ReviewDock extends StatelessWidget {
  const _ReviewDock({
    required this.vm,
    required this.card,
    required this.formatter,
    required this.busy,
    required this.onReview,
  });

  final AssistantViewModel vm;
  final AssistantWriteCard card;
  final Formatter? formatter;

  /// No change can be made just now.
  final bool busy;
  final VoidCallback onReview;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final spec = kAssistantCardSpecs[card.write.name];
    final approves =
        spec != null &&
        assistantSavesDraft(card.write.name) &&
        assistantCardTier(spec, card.data) == AssistantRiskTier.internal &&
        card.approvable &&
        card.drawnAsLoaded &&
        // Never past what it says to look at.
        !card.drawnWithNotes;
    final about = [
      if (spec != null) assistantCardSubject(context, card, spec),
      assistantCardTotal(card, formatter),
    ].nonNulls.where((s) => s.isNotEmpty).join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        InSpacing.sm,
        0,
        InSpacing.sm,
        InSpacing.sm,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Color.alphaBlend(
            theme.accentSoft.withValues(alpha: 0.6),
            theme.assistantCard,
          ),
          border: Border.all(color: theme.accent.withValues(alpha: 0.3)),
          borderRadius: BorderRadius.circular(kAssistantRadius),
          boxShadow: theme.shadow2,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  button: true,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(kAssistantRadius),
                    onTap: onReview,
                    child: Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(
                        14,
                        10,
                        10,
                        10,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 2,
                        children: [
                          AssistantCaps(
                            context.tr('assistant_awaiting'),
                            color: theme.accentInk,
                          ),
                          if (about.isNotEmpty)
                            Text(
                              about,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: theme.ink, fontSize: 14),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 10),
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(64, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(InRadii.r3),
                    ),
                  ),
                  onPressed: !approves
                      ? onReview
                      : busy
                      ? null
                      : () => unawaited(
                          vm.approve(card, expectedTotal: card.expectedTotal),
                        ),
                  child: Text(
                    approves
                        ? assistantCardPrimary(context, card, spec)
                        : context.tr('review'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A [ScrollController] whose list is put where [place] says as it is laid
/// out, so that nothing is ever drawn elsewhere first.
class _PlacedScrollController extends ScrollController {
  _PlacedScrollController(this.place, {super.initialScrollOffset});

  /// The offset it should be at, given where it is; null to leave it there.
  final double? Function(double pixels) place;

  /// Has the list laid out again.
  void layOut() => (position as _PlacedScrollPosition).layOut();

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _PlacedScrollPosition(
    place,
    physics: physics,
    context: context,
    initialPixels: initialScrollOffset,
    oldPosition: oldPosition,
  );
}

class _PlacedScrollPosition extends ScrollPositionWithSingleContext {
  _PlacedScrollPosition(
    this.place, {
    required super.physics,
    required super.context,
    super.initialPixels,
    super.oldPosition,
  });

  final double? Function(double pixels) place;

  /// Times moved in this layout: rows come into it as it moves, so the second
  /// or third is where it stays.
  int _moves = 0;

  void layOut() => notifyListeners();

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    final to = place(pixels)?.clamp(minScrollExtent, maxScrollExtent);
    if (to != null && (to - pixels).abs() > 0.5 && _moves++ < 8) {
      correctPixels(to);
      return false;
    }
    _moves = 0;
    return super.applyContentDimensions(minScrollExtent, maxScrollExtent);
  }
}

/// Tells a screen reader the reply once it is complete — never word by
/// word while it streams, and never again when the list is rebuilt.
class _AnnouncedReply extends StatefulWidget {
  const _AnnouncedReply({
    required this.reply,
    required this.text,
    required this.child,
    this.formatter,
  });

  final Formatter? formatter;
  final AssistantReplyItem reply;
  final String Function() text;
  final Widget child;

  @override
  State<_AnnouncedReply> createState() => _AnnouncedReplyState();
}

class _AnnouncedReplyState extends State<_AnnouncedReply> {
  /// A reply already complete when this row was built was announced (or
  /// read) before; only one that completes while it shows is announced.
  late bool _announced = !widget.reply.streaming;

  @override
  Widget build(BuildContext context) {
    if (!_announced && !widget.reply.streaming) {
      _announced = true;
      final waiting = widget.reply.writes.any(
        (c) => c.state == AssistantWriteState.waiting,
      );
      final notice = widget.reply.notice;
      final text = [
        // Not what they just stopped, often to say something else.
        if (notice != AssistantNotice.stopped) widget.text().trim(),
        if (waiting) context.tr('assistant_awaiting'),
        // A reply that failed usually has no words: the notice is what
        // there is to hear (and when the allowance resets).
        if (notice != null)
          assistantNoticeMessage(
            context,
            notice,
            resetsAt: widget.reply.resetsAt,
            formatter: widget.formatter,
          ),
      ].where((t) => t.isNotEmpty).join('. ');
      if (text.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          SemanticsService.sendAnnouncement(
            View.of(context),
            text,
            Directionality.of(context),
          );
        });
      }
    }
    return widget.child;
  }
}

/// One starter question in the empty state.
class _Starter extends StatelessWidget {
  const _Starter({required this.icon, required this.text, this.onTap});

  final IconData icon;
  final String text;

  /// Null offline.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: InSpacing.sm),
      child: Material(
        color: theme.assistantCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(InRadii.r3),
          side: BorderSide(color: theme.border),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(InRadii.r3),
          onTap: onTap,
          // Offline it can't be sent: it looks it.
          child: Opacity(
            opacity: onTap == null ? 0.5 : 1,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: Env.isTouchPrimary ? 48 : 0,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Icon(icon, size: 18, color: theme.accentInk),
                    const SizedBox(width: InSpacing.sm + 2),
                    Expanded(
                      child: Text(
                        text,
                        style: TextStyle(
                          color: theme.ink,
                          fontSize: 15,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What the assistant can and can't do, in this conversation's phase.
Future<void> _showWhatItCanDo(
  BuildContext context,
  AssistantController controller,
) {
  final changes = controller.offersChanges;
  return showDialog<void>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    builder: (ctx) {
      final theme = ctx.inTheme;
      final style = TextStyle(color: theme.ink2, fontSize: 14, height: 1.4);
      return AlertDialog(
        // Large text on a phone outgrows the screen: the content scrolls.
        scrollable: true,
        title: Semantics(
          header: true,
          headingLevel: 1,
          child: Text(ctx.tr('assistant_what_can')),
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (heading, lines) in [
                (
                  'assistant_can_ask',
                  [
                    'assistant_can_ask_records',
                    if (controller.offers('find_setting'))
                      'assistant_can_ask_find',
                    if (controller.offers('get_settings'))
                      'assistant_can_ask_settings',
                    if (controller.offers('build_report'))
                      'assistant_can_ask_reports',
                    if (controller.offers('review_account'))
                      'assistant_can_ask_review',
                    if (controller.offers('cashflow_outlook'))
                      'assistant_can_ask_cashflow',
                    if (controller.offers('explain_invoice'))
                      'assistant_can_ask_explain',
                  ],
                ),
                if (changes)
                  (
                    'assistant_can_change',
                    [
                      'assistant_can_change_invoices',
                      'assistant_can_change_quotes',
                      if (controller.offers('create_recurring_invoice'))
                        'assistant_can_change_recurring',
                      'assistant_can_change_payments',
                      'assistant_can_change_add',
                      'assistant_can_change_work',
                      'assistant_can_change_archive',
                    ],
                  ),
                ('assistant_can_never', ['assistant_can_never_body']),
              ]) ...[
                Semantics(
                  header: true,
                  headingLevel: 2,
                  child: Text(
                    ctx.tr(heading),
                    style: style.copyWith(
                      color: theme.ink,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                for (final line in lines)
                  Padding(
                    padding: const EdgeInsets.only(top: InSpacing.xs + 2),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ExcludeSemantics(
                          child: SizedBox(
                            width: 16,
                            child: Text('•', style: style),
                          ),
                        ),
                        Expanded(child: Text(ctx.tr(line), style: style)),
                      ],
                    ),
                  ),
                const SizedBox(height: InSpacing.sm * 2),
              ],
              Text(
                ctx.tr('assistant_disclaimer'),
                style: TextStyle(color: theme.ink2, fontSize: 12.5),
              ),
            ],
          ),
        ),
        actions: [
          PrimaryDialogAction(
            label: ctx.tr('ok'),
            onPressed: () => Navigator.of(ctx).pop(),
          ),
        ],
      );
    },
  );
}

/// Measures its child and reports how much its height changed, after the
/// frame that changed it (never during layout). [onChange] null: measures
/// only, so a row keeps the same tree whether or not it is reported.
/// [onLayout] hears of it at once, for the list being laid out.
class _OnHeightChange extends SingleChildRenderObjectWidget {
  const _OnHeightChange({
    required this.onChange,
    required this.onLayout,
    required super.child,
  });

  final ValueChanged<double>? onChange;
  final ValueChanged<_RenderOnHeightChange> onLayout;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderOnHeightChange(onChange, onLayout);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderOnHeightChange renderObject,
  ) => renderObject
    ..onChange = onChange
    ..onLayout = onLayout;
}

class _RenderOnHeightChange extends RenderProxyBox {
  _RenderOnHeightChange(this.onChange, this.onLayout);

  ValueChanged<double>? onChange;
  ValueChanged<_RenderOnHeightChange> onLayout;
  double? _last;

  @override
  void performLayout() {
    super.performLayout();
    final height = size.height;
    onLayout(this);
    final last = _last;
    _last = height;
    final report = onChange;
    if (last == null || report == null || height == last) return;
    final delta = height - last;
    WidgetsBinding.instance.addPostFrameCallback((_) => report(delta));
  }
}
