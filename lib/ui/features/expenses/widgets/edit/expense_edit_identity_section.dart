import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/value/currency.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/expenses/expense_value_sources.dart';
import 'package:admin/domain/expenses/receipt_fill.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/dialogs/entity_name_dialog.dart';
import 'package:admin/ui/core/utils/session_permissions.dart';
import 'package:admin/ui/core/edit/entity_edit_field.dart';
import 'package:admin/ui/core/widgets/assigned_user_picker_field.dart';
import 'package:admin/ui/core/widgets/entity_tags_field.dart';
import 'package:admin/ui/core/widgets/field_action_button.dart';
import 'package:admin/ui/core/widgets/formatter_host_mixin.dart';
import 'package:admin/ui/core/widgets/in_date_field.dart';
import 'package:admin/ui/core/widgets/searchable_dropdown_field.dart';
import 'package:admin/ui/features/clients/widgets/edit/client_edit_field_pair.dart';
import 'package:admin/ui/core/widgets/form_field_pair.dart';
import 'package:admin/ui/features/clients/widgets/client_picker_field_with_create.dart';
import 'package:admin/ui/features/dashboard/widgets/card_shell.dart';
import 'package:admin/ui/features/expense_categories/widgets/expense_category_picker_field.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart';
import 'package:admin/ui/features/expenses/widgets/edit/company_currency_hint.dart';
import 'package:admin/ui/features/expenses/widgets/edit/expense_value_source_label.dart';
import 'package:admin/ui/features/expenses/widgets/edit/receipt_read_banner.dart';
import 'package:admin/ui/features/vendors/widgets/vendor_inline_create.dart';
import 'package:admin/ui/features/projects/widgets/project_picker_field.dart';
import 'package:admin/ui/features/vendors/widgets/vendor_picker_field.dart';

/// Identity & links section — vendor, category and number here; client and
/// project (narrowed by client) in the Invoicing card, assigned user and tags
/// in Organize, and the currency and date beside the amount. Every picker is
/// type-to-search per CLAUDE.md § Forms. Vendor, client and category can be
/// created inline from their own popover (`VendorPickerField`,
/// `ClientPickerField`, `ExpenseCategoryPickerField`), so a new one never means
/// abandoning the expense; the category picker also keeps a "Manage
/// categories" link in its `footerBuilder`.
///
/// The date sits in the Amount card ([ExpenseDateField]): with the amount it
/// is what every receipt carries, and what a read fills. The number is the
/// one the server assigns when left blank.
class ExpenseEditIdentitySection extends StatelessWidget {
  const ExpenseEditIdentitySection({super.key, required this.vm});
  final ExpenseEditViewModel vm;

  @override
  Widget build(BuildContext context) {
    return DashboardCardShell(
      title: context.tr('details'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Two to a row where the card has room: who was paid for what,
          // then the number, which keeps the left half so it lines up with
          // the vendor above it.
          ...pairFields([
            ExpenseVendorPicker(vm: vm),
            ExpenseCategoryPicker(vm: vm),
            EntityEditField(
              label: context.tr('number'),
              initial: vm.draft.number,
              onChanged: vm.setNumber,
              errorText: vm.fieldErrorFor('number'),
              hintText: vm.isCreate ? context.tr('auto_generated') : null,
              autocorrect: false,
            ),
          ]),
        ],
      ),
    );
  }
}

/// Who the expense is assigned to and its tags: how it is filed, not what it
/// is. A card of its own in the sidebar, under Notes, so Details holds only
/// the facts of the expense (date, number, vendor, category).
class ExpenseEditOrganizeSection extends StatelessWidget {
  const ExpenseEditOrganizeSection({super.key, required this.vm});
  final ExpenseEditViewModel vm;

  @override
  Widget build(BuildContext context) {
    return DashboardCardShell(
      title: context.tr('organize'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AssignedUserPickerField(
            companyId: vm.companyId,
            selectedId: vm.draft.assignedUserId,
            onChanged: vm.setAssignedUserId,
          ),
          EntityTagsField(
            entityType: 'expense',
            selectedIds: vm.draft.tagIds,
            onChanged: vm.setTagIds,
          ),
        ],
      ),
    );
  }
}

/// The expense date, drawn beside the amount in the Amount card
/// (`ExpenseEditAmountTaxSection`). Not clearable: `StoreExpenseRequest`
/// validates `date` as `date:Y-m-d` with no `nullable`, so a blank date would
/// 422 on create — an emptied field reverts instead. Stateful only to host
/// the company [Formatter] that renders the date in the company's
/// `date_format_id`.
///
/// Its own receipt focus scope, outside the amount's: a date being typed
/// keeps a read off the date alone (docs/receipt-ocr.md).
class ExpenseDateField extends StatefulWidget {
  const ExpenseDateField({super.key, required this.vm});
  final ExpenseEditViewModel vm;

  @override
  State<ExpenseDateField> createState() => _ExpenseDateFieldState();
}

class _ExpenseDateFieldState extends State<ExpenseDateField>
    with FormatterHostMixin {
  @override
  void initState() {
    super.initState();
    loadFormatter(context.read<Services>(), widget.vm.companyId);
  }

  @override
  Widget build(BuildContext context) {
    final vm = widget.vm;
    return ReceiptFieldFocus(
      vm: vm,
      fields: const [ReceiptFillField.date],
      child: InDateField(
        labelText: context.tr('date'),
        value: vm.draft.date?.toDateTime(),
        formatter: formatter,
        helper: ExpenseValueSourceLabel.of(vm, ExpenseSourcedField.date),
        onChanged: (picked) {
          if (picked == null) return;
          vm.setDate(Date(picked.year, picked.month, picked.day));
        },
      ),
    );
  }
}

/// Who was paid, with the receipt's own vendor offered under it when the
/// company has no such vendor.
class ExpenseVendorPicker extends StatelessWidget {
  const ExpenseVendorPicker({super.key, required this.vm});
  final ExpenseEditViewModel vm;

  @override
  Widget build(BuildContext context) {
    final picker = VendorPickerField(
      companyId: vm.companyId,
      selectedId: vm.draft.vendorId,
      helper: ExpenseValueSourceLabel.of(vm, ExpenseSourcedField.vendor),
      onChanged: (v) {
        // Don't auto-clear the client when the vendor changes — per
        // the UX spec a user routinely logs the same expense against
        // different vendors for the same client. A future toast +
        // "also clear linked client?" confirm would land here.
        vm.setVendorId(v?.id ?? '');
        // Mirror admin-portal: if the new vendor carries a currency,
        // seed it as the expense currency when the form hasn't yet
        // picked one.
        if (v != null && vm.draft.currencyId.isEmpty) {
          vm.setCurrencyId(v.currencyId);
        }
      },
      errorText: vm.fieldErrorFor('vendor_id'),
    );
    final onReceipt = vm.unmatchedReceiptVendor;
    // Always the same Column: swapping the picker for a Column when the line
    // appears would rebuild it, and lose a vendor query being typed.
    return ReceiptFieldFocus(
      vm: vm,
      fields: const [ReceiptFillField.vendor],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          picker,
          if (onReceipt != null)
            _UnmatchedReceiptVendor(vm: vm, name: onReceipt),
        ],
      ),
    );
  }
}

/// Under the vendor field when a receipt names a vendor the company doesn't
/// have: what the receipt says, and a create that lets the user fix the
/// name first (a till prints `Wholefds Mkt`) — never one made on its own.
class _UnmatchedReceiptVendor extends StatelessWidget {
  const _UnmatchedReceiptVendor({required this.vm, required this.name});

  final ExpenseEditViewModel vm;
  final String name;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Padding(
      padding: const EdgeInsetsDirectional.only(bottom: InSpacing.xs),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        spacing: InSpacing.sm,
        children: [
          Text(
            context.tr('on_receipt', {'name': name}),
            style: TextStyle(color: tokens.ink3, fontSize: 12),
          ),
          // The picker's own rule: only a user who may create vendors.
          if (sessionCan(context, 'create_vendor'))
            FieldActionButton(
              icon: Icons.add,
              label: context.tr('create_vendor'),
              onPressed: () async {
                final edited = await showEntityNameDialog(
                  context,
                  titleKey: 'new_vendor',
                  initialName: name,
                );
                if (edited == null || !context.mounted) return;
                final vendor = await createVendorInline(
                  context,
                  companyId: vm.companyId,
                  query: edited,
                );
                if (vendor == null || vm.isDisposed) return;
                vm.setVendorId(vendor.id);
                if (vm.draft.currencyId.isEmpty) {
                  vm.setCurrencyId(vendor.currencyId);
                }
              },
            ),
        ],
      ),
    );
  }
}

/// Who the expense is billed to: Client and Project, side by side. Drawn at
/// the head of the Invoicing card (`ExpenseEditInvoicingSection`), with the
/// switches that say whether it is billed at all; it was in Details, two cards
/// and a column away from them.
class ExpenseBillToFields extends StatelessWidget {
  const ExpenseBillToFields({super.key, required this.vm});
  final ExpenseEditViewModel vm;

  @override
  Widget build(BuildContext context) => ClientEditFieldPair(
    left: _ClientPicker(vm: vm),
    right: _ProjectPicker(vm: vm),
  );
}

class _ClientPicker extends StatelessWidget {
  const _ClientPicker({required this.vm});
  final ExpenseEditViewModel vm;

  @override
  Widget build(BuildContext context) {
    final services = context.read<Services>();
    // `ClientPickerField`, not a local-list picker: it searches the server
    // before offering "Create «x»", so a client outside this device's cache
    // is found rather than duplicated.
    return ClientPickerFieldWithCreate(
      companyId: vm.companyId,
      selectedClientId: vm.draft.clientId,
      label: context.tr('client'),
      errorText: vm.fieldErrorFor('client_id'),
      onSelected: (c) {
        // The Mileage dialog's Trip to client sets the client the same way.
        vm.selectClient(c, currencies: services.statics.currencies);
        // Picking a client narrows the project picker (its stream is keyed on
        // the client id) but keeps the project until the user changes it —
        // narrowing the list is enough; surprise-clearing is annoying.
      },
    );
  }
}

class _ProjectPicker extends StatelessWidget {
  const _ProjectPicker({required this.vm});
  final ExpenseEditViewModel vm;

  @override
  Widget build(BuildContext context) {
    // Narrow by client when one is picked; otherwise list all active. The
    // shared picker, so "Create «x»" opens the quick New Project dialog.
    return ProjectPickerField(
      companyId: vm.companyId,
      clientId: vm.draft.clientId,
      selectedId: vm.draft.projectId,
      onChanged: (p) {
        vm.setProjectId(p?.id ?? '');
        // A project created from here can be given another client in its
        // dialog. The server would silently move the expense to the
        // project's client on save (`StoreExpenseRequest`), so the form
        // follows it now, as the task form's `selectProject` does.
        final projectClient = p?.clientId ?? '';
        if (projectClient.isNotEmpty && projectClient != vm.draft.clientId) {
          vm.setClientId(projectClient);
        }
      },
      errorText: vm.fieldErrorFor('project_id'),
    );
  }
}

class ExpenseCategoryPicker extends StatelessWidget {
  const ExpenseCategoryPicker({
    super.key,
    required this.vm,
    this.manageLink = true,
  });
  final ExpenseEditViewModel vm;

  /// The list's Manage categories link. False in a dialog, where it would
  /// open the settings behind it.
  final bool manageLink;

  @override
  Widget build(BuildContext context) {
    return ExpenseCategoryPickerField(
      companyId: vm.companyId,
      selectedId: vm.draft.categoryId,
      onChanged: (c) => vm.setCategoryId(c?.id ?? ''),
      errorText: vm.fieldErrorFor('category_id'),
      helper: ExpenseValueSourceLabel.of(vm, ExpenseSourcedField.category),
      footerBuilder: !manageLink
          ? null
          : (footerContext) {
              final accent = Theme.of(footerContext).colorScheme.primary;
              return InkWell(
                onTap: () => footerContext.go('/settings/expense_categories'),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: InSpacing.md(footerContext),
                    vertical: InSpacing.sm,
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.tune, size: 16, color: accent),
                      SizedBox(width: InSpacing.sm),
                      Text(
                        footerContext.tr('manage_categories'),
                        style: TextStyle(color: accent),
                      ),
                    ],
                  ),
                ),
              );
            },
    );
  }
}

/// The expense's currency. Drawn beside the amount in the Amount card
/// (`ExpenseEditAmountTaxSection`), not among the details: it is the
/// currency the amount is in.
///
/// Blank until a vendor, a receipt or the user names one; the empty field
/// says the company's currency as its placeholder ([CompanyCurrencyHint]).
class ExpenseCurrencyPicker extends StatelessWidget {
  const ExpenseCurrencyPicker({super.key, required this.vm});
  final ExpenseEditViewModel vm;

  @override
  Widget build(BuildContext context) {
    final services = context.read<Services>();
    final currencies = services.statics.currencies.values.toList()
      ..sort((a, b) => a.code.compareTo(b.code));
    Currency? selected;
    for (final c in currencies) {
      if (c.id == vm.draft.currencyId) {
        selected = c;
        break;
      }
    }
    return ReceiptFieldFocus(
      vm: vm,
      fields: const [ReceiptFillField.currency],
      child: CompanyCurrencyHint(
        companyId: vm.companyId,
        builder: (context, hint) => SearchableDropdownField<Currency>(
          label: context.tr('currency'),
          items: currencies,
          initialValue: selected,
          displayString: (c) => '${c.code} · ${c.name}',
          idOf: (c) => c.id,
          onChanged: (c) => vm.setCurrencyId(c?.id ?? ''),
          hintText: hint,
          errorText: vm.fieldErrorFor('currency_id'),
          helper: ExpenseValueSourceLabel.of(vm, ExpenseSourcedField.currency),
        ),
      ),
    );
  }
}
