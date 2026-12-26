import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Every form that picks a project goes through `ProjectPickerField`, so each
/// offers "Create «x»" → the quick New Project dialog, gated on
/// `create_project` (docs/pickers.md § Inline create goes through
/// `onCreateRequested`). A bare `EntityPickerField<Project>` in one of these
/// forms silently drops the create row again — the regression a user
/// reported against the old app's "+" on the task form.
///
/// Bulk update and the transaction match panel are left out on purpose: one
/// sets a field across many records, the other matches existing records,
/// and neither is a place to make a new project.
void main() {
  const forms = [
    'lib/ui/features/tasks/widgets/edit/task_edit_layout.dart',
    'lib/ui/features/tasks/widgets/quick_log_time_sheet.dart',
    'lib/ui/features/expenses/widgets/edit/expense_edit_identity_section.dart',
    'lib/ui/features/recurring_expenses/widgets/edit/'
        'recurring_expense_edit_identity_section.dart',
    'lib/ui/features/billing_shared/edit/billing_doc_project_field.dart',
  ];

  for (final path in forms) {
    test('$path picks its project through ProjectPickerField', () {
      final source = File(path).readAsStringSync();
      expect(source, contains('ProjectPickerField('), reason: path);
      expect(
        source,
        isNot(contains('EntityPickerField<Project>')),
        reason:
            '$path: use ProjectPickerField, which carries the inline '
            'create',
      );
    });
  }
}
