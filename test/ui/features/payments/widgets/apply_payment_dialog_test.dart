import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter/services.dart';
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

  /// Opens the dialog over a check that answers with [checks], one per run
  /// ([cachedPaid]: whether its re-read found the cached invoice paid);
  /// returns what the dialog popped once it closes.
  Future<Completer<Invoice?>> open(
    WidgetTester tester, {
    required Invoice? cached,
    required List<Completer<Invoice?>> checks,
    bool cachedPaid = false,
  }) async {
    var runs = 0;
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
                    check: () => checks[runs++].future.then(
                      (i) => ApplyTargetCheck(i, cachedPaid: cachedPaid),
                    ),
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
    // The dialog must be there before the check answers.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    return popped;
  }

  /// Captures what is announced to a screen reader from here on.
  List<String> announcements(WidgetTester tester) {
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
      () => tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler(
        SystemChannels.accessibility,
        null,
      ),
    );
    return out;
  }

  FilledButton primary(WidgetTester tester, String label) =>
      tester.widget<FilledButton>(find.widgetWithText(FilledButton, label));

  testWidgets(
    'opens at once on the cached invoice, Apply off while it checks',
    (tester) async {
      final check = Completer<Invoice?>();
      final popped = await open(
        tester,
        cached: invoice('INV-1', '100'),
        checks: [check],
      );
      expect(find.text('#INV-1'), findsOneWidget);
      expect(find.text('Checking the balance…'), findsOneWidget);
      expect(primary(tester, 'Apply').onPressed, isNull);

      final announced = announcements(tester);
      check.complete(invoice('INV-1', '100'));
      await tester.pump();
      expect(find.text('Checking the balance…'), findsNothing);
      // Nothing visible changes but Apply, so the check finishing is said.
      expect(announced, ['Balance checked']);
      expect(primary(tester, 'Apply').onPressed, isNotNull);

      await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
      await tester.pump(const Duration(milliseconds: 300));
      expect((await popped.future)?.number, 'INV-1');
    },
  );

  testWidgets('the status line is a live region, so the result is announced', (
    tester,
  ) async {
    final check = Completer<Invoice?>();
    await open(tester, cached: invoice('INV-1', '100'), checks: [check]);
    final live = find.byWidgetPredicate(
      (w) =>
          w is Semantics &&
          (w.properties.liveRegion ?? false) &&
          // Its own node, so the region is the status line alone.
          w.container,
    );
    expect(
      find.descendant(of: live, matching: find.text('Checking the balance…')),
      findsOneWidget,
    );
    check.completeError(Exception('offline'));
    await tester.pump();
    expect(
      find.descendant(
        of: live,
        matching: find.textContaining('The balance could not be checked'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('moves to the invoice the check confirms, and says the cached '
      'one was paid once the re-read shows it', (tester) async {
    final check = Completer<Invoice?>();
    await open(
      tester,
      cached: invoice('0042', '100'),
      checks: [check],
      cachedPaid: true,
    );
    final announced = announcements(tester);
    // #0042 was paid since it was cached; INV-2 is the oldest unpaid now.
    check.complete(invoice('INV-2', '25'));
    await tester.pump();
    expect(find.text('#0042'), findsNothing);
    expect(find.text('#INV-2'), findsOneWidget);
    expect(
      find.text('#0042 was paid since. This is the next oldest.'),
      findsOneWidget,
    );
    expect(primary(tester, 'Apply').onPressed, isNotNull);
    // The live region carries this change; no second announcement.
    expect(announced, isEmpty);
  });

  testWidgets('a different invoice not proven paid: no "paid since" claim', (
    tester,
  ) async {
    final check = Completer<Invoice?>();
    await open(tester, cached: invoice('0042', '100'), checks: [check]);
    // The check found an older unpaid invoice the device never cached; #0042
    // may well still be unpaid.
    check.complete(invoice('INV-0', '25'));
    await tester.pump();
    expect(find.text('#INV-0'), findsOneWidget);
    expect(find.textContaining('was paid since'), findsNothing);
    expect(
      find.text('#0042 is no longer the oldest unpaid invoice.'),
      findsOneWidget,
    );
    expect(primary(tester, 'Apply').onPressed, isNotNull);
  });

  testWidgets('a check that cannot run (offline) allows the cached invoice', (
    tester,
  ) async {
    final check = Completer<Invoice?>();
    await open(tester, cached: invoice('INV-1', '100'), checks: [check]);
    check.completeError(Exception('offline'));
    await tester.pump();
    expect(find.text('#INV-1'), findsOneWidget);
    expect(
      find.text(
        'The balance could not be checked. The server will check it when '
        'this change syncs.',
      ),
      findsOneWidget,
    );
    expect(primary(tester, 'Apply').onPressed, isNotNull);
  });

  testWidgets('nothing unpaid after the check: says so, Apply stays off', (
    tester,
  ) async {
    final check = Completer<Invoice?>();
    await open(tester, cached: invoice('INV-1', '100'), checks: [check]);
    check.complete(null);
    await tester.pump();
    expect(find.text('#INV-1'), findsNothing);
    expect(find.text('No unpaid invoices'), findsOneWidget);
    expect(primary(tester, 'Apply').onPressed, isNull);
  });

  testWidgets('nothing cached and offline: says so, and Retry checks again', (
    tester,
  ) async {
    final first = Completer<Invoice?>();
    final second = Completer<Invoice?>();
    await open(tester, cached: null, checks: [first, second]);
    // No balance on screen yet, so not "checking the balance".
    expect(find.text('Looking for an unpaid invoice…'), findsOneWidget);
    expect(primary(tester, 'Apply').onPressed, isNull);

    first.completeError(Exception('offline'));
    await tester.pump();
    expect(
      find.text(
        'No unpaid invoice is saved on this device. Connect and try again.',
      ),
      findsOneWidget,
    );
    expect(find.widgetWithText(FilledButton, 'Apply'), findsNothing);

    await tester.tap(find.widgetWithText(FilledButton, 'Retry'));
    await tester.pump();
    expect(find.text('Looking for an unpaid invoice…'), findsOneWidget);

    second.complete(invoice('INV-7', '60'));
    await tester.pump();
    expect(find.text('#INV-7'), findsOneWidget);
    expect(primary(tester, 'Apply').onPressed, isNotNull);
  });

  testWidgets('a stale pick asks to try again, with Retry', (tester) async {
    final check = Completer<Invoice?>();
    await open(tester, cached: invoice('INV-1', '100'), checks: [check]);
    check.completeError(const StaleApplyTargetsException());
    await tester.pump();
    expect(find.text('#INV-1'), findsNothing);
    expect(primary(tester, 'Retry').onPressed, isNotNull);
  });
}
