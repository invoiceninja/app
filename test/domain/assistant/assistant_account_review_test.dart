import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/assistant/assistant_account_facts.dart';
import 'package:admin/domain/assistant/assistant_account_review.dart';
import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_device_records.dart';
import 'package:admin/domain/assistant/assistant_findings_answer.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/domain/entity_type.dart';

const _everything = {
  EntityType.invoice,
  EntityType.client,
  EntityType.payment,
  EntityType.credit,
  EntityType.quote,
  EntityType.recurringInvoice,
  EntityType.task,
  EntityType.project,
  EntityType.expense,
  EntityType.transaction,
};

void main() {
  Set<AssistantCheck> checksOf(AssistantReview r) => {
    for (final f in r.findings) f.check,
    ...r.passed,
    ...r.unproven,
  };

  group('a review', () {
    test('finds each thing it looks for, and nothing else', () {
      const one = AssistantTally(1);
      const set = AssistantSetupFacts(chargesTax: true, bankConnections: 2);
      for (final (check, facts) in <(AssistantCheck, AssistantAccountFacts)>[
        (
          AssistantCheck.overdue,
          const AssistantAccountFacts(sees: _everything, overdue: one),
        ),
        (
          AssistantCheck.drafts,
          const AssistantAccountFacts(sees: _everything, drafts: one),
        ),
        (
          AssistantCheck.undelivered,
          const AssistantAccountFacts(sees: _everything, undelivered: one),
        ),
        (
          AssistantCheck.deletedClients,
          const AssistantAccountFacts(sees: _everything, ofDeletedClients: one),
        ),
        (
          AssistantCheck.failedPayments,
          const AssistantAccountFacts(sees: _everything, failedPayments: one),
        ),
        (
          AssistantCheck.unapplied,
          const AssistantAccountFacts(sees: _everything, unapplied: one),
        ),
        (
          AssistantCheck.credits,
          const AssistantAccountFacts(sees: _everything, unusedCredits: one),
        ),
        (
          AssistantCheck.expiringQuotes,
          const AssistantAccountFacts(sees: _everything, expiringQuotes: one),
        ),
        (
          AssistantCheck.expiredQuotes,
          const AssistantAccountFacts(sees: _everything, expiredQuotes: one),
        ),
        (
          AssistantCheck.pausedRecurring,
          const AssistantAccountFacts(sees: _everything, pausedRecurring: one),
        ),
        (
          AssistantCheck.endingRecurring,
          const AssistantAccountFacts(sees: _everything, endingRecurring: one),
        ),
        (
          AssistantCheck.tasks,
          const AssistantAccountFacts(sees: _everything, uninvoicedTasks: one),
        ),
        (
          AssistantCheck.expenses,
          const AssistantAccountFacts(
            sees: _everything,
            uninvoicedExpenses: one,
          ),
        ),
        (
          AssistantCheck.clientEmails,
          const AssistantAccountFacts(
            sees: _everything,
            clientsWithoutEmail: [(id: 'c1', name: 'Acme', owes: true)],
          ),
        ),
        (
          AssistantCheck.unsynced,
          const AssistantAccountFacts(sees: _everything, unsynced: 1),
        ),
        (
          AssistantCheck.onlinePayments,
          const AssistantAccountFacts(
            sees: _everything,
            setup: AssistantSetupFacts(gateways: 0, liveGateways: 0),
          ),
        ),
        (
          AssistantCheck.testPayments,
          const AssistantAccountFacts(
            sees: _everything,
            setup: AssistantSetupFacts(liveGateways: 0),
          ),
        ),
        (
          AssistantCheck.logo,
          const AssistantAccountFacts(
            sees: _everything,
            setup: AssistantSetupFacts(hasLogo: false),
          ),
        ),
        (
          AssistantCheck.address,
          const AssistantAccountFacts(
            sees: _everything,
            setup: AssistantSetupFacts(hasAddress: false),
          ),
        ),
        (
          AssistantCheck.taxNumber,
          const AssistantAccountFacts(
            sees: _everything,
            setup: AssistantSetupFacts(chargesTax: true, hasTaxNumber: false),
          ),
        ),
        (
          AssistantCheck.bankConnections,
          const AssistantAccountFacts(
            sees: _everything,
            setup: AssistantSetupFacts(
              bankConnections: 1,
              lostBankConnections: 1,
            ),
          ),
        ),
      ]) {
        expect(
          [for (final f in reviewAccount(facts).findings) f.check],
          [check],
          reason: check.id,
        );
      }
      // Reminders off only matters to someone who is owed.
      final late = reviewAccount(
        const AssistantAccountFacts(
          sees: _everything,
          overdue: AssistantTally(3),
          setup: AssistantSetupFacts(remindersOn: false),
        ),
      );
      expect(
        [for (final f in late.findings) f.check],
        [AssistantCheck.overdue, AssistantCheck.reminders],
      );
      final calm = reviewAccount(
        const AssistantAccountFacts(
          sees: _everything,
          setup: AssistantSetupFacts(remindersOn: false),
        ),
      );
      expect(checksOf(calm), isNot(contains(AssistantCheck.reminders)));
      // All of it, in order, with nothing wrong.
      final good = reviewAccount(
        const AssistantAccountFacts(
          sees: _everything,
          synced: _everything,
          setup: set,
        ),
      );
      expect(good.findings, isEmpty);
      expect(good.unproven, [AssistantCheck.undelivered]);
      expect(
        {...good.passed, ...good.unproven},
        {
          for (final c in AssistantCheck.values)
            if (!c.isSuggestion) c,
        },
      );
    });

    test('what is listed first is money, then setup, then housekeeping', () {
      final sections = [
        for (final f in reviewAccount(
          const AssistantAccountFacts(
            sees: _everything,
            overdue: AssistantTally(1),
            unsynced: 2,
            expiredQuotes: AssistantTally(1),
            drafts: AssistantTally(1),
            setup: AssistantSetupFacts(hasLogo: false, hasAddress: false),
          ),
        ).findings)
          f.check.section.index,
      ];
      expect(sections, [...sections]..sort());
    });

    test('what is not all here is never passed', () {
      final nothing = reviewAccount(
        const AssistantAccountFacts(
          sees: _everything,
          setup: AssistantSetupFacts(),
        ),
      );
      for (final check in nothing.passed) {
        expect(check.reads, isEmpty, reason: '${check.id} read a list');
      }
      expect(nothing.passed, contains(AssistantCheck.logo));
      expect(nothing.passed, contains(AssistantCheck.unsynced));
      expect(nothing.unproven, contains(AssistantCheck.overdue));

      // Every list it reads, not only its own.
      final some = reviewAccount(
        const AssistantAccountFacts(
          sees: _everything,
          synced: {EntityType.invoice, EntityType.payment},
        ),
      );
      expect(some.unproven, contains(AssistantCheck.overdue));
      expect(some.unproven, contains(AssistantCheck.drafts));
      expect(some.unproven, contains(AssistantCheck.failedPayments));
      expect(some.unproven, contains(AssistantCheck.credits));
      final more = reviewAccount(
        const AssistantAccountFacts(
          sees: _everything,
          synced: {EntityType.invoice, EntityType.payment, EntityType.client},
        ),
      );
      expect(more.passed, contains(AssistantCheck.drafts));
      expect(more.passed, contains(AssistantCheck.failedPayments));
      expect(more.unproven, contains(AssistantCheck.credits));
      // An email's fate is never known for good.
      expect(some.unproven, contains(AssistantCheck.undelivered));

      const held = AssistantAccountFacts(
        sees: _everything,
        synced: {EntityType.invoice},
        invoices: 120,
      );
      final coverage = held.coverageOf(AssistantReview.readsOf(held))!;
      expect((coverage.checked, coverage.complete), (120, false));
    });

    test(
      'a Sync that leaves a client\'s records out proves nothing of them',
      () {
        AssistantReview of({
          bool deletedOwe = false,
          bool archivedOwe = false,
          bool archived = false,
          Set<EntityType> synced = _everything,
        }) => reviewAccount(
          AssistantAccountFacts(
            sees: _everything,
            synced: synced,
            deletedClientsOwe: deletedOwe,
            archivedClientsOwe: archivedOwe,
            archivedClients: archived,
          ),
        );
        expect(of().unproven, [AssistantCheck.undelivered]);
        expect(of().gap, isNull);

        final deleted = of(deletedOwe: true);
        expect(deleted.unproven, [
          AssistantCheck.undelivered,
          AssistantCheck.deletedClients,
        ]);
        expect(deleted.gap, AssistantGap.owing);

        // No balance tells of these: any archived client may have one.
        const noBalance = {
          AssistantCheck.drafts,
          AssistantCheck.expenses,
          AssistantCheck.expiringQuotes,
          AssistantCheck.pausedRecurring,
          AssistantCheck.endingRecurring,
          AssistantCheck.expiredQuotes,
        };
        final archived = of(archived: true);
        expect(archived.unproven.toSet(), {
          AssistantCheck.undelivered,
          ...noBalance,
        });
        expect(archived.gap, AssistantGap.archived);

        final owing = of(archivedOwe: true, archived: true);
        expect(owing.unproven.toSet(), {
          AssistantCheck.undelivered,
          ...noBalance,
          AssistantCheck.overdue,
          AssistantCheck.failedPayments,
          AssistantCheck.unapplied,
          AssistantCheck.credits,
        });
        expect(owing.gap, AssistantGap.owing);

        // What a Sync could tell comes first.
        expect(
          of(
            archivedOwe: true,
            archived: true,
            synced: _everything.difference({EntityType.task}),
          ).gap,
          AssistantGap.sync,
        );
        // Which clients are archived is known only of all of them.
        expect(
          of(synced: _everything.difference({EntityType.client})).unproven,
          containsAll([
            AssistantCheck.expenses,
            AssistantCheck.pausedRecurring,
            AssistantCheck.endingRecurring,
          ]),
        );
      },
    );

    test('what stopped working is never waved away', () {
      final review = reviewAccount(
        AssistantAccountFacts(
          sees: _everything,
          setup: const AssistantSetupFacts(
            liveGateways: 0,
            bankConnections: 1,
            lostBankConnections: 1,
          ),
          dismissed: {
            AssistantCheck.testPayments.id,
            AssistantCheck.bankConnections.id,
          },
        ),
      );
      expect(
        [for (final f in review.findings) f.check],
        [AssistantCheck.testPayments, AssistantCheck.bankConnections],
      );
      expect(review.notForThem, isEmpty);
    });

    test(
      'what is set up as they like it is not brought up again; money is',
      () {
        final review = reviewAccount(
          AssistantAccountFacts(
            sees: _everything,
            overdue: const AssistantTally(3),
            setup: const AssistantSetupFacts(
              gateways: 0,
              hasLogo: false,
              hasAddress: false,
            ),
            dismissed: {
              AssistantCheck.overdue.id,
              AssistantCheck.logo.id,
              // As a suggestion, which is the same thing.
              AssistantCheck.useOnlinePayments.id,
            },
          ),
        );
        expect(
          [for (final f in review.findings) f.check],
          [AssistantCheck.overdue, AssistantCheck.address],
        );
        expect(
          [for (final f in review.notForThem) f.check],
          [AssistantCheck.onlinePayments, AssistantCheck.logo],
        );
        expect(review.passed, isNot(contains(AssistantCheck.logo)));
      },
    );

    test('nobody is told of what they have no way to', () {
      const everything = AssistantAccountFacts(
        sees: {EntityType.task},
        overdue: AssistantTally(3),
        drafts: AssistantTally(1),
        unapplied: AssistantTally(1),
        uninvoicedTasks: AssistantTally(2),
        clientsWithoutEmail: [(id: 'c1', name: 'Acme', owes: true)],
      );
      expect(checksOf(reviewAccount(everything)), {
        AssistantCheck.tasks,
        AssistantCheck.unsynced,
      });
      expect(
        everything.coverageOf(AssistantReview.readsOf(everything)),
        isNull,
        reason: 'it would count invoices',
      );
      // Who can't set the company up isn't told how it is.
      expect(
        checksOf(
          reviewAccount(const AssistantAccountFacts(sees: _everything)),
        ).where((c) => c.section == AssistantFindingSection.setup),
        isEmpty,
      );
      // "Unpaid invoices of deleted clients" is about both.
      expect(
        checksOf(
          reviewAccount(
            const AssistantAccountFacts(sees: {EntityType.invoice}),
          ),
        ),
        isNot(contains(AssistantCheck.deletedClients)),
      );
    });

    test('taxes and banks are only looked at where there are any', () {
      final plain = checksOf(
        reviewAccount(
          const AssistantAccountFacts(
            sees: _everything,
            setup: AssistantSetupFacts(
              gateways: 0,
              liveGateways: 0,
              hasTaxNumber: false,
            ),
          ),
        ),
      );
      expect(plain, isNot(contains(AssistantCheck.taxNumber)));
      expect(plain, isNot(contains(AssistantCheck.bankConnections)));
      expect(plain, isNot(contains(AssistantCheck.testPayments)));
    });
  });

  group('what could help', () {
    const all = AssistantUsageFacts(
      sees: _everything,
      creates: _everything,
      isAdmin: true,
      billed: 24,
      cancelled: 3,
      manualPayments: 14,
      overdue: 5,
      projects: 2,
      peppolBusinesses: 6,
      billedAlike: (name: 'Acme', ownName: 'Acme', months: 4),
      gateways: 0,
      remindersOn: false,
      canConnectBanks: true,
      canSendEInvoices: true,
      hasQuotes: false,
      hasExpenses: false,
      hasTasks: false,
    );
    List<AssistantCheck> checks(AssistantUsageFacts f) => [
      for (final s in suggestFeatures(f)) s.check,
    ];
    AssistantUsageFacts but(
      Set<AssistantCheck> dismissed, {
      bool admin = true,
      Set<EntityType> creates = _everything,
      Set<EntityType> sees = _everything,
      bool? hasQuotes = false,
      bool? hasExpenses = false,
      bool? hasTasks = false,
      bool hasBankAccounts = false,
      int billed = 24,
    }) => AssistantUsageFacts(
      sees: sees,
      creates: creates,
      isAdmin: admin,
      billed: billed,
      cancelled: all.cancelled,
      manualPayments: all.manualPayments,
      overdue: all.overdue,
      projects: all.projects,
      peppolBusinesses: all.peppolBusinesses,
      billedAlike: all.billedAlike,
      gateways: all.gateways,
      remindersOn: all.remindersOn,
      canConnectBanks: all.canConnectBanks,
      canSendEInvoices: all.canSendEInvoices,
      hasQuotes: hasQuotes,
      hasExpenses: hasExpenses,
      hasTasks: hasTasks,
      hasBankAccounts: hasBankAccounts,
      dismissed: {for (final c in dismissed) c.id},
    );

    test('three at most, the most useful first; the next where one was not '
        'for them', () {
      expect(checks(all), [
        AssistantCheck.useOnlinePayments,
        AssistantCheck.useReminders,
        AssistantCheck.useRecurring,
      ]);
      expect(
        checks(
          but({AssistantCheck.useOnlinePayments, AssistantCheck.useRecurring}),
        ),
        [
          AssistantCheck.useReminders,
          AssistantCheck.useBankFeeds,
          AssistantCheck.useEInvoicing,
        ],
      );
      expect(
        checks(
          but({
            for (final c in AssistantCheck.values)
              if (c.isSuggestion) c,
          }),
        ),
        isEmpty,
      );
    });

    test('each with its evidence', () {
      final found = {for (final s in suggestFeatures(all)) s.check: s};
      expect(found[AssistantCheck.useOnlinePayments]!.count, 24);
      expect(found[AssistantCheck.useReminders]!.count, 5);
      expect(found[AssistantCheck.useRecurring]!.name, 'Acme');
      expect(found[AssistantCheck.useRecurring]!.count, 4);
      expect(checks(const AssistantUsageFacts(sees: _everything)), isEmpty);
    });

    test('nothing that is used, may be, is turned off, or isn\'t theirs to '
        'set up', () {
      const firstFive = {
        AssistantCheck.useOnlinePayments,
        AssistantCheck.useReminders,
        AssistantCheck.useRecurring,
        AssistantCheck.useBankFeeds,
        AssistantCheck.useEInvoicing,
      };
      expect(checks(but(firstFive)), [
        AssistantCheck.useExpenses,
        AssistantCheck.useTasks,
        AssistantCheck.useQuotes,
      ]);
      // Used; not known.
      expect(
        checks(
          but(firstFive, hasExpenses: true, hasTasks: null, hasQuotes: null),
        ),
        isEmpty,
      );
      // Turned off, or not allowed: they can't create one.
      expect(checks(but(firstFive, creates: {EntityType.quote})), [
        AssistantCheck.useQuotes,
      ]);
      // Not the company's admin.
      expect(checks(but(const {}, admin: false)), [
        AssistantCheck.useRecurring,
        AssistantCheck.useExpenses,
        AssistantCheck.useTasks,
      ]);
      // Banks connected already; transactions turned off.
      expect(
        checks(but(const {}, hasBankAccounts: true)),
        isNot(contains(AssistantCheck.useBankFeeds)),
      );
      // Nothing about invoices to someone who has none to look at.
      expect(
        checks(but(const {}, sees: {EntityType.project, EntityType.expense})),
        isNot(contains(AssistantCheck.useReminders)),
      );
      // A handful of invoices is no habit.
      expect(
        checks(but(const {}, billed: 3)),
        isNot(contains(AssistantCheck.useOnlinePayments)),
      );
    });
  });

  group('what the model reads', () {
    Map<String, dynamic> read(AssistantFindingsAnswer answer) =>
        jsonDecode(
              AssistantResultProjector(
                clientLookup: (_) => null,
              ).projectAnswer(answer).modelJson,
            )
            as Map<String, dynamic>;

    test('which, how many and how much by currency; never whose, or where', () {
      final json = read(
        AssistantFindingsAnswer(
          companyId: 'co1',
          findings: [
            AssistantFinding(
              AssistantCheck.overdue,
              tally: AssistantTally(
                3,
                amounts: {
                  '': Decimal.parse('9840.50'),
                  '3': Decimal.fromInt(200),
                },
                onlyId: 'Wpmbk5ezJn',
              ),
            ),
            const AssistantFinding(
              AssistantCheck.clientEmails,
              tally: AssistantTally(2),
              name: 'Jane Doe',
              others: 1,
              ids: {'VolejRejNm'},
            ),
            const AssistantFinding(AssistantCheck.logo),
          ],
          fixes: const {
            AssistantCheck.logo: AssistantOpenFix(
              'add',
              AssistantLink(
                title: 'Logo',
                route: '/settings/company_details/logo',
              ),
            ),
          },
          passed: const [AssistantCheck.unsynced, AssistantCheck.address],
        ),
      );
      expect(json['rows'], [
        {
          'section': 'money',
          'finding': 'overdue_invoices',
          'count': 3,
          'amounts': "9840.5 in the company's currency; 200 in currency_id 3",
        },
        {
          'section': 'housekeeping',
          'finding': 'clients_without_email',
          'count': 2,
        },
        {'section': 'setup', 'finding': 'logo'},
      ]);
      final meta = json['meta'] as Map;
      expect(meta['checks_passed'], 2);
      expect(meta['shown_by_app'], isTrue);
      expect(meta['note'], contains('one calm sentence'));
      final all = jsonEncode(json);
      for (final leak in ['Jane', 'Wpmbk', 'Volej', '/settings']) {
        expect(all, isNot(contains(leak)));
      }
    });

    test('a device that may not hold everything is never all clear', () {
      final json = read(
        AssistantFindingsAnswer(
          companyId: 'co1',
          findings: const [],
          passed: const [AssistantCheck.logo],
          unproven: const [AssistantCheck.overdue, AssistantCheck.drafts],
          coverage: const AssistantCoverage(checked: 120, complete: false),
        ),
      );
      final meta = json['meta'] as Map;
      expect(meta['complete'], isFalse);
      expect(meta['checks_not_proven'], 2);
      expect(meta['note'], contains('never call them passed'));
      expect(meta['note'], contains('120 invoices on this device'));
    });

    test('a Sync that wouldn\'t help is never suggested', () {
      String note(AssistantGap gap) =>
          (read(
                    AssistantFindingsAnswer(
                      companyId: 'co1',
                      findings: const [],
                      unproven: const [AssistantCheck.drafts],
                      gap: gap,
                    ),
                  )['meta']
                  as Map)['note']
              as String;
      for (final gap in [AssistantGap.owing, AssistantGap.archived]) {
        expect(note(gap), contains('a Sync does not change that'));
        expect(note(gap), contains('never call them passed'));
      }
      expect(note(AssistantGap.sync), isNot(contains('does not change')));
    });

    test('nothing on a device that may not hold everything isn\'t praised', () {
      final note =
          (read(
                AssistantFindingsAnswer(
                  companyId: 'co1',
                  findings: const [],
                  suggestions: true,
                  coverage: const AssistantCoverage(
                    checked: 0,
                    complete: false,
                  ),
                ),
              )['meta']
              as Map)['note'];
      expect(note, isNot(contains('warmly')));
      expect(note, isNot(contains('too little')));
    });

    test('what nothing ever proves doesn\'t keep all from being well', () {
      final note =
          (read(
                AssistantFindingsAnswer(
                  companyId: 'co1',
                  findings: const [],
                  unproven: const [AssistantCheck.undelivered],
                ),
              )['meta']
              as Map)['note'];
      expect(note, contains('warmly'));
      expect(note, contains('never call them passed'));
      expect(note, isNot(contains('all clear')));
    });

    test('a new account isn\'t said to be well used', () {
      final note =
          (read(
                AssistantFindingsAnswer(
                  companyId: 'co1',
                  findings: const [],
                  suggestions: true,
                  isNew: true,
                ),
              )['meta']
              as Map)['note'];
      expect(note, contains('too little'));
    });

    test('nothing to say is said warmly', () {
      expect(
        (read(
              AssistantFindingsAnswer(companyId: 'co1', findings: const []),
            )['meta']
            as Map)['note'],
        contains('warmly'),
      );
    });
  });
}
