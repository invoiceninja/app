import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/help/help_dialogs.dart';
import 'package:admin/domain/help/help_topics.dart';

/// The route → help topic rule (the guide's `structure.md` § 2), case by
/// case. `test/app/help/help_topic_routes_test.dart` runs it over every route.
void main() {
  String t(
    String pattern, {
    Map<String, String> params = const {},
    Map<String, String> query = const {},
    String? tab,
    String? field,
  }) => helpTopicForRoute(
    pattern,
    pathParameters: params,
    query: query,
    tab: tab,
    field: field,
  );

  test('the guide\'s examples', () {
    expect(t('/invoices'), 'invoices');
    expect(t('/invoices/new'), 'invoices.new');
    expect(t('/invoices/:id'), 'invoices.view');
    expect(t('/invoices/:id/edit'), 'invoices.edit');
    expect(t('/invoices/:id/edit', field: 'partial'), 'invoices.edit.partial');
    expect(t('/payments/:id/refund'), 'payments.refund');
    expect(t('/settings/task_settings'), 'settings.task_settings');
    expect(
      t('/settings/task_settings', field: 'task_round_to_nearest'),
      'settings.task_settings.task_round_to_nearest',
    );
    expect(
      t(
        '/settings/client_portal/:tab(authorization|customize|messages)',
        params: {'tab': 'authorization'},
      ),
      'settings.client_portal.authorization',
    );
    expect(
      t('/reports/:report', params: {'report': 'profitloss'}),
      'reports.profitloss',
    );
    expect(t('/sync/outbox'), 'sync.outbox');
    expect(t('/too-old'), 'too_old');
  });

  test('a Tasks view comes from the whitelist; the list and ?view=full '
      'send the bare section', () {
    expect(t('/tasks', query: {'view': 'weekly'}), 'tasks.weekly');
    expect(t('/tasks', query: {'view': 'kanban'}), 'tasks.kanban');
    expect(t('/tasks', query: {'view': 'calendar'}), 'tasks.calendar');
    expect(t('/tasks', query: {'view': 'daily'}), 'tasks.daily');
    expect(t('/tasks', query: {'view': 'list'}), 'tasks');
    expect(t('/tasks', query: {'view': 'full'}), 'tasks');
    expect(t('/tasks', query: {'view': 'nonsense'}), 'tasks');
    // The pane flag on a record is not a layout.
    expect(t('/tasks/:id', query: {'view': 'full'}), 'tasks.view');
  });

  test('a record tab is appended to the view', () {
    expect(
      t('/invoices/:id', tab: 'email_history'),
      'invoices.view.email_history',
    );
  });

  test('a settings record that is its own form ends in edit', () {
    expect(t('/settings/tax_rates/:id'), 'settings.tax_rates.edit');
    expect(t('/settings/tax_rates/new'), 'settings.tax_rates.new');
    expect(t('/settings/users/:id'), 'settings.users.view');
    expect(t('/settings/users/:id/edit'), 'settings.users.edit');
    expect(
      t('/settings/bank_accounts/transaction_rules/:id'),
      'settings.bank_accounts.transaction_rules.edit',
    );
  });

  test('the format, and the six-segment cap', () {
    expect(isValidHelpTopic('invoices.view.@send_email'), isTrue);
    expect(isValidHelpTopic('Invoices'), isFalse);
    expect(isValidHelpTopic('a.b.c.d.e.f'), isTrue);
    expect(isValidHelpTopic('a.b.c.d.e.f.g'), isFalse);
    expect(isValidHelpTopic('a' * 121), isFalse);
    expect(helpTopicJoin(['a', 'b', 'c', 'd', 'e', 'f', 'g']), 'a.b.c.d.e.f');
    expect(helpTopicJoin(const []), kHelpTopicApp);
    expect(helpTopicSegment('Too-Old Page!'), 'too_old_page');
    expect(helpTopicParent('a.b.c'), 'a.b');
    expect(helpTopicParent('a'), isNull);
  });

  test('dialogs use exactly the names the guide claims', () {
    expect(HelpDialogs.whatsNew.topicOver('invoices'), 'app.@whats_new');
    expect(HelpDialogs.help.topicOver('dashboard'), 'app.@help');
    expect(
      HelpDialogs.keyboardShortcuts.topicOver('x'),
      'app.@keyboard_shortcuts',
    );
    expect(
      HelpDialogs.healthCheck.topicOver(
        'settings',
        detail: 'queue_not_enabled',
      ),
      'about.@health_check.queue_not_enabled',
    );
    expect(HelpDialogs.healthCheck.topicOver('x'), 'about.@health_check');
    expect(HelpDialogs.timerPanel.topicOver('dashboard'), 'tasks.@timer_panel');
    expect(
      HelpDialogs.runTemplate.topicOver('invoices.view'),
      'invoices.@run_template',
    );
    expect(
      HelpDialogs.addComment.topicOver('vendors.view'),
      'vendors.@add_comment',
    );
    expect(HelpDialogs.bulkUpdate.topicOver('clients'), 'clients.@bulk_update');
    expect(
      HelpDialogs.increasePrices.topicOver('recurring_invoices'),
      'recurring_invoices.@increase_prices',
    );
    expect(
      HelpDialogs.mergeClients.topicOver('clients.view'),
      'clients.@merge',
    );
    expect(
      HelpDialogs.mergeVendorInto.topicOver('vendors.view'),
      'vendors.@merge_into',
    );
    expect(
      HelpDialogs.sendEmail.topicOver('quotes.edit'),
      'quotes.edit.@send_email',
    );
    expect(
      HelpDialogs.sendEmail.topicOver('purchase_orders.view'),
      'purchase_orders.view.@send_email',
    );
    expect(
      HelpDialogs.mileage.topicOver('expenses.new'),
      'expenses.new.@mileage',
    );
    expect(
      HelpDialogs.moveTime.topicOver('tasks.view'),
      'tasks.edit.@move_time',
    );
    expect(HelpDialogs.mergeTasks.topicOver('tasks'), 'tasks.@merge_tasks');
    expect(
      HelpDialogs.mergeEntries.topicOver('tasks.edit'),
      'tasks.edit.@merge_entries',
    );
    expect(
      HelpDialogs.splitEntry.topicOver('tasks.edit'),
      'tasks.edit.@split_entry',
    );
    expect(
      HelpDialogs.shiftTimes.topicOver('tasks.edit'),
      'tasks.edit.@shift_times',
    );
    expect(
      HelpDialogs.weeklyTemplates.topicOver('tasks.weekly'),
      'tasks.weekly.@weekly_templates',
    );
    expect(HelpDialogs.byName('@welcome'), same(HelpDialogs.welcome));
    expect(HelpDialogs.byName('nope'), isNull);
  });

  test('Health Check names all fourteen rows the guide claims', () {
    expect(HelpDialog.details['health_check'], hasLength(14));
  });

  test('every dialog name is unique', () {
    final names = HelpDialogs.all.map((d) => d.name).toList();
    expect(names.toSet(), hasLength(names.length));
  });
}
