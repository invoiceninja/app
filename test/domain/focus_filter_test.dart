import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/focus_filter.dart';

void main() {
  group('FocusFilter.fromChannel', () {
    test('reads what the bridge hands over', () {
      final f = FocusFilter.fromChannel({
        'supported': true,
        'companyId': 'Wpmbk5ezJn',
        'name': 'Acme LLC',
        'seq': 3,
        'at': 1,
      });
      expect(
        f,
        const FocusFilter(companyId: 'Wpmbk5ezJn', name: 'Acme LLC', seq: 3),
      );
      expect(f.isOn, isTrue);
    });

    test('anything unreadable is no filter', () {
      expect(FocusFilter.fromChannel(null), FocusFilter.none);
      expect(FocusFilter.fromChannel('x'), FocusFilter.none);
      final f = FocusFilter.fromChannel({'companyId': 7, 'seq': -2, 'name': 1});
      expect(f.isOn, isFalse);
      expect(f.seq, 0);
      expect(f.name, '');
    });
  });

  group('FocusFilterHandled', () {
    test('round-trips and covers only its own activation', () {
      const h = FocusFilterHandled(seq: 4, companyId: 'c2', paused: true);
      final back = FocusFilterHandled.decode(h.encode())!;
      expect(back.seq, 4);
      expect(back.companyId, 'c2');
      expect(back.paused, isTrue);
      expect(back.covers(const FocusFilter(companyId: 'c2', seq: 4)), isTrue);
      expect(back.covers(const FocusFilter(companyId: 'c2', seq: 5)), isFalse);
      expect(back.covers(const FocusFilter(companyId: 'c3', seq: 4)), isFalse);
      expect(back.covers(const FocusFilter(seq: 4)), isFalse);
    });

    test('a damaged record is none', () {
      for (final raw in [
        null,
        '',
        'x',
        '[]',
        '{"seq":"1","companyId":"c"}',
        '{"seq":1,"companyId":""}',
      ]) {
        expect(FocusFilterHandled.decode(raw), isNull, reason: '$raw');
      }
    });
  });

  group('focusFilterStep', () {
    test('silently only when it arrived away and nothing would ask', () {
      expect(
        focusFilterStep(
          arrivedWhileAway: true,
          unsynced: false,
          editing: false,
        ),
        (step: FocusFilterStep.switchSilently, wait: null),
      );
    });

    test('unsynced changes, then an open edit, then "in front" each offer', () {
      expect(
        focusFilterStep(arrivedWhileAway: true, unsynced: true, editing: true),
        (step: FocusFilterStep.offer, wait: FocusFilterWait.unsynced),
      );
      expect(
        focusFilterStep(arrivedWhileAway: true, unsynced: false, editing: true),
        (step: FocusFilterStep.offer, wait: FocusFilterWait.editing),
      );
      expect(
        focusFilterStep(
          arrivedWhileAway: false,
          unsynced: false,
          editing: false,
        ),
        (step: FocusFilterStep.offer, wait: FocusFilterWait.ready),
      );
    });
  });
}
