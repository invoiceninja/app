import 'dart:async';
import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show OrderingTerm, Value;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/db/app_database.dart' show CompaniesCompanion;
import 'package:admin/data/models/api/vendor_api_model.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/sync/mutation.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart';
import 'package:admin/ui/features/expenses/widgets/edit/expense_edit_amount_tax_section.dart';
import 'package:admin/ui/features/expenses/widgets/edit/split_expense_dialog.dart';

import '../../../../_support/record_screen_harness.dart';

Decimal d(String s) => Decimal.parse(s);

final _split = find.text('Split into expenses');
final _pending = find.text(
  'Your split is not created yet. Save makes one expense.',
);
final _vendorEmails = find.text(
  'The vendor will be emailed once for each expense.',
);
final _dialog = find.byType(SplitExpenseDialog);
final _create = find.widgetWithText(PrimaryDialogAction, 'Create 2 expenses');

/// The dialog's text field labelled [label], the [n]th of them.
Finder _field(String label, [int n = 0]) => find
    .descendant(
      of: _dialog,
      matching: find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == label,
      ),
    )
    .at(n);

String _textIn(WidgetTester tester, Finder field) =>
    tester.widget<TextField>(field).controller!.text;

/// Rebuilds the amount card from nothing, as crossing the form's two-column
/// width does.
final _card = ValueNotifier(0);

/// What [read] gets from the database. Not in one `runAsync`: a write still on
/// its way holds the database and needs frames to finish, so the read would
/// never return.
Future<T> _fromDb<T>(RecordScreen screen, Future<T> Function() read) async {
  (T,)? got;
  unawaited(read().then((value) => got = (value,)));
  await screen.until(() => got != null, 'the database');
  return got!.$1;
}

/// New Expense's amount card over a real store, on a receipt of $127.93.
void _splitTest(
  String description, {
  Size size = const Size(1200, 1600),
  double textScale = 1,
  List<UploadSource> later = const [],
  required Future<void> Function(
    WidgetTester tester,
    RecordScreen screen,
    ExpenseEditViewModel vm,
  )
  body,
}) {
  late Services services;
  late ExpenseEditViewModel vm;
  recordScreenTest(
    description,
    size: size,
    routed: true,
    seed: (s) async => services = s,
    screen: () {
      vm = ExpenseEditViewModel(
        repo: services.expenses,
        companyId: 'co1',
        initialDocuments: [
          BytesUploadSource(Uint8List.fromList([1, 2, 3]), 'receipt.jpg'),
        ],
        laterReceipts: later,
      );
      return Scaffold(
        body: SingleChildScrollView(
          child: ListenableBuilder(
            listenable: vm,
            builder: (_, _) => ValueListenableBuilder(
              valueListenable: _card,
              builder: (_, n, _) =>
                  ExpenseEditAmountTaxSection(key: ValueKey(n), vm: vm),
            ),
          ),
        ),
      );
    },
    ready: () => _split,
    body: (tester, screen) async {
      addTearDown(vm.dispose);
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await body(tester, screen, vm);
      // A toast, if one is showing, runs out.
      await tester.pump(const Duration(seconds: 16));
    },
  );
}

Future<void> _open(
  WidgetTester tester,
  RecordScreen screen,
  ExpenseEditViewModel vm,
) async {
  vm.updateDraft(
    vm.draft.copyWith(
      amount: d('127.93'),
      usesInclusiveTaxes: true,
      calculateTaxByAmount: true,
      taxName1: 'Sales tax',
      taxAmount1: d('9.48'),
      privateNotes: 'Card 1234',
    ),
  );
  await tester.pump();
  await tester.ensureVisible(_split);
  await tester.tap(_split);
  await screen.untilFound(_dialog, 'the dialog');
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  _splitTest(
    'nothing to split without an amount',
    body: (tester, screen, vm) async {
      await tester.tap(_split);
      await screen.quiet();
      expect(_dialog, findsNothing);
    },
  );

  _splitTest(
    'an amount typed makes two expenses, each with the receipt',
    body: (tester, screen, vm) async {
      await _open(tester, screen, vm);
      expect(tester.widget<PrimaryDialogAction>(_create).enabled, isFalse);
      expect(
        find.text(r'Enter how much of $127.93 goes to each expense.'),
        findsOneWidget,
      );

      await tester.enterText(_field('Amount'), '42.62');
      await tester.pump();
      expect(_textIn(tester, _field('Amount', 1)), '85.31');
      expect(_textIn(tester, _field('Sales tax')), '3.16');
      expect(_textIn(tester, _field('Sales tax', 1)), '6.32');
      expect(
        find.text(
          r'Nothing left over from $127.93. The tax is shared by amount.',
        ),
        findsOneWidget,
      );

      await tester.tap(_create);
      await screen.until(
        () => screen.location == '/expenses',
        'the expense list',
      );
      expect(vm.documents, isEmpty);
      expect(vm.splitDraft, isNull);

      final db = screen.services.db;
      final rows = await _fromDb(
        screen,
        () => (db.select(
          db.outbox,
        )..orderBy([(o) => OrderingTerm(expression: o.id)])).get(),
      );
      expect(rows.map((r) => r.mutationKind), [
        MutationKind.create.wireName,
        MutationKind.documentUpload.wireName,
        MutationKind.create.wireName,
        MutationKind.documentUpload.wireName,
      ]);
      final sent = [
        for (final r in rows)
          if (r.mutationKind == MutationKind.create.wireName)
            jsonDecode(r.payload) as Map<String, dynamic>,
      ];
      expect(sent.map((p) => d('${p['amount']}')), [d('42.62'), d('85.31')]);
      expect(sent.map((p) => p['private_notes']), [
        'Card 1234\nPart 1 of 2 of a receipt for \$127.93',
        'Card 1234\nPart 2 of 2 of a receipt for \$127.93',
      ]);
    },
  );

  _splitTest(
    'why Create is off stays in view, however far down the fields go',
    size: const Size(390, 844),
    body: (tester, screen, vm) async {
      await _open(tester, screen, vm);
      final why = find.text(r'Enter how much of $127.93 goes to each expense.');
      expect(why.hitTestable(), findsOneWidget);
      await tester.drag(
        find.byType(SingleChildScrollView).last,
        const Offset(0, -500),
      );
      await tester.pump();
      expect(why.hitTestable(), findsOneWidget);
    },
  );

  _splitTest(
    'the form is emptied even when it was rebuilt under the dialog',
    body: (tester, screen, vm) async {
      await _open(tester, screen, vm);
      await tester.enterText(_field('Amount'), '42.62');
      _card.value++;
      await tester.pump();
      await tester.tap(_create);
      await screen.until(
        () => screen.location == '/expenses',
        'the expense list',
      );
      expect(vm.draft.amount, d('0'));
      expect(vm.documents, isEmpty);
      expect(
        screen.services.toasts.toasts.single.message,
        '2 expenses created from one receipt',
      );
    },
  );

  for (final paid in [true, false]) {
    _splitTest(
      paid
          ? 'the vendor\'s emails are said before Create'
          : 'an unpaid expense emails nobody, and nothing says so',
      body: (tester, screen, vm) async {
        final services = screen.services;
        await tester.runAsync(() async {
          await services.vendors.applyUpdateResponse(
            companyId: 'co1',
            serverResponse: const VendorApi(
              id: 'v1',
              name: 'Blue Bottle',
              contacts: [VendorContactApi(id: 'k1', email: 'a@b.co')],
            ),
          );
          await services.db
              .update(services.db.companies)
              .write(
                const CompaniesCompanion(notifyVendorWhenPaid: Value(true)),
              );
        });
        vm.updateDraft(
          vm.draft.copyWith(
            vendorId: 'v1',
            paymentDate: paid ? Date.tryParse('2026-12-16') : null,
          ),
        );
        await _open(tester, screen, vm);
        if (!paid) {
          await screen.quiet();
          expect(_vendorEmails, findsNothing);
          return;
        }
        await screen.untilFound(_vendorEmails, 'the line about the emails');
        // One expense and the rest left out is one email, like any Save.
        await tester.tap(find.text('Leave part of it out'));
        await tester.pump();
        expect(_vendorEmails, findsOneWidget);
        await tester.tap(find.byTooltip('Remove · Expense 2'));
        await tester.pump();
        expect(_vendorEmails, findsNothing);
      },
    );
  }

  _splitTest(
    'Enter on an emptied tax fills it in first, and creates nothing',
    body: (tester, screen, vm) async {
      await _open(tester, screen, vm);
      await tester.enterText(_field('Amount'), '42.62');
      await tester.pump();
      expect(_textIn(tester, _field('Sales tax', 1)), '6.32');
      await tester.enterText(_field('Sales tax', 1), '');
      await tester.pump();
      // All of it is on the first, which counts as ready.
      expect(_textIn(tester, _field('Sales tax')), '9.48');
      expect(tester.widget<PrimaryDialogAction>(_create).enabled, isTrue);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await screen.quiet();
      expect(_dialog, findsOneWidget);
      expect(vm.draft.amount, d('127.93'));
      expect(_textIn(tester, _field('Sales tax')), '3.16');
    },
  );

  _splitTest(
    'a double tap opens one dialog',
    body: (tester, screen, vm) async {
      vm.updateDraft(vm.draft.copyWith(amount: d('50')));
      await tester.pump();
      await tester.tap(_split);
      await tester.tap(_split);
      await screen.untilFound(_dialog, 'the dialog');
      await screen.quiet();
      expect(_dialog, findsOneWidget);
    },
  );

  _splitTest(
    'an emptied amount is filled again on leaving it, and halves add up',
    body: (tester, screen, vm) async {
      await _open(tester, screen, vm);
      await tester.enterText(_field('Amount'), '127.93/2');
      await tester.pump();
      await tester.tap(_field('Amount', 1));
      await tester.pump();
      await tester.pump();
      final halves = [0, 1].map((i) => d(_textIn(tester, _field('Amount', i))));
      expect(halves.first.scale, 2);
      expect(halves.first + halves.last, d('127.93'));

      await tester.enterText(_field('Amount', 1), '80');
      await tester.pump();
      await tester.enterText(_field('Amount', 1), '');
      await tester.pump();
      expect(_textIn(tester, _field('Amount', 1)), '');
      await tester.tap(_field('Amount'));
      await tester.pump();
      await tester.pump();
      expect(_textIn(tester, _field('Amount', 1)), '${halves.last}');
    },
  );

  _splitTest(
    'the fields keep what they hold and the focus when a phone unfolds',
    size: const Size(500, 900),
    body: (tester, screen, vm) async {
      await _open(tester, screen, vm);
      await tester.enterText(_field('Amount'), '42.');
      await tester.pump();
      tester.view.physicalSize = const Size(900, 900);
      await tester.pump();
      await tester.pump();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(_textIn(tester, _field('Amount')), '42.');
      expect(
        tester
            .widget<EditableText>(
              find.descendant(
                of: _field('Amount'),
                matching: find.byType(EditableText),
              ),
            )
            .focusNode
            .hasFocus,
        isTrue,
      );
    },
  );

  _splitTest(
    'the next receipt opens after a split, as after a save',
    later: [
      BytesUploadSource(Uint8List.fromList([4]), 'next.jpg'),
    ],
    body: (tester, screen, vm) async {
      await _open(tester, screen, vm);
      await tester.enterText(_field('Amount'), '42.62');
      await tester.pump();
      await tester.tap(_create);
      await screen.until(
        () => screen.location.startsWith('/expenses/new'),
        'New Expense',
      );
      final seed = screen.services.takeCreateSeed<Expense>('/expenses');
      expect(seed!.attachments.single.fileName, 'next.jpg');
    },
  );

  _splitTest(
    'Esc keeps the split for next time; Cancel asks, then drops it',
    body: (tester, screen, vm) async {
      await _open(tester, screen, vm);
      await tester.enterText(_field('Amount'), '42.62');
      await tester.pump();
      expect(_pending, findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await screen.until(() => _dialog.evaluate().isEmpty, 'it to close');
      expect(vm.splitDraft, isNotNull);
      expect(_pending, findsOneWidget);
      expect(vm.draft.amount, d('127.93'), reason: 'the form is untouched');

      await _open(tester, screen, vm);
      expect(_textIn(tester, _field('Amount')), '42.62');
      await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
      await screen.untilFound(find.text('Discard Changes'), 'the question');
      await tester.tap(find.byType(FilledButton).last);
      await screen.until(() => _dialog.evaluate().isEmpty, 'it to close');
      expect(vm.splitDraft, isNull);
      expect(_pending, findsNothing);
      expect(vm.documents, hasLength(1));
    },
  );

  _splitTest(
    'a part left out: one expense less, and it can be taken back',
    body: (tester, screen, vm) async {
      await _open(tester, screen, vm);
      await tester.enterText(_field('Amount'), '25.35');
      await tester.pump();
      await tester.ensureVisible(find.text('Leave part of it out'));
      await tester.tap(find.text('Leave part of it out'));
      await tester.pump();
      await tester.enterText(_field('Amount', 2), '17.27');
      await tester.pump();
      expect(_textIn(tester, _field('Amount', 1)), '85.31');
      expect(tester.widget<PrimaryDialogAction>(_create).enabled, isTrue);
      expect(find.text('Leave part of it out'), findsNothing);
      await tester.tap(find.byTooltip('Remove · Left out (personal)'));
      await tester.pump();
      expect(_textIn(tester, _field('Amount', 1)), '102.58');
    },
  );

  _splitTest(
    'a failure makes nothing, says so and leaves the split as it was',
    body: (tester, screen, vm) async {
      await _open(tester, screen, vm);
      await tester.enterText(_field('Amount'), '42.62');
      await tester.pump();
      final db = screen.services.db;
      await tester.runAsync(
        () => db.customStatement(
          'CREATE TRIGGER no_uploads BEFORE INSERT ON outbox '
          "WHEN NEW.mutation_kind = 'document_upload' "
          "BEGIN SELECT RAISE(ABORT, 'disk full'); END",
        ),
      );
      await tester.tap(_create);
      await screen.until(
        () => tester.widget<PrimaryDialogAction>(_create).enabled,
        'Create to come back',
      );
      expect(_dialog, findsOneWidget);
      expect(vm.documents, hasLength(1));
      expect(
        await _fromDb(screen, () => db.select(db.expenses).get()),
        isEmpty,
      );
    },
  );

  for (final (name, size, scale) in [
    ('a phone', const Size(390, 844), 1.0),
    ('a small phone at 200% text', const Size(320, 640), 2.0),
  ]) {
    _splitTest(
      'fits $name',
      size: size,
      textScale: scale,
      body: (tester, screen, vm) async {
        await _open(tester, screen, vm);
        await tester.enterText(_field('Amount'), '42.62');
        await screen.quiet();
        expect(tester.takeException(), isNull);
        // Back keeps, and the buttons stay on screen.
        expect(find.byType(BackButton), findsOneWidget);
        expect(_create.hitTestable(), findsOneWidget);
      },
    );
  }
}
