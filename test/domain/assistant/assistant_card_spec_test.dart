import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/assistant/assistant_card_spec.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';
import 'package:admin/ui/features/assistant/assistant_card_body.dart';

import '../../_localization_helper.dart';

void main() {
  test('every change the app makes has a card, and only those', () {
    expect(kAssistantCardSpecs.keys.toSet(), {
      for (final t in kAssistantTools)
        if (t.isWrite) t.name,
    });
  });

  test('each change\'s tier is pinned', () {
    expect(
      {for (final e in kAssistantCardSpecs.entries) e.key: e.value.tier},
      {
        'create_invoice': AssistantRiskTier.internal,
        'mark_invoices_paid': AssistantRiskTier.books,
        'email_invoices': AssistantRiskTier.outward,
        'send_invoice_reminders': AssistantRiskTier.outward,
        'mark_invoices_sent': AssistantRiskTier.books,
        'clone_invoice': AssistantRiskTier.internal,
        'create_quote': AssistantRiskTier.internal,
      },
    );
  });

  test('the composer approves anything but what a client receives', () {
    expect(
      {
        for (final name in kAssistantCardSpecs.keys)
          if (!assistantComposerApproves(name, const AssistantCardData())) name,
      },
      {'email_invoices', 'send_invoice_reminders'},
    );
    // Nor a change with no card.
    expect(
      assistantComposerApproves('delete_invoices', const AssistantCardData()),
      isFalse,
    );
  });

  test('marking paid is outward for a client emailed a receipt, and only '
      'then', () {
    const tool = 'mark_invoices_paid';
    AssistantCardData card(Set<String> receipts) => AssistantCardData(
      plan: AssistantBulkPlan(AssistantBulkKind.markPaid, [
        AssistantPlanRow(
          AssistantInvoiceFacts.fromJson(const {'id': 'A', 'client_id': 'c1'}),
        ),
        AssistantPlanRow(
          AssistantInvoiceFacts.fromJson(const {'id': 'B', 'client_id': 'c2'}),
          skipReasonKey: 'assistant_skip_paid',
        ),
      ]),
      receiptClientIds: receipts,
    );
    final spec = kAssistantCardSpecs[tool]!;

    expect(assistantCardTier(spec, card({'c1'})), AssistantRiskTier.outward);
    expect(assistantComposerApproves(tool, card({'c1'})), isFalse);
    // Nobody gets one, or only for an invoice that is skipped.
    for (final receipts in [
      <String>{},
      {'c2'},
    ]) {
      expect(assistantCardTier(spec, card(receipts)), AssistantRiskTier.books);
      expect(assistantComposerApproves(tool, card(receipts)), isTrue);
    }
  });

  final l10n = bundledLocalization();
  for (final MapEntry(key: tool, value: spec) in kAssistantCardSpecs.entries) {
    test('$tool\'s card is complete', () {
      for (final key in [
        spec.titleKey,
        spec.effectKey,
        spec.primaryOneKey,
        ?spec.primaryManyKey,
        spec.doneKey,
        ?spec.undoKey,
        ?spec.draftNoteKey,
        ?spec.unnumberedNoteKey,
        spec.record.labelKey,
        spec.record.countOneKey,
        spec.record.countManyKey,
        for (final f in spec.fields) f.labelKey,
      ]) {
        expect(l10n.lookup(key), isNot(key), reason: '$key has no string');
      }
      // What each tier's footer and receipt promise.
      switch (spec.tier) {
        case AssistantRiskTier.internal:
          expect(spec.undo, isNot(AssistantCardUndo.none));
        case AssistantRiskTier.books:
          expect(spec.undoKey, isNotNull, reason: 'its footer names the undo');
        case AssistantRiskTier.outward:
          expect(spec.undo, AssistantCardUndo.none);
          expect(spec.undoKey, isNull);
      }
      if (spec.undo == AssistantCardUndo.sentence) {
        expect(spec.undoKey, isNotNull);
      }
      if (spec.undo == AssistantCardUndo.deleteDraft) {
        // What its receipt says of a draft that may have been saved, or was
        // with another total; and the draft it deletes.
        for (final key in [
          spec.record.unknownCreateKey,
          spec.record.totalDiffersKey,
        ]) {
          expect(l10n.lookup(key), isNot(key), reason: '$key has no string');
        }
        expect(AssistantDoc.ofTool(spec.record.path), isNotNull);
      }
      switch (spec.body) {
        case AssistantCardBody.rows:
          expect(spec.primaryManyKey, isNotNull);
        case AssistantCardBody.lines:
          break;
        case AssistantCardBody.fields:
          expect(spec.fields, isNotEmpty);
        case AssistantCardBody.custom:
          expect(kAssistantCustomBodies, contains(tool));
      }
    });
  }

  test('a field is read from anywhere in the request, and a missing one is '
      'blank', () {
    const data = <String, Object?>{
      'name': 'Acme',
      'contacts': [
        {'email': 'jane@acme.com'},
      ],
      'budget': 100,
    };
    expect(assistantFieldValue(data, 'name'), 'Acme');
    expect(assistantFieldValue(data, 'budget'), '100');
    expect(assistantFieldValue(data, 'contacts.0.email'), 'jane@acme.com');
    expect(assistantFieldValue(data, 'contacts.1.email'), '');
    expect(assistantFieldValue(data, 'contacts'), '');
    expect(assistantFieldValue(data, 'name.first'), '');
  });
}
