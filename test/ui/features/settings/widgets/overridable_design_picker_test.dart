import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/company_settings.dart';
import 'package:admin/data/models/domain/design.dart';
import 'package:admin/domain/design_picker_options.dart';
import 'package:admin/ui/core/widgets/searchable_dropdown_field.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/view_models/settings_draft_view_model.dart';
import 'package:admin/ui/features/settings/widgets/overridable_design_picker.dart';

import '../../../../_localization_helper.dart';

/// Minimal company-scope host (`draft != null` ⇒ `isCascadeScope == false`),
/// mirroring the one in overridable_number_field_test.dart; a group or client
/// when [cascade].
class _FakeHost extends SettingsDraftHost {
  _FakeHost(this._settings, {this.cascade = false});
  CompanySettings _settings;
  final bool cascade;

  @override
  CompanySettings get settings => _settings;
  @override
  CompanySettings get draftSettings => _settings;
  @override
  Company? get draft => cascade ? null : const Company();
  @override
  Map<String, List<String>> get fieldErrors => const {};
  @override
  void updateSettings(CompanySettings Function(CompanySettings) edit) {
    _settings = edit(_settings);
    notifyListeners();
  }

  @override
  bool get isLoaded => true;
  @override
  bool get isDirty => false;
  @override
  bool get isSaving => false;
  @override
  String? get loadError => null;
  @override
  String? get submitError => null;
  @override
  void reset() {}
  @override
  Future<Object?> save() async => null;
  @override
  Future<void> load() async {}
}

Design _template(String id, String name, List<String> entities) => Design(
  id: id,
  name: name,
  isCustom: true,
  isActive: true,
  isTemplate: true,
  isFree: true,
  entities: entities,
  template: const DesignTemplate(),
  updatedAt: DateTime.utc(2026),
  createdAt: DateTime.utc(2026),
  archivedAt: null,
  isDeleted: false,
);

final _designs = [
  _template('t_stmt', 'Color statement', ['client']),
  _template('t_dn', 'Packing slip', ['invoice']),
];

Future<void> _pump(
  WidgetTester tester,
  CompanySettings settings,
  OverridableDesignPicker picker, {
  bool cascade = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildInTheme(InTheme.light),
      localizationsDelegates: kTestLocalizationsDelegates,
      supportedLocales: kTestSupportedLocales,
      home: Scaffold(
        body: MultiProvider(
          providers: [
            ChangeNotifierProvider<SettingsLevelController>.value(
              value: SettingsLevelController(),
            ),
            ChangeNotifierProvider<SettingsDraftHost>.value(
              value: _FakeHost(settings, cascade: cascade),
            ),
          ],
          child: SizedBox(width: 480, child: picker),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

SearchableDropdownField<DesignPickerOption> _inner(WidgetTester tester) =>
    tester.widget<SearchableDropdownField<DesignPickerOption>>(
      find.byType(SearchableDropdownField<DesignPickerOption>),
    );

void main() {
  // PLAN 3d: AP2 filtered on `'statement'`, an entity no design carries, so
  // statement templates (stored as `client`) never showed.
  testWidgets('the statement picker lists a statement template', (
    tester,
  ) async {
    await _pump(
      tester,
      const CompanySettings(),
      OverridableDesignPicker(
        label: 'Statement Design',
        apiKey: 'statement_design_id',
        use: DesignPickerUse.statement,
        allowBlank: true,
        bundledDesigns: _designs,
      ),
    );
    final ids = _inner(tester).items.map((o) => o.id);
    expect(ids, contains('t_stmt'));
    expect(ids, isNot(contains('t_dn')));
  });

  testWidgets("a group or client's blank row promises nothing: it falls back "
      "to the company's design", (tester) async {
    await _pump(
      tester,
      const CompanySettings(),
      OverridableDesignPicker(
        label: 'Delivery Note Design',
        apiKey: 'delivery_note_design_id',
        use: DesignPickerUse.deliveryNote,
        allowBlank: true,
        bundledDesigns: _designs,
      ),
      cascade: true,
    );
    expect(_inner(tester).items.first.name, '—');
  });

  testWidgets('a built-in saved under an id no server can read says to choose '
      'again', (tester) async {
    await _pump(
      tester,
      const CompanySettings(invoiceDesignId: 'Vnalrejny5'),
      const OverridableDesignPicker(
        label: 'Invoice Design',
        apiKey: 'invoice_design_id',
        use: DesignPickerUse.invoice,
      ),
    );
    expect(find.textContaining('Choose it again'), findsOneWidget);
  });

  testWidgets('the delivery note picker names its blank row for what the '
      'server does, and offers no built-in', (tester) async {
    await _pump(
      tester,
      const CompanySettings(),
      OverridableDesignPicker(
        label: 'Delivery Note Design',
        apiKey: 'delivery_note_design_id',
        use: DesignPickerUse.deliveryNote,
        allowBlank: true,
        bundledDesigns: _designs,
      ),
    );
    final items = _inner(tester).items;
    expect(items.map((o) => o.name), [
      'None (delivery notes use the invoice design)',
      'Packing slip',
    ]);
  });

  testWidgets('a built-in saved as the delivery note design stays selected '
      'and says it is not used', (tester) async {
    await _pump(
      tester,
      // Clean, as the old app allowed.
      const CompanySettings(deliveryNoteDesignId: 'VolejRejNm'),
      OverridableDesignPicker(
        label: 'Delivery Note Design',
        apiKey: 'delivery_note_design_id',
        use: DesignPickerUse.deliveryNote,
        allowBlank: true,
        bundledDesigns: _designs,
      ),
    );
    expect(_inner(tester).initialValue?.id, 'VolejRejNm');
    expect(
      find.text(
        'Not used: delivery notes need a template, so the invoice design is '
        'used',
      ),
      findsOneWidget,
    );
  });

  testWidgets('no warning under a usable value', (tester) async {
    await _pump(
      tester,
      const CompanySettings(deliveryNoteDesignId: 't_dn'),
      OverridableDesignPicker(
        label: 'Delivery Note Design',
        apiKey: 'delivery_note_design_id',
        use: DesignPickerUse.deliveryNote,
        allowBlank: true,
        bundledDesigns: _designs,
      ),
    );
    expect(find.textContaining('Not used:'), findsNothing);
  });
  testWidgets('the refund picker talks about refund receipts', (tester) async {
    await _pump(
      tester,
      const CompanySettings(paymentRefundDesignId: 'VolejRejNm'),
      OverridableDesignPicker(
        label: 'Payment Refund Design',
        apiKey: 'payment_refund_design_id',
        use: DesignPickerUse.paymentRefund,
        allowBlank: true,
        bundledDesigns: _designs,
      ),
    );
    expect(
      _inner(tester).items.first.name,
      'None (no refund receipt attached)',
    );
    expect(
      find.text(
        'Not used: refund receipts need a template, so no receipt is attached',
      ),
      findsOneWidget,
    );
  });
}
