import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/ui/features/assistant/assistant_reply.dart';
import 'package:admin/ui/features/assistant/assistant_view_model.dart';

import '../../../_localization_helper.dart';

void main() {
  test('a copied reply reads as it does on screen', () {
    final text = assistantPlainText(
      'The **oldest** is [[invoice:A1]] for [[money:6200|1]], due '
      '[[date:2026-09-30]].\n\nAll of them: [[results:r1]]',
      labels: (type, id) =>
          type == 'invoice' && id == 'A1' ? '0042 · Pinecrest Hotels' : null,
      formatter: null,
    );
    expect(
      text,
      'The oldest is 0042 · Pinecrest Hotels for 6200, due 2026-09-30.\n\n'
      'All of them:',
    );
  });

  test('a record the conversation never read is named by its type', () {
    expect(
      assistantPlainText(
        'See [[client:Z9]].',
        labels: (_, _) => null,
        formatter: null,
        typeLabel: (type) => type == 'client' ? 'Client' : type,
      ),
      'See Client.',
    );
  });

  testWidgets('a spent allowance says when it resets', (tester) async {
    final soon = DateTime.now().add(const Duration(minutes: 1));
    final reply = AssistantReplyItem()
      ..streaming = false
      ..notice = AssistantNotice.limit
      ..resetsAt = soon;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        home: Scaffold(
          body: AssistantReplyView(
            reply: reply,
            results: (_) => null,
            labels: (_, _) => null,
            formatter: null,
            onOpenRecord: (_, _) {},
          ),
        ),
      ),
    );
    final hour12 = soon.hour % 12 == 0 ? 12 : soon.hour % 12;
    final minute = soon.minute.toString().padLeft(2, '0');
    final tomorrow = soon.day != DateTime.now().day;
    expect(
      find.textContaining(
        tomorrow
            ? 'resets tomorrow at $hour12:$minute'
            : 'resets at $hour12:$minute',
      ),
      findsOneWidget,
    );
  });
}
