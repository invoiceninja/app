import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/domain/columns/client_columns.dart';
import 'package:admin/domain/columns/custom_field_columns.dart';
import 'package:admin/domain/columns/ids/client_column_ids.dart';
import 'package:admin/ui/core/list/entity_sort_filter_sheet.dart';

/// The narrow sort sheet's short list is curated per entity, and before
/// [withCustomFieldSortOptions] it never named a custom field — a user who
/// classifies clients by one ("Region") could sort by it on desktop, through
/// the column header, but not at all on a phone. Pinned against the real
/// Clients registry so a slot that stops being sortable shows up here.
const _base = [
  SortOption(id: 'name', label: 'Name'),
  SortOption(id: 'number', label: 'Number'),
];

void main() {
  List<SortOption> optionsFor(Map<String, String> customFields) =>
      withCustomFieldSortOptions<Client>(
        _base,
        decorateCustomFieldColumns(
          kAllClientColumns,
          Company(customFields: customFields),
        ),
      );

  test('a configured custom field is offered under the company label', () {
    final options = optionsFor(const {
      'client1': 'Region',
      'client3': 'Since|date',
    });
    expect(options.map((o) => o.id), [
      'name',
      'number',
      ClientFieldIds.custom1,
      ClientFieldIds.custom3,
    ]);
    expect(options.map((o) => o.label), ['Name', 'Number', 'Region', 'Since']);
  });

  test('no configured custom field leaves the short list untouched', () {
    expect(optionsFor(const {}), same(_base));
  });

  test('an id already on the short list is not offered twice', () {
    final options = withCustomFieldSortOptions<Client>(
      const [SortOption(id: ClientFieldIds.custom1, label: 'Custom')],
      decorateCustomFieldColumns(
        kAllClientColumns,
        Company(customFields: const {'client1': 'Region'}),
      ),
    );
    expect(options.map((o) => o.id), [ClientFieldIds.custom1]);
  });
}
