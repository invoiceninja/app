import 'dart:typed_data';

import 'package:decimal/decimal.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/document.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/expenses/duplicate_expenses.dart';
import 'package:admin/domain/expenses/expense_split.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart';

void main() {
  final d = Decimal.parse;
  Expense exp(
    String id, {
    String vendor = 'v1',
    String amount = '14.23',
    Date? date = const Date(2026, 12, 12),
    String currency = '',
    bool deleted = false,
    List<Document> docs = const [],
    String tax = '0',
    bool inclusive = false,
  }) => emptyExpense().copyWith(
    id: id,
    vendorId: vendor,
    amount: d(amount),
    date: date,
    currencyId: currency,
    isDeleted: deleted,
    documents: docs,
    taxAmount1: d(tax),
    usesInclusiveTaxes: inclusive,
    calculateTaxByAmount: true,
    createdAt: DateTime(2026, 12, date?.day ?? 1),
  );

  final draft = exp('', date: const Date(2026, 12, 14));

  List<String> ids(List<DuplicateMatch> m) => [for (final x in m) x.expense.id];

  test('same vendor, amount and currency within three days match', () {
    final m = findDuplicateExpenses(
      candidate: draft,
      companyCurrencyId: '1',
      others: [
        exp('a'), // 2 days
        exp('b', date: const Date(2026, 12, 10)), // 4 days: too far
        exp('c', vendor: 'v2'),
        exp('d', amount: '14.24'),
        exp('e', currency: '2'),
        exp('f', deleted: true),
      ],
    );
    expect(ids(m), ['a']);
    expect(m.single.reason, DuplicateReason.sameDetails);
    expect(m.single.daysApart, 2);
  });

  group('parts of one split receipt', () {
    Expense part(String id, String notes) =>
        exp(id).copyWith(privateNotes: notes);
    bool parts(String a, String b) =>
        arePartsOfOneReceipt(part('a', a), part('b', b));

    test('are never flagged against each other, by details or by file', () {
      const line = 'of 2 of a receipt for \$28.46';
      const file = DuplicateFileProbe(name: 'r.jpg', size: 9, fingerprint: 'f');
      List<DuplicateMatch> find(Expense e, Expense other) =>
          findDuplicateExpenses(
            candidate: e,
            others: [other],
            companyCurrencyId: '1',
            files: const [file],
            fingerprintOwners: {'f': other.id},
          );
      final one = part('a', 'Card 1234\nPart 1 $line');
      final two = part('b', 'Card 1234\nPart 2 $line');
      expect(find(two, one), isEmpty);
      // The same part twice is the receipt split twice.
      expect(find(part('c', 'Part 1 $line'), one), hasLength(1));
      // A new expense holding the whole receipt is still told.
      expect(find(exp('d'), one), hasLength(1));
      // The note edited away: the prompt can appear again.
      expect(find(two, part('a', '')), hasLength(1));
    });

    test('are known by their numbers, in any language', () {
      expect(
        parts(
          'Teil 1 von 3 eines Belegs über 127,93 €',
          'Teil 3 von 3 eines Belegs über 127,93 €',
        ),
        isTrue,
      );
      expect(parts(r'$127.93の領収書の2件中1件目', r'$127.93の領収書の2件中2件目'), isTrue);
    });

    test('only the line the split wrote counts, not another like it', () {
      const list =
          '1 x Coffee 12.00\n2 x Coffee 12.00\nPage 1 of 2\nPage 2 of 2';
      expect(parts(list, list), isFalse);
      expect(parts('Dinner 2026-12-15', 'Dinner 2026-12-16'), isFalse);
      expect(parts('Taxi 12/15/2026', 'Taxi 12/16/2026'), isFalse);
      // A note of the user's own under it changes nothing.
      expect(
        parts(
          'Part 1 of 2 of a receipt for \$28.46\nPaid back 5 of 9',
          'Part 2 of 2 of a receipt for \$28.46',
        ),
        isTrue,
      );
    });

    test('are read back in every language and money format', () {
      final files = Directory('assets/i18n').listSync().whereType<File>().where(
        (f) => f.uri.pathSegments.last.startsWith('_app_pending'),
      );
      var read = 0;
      for (final f in files) {
        final note =
            (jsonDecode(f.readAsStringSync()) as Map)['expense_split_note'];
        expect(note, isA<String>(), reason: f.path);
        for (final total in [
          r'$127.93',
          '1.234,56 €',
          '1\u202f234,56 €',
          '1 234,56 kr',
          "CHF 1'234.50",
          '¥1,079',
          '₹1,23,456.00',
        ]) {
          String filled(int part, int count) => (note as String)
              .replaceAll(':amount', total)
              .replaceAll(':part', '$part')
              .replaceAll(':count', '$count');
          final got = SplitPartNote.of(part('a', filled(2, 13)));
          expect(got?.part, 2, reason: '${f.path}: ${filled(2, 13)}');
          expect(got?.count, 13, reason: '${f.path}: ${filled(2, 13)}');
          expect(parts(filled(1, 2), filled(2, 2)), isTrue, reason: f.path);
          read++;
        }
      }
      expect(read, 45 * 7);
    });

    test('other notes that differ by a number are not parts', () {
      expect(parts('Receipt #4471', 'Receipt #4472'), isFalse);
      expect(parts('Parking, Dec 1', 'Parking, Dec 2'), isFalse);
      expect(
        parts('Part 1 of 2 for \$10.00', 'Part 2 of 2 for \$11.00'),
        isFalse,
      );
      expect(parts('Part 1 of 2', 'Part 3 of 2'), isFalse);
      expect(parts('', ''), isFalse);
    });
  });

  test('a missing currency is the company currency on either side', () {
    final m = findDuplicateExpenses(
      candidate: draft,
      companyCurrencyId: '1',
      others: [exp('a', currency: '1')],
    );
    expect(ids(m), ['a']);
  });

  test('the total matches a saved net amount plus its tax', () {
    // The read fills 14.23 inclusive; the saved one holds 13.10 + 1.13.
    final m = findDuplicateExpenses(
      candidate: draft.copyWith(usesInclusiveTaxes: true),
      companyCurrencyId: '1',
      others: [exp('a', amount: '13.10', tax: '1.13')],
    );
    expect(ids(m), ['a']);
  });

  test('nothing matches on details until vendor, amount and date are '
      'all set', () {
    for (final c in [
      draft.copyWith(vendorId: ''),
      draft.copyWith(amount: Decimal.zero),
      draft.copyWith(date: null),
    ]) {
      expect(
        findDuplicateExpenses(
          candidate: c,
          companyCurrencyId: '1',
          others: [exp('a', vendor: c.vendorId)],
        ),
        isEmpty,
      );
    }
  });

  test('the expense itself and dismissed ones are skipped', () {
    final saved = exp('a');
    expect(
      findDuplicateExpenses(
        candidate: saved,
        companyCurrencyId: '1',
        others: [saved, exp('b'), exp('c')],
        dismissed: {'c'},
      ).map((m) => m.expense.id),
      ['b'],
    );
  });

  group('the same file', () {
    const doc = Document(id: 'doc', name: 'IMG_4471.jpg', size: 1834);
    test('by a fingerprint this device recorded, whatever the details', () {
      final m = findDuplicateExpenses(
        candidate: emptyExpense(),
        companyCurrencyId: '1',
        files: const [
          DuplicateFileProbe(name: 'x.jpg', size: 9, fingerprint: 'abc'),
        ],
        fingerprintOwners: const {'abc': 'a'},
        others: [exp('a', vendor: 'other', amount: '99')],
      );
      expect(ids(m), ['a']);
      expect(m.single.reason, DuplicateReason.sameFile);
    });

    test('by the same name and size on a stored document', () {
      final m = findDuplicateExpenses(
        candidate: emptyExpense(),
        companyCurrencyId: '1',
        files: const [DuplicateFileProbe(name: 'IMG_4471.jpg', size: 1834)],
        others: [
          exp('a', docs: const [doc]),
          exp('b', docs: const [Document(name: 'IMG_4471.jpg', size: 1835)]),
        ],
      );
      expect(ids(m), ['a']);
    });

    test('a zero size proves nothing', () {
      expect(
        findDuplicateExpenses(
          candidate: emptyExpense(),
          companyCurrencyId: '1',
          files: const [DuplicateFileProbe(name: 'a.pdf', size: 0)],
          others: [
            exp('a', docs: const [Document(name: 'a.pdf')]),
          ],
        ),
        isEmpty,
      );
    });
  });

  test('a file match comes first, then the nearest date, then the newest; '
      'at most three', () {
    final m = findDuplicateExpenses(
      candidate: draft,
      companyCurrencyId: '1',
      files: const [
        DuplicateFileProbe(name: 'r.jpg', size: 1, fingerprint: 'fp'),
      ],
      fingerprintOwners: const {'fp': 'far'},
      others: [
        exp('three', date: const Date(2026, 12, 11)),
        exp('one-later', date: const Date(2026, 12, 15)),
        exp('one-earlier', date: const Date(2026, 12, 13)),
        exp('far', vendor: 'x', date: const Date(2026, 1, 1)),
      ],
    );
    expect(ids(m), ['far', 'one-later', 'one-earlier']);
  });

  test('a fingerprint is the SHA-256 of the bytes', () {
    expect(
      receiptFingerprint(Uint8List.fromList('abc'.codeUnits)),
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    );
  });

  group('what the device remembers', () {
    test('fingerprints are kept per company, newest last, and move to a '
        'new owner', () {
      var j = recordReceiptFingerprints('', 'co', ['a', 'b'], 'tmp_1');
      j = recordReceiptFingerprints(j, 'other', ['a'], 'x');
      j = recordReceiptFingerprints(j, 'co', ['a'], 'e2');
      expect(receiptFingerprintOwners(j, 'co'), {'b': 'tmp_1', 'a': 'e2'});
      expect(receiptFingerprintOwners(j, 'other'), {'a': 'x'});
      j = remapReceiptFingerprintOwner(j, 'co', 'tmp_1', 'e1');
      expect(receiptFingerprintOwners(j, 'co'), {'b': 'e1', 'a': 'e2'});
    });

    test('the oldest go past the cap', () {
      var j = '';
      for (var i = 0; i < kDuplicateMemoryCap + 2; i++) {
        j = recordReceiptFingerprints(j, 'co', ['f$i'], 'e');
      }
      final owners = receiptFingerprintOwners(j, 'co');
      expect(owners.length, kDuplicateMemoryCap);
      expect(owners.containsKey('f0'), isFalse);
      expect(owners.containsKey('f${kDuplicateMemoryCap + 1}'), isTrue);
    });

    test('kept-both pairs read from either side', () {
      var j = recordKeptBoth('', 'co', 'b', 'a');
      j = recordKeptBoth(j, 'co', 'a', 'b');
      j = recordKeptBoth(j, 'co', 'c', 'a');
      expect(keptBothWith(j, 'co', 'a'), {'b', 'c'});
      expect(keptBothWith(j, 'co', 'b'), {'a'});
      expect(keptBothWith(j, 'other', 'a'), isEmpty);
    });

    test('an unreadable store reads as empty', () {
      expect(receiptFingerprintOwners('not json', 'co'), isEmpty);
      expect(receiptFingerprintOwners('{"co":[1,["x"],["f","e"]]}', 'co'), {
        'f': 'e',
      });
      expect(keptBothWith('[]', 'co', 'a'), isEmpty);
    });
  });

  group('saved expenses', () {
    const mailBody = Document(id: 'm', name: 'E-Mail.html', size: 900);
    const receipt = Document(id: 'r', name: 'Invoice_88412.pdf', size: 4200);
    final older = exp(
      'e425',
      docs: const [receipt],
    ).copyWith(createdAt: DateTime.utc(2026, 12, 12));
    final newer = exp(
      'e431',
      date: const Date(2026, 12, 14),
      docs: const [receipt, mailBody],
    ).copyWith(createdAt: DateTime.utc(2026, 12, 14));

    test('the newer one is flagged, never the older', () {
      final others = [older, newer];
      final m = olderDuplicateOf(
        e: newer,
        others: others,
        companyCurrencyId: '1',
      );
      expect(m?.expense.id, 'e425');
      expect(m?.reason, DuplicateReason.sameFile);
      expect(
        olderDuplicateOf(e: older, others: others, companyCurrencyId: '1'),
        isNull,
      );
    });

    test('a pair kept is not flagged again', () {
      expect(
        olderDuplicateOf(
          e: newer,
          others: [older],
          companyCurrencyId: '1',
          dismissed: keptBothWith(
            recordKeptBoth('', 'co', 'e425', 'e431'),
            'co',
            'e431',
          ),
        ),
        isNull,
      );
    });

    test('an unsynced record is the newest; a tie goes by id', () {
      final local = newer.copyWith(id: 'tmp_1', createdAt: DateTime.utc(2020));
      expect(isOlderExpense(older, local), isTrue);
      expect(isOlderExpense(local, older), isFalse);
      final twin = older.copyWith(id: 'e426');
      expect(isOlderExpense(older, twin), isTrue);
      expect(isOlderExpense(twin, older), isFalse);
    });

    test('the mailbox email body is never a match, nor a receipt', () {
      final a = exp(
        'a',
        vendor: 'x',
        docs: const [mailBody],
      ).copyWith(createdAt: DateTime.utc(2026));
      final b = exp(
        'b',
        vendor: 'y',
        docs: const [mailBody],
      ).copyWith(createdAt: DateTime.utc(2027));
      expect(
        olderDuplicateOf(e: b, others: [a], companyCurrencyId: '1'),
        isNull,
      );
      expect(cameInByEmail(b), isTrue);
      expect(cameInByEmail(older), isFalse);
      expect(receiptDocumentsOf(newer).map((x) => x.name), [
        'Invoice_88412.pdf',
      ]);
    });

    test('Move receipt is not offered on an invoiced, bank-linked, unsynced '
        'or receipt-less expense', () {
      expect(moveReceiptOffered(newer, older), isTrue);
      expect(
        moveReceiptOffered(newer.copyWith(invoiceId: 'i1'), older),
        isFalse,
      );
      expect(
        moveReceiptOffered(newer.copyWith(transactionId: 't1'), older),
        isFalse,
      );
      expect(moveReceiptOffered(newer.copyWith(id: 'tmp_x'), older), isFalse);
      // A queued bank link names it: its delete would go before the link.
      expect(moveReceiptOffered(newer, older, claimedIds: {newer.id}), isFalse);
      expect(moveReceiptOffered(newer, older, claimedIds: {older.id}), isTrue);
      expect(
        moveReceiptOffered(newer.copyWith(documents: const [mailBody]), older),
        isFalse,
      );
    });

    test('Move adds only the receipts the other does not hold by name and '
        'size, never the email body', () {
      const notes = Document(id: 'n', name: 'notes.pdf', size: 10);
      const resized = Document(id: 'x', name: 'Invoice_88412.pdf', size: 99);
      const unsized = Document(id: 'u', name: 'scan.jpg');
      final from = newer.copyWith(
        documents: const [receipt, mailBody, notes, resized, unsized],
      );
      expect(
        [for (final d in receiptsToMove(from, older)) d.id],
        ['n', 'x', 'u'],
      );
      expect(receiptsToMove(newer, older), isEmpty);
    });

    test("a list's rows are checked against an index, with the answers a "
        'check of every row against every candidate gives', () {
      // Vendors, amounts, dates and files mixed so every rule fires.
      final all = <Expense>[
        for (var i = 0; i < 60; i++)
          exp(
            'e$i',
            vendor: i % 7 == 0 ? '' : 'v${i % 4}',
            amount: i % 5 == 0 ? '0' : '${10 + i % 3}.00',
            date: Date(2026, 12, 1 + i % 9),
            docs: [
              if (i % 3 == 0)
                Document(id: 'd$i', name: 'r${i % 4}.pdf', size: 7),
              if (i % 11 == 0) mailBody,
            ],
          ).copyWith(
            createdAt: DateTime.utc(2026, 1, 1).add(Duration(hours: i)),
          ),
      ];
      final kept = recordKeptBoth('', 'co', 'e12', 'e4');
      final index = keptBothIndex(kept, 'co');
      final fast = olderDuplicatesAmong(
        probes: all.where(canHaveDuplicate),
        candidates: all,
        companyCurrencyId: '1',
        dismissedFor: (id) => index[id] ?? const {},
      );
      final slow = {
        for (final e in all.where(canHaveDuplicate))
          if (olderDuplicateOf(
                e: e,
                others: all,
                companyCurrencyId: '1',
                dismissed: keptBothWith(kept, 'co', e.id),
              )
              case final m?)
            e.id: m.expense.id,
      };
      expect(slow, isNotEmpty);
      expect(fast.map((k, v) => MapEntry(k, v.expense.id)), slow);
      expect(index, {
        'e12': {'e4'},
        'e4': {'e12'},
      });
    });
  });
}
