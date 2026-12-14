import 'dart:async';
import 'dart:typed_data';

import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/document.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/expense_repository.dart';
import 'package:admin/data/services/expenses_api.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/expenses/duplicate_expenses.dart';
import 'package:admin/domain/expenses/receipt_fill.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart';
import 'package:admin/ui/features/expenses/widgets/edit/duplicate_expense_prompt.dart';
import 'package:admin/utils/formatting.dart';

import '../../../_localization_helper.dart';

/// New Expense's duplicate check (docs/expense-duplicates.md): when it asks,
/// what Keep both and Attach to it do.
void main() {
  late AppDatabase db;
  late ExpenseRepository repo;
  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = ExpenseRepository(db: db, api: _FakeExpensesApi());
  });
  tearDown(() async => db.close());

  final photo = BytesUploadSource(
    Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3]),
    'IMG_1.jpg',
  );

  Expense saved(String id, {List<Document> docs = const []}) =>
      emptyExpense().copyWith(
        id: id,
        number: 'EXP-$id',
        vendorId: 'v1',
        amount: Decimal.parse('14.23'),
        date: const Date(2026, 12, 12),
        documents: docs,
      );

  late List<(Expense, List<DuplicateFileProbe>, Set<String>)> asked;
  late List<DuplicateMatch> answer;
  late List<(List<String>, String)> recorded;
  late List<String> handedBack;

  ExpenseEditViewModel form({List<UploadSource> docs = const []}) {
    asked = [];
    recorded = [];
    handedBack = [];
    answer = const [];
    final vm = ExpenseEditViewModel(
      repo: repo,
      companyId: 'co',
      initialDocuments: docs,
      discardFiles: (paths) async => handedBack.addAll(paths),
      receiptFillContext: () async =>
          ReceiptFillContext(receiptNote: (n) => 'Receipt #$n'),
      duplicateLookup: (candidate, files, dismissed) async {
        asked.add((candidate, files, dismissed));
        return [
          for (final m in answer)
            if (!dismissed.contains(m.expense.id)) m,
        ];
      },
      recordFingerprints: (fps, id) => recorded.add((fps.toList(), id)),
    );
    addTearDown(vm.dispose);
    return vm;
  }

  test('asks with the draft and each file, fingerprinted', () async {
    final vm = form(docs: [photo]);
    answer = [
      DuplicateMatch(
        expense: saved('a'),
        reason: DuplicateReason.sameDetails,
        daysApart: 2,
      ),
    ];
    vm
      ..setVendorId('v1')
      ..setAmount('14.23');
    await vm.checkDuplicates();
    final (candidate, files, _) = asked.last;
    expect(candidate.vendorId, 'v1');
    expect(files.single.name, 'IMG_1.jpg');
    expect(files.single.size, 7);
    expect(
      files.single.fingerprint,
      receiptFingerprint(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3])),
    );
    expect(vm.possibleDuplicates.map((m) => m.expense.id), ['a']);
  });

  test('holds off while the amount is being typed, and asks once it is '
      'left', () async {
    final vm = form();
    vm.noteReceiptFieldFocus(ReceiptFillField.amount, true);
    vm.setAmount('14.23');
    await vm.checkDuplicates();
    expect(asked, isEmpty);
    vm.noteReceiptFieldFocus(ReceiptFillField.amount, false);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(asked, hasLength(1));
  });

  test(
    'Keep both hides these matches and passes them on as dismissed',
    () async {
      final vm = form();
      answer = [
        DuplicateMatch(
          expense: saved('a'),
          reason: DuplicateReason.sameDetails,
        ),
      ];
      await vm.checkDuplicates();
      expect(vm.possibleDuplicates, hasLength(1));
      vm.keepBothDuplicates();
      expect(vm.possibleDuplicates, isEmpty);
      vm.setAmount('14.23');
      await vm.checkDuplicates();
      expect(asked.last.$3, {'a'});
      expect(vm.possibleDuplicates, isEmpty);
    },
  );

  test('Attach to it queues the files on the match, records their '
      'fingerprints, and hands nothing back', () async {
    final vm = form(docs: [photo]);
    await vm.checkDuplicates();
    final match = DuplicateMatch(
      expense: saved('a'),
      reason: DuplicateReason.sameDetails,
    );
    expect(vm.canAttachToDuplicate, isTrue);
    expect(await vm.attachToDuplicate(match), isTrue);

    final rows = await db.outboxDao.nextReady(companyId: 'co', now: 1 << 60);
    expect(rows, hasLength(1));
    expect(rows.single.entityId, 'a');
    expect(recorded.single.$2, 'a');
    expect(vm.documents, isEmpty);
    vm.resetToEmpty();
    expect(handedBack, isEmpty, reason: 'the queued upload names the file');
  });

  test(
    "a save records the files' fingerprints against the new expense",
    () async {
      final vm = form(docs: [photo]);
      await vm.checkDuplicates();
      vm
        ..setVendorId('v1')
        ..setAmount('5');
      final result = await vm.save();
      expect(result, isNotNull);
      expect(recorded.single.$2, startsWith('tmp_'));
      expect(recorded.single.$1, hasLength(1));
    },
  );

  test('Attach asks first only when it would drop typed values', () {
    final vm = form(docs: [photo]);
    expect(vm.attachDiscardsTypedValues, isFalse);
    vm.setPublicNotes('Team lunch');
    expect(vm.attachDiscardsTypedValues, isTrue);
  });

  group('the prompt', () {
    Future<void> pump(WidgetTester tester, ExpenseEditViewModel vm) async {
      await tester.pumpWidget(
        Provider<Services>.value(
          value: _FakeServices(),
          child: MaterialApp(
            theme: buildInTheme(InTheme.light),
            localizationsDelegates: kTestLocalizationsDelegates,
            supportedLocales: kTestSupportedLocales,
            home: Scaffold(
              body: ListenableBuilder(
                listenable: vm,
                builder: (_, _) =>
                    DuplicateExpensePrompt(vm: vm, onAttach: (_) async {}),
              ),
            ),
          ),
        ),
      );
    }

    Expense noVendor(String id, {List<Document> docs = const []}) =>
        saved(id, docs: docs).copyWith(vendorId: '');

    testWidgets('a match with a receipt of its own: no button is primary', (
      tester,
    ) async {
      final vm = form(docs: [photo]);
      answer = [
        DuplicateMatch(
          expense: noVendor(
            'a',
            docs: const [Document(id: 'd', name: 'r.jpg', size: 3)],
          ),
          reason: DuplicateReason.sameDetails,
          daysApart: 2,
        ),
      ];
      await tester.runAsync(vm.checkDuplicates);
      await pump(tester, vm);
      expect(find.text('This may be a duplicate'), findsOneWidget);
      expect(find.text('Same vendor and amount, 2 days apart.'), findsOne);
      expect(find.text('Open EXP-a'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Attach to it'), findsNothing);
      expect(find.widgetWithText(OutlinedButton, 'Attach to it'), findsOne);

      await tester.tap(find.text('Keep both'));
      await tester.pump();
      expect(find.text('This may be a duplicate'), findsNothing);
    });

    testWidgets('a match still waiting for its receipt: Attach is primary', (
      tester,
    ) async {
      final vm = form(docs: [photo]);
      answer = [
        DuplicateMatch(
          expense: noVendor('a'),
          reason: DuplicateReason.sameDetails,
          daysApart: 1,
        ),
      ];
      await tester.runAsync(vm.checkDuplicates);
      await pump(tester, vm);
      expect(find.widgetWithText(FilledButton, 'Attach to it'), findsOne);
    });

    testWidgets('the same file: no Attach, it is already there', (
      tester,
    ) async {
      final vm = form(docs: [photo]);
      answer = [
        DuplicateMatch(
          expense: noVendor('a'),
          reason: DuplicateReason.sameFile,
        ),
      ];
      await tester.runAsync(vm.checkDuplicates);
      await pump(tester, vm);
      expect(find.text('This receipt is already on an expense'), findsOne);
      expect(find.text('Attach to it'), findsNothing);
    });

    testWidgets('typed by hand, no file: no Attach', (tester) async {
      final vm = form();
      answer = [
        DuplicateMatch(
          expense: noVendor('a'),
          reason: DuplicateReason.sameDetails,
          daysApart: 0,
        ),
      ];
      await tester.runAsync(vm.checkDuplicates);
      await pump(tester, vm);
      expect(find.text('Same vendor and amount, the same day.'), findsOne);
      expect(find.text('Attach to it'), findsNothing);
    });

    testWidgets('several matches: Attach to one… asks which, the one with no '
        'receipt picked', (tester) async {
      final vm = form(docs: [photo]);
      answer = [
        DuplicateMatch(
          expense: noVendor(
            'a',
            docs: const [Document(id: 'd', name: 'r.jpg', size: 3)],
          ),
          reason: DuplicateReason.sameDetails,
          daysApart: 1,
        ),
        DuplicateMatch(
          expense: noVendor('b'),
          reason: DuplicateReason.sameDetails,
          daysApart: 2,
        ),
      ];
      await tester.runAsync(vm.checkDuplicates);
      await pump(tester, vm);
      expect(find.text('2 expenses may be duplicates'), findsOneWidget);
      await tester.tap(find.text('Attach to one…'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Attach to which expense?'), findsOneWidget);
      expect(find.byIcon(Icons.radio_button_checked), findsOneWidget);
    });
  });
}

class _FakeExpensesApi implements ExpensesApi {
  @override
  Object? noSuchMethod(Invocation i) => throw UnimplementedError();
}

class _FakeServices implements Services {
  @override
  Formatter? formatterIfReady(String companyId) => null;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}
