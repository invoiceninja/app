import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart';
import 'package:admin/domain/tasks/timesheet_learning.dart';

const day = Date(2026, 3, 17);
const monday = Date(2026, 3, 16);

DateTime at(int h, [int m = 0, Date d = day]) =>
    DateTime(d.year, d.month, d.day, h, m).toUtc();

final now = at(17, 40);

ActivityRecord rec(
  String app,
  String? title,
  DateTime start,
  DateTime end, {
  ActivityEvent? event,
  List<ActivityGap> gaps = const [],
  String companyId = '',
}) => ActivityRecord(
  appId: app,
  appName: app,
  title: title,
  start: start,
  end: end,
  event: event,
  gaps: gaps,
  companyId: companyId,
);

Task task(
  String id, {
  String number = '',
  String description = '',
  String clientId = '',
  String projectId = '',
  List<TimeEntry> log = const [],
  String invoiceId = '',
  TaskMeta? meta,
  Date? dueDate,
}) => Task(
  id: id,
  number: number.isEmpty ? id : number,
  description: description,
  rate: Decimal.zero,
  invoiceId: invoiceId,
  clientId: clientId,
  projectId: projectId,
  statusId: 's1',
  statusOrder: 0,
  assignedUserId: '',
  timeLog: log,
  meta: meta,
  dueDate: dueDate,
  customValue1: '',
  customValue2: '',
  customValue3: '',
  customValue4: '',
  updatedAt: _epoch,
  createdAt: _epoch,
  archivedAt: null,
  isDeleted: false,
);

final _epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

TimeEntry entry(DateTime start, DateTime? stop) =>
    TimeEntry(start: start, stop: stop);

const acme = TimesheetClient(id: 'acme', name: 'Acme', domains: {'acme.com'});
const initech = TimesheetClient(
  id: 'initech',
  name: 'Initech',
  domains: {'initech.io'},
);

TimesheetDay draft(
  List<ActivityRecord> activity, {
  List<Task> tasks = const [],
  List<ActivityRecord> history = const [],
  List<TimesheetProject> projects = const [],
  List<TimesheetClient> clients = const [acme, initech],
  TimesheetLearning learning = const TimesheetLearning(),
  Set<String> ownDomains = const {},
  List<TimeSpan> loggedElsewhere = const [],
  List<TimeSpan> draftedElsewhere = const [],
  Map<int, List<TimeSpan>> held = const {},
  String companyId = 'co',
}) => draftTimesheet(
  day: day,
  now: now,
  companyId: companyId,
  activity: activity,
  tasks: tasks,
  history: history,
  projects: projects,
  clients: clients,
  learning: learning,
  ownDomains: ownDomains,
  loggedElsewhere: loggedElsewhere,
  draftedElsewhere: draftedElsewhere,
  held: held,
);

void main() {
  group('the matching order', () {
    test('a rule decides alone, over every other match', () {
      final out = draft(
        [rec('com.figma.Desktop', 'Acme logo', at(10), at(11))],
        learning: const TimesheetLearning(
          rules: [
            TimesheetRule(
              id: 'r1',
              appId: 'com.figma.Desktop',
              destination: NewTaskDestination(clientId: 'initech'),
            ),
          ],
        ),
      );
      final d = out.drafts.single;
      expect(d.destination!.key, 'new:initech|');
      expect(d.confidence, DraftConfidence.sure);
      expect(d.reason, const DraftReason(MatchTier.rule, 'r1'));
      expect(d.candidates, hasLength(1));
    });

    test('a not-work rule keeps the time out of the drafts', () {
      final out = draft(
        [
          rec('com.apple.MobileSMS', 'Messages', at(10), at(10, 30)),
          rec('com.figma.Desktop', 'Acme logo', at(10, 30), at(11)),
        ],
        learning: const TimesheetLearning(
          rules: [
            TimesheetRule(id: 'r', appId: 'com.apple.MobileSMS', notWork: true),
          ],
        ),
      );
      expect(out.drafts.single.start, at(10, 30));
      expect(out.notWork.single.length, const Duration(minutes: 30));
    });

    test('a learned choice is sure, and outranks a name in the title', () {
      final learning = const TimesheetLearning().learn(
        appId: 'com.adobe.illustrator',
        titleKey: 'acme logo_v3.ai',
        destination: const NewTaskDestination(clientId: 'initech'),
        at: at(9, 0, monday),
      );
      final d = draft([
        rec(
          'com.adobe.illustrator',
          'Acme logo_v3.ai @ 66% (RGB)',
          at(16),
          at(17),
        ),
      ], learning: learning).drafts.single;
      expect(d.destination!.key, 'new:initech|');
      expect(d.reason!.tier, MatchTier.learned);
      expect(d.confidence, DraftConfidence.sure);
      expect(d.candidates.map((c) => c.destination.key), contains('new:acme|'));
    });

    test('a learned choice stands only for the part of the title it kept: a '
        'client named in the rest comes first, to check', () {
      final learning = const TimesheetLearning().learn(
        appId: 'com.microsoft.VSCode',
        titleKey: 'index.html',
        destination: const NewTaskDestination(clientId: 'acme'),
        at: at(9, 0, monday),
      );
      TimesheetDraft of(String title, {ActivityEvent? event}) => draft(
        [rec('com.microsoft.VSCode', title, at(16), at(17), event: event)],
        learning: learning,
        clients: const [
          acme,
          initech,
          TimesheetClient(id: 'dex', name: 'Dex'),
        ],
      ).drafts.single;
      for (final d in [
        of('index.html — Initech'),
        of('index.html — initech.io'),
        of('index.html — Dex'),
        of(
          'index.html',
          event: const ActivityEvent(
            key: 'k',
            title: 'Call',
            attendeeDomains: ['initech.io'],
          ),
        ),
      ]) {
        expect(d.destination!.key, anyOf('new:initech|', 'new:dex|'));
        expect(d.confidence, DraftConfidence.check);
        expect(
          d.candidates.map((c) => c.destination.key),
          contains('new:acme|'),
        );
      }
      for (final title in ['index.html — Acme', 'index.html — Untitled']) {
        final d = of(title);
        expect(d.destination!.key, 'new:acme|');
        expect(d.reason!.tier, MatchTier.learned);
        expect(d.confidence, DraftConfidence.sure);
      }
    });

    test('a series logged for two clients is to check, the latest first, until '
        'one is picked for it', () {
      Task week(String id, String client, DateTime when) => task(
        id,
        clientId: client,
        meta: const TaskMeta(calendarEventId: '7:device:office@1773100800'),
        log: [entry(when, when.add(const Duration(hours: 1)))],
      );
      TimesheetDraft of(
        List<Task> tasks, {
        TimesheetLearning learning = const TimesheetLearning(),
      }) => draft(
        [
          rec(
            'us.zoom.xos',
            'Zoom Meeting',
            at(9),
            at(9, 30),
            event: const ActivityEvent(
              key: 'device:office@1773705600',
              title: 'Office hours',
            ),
          ),
        ],
        tasks: tasks,
        learning: learning,
      ).drafts.single;
      final first = week('a', 'acme', at(9, 0, day.addDays(-14)));
      final second = week('b', 'initech', at(9, 0, day.addDays(-7)));
      final d = of([first, second]);
      expect(d.destination, const ExistingTaskDestination('b'));
      expect(d.confidence, DraftConfidence.check);
      expect(
        d.candidates.map((c) => c.destination.key),
        containsAll(['task:a', 'task:b']),
      );
      // The same client's: no doubt whose it is, and the latest takes it.
      final same = of([first, week('c', 'acme', at(9, 0, day.addDays(-7)))]);
      expect(same.destination, const ExistingTaskDestination('c'));
      expect(same.confidence, DraftConfidence.sure);
      // Invoiced, the other one still says it was for them.
      final billed = of([first.copyWith(invoiceId: 'inv'), second]);
      expect(billed.destination, const ExistingTaskDestination('b'));
      expect(billed.confidence, DraftConfidence.check);
      final picked = of(
        [first, second],
        learning: const TimesheetLearning().learn(
          appId: kCalendarAppId,
          titleKey: 'device:office',
          destination: const ExistingTaskDestination('a'),
          at: at(9, 0, day.addDays(-7)),
        ),
      );
      expect(picked.destination, const ExistingTaskDestination('a'));
      expect(picked.confidence, DraftConfidence.sure);
    });

    test('a meeting of a series logged to a task goes to that task', () {
      final logged = task(
        'sync',
        clientId: 'acme',
        meta: const TaskMeta(calendarEventId: '7:device:weekly@1773100800'),
      );
      final d = draft(
        [
          rec(
            'us.zoom.xos',
            'Zoom Meeting',
            at(9),
            at(9, 30),
            event: const ActivityEvent(
              key: 'device:weekly@1773705600',
              title: 'Weekly sync',
            ),
          ),
        ],
        tasks: [logged],
      ).drafts.single;
      expect(d.destination, const ExistingTaskDestination('sync'));
      expect(d.reason!.tier, MatchTier.learned);
    });

    test('a task number with # or a task name finds the task', () {
      final t = task(
        't42',
        number: '0042',
        description: 'Homepage redesign',
        clientId: 'acme',
      );
      final byNumber = draft(
        [rec('com.apple.Terminal', 'fix #0042 header', at(10), at(10, 30))],
        tasks: [t],
      ).drafts.single;
      expect(byNumber.destination, const ExistingTaskDestination('t42'));
      expect(byNumber.reason, const DraftReason(MatchTier.name, '#0042'));

      final byName = draft(
        [
          rec(
            'com.figma.Desktop',
            'Homepage redesign – Acme – Figma',
            at(10),
            at(11),
          ),
        ],
        tasks: [t],
      ).drafts.single;
      expect(byName.destination, const ExistingTaskDestination('t42'));
      expect(
        byName.confidence,
        DraftConfidence.sure,
        reason: 'its client, matched too, is the same work',
      );

      final bare = draft(
        [rec('com.apple.Preview', 'invoice 0042.pdf', at(10), at(10, 30))],
        tasks: [t],
      ).drafts;
      expect(
        bare.single.confidence,
        DraftConfidence.unassigned,
        reason: 'a bare number is too common to trust',
      );
    });

    test('an invoiced task by name drafts a new task under its client', () {
      final t = task(
        'old',
        description: 'Homepage redesign',
        clientId: 'acme',
        invoiceId: 'inv',
      );
      final d = draft(
        [rec('com.figma.Desktop', 'Homepage redesign', at(10), at(11))],
        tasks: [t],
      ).drafts.single;
      expect(d.destination!.key, 'new:acme|');
    });

    test('a project name drafts a new task under the project, named from the '
        'title', () {
      final d = draft(
        [rec('com.figma.Desktop', 'Brand refresh – Figma', at(10), at(11))],
        projects: const [
          TimesheetProject(id: 'p1', name: 'Brand refresh', clientId: 'acme'),
        ],
      ).drafts.single;
      expect(
        d.destination,
        const NewTaskDestination(
          clientId: 'acme',
          projectId: 'p1',
          name: 'Brand refresh',
        ),
      );
      expect(d.confidence, DraftConfidence.sure);
    });

    test('two clients in the title: check, with both', () {
      final d = draft([
        rec('com.apple.mail', 'Acme and Initech intro', at(10), at(11)),
      ]).drafts.single;
      expect(d.confidence, DraftConfidence.check);
      expect(d.candidates.map((c) => c.destination.key).toSet(), {
        'new:acme|',
        'new:initech|',
      });
    });

    test('attendee domains find the client; public and own domains never '
        'do', () {
      ActivityRecord meeting(List<String> domains) => rec(
        'us.zoom.xos',
        'Zoom Meeting',
        at(9, 30),
        at(10),
        event: ActivityEvent(
          key: 'device:k@1',
          title: 'Kickoff call',
          attendeeDomains: domains,
        ),
      );
      final d = draft([
        meeting(['acme.com', 'gmail.com']),
      ]).drafts.single;
      expect(
        d.destination,
        const NewTaskDestination(clientId: 'acme', name: 'Kickoff call'),
      );
      expect(d.reason, const DraftReason(MatchTier.domain, 'acme.com'));
      expect(d.confidence, DraftConfidence.sure);

      expect(
        draft([
          meeting(['gmail.com']),
        ]).drafts.single.confidence,
        DraftConfidence.unassigned,
      );
      expect(
        draft(
          [
            meeting(['acme.com']),
          ],
          ownDomains: {'acme.com'},
        ).drafts.single.confidence,
        DraftConfidence.unassigned,
      );
    });

    test('every name a title holds is found, whatever words it shares with '
        'others or is made of', () {
      const names = [
        'Project 12',
        'Project 13',
        'Project',
        'A&B',
        "O'Neil Sons",
        '***',
        'Müller',
      ];
      Set<String> found(String title) => {
        for (final c in draft(
          [rec('app', title, at(9), at(10))],
          clients: [
            for (final (i, n) in names.indexed)
              TimesheetClient(id: '$i', name: n),
          ],
        ).drafts.single.candidates)
          names[int.parse((c.destination as NewTaskDestination).clientId)],
      };
      expect(found('Plan for PROJECT 13 (draft)'), {'Project 13', 'Project'});
      expect(found('project 123'), {'Project'});
      expect(found("a&b with o'neil sons"), {'A&B', "O'Neil Sons"});
      expect(found('*** urgent ***'), {'***'});
      expect(found('müllerei'), isEmpty);
    });

    test('a meeting answered Maybe is to be checked, and takes no time from an '
        'app that matched', () {
      ActivityRecord meeting({required bool maybe}) => rec(
        kCalendarAppId,
        '',
        at(10),
        at(11),
        event: ActivityEvent(
          key: 'device:k@1',
          title: 'Kickoff call',
          attendeeDomains: const ['acme.com'],
          maybe: maybe,
        ),
      );
      const globex = TimesheetClient(id: 'globex', name: 'Globex');
      final worked = rec('com.figma.Desktop', 'Globex deck', at(10), at(11));
      List<(String?, DraftConfidence)> drafted(
        List<ActivityRecord> records,
      ) => [
        for (final d in draft(records, clients: const [acme, globex]).drafts)
          ((d.destination as NewTaskDestination?)?.clientId, d.confidence),
      ];
      expect(drafted([meeting(maybe: false)]), [
        ('acme', DraftConfidence.sure),
      ]);
      expect(drafted([meeting(maybe: true)]), [
        ('acme', DraftConfidence.check),
      ]);
      expect(drafted([meeting(maybe: false), worked]).single.$1, 'acme');
      expect(drafted([meeting(maybe: true), worked]).single.$1, 'globex');
      // Nor from a meeting accepted, matched or not.
      final accepted = rec(
        kCalendarAppId,
        '',
        at(10),
        at(11),
        event: const ActivityEvent(key: 'device:a@1', title: 'Standup'),
      );
      expect(drafted([meeting(maybe: true), accepted]).single.$1, isNull);
    });

    test('a client domain in the title counts', () {
      const globex = TimesheetClient(
        id: 'globex',
        name: 'Globex',
        domains: {'gxc.com'},
      );
      final d = draft(
        [
          rec(
            'com.apple.mail',
            'Re: March invoice – jane@gxc.com',
            at(10),
            at(10, 20),
          ),
        ],
        clients: const [acme, globex],
      ).drafts.single;
      expect(d.destination!.key, 'new:globex|');
      expect(d.reason, const DraftReason(MatchTier.domain, 'gxc.com'));
    });

    test("history: the same document's time logged to a task before", () {
      final logo = task(
        'logo',
        description: 'Logo variations',
        clientId: 'initech',
        log: [entry(at(9, 0, monday), at(10, 0, monday))],
      );
      final d = draft(
        [
          rec(
            'com.adobe.illustrator',
            'logo_v3.ai @ 50%',
            at(16, 15),
            at(17, 5),
          ),
        ],
        tasks: [logo],
        history: [
          rec(
            'com.adobe.illustrator',
            'logo_v3.ai @ 66% (RGB/Preview)',
            at(9, 0, monday),
            at(9, 50, monday),
          ),
        ],
      ).drafts.single;
      expect(d.destination, const ExistingTaskDestination('logo'));
      expect(d.reason, const DraftReason(MatchTier.history, 'logo_v3.ai'));
    });
  });

  group('a rule or learned choice whose task can no longer take time', () {
    final invoiced = task(
      'inv',
      description: 'Logo',
      clientId: 'acme',
      projectId: 'p1',
      invoiceId: 'i1',
    );
    const rule = TimesheetRule(
      id: 'r',
      appId: 'com.figma.Desktop',
      destination: ExistingTaskDestination('inv'),
    );

    test('a rule: a check draft under its client and project', () {
      final d = draft(
        [rec('com.figma.Desktop', 'Untitled', at(10), at(11))],
        tasks: [invoiced],
        learning: const TimesheetLearning(rules: [rule]),
      ).drafts.single;
      expect(d.destination!.key, 'new:acme|p1');
      expect(d.confidence, DraftConfidence.check);
    });

    test('a rule naming a task this device does not hold falls to the next '
        'tier', () {
      final d = draft([
        rec('com.figma.Desktop', 'Initech logo', at(10), at(11)),
      ], learning: const TimesheetLearning(rules: [rule])).drafts.single;
      expect(d.destination!.key, 'new:initech|');
      expect(d.reason!.tier, MatchTier.name);
    });

    test('a learned choice: the same', () {
      final archived = task(
        'arc',
        clientId: 'acme',
      ).copyWith(archivedAt: at(8));
      final learning = const TimesheetLearning().learn(
        appId: 'com.figma.Desktop',
        titleKey: 'untitled',
        destination: const ExistingTaskDestination('arc'),
        at: at(9, 0, monday),
      );
      final d = draft(
        [rec('com.figma.Desktop', 'Untitled', at(10), at(11))],
        tasks: [archived],
        learning: learning,
      ).drafts.single;
      expect(d.destination!.key, 'new:acme|');
      expect(d.confidence, DraftConfidence.check);
    });

    test('a learned choice unused for 90 days no longer counts', () {
      final learning = const TimesheetLearning().learn(
        appId: 'com.figma.Desktop',
        titleKey: 'untitled',
        destination: const NewTaskDestination(clientId: 'acme'),
        at: now.subtract(kLearnedChoiceExpiry),
      );
      final d = draft([
        rec('com.figma.Desktop', 'Untitled', at(10), at(11)),
      ], learning: learning).drafts.single;
      expect(d.confidence, DraftConfidence.unassigned);
    });
  });

  group('overlapping records', () {
    final homepage = task(
      'hp',
      description: 'Homepage redesign',
      clientId: 'initech',
    );
    final figma = rec('com.figma.Desktop', 'Homepage redesign', at(9), at(10));
    final meeting = rec(
      'us.zoom.xos',
      'Zoom Meeting',
      at(9, 30),
      at(10, 30),
      event: const ActivityEvent(
        key: 'device:k@1',
        title: 'Kickoff',
        attendeeDomains: ['acme.com'],
      ),
    );

    test('a matched meeting takes the minutes it shares with an app; each '
        'minute is drafted once', () {
      final out = draft([figma, meeting], tasks: [homepage]);
      expect(out.drafts.map((d) => (d.start, d.end, d.destination!.key)), [
        (at(9), at(9, 30), 'task:hp'),
        (at(9, 30), at(10, 30), 'new:acme|'),
      ]);
    });

    test("the user's own rule beats the meeting", () {
      final out = draft(
        [figma, meeting],
        tasks: [homepage],
        learning: const TimesheetLearning(
          rules: [
            TimesheetRule(
              id: 'r',
              appId: 'com.figma.Desktop',
              destination: ExistingTaskDestination('hp'),
            ),
          ],
        ),
      );
      expect(out.drafts.map((d) => (d.start, d.end, d.destination!.key)), [
        (at(9), at(10), 'task:hp'),
        (at(10), at(10, 30), 'new:acme|'),
      ]);
    });

    test('an idle stretch in one record that another covers is not Away', () {
      final out = draft([
        rec(
          'com.apple.mail',
          'Inbox',
          at(9),
          at(10),
          gaps: [
            ActivityGap(
              start: at(9, 10),
              end: at(9, 50),
              kind: ActivityGapKind.idle,
            ),
          ],
        ),
        meeting.copyWith(start: at(9), end: at(10)),
      ]);
      expect(out.away, isEmpty);
    });
  });

  test("a record is drafted on the day it was stored on, not today's time "
      "zone's", () {
    final late = ActivityRecord(
      appId: 'com.figma.Desktop',
      appName: 'Figma',
      title: 'Acme logo',
      start: DateTime.utc(2026, 3, 16, 23, 30),
      end: DateTime.utc(2026, 3, 16, 23, 50),
      day: day,
    );
    expect(draft([late]).drafts.single.start, late.start);
  });

  group('what is never drafted', () {
    test('time a logged entry or the running timer covers', () {
      final out = draft(
        [rec('com.figma.Desktop', 'Acme logo', at(10), at(16))],
        tasks: [
          task('a', log: [entry(at(11, 45), at(13, 15))]),
          task('b', log: [entry(at(13, 45), null)]),
        ],
      );
      expect(out.drafts.map((d) => (d.start, d.end)), [
        (at(10), at(11, 45)),
        (at(13, 15), at(13, 45)),
      ]);
    });

    test('a booking (booked for today, not started) covers nothing', () {
      final out = draft(
        [rec('com.figma.Desktop', 'Acme logo', at(16), at(17, 30))],
        tasks: [
          task('b', log: [entry(at(17), at(18))], dueDate: day),
        ],
      );
      expect(out.drafts.single.length, const Duration(minutes: 90));
    });

    test('idle and away are not counted; ten minutes or more is Away, with '
        'its meeting', () {
      const lunch = ActivityEvent(key: 'device:l@1', title: 'Lunch with Acme');
      final out = draft([
        rec(
          'com.figma.Desktop',
          'Acme logo',
          at(12),
          at(14),
          gaps: [
            ActivityGap(
              start: at(12, 30),
              end: at(12, 35),
              kind: ActivityGapKind.idle,
            ),
            ActivityGap(
              start: at(13, 15),
              end: at(13, 45),
              kind: ActivityGapKind.away,
            ),
          ],
        ),
        rec(
          '',
          null,
          at(14),
          at(14, 30),
          event: lunch,
          gaps: [
            ActivityGap(
              start: at(14),
              end: at(14, 30),
              kind: ActivityGapKind.away,
            ),
          ],
        ),
      ]);
      expect(
        out.drafts.fold(Duration.zero, (s, d) => s + d.length),
        const Duration(minutes: 85),
      );
      expect(out.away.map((a) => (a.start, a.end)), [
        (at(13, 15), at(13, 45)),
        (at(14), at(14, 30)),
      ]);
      expect(out.away.last.event?.title, 'Lunch with Acme');
      expect(out.away.first.destination, isNull, reason: 'no meeting');
      expect(
        (out.away.last.destination! as NewTaskDestination).clientId,
        'acme',
        reason: 'where the meeting would go',
      );
      expect(out.away.last.wholeEvent, isTrue);
    });

    test('a break logged to a task says nothing about the document open '
        'around it, work in it does', () {
      TimesheetDay on(TimeEntry entry) => draft(
        [
          rec(
            'com.figma.Desktop',
            'x.ai',
            at(11),
            at(14),
            gaps: [
              ActivityGap(
                start: at(12),
                end: at(13),
                kind: ActivityGapKind.away,
              ),
            ],
          ),
        ],
        tasks: [
          task('lunch', description: 'Lunch', log: [entry]),
        ],
      );
      final lunch = on(TimeEntry(start: at(12), stop: at(13)));
      expect(lunch.drafts, hasLength(2));
      expect(lunch.drafts.map((d) => d.confidence).toSet(), {
        DraftConfidence.unassigned,
      });
      final worked = on(TimeEntry(start: at(11), stop: at(11, 30)));
      expect(worked.drafts.map((d) => d.confidence).toSet(), {
        DraftConfidence.sure,
      });
    });

    test('a draft under five minutes', () {
      expect(
        draft([rec('com.figma.Desktop', 'Acme', at(10), at(10, 4))]).drafts,
        isEmpty,
      );
    });
  });

  group('merging', () {
    test('adjacent spans to one place merge across a short gap, not a logged '
        'block', () {
      final out = draft(
        [
          rec('com.figma.Desktop', 'Acme logo', at(10), at(10, 30)),
          rec('com.figma.Desktop', 'Acme logo', at(10, 34), at(11)),
          rec('com.figma.Desktop', 'Acme logo', at(11, 3), at(11, 30)),
        ],
        tasks: [
          task('x', log: [entry(at(11), at(11, 2))]),
        ],
      );
      expect(out.drafts.map((d) => (d.start, d.end)), [
        (at(10), at(11)),
        (at(11, 3), at(11, 30)),
      ]);
      expect(out.drafts.first.length, const Duration(minutes: 56));
    });

    test('a short glance elsewhere is part of the work, and the evidence sums '
        'to the draft', () {
      final d = draft([
        rec('com.adobe.illustrator', 'Acme logo', at(16, 15), at(16, 53)),
        rec('com.apple.finder', 'Downloads', at(16, 53), at(16, 56)),
        rec('com.adobe.illustrator', 'Acme logo', at(16, 56), at(17, 5)),
      ]).drafts.single;
      expect(d.destination!.key, 'new:acme|');
      expect(d.length, const Duration(minutes: 50));
      expect(d.evidence.map((e) => (e.appId, e.length.inMinutes)), [
        ('com.adobe.illustrator', 47),
        ('com.apple.finder', 3),
      ]);
      expect(d.evidence.fold(Duration.zero, (s, e) => s + e.length), d.length);
    });

    test('unmatched apps together are one unassigned draft', () {
      final d = draft([
        rec('com.apple.mail', 'Inbox', at(17, 5), at(17, 15)),
        rec('com.tinyspeck.slackmacgap', 'general', at(17, 15), at(17, 25)),
        rec('com.apple.Safari', 'News', at(17, 25), at(17, 35)),
      ]).drafts.single;
      expect(d.confidence, DraftConfidence.unassigned);
      expect(d.destination, isNull);
      expect(d.length, const Duration(minutes: 30));
      expect(d.evidence, hasLength(3));
    });
  });

  group('other companies', () {
    test("a record another company claimed is not drafted; this company's "
        'and unclaimed ones are', () {
      final out = draft([
        rec('a', 'Acme', at(9), at(10), companyId: 'other'),
        rec('a', 'Acme', at(10), at(11), companyId: 'co'),
        rec('a', 'Acme', at(11), at(12)),
      ]);
      expect(out.drafts.single.start, at(10));
    });

    test("another company's logged time is never drafted; its drafts take "
        'only unassigned time here', () {
      final out = draft(
        [
          rec('com.figma.Desktop', 'Acme logo', at(9), at(10)),
          rec('com.apple.mail', 'Inbox', at(10), at(11)),
          rec('com.figma.Desktop', 'Acme logo', at(11), at(12)),
        ],
        loggedElsewhere: [(start: at(11), end: at(12))],
        draftedElsewhere: [(start: at(9), end: at(11))],
      );
      expect(out.drafts.map((d) => (d.start, d.end, d.confidence)), [
        (at(9), at(10), DraftConfidence.sure),
      ]);
    });
  });

  group('held time', () {
    final records = [
      rec('com.figma.Desktop', 'Acme logo', at(9), at(9, 30)),
      rec('com.apple.mail', 'Inbox', at(9, 30), at(9, 33)),
      rec('com.figma.Desktop', 'Acme logo', at(9, 33), at(12)),
    ];

    test('is one draft of its own, at any edge, and no minute is lost', () {
      expect(draft(records).drafts, hasLength(1));
      for (final edge in [at(9, 10), at(9, 30), at(9, 31), at(9, 33), at(11)]) {
        final out = draft(
          records,
          held: {
            1: [(start: at(9), end: edge)],
            2: [(start: edge, end: at(12))],
          },
        );
        expect(
          [for (final d in out.drafts) (d.heldKey, d.spans.single)],
          [(1, (start: at(9), end: edge)), (2, (start: edge, end: at(12)))],
          reason: '$edge',
        );
      }
    });

    test('takes nothing recorded after it, which drafts by itself', () {
      final out = draft(
        records,
        held: {
          7: [(start: at(9), end: at(10))],
        },
      );
      expect(
        [for (final d in out.drafts) (d.heldKey, d.start, d.end)],
        [(7, at(9), at(10)), (null, at(10), at(12))],
      );
    });

    test('stays whole whatever its parts match, and two places are to '
        'check', () {
      final out = draft(
        [
          rec('com.figma.Desktop', 'Acme logo', at(9), at(9, 40)),
          rec('com.figma.Desktop', 'Initech logo', at(9, 40), at(10)),
        ],
        held: {
          1: [(start: at(9), end: at(10))],
        },
      );
      final d = out.drafts.single;
      expect((d.start, d.end), (at(9), at(10)));
      expect(d.confidence, DraftConfidence.check);
      expect(d.candidates, hasLength(2));
      expect(
        d.evidence.fold(Duration.zero, (sum, e) => sum + e.length),
        d.length,
      );
    });

    test('is sure only where the rest of it is a glance', () {
      DraftConfidence of(
        int matched, {
        String other = 'Inbox',
        TimesheetLearning learning = const TimesheetLearning(),
      }) => draft(
        [
          rec('com.figma.Desktop', 'Acme logo', at(9), at(9, matched)),
          rec('com.apple.mail', other, at(9, matched), at(9, 30)),
        ],
        learning: learning,
        held: {
          1: [(start: at(9), end: at(9, 30))],
        },
      ).drafts.single.confidence;
      expect(of(26), DraftConfidence.sure);
      expect(of(25), DraftConfidence.check);
      expect(of(6), DraftConfidence.check);
      expect(
        of(
          28,
          learning: const TimesheetLearning(
            rules: [
              TimesheetRule(id: 'r1', appId: 'com.apple.mail', notWork: true),
            ],
          ),
        ),
        DraftConfidence.check,
        reason: 'not work is never taken in',
      );
    });

    test('names a new task by a document of its own place', () {
      final out = draft(
        [
          rec('com.figma.Desktop', 'Acme logo', at(9), at(9, 10)),
          rec('com.figma.Desktop', 'Initech site', at(9, 10), at(9, 25)),
          rec('com.figma.Desktop', 'Acme card', at(9, 25), at(9, 36)),
        ],
        held: {
          1: [(start: at(9), end: at(9, 36))],
        },
      );
      expect(out.drafts.single.suggestedName, 'Acme card');
    });

    test('gives way to time logged since', () {
      final out = draft(
        records,
        held: {
          1: [(start: at(9), end: at(12))],
        },
        loggedElsewhere: [(start: at(9), end: at(10))],
      );
      final d = out.drafts.single;
      expect((d.heldKey, d.start, d.end), (1, at(10), at(12)));
    });
  });

  test('a new task is named by what matched, never by a glance absorbed into '
      'its time', () {
    final out = draft([
      rec('com.figma.Desktop', 'Acme logo', at(9), at(9, 3)),
      rec('com.apple.Preview', 'Divorce papers', at(9, 3), at(9, 7)),
      rec('com.figma.Desktop', 'Acme poster', at(9, 7), at(9, 10)),
    ]);
    final to = out.drafts.single.destination! as NewTaskDestination;
    expect(to.name, startsWith('Acme'));
  });

  test('the same inputs in any order give the same drafts', () {
    final records = [
      rec('com.figma.Desktop', 'Acme logo', at(10), at(11)),
      rec('com.apple.mail', 'Acme and Initech intro', at(11), at(11, 30)),
      rec('com.apple.Safari', 'News', at(13), at(13, 20)),
    ];
    String shape(TimesheetDay d) => [
      for (final x in d.drafts)
        '${x.start}-${x.end}:${x.confidence.name}:'
            '${x.candidates.map((c) => c.toString()).join(',')}',
    ].join(';');
    expect(shape(draft(records.reversed.toList())), shape(draft(records)));
  });
}
