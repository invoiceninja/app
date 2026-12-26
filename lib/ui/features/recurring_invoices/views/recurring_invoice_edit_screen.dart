import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/recurring_invoice.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/detail/entity_detail_actions_row.dart';
import 'package:admin/ui/core/edit/after_save_create_action.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/edit/edit_action_filter.dart';
import 'package:admin/ui/core/edit/carry_edit_entities.dart';
import 'package:admin/ui/core/edit/entity_edit_screen_scaffold.dart';
import 'package:admin/ui/features/billing_shared/billing_doc_type.dart';
import 'package:admin/ui/features/billing_shared/edit/open_line_item_request.dart';
import 'package:admin/ui/features/billing_shared/seed_billing_create_defaults.dart';
import 'package:admin/ui/features/billing_shared/seed_client_invitations.dart';
import 'package:admin/ui/features/recurring_invoices/view_models/recurring_invoice_edit_view_model.dart';
import 'package:admin/ui/features/recurring_invoices/widgets/edit/recurring_invoice_edit_layout.dart';
import 'package:admin/ui/features/recurring_invoices/widgets/recurring_invoice_actions.dart';
import 'package:admin/ui/features/billing_shared/edit/billing_doc_edit_status.dart';
import 'package:admin/ui/features/recurring_invoices/widgets/recurring_invoice_status_pill.dart';
import 'package:admin/utils/number_label.dart';

class RecurringInvoiceEditScreen extends StatelessWidget {
  const RecurringInvoiceEditScreen({
    this.existingId,
    this.cloneFrom,
    this.openLineItem,
    super.key,
  });

  final String? existingId;

  /// Edit-mode override draft (parallels InvoiceEditScreen). Null for a normal
  /// edit (uses the fetched record) and for create (which reads the staged
  /// draft via `Services.takeCreateDraft`).
  final RecurringInvoice? cloneFrom;

  /// A line tapped on the record screen, to open the editor on — see
  /// [BillingDocEditLayout.openLineItem].
  final OpenLineItemRequest? openLineItem;

  @override
  Widget build(BuildContext context) {
    // ONE width read, threaded into BOTH halves below: the strip and the
    // header button must appear together or not at all, and the AppBar is
    // built outside the body so no `LayoutBuilder` in the layout could inform
    // it (invoiceninja/app#140). `InvoiceEditScreen` carries the full
    // note — the threshold, and the separate measurement
    // `EntityEditScaffold` makes for its own spread-vs-compact branch.
    return LayoutBuilder(
      builder: (context, constraints) =>
          _scaffold(context, narrow: !Breakpoints.isWide(constraints)),
    );
  }

  Widget _scaffold(BuildContext context, {required bool narrow}) {
    return EntityEditScreenScaffold<
      RecurringInvoice,
      RecurringInvoiceEditViewModel
    >(
      existingId: existingId,
      // A line to open is served as the form mounts: once, on the stored row.
      seedFromList: openLineItem == null,
      entityTypeName: 'recurring_invoice',
      fetchExisting: (ctx, services, companyId, id) =>
          services.recurringInvoices.watch(companyId: companyId, id: id).first,
      buildVm: (ctx, services, companyId, existing) {
        // Create-mode seed staged on `Services` (route extra:/query is dropped
        // cross-branch + on screen reuse); the keyed `/new` route recreates the
        // screen on each stage so buildVm re-reads it. `cloneFrom` is the
        // edit-mode override (parallels InvoiceEditScreen).
        // `isClone`: the draft copies an existing record (a clone, a
        // cross-clone), which keeps its source's taxes.
        final seed = cloneFrom == null && existing == null
            ? services.takeCreateSeed<RecurringInvoice>('/recurring_invoices')
            : null;
        final clone = cloneFrom ?? seed?.draft;
        final vm = RecurringInvoiceEditViewModel(
          repo: services.recurringInvoices,
          companyId: companyId,
          clientRequiredMessage: ctx.tr('please_select_a_client'),
          crossClientLineItemsMessage: ctx.tr('cross_client_line_items'),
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
        );
        // Seed contact invitations when the draft arrived with a client
        // already set (New Recurring Invoice from a Client's actions or
        // embedded list) but no invitations yet — mirrors picking the client
        // in the dropdown.
        if (existing == null) {
          seedClientInvitationsFromPrefill(
            services: services,
            companyId: companyId,
            vm: vm,
          );
          // The inclusive-tax mode and default tax rates.
          seedBillingCreateDefaults(
            settings: services.settings,
            companyId: companyId,
            type: BillingDocType.recurringInvoice,
            vm: vm,
            taxFacts: BillingTaxFacts.of(services, companyId),
            isClone: seed?.isClone ?? false,
          );
        }
        return vm;
      },
      titleWhileLoading: (ctx) =>
          existingId == null ? ctx.tr('new_recurring_invoice') : ctx.tr('edit'),
      // Title · status · Unsaved on a wide header.
      titleTrailingBuilder: (ctx, vm) => billingDocEditStatus(
        vm,
        (saved) =>
            RecurringInvoiceStatusPill(statusId: saved.calculatedStatusId),
      ),
      titleBuilder: (ctx, vm) => vm.isCreate
          ? ctx.tr('new_recurring_invoice')
          : (vm.draft.number.isNotEmpty
                ? '${ctx.tr('edit')} · ${numberLabel(vm.draft.number)}'
                : ctx.tr('edit')),
      bodyBuilder: (ctx, vm) => RecurringInvoiceEditLayout(
        vm: vm,
        showPdfTab: !narrow,
        openLineItem: openLineItem,
      ),
      resetToEmpty: (vm) => vm.resetToEmpty(),
      entityIdOf: (r) => r.id,
      actionsBuilder: (ctx, vm, onTap, saveButton) =>
          EntityOverflowActionBar<RecurringInvoiceAction>(
            // `Preview · Save · ⋮` — secondary, primary, overflow.
            leading: narrow
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      recurringInvoiceDraftPreviewButton(ctx, vm),
                      SizedBox(width: InSpacing.md(ctx)),
                      saveButton,
                    ],
                  )
                : saveButton,
            items: filterForEditScreen(
              RecurringInvoiceActions.itemsFor(ctx, vm.draft, (a) => onTap(a)),
              isCreate: vm.isCreate,
              isLifecycle: RecurringInvoiceActions.isLifecycle,
              offeredOnCreate: RecurringInvoiceActions.offeredOnCreate,
            ),
          ),
      saveParamFor: (a) =>
          RecurringInvoiceActions.saveParamFor(a as RecurringInvoiceAction),
      onAfterSaveAction: (ctx, saved, a) {
        final services = ctx.read<Services>();
        return RecurringInvoiceActions.dispatch(
          ctx,
          services,
          services.auth.session.value!.currentCompanyId,
          saved,
          a as RecurringInvoiceAction,
        );
      },
      // Create-mode: resolve the tmp id to the real one so navigating actions
      // (View PDF) keep their navigation instead of the redirect.
      // ⌘P saves then prints (Print PDF from the menu), and Save with "Print
      // After Saving" on adds the same print dispatch (docs/after-saving.md).
      printAction: RecurringInvoiceAction.printPdf,
      onAfterSaveActionOnCreate: (ctx, saved, a) {
        final services = ctx.read<Services>();
        final companyId = services.auth.session.value!.currentCompanyId;
        return dispatchAfterSaveOnCreate<
          RecurringInvoice,
          RecurringInvoiceAction
        >(
          ctx,
          saved: saved,
          idOf: (r) => r.id,
          withId: (r, id) => r.copyWith(id: id),
          resolveId: services.recurringInvoices.resolveId,
          action: a as RecurringInvoiceAction,
          navigatesOnCreate: RecurringInvoiceActions.navigatesOnCreate,
          dispatch: (c, resolved, act) => RecurringInvoiceActions.dispatch(
            c,
            services,
            companyId,
            resolved,
            act,
          ),
        );
      },
      basePath: '/recurring_invoices',
      // An edit typed while a new record's create was out rides to the
      // record's editor, over the server's copy (docs/after-saving.md).
      carryEdit: carryRecurringInvoiceEdit,
      draftCodec: recurringInvoiceDraftCodec,
    );
  }
}
