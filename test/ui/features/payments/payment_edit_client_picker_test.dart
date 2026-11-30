// A new payment's Client field is the shared server-searching one
// (`ClientPickerFieldWithCreate`), as on every other form. It was a
// `SearchableDropdownField` over every client, made inside `build`, so each
// keystroke in the form re-read and re-decoded the whole client list — slow on
// a large account (5,000 clients) on a slow laptop.
//
// Switching client once invoices are allocated still asks first, and backing
// out keeps the client the payment had. Against a real `Services` graph and
// local database; the harness is `test/_support/record_screen_harness.dart`.

import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/payment.dart';
import 'package:admin/ui/core/widgets/client_picker_field.dart';
import 'package:admin/ui/core/widgets/searchable_dropdown_field.dart';
import 'package:admin/ui/features/payments/view_models/payment_edit_view_model.dart';
import 'package:admin/ui/features/payments/views/payment_edit_screen.dart';

import '../../../_support/record_screen_harness.dart';

Future<void> _seed(Services services, {bool allocated = false}) async {
  for (final c in const [
    ClientApi(
      id: 'c1',
      name: 'Acme Corporation',
      displayName: 'Acme Corporation',
      updatedAt: 1710000000,
      createdAt: 1700000000,
    ),
    ClientApi(
      id: 'c2',
      name: 'Globex',
      displayName: 'Globex',
      updatedAt: 1710000000,
      createdAt: 1700000000,
    ),
  ]) {
    await services.clients.applyUpdateResponse(
      companyId: 'co1',
      serverResponse: c,
    );
  }
  await services.invoices.applyUpdateResponse(
    companyId: 'co1',
    serverResponse: const InvoiceApi(
      id: 'i1',
      number: '0001',
      clientId: 'c1',
      statusId: '2',
      amount: 120,
      balance: 120,
      date: '2026-11-01',
      updatedAt: 1710000000,
      createdAt: 1700000000,
    ),
  );
  services.stageCreateDraft(
    '/payments',
    emptyPayment().copyWith(
      clientId: 'c1',
      paymentables: [
        if (allocated)
          Paymentable(
            invoiceId: 'i1',
            amount: Decimal.parse('120'),
            refunded: Decimal.zero,
          ),
      ],
    ),
  );
}

Finder _clientField() => find.widgetWithText(TextField, 'Client');

TextField _clientText(WidgetTester tester) => tester.widget<TextField>(
  find.descendant(
    of: find.byType(ClientPickerField),
    matching: find.byType(TextField),
  ),
);

Future<void> _pick(
  WidgetTester tester,
  RecordScreen screen,
  String name,
) async {
  await tester.tap(_clientField());
  await screen.untilFound(find.text(name), 'the client options');
  await tester.tap(find.text(name).last);
  await screen.quiet();
}

void main() {
  recordScreenTest(
    'a new payment picks its client with the searching client field',
    seed: _seed,
    screen: () => const PaymentEditScreen(),
    ready: _clientField,
    body: (tester, screen) async {
      expect(find.byType(ClientPickerField), findsOneWidget);
      expect(find.byType(SearchableDropdownField<Client>), findsNothing);
      await screen.untilFound(
        find.widgetWithText(TextField, 'Acme Corporation'),
        'the staged client by name',
      );
    },
  );

  recordScreenTest(
    'switching client with an invoice allocated asks, and Cancel keeps it',
    seed: (services) => _seed(services, allocated: true),
    screen: () => const PaymentEditScreen(),
    ready: _clientField,
    body: (tester, screen) async {
      await screen.untilFound(
        find.widgetWithText(TextField, 'Acme Corporation'),
        'the staged client by name',
      );
      await _pick(tester, screen, 'Globex');
      expect(find.text('Change client?'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await screen.quiet();
      expect(find.text('Change client?'), findsNothing);
      // The field shows the client the payment still holds, not the one the
      // user backed out of.
      expect(_clientText(tester).controller!.text, 'Acme Corporation');

      await _pick(tester, screen, 'Globex');
      await tester.tap(find.text('Continue'));
      await screen.quiet();
      expect(_clientText(tester).controller!.text, 'Globex');
    },
  );

  // Backing out remounts the field on the client the payment still holds; the
  // dialog's return could only restore focus to the field it replaced, so a
  // keyboard user was left starting again from the top of the form.
  recordScreenTest(
    'backing out of a client switch gives the field its focus back',
    seed: (services) => _seed(services, allocated: true),
    screen: () => const PaymentEditScreen(),
    ready: _clientField,
    body: (tester, screen) async {
      await screen.untilFound(
        find.widgetWithText(TextField, 'Acme Corporation'),
        'the staged client by name',
      );
      await _pick(tester, screen, 'Globex');
      await tester.tap(find.text('Cancel'));
      await screen.quiet();

      final field = _clientText(tester);
      expect(field.focusNode!.hasFocus, isTrue);
      // Focused only once its name was in: a focused field is never synced.
      expect(field.controller!.text, 'Acme Corporation');
      // Focus only: the client list does not open over the form, as it would
      // for a tap — the user is going on with the payment.
      expect(find.text('Globex'), findsNothing);
    },
  );
}
