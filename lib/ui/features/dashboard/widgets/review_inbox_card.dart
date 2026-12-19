import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/entity_links.dart' show kExpenseReviewRoute;
import 'package:admin/app/env.dart';
import 'package:admin/app/review_inbox_controller.dart';
import 'package:admin/app/services.dart';
import 'package:admin/ui/features/expenses/review/review_inbox_screen.dart'
    show ReviewInboxVisit;
import 'package:admin/domain/expenses/review_inbox.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/dashboard/widgets/card_shell.dart';
import 'package:admin/ui/features/dashboard/widgets/list_card.dart';
import 'package:admin/ui/features/dashboard/widgets/list_card_skeleton.dart';

/// The dashboard's Expenses to review panel (docs/expense-review-inbox.md
/// § The dashboard panel): how many of each kind of review card there are,
/// each row opening the inbox on that kind, and "Review N" opening it whole —
/// never a blind Confirm. A zero-count kind has no row.
///
/// The counts are [controller]'s, from what the device holds. The panel may
/// ask for the inbox's check for more when it first shows in a session
/// (`ensureCoverage`); "All caught up" waits for it, as the inbox does.
class ReviewInboxCard extends StatefulWidget {
  const ReviewInboxCard({super.key, required this.controller, this.backOnline});

  final ReviewInboxController controller;

  /// Fires when the device comes back online; `Services.backOnline` when
  /// null. A check for more that found the device offline, or failed, is
  /// asked again then.
  final Listenable? backOnline;

  /// The rows' order and words, one per kind.
  static const List<(ReviewCardKind, IconData, String)> rows = [
    (ReviewCardKind.pair, Icons.link, 'review_panel_pairs'),
    (
      ReviewCardKind.transactionNeedsExpense,
      Icons.account_balance_outlined,
      'review_panel_needs_expense_label',
    ),
    (
      ReviewCardKind.transactionNeedsReceipt,
      Icons.receipt_long_outlined,
      'review_panel_needs_receipt_label',
    ),
    (
      ReviewCardKind.receiptNeedsDetails,
      Icons.document_scanner_outlined,
      'review_panel_needs_details',
    ),
    (
      ReviewCardKind.duplicate,
      Icons.file_copy_outlined,
      'review_panel_duplicates',
    ),
  ];

  @override
  State<ReviewInboxCard> createState() => _ReviewInboxCardState();
}

class _ReviewInboxCardState extends State<ReviewInboxCard> {
  /// The company this panel last asked the check for more for.
  String? _askedFor;
  Listenable? _backOnline;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onController);
    _backOnline = widget.backOnline ?? context.read<Services?>()?.backOnline;
    _backOnline?.addListener(_onBackOnline);
    _onController();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onController);
    _backOnline?.removeListener(_onBackOnline);
    super.dispose();
  }

  /// The panel showing is one of the two places that may ask the server (the
  /// inbox screen is the other); the badge never does. Asked again for a new
  /// company — this State outlives a switch — and once the controller's
  /// answer is gone (a wipe), never twice for one: the controller's own guard
  /// keeps it once a session per company.
  void _onController() {
    final c = widget.controller;
    if (!mounted || !c.enabled || c.companyId.isEmpty) return;
    if (_askedFor == c.companyId && c.coverage != ReviewCoverage.idle) return;
    _askedFor = c.companyId;
    unawaited(c.ensureCoverage());
  }

  /// Back online: a check that found the device offline, or failed, goes
  /// again.
  void _onBackOnline() {
    final c = widget.controller;
    if (!mounted) return;
    if (c.coverage == ReviewCoverage.offline ||
        c.coverage == ReviewCoverage.failed) {
      unawaited(c.ensureCoverage());
    }
  }

  void _open(BuildContext context, [ReviewCardKind? kind]) => context.go(
    kind == null
        ? kExpenseReviewRoute
        : '$kExpenseReviewRoute?kind=${kind.name}',
    // A fresh visit: the inbox opens on this kind's chip even if it was left
    // on another (`ReviewInboxVisit`).
    extra: ReviewInboxVisit(),
  );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        final total = c.totalCount;
        return DashboardCardShell(
          title: context.tr('expenses_to_review'),
          trailing: c.ready && total > 0
              ? DashboardCardFooterLink(
                  key: const ValueKey('review_panel_all'),
                  label: context.tr('review_button', {'count': '$total'}),
                  onTap: () => _open(context),
                )
              : null,
          padding: EdgeInsets.zero,
          child: _body(context, c),
        );
      },
    );
  }

  Widget _body(BuildContext context, ReviewInboxController c) {
    final tr = context.tr;
    // A run that failed is unknown, not zero: say so, with Retry.
    if (c.runFailed) return DashboardPanelError(onRetry: c.retry);
    if (!c.ready) {
      return Padding(
        padding: EdgeInsets.symmetric(
          horizontal: InSpacing.lg(context),
          vertical: InSpacing.sm,
        ),
        child: const ListCardSkeleton(rowCount: 3),
      );
    }
    if (c.totalCount == 0) {
      return switch (c.coverage) {
        ReviewCoverage.done => DashboardPanelMessage(
          title: tr('review_all_caught_up'),
          subtitle: c.bankCards
              ? tr('review_all_caught_up_detail')
              : tr('review_all_caught_up_no_bank'),
        ),
        // Offline it goes again by itself once back online; a check that
        // failed online needs a Retry.
        ReviewCoverage.offline => DashboardPanelMessage(
          title: tr('review_offline_empty'),
        ),
        ReviewCoverage.failed => DashboardPanelError(
          message: tr('review_failed_empty'),
          onRetry: () => unawaited(c.ensureCoverage()),
        ),
        ReviewCoverage.idle || ReviewCoverage.checking => DashboardPanelMessage(
          title: tr('review_checking'),
        ),
      };
    }
    final counts = {for (final c in c.allCards) c.kind: 0};
    for (final card in c.allCards) {
      counts[card.kind] = counts[card.kind]! + 1;
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: InSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (kind, icon, key) in ReviewInboxCard.rows)
            if ((counts[kind] ?? 0) > 0)
              _Row(
                key: ValueKey('review_panel_${kind.name}'),
                icon: icon,
                label: tr(key),
                count: counts[kind]!,
                onTap: () => _open(context, kind),
              ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.icon,
    required this.label,
    required this.count,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final touch = Env.isTouchPrimary;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: touch ? InSizes.touchTarget : 40,
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: InSpacing.lg(context),
              vertical: 6,
            ),
            child: MergeSemantics(
              child: Row(
                children: [
                  Icon(icon, size: 18, color: tokens.ink3),
                  const SizedBox(width: InSpacing.sm),
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(color: tokens.ink, fontSize: 14),
                    ),
                  ),
                  const SizedBox(width: InSpacing.sm),
                  LtrText(
                    '$count',
                    style: TextStyle(
                      color: tokens.ink,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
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
