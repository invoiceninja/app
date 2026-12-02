import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/domain/billing/invitation.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/models/value/datetime_format.dart';
import 'package:admin/data/repositories/_repository_helpers.dart';
import 'package:admin/domain/billing/totals_calculator.dart';
import 'package:admin/ui/features/billing_shared/edit/billing_service_dates_field.dart';
import 'package:admin/ui/features/billing_shared/edit/e_invoice_fields_tab.dart';
import 'package:admin/ui/features/billing_shared/view_models/billing_doc_edit_view_model.dart';
import 'package:admin/ui/core/widgets/in_date_field.dart';
import 'package:admin/utils/formatting.dart';

import '../../../../_localization_helper.dart';

/// invoiceninja/app#224: the date of service sits on the Details card for
/// every company. Collapsed to a link on a phone unless the company files
/// e-invoices or the document has a date; a lone Until stays where it was typed; two dates
/// store a period.
class _Doc {
  const _Doc(this.eInvoice);
  final Map<String, dynamic>? eInvoice;
}

class _FakeVm extends GenericBillingDocEditViewModel<_Doc> {
  _FakeVm(Map<String, dynamic>? seed) : super(initialDraft: _Doc(seed));

  @override
  List<LineItem> lineItemsOf(_Doc d) => const [];
  @override
  _Doc copyWithLineItems(_Doc d, List<LineItem> items) => d;
  @override
  List<Invitation> invitationsOf(_Doc d) => const [];
  @override
  _Doc copyWithInvitations(_Doc d, List<Invitation> inv) => d;
  @override
  String clientIdOf(_Doc d) => '';
  @override
  _Doc copyWithClientId(_Doc d, String clientId) => d;
  @override
  Map<String, dynamic>? eInvoiceOf(_Doc d) => d.eInvoice;
  @override
  _Doc copyWithEInvoice(_Doc d, Map<String, dynamic>? e) => _Doc(e);
  @override
  _Doc copyWithStampedTotals(
    _Doc d, {
    required Decimal amount,
    required Decimal taxAmount,
  }) => d;
  @override
  BillingTotalsInput totalsInputOf(_Doc d) => BillingTotalsInput(
    lineItems: const [],
    discount: Decimal.zero,
    isAmountDiscount: false,
    usesInclusiveTaxes: false,
  );
  @override
  Future<SaveResult<_Doc>> performSave() async =>
      SaveResult(entity: draft, outboxRowId: 1);
}

final _iso = Formatter(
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
  dateFormats: const {'X': DatetimeFormat(id: 'X', format: 'yyyy-MM-dd')},
);

Future<void> _pump(
  WidgetTester tester,
  _FakeVm vm, {
  required bool collapsible,
}) => tester.pumpWidget(
  MaterialApp(
    theme: buildInTheme(InTheme.light),
    localizationsDelegates: kTestLocalizationsDelegates,
    supportedLocales: kTestSupportedLocales,
    home: Scaffold(
      body: SizedBox(
        width: 400,
        child: ListenableBuilder(
          listenable: vm,
          builder: (context, _) => BillingServiceDatesField<_Doc>(
            vm: vm,
            collapsible: collapsible,
            formatter: _iso,
          ),
        ),
      ),
    ),
  ),
);

Future<void> _type(WidgetTester tester, String key, String text) async {
  await tester.enterText(
    find.descendant(
      of: find.byKey(ValueKey(key)),
      matching: find.byType(TextField),
    ),
    text,
  );
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
}

String _text(WidgetTester tester, String key) => tester
    .widget<TextField>(
      find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.byType(TextField),
      ),
    )
    .controller!
    .text;

void main() {
  const from = 'service-date-from';
  const to = 'service-date-to';

  testWidgets('a collapsible empty pair shows the link', (tester) async {
    final vm = _FakeVm(null);
    await _pump(tester, vm, collapsible: true);
    expect(find.text('Add date of service'), findsOneWidget);
    expect(find.byKey(const ValueKey(from)), findsNothing);

    await tester.tap(find.text('Add date of service'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey(from)), findsOneWidget);
    expect(find.byKey(const ValueKey(to)), findsOneWidget);
  });

  testWidgets('not collapsible, or a stored date, shows the fields at once', (
    tester,
  ) async {
    await _pump(tester, _FakeVm(null), collapsible: false);
    expect(find.byKey(const ValueKey(from)), findsOneWidget);
    expect(find.text('Add date of service'), findsNothing);

    await _pump(
      tester,
      _FakeVm({
        'Invoice': {
          'Delivery': [
            {'ActualDeliveryDate': '2026-11-01'},
          ],
        },
      }),
      collapsible: true,
    );
    expect(_text(tester, from), '2026-11-01');
  });

  testWidgets('one date is the delivery date, two dates the period', (
    tester,
  ) async {
    final vm = _FakeVm(null);
    await _pump(tester, vm, collapsible: false);

    await _type(tester, from, '2026-11-01');
    expect(vm.draft.eInvoice, {
      'Invoice': {
        'Delivery': [
          {'ActualDeliveryDate': '2026-11-01'},
        ],
      },
    });

    await _type(tester, to, '2026-11-30');
    expect(vm.draft.eInvoice, {
      'Invoice': {
        'InvoicePeriod': [
          {'StartDate': '2026-11-01', 'EndDate': '2026-11-30'},
        ],
      },
    });
  });

  testWidgets('a lone Until stays in Until', (tester) async {
    final vm = _FakeVm(null);
    await _pump(tester, vm, collapsible: false);

    await _type(tester, to, '2026-11-30');
    expect(_text(tester, to), '2026-11-30');
    expect(_text(tester, from), '');
    expect(
      vm.readEInvoicePath(vm.draft, const [
        'Invoice',
        'Delivery',
        0,
        'ActualDeliveryDate',
      ]),
      '2026-11-30',
    );
  });

  testWidgets('a period that ends before it starts says so', (tester) async {
    final vm = _FakeVm(null);
    await _pump(tester, vm, collapsible: false);
    await _type(tester, from, '2026-11-30');
    await _type(tester, to, '2026-11-01');
    expect(find.text('Before the start'), findsOneWidget);
  });

  testWidgets('the flat keys older builds wrote are cleared on a write', (
    tester,
  ) async {
    final vm = _FakeVm({'actual_delivery_date': '2026-11-01'});
    await _pump(tester, vm, collapsible: true);
    expect(_text(tester, from), '2026-11-01');

    await _type(tester, to, '2026-11-30');
    expect(vm.draft.eInvoice, {
      'Invoice': {
        'InvoicePeriod': [
          {'StartDate': '2026-11-01', 'EndDate': '2026-11-30'},
        ],
      },
    });
  });

  testWidgets('clearing both dates keeps the fields open', (tester) async {
    final vm = _FakeVm({
      'Invoice': {
        'Delivery': [
          {'ActualDeliveryDate': '2026-11-01'},
        ],
      },
    });
    await _pump(tester, vm, collapsible: true);
    await _type(tester, from, '');
    expect(vm.draft.eInvoice, isNull);
    expect(find.byKey(const ValueKey(from)), findsOneWidget);
    expect(find.text('Add date of service'), findsNothing);
  });

  group("a recurring invoice's period template", () {
    const path = ['Invoice', 'InvoicePeriod', 0, 'Description'];

    Future<void> pumpTab(WidgetTester tester, _FakeVm vm) => tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: ListenableBuilder(
            listenable: vm,
            builder: (context, _) => EInvoiceFieldsTab<_Doc>(
              vm: vm,
              entityKind: EInvoiceEntityKind.recurringInvoice,
            ),
          ),
        ),
      ),
    );

    Finder box(String label) => find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == label,
    );

    testWidgets(
      'only a complete pair is written; half waits in the flat keys',
      (tester) async {
        final vm = _FakeVm(null);
        await pumpTab(tester, vm);
        // No delivery date: the server never copies it onto generated invoices.
        expect(find.byType(InDateField), findsNothing);

        await tester.enterText(box('Start Date'), 'first day of last month');
        await tester.pump();
        expect(vm.readEInvoicePath(vm.draft, path), isNull);
        expect(vm.draft.eInvoice, {
          'invoice_period_start': 'first day of last month',
        });

        await tester.enterText(box('End Date'), 'last day of last month');
        await tester.pump();
        expect(vm.draft.eInvoice, {
          'Invoice': {
            'InvoicePeriod': [
              {'Description': 'first day of last month|last day of last month'},
            ],
          },
        });

        await tester.enterText(box('Start Date'), '');
        await tester.enterText(box('End Date'), '');
        await tester.pump();
        expect(vm.draft.eInvoice, isNull);
      },
    );

    testWidgets('a stored template and a legacy ISO pair both read back', (
      tester,
    ) async {
      await pumpTab(
        tester,
        _FakeVm({
          'Invoice': {
            'InvoicePeriod': [
              {'Description': '2026-11-01|2026-11-30'},
            ],
          },
        }),
      );
      expect(find.text('2026-11-01'), findsOneWidget);
      expect(find.text('2026-11-30'), findsOneWidget);
    });
  });
}
