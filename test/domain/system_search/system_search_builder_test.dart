import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/system_search/system_search_builder.dart';
import 'package:admin/domain/system_search/system_search_item.dart';

/// What goes into the device's search (docs/system-search.md § What goes in).
void main() {
  String tr(String key, [Map<String, String>? params]) {
    const words = {
      'client': 'Client',
      'vendor': 'Vendor',
      'invoice': 'Invoice',
      'quote': 'Quote',
      'credit': 'Credit',
      'purchase_order': 'Purchase Order',
      'project': 'Project',
      'archived': 'Archived',
      'spotlight_draft_invoice': 'Draft invoice for :client',
      'spotlight_draft_quote': 'Draft quote for :client',
      'spotlight_draft_credit': 'Draft credit for :client',
      'spotlight_draft_purchase_order': 'Draft purchase order for :vendor',
    };
    var out = words[key] ?? key;
    params?.forEach((k, v) => out = out.replaceAll(':$k', v));
    return out;
  }

  String? link(SystemSearchKind kind, String companyId, String id) =>
      'invoiceninja://app/${kind.word}s/$id?company=$companyId';

  List<SystemSearchItem> build(
    List<SystemSearchRow> rows, {
    Map<String, String> companies = const {'co1': 'Acme Ltd'},
    int deviceCap = kSystemSearchDeviceCap,
  }) => buildSystemSearchItems(
    rows: rows,
    companyNames: companies,
    tr: tr,
    formatDate: (companyId, iso) => 'D($iso)',
    linkFor: link,
    deviceCap: deviceCap,
  );

  SystemSearchItem one(SystemSearchRow row, {Map<String, String>? companies}) {
    final items = build([row], companies: companies ?? const {'co1': 'Acme'});
    expect(items, hasLength(1));
    return items.single;
  }

  group('titles and lines', () {
    test('a client: its display name, the type word, its number', () {
      final item = one(
        const SystemSearchRow(
          kind: SystemSearchKind.client,
          companyId: 'co1',
          id: 'c1',
          name: 'Acme Corporation',
          displayName: 'Acme Corp',
          number: '0042',
          updatedAt: 100,
        ),
      );
      expect(item.title, 'Acme Corp');
      expect(item.description, 'Client');
      expect(item.keywords, ['0042']);
      expect(item.id, 'invoiceninja://app/clients/c1?company=co1');
      expect(item.domain, 'co1.client');
      expect(item.updatedAt, 100);
    });

    test('an invoice: number in the title; client, date and keywords', () {
      final item = one(
        const SystemSearchRow(
          kind: SystemSearchKind.invoice,
          companyId: 'co1',
          id: 'i1',
          number: 'INV-0142',
          partyDisplayName: 'Acme Corp',
          date: '2026-12-01',
          poNumber: 'PO-77',
        ),
      );
      expect(item.title, 'Invoice INV-0142');
      expect(item.description, 'Acme Corp · D(2026-12-01)');
      expect(item.keywords, ['INV-0142', '0142', 'PO-77']);
    });

    test('a purchase order names its vendor; a project its client', () {
      final po = one(
        const SystemSearchRow(
          kind: SystemSearchKind.purchaseOrder,
          companyId: 'co1',
          id: 'p1',
          number: '9',
          partyName: 'Steel Inc',
        ),
      );
      expect(po.title, 'Purchase Order 9');
      expect(po.description, 'Steel Inc');
      expect(po.domain, 'co1.purchase_order');
      final project = one(
        const SystemSearchRow(
          kind: SystemSearchKind.project,
          companyId: 'co1',
          id: 'pr1',
          name: 'Website',
          number: 'P-1',
          partyName: 'Acme Corp',
        ),
      );
      expect(project.title, 'Website');
      expect(project.description, 'Project · Acme Corp');
      expect(project.keywords, ['P-1']);
    });

    test('the company is named only with two or more, before the date', () {
      const row = SystemSearchRow(
        kind: SystemSearchKind.quote,
        companyId: 'co1',
        id: 'q1',
        number: '7',
        partyName: 'Acme Corp',
        date: '2026-12-01',
      );
      expect(one(row).description, 'Acme Corp · D(2026-12-01)');
      expect(
        one(row, companies: {'co1': 'North', 'co2': 'South'}).description,
        'Acme Corp · North · D(2026-12-01)',
      );
    });

    test('a draft with no number is told apart by its client', () {
      expect(
        one(
          const SystemSearchRow(
            kind: SystemSearchKind.invoice,
            companyId: 'co1',
            id: 'i1',
            partyName: 'Acme Corp',
          ),
        ).title,
        'Draft invoice for Acme Corp',
      );
      expect(
        one(
          const SystemSearchRow(
            kind: SystemSearchKind.purchaseOrder,
            companyId: 'co1',
            id: 'p1',
            partyName: 'Steel Inc',
          ),
        ).title,
        'Draft purchase order for Steel Inc',
      );
      // Nothing to find it by: left out.
      expect(
        build(const [
          SystemSearchRow(
            kind: SystemSearchKind.credit,
            companyId: 'co1',
            id: 'x',
          ),
        ]),
        isEmpty,
      );
    });

    test('an archived record says so in its title', () {
      expect(
        one(
          const SystemSearchRow(
            kind: SystemSearchKind.client,
            companyId: 'co1',
            id: 'c1',
            name: 'Acme',
            archived: true,
          ),
        ).title,
        'Acme (Archived)',
      );
    });
  });

  group('what never goes in', () {
    test('a name that looks like an email is replaced, else skipped', () {
      expect(
        one(
          const SystemSearchRow(
            kind: SystemSearchKind.client,
            companyId: 'co1',
            id: 'c1',
            displayName: 'jane@example.com',
            name: 'Jane Ltd',
          ),
        ).title,
        'Jane Ltd',
      );
      expect(
        one(
          const SystemSearchRow(
            kind: SystemSearchKind.client,
            companyId: 'co1',
            id: 'c1',
            displayName: 'jane@example.com',
            number: '0042',
          ),
        ).title,
        '0042',
      );
      expect(
        build(const [
          SystemSearchRow(
            kind: SystemSearchKind.vendor,
            companyId: 'co1',
            id: 'v1',
            displayName: 'bob@example.com',
            name: 'bob@example.com',
          ),
        ]),
        isEmpty,
      );
      // On a billing line too: the client's name or number, never its email.
      final invoice = one(
        const SystemSearchRow(
          kind: SystemSearchKind.invoice,
          companyId: 'co1',
          id: 'i1',
          number: '1',
          partyDisplayName: 'jane@example.com',
          partyNumber: 'C-9',
        ),
      );
      expect(invoice.description, 'C-9');
      final noParty = one(
        const SystemSearchRow(
          kind: SystemSearchKind.invoice,
          companyId: 'co1',
          id: 'i2',
          number: '2',
          partyDisplayName: 'jane@example.com',
        ),
      );
      expect(noParty.description, isNot(contains('@')));
      expect(noParty.keywords, isNot(contains(contains('@'))));
    });

    test('a name holding an email is no name, for a project too', () {
      expect(
        one(
          const SystemSearchRow(
            kind: SystemSearchKind.client,
            companyId: 'co1',
            id: 'c1',
            displayName: 'Jane <jane@example.com>',
            name: 'Jane Ltd',
          ),
        ).title,
        'Jane Ltd',
      );
      expect(
        one(
          const SystemSearchRow(
            kind: SystemSearchKind.project,
            companyId: 'co1',
            id: 'p1',
            name: 'Site for bob@example.com',
            number: 'P-7',
          ),
        ).title,
        'P-7',
      );
    });

    test('deleted records, tmp_ records and other companies', () {
      expect(
        build(const [
          SystemSearchRow(
            kind: SystemSearchKind.client,
            companyId: 'co1',
            id: 'c1',
            name: 'Gone',
            deleted: true,
          ),
          SystemSearchRow(
            kind: SystemSearchKind.client,
            companyId: 'co1',
            id: 'tmp_abc',
            name: 'Offline',
          ),
          SystemSearchRow(
            kind: SystemSearchKind.client,
            companyId: 'co9',
            id: 'c2',
            name: 'Not in the session',
          ),
        ]),
        isEmpty,
      );
    });

    test('a record with no link is skipped', () {
      expect(
        buildSystemSearchItems(
          rows: const [
            SystemSearchRow(
              kind: SystemSearchKind.client,
              companyId: 'co1',
              id: 'c1',
              name: 'Acme',
            ),
          ],
          companyNames: const {'co1': 'A'},
          tr: tr,
          formatDate: (_, iso) => iso,
          linkFor: (_, _, _) => null,
        ),
        isEmpty,
      );
    });
  });

  group('caps', () {
    test('each company keeps its newest per type, the device its newest', () {
      final rows = [
        for (var i = 0; i < SystemSearchKind.project.capPerCompany + 5; i++)
          SystemSearchRow(
            kind: SystemSearchKind.project,
            companyId: 'co1',
            id: 'p$i',
            name: 'P$i',
            updatedAt: i,
          ),
      ];
      final items = build(rows);
      expect(items, hasLength(SystemSearchKind.project.capPerCompany));
      expect(items.first.title, 'P${rows.length - 1}');
      expect(items.map((i) => i.title), isNot(contains('P0')));

      final capped = build(rows, deviceCap: 3);
      expect(capped.map((i) => i.updatedAt), [
        rows.length - 1,
        rows.length - 2,
        rows.length - 3,
      ]);
    });
  });

  group('the hash', () {
    SystemSearchItem item({
      String id = 'invoiceninja://app/clients/c1?company=co1',
      String title = 'Acme',
      String description = 'Client',
      List<String> keywords = const ['1'],
      int updatedAt = 1,
      SystemSearchKind kind = SystemSearchKind.client,
    }) => SystemSearchItem(
      id: id,
      kind: kind,
      companyId: 'co1',
      title: title,
      description: description,
      keywords: keywords,
      updatedAt: updatedAt,
    );

    test('covers every field written, keyed with the salt', () {
      final base = item().hashWith('salt');
      expect(item().hashWith('salt'), base);
      expect(item().hashWith('other salt'), isNot(base));
      for (final changed in [
        item(id: 'invoiceninja://app/clients/c2?company=co1'),
        item(title: 'Acme Corp'),
        item(description: 'Client · North'),
        item(keywords: const ['2']),
        item(updatedAt: 2),
        item(kind: SystemSearchKind.vendor),
      ]) {
        expect(changed.hashWith('salt'), isNot(base));
      }
    });

    test('the channel carries the fields and nothing else', () {
      expect(item().toChannel('salt').keys.toSet(), {
        'id',
        'domain',
        'title',
        'description',
        'keywords',
        'updated',
        'hash',
      });
    });
  });

  group('diff', () {
    final now = DateTime.utc(2026, 12, 21, 12);
    int secs(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;
    SystemSearchItem item(String id, {String title = 'A'}) => SystemSearchItem(
      id: id,
      kind: SystemSearchKind.client,
      companyId: 'co1',
      title: title,
      description: 'Client',
      keywords: const [],
      updatedAt: 1,
    );

    test('puts what is new or changed, deletes what is gone', () {
      final same = item('a');
      final changed = item('b', title: 'New');
      final diff = diffSystemSearch(
        items: [same, changed, item('c')],
        ledger: {
          'a': SystemSearchLedgerEntry(
            hash: same.hashWith('s'),
            indexedAt: secs(now),
          ),
          'b': SystemSearchLedgerEntry(hash: 'old', indexedAt: secs(now)),
          'gone': SystemSearchLedgerEntry(hash: 'x', indexedAt: secs(now)),
        },
        now: now,
        salt: 's',
      );
      expect(diff.puts.map((i) => i.id), ['b', 'c']);
      expect(diff.deletes, ['gone']);
    });

    test('rewrites an unchanged item a week old, before it expires', () {
      final a = item('a');
      final diff = diffSystemSearch(
        items: [a],
        ledger: {
          'a': SystemSearchLedgerEntry(
            hash: a.hashWith('s'),
            indexedAt: secs(now.subtract(const Duration(days: 8))),
          ),
        },
        now: now,
        salt: 's',
      );
      expect(diff.puts.map((i) => i.id), ['a']);
    });

    test('nothing to do is empty', () {
      final a = item('a');
      expect(
        diffSystemSearch(
          items: [a],
          ledger: {
            'a': SystemSearchLedgerEntry(
              hash: a.hashWith('s'),
              indexedAt: secs(now),
            ),
          },
          now: now,
          salt: 's',
        ).isEmpty,
        isTrue,
      );
    });
  });

  test('numberDigits and looksLikeEmail', () {
    expect(numberDigits('INV-0142'), '0142');
    expect(numberDigits('0142'), isNull);
    expect(numberDigits('ABC'), isNull);
    expect(looksLikeEmail(' jane@example.com '), isTrue);
    expect(looksLikeEmail('Jane @ Home'), isFalse);
    expect(looksLikeEmail('Acme <billing@acme.co>'), isTrue);
    expect(looksLikeEmail('jane@example.com (billing)'), isTrue);
  });
}
