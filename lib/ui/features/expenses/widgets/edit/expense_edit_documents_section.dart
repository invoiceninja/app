import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/document.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/edit/create_form_documents.dart';
import 'package:admin/ui/core/widgets/attachments_plan_gate.dart';
import 'package:admin/ui/core/widgets/field_action_button.dart';
import 'package:admin/ui/features/dashboard/widgets/card_shell.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart';

/// The expense form's Documents card. On New Expense: the shared create-form panel
/// ([CreateFormDocumentsPanel], docs/attaching-documents.md) plus a Read
/// receipt button on each file (docs/receipt-ocr.md) — offered while the form
/// can read one, the file hasn't been read, and nothing else is being read; a
/// spinner while this one is.
///
/// Where this device can read a receipt ([ExpenseEditViewModel.canReadReceipt])
/// one line under the title says so — otherwise nothing tells a user that the
/// photo they attach fills the form. Not over the plan-gate banner, which has
/// no files to read.
class ExpenseEditDocumentsSection extends StatelessWidget {
  const ExpenseEditDocumentsSection({super.key, required this.vm});

  final ExpenseEditViewModel vm;

  @override
  Widget build(BuildContext context) {
    // A saved expense's own documents (invoiceninja/app#205), each readable
    // one with Read receipt (docs/receipt-ocr.md).
    if (!vm.offersDocuments) {
      return FormDocumentsCard(
        vm: vm,
        savedRowAction: (doc) =>
            ExpenseEditViewModel.isReadableDocument(doc) &&
                (vm.canReadSavedReceipt || vm.downloadingDocument == doc)
            ? ReadSavedReceiptButton(vm: vm, document: doc)
            : null,
      );
    }
    final panel = CreateFormDocumentsPanel(
      vm: vm,
      receipt: (
        reading: vm.readingReceipt,
        onReadFor: (source) =>
            vm.canReadReceipt &&
                !vm.isReadingReceipt &&
                !vm.receiptWasRead(source)
            ? () => vm.readReceipt(source)
            : null,
      ),
    );
    final hint = vm.canReadReceipt && attachmentsAllowed(context);
    return DashboardCardShell(
      title: context.tr('documents'),
      // Always the same Column, the hint coming and going above the panel:
      // the hint drops out while a save runs, and swapping the panel in and
      // out of a Column would rebuild every file row under it.
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hint)
            Padding(
              padding: const EdgeInsets.only(bottom: InSpacing.sm),
              child: Text(
                context.tr('receipt_fill_hint'),
                style: TextStyle(color: context.inTheme.ink3, fontSize: 13),
              ),
            ),
          panel,
          _SeparateReceipts(vm: vm),
        ],
      ),
    );
  }
}

/// Several receipts, an expense for each (invoiceninja/invoiceninja#2505):
/// the offer while the form holds more than one file, then how many are still
/// to come, and the way back.
class _SeparateReceipts extends StatelessWidget {
  const _SeparateReceipts({required this.vm});

  final ExpenseEditViewModel vm;

  @override
  Widget build(BuildContext context) {
    final later = vm.laterReceipts.length;
    if (later == 0 && !vm.canSeparateReceipts) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: InSpacing.sm),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          if (later > 0)
            Text(
              later == 1
                  ? context.tr('receipts_after_this_one')
                  : context.tr('receipts_after_this', {'count': '$later'}),
              style: TextStyle(color: context.inTheme.ink2, fontSize: 13),
            ),
          if (later > 0)
            FieldActionButton(
              icon: Icons.call_merge,
              label: context.tr('keep_receipts_together'),
              onPressed: vm.canJoinReceipts ? vm.joinReceipts : null,
            ),
          if (vm.canSeparateReceipts)
            FieldActionButton(
              icon: Icons.call_split,
              label: context.tr('separate_receipts'),
              onPressed: vm.separateReceipts,
            ),
        ],
      ),
    );
  }
}

/// Read receipt on a saved expense's file: an icon button with a tooltip
/// (the row's name needs the width), disabled while offline — the file has
/// to be fetched — or while another read runs.
class ReadSavedReceiptButton extends StatefulWidget {
  const ReadSavedReceiptButton({
    super.key,
    required this.vm,
    required this.document,
  });

  final ExpenseEditViewModel vm;
  final Document document;

  @override
  State<ReadSavedReceiptButton> createState() => _ReadSavedReceiptButtonState();
}

class _ReadSavedReceiptButtonState extends State<ReadSavedReceiptButton> {
  // Held for the row's life: `isOnlineStream` is a fresh stream (and a new
  // probe) each time it is read, and the row rebuilds on every keystroke.
  Stream<bool>? _online;
  bool _lastOnline = true;

  @override
  void initState() {
    super.initState();
    try {
      _online = context.read<Services>().connectivity.isOnlineStream;
    } catch (_) {
      _online = null; // a widget test's fake Services
    }
  }

  @override
  Widget build(BuildContext context) {
    final vm = widget.vm;
    final document = widget.document;
    final tokens = context.inTheme;
    final busy = vm.downloadingDocument == document;
    final read = vm.savedReceiptWasRead(document);
    return StreamBuilder<bool>(
      stream: _online,
      initialData: _lastOnline,
      builder: (context, snap) {
        final isOnline = _lastOnline = snap.data ?? true;
        final enabled = isOnline && vm.canReadSavedReceipt && !read;
        final tip = !isOnline
            ? context.tr('receipt_needs_connection')
            : read
            ? context.tr('receipt_already_read')
            : context.tr('read_receipt');
        return IconButton(
          tooltip: tip,
          onPressed: enabled ? () => vm.readSavedReceipt(document) : null,
          style: IconButton.styleFrom(
            backgroundColor: enabled ? tokens.accentSoft : null,
            foregroundColor: tokens.accentInk,
          ),
          icon: busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(
                  isOnline
                      ? Icons.document_scanner_outlined
                      : Icons.cloud_off_outlined,
                  size: 20,
                ),
        );
      },
    );
  }
}
