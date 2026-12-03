import 'package:flutter_test/flutter_test.dart';

import 'package:admin/ui/features/assistant/assistant_reply.dart';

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
}
