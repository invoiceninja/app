/// The record a route shows, when it is one the assistant can read
/// (docs/ai-assistant.md § Composer): `/invoices/<id>` and its tabs, and the
/// same for quotes, recurring invoices, clients, payments, products, projects
/// and tasks. A new record or one not yet on the server (`tmp_`) is none.
({String type, String id})? assistantRecordInView(String path) {
  final match = _recordPath.firstMatch(path);
  if (match == null) return null;
  final id = match.group(2)!;
  if (id == 'new' || id.startsWith('tmp_')) return null;
  return (type: _types[match.group(1)]!, id: id);
}

final RegExp _recordPath = RegExp(
  r'^/(invoices|quotes|recurring_invoices|clients|payments|products|projects|tasks)/([A-Za-z0-9]{1,32})(?:/.*)?$',
);

const _types = {
  'invoices': 'invoice',
  'quotes': 'quote',
  'recurring_invoices': 'recurring_invoice',
  'clients': 'client',
  'payments': 'payment',
  'products': 'product',
  'projects': 'project',
  'tasks': 'task',
};
