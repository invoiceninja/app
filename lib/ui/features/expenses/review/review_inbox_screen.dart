import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/docs_links.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/review_inbox_controller.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/domain/expenses/review_amounts.dart';
import 'package:admin/domain/expenses/review_inbox.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/widgets/empty_state.dart';
import 'package:admin/ui/core/widgets/focus_owner_keeper.dart';
import 'package:admin/ui/core/widgets/key_cap.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/expenses/review/review_card_view.dart';
import 'package:admin/ui/features/expenses/review/review_filters_sheet.dart';
import 'package:admin/ui/features/expenses/review/review_inbox_actions.dart';
import 'package:admin/ui/features/help/open_help.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/utils/number_label.dart';

/// Navigation extra marking a fresh visit to `/expenses/review`: the screen
/// is keyed by it, so a visit gets a new State and opens on its `?kind=` chip
/// even when the branch kept the last visit's screen, left on another chip.
/// Compared by identity.
class ReviewInboxVisit {}

/// The `/expenses/review` route's builder: `?kind=` opens it on that kind's
/// chip (an unknown value is All), and each visit ([ReviewInboxVisit]) is a
/// new screen.
Widget reviewInboxRoute(BuildContext context, GoRouterState state) {
  final visit = state.extra;
  return ReviewInboxScreen(
    key: visit is ReviewInboxVisit ? ValueKey(visit) : null,
    initialKind: reviewCardKindFromQuery(state.uri.queryParameters['kind']),
  );
}

/// `/expenses/review`: every expense and transaction that needs a person,
/// each card saying why and what one tap does (docs/expense-review-inbox.md
/// § The inbox screen and its controller). The cards are
/// [ReviewInboxController]'s; this screen asks it for the coverage fetches
/// when it opens, and draws them through [ReviewInboxView].
class ReviewInboxScreen extends StatefulWidget {
  const ReviewInboxScreen({super.key, this.backOnline, this.initialKind});

  /// The chip it opens on (`?kind=`, the dashboard panel's rows); null is
  /// All.
  final ReviewCardKind? initialKind;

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
    // "Show older" is this visit's: the badge and the dashboard panel count
    // the normal window once the user has left. After the frame — dispose
    // runs while the tree is locked, and the controller notifies.
    final c = _controller;
    if (c != null && c.windowDays != kReviewWindowDays) {
      Future.microtask(() => c.setWide(false));
    }
    // So is the account filter: kept, it would narrow the next visit with
    // nothing to show for it, and "Review N" lead to "All caught up".
    if (c != null && c.accountFilter != null) {
      Future.microtask(() => c.setAccountFilter(null));
    }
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
      initialKind: widget.initialKind,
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
    this.initialKind,
  });

  final ReviewInboxController controller;
  final Formatter? formatter;
  final ReviewInboxActions actions;
  final bool offline;

  /// The chip to open on; null is All.
  final ReviewCardKind? initialKind;

  @override
  State<ReviewInboxView> createState() => _ReviewInboxViewState();
}

class _ReviewInboxViewState extends State<ReviewInboxView> {
  /// The chip: null for All.
  late ReviewCardKind? _kind = widget.initialKind;

  @override
  void didUpdateWidget(ReviewInboxView old) {
    super.didUpdateWidget(old);
    // Another row of the dashboard panel, the inbox already open.
    if (widget.initialKind != old.initialKind) _kind = widget.initialKind;
  }

  /// Exact pairs the user unticked; every other one is ticked.
  final Set<String> _unticked = {};

  /// The one node the screen's keys hang off (docs/keyboard.md § The whole
  /// keyboard layer hangs off one focus node), kept by a [FocusOwnerKeeper].
  final FocusNode _keys = FocusNode(debugLabel: 'review inbox');

  /// The card the keys act on, and where it was, so the next one takes its
  /// place when it leaves.
  String? _focusedKey;
  int _focusedIndex = 0;

  /// Each card's box, for scrolling it into view and placing its menu.
  final Map<String, GlobalKey> _boxes = {};

  /// The cards as drawn, for the keys.
  List<ReviewCard> _shown = const [];

  /// Whether the first card has been given the keys' focus: once, when the
  /// screen first shows cards, on a pointer device — so Enter works, as its
  /// hint says, without a J first.
  bool _openedOnFirst = false;

  @override
  void initState() {
    super.initState();
    // The keys and their hints work only while the screen's own node holds
    // the focus: it takes it when the screen opens.
    WidgetsBinding.instance.addPostFrameCallback((_) => _focusKeys());
  }

  @override
  void dispose() {
    _keys.dispose();
    super.dispose();
  }

  /// Gives the screen's node the focus when nothing else on purpose holds it:
  /// none, an ancestor (the screen just opened), or a control on a card that
  /// was just used — never a dialog, a sheet or another screen.
  void _focusKeys() {
    if (!mounted || _keys.hasPrimaryFocus) return;
    final primary = FocusManager.instance.primaryFocus;
    final above =
        primary == null ||
        primary.parent == null ||
        _keys.ancestors.contains(primary);
    final below = primary != null && primary.ancestors.contains(_keys);
    if (above || below) _keys.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final globalNav = Breakpoints.isGlobalNavVisible(context);
    // Once the dialog or sheet closes, the keys are the screen's again.
    void filters() => unawaited(
      showReviewFilters(
        context,
        controller: widget.controller,
      ).whenComplete(_focusKeys),
    );
    return Scaffold(
      backgroundColor: tokens.bg,
      appBar: globalNav
          ? null
          : AppBar(
              leading: BackButton(onPressed: () => context.go('/expenses')),
              title: Text(context.tr('review')),
              actions: [
                ListenableBuilder(
                  listenable: widget.controller,
                  builder: (context, _) {
                    final account = _activeAccount();
                    return IconButton(
                      key: const ValueKey('review_filters'),
                      tooltip: _filtersLabel(context, account),
                      icon: Badge(
                        isLabelVisible: account != null,
                        smallSize: 8,
                        child: const Icon(Icons.tune),
                      ),
                      onPressed: filters,
                    );
                  },
                ),
                if (isNewGuideOn) const HelpButton(),
              ],
            ),
      body: FocusOwnerKeeper(
        node: _keys,
        enabled: TickerMode.valuesOf(context).enabled,
        child: Focus(
          focusNode: _keys,
          onKeyEvent: _onKey,
          child: ListenableBuilder(
            listenable: widget.controller,
            builder: (context, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (globalNav)
                  _HeaderBand(
                    onFilters: filters,
                    filtersLabel: _filtersLabel(context, _activeAccount()),
                  ),
                if (widget.offline) const _OfflineStrip(),
                if (widget.controller.checking) const _CheckingLine(),
                Expanded(child: _body(context)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The name of the account the inbox is narrowed to, or null for all.
  String? _activeAccount() {
    final id = widget.controller.accountFilter;
    if (id == null) return null;
    final name = widget.controller.bankAccountNames[id] ?? '';
    return name.isEmpty ? context.tr('bank_account') : name;
  }

  /// "Filters", or "Filters · `account`" while one is set.
  static String _filtersLabel(BuildContext context, String? account) =>
      account == null
      ? context.tr('filters')
      : '${context.tr('filters')} · $account';

  // ── Keys ─────────────────────────────────────────────────────────────

  /// The screen's fixed map: ↓ / J and ↑ / K move, Enter runs the card's
  /// primary action, X ticks an exact pair, the menu key opens the rest.
  ///
  /// Only while the screen's own node holds the focus: a button in the body
  /// (Tab reaches them) keeps its own Enter, and the arrows stay with a menu
  /// or a field. Enter, X and the menu key act once per press, never on a
  /// held key's repeats; the moves repeat.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!_keys.hasPrimaryFocus) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed) {
      return KeyEventResult.ignored;
    }
    final repeat = event is KeyRepeatEvent;
    if (event is! KeyDownEvent && !repeat) return KeyEventResult.ignored;
    final key = event.logicalKey;
    VoidCallback? run;
    if (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.keyJ) {
      run = () => _move(1);
    } else if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.keyK) {
      run = () => _move(-1);
    } else if (repeat) {
      return KeyEventResult.ignored;
    } else if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      run = _runPrimary;
    } else if (key == LogicalKeyboardKey.keyX) {
      run = _tick;
    } else if (key == LogicalKeyboardKey.contextMenu) {
      run = _openMenu;
    }
    if (run == null) return KeyEventResult.ignored;
    run();
    return KeyEventResult.handled;
  }

  ReviewCard? get _focused {
    for (final c in _shown) {
      if (c.key == _focusedKey) return c;
    }
    return null;
  }

  void _move(int by) {
    if (_shown.isEmpty) return;
    final at = _shown.indexWhere((c) => c.key == _focusedKey);
    final next = at < 0
        ? (by > 0 ? 0 : _shown.length - 1)
        : (at + by).clamp(0, _shown.length - 1);
    setState(() {
      _focusedIndex = next;
      _focusedKey = _shown[next].key;
    });
    final box = _boxes[_focusedKey]?.currentContext;
    if (box != null) {
      unawaited(
        Scrollable.ensureVisible(
          box,
          alignmentPolicy: by > 0
              ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
              : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
          duration: InMotion.of(context).enabled
              ? const Duration(milliseconds: 120)
              : Duration.zero,
        ),
      );
    }
  }

  void _runPrimary() {
    final card = _focused;
    if (card == null) return;
    _actionsFor(context, card).$1.onPressed();
  }

  void _tick() {
    final card = _focused;
    if (card == null || !card.confirmsInBulk) return;
    setState(() {
      if (!_unticked.remove(card.key)) _unticked.add(card.key);
    });
  }

  void _openMenu() {
    final card = _focused;
    if (card == null) return;
    final secondary = _actionsFor(context, card).$2;
    final box = _boxes[card.key]?.currentContext?.findRenderObject();
    if (secondary.isEmpty || box is! RenderBox) return;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final at = box.localToGlobal(Offset.zero, ancestor: overlay);
    unawaited(
      showMenu<VoidCallback>(
        context: context,
        position: RelativeRect.fromRect(
          at & box.size,
          Offset.zero & overlay.size,
        ),
        items: [
          for (final a in secondary)
            PopupMenuItem(value: a.onPressed, child: Text(a.label)),
        ],
      ).then((run) => run?.call()),
    );
  }

  /// Keeps the focus on a card that is still there: the one in the same
  /// place when the focused card left.
  void _settleFocus(List<ReviewCard> cards) {
    _shown = cards;
    // A card that left takes its box with it.
    final keys = {for (final c in cards) c.key};
    _boxes.removeWhere((key, _) => !keys.contains(key));
    if (!_openedOnFirst && cards.isNotEmpty) {
      _openedOnFirst = true;
      if (_focusedKey == null && !Env.isTouchPrimary) {
        _focusedIndex = 0;
        _focusedKey = cards.first.key;
        return;
      }
    }
    if (_focusedKey == null) return;
    if (cards.any((c) => c.key == _focusedKey)) {
      _focusedIndex = cards.indexWhere((c) => c.key == _focusedKey);
      return;
    }
    if (cards.isEmpty) {
      _focusedKey = null;
      return;
    }
    _focusedIndex = _focusedIndex.clamp(0, cards.length - 1);
    _focusedKey = cards[_focusedIndex].key;
  }

  // ── Body ─────────────────────────────────────────────────────────────

  Widget _body(BuildContext context) {
    final c = widget.controller;
    final counts = c.counts;
    // A chip whose cards are all gone falls back to All.
    final kind = _kind != null && (counts[_kind] ?? 0) > 0 ? _kind : null;
    final cards = [
      for (final card in c.cards)
        if (kind == null || card.kind == kind) card,
    ];
    _settleFocus(cards);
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
        onSelected: (k) {
          setState(() => _kind = k);
          // A chip keeps the focus it was clicked with: the keys come back.
          _focusKeys();
        },
      ),
      // Drawn only while the keys work; the room is kept, so the cards don't
      // jump as the focus comes and goes.
      if (!Env.isTouchPrimary)
        ListenableBuilder(
          listenable: _keys,
          builder: (context, _) => Visibility(
            key: const ValueKey('review_key_hints'),
            visible: _keys.hasPrimaryFocus,
            maintainSize: true,
            maintainAnimation: true,
            maintainState: true,
            // X only while an exact pair it could tick is on screen: a hint
            // never names a dead key.
            child: _KeyHints(tick: cards.any((c) => c.confirmsInBulk)),
          ),
        ),
      if (showBulk)
        _BulkBanner(
          count: ticked.length,
          onConfirm: () =>
              unawaited(widget.actions.confirmAll(context, List.of(ticked))),
        ),
    ];
    final trailing = <Widget>[
      if (c.windowDays < kReviewWideWindowDays)
        Center(
          child: TextButton(
            key: const ValueKey('review_show_older'),
            onPressed: () {
              c.setWide(true);
              _focusKeys();
            },
            style: TextButton.styleFrom(minimumSize: const Size(64, 40)),
            child: Text(context.tr('review_show_older')),
          ),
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
          itemCount: leading.length + cards.length + trailing.length,
          separatorBuilder: (_, _) => SizedBox(height: InSpacing.md(context)),
          itemBuilder: (context, i) {
            if (i < leading.length) return leading[i];
            final at = i - leading.length;
            if (at >= cards.length) return trailing[at - cards.length];
            return _card(context, cards[at], names, ticked.length);
          },
        );
      },
    );
  }

  /// A card's primary action and the rest.
  (ReviewCardAction, List<ReviewCardAction>) _actionsFor(
    BuildContext context,
    ReviewCard card,
  ) {
    final a = widget.actions;
    final c = widget.controller;
    final tr = context.tr;
    // Once it has run (a picker closed, say), the keys are the screen's
    // again: a clicked button keeps the focus, and with it the keys.
    ReviewCardAction act(
      String key,
      FutureOr<void> Function(BuildContext, ReviewCard) f, [
      Map<String, String>? params,
    ]) => ReviewCardAction(tr(key, params), () async {
      try {
        await f(context, card);
      } finally {
        _focusKeys();
      }
    });
    final t = card.transaction;
    final e = card.expense;
    return switch (card.kind) {
      ReviewCardKind.pair => (
        // A tip pair says which amount Confirm keeps: the receipt's, beside
        // "Confirm, use" the bank's.
        card.pairKind == PairKind.tip && e != null
            ? act('review_confirm_keep_amount', a.confirm, {
                'amount': isolatedValue(
                  context,
                  widget.formatter?.money(
                        e.grossAmount,
                        currencyId: e.currencyId.isEmpty ? null : e.currencyId,
                      ) ??
                      e.grossAmount.toString(),
                ),
              })
            : act('review_confirm_pair', a.confirm),
        [
          if (card.pairKind == PairKind.tip &&
              t != null &&
              e != null &&
              !c.hasChanges(e.id) &&
              bankAmountOffered(e, t, companyCurrencyId: c.companyCurrencyId))
            act('review_confirm_bank_amount', a.confirmUsingBankAmount, {
              'amount': isolatedValue(
                context,
                widget.formatter?.money(
                      t.amount,
                      currencyId: t.currencyId.isEmpty ? null : t.currencyId,
                    ) ??
                    t.amount.toString(),
              ),
            }),
          act('review_choose_another', a.chooseAnother),
          act('review_not_a_pair', a.dismiss),
        ],
      ),
      ReviewCardKind.transactionNeedsReceipt => (
        act('review_add_receipt', a.addReceipt),
        [act('review_no_receipt_needed', a.dismiss)],
      ),
      ReviewCardKind.transactionNeedsExpense => (
        act('create_expense', a.createExpense),
        [
          act(
            'review_scan',
            (ctx, card) => a.createExpense(ctx, card, scan: true),
          ),
          act('review_choose_expense', a.chooseAnother),
          act('review_not_business', a.notBusiness),
        ],
      ),
      ReviewCardKind.receiptNeedsDetails => (
        act('review_add_details', a.addDetails),
        const <ReviewCardAction>[],
      ),
      ReviewCardKind.duplicate => (
        // Names the newer expense, the one it opens.
        act('expense_duplicate_open', a.openDuplicate, {
          'number': isolatedValue(
            context,
            e == null || e.number.isEmpty
                ? tr('expense')
                : numberLabel(e.number),
          ),
        }),
        [act('expense_keep_both', a.keepBoth)],
      ),
    };
  }

  Widget _card(
    BuildContext context,
    ReviewCard card,
    ReviewCardNames names,
    int bulkCount,
  ) {
    final (primary, secondary) = _actionsFor(context, card);
    final focused = card.key == _focusedKey;
    final others = card.otherMatches;
    void tick(bool on) => setState(() {
      if (on) {
        _unticked.remove(card.key);
      } else {
        _unticked.add(card.key);
      }
    });
    final view = ReviewCardView(
      key: ValueKey(card.key),
      card: card,
      formatter: widget.formatter,
      names: names,
      primary: primary,
      secondary: secondary,
      focused: focused,
      otherMatches: card.kind == ReviewCardKind.pair && others > 0
          ? ReviewCardAction(
              others == 1
                  ? context.tr('review_other_match')
                  : context.tr('review_other_matches', {'count': '$others'}),
              () => unawaited(widget.actions.chooseAnother(context, card)),
            )
          : null,
      selected: card.confirmsInBulk ? !_unticked.contains(card.key) : null,
      onSelected: card.confirmsInBulk ? tick : null,
      bulkCount: bulkCount,
      summarized: true,
    );
    final other = view.otherMatches;
    final ticked = !_unticked.contains(card.key);
    // A container a screen reader reads as one summary, whose double-tap
    // runs the primary action and whose other actions are custom actions.
    // Its checkbox and buttons stay its own children, each announced when
    // Tab or VoiceOver reaches it (desktop readers move between them); the
    // checkbox alone carries the tick.
    return KeyedSubtree(
      key: _boxes[card.key] ??= GlobalKey(),
      child: Semantics(
        container: true,
        label: view.semanticsSummary(context),
        onTap: primary.onPressed,
        onTapHint: primary.label,
        customSemanticsActions: {
          for (final a in secondary)
            CustomSemanticsAction(label: a.label): a.onPressed,
          if (other != null)
            CustomSemanticsAction(label: other.label): other.onPressed,
          if (card.confirmsInBulk)
            CustomSemanticsAction(
              label: context.tr(
                ticked
                    ? 'review_leave_out_of_confirm'
                    : 'review_include_in_confirm',
                {'count': '$bulkCount'},
              ),
            ): () =>
                tick(!ticked),
        },
        child: view,
      ),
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
          action: _emptyActions(context),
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
          action: _emptyActions(context),
        );
    }
  }

  /// What an empty inbox can still do: drop its account filter, which may be
  /// all that hides the cards, and look further back.
  Widget? _emptyActions(BuildContext context) {
    final c = widget.controller;
    final filtered = c.accountFilter != null;
    final older = c.windowDays < kReviewWideWindowDays;
    if (!filtered && !older) return null;
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: InSpacing.md(context),
      runSpacing: InSpacing.sm,
      children: [
        if (filtered)
          OutlinedButton(
            key: const ValueKey('review_empty_clear_filter'),
            onPressed: () => c.setAccountFilter(null),
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
            child: Text(context.tr('clear_filter')),
          ),
        if (older)
          OutlinedButton(
            key: const ValueKey('review_empty_show_older'),
            onPressed: () => c.setWide(true),
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
            child: Text(context.tr('review_show_older')),
          ),
      ],
    );
  }
}

/// The wide layout's header: back to the list, and the title.
class _HeaderBand extends StatelessWidget {
  const _HeaderBand({required this.onFilters, required this.filtersLabel});

  final VoidCallback onFilters;

  /// "Filters", naming the account while the inbox is narrowed to one.
  final String filtersLabel;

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
          // A long account name ellipsizes rather than squeeze the title.
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 280),
            child: OutlinedButton.icon(
              key: const ValueKey('review_filters'),
              onPressed: onFilters,
              style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
              icon: const Icon(Icons.tune, size: 18),
              label: Text(
                filtersLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          if (isNewGuideOn) ...[
            const SizedBox(width: InSpacing.sm),
            const HelpButton(),
          ],
        ],
      ),
    );
  }
}

/// The screen's keys, for a keyboard: drawn on a pointer device only.
class _KeyHints extends StatelessWidget {
  const _KeyHints({required this.tick});

  /// Whether X has a pair to tick.
  final bool tick;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return ExcludeSemantics(
      child: Wrap(
        spacing: 14,
        runSpacing: 4,
        children: [
          KeyCapRow(
            keys: const ['J', 'K'],
            label: context.tr('review_key_move'),
            dense: true,
            keyColor: tokens.ink3,
          ),
          KeyCapRow(
            keys: const ['Enter'],
            label: context.tr('review_key_primary'),
            dense: true,
            keyColor: tokens.ink3,
          ),
          if (tick)
            KeyCapRow(
              keys: const ['X'],
              label: context.tr('review_key_tick'),
              dense: true,
              keyColor: tokens.ink3,
            ),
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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      count == 1
                          ? context.tr('review_bulk_one')
                          : context.tr('review_bulk_many', {'count': '$count'}),
                      style: TextStyle(
                        color: tokens.ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    // What the button does with them: one press, all of them.
                    if (count > 1)
                      Text(
                        context.tr('review_bulk_together'),
                        style: TextStyle(color: tokens.ink2, fontSize: 13),
                      ),
                  ],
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
