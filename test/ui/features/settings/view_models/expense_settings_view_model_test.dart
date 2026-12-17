import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/repositories/company_repository.dart';
import 'package:admin/data/repositories/user_settings_repository.dart';
import 'package:admin/data/services/companies_api.dart';
import 'package:admin/ui/features/settings/view_models/expense_settings_view_model.dart';

class _UnusedApi implements CompaniesApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// A company stream the test drives, counting company saves.
class _Companies extends CompanyRepository {
  _Companies(AppDatabase db) : super(db: db, api: _UnusedApi());

  final rows = StreamController<Company?>.broadcast();
  final saved = <Company>[];

  @override
  Stream<Company?> watchCompany(String companyId) => rows.stream;

  @override
  Future<void> refresh(String companyId) async {}

  @override
  Future<void> updateCompany({
    required Company draft,
    Map<String, dynamic>? extraOutboxPayload,
  }) async => saved.add(draft);
}

/// Expense Settings holds the user's default markup beside the company: a
/// markup typed must not keep a stale company draft over a newer one.
void main() {
  late AppDatabase db;
  late _Companies companies;
  late ExpenseSettingsViewModel vm;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await db.userSettingsDao.upsert(
      UserSettingsCompanion(
        companyId: const Value('co1'),
        userId: const Value('u1'),
        updatedAt: const Value(0),
        extraJson: Value(jsonEncode(<String, Object?>{})),
        tableColumnsJson: const Value('{}'),
      ),
    );
    companies = _Companies(db);
    vm = ExpenseSettingsViewModel(
      repo: companies,
      companyId: 'co1',
      userSettings: UserSettingsRepository(db: db),
    );
  });
  tearDown(() async {
    vm.dispose();
    await companies.rows.close();
    await db.close();
  });

  Future<void> emit(Company company) async {
    companies.rows.add(company);
    await pumpEventQueue();
  }

  test('a company change while only the markup is typed replaces the company '
      'draft, keeps the markup, and Save sends no company', () async {
    final load = vm.load();
    await emit(const Company(id: 'co1', name: 'Old'));
    await load;
    vm.setMarkupText('10');
    expect(vm.isDirty, isTrue);

    await emit(const Company(id: 'co1', name: 'New'));
    expect(vm.draft?.name, 'New', reason: 'the company itself was not edited');
    expect(vm.markupText, '10');

    expect(await vm.save(), isNotNull);
    expect(companies.saved, isEmpty);
    final settings = await UserSettingsRepository(db: db).getSettings('co1');
    expect(settings?['flutter_expense_billing'], {'markup': '10'});
  });

  test('a company edit is still kept over a refresh, as before', () async {
    final load = vm.load();
    await emit(const Company(id: 'co1', name: 'Old'));
    await load;
    vm.updateCompany((c) => c.copyWith(name: 'Typed'));

    await emit(const Company(id: 'co1', name: 'New'));
    expect(vm.draft?.name, 'Typed');
  });
}
