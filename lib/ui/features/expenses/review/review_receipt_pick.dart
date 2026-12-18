import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/env.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/ui/core/widgets/document_capture.dart';
import 'package:admin/ui/core/widgets/file_drop_zone.dart';
import 'package:admin/utils/document_upload_validation.dart';

/// Replaces [pickReviewReceipt]'s pick in a widget test.
@visibleForTesting
Future<List<UploadSource>> Function(BuildContext context)?
reviewReceiptPickOverride;

/// A receipt for the review inbox's Create expense with Scan: the camera on
/// a touch device, as the dashboard's Scan Receipt takes one, else one file
/// from the system's picker, as a record's documents take one. Empty when
/// the user backs out; every failure of the camera is toasted by it.
Future<List<UploadSource>> pickReviewReceipt(BuildContext context) async {
  final override = reviewReceiptPickOverride;
  if (override != null) return override(context);
  if (Env.isTouchPrimary) return captureDocumentPhoto(context);
  final picked = await FilePicker.pickFile(
    type: FileType.custom,
    allowedExtensions: kDocumentAllowedExtensions,
  );
  if (picked == null) return const [];
  return uploadSourcesFromPicked([picked]);
}
