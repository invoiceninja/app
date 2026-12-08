import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/domain/docuninja/docuninja_embed.dart';
import 'package:admin/ui/features/docuninja/widgets/docuninja_builder_link.dart';

import '../../../_localization_helper.dart';

/// DocuNinja's field builder runs in the app wherever there is a web view for
/// it (docs/docuninja.md); the browser is for Linux and the web.
void main() {
  testWidgets(
    'the builder and the sign page open in the app',
    (tester) async {
      final went = <String>[];
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (context, _) => Column(
              children: [
                TextButton(
                  onPressed: () => openDocuNinjaBuilder(
                    context,
                    documentId: 'd1',
                    companyId: 'co',
                    fromTemplate: true,
                  ),
                  child: const Text('build'),
                ),
                TextButton(
                  onPressed: () => openDocuNinjaSign(
                    context,
                    documentId: 'd1',
                    invitationId: 'i1',
                    companyId: 'co',
                  ),
                  child: const Text('sign'),
                ),
              ],
            ),
          ),
          GoRoute(
            path: '/docuninja/:rest(.*)',
            builder: (_, state) {
              went.add('${state.uri}');
              return const SizedBox();
            },
          ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: kTestLocalizationsDelegates,
        ),
      );
      await tester.tap(find.text('build'));
      await tester.pumpAndSettle();
      router.go('/');
      await tester.pumpAndSettle();
      await tester.tap(find.text('sign'));
      await tester.pumpAndSettle();
      expect(went, [
        '/docuninja/d1/builder?from_template=true',
        '/docuninja/d1/sign/i1',
      ]);
      expect(dnBuilderEditLabelKey(), 'edit');
      expect(dnSignLabelKey(), 'sign');
      // Nothing leaves the app, so a create goes straight to it.
      expect(dnDeferBuilderOnPhone(), isFalse);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  testWidgets('on Linux it is the browser', (tester) async {
    expect(kDnEmbeddedBuilder, isTrue);
    expect(dnBuilderOpensExternally(), isTrue);
    expect(dnBuilderEditLabelKey(), 'edit_in_browser');
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
