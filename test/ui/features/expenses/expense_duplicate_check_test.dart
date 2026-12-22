import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart' show FontLoader;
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
import 'package:admin/domain/expenses/receipt_parser.dart';
import 'package:admin/domain/expenses/receipt_scanner.dart';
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
  late List<(String, Set<String>)> keptRecorded;
  Completer<void>? lookupGate;
  tearDown(() => lookupGate = null);

  final photo2 = BytesUploadSource(
    Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 9, 9, 9]),
    'IMG_2.jpg',
  );

  ExpenseEditViewModel form({
    List<UploadSource> docs = const [],
    ReceiptScanner? scanner,
  }) {
    asked = [];
    keptRecorded = [];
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
        await lookupGate?.future;
        return [
          for (final m in answer)
            if (!dismissed.contains(m.expense.id)) m,
        ];
      },
      recordFingerprints: (fps, id) => recorded.add((fps.toList(), id)),
      recordKeptBoth: (id, kept) => keptRecorded.add((id, kept.toSet())),
      receiptScanner: scanner,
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

  test('a file removed before Save leaves no fingerprint on the new '
      'expense', () async {
    final vm = form(docs: [photo, photo2]);
    await vm.checkDuplicates();
    vm.removeDocument(photo2);
    vm
      ..setVendorId('v1')
      ..setAmount('5');
    await vm.save();
    expect(recorded.single.$1, [
      receiptFingerprint(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3])),
    ]);
  });

  test('a form opened on files checks them by themselves', () async {
    form(docs: [photo]);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(asked, hasLength(1));
    expect(asked.single.$2.single.name, 'IMG_1.jpg');
  });

  test('after a create the server refused, the form never matches its own '
      'attempt', () async {
    final vm = form();
    vm.applyFailedSync(
      rowId: 1,
      errors: const {},
      entityId: 'tmp_attempt',
      message: 'The amount is invalid',
      statusCode: 422,
    );
    expect(vm.recoveryTempId, 'tmp_attempt');
    await vm.checkDuplicates();
    expect(asked.last.$3, contains('tmp_attempt'));
  });

  test('a lookup still running when the form saves never matches the form\'s '
      'own create', () async {
    final vm = form();
    answer = [
      DuplicateMatch(
        expense: saved('tmp_attempt'),
        reason: DuplicateReason.sameFile,
      ),
    ];
    lookupGate = Completer<void>();
    final check = vm.checkDuplicates();
    await pumpEventQueue();
    // The save writes its create while the lookup runs, and the server
    // refuses it, so the form stays open on its own attempt.
    vm.applyFailedSync(
      rowId: 1,
      errors: const {},
      entityId: 'tmp_attempt',
      message: 'The amount is invalid',
      statusCode: 422,
    );
    lookupGate!.complete();
    await check;
    expect(vm.possibleDuplicates, isEmpty);
  });

  test('Keep both on the form is kept for the saved expense', () async {
    final vm = form();
    answer = [
      DuplicateMatch(expense: saved('a'), reason: DuplicateReason.sameDetails),
    ];
    await vm.checkDuplicates();
    vm.keepBothDuplicates();
    vm
      ..setVendorId('v1')
      ..setAmount('5');
    await vm.save();
    expect(keptRecorded.single.$1, startsWith('tmp_'));
    expect(keptRecorded.single.$2, {'a'});
  });

  test('a second Attach tap while the first queues adds nothing', () async {
    final vm = form(docs: [photo]);
    final match = DuplicateMatch(
      expense: saved('a'),
      reason: DuplicateReason.sameDetails,
    );
    final first = vm.attachToDuplicate(match);
    final second = vm.attachToDuplicate(match);
    expect(await first, isTrue);
    expect(await second, isFalse);
    final rows = await db.outboxDao.nextReady(companyId: 'co', now: 1 << 60);
    expect(rows, hasLength(1));
  });

  test('a value typed before a receipt read still counts as typed', () async {
    final scanner = _Scanner();
    final vm = form(docs: [photo], scanner: scanner);
    vm.setPublicNotes('Team lunch');
    final reading = vm.readReceipt(photo);
    await pumpEventQueue();
    scanner.finish(
      ReceiptRead(
        scan: ReceiptScan(
          total: ReceiptField(Decimal.parse('14.23'), ReceiptConfidence.sure),
        ),
      ),
    );
    await reading;
    expect(vm.draft.amount, Decimal.parse('14.23'));
    expect(vm.attachDiscardsTypedValues, isTrue);
  });

  test('private notes typed before a read that adds its receipt number '
      'still count as typed', () async {
    final scanner = _Scanner();
    final vm = form(docs: [photo], scanner: scanner);
    vm.setPrivateNotes('Lunch with Acme');
    final reading = vm.readReceipt(photo);
    await pumpEventQueue();
    scanner.finish(
      ReceiptRead(
        scan: ReceiptScan(
          total: ReceiptField(Decimal.parse('14.23'), ReceiptConfidence.sure),
          receiptNumber: '1001',
        ),
      ),
    );
    await reading;
    expect(vm.draft.privateNotes, 'Lunch with Acme\nReceipt #1001');
    expect(vm.attachDiscardsTypedValues, isTrue);
  });

  test(
    'a read that adds its receipt number to empty notes drops nothing',
    () async {
      final scanner = _Scanner();
      final vm = form(docs: [photo], scanner: scanner);
      final reading = vm.readReceipt(photo);
      await pumpEventQueue();
      scanner.finish(
        ReceiptRead(
          scan: ReceiptScan(
            total: ReceiptField(Decimal.parse('14.23'), ReceiptConfidence.sure),
            receiptNumber: '1001',
          ),
        ),
      );
      await reading;
      expect(vm.draft.privateNotes, 'Receipt #1001');
      expect(vm.attachDiscardsTypedValues, isFalse);
    },
  );

  test('a payment date changed after a read filled the date counts as '
      'typed', () async {
    final scanner = _Scanner();
    final vm = form(docs: [photo], scanner: scanner);
    final reading = vm.readReceipt(photo);
    await pumpEventQueue();
    scanner.finish(
      ReceiptRead(
        scan: ReceiptScan(
          total: ReceiptField(Decimal.parse('14.23'), ReceiptConfidence.sure),
          date: ReceiptField(const Date(2026, 12, 1), ReceiptConfidence.sure),
        ),
      ),
    );
    await reading;
    expect(vm.draft.date, const Date(2026, 12, 1));
    expect(vm.attachDiscardsTypedValues, isFalse);
    vm.setPaymentDate(const Date(2026, 12, 5));
    expect(vm.attachDiscardsTypedValues, isTrue);
  });

  test('a form holding only what a read filled drops nothing', () async {
    final scanner = _Scanner();
    final vm = form(docs: [photo], scanner: scanner);
    final reading = vm.readReceipt(photo);
    await pumpEventQueue();
    scanner.finish(
      ReceiptRead(
        scan: ReceiptScan(
          total: ReceiptField(Decimal.parse('14.23'), ReceiptConfidence.sure),
        ),
      ),
    );
    await reading;
    expect(vm.attachDiscardsTypedValues, isFalse);
  });

  test('Attach asks first only when it would drop typed values', () {
    final vm = form(docs: [photo]);
    expect(vm.attachDiscardsTypedValues, isFalse);
    vm.setPublicNotes('Team lunch');
    expect(vm.attachDiscardsTypedValues, isTrue);
  });

  group('the prompt', () {
    Future<void> pump(
      WidgetTester tester,
      ExpenseEditViewModel vm, {
      bool scroll = false,
    }) async {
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
                builder: (_, _) {
                  final prompt = DuplicateExpensePrompt(
                    vm: vm,
                    onAttach: (_) async {},
                  );
                  return scroll ? SingleChildScrollView(child: prompt) : prompt;
                },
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

    testWidgets('on a short, narrow phone at twice the text size the dialog '
        'names each expense and scrolls', (tester) async {
      // The app's own fonts: the test font's letters are about twice as wide.
      // Last in the file, as a loaded font stays for the tests after it.
      await tester.runAsync(() async {
        final bytes = File('assets/fonts/InterTight.ttf').readAsBytes();
        await (FontLoader(
          'Inter Tight',
        )..addFont(bytes.then((b) => ByteData.view(b.buffer)))).load();
      });
      tester.view.physicalSize = const Size(320, 520);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final vm = form(docs: [photo]);
      answer = [
        for (final id in ['a', 'b'])
          DuplicateMatch(
            expense: noVendor(id),
            reason: DuplicateReason.sameDetails,
            daysApart: 1,
          ),
      ];
      await tester.runAsync(vm.checkDuplicates);
      await pump(tester, vm, scroll: true);
      final attach = find.text('Attach to one…');
      await tester.ensureVisible(attach);
      await tester.tap(attach);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      for (final id in ['a', 'b']) {
        final name = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('EXP-$id'),
        );
        expect(tester.getSize(name).width, greaterThan(60));
      }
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

class _Scanner implements ReceiptScanner {
  Completer<ReceiptRead?>? _pending;
  void finish(ReceiptRead? read) => _pending!.complete(read);

  @override
  Duration get timeout => const Duration(seconds: 15);

  @override
  Future<bool> isSupported() async => true;

  @override
  Future<ReceiptRead?> scan(UploadSource source, String companyId) {
    _pending = Completer<ReceiptRead?>();
    return _pending!.future;
  }
}
