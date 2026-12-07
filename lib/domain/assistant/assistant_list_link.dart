import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/list_status_tabs.dart';

/// The lists the app has of what the assistant reads a page of at a time.
const _lists = {
  'invoices',
  'quotes',
  'recurring_invoices',
  'clients',
  'payments',
  'products',
  'vendors',
  'expenses',
  'projects',
  'tasks',
};

/// What a read may ask for without narrowing it.
const _plain = {'per_page', 'page', 'sort', 'status', 'filter_deleted_clients'};

/// The app's own list of what [call] reads a page of: all of it, or one of the
/// invoices' tabs. Null where no list shows just that (one client's, a range
/// of dates, a search, the archived alone).
AssistantLink? assistantListOf(McpCall call) {
  if (call.operation != 'index' || !_lists.contains(call.tool)) return null;
  final query = {...call.query};
  if (!(query['status'] ?? 'active').split(',').contains('active')) return null;
  String? tab;
  if (call.tool == 'invoices') {
    final status = query.remove('client_status');
    tab = query.remove('overdue') == 'true' ? 'overdue' : status;
    if (tab != null && !_invoiceTabs.contains(tab)) return null;
  }
  if (!_plain.containsAll(query.keys)) return null;
  return AssistantLink(
    title: '',
    route: '/${call.tool}',
    // Even with nothing to narrow it by: not as the list was last left.
    list: AssistantListView(
      filters: {
        if (tab != null) kBadgeModeFilterKey: {tab},
      },
    ),
  );
}

const _invoiceTabs = {'draft', 'unpaid', 'overdue', 'paid'};
