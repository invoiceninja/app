import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';

/// `ClientDao.contactEmailsAtDomains`: the clients a meeting's attendees may
/// point at (docs/device-meetings.md), read on the device.
void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  Future<void> client(
    String id,
    String company,
    List<String> emails, {
    bool archived = false,
    bool deleted = false,
  }) => db.clientDao.upsert(
    ClientsCompanion.insert(
      id: id,
      companyId: company,
      name: id,
      number: '',
      email: '',
      displayName: id,
      balance: '0',
      updatedAt: 1,
      archivedAt: Value(archived ? 1 : null),
      isDeleted: Value(deleted),
      payload: jsonEncode({
        'id': id,
        'contacts': [
          for (final e in emails) {'email': e},
        ],
      }),
    ),
  );

  test('only the company\'s active clients with a contact at the domains, '
      'their emails lowercased', () async {
    await client('acme', 'co1', ['Jo@Acme.com', 'ops@acme.com']);
    await client('globex', 'co1', ['ceo@globex.io']);
    await client('other-co', 'co2', ['x@acme.com']);
    await client('archived', 'co1', ['y@acme.com'], archived: true);
    await client('deleted', 'co1', ['z@acme.com'], deleted: true);
    final found = await db.clientDao.contactEmailsAtDomains(
      companyId: 'co1',
      domains: ['acme.com'],
    );
    expect(found, {
      'acme': ['jo@acme.com', 'ops@acme.com'],
    });
    expect(
      await db.clientDao.contactEmailsAtDomains(
        companyId: 'co1',
        domains: const [],
      ),
      isEmpty,
    );
  });

  test('a domain\'s LIKE wildcards match only themselves', () async {
    await client('acme', 'co1', ['jo@acmexcom.net']);
    expect(
      await db.clientDao.contactEmailsAtDomains(
        companyId: 'co1',
        domains: ['acme_com.net'],
      ),
      isEmpty,
    );
  });
}
