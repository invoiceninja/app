import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/ui/core/widgets/sync_first_banner.dart';

import '../../../_localization_helper.dart';

/// The "not synced yet" strip shows only when a record really has not synced:
/// online, every new record is a `tmp_` placeholder for about a second, and the
/// strip used to flash over each create.
void main() {
  Widget host(String? id) => MaterialApp(
    theme: buildInTheme(InTheme.light),
    localizationsDelegates: kTestLocalizationsDelegates,
    home: Scaffold(body: SyncFirstBanner(entityId: id)),
  );

  testWidgets('a new record shows nothing at first, and the strip only once '
      'it has stayed unsynced', (tester) async {
    await tester.pumpWidget(host('tmp_1'));
    expect(find.byIcon(Icons.cloud_upload_outlined), findsNothing);

    await tester.pump(
      SyncFirstBanner.appearAfter - const Duration(milliseconds: 100),
    );
    expect(find.byIcon(Icons.cloud_upload_outlined), findsNothing);

    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byIcon(Icons.cloud_upload_outlined), findsOneWidget);
  });

  testWidgets('the server id arriving first means it never shows', (
    tester,
  ) async {
    await tester.pumpWidget(host('tmp_1'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(host('Wpmbk5ezJn'));
    await tester.pump(SyncFirstBanner.appearAfter);
    expect(find.byIcon(Icons.cloud_upload_outlined), findsNothing);
  });

  testWidgets('another unsynced record starts its own wait', (tester) async {
    await tester.pumpWidget(host('tmp_1'));
    await tester.pump(SyncFirstBanner.appearAfter);
    expect(find.byIcon(Icons.cloud_upload_outlined), findsOneWidget);

    await tester.pumpWidget(host('tmp_2'));
    expect(find.byIcon(Icons.cloud_upload_outlined), findsNothing);
    await tester.pump(SyncFirstBanner.appearAfter);
    expect(find.byIcon(Icons.cloud_upload_outlined), findsOneWidget);
  });
}
