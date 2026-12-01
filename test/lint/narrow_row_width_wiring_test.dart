import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// CI lint: every entity-list tile spends a touch narrow row's width the same
/// way (docs/entity-lists.md § A narrow touch row sits in a panel already
/// inset 16).
///
/// The rule is per tile, and a tile that forgets it still renders and still
/// passes its own tests; it just quietly gives back 12 px of gutter or 44 px
/// of empty slot on a phone. So:
///
///  * every `*_list_tile.dart` that pads through `listRowPadding` says
///    whether the row is narrow (`narrow:`), and whether it ends in its 44 px
///    `⋮` (`endsInTarget:`);
///  * every tile whose leading slot holds nothing of its own
///    (`defaultChild: const SizedBox.shrink()`) lays it out only where
///    `LeadingSelectSlot.reservedOnNarrow` says so.
void main() {
  final tiles = Directory('lib/ui/features')
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('_list_tile.dart'))
      .toList();

  test('every list tile tells listRowPadding whether it is narrow', () {
    expect(tiles, isNotEmpty);
    final offenders = <String>[
      for (final f in tiles)
        if (f.readAsStringSync() case final s
            when s.contains('listRowPadding(') &&
                !(s.contains('narrow:') && s.contains('endsInTarget:')))
          f.path,
    ];
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });

  test('a tile with an empty slot drops it on a narrow touch row', () {
    final emptySlot = [
      for (final f in tiles)
        if (f.readAsStringSync().contains(
          'defaultChild: const SizedBox.shrink()',
        ))
          f,
    ];
    // Invoices, quotes, credits, payments, expenses, products, … — if this
    // drops to a handful, the pattern moved and the test checks nothing.
    expect(emptySlot.length, greaterThanOrEqualTo(10));
    final offenders = [
      for (final f in emptySlot)
        if (!f.readAsStringSync().contains(
          'LeadingSelectSlot.reservedOnNarrow(',
        ))
          f.path,
    ];
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });
}
