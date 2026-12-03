import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/contact_api_model.dart';
import 'package:admin/data/models/api/invitation_api_model.dart';
import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/models/api/line_item_api_model.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/ui/core/edit/carry_edit_entities.dart';
import 'package:admin/ui/core/edit/edit_draft_codec.dart';

/// docs/unsaved-edit-drafts.md — a draft is kept as the record's wire JSON,
/// through the store's text column, and must come back as the same record:
/// the line items and notes are what a beta user lost to a crash.
void main() {
  T roundTrip<T>(EditDraftCodec<T> codec, T record) => codec.fromJson(
    jsonDecode(jsonEncode(codec.toJson(record))) as Map<String, dynamic>,
  );

  final stored = Invoice.fromApi(
    const InvoiceApi(
      id: 'i1',
      clientId: 'c1',
      number: '0042',
      invitations: [
        InvitationApi(id: 'iv1', key: 'k1', clientContactId: 'ct1'),
      ],
      lineItems: [
        LineItemApi(productKey: 'Design', cost: '120', quantity: '3'),
      ],
    ),
  );

  test('an invoice draft comes back with its line items and notes', () {
    final draft = stored.copyWith(
      publicNotes: '<p>Scope of work</p><ul><li>Phase 1</li></ul>',
      terms: 'Net 30',
      lineItems: [
        ...stored.lineItems,
        stored.lineItems.first.copyWith(
          productKey: 'Build',
          notes: 'Two sprints',
        ),
      ],
    );
    final back = roundTrip(invoiceDraftCodec, draft);
    expect(
      invoiceDraftCodec.toJson(back),
      invoiceDraftCodec.toJson(draft),
      reason: 'everything the save would send survives',
    );
    expect(back.lineItems.map((l) => l.productKey), ['Design', 'Build']);
    expect(back.lineItems.last.notes, 'Two sprints');
    expect(back.publicNotes, draft.publicNotes);
  });

  test('a restore lays only the user\'s changes over a record the server '
      'changed since, keeping its invitation keys', () {
    final base = roundTrip(invoiceDraftCodec, stored);
    final edited = roundTrip(
      invoiceDraftCodec,
      stored.copyWith(publicNotes: 'Scope of work'),
    );
    // Since the draft was written, someone else set a PO number.
    final now = stored.copyWith(poNumber: 'PO-7');

    final carried = carryInvoiceEdit(base, edited, now);
    expect(carried.record.publicNotes, 'Scope of work');
    expect(carried.record.poNumber, 'PO-7', reason: 'not the draft\'s blank');
    expect(carried.record.invitations.single.key, 'k1');
    expect(carried.record.id, 'i1');
  });

  test('a new client draft comes back with all its contacts', () {
    final draft = Client.fromApi(
      const ClientApi(
        name: 'Acme',
        contacts: [
          ContactApi(firstName: 'Ada', email: 'ada@example.com'),
          ContactApi(firstName: 'Bo'),
        ],
      ),
    );
    final back = roundTrip(clientDraftCodec, draft);
    expect(clientDraftCodec.toJson(back), clientDraftCodec.toJson(draft));
    expect(back.contacts, hasLength(2));
  });
}
