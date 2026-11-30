import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/models/value/datetime_format.dart';
import 'package:admin/ui/features/payments/widgets/payment_apply.dart';
import 'package:admin/utils/formatting.dart';

import '../../../../_localization_helper.dart';

/// The Apply dialog opens at once on the cached invoice and keeps Apply off
/// until the background check confirms it (docs/entering-a-payment.md § The
/// Apply dialog opens at once).
void main() {
  final formatter = Formatter(
    settings: const CompanyFormatSettings(
      currencyId: '1',
      countryId: '840',
      dateFormatId: 'X',
      useCommaAsDecimalPlace: false,
      showCurrencyCode: false,
      enableMilitaryTime: false,
      locale: '',
    ),
    currencies: const {},
    countries: const {},
    dateFormats: const {'X': DatetimeFormat(id: 'X', format: 'd/MMM/yyyy')},
  );

  Invoice invoice(String number, String balance) => Invoice.fromApi(
    InvoiceApi(
      id: 'id_$number',
      number: number,
      statusId: '2',
      amount: balance,
      balance: balance,
      clientId: 'c1',
      date: '2026-01-01',
    ),
  );

  /// Opens the dialog; returns what it popped once it closes.
  Future<Completer<Invoice?>> open(
    WidgetTester tester, {
    required Invoice? cached,
    required Future<Invoice?> check,
  }) async {
    final popped = Completer<Invoice?>();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => popped.complete(
                await showDialog<Invoice>(
                  context: context,
                  builder: (_) => ApplyPaymentDialog(
                    cached: cached,
                    check: check,
                    unapplied: Decimal.parse('40'),
                    currencyId: '1',
                    formatter: formatter,
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    // One frame: the dialog must be there before the check answers.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    return popped;
  }

  FilledButton applyButton(WidgetTester tester) =>
      tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Apply'));

  testWidgets(
    'opens at once on the cached invoice, Apply off while it checks',
    (tester) async {
      final check = Completer<Invoice?>();
      final popped = await open(
        tester,
        cached: invoice('INV-1', '100'),
        check: check.future,
      );
      expect(find.text('#INV-1'), findsOneWidget);
      expect(find.text('Checking the balance…'), findsOneWidget);
      expect(applyButton(tester).onPressed, isNull);

      check.complete(invoice('INV-1', '100'));
      await tester.pump();
      expect(find.text('Checking the balance…'), findsNothing);
      expect(applyButton(tester).onPressed, isNotNull);

      await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
      await tester.pump(const Duration(milliseconds: 300));
      expect((await popped.future)?.number, 'INV-1');
    },
  );

  testWidgets('moves to the invoice the check confirms', (tester) async {
    final check = Completer<Invoice?>();
    await open(tester, cached: invoice('INV-1', '100'), check: check.future);
    // INV-1 was paid since it was cached; INV-2 is the oldest unpaid now.
    check.complete(invoice('INV-2', '25'));
    await tester.pump();
    expect(find.text('#INV-1'), findsNothing);
    expect(find.text('#INV-2'), findsOneWidget);
    expect(applyButton(tester).onPressed, isNotNull);
  });

  testWidgets('a check that cannot run (offline) allows the cached invoice', (
    tester,
  ) async {
    final check = Completer<Invoice?>();
    await open(tester, cached: invoice('INV-1', '100'), check: check.future);
    check.completeError(Exception('offline'));
    await tester.pump();
    expect(find.text('#INV-1'), findsOneWidget);
    expect(
      find.textContaining('The balance could not be checked'),
      findsOneWidget,
    );
    expect(applyButton(tester).onPressed, isNotNull);
  });

  testWidgets('nothing unpaid after the check: says so, Apply stays off', (
    tester,
  ) async {
    final check = Completer<Invoice?>();
    await open(tester, cached: invoice('INV-1', '100'), check: check.future);
    check.complete(null);
    await tester.pump();
    expect(find.text('#INV-1'), findsNothing);
    expect(find.text('No unpaid invoices'), findsOneWidget);
    expect(applyButton(tester).onPressed, isNull);
  });

  testWidgets('no cached invoice: opens checking, and an offline failure '
      'leaves nothing to apply', (tester) async {
    final check = Completer<Invoice?>();
    await open(tester, cached: null, check: check.future);
    expect(find.text('Checking the balance…'), findsOneWidget);
    expect(applyButton(tester).onPressed, isNull);
    check.completeError(Exception('offline'));
    await tester.pump();
    expect(applyButton(tester).onPressed, isNull);
  });

  testWidgets('a stale pick asks to try again', (tester) async {
    final check = Completer<Invoice?>();
    await open(tester, cached: invoice('INV-1', '100'), check: check.future);
    check.completeError(const StaleApplyTargetsException());
    await tester.pump();
    expect(find.text('#INV-1'), findsNothing);
    expect(applyButton(tester).onPressed, isNull);
  });
}
