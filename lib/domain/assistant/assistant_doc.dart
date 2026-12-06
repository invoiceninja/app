import 'package:admin/domain/entity_type.dart';

/// A billing document the assistant creates as a draft
/// (docs/ai-assistant.md § Writes). Saving one, settling it, refreshing it
/// and deleting its draft are written once over this; what its card says is
/// its `AssistantCardSpec`.
enum AssistantDoc {
  invoice(
    EntityType.invoice,
    type: 'invoice',
    path: 'invoices',
    noCreateKey: 'assistant_no_create_permission',
  ),
  quote(
    EntityType.quote,
    type: 'quote',
    path: 'quotes',
    noCreateKey: 'assistant_no_create_quotes',
  );

  const AssistantDoc(
    this.entity, {
    required this.type,
    required this.path,
    required this.noCreateKey,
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

  /// The document an MCP tool saves; null for any other tool.
  static AssistantDoc? ofTool(String tool) {
    for (final doc in values) {
      if (doc.path == tool) return doc;
    }
    return null;
  }
}
