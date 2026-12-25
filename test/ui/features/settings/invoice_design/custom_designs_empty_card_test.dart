import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/design.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/design_repository.dart';
import 'package:admin/data/repositories/gallery_repository.dart';
import 'package:admin/data/services/gallery/gallery_client.dart';
import 'package:admin/ui/features/settings/views/advanced/invoice_design/bodies/custom_designs_body.dart';
import 'package:admin/ui/features/settings/widgets/settings_page_intro.dart';

import '../../../../_responsive_helper.dart';

/// Where the Custom Designs tab's buttons go: in the empty list's card, or
/// ending the intro row — never the same button twice.

class _FakeAuth implements AuthRepository {
  @override
  final ValueListenable<AuthSession?> session = ValueNotifier(
    AuthSession(
      baseUrl: 'https://example.test',
      isHosted: false,
      accountId: 'acct',
      companies: [
        AuthCompany(
          id: 'co',
          name: 'Co',
          displayName: 'Co',
          permissions: '',
          isAdmin: true,
          isOwner: true,
        ),
      ],
      currentCompanyId: 'co',
      plan: 'pro',
    ),
  );
  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeDesigns implements DesignRepository {
  _FakeDesigns(this.designs);
  final List<Design> designs;
  @override
  Stream<List<Design>> watchAll({required String companyId}) =>
      Stream.value(designs);
  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeServices implements Services {
  _FakeServices(this.designs);
  @override
  final AuthRepository auth = _FakeAuth();
  @override
  final DesignRepository designs;
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

final _mine = Design(
  id: 'c1',
  name: 'My Design',
  isCustom: true,
  isActive: true,
  isTemplate: false,
  isFree: false,
  entities: const ['invoice'],
  template: const DesignTemplate(),
  updatedAt: DateTime.utc(2026),
  createdAt: DateTime.utc(2026),
  archivedAt: null,
  isDeleted: false,
);

Widget _tab({required List<Design> designs, required bool live}) =>
    MultiProvider(
      providers: [
        Provider<Services>.value(value: _FakeServices(_FakeDesigns(designs))),
        Provider<GalleryRepository?>.value(
          value: GalleryRepository(
            GalleryClient(
              httpClient: MockClient(
                (_) async => live
                    ? http.Response(
                        '{"categories":[{"slug":"invoices","label":"Invoices",'
                        '"short":"Invoices","count":2}]}',
                        200,
                      )
                    : http.Response('<html>', 404),
              ),
            ),
          ),
        ),
      ],
      // The shell's button, as Invoice Design hands it down.
      child: SettingsPageActions(
        actions: [
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
            onPressed: () {},
            icon: const Icon(Icons.visibility_outlined, size: 18),
            label: const Text('Show Preview'),
          ),
        ],
        child: const CustomDesignsBody(),
      ),
    );

void main() {
  final intro = find.byKey(const ValueKey('settings-page-actions'));
  Finder inIntro(String text) =>
      find.descendant(of: intro, matching: find.text(text));

  for (final width in [320.0, 390.0, 760.0, 1200.0]) {
    testWidgets('$width: no custom designs, one card holds both buttons', (
      tester,
    ) async {
      await pumpAt(
        tester,
        width,
        _tab(designs: const [], live: true),
        height: 900,
        scroll: false,
      );
      await tester.pumpAndSettle();
      expectNoOverflow(tester);
      expect(find.text('No custom designs yet'), findsOneWidget);
      expect(find.text('Browse templates'), findsOneWidget);
      expect(find.text('New Design'), findsOneWidget);
      expect(inIntro('Browse templates'), findsNothing);
      expect(inIntro('New Design'), findsNothing);
      expect(inIntro('Show Preview'), findsOneWidget);
    });

    testWidgets('$width: with a custom design, the buttons end the intro '
        'row', (tester) async {
      await pumpAt(
        tester,
        width,
        _tab(designs: [_mine], live: true),
        height: 900,
        scroll: false,
      );
      await tester.pumpAndSettle();
      expectNoOverflow(tester);
      expect(find.text('No custom designs yet'), findsNothing);
      expect(
        inIntro('Browse templates'),
        width < 600 ? findsNothing : findsOneWidget,
      );
      final preview = tester.getCenter(inIntro('Show Preview'));
      final create = tester.getCenter(inIntro('New Design'));
      // Last, on the row or — the test font is about twice as wide as the
      // real one — on the line it wraps to.
      expect(
        create.dy > preview.dy || create.dx > preview.dx,
        isTrue,
        reason: 'New Design ends the row',
      );
    });
  }

  testWidgets('no gallery: no card, New Design on the intro row', (
    tester,
  ) async {
    await pumpAt(
      tester,
      760,
      _tab(designs: const [], live: false),
      height: 900,
      scroll: false,
    );
    await tester.pumpAndSettle();
    expect(find.text('No custom designs yet'), findsNothing);
    expect(find.text('Browse templates'), findsNothing);
    expect(inIntro('New Design'), findsOneWidget);
  });
}
