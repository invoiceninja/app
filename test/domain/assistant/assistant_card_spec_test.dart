import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/assistant/assistant_card_spec.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_record.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';
import 'package:admin/ui/features/assistant/assistant_card_body.dart';

import '../../_localization_helper.dart';

void main() {
  final l10n = bundledLocalization();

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
        'email_quotes': AssistantRiskTier.outward,
        'mark_quotes_sent': AssistantRiskTier.books,
        'convert_quotes': AssistantRiskTier.books,
        'create_recurring_invoice': AssistantRiskTier.internal,
        'make_invoice_recurring': AssistantRiskTier.internal,
        'enter_payment': AssistantRiskTier.books,
        'email_payment_receipts': AssistantRiskTier.outward,
        'create_client': AssistantRiskTier.internal,
        'create_product': AssistantRiskTier.internal,
        'create_vendor': AssistantRiskTier.internal,
        'create_expense': AssistantRiskTier.internal,
        'create_task': AssistantRiskTier.internal,
        'start_tasks': AssistantRiskTier.internal,
        'stop_tasks': AssistantRiskTier.internal,
        'create_project': AssistantRiskTier.internal,
        'invoice_project': AssistantRiskTier.books,
        'archive_records': AssistantRiskTier.internal,
        'restore_records': AssistantRiskTier.internal,
      },
    );
  });

  test('the composer approves anything but what a client receives', () {
    expect(
      {
        for (final name in kAssistantCardSpecs.keys)
          if (!assistantComposerApproves(name, const AssistantCardData())) name,
      },
      {
        'email_invoices',
        'send_invoice_reminders',
        'email_quotes',
        'email_payment_receipts',
      },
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
          AssistantDocFacts.fromJson(const {'id': 'A', 'client_id': 'c1'}),
        ),
        AssistantPlanRow(
          AssistantDocFacts.fromJson(const {'id': 'B', 'client_id': 'c2'}),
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

  test(
    'each bulk change is its card\'s rows, and its document\'s own call',
    () {
      expect(
        {...kAssistantBulkTools.keys, ...kAssistantArchiveTools.keys},
        {
          for (final e in kAssistantCardSpecs.entries)
            if (e.value.body == AssistantCardBody.rows) e.key,
        },
      );
      for (final MapEntry(key: tool, :value) in kAssistantBulkTools.entries) {
        expect(kAssistantCardSpecs[tool]!.record.path, value.doc.path);
        final call = mapAssistantToolCall(tool, {
          '${value.doc.type}_ids': ['A1'],
        }, phase: AssistantPhase.pitchWrites);
        expect((call.tool, call.operation), (value.doc.path, 'bulk'));
      }
    },
  );

  test('an archive is in the words of what it archives', () {
    for (final tool in kAssistantArchiveTools.keys) {
      for (final doc in AssistantDoc.values.where((d) => d.isArchivable)) {
        final call = mapAssistantToolCall(tool, {
          'record_type': doc.type,
          'record_ids': ['A1'],
        }, phase: AssistantPhase.pitchWrites);
        expect((call.tool, call.operation), (doc.path, 'bulk'));
        expect(assistantBulkOf(tool, call)?.doc, doc);
        final spec = assistantSpecOf(tool, call)!;
        expect(spec.record, assistantCardRecord(doc));
        expect(spec.record.path, doc.path);
        for (final key in [spec.record.countOneKey, spec.record.countManyKey]) {
          expect(l10n.lookup(key), isNot(key));
        }
        // Everything else is the change's own.
        final own = kAssistantCardSpecs[tool]!;
        expect(
          (spec.icon, spec.tier, spec.body, spec.titleKey, spec.doneKey),
          (own.icon, own.tier, own.body, own.titleKey, own.doneKey),
        );
        expect(
          (spec.undo, spec.primaryOneKey, spec.primaryManyKey, spec.effectKey),
          (own.undo, own.primaryOneKey, own.primaryManyKey, own.effectKey),
        );
      }
    }
  });

  test('what a change says of a record it leaves out has words', () {
    for (final doc in AssistantDoc.values) {
      for (final key in [doc.noCreateKey, doc.noEditKey, doc.readFailedKey]) {
        expect(l10n.lookup(key), isNot(key), reason: '$key has no string');
      }
    }
  });

  for (final MapEntry(key: tool, value: spec) in kAssistantCardSpecs.entries) {
    test('$tool\'s card is complete', () {
      for (final key in [
        spec.titleKey,
        spec.effectKey,
        spec.primaryOneKey,
        ?spec.primaryManyKey,
        spec.doneKey,
        ?spec.nextKey,
        ?spec.undoKey,
        ?spec.undoArchivedKey,
        ?spec.riskKey,
        ?spec.riskManyKey,
        ?spec.draftNoteKey,
        ?spec.unnumberedNoteKey,
        spec.record.labelKey,
        spec.record.countOneKey,
        spec.record.countManyKey,
        spec.record.nothingLeftKey,
        spec.record.unreadKey,
        spec.record.unknownKey,
        spec.record.recipientsUnknownKey,
        ?spec.similarKey,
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
      if (spec.undo == AssistantCardUndo.deleteDraft ||
          tool == 'enter_payment') {
        // What its receipt says of a record that may have been saved, or was
        // with another total; and the record it opens.
        for (final key in [
          spec.record.unknownCreateKey,
          spec.record.totalDiffersKey,
        ]) {
          expect(l10n.lookup(key), isNot(key), reason: '$key has no string');
        }
        expect(AssistantDoc.ofTool(spec.record.path), isNotNull);
        if (spec.undo == AssistantCardUndo.deleteDraft) {
          final key = spec.record.draftKey;
          expect(l10n.lookup(key), isNot(key), reason: '$key has no string');
        }
      }
      switch (spec.body) {
        case AssistantCardBody.rows:
          expect(spec.primaryManyKey, isNotNull);
        case AssistantCardBody.lines:
          break;
        case AssistantCardBody.fields:
          expect(spec.fields, isNotEmpty);
          // Each adds a record: what it is, which one its card links as like
          // it, and what its receipt says when it may not have been saved.
          expect(kAssistantRecords[tool]?.doc.path, spec.record.path);
          expect(spec.similarKey, isNotNull);
          expect(
            l10n.lookup(spec.record.unknownCreateKey),
            isNot(spec.record.unknownCreateKey),
          );
        case AssistantCardBody.custom:
          expect(kAssistantCustomBodies, contains(tool));
      }
    });
  }

  test('every record the assistant adds has a card of its fields', () {
    expect(kAssistantRecords.keys.toSet(), {
      for (final e in kAssistantCardSpecs.entries)
        if (e.value.body == AssistantCardBody.fields) e.key,
    });
  });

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
