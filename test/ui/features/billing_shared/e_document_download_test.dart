import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/models/api/invitation_api_model.dart';
import 'package:admin/data/models/api/credit_api_model.dart';
import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/models/api/quote_api_model.dart';
import 'package:admin/data/models/domain/credit.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/domain/quote.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/credits_api.dart';
import 'package:admin/data/services/invoices_api.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/data/services/quotes_api.dart';
import 'package:admin/ui/core/list/entity_actions_popup_button.dart';
import 'package:admin/ui/features/credits/widgets/credit_actions.dart';
import 'package:admin/ui/features/credits/widgets/credit_list_tile.dart';
import 'package:admin/ui/features/invoices/widgets/invoice_actions.dart';
import 'package:admin/ui/features/invoices/widgets/invoice_list_tile.dart';
import 'package:admin/ui/features/quotes/widgets/quote_actions.dart';
import 'package:admin/ui/features/quotes/widgets/quote_list_tile.dart';
import 'package:admin/utils/file_names.dart';

import '../shell/_shell_test_helpers.dart';

/// Download E-Invoice / E-Credit / E-Quote, which the forum reported missing
/// from the new app's list menu while the web app had it.
void main() {
  // The first invitation has no key: the action takes the first that has one.
  const keyed = [InvitationApi(), InvitationApi(key: 'k1')];

  Widget row(
    String type, {
    required bool on,
    required bool wide,
    required bool hasKey,
  }) {
    final invitations = hasKey ? keyed : const <InvitationApi>[];
    return switch (type) {
      'invoice' => InvoiceListTile(
        invoice: Invoice.fromApi(InvoiceApi(id: 'a', invitations: invitations)),
        columns: const [],
        wide: wide,
        eInvoiceEnabled: on,
        onTap: () {},
        onAction: (_) {},
      ),
      'credit' => CreditListTile(
        credit: Credit.fromApi(CreditApi(id: 'a', invitations: invitations)),
        columns: const [],
        wide: wide,
        eInvoiceEnabled: on,
        onTap: () {},
        onAction: (_) {},
      ),
      _ => QuoteListTile(
        quote: Quote.fromApi(QuoteApi(id: 'a', invitations: invitations)),
        columns: const [],
        wide: wide,
        eInvoiceEnabled: on,
        onTap: () {},
        onAction: (_) {},
      ),
    };
  }

  Iterable<Object?> kinds(WidgetTester tester) {
    final button = tester.widget(
      find.byWidgetPredicate((w) => w is EntityActionsPopupButton),
    );
    return switch (button) {
      EntityActionsPopupButton<InvoiceAction>(:final items) =>
        flattenActionItems(items).map((i) => i.kind),
      EntityActionsPopupButton<CreditAction>(:final items) =>
        flattenActionItems(items).map((i) => i.kind),
      EntityActionsPopupButton<QuoteAction>(:final items) => flattenActionItems(
        items,
      ).map((i) => i.kind),
      _ => throw StateError('no menu'),
    };
  }

  for (final (type, kind) in [
    ('invoice', InvoiceAction.downloadEInvoice),
    ('credit', CreditAction.downloadECredit),
    ('quote', QuoteAction.downloadEQuote),
  ]) {
    testWidgets('a $type row offers the XML with e-invoicing on and a key', (
      tester,
    ) async {
      final fixture = await buildFixture(
        companies: [const FakeCompany(id: 'co1', name: 'Co')],
      );
      addTearDown(fixture.dispose);
      for (final wide in const [true, false]) {
        for (final (on, hasKey) in const [
          (true, true),
          (false, true),
          (true, false),
        ]) {
          await tester.pumpWidget(
            wrapWithShell(
              fixture.services,
              row(type, on: on, wide: wide, hasKey: hasKey),
            ),
          );
          await tester.pump();
          expect(
            kinds(tester).contains(kind),
            on && hasKey,
            reason: 'wide $wide, on $on, key $hasKey',
          );
        }
      }
    });
  }

  test('each downloads from its own route, under the server name', () async {
    final paths = <String>[];
    final client = ApiClient(
      credentials: ValueNotifier<ApiCredentials?>(
        const ApiCredentials(baseUrl: 'https://test', token: 't'),
      ),
      passwordCache: PasswordCache(),
      onUnauthorized: () async {},
      httpClient: MockClient((req) async {
        paths.add('${req.method} ${req.url.path}');
        return http.Response(
          '<Invoice/>',
          200,
          headers: {
            'content-type': 'application/xml',
            'content-disposition': 'attachment; filename=0042.xml',
          },
        );
      }),
    );
    final files = [
      await InvoicesApi(client).downloadEInvoice(invitationKey: 'k1'),
      await CreditsApi(client).downloadECredit(invitationKey: 'k1'),
      await QuotesApi(client).downloadEQuote(invitationKey: 'k1'),
    ];
    expect(paths, [
      'GET /api/v1/invoice/k1/download_e_invoice',
      'GET /api/v1/credit/k1/download_e_credit',
      'GET /api/v1/quote/k1/download_e_quote',
    ]);
    for (final f in files) {
      expect(utf8.decode(f), '<Invoice/>');
      expect(serverFileNameOf(f, extension: 'xml'), '0042.xml');
    }
  });
}
