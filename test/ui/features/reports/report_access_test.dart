import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/domain/reports/report_registry.dart';
import 'package:admin/ui/features/reports/helpers/report_access.dart';

AuthCompany _company({
  int enabledExpenseTaxRates = 0,
  String permissions = '',
  bool isAdmin = true,
}) => AuthCompany(
  id: 'co',
  name: 'Acme',
  displayName: 'Acme',
  permissions: permissions,
  isAdmin: isAdmin,
  isOwner: false,
  // Every module on — the server's usual mask.
  enabledModules: 32767,
  enabledExpenseTaxRates: enabledExpenseTaxRates,
);

void main() {
  group('the Expense Tax report', () {
    final report = reportDefinitionFor('expense_tax');

    test('is listed only when expenses carry taxes', () {
      expect(canOpenReport(report, _company()), isFalse);
      expect(
        availableReports(_company()).map((d) => d.identifier),
        isNot(contains('expense_tax')),
      );
      for (final n in const [1, 2, 3]) {
        expect(
          canOpenReport(report, _company(enabledExpenseTaxRates: n)),
          isTrue,
          reason: '$n tax rates',
        );
      }
      // Nor reachable by its address.
      expect(openableReport('expense_tax', _company()), isNull);
    });

    test('needs the view-expense permission', () {
      expect(
        canOpenReport(
          report,
          _company(
            enabledExpenseTaxRates: 1,
            isAdmin: false,
            permissions: 'view_reports',
          ),
        ),
        isFalse,
      );
      expect(
        canOpenReport(
          report,
          _company(
            enabledExpenseTaxRates: 1,
            isAdmin: false,
            permissions: 'view_expense',
          ),
        ),
        isTrue,
      );
    });

    test('the Expenses report does not depend on expense taxes', () {
      expect(canOpenReport(reportDefinitionFor('expense'), _company()), isTrue);
    });

    test('sits after the Expenses report in the gallery', () {
      final order = reportsInGalleryOrder(
        availableReports(_company(enabledExpenseTaxRates: 1)),
      ).map((d) => d.identifier).toList();
      expect(order.indexOf('expense_tax'), order.indexOf('expense') + 1);
    });
  });
}
