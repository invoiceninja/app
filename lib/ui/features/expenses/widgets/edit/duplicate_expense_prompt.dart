import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/domain/expenses/duplicate_expenses.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/app/router.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/expenses/review/review_card_view.dart'
    show isolatedValue;
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart';
import 'package:admin/ui/features/expenses/widgets/detail/expense_linked_names.dart';
import 'package:admin/ui/features/expenses/widgets/expense_status_pill.dart';

/// "This may be a duplicate" on New Expense (`docs/expense-duplicates.md`):
/// the saved expenses the new one may repeat, in the banner slot under the
/// receipt strip. A prompt, never a block — Save stays as it is.
///
/// Attach to it is the primary only when the match has no file of its own:
/// two coffees with a receipt each are usually two coffees. Hidden on a
/// phone while the keyboard is up, like the receipt strip; the amount then
/// carries a short note ([DuplicateAmountNote]).
class DuplicateExpensePrompt extends StatelessWidget {
  const DuplicateExpensePrompt({
    super.key,
    required this.vm,
    required this.onAttach,
  });

  final ExpenseEditViewModel vm;

  /// Attach this form's files to the match, then leave the form.
  final Future<void> Function(DuplicateMatch match) onAttach;

  @override
  Widget build(BuildContext context) {
    final matches = vm.possibleDuplicates;
    if (matches.isEmpty) return const SizedBox.shrink();
    final keyboardUp = View.of(context).viewInsets.bottom > 0;
    if (keyboardUp && MediaQuery.sizeOf(context).shortestSide < 600) {
      return const SizedBox.shrink();
    }
    final tokens = context.inTheme;
    final first = matches.first;
    final sameFile = first.reason == DuplicateReason.sameFile;
    final title = sameFile
        ? context.tr('duplicate_same_file_title')
        : matches.length == 1
        ? context.tr('duplicate_title')
        : context.tr('duplicate_title_many', {'count': '${matches.length}'});
    final sub = sameFile
        ? context.tr('duplicate_same_file_sub', {
            'number': _shownNumber(context, first.expense),
          })
        : matches.length == 1
        ? _daysApart(context, first.daysApart)
        : context.tr('duplicate_within_days', {'days': '$kDuplicateDayWindow'});
    final attachable = vm.canAttachToDuplicate && !sameFile;
    final primary =
        attachable && matches.length == 1 && first.expense.documents.isEmpty;
    final pad = Env.isTouchPrimary ? InSizes.touchTarget : 36.0;
    return Semantics(
      container: true,
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: tokens.warningSoft,
          border: Border(bottom: BorderSide(color: tokens.border)),
        ),
        padding: EdgeInsetsDirectional.fromSTEB(
          InSpacing.lg(context),
          InSpacing.sm,
          InSpacing.md(context),
          InSpacing.md(context),
        ),
        alignment: AlignmentDirectional.centerStart,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(
                      Icons.content_copy_outlined,
                      size: 18,
                      color: tokens.warning,
                    ),
                  ),
                  const SizedBox(width: InSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Semantics(
                          header: true,
                          headingLevel: 2,
                          child: Text(
                            title,
                            style: TextStyle(
                              color: tokens.ink,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (sub.isNotEmpty)
                          Text(
                            sub,
                            style: TextStyle(color: tokens.ink2, fontSize: 13),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: InSpacing.sm),
              for (final m in matches)
                Padding(
                  padding: const EdgeInsets.only(bottom: InSpacing.sm),
                  child: DuplicateMatchCard(
                    companyId: vm.companyId,
                    expense: m.expense,
                  ),
                ),
              Wrap(
                spacing: InSpacing.sm,
                runSpacing: InSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (attachable)
                    _attachButton(context, matches, primary: primary),
                  if (matches.length == 1)
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: Size(64, pad),
                        backgroundColor: tokens.surface,
                      ),
                      onPressed: () => _open(context, first.expense),
                      icon: const Icon(Icons.open_in_new, size: 16),
                      label: Text(
                        context.tr('duplicate_open', {
                          'number': _shownNumber(context, first.expense),
                        }),
                      ),
                    ),
                  TextButton(
                    style: TextButton.styleFrom(minimumSize: Size(64, pad)),
                    onPressed: vm.isSaving ? null : vm.keepBothDuplicates,
                    child: Text(
                      matches.length == 1
                          ? context.tr('duplicate_keep_both')
                          : context.tr('duplicate_keep_all'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _attachButton(
    BuildContext context,
    List<DuplicateMatch> matches, {
    required bool primary,
  }) {
    final label = Text(
      matches.length == 1
          ? context.tr('duplicate_attach')
          : context.tr('duplicate_attach_to_one'),
    );
    const icon = Icon(Icons.attach_file, size: 16);
    Future<void> tap() async {
      final m = matches.length == 1
          ? matches.single
          : await _pick(context, matches);
      if (m != null) await onAttach(m);
    }

    final pad = Env.isTouchPrimary ? InSizes.touchTarget : 36.0;
    if (primary) {
      return FilledButton.icon(
        style: FilledButton.styleFrom(minimumSize: Size(64, pad)),
        onPressed: vm.isSaving ? null : tap,
        icon: icon,
        label: label,
      );
    }
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        minimumSize: Size(64, pad),
        backgroundColor: context.inTheme.surface,
      ),
      onPressed: vm.isSaving ? null : tap,
      icon: icon,
      label: label,
    );
  }

  Future<DuplicateMatch?> _pick(
    BuildContext context,
    List<DuplicateMatch> matches,
  ) => showDialog<DuplicateMatch>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    builder: (_) => _PickMatchDialog(companyId: vm.companyId, matches: matches),
  );

  String _daysApart(BuildContext context, int? days) => switch (days) {
    null => context.tr('duplicate_same_details'),
    0 => context.tr('duplicate_same_day'),
    1 => context.tr('duplicate_one_day_apart'),
    _ => context.tr('duplicate_days_apart', {'days': '$days'}),
  };
}

String _number(BuildContext context, Expense e) =>
    e.number.isNotEmpty ? e.number : context.tr('expense');

/// [_number] to draw: a number holds left to right, the word "Expense" is
/// the language's own.
String _shownNumber(BuildContext context, Expense e) =>
    e.number.isEmpty ? _number(context, e) : isolatedValue(context, e.number);

void _open(BuildContext context, Expense e) =>
    goEntityFullDetail(context, '/expenses', e.id);

/// One saved expense a new one may repeat: vendor, number, date and files on
/// the start side, amount and status on the end; the whole card opens it.
class DuplicateMatchCard extends StatelessWidget {
  const DuplicateMatchCard({
    super.key,
    required this.companyId,
    required this.expense,
    this.selected,
    this.onTap,
  });

  final String companyId;
  final Expense expense;

  /// Drawn as a radio in the Attach-to-which dialog; null elsewhere.
  final bool? selected;

  /// Null opens the expense.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final services = context.read<Services>();
    final formatter = services.formatterIfReady(companyId);
    final e = expense;
    final currencyId = e.currencyId.isEmpty ? null : e.currencyId;
    final amount =
        formatter?.money(e.grossAmount, clientCurrencyId: currencyId) ??
        e.grossAmount.toString();
    final date = e.date == null
        ? ''
        : (formatter?.date(e.date!.toIso()) ?? e.date!.toIso());
    final files = switch (e.documents.length) {
      0 => context.tr('duplicate_no_files'),
      1 => context.tr('duplicate_one_file'),
      final n => context.tr('duplicate_files', {'count': '$n'}),
    };
    final isSelected = selected;
    // Beside the name at a large text size they left it no room at all, and
    // the Attach dialog then asked to pick between two amounts.
    final stacked = MediaQuery.textScalerOf(context).scale(1) >= 1.3;
    final total = LtrText(
      amount,
      style: TextStyle(color: tokens.ink, fontWeight: FontWeight.w600),
    );
    final status = ExpenseStatusPill(statusId: e.calculatedStatusId);
    return Material(
      color: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(InRadii.r2),
        side: BorderSide(
          color: isSelected == true ? tokens.accent : tokens.border,
          width: isSelected == true ? 2 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap ?? () => _open(context, e),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 8, 8),
            child: _VendorName(
              companyId: companyId,
              vendorId: e.vendorId,
              builder: (context, vendor) => Row(
                children: [
                  Icon(
                    e.documents.isEmpty
                        ? Icons.receipt_long_outlined
                        : Icons.description_outlined,
                    size: 20,
                    color: tokens.ink3,
                  ),
                  const SizedBox(width: InSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          vendor.isEmpty ? _shownNumber(context, e) : vendor,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: tokens.ink,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          [
                            if (e.number.isNotEmpty && vendor.isNotEmpty)
                              isolatedValue(context, e.number),
                            if (date.isNotEmpty) isolatedValue(context, date),
                            files,
                          ].join(' · '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: tokens.ink3, fontSize: 12),
                        ),
                        if (stacked)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Wrap(
                              spacing: InSpacing.sm,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [total, status],
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (!stacked) ...[
                    const SizedBox(width: InSpacing.sm),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisSize: MainAxisSize.min,
                      children: [total, status],
                    ),
                  ],
                  if (isSelected == null)
                    Icon(
                      Directionality.of(context) == TextDirection.rtl
                          ? Icons.chevron_left
                          : Icons.chevron_right,
                      color: tokens.ink3,
                    )
                  else
                    Padding(
                      padding: const EdgeInsetsDirectional.only(start: 4),
                      child: Icon(
                        isSelected
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked,
                        color: isSelected ? tokens.accent : tokens.ink3,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The vendor's name through [ExpenseLinkedNamesBuilder]; an expense with
/// no vendor (a file match) needs no lookup.
class _VendorName extends StatelessWidget {
  const _VendorName({
    required this.companyId,
    required this.vendorId,
    required this.builder,
  });
  final String companyId;
  final String vendorId;
  final Widget Function(BuildContext context, String vendor) builder;

  @override
  Widget build(BuildContext context) => vendorId.isEmpty
      ? builder(context, '')
      : ExpenseLinkedNamesBuilder(
          companyId: companyId,
          vendorId: vendorId,
          builder: (context, names) => builder(context, names.vendor),
        );
}

/// "Attach to which expense?" — a radio list, the match with no receipt
/// preselected.
class _PickMatchDialog extends StatefulWidget {
  const _PickMatchDialog({required this.companyId, required this.matches});
  final String companyId;
  final List<DuplicateMatch> matches;

  @override
  State<_PickMatchDialog> createState() => _PickMatchDialogState();
}

class _PickMatchDialogState extends State<_PickMatchDialog> {
  late DuplicateMatch? _picked = widget.matches
      .where((m) => m.expense.documents.isEmpty)
      .firstOrNull;
  late final bool _enterReaches = _picked != null;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Semantics(
        header: true,
        headingLevel: 1,
        child: Text(context.tr('duplicate_attach_which')),
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(context.tr('duplicate_attach_which_body')),
            const SizedBox(height: InSpacing.sm),
            for (final m in widget.matches)
              Padding(
                padding: const EdgeInsets.only(bottom: InSpacing.sm),
                child: Semantics(
                  selected: m == _picked,
                  inMutuallyExclusiveGroup: true,
                  child: DuplicateMatchCard(
                    companyId: widget.companyId,
                    expense: m.expense,
                    selected: m == _picked,
                    onTap: () => setState(() => _picked = m),
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.tr('cancel')),
        ),
        // Enter reaches it only when it opens enabled (a match preselected)
        // and so takes the autofocus; one enabled later has no focus.
        PrimaryDialogAction(
          label: context.tr('duplicate_attach_short'),
          enabled: _picked != null,
          showEnterHint: _enterReaches,
          onPressed: () => Navigator.of(context).pop(_picked),
        ),
      ],
    );
  }
}

/// Under the amount on a phone, while the prompt is out of sight behind
/// the keyboard: "May be a duplicate of EXP-0412 · See", where See closes the
/// keyboard so the prompt shows.
class DuplicateAmountNote extends StatelessWidget {
  const DuplicateAmountNote({super.key, required this.vm});
  final ExpenseEditViewModel vm;

  @override
  Widget build(BuildContext context) {
    final matches = vm.possibleDuplicates;
    if (matches.isEmpty) return const SizedBox.shrink();
    final tokens = context.inTheme;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Icon(Icons.content_copy_outlined, size: 13, color: tokens.warning),
        const SizedBox(width: 4),
        Text(
          context.tr('duplicate_note', {
            'number': _shownNumber(context, matches.first.expense),
          }),
          style: TextStyle(color: tokens.warning, fontSize: 12),
        ),
        TextButton(
          style: TextButton.styleFrom(
            minimumSize: const Size(44, 44),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            textStyle: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          onPressed: () => FocusManager.instance.primaryFocus?.unfocus(),
          child: Text(context.tr('duplicate_see')),
        ),
      ],
    );
  }
}
