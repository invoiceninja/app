import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/ui/core/widgets/beside_or_below.dart';
import 'package:admin/ui/core/widgets/leading_select_slot.dart';
import 'package:admin/ui/features/tasks/widgets/task_list_tile.dart';
import 'package:admin/ui/features/tasks/widgets/task_status_pill.dart';

import '_task_row_fakes.dart';

/// The test font draws every glyph a full em wide, so "In progress" and
/// "George Harrison" need about twice their real width: at 390 px they no
/// longer fit side by side here, though in the app's own font they do on a
/// 390 px phone. The side-by-side cases use a wider row, still the narrow
/// layout.
const double _roomy = 600;

/// The phone task row (docs/tasks-views.md § The phone task row starts at the
/// panel's padding): the name at the row's start padding with no leading gap,
/// the status and the client side by side on line 2, and the time and Start /
/// Stop as one control. `flutter test` is a touch platform (Android).
void main() {
  Future<void> pumpRow(
    WidgetTester tester, {
    required String description,
    String statusId = 's_progress',
    String clientId = 'c_george',
    String assignedUserId = '',
    String invoiceId = '',
    List<TimeEntry>? log,
    double width = 390,
    double textScale = 1,
    TextDirection textDirection = TextDirection.ltr,
  }) async {
    await tester.binding.setSurfaceSize(Size(width, 400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      taskRowHost(
        taskRowFakeServices(),
        textScale: textScale,
        textDirection: textDirection,
        Align(
          alignment: Alignment.topCenter,
          child: TaskListTile(
            task: taskRowTask(
              description: description,
              statusId: statusId,
              clientId: clientId,
              assignedUserId: assignedUserId,
              invoiceId: invoiceId,
              log: log,
            ),
            companyId: 'co1',
            columns: const [],
            wide: false,
            onTap: () {},
            onAction: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Rect rectOf(WidgetTester tester, Finder finder) => tester.getRect(finder);

  testWidgets('the name starts at the row padding: no leading gap, assigned '
      'or not', (tester) async {
    await pumpRow(tester, description: 'Unassigned');
    final row = rectOf(tester, find.byType(TaskListTile));
    final unassigned = rectOf(tester, find.text('Unassigned'));
    // `listRowPadding`'s 12 at the start, and nothing before it.
    expect(unassigned.left - row.left, 12);
    expect(find.byType(LeadingSelectSlot), findsNothing);

    await pumpRow(tester, description: 'Assigned', assignedUserId: 'u1');
    final assigned = rectOf(tester, find.text('Assigned'));
    expect(assigned.left, unassigned.left);
    expect(tester.takeException(), isNull);
  });

  testWidgets('line 2 puts the status and the client side by side', (
    tester,
  ) async {
    await pumpRow(tester, description: 'Test task', width: _roomy);
    final pill = rectOf(tester, find.byType(TaskStatusPill));
    final client = rectOf(tester, find.text('George Harrison'));
    final name = rectOf(tester, find.text('Test task'));
    expect(pill.top, greaterThan(name.bottom));
    expect(client.left, greaterThan(pill.right));
    expect(client.center.dy, closeTo(pill.center.dy, 1));
    expect(pill.left, name.left);
  });

  testWidgets('a long client name ellipsizes beside the status', (
    tester,
  ) async {
    await pumpRow(
      tester,
      description: 'Long',
      clientId: 'c_long',
      width: _roomy,
    );
    final pill = rectOf(tester, find.byType(TaskStatusPill));
    final client = find.text(
      'Featherstonehaugh, Cholmondeley & Marjoribanks Ltd',
    );
    expect(rectOf(tester, client).center.dy, closeTo(pill.center.dy, 1));
    final painter = tester.renderObject<RenderParagraph>(client);
    expect(painter.didExceedMaxLines, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('at a large text scale the client drops below the status '
      'rather than being cut to nothing', (tester) async {
    await pumpRow(tester, description: 'Big', textScale: 2);
    final pill = rectOf(tester, find.byType(TaskStatusPill));
    final client = rectOf(tester, find.text('George Harrison'));
    expect(client.top, greaterThanOrEqualTo(pill.bottom));
    expect(client.left, pill.left);
    expect(
      tester
          .renderObject<RenderBesideOrBelow>(find.byType(BesideOrBelow))
          .restIsBeside,
      isFalse,
    );
    expect(tester.takeException(), isNull);
  });

  group('the time and Start are one control', () {
    testWidgets('one button reading "Start" and the time, at least 44 px', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpRow(tester, description: 'Timed');
      final button = find.byType(TextButton);
      expect(button, findsOneWidget);
      // The time is inside the control, not beside it.
      expect(
        find.descendant(of: button, matching: find.text('1:00')),
        findsOneWidget,
      );
      expect(
        tester.getSemantics(button),
        matchesSemantics(
          label: 'Start\n1:00',
          isButton: true,
          isEnabled: true,
          hasEnabledState: true,
          isFocusable: true,
          hasTapAction: true,
          hasFocusAction: true,
        ),
      );
      final size = tester.getSize(button);
      expect(size.height, greaterThanOrEqualTo(44));
      expect(size.width, greaterThanOrEqualTo(44));
      semantics.dispose();
    });

    testWidgets('a running timer reads "Stop" and draws the stop glyph', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpRow(
        tester,
        description: 'Running',
        log: [
          TimeEntry(
            start: DateTime.now().toUtc().subtract(const Duration(minutes: 5)),
            stop: null,
          ),
        ],
      );
      final button = find.byType(TextButton);
      expect(
        find.descendant(
          of: button,
          matching: find.byIcon(Icons.stop_circle_outlined),
        ),
        findsOneWidget,
      );
      expect(tester.getSemantics(button).label, startsWith('Stop'));
      semantics.dispose();
      // Dispose the ticking label before the pending-timer check.
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('nothing logged: the glyph alone, still the same control', (
      tester,
    ) async {
      await pumpRow(tester, description: 'Fresh', log: const []);
      final button = find.byType(TextButton);
      expect(button, findsOneWidget);
      expect(
        find.descendant(
          of: button,
          matching: find.byIcon(Icons.play_circle_outlined),
        ),
        findsOneWidget,
      );
      expect(find.text('0:00'), findsNothing);
    });

    testWidgets('the control is a rounded rectangle, never a pill', (
      tester,
    ) async {
      await pumpRow(tester, description: 'Shape');
      final style = tester.widget<TextButton>(find.byType(TextButton)).style!;
      final shape = style.shape!.resolve({})! as RoundedRectangleBorder;
      final radius = (shape.borderRadius as BorderRadius).topLeft.x;
      final height = tester
          .getSize(
            find.descendant(
              of: find.byType(TextButton),
              matching: find.byType(Material),
            ),
          )
          .height;
      expect(radius, lessThan(height / 2));
    });

    testWidgets('a task this user cannot time shows the time alone', (
      tester,
    ) async {
      await pumpRow(tester, description: 'Billed', invoiceId: 'inv1');
      expect(find.byType(TextButton), findsNothing);
      expect(find.text('1:00'), findsOneWidget);
    });
  });

  testWidgets('right-to-left: the name at the start (right) edge, the control '
      'and the menu at the end (left)', (tester) async {
    await pumpRow(
      tester,
      description: 'RTL',
      width: _roomy,
      textDirection: TextDirection.rtl,
    );
    final row = rectOf(tester, find.byType(TaskListTile));
    final name = rectOf(tester, find.text('RTL'));
    final button = rectOf(tester, find.byType(TextButton));
    final pill = rectOf(tester, find.byType(TaskStatusPill));
    final client = rectOf(tester, find.text('George Harrison'));
    expect(row.right - name.right, 12);
    expect(button.right, lessThan(name.left));
    expect(pill.right, name.right);
    expect(client.right, lessThan(pill.left));
    expect(tester.takeException(), isNull);
  });
}
