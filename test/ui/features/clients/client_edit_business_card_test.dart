import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/contact.dart';
import 'package:admin/data/repositories/client_repository.dart';
import 'package:admin/data/services/clients_api.dart';
import 'package:admin/domain/clients/business_card_parser.dart';
import 'package:admin/ui/features/clients/view_models/client_edit_view_model.dart';
import 'package:admin/ui/features/clients/widgets/edit/business_card_strip.dart';

import '../../../_localization_helper.dart';

class _NoopApi implements ClientsApi {
  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw StateError('Unexpected API call: ${invocation.memberName}');
}

/// New Client after a business card fill (`docs/business-card-ocr.md`): the
/// "From card" markers, per-field Undo, and the strip.
void main() {
  late AppDatabase db;
  late ClientRepository repo;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = ClientRepository(db: db, api: _NoopApi());
  });
  tearDown(() => db.close());

  const chosen = {
    CardField.name: 'Northwind Design Co.',
    CardField.phone: '415 555 0132',
    CardField.firstName: 'Maria',
    CardField.lastName: 'van der Berg',
  };

  group('markers', () {
    test('every filled field has one; a split name is a check', () {
      final vm = ClientEditViewModel(repo: repo, companyId: 'co');
      addTearDown(vm.dispose);
      vm.applyBusinessCard(
        chosen,
        notes: const {CardField.firstName: CardNote.nameSplit},
      );
      expect(vm.cardMarker(CardField.name)?.needsCheck, isFalse);
      expect(
        vm.cardMarker(CardField.firstName, contactIndex: 0)?.needsCheck,
        isTrue,
      );
      // Another contact's field has none.
      expect(vm.cardMarker(CardField.firstName, contactIndex: 1), isNull);
      expect(vm.cardMarker(CardField.website), isNull);
    });

    test('stays while the user is in the field, goes once they leave it '
        'changed', () {
      final vm = ClientEditViewModel(repo: repo, companyId: 'co');
      addTearDown(vm.dispose);
      vm.applyBusinessCard(chosen);
      vm.noteCardFieldFocus(CardField.name, true);
      vm.setName('Northwind');
      expect(vm.cardMarker(CardField.name), isNotNull);
      vm.noteCardFieldFocus(CardField.name, false);
      expect(vm.cardMarker(CardField.name), isNull);
      // Back in the field: it does not come back.
      vm.noteCardFieldFocus(CardField.name, true);
      expect(vm.cardMarker(CardField.name), isNull);
    });

    test('a form reset forgets the fill', () {
      final vm = ClientEditViewModel(repo: repo, companyId: 'co');
      addTearDown(vm.dispose);
      vm.applyBusinessCard(chosen);
      vm.resetToEmpty();
      expect(vm.cardMarker(CardField.name), isNull);
      expect(vm.showsCardStrip, isFalse);
    });
  });

  test('a second read keeps the first one\'s markers; Undo takes back the '
      'newest', () {
    final vm = ClientEditViewModel(repo: repo, companyId: 'co');
    addTearDown(vm.dispose);
    vm.applyBusinessCard(chosen);
    vm.applyBusinessCard(const {CardField.website: 'www.northwind.design'});
    expect(vm.cardMarker(CardField.name), isNotNull);
    expect(vm.cardMarker(CardField.website), isNotNull);
    vm.undoBusinessCard();
    expect(vm.draft.website, '');
    expect(vm.cardMarker(CardField.website), isNull);
    expect(vm.cardMarker(CardField.name), isNotNull);
  });

  test('a notes line reloads the notes editor, and so does its Undo', () {
    final vm = ClientEditViewModel(repo: repo, companyId: 'co');
    addTearDown(vm.dispose);
    final before = vm.notesRevision;
    vm.applyBusinessCard(const {CardField.privateNotes: 'Met at the expo'});
    expect(vm.notesRevision, before + 1);
    vm.undoBusinessCard();
    expect(vm.notesRevision, before + 2);
    expect(vm.draft.privateNotes, '');
  });

  test('Undo keeps what was typed since', () {
    final vm = ClientEditViewModel(repo: repo, companyId: 'co');
    addTearDown(vm.dispose);
    vm.applyBusinessCard(chosen);
    vm.setPhone('020 7946 0958');
    vm.undoBusinessCard();
    expect(vm.draft.name, '');
    expect(vm.draft.phone, '020 7946 0958');
    expect(vm.draft.contacts.single.isBlank, isTrue);
    expect(vm.showsCardStrip, isFalse);
  });

  group('strip', () {
    Future<void> pump(WidgetTester tester, ClientEditViewModel vm) =>
        tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: kTestLocalizationsDelegates,
            supportedLocales: kTestSupportedLocales,
            theme: buildInTheme(InTheme.light),
            home: Scaffold(body: BusinessCardStrip(vm: vm)),
          ),
        );

    testWidgets('nothing until a fill', (tester) async {
      final vm = ClientEditViewModel(repo: repo, companyId: 'co');
      addTearDown(vm.dispose);
      await pump(tester, vm);
      expect(find.text('Filled from business card'), findsNothing);
    });

    testWidgets('the company and the person, with Undo and Hide', (
      tester,
    ) async {
      final vm = ClientEditViewModel(repo: repo, companyId: 'co');
      addTearDown(vm.dispose);
      await pump(tester, vm);
      vm.applyBusinessCard(chosen);
      await tester.pump();
      expect(find.text('Filled from business card'), findsOneWidget);
      expect(
        find.text('Northwind Design Co. · Maria van der Berg'),
        findsOneWidget,
      );
      await tester.tap(find.text('Hide'));
      await tester.pump();
      expect(find.text('Filled from business card'), findsNothing);
      // Hidden, the markers stay.
      expect(vm.cardMarker(CardField.name), isNotNull);
    });

    testWidgets('Undo takes the fill back and the strip with it', (
      tester,
    ) async {
      final vm = ClientEditViewModel(repo: repo, companyId: 'co');
      addTearDown(vm.dispose);
      await pump(tester, vm);
      vm.applyBusinessCard(chosen);
      await tester.pump();
      await tester.tap(find.text('Undo'));
      await tester.pump();
      expect(vm.draft.name, '');
      expect(find.text('Filled from business card'), findsNothing);
    });
  });
}
