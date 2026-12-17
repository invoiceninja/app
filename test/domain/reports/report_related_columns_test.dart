import 'dart:convert';
import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/report_preview.dart';
import 'package:admin/domain/reports/report_column_types.dart';
import 'package:admin/domain/reports/report_csv.dart';
import 'package:admin/domain/reports/report_engine.dart';
import 'package:admin/domain/reports/report_registry.dart';
import 'package:admin/domain/reports/report_related_columns.dart';
import 'package:admin/domain/reports/report_row_currency.dart';
import 'package:admin/domain/reports/report_table_model.dart';

ReportColumn _col(String id) =>
    ReportColumn(identifier: id, displayLabel: id, type: inferColumnType(id));

void main() {
  group('the catalog', () {
    test('names only server reports that exist', () {
      for (final report in kReportRelatedColumns.keys) {
        final definition = kReportDefinitions
            .where((d) => d.identifier == report)
            .firstOrNull;
        expect(definition, isNotNull, reason: report);
        // A report built on the device has no server to ask for a column.
        expect(definition!.isLocal, isFalse, reason: report);
        expect(definition.readsAsDocument, isFalse, reason: report);
      }
    });

    test('every label is a bundled translation', () {
      // The app's own strings count: `applied_amount` is not Transifex's.
      final en = <String, dynamic>{
        for (final file in ['_app_pending.json', 'en.json'])
          ...jsonDecode(File('assets/i18n/$file').readAsStringSync())
              as Map<String, dynamic>,
      };
      for (final groups in kReportRelatedColumns.values) {
        for (final group in groups) {
          expect(en[group.labelKey], isNotNull, reason: group.labelKey);
          for (final column in group.columns) {
            expect(en[column.labelKey], isNotNull, reason: column.id);
          }
        }
      }
    });

    test('no column is offered twice on one report', () {
      for (final entry in kReportRelatedColumns.entries) {
        final ids = [
          for (final group in entry.value)
            for (final column in group.columns) column.id,
        ];
        expect(ids.toSet().length, ids.length, reason: entry.key);
      }
    });

    // `ClientDecorator::assigned_user` prints the client's creator.
    test('leaves out the client field the server gets wrong', () {
      expect(
        reportRelatedColumnIds('payment'),
        isNot(contains('client.assigned_user')),
      );
    });

    // `invoice.number` makes `PaymentExport` write a row per applied
    // invoice: only the report that declares the split may offer it.
    test('only a report that splits its rows offers a linked record', () {
      for (final report in kReportRelatedColumns.keys) {
        final split = reportRowSplit(report);
        for (final group in reportRelatedColumnGroups(report)) {
          final linked = group.columns.where(
            (c) => c.id.startsWith('invoice.') || c.id.startsWith('credit.'),
          );
          if (split == null) {
            expect(linked, isEmpty, reason: report);
            expect(group.splitsRows, isFalse, reason: report);
          } else if (linked.isNotEmpty) {
            expect(group.splitsRows, isTrue, reason: report);
            for (final c in group.columns) {
              expect(split.isOfLink(c.id), isTrue, reason: c.id);
            }
          }
        }
      }
    });

    test('Payments offers the invoices a payment was applied to', () {
      final ids = reportRelatedColumnIds('payment');
      expect(
        ids,
        containsAll([
          'invoice.number',
          'payment.applied_amount',
          'payment.applied_date',
          'payment.applied_refunded',
          'invoice.amount',
          'invoice.balance',
          'invoice.date',
          'invoice.due_date',
          'invoice.status',
          'invoice.po_number',
        ]),
      );
      // React does not offer a credit's fields on Payments.
      expect(ids.where((id) => id.startsWith('credit.')), isEmpty);
      // Blank on every row: the invoice has no `subtotal` attribute, and a
      // payment has no location.
      expect(ids, isNot(contains('invoice.subtotal')));
      expect(ids.where((id) => id.startsWith('location.')), isEmpty);
      expect(
        reportRelatedColumnIds('invoice'),
        isNot(contains('invoice.number')),
      );
    });

    // `VendorContactDecorator` reads only `$entity->contacts`, which neither
    // an expense nor a purchase order has: every row would be blank.
    test('no report offers the vendor contact', () {
      for (final report in kReportRelatedColumns.keys) {
        expect(
          reportRelatedColumnIds(
            report,
          ).where((id) => id.startsWith('vendor_contact.')),
          isEmpty,
          reason: report,
        );
      }
    });

    // A cell shows in its row's currency; a client's figures are in the
    // client's, which is the row's only on a billing document or a payment.
    test(
      'a client\'s money is offered only where the row is in its currency',
      () {
        expect(reportRelatedColumnIds('payment'), contains('client.balance'));
        expect(
          reportRelatedColumnIds('invoice_item'),
          contains('client.balance'),
        );
        for (final report in ['task', 'expense']) {
          final money = reportRelatedColumnIds(
            report,
          ).where((id) => inferColumnType(id) == ReportColumnType.money);
          expect(money, isEmpty, reason: report);
          expect(reportRelatedColumnIds(report), contains('client.city'));
        }
      },
    );

    // `ContactDecorator` falls through to the vendor's contact on an expense
    // with no client.
    test('the expense report offers no client contact', () {
      final ids = reportRelatedColumnIds('expense');
      expect(ids, contains('client.city'));
      expect(ids.where((id) => id.startsWith('contact.')), isEmpty);
    });
  });

  group('a payment split into a row per applied invoice', () {
    final split = reportRowSplit('payment')!;

    ReportNumberCell money(String v) =>
        ReportNumberCell(value: Decimal.parse(v), isMoney: true);
    ReportStringCell text(String v) =>
        ReportStringCell(value: v, displayValue: v);

    // Payment P1 of 100 paid invoices 0001 (60) and 0002 (40); P2 of 50
    // paid 0003. Both are Acme's.
    final columns = [
      _col('client.name'),
      _col('payment.number'),
      _col('payment.amount'),
      _col('payment.refunded'),
      ReportColumn(
        identifier: 'invoice.number',
        displayLabel: 'Invoice Invoice Number',
        type: inferColumnType('invoice.number'),
      ),
      _col('invoice.amount'),
      _col('payment.applied_amount'),
    ];
    ReportRow row(
      String id,
      String number,
      String amount,
      String invoice,
      String invoiceAmount,
      String applied,
    ) => ReportRow(
      recordWire: 'payment',
      recordId: id,
      cells: [
        text('Acme'),
        text(number),
        money(amount),
        money('0'),
        text(invoice),
        money(invoiceAmount),
        money(applied),
      ],
    );
    final fanned = ReportPreview(
      columns: columns,
      rows: [
        row('P1', '0001', '100', 'INV-1', '60', '60'),
        row('P1', '0001', '100', 'INV-2', '500', '40'),
        row('P2', '0002', '50', 'INV-3', '50', '50'),
      ],
    );
    ReportPreview read(ReportPreview preview) => withRelatedColumnsUntotalled(
      withRowSplitGrain(preview, 'payment'),
      reportRelatedRepeatedIds('payment'),
    );
    ReportView compute(ReportPreview preview, [ReportUiState? ui]) =>
        const ReportEngine().compute(
          preview: preview,
          ui: ui ?? const ReportUiState(),
          exchangeRates: const {},
          companyCurrencyId: '1',
        );

    test('an invoice column is sent with the invoice number', () {
      expect(split.withTrigger(['payment.amount', 'invoice.amount']), [
        'payment.amount',
        'invoice.number',
        'invoice.amount',
      ]);
      expect(split.withTrigger(['payment.applied_amount']), [
        'invoice.number',
        'payment.applied_amount',
      ]);
      // Already split, or nothing that needs it.
      expect(split.withTrigger(['credit.number', 'invoice.amount']), [
        'credit.number',
        'invoice.amount',
      ]);
      expect(split.withTrigger(['payment.amount', 'client.city']), [
        'payment.amount',
        'client.city',
      ]);
    });

    test('the payment\'s own figures count once, the applied amount per '
        'row, and the invoice\'s amount not at all', () {
      final out = read(fanned);
      ReportAggregation of(String id) => out.columns
          .firstWhere((c) => c.identifier == id)
          .effectiveAggregation;
      expect(of('payment.amount'), ReportAggregation.oncePerRecord);
      expect(of('payment.refunded'), ReportAggregation.oncePerRecord);
      expect(of('payment.applied_amount'), ReportAggregation.sum);
      // An invoice paid by two payments would repeat its amount on both.
      expect(of('invoice.amount'), ReportAggregation.none);
      expect(reportRowsAreSplit(out, 'payment'), isTrue);

      final view = compute(out);
      expect(view.rows, hasLength(3));
      // Not 250.
      expect(view.grandTotalsByCurrency['payment.amount'], {
        '': Decimal.fromInt(150),
      });
      expect(view.grandTotalsByCurrency['payment.applied_amount'], {
        '': Decimal.fromInt(150),
      });
      expect(view.grandTotalsByCurrency.containsKey('invoice.amount'), isFalse);
    });

    test('a group counts the payment once too', () {
      final view = compute(
        read(fanned),
        const ReportUiState(group: 'client.name'),
      );
      final acme = view.groups.single;
      expect(acme.count, 3);
      expect(acme.numericTotals['payment.amount'], {'': Decimal.fromInt(150)});
      expect(acme.numericTotals['payment.applied_amount'], {
        '': Decimal.fromInt(150),
      });

      // Grouped by invoice, each invoice's group holds its payment whole.
      final byInvoice = compute(
        read(fanned),
        const ReportUiState(group: 'invoice.number'),
      );
      expect(
        {
          for (final g in byInvoice.groups)
            g.key: g.numericTotals['payment.amount']![''],
        },
        {
          'INV-1': Decimal.fromInt(100),
          'INV-2': Decimal.fromInt(100),
          'INV-3': Decimal.fromInt(50),
        },
      );
      expect(byInvoice.grandTotalsByCurrency['payment.amount'], {
        '': Decimal.fromInt(150),
      });
    });

    test('the file of the view carries the invoice of each row, and its '
        'group totals count the payment once', () {
      final rowsCsv = buildReportCsv(
        view: compute(read(fanned)),
        groupLabel: (k) => k,
      );
      final lines = const LineSplitter().convert(rowsCsv);
      expect(lines.first, contains('Invoice Number'));
      expect(lines.first, isNot(contains('Invoice Invoice Number')));
      expect(lines[1], contains('INV-1'));
      expect(lines[2], contains('INV-2'));
      expect(lines[2], contains('40'));

      final totalsCsv = buildReportCsv(
        view: compute(read(fanned), const ReportUiState(group: 'client.name')),
        groupLabel: (k) => k,
        summary: true,
      );
      final totals = const LineSplitter().convert(totalsCsv);
      final header = totals.first.split(',');
      final acme = totals[1].split(',');
      expect(acme[header.indexOf('payment.amount')], '150');
      expect(acme[header.indexOf('payment.applied_amount')], '150');
    });

    test('the table marks the rows that repeat a payment', () {
      final lines = buildReportTableLines(
        compute(read(fanned)),
      ).cast<ReportTableRowLine>();
      expect([for (final l in lines) l.repeatsRecord], [false, true, false]);
    });

    test('unsplit, the applied columns the server leaves blank are taken '
        'out, and nothing else changes', () {
      final plain = ReportPreview(
        columns: [
          _col('payment.amount'),
          _col('payment.applied_date'),
          _col('payment.applied_amount'),
          _col('payment.applied_refunded'),
          _col('payment.applied'),
        ],
        rows: [
          ReportRow(
            recordId: 'P1',
            cells: [
              money('100'),
              const ReportStringCell(value: ''),
              const ReportStringCell(value: ''),
              const ReportStringCell(value: ''),
              money('100'),
            ],
          ),
        ],
      );
      final out = read(plain);
      expect(
        [for (final c in out.columns) c.identifier],
        ['payment.amount', 'payment.applied'],
      );
      expect(out.rows.single.cells, hasLength(2));
      expect(out.columns.first.effectiveAggregation, ReportAggregation.sum);
      expect(reportRowsAreSplit(out, 'payment'), isFalse);
      // Another report's result is not read this way.
      expect(identical(withRowSplitGrain(fanned, 'invoice'), fanned), isTrue);
    });
  });

  group('withRelatedColumnsUntotalled', () {
    final preview = ReportPreview(
      columns: [
        _col('payment.amount'),
        _col('client.balance'),
        _col('client.city'),
      ],
      rows: [
        ReportRow(
          cells: [
            ReportNumberCell(value: Decimal.fromInt(10), isMoney: true),
            ReportNumberCell(value: Decimal.fromInt(500), isMoney: true),
            const ReportStringCell(value: 'Paris'),
          ],
        ),
      ],
    );

    test('a client figure is shown per row and never added up', () {
      final out = withRelatedColumnsUntotalled(
        preview,
        reportRelatedRepeatedIds('payment'),
      );
      expect(out.columns[1].effectiveAggregation, ReportAggregation.none);
      // The row's own amount is still totalled.
      expect(out.columns[0].effectiveAggregation, ReportAggregation.sum);
      expect(out.columns[2], preview.columns[2]);
    });

    test('a report with nothing to add is passed through', () {
      expect(
        identical(withRelatedColumnsUntotalled(preview, {}), preview),
        isTrue,
      );
    });
  });

  group('the row currency', () {
    // An exact `currency_id` tail outranks `payment.currency`, so an added
    // client currency would take over the payment report's amounts.
    test('an added related currency does not name the row currency', () {
      final columns = [_col('payment.currency'), _col('client.currency_id')];
      expect(reportCurrencyColumnIndex(columns), 1);
      expect(
        reportCurrencyColumnIndex(columns, ignoring: {'client.currency_id'}),
        0,
      );
    });
  });
}
