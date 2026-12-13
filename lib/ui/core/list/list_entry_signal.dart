import 'dart:async';

import 'package:admin/domain/entity_type.dart';

/// The user opened an entity's list from the side menu (a sidebar row, the
/// drawer, or a `G`-leader jump).
///
/// The one listener is the standalone list's view model: a record's tab may
/// have handed it a scope (a client's invoices, `ListFilterIntent.handover`),
/// and an entry from the menu is the user asking for the list itself, so the
/// list goes back to the user's own filters
/// (docs/entity-lists.md § A record tab's scope is not the list's own filter).
///
/// A broadcast stream rather than a `Services` member: the shell announces,
/// any number of lists (one per company) listen, and neither needs the other.
abstract final class ListEntrySignal {
  static final StreamController<EntityType> _controller =
      StreamController<EntityType>.broadcast(sync: true);

  /// Every entry, by the entity whose list was opened.
  static Stream<EntityType> get entries => _controller.stream;

  /// Called by the shell after it switched to [type]'s branch.
  static void announce(EntityType type) => _controller.add(type);
}
