import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:admin/data/models/gallery/gallery_models.dart';
import 'package:admin/data/repositories/gallery_repository.dart';
import 'package:admin/data/services/gallery/gallery_client.dart';

/// The gallery's Sets category: listed by `GET /sets`, not `GET /browse`.
const String kGallerySetsCategory = 'sets';

/// The gallery browse screen: categories from the gallery (never a list of
/// our own), a search, a sort, and pages of items fetched as the user nears
/// the end.
class GalleryBrowseViewModel extends ChangeNotifier {
  GalleryBrowseViewModel({
    required GalleryRepository repository,
    String? initialCategory,
    String? initialQuery,
    this.searchDebounce = const Duration(milliseconds: 350),
  }) : _repo = repository,
       _category = initialCategory ?? '',
       _query = initialQuery?.trim() ?? '';

  final GalleryRepository _repo;
  final Duration searchDebounce;

  List<GalleryCategory> _categories = const [];
  String _category;
  String _query;
  GallerySort _sort = GallerySort.popular;
  List<GalleryItem> _items = const [];
  List<GallerySetSummary> _sets = const [];
  String? _nextCursor;
  bool _loading = false;
  bool _loadingMore = false;
  bool _moreFailed = false;
  String? _errorCode;
  Timer? _debounce;
  int _generation = 0;
  bool _disposed = false;

  /// In display order. Empty until the first load.
  List<GalleryCategory> get categories => _categories;

  /// The selected category's slug; `''` for All.
  String get category => _category;
  String get query => _query;
  GallerySort get sort => _sort;
  List<GalleryItem> get items => _items;
  List<GallerySetSummary> get sets => _sets;
  bool get showingSets => _category == kGallerySetsCategory;
  bool get loading => _loading;
  bool get loadingMore => _loadingMore;
  bool get hasMore => _nextCursor != null;

  /// The last further page failed. It is then asked for again only by the user
  /// (a scroll, Retry) — a page that asks for it because the screen isn't full
  /// would ask on every frame.
  bool get moreFailed => _moreFailed;

  /// Why the last load failed (a [GalleryException] code), or null.
  String? get errorCode => _errorCode;

  /// Loaded, with nothing to show for this category and search.
  bool get isEmpty =>
      !_loading &&
      _errorCode == null &&
      (showingSets ? _sets.isEmpty : _items.isEmpty);

  Future<void> load() async {
    final generation = ++_generation;
    _loading = true;
    // A page still in flight belongs to the old category, sort or search: its
    // answer is dropped, so nothing may stay marked as loading more.
    _loadingMore = false;
    _moreFailed = false;
    _errorCode = null;
    _notify();
    try {
      if (_categories.isEmpty) _categories = await _repo.categories();
      // A category the gallery no longer lists (a stale link) is All.
      if (_category.isNotEmpty &&
          !_categories.any((c) => c.slug == _category)) {
        _category = '';
      }
      if (showingSets) {
        final sets = await _repo.sets();
        if (generation != _generation) return;
        _sets = sets;
        _items = const [];
        _nextCursor = null;
      } else {
        final page = await _repo.browse(
          category: _category.isEmpty ? null : _category,
          query: _query,
          sort: _sort,
        );
        if (generation != _generation) return;
        _items = page.items;
        _nextCursor = page.nextCursor;
      }
    } on GalleryException catch (e) {
      if (generation != _generation) return;
      _errorCode = e.code;
    }
    if (generation != _generation) return;
    _loading = false;
    _notify();
  }

  /// The next page, when there is one and none is already loading.
  Future<void> loadMore() async {
    final cursor = _nextCursor;
    if (cursor == null || _loading || _loadingMore || showingSets) return;
    final generation = _generation;
    _loadingMore = true;
    _moreFailed = false;
    _notify();
    try {
      final page = await _repo.browse(
        category: _category.isEmpty ? null : _category,
        query: _query,
        sort: _sort,
        cursor: cursor,
      );
      if (generation != _generation) return;
      _items = [..._items, ...page.items];
      _nextCursor = page.nextCursor;
    } on GalleryException {
      // The loaded pages stay; scrolling to the end again retries.
      if (generation == _generation) _moreFailed = true;
    } finally {
      if (generation == _generation) {
        _loadingMore = false;
        _notify();
      }
    }
  }

  void selectCategory(String slug) {
    if (slug == _category) return;
    _category = slug;
    _items = const [];
    unawaited(load());
  }

  /// A new link to the gallery while it is open: its category and search
  /// replace the current ones.
  void applyLink({String? category, String? query}) {
    _debounce?.cancel();
    _category = category ?? '';
    _query = query?.trim() ?? '';
    _items = const [];
    unawaited(load());
  }

  void setSort(GallerySort sort) {
    if (sort == _sort) return;
    _sort = sort;
    if (!showingSets) unawaited(load());
  }

  /// A typed search, debounced. Sets have no search: typing leaves them for
  /// All.
  void setQuery(String query) {
    final q = query.trim();
    if (q == _query) return;
    _query = q;
    _debounce?.cancel();
    _debounce = Timer(searchDebounce, () {
      if (showingSets && q.isNotEmpty) _category = '';
      unawaited(load());
    });
  }

  void retry() => unawaited(load());

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    super.dispose();
  }
}

/// One item or one set, loaded by ID.
class GalleryDetailViewModel<T> extends ChangeNotifier {
  GalleryDetailViewModel(this._fetch);

  final Future<T> Function({bool refresh}) _fetch;

  T? _value;
  String? _errorCode;
  GalleryItem? _withdrawnItem;
  bool _loading = false;
  bool _disposed = false;

  T? get value => _value;
  bool get loading => _loading;
  String? get errorCode => _errorCode;

  /// The item a `410 withdrawn` still describes.
  GalleryItem? get withdrawnItem => _withdrawnItem;

  Future<void> load({bool refresh = false}) async {
    _loading = true;
    _errorCode = null;
    _notify();
    try {
      _value = await _fetch(refresh: refresh);
    } on GalleryException catch (e) {
      _errorCode = e.code;
      _withdrawnItem = e.item;
    }
    _loading = false;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
