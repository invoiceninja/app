import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/ui/features/billing_shared/email/draft_date_note.dart';

import '../../../../_localization_helper.dart';

void main() {
  testWidgets('says the date, and moves it once however often it is tapped', (
    tester,
  ) async {
    final toasts = ToastController();
    addTearDown(toasts.dispose);
    final saving = Completer<void>();
    var taps = 0;
    await tester.pumpWidget(
      ChangeNotifierProvider<ToastController>.value(
        value: toasts,
        child: MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          home: Scaffold(
            body: DraftDateNote(
              date: '20/Nov/2026',
              onUseToday: () {
                taps++;
                return saving.future;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('This draft is dated 20/Nov/2026'), findsOneWidget);

    await tester.tap(find.text("Use today's date"));
    await tester.pump();
    await tester.tap(find.text("Use today's date"));
    expect(taps, 1);

    // A save that fails can be tried again.
    saving.completeError(StateError('locked'));
    await tester.pump();
    expect(
      tester.widget<TextButton>(find.byType(TextButton)).onPressed,
      isNotNull,
    );
    await tester.pumpAndSettle(const Duration(seconds: 10));
  });
}
