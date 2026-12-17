import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/router.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/shared_file_intake.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/value/parsing.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/expenses/duplicate_expenses.dart';
import 'package:admin/domain/expenses/receipt_fill.dart';
import 'package:admin/domain/expenses/receipt_scanner.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/detail/entity_detail_actions_row.dart';
import 'package:admin/ui/core/dialogs/confirm_action_dialog.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/edit/edit_action_filter.dart';
import 'package:admin/ui/core/edit/carry_edit_entities.dart';
import 'package:admin/ui/core/edit/entity_edit_screen_scaffold.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart';
import 'package:admin/ui/features/expenses/widgets/edit/duplicate_expense_prompt.dart';
import 'package:admin/ui/features/expenses/widgets/edit/expense_edit_layout.dart';
import 'package:admin/ui/features/expenses/widgets/edit/expense_value_source_label.dart';
import 'package:admin/ui/features/expenses/widgets/edit/receipt_read_banner.dart';
import 'package:admin/ui/features/expenses/widgets/expense_actions.dart';

/// Edit + Create form for an Expense.
///
/// Layout is delegated to [ExpenseEditLayout], which mirrors the v2 two-column
/// pattern: main column (Identity / Amount / Payment) + 360 px sidebar
/// (Notes / Invoicing / collapsibles) on widths ≥1100 px, single column
/// otherwise. The three densest sections (Currency conversion, Banking,
/// Custom fields) start collapsed per the UX spec § Progressive disclosure.
class ExpenseEditScreen extends StatelessWidget {
  const ExpenseEditScreen({this.existingId, this.cloneFrom, super.key});

  final String? existingId;

  /// Edit-mode override draft (parallels InvoiceEditScreen). Null for a normal
  /// edit and for create (which reads the staged draft, and whether it is a
  /// clone, via `Services.takeCreateSeed`). A non-null value is treated as a
  /// clone, so the company's new-expense defaults are not applied over it.
  final Expense? cloneFrom;

  @override
  Widget build(BuildContext context) {
    return EntityEditScreenScaffold<Expense, ExpenseEditViewModel>(
      existingId: existingId,
      entityTypeName: 'expense',
      fetchExisting: (ctx, services, companyId, id) =>
          services.expenses.watch(companyId: companyId, id: id).first,
      buildVm: (ctx, services, companyId, existing) {
        // Create-mode seed staged on `Services` (route extra:/query is dropped
        // cross-branch + on screen reuse); the keyed `/new` route recreates the
        // screen on each stage so buildVm re-reads it. `cloneFrom` is the
        // edit-mode override.
        final seed = cloneFrom != null
            ? (
                draft: cloneFrom!,
                isClone: true,
                attachments: const <UploadSource>[],
              )
            : (existing == null
                  ? services.takeCreateSeed<Expense>('/expenses')
                  : null);
        final clone = stagedExpenseDraft(seed?.draft, isClone: seed?.isClone);
        // Captured now: the fill context is built after an await, when this
        // context may be gone.
        final localization = Localization.of(ctx);
        final vm = ExpenseEditViewModel(
          repo: services.expenses,
          companyId: companyId,
          existing: existing,
          cloneFrom: clone,
          useCommaAsDecimalPlace:
              services
                  .formatterIfReady(companyId)
                  ?.settings
                  .useCommaAsDecimalPlace ??
              false,
          sync: services.sync,
          connectivity: services.connectivity,
          // Files staged with the seed — a receipt shared into the app from
          // another one (`SharedFileIntake`).
          initialDocuments: seed?.attachments ?? const [],
          laterReceipts: seed != null && cloneFrom == null
              ? services.takeLaterReceipts()
              : const [],
          discardFiles: services.sharedIntakeFiles.delete,
          // While this New Expense is open, a share joins it.
          registerShareTarget: services.sharedFiles.registerAttachTarget,
          // Where a bank-made expense's values came from
          // (docs/expense-value-sources.md).
          bankOrigin: watchExpenseBankOriginIn(
            services,
            companyId,
            existing?.transactionId,
          ),
          // New Expense's category and Should be invoiced from the vendor's
          // and client's history (docs/expense-value-sources.md).
          history: ExpenseHistoryLookup(
            vendorExpenses: (vendorId) =>
                services.expenses.expenseHistoryForVendor(
                  companyId: companyId,
                  vendorId: vendorId,
                ),
            clientExpenses: (clientId) =>
                services.expenses.expenseHistoryForClient(
                  companyId: companyId,
                  clientId: clientId,
                ),
            fetchedVendorExpenses: (vendorId) =>
                services.expenses.fetchedExpenseHistoryForVendor(
                  companyId: companyId,
                  vendorId: vendorId,
                ),
            fetchedClientExpenses: (clientId) =>
                services.expenses.fetchedExpenseHistoryForClient(
                  companyId: companyId,
                  clientId: clientId,
                ),
            lastVendorCategory: (vendorId) =>
                services.expenses.lastCategoryForVendor(
                  companyId: companyId,
                  vendorId: vendorId,
                ),
            rules: () =>
                services.transactionRules.watchAll(companyId: companyId).first,
            usableCategoryIds: () async => {
              for (final c
                  in await services.expenseCategories
                      .watchActive(companyId: companyId)
                      .first)
                c.id,
            },
            vendorName: (vendorId) async =>
                (await services.vendors
                        .watch(companyId: companyId, id: vendorId)
                        .first)
                    ?.name ??
                '',
            clientName: (clientId) async =>
                (await services.clients
                        .watch(companyId: companyId, id: clientId)
                        .first)
                    ?.displayName ??
                '',
          ),
          // A likely duplicate is asked about, never blocked
          // (docs/expense-duplicates.md).
          // Read receipt on a saved expense fetches its file first.
          downloadDocument: services.documentsApi.download,
          duplicateLookup: (candidate, files, dismissed) async {
            final company = await services.company
                .watchCompany(companyId)
                .first;
            return services.expenses.possibleDuplicates(
              companyId: companyId,
              candidate: candidate,
              companyCurrencyId: company?.settings.currencyId ?? '',
              files: files,
              fingerprintOwners: receiptFingerprintOwners(
                services.receiptFingerprints.value,
                companyId,
              ),
              dismissed: dismissed,
            );
          },
          recordFingerprints: (fingerprints, expenseId) => unawaited(
            services.receiptFingerprints.set(
              recordReceiptFingerprints(
                services.receiptFingerprints.value,
                companyId,
                fingerprints,
                expenseId,
              ),
            ),
          ),
          recordKeptBoth: (expenseId, keptWith) {
            var json = services.expenseDuplicatesKept.value;
            for (final other in keptWith) {
              json = recordKeptBoth(json, companyId, expenseId, other);
            }
            unawaited(services.expenseDuplicatesKept.set(json));
          },
          // Reads a receipt photo or PDF into the form (docs/receipt-ocr.md).
          // Read as nullable: a test without one gets a form without it.
          receiptScanner: ctx.read<ReceiptScanner?>(),
          receiptFillContext: () async {
            final company = await services.company
                .watchCompany(companyId)
                .first;
            final rates = await services.taxRates
                .watchAll(companyId: companyId)
                .first;
            return ReceiptFillContext(
              enabledTaxTiers: company?.enabledExpenseTaxRates ?? 0,
              taxRates: [
                for (final r in rates)
                  (name: r.name, rate: numToDecimal(r.rate)),
              ],
              currencies: services.statics.currencies,
              companyCurrencyId: company?.settings.currencyId ?? '',
              receiptNote: (number) =>
                  localization?.lookup('receipt_number_note', {
                    'number': number,
                  }) ??
                  'Receipt #$number',
            );
          },
        );
        // Embedded Project → Expenses-tab "New" stages a draft with a projectId
        // but no client; resolve the project to set clientId. Actions that bake
        // the clientId skip this.
        final seedProjectId =
            (clone != null &&
                clone.projectId.isNotEmpty &&
                clone.clientId.isEmpty)
            ? clone.projectId
            : null;
        if (seedProjectId != null && existing == null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            unawaited(
              services.projects
                  .watch(companyId: companyId, id: seedProjectId)
                  .first
                  .then((project) {
                    if (project != null) {
                      vm.setProjectId(project.id);
                      vm.setClientId(project.clientId);
                    }
                  })
                  .catchError((Object _) {}),
            );
          });
        }
        // A new expense takes the company's Expense Settings defaults; a clone
        // copies its source instead.
        if (existing == null && !(seed?.isClone ?? false)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            unawaited(
              services.company
                  .watchCompany(companyId)
                  .first
                  .then((company) {
                    if (company == null || vm.isDisposed) return;
                    vm.seedCompanyDefaults(company);
                    // After the defaults, so a read's amount and tax decide
                    // the tax mode, not the other way round. A file the form
                    // opened with (Scan Receipt, a share) is read at once.
                    unawaited(vm.autoReadReceipt(vm.documents));
                  })
                  .catchError((Object _) {}),
            );
          });
        }
        return vm;
      },
      titleWhileLoading: (ctx) =>
          existingId == null ? ctx.tr('new_expense') : ctx.tr('edit'),
      titleBuilder: (ctx, vm) => vm.isCreate
          ? ctx.tr('new_expense')
          : (vm.draft.number.isNotEmpty
                ? '${ctx.tr('edit')} · #${vm.draft.number}'
                : ctx.tr('edit')),
      bodyBuilder: (ctx, vm) => ExpenseEditLayout(vm: vm),
      bannerBuilder: (ctx, vm) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ReceiptReadBanner(vm: vm),
          ListenableBuilder(
            listenable: vm,
            builder: (ctx, _) => DuplicateExpensePrompt(
              vm: vm,
              onAttach: (match) => attachToDuplicate(ctx, vm, match),
            ),
          ),
        ],
      ),
      resetToEmpty: (vm) => vm.resetToEmpty(),
      entityIdOf: (e) => e.id,
      actionsBuilder: (ctx, vm, onTap, saveButton) =>
          EntityOverflowActionBar<ExpenseAction>(
            leading: saveButton,
            items: filterForEditScreen(
              ExpenseActions.itemsFor(ctx, vm.draft, (a) => onTap(a)),
              isCreate: vm.isCreate,
              isLifecycle: ExpenseActions.isLifecycle,
            ),
          ),
      onAfterSaveAction: (ctx, saved, a) {
        final services = ctx.read<Services>();
        return ExpenseActions.dispatch(
          ctx,
          services,
          services.auth.session.value!.currentCompanyId,
          saved,
          a as ExpenseAction,
        );
      },
      basePath: '/expenses',
      // The next receipt, where the user asked for an expense for each.
      continueAfterSave: (ctx, vm) {
        final later = vm.takeLaterReceipts();
        if (later.isEmpty) return false;
        ctx.read<Services>().stageCreateDraft(
          '/expenses',
          emptyExpense(),
          attachments: later.sublist(0, 1),
          laterReceipts: later.sublist(1),
        );
        ctx.go(SharedFileIntake.kTarget);
        return true;
      },
      // An edit typed while a new record's create was out rides to the
      // record's editor, over the server's copy (docs/after-saving.md).
      carryEdit: carryExpenseEdit,
      draftCodec: expenseDraftCodec,
    );
  }
}

/// New Expense's Attach to it: the form's files go to [match] (queued, so
/// offline too) and the new expense is not saved. Asks first when that would
/// throw away values the user typed. Then on to the next receipt when the
/// user asked for an expense for each, else to [match]'s record, which shows
/// the file.
@visibleForTesting
Future<void> attachToDuplicate(
  BuildContext context,
  ExpenseEditViewModel vm,
  DuplicateMatch match,
) async {
  final number = match.expense.number.isNotEmpty
      ? match.expense.number
      : context.tr('expense');
  if (vm.attachDiscardsTypedValues) {
    final ok = await showConfirmActionDialog(
      context,
      title: context.tr('duplicate_attach_confirm_title', {'number': number}),
      message: context.tr('duplicate_attach_confirm_body'),
      destructive: true,
    );
    if (!ok || !context.mounted) return;
  }
  if (!await vm.attachToDuplicate(match)) return;
  if (!context.mounted) return;
  final services = context.read<Services>();
  final later = vm.takeLaterReceipts();
  vm.resetToEmpty();
  Notify.success(context, context.tr('duplicate_attached', {'number': number}));
  if (later.isNotEmpty) {
    services.stageCreateDraft(
      '/expenses',
      emptyExpense(),
      attachments: later.sublist(0, 1),
      laterReceipts: later.sublist(1),
    );
    context.go(SharedFileIntake.kTarget);
    return;
  }
  goEntityFullDetail(context, '/expenses', match.expense.id);
}

/// The draft a New Expense should open on from a staged seed — or null for
/// a blank form.
///
/// Files shared in or captured by Scan Receipt arrive with a blank draft
/// staged beside them (`SharedFileIntake` → `stageCreateDraft`). That is not
/// a prefilled form: opening it as one stopped the receipt being read and its
/// date filled (docs/receipt-ocr.md). The documents keep the form dirty.
@visibleForTesting
Expense? stagedExpenseDraft(Expense? staged, {bool? isClone}) {
  if (staged == null) return null;
  if (isClone ?? false) return staged;
  return staged == emptyExpense().copyWith(date: staged.date) ? null : staged;
}
