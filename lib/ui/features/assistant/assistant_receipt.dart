import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/domain/assistant/assistant_card_spec.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/assistant/assistant_card_body.dart';
import 'package:admin/ui/features/assistant/assistant_reply.dart';
import 'package:admin/ui/features/assistant/assistant_view_model.dart';
import 'package:admin/utils/formatting.dart';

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
    this.onChanged,
    this.followUps,
  });

  final AssistantWriteCard card;
  final AssistantCardSpec spec;
  final Formatter? formatter;
  final AssistantOpenRecord onOpenRecord;

  /// Deletes the draft a change saved; null where it can't be offered.
  final Future<bool> Function(String id)? onDeleteDraft;

  /// Redraws the card after its draft is deleted.
  final VoidCallback? onChanged;

  /// Drawn under a change that was made.
  final AssistantFollowUpsBuilder? followUps;

  bool get _savesDraft => spec.undo == AssistantCardUndo.deleteDraft;
  bool get _done => card.state == AssistantWriteState.done;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final outcome = card.outcome;
    final plan = card.data?.plan;
    final recordIds = outcome?.recordIds ?? const <String>[];
    final numbers = {
      for (final r in plan?.rows ?? const <AssistantPlanRow>[])
        r.invoice.id: r.invoice.number,
      // The number a draft got when it was marked sent.
      ...?outcome?.numbers,
    };
    final clientOf = {
      for (final r in plan?.rows ?? const <AssistantPlanRow>[])
        r.invoice.id: card.data?.clients[r.invoice.clientId]?.label,
    };
    String label(String id) => numbers[id]?.isNotEmpty == true
        ? numbers[id]!
        : context.tr(spec.record.labelKey);
    String linkLabel(String id) => [
      label(id),
      clientOf[id],
    ].where((v) => v != null && v.isNotEmpty).join(' · ');

    final details = <Widget>[
      // Some were made and some couldn't be confirmed: the links are the
      // ones that were.
      if (!_done && recordIds.isNotEmpty) _text(context, _doneText(context)),
      if (card.draftDeleted)
        _text(context, context.tr('assistant_draft_deleted'))
      else if (recordIds.isNotEmpty)
        Wrap(
          spacing: 12,
          runSpacing: 4,
          children: [
            for (final id in recordIds)
              _link(
                context,
                _savesDraft ? context.tr('open') : linkLabel(id),
                () => onOpenRecord(spec.record.path, id),
              ),
          ],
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
      // Where to look for a draft that may have been saved.
      if (card.state == AssistantWriteState.unknown &&
          _savesDraft &&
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
      if (outcome?.expectedAmount case final expected?)
        _text(
          context,
          context.tr(spec.record.totalDiffersKey, {
            'amount': assistantCardMoney(card, formatter, expected),
          }),
          color: theme.warning,
        ),
      if (_done && !card.draftDeleted) ?_undoRow(context),
    ];

    return Container(
      decoration: BoxDecoration(
        color: _done ? theme.surfaceAlt : theme.warningSoft,
        border: Border.all(color: _done ? theme.border : Colors.transparent),
        borderRadius: BorderRadius.circular(InRadii.r3),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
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
        ],
      ),
    );
  }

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
      AssistantWriteState.unknown when _savesDraft => context.tr(
        spec.record.unknownCreateKey,
        {'client': _clientName(context)},
      ),
      AssistantWriteState.unknown => context.tr('assistant_unknown'),
      // Already a sentence of its own.
      _ when outcome?.reasonKey == 'assistant_nothing_left' => context.tr(
        'assistant_nothing_left',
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
      '${card.write.call.data['client_id'] ?? ''}';

  String _clientName(BuildContext context) =>
      assistantClientLabel(context, card.data?.clients[_clientId]?.label);

  /// How to take it back: a button, a sentence, or that it can't be.
  Widget? _undoRow(BuildContext context) {
    final theme = context.inTheme;
    final ids = card.outcome?.recordIds ?? const <String>[];
    switch (spec.undo) {
      // A draft the user didn't want goes the way it came: the normal
      // delete, confirmed, while it is still a draft.
      case AssistantCardUndo.deleteDraft:
        final delete = onDeleteDraft;
        if (delete == null || ids.length != 1) return null;
        return Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            style: _linkStyle.copyWith(
              foregroundColor: WidgetStatePropertyAll(theme.overdue),
            ),
            onPressed: () async {
              if (!await delete(ids.single)) return;
              card.draftDeleted = true;
              onChanged?.call();
            },
            child: Text(context.tr('assistant_delete_draft')),
          ),
        );
      case AssistantCardUndo.sentence:
        return _text(
          context,
          context.tr('assistant_undo_how', {'undo': context.tr(spec.undoKey!)}),
        );
      case AssistantCardUndo.none:
        if (spec.tier != AssistantRiskTier.outward) return null;
        return _text(context, switch (_sentTo(context)) {
          final to? => context.tr('assistant_emailed_to', {'recipients': to}),
          null => context.tr('assistant_email_note'),
        });
    }
  }

  /// Who the emails went to, as the card showed them.
  String? _sentTo(BuildContext context) {
    final plan = card.data?.plan;
    final outcome = card.outcome;
    if (plan == null || outcome == null) return null;
    final emails = <String>{
      for (final r in plan.rows)
        if (outcome.recordIds.contains(r.invoice.id))
          for (final c
              in assistantRecipients(r.invoice, plan.contacts) ??
                  const <AssistantContact>[])
            if (c.email.isNotEmpty) c.email,
    }.toList();
    if (emails.isEmpty) return null;
    return emails.length <= 3
        ? emails.join(', ')
        : context.tr('assistant_and_more', {
            'names': emails.take(3).join(', '),
            'count': '${emails.length - 3}',
          });
  }

  Widget _text(BuildContext context, String text, {Color? color}) => Text(
    text,
    style: TextStyle(fontSize: 12.5, color: color ?? context.inTheme.ink3),
  );

  ButtonStyle get _linkStyle => TextButton.styleFrom(
    padding: EdgeInsets.zero,
    minimumSize: Size(0, Env.isTouchPrimary ? 44 : 32),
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
