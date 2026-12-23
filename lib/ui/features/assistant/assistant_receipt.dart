import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/domain/assistant/assistant_card_spec.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_payment.dart';
import 'package:admin/domain/assistant/assistant_task_time.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/assistant/assistant_card_body.dart';
import 'package:admin/ui/features/assistant/assistant_reply.dart';
import 'package:admin/ui/features/assistant/assistant_style.dart';
import 'package:admin/ui/features/assistant/assistant_view_model.dart';
import 'package:admin/utils/formatting.dart';
import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';

/// What to ask next after a change, under its receipt.
typedef AssistantFollowUpsBuilder =
    Widget Function(BuildContext context, AssistantWriteCard card);

/// What the app says happened (never the model): the headline, links to the
/// records, what was skipped and why, and how to take it back.
class AssistantReceipt extends StatelessWidget {
  const AssistantReceipt({
    super.key,
    required this.card,
    required this.spec,
    required this.formatter,
    required this.onOpenRecord,
    this.onDeleteDraft,
    this.onUndo,
    this.onChanged,
    this.followUps,
  });

  final AssistantWriteCard card;
  final AssistantCardSpec spec;
  final Formatter? formatter;
  final AssistantOpenRecord onOpenRecord;

  /// Deletes the draft a change saved; null where it can't be offered.
  final Future<bool> Function(String id)? onDeleteDraft;

  /// Takes an archive or a restore back; null where it can't be offered, and
  /// it answers null where it couldn't be.
  final Future<AssistantUndone?> Function()? onUndo;

  /// Redraws the card after its draft is deleted, or it was undone.
  final VoidCallback? onChanged;

  /// Drawn under a change that was made.
  final AssistantFollowUpsBuilder? followUps;

  bool get _savesDraft => spec.undo == AssistantCardUndo.deleteDraft;

  /// Saves one new record, a draft or not.
  bool get _creates => _savesDraft || card.write.call.operation == 'store';
  bool get _done => card.state == AssistantWriteState.done;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final outcome = card.outcome;
    final plan = card.data?.plan;
    final recordIds = outcome?.recordIds ?? const <String>[];
    final payment = card.data?.payment;
    final numbers = {
      for (final r in plan?.rows ?? const <AssistantPlanRow>[])
        r.record.id: r.record.label(plan!.doc),
      // The number a draft got when it was marked sent.
      ...?outcome?.numbers,
    };
    final clientIdOf = {
      for (final r in plan?.rows ?? const <AssistantPlanRow>[])
        r.record.id: r.record.clientId,
    };
    final clientOf = {
      for (final e in clientIdOf.entries)
        e.key: card.data?.clients[e.value]?.label,
    };
    String label(String id) => numbers[id]?.isNotEmpty == true
        ? numbers[id]!
        : context.tr(spec.record.labelKey);
    String linkLabel(String id) => [
      label(id),
      clientOf[id],
      // What a timer that was stopped had run.
      if (outcome?.times[id] case final time?) assistantHours(time),
    ].where((v) => v != null && v.isNotEmpty).join(' · ');
    // What a record became (a quote's invoice) is what there is to open now:
    // its link names it as what it is.
    String madeLabel(String id, AssistantCreatedRecord made) => [
      made.number.isEmpty
          ? context.tr(made.doc.type)
          : '${context.tr(made.doc.type)} ${made.number}',
      clientOf[id],
    ].where((v) => v != null && v.isNotEmpty).join(' · ');

    // What a change saved is linked as what it is, by its number, and for
    // whom; a client, a product or a task by its name.
    String savedLabel(String id) {
      final record = card.data?.record;
      if (record != null && card.doc != AssistantDoc.expense) {
        return linkLabel(id);
      }
      final number = outcome?.numbers[id] ?? '';
      return [
        number.isNotEmpty
            ? '${context.tr(spec.record.labelKey)} $number'
            : context.tr(
                _savesDraft ? spec.record.draftKey : spec.record.labelKey,
              ),
        record?.name ??
            card.data?.create?.clientName ??
            card.data?.clients[_clientId]?.label,
      ].where((v) => v != null && v.isNotEmpty).join(' · ');
    }

    final details = <Widget>[
      // Some were made and some couldn't be confirmed: the links are the
      // ones that were.
      if (!_done && recordIds.isNotEmpty) _text(context, _doneText(context)),
      if (card.draftDeleted)
        _text(context, context.tr('assistant_draft_deleted'))
      else if (card.undo case final undo?) ...[
        _text(
          context,
          undo.left.isEmpty
              ? context.tr('assistant_undone')
              : context.tr('assistant_undone_some', {
                  'count': '${undo.ids.length}',
                  'total': '${undo.ids.length + undo.left.length}',
                }),
        ),
        for (final MapEntry(key: id, value: reason) in undo.left.entries)
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _link(
                context,
                linkLabel(id),
                () => onOpenRecord(spec.record.path, id),
              ),
              _text(
                context,
                context.tr('assistant_undo_left', {
                  'reason': context.tr(reason),
                }),
                color: theme.ink2,
              ),
            ],
          ),
      ] else if (recordIds.isNotEmpty)
        Wrap(
          spacing: 12,
          runSpacing: 4,
          children: [
            for (final id in recordIds)
              if (outcome?.created[id] case final made?)
                _link(
                  context,
                  madeLabel(id, made),
                  () => onOpenRecord(made.doc.path, made.id),
                )
              else
                _link(
                  context,
                  _creates ? savedLabel(id) : linkLabel(id),
                  () => onOpenRecord(spec.record.path, id),
                ),
          ],
        ),
      for (final MapEntry(key: id, value: made)
          in (outcome?.created ?? const <String, AssistantCreatedRecord>{})
              .entries)
        if (made.expectedAmount case final expected?)
          _text(
            context,
            '${madeLabel(id, made)} · '
            '${context.tr('assistant_total_differs', {'amount': assistantClientMoney(card, formatter, clientIdOf[id] ?? '', Decimal.tryParse(expected) ?? Decimal.zero)})}',
            color: theme.warning,
          ),
      // A payment that wasn't recorded: what changed.
      for (final line in payment?.lines ?? const <AssistantPaymentLine>[])
        if (outcome?.balances[line.invoiceId] case final balance?)
          _text(
            context,
            context.tr('assistant_balance_now', {
              'invoice': line.invoice?.number ?? '',
              'amount': _money(balance),
            }),
            color: theme.ink2,
          ),
      for (final skip in (outcome?.skipped ?? const {}).entries)
        _text(
          context,
          '${label(skip.key)} · ${context.tr('assistant_skipped', {'reason': context.tr(skip.value)})}',
          color: theme.ink2,
        ),
      for (final id in outcome?.unknownIds ?? const <String>[])
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _link(
              context,
              linkLabel(id),
              () => onOpenRecord(spec.record.path, id),
            ),
            _text(
              context,
              context.tr('assistant_unconfirmed'),
              color: theme.ink2,
            ),
          ],
        ),
      // Where to look for what may have been saved.
      if (card.state == AssistantWriteState.unknown &&
          _creates &&
          card.data?.record == null &&
          _clientId.isNotEmpty)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: _link(
            context,
            _clientName(context),
            () => onOpenRecord('clients', _clientId),
          ),
        ),
      if (_done && _savesDraft && outcome?.createdAmount != null)
        _text(
          context,
          context.tr('assistant_created_total', {
            'amount': assistantCardMoney(
              card,
              formatter,
              outcome!.createdAmount!,
            ),
          }),
        ),
      if (spec.nextKey case final key? when _done && !card.draftDeleted)
        _text(context, context.tr(key)),
      if (_done && payment != null) ...[
        _text(
          context,
          [
            if (recordIds.isEmpty) _clientName(context),
            _money(outcome?.createdAmount ?? '${payment.amount}'),
            if (payment.unapplied > Decimal.zero)
              '${context.tr('unapplied')} '
                  '${_money('${payment.unapplied}')}',
          ].join(' · '),
        ),
        if (payment.emailsReceipt)
          _text(
            context,
            _emailedTo(context, [
              for (final c in payment.recipients ?? const <AssistantContact>[])
                if (c.email.isNotEmpty) c.email,
            ]),
          ),
      ],
      if (outcome?.expectedAmount case final expected?)
        _text(
          context,
          context.tr(spec.record.totalDiffersKey, {
            'amount': payment == null
                ? assistantCardMoney(card, formatter, expected)
                : _money(expected),
          }),
          color: theme.warning,
        ),
      if (_done && !card.draftDeleted && !card.undone) ?_undoRow(context),
    ];

    return Container(
      decoration: BoxDecoration(
        color: _done ? theme.assistantCard : theme.warningSoft,
        border: Border.all(color: _done ? theme.border : Colors.transparent),
        borderRadius: BorderRadius.circular(kAssistantRadius),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                _done ? Icons.check_circle : Icons.error_outline,
                size: 18,
                color: _done ? theme.paid : theme.warning,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _headline(context),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          for (final detail in details)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 26, top: 6),
              child: detail,
            ),
          if (_done && followUps != null) followUps!(context, card),
          if (_done && !card.draftDeleted) ?_deleteDraft(context),
        ],
      ),
    );
  }

  /// An amount in the currency of the client a payment is from.
  String _money(String amount) => assistantClientMoney(
    card,
    formatter,
    _clientId,
    Decimal.tryParse(amount) ?? Decimal.zero,
  );

  /// "Marked 2 invoices paid".
  String _doneText(BuildContext context) => context.tr(spec.doneKey, {
    'records': assistantCountLabel(
      context,
      spec,
      card.outcome?.recordIds.length ?? 0,
    ),
  });

  String _headline(BuildContext context) {
    final outcome = card.outcome;
    return switch (card.state) {
      AssistantWriteState.done => _doneText(context),
      AssistantWriteState.unknown when _creates => context.tr(
        spec.record.unknownCreateKey,
        {'client': _clientName(context), 'name': card.data?.record?.name ?? ''},
      ),
      AssistantWriteState.unknown => context.tr(spec.record.unknownKey),
      // Already a sentence of its own.
      _ when outcome?.reasonKey == 'assistant_nothing_left' => context.tr(
        spec.record.nothingLeftKey,
      ),
      _ => context.tr('assistant_not_done', {
        'reason':
            outcome?.serverMessage ??
            context.tr(outcome?.reasonKey ?? 'assistant_error'),
      }),
    };
  }

  /// The client a new draft is for; a copy's is the copied invoice's.
  String get _clientId =>
      card.data?.clone?.source.clientId ??
      card.data?.recurring?.source?.clientId ??
      card.data?.project?.clientId ??
      '${card.write.call.data['client_id'] ?? ''}';

  String _clientName(BuildContext context) =>
      assistantClientLabel(context, card.data?.clients[_clientId]?.label);

  /// How to take it back: a button, a sentence, or that it can't be.
  Widget? _undoRow(BuildContext context) {
    final theme = context.inTheme;
    switch (spec.undo) {
      // Last on the receipt ([_deleteDraft]).
      case AssistantCardUndo.deleteDraft:
        return null;
      case AssistantCardUndo.inverse:
        final undo = onUndo;
        if (undo == null) return null;
        return Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            style: _linkStyle.copyWith(
              foregroundColor: WidgetStatePropertyAll(theme.accentInk),
            ),
            onPressed: () async {
              // It reads the records first: a second tap waits for nothing.
              if (card.undoing) return;
              card.undoing = true;
              try {
                final undone = await undo();
                if (undone == null) return;
                card.undo = undone;
              } finally {
                card.undoing = false;
              }
              onChanged?.call();
            },
            child: Text(context.tr('undo')),
          ),
        );
      case AssistantCardUndo.sentence:
        return _text(
          context,
          context.tr('assistant_undo_how', {
            'undo': context.tr(assistantUndoKey(spec, card.data)!),
          }),
        );
      case AssistantCardUndo.none:
        if (spec.tier != AssistantRiskTier.outward) return null;
        return _text(context, _emailedTo(context, _sentTo));
    }
  }

  /// A draft the user didn't want goes the way it came: the normal delete,
  /// confirmed, while it is still a draft. After what else can be done with
  /// it, and quiet: it is the least likely.
  Widget? _deleteDraft(BuildContext context) {
    final delete = onDeleteDraft;
    final ids = card.outcome?.recordIds ?? const <String>[];
    if (spec.undo != AssistantCardUndo.deleteDraft ||
        delete == null ||
        ids.length != 1) {
      return null;
    }
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 26, top: 6),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton(
          style: _linkStyle,
          onPressed: () async {
            if (!await delete(ids.single)) return;
            card.draftDeleted = true;
            onChanged?.call();
          },
          child: Text(
            context.tr('assistant_delete_draft'),
            style: const TextStyle(fontSize: 13),
          ),
        ),
      ),
    );
  }

  /// Who the emails went to, as the card showed them.
  List<String> get _sentTo {
    final plan = card.data?.plan;
    final outcome = card.outcome;
    if (plan == null || outcome == null) return const [];
    return <String>{
      for (final r in plan.rows)
        if (outcome.recordIds.contains(r.record.id))
          for (final c
              in assistantRecipients(r.record, plan.contacts) ??
                  const <AssistantContact>[])
            if (c.email.isNotEmpty) c.email,
    }.toList();
  }

  String _emailedTo(BuildContext context, List<String> emails) => emails.isEmpty
      ? context.tr('assistant_email_note')
      : context.tr('assistant_emailed_to', {
          'recipients': emails.length <= 3
              ? emails.join(', ')
              : context.tr('assistant_and_more', {
                  'names': emails.take(3).join(', '),
                  'count': '${emails.length - 3}',
                }),
        });

  Widget _text(BuildContext context, String text, {Color? color}) => Text(
    text,
    style: TextStyle(fontSize: 12.5, color: color ?? context.inTheme.ink2),
  );

  ButtonStyle get _linkStyle => TextButton.styleFrom(
    padding: EdgeInsets.zero,
    minimumSize: Size(0, Env.isTouchPrimary ? InSizes.touchTarget : 32),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );

  Widget _link(BuildContext context, String label, VoidCallback onTap) {
    final theme = context.inTheme;
    return TextButton(
      style: _linkStyle,
      onPressed: onTap,
      child: Text(
        label,
        style: TextStyle(
          color: theme.accentInk,
          decoration: TextDecoration.underline,
          decorationColor: theme.accentInk.withValues(alpha: 0.4),
        ),
      ),
    );
  }
}
