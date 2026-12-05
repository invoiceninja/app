import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/router.dart';

/// An entity route block hands its list the same widget while nothing a list
/// builder reads has changed, so opening a row or stepping J / K does not
/// rebuild every row (docs/performance-tracking.md § Opening a record
/// rebuilt the whole list).
void main() {
  var builds = 0;
  Widget build() {
    builds++;
    return Text('list $builds');
  }

  setUp(() => builds = 0);

  test('the same query and extra give back the same widget, pane or not', () {
    final memo = ListWidgetMemo();
    final first = memo.of(query: '', extra: null, hasPane: false, build: build);
    final again = memo.of(query: '', extra: null, hasPane: true, build: build);
    expect(again, same(first));
    expect(builds, 1);
  });

  test('a new query or a new extra builds afresh', () {
    final memo = ListWidgetMemo();
    final first = memo.of(query: '', extra: null, hasPane: false, build: build);
    final filtered = memo.of(
      query: 'client_id=c1',
      extra: null,
      hasPane: false,
      build: build,
    );
    expect(filtered, isNot(same(first)));
    final intent = Object();
    final withIntent = memo.of(
      query: 'client_id=c1',
      extra: intent,
      hasPane: false,
      build: build,
    );
    expect(withIntent, isNot(same(filtered)));
    expect(
      memo.of(
        query: 'client_id=c1',
        extra: intent,
        hasPane: false,
        build: build,
      ),
      same(withIntent),
    );
    expect(builds, 3);
  });

  test('a list that reads the pane (Tasks) builds afresh when it opens', () {
    final memo = ListWidgetMemo(readsPane: true);
    final bare = memo.of(query: '', extra: null, hasPane: false, build: build);
    final covered = memo.of(
      query: '',
      extra: null,
      hasPane: true,
      build: build,
    );
    expect(covered, isNot(same(bare)));
    expect(
      memo.of(query: '', extra: null, hasPane: true, build: build),
      same(covered),
    );
  });
}
