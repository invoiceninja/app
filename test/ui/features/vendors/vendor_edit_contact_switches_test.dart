// A vendor contact's email switch decides whether the contact is emailed the
// vendor's purchase orders, so it says Send Email, as React's vendor form
// does (`src/pages/vendors/edit/components/Form.tsx`) — not the client
// contact's "Add to Invoices".
//
// Against a real `Services` graph and local database; the harness is
// `test/_support/record_screen_harness.dart`.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/models/api/vendor_api_model.dart';
import 'package:admin/ui/core/widgets/labeled_switch_group.dart';
import 'package:admin/ui/features/vendors/views/vendor_edit_screen.dart';

import '../../../_support/record_screen_harness.dart';

void main() {
  recordScreenTest(
    'the contact email switch says Send Email',
    seed: (services) => services.vendors.applyUpdateResponse(
      companyId: 'co1',
      serverResponse: VendorApi.fromJson(const {
        'id': 'v1',
        'name': 'Wayne Supplies',
        'updated_at': 1710000000,
        'created_at': 1700000000,
        'contacts': [
          {
            'id': 'vc1',
            'first_name': 'Bruce',
            'email': 'bruce@example.com',
            'is_primary': true,
            'send_email': true,
          },
        ],
      }),
    ),
    screen: () => const VendorEditScreen(existingId: 'v1'),
    ready: () => find.byType(LabeledSwitchGroup),
    size: const Size(1400, 2400),
    body: (tester, screen) async {
      final labels = [
        for (final group in tester.widgetList<LabeledSwitchGroup>(
          find.byType(LabeledSwitchGroup),
        ))
          for (final item in group.items) item.label,
      ];
      expect(labels, contains('Send Email'));
      expect(labels, isNot(contains('Add to Invoices')));
    },
  );
}
