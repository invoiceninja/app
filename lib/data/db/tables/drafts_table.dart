import 'package:drift/drift.dart';

/// Declared in v1 for in-progress edits, and never written by any build: the
/// unsaved changes of an editor live in `edit_drafts` since v22
/// (docs/unsaved-edit-drafts.md), which is scoped by company and user and
/// keeps one row per open editor — what this shape (one row per record)
/// could not hold.
///
/// Still declared, with no DAO, only because every schema version keeps the
/// tables of the one before (`schema_additive_test`): a build rolled back
/// past v22 still finds the table it expects.
@DataClassName('DraftRow')
class Drafts extends Table {
  TextColumn get entityType => text().named('entity_type')();
  TextColumn get entityId => text().named('entity_id')();
  TextColumn get payload => text()();
  IntColumn get updatedAt => integer().named('updated_at')();

  @override
  Set<Column> get primaryKey => {entityType, entityId};
}
