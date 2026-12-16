import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_pref.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/ui/features/tasks/timer_panel/pinned_section.dart';

final _epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

Task _t(String id) => Task(
  id: id,
  number: id,
  description: id,
  rate: Decimal.zero,
  invoiceId: '',
  clientId: '',
  projectId: '',
  statusId: 's1',
  statusOrder: 0,
  assignedUserId: '',
  timeLog: const [],
  customValue1: '',
  customValue2: '',
  customValue3: '',
  customValue4: '',
  updatedAt: _epoch,
  createdAt: _epoch,
  archivedAt: null,
  isDeleted: false,
);

void main() {
  test('a pin is heard by whoever listens to the pref: the panel, the menu '
      'bar', () async {
    final pref = DevicePref<String>(
      DevicePrefsStore(null),
      DevicePrefKeys.pinnedTimers,
      fallback: '',
    );
    var heard = 0;
    pref.addListener(() => heard++);
    await PinnedTimersStore(pref).pin('co', _t('a'));
    expect(heard, 1);
  });

  test('the first pin of a company brings the tip; the same pin again, or a '
      'ninth, is refused and saved nowhere', () async {
    final store = PinnedTimersStore(
      DevicePref<String>(
        DevicePrefsStore(null),
        DevicePrefKeys.pinnedTimers,
        fallback: '',
      ),
    );
    expect(
      await store.pin('co', _t('a'), description: 'Standup'),
      PinOutcome.firstPinned,
    );
    expect(
      await store.pin('co', _t('a'), description: ' Standup '),
      PinOutcome.already,
    );
    expect(await store.pin('co', _t('b')), PinOutcome.pinned);
    for (var i = 0; i < 6; i++) {
      await store.pin('co', _t('t$i'));
    }
    expect(store.read().forCompany('co'), hasLength(8));
    expect(await store.pin('co', _t('z')), PinOutcome.full);
    expect(store.read().forCompany('co'), hasLength(8));
    // Another company starts its own count.
    expect(await store.pin('other', _t('a')), PinOutcome.firstPinned);
  });
}
