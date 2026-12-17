import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/subscription_api_model.dart';
import 'package:admin/data/models/domain/payment_link.dart';
import 'package:admin/data/repositories/payment_link_repository.dart';
import 'package:admin/data/services/subscriptions_api.dart';
import 'package:admin/ui/features/payment_links/view_models/payment_link_edit_view_model.dart';
import 'package:admin/ui/features/payment_links/widgets/edit/payment_link_webhook_tab.dart';

import '../../../_localization_helper.dart';

/// A purchase webhook needs a REST method: the server calls Guzzle with it
/// (`SubscriptionHooker::sendLoad`), and a blank one throws, so every sale's
/// webhook failed. A new link starts on POST (`SubscriptionFactory`), and
/// the method can't be set back to blank.
class _FakeSubscriptionsApi implements SubscriptionsApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() async => db.close());

  testWidgets('a new link starts on POST and offers only POST and PUT', (
    tester,
  ) async {
    final vm = PaymentLinkEditViewModel(
      repo: PaymentLinkRepository(db: db, api: _FakeSubscriptionsApi()),
      companyId: 'co',
    );
    expect(vm.draft.webhookConfiguration.postPurchaseRestMethod, 'post');

    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(body: PaymentLinkWebhookTab(vm: vm)),
      ),
    );
    await tester.pumpAndSettle();

    final field = find.ancestor(
      of: find.text('REST Method'),
      matching: find.byType(DropdownButtonFormField<String>),
    );
    final dropdown = tester.widget<DropdownButton<String>>(
      find.descendant(of: field, matching: find.byType(DropdownButton<String>)),
    );
    expect(dropdown.value, 'post');
    expect([for (final i in dropdown.items!) i.value], ['post', 'put']);
  });

  test('a link saved with a blank method reads as POST, so its next save '
      'sends one; a set method is kept', () {
    expect(
      PaymentLinkWebhook.fromApi(
        const WebhookConfigurationApi(
          postPurchaseUrl: 'https://example.com/hook',
        ),
      ).postPurchaseRestMethod,
      'post',
    );
    expect(
      PaymentLinkWebhook.fromApi(
        const WebhookConfigurationApi(postPurchaseRestMethod: 'put'),
      ).postPurchaseRestMethod,
      'put',
    );
  });
}
