import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/models/api/quote_api_model.dart';
import 'package:admin/data/models/api/recurring_invoice_api_model.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/domain/quote.dart';
import 'package:admin/data/models/domain/recurring_invoice.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/invoice_repository.dart';
import 'package:admin/data/repositories/quote_repository.dart';
import 'package:admin/data/repositories/recurring_invoice_repository.dart';
import 'package:admin/data/services/invoices_api.dart';
import 'package:admin/data/services/quotes_api.dart';
import 'package:admin/data/services/recurring_invoices_api.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/ui/features/assistant/assistant_host.dart';

import '../../../_localization_helper.dart';

/// One draft, as the server and as this device have it.
class _Draft {
  /// Status and deleted; null where this device doesn't hold it.
  (String, bool)? here = ('1', false);

  /// As the server answers each read in turn (the last repeats); null where it
  /// can't be read.
  List<(String, bool)?> server = [('1', false)];
  Completer<void>? gate;
  var reads = 0;
  var deleted = 0;

  Future<(String, bool)> read() async {
    final answer = server[reads.clamp(0, server.length - 1)];
    reads++;
    await gate?.future;
    return answer ?? (throw StateError('offline'));
  }

  /// As `refreshByIds` does: best effort, and it never says it failed.
  void refreshed() => here ??= server.last;

  InvoiceApi invoice((String, bool) s) => InvoiceApi(
    id: 'D1',
    number: '0042',
    clientId: 'c1',
    statusId: s.$1,
    isDeleted: s.$2,
  );
  RecurringInvoiceApi recurring((String, bool) s) => RecurringInvoiceApi(
    id: 'D1',
    number: '0042',
    clientId: 'c1',
    statusId: s.$1,
    isDeleted: s.$2,
  );
  QuoteApi quote((String, bool) s) => QuoteApi(
    id: 'D1',
    number: '0042',
    clientId: 'c1',
    statusId: s.$1,
    isDeleted: s.$2,
  );
}

class _InvoicesApi implements InvoicesApi {
  _InvoicesApi(this.draft);
  final _Draft draft;
  @override
  Future<InvoiceItemApi> get(String id) async =>
      InvoiceItemApi(data: draft.invoice(await draft.read()));
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _QuotesApi implements QuotesApi {
  _QuotesApi(this.draft);
  final _Draft draft;
  @override
  Future<QuoteItemApi> get(String id) async =>
      QuoteItemApi(data: draft.quote(await draft.read()));
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _RecurringApi implements RecurringInvoicesApi {
  _RecurringApi(this.draft);
  final _Draft draft;
  @override
  Future<RecurringInvoiceItemApi> get(String id) async =>
      RecurringInvoiceItemApi(data: draft.recurring(await draft.read()));
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Recurring implements RecurringInvoiceRepository {
  _Recurring(this.draft);
  final _Draft draft;
  @override
  late final RecurringInvoicesApi api = _RecurringApi(draft);
  @override
  Stream<RecurringInvoice?> watch({
    required String companyId,
    required String id,
  }) => Stream.value(
    draft.here == null
        ? null
        : RecurringInvoice.fromApi(draft.recurring(draft.here!)),
  );
  @override
  Future<void> refreshByIds({
    required String companyId,
    required Iterable<String> ids,
  }) async => draft.refreshed();
  @override
  Future<void> delete({required String companyId, required String id}) async =>
      draft.deleted++;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Invoices implements InvoiceRepository {
  _Invoices(this.draft);
  final _Draft draft;
  @override
  late final InvoicesApi api = _InvoicesApi(draft);
  @override
  Stream<Invoice?> watch({required String companyId, required String id}) =>
      Stream.value(
        draft.here == null ? null : Invoice.fromApi(draft.invoice(draft.here!)),
      );
  @override
  Future<Set<String>> refreshByIds({
    required String companyId,
    required Iterable<String> ids,
  }) async {
    draft.refreshed();
    return const {};
  }

  @override
  Future<void> delete({required String companyId, required String id}) async =>
      draft.deleted++;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Quotes implements QuoteRepository {
  _Quotes(this.draft);
  final _Draft draft;
  @override
  late final QuotesApi api = _QuotesApi(draft);
  @override
  Stream<Quote?> watch({required String companyId, required String id}) =>
      Stream.value(
        draft.here == null ? null : Quote.fromApi(draft.quote(draft.here!)),
      );
  @override
  Future<void> refreshByIds({
    required String companyId,
    required Iterable<String> ids,
  }) async => draft.refreshed();
  @override
  Future<void> delete({required String companyId, required String id}) async =>
      draft.deleted++;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Auth implements AuthRepository {
  @override
  final session = ValueNotifier<AuthSession?>(
    AuthSession(
      baseUrl: 'https://example.com',
      isHosted: true,
      accountId: 'acc',
      userId: 'u1',
      currentCompanyId: 'co1',
      companies: [
        AuthCompany(
          id: 'co1',
          name: 'Co',
          displayName: 'Co',
          permissions: '',
          isAdmin: true,
          isOwner: false,
          enabledModules: -1,
        ),
      ],
    ),
  );
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Services implements Services {
  _Services(_Draft draft)
    : invoices = _Invoices(draft),
      quotes = _Quotes(draft),
      recurringInvoices = _Recurring(draft);
  @override
  final AuthRepository auth = _Auth();
  @override
  final InvoiceRepository invoices;
  @override
  final QuoteRepository quotes;
  @override
  final RecurringInvoiceRepository recurringInvoices;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _App {
  _App(this.doc, this.draft);
  final AssistantDoc doc;
  final _Draft draft;
  late final services = _Services(draft);
  final answers = <bool>[];

  late final router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(
        path: '/',
        builder: (context, _) => Scaffold(
          body: TextButton(
            onPressed: () async =>
                answers.add(await deleteAssistantDraft(context, doc, 'D1')),
            child: const Text('Delete draft'),
          ),
        ),
      ),
      GoRoute(
        path: '/${doc.path}/:id',
        builder: (_, state) => Text('opened ${state.pathParameters['id']}'),
      ),
    ],
  );

  Future<void> tap(WidgetTester tester) async {
    addTearDown(router.dispose);
    await tester.pumpWidget(
      Provider<Services>.value(
        value: services,
        child: MaterialApp.router(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          routerConfig: router,
        ),
      ),
    );
    await tester.tap(find.text('Delete draft'));
    await tester.pumpAndSettle();
  }

  Future<void> confirm(WidgetTester tester) async {
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(FilledButton),
      ),
    );
    await tester.pumpAndSettle();
  }
}

void main() {
  for (final doc in [
    AssistantDoc.invoice,
    AssistantDoc.quote,
    AssistantDoc.recurringInvoice,
  ]) {
    group('deleting a draft ${doc.type}', () {
      testWidgets('asks, then deletes what still is one', (tester) async {
        final app = _App(doc, _Draft());
        await app.tap(tester);
        expect(app.draft.deleted, 0);
        await app.confirm(tester);
        expect((app.draft.deleted, app.answers.single), (1, true));
      });

      testWidgets('one not on this device yet is brought first', (
        tester,
      ) async {
        final app = _App(doc, _Draft()..here = null);
        await app.tap(tester);
        await app.confirm(tester);
        expect(app.draft.deleted, 1);
      });

      for (final (what, server) in <(String, (String, bool)?)>[
        // Or, a recurring one, started.
        ('sent since, which this device hasn\'t heard', ('2', false)),
        ('deleted since', ('1', true)),
        ('that can\'t be read, as offline', null),
      ]) {
        testWidgets('opens one $what instead', (tester) async {
          final app = _App(doc, _Draft()..server = [server]);
          await app.tap(tester);
          expect(find.byType(AlertDialog), findsNothing);
          expect(find.text('opened D1'), findsOneWidget);
          expect((app.draft.deleted, app.answers.single), (0, false));
        });

        testWidgets('and one $what while the user was being asked', (
          tester,
        ) async {
          final app = _App(doc, _Draft()..server = [('1', false), server]);
          await app.tap(tester);
          await app.confirm(tester);
          expect(find.text('opened D1'), findsOneWidget);
          expect((app.draft.deleted, app.answers.single), (0, false));
        });
      }

      testWidgets('nor is one deleted here already deleted again', (
        tester,
      ) async {
        final app = _App(doc, _Draft()..here = ('1', true));
        await app.tap(tester);
        expect(find.text('opened D1'), findsOneWidget);
        expect(app.draft.deleted, 0);
      });

      testWidgets('a second tap while it is read asks once', (tester) async {
        final app = _App(doc, _Draft()..gate = Completer());
        await app.tap(tester);
        await tester.tap(find.text('Delete draft'));
        await tester.pump();
        expect(app.answers, [false]);
        app.draft.gate!.complete();
        await tester.pumpAndSettle();
        await app.confirm(tester);
        expect(find.byType(AlertDialog), findsNothing);
        expect(app.draft.deleted, 1);
        expect(app.answers, [false, true]);
      });
    });
  }
}
