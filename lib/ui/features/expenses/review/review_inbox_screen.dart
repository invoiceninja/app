import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/docs_links.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/review_inbox_controller.dart';
import 'package:admin/app/services.dart';
import 'package:admin/domain/expenses/review_inbox.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/widgets/empty_state.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/expenses/review/review_card_view.dart';
import 'package:admin/ui/features/expenses/review/review_inbox_actions.dart';
import 'package:admin/ui/features/help/open_help.dart';
import 'package:admin/utils/formatting.dart';

/// `/expenses/review`: every expense and transaction that needs a person,
/// each card saying why and what one tap does (docs/expense-review-inbox.md
/// § The inbox screen and its controller). The cards are
/// [ReviewInboxController]'s; this screen asks it for the coverage fetches
/// when it opens, and draws them through [ReviewInboxView].
class ReviewInboxScreen extends StatefulWidget {
  const ReviewInboxScreen({super.key, this.backOnline});

  /// Fires when the device comes back online; `Services.backOnline` when
  /// null. A check for more that found the device offline, or failed, is
  /// asked again then.
  final Listenable? backOnline;

  @override
  State<ReviewInboxScreen> createState() => _ReviewInboxScreenState();
}

class _ReviewInboxScreenState extends State<ReviewInboxScreen> {
  ReviewInboxController? _controller;
  StreamSubscription<bool>? _onlineSub;
  Listenable? _backOnline;
  bool _offline = false;
  String? _coverageAskedFor;
  Formatter? _formatter;
  String? _formatterFor;

  @override
  void initState() {
    super.initState();
    _controller = context.read<ReviewInboxController?>();
    _controller?.addListener(_onController);
    final services = context.read<Services?>();
    _onlineSub = services?.connectivity.isOnlineStream.listen((online) {
      if (mounted && _offline == online) setState(() => _offline = !online);
    });
    _backOnline = widget.backOnline ?? services?.backOnline;
    _backOnline?.addListener(_onBackOnline);
    _onController();
  }

  /// Back online with the screen open: the check for more goes again if it
  /// could not finish.
  void _onBackOnline() {
    final c = _controller;
    if (c == null || !mounted) return;
    if (c.coverage == ReviewCoverage.offline ||
        c.coverage == ReviewCoverage.failed) {
      unawaited(c.ensureCoverage());
    }
  }

  /// Asks for the coverage fetches once per company this screen shows, and
  /// keeps the company's formatter at hand.
  void _onController() {
    final c = _controller;
    if (c == null || !mounted) return;
    final companyId = c.companyId;
    if (companyId.isEmpty) return;
    if (_coverageAskedFor != companyId) {
      _coverageAskedFor = companyId;
      unawaited(c.ensureCoverage());
    }
    if (_formatterFor != companyId) {
      _formatterFor = companyId;
      final services = context.read<Services?>();
      final ready = services?.formatterIfReady(companyId);
      if (ready != null) {
        _formatter = ready;
      } else {
        unawaited(
          services?.formatterFor(companyId).then((f) {
            if (mounted && _formatterFor == companyId) {
              setState(() => _formatter = f);
            }
          }),
        );
      }
    }
  }

  @override
  void dispose() {
    _controller?.removeListener(_onController);
    _backOnline?.removeListener(_onBackOnline);
    unawaited(_onlineSub?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) {
      return const Scaffold(body: SizedBox.shrink());
    }
    return ReviewInboxView(
      controller: controller,
      formatter: _formatter,
      actions: reviewInboxActionsOf(context, controller),
      offline: _offline,
    );
  }
}

/// The inbox's chrome and cards over [controller]: the header, the chips,
/// the bulk banner and the cards, or the state that stands in for them.
/// The chip and the bulk ticks are this view's own state.
class ReviewInboxView extends StatefulWidget {
  const ReviewInboxView({
    super.key,
    required this.controller,
    required this.formatter,
    required this.actions,
    this.offline = false,
  });

  final ReviewInboxController controller;
  final Formatter? formatter;
  final ReviewInboxActions actions;
  final bool offline;

  @override
  State<ReviewInboxView> createState() => _ReviewInboxViewState();
}

class _ReviewInboxViewState extends State<ReviewInboxView> {
  /// The chip: null for All.
  ReviewCardKind? _kind;

  /// Exact pairs the user unticked; every other one is ticked.
  final Set<String> _unticked = {};

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final globalNav = Breakpoints.isGlobalNavVisible(context);
    return Scaffold(
      backgroundColor: tokens.bg,
      appBar: globalNav
          ? null
          : AppBar(
              leading: BackButton(onPressed: () => context.go('/expenses')),
              title: Text(context.tr('review')),
              actions: [if (isNewGuideOn) const HelpButton()],
            ),
      body: ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (globalNav) const _HeaderBand(),
            if (widget.offline) const _OfflineStrip(),
            if (widget.controller.checking) const _CheckingLine(),
            Expanded(child: _body(context)),
          ],
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final c = widget.controller;
    final counts = c.counts;
    // A chip whose cards are all gone falls back to All.
    final kind = _kind != null && (counts[_kind] ?? 0) > 0 ? _kind : null;
    final cards = [
      for (final card in c.cards)
        if (kind == null || card.kind == kind) card,
    ];
    if (c.cards.isEmpty) return _emptyState(context);
    final ticked = [
      for (final card in c.cards)
        if (card.confirmsInBulk && !_unticked.contains(card.key)) card,
    ];
    final showBulk =
        ticked.isNotEmpty && (kind == null || kind == ReviewCardKind.pair);
    final leading = <Widget>[
      _Chips(
        counts: counts,
        total: c.count,
        selected: kind,
        onSelected: (k) => setState(() => _kind = k),
      ),
      if (showBulk)
        _BulkBanner(
          count: ticked.length,
          onConfirm: () =>
              unawaited(widget.actions.confirmAll(context, List.of(ticked))),
        ),
    ];
    final names = ReviewCardNames(
      vendors: c.vendorNames,
      bankAccounts: c.bankAccountNames,
      currencies: c.currencies,
      companyCurrencyId: c.companyCurrencyId,
    );
    return LayoutBuilder(
      builder: (context, box) {
        // Start-aligned, at most 1000 wide: a card's two sides stay readable
        // on a wide window.
        final side = InSpacing.lg(context);
        final end = box.maxWidth - side - 1000 > side
            ? box.maxWidth - side - 1000
            : side;
        return ListView.separated(
          addAutomaticKeepAlives: false,
          padding: EdgeInsetsDirectional.fromSTEB(side, side, end, side * 2),
          itemCount: leading.length + cards.length,
          separatorBuilder: (_, _) => SizedBox(height: InSpacing.md(context)),
          itemBuilder: (context, i) {
            if (i < leading.length) return leading[i];
            final card = cards[i - leading.length];
            return _card(context, card, names);
          },
        );
      },
    );
  }

  Widget _card(BuildContext context, ReviewCard card, ReviewCardNames names) {
    final a = widget.actions;
    final tr = context.tr;
    ReviewCardAction act(
      String key,
      void Function(BuildContext, ReviewCard) f,
    ) => ReviewCardAction(tr(key), () => f(context, card));
    final (primary, secondary) = switch (card.kind) {
      ReviewCardKind.pair => (
        act('review_confirm_pair', a.confirm),
        [act('review_not_a_pair', a.dismiss)],
      ),
      ReviewCardKind.transactionNeedsReceipt => (
        act('review_add_receipt', a.addReceipt),
        [act('review_no_receipt_needed', a.dismiss)],
      ),
      ReviewCardKind.transactionNeedsExpense => (
        act('create_expense', a.createExpense),
        [act('review_not_business', a.notBusiness)],
      ),
      ReviewCardKind.receiptNeedsDetails => (
        act('review_add_details', a.addDetails),
        const <ReviewCardAction>[],
      ),
      ReviewCardKind.duplicate => (
        act('open', a.openDuplicate),
        [act('expense_keep_both', a.keepBoth)],
      ),
    };
    return ReviewCardView(
      key: ValueKey(card.key),
      card: card,
      formatter: widget.formatter,
      names: names,
      primary: primary,
      secondary: secondary,
      selected: card.confirmsInBulk ? !_unticked.contains(card.key) : null,
      onSelected: card.confirmsInBulk
          ? (on) => setState(() {
              if (on) {
                _unticked.remove(card.key);
              } else {
                _unticked.add(card.key);
              }
            })
          : null,
    );
  }

  Widget _emptyState(BuildContext context) {
    final c = widget.controller;
    final tr = context.tr;
    if (!c.enabled) {
      return EmptyState(
        icon: Icons.block_outlined,
        title: tr('review_not_available'),
      );
    }
    if (c.runFailed) {
      return EmptyState(
        icon: Icons.error_outline,
        title: tr('review_run_failed'),
        action: OutlinedButton(
          onPressed: c.retry,
          style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
          child: Text(tr('retry')),
        ),
      );
    }
    if (c.checking) return const SizedBox.shrink();
    switch (c.coverage) {
      case ReviewCoverage.done:
        return EmptyState(
          icon: Icons.check_circle_outline,
          title: tr('review_all_caught_up'),
          subtitle: c.bankCards
              ? tr('review_all_caught_up_detail')
              : tr('review_all_caught_up_no_bank'),
        );
      case ReviewCoverage.failed:
        return EmptyState(
          icon: Icons.cloud_off_outlined,
          title: tr('review_failed_empty'),
          action: OutlinedButton(
            onPressed: () => unawaited(c.ensureCoverage()),
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
            child: Text(tr('retry')),
          ),
        );
      case ReviewCoverage.offline:
      case ReviewCoverage.idle:
      case ReviewCoverage.checking:
        return EmptyState(
          icon: Icons.cloud_off_outlined,
          title: tr('review_offline_empty'),
        );
    }
  }
}

/// The wide layout's header: back to the list, and the title.
class _HeaderBand extends StatelessWidget {
  const _HeaderBand();

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Container(
      constraints: const BoxConstraints(minHeight: InSizes.headerBand),
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border(bottom: BorderSide(color: tokens.border)),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: InSpacing.lg(context),
        vertical: InSpacing.md(context),
      ),
      child: Row(
        children: [
          BackButton(onPressed: () => context.go('/expenses')),
          const SizedBox(width: InSpacing.sm),
          Expanded(
            child: Semantics(
              header: true,
              headingLevel: 1,
              child: Text(
                context.tr('review_expenses_title'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  color: tokens.ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          if (isNewGuideOn) const HelpButton(),
        ],
      ),
    );
  }
}

class _OfflineStrip extends StatelessWidget {
  const _OfflineStrip();

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Container(
      color: tokens.warningSoft,
      padding: EdgeInsets.symmetric(
        horizontal: InSpacing.lg(context),
        vertical: InSpacing.sm,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.cloud_off_outlined, size: 16, color: tokens.warning),
          const SizedBox(width: InSpacing.sm),
          Expanded(
            child: Text(
              context.tr('review_offline_banner'),
              style: TextStyle(color: tokens.ink, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Checking for more…": the coverage fetches, or the first run, are still
/// out.
class _CheckingLine extends StatelessWidget {
  const _CheckingLine();

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: InSpacing.lg(context),
          vertical: InSpacing.xs,
        ),
        child: Text(
          context.tr('review_checking'),
          style: TextStyle(color: tokens.ink3, fontSize: 12.5),
        ),
      ),
    );
  }
}

/// All, then one chip per kind that has cards, each with its count.
class _Chips extends StatelessWidget {
  const _Chips({
    required this.counts,
    required this.total,
    required this.selected,
    required this.onSelected,
  });

  final Map<ReviewCardKind, int> counts;
  final int total;
  final ReviewCardKind? selected;
  final ValueChanged<ReviewCardKind?> onSelected;

  static const _labels = {
    ReviewCardKind.pair: 'review_chip_pair',
    ReviewCardKind.transactionNeedsReceipt: 'review_chip_needs_receipt',
    ReviewCardKind.transactionNeedsExpense: 'review_chip_needs_expense',
    ReviewCardKind.receiptNeedsDetails: 'review_chip_needs_details',
    ReviewCardKind.duplicate: 'review_chip_duplicate',
  };

  @override
  Widget build(BuildContext context) {
    final chips = <Widget>[
      _chip(context, null, context.tr('all'), total),
      for (final kind in ReviewCardKind.values)
        if ((counts[kind] ?? 0) > 0)
          _chip(context, kind, context.tr(_labels[kind]!), counts[kind]!),
    ];
    // Wrapped where there is room, as the mockup's desktop; one scrolling
    // row on a phone.
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth >= kReviewCardCompactWidth
          ? Wrap(
              spacing: InSpacing.sm,
              runSpacing: InSpacing.sm,
              children: chips,
            )
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final (i, chip) in chips.indexed) ...[
                    if (i > 0) const SizedBox(width: InSpacing.sm),
                    chip,
                  ],
                ],
              ),
            ),
    );
  }

  Widget _chip(
    BuildContext context,
    ReviewCardKind? kind,
    String label,
    int count,
  ) {
    final tokens = context.inTheme;
    final on = kind == selected;
    return ChoiceChip(
      key: ValueKey('review_chip_${kind?.name ?? 'all'}'),
      selected: on,
      showCheckmark: false,
      onSelected: (_) => onSelected(kind),
      materialTapTargetSize: Env.isTouchPrimary
          ? MaterialTapTargetSize.padded
          : MaterialTapTargetSize.shrinkWrap,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(InRadii.r2),
      ),
      selectedColor: tokens.accentSoft,
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // The theme's selected chip is an accent fill with `onAccent`
          // text; this one is the soft tint, so its label is accent ink.
          Text(
            label,
            style: TextStyle(color: on ? tokens.accentInk : tokens.ink),
          ),
          const SizedBox(width: 6),
          LtrText(
            '$count',
            style: TextStyle(
              color: on ? tokens.accentInk : tokens.ink3,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// "N pairs agree completely. Confirm N": the exact pairs still ticked.
class _BulkBanner extends StatelessWidget {
  const _BulkBanner({required this.count, required this.onConfirm});

  final int count;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final touch = Env.isTouchPrimary;
    return Container(
      decoration: BoxDecoration(
        color: tokens.paidSoft,
        borderRadius: BorderRadius.circular(InRadii.r2),
      ),
      padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 8, 8),
      // The button sits at the end of the line while it fits beside the
      // sentence, and drops under it when it does not: a narrow phone at
      // large text, or a long translation.
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: InSpacing.sm,
        runSpacing: InSpacing.sm,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.check_circle, size: 18, color: tokens.paid),
              SizedBox(width: InSpacing.md(context)),
              Flexible(
                child: Text(
                  count == 1
                      ? context.tr('review_bulk_one')
                      : context.tr('review_bulk_many', {'count': '$count'}),
                  style: TextStyle(
                    color: tokens.ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          FilledButton(
            key: const ValueKey('review_confirm_all'),
            onPressed: onConfirm,
            style: FilledButton.styleFrom(
              minimumSize: Size(64, touch ? InSizes.touchTarget : 40),
            ),
            child: Text(
              context.tr('review_confirm_count', {'count': '$count'}),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }
}
