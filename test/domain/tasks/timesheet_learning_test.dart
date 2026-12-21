import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/tasks/timesheet_learning.dart';

void main() {
  group('activityTitleKey', () {
    test('keeps the document and drops the app decoration', () {
      expect(activityTitleKey('logo_v3.ai @ 66% (RGB/Preview)'), 'logo_v3.ai');
      expect(
        activityTitleKey('Homepage redesign – Figma'),
        'homepage redesign',
      );
      expect(
        activityTitleKey('● main.dart - admin - Visual Studio Code'),
        'main.dart',
      );
      expect(activityTitleKey('Inbox | Acme'), 'inbox');
      expect(activityTitleKey(null), '');
      expect(activityTitleKey('   '), '');
    });
  });

  group('TimesheetRule', () {
    const figma = TimesheetRule(
      id: 'r1',
      appId: 'com.figma.Desktop',
      destination: ExistingTaskDestination('t1'),
    );

    test('matches its app, and its phrase in any case', () {
      expect(figma.matches('com.figma.Desktop', const []), isTrue);
      expect(figma.matches('com.apple.mail', const []), isFalse);
      const phrase = TimesheetRule(id: 'r2', contains: 'ACME', notWork: true);
      expect(phrase.matches('any', const ['Weekly acme sync']), isTrue);
      expect(phrase.matches('any', const ['Weekly sync']), isFalse);
    });

    test('a rule with nothing to match or nowhere to go is dropped', () {
      expect(
        TimesheetRule.fromJson({
          'id': 'x',
          'to': {'t': 't1'},
        }),
        isNull,
        reason: 'no app or phrase',
      );
      expect(TimesheetRule.fromJson({'id': 'x', 'app': 'a'}), isNull);
      final back = TimesheetRule.fromJson(figma.toJson())!;
      expect(back.destination, const ExistingTaskDestination('t1'));
    });
  });

  group('TimesheetLearning', () {
    final t0 = DateTime.utc(2026, 3, 16, 17);

    test('the same choice again counts up; a different one replaces it', () {
      var l = const TimesheetLearning().learn(
        appId: 'a',
        titleKey: 'k',
        destination: const ExistingTaskDestination('t1'),
        at: t0,
      );
      l = l.learn(
        appId: 'a',
        titleKey: 'k',
        destination: const ExistingTaskDestination('t1'),
        at: t0,
      );
      expect(l.choiceFor('a', 'k')!.count, 2);
      l = l.learn(
        appId: 'a',
        titleKey: 'k',
        destination: const NewTaskDestination(clientId: 'c2'),
        at: t0,
      );
      expect(l.learned, hasLength(1));
      expect(l.choiceFor('a', 'k')!.count, 1);
      expect(l.choiceFor('a', 'k')!.destination.key, 'new:c2|');
    });

    test('keeps the most recently used choices, at most maxLearned', () {
      var l = const TimesheetLearning();
      for (var i = 0; i < TimesheetLearning.maxLearned + 5; i++) {
        l = l.learn(
          appId: 'a',
          titleKey: 'k$i',
          destination: const ExistingTaskDestination('t'),
          at: t0.add(Duration(minutes: i)),
        );
      }
      expect(l.learned, hasLength(TimesheetLearning.maxLearned));
      expect(l.choiceFor('a', 'k0'), isNull, reason: 'oldest out');
      expect(
        l.choiceFor('a', 'k${TimesheetLearning.maxLearned + 4}'),
        isNotNull,
      );
    });

    test('a choice unused for 90 days expires, and goes at the next write', () {
      final old = const TimesheetLearning().learn(
        appId: 'a',
        titleKey: 'old',
        destination: const ExistingTaskDestination('t'),
        at: t0,
      );
      final later = t0.add(kLearnedChoiceExpiry);
      expect(old.choiceFor('a', 'old'), isNotNull);
      expect(old.choiceFor('a', 'old', now: later), isNull);
      expect(
        old.choiceFor('a', 'old', now: later.subtract(const Duration(days: 1))),
        isNotNull,
      );
      final next = old.learn(
        appId: 'a',
        titleKey: 'new',
        destination: const ExistingTaskDestination('t'),
        at: later,
      );
      expect(next.learned.map((c) => c.titleKey), ['new']);
      expect(
        const TimesheetLearningStore(
          {},
        ).withCompany('co', old).withoutExpired(later).of('co').learned,
        isEmpty,
      );
    });

    test('forgetting the learned choices keeps the rules', () {
      final store = const TimesheetLearningStore().withCompany(
        'co',
        const TimesheetLearning(
          rules: [TimesheetRule(id: 'r', appId: 'm', notWork: true)],
        ).learn(
          appId: 'a',
          titleKey: 'k',
          destination: const ExistingTaskDestination('t'),
          at: t0,
        ),
      );
      final left = store.withoutLearned().of('co');
      expect(left.learned, isEmpty);
      expect(left.rules.single.id, 'r');
    });

    test('round-trips per company through the preference; junk is empty', () {
      final store = const TimesheetLearningStore().withCompany(
        'co',
        const TimesheetLearning(
          rules: [TimesheetRule(id: 'r', appId: 'm', notWork: true)],
        ).learn(
          appId: 'a',
          titleKey: 'k',
          destination: const NewTaskDestination(
            clientId: 'c',
            projectId: 'p',
            name: 'Logo',
          ),
          at: t0,
        ),
      );
      final back = TimesheetLearningStore.decode(store.encode());
      expect(back.of('co').rules.single.notWork, isTrue);
      expect(
        back.of('co').choiceFor('a', 'k')!.destination,
        const NewTaskDestination(clientId: 'c', projectId: 'p', name: 'Logo'),
      );
      expect(back.of('other').learned, isEmpty);
      expect(TimesheetLearningStore.decode('{nope').byCompany, isEmpty);
    });
  });
}
