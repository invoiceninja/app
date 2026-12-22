import 'package:drift/drift.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/dao/_distinct_stream.dart';
import 'package:admin/data/db/page_count.dart';

/// How every list's `watchPage` ends. An extension, not a `BaseEntityDao`
/// method, because `BankTransactionDao` isn't one.
extension PageRows on DatabaseAccessor<AppDatabase> {
  /// [q]'s rows, one window of them; or, while `watchPageCount` is asking, the
  /// count of all of them.
  Stream<List<R>> pageRows<T extends HasResultSet, R>(
    SimpleSelectStatement<T, R> q, {
    required int limit,
    required int offset,
  }) {
    final request = PageCountRequest.current;
    if (request == null) {
      q.limit(limit, offset: offset);
      return q.watch().distinctRows();
    }
    if (request.tagIds.isNotEmpty) q.where((_) => _hasAnyTag(request.tagIds));
    final count = countAll();
    final counted = selectOnly(Subquery(q, 'matches'))..addColumns([count]);
    request.count = counted
        .map((row) => row.read(count) ?? 0)
        .watchSingle()
        .distinct();
    return Stream<List<R>>.empty();
  }
}

/// `matchesTagIdFilter` in SQL: the payload's `tags` holds the server's
/// `{id, name, color}` objects, or bare ids on a row edited here. A payload
/// that isn't JSON would abort the whole query, so it reads as having none.
Expression<bool> _hasAnyTag(Set<String> tagIds) {
  final ids = tagIds.map((id) => "'${id.replaceAll("'", "''")}'").join(', ');
  return CustomExpression<bool>(
    'EXISTS (SELECT 1 FROM json_each(CASE WHEN json_valid(payload) '
    "THEN payload ELSE '{}' END, '\$.tags') AS tag "
    "WHERE CASE tag.type WHEN 'object' "
    "THEN json_extract(tag.value, '\$.id') ELSE tag.value END IN ($ids))",
  );
}
