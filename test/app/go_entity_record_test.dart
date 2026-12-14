// A row tap is a plain navigation: `goEntityRecord` reads the registry and
// the router, never the session. Only `goEntityRecordLater`, which runs after
// an await, checks that the company is still the one the user started in.
// Main CI caught the jump reading `auth.credentials` on every row tap (a
// dashboard card's test had an auth with no credentials).

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/router.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/domain/entity_registry.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/sync/sync_dispatcher.dart';

/// An auth with nothing behind it: any read throws.
class _NoAuth implements AuthRepository {
  int reads = 0;
  @override
  Object? noSuchMethod(Invocation i) {
    reads++;
    throw UnimplementedError('auth.${i.memberName}');
  }
}

class _NoopDispatcher implements SyncDispatcher {
  @override
  Object? noSuchMethod(Invocation i) => throw UnimplementedError();
}

class _Services implements Services {
  @override
  final _NoAuth auth = _NoAuth();

  @override
  final EntityRegistry entityRegistry = EntityRegistry({
    EntityType.quote: EntityHandlers(
      type: EntityType.quote,
      wireName: 'quote',
      apiPath: '/quotes',
      routePath: '/quotes',
      icon: Icons.receipt_long,
      dispatcher: _NoopDispatcher(),
      detailBuilder: (_, _) => const SizedBox.shrink(),
    ),
  });

  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError(i.memberName.toString());
}

void main() {
  testWidgets('goEntityRecord navigates without reading the session', (
    tester,
  ) async {
    final services = _Services();
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, _) => Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => goEntityRecord(ctx, EntityType.quote, 'q1'),
                child: const Text('row'),
              ),
            ),
          ),
        ),
        GoRoute(
          path: '/quotes/:id',
          builder: (_, state) =>
              Scaffold(body: Text('quote ${state.pathParameters['id']}')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      Provider<Services>.value(
        value: services,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.tap(find.text('row'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('quote q1'), findsOneWidget);
    expect(services.auth.reads, 0);
  });
}
