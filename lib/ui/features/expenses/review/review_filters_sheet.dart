import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/review_inbox_controller.dart';
import 'package:admin/domain/expenses/review_inbox.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/expenses/review/review_card_view.dart'
    show isolatedValue;
import 'package:admin/utils/number_label.dart';

/// The review inbox's Filters (docs/expense-review-inbox.md § Filters): the
/// bank account, the window (the last 60 days, or Show older's 365), and the
/// dismissed cards with Restore. A bottom sheet on a phone, a dialog
/// elsewhere; every change applies at once.
Future<void> showReviewFilters(
  BuildContext context, {
  required ReviewInboxController controller,
}) {
  final body = ReviewFiltersBody(controller: controller);
  if (Breakpoints.isPhone(context)) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      anchorPoint: foldAnchorPoint(context),
      backgroundColor: context.inTheme.surface,
      builder: (_) => SingleChildScrollView(
        padding: EdgeInsets.all(InSpacing.lg(context)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              headingLevel: 1,
              child: Text(
                context.tr('filters'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            SizedBox(height: InSpacing.md(context)),
            body,
          ],
        ),
      ),
    );
  }
  return showDialog<void>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    builder: (ctx) => AlertDialog(
      title: Semantics(
        header: true,
        headingLevel: 1,
        child: Text(ctx.tr('filters')),
      ),
      content: SizedBox(width: 420, child: SingleChildScrollView(child: body)),
      actions: [
        PrimaryDialogAction(
          label: ctx.tr('close'),
          showEnterHint: false,
          onPressed: () => Navigator.of(ctx).pop(),
        ),
      ],
    ),
  );
}

/// The Filters' fields over [controller].
class ReviewFiltersBody extends StatefulWidget {
  const ReviewFiltersBody({super.key, required this.controller});

  final ReviewInboxController controller;

  @override
  State<ReviewFiltersBody> createState() => _ReviewFiltersBodyState();
}

class _ReviewFiltersBodyState extends State<ReviewFiltersBody> {
  bool _showDismissed = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final tr = context.tr;
    final c = widget.controller;
    TextStyle label() => TextStyle(
      color: tokens.ink2,
      fontSize: 13,
      fontWeight: FontWeight.w600,
    );
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final accounts = c.bankAccountNames;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (c.bankCards && accounts.isNotEmpty) ...[
              Text(tr('bank_account'), style: label()),
              const SizedBox(height: InSpacing.xs),
              DropdownButtonFormField<String?>(
                key: const ValueKey('review_filter_account'),
                initialValue: accounts.containsKey(c.accountFilter)
                    ? c.accountFilter
                    : null,
                isExpanded: true,
                items: [
                  DropdownMenuItem<String?>(
                    value: null,
                    child: Text(tr('review_all_accounts')),
                  ),
                  for (final MapEntry(:key, :value) in accounts.entries)
                    DropdownMenuItem<String?>(value: key, child: Text(value)),
                ],
                // One line that says it was cut: a wrapped name showed only
                // its first line, as if that were all of it.
                selectedItemBuilder: (context) => [
                  for (final name in [
                    tr('review_all_accounts'),
                    ...accounts.values,
                  ])
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: c.setAccountFilter,
              ),
              SizedBox(height: InSpacing.lg(context)),
            ],
            Text(tr('review_dates'), style: label()),
            RadioGroup<bool>(
              groupValue: c.windowDays >= kReviewWideWindowDays,
              onChanged: (wide) {
                if (wide != null) c.setWide(wide);
              },
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  RadioListTile<bool>(
                    key: const ValueKey('review_filter_recent'),
                    value: false,
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr('review_last_60_days')),
                  ),
                  RadioListTile<bool>(
                    key: const ValueKey('review_filter_wide'),
                    value: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr('review_last_365_days')),
                  ),
                ],
              ),
            ),
            SizedBox(height: InSpacing.md(context)),
            SwitchListTile(
              key: const ValueKey('review_filter_dismissed'),
              contentPadding: EdgeInsets.zero,
              value: _showDismissed,
              onChanged: (on) => setState(() => _showDismissed = on),
              title: Text(tr('review_show_dismissed')),
            ),
            if (_showDismissed)
              if (c.dismissed.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: InSpacing.sm),
                  child: Text(
                    tr('review_nothing_dismissed'),
                    style: TextStyle(color: tokens.ink3),
                  ),
                )
              else
                for (final d in c.dismissed)
                  _DismissedRow(
                    key: ValueKey('review_dismissed_${d.key}'),
                    dismissal: d,
                    vendorNames: c.vendorNames,
                    onRestore: () => unawaited(c.undismiss(d.key)),
                  ),
          ],
        );
      },
    );
  }
}

/// One dismissed card: what it named, and Restore.
class _DismissedRow extends StatelessWidget {
  const _DismissedRow({
    super.key,
    required this.dismissal,
    required this.vendorNames,
    required this.onRestore,
  });

  final ReviewDismissal dismissal;
  final Map<String, String> vendorNames;
  final VoidCallback onRestore;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final tr = context.tr;
    final t = dismissal.transaction;
    final e = dismissal.expense;
    final kind = dismissal.key.startsWith('pair:')
        ? tr('review_not_a_pair')
        : tr('review_no_receipt_needed');
    final names = [
      if (e != null)
        (vendorNames[e.vendorId] ?? '').isNotEmpty
            ? vendorNames[e.vendorId]!
            : (e.number.isEmpty
                  ? tr('expense')
                  : isolatedValue(context, numberLabel(e.number))),
      if (t != null) t.description.isEmpty ? tr('transaction') : t.description,
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  names.isEmpty ? kind : names,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: tokens.ink, fontSize: 14),
                ),
                Text(kind, style: TextStyle(color: tokens.ink3, fontSize: 12)),
              ],
            ),
          ),
          const SizedBox(width: InSpacing.sm),
          TextButton(
            onPressed: onRestore,
            style: TextButton.styleFrom(minimumSize: const Size(64, 40)),
            child: Text(tr('restore')),
          ),
        ],
      ),
    );
  }
}
