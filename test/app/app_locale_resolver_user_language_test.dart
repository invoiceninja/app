import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/app_locale_resolver.dart';
import 'package:admin/app/locale_controller.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/value/language.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/statics_repository.dart';

class _FakeAuth implements AuthRepository {
  final session_ = ValueNotifier<AuthSession?>(null);
  @override
  ValueListenable<AuthSession?> get session => session_;
  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeStatics implements StaticsRepository {
  @override
  Future<void> ensureLoaded({bool force = false}) async {}

  @override
  Map<String, Language> get languages => const {
    '1': Language(id: '1', name: 'English', locale: 'en'),
    '3': Language(id: '3', name: 'German', locale: 'de'),
    '4': Language(id: '4', name: 'French', locale: 'fr'),
  };
  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

/// The app's language with no App Language override is the user's own
/// Language (User Details → Details) when set, else the company's — React's
/// order (`App.tsx`). The user's used to be ignored, and the field labelled
/// "Document language", though no document reads it; and the picker called
/// the no-override choice "Match system", though it never followed the device.
void main() {
  late AppDatabase db;
  late _FakeAuth auth;
  late LocaleController override;
  late AppLocaleResolver resolver;

  Future<void> putUser(String languageId) => db.userDao.upsert(
    UsersCompanion.insert(
      id: 'u1',
      companyId: 'co1',
      firstName: 'Ann',
      lastName: 'Lee',
      email: 'ann@example.com',
      phone: '',
      languageId: languageId,
      signature: '',
      payload: '{}',
      updatedAt: 0,
    ),
  );

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 20));

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await db.companiesDao.upsertAll([
      CompaniesCompanion.insert(
        id: 'co1',
        name: 'Acme',
        settings: '{"language_id": "3"}',
        permissions: '',
        accountId: 'acct',
        token: 'tok',
        updatedAt: 1700000000,
        enabledModules: const Value(32767),
      ),
    ]);
    final prefs = DevicePrefsStore(db);
    override = LocaleController(prefs: prefs);
    auth = _FakeAuth();
    resolver = AppLocaleResolver(
      override: override,
      auth: auth,
      statics: _FakeStatics(),
      db: db,
    );
  });

  tearDown(() async {
    resolver.dispose();
    await db.close();
  });

  void signIn() => auth.session_.value = const AuthSession(
    baseUrl: 'https://example.test',
    isHosted: false,
    accountId: 'acct',
    companies: [],
    currentCompanyId: 'co1',
    userId: 'u1',
    plan: 'pro',
  );

  test("the user's own language wins over the company's", () async {
    await putUser('4');
    signIn();
    await settle();
    expect(resolver.value, const Locale('fr'));
    expect(resolver.inherited.value, const Locale('fr'));
  });

  test("a user with no language of their own gets the company's", () async {
    await putUser('');
    signIn();
    await settle();
    expect(resolver.value, const Locale('de'));
  });

  test('saving a language in User Details re-localizes the app', () async {
    await putUser('');
    signIn();
    await settle();
    expect(resolver.value, const Locale('de'));

    await putUser('4');
    await settle();
    expect(resolver.value, const Locale('fr'));
  });

  test('the device override still wins, and inherited still names the '
      'default', () async {
    await putUser('4');
    signIn();
    await override.set(const Locale('de'));
    await settle();
    expect(resolver.value, const Locale('de'));
    expect(resolver.inherited.value, const Locale('fr'));
  });
}
