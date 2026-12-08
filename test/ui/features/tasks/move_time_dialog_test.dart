import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/api/task_api_model.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/ui/features/tasks/widgets/move_time_dialog.dart';

import '../../../_localization_helper.dart';

Task _task(String id, {String log = '[]'}) => Task.fromApi(
  TaskApi(id: id, number: id, description: 'Task $id', timeLog: log),
);

void main() {
  testWidgets('moves the ticked time to the picked task', (tester) async {
    (String, List<TimeEntry>)? moved;
    ({String? problemKey})? result;
    final from = _task(
      'a',
      log: '[[100,200,"first",true],[300,400,"last",true]]',
    );
    final to = _task('b');
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await showMoveTimeDialog(
                context,
                task: from,
                formatter: null,
                tasks: () => Stream.value([to]),
                watchTask: (_) => Stream.value(to),
                move: (id, entries) async {
                  moved = (id, entries);
                  return null;
                },
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    FilledButton button() => tester.widget(find.byType(FilledButton));
    expect(button().onPressed, isNull);
    await tester.tap(find.text('last'));
    await tester.pumpAndSettle();
    expect(button().onPressed, isNull, reason: 'no task picked');

    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Task b').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(moved!.$1, 'b');
    expect(moved!.$2, [from.timeLog.last]);
    expect(result, (problemKey: null));
    expect(find.byType(AlertDialog), findsNothing);
  });
}
