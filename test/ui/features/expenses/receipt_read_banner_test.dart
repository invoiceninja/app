import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/document.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/models/value/currency.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/expense_repository.dart';
import 'package:admin/data/services/expenses_api.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/expenses/receipt_fill.dart';
import 'package:admin/domain/expenses/receipt_parser.dart';
import 'package:admin/domain/expenses/receipt_scanner.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart';
import 'package:admin/ui/features/expenses/widgets/edit/expense_edit_documents_section.dart';
import 'package:admin/ui/features/expenses/widgets/edit/receipt_read_banner.dart';
import 'package:admin/utils/formatting.dart';

import '../../../_localization_helper.dart';

/// What New Expense shows while and after reading a receipt: the strip
/// above the form, and the Read receipt button on a file's row.
void main() {
  late AppDatabase db;
  late ExpenseRepository repo;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = ExpenseRepository(db: db, api: _FakeExpensesApi());
  });
  tearDown(() async => db.close());

  final photo = BytesUploadSource(
    Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0, 0, 0, 0, 0, 0, 0, 0]),
    'IMG_1.jpg',
  );
  final photo2 = BytesUploadSource(
    Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0, 0, 0, 0, 0, 0, 0, 1]),
    'IMG_2.jpg',
  );
  final text = BytesUploadSource(
    Uint8List.fromList('plain text file'.codeUnits),
    'notes.txt',
  );

  ExpenseEditViewModel form(
    _FakeScanner? scanner, {
    List<UploadSource>? docs,
    int tiers = 0,
  }) {
    final vm = ExpenseEditViewModel(
      repo: repo,
      companyId: 'co',
      initialDocuments: docs ?? [photo],
      receiptScanner: scanner,
      receiptFillContext: () async => ReceiptFillContext(
        enabledTaxTiers: tiers,
        receiptNote: (n) => 'Receipt #$n',
      ),
    );
    addTearDown(vm.dispose);
    return vm;
  }

  Future<void> pump(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(
      Provider<Services>.value(
        value: _FakeServices(),
        child: MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: Scaffold(body: SingleChildScrollView(child: child)),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('reading, then what it filled, then Undo', (tester) async {
    final scanner = _FakeScanner();
    final vm = form(scanner);
    await pump(tester, ReceiptReadBanner(vm: vm));
    expect(find.text('Reading receipt…'), findsNothing);

    unawaited(vm.readReceipt(photo));
    await tester.pump();
    await tester.pump();
    expect(find.text('Reading receipt…'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);

    scanner.finish(
      ReceiptRead(
        scan: ReceiptScan(
          total: ReceiptField(Decimal.parse('14.23'), ReceiptConfidence.sure),
          date: const ReceiptField(Date(2026, 10, 14), ReceiptConfidence.sure),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('Filled from receipt'), findsOneWidget);
    expect(find.textContaining('14.23'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect(find.text('Filled from receipt'), findsNothing);
    expect(vm.draft.amount, Decimal.zero);
  });

  group('arithmetic checks', () {
    // GST 5% of 12.00 is 0.60, PST 7% of it 0.84 — the 1.40 printed is off,
    // and 12.00 + 2.00 is not the 13.44 total.
    final read = ReceiptRead(
      scan: ReceiptScan(
        total: ReceiptField(Decimal.parse('13.44'), ReceiptConfidence.sure),
        subtotal: Decimal.parse('12.00'),
        taxes: [
          ReceiptTax(
            name: 'GST',
            rate: Decimal.parse('5'),
            amount: Decimal.parse('0.60'),
          ),
          ReceiptTax(
            name: 'PST',
            rate: Decimal.parse('7'),
            amount: Decimal.parse('1.40'),
          ),
        ],
      ),
    );

    Future<ExpenseEditViewModel> readIt(
      WidgetTester tester, {
      TextDirection direction = TextDirection.ltr,
    }) async {
      final scanner = _FakeScanner();
      final vm = form(scanner, tiers: 2);
      await pump(
        tester,
        Directionality(
          textDirection: direction,
          child: ListenableBuilder(
            listenable: vm,
            builder: (_, _) => Column(
              children: [
                ReceiptReadBanner(vm: vm),
                ?ReceiptFieldMarker.of(vm, ReceiptFillField.amount),
                ?ReceiptFieldMarker.of(vm, ReceiptFillField.tax1),
                ?ReceiptFieldMarker.of(vm, ReceiptFillField.tax2),
              ],
            ),
          ),
        ),
      );
      unawaited(vm.readReceipt(photo));
      await tester.pump();
      scanner.finish(read);
      await tester.pump();
      await tester.pump();
      return vm;
    }

    testWidgets('the strip says what failed; the amount says why; the '
        'failing tax is offered with Use', (tester) async {
      final vm = await readIt(tester);
      expect(
        find.textContaining("Totals don't match: check the amount"),
        findsOneWidget,
      );
      expect(find.textContaining('PST 7% not filled'), findsOneWidget);
      expect(find.text('From receipt: check'), findsOneWidget);
      expect(find.textContaining('A tip, or a misread digit?'), findsOne);
      expect(vm.draft.taxName1, 'GST 5%');
      expect(vm.draft.taxName2, '');
      expect(find.textContaining('On receipt: PST 7%'), findsOneWidget);
      expect(find.textContaining('so it was not filled'), findsOneWidget);
    });

    testWidgets('right to left, the offered amount reads left to right; '
        'left to right, the line carries no marks', (tester) async {
      await readIt(tester, direction: TextDirection.rtl);
      final rtl = tester
          .widget<Text>(find.textContaining('On receipt: PST 7%'))
          .data!;
      // The amount sits in a left-to-right isolate (U+2066 … U+2069).
      // (The test's formatter writes the amount as 1.4.)
      expect(rtl, contains('\u20661.4\u2069'));
      // So does every value in the reason lines: the offered tax's rate,
      // net and expected amount, and the amount's sums.
      String line(String text) =>
          tester.widget<Text>(find.textContaining(text)).data!;
      final offerWhy = line('so it was not filled');
      final sumsWhy = line('A tip, or a misread digit?');
      expect('\u2066'.allMatches(offerWhy).length, 3, reason: offerWhy);
      expect('\u2066'.allMatches(sumsWhy).length, 4, reason: sumsWhy);

      await readIt(tester);
      final ltr = tester
          .widget<Text>(find.textContaining('On receipt: PST 7%'))
          .data!;
      expect(ltr.contains('\u2066'), isFalse);
      expect(line('so it was not filled').contains('\u2066'), isFalse);
      expect(line('A tip, or a misread digit?').contains('\u2066'), isFalse);
    });

    testWidgets('an offered rate is written in the company\'s number format', (
      tester,
    ) async {
      _bannerFormatter = Formatter(
        settings: const CompanyFormatSettings(
          currencyId: '1',
          countryId: '',
          dateFormatId: '',
          useCommaAsDecimalPlace: true,
          showCurrencyCode: false,
          enableMilitaryTime: false,
          locale: '',
        ),
        currencies: {
          '1': Currency(
            id: '1',
            name: 'Euro',
            code: 'EUR',
            symbol: '€',
            precision: 2,
            thousandSeparator: '.',
            decimalSeparator: ',',
            swapCurrencySymbol: true,
            exchangeRate: Decimal.one,
          ),
        },
        countries: const {},
        dateFormats: const {},
      );
      addTearDown(() => _bannerFormatter = null);
      final scanner = _FakeScanner();
      final vm = form(scanner, tiers: 2);
      await pump(
        tester,
        ListenableBuilder(
          listenable: vm,
          builder: (context, _) => Column(
            children: [
              ReceiptReadBanner(vm: vm),
              ?ReceiptFieldMarker.of(vm, ReceiptFillField.tax2),
            ],
          ),
        ),
      );
      unawaited(vm.readReceipt(photo));
      await tester.pump();
      // GST 5% of 12.00 is 0.60; 5.5% of it is 0.66, not the 1.40 printed.
      scanner.finish(
        ReceiptRead(
          scan: ReceiptScan(
            total: ReceiptField(Decimal.parse('13.44'), ReceiptConfidence.sure),
            subtotal: Decimal.parse('12.00'),
            taxes: [
              ReceiptTax(
                name: 'GST',
                rate: Decimal.parse('5'),
                amount: Decimal.parse('0.60'),
              ),
              ReceiptTax(
                name: 'PST',
                rate: Decimal.parse('5.5'),
                amount: Decimal.parse('1.40'),
              ),
            ],
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('PST 5,5% not filled'), findsOneWidget);
      expect(find.textContaining('On receipt: PST 5,5%'), findsOneWidget);
      expect(find.textContaining('5.5'), findsNothing);
    });

    testWidgets('Use fills the free slot, marked From receipt, and Undo takes '
        'it back with the rest', (tester) async {
      final vm = await readIt(tester);
      await tester.tap(find.text('Use'));
      await tester.pump();
      expect(vm.draft.taxName2, 'PST 7%');
      expect(vm.draft.taxAmount2, Decimal.parse('1.40'));
      expect(vm.draft.calculateTaxByAmount, isTrue);
      expect(vm.receiptMarker(ReceiptFillField.tax2), ReceiptConfidence.sure);
      expect(find.text('Use'), findsNothing);
      expect(find.textContaining('PST 7% not filled'), findsNothing);

      vm.undoReceiptRead();
      await tester.pump();
      expect(vm.draft.taxName1, '');
      expect(vm.draft.taxName2, '');
      expect(vm.draft.amount, Decimal.zero);
    });

    testWidgets('totals that match say so', (tester) async {
      final scanner = _FakeScanner();
      final vm = form(scanner, tiers: 2);
      await pump(tester, ReceiptReadBanner(vm: vm));
      unawaited(vm.readReceipt(photo));
      await tester.pump();
      scanner.finish(
        ReceiptRead(
          scan: ReceiptScan(
            total: ReceiptField(Decimal.parse('12.00'), ReceiptConfidence.sure),
            subtotal: Decimal.parse('10.00'),
            taxes: [
              ReceiptTax(
                name: 'VAT',
                rate: Decimal.parse('20'),
                amount: Decimal.parse('2.00'),
              ),
            ],
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('Totals match'), findsOneWidget);
    });
  });

  testWidgets('a saved expense with no amount offers its unread receipt', (
    tester,
  ) async {
    final vm = ExpenseEditViewModel(
      repo: repo,
      companyId: 'co',
      existing: emptyExpense().copyWith(
        id: 'e1',
        documents: const [Document(id: 'd1', name: 'r.pdf', type: 'pdf')],
      ),
      receiptScanner: _FakeScanner(),
      downloadDocument: (_) async => Uint8List(0),
      receiptFillContext: () async =>
          ReceiptFillContext(receiptNote: (n) => 'Receipt #$n'),
    );
    addTearDown(vm.dispose);
    await pump(tester, ReceiptReadBanner(vm: vm));
    await tester.pump();
    expect(
      find.text("This expense has a receipt that hasn't been read"),
      findsOneWidget,
    );
    expect(find.text('Read receipt'), findsOneWidget);
    await tester.tap(find.text('Hide'));
    await tester.pump();
    expect(find.text('Read receipt'), findsNothing);
  });

  testWidgets('a read that found nothing says so', (tester) async {
    final scanner = _FakeScanner();
    final vm = form(scanner);
    await pump(tester, ReceiptReadBanner(vm: vm));
    unawaited(vm.readReceipt(photo));
    await tester.pump();
    scanner.finish(null);
    await tester.pump();
    await tester.pump();
    expect(find.text("Couldn't read this receipt"), findsOneWidget);
    await tester.tap(find.text('Hide'));
    await tester.pump();
    expect(find.text("Couldn't read this receipt"), findsNothing);
  });

  group('on a phone', () {
    Future<List<String>> announced(WidgetTester tester) async {
      final out = <String>[];
      tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler(
        SystemChannels.accessibility,
        (message) async {
          final data = (message as Map)['data'] as Map;
          if (data['message'] case final String m) out.add(m);
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler(SystemChannels.accessibility, null),
      );
      return out;
    }

    testWidgets('the strip shows with the keyboard down', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final scanner = _FakeScanner();
      final vm = form(scanner);
      await pump(tester, ReceiptReadBanner(vm: vm));
      unawaited(vm.readReceipt(photo));
      await tester.pump();
      await tester.pump();
      expect(find.text('Reading receipt…'), findsOneWidget);
      scanner.finish(null);
      await tester.pump();
    });

    testWidgets('with the keyboard up the strip hides, and a screen reader '
        'still hears the read finish', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.reset);
      final spoken = await announced(tester);
      final scanner = _FakeScanner();
      final vm = form(scanner);
      await pump(tester, ReceiptReadBanner(vm: vm));
      unawaited(vm.readReceipt(photo));
      await tester.pump();
      await tester.pump();
      expect(vm.isReadingReceipt, isTrue, reason: 'reading, just not shown');
      expect(find.text('Reading receipt…'), findsNothing);

      scanner.finish(
        ReceiptRead(
          scan: ReceiptScan(
            total: ReceiptField(Decimal.parse('14.23'), ReceiptConfidence.sure),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(find.text('Filled from receipt'), findsNothing);
      expect(spoken, contains('Reading receipt…'));
      expect(
        spoken.where((m) => m.startsWith('Filled from receipt')),
        hasLength(1),
        reason: 'once, however often the strip rebuilds',
      );
    });
  });

  testWidgets('the values are what the read filled, not what the user typed '
      'since', (tester) async {
    final scanner = _FakeScanner();
    final vm = form(scanner);
    await pump(tester, ReceiptReadBanner(vm: vm));
    unawaited(vm.readReceipt(photo));
    await tester.pump();
    scanner.finish(
      ReceiptRead(
        scan: ReceiptScan(
          total: ReceiptField(Decimal.parse('14.23'), ReceiptConfidence.sure),
          vendorName: 'WHOLEFDS MKT #10234',
        ),
        vendorId: 'v1',
        vendorName: 'Whole Foods Market',
      ),
    );
    await tester.pump();
    await tester.pump();
    vm.setAmount('99');
    await tester.pump();
    expect(find.textContaining('14.23'), findsOneWidget);
    expect(find.textContaining('99'), findsNothing);
    expect(find.text('Whole Foods Market'), findsOneWidget);
    expect(find.textContaining('WHOLEFDS'), findsNothing);
  });

  testWidgets('a vendor-only read names it, and has no Undo', (tester) async {
    final scanner = _FakeScanner();
    final vm = form(scanner);
    await pump(tester, ReceiptReadBanner(vm: vm));
    unawaited(vm.readReceipt(photo));
    await tester.pump();
    scanner.finish(
      const ReceiptRead(scan: ReceiptScan(vendorName: 'Corner Deli')),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('On receipt: Corner Deli'), findsOneWidget);
    expect(find.text('Undo'), findsNothing);
    expect(find.text('Hide'), findsOneWidget);
  });

  testWidgets('a failed second read replaces the first one\'s strip', (
    tester,
  ) async {
    final scanner = _FakeScanner();
    final vm = form(scanner);
    await pump(tester, ReceiptReadBanner(vm: vm));
    unawaited(vm.readReceipt(photo));
    await tester.pump();
    scanner.finish(
      ReceiptRead(
        scan: ReceiptScan(
          total: ReceiptField(Decimal.parse('14.23'), ReceiptConfidence.sure),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    vm.addDocuments([photo2]);
    unawaited(vm.readReceipt(photo2));
    await tester.pump();
    scanner.finish(null);
    await tester.pump();
    await tester.pump();
    expect(find.text("Couldn't read this receipt"), findsOneWidget);
    expect(find.text('Filled from receipt'), findsNothing);
  });

  group('the row button', () {
    testWidgets('a photo offers Read receipt; a text file does not', (
      tester,
    ) async {
      final scanner = _FakeScanner();
      final vm = form(scanner, docs: [photo, text]);
      await tester.runAsync(() => vm.autoReadReceipt(const []));
      await pump(
        tester,
        ListenableBuilder(
          listenable: vm,
          builder: (_, _) => ExpenseEditDocumentsSection(vm: vm),
        ),
      );
      await tester.pump();
      expect(find.text('Read receipt'), findsOneWidget);

      await tester.tap(find.text('Read receipt'));
      await tester.pump();
      expect(scanner.started, 1);
      expect(find.text('Read receipt'), findsNothing, reason: 'reading now');
      scanner.finish(null);
      await tester.pump();
    });

    testWidgets('no scanner — the F-Droid build, Linux, web — no button', (
      tester,
    ) async {
      final vm = form(null);
      await pump(
        tester,
        ListenableBuilder(
          listenable: vm,
          builder: (_, _) => ExpenseEditDocumentsSection(vm: vm),
        ),
      );
      expect(find.text('Read receipt'), findsNothing);
    });
  });
}

class _FakeExpensesApi implements ExpensesApi {
  @override
  Object? noSuchMethod(Invocation i) => throw UnimplementedError();
}

/// The company formatter the strip reads; null (unset) falls back to plain
/// text.
Formatter? _bannerFormatter;

class _FakeServices implements Services {
  @override
  Formatter? formatterIfReady(String companyId) => _bannerFormatter;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeScanner implements ReceiptScanner {
  var started = 0;
  Completer<ReceiptRead?>? _pending;

  void finish(ReceiptRead? read) {
    final p = _pending;
    if (p != null && !p.isCompleted) p.complete(read);
  }

  @override
  Duration get timeout => const Duration(seconds: 15);

  @override
  Future<bool> isSupported() async => true;

  @override
  Future<ReceiptRead?> scan(UploadSource source, String companyId) {
    started++;
    _pending = Completer<ReceiptRead?>();
    return _pending!.future;
  }
}
