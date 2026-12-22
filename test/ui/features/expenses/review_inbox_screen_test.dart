import 'dart:ui' show CheckedState;

import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart'
    show SynchronousFuture, TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/semantics.dart'
    show CustomSemanticsAction, SemanticsAction;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/review_inbox_controller.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/models/domain/bank_transaction.dart';
import 'package:admin/data/prefs/device_pref.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/domain/expenses/review_dismissals.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/domain/expenses/bank_link_claims.dart';
import 'package:admin/domain/expenses/duplicate_expenses.dart';
import 'package:admin/domain/expenses/review_inbox.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/ui/features/expenses/review/review_card_view.dart';
import 'package:admin/ui/features/expenses/review/review_inbox_actions.dart';
import 'package:admin/ui/features/expenses/review/review_inbox_screen.dart';
import 'package:admin/utils/bidi.dart';
import 'package:admin/utils/formatting.dart';

import '../../../_localization_helper.dart';
import '../../../app/_review_inbox_fixtures.dart';

/// The review inbox screen (docs/expense-review-inbox.md § The inbox screen
/// and its controller): every card kind at desktop width and on a phone at
/// 2x text, right to left, the bulk ticks, and Not a pair with its Undo.
class _Recorded implements ReviewInboxActions {
  final calls = <String>[];

  void _note(String what, ReviewCard card) => calls.add('$what ${card.key}');

  @override
  Future<void> confirm(BuildContext context, ReviewCard card) async =>
      _note('confirm', card);
  @override
  Future<void> confirmAll(BuildContext context, List<ReviewCard> cards) async =>
      calls.add('confirmAll ${cards.map((c) => c.key).join(',')}');
  @override
  Future<void> dismiss(BuildContext context, ReviewCard card) async =>
      _note('dismiss', card);
  @override
  void addDetails(BuildContext context, ReviewCard card) =>
      _note('addDetails', card);
  @override
  void addReceipt(BuildContext context, ReviewCard card) =>
      _note('addReceipt', card);
  @override
  Future<void> createExpense(
    BuildContext context,
    ReviewCard card, {
    bool scan = false,
  }) async => _note(scan ? 'scan' : 'createExpense', card);
  @override
  Future<void> confirmUsingBankAmount(
    BuildContext context,
    ReviewCard card,
  ) async => _note('bankAmount', card);
  @override
  Future<void> chooseAnother(BuildContext context, ReviewCard card) async =>
      _note('chooseAnother', card);
  @override
  Future<void> notBusiness(BuildContext context, ReviewCard card) async =>
      _note('notBusiness', card);
  @override
  void openDuplicate(BuildContext context, ReviewCard card) =>
      _note('openDuplicate', card);
  @override
  Future<void> keepBoth(BuildContext context, ReviewCard card) async =>
      _note('keepBoth', card);
}

/// `ServicesReviewInboxActions` reaches only the kept-both pairs to keep
/// both.
class _KeptServices implements Services {
  _KeptServices(this.expenseDuplicatesKept);

  @override
  final DevicePref<String> expenseDuplicatesKept;

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// `ServicesReviewInboxActions` reaches nothing of `Services` to dismiss.
class _NoServices implements Services {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final _formatter = Formatter(
  settings: const CompanyFormatSettings(
    currencyId: '1',
    countryId: '',
    dateFormatId: '',
    useCommaAsDecimalPlace: false,
    showCurrencyCode: false,
    enableMilitaryTime: false,
    locale: '',
  ),
  currencies: {'1': usd, '3': eur},
  countries: const {},
  dateFormats: const {},
);

void main() {
  late FakeReviewInboxSource source;
  late ValueNotifier<String> dismissals;
  late ValueNotifier<AuthSession?> session;

  ReviewInboxController controller() {
    final c = ReviewInboxController(
      session: session,
      source: source,
      dismissals: dismissals,
      saveDismissals: (json) async => dismissals.value = json,
      today: () => reviewToday,
      debounce: Duration.zero,
    );
    addTearDown(c.dispose);
    return c;
  }

  /// One card of every kind, and a tip.
  void seedEveryKind() {
    source.vendors.set(const [
      (id: 'v_blue', name: 'Blue Bottle'),
      (id: 'v_nopa', name: 'Nopa'),
      (id: 'v_delta', name: 'Delta Air Lines'),
    ]);
    source.transactions.set([
      line('t_exact'),
      line(
        't_tip',
        amount: '50.40',
        date: '2026-12-11',
        description: 'NOPA SAN FRANCISCO',
      ),
      line('t_alone', amount: '99.00', description: 'AMAZON MKTPLACE PMTS'),
      line(
        't_conv',
        amount: '64.99',
        date: '2026-12-09',
        statusId: kTransactionStatusConverted,
        expenseId: 'e_conv',
        description: 'AMAZON',
      ),
    ]);
    source.expenses.set([
      expense('e_exact'),
      expense('e_tip', amount: '42.00', date: '2026-12-10', vendorId: 'v_nopa'),
      expense('e_conv', amount: '64.99', date: '2026-12-09', documents: []),
      expense('e_details', amount: '17.25', vendorId: ''),
      expense(
        'e_dup',
        amount: '412.00',
        date: '2026-12-03',
        vendorId: 'v_delta',
      ),
    ]);
    source.duplicateMatches = {
      'e_dup': DuplicateMatch(
        expense: expense(
          'e_old',
          amount: '412.00',
          date: '2026-12-03',
          vendorId: 'v_delta',
        ),
        reason: DuplicateReason.sameDetails,
        daysApart: 0,
      ),
    };
  }

  setUp(() {
    source = FakeReviewInboxSource();
    dismissals = ValueNotifier('');
    session = ValueNotifier(reviewSession());
  });

  Future<void> pump(
    WidgetTester tester,
    ReviewInboxController c,
    ReviewInboxActions actions, {
    double width = 1200,
    double height = 3000,
    double textScale = 1,
    TextDirection direction = TextDirection.ltr,
    ToastController? toasts,
  }) async {
    await tester.binding.setSurfaceSize(Size(width, height));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Widget app = MaterialApp(
      theme: buildInTheme(InTheme.light),
      localizationsDelegates: kTestLocalizationsDelegates,
      supportedLocales: kTestSupportedLocales,
      builder: (context, inner) => Directionality(
        textDirection: direction,
        child: MediaQuery(
          data: MediaQuery.of(context).copyWith(
            size: Size(width, height),
            textScaler: TextScaler.linear(textScale),
          ),
          child: inner!,
        ),
      ),
      home: ReviewInboxView(
        controller: c,
        formatter: _formatter,
        actions: actions,
      ),
    );
    if (toasts != null) {
      app = ChangeNotifierProvider<ToastController>.value(
        value: toasts,
        child: app,
      );
    }
    await tester.pumpWidget(app);
    // The watches, then the run.
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
  }

  Finder card(String key) => find.byKey(ValueKey(key));

  testWidgets('every kind renders at desktop width, with its reason and its '
      'buttons', (tester) async {
    seedEveryKind();
    final c = controller();
    final actions = _Recorded();
    await pump(tester, c, actions);
    expect(tester.takeException(), isNull);

    expect(c.counts, {
      ReviewCardKind.pair: 2,
      ReviewCardKind.transactionNeedsExpense: 1,
      ReviewCardKind.transactionNeedsReceipt: 1,
      ReviewCardKind.receiptNeedsDetails: 1,
      ReviewCardKind.duplicate: 1,
    });
    for (final key in [
      pairKey('t_exact', 'e_exact'),
      pairKey('t_tip', 'e_tip'),
      needsExpenseKey('t_alone'),
      needsReceiptKey('t_conv'),
      detailsKey('e_details'),
      duplicateKey('e_dup'),
    ]) {
      expect(card(key), findsOneWidget, reason: key);
    }
    expect(find.text('Same amount, same day, same vendor.'), findsOneWidget);
    expect(
      find.text(r'Charged $8.40 (20%) more than the receipt. A tip?'),
      findsOneWidget,
    );
    expect(find.text('Missing: Vendor.'), findsOneWidget);
    expect(find.text('1 pair agrees completely.'), findsOneWidget);
    // Chips: All and one per kind with cards.
    expect(find.byKey(const ValueKey('review_chip_all')), findsOneWidget);
    expect(find.byKey(const ValueKey('review_chip_pair')), findsOneWidget);

    // Wide: the secondary actions are buttons on the card.
    await tester.tap(
      find.descendant(
        of: card(needsExpenseKey('t_alone')),
        matching: find.text('Not a business expense'),
      ),
    );
    await tester.tap(
      find.descendant(
        of: card(pairKey('t_exact', 'e_exact')),
        matching: find.text('Confirm pair'),
      ),
    );
    await tester.tap(
      find.descendant(
        of: card(detailsKey('e_details')),
        matching: find.text('Add details'),
      ),
    );
    await tester.tap(
      find.descendant(
        of: card(duplicateKey('e_dup')),
        matching: find.text('Keep both'),
      ),
    );
    expect(actions.calls, [
      'notBusiness ${needsExpenseKey('t_alone')}',
      'confirm ${pairKey('t_exact', 'e_exact')}',
      'addDetails ${detailsKey('e_details')}',
      'keepBoth ${duplicateKey('e_dup')}',
    ]);
  });

  testWidgets('a chip shows its kind only; a kind with no cards has no chip', (
    tester,
  ) async {
    seedEveryKind();
    source.duplicateMatches = const {};
    final c = controller();
    await pump(tester, c, _Recorded());
    expect(find.byKey(const ValueKey('review_chip_duplicate')), findsNothing);
    await tester.tap(
      find.byKey(const ValueKey('review_chip_receiptNeedsDetails')),
    );
    await tester.pump(Duration.zero);
    expect(find.byType(ReviewCardView), findsOneWidget);
    expect(card(detailsKey('e_details')), findsOneWidget);
  });

  testWidgets('every kind fits a phone at 2x text, one primary button and a '
      '⋮ for the rest', (tester) async {
    seedEveryKind();
    final c = controller();
    final actions = _Recorded();
    await pump(tester, c, actions, width: 390, height: 6000, textScale: 2);
    expect(tester.takeException(), isNull);
    expect(find.byType(ReviewCardView), findsNWidgets(6));
    // Not a pair is in the ⋮ menu, not on the card.
    final pair = card(pairKey('t_exact', 'e_exact'));
    expect(
      find.descendant(of: pair, matching: find.text('Not a pair')),
      findsNothing,
    );
    await tester.tap(
      find.descendant(of: pair, matching: find.byIcon(Icons.more_vert)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not a pair').last);
    await tester.pumpAndSettle();
    expect(actions.calls, ['dismiss ${pairKey('t_exact', 'e_exact')}']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('on a narrow phone at 2x text the main button takes the row up '
      'to the ⋮, and the amount goes under the name', (tester) async {
    seedEveryKind();
    final c = controller();
    await pump(tester, c, _Recorded(), width: 320, height: 8000, textScale: 2);
    expect(tester.takeException(), isNull);
    final pair = card(pairKey('t_exact', 'e_exact'));
    Rect rectOf(Finder f) =>
        tester.getRect(find.descendant(of: pair, matching: f).first);
    final button = rectOf(find.byType(FilledButton));
    final more = rectOf(find.byType(IconButton));
    expect(more.left - button.right, lessThan(24));
    final side = tester.getRect(
      find.descendant(of: pair, matching: find.byType(LtrText)).first,
    );
    expect(side.left, lessThan(160), reason: 'under the name, not beside it');
  });

  testWidgets('right to left: amounts in a sentence keep their sign and '
      'symbol, and nothing overflows', (tester) async {
    seedEveryKind();
    final c = controller();
    await pump(tester, c, _Recorded(), direction: TextDirection.rtl);
    expect(tester.takeException(), isNull);
    expect(
      find.textContaining(ltrIsolate(r'$8.40')),
      findsOneWidget,
      reason: 'the tip held left to right inside the RTL sentence',
    );
    await pump(
      tester,
      c,
      _Recorded(),
      width: 390,
      height: 6000,
      textScale: 2,
      direction: TextDirection.rtl,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('unticking an exact pair takes it out of Confirm N, live', (
    tester,
  ) async {
    source.transactions.set([line('t1'), line('t2', amount: '20.00')]);
    source.expenses.set([expense('e1'), expense('e2', amount: '20.00')]);
    final c = controller();
    final actions = _Recorded();
    await pump(tester, c, actions);
    expect(find.text('2 pairs agree completely.'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: card(pairKey('t1', 'e1')),
        matching: find.byType(Checkbox),
      ),
    );
    await tester.pump(Duration.zero);
    expect(find.text('1 pair agrees completely.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('review_confirm_all')));
    await tester.pump(Duration.zero);
    expect(actions.calls, ['confirmAll ${pairKey('t2', 'e2')}']);
    await tester.tap(
      find.descendant(
        of: card(pairKey('t2', 'e2')),
        matching: find.byType(Checkbox),
      ),
    );
    await tester.pump(Duration.zero);
    expect(find.byKey(const ValueKey('review_confirm_all')), findsNothing);
  });

  testWidgets('Not a pair dismisses the card, and the toast\'s Undo brings '
      'it back', (tester) async {
    source.transactions.set([line('t1')]);
    source.expenses.set([expense('e1')]);
    final c = controller();
    final toasts = ToastController();
    addTearDown(toasts.dispose);
    await pump(
      tester,
      c,
      ServicesReviewInboxActions(_NoServices(), c),
      toasts: toasts,
    );
    final key = pairKey('t1', 'e1');
    expect(card(key), findsOneWidget);
    await tester.tap(
      find.descendant(of: card(key), matching: find.text('Not a pair')),
    );
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    expect(card(key), findsNothing);
    expect(toasts.toasts.single.message, 'Marked as not a pair');
    expect(toasts.runNewestUndo(), isTrue);
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    expect(card(key), findsOneWidget);
    toasts.clearAll();
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a dismissal\'s Undo reaches the company it was made in after '
      'a switch', (tester) async {
    source.transactions.set([line('t1')]);
    source.expenses.set([expense('e1')]);
    final c = controller();
    final toasts = ToastController();
    addTearDown(toasts.dispose);
    await pump(
      tester,
      c,
      ServicesReviewInboxActions(_NoServices(), c),
      toasts: toasts,
    );
    await tester.tap(find.text('Not a pair'));
    await tester.pump(Duration.zero);
    expect(reviewDismissalsFor(dismissals.value, reviewCo), hasLength(1));
    session.value = reviewSession(companyId: 'co2');
    await tester.pump(Duration.zero);
    expect(toasts.runNewestUndo(), isTrue);
    await tester.pump(Duration.zero);
    expect(reviewDismissalsFor(dismissals.value, reviewCo), isEmpty);
    toasts.clearAll();
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('opening the screen under a listening ancestor builds '
      'cleanly: the check for more is announced after the build', (
    tester,
  ) async {
    final c = controller();
    await tester.pumpWidget(
      reviewInboxProvider(
        c,
        child: Provider<ReviewInboxActions?>.value(
          value: _Recorded(),
          child: ListenableBuilder(
            listenable: c,
            builder: (context, _) => MaterialApp(
              theme: buildInTheme(InTheme.light),
              localizationsDelegates: kTestLocalizationsDelegates,
              supportedLocales: kTestSupportedLocales,
              home: const ReviewInboxScreen(),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    expect(tester.takeException(), isNull);
    expect(c.coverage, ReviewCoverage.done);
  });

  testWidgets('a check for more that found the device offline goes again '
      'when it is back online', (tester) async {
    source.online = false;
    final c = controller();
    final backOnline = ValueNotifier<int>(0);
    addTearDown(backOnline.dispose);
    await tester.pumpWidget(
      reviewInboxProvider(
        c,
        child: Provider<ReviewInboxActions?>.value(
          value: _Recorded(),
          child: MaterialApp(
            theme: buildInTheme(InTheme.light),
            localizationsDelegates: kTestLocalizationsDelegates,
            supportedLocales: kTestSupportedLocales,
            home: ReviewInboxScreen(backOnline: backOnline),
          ),
        ),
      ),
    );
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    expect(c.coverage, ReviewCoverage.offline);
    source.online = true;
    backOnline.value++;
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    expect(c.coverage, ReviewCoverage.done);
    expect(source.expenseFetches, hasLength(1));
  });

  testWidgets('without the Expenses module or view_expense the screen says '
      'it is not available', (tester) async {
    session.value = reviewSession(isAdmin: false, permissions: 'view_client');
    final c = controller();
    await pump(tester, c, _Recorded());
    await c.ensureCoverage();
    await tester.pump(Duration.zero);
    expect(
      find.text('Expense review is not available to you in this company.'),
      findsOneWidget,
    );
    expect(
      find.text('Nothing to review on this device. Connect to check for more.'),
      findsNothing,
    );
  });

  testWidgets('a run that failed offers Retry, which runs again', (
    tester,
  ) async {
    source.transactions.set([line('t1')]);
    source.expenses.set([expense('e1')]);
    source.runError = Exception('store closed');
    final c = controller();
    await pump(tester, c, _Recorded());
    expect(
      find.text('The review could not be worked out on this device.'),
      findsOneWidget,
    );
    source.runError = null;
    await tester.tap(find.text('Retry'));
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    expect(card(pairKey('t1', 'e1')), findsOneWidget);
  });

  testWidgets('the bulk banner fits 320 px at 2x text with a long '
      'translation: the button drops under the sentence', (tester) async {
    source.transactions.set([line('t1'), line('t2', amount: '20.00')]);
    source.expenses.set([expense('e1'), expense('e2', amount: '20.00')]);
    final c = controller();
    await tester.binding.setSurfaceSize(const Size(320, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: const [_LongStrings()],
        supportedLocales: kTestSupportedLocales,
        builder: (context, inner) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            size: const Size(320, 3000),
            textScaler: const TextScaler.linear(2),
          ),
          child: inner!,
        ),
        home: ReviewInboxView(
          controller: c,
          formatter: _formatter,
          actions: _Recorded(),
        ),
      ),
    );
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    expect(tester.takeException(), isNull);
    final button = find.byKey(const ValueKey('review_confirm_all'));
    expect(button, findsOneWidget);
    expect(
      tester.getTopLeft(button).dy,
      greaterThan(
        tester.getBottomLeft(find.textContaining('stimmen vollständig')).dy - 1,
      ),
      reason: 'under the sentence, not squeezed beside it',
    );
  });

  testWidgets('All caught up only once the check for more is done', (
    tester,
  ) async {
    final c = controller();
    await pump(tester, c, _Recorded());
    expect(find.text('All caught up'), findsNothing);
    await c.ensureCoverage();
    await tester.pump(Duration.zero);
    expect(find.text('All caught up'), findsOneWidget);
  });

  testWidgets('offline with nothing to show says so', (tester) async {
    source.online = false;
    final c = controller();
    await pump(tester, c, _Recorded());
    await c.ensureCoverage();
    await tester.pump(Duration.zero);
    expect(
      find.text('Nothing to review on this device. Connect to check for more.'),
      findsOneWidget,
    );
    expect(find.text('All caught up'), findsNothing);
  });

  group('piece 2B', () {
    testWidgets('a tip pair offers Confirm with the bank amount, a pair with '
        'a runner-up its other match, a transaction Scan and Choose '
        'expense', (tester) async {
      seedEveryKind();
      // A second receipt that would pair with the exact transaction too.
      source.expenses.set([...source.expenses.value, expense('e_runner')]);
      final c = controller();
      final actions = _Recorded();
      await pump(tester, c, actions);
      expect(tester.takeException(), isNull);
      final tip = card(pairKey('t_tip', 'e_tip'));
      await tester.tap(
        find.descendant(of: tip, matching: find.text(r'Confirm, use $50.40')),
      );
      final exact = c.cards.firstWhere((x) => x.pairKind == PairKind.exact);
      await tester.tap(
        find.byKey(ValueKey('review_other_matches_${exact.key}')),
      );
      final alone = card(needsExpenseKey('t_alone'));
      await tester.tap(find.descendant(of: alone, matching: find.text('Scan')));
      await tester.tap(
        find.descendant(of: alone, matching: find.text('Choose expense…')),
      );
      expect(actions.calls, [
        'bankAmount ${pairKey('t_tip', 'e_tip')}',
        'chooseAnother ${exact.key}',
        'scan ${needsExpenseKey('t_alone')}',
        'chooseAnother ${needsExpenseKey('t_alone')}',
      ]);
      expect(
        find.descendant(
          of: card(exact.key),
          matching: find.text(r'Confirm, use $12.40'),
        ),
        findsNothing,
        reason: 'only a tip pair',
      );
    });

    testWidgets('the bank amount is not offered on a tip taxed by rate', (
      tester,
    ) async {
      seedEveryKind();
      source.expenses.set([
        for (final x in source.expenses.value)
          if (x.id == 'e_tip')
            x.copyWith(taxRate1: Decimal.parse('5'), taxName1: 'Tax')
          else
            x,
      ]);
      final c = controller();
      await pump(tester, c, _Recorded());
      expect(find.textContaining('Confirm, use'), findsNothing);
    });

    Future<FocusNode> keys(WidgetTester tester) async {
      final node = tester
          .widget<Focus>(
            find.byWidgetPredicate(
              (w) => w is Focus && w.focusNode?.debugLabel == 'review inbox',
            ),
          )
          .focusNode!;
      node.requestFocus();
      await tester.pump(Duration.zero);
      return node;
    }

    bool focusedCard(WidgetTester tester, String key) =>
        tester.widget<ReviewCardView>(card(key)).focused;

    testWidgets('J / K and the arrows move the focus, Enter runs the focused '
        'card\'s primary action, X ticks', (tester) async {
      source.transactions.set([line('t1'), line('t2', amount: '20.00')]);
      source.expenses.set([expense('e1'), expense('e2', amount: '20.00')]);
      final c = controller();
      final actions = _Recorded();
      await pump(tester, c, actions);
      await keys(tester);
      final first = c.cards[0].key;
      final second = c.cards[1].key;
      await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
      await tester.pump(Duration.zero);
      expect(focusedCard(tester, first), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump(Duration.zero);
      expect(focusedCard(tester, second), isTrue);
      expect(focusedCard(tester, first), isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.pump(Duration.zero);
      expect(focusedCard(tester, first), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump(Duration.zero);
      expect(focusedCard(tester, first), isTrue, reason: 'stays at the top');

      await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
      await tester.pump(Duration.zero);
      expect(find.text('1 pair agrees completely.'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(Duration.zero);
      expect(actions.calls, ['confirm $first']);
    });

    testWidgets('Enter on a focused button runs that button, never the '
        'focused card\'s primary action', (tester) async {
      source.transactions.set([line('t1')]);
      source.expenses.set([expense('e1')]);
      final c = controller();
      final actions = _Recorded();
      await pump(tester, c, actions);
      await keys(tester);
      final key = c.cards.single.key;
      await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
      await tester.pump(Duration.zero);
      expect(focusedCard(tester, key), isTrue);
      // Tab reaches the card's buttons; one of them takes the focus.
      Focus.of(tester.element(find.text('Not a pair'))).requestFocus();
      await tester.pump(Duration.zero);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(Duration.zero);
      expect(actions.calls, ['dismiss $key']);
    });

    testWidgets('no bank amount over an expense with a change waiting to '
        'sync', (tester) async {
      seedEveryKind();
      source.withChanges.set({'e_tip'});
      final c = controller();
      await pump(tester, c, _Recorded());
      expect(find.textContaining('Confirm, use'), findsNothing);
    });

    testWidgets('when the focused card leaves, the next one takes the '
        'focus', (tester) async {
      source.transactions.set([line('t1'), line('t2', amount: '20.00')]);
      source.expenses.set([expense('e1'), expense('e2', amount: '20.00')]);
      final c = controller();
      await pump(tester, c, _Recorded());
      await keys(tester);
      final first = c.cards[0].key;
      final second = c.cards[1].key;
      await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
      await tester.pump(Duration.zero);
      expect(focusedCard(tester, first), isTrue);
      // Its pair confirmed elsewhere: the claim takes it away.
      final gone = c.cards[0];
      source.claims.set(
        BankLinkClaims(
          transactionIds: {gone.transaction!.id},
          expenseIds: {gone.expense!.id},
        ),
      );
      await tester.pump(Duration.zero);
      await tester.pump(Duration.zero);
      await tester.pump(Duration.zero);
      expect(card(first), findsNothing);
      expect(focusedCard(tester, second), isTrue);
    });

    testWidgets('Filters: the account, Show older, and Show dismissed with '
        'Restore', (tester) async {
      source.accounts.set(const [
        (id: 'acct', name: 'Chase'),
        (id: 'amex', name: 'Amex'),
      ]);
      source.transactions.set([line('t1')]);
      source.expenses.set([expense('e1')]);
      dismissals.value = recordReviewDismissal(
        '',
        reviewCo,
        pairKey('t1', 'e1'),
      );
      final c = controller();
      await pump(tester, c, _Recorded());
      expect(find.byKey(const ValueKey('review_show_older')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('review_filters')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('review_filter_account')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Amex').last);
      await tester.pumpAndSettle();
      expect(c.accountFilter, 'amex');

      await tester.tap(find.byKey(const ValueKey('review_filter_wide')));
      await tester.pump(Duration.zero);
      expect(c.windowDays, kReviewWideWindowDays);

      await tester.tap(find.byKey(const ValueKey('review_filter_dismissed')));
      await tester.pumpAndSettle();
      final row = find.byKey(
        ValueKey('review_dismissed_${pairKey('t1', 'e1')}'),
      );
      expect(row, findsOneWidget);
      await tester.tap(
        find.descendant(of: row, matching: find.text('Restore')),
      );
      await tester.pump(Duration.zero);
      expect(reviewDismissalsFor(dismissals.value, reviewCo), isEmpty);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
    });

    testWidgets('a long account name in Filters ends in an ellipsis, and the '
        'open list has it whole', (tester) async {
      const long = 'Bank of America Business Advantage Checking ending 4021';
      source.accounts.set(const [(id: 'acct', name: long)]);
      source.transactions.set([line('t1')]);
      source.expenses.set([expense('e1')]);
      final c = controller();
      c.setAccountFilter('acct');
      await pump(tester, c, _Recorded(), width: 390, height: 844);
      await tester.tap(find.byKey(const ValueKey('review_filters')));
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('review_filter_account'));
      final shown = tester.widget<Text>(
        find.descendant(of: field, matching: find.text(long)),
      );
      expect((shown.maxLines, shown.overflow), (1, TextOverflow.ellipsis));
      await tester.tap(field);
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.text(long).last).maxLines, isNull);
    });

    testWidgets('on a phone the Filters are a bottom sheet', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final c = controller();
      await pump(tester, c, _Recorded(), width: 390, height: 844);
      await tester.tap(find.byKey(const ValueKey('review_filters')));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.text('Last 365 days'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('Filters'),
        ),
        findsOneWidget,
        reason: 'the sheet says what it is',
      );
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a screen reader\'s double-tap on a card runs its primary '
        'action, and the others are its custom actions', (tester) async {
      final handle = tester.ensureSemantics();
      source.transactions.set([line('t1')]);
      source.expenses.set([expense('e1')]);
      final c = controller();
      final actions = _Recorded();
      await pump(tester, c, actions);
      final key = pairKey('t1', 'e1');
      final node = tester.getSemantics(card(key));
      final data = node.getSemanticsData();
      expect(data.label, startsWith('Receipt and transaction. '));
      expect(data.label, contains('Same amount, same day, same vendor.'));
      expect(data.hasAction(SemanticsAction.tap), isTrue);
      expect(
        [
          for (final id in data.customSemanticsActionIds ?? const <int>[])
            CustomSemanticsAction.getAction(id)?.label,
        ],
        containsAll([
          'Choose another…',
          'Not a pair',
          'Leave out of Confirm 1',
        ]),
      );
      // The checkbox carries the tick; the card has none.
      expect(data.flagsCollection.isChecked, CheckedState.none);
      // Each button and the checkbox is its own node, announced when a
      // desktop reader's Tab reaches it.
      for (final label in ['Confirm pair', 'Not a pair', 'Choose another…']) {
        expect(
          find.descendant(
            of: card(key),
            matching: find.bySemanticsLabel(label),
          ),
          findsOneWidget,
          reason: label,
        );
      }
      expect(find.bySemanticsLabel('Include in Confirm 1'), findsOneWidget);
      node.owner!.performAction(node.id, SemanticsAction.tap);
      await tester.pump(Duration.zero);
      expect(actions.calls, ['confirm $key'], reason: 'never Not a pair');
      handle.dispose();
    });

    testWidgets('the key hints show only while the keys work, and a card\'s '
        'button gives the keys back once it has run', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      source.transactions.set([line('t1'), line('t2', amount: '20.00')]);
      source.expenses.set([expense('e1'), expense('e2', amount: '20.00')]);
      final c = controller();
      final actions = _Recorded();
      await pump(tester, c, actions);
      bool hints() => tester
          .widget<Visibility>(find.byKey(const ValueKey('review_key_hints')))
          .visible;
      expect(hints(), isTrue, reason: 'the screen takes the keys on opening');
      // Tab reaches a card's button: the keys are its now.
      Focus.of(tester.element(find.text('Not a pair').first)).requestFocus();
      await tester.pump(Duration.zero);
      expect(hints(), isFalse);
      await tester.tap(find.text('Not a pair').first);
      await tester.pump(Duration.zero);
      await tester.pump(Duration.zero);
      expect(hints(), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
      await tester.pump(Duration.zero);
      expect(
        focusedCard(tester, c.cards[1].key),
        isTrue,
        reason: 'the first card had the focus from the start',
      );
      // A chip clicked keeps the focus: the keys come back once it is used.
      final chip = find.byKey(const ValueKey('review_chip_all'));
      Focus.of(
        tester.element(
          find.descendant(of: chip, matching: find.byType(Text)).first,
        ),
      ).requestFocus();
      await tester.pump(Duration.zero);
      expect(hints(), isFalse);
      await tester.tap(chip);
      await tester.pump(Duration.zero);
      expect(hints(), isTrue);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('on a pointer device the first card has the keys at once, and '
        'X is hinted only while a pair it could tick is on screen', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      source.transactions.set([line('t_alone', amount: '99.00')]);
      final c = controller();
      final actions = _Recorded();
      await pump(tester, c, actions);
      expect(find.text('Do it'), findsOneWidget);
      expect(find.text('Tick'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(Duration.zero);
      expect(actions.calls, ['createExpense ${needsExpenseKey('t_alone')}']);

      source.expenses.set([expense('e1', amount: '99.00')]);
      for (var i = 0; i < 3; i++) {
        await tester.pump(Duration.zero);
      }
      expect(find.text('Tick'), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a card says what it does: keep the receipt amount, open the '
        'newer expense, confirm them together', (tester) async {
      seedEveryKind();
      source.transactions.set([
        ...source.transactions.value,
        line('t3', amount: '33.00'),
      ]);
      source.expenses.set([
        ...source.expenses.value,
        expense('e3', amount: '33.00'),
      ]);
      final c = controller();
      await pump(tester, c, _Recorded());
      expect(
        find.descendant(
          of: card(pairKey('t_tip', 'e_tip')),
          matching: find.text(r'Confirm, keep $42.00'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: card(duplicateKey('e_dup')),
          matching: find.text('Open #e_dup'),
        ),
        findsOneWidget,
      );
      expect(find.text('Confirm them together.'), findsOneWidget);
    });

    testWidgets('a receipt missing its amount shows no zero, and a nameless '
        'transaction no empty name', (tester) async {
      source.vendors.set(const [(id: 'v_nopa', name: 'Nopa')]);
      source.transactions.set([line('t1', description: '')]);
      source.expenses.set([
        expense('e1', vendorId: 'v_nopa'),
        expense('e_details', amount: '0', vendorId: ''),
      ]);
      final c = controller();
      await pump(tester, c, _Recorded());
      expect(find.text('Same amount and day.'), findsOneWidget);
      expect(find.textContaining('the bank calls it'), findsNothing);
      final details = card(detailsKey('e_details'));
      expect(
        find.descendant(
          of: details,
          matching: find.textContaining(RegExp(r'^Receipt · ')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: details, matching: find.textContaining(r'$0.00')),
        findsNothing,
      );
      expect(
        find.descendant(of: details, matching: find.text('—')),
        findsOneWidget,
      );
    });

    testWidgets('an empty inbox offers to remove its account filter and to '
        'show older', (tester) async {
      source.accounts.set(const [
        (id: 'acct', name: 'Chase'),
        (id: 'amex', name: 'Amex'),
      ]);
      source.transactions.set([line('t1')]);
      source.expenses.set([expense('e1')]);
      final c = controller();
      await pump(tester, c, _Recorded());
      c.setAccountFilter('amex');
      for (var i = 0; i < 3; i++) {
        await tester.pump(Duration.zero);
      }
      expect(c.cards, isEmpty);
      expect(
        find.byKey(const ValueKey('review_empty_show_older')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('review_empty_clear_filter')));
      for (var i = 0; i < 3; i++) {
        await tester.pump(Duration.zero);
      }
      expect(c.accountFilter, isNull);
      expect(card(pairKey('t1', 'e1')), findsOneWidget);
    });

    testWidgets('the Filters button names the account while one is set', (
      tester,
    ) async {
      source.transactions.set([line('t1')]);
      source.expenses.set([expense('e1')]);
      final c = controller();
      await pump(tester, c, _Recorded());
      expect(find.text('Filters'), findsOneWidget);
      c.setAccountFilter('acct');
      await tester.pump(Duration.zero);
      await tester.pump(Duration.zero);
      expect(find.text('Filters · Chase'), findsOneWidget);
    });

    testWidgets('Keep both says so, and its Undo forgets the pair', (
      tester,
    ) async {
      seedEveryKind();
      final store = DevicePrefsStore(null);
      final kept = DevicePref<String>(
        store,
        DevicePrefKeys.expenseDuplicatesKept,
        fallback: '',
      );
      final c = controller();
      final toasts = ToastController();
      addTearDown(toasts.dispose);
      await pump(
        tester,
        c,
        ServicesReviewInboxActions(_KeptServices(kept), c),
        toasts: toasts,
      );
      await tester.tap(
        find.descendant(
          of: card(duplicateKey('e_dup')),
          matching: find.text('Keep both'),
        ),
      );
      await tester.pump(Duration.zero);
      await tester.pump(Duration.zero);
      expect(keptBothWith(kept.value, reviewCo, 'e_dup'), {'e_old'});
      expect(toasts.toasts.single.message, 'Kept both expenses');
      expect(toasts.runNewestUndo(), isTrue);
      await tester.pump(Duration.zero);
      expect(keptBothWith(kept.value, reviewCo, 'e_dup'), isEmpty);
      toasts.clearAll();
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('the bank\'s own name is isolated in a reason line', (
      tester,
    ) async {
      source.transactions.set([line('t1')]);
      // Another vendor's receipt: the reason names the bank's description.
      source.expenses.set([expense('e1', vendorId: 'v_nopa')]);
      source.vendors.set(const [(id: 'v_nopa', name: 'Nopa')]);
      final c = controller();
      await pump(tester, c, _Recorded(), direction: TextDirection.rtl);
      expect(
        find.textContaining(RegExp('\u2068SQ \\*BLUE BOTTLE\u2069')),
        findsOneWidget,
      );
    });

    testWidgets('the new buttons and menus fit a phone at 2x text, right to '
        'left', (tester) async {
      seedEveryKind();
      final c = controller();
      await pump(
        tester,
        c,
        _Recorded(),
        width: 390,
        height: 7000,
        textScale: 2,
        direction: TextDirection.rtl,
      );
      expect(tester.takeException(), isNull);
      final tip = card(pairKey('t_tip', 'e_tip'));
      await tester.tap(
        find.descendant(of: tip, matching: find.byIcon(Icons.more_vert)),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Confirm, use'), findsOneWidget);
      expect(find.text('Choose another…'), findsOneWidget);
    });
  });
}

/// English, with the bulk banner's strings at a long translation's length.
class _LongStrings extends LocalizationsDelegate<Localization> {
  const _LongStrings();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<Localization> load(Locale locale) => SynchronousFuture(
    Localization.forTesting(
      strings: enStrings(),
      pending: {
        ...pendingStrings(),
        'review_bulk_many':
            ':count Paare stimmen vollständig mit ihren Kontobewegungen überein.',
        'review_confirm_count': 'Alle :count Paare jetzt bestätigen',
      },
    ),
  );

  @override
  bool shouldReload(LocalizationsDelegate<Localization> old) => false;
}
