import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/repositories/sync_repository.dart';
import 'package:admin/ui/core/sync/outbox_error_text.dart';

void main() {
  testWidgets('the batch reasons read as one translated sentence each, an '
      "old row's wording too; a server's message is left as it is", (
    tester,
  ) async {
    late BuildContext ctx;
    await tester.pumpWidget(
      Builder(
        builder: (c) {
          ctx = c;
          return const SizedBox();
        },
      ),
    );
    // No Localization in scope: tr() answers with the key.
    expect(
      outboxErrorText(ctx, kWaitingForBatchError),
      'outbox_waiting_for_batch',
    );
    expect(
      outboxErrorText(ctx, kBatchRowFailedError),
      'outbox_batch_row_failed',
    );
    expect(
      outboxErrorText(ctx, kBatchRowDiscardedError),
      'outbox_batch_row_discarded',
    );
    expect(
      outboxErrorText(ctx, kTimeMoveDiscardedError),
      'outbox_time_move_discarded',
    );
    expect(
      outboxErrorText(ctx, kHeldBehindFailedBatchError),
      'outbox_held_behind_failed_batch',
    );
    expect(
      outboxErrorText(ctx, kLegacyBatchErrors[1]),
      'outbox_batch_row_failed',
    );
    expect(outboxErrorText(ctx, 'The name is taken'), 'The name is taken');
    expect(outboxErrorText(ctx, null), isNull);
    for (final e in [
      kWaitingForBatchError,
      kBatchRowFailedError,
      kBatchRowDiscardedError,
      kHeldBehindFailedBatchError,
    ]) {
      expect(e.toLowerCase(), isNot(contains('file')), reason: e);
    }
  });
}
