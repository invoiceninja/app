import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The task form leads with Client → Project → Description: the old app's and
/// React's order, and the one a task is created in. A redesign once pushed the
/// client below Number, Status and Tags, and a beta tester asked for it back.
/// Client before Description also lets the client's
/// `default_task_description` land before the user starts typing.
///
/// Source-order matched because pumping `TaskEditLayout` needs the whole app
/// graph (see `assigned_user_picker_wiring_test.dart`).
void main() {
  test('the task form leads with Client, Project, Description', () {
    final source = File(
      'lib/ui/features/tasks/widgets/edit/task_edit_layout.dart',
    ).readAsStringSync();
    final body = source.substring(
      source.indexOf('class _IdentitySection'),
      source.indexOf('class _NumberAndStatus'),
    );
    final order = [
      '_ClientPicker(',
      '_ProjectPicker(',
      '_DescriptionField(',
      'AssignedUserPickerField(',
      '_NumberAndStatus(',
      'EntityTagsField(',
    ].map((w) => (w, body.indexOf(w))).toList();
    for (final (widget, at) in order) {
      expect(at, greaterThanOrEqualTo(0), reason: '$widget is missing');
    }
    for (var i = 1; i < order.length; i++) {
      expect(
        order[i].$2,
        greaterThan(order[i - 1].$2),
        reason: '${order[i - 1].$1} must come before ${order[i].$1}',
      );
    }
  });
}
