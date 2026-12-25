import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/assistant_controller.dart';
import 'package:admin/app/feature_trials.dart';
import 'package:admin/app/screenshot_window_controller.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/repositories/gallery_repository.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/gallery/gallery_client.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/domain/assistant/assistant_availability.dart';
import 'package:admin/ui/features/settings/views/advanced/debug_panel_options.dart';

import '../../../_responsive_helper.dart';

/// The New features card: only where the server has the features, one switch
/// for the whole assistant, and the gallery from its preview site.
void main() {
  late DevicePrefsStore prefs;
  late FeatureTrials trials;
  late ValueNotifier<AuthSession?> session;
  late AssistantController assistant;
  late GalleryRepository gallery;
  late bool previewUp;

  AuthSession signedIn(AssistantAvailability availability) => AuthSession(
    baseUrl: 'https://example.com',
    isHosted: false,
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
        isOwner: true,
        assistant: availability,
      ),
    ],
  );

  const offered = AssistantAvailability(
    available: true,
    consentVersion: 1,
    consentedVersion: 1,
    toolsHash: 'h',
  );

  void build(AssistantAvailability availability) {
    prefs = DevicePrefsStore(null);
    trials = FeatureTrials(prefs: prefs);
    session = ValueNotifier(signedIn(availability));
    previewUp = true;
    assistant = AssistantController(
      session: session,
      prefs: prefs,
      api: ApiClient(
        credentials: ValueNotifier<ApiCredentials?>(null),
        passwordCache: PasswordCache(),
        onUnauthorized: () async {},
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      ),
      loadClients: (_, _) async => {},
      saveAvailability: (_, _) async {},
      companyCurrencyId: (_) => '1',
      companyCurrencyCode: (_) => 'USD',
      locale: ValueNotifier(null),
      selfHostedEnabled: trials.assistant,
      writesEnabled: trials.assistant,
    );
    gallery = GalleryRepository(
      GalleryClient(
        httpClient: MockClient((_) async => http.Response('<html>', 404)),
      ),
      preview: GalleryClient(
        httpClient: MockClient(
          (_) async => previewUp
              ? http.Response(
                  '{"categories":[{"slug":"invoices","label":"Invoices",'
                  '"short":"Invoices","count":2}]}',
                  200,
                )
              : http.Response('', 503),
        ),
      ),
      previewEnabled: trials.gallery,
    );
    addTearDown(assistant.dispose);
  }

  Widget tab() => Provider<GalleryRepository?>.value(
    value: gallery,
    child: SizedBox(
      height: 480,
      child: DebugOptionsTab(
        windowController: ScreenshotWindowController(),
        onScreenshot: () {},
        trials: trials,
        assistant: assistant,
      ),
    ),
  );

  testWidgets('a server without the features offers none of the switches', (
    tester,
  ) async {
    build(AssistantAvailability.missing);
    await pumpAt(tester, 390, tab(), scroll: false);
    expect(find.text('New features'), findsNothing);
    expect(find.text('AI assistant'), findsNothing);
    expect(find.text('Template gallery'), findsNothing);
  });

  testWidgets('they appear once the server answers with them', (tester) async {
    build(AssistantAvailability.missing);
    await pumpAt(tester, 390, tab(), scroll: false);
    session.value = signedIn(offered);
    await tester.pump();
    expect(find.text('New features'), findsOneWidget);
  });

  testWidgets('one switch turns the whole assistant on, and is remembered', (
    tester,
  ) async {
    build(offered);
    await pumpAt(tester, 390, tab(), scroll: false);
    expect(assistant.entry, AssistantEntry.hidden);
    await tester.tap(find.text('AI assistant'));
    await tester.pumpAndSettle();
    expect(assistant.entry, isNot(AssistantEntry.hidden));
    expect(prefs.read(DevicePrefKeys.trialAssistant), isTrue);
    expect(FeatureTrials(prefs: prefs).assistant.value, isTrue);
  });

  testWidgets('says so when the server keeps the assistant from this user', (
    tester,
  ) async {
    build(
      const AssistantAvailability(
        available: false,
        reason: AssistantUnavailableReason.noKey,
      ),
    );
    await pumpAt(tester, 390, tab(), scroll: false);
    await tester.tap(find.text('AI assistant'));
    await tester.pumpAndSettle();
    expect(
      find.text("The server doesn't offer it to this user or company."),
      findsOneWidget,
    );
  });

  testWidgets('the gallery opens from its switch, or says why not', (
    tester,
  ) async {
    build(offered);
    await pumpAt(tester, 390, tab(), scroll: false);
    expect(find.text('Browse templates'), findsNothing);
    await tester.tap(find.text('Template gallery'));
    await tester.pumpAndSettle();
    expect(gallery.available.value, isTrue);
    expect(find.text('Browse templates'), findsOneWidget);

    await tester.tap(find.text('Template gallery'));
    await tester.pumpAndSettle();
    expect(gallery.available.value, isFalse);
    expect(find.text('Browse templates'), findsNothing);

    previewUp = false;
    await tester.tap(find.text('Template gallery'));
    await tester.pumpAndSettle();
    expect(find.textContaining("The gallery didn't answer"), findsOneWidget);
  });

  testWidgets('no overflow from a small phone to a wide window, large text '
      'included', (tester) async {
    build(offered);
    for (final width in [320.0, 390.0, 700.0, 1200.0]) {
      await pumpAt(tester, width, tab(), scroll: false);
      expectNoOverflow(tester);
    }
  });
}
