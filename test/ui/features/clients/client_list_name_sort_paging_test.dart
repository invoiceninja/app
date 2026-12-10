import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/contact_api_model.dart';
import 'package:admin/data/repositories/client_repository.dart';
import 'package:admin/data/repositories/user_settings_repository.dart';
import 'package:admin/data/services/clients_api.dart';
import 'package:admin/domain/server_list_sort.dart';
import 'package:admin/ui/features/clients/view_models/client_list_view_model.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// A self-hosted user's Clients list, sorted A to Z, left out clients that
/// belonged near the top; searching found them, and once found they stayed.
///
/// The list draws from the local cache, sorted by name, but the server pages
/// in its own order (`id DESC`). With only the newest fifty clients cached,
/// "A to Z" drew those fifty in name order, so an older client named "Acme"
/// was missing from the top until enough pages had loaded to reach it.
///
/// The fake server below holds 120 clients and pages them the way
/// `ClientFilters::sort` does: by `name`, falling back to the first contact's
/// first name, case-insensitively, when asked; else `id DESC`. The oldest
/// clients have the earliest names, so the newest page is the wrong answer.

ClientApi _client(int i) {
  final id = 'c${i.toString().padLeft(3, '0')}';
  // Older clients sort first. Two of them test the server's name rule: a
  // lower-case name (MySQL's collation ignores case) and a nameless client
  // ordered by its contact's first name.
  final name = switch (i) {
    2 => 'acme',
    3 => '',
    _ => 'Client ${i.toString().padLeft(3, '0')}',
  };
  return ClientApi(
    id: id,
    name: name,
    displayName: i == 3 ? 'Bob Smith' : name,
    contacts: [
      if (i == 3)
        const ContactApi(id: 'k3', firstName: 'Bob', lastName: 'Smith'),
    ],
    updatedAt: i,
  );
}

class _SortingClientsApi implements ClientsApi {
  _SortingClientsApi(this.rows);

  final List<ClientApi> rows;
  final List<Map<String, String>> calls = [];

  static int _idOf(ClientApi c) => int.parse(c.id.substring(1));

  static String _nameKey(ClientApi c) {
    final name = c.name.isNotEmpty
        ? c.name
        : (c.contacts.isEmpty ? '' : c.contacts.first.firstName);
    return name.toLowerCase();
  }

  @override
  Future<({ClientListApi data, int? cursorUpdatedAt, String? cursorId})> list({
    required int page,
    int perPage = 50,
    String? search,
    int? sinceUpdatedAt,
    String? sinceId,
    Map<String, String> filters = const {},
  }) async {
    calls.add({
      ...filters,
      'page': '$page',
      'since': '${sinceUpdatedAt ?? ''}',
    });
    var matching = [
      for (final c in rows)
        if (sinceUpdatedAt == null || c.updatedAt >= sinceUpdatedAt) c,
    ];
    final sort = filters[kServerSortFilterKey];
    if (sort == 'name|asc' || sort == 'name|desc') {
      final dir = sort == 'name|asc' ? 1 : -1;
      matching.sort((a, b) {
        final byName = _nameKey(a).compareTo(_nameKey(b));
        return dir * (byName != 0 ? byName : _idOf(a).compareTo(_idOf(b)));
      });
    } else {
      // `QueryFilters::ensureDefaultOrder`.
      matching.sort((a, b) => _idOf(b).compareTo(_idOf(a)));
    }
    final start = (page - 1) * perPage;
    final slice = start >= matching.length
        ? const <ClientApi>[]
        : matching.sublist(
            start,
            (start + perPage).clamp(0, matching.length).toInt(),
          );
    return (
      data: ClientListApi(data: slice),
      cursorUpdatedAt: slice.isNotEmpty ? slice.last.updatedAt : null,
      cursorId: slice.isNotEmpty ? slice.last.id : null,
    );
  }

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  late AppDatabase db;
  late _SortingClientsApi api;
  late ClientRepository repo;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    api = _SortingClientsApi([for (var i = 1; i <= 120; i++) _client(i)]);
    repo = ClientRepository(db: db, api: api);
  });
  tearDown(() async => db.close());

  ClientListViewModel openList() => ClientListViewModel(
    repo: repo,
    navStateDao: db.navStateDao,
    userSettings: UserSettingsRepository(db: db),
    companyId: 'co',
    searchDebounce: const Duration(milliseconds: 1),
    persistDebounce: const Duration(milliseconds: 1),
  );

  Future<void> settle() async {
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  /// An earlier session cached only the newest page (and seeded the cursor),
  /// as login's prefetch or the list's own first page does.
  Future<void> cacheNewestPageOnly() async {
    await repo.ensurePageLoaded(companyId: 'co', page: 1);
    api.calls.clear();
  }

  test('A to Z on open shows the first clients A to Z on the server, '
      'not the cached newest page sorted', () async {
    await cacheNewestPageOnly();

    final vm = openList();
    await settle();

    expect(vm.sortField, 'name');
    expect(vm.sortAscending, isTrue);
    expect(vm.items.take(4).map((c) => c.id), [
      'c002', // acme
      'c003', // (Bob)
      'c001',
      'c004',
    ]);
    expect(api.calls.first[kServerSortFilterKey], 'name|asc');
    expect(api.calls.first[kServerSortTieBreakKey], 'id|asc');
    vm.dispose();
  });

  test('loading more continues in name order', () async {
    await cacheNewestPageOnly();

    final vm = openList();
    await settle();
    await vm.loadMore();
    await settle();

    final ids = vm.items.map((c) => c.id).toList();
    expect(ids, hasLength(100));
    // The first hundred by name: c002, c003, c001, then c004..c100 — the
    // cached c101..c120 are not among them.
    expect(ids.take(3), ['c002', 'c003', 'c001']);
    expect(ids.skip(3), [
      for (var i = 4; i <= 100; i++) 'c${i.toString().padLeft(3, '0')}',
    ]);
    vm.dispose();
  });

  test('Z to A pages from the other end on the server', () async {
    // Cache the OLDEST page, so the cached rows are the wrong answer here.
    await repo.ensurePageLoaded(
      companyId: 'co',
      page: 1,
      extraFilters: {
        kServerSortFilterKey: {'name|asc'},
      },
    );
    api.calls.clear();

    final vm = openList();
    await settle();
    await vm.setSort(field: 'name', ascending: false);
    await settle();

    expect(vm.items.take(2).map((c) => c.id), ['c120', 'c119']);
    expect(api.calls.last[kServerSortFilterKey], 'name|desc');
    vm.dispose();
  });
}
