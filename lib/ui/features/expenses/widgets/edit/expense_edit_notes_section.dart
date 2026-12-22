import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/domain/expenses/expense_line_text.dart';
import 'package:admin/domain/expenses/receipt_fill.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/edit/entity_edit_field.dart';
import 'package:admin/ui/features/dashboard/widgets/card_shell.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart';
import 'package:admin/ui/features/expenses/widgets/detail/expense_linked_names.dart';
import 'package:admin/ui/features/expenses/widgets/edit/receipt_read_banner.dart';

/// Public + private notes. Multiline; Enter inserts newlines (not submit)
/// — `EntityEditField` only wires Enter-to-save on single-line fields.
class ExpenseEditNotesSection extends StatelessWidget {
  const ExpenseEditNotesSection({super.key, required this.vm});
  final ExpenseEditViewModel vm;

  @override
  Widget build(BuildContext context) {
    final billed = vm.draft.isPending;
    return DashboardCardShell(
      title: context.tr('notes'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          EntityEditField(
            label: context.tr('public_notes'),
            initial: vm.draft.publicNotes,
            onChanged: vm.setPublicNotes,
            maxLines: 4,
            minLines: 2,
            textCapitalization: TextCapitalization.sentences,
            hintText: billed ? context.tr('expense_line_hint') : null,
          ),
          // Always in the column, empty when there is nothing to offer, so
          // the fields around it keep their place while one is typed in.
          _InvoiceLineSuggestion(vm: vm, offered: billed),
          ReceiptFieldFocus(
            vm: vm,
            fields: const [ReceiptFillField.notes],
            child: EntityEditField(
              label: context.tr('private_notes'),
              initial: vm.draft.privateNotes,
              onChanged: vm.setPrivateNotes,
              maxLines: 4,
              minLines: 2,
              textCapitalization: TextCapitalization.sentences,
              // A receipt's number lands here (docs/receipt-ocr.md).
              helper: ReceiptFieldMarker.of(vm, ReceiptFillField.notes),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Parking (City Parking, Dec 12, 2026)" with Use, under blank public notes
/// of an expense that will be invoiced: what its line will say if they stay
/// blank. Nothing is written until Use.
class _InvoiceLineSuggestion extends StatelessWidget {
  const _InvoiceLineSuggestion({required this.vm, required this.offered});
  final ExpenseEditViewModel vm;
  final bool offered;

  @override
  Widget build(BuildContext context) {
    final draft = vm.draft;
    if (!offered || draft.publicNotes.trim().isNotEmpty) {
      return const SizedBox.shrink();
    }
    final date = draft.date;
    final formatter = context.read<Services>().formatterIfReady(vm.companyId);
    return ExpenseLinkedNamesBuilder(
      companyId: vm.companyId,
      vendorId: draft.vendorId,
      categoryId: draft.categoryId,
      builder: (context, names) {
        final text = suggestedExpenseLineText(
          category: names.category,
          vendor: names.vendor,
          date: date == null ? '' : formatter?.date(date.toIso()) ?? '',
        );
        if (text.isEmpty) return const SizedBox.shrink();
        final tokens = context.inTheme;
        final words = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(text, style: TextStyle(color: tokens.ink)),
            Text(
              context.tr('expense_line_suggested_from'),
              style: TextStyle(color: tokens.ink2, fontSize: 12),
            ),
          ],
        );
        // Quieter than the form's own Save.
        final use = FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: const Size(64, 44),
            backgroundColor: tokens.accentSoft,
            foregroundColor: tokens.accentInk,
          ),
          onPressed: () => vm.setPublicNotes(text),
          child: Text(context.tr('expense_line_use')),
        );
        return Container(
          key: const ValueKey('expense_line_suggestion'),
          margin: const EdgeInsets.only(bottom: InSpacing.sm),
          padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 8, 8),
          decoration: BoxDecoration(
            color: tokens.surfaceAlt,
            borderRadius: BorderRadius.circular(InRadii.r2),
            border: Border.all(color: tokens.border),
          ),
          // Beside the text, unless large text would leave it a sliver.
          child: MediaQuery.textScalerOf(context).scale(1) >= 1.3
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    words,
                    const SizedBox(height: InSpacing.sm),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: use,
                    ),
                  ],
                )
              : Row(
                  children: [
                    Expanded(child: words),
                    const SizedBox(width: InSpacing.sm),
                    use,
                  ],
                ),
        );
      },
    );
  }
}
