import 'dart:math';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart';
import 'package:admin/domain/tasks/timesheet_learning.dart';

const _day = Date(2026, 3, 17);
final _epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

/// Minutes after 8:00, [back] days before.
DateTime _at(int back, int minute) =>
    DateTime(_day.year, _day.month, _day.day - back, 8, minute).toUtc();

const _words = ['acme', 'Globex', 'the', 'Æon', 'müller', '12', "o'neil", '!!'];
const _domains = ['acme.com', 'globex.co.uk', 'mail.acme.com', 'x.org'];

/// One made-up day: overlapping records, breaks, meetings, running timers,
/// deleted and invoiced tasks, names that match several places.
class _Odd {
  _Odd(int seed) : r = Random(seed);
  final Random r;
  var _id = 0;

  bool one(int inN) => r.nextInt(inN) == 0;
  String name() =>
      [for (var i = 0; i <= r.nextInt(3); i++) _words[r.nextInt(8)]].join(' ');

  ActivityRecord record(int back) {
    final from = r.nextInt(600), length = 1 + r.nextInt(50);
    final meeting = one(5);
    return ActivityRecord(
      id: meeting ? null : ++_id,
      appId: meeting ? kCalendarAppId : 'app${r.nextInt(3)}',
      appName: 'App',
      title: meeting
          ? null
          : one(6)
          ? 'Re: jo@${_domains[r.nextInt(4)]} ${name()}'
          : '${name()} #${r.nextInt(9)}',
      start: _at(back, from),
      end: _at(back, from + length),
      event: meeting
          ? ActivityEvent(
              key: 'device:e${r.nextInt(4)}@1',
              title: name(),
              attendeeDomains: [_domains[r.nextInt(4)]],
              maybe: one(4),
            )
          : null,
      gaps: [
        if (one(4))
          ActivityGap(
            start: _at(back, from),
            end: _at(back, from + length ~/ 2),
            kind: ActivityGapKind.away,
          ),
      ],
    );
  }

  Task task(int i) => Task(
    id: 't$i',
    number: '${r.nextInt(9)}',
    description: one(5) ? '' : '<p>${name()}</p>',
    rate: Decimal.zero,
    invoiceId: one(5) ? 'inv' : '',
    clientId: r.nextBool() ? 'c${r.nextInt(6)}' : '',
    projectId: r.nextBool() ? 'p${r.nextInt(4)}' : '',
    statusId: '',
    statusOrder: 0,
    assignedUserId: '',
    timeLog: [
      for (var e = 0; e < r.nextInt(4); e++)
        () {
          final back = r.nextInt(6), from = r.nextInt(600);
          return TimeEntry(
            start: _at(back, from),
            stop: one(12) ? null : _at(back, from + r.nextInt(90)),
          );
        }(),
    ],
    customValue1: '',
    customValue2: '',
    customValue3: '',
    customValue4: '',
    updatedAt: _epoch,
    createdAt: _epoch,
    archivedAt: one(8) ? _epoch : null,
    isDeleted: one(10),
  );
}

/// docs/automatic-timesheets.md § The day's drafts are worked out, never stored.
void main() {
  test(
    'whatever the day, a draft is time recorded, not logged, not over and in '
    'no other draft; a sure one has a place',
    () {
      var drafts = 0, sure = 0, away = 0;
      for (var seed = 0; seed < 3000; seed++) {
        final o = _Odd(seed);
        final now = _at(0, 100 + o.r.nextInt(600));
        final activity = [
          for (var i = 0; i < o.r.nextInt(25); i++) o.record(0),
        ];
        final tasks = [for (var i = 0; i < o.r.nextInt(12); i++) o.task(i)];
        final elsewhere = [if (o.one(3)) (start: _at(0, 50), end: _at(0, 80))];
        final day = draftTimesheet(
          day: _day,
          now: now,
          companyId: 'co',
          activity: activity,
          history: [
            for (var i = 0; i < o.r.nextInt(30); i++)
              o.record(1 + o.r.nextInt(5)),
          ],
          tasks: tasks,
          clients: [
            for (var i = 0; i < o.r.nextInt(7); i++)
              TimesheetClient(
                id: 'c$i',
                name: o.name(),
                domains: {if (o.r.nextBool()) _domains[o.r.nextInt(4)]},
              ),
          ],
          projects: [
            for (var i = 0; i < o.r.nextInt(5); i++)
              TimesheetProject(
                id: 'p$i',
                name: o.name(),
                number: '$i',
                clientId: 'c${o.r.nextInt(6)}',
              ),
          ],
          learning: TimesheetLearning(
            rules: [
              if (o.one(4))
                const TimesheetRule(id: 'r', appId: 'app1', notWork: true),
            ],
          ),
          loggedElsewhere: elsewhere,
        );

        final why = 'seed $seed';
        final recorded = [
          for (final r in activity)
            if (r.start.isBefore(now))
              (start: r.start, end: r.end.isAfter(now) ? now : r.end),
        ];
        final logged = [...loggedSpansOf(tasks, now: now), ...elsewhere];
        final taken = <TimeSpan>[];
        for (final d in [...day.drafts, ...day.notWork]) {
          expect(d.spans, isNotEmpty, reason: why);
          for (final s in d.spans) {
            expect(s.end.isAfter(s.start), isTrue, reason: why);
            expect(subtractSpans([s], recorded), isEmpty, reason: why);
            expect(logged.any((l) => spansOverlap(s, l)), isFalse, reason: why);
            expect(taken.any((t) => spansOverlap(s, t)), isFalse, reason: why);
          }
          taken.addAll(d.spans);
        }
        for (final d in day.drafts) {
          drafts++;
          expect(d.length >= kDraftMinLength, isTrue, reason: why);
          expect(
            d.destination?.key,
            d.candidates.firstOrNull?.destination.key,
            reason: why,
          );
          if (d.confidence == DraftConfidence.sure) {
            sure++;
            expect(d.destination, isNotNull, reason: why);
          }
        }
        for (final a in day.away) {
          away++;
          final s = (start: a.start, end: a.end);
          expect(a.length >= kAwayMinLength, isTrue, reason: why);
          expect(logged.any((l) => spansOverlap(s, l)), isFalse, reason: why);
        }
      }
      // Days that draft nothing would prove nothing.
      expect(drafts, greaterThan(3000));
      expect(sure, greaterThan(300));
      expect(away, greaterThan(100));
    },
  );
}
