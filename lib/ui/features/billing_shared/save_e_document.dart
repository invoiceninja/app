import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'package:admin/data/models/domain/billing/invitation.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/utils/save_bytes.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/features/billing_shared/billing_doc_file_name.dart';
import 'package:admin/utils/file_names.dart';

/// The first invitation `key`, which the `download_e_*` routes take, or `''`
/// when the document has none yet (never synced), which hides the action.
String firstInvitationKey(List<Invitation> invitations) {
  for (final inv in invitations) {
    if (inv.key.isNotEmpty) return inv.key;
  }
  return '';
}

/// Fetches a document's e-invoice XML and saves it.
///
/// It takes the server's own name for the file when it gave one, but never for
/// a document with no [number], which the server names at random. The fallback
/// is sanitised: a company numbering `PO/2026/0001` would otherwise hand the
/// save a name containing a path separator.
Future<void> saveEDocument(
  BuildContext context, {
  required Future<Uint8List> Function() fetch,
  required String typeLabel,
  required String number,
  required String id,
}) async {
  // Captured before the fetch, which can outlive this context. On desktop it
  // writes into the downloads folder; elsewhere it opens the save dialog — and
  // it says so either way (docs/file-downloads.md).
  final save = bytesSaver(context);
  try {
    final bytes = await fetch();
    final fileName =
        (number.isEmpty ? null : serverFileNameOf(bytes, extension: 'xml')) ??
        '${sanitizeFileName(billingDocFileBase(typeLabel, number.isEmpty ? id : number))}.xml';
    await save(fileName: fileName, bytes: bytes);
  } catch (e) {
    if (!context.mounted) return;
    Notify.error(context, context.tr('error'), error: e);
  }
}
