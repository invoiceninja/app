import 'package:admin/domain/entity_type.dart';

/// A billing document the assistant creates as a draft or changes, a payment it
/// records, or another record it adds (docs/ai-assistant.md § Writes). Saving
/// one, changing several, settling and refreshing them, and deleting a draft
/// are written once over this; what a card says is its `AssistantCardSpec`.
enum AssistantDoc {
  invoice(
    EntityType.invoice,
    type: 'invoice',
    path: 'invoices',
    noCreateKey: 'assistant_no_create_permission',
    noEditKey: 'assistant_skip_no_permission',
    readFailedKey: 'assistant_read_failed',
  ),
  quote(
    EntityType.quote,
    type: 'quote',
    path: 'quotes',
    noCreateKey: 'assistant_no_create_quotes',
  ),
  payment(
    EntityType.payment,
    type: 'payment',
    path: 'payments',
    noCreateKey: 'assistant_no_create_payments',
  ),
  client(
    EntityType.client,
    type: 'client',
    path: 'clients',
    noCreateKey: 'assistant_no_create_clients',
  ),
  product(
    EntityType.product,
    type: 'product',
    path: 'products',
    noCreateKey: 'assistant_no_create_products',
  ),
  vendor(
    EntityType.vendor,
    type: 'vendor',
    path: 'vendors',
    noCreateKey: 'assistant_no_create_vendors',
  ),
  expense(
    EntityType.expense,
    type: 'expense',
    path: 'expenses',
    noCreateKey: 'assistant_no_create_expenses',
  ),
  task(
    EntityType.task,
    type: 'task',
    path: 'tasks',
    noCreateKey: 'assistant_no_create_tasks',
  ),
  project(
    EntityType.project,
    type: 'project',
    path: 'projects',
    noCreateKey: 'assistant_no_create_projects',
  );

  const AssistantDoc(
    this.entity, {
    required this.type,
    required this.path,
    required this.noCreateKey,
    this.noEditKey = 'assistant_skip_no_edit',
    this.readFailedKey = 'assistant_read_failed_any',
  });

  final EntityType entity;

  /// Its name on the wire (`quote`): the MCP path parameter, a record link's
  /// type, and what the model reads it called.
  final String type;

  /// Its MCP tool, and its in-app route (`quotes`).
  final String path;

  /// Why a user without its create permission can't save one, as a copy-deck
  /// key.
  final String noCreateKey;

  /// Why one the user may not edit is left out of a change, and why a change
  /// to several that couldn't be read isn't made, as copy-deck keys: words
  /// true of any record, unless it has its own.
  final String noEditKey;
  final String readFailedKey;

  /// The document an MCP tool saves or changes; null for any other tool.
  static AssistantDoc? ofTool(String tool) {
    for (final doc in values) {
      if (doc.path == tool) return doc;
    }
    return null;
  }
}
