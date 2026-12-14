// The recurring expense form's Payment card: "Mark paid" reveals the payment
// type and the transaction reference, which the view model had setters for
// and no widget called (FEATURES: recurring expense payment fields).

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/value/payment_type.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/company_repository.dart';
import 'package:admin/data/repositories/recurring_expense_repository.dart';
import 'package:admin/data/repositories/statics_repository.dart';
import 'package:admin/data/services/companies_api.dart';
import 'package:admin/data/services/recurring_expenses_api.dart';
import 'package:admin/ui/features/recurring_expenses/view_models/recurring_expense_edit_view_model.dart';
import 'package:admin/ui/features/recurring_expenses/widgets/edit/recurring_expense_edit_payment_section.dart';

import '../../../../_localization_helper.dart';

class _StubCompanyRepo extends CompanyRepository {
  _StubCompanyRepo({required super.db}) : super(api: _UnusedCompanies());
  final _controller = StreamController<Company?>.broadcast();

  @override
  Stream<Company?> watchCompany(String companyId) {
    Future.microtask(() {
      if (!_controller.isClosed) _controller.add(const Company(id: 'co'));
    });
    return _controller.stream;
  }
}

class _UnusedCompanies implements CompaniesApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Unused implements RecurringExpensesApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeStatics implements StaticsRepository {
  @override
  Map<String, PaymentType> get paymentTypes => const {
    '1': PaymentType(id: '1', name: 'Bank Transfer'),
    '5': PaymentType(id: '5', name: 'Credit Card'),
  };

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeAuth implements AuthRepository {
  @override
  ValueListenable<AuthSession?> get session => ValueNotifier(null);
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeServices implements Services {
  _FakeServices(this.company);
  @override
  final CompanyRepository company;
  @override
  final StaticsRepository statics = _FakeStatics();
  @override
  final AuthRepository auth = _FakeAuth();
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  Future<RecurringExpenseEditViewModel> pump(WidgetTester tester) async {
    final vm = RecurringExpenseEditViewModel(
      repo: RecurringExpenseRepository(db: db, api: _Unused()),
      companyId: 'co',
    );
    addTearDown(vm.dispose);
    await tester.pumpWidget(
      Provider<Services>.value(
        value: _FakeServices(_StubCompanyRepo(db: db)),
        child: MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: Scaffold(
            body: ListenableBuilder(
              listenable: vm,
              builder: (_, _) => RecurringExpenseEditPaymentSection(vm: vm),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return vm;
  }

  testWidgets('Mark paid reveals the payment type and the transaction '
      'reference, and no payment date', (tester) async {
    final vm = await pump(tester);
    expect(find.text('Mark Paid'), findsOneWidget);
    expect(find.text('Transaction Reference'), findsNothing);

    await tester.tap(find.byType(Switch));
    await tester.pump();
    expect(find.text('Payment Type'), findsOneWidget);
    expect(find.text('Transaction Reference'), findsOneWidget);
    expect(find.text('Payment Date'), findsNothing);

    await tester.enterText(find.byType(TextField).last, 'Standing order');
    await tester.pump();
    expect(vm.draft.transactionReference, 'Standing order');
  });
}
