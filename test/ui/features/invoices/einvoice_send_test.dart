import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/models/api/tax_config_api_model.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/invoices_api.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/ui/features/invoices/widgets/invoice_actions.dart';
import 'package:admin/ui/features/settings/views/advanced/e_invoice/e_invoice_constants.dart';

ValueListenable<ApiCredentials?> _creds() => ValueNotifier<ApiCredentials?>(
  const ApiCredentials(baseUrl: 'https://t', token: 't'),
);

Invoice _inv(String statusId, {bool deleted = false}) => Invoice.fromApi(
  InvoiceApi(id: 'i1', statusId: statusId, isDeleted: deleted),
);

void main() {
  group('canSendEInvoice (tightened: Sent only)', () {
    test('configured + status Sent → true', () {
      expect(canSendEInvoice(_inv('2'), 'PEPPOL', peppolSender: true), isTrue);
      expect(canSendEInvoice(_inv('2'), 'VERIFACTU'), isTrue);
    });

    test('PEPPOL before the company is registered as a sender → false', () {
      // RetrySendRequest refuses a send without a legal entity.
      expect(canSendEInvoice(_inv('2'), 'PEPPOL'), isFalse);
    });

    test('a type with nothing to send to → false', () {
      // EN16931 is the server's default `e_invoice_type`: every company that
      // never set up e-invoicing has it.
      for (final type in const ['EN16931', 'XInvoice_3_0', 'FatturaPA']) {
        expect(
          canSendEInvoice(_inv('2'), type, peppolSender: true),
          isFalse,
          reason: type,
        );
      }
    });

    test('partial / paid → false (already transmitted)', () {
      expect(
        canSendEInvoice(_inv('3'), 'PEPPOL', peppolSender: true),
        isFalse,
      ); // partial
      expect(
        canSendEInvoice(_inv('4'), 'PEPPOL', peppolSender: true),
        isFalse,
      ); // paid
    });

    test('no e-invoice type → false', () {
      expect(canSendEInvoice(_inv('2'), null), isFalse);
      expect(canSendEInvoice(_inv('2'), ''), isFalse);
    });

    test('draft / cancelled / reversed / deleted → false', () {
      expect(canSendEInvoice(_inv('1'), 'PEPPOL'), isFalse); // draft
      expect(canSendEInvoice(_inv('5'), 'PEPPOL'), isFalse); // cancelled
      expect(canSendEInvoice(_inv('6'), 'PEPPOL'), isFalse); // reversed
      expect(canSendEInvoice(_inv('2', deleted: true), 'PEPPOL'), isFalse);
    });
  });

  group('companyIsPeppolSender', () {
    test('a registered legal entity acting as a sender', () {
      expect(
        companyIsPeppolSender(
          const Company(
            id: 'c',
            legalEntityId: 42,
            taxData: TaxConfigApi(actsAsSender: true),
          ),
        ),
        isTrue,
      );
    });

    test('not registered, or not a sender, or no company', () {
      expect(
        companyIsPeppolSender(
          const Company(id: 'c', taxData: TaxConfigApi(actsAsSender: true)),
        ),
        isFalse,
      );
      expect(
        companyIsPeppolSender(
          const Company(
            id: 'c',
            legalEntityId: 42,
            taxData: TaxConfigApi(actsAsSender: false),
          ),
        ),
        isFalse,
      );
      expect(companyIsPeppolSender(null), isFalse);
    });
  });

  group('canValidateEInvoice (read-only pre-flight: not Sent-only)', () {
    test('configured → true at any non-deleted status, incl. draft', () {
      expect(canValidateEInvoice(_inv('1'), 'PEPPOL'), isTrue); // draft
      expect(canValidateEInvoice(_inv('2'), 'PEPPOL'), isTrue); // sent
      expect(canValidateEInvoice(_inv('3'), 'VERIFACTU'), isTrue); // partial
      expect(canValidateEInvoice(_inv('4'), 'PEPPOL'), isTrue); // paid
      expect(canValidateEInvoice(_inv('5'), 'PEPPOL'), isTrue); // cancelled
      expect(canValidateEInvoice(_inv('6'), 'PEPPOL'), isTrue); // reversed
    });

    test('no e-invoice type → false', () {
      expect(canValidateEInvoice(_inv('1'), null), isFalse);
      expect(canValidateEInvoice(_inv('2'), ''), isFalse);
    });

    test('a type the server does not validate → false', () {
      // validateEntity answers "passes" for anything but PEPPOL / VERIFACTU.
      for (final type in const ['EN16931', 'XInvoice_3_0', 'FatturaPA']) {
        expect(canValidateEInvoice(_inv('1'), type), isFalse, reason: type);
      }
    });

    test('deleted → false', () {
      expect(canValidateEInvoice(_inv('1', deleted: true), 'PEPPOL'), isFalse);
    });
  });

  group('InvoicesApi e-invoice endpoints', () {
    test('sendEInvoice POSTs peppol/send {entity:invoice,entity_id}', () async {
      Uri? url;
      Map<String, dynamic>? body;
      final fake = MockClient((req) async {
        url = req.url;
        body = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
          '{}',
          200,
          headers: const {'content-type': 'application/json'},
        );
      });
      final api = InvoicesApi(
        ApiClient(
          credentials: _creds(),
          passwordCache: PasswordCache(),
          onUnauthorized: () async {},
          httpClient: fake,
        ),
      );

      await api.sendEInvoice(id: 'i1', idempotencyKey: 'k');
      expect(url!.path, '/api/v1/einvoice/peppol/send');
      expect(body!['entity'], 'invoice');
      expect(body!['entity_id'], 'i1');
    });
    // validateEInvoice contract is covered in
    // test/data/services/einvoice_validate_test.dart (kept off the
    // invoice_actions import so it runs despite concurrent breakage).
  });
}
