import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/models/api/recurring_invoice_api_model.dart';
import 'package:admin/data/models/domain/recurring_invoice.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/ui/core/detail/entity_detail_actions_row.dart';
import 'package:admin/ui/features/recurring_invoices/widgets/recurring_invoice_actions.dart';

import '../shell/_shell_test_helpers.dart';

/// Starting a paused recurring invoice whose next send date has passed sends
/// a catch-up invoice on every hourly run until the date is in the future
/// (`RecurringService::start` keeps the date). The Start prompt says so —
/// React's `paused_recurring_invoice_helper`, which it shows beside Paused.
RecurringInvoice _ri({required String statusId, required String next}) =>
    RecurringInvoice.fromApi(
      RecurringInvoiceApi(id: 'r1', statusId: statusId, nextSendDate: next),
    );

void main() {
  Future<EntityActionItem<RecurringInvoiceAction>> start(
    WidgetTester tester,
    RecurringInvoice ri,
  ) async {
    final fixture = await buildFixture(
      companies: [
        FakeCompany(
          id: 'co1',
          name: 'Co',
          isOwner: true,
          isAdmin: true,
          permissions: '',
        ),
      ],
    );
    addTearDown(fixture.dispose);
    late List<EntityActionItem<RecurringInvoiceAction>> items;
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        Builder(
          builder: (context) {
            items = RecurringInvoiceActions.itemsFor(context, ri, (_) {});
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    return flattenActionItems(
      items,
    ).singleWhere((i) => i.kind == RecurringInvoiceAction.start);
  }

  final past = Date.today().addDays(-3).toIso();
  final future = Date.today().addDays(3).toIso();

  testWidgets('paused with a past next send date: the prompt warns', (
    tester,
  ) async {
    final item = await start(tester, _ri(statusId: '3', next: past));
    expect(item.enabled, isTrue);
    expect(item.confirm, isTrue);
    expect(item.confirmMessageKey, 'paused_recurring_invoice_helper');
  });

  testWidgets('paused with a future date, or a draft: the usual prompt', (
    tester,
  ) async {
    final paused = await start(tester, _ri(statusId: '3', next: future));
    expect(
      paused.confirmMessageKey,
      'confirm_recurring_email_invoice_not_sent',
    );
    final draft = await start(tester, _ri(statusId: '1', next: past));
    expect(draft.confirmMessageKey, 'confirm_recurring_email_invoice_not_sent');
  });
}
