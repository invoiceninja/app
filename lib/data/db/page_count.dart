/// Counting a list's rows with the query that fetches them.
///
/// A list's status tabs show how many rows each tab holds. Once the list is
/// also searched or filtered, that number has to come from the same clauses as
/// the rows, and there are fourteen lists with up to thirty filters each — a
/// second set of count queries would drift from the first. So the list's own
/// `watchPage` is run once with a count asked for: the DAO's `pageRows`, where
/// every page query ends, hands back a `COUNT(*)` over the statement it was
/// given instead of its first rows (docs/entity-lists.md § A tab's count
/// follows the search and the filters).
class PageCountRequest {
  PageCountRequest._(this.tagIds);

  /// The tag filter, which the rows apply after decoding (tags live only in
  /// the payload), so the page query itself doesn't carry it.
  final Set<String> tagIds;

  /// Set by the DAO: the count, over every matching row, not one page.
  Stream<int>? count;

  /// The request the `watchPage` now being built answers. Only ever set while
  /// [watchPageCount] is on the stack.
  static PageCountRequest? get current => _current;
  static PageCountRequest? _current;
}

/// The live count of the rows [watchPage] would show without its page limit.
///
/// [watchPage] must reach its DAO synchronously, as every list's does; its
/// stream is never listened to. Null when it ended in no page query.
Stream<int>? watchPageCount(
  Stream<Object?> Function() watchPage, {
  Set<String> tagIds = const {},
}) {
  final request = PageCountRequest._(tagIds);
  final outer = PageCountRequest._current;
  PageCountRequest._current = request;
  try {
    watchPage();
  } finally {
    PageCountRequest._current = outer;
  }
  return request.count;
}
