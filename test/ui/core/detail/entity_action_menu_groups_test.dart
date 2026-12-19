import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/ui/core/detail/entity_detail_actions_row.dart';
import 'package:admin/ui/core/list/entity_actions_popup_button.dart';

import '../../../_localization_helper.dart';
import '../../../_responsive_helper.dart';

/// `EntityActionItem.menuChildrenFor` draws the dividers in a record's `⋮`
/// menu. Two things ask for one — the first lifecycle item, and any item
/// marked `startsGroup` — and the rule for both is the same: never two in a
/// row, never one at the top.

EntityActionItem<String> _item(
  String kind, {
  bool startsGroup = false,
  bool isLifecycle = false,
  bool enabled = true,
}) => EntityActionItem<String>(
  kind: kind,
  icon: Icons.bolt,
  label: kind,
  enabled: enabled,
  startsGroup: startsGroup,
  isLifecycle: isLifecycle,
  onTap: () {},
);

/// A "Clone" group over [children].
EntityActionItem<String> _group(
  List<EntityActionItem<String>> children, {
  bool startsGroup = false,
}) => EntityActionItem<String>(
  kind: 'clone',
  icon: Icons.copy,
  label: 'Clone',
  enabled: children.any((c) => c.enabled),
  startsGroup: startsGroup,
  children: children,
);

/// Sets the window, not just the surface: `setSurfaceSize` leaves
/// `MediaQuery` at 800 x 600, and the menu reads the window's width.
void _window(WidgetTester tester, double width) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 900);
  addTearDown(tester.view.reset);
}

/// The menu at a window [width] as a string: item labels, `|` for a
/// divider, `Label>` for a fly-out.
Future<String> _shapeAt(
  WidgetTester tester,
  double width,
  List<EntityActionItem<String>> items,
) async {
  _window(tester, width);
  late List<Widget> children;
  await tester.pumpWidget(
    MaterialApp(
      theme: buildInTheme(InTheme.light),
      home: Builder(
        builder: (context) {
          children = EntityActionItem.menuChildrenFor<String>(context, items);
          return const SizedBox();
        },
      ),
    ),
  );
  return [
    for (final c in children)
      switch (c) {
        Divider() => '|',
        SubmenuButton(:final child) => '${(child! as Text).data}>',
        MenuItemButton(:final child) => (child! as Text).data!,
        _ => '?',
      },
  ].join(' ');
}

/// The menu as a string: item labels, with `|` for a divider.
Future<String> _shape(
  WidgetTester tester,
  List<EntityActionItem<String>> items,
) async {
  late List<Widget> children;
  await pumpAt(
    tester,
    400,
    Builder(
      builder: (context) {
        children = EntityActionItem.menuChildrenFor<String>(context, items);
        return const SizedBox();
      },
    ),
  );
  return [
    for (final c in children)
      c is Divider ? '|' : ((c as MenuItemButton).child! as Text).data!,
  ].join(' ');
}

void main() {
  testWidgets('a group break draws a divider above its first item', (
    tester,
  ) async {
    expect(
      await _shape(tester, [
        _item('statement'),
        _item('portal'),
        _item('comment', startsGroup: true),
        _item('call'),
        _item('clone', startsGroup: true),
      ]),
      'statement portal | comment call | clone',
    );
  });

  testWidgets('no divider at the top of the menu', (tester) async {
    expect(
      await _shape(tester, [_item('a', startsGroup: true), _item('b')]),
      'a b',
    );
  });

  testWidgets('a hidden item does not leave its divider behind', (
    tester,
  ) async {
    // A whole group gated away (no permission) must not leave two dividers
    // back to back, or one above nothing.
    expect(
      await _shape(tester, [
        _item('a'),
        _item('b', startsGroup: true, enabled: false),
        _item('c', startsGroup: true),
      ]),
      'a | c',
    );
  });

  testWidgets('the lifecycle divider is still exactly one', (tester) async {
    expect(
      await _shape(tester, [
        _item('a'),
        _item('copy', startsGroup: true),
        _item('archive', isLifecycle: true),
        _item('delete', isLifecycle: true),
      ]),
      'a | copy | archive delete',
    );
  });

  testWidgets('a lifecycle-only slice opens without a divider', (tester) async {
    // The overflow "More" menu whose hidden tail is all lifecycle.
    expect(
      await _shape(tester, [
        _item('archive', isLifecycle: true),
        _item('delete', isLifecycle: true),
      ]),
      'archive delete',
    );
  });

  // On a phone a fly-out that fits on neither side of its parent is placed
  // flush with the screen's edge, over the parent, whose left strip still
  // showed ("C", "R", "A", "L"). Narrower than 600 the group's children are
  // listed in its place.
  group('a group, by window width', () {
    final clone = [_item('Clone to Invoice'), _item('Clone to Credit')];

    testWidgets('narrow, its children are listed between dividers', (
      tester,
    ) async {
      expect(
        await _shapeAt(tester, 390, [
          _item('Edit'),
          _group(clone),
          _item('Email'),
        ]),
        'Edit | Clone to Invoice Clone to Credit | Email',
      );
    });

    testWidgets('wide, it stays a fly-out', (tester) async {
      expect(
        await _shapeAt(tester, 1000, [
          _item('Edit'),
          _group(clone),
          _item('Email'),
        ]),
        'Edit Clone> Email',
      );
    });

    testWidgets('narrow, no divider at the top, the bottom, or twice', (
      tester,
    ) async {
      // First and last in the menu: no divider before or after.
      expect(
        await _shapeAt(tester, 390, [_group(clone)]),
        'Clone to Invoice Clone to Credit',
      );
      // A group that starts a section, then the lifecycle section: one
      // divider each side.
      expect(
        await _shapeAt(tester, 390, [
          _item('Edit'),
          _group(clone, startsGroup: true),
          _item('Archive', isLifecycle: true),
        ]),
        'Edit | Clone to Invoice Clone to Credit | Archive',
      );
      // Two groups back to back share one divider.
      expect(
        await _shapeAt(tester, 390, [
          _group(clone),
          _group([_item('New Invoice')]),
          _item('Email'),
        ]),
        'Clone to Invoice Clone to Credit | New Invoice | Email',
      );
      // A group with nothing to list leaves nothing, dividers included.
      expect(
        await _shapeAt(tester, 390, [
          _item('Edit'),
          _group([_item('Clone to Quote', enabled: false)]),
        ]),
        'Edit',
      );
    });
  });

  Future<void> openRowMenu(WidgetTester tester, double width) async {
    _window(tester, width);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: Align(
            alignment: AlignmentDirectional.topEnd,
            child: EntityActionsPopupButton<String>(
              items: [
                _item('Email'),
                _group([_item('Clone to Invoice'), _item('Clone to Credit')]),
                _item('Archive', isLifecycle: true),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
  }

  testWidgets('a phone-width ⋮ shows Clone to Credit directly, with no '
      'fly-out', (tester) async {
    await openRowMenu(tester, 390);
    expect(find.byType(SubmenuButton), findsNothing);
    expect(find.text('Clone to Credit'), findsOneWidget);
    await tester.tap(find.text('Clone to Credit'));
    await tester.pumpAndSettle();
    expect(find.text('Email'), findsNothing, reason: 'the pick closed it');
  });

  testWidgets('at 1000 px the ⋮ keeps its Clone fly-out', (tester) async {
    await openRowMenu(tester, 1000);
    expect(find.byType(SubmenuButton), findsOneWidget);
    expect(find.text('Clone to Credit'), findsNothing);
    await tester.tap(find.text('Clone'));
    await tester.pumpAndSettle();
    expect(find.text('Clone to Credit'), findsOneWidget);
  });
}
