import 'package:drift/drift.dart';

import 'package:admin/domain/entity_state.dart';

/// Translate a set of UI [EntityState]s into a Drift predicate over the
/// standard `archivedAt` / `isDeleted` columns. Every CRUD entity that
/// participates in archive/restore/delete shares these two columns, so the
/// filter shape is uniform.
///
/// Caller passes the two column expressions explicitly because Drift's
/// generator pattern doesn't let us infer them by table type:
///
/// ```dart
/// if (states.isNotEmpty) {
///   q.where(
///     (c) => entityStateFilter(
///       states: states,
///       archivedAt: c.archivedAt,
///       isDeleted: c.isDeleted,
///     ),
///   );
/// }
/// ```
///
/// An empty `states` set is the caller's contract for "no state restriction"
/// — short-circuit there instead of calling this function (it asserts).
Expression<bool> entityStateFilter({
  required Set<EntityState> states,
  required Expression<int> archivedAt,
  required Expression<bool> isDeleted,
}) {
  assert(states.isNotEmpty, 'pass a non-empty state set or skip the filter');
  Expression<bool>? acc;
  for (final s in states) {
    final pred = switch (s) {
      EntityState.active => archivedAt.isNull() & isDeleted.equals(false),
      EntityState.archived => archivedAt.isNotNull() & isDeleted.equals(false),
      EntityState.deleted => isDeleted.equals(true),
    };
    acc = acc == null ? pred : acc | pred;
  }
  return acc!;
}

/// The key a document number sorts by: natural order, a blank number highest.
///
/// A number is text, and ordered as text `10` came before `9`, `15/2026`
/// before `2/2026`, so under the Invoices list's default (Number, newest
/// first) a new invoice whose counter had grown a digit sorted below the older
/// ones. A draft with no number yet (a company that numbers on send, or a
/// create still queued) sorted last of all (beta feedback, 2026-12-13).
///
/// admin-portal ordered numbers with `compareNatural` and a blank one as the
/// highest, so a new draft led a newest-first list. This key comes close to
/// that in plain SQL: blank last ascending, then the shorter number first,
/// then the text, case-insensitively. Numbers that share a pattern and differ
/// only in their counter, the common case, order by the counter. The server
/// orders by the number's digits alone, which no SQLite expression can do,
/// so Number is never sorted on the wire (`server_list_sort.dart`).
///
/// The billing documents' indexes are built on this exact expression
/// (`kNumberSortKey`, `app_database.dart`): every argument is a literal, never
/// a bound `?`, which no index can match. Change one, change both, with new
/// index names (docs/migrations.md).
Expression<String> documentNumberSortKey(Expression<String> number) =>
    FunctionCallExpression<String>('printf', [
      const Constant('%d%010d%s'),
      number.equalsExp(const Constant('')),
      number.length,
      number.lower(),
    ]);
