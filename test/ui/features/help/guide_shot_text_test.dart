import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/guide_shot_flags.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/ui/core/detail/entity_detail_actions_row.dart';
import 'package:admin/ui/core/widgets/searchable_dropdown_field.dart';
import 'package:admin/ui/features/help/guide_shot_hooks.dart';

import '../../../_localization_helper.dart';
import 'guide_shot_test_support.dart';

enum _A { alpha, beta, gamma, delta, epsilon }

/// `findText`, `countText` and `scrollTo` find each text a user sees once:
/// never a copy an action bar measured and hid, and also the chosen value of
/// a picker, which a field paints with no `Text` of its own.
void main() {
  setUp(() => GuideShotFlags.debugEnabled = true);
  tearDown(() => GuideShotFlags.debugEnabled = false);

  group('an action bar (OverflowView)', () {
    testWidgets('a "More" it laid out but did not draw is not a second '
        '"More"', (tester) async {
      final semantics = tester.ensureSemantics();
      // Capped at one button: Beta and Gamma go under the capped "More",
      // and the bar still lays out its own "More" for what does not fit.
      await tester.pumpWidget(_bar(width: 1000, maxInline: 1));
      expect(find.text('More'), findsOneWidget);
      expect(GuideShotHooks.countText('More'), 1);
      expect(GuideShotHooks.findText('More'), hasLength(1));
      // A screen reader hears it once too: the bar gives semantics only to
      // what it draws.
      expect(_semanticsLabels(tester, 'More'), 1);
      semantics.dispose();
    });

    testWidgets('a button squeezed under "More" is found only in the menu, '
        'once it opens', (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(_bar(width: 420));
      final hidden = [
        for (final label in _labels)
          if (find.text(label).evaluate().isEmpty) label,
      ];
      expect(hidden, isNotEmpty, reason: 'the bar must hide a button');
      for (final label in [..._labels, 'Edit', 'More']) {
        final drawn = find.text(label).evaluate().length;
        expect(GuideShotHooks.countText(label), drawn, reason: label);
        expect(GuideShotHooks.findText(label), hasLength(drawn), reason: label);
      }
      for (final label in hidden) {
        expect(_semanticsLabels(tester, label), 0, reason: label);
      }

      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      for (final label in hidden) {
        expect(GuideShotHooks.findText(label), hasLength(1), reason: label);
        expect(GuideShotHooks.countText(label), 1, reason: label);
      }
      semantics.dispose();
    });
  });

  group('a picker\'s chosen value', () {
    testWidgets('is found and ringed at its text, not the whole field', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          Column(
            children: [
              SizedBox(
                width: 360,
                child: SearchableDropdownField<String>(
                  label: 'Country',
                  items: const ['Canada', 'Chile'],
                  initialValue: 'Canada',
                  displayString: (s) => s,
                  idOf: (s) => s,
                  onChanged: (_) {},
                ),
              ),
              SizedBox(
                width: 360,
                child: TextField(
                  controller: TextEditingController(text: 'hunter22'),
                  obscureText: true,
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      final found = GuideShotHooks.findText('canada');
      expect(found, hasLength(1));
      final ring = Rect.fromLTWH(
        found.single['x']!,
        found.single['y']!,
        found.single['width']!,
        found.single['height']!,
      );
      final field = tester.getRect(find.byType(EditableText).first);
      expect(field.contains(ring.center), isTrue);
      expect(ring.width, lessThan(field.width / 2), reason: 'the text\'s box');
      expect(ring.width, greaterThan(0));
      expect(GuideShotHooks.countText('Canad'), 1);

      final scrolled = await drive(
        tester,
        GuideShotHooks.run('scrollTo', {'text': 'Canada'}),
      );
      expect(scrolled, {'ok': true, 'rect': found.single});

      // A password is never read out of its field.
      expect(GuideShotHooks.findText('hunter22'), isEmpty);
      expect(GuideShotHooks.countText('hunter'), 0);
    });

    testWidgets('a dropdown shows only its chosen item', (tester) async {
      await tester.pumpWidget(
        _host(
          SizedBox(
            width: 360,
            child: DropdownButtonFormField<String>(
              initialValue: 'Monthly',
              items: const [
                DropdownMenuItem(value: 'Weekly', child: Text('Weekly')),
                DropdownMenuItem(value: 'Monthly', child: Text('Monthly')),
              ],
              onChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(GuideShotHooks.findText('Monthly'), hasLength(1));
      expect(GuideShotHooks.findText('Weekly'), isEmpty);
    });
  });
}

const _labels = ['Alpha', 'Beta', 'Gamma', 'Delta', 'Epsilon'];

Widget _host(Widget child) => MaterialApp(
  theme: buildInTheme(InTheme.lightSand),
  localizationsDelegates: kTestLocalizationsDelegates,
  supportedLocales: kTestSupportedLocales,
  home: Scaffold(
    body: Align(alignment: AlignmentDirectional.topStart, child: child),
  ),
);

Widget _bar({required double width, int? maxInline}) {
  EntityActionItem<_A> item(_A kind, String label) => EntityActionItem<_A>(
    kind: kind,
    icon: Icons.circle,
    label: label,
    enabled: true,
    onTap: () {},
  );
  return _host(
    SizedBox(
      width: width,
      child: ActionBarLayoutScope(
        wide: true,
        maxInline: maxInline,
        child: EntityOverflowActionBar<_A>(
          leading: FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
            onPressed: () {},
            child: const Text('Edit'),
          ),
          items: [
            item(_A.alpha, 'Alpha'),
            item(_A.beta, 'Beta'),
            item(_A.gamma, 'Gamma'),
            if (maxInline == null) ...[
              item(_A.delta, 'Delta'),
              item(_A.epsilon, 'Epsilon'),
            ],
          ],
        ),
      ),
    ),
  );
}

/// How many nodes of the semantics tree read exactly [label].
int _semanticsLabels(WidgetTester tester, String label) => find.semantics
    .byLabel(RegExp('^${RegExp.escape(label)}\$'))
    .evaluate()
    .length;
