import 'package:flutter/widgets.dart';

import 'package:admin/data/repositories/sync_repository.dart';
import 'package:admin/l10n/localization.dart';

/// A row's `last_error` as the user reads it: the reasons the drain itself
/// writes for a batch (`docs/sync.md` § A change queued in a batch waits for
/// the batch's earlier rows) translated, in the words of this release even
/// for a row stored with an older one; anything else (the server's message)
/// as it is.
String? outboxErrorText(BuildContext context, String? lastError) {
  if (lastError == null) return null;
  final key = switch (lastError) {
    kWaitingForBatchError => 'outbox_waiting_for_batch',
    kBatchRowFailedError => 'outbox_batch_row_failed',
    kBatchRowDiscardedError => 'outbox_batch_row_discarded',
    kTimeMoveDiscardedError => 'outbox_time_move_discarded',
    kHeldBehindFailedBatchError => 'outbox_held_behind_failed_batch',
    _ => switch (kLegacyBatchErrors.indexOf(lastError)) {
      0 => 'outbox_waiting_for_batch',
      1 => 'outbox_batch_row_failed',
      2 => 'outbox_batch_row_discarded',
      _ => null,
    },
  };
  return key == null ? lastError : context.tr(key);
}
