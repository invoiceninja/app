import 'dart:convert';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/login_response_api_model.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/terminal_repository.dart';
import 'package:admin/data/models/api/terminal_models.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/terminal_server_error.dart';
import 'package:decimal/decimal.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/auth_service.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/data/services/token_storage.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Same `_FakeAuthService` shape as `auth_repository_test.dart` — duplicated
/// here rather than imported because the test files own their own test
/// doubles in this codebase (search for the comment block at the top of
/// each repo test).
class _FakeAuthService implements AuthService {
  void queueLogin(LoginResponseApi response) => _outcomes.add(response);

  final List<Object> _outcomes = [];

  @override
  Future<LoginResponseApi> login({
    required String baseUrl,
    required bool isHosted,
    required String email,
    required String password,
    String? oneTimePassword,
    String? secret,
  }) async {
    if (_outcomes.isEmpty) {
      throw StateError('no login outcome queued');
    }
    final next = _outcomes.removeAt(0);
    if (next is LoginResponseApi) return next;
    throw next;
  }

  @override
  Future<void> recoverPassword({
    required String baseUrl,
    required bool isHosted,
    required String email,
    String? secret,
  }) async {}

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

LoginResponseApi _envelope() => const LoginResponseApi(
  data: [
    UserCompanyApi(
      isAdmin: true,
      isOwner: true,
      permissions: '',
      company: CompanyEnvelopeApi(id: 'co_a', name: 'Acme'),
      token: SessionTokenApi(token: 'tok_a'),
      account: AccountEnvelopeApi(id: 'acct_1', plan: 'pro'),
    ),
  ],
);

void main() {
  late AppDatabase db;
  late AuthRepository auth;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final authService = _FakeAuthService();
    auth = AuthRepository(
      db: db,
      authService: authService,
      tokenStorage: InMemoryTokenStorage(),
      passwordCache: PasswordCache(),
    );
    authService.queueLogin(_envelope());
    await auth.login(
      baseUrl: 'https://test',
      isHosted: false,
      email: 'a',
      password: 'b',
    );
  });
  tearDown(() async {
    await db.close();
  });

  final requests = <http.Request>[];
  final refreshed = <String>[];

  TerminalRepository repo(http.Response Function(http.Request req) respond) {
    requests.clear();
    refreshed.clear();
    final apiClient = ApiClient(
      credentials: auth.credentials,
      passwordCache: PasswordCache(),
      onUnauthorized: () async {},
      httpClient: MockClient((req) async {
        requests.add(req);
        return respond(req);
      }),
    );
    auth.apiClient = apiClient;
    return TerminalRepository(
      apiClient: apiClient,
      refreshInvoice: (companyId, id) async {
        refreshed.add('invoice:$id');
        return {'cl_1'};
      },
      refreshClients: (companyId, ids) async =>
          refreshed.add('clients:${ids.join(',')}'),
      refreshPayment: (companyId, id) async => refreshed.add('payment:$id'),
    );
  }

  http.Response json(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  // The answers below are the merged server's own (invoiceninja/invoiceninja
  // #13435): `TerminalController`, `CardPresent::quote` / `intentResponse` /
  // `finalize`, `RecordTerminalPayment::response`, and the shapes
  // `StripeTerminalTest` asserts exactly.

  test('config reads the gateways the server offers', () async {
    final r = repo(
      (_) => json({
        'enabled': true,
        'plan_ok': true,
        'gateways': [
          {
            'company_gateway_id': 'cg_1',
            'label': 'Stripe',
            'livemode': false,
            'account_country': 'us',
            'default_currency': 'USD',
            'card_payments_active': true,
            'locations': [
              {'id': 'tml_1', 'display_name': 'Main'},
            ],
          },
        ],
        // `testConfigListsTheStripeGatewaysCardPresentCouldBeSwitchedOnFor`:
        // exactly these four keys.
        'setup_gateways': [
          {
            'company_gateway_id': 'cg_2',
            'label': 'Stripe 2',
            'account_country': 'US',
            'card_payments_active': false,
          },
        ],
        'company_country': 'US',
      }),
    );
    final config = await r.config('co_a');
    expect(requests.single.method, 'GET');
    expect(requests.single.url.path, '/api/v1/terminal/config');
    expect(config.enabled, isTrue);
    expect(config.planOk, isTrue);
    expect(config.companyCountry, 'US');
    expect(config.declineReceipts, isTrue);
    final g = config.usableGateway!;
    expect(g.companyGatewayId, 'cg_1');
    expect(g.livemode, isFalse);
    expect(g.accountCountry, 'US');
    expect(g.defaultCurrency, 'usd');
    expect(g.locations.single.id, 'tml_1');
    final setup = config.setupGateways.single;
    expect(setup.companyGatewayId, 'cg_2');
    expect(setup.cardPaymentsActive, isFalse);
  });

  test('config with the switch off: nothing to collect with', () async {
    final r = repo(
      (_) => json({
        'enabled': false,
        'plan_ok': false,
        'gateways': <Object>[],
        'setup_gateways': <Object>[],
        'company_country': 'US',
      }),
    );
    final config = await r.config('co_a');
    expect(config.enabled, isFalse);
    expect(config.planOk, isFalse);
    expect(config.usableGateway, isNull);
    expect(config.setupGateways, isEmpty);
  });

  test('an older server without the route is a plain 404', () async {
    final r = repo((_) => json({'message': 'Route does not exist'}, 404));
    await expectLater(
      r.config('co_a'),
      throwsA(
        isA<ServerException>().having((e) => e.statusCode, 'status', 404),
      ),
    );
  });

  test('quote asks for the amount only, and answers it unchanged '
      '(testTheQuoteIsTheAmountInTheClientsCurrency)', () async {
    final r = repo(
      (_) => json({'amount': 100.5, 'total': 100.5, 'currency_id': '1'}),
    );
    final quote = await r.quote(
      'co_a',
      invoiceId: 'inv_1',
      companyGatewayId: 'cg_1',
      amount: Decimal.parse('100.5'),
    );
    final req = requests.single;
    expect(req.method, 'GET');
    expect(req.url.path, '/api/v1/invoices/inv_1/terminal/quote');
    // `QuoteTerminalPaymentRequest`: these two rules, nothing else.
    expect(req.url.queryParameters, {
      'company_gateway_id': 'cg_1',
      'amount': '100.5',
    });
    expect(quote.amount, Decimal.parse('100.5'));
    expect(quote.total, quote.amount);
    expect(quote.currencyId, '1');
  });

  test('createPaymentIntent posts the collection and keeps the secret out '
      'of toString', () async {
    final r = repo(
      (_) => json({
        'collection_id': 'col_1',
        'payment_intent_id': 'pi_1',
        'client_secret': 'pi_1_secret_abc',
        'amount': 100,
        'total': 100,
        'currency': 'usd',
        'livemode': false,
      }),
    );
    final intent = await r.createPaymentIntent(
      'co_a',
      invoiceId: 'inv_1',
      companyGatewayId: 'cg_1',
      amount: Decimal.parse('100'),
      collectionId: 'col_1',
    );
    final req = requests.single;
    expect(req.method, 'POST');
    expect(req.url.path, '/api/v1/invoices/inv_1/terminal/payment_intents');
    // `StoreTerminalPaymentIntentRequest`: the quote's rules plus the
    // collection id - no fee, no expected total.
    expect(jsonDecode(req.body), {
      'company_gateway_id': 'cg_1',
      'amount': '100',
      'collection_id': 'col_1',
    });
    expect(intent.collectionId, 'col_1');
    expect(intent.paymentIntentId, 'pi_1');
    expect(intent.clientSecret, 'pi_1_secret_abc');
    expect(intent.amount, Decimal.fromInt(100));
    expect(intent.total, intent.amount);
    expect(intent.currency, 'usd');
    expect(intent.livemode, isFalse);
    expect('$intent', isNot(contains('secret')));
    // A draft is marked sent here, so the invoice is re-read.
    expect(refreshed, ['invoice:inv_1']);
  });

  test('a 409 collection_open names the open PaymentIntent, and the invoice '
      'is still re-read', () async {
    final r = repo(
      (_) => json({
        'message': 'Another card payment is open',
        'error_code': 'collection_open',
        'payment_intent_id': 'pi_old',
        'user': 'Sam',
        'age': 90,
      }, 409),
    );
    await expectLater(
      r.createPaymentIntent(
        'co_a',
        invoiceId: 'inv_1',
        companyGatewayId: 'cg_1',
        amount: Decimal.one,
        collectionId: 'col_1',
      ),
      throwsA(
        isA<TerminalServerError>()
            .having((e) => e.code, 'code', TerminalServerError.collectionOpen)
            .having((e) => e.openPaymentIntentId, 'pi', 'pi_old')
            .having((e) => e.data['user'], 'user', 'Sam'),
      ),
    );
    expect(refreshed, ['invoice:inv_1']);
  });

  test('a 403 refusal and a 422 with an error_code are terminal errors; a '
      'plain 422 carries its first field message', () async {
    var reply = json({'message': 'Off', 'error_code': 'disabled'}, 403);
    final r = repo((_) => reply);
    await expectLater(
      r.connectionToken('co_a', companyGatewayId: 'cg_1', locationId: 'tml_1'),
      throwsA(
        isA<TerminalServerError>().having((e) => e.code, 'code', 'disabled'),
      ),
    );
    reply = json({
      'message': 'Add an address',
      'error_code': 'location_address_required',
      'missing': ['address1'],
    }, 422);
    await expectLater(
      r.createLocation('co_a', companyGatewayId: 'cg_1'),
      throwsA(
        isA<TerminalServerError>()
            .having((e) => e.code, 'code', 'location_address_required')
            .having((e) => e.data['missing'], 'missing', ['address1']),
      ),
    );
    reply = json({
      'message': 'The given data was invalid.',
      'errors': {
        'amount': ['The amount is more than the balance.'],
      },
    }, 422);
    await expectLater(
      r.quote(
        'co_a',
        invoiceId: 'inv_1',
        companyGatewayId: 'cg_1',
        amount: Decimal.fromInt(9999),
      ),
      throwsA(
        isA<TerminalServerError>()
            .having((e) => e.code, 'code', TerminalServerError.fieldErrors)
            .having(
              (e) => e.message,
              'message',
              'The amount is more than the balance.',
            ),
      ),
    );
  });

  test('finalize reads amount_minor and has a short timeout '
      '(testFinalizeChecksTheInvoiceBeforeTheCardIsCharged)', () async {
    final r = repo(
      (_) => json({'recollect': false, 'amount': 100.1, 'amount_minor': 10010}),
    );
    final f = await r.finalize('co_a', 'pi_1', invoiceId: 'inv_1');
    expect(requests.single.method, 'POST');
    expect(
      requests.single.url.path,
      '/api/v1/invoices/inv_1/terminal/payment_intents/pi_1/finalize',
    );
    expect(f.amount, Decimal.parse('100.1'));
    expect(f.amountMinor, 10010);
    expect(
      TerminalRepository.finalizeTimeout,
      lessThan(const Duration(seconds: 30)),
    );
  });

  test('finalize refusals: balance_changed (409) and unsupported_currency '
      '(422) are terminal errors', () async {
    var reply = json({
      'message': 'The invoice balance has changed.',
      'error_code': 'balance_changed',
      'balance': 40,
    }, 409);
    final r = repo((_) => reply);
    await expectLater(
      r.finalize('co_a', 'pi_1', invoiceId: 'inv_1'),
      throwsA(
        isA<TerminalServerError>()
            .having((e) => e.code, 'code', TerminalServerError.balanceChanged)
            .having((e) => e.data['balance'], 'balance', 40),
      ),
    );
    reply = json({
      'message':
          'In-person card payments can only be taken in USD on this account.',
      'error_code': 'unsupported_currency',
    }, 422);
    await expectLater(
      r.finalize('co_a', 'pi_1', invoiceId: 'inv_1'),
      throwsA(
        isA<TerminalServerError>().having(
          (e) => e.code,
          'code',
          TerminalServerError.unsupportedCurrency,
        ),
      ),
    );
  });

  test('a connection token for a Location that is not the gateway\'s is '
      'location_required (422)', () async {
    final r = repo(
      (_) => json({
        'message': "Choose one of the gateway's card reader locations.",
        'error_code': 'location_required',
      }, 422),
    );
    await expectLater(
      r.connectionToken('co_a', companyGatewayId: 'cg_1', locationId: 'tml_x'),
      throwsA(
        isA<TerminalServerError>().having(
          (e) => e.code,
          'code',
          TerminalServerError.locationRequired,
        ),
      ),
    );
    final req = requests.single;
    expect(req.method, 'POST');
    expect(
      req.url.path,
      '/api/v1/company_gateways/cg_1/terminal/connection_token',
    );
    expect(jsonDecode(req.body), {'location_id': 'tml_x'});
  });

  test(
    'locations creates the gateway\'s Location from the company address',
    () async {
      final r = repo((_) => json({'id': 'tml_9', 'display_name': 'Acme'}));
      final location = await r.createLocation('co_a', companyGatewayId: 'cg_1');
      expect(requests.single.method, 'POST');
      expect(
        requests.single.url.path,
        '/api/v1/company_gateways/cg_1/terminal/locations',
      );
      expect(location.id, 'tml_9');
      expect(location.displayName, 'Acme');
    },
  );

  test('receipt posts the email; the fourth is receipt_limit (429), and a '
      'collection with nothing to send is collection_closed (409)', () async {
    var reply = json({'message': 'Emailed payment'});
    final r = repo((_) => reply);
    await r.receipt('co_a', 'pi_1', invoiceId: 'inv_1', email: 'a@b.co');
    expect(requests.single.method, 'POST');
    expect(
      requests.single.url.path,
      '/api/v1/invoices/inv_1/terminal/payment_intents/pi_1/receipt',
    );
    expect(jsonDecode(requests.single.body), {'email': 'a@b.co'});

    reply = json({
      'message':
          'The receipt for this payment has already been sent the maximum '
          'number of times.',
      'error_code': 'receipt_limit',
    }, 429);
    await expectLater(
      r.receipt('co_a', 'pi_1', invoiceId: 'inv_1', email: 'a@b.co'),
      throwsA(
        isA<TerminalServerError>().having(
          (e) => e.code,
          'code',
          TerminalServerError.receiptLimit,
        ),
      ),
    );
    reply = json({
      'message': 'This card payment was cancelled.',
      'error_code': 'collection_closed',
    }, 409);
    await expectLater(
      r.receipt('co_a', 'pi_1', invoiceId: 'inv_1', email: 'a@b.co'),
      throwsA(
        isA<TerminalServerError>().having(
          (e) => e.code,
          'code',
          TerminalServerError.collectionClosed,
        ),
      ),
    );
  });

  test('complete: a declined card keeps Stripe\'s status and says which '
      'card; a card not read yet is not declined '
      '(testADeclinedCardKeepsStripesStatusAndSaysWhichCard)', () async {
    var reply = json({'status': 'requires_payment_method'});
    final r = repo((_) => reply);
    final unread = await r.complete('co_a', 'pi_1', invoiceId: 'inv_1');
    expect(unread.status, 'requires_payment_method');
    expect(unread.declined, isFalse);
    expect(unread.isRecorded, isFalse);

    reply = json({
      'status': 'requires_payment_method',
      'declined': true,
      'brand': 'visa',
      'last4': '0002',
    });
    final declined = await r.complete('co_a', 'pi_1', invoiceId: 'inv_1');
    expect(declined.declined, isTrue);
    expect(declined.brand, 'visa');
    expect(declined.last4, '0002');
    expect(declined.isRecorded, isFalse);
  });

  test('complete: money the invoice did not take is unapplied, and an answer '
      'may carry no receipt', () async {
    final r = repo(
      (_) => json({
        'status': 'unapplied',
        'payment_id': 'pay_1',
        'applied': 0,
        'unapplied': 100,
        'invoice_balance': null,
        'brand': 'visa',
        'last4': '4242',
        'receipt_url': null,
      }),
    );
    final done = await r.complete('co_a', 'pi_1', invoiceId: 'inv_1');
    expect(done.isRecorded, isTrue);
    expect(done.unapplied, Decimal.fromInt(100));
    expect(done.invoiceBalance, isNull);
    expect(done.receiptUrl, '');
  });

  test('complete refreshes the invoice, its client and the payment once '
      'recorded; only the invoice otherwise', () async {
    var reply = json({
      'status': 'recorded',
      'payment_id': 'pay_1',
      'applied': 100,
      'unapplied': 0,
      'invoice_balance': 0,
      'brand': 'visa',
      'last4': '4242',
      'receipt_url': 'https://pay.stripe.com/r',
    });
    final r = repo((_) => reply);
    final done = await r.complete('co_a', 'pi_1', invoiceId: 'inv_1');
    expect(done.isRecorded, isTrue);
    expect(refreshed, ['invoice:inv_1', 'clients:cl_1', 'payment:pay_1']);

    reply = json({'status': 'processing'});
    refreshed.clear();
    final pending = await r.cancel('co_a', 'pi_1', invoiceId: 'inv_1');
    expect(
      requests.last.url.path,
      '/api/v1/invoices/inv_1/terminal/payment_intents/pi_1/cancel',
    );
    expect(pending.status, 'processing');
    expect(pending.isRecorded, isFalse);
    expect(refreshed, ['invoice:inv_1']);
  });

  test('a finalize answer with no amount_minor matches no read', () {
    expect(TerminalFinalize.fromJson(const {}).amountMinor, -1);
  });
}
