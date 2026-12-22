import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/api/bank_transaction_api_model.dart';
import 'package:admin/data/models/api/document_api_model.dart';
import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/domain/bank_transaction.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/value/currency.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/expenses/bank_link_claims.dart';
import 'package:admin/domain/expenses/duplicate_expenses.dart';
import 'package:admin/domain/expenses/review_inbox.dart';

/// The review inbox's cards (docs/expense-review-inbox.md § The matcher).
void main() {
  const today = Date(2026, 12, 18);
  const usd = '1';
  const eur = '3';
  const receipt = DocumentApi(id: 'd', name: 'receipt.jpg', size: 4000);

  BankTransaction line(
    String id, {
    String amount = '12.40',
    String date = '2026-12-12',
    String baseType = kTransactionTypeDebit,
    String statusId = kTransactionStatusUnmatched,
    String description = 'SQ *BLUE BOTTLE',
    String vendorId = '',
    String expenseId = '',
    String currencyId = '',
    String account = 'acct',
    bool deleted = false,
    bool archived = false,
  }) => BankTransaction.fromApi(
    BankTransactionApi(
      id: id,
      amount: amount,
      date: date,
      baseType: baseType,
      statusId: statusId,
      description: description,
      vendorId: vendorId,
      expenseId: expenseId,
      currencyId: currencyId,
      bankIntegrationId: account,
      isDeleted: deleted,
      archivedAt: archived ? 1700000100 : 0,
      updatedAt: 1700000000,
    ),
  );

  Expense expense(
    String id, {
    String amount = '12.40',
    String date = '2026-12-12',
    String vendorId = 'v_blue',
    String currencyId = '',
    String invoiceCurrencyId = '',
    String exchangeRate = '1',
    String taxRate1 = '0',
    bool inclusive = false,
    String categoryId = 'cat',
    String transactionId = '',
    List<DocumentApi>? documents = const [receipt],
    bool deleted = false,
    int createdAt = 1700000000,
  }) => Expense.fromApi(
    ExpenseApi(
      id: id,
      number: id,
      amount: amount,
      date: date,
      vendorId: vendorId,
      currencyId: currencyId,
      invoiceCurrencyId: invoiceCurrencyId,
      exchangeRate: exchangeRate,
      taxRate1: taxRate1,
      taxName1: taxRate1 == '0' ? '' : 'Tax',
      usesInclusiveTaxes: inclusive,
      categoryId: categoryId,
      transactionId: transactionId,
      documents: documents,
      isDeleted: deleted,
      createdAt: createdAt,
      updatedAt: 1700000000,
    ),
  );

  const vendors = [
    (id: 'v_blue', name: 'Blue Bottle'),
    (id: 'v_lutetia', name: 'Lutetia'),
    (id: 'v_nopa', name: 'Nopa'),
  ];

  List<ReviewCard> run({
    List<BankTransaction> transactions = const [],
    List<Expense> expenses = const [],
    BankLinkClaims claims = BankLinkClaims.none,
    Map<String, DuplicateMatch> duplicates = const {},
    Set<String> dismissed = const {},
    Set<String> withUploads = const {},
    Set<String>? accounts,
    bool hasCategories = false,
    bool bankCards = true,
    int windowDays = kReviewWindowDays,
    Map<String, Currency> currencies = const {},
  }) => reviewCards(
    ReviewInputs(
      transactions: transactions,
      expenses: expenses,
      today: today,
      companyCurrencyId: usd,
      currencies: currencies,
      vendors: vendors,
      claims: claims,
      duplicates: duplicates,
      dismissed: dismissed,
      withUploads: withUploads,
      activeBankAccountIds: accounts,
      hasCategories: hasCategories,
      bankCards: bankCards,
      windowDays: windowDays,
    ),
  );

  List<String> keys(List<ReviewCard> cards) => [for (final c in cards) c.key];

  group('pairs', () {
    test('the same amount on the same day is an exact pair, which the bulk '
        'confirm takes', () {
      final cards = run(transactions: [line('t1')], expenses: [expense('e1')]);
      final card = cards.single;
      expect(card.key, pairKey('t1', 'e1'));
      expect(card.pairKind, PairKind.exact);
      expect(card.confirmsInBulk, isTrue);
      expect(card.reason.daysApart, 0);
      // The description names the vendor once the processor's prefix goes.
      expect(card.reason.vendor, VendorAgreement.description);
      expect(card.reason.bankName, 'SQ *BLUE BOTTLE');
    });

    test('an exact pair needs no vendor; a rule vendor that disagrees '
        'rules it out, one that agrees says so', () {
      expect(
        run(
          transactions: [line('t1', description: 'CARD 4821')],
          expenses: [expense('e1', vendorId: '')],
        ).first.pairKind,
        PairKind.exact,
      );
      final disagree = run(
        transactions: [line('t1', vendorId: 'v_nopa')],
        expenses: [expense('e1')],
      );
      expect(disagree.where((c) => c.kind == ReviewCardKind.pair), isEmpty);
      expect(
        run(
          transactions: [
            line('t1', vendorId: 'v_blue', statusId: kTransactionStatusMatched),
          ],
          expenses: [expense('e1')],
        ).single.reason.vendor,
        VendorAgreement.rule,
      );
    });

    test('the bank may post from a day before to five days after the '
        'receipt', () {
      for (final (date, pairs) in [
        ('2026-12-10', false),
        ('2026-12-11', true),
        ('2026-12-17', true),
        ('2026-12-18', false),
      ]) {
        final cards = run(
          transactions: [line('t1', date: date)],
          expenses: [expense('e1')],
        );
        expect(
          cards.any((c) => c.kind == ReviewCardKind.pair),
          pairs,
          reason: date,
        );
      }
      expect(
        run(
          transactions: [line('t1', date: '2026-12-14')],
          expenses: [expense('e1')],
        ).single.reason.daysApart,
        2,
      );
    });

    test('a part of a split receipt is never offered as paid with a tip', () {
      List<PairKind?> kinds(String notes, String amount) => [
        for (final c in run(
          transactions: [
            line(
              't',
              date: '2026-12-16',
              amount: '127.93',
              description: 'NOPA',
            ),
          ],
          expenses: [
            expense(
              'e',
              date: '2026-12-16',
              amount: amount,
              vendorId: 'v_nopa',
            ).copyWith(privateNotes: notes),
          ],
        ))
          c.pairKind,
      ];
      const note = 'Part 2 of 2 of a receipt for \$127.93';
      expect(kinds('', '110.66'), contains(PairKind.tip));
      expect(kinds(note, '110.66'), isNot(contains(PairKind.tip)));
      // Its own exact payment still is.
      expect(kinds(note, '127.93'), contains(PairKind.exact));
    });

    test('a tip of 5 to 30% pairs only when the vendor agrees', () {
      final tip = run(
        transactions: [line('t1', amount: '14.88')],
        expenses: [expense('e1')],
      ).single;
      expect(tip.pairKind, PairKind.tip);
      expect(tip.confirmsInBulk, isFalse);
      expect(tip.reason.extra, Decimal.parse('2.48'));
      expect(tip.reason.extraPercent, 20);

      final noVendor = run(
        transactions: [line('t1', amount: '14.88', description: 'CARD 4821')],
        expenses: [expense('e1')],
      );
      expect(noVendor.where((c) => c.kind == ReviewCardKind.pair), isEmpty);
      for (final amount in ['12.90', '16.20']) {
        expect(
          run(
            transactions: [line('t1', amount: amount)],
            expenses: [expense('e1')],
          ).where((c) => c.kind == ReviewCardKind.pair),
          isEmpty,
          reason: amount,
        );
      }
    });

    test('a receipt in another currency pairs at its own rate within 3%, '
        'with the vendor', () {
      final card = run(
        transactions: [
          line('t1', amount: '131.62', description: 'LUTETIA PARIS'),
        ],
        expenses: [
          expense(
            'e1',
            amount: '120',
            vendorId: 'v_lutetia',
            currencyId: eur,
            invoiceCurrencyId: usd,
            exchangeRate: '1.0968',
          ),
        ],
      ).single;
      expect(card.pairKind, PairKind.currency);
      expect(card.reason.rate, Decimal.parse('1.0968'));
      expect(card.confirmsInBulk, isFalse);
    });

    test('without its own rate a currency pair uses the currencies\' rates, '
        'and none without them', () {
      final currencies = {
        usd: Currency.fromMap({'id': usd, 'exchange_rate': 1}),
        eur: Currency.fromMap({'id': eur, 'exchange_rate': 0.9}),
      };
      List<ReviewCard> pair(Map<String, Currency> rates) => run(
        // 100 EUR at 1/0.9 is 111.11 USD; 113 is within 3%.
        transactions: [line('t1', amount: '113', description: 'LUTETIA')],
        expenses: [
          expense('e1', amount: '100', vendorId: 'v_lutetia', currencyId: eur),
        ],
        currencies: rates,
      ).where((c) => c.kind == ReviewCardKind.pair).toList();
      expect(pair(currencies).single.pairKind, PairKind.currency);
      expect(pair(const {}), isEmpty);
      // 6% off is not a conversion.
      expect(
        run(
          transactions: [line('t1', amount: '118', description: 'LUTETIA')],
          expenses: [
            expense(
              'e1',
              amount: '100',
              vendorId: 'v_lutetia',
              currencyId: eur,
            ),
          ],
          currencies: currencies,
        ).where((c) => c.kind == ReviewCardKind.pair),
        isEmpty,
      );
    });

    test('an empty currency is the company\'s', () {
      expect(
        run(
          transactions: [line('t1', currencyId: usd)],
          expenses: [expense('e1')],
        ).single.pairKind,
        PairKind.exact,
      );
    });

    test('amounts compare on the gross: exclusive tax adds to the '
        'amount', () {
      expect(
        run(
          transactions: [line('t1', amount: '11')],
          expenses: [expense('e1', amount: '10', taxRate1: '10')],
        ).single.pairKind,
        PairKind.exact,
      );
      expect(
        run(
          transactions: [line('t1', amount: '11')],
          expenses: [
            expense('e1', amount: '11', taxRate1: '10', inclusive: true),
          ],
        ).single.pairKind,
        PairKind.exact,
      );
    });

    test('each transaction and expense is used once: the best pair wins and '
        'the runner-up is kept', () {
      final cards = run(
        transactions: [line('t1')],
        expenses: [
          expense('e_far', date: '2026-12-05'),
          expense('e_same'),
          expense('e_next', date: '2026-12-11'),
        ],
      );
      final pair = cards.single;
      expect(pair.expense!.id, 'e_same');
      expect(pair.otherMatches, 1);
      expect(pair.runnerUp!.id, 'e_next');

      final twoLines = run(
        transactions: [
          line('t1'),
          line('t2', date: '2026-12-13'),
        ],
        expenses: [expense('e1')],
      );
      expect(keys(twoLines), [pairKey('t1', 'e1'), needsExpenseKey('t2')]);
    });

    test('a refund, a zero amount, a deleted or archived transaction, an '
        'inactive account and an old one never pair', () {
      final cards = run(
        transactions: [
          line('credit', baseType: kTransactionTypeCredit),
          line('zero', amount: '0'),
          line('gone', deleted: true),
          line('put_away', archived: true),
          line('other_acct', account: 'closed'),
          line('old', date: '2026-09-01'),
        ],
        expenses: [expense('e1')],
        accounts: {'acct'},
      );
      expect(cards, isEmpty, reason: 'e1 has its details, nothing pairs');
    });

    test('a linked, named, claimed, duplicated or dismissed expense is not '
        'offered', () {
      final t = line('t1');
      for (final (label, cards) in [
        (
          'linked',
          run(
            transactions: [t],
            expenses: [expense('e1', transactionId: 't9')],
          ),
        ),
        (
          'named by another transaction',
          run(
            transactions: [
              t,
              line(
                't9',
                expenseId: 'e1',
                statusId: kTransactionStatusConverted,
              ),
            ],
            expenses: [expense('e1')],
          ),
        ),
        (
          'claimed',
          run(
            transactions: [t],
            expenses: [expense('e1')],
            claims: const BankLinkClaims(expenseIds: {'e1'}),
          ),
        ),
        (
          'dismissed',
          run(
            transactions: [t],
            expenses: [expense('e1')],
            dismissed: {pairKey('t1', 'e1')},
          ),
        ),
      ]) {
        expect(
          cards.where((c) => c.kind == ReviewCardKind.pair),
          isEmpty,
          reason: label,
        );
      }
      // A claimed transaction gets no card at all: it is waiting to sync.
      expect(
        run(
          transactions: [t],
          expenses: [expense('e1')],
          claims: const BankLinkClaims(transactionIds: {'t1'}),
        ),
        isEmpty,
      );
    });

    test('a description that names another vendor does not block an exact '
        'pair; only a rule does', () {
      expect(
        run(
          transactions: [line('t1', description: 'NOPA')],
          expenses: [expense('e1')],
        ).single.pairKind,
        PairKind.exact,
      );
    });

    test('the runner-up leaves out an expense another pair took', () {
      final cards = run(
        transactions: [
          line('t1'),
          line('t2', date: '2026-12-11'),
        ],
        expenses: [
          expense('e1'),
          expense('e2', date: '2026-12-11'),
          expense('e3', date: '2026-12-13'),
        ],
      );
      final first = cards.firstWhere((c) => c.transaction!.id == 't1');
      expect(first.expense!.id, 'e1');
      // e2 went to t2, so only e3 is left as another match for t1.
      expect(first.otherMatches, 1);
      expect(first.runnerUp!.id, 'e3');
    });

    test('a zero-decimal currency pairs exactly at its own precision', () {
      final yen = {
        '5': Currency.fromMap({
          'id': '5',
          'precision': 0,
          'exchange_rate': 150,
        }),
      };
      // ¥999 + 8% reads 1,078.92; the bank charges ¥1,079.
      expect(
        run(
          transactions: [line('t1', amount: '1079', currencyId: '5')],
          expenses: [
            expense('e1', amount: '999', taxRate1: '8', currencyId: '5'),
          ],
          currencies: yen,
        ).single.pairKind,
        PairKind.exact,
      );
    });

    test('a dismissed pair leaves the next best one', () {
      final cards = run(
        transactions: [line('t1')],
        expenses: [
          expense('e1'),
          expense('e2', date: '2026-12-11'),
        ],
        dismissed: {pairKey('t1', 'e1')},
      );
      expect(cards.first.key, pairKey('t1', 'e2'));
    });
  });

  group('the other cards', () {
    test('a transaction with no pair needs an expense', () {
      final card = run(transactions: [line('t1')]).single;
      expect(card.kind, ReviewCardKind.transactionNeedsExpense);
      expect(card.key, needsExpenseKey('t1'));
    });

    test('a converted transaction whose expense has no receipt needs one, '
        'unless it is uploading, dismissed, or not on the device', () {
      final t = line(
        't1',
        expenseId: 'e1',
        statusId: kTransactionStatusConverted,
      );
      final bare = expense('e1', transactionId: 't1', documents: const []);
      expect(
        run(transactions: [t], expenses: [bare]).single.kind,
        ReviewCardKind.transactionNeedsReceipt,
      );
      expect(
        run(transactions: [t], expenses: [bare], withUploads: {'e1'}),
        isEmpty,
      );
      expect(
        run(
          transactions: [t],
          expenses: [bare],
          dismissed: {needsReceiptKey('t1')},
        ),
        isEmpty,
      );
      expect(run(transactions: [t]), isEmpty);
      // Only one of its two expenses on the device: it may hold the receipt.
      expect(
        run(
          transactions: [
            line(
              't1',
              expenseId: 'e1,e2',
              statusId: kTransactionStatusConverted,
            ),
          ],
          expenses: [bare],
        ),
        isEmpty,
      );
      // Its expense deleted since: the server unlinked it.
      expect(
        run(
          transactions: [t],
          expenses: [
            expense(
              'e1',
              transactionId: 't1',
              documents: const [],
              deleted: true,
            ),
          ],
        ),
        isEmpty,
      );
      // The mailbox's email body is not a receipt.
      expect(
        run(
          transactions: [t],
          expenses: [
            expense(
              'e1',
              transactionId: 't1',
              documents: const [
                DocumentApi(id: 'm', name: kMailboxBodyDocumentName, size: 9),
              ],
            ),
          ],
        ).single.kind,
        ReviewCardKind.transactionNeedsReceipt,
      );
    });

    test('a receipt with no vendor or amount needs details, and no category '
        'only when the company has categories', () {
      final card = run(
        expenses: [expense('e1', vendorId: '', amount: '0', categoryId: '')],
      ).single;
      expect(card.kind, ReviewCardKind.receiptNeedsDetails);
      expect(card.missing, {'vendor', 'amount'});
      expect(
        run(
          expenses: [expense('e1', categoryId: '')],
          hasCategories: true,
        ).single.missing,
        {'category'},
      );
      expect(run(expenses: [expense('e1', categoryId: '')]), isEmpty);
      // No receipt, no card: it is not a receipt to finish.
      expect(
        run(
          expenses: [expense('e1', vendorId: '', documents: const [])],
        ),
        isEmpty,
      );
    });

    test('a duplicate shows only as a duplicate, never as a pair', () {
      // The older one is out of the pair window, so only e1 could pair.
      final older = expense('e0', date: '2026-11-01', createdAt: 1600000000);
      final cards = run(
        transactions: [line('t1')],
        expenses: [older, expense('e1')],
        duplicates: {
          'e1': DuplicateMatch(
            expense: older,
            reason: DuplicateReason.sameDetails,
            daysApart: 0,
          ),
        },
      );
      expect(keys(cards), [duplicateKey('e1'), needsExpenseKey('t1')]);
    });

    test('with no bank cards only receipts and duplicates show', () {
      final cards = run(
        transactions: [
          line('t1'),
          line('t2', date: '2026-12-01'),
        ],
        expenses: [
          expense('e1'),
          expense('e2', vendorId: ''),
        ],
        bankCards: false,
      );
      expect(keys(cards), [detailsKey('e2')]);
    });
  });

  test('exact pairs come first, then near ones, then the rest, each newest '
      'first; Show older widens the window', () {
    final cards = run(
      transactions: [
        line('t_exact_old', date: '2026-12-01'),
        line('t_exact_new', date: '2026-12-15', amount: '20'),
        line('t_tip', date: '2026-12-16', amount: '30', description: 'NOPA'),
        line('t_lone', date: '2026-12-17', amount: '99'),
        line('t_ancient', date: '2026-08-01', amount: '7'),
      ],
      expenses: [
        expense('e_old', date: '2026-12-01'),
        expense('e_new', date: '2026-12-15', amount: '20'),
        expense('e_tip', date: '2026-12-16', amount: '25', vendorId: 'v_nopa'),
        expense('e_details', date: '2026-12-02', vendorId: '', amount: '3'),
      ],
    );
    expect(keys(cards), [
      pairKey('t_exact_new', 'e_new'),
      pairKey('t_exact_old', 'e_old'),
      pairKey('t_tip', 'e_tip'),
      needsExpenseKey('t_lone'),
      detailsKey('e_details'),
    ]);
    expect(
      keys(
        run(
          transactions: [line('t_ancient', date: '2026-08-01', amount: '7')],
          windowDays: kReviewWideWindowDays,
        ),
      ),
      [needsExpenseKey('t_ancient')],
    );
  });

  test('a processor prefix is not part of the merchant', () {
    expect(merchantOf('SQ *BLUE BTL'), 'BLUE BTL');
    expect(merchantOf('TST* Nopa'), 'Nopa');
    expect(merchantOf('PAYPAL *STEAM'), 'STEAM');
    expect(merchantOf('Blue Bottle'), 'Blue Bottle');
  });
}
