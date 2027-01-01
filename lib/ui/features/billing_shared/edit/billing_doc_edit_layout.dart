import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:logging/logging.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/billing/billing_contact.dart';
import 'package:admin/data/models/domain/billing/billing_doc_fields.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/credit.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/app/shortcut_hint_controller.dart';
import 'package:admin/domain/billing/service_dates.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/edit/create_form_documents.dart';
import 'package:admin/ui/core/edit/entity_custom_fields_section.dart';
import 'package:admin/ui/core/utils/find_chord.dart';
import 'package:admin/ui/core/utils/platform_modifier.dart';
import 'package:admin/ui/core/widgets/centered_form_column.dart';
import 'package:admin/ui/core/widgets/field_action_button.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/core/widgets/focus_owner_keeper.dart';
import 'package:admin/ui/core/widgets/form_save_scope.dart';
import 'package:admin/ui/core/widgets/pane_resize_handle.dart';
import 'package:admin/ui/core/widgets/in_date_field.dart';
import 'package:admin/ui/core/widgets/party_money_cell.dart';
import 'package:admin/ui/core/widgets/shortcut_hint_scope.dart';
import 'package:admin/ui/features/billing_shared/edit/default_line_tax_offer.dart';
import 'package:admin/ui/features/billing_shared/line_item_editor/past_prices_dialog.dart';
import 'package:admin/ui/features/billing_shared/edit/billing_service_dates_field.dart';
import 'package:admin/ui/features/billing_shared/billing_doc_type.dart';
import 'package:admin/ui/features/billing_shared/billing_edit_totals.dart';
import 'package:admin/ui/features/billing_shared/contacts/billing_doc_contacts_section.dart';
import 'package:admin/ui/features/billing_shared/detail/billing_doc_standing.dart';
import 'package:admin/ui/features/billing_shared/edit/billing_doc_client_picker.dart';
import 'package:admin/ui/features/billing_shared/edit/billing_doc_date_order.dart';
import 'package:admin/ui/features/billing_shared/edit/billing_doc_deposit_field.dart';
import 'package:admin/ui/features/billing_shared/edit/billing_doc_edit_desktop_shell.dart';
import 'package:admin/ui/features/billing_shared/edit/billing_doc_edit_fab.dart';
import 'package:admin/ui/features/billing_shared/edit/billing_doc_edit_find.dart';
import 'package:admin/ui/features/billing_shared/edit/billing_doc_edit_items_body.dart';
import 'package:admin/ui/features/billing_shared/edit/billing_doc_edit_tab_strip.dart';
import 'package:admin/ui/features/billing_shared/edit/billing_doc_items_summary_card.dart';
import 'package:admin/ui/features/billing_shared/edit/billing_doc_location_field.dart';
import 'package:admin/ui/features/billing_shared/edit/billing_doc_party_notes.dart';
import 'package:admin/ui/features/billing_shared/edit/billing_doc_project_field.dart';
import 'package:admin/ui/features/billing_shared/edit/billing_doc_payment_terms_button.dart';
import 'package:admin/ui/features/billing_shared/edit/billing_doc_settings_tab.dart';
import 'package:admin/ui/features/billing_shared/edit/billing_doc_vendor_picker.dart';
import 'package:admin/ui/features/billing_shared/edit/billing_edit_field_decoration.dart';
import 'package:admin/ui/features/billing_shared/edit/billing_tax_surcharge_section.dart';
import 'package:admin/ui/features/billing_shared/edit/e_invoice_fields_tab.dart';
import 'package:admin/ui/features/billing_shared/edit/e_invoice_tab_gate.dart';
import 'package:admin/ui/features/billing_shared/edit/field_with_side_control.dart';
import 'package:admin/ui/features/billing_shared/edit/open_line_item_request.dart';
import 'package:admin/ui/features/billing_shared/edit/save_default_helper.dart';
import 'package:admin/ui/features/billing_shared/items/billing_doc_items_tabs.dart';
import 'package:admin/ui/features/billing_shared/line_item_editor/edit_line_item_flow.dart';
import 'package:admin/ui/features/billing_shared/line_item_find.dart';
import 'package:admin/ui/features/billing_shared/line_item_editor/line_item_column_config.dart';
import 'package:admin/ui/features/billing_shared/line_item_editor/line_item_editor.dart';
import 'package:admin/ui/features/billing_shared/line_item_editor/line_item_table_desktop.dart';
import 'package:admin/ui/features/billing_shared/line_item_picker/line_item_picker_invoke.dart';
import 'package:admin/ui/features/settings/views/basic/workflow_settings/workflow_settings_quotes_body.dart';
import 'package:admin/ui/features/billing_shared/markdown_notes_section.dart';
import 'package:admin/ui/features/billing_shared/pdf/billing_doc_draft_preview.dart';
import 'package:admin/ui/features/billing_shared/pdf/billing_doc_pdf_view.dart';
import 'package:admin/ui/features/billing_shared/pdf/pdf_render_cache.dart';
import 'package:admin/ui/features/billing_shared/seed_billing_create_defaults.dart';
import 'package:admin/ui/features/billing_shared/view_models/billing_doc_edit_view_model.dart';
import 'package:admin/ui/features/dashboard/widgets/card_shell.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/ui/features/tasks/widgets/create_task_from_line_item_sheet.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/utils/notes_html.dart';
import 'package:admin/ui/features/billing_shared/detail/signed_document_pill.dart';
import 'package:admin/ui/core/widgets/toast_host.dart';

final _log = Logger('BillingDocEditLayout');

/// Enter in a single-line field saves the document (§ Forms — Enter to
/// save), through the `FormSaveScope` the edit scaffold wraps the form in.
/// Read in `build`, which is where the dependency on the scope belongs; the
/// line-item editor keeps its own Enter handling and does not use this.
ValueChanged<String> _saveOnEnter(BuildContext context) {
  final scope = FormSaveScope.maybeOf(context);
  return (_) => scope?.trySubmit();
}

/// What one document adds to [BillingDocEditLayout] that the layout cannot
/// build itself. Every entry is a builder or a getter, called while the
/// layout builds, so it reads the view model's CURRENT draft — a value
/// captured when the document's wrapper was built would go stale on the
/// first keystroke (the wrapper is not rebuilt; only the layout listens).
class BillingDocEditSlots {
  const BillingDocEditSlots({
    required this.pdfFetcher,
    this.deliveryNoteAvailable,
    this.eInvoiceTab,
    this.autoBillEnabled,
    this.onAutoBillEnabledChanged,
    this.scheduleFields,
    this.scheduleTab,
    this.autoBillMode,
  });

  /// The draft's `live_preview` fetcher — the PDF tab, the desktop pane and
  /// the header's preview button share it, so the three cannot disagree
  /// about the design or the variant they render.
  final BillingDocPdfFetcher Function(BuildContext context) pdfFetcher;

  /// Whether the delivery-note variant can render yet (the invoice's needs a
  /// saved id). Null leaves `BillingDocPdfView`'s default.
  final bool Function()? deliveryNoteAvailable;

  /// The E-Invoice tab's body, for a document that files e-invoices. Shown —
  /// as a narrow tab and a desktop notes sub-tab — only once the company's
  /// settings say it files them (`resolveEInvoiceTabVisible`).
  final WidgetBuilder? eInvoiceTab;

  /// The Settings tab's auto-bill toggle (the invoice). Both or neither.
  final bool Function()? autoBillEnabled;
  final ValueChanged<bool>? onAutoBillEnabledChanged;

  /// The recurring invoice's schedule: fields in the desktop dates card, in
  /// the dates' place and stacked like them, and a narrow tab after Items.
  final List<Widget> Function(BuildContext context)? scheduleFields;
  final WidgetBuilder? scheduleTab;

  /// The recurring invoice's auto-bill mode picker, under Discount in the
  /// desktop number card and after it on the narrow Details
  /// tab.
  final WidgetBuilder? autoBillMode;
}

/// The edit body of every billing document — invoice, quote, credit,
/// purchase order and recurring invoice.
///
/// These were five layouts of 1,200–1,450 lines each, 76–92% identical, and
/// fixes kept reaching four of the five: the credit rendered custom fields 1
/// and 3 twice, the recurring invoice lacked the notes focus guard, the
/// purchase order's narrow Items tab dropped an edit typed just before Save.
/// Now the differences are named once — on [BillingDocType] (the spec) and in
/// [BillingDocEditSlots] (what only the document can build) — and everything
/// else is written here once. `billing_doc_edit_layout_characterization_test`
/// pins what each document renders at phone, tablet and desktop widths.
///
/// Narrow (< 1024): the tab strip — Details, Items, [Schedule], Contacts,
/// Notes, Settings, then PDF while [showPdfTab] and E-Invoice while the
/// company files them — over sticky totals, which a phone draws as one line
/// that opens on a tap. A saved document opens on Items, a new one on
/// Details. Wide: the card shell. Both use the one [widget.vm].
class BillingDocEditLayout<T extends BillingDocFields> extends StatefulWidget {
  const BillingDocEditLayout({
    super.key,
    required this.type,
    required this.vm,
    required this.slots,
    this.showPdfTab = true,
    this.openLineItem,
  });

  final BillingDocType type;
  final BillingDocEditViewModel<T> vm;
  final BillingDocEditSlots slots;

  /// Whether the narrow strip carries a `PDF` tab.
  ///
  /// False below `Breakpoints.wide`, where the strip is over its width budget
  /// and the PDF moves to the header's preview button
  /// (invoiceninja/app#140). The **screen** computes this once and threads
  /// it here: the AppBar is built outside the body, so no `LayoutBuilder` in
  /// this file could inform it, and reading the width in both places yields a
  /// band showing both chromes or neither. Ignored by the >= 1024 desktop
  /// layout, which has no tab strip at all.
  final bool showPdfTab;

  /// A line tapped on the record screen: open on the narrow Items tab with
  /// that line's editor already up. Acted on once, at mount.
  final OpenLineItemRequest? openLineItem;

  @override
  State<BillingDocEditLayout<T>> createState() =>
      _BillingDocEditLayoutState<T>();
}

/// The narrow strip's tabs, in order, so every arm of the `switch` in
/// [_BillingDocEditLayoutState._tabFor] is reachable and the compiler checks
/// the map is total.
enum _Tab {
  details,
  items,
  schedule,
  contacts,
  notes,
  settings,
  documents,
  pdf,
  eInvoice,
}

class _BillingDocEditLayoutState<T extends BillingDocFields>
    extends State<BillingDocEditLayout<T>> {
  /// Hidden until the settings cascade answers — see
  /// [resolveEInvoiceTabVisible].
  bool _showEInvoice = false;

  /// Whether this company's server models optional quote lines — resolved
  /// once on open ([_resolveOptionalLinesGate]); false until then, and on
  /// every document type but a quote.
  bool _serverOptionalLines = false;

  bool get _offersOptionalLines =>
      _type.offersOptionalLines && _serverOptionalLines;

  /// Open the narrow strip on Items — for [BillingDocEditLayout.openLineItem],
  /// and only on the strip's first mount: cleared once the line's editor is
  /// up, so a strip mounted later (a desktop window narrowed past 1024)
  /// opens as usual.
  late bool _openOnItems = widget.openLineItem != null;

  /// Marks [BillingDocEditLayout.openLineItem] as done, in the view model's
  /// `formUiState`.
  static const _kOpenedLineKey = 'billing_doc_edit.opened_line';

  BillingDocType get _type => widget.type;
  BillingDocEditViewModel<T> get _vm => widget.vm;

  /// Find in line items (`docs/find-in-line-items.md` § The editor tints the
  /// matching lines): ⌘F / Ctrl+F opens the bar, the matching lines are
  /// tinted. One line, one hit — see [LineItemFindController.oneHitPerLine].
  final LineItemFindController _find = LineItemFindController(
    oneHitPerLine: true,
  );

  /// The editor's resting focus owner, below the find chord's `Shortcuts`
  /// (and the edit scaffold's ⌘S above them). An edit screen opens with focus
  /// on the route's scope or the pane's root — both *above* every `Shortcuts`
  /// here — so without it ⌘F did nothing until the user clicked into a field
  /// (`docs/keyboard.md` § The whole keyboard layer hangs off one focus node).
  final FocusNode _bodyFocus = FocusNode(debugLabel: 'billing-doc-edit');

  /// Built once — see [findChordShortcuts].
  late final Map<ShortcutActivator, Intent> _findShortcuts =
      findChordShortcuts();
  late final Map<Type, Action<Intent>> _findActions = <Type, Action<Intent>>{
    FindChordIntent: FindChordAction(onFind: _openFind),
  };

  /// Moves the narrow strip to Items when find opens; a no-op on the wide
  /// layout, which has no strip.
  final BillingDocEditTabSelector _tabSelector = BillingDocEditTabSelector();

  /// ⌘F: the line items are on the narrow Items tab, so go there, then open
  /// the bar.
  void _openFind() {
    _showItemsTab();
    _find.open();
  }

  void _showItemsTab() {
    final items = _tabKeys.indexOf(_Tab.items);
    if (items >= 0) _tabSelector.show(items);
  }

  @override
  void didUpdateWidget(covariant BillingDocEditLayout<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.vm, widget.vm)) return;
    oldWidget.vm.removeListener(_followRappenRounding);
    widget.vm.addListener(_followRappenRounding);
    _rappenClientId = null;
    _followRappenRounding();
  }

  @override
  void dispose() {
    _vm.removeListener(_followRappenRounding);
    _find.dispose();
    _bodyFocus.dispose();
    super.dispose();
  }

  /// The Documents tab: on a document that was never saved, files picked
  /// there upload on Save; on a saved one, its own documents, acted on at
  /// once as on its record screen (invoiceninja/app#205,
  /// docs/attaching-documents.md).
  bool get _showDocuments => _vm.showsDocuments;

  /// The narrow strip's tabs, in order — the only place a tab's presence is
  /// decided. [BillingDocEditTabStrip] sizes its own controller from the
  /// list [_buildMobile] hands it, and [_tabFor] maps each key to its label
  /// AND its body in one `switch`, so no second count and no parallel
  /// `tabs:` / `children:` list can fall out of step.
  List<_Tab> get _tabKeys => [
    _Tab.details,
    // Second: items and prices are what people most often come to change.
    _Tab.items,
    if (widget.slots.scheduleTab != null) _Tab.schedule,
    _Tab.contacts,
    _Tab.notes,
    // Settings (project / vendor / user / exchange-rate / auto-bill) was
    // desktop-only; mobile gets it as its own tab so those fields are
    // reachable on a phone.
    _Tab.settings,
    // A new document's files, uploaded on Save; a saved one's own, acted on
    // at once (docs/attaching-documents.md).
    if (_showDocuments) _Tab.documents,
    if (widget.showPdfTab) _Tab.pdf,
    if (_showEInvoice) _Tab.eInvoice,
  ];

  @override
  void initState() {
    super.initState();
    if (widget.slots.eInvoiceTab != null) unawaited(_resolveEInvoiceGate());
    if (_type.offersOptionalLines) unawaited(_resolveOptionalLinesGate());
    _vm.addListener(_followRappenRounding);
    _followRappenRounding();
    // The record screen's "open this line" is one-shot: the view model a
    // stay-in-editor Save reloads into carries the mark, so the line's
    // editor doesn't open again — nor the strip jump to Items — on every
    // Save (docs/after-saving.md).
    final openLineItem = _vm.formUiState[_kOpenedLineKey] == true
        ? null
        : widget.openLineItem;
    if (openLineItem == null) _openOnItems = false;
    if (openLineItem != null) {
      _vm.formUiState[_kOpenedLineKey] = true;
      final items = _vm.draft.lineItems;
      final index = openLineItem.index;
      // Before the Items tabs mount, which read it once: open on the
      // Products / Tasks / Expenses tab that holds the line.
      if (_type.party == BillingDocParty.client &&
          index >= 0 &&
          index < items.length) {
        _vm.itemsTab = billingItemsTabFor(items[index]);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _openOnItems = false;
        if (mounted) unawaited(_editLineItem(index));
      });
    }
    if (_type.party == BillingDocParty.client) {
      // Best-effort async fetch of any existing task/expense line items'
      // source clientIds so the cross-client save validator catches drift
      // on legacy / API-imported documents. No-op when the draft has no
      // task/expense lines yet.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final services = context.read<Services>();
        _vm.hydrateSourceClientIds(
          services: services,
          companyId: _vm.companyId,
        );
      });
    }
  }

  /// The record screen's tap-to-edit: the same dialog a tap on the line's card
  /// opens, at every width — the desktop table edits inline, but a dialog on
  /// the one line asked for is what the tap promised.
  ///
  /// The config is the one the line's own editor uses (its Items tab's, or the
  /// vendor editor's), narrowed by the company as `LineItemEditor` narrows it.
  /// A blank line, or an index the draft no longer has, opens nothing.
  Future<void> _editLineItem(int index) async {
    final vm = _vm;
    // Awaited, not `peek`ed: `peek` is only ever a stream's first-frame seed.
    final company = await context
        .read<Services>()
        .company
        .watchCompany(vm.companyId)
        .first;
    if (!mounted) return;
    final items = vm.draft.lineItems;
    if (index < 0 || index >= items.length || items[index].isBlank) return;
    final config = _type.party == BillingDocParty.vendor
        ? LineItemColumnConfig.vendorDocument
        : billingLineItemColumnConfigFor(items[index]);
    await editLineItemAt(
      context,
      companyId: vm.companyId,
      items: items,
      index: index,
      config: config.forCompany(company),
      onChanged: vm.replaceLineItems,
      allowOptional: _offersOptionalLines,
      pastPrices: _type.party == BillingDocParty.client
          ? _pastPricesOf(context, vm)
          : null,
    );
  }

  /// Offer optional lines once the server is known to model them
  /// (`QuoteRepository.serverModelsOptionalLines`). Until it does, an optional
  /// line would count in the server's total and the PDF, and not in the app's.
  ///
  /// And only where the company opted in (`show_is_optional_in_quotes`,
  /// server default off) — on a server that has that setting, which sends it
  /// with every company's settings. A server from before it offers the
  /// toggle as it always did.
  Future<void> _resolveOptionalLinesGate() async {
    final bool supported;
    try {
      final services = context.read<Services>();
      final companyId = _vm.companyId;
      final modelled = await services.quotes.serverModelsOptionalLines(
        companyId: companyId,
      );
      var optedIn = true;
      if (modelled) {
        final company = await services.company.get(companyId);
        if (optionalQuoteItemsSettingSupported(
          company,
          serverVersion: services.serverVersion.value,
        )) {
          // The quote's client and group may override the company's choice.
          final clientId = _vm.draft.clientId;
          final resolved = await services.settings.resolved(
            companyId: companyId,
            clientId: clientId.isEmpty ? null : clientId,
          );
          optedIn = optionalQuoteItemsOptedIn(resolved);
        }
      }
      supported = modelled && optedIn;
    } catch (e, st) {
      // A probe, not a save: a failed read (the database closing under a
      // company switch) leaves the toggle off rather than crashing the zone.
      _log.fine('optional-lines probe failed', e, st);
      return;
    }
    if (!mounted || supported == _serverOptionalLines) return;
    setState(() => _serverOptionalLines = supported);
  }

  /// The client [BillingDocEditViewModel.rappenRounding] was last asked for;
  /// empty is the company's own (no client yet, or a vendor's document).
  String? _rappenClientId;

  void _followRappenRounding() {
    final vm = _vm;
    final clientId = _type.party == BillingDocParty.client
        ? vm.draft.clientId
        : '';
    if (clientId == _rappenClientId) return;
    _rappenClientId = clientId;
    unawaited(() async {
      final on = await resolveRappenRounding(
        context.read<Services>(),
        companyId: vm.companyId,
        clientId: clientId,
      );
      if (!mounted || !identical(vm, _vm)) return;
      if (clientId == _rappenClientId) vm.rappenRounding = on;
    }());
    if (!vm.isCreate) unawaited(_resolveEditCascade(vm, clientId));
  }

  /// The defaults "Use default" puts back on a saved document's terms and
  /// footer ([BillingDocEditViewModel.editCascade]).
  Future<void> _resolveEditCascade(
    BillingDocEditViewModel<T> vm,
    String clientId,
  ) async {
    // The previous client's defaults go at once, and for good if this fails.
    vm.setEditCascade(null);
    try {
      final settings = await context.read<Services>().settings.resolved(
        companyId: vm.companyId,
        clientId: clientId.isEmpty ? null : clientId,
      );
      if (!mounted || !identical(vm, _vm)) return;
      if (clientId == _rappenClientId) vm.setEditCascade(settings);
    } catch (e, st) {
      _log.fine('reading the default terms failed', e, st);
    }
  }

  /// Reveal the E-Invoice tab if this company files them. The strip resizes
  /// its own controller when the list grows.
  Future<void> _resolveEInvoiceGate() async {
    final visible = await resolveEInvoiceTabVisible(context, _vm.companyId);
    if (!mounted || visible == _showEInvoice) return;
    setState(() => _showEInvoice = visible);
  }

  @override
  Widget build(BuildContext context) {
    return LineItemFindScope(
      controller: _find,
      child: ShortcutHintScope(
        hints: [
          ShortcutHint(
            keys: [platformModifierLabel(), 'F'],
            labelKey: 'find_in_items',
          ),
        ],
        child: Shortcuts(
          shortcuts: _findShortcuts,
          child: Actions(
            actions: _findActions,
            // The keeper takes back only focus that went *up*: a field, a
            // dialog or a sheet keeps what it took. Gated on `TickerMode`, so
            // an editor left mounted behind another branch does not claim.
            child: FocusOwnerKeeper(
              node: _bodyFocus,
              enabled: TickerMode.valuesOf(context).enabled,
              child: Focus(
                focusNode: _bodyFocus,
                child: AnimatedBuilder(
                  animation: _vm,
                  builder: (context, _) {
                    return BillingDocEditFindRows(
                      find: _find,
                      vm: _vm,
                      party: _type.party,
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final wide = constraints.maxWidth >= 1024;
                          return wide
                              ? _buildDesktop(context)
                              : CenteredFormColumn(
                                  child: _buildMobile(context),
                                );
                        },
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// invoiceninja/app#88 — schedule the work a line item describes as a
  /// dated task, without leaving this (possibly dirty) document. Null when the
  /// document doesn't offer it, the company has Tasks off or the user can't
  /// create one, which hides the affordance in every row menu.
  ValueChanged<LineItem>? _createTaskHandler(BuildContext context) {
    if (!_type.supportsCreateTaskFromLineItem) return null;
    final vm = _vm;
    return createTaskFromLineItemHandler(
      context,
      companyId: vm.companyId,
      clientId: vm.draft.clientId,
      projectId: vm.draft.projectId,
      documentDate: vm.draft.date,
    );
  }

  void _openPicker(BuildContext context) {
    final vm = _vm;
    // Commit a cell / notes edit still inside its debounce first: the picker
    // rebuilds the line list from the draft, and opening it within 250 ms of
    // a keystroke (⌘N, the FAB) otherwise dropped that edit.
    vm.flushPendingEdits();
    // A vendor-side document has no client, so the picker collapses to the
    // Products tab (no Tasks / Expenses sourcing), and the client-cascade /
    // register-source callbacks are no-ops.
    final client = _type.party == BillingDocParty.client;
    openLineItemPicker(
      context,
      companyId: vm.companyId,
      clientId: client ? vm.draft.clientId : '',
      showTasksAndExpenses: client,
      invoiceInclusive: vm.draft.usesInclusiveTaxes,
      // Getters, read once the sheet closes: the draft can change while it
      // is open (a debounced edit landing, a client picked on another tab).
      readLineItems: () => vm.draft.lineItems,
      readProjectId: () => vm.draft.projectId,
      readClientId: () => client ? vm.draft.clientId : '',
      isCreate: vm.isCreate,
      replaceLineItems: vm.replaceLineItems,
      setProjectId: vm.setProjectId,
      setClientId: client ? vm.setClientId : (_) {},
      registerSourceClientIds: client
          ? (tasks, expenses) =>
                vm.registerSourceClientIds(tasks: tasks, expenses: expenses)
          : (_, _) {},
      readEInvoice: _type.hasServiceDates
          ? () => vm.eInvoiceOf(vm.draft)
          : null,
      setEInvoice: vm.replaceEInvoice,
      showStockQuantity: _type.showsProductStock,
      linksExpenses: _type.linksExpenses,
      vendorId: client ? '' : vm.draft.vendorId,
      vendorDoc: !client,
      allowOptional: _offersOptionalLines,
      productsAsTasks: client && vm.itemsTab == kBillingItemsTasksTab,
    );
  }

  /// Label + body for one tab, in a single `switch` so a key can never carry
  /// one and not the other.
  BillingDocEditTab _tabFor(BuildContext context, _Tab key) => switch (key) {
    _Tab.details => BillingDocEditTab(
      label: context.tr('details'),
      body: _DetailsTab<T>(
        type: _type,
        vm: _vm,
        slots: widget.slots,
        eInvoicing: _showEInvoice,
        onOpenItems: _showItemsTab,
        onPickItems: () => _openPicker(context),
      ),
    ),
    _Tab.schedule => BillingDocEditTab(
      label: context.tr('schedule'),
      body: widget.slots.scheduleTab!(context),
    ),
    _Tab.contacts => BillingDocEditTab(
      label: context.tr('contacts'),
      body: _ContactsTab<T>(type: _type, vm: _vm),
    ),
    _Tab.items => BillingDocEditTab(
      label: context.tr('items'),
      // The draft's own lines, live — a blank row the editor keeps open
      // for typing is not a line.
      count: _vm.draft.lineItems.where((l) => !l.isBlank).length,
      body: _ItemsTab<T>(
        type: _type,
        vm: _vm,
        onPickItems: () => _openPicker(context),
        onCreateTask: _createTaskHandler(context),
        allowOptionalLines: _offersOptionalLines,
      ),
    ),
    _Tab.notes => BillingDocEditTab(
      label: context.tr('notes'),
      body: _NotesTab<T>(type: _type, vm: _vm),
    ),
    _Tab.settings => BillingDocEditTab(
      label: context.tr('settings'),
      body: _SettingsTab<T>(type: _type, vm: _vm, slots: widget.slots),
    ),
    _Tab.documents => BillingDocEditTab(
      label: context.tr('documents'),
      body: SingleChildScrollView(
        padding: EdgeInsets.all(InSpacing.lg(context)),
        child: FormDocumentsPanel(vm: _vm),
      ),
    ),
    _Tab.pdf => BillingDocEditTab(
      label: context.tr('pdf'),
      body: _PdfTab<T>(type: _type, vm: _vm, slots: widget.slots),
    ),
    _Tab.eInvoice => BillingDocEditTab(
      label: context.tr('e_invoice'),
      // Its own tab here, so its fields go in the shared card; on the wide
      // layout the same body is a sub-tab of the notes card, bare.
      body: EInvoiceTabInCard(child: widget.slots.eInvoiceTab!(context)),
    ),
  };

  /// The narrow strip's tab, by name, kept in the view model's
  /// `formUiState` so a stay-in-editor Save — which reloads the form — opens
  /// on the tab the user was on (docs/after-saving.md). By name, not index:
  /// the Documents tab goes once the record exists. A tab not there yet (the
  /// E-Invoice gate resolves a frame or two later) opens on Details.
  static const _kStripTabKey = 'billing_doc_edit.tab';

  /// The remembered tab; on a form that has none yet, Items for a saved
  /// document and Details for a new one, where its client is picked. That
  /// first choice is remembered too: a stay-in-editor Save of a new document
  /// left on Details reloads it as a saved one, and must not move the strip.
  int _openingTabIndex() {
    final name = _vm.formUiState[_kStripTabKey] ??=
        (_vm.isCreate ? _Tab.details : _Tab.items).name;
    final index = _tabKeys.indexWhere((key) => key.name == name);
    return index < 0 ? 0 : index;
  }

  void _rememberTab(int index) {
    final keys = _tabKeys;
    if (index < keys.length) _vm.formUiState[_kStripTabKey] = keys[index].name;
    // The bar sits on the Items tab, so leaving it closes the find, as
    // leaving the record's Overview does.
    if (index >= keys.length || keys[index] != _Tab.items) _find.close();
  }

  Widget _buildMobile(BuildContext context) {
    final tokens = context.inTheme;
    // The transparency Material here covers the sticky totals; the strip
    // brings its own for the tab bodies.
    return Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: BillingDocEditTabStrip(
              excludeInactiveFocus: _type.excludesInactiveTabFocus,
              selector: _tabSelector,
              // A find still open — the window narrowed past 1024 with the
              // bar up — opens on Items, where the bar now is.
              initialIndex: _openOnItems || _find.isOpen
                  ? _tabKeys.indexOf(_Tab.items)
                  : _openingTabIndex(),
              onIndexChanged: _rememberTab,
              tabs: [for (final key in _tabKeys) _tabFor(context, key)],
            ),
          ),
          Divider(height: 1, color: tokens.border),
          // A bottom bar: published so a toast, the phone's timer dock
          // arithmetic and the wide shell's floating timer pill clear it.
          ToastBottomInset(
            controller: context.read<Services?>()?.toasts,
            // Above the gesture line, and Android's three buttons, which used
            // to cover it. None of it is left with the timer dock below.
            paysBottomPadding: true,
            child: Breakpoints.isPhone(context)
                ? _PhoneTotals<T>(type: _type, vm: _vm)
                : SafeArea(
                    top: false,
                    child: Padding(
                      padding: EdgeInsets.all(InSpacing.md(context)),
                      child: _Totals<T>(type: _type, vm: _vm, dense: true),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktop(BuildContext context) {
    final shell = BillingDocEditDesktopShell(
      details: _DetailsPanelDesktop<T>(
        type: _type,
        vm: _vm,
        slots: widget.slots,
        eInvoicing: _showEInvoice,
      ),
      // The picker's way in sits under the table it fills, as a button,
      // not as a floating "+" over the page: anchored to the window, that
      // covered the totals and, on a short document, an empty card.
      itemsSection: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _ItemsEditor<T>(
            type: _type,
            vm: _vm,
            onPickItems: () => _openPicker(context),
            onCreateTask: _createTaskHandler(context),
            allowOptionalLines: _offersOptionalLines,
          ),
          DefaultLineTaxOffer<T>(type: _type, vm: _vm),
          const SizedBox(height: InSpacing.sm),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: BillingDocAddItemsButton(
              onPressed: () => _openPicker(context),
            ),
          ),
        ],
      ),
      notesTabsCard: _NotesTabsCardDesktop<T>(
        type: _type,
        vm: _vm,
        slots: widget.slots,
        showEInvoice: _showEInvoice,
        showDocuments: _showDocuments,
      ),
      // One card: the breakdown, the document taxes / inclusive switch /
      // surcharges set inside it, then the total and — while it is open —
      // the balance due, which leads.
      totalsCard: FormSection(
        title: null,
        spacing: 0,
        children: [
          _Totals<T>(
            type: _type,
            vm: _vm,
            bordered: false,
            padded: false,
            editor: _TaxSurchargeSection<T>(vm: _vm, framed: false),
          ),
        ],
      ),
      pdfPane: _PdfPaneDesktop<T>(type: _type, vm: _vm, slots: widget.slots),
      findBar: LineItemFindBarSlot(controller: _find),
      stickyTotals: _Totals<T>(type: _type, vm: _vm, dense: true, slim: true),
    );
    // Shortcut wrapping covers the whole shell so Cmd/Ctrl-N fires no
    // matter which section is focused on desktop.
    return BillingDocEditPickerShortcuts(
      onPickItems: () => _openPicker(context),
      child: shell,
    );
  }
}

// ── Shared pieces ────────────────────────────────────────────────────

/// The partial-payment (deposit) field's setters, when the document has one
/// — `BillingDocPartialSetters` is mixed into the invoice, quote and credit
/// view models only.
BillingDocPartialSetters<BillingDocPartialFields>? _partialSetters(
  BillingDocEditViewModel<BillingDocFields> vm,
) => vm is BillingDocPartialSetters<BillingDocPartialFields> ? vm : null;

/// The draft's partial amount / due date — zero / null where there is none.
Decimal _partialOf(BillingDocType type, BillingDocFields draft) =>
    type.hasPartial && draft is BillingDocPartialFields
    ? draft.partial
    : Decimal.zero;

Date? _partialDueDateOf(BillingDocFields draft) =>
    draft is BillingDocPartialFields ? draft.partialDueDate : null;

/// The draft's party id — the client, or a purchase order's vendor.
String _partyIdOf(BillingDocType type, BillingDocFields draft) =>
    type.party == BillingDocParty.client ? draft.clientId : draft.vendorId;

/// A date field's `onChanged`, as a `Date` (date-only) rather than a
/// `DateTime`.
ValueChanged<DateTime?> _onDate(ValueChanged<Date?> set) =>
    (d) => set(d == null ? null : Date(d.year, d.month, d.day));

String _decimalText(Decimal value) =>
    value == Decimal.zero ? '' : value.toString();

/// What has been settled against [draft] — an invoice's paid to date, a
/// credit's applied amount — where the document has a balance figure at all
/// ([BillingDocType.balanceLabelKey]); null otherwise.
Decimal? _paidToDateOf(BillingDocType type, BillingDocFields draft) {
  if (type.balanceLabelKey == null) return null;
  return switch (draft) {
    final Invoice i => i.paidToDate,
    final Credit c => c.paidToDate,
    _ => null,
  };
}

/// Whether [draft]'s live [balance] (the total being edited less what has
/// been settled) is open, by `billingDocLeadsWithBalance`: not zero, and not
/// a draft, a cancelled or a reversed invoice, nor a draft credit.
bool _balanceIsOpen(BillingDocFields draft, Decimal balance) => switch (draft) {
  final Invoice i => billingDocLeadsWithBalance(i.copyWith(balance: balance)),
  final Credit c => billingDocLeadsWithBalance(c.copyWith(balance: balance)),
  _ => false,
};

/// The totals in one of their dresses: the narrow sticky bar ([dense]), the
/// desktop breakdown card ([bordered] false) and the slim bar ([dense] +
/// [slim]) of the desktop and, closed, of a phone ([_PhoneTotals]).
///
/// Each shows what has been settled (while not zero) and the balance due
/// while the document is open — the live total less what has been settled,
/// since the server recomputes the stored balance on save.
class _Totals<T extends BillingDocFields> extends StatelessWidget {
  const _Totals({
    required this.type,
    required this.vm,
    this.dense = false,
    this.slim = false,
    this.bordered = true,
    this.padded = true,
    this.editor,
  });

  final BillingDocType type;
  final BillingDocEditViewModel<T> vm;
  final bool dense;
  final bool slim;
  final bool bordered;
  final bool padded;
  final Widget? editor;

  @override
  Widget build(BuildContext context) {
    final d = vm.draft;
    final client = type.party == BillingDocParty.client;
    final paidToDate = _paidToDateOf(type, d);
    return BillingEditTotals(
      totalsAt: vm.totalsAt,
      clientId: client ? d.clientId : null,
      vendorId: client ? null : d.vendorId,
      discount: d.discount,
      discountIsAmount: d.isAmountDiscount,
      surchargeAmounts: [
        d.customSurcharge1,
        d.customSurcharge2,
        d.customSurcharge3,
        d.customSurcharge4,
      ],
      lineItems: client && type != BillingDocType.credit
          ? d.lineItems
          : const [],
      partial: type.hasPartial ? _partialOf(type, d) : null,
      paidToDate: paidToDate,
      balanceIsOpen: paidToDate == null
          ? null
          : (balance) => _balanceIsOpen(d, balance),
      balanceLabelKey: type.balanceLabelKey ?? 'balance',
      paidToDateLabelKey: type.settledLabelKey ?? 'paid_to_date',
      editor: editor,
      padded: padded,
      dense: dense,
      slim: slim,
      bordered: bordered,
    );
  }
}

/// A phone's totals: one line, the total and the balance beside it when it
/// differs, that opens the full breakdown on a tap and closes it on the next.
///
/// Every discount, surcharge and tax is a line of the breakdown, so pinned
/// open it took a seventh of the screen from the form, and more with the
/// keyboard up. The bar grows upwards, so its last line and the arrow stay
/// under the thumb that opened it.
class _PhoneTotals<T extends BillingDocFields> extends StatefulWidget {
  const _PhoneTotals({required this.type, required this.vm});

  final BillingDocType type;
  final BillingDocEditViewModel<T> vm;

  @override
  State<_PhoneTotals<T>> createState() => _PhoneTotalsState<T>();
}

class _PhoneTotalsState<T extends BillingDocFields>
    extends State<_PhoneTotals<T>> {
  /// In the view model's `formUiState`, so a stay-in-editor Save keeps it.
  static const _kOpenKey = 'billing_doc_edit.totals_open';

  bool get _open => widget.vm.formUiState[_kOpenKey] == true;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Material(
      color: tokens.surfaceAlt,
      child: SafeArea(
        top: false,
        child: MergeSemantics(
          child: Semantics(
            button: true,
            expanded: _open,
            child: InkWell(
              onTap: () =>
                  setState(() => widget.vm.formUiState[_kOpenKey] = !_open),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: InSizes.touchTarget),
                child: Row(
                  crossAxisAlignment: _open
                      ? CrossAxisAlignment.end
                      : CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: _Totals<T>(
                        type: widget.type,
                        vm: widget.vm,
                        dense: true,
                        slim: !_open,
                        bordered: false,
                      ),
                    ),
                    Padding(
                      padding: EdgeInsetsDirectional.only(
                        end: InSpacing.md(context),
                        bottom: _open ? InSpacing.sm : 0,
                      ),
                      child: Icon(
                        _open
                            ? Icons.keyboard_arrow_down
                            : Icons.keyboard_arrow_up,
                        size: 20,
                        color: tokens.ink2,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The custom-field inputs. The desktop details panel splits the four slots
/// into two columns (1, 3 | 2, 4); the narrow Details tab renders all four in
/// one titled card.
Widget _customFields(
  BuildContext context,
  BillingDocEditViewModel<BillingDocFields> vm, {
  List<int>? slots,
}) {
  final services = context.read<Services>();
  final d = vm.draft;
  return EntityCustomFieldsSection(
    keyPrefix: 'invoice',
    companyId: vm.companyId,
    formatter: services.formatterIfReady(vm.companyId),
    values: [d.customValue1, d.customValue2, d.customValue3, d.customValue4],
    onChanged: [
      vm.setCustomValue1,
      vm.setCustomValue2,
      vm.setCustomValue3,
      vm.setCustomValue4,
    ],
    wrapInCard: slots == null,
    slots: slots ?? const [1, 2, 3, 4],
    cardTitle: slots == null ? context.tr('custom_fields') : null,
  );
}

// ── Desktop multi-column cards ───────────────────────────────────────

/// The wide layout's details: three cards across the top, as 5.1.30 had them
/// (docs/form-fields.md § A billing document's details are three cards
/// across the top) —
///
/// 1. the party: the client or vendor picker and the contacts it sends to;
/// 2. the dates: document date and due date (with the invoice's
///    payment-terms presets), or the recurring invoice's schedule in their
///    place, then the partial and — once one is set — its due date, then
///    custom fields 1, 3;
/// 3. the number: number, PO number (not on a purchase order, whose number
///    IS its PO number), discount with its % / amount switch, the recurring
///    invoice's auto-bill mode, then custom fields 2, 4.
///
/// Every field is one 44 px box under a label above it, the same height in
/// every card, so the n-th fields of the three cards share a top. The cards
/// share a top and keep their own heights, as in 5.1.30: the dates and
/// number cards end after their last field rather than stretching to the
/// party card's contact list ("make each of the 3 panels shorter as
/// before", 2026-11-17). Below the 1024 px body that builds this panel the
/// editor is the tabbed layout, whose Details tab stacks the same fields.
/// Whether the Details card has the date of service (docs/date-of-service.md):
/// for a company it is offered to, or a document that already has one. Once
/// there it stays, so clearing it never takes away the field being edited.
mixin _ServiceDatesLatch<W extends StatefulWidget> on State<W> {
  bool _serviceDates = false;

  bool _showsServiceDates<T extends BillingDocFields>(
    BillingDocType type,
    BillingDocEditViewModel<T> vm,
    Formatter? formatter, {
    required bool eInvoicing,
  }) {
    if (!type.hasServiceDates) return false;
    return _serviceDates =
        _serviceDates ||
        offersServiceDates(
          eInvoicing: eInvoicing,
          countryId: formatter?.settings.countryId ?? '',
        ) ||
        !readServiceDates(vm.eInvoiceOf(vm.draft)).isEmpty;
  }
}

class _DetailsPanelDesktop<T extends BillingDocFields> extends StatefulWidget {
  const _DetailsPanelDesktop({
    required this.type,
    required this.vm,
    required this.slots,
    required this.eInvoicing,
  });
  final BillingDocType type;
  final BillingDocEditViewModel<T> vm;
  final BillingDocEditSlots slots;

  /// Whether the company files e-invoices ([_ServiceDatesLatch]).
  final bool eInvoicing;

  @override
  State<_DetailsPanelDesktop<T>> createState() =>
      _DetailsPanelDesktopState<T>();
}

class _DetailsPanelDesktopState<T extends BillingDocFields>
    extends State<_DetailsPanelDesktop<T>>
    with _ServiceDatesLatch<_DetailsPanelDesktop<T>> {
  late final TextEditingController _number = TextEditingController(
    text: widget.vm.draft.number,
  );
  late final TextEditingController _poNumber = TextEditingController(
    text: widget.vm.draft.poNumber,
  );
  late final TextEditingController _partial = TextEditingController(
    text: _decimalText(_partialOf(widget.type, widget.vm.draft)),
  );
  late final TextEditingController _discount = TextEditingController(
    text: _decimalText(widget.vm.draft.discount),
  );

  @override
  void dispose() {
    _number.dispose();
    _poNumber.dispose();
    _partial.dispose();
    _discount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vm = widget.vm;
    final type = widget.type;
    final client = type.party == BillingDocParty.client;
    final party = _card(const ValueKey('billing-details-party'), [
      if (client) ...[
        BillingDocClientPicker(vm: vm, companyId: vm.companyId),
        BillingDocLocationField<T>(vm: vm, gap: InSpacing.md(context)),
        BillingDocProjectField<T>(vm: vm, gap: InSpacing.md(context)),
      ] else
        BillingDocVendorPicker(vm: vm, companyId: vm.companyId),
      // The client's (vendor's) own notes, under its name — #201.
      BillingDocPartyNotes(
        party: type.party,
        companyId: vm.companyId,
        partyId: _partyIdOf(type, vm.draft),
        gap: InSpacing.md(context),
      ),
      SizedBox(height: InSpacing.md(context)),
      _PartyContacts<T>(type: type, vm: vm, dense: true),
    ]);
    final dates = _card(
      const ValueKey('billing-details-dates'),
      _spaced(context, _dateFields(context), customSlots: const [1, 3]),
    );
    final number = _card(
      const ValueKey('billing-details-number'),
      _spaced(context, _numberFields(context), customSlots: const [2, 4]),
    );
    // Always three across: this panel is built only from a 1024 px body
    // (below it the editor is the tabbed layout), so each card has at least
    // ~320 px — room for the discount and its switch side by side.
    final gap = SizedBox(width: InSpacing.lg(context));
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: party),
        gap,
        Expanded(child: dates),
        gap,
        Expanded(child: number),
      ],
    );
  }

  /// One of the three cards; `FormSection`'s own bottom padding is the gap
  /// under the row.
  Widget _card(Key key, List<Widget> children) => FormSection(
    key: key,
    title: null,
    spacing: 0,
    children: [
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    ],
  );

  /// [fields] one under another, the same gap after each, then the card's
  /// half of the custom fields.
  List<Widget> _spaced(
    BuildContext context,
    List<Widget> fields, {
    required List<int> customSlots,
  }) => [
    for (final field in fields) ...[
      field,
      SizedBox(height: InSpacing.md(context)),
    ],
    _customFields(context, widget.vm, slots: customSlots),
  ];

  /// The dates card: date and due date (or the schedule), the partial and its
  /// due date.
  List<Widget> _dateFields(BuildContext context) {
    final vm = widget.vm;
    final type = widget.type;
    final fmt = context.read<Services>().formatterIfReady(vm.companyId);
    final partialVm = type.hasPartial ? _partialSetters(vm) : null;
    final scheduleFields = widget.slots.scheduleFields;
    final dateErrors = _dateOrderErrorText(context, type, vm);
    return [
      if (type.dateLabelKey != null) ...[
        InDateField(
          value: vm.draft.date?.toDateTime(),
          formatter: fmt,
          onChanged: _onDate(vm.setDate),
          labelText: context.tr(type.dateLabelKey!),
        ),
        _withPaymentTerms(
          context,
          type,
          vm,
          fmt,
          InDateField(
            value: vm.draft.dueDate?.toDateTime(),
            formatter: fmt,
            onChanged: _onDate(vm.setDueDate),
            labelText: context.tr(type.dueDateLabelKey ?? 'due_date'),
            clearable: true,
            errorText: dateErrors['due_date'],
            helperText: _dueDaysHint(context, type, vm),
          ),
        ),
      ],
      ...?scheduleFields?.call(context),
      if (partialVm != null)
        BillingDocDepositField(
          vm: partialVm,
          controller: _partial,
          decoration: billingFieldDecoration(
            context,
            label: context.tr('partial'),
            errorText: vm.fieldErrorFor('partial'),
          ),
          onSubmitted: _saveOnEnter(context),
        ),
      // Its due date only once a partial is set — under the partial, so
      // typing the first digit never moves the field being typed in.
      if (partialVm != null && _partialOf(type, vm.draft) > Decimal.zero)
        InDateField(
          value: _partialDueDateOf(vm.draft)?.toDateTime(),
          formatter: fmt,
          onChanged: _onDate(partialVm.setPartialDueDate),
          labelText: context.tr('partial_due_date'),
          clearable: true,
          errorText: dateErrors['partial_due_date'],
          helperText: _dueDaysHint(context, type, vm, partial: true),
        ),
      // The date of service, last in the card: the three cards line up row
      // by row (date | number, due date | PO number, partial | discount), so
      // a row added above the partial would break the alignment (#224).
      if (_showsServiceDates(type, vm, fmt, eInvoicing: widget.eInvoicing))
        BillingServiceDatesField<T>(vm: vm, formatter: fmt),
    ];
  }

  /// The number card: number, PO number, discount, auto-bill.
  List<Widget> _numberFields(BuildContext context) {
    final vm = widget.vm;
    final type = widget.type;
    return [
      LabeledField(
        label: context.tr(type.desktopNumberLabelKey),
        child: TextField(
          controller: _number,
          decoration: billingFieldDecoration(
            context,
            label: context.tr(type.desktopNumberLabelKey),
            hint: vm.isCreate ? context.tr('auto_generated') : null,
            errorText: vm.fieldErrorFor('number'),
          ),
          onChanged: vm.setNumber,
          autocorrect: false,
          textInputAction: TextInputAction.done,
          onSubmitted: _saveOnEnter(context),
        ),
      ),
      if (type.hasPoNumberField)
        LabeledField(
          label: context.tr('po_number'),
          child: TextField(
            controller: _poNumber,
            decoration: billingFieldDecoration(
              context,
              label: context.tr('po_number'),
              errorText: vm.fieldErrorFor('po_number'),
            ),
            onChanged: vm.setPoNumber,
            autocorrect: false,
            textInputAction: TextInputAction.done,
            onSubmitted: _saveOnEnter(context),
          ),
        ),
      _DiscountRow<T>(type: type, vm: vm, controller: _discount),
      ?widget.slots.autoBillMode?.call(context),
    ];
  }
}

/// [dueDate] with the payment-terms presets under it, end-aligned like every
/// field action (docs/template-variables.md) — on a document that offers
/// them ([BillingDocType.offersPaymentTermPresets]); [dueDate] alone
/// otherwise.
Widget _withPaymentTerms(
  BuildContext context,
  BillingDocType type,
  BillingDocEditViewModel<BillingDocFields> vm,
  Formatter? fmt,
  InDateField dueDate,
) {
  if (!type.offersPaymentTermPresets) return dueDate;
  return InDateField(
    key: dueDate.key,
    value: dueDate.value,
    formatter: dueDate.formatter,
    onChanged: dueDate.onChanged,
    labelText: dueDate.labelText,
    clearable: dueDate.clearable,
    errorText: dueDate.errorText,
    helperText: dueDate.helperText,
    helper: dueDate.helper,
    trailingAction: (context, slot) => BillingDocPaymentTermsButton(
      companyId: vm.companyId,
      date: vm.draft.date,
      formatter: fmt,
      onPicked: vm.setDueDate,
      slot: slot,
    ),
  );
}

/// The inline date-order errors for [vm]'s draft, keyed by API field — a
/// server 422 (or a save-time block) for the field first, else the live rule
/// ([billingDocDateOrderErrors]), so a due date before the invoice date is
/// flagged as it is picked rather than at Save.
Map<String, String?> _dateOrderErrorText(
  BuildContext context,
  BillingDocType type,
  BillingDocEditViewModel<BillingDocFields> vm,
) {
  final live = billingDocDateOrderErrors(type, vm.draft);
  final messages = live.isEmpty
      ? null
      : billingDateOrderMessages(context, type);
  String? errorFor(String key) =>
      vm.fieldErrorFor(key) ??
      switch (live[key]) {
        final error? => billingDateOrderMessage(messages!, error),
        null => null,
      };
  return {
    'due_date': errorFor('due_date'),
    'partial_due_date': errorFor('partial_due_date'),
  };
}

/// The contacts of the document's party, each with the checkbox that puts an
/// invitation on the document. [dense] is the desktop card's capped list;
/// otherwise the narrow Contacts tab's full page.
class _PartyContacts<T extends BillingDocFields> extends StatefulWidget {
  const _PartyContacts({
    required this.type,
    required this.vm,
    required this.dense,
  });
  final BillingDocType type;
  final BillingDocEditViewModel<T> vm;
  final bool dense;

  @override
  State<_PartyContacts<T>> createState() => _PartyContactsState<T>();
}

/// Holds the company and party watches, so a rebuild (every keystroke on the
/// form) re-reads them instead of re-subscribing. They are rebuilt only when
/// the company or the party changes.
class _PartyContactsState<T extends BillingDocFields>
    extends State<_PartyContacts<T>> {
  String? _companyId;
  String? _partyId;
  Stream<Company?>? _company;
  Stream<List<BillingContact>?>? _contacts;

  bool get _client => widget.type.party == BillingDocParty.client;

  void _watch(Services services, String companyId, String partyId) {
    if (companyId == _companyId && partyId == _partyId) return;
    _companyId = companyId;
    _partyId = partyId;
    _company = services.company.watchCompany(companyId);
    _contacts = _client
        ? services.clients
              .watch(companyId: companyId, id: partyId)
              .map((c) => c?.contacts.map((x) => x.toBilling()).toList())
        : services.vendors
              .watch(companyId: companyId, id: partyId)
              .map((v) => v?.contacts.map((x) => x.toBilling()).toList());
  }

  @override
  Widget build(BuildContext context) {
    final vm = widget.vm;
    final dense = widget.dense;
    final client = _client;
    final partyId = _partyIdOf(widget.type, vm.draft);
    if (partyId.isEmpty) {
      if (dense) return const SizedBox.shrink();
      return Center(
        child: Padding(
          padding: EdgeInsets.all(InSpacing.lg(context)),
          child: Text(
            context.tr(
              client ? 'select_a_client_first' : 'select_a_vendor_first',
            ),
            style: TextStyle(color: context.inTheme.ink3),
          ),
        ),
      );
    }
    _watch(context.read<Services>(), vm.companyId, partyId);

    Widget section(List<BillingContact> contacts, {required bool eSign}) {
      final selected = vm.draft.invitations
          .map((i) => client ? i.clientContactId : i.vendorContactId)
          .where((id) => id.isNotEmpty)
          .toSet();
      final defaults = {for (final c in contacts) c.id: c.canSign};
      final list = BillingDocContactsSection(
        contacts: contacts,
        selectedContactIds: selected,
        // DocuNinja's "Authorized to sign", only while DocuNinja is on for
        // the company (`enable_modules`), as React shows it.
        canSignByContactId: eSign
            ? {
                for (final i in vm.draft.invitations)
                  (client ? i.clientContactId : i.vendorContactId): i.canSign,
              }
            : null,
        onCanSignChanged: (id, canSign) =>
            vm.setContactCanSign(id, canSign, vendor: !client),
        onChanged: (next) {
          final added = next.difference(selected);
          final removed = selected.difference(next);
          for (final id in added) {
            final canSign = defaults[id] ?? false;
            client
                ? vm.setContactInvitation(id, true, canSign: canSign)
                : vm.setVendorContactInvitation(id, true, canSign: canSign);
          }
          for (final id in removed) {
            client
                ? vm.setContactInvitation(id, false)
                : vm.setVendorContactInvitation(id, false);
          }
        },
      );
      if (dense) {
        final scrolled = ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 240),
          child: SingleChildScrollView(child: list),
        );
        if (contacts.length < 2) return scrolled;
        // The list caps at 240 px and scrolls, so how many are ticked is
        // said above it rather than left to be counted.
        final ticked = contacts.where((c) => selected.contains(c.id)).length;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: Text(
                context.tr('selected_of', {
                  'selected': '$ticked',
                  'total': '${contacts.length}',
                }),
                style: TextStyle(fontSize: 12, color: context.inTheme.ink3),
              ),
            ),
            scrolled,
          ],
        );
      }
      // The narrow Contacts tab: in the shared card, inside the page gutter,
      // like the Details tab (docs/form-fields.md § An edit screen's fields
      // sit in the shared card). The rows pad themselves and paint their own
      // hover, so the card adds only a little above and below them.
      return ListView(
        addAutomaticKeepAlives: false,
        padding: EdgeInsets.all(InSpacing.lg(context)),
        children: [
          DashboardCardShell(
            padding: const EdgeInsets.symmetric(vertical: InSpacing.sm),
            child: list,
          ),
        ],
      );
    }

    return StreamBuilder<Company?>(
      stream: _company,
      builder: (context, companySnapshot) {
        // DocuNinja on for the company, on a plan that still runs it.
        final eSign = docuNinjaSigningActive(context, companySnapshot.data);
        return StreamBuilder<List<BillingContact>?>(
          stream: _contacts,
          builder: (context, snapshot) {
            final contacts = snapshot.data;
            if (contacts == null) {
              return dense
                  ? const LinearProgressIndicator(minHeight: 2)
                  : const Center(child: CircularProgressIndicator());
            }
            return section(contacts, eSign: eSign);
          },
        );
      },
    );
  }
}

/// The discount amount and its percent / amount switch.
///
/// The switch reads `%` and the document's currency symbol (`$`, `€`) —
/// the party's currency, client → group → company or a purchase order's
/// vendor (`PartyCurrencyBuilder`) — with the words `percent` / `amount` as
/// its tooltips and its screen-reader names. It stays a two-choice
/// `SegmentedButton` (§ Forms — two-choice fields), 44 px square on touch.
class _DiscountRow<T extends BillingDocFields> extends StatelessWidget {
  const _DiscountRow({
    required this.type,
    required this.vm,
    required this.controller,
  });
  final BillingDocType type;
  final BillingDocEditViewModel<T> vm;
  final TextEditingController controller;

  @override
  Widget build(BuildContext context) {
    final client = type.party == BillingDocParty.client;
    final fmt = context.read<Services>().formatterIfReady(vm.companyId);
    final touch = Env.isTouchPrimary;
    // The label sits above the pair, and the switch is exactly the field's
    // box: same top, same height, whatever the platform density, the list
    // density and the text scale make that (36–54 px) — the box alone, not a
    // 422 error line under it. `FieldWithSideControl` measures the box and
    // the segments are sized to it (and drops the switch under the field,
    // full width, when large text leaves no room beside it) — a
    // `SegmentedButton` cannot be stretched to a height (it paints its
    // segments at their intrinsic one), which left a gap under the `$`.
    //
    // `padded: true`: `LabeledField` adds the 8 px above and below only for a
    // bare Material field it recognises, and this child is the row — so the
    // discount sat 8 px higher than the partial beside or above it
    // (Hillel, 2026-11-17: "partial and deposit aren't aligned").
    return LabeledField(
      label: context.tr('discount'),
      padded: true,
      child: FieldWithSideControl(
        field: TextField(
          controller: controller,
          decoration: billingFieldDecoration(
            context,
            label: context.tr('discount'),
            errorText: vm.fieldErrorFor('discount'),
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (v) =>
              vm.setDiscount(v, isAmount: vm.draft.isAmountDiscount),
          textInputAction: TextInputAction.done,
          onSubmitted: _saveOnEnter(context),
        ),
        control: (context, height) => PartyCurrencyBuilder(
          clientId: client ? vm.draft.clientId : null,
          vendorId: client ? null : vm.draft.vendorId,
          builder: (context, currencyId) {
            final symbol = fmt?.currencySymbolFor(currencyId: currencyId) ?? '';
            // The label carries the height: a `SegmentedButton` hands its
            // segments only padding and density from `style` (never
            // `minimumSize` / `fixedSize`), and a segment is at least 40 px
            // plus the density's offset — so the vertical density is at its
            // minimum (a 24 px floor) and each label is the field's height.
            Widget sized(Widget label) => height == null
                ? label
                : SizedBox(
                    height: height,
                    child: Center(child: label),
                  );
            return SegmentedButton<bool>(
              showSelectedIcon: false,
              style: SegmentedButton.styleFrom(
                visualDensity: VisualDensity(
                  horizontal: touch ? 0 : -2,
                  vertical: VisualDensity.minimumDensity,
                ),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: EdgeInsets.symmetric(
                  horizontal: InSpacing.md(context),
                ),
              ),
              segments: [
                ButtonSegment(
                  value: false,
                  tooltip: context.tr('percent'),
                  label: sized(
                    Text('%', semanticsLabel: context.tr('percent')),
                  ),
                ),
                ButtonSegment(
                  value: true,
                  tooltip: context.tr('amount'),
                  // No symbol until the statics load: the word stands in.
                  label: sized(
                    symbol.isEmpty
                        ? Text(context.tr('amount'))
                        : Text(symbol, semanticsLabel: context.tr('amount')),
                  ),
                ),
              ],
              selected: {vm.draft.isAmountDiscount},
              onSelectionChanged: (s) =>
                  vm.setDiscount(controller.text, isAmount: s.first),
            );
          },
        ),
      ),
    );
  }
}

/// The line-item editor, for BOTH layouts.
///
/// A client document gets it from `BillingDocItemsTabs`, which owns the
/// per-tab table controllers and registers the hooks that commit a debounced
/// cell edit (a flush hook) and strip empty rows (a before-save hook). A
/// vendor document (the purchase order) cannot — that widget is client-only —
/// so it hosts a `LineItemEditor` with the same two hooks. Its narrow Items tab used to
/// host a bare editor instead, and on a tablet, where the wide table renders
/// inside the tabbed layout, typing into a cell and saving within the
/// debounce dropped the edit.
class _ItemsEditor<T extends BillingDocFields> extends StatelessWidget {
  const _ItemsEditor({
    required this.type,
    required this.vm,
    required this.onPickItems,
    required this.onCreateTask,
    required this.allowOptionalLines,
  });
  final BillingDocType type;
  final BillingDocEditViewModel<T> vm;
  final VoidCallback onPickItems;
  final ValueChanged<LineItem>? onCreateTask;

  /// A quote on a server that models optional lines — see
  /// `_BillingDocEditLayoutState._offersOptionalLines`.
  final bool allowOptionalLines;

  @override
  Widget build(BuildContext context) {
    if (type.party == BillingDocParty.vendor) {
      return _VendorItemsEditor<T>(vm: vm, onPickItems: onPickItems);
    }
    return PastPricesScope(
      source: _pastPricesOf(context, vm),
      child: BillingDocItemsTabs(
        vm: vm,
        companyId: vm.companyId,
        lineItems: vm.draft.lineItems,
        onChanged: vm.replaceLineItems,
        newItemFactory: emptyLineItem,
        rowErrors: vm.lineItemRowErrors,
        onPickItems: onPickItems,
        showStockQuantity: type.showsProductStock,
        offerTasksTab: type.offersTasksTable,
        alwaysOfferTasksTab: type.alwaysOffersTasksTable,
        onCreateTaskFromLineItem: onCreateTask,
        allowOptionalLines: allowOptionalLines,
        isQuote: type == BillingDocType.quote,
      ),
    );
  }
}

PastPricesSource? _pastPricesOf(
  BuildContext context,
  BillingDocEditViewModel<BillingDocFields> vm,
) => PastPricesSource.of(
  context.read<Services>(),
  companyId: vm.companyId,
  clientId: vm.draft.clientId,
  // Only an invoice is among the prices looked through, and a quote's id can
  // be an invoice's too.
  documentId: vm.draft is Invoice ? vm.draft.id : '',
);

class _VendorItemsEditor<T extends BillingDocFields> extends StatefulWidget {
  const _VendorItemsEditor({required this.vm, required this.onPickItems});
  final BillingDocEditViewModel<T> vm;
  final VoidCallback onPickItems;

  @override
  State<_VendorItemsEditor<T>> createState() => _VendorItemsEditorState<T>();
}

class _VendorItemsEditorState<T extends BillingDocFields>
    extends State<_VendorItemsEditor<T>> {
  final _tableController = LineItemTableDesktopController();
  VoidCallback? _unregisterFlush;
  VoidCallback? _unregisterStrip;

  @override
  void initState() {
    super.initState();
    _unregisterFlush = widget.vm.addFlushHook(_tableController.flushPending);
    _unregisterStrip = widget.vm.addBeforeSaveHook(
      widget.vm.stripEmptyLineItems,
    );
  }

  @override
  void dispose() {
    _unregisterFlush?.call();
    _unregisterStrip?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vm = widget.vm;
    return LineItemEditor(
      companyId: vm.companyId,
      vendorId: vm.draft.vendorId,
      items: vm.draft.lineItems,
      onChanged: vm.replaceLineItems,
      newItemFactory: emptyLineItem,
      config: LineItemColumnConfig.vendorDocument,
      totalsInput: vm.totalsInputOf(vm.draft),
      controller: _tableController,
      rowErrors: vm.lineItemRowErrors,
      onPickItems: widget.onPickItems,
    );
  }
}

/// The payment terms (an invoice: "Net 30", as admin-portal showed it) or
/// validity (a quote: "14 Days" under Valid Until — "Net" is payment wording)
/// a new document's blank due date is dated from when it is sent. Null once a
/// date is set, on an edit, and with no such setting.
///
/// The server's `setDueDate` dates the **partial** due date instead when a
/// partial is set without one, so the hint moves there with it: [partial]
/// asks for the partial due date field's hint.
String? _dueDaysHint(
  BuildContext context,
  BillingDocType type,
  BillingDocEditViewModel<BillingDocFields> vm, {
  bool partial = false,
}) {
  final key = type.dueDaysCascadeKey;
  final draft = vm.draft;
  if (key == null || draft.dueDate != null) return null;
  final datesPartial =
      type == BillingDocType.invoice &&
      _partialOf(type, draft) > Decimal.zero &&
      _partialDueDateOf(draft) == null;
  if (partial != datesPartial) return null;
  final days = int.tryParse('${vm.createCascade?[key] ?? ''}'.trim());
  if (days == null || days < 0) return null;
  // `MarkSent` dates a quote from `valid_until` '0' too: its own date.
  if (type != BillingDocType.invoice) return '$days ${context.tr('days')}';
  return days == 0
      ? context.tr('due_on_receipt')
      : '${context.tr('net')} $days';
}

/// A new document's settings-cascade value for [key] (`invoice_terms`, …):
/// what the server fills in if the field is saved blank. Null on an edit, and
/// for a blank setting.
String? _cascadeText(BillingDocEditViewModel<BillingDocFields> vm, String key) {
  return _defaultText(vm.createCascade?[key]);
}

/// The default "Use default" writes into a saved document, whose blank terms
/// or footer the server leaves blank. Null on a create: see [_cascadeText].
String? _editDefaultText(
  BillingDocEditViewModel<BillingDocFields> vm,
  String key,
) => _defaultText(vm.editCascade?[key]);

String? _defaultText(Object? value) {
  // An emptied WYSIWYG field is stored as markup (`<p><br></p>`), which is
  // no default at all.
  return value is String && plainTextFromHtml(value).trim().isNotEmpty
      ? value
      : null;
}

/// A "Save as default" for the terms / footer, where the document has a
/// company default of its own — the recurring invoice inherits the
/// invoice's, so it offers none.
ValueChanged<String>? _saveAsDefault(
  BuildContext context,
  BillingDocType type,
  BillingDocEditViewModel<BillingDocFields> vm, {
  required bool terms,
}) {
  final key = terms ? type.termsDefaultKey : type.footerDefaultKey;
  if (key == null) return null;
  return (v) => saveBillingDocDefault(
    context,
    companyId: vm.companyId,
    value: v,
    fieldKey: key,
    successKey: terms ? 'updated_default_terms' : 'updated_default_footer',
    apply: (s, val) =>
        terms ? type.withDefaultTerms(s, val) : type.withDefaultFooter(s, val),
  );
}

/// The document settings — project, vendor, user, exchange rate, design,
/// tags (and the invoice's auto-bill toggle): a desktop notes sub-tab and the
/// narrow Settings tab.
Widget _settings(
  BillingDocType type,
  BillingDocEditViewModel<BillingDocFields> vm,
  BillingDocEditSlots slots,
) {
  final d = vm.draft;
  return BillingDocSettingsTab(
    companyId: vm.companyId,
    entityType: type.wireName,
    tagIds: d.tagIds,
    onTagIdsChanged: vm.setTagIds,
    designId: d.designId,
    onDesignChanged: vm.setDesignId,
    userId: d.assignedUserId,
    onUserChanged: vm.setAssignedUserId,
    projectId: d.projectId,
    onProjectChanged: vm.setProjectId,
    // Every other document has it beside its client (BillingDocProjectField).
    showProject: type.party == BillingDocParty.vendor,
    vendorId: d.vendorId,
    onVendorChanged: vm.setVendorId,
    exchangeRate: d.exchangeRate.toString(),
    onExchangeRateChanged: vm.setExchangeRate,
    usesInclusiveTaxes: d.usesInclusiveTaxes,
    onInclusiveTaxesChanged: vm.setUsesInclusiveTaxes,
    autoBillEnabled: slots.autoBillEnabled?.call(),
    onAutoBillEnabledChanged: slots.onAutoBillEnabledChanged,
    // The vendor is a vendor document's own party, picked on its Details.
    showVendor: type.party == BillingDocParty.client,
  );
}

class _NotesTabsCardDesktop<T extends BillingDocFields> extends StatefulWidget {
  const _NotesTabsCardDesktop({
    required this.type,
    required this.vm,
    required this.slots,
    required this.showEInvoice,
    required this.showDocuments,
  });
  final BillingDocType type;
  final BillingDocEditViewModel<T> vm;
  final BillingDocEditSlots slots;

  /// Threaded down from the layout's own gate rather than resolved again
  /// here: the narrow strip and this card must agree, and one cascade read
  /// per screen is enough.
  final bool showEInvoice;

  /// The new document's Documents sub-tab — the narrow strip's gate,
  /// threaded down for the same reason.
  final bool showDocuments;

  @override
  State<_NotesTabsCardDesktop<T>> createState() =>
      _NotesTabsCardDesktopState<T>();
}

class _NotesTabsCardDesktopState<T extends BillingDocFields>
    extends State<_NotesTabsCardDesktop<T>>
        // PLURAL `TickerProviderStateMixin` — the sub-tab count changes when the
        // parent's E-Invoice gate resolves, and the single-ticker mixin asserts on
        // the second controller.
        with
        TickerProviderStateMixin {
  late TabController _ctl = _controller(
    (widget.vm.formUiState[_kNotesTabKey] as int?) ?? 0,
  );

  late final DevicePrefsStore _prefs = context.read<Services>().devicePrefs;

  /// The height the user dragged the pane to; null for the usual one. One
  /// height for every sub-tab and all five documents.
  late double? _height = _prefs.read(DevicePrefKeys.billingNotesHeight);

  void _resize(double height) => setState(
    () => _height = BillingDocEditDesktopShell.clampNotesPane(context, height),
  );

  void _saveHeight() {
    final height = _height;
    if (height == null) return;
    unawaited(_prefs.write(DevicePrefKeys.billingNotesHeight, height));
  }

  void _resetHeight() {
    setState(() => _height = null);
    unawaited(_prefs.write(DevicePrefKeys.billingNotesHeight, null));
  }

  /// The sub-tab, kept across the reload a stay-in-editor Save makes
  /// (docs/after-saving.md).
  static const _kNotesTabKey = 'billing_doc_edit.notes_tab';

  TabController _controller(int initialIndex) => TabController(
    length: _length,
    vsync: this,
    initialIndex: initialIndex.clamp(0, _length - 1),
  )..addListener(_rememberIndex);

  void _rememberIndex() {
    if (!_ctl.indexIsChanging) {
      widget.vm.formUiState[_kNotesTabKey] = _ctl.index;
    }
  }

  int get _length =>
      5 + (widget.showDocuments ? 1 : 0) + (widget.showEInvoice ? 1 : 0);

  @override
  void didUpdateWidget(_NotesTabsCardDesktop<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.showEInvoice == widget.showEInvoice &&
        oldWidget.showDocuments == widget.showDocuments) {
      return;
    }
    final previousIndex = _ctl.index;
    _ctl.dispose();
    _ctl = _controller(previousIndex);
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vm = widget.vm;
    final type = widget.type;
    final tokens = context.inTheme;
    // Clamped here too: the window may be smaller than when it was dragged.
    final stored = _height;
    final height = stored == null
        ? BillingDocEditDesktopShell.notesPaneHeight(context)
        : BillingDocEditDesktopShell.clampNotesPane(context, stored);
    return FormSection(
      title: null,
      spacing: 0,
      children: [
        TabBar(
          controller: _ctl,
          isScrollable: true,
          // Start-aligned with the card's content; a scrollable bar is
          // otherwise inset by Material's leading padding (52 px).
          tabAlignment: TabAlignment.start,
          labelColor: tokens.ink,
          unselectedLabelColor: tokens.ink3,
          tabs: [
            Tab(text: context.tr('terms')),
            Tab(text: context.tr('footer')),
            Tab(text: context.tr('public_notes')),
            Tab(text: context.tr('private_notes')),
            Tab(text: context.tr('settings')),
            if (widget.showDocuments) Tab(text: context.tr('documents')),
            if (widget.showEInvoice) Tab(text: context.tr('e_invoice')),
          ],
        ),
        Divider(height: 1, color: tokens.border),
        SizedBox(
          height: height,
          // Widget-order (not geometry) Tab traversal across the notes
          // sub-tabs: TabBarView leaves non-current pages built-but-unlaid,
          // and reading-order traversal would call `FocusNode.rect` on the
          // unlaid markdown-field host nodes → `hasSize` assertion. Notes
          // fields are in source order so the Tab sequence is unchanged.
          child: FocusTraversalGroup(
            policy: WidgetOrderTraversalPolicy(),
            child: TabBarView(
              controller: _ctl,
              children: [
                MarkdownNotesField(
                  registerBeforeSaveHook: vm.addFlushHook,
                  label: context.tr('terms'),
                  showLabel: false,
                  expand: true,
                  value: vm.draft.terms,
                  onChanged: vm.setTerms,
                  defaultValue: _cascadeText(vm, type.termsCascadeKey),
                  defaultText: _editDefaultText(vm, type.termsCascadeKey),
                  onSaveAsDefault: _saveAsDefault(
                    context,
                    type,
                    vm,
                    terms: true,
                  ),
                ),
                MarkdownNotesField(
                  registerBeforeSaveHook: vm.addFlushHook,
                  label: context.tr('footer'),
                  showLabel: false,
                  expand: true,
                  value: vm.draft.footer,
                  onChanged: vm.setFooter,
                  defaultValue: _cascadeText(vm, type.footerCascadeKey),
                  defaultText: _editDefaultText(vm, type.footerCascadeKey),
                  onSaveAsDefault: _saveAsDefault(
                    context,
                    type,
                    vm,
                    terms: false,
                  ),
                ),
                MarkdownNotesField(
                  registerBeforeSaveHook: vm.addFlushHook,
                  label: context.tr('public_notes'),
                  showLabel: false,
                  expand: true,
                  value: vm.draft.publicNotes,
                  onChanged: vm.setPublicNotes,
                ),
                MarkdownNotesField(
                  registerBeforeSaveHook: vm.addFlushHook,
                  label: context.tr('private_notes'),
                  showLabel: false,
                  expand: true,
                  value: vm.draft.privateNotes,
                  onChanged: vm.setPrivateNotes,
                ),
                SingleChildScrollView(child: _settings(type, vm, widget.slots)),
                if (widget.showDocuments)
                  SingleChildScrollView(
                    padding: EdgeInsets.all(InSpacing.lg(context)),
                    child: FormDocumentsPanel(vm: vm),
                  ),
                if (widget.showEInvoice) widget.slots.eInvoiceTab!(context),
              ],
            ),
          ),
        ),
        PaneResizeHandle(
          height: height,
          onChanged: _resize,
          onDone: _saveHeight,
          onReset: _resetHeight,
        ),
      ],
    );
  }
}

class _PdfPaneDesktop<T extends BillingDocFields> extends StatelessWidget {
  const _PdfPaneDesktop({
    required this.type,
    required this.vm,
    required this.slots,
  });
  final BillingDocType type;
  final BillingDocEditViewModel<T> vm;
  final BillingDocEditSlots slots;

  @override
  Widget build(BuildContext context) {
    return FormSection(
      title: null,
      spacing: 0,
      children: [
        SizedBox(
          height: BillingDocEditDesktopShell.fullWidthPdfHeight(context),
          child: _PdfTab<T>(type: type, vm: vm, slots: slots),
        ),
      ],
    );
  }
}

/// Document-level tax tiers + custom surcharges (the inclusive-tax switch is
/// on the Settings tab). Self-collapses when the company has no enabled tax rates and no surcharge
/// labels configured (so it adds no chrome when unused).
class _TaxSurchargeSection<T extends BillingDocFields> extends StatelessWidget {
  const _TaxSurchargeSection({required this.vm, this.framed = true});
  final BillingDocEditViewModel<T> vm;

  /// See [BillingTaxSurchargeSection.framed].
  final bool framed;

  @override
  Widget build(BuildContext context) {
    final d = vm.draft;
    return BillingTaxSurchargeSection(
      framed: framed,
      companyId: vm.companyId,
      useCommaAsDecimalPlace: vm.useCommaAsDecimalPlace,
      taxRows: [
        (
          name: d.taxName1,
          rate: d.taxRate1,
          onName: vm.setTaxName1,
          onRate: vm.setTaxRate1,
        ),
        (
          name: d.taxName2,
          rate: d.taxRate2,
          onName: vm.setTaxName2,
          onRate: vm.setTaxRate2,
        ),
        (
          name: d.taxName3,
          rate: d.taxRate3,
          onName: vm.setTaxName3,
          onRate: vm.setTaxRate3,
        ),
      ],
      surcharges: [
        (amount: d.customSurcharge1, onAmount: vm.setCustomSurcharge1),
        (amount: d.customSurcharge2, onAmount: vm.setCustomSurcharge2),
        (amount: d.customSurcharge3, onAmount: vm.setCustomSurcharge3),
        (amount: d.customSurcharge4, onAmount: vm.setCustomSurcharge4),
      ],
    );
  }
}

// ── Narrow tabs ──────────────────────────────────────────────────────

/// Mobile "Settings" tab. Desktop renders these in a sub-tab of the notes
/// card; mobile previously had no tab for them, so those fields were
/// uneditable on a phone.
class _SettingsTab<T extends BillingDocFields> extends StatelessWidget {
  const _SettingsTab({
    required this.type,
    required this.vm,
    required this.slots,
  });
  final BillingDocType type;
  final BillingDocEditViewModel<T> vm;
  final BillingDocEditSlots slots;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: EdgeInsets.all(InSpacing.lg(context)),
      child: DashboardCardShell(child: _settings(type, vm, slots)),
    );
  }
}

class _DetailsTab<T extends BillingDocFields> extends StatefulWidget {
  const _DetailsTab({
    required this.type,
    required this.vm,
    required this.slots,
    required this.eInvoicing,
    required this.onOpenItems,
    required this.onPickItems,
  });
  final BillingDocType type;
  final BillingDocEditViewModel<T> vm;
  final BillingDocEditSlots slots;

  /// Whether the company files e-invoices: it is then offered the date of
  /// service.
  final bool eInvoicing;

  /// See [BillingDocItemsSummaryCard].
  final VoidCallback onOpenItems;
  final VoidCallback onPickItems;

  @override
  State<_DetailsTab<T>> createState() => _DetailsTabState<T>();
}

class _DetailsTabState<T extends BillingDocFields> extends State<_DetailsTab<T>>
    with _ServiceDatesLatch<_DetailsTab<T>> {
  late final TextEditingController _number = TextEditingController(
    text: widget.vm.draft.number,
  );
  late final TextEditingController _poNumber = TextEditingController(
    text: widget.vm.draft.poNumber,
  );
  late final TextEditingController _partial = TextEditingController(
    text: _decimalText(_partialOf(widget.type, widget.vm.draft)),
  );
  late final TextEditingController _discount = TextEditingController(
    text: _decimalText(widget.vm.draft.discount),
  );
  final FocusNode _partialFocus = FocusNode();

  /// Whether the partial (deposit) fields are shown. Most documents never
  /// take one, so on a phone the two fields start collapsed to an "Add
  /// deposit" link — open from the first frame when the draft already has a
  /// partial or its due date, and never collapsing again once opened, so
  /// clearing the amount doesn't snatch the field away mid-edit.
  late bool _depositOpen =
      _partialOf(widget.type, widget.vm.draft) != Decimal.zero ||
      _partialDueDateOf(widget.vm.draft) != null;

  @override
  void dispose() {
    _number.dispose();
    _poNumber.dispose();
    _partial.dispose();
    _discount.dispose();
    _partialFocus.dispose();
    super.dispose();
  }

  void _openDeposit() {
    setState(() => _depositOpen = true);
    // The field mounts on the next frame; focus it there, so the tap that
    // asked for a deposit lands the caret in its amount.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _partialFocus.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final vm = widget.vm;
    final type = widget.type;
    final fmt = context.read<Services>().formatterIfReady(vm.companyId);
    final placement = type.mobilePartialPlacement;
    final partialVm = type.hasPartial ? _partialSetters(vm) : null;
    final autoBillMode = widget.slots.autoBillMode;
    final dateErrors = _dateOrderErrorText(context, type, vm);

    final numberField = LabeledField(
      label: context.tr(type.numberLabelKey),
      child: TextField(
        controller: _number,
        decoration: billingFieldDecoration(
          context,
          label: context.tr(type.numberLabelKey),
          hint: vm.isCreate ? context.tr('auto_generated') : null,
          errorText: vm.fieldErrorFor('number'),
        ),
        onChanged: vm.setNumber,
        autocorrect: false,
        textInputAction: TextInputAction.done,
        onSubmitted: _saveOnEnter(context),
      ),
    );
    Widget partialField() => BillingDocDepositField(
      vm: partialVm!,
      controller: _partial,
      focusNode: _partialFocus,
      decoration: billingFieldDecoration(
        context,
        label: context.tr('partial'),
        errorText: vm.fieldErrorFor('partial'),
      ),
      onSubmitted: _saveOnEnter(context),
    );
    Widget partialDueDate() => InDateField(
      value: _partialDueDateOf(vm.draft)?.toDateTime(),
      formatter: fmt,
      onChanged: _onDate(partialVm!.setPartialDueDate),
      labelText: context.tr('partial_due_date'),
      clearable: true,
      errorText: dateErrors['partial_due_date'],
      helperText: _dueDaysHint(context, type, vm, partial: true),
    );
    // A value on the draft — however it got there — or a server error on
    // either field opens them: neither may sit behind a link.
    final depositCollapsed =
        !_depositOpen &&
        _partialOf(type, vm.draft) == Decimal.zero &&
        _partialDueDateOf(vm.draft) == null &&
        vm.fieldErrorFor('partial') == null &&
        vm.fieldErrorFor('partial_due_date') == null;
    Widget addDepositLink() => Align(
      alignment: AlignmentDirectional.centerStart,
      child: FieldActionButton(
        icon: Icons.add,
        label: context.tr('add_deposit'),
        onPressed: _openDeposit,
      ),
    );
    // The partial field and — once a partial is set — its due date, stacked.
    List<Widget> stackedPartial() => [
      if (depositCollapsed)
        addDepositLink()
      else ...[
        partialField(),
        if (_partialOf(type, vm.draft) > Decimal.zero) ...[
          SizedBox(height: InSpacing.md(context)),
          partialDueDate(),
        ],
      ],
    ];

    return SingleChildScrollView(
      padding: EdgeInsets.all(InSpacing.lg(context)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // In a card, like the wide layout's and every other edit form's: on
          // the tabbed layout the fields used to sit bare on the page.
          DashboardCardShell(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (type.party == BillingDocParty.client) ...[
                  BillingDocClientPicker(vm: vm, companyId: vm.companyId),
                  BillingDocLocationField<T>(
                    vm: vm,
                    gap: InSpacing.md(context),
                  ),
                  BillingDocProjectField<T>(vm: vm, gap: InSpacing.md(context)),
                ] else
                  BillingDocVendorPicker(vm: vm, companyId: vm.companyId),
                // The client's (vendor's) own notes, under its name — #201.
                BillingDocPartyNotes(
                  party: type.party,
                  companyId: vm.companyId,
                  partyId: _partyIdOf(type, vm.draft),
                  gap: InSpacing.md(context),
                ),
                SizedBox(height: InSpacing.lg(context)),
                if (type.dateLabelKey != null) ...[
                  Row(
                    // Top-aligned, so an error line under one date grows that field
                    // downward instead of shifting its neighbour.
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: InDateField(
                          value: vm.draft.date?.toDateTime(),
                          formatter: fmt,
                          onChanged: _onDate(vm.setDate),
                          labelText: context.tr(type.dateLabelKey!),
                        ),
                      ),
                      SizedBox(width: InSpacing.md(context)),
                      Expanded(
                        child: _withPaymentTerms(
                          context,
                          type,
                          vm,
                          fmt,
                          InDateField(
                            value: vm.draft.dueDate?.toDateTime(),
                            formatter: fmt,
                            onChanged: _onDate(vm.setDueDate),
                            labelText: context.tr(type.dueDateLabelKey!),
                            clearable: true,
                            errorText: dateErrors['due_date'],
                            helperText: _dueDaysHint(context, type, vm),
                          ),
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: InSpacing.md(context)),
                ],
                // The date of service, under the document's own dates (#224).
                if (_showsServiceDates(
                  type,
                  vm,
                  fmt,
                  eInvoicing: widget.eInvoicing,
                )) ...[
                  BillingServiceDatesField<T>(vm: vm, formatter: fmt),
                  SizedBox(height: InSpacing.md(context)),
                ],
                if (partialVm != null &&
                    placement == BillingDocPartialPlacement.afterDates) ...[
                  ...stackedPartial(),
                  SizedBox(height: InSpacing.md(context)),
                ],
                if (partialVm != null &&
                    placement == BillingDocPartialPlacement.afterDatesRow &&
                    depositCollapsed) ...[
                  addDepositLink(),
                  SizedBox(height: InSpacing.md(context)),
                ] else if (partialVm != null &&
                    placement == BillingDocPartialPlacement.afterDatesRow) ...[
                  Row(
                    // Top-aligned: a hint under the due date grows it downward.
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: partialField()),
                      SizedBox(width: InSpacing.md(context)),
                      Expanded(child: partialDueDate()),
                    ],
                  ),
                  SizedBox(height: InSpacing.md(context)),
                ],
                // The number after the dates: the server assigns it, so it is
                // rarely typed and does not lead the form (invoiceninja/app#225).
                // One number field on a purchase order, labelled "PO Number" — the
                // order's own number, exactly as the desktop card, React and v1
                // present it. That layout used to add a second field writing the
                // separate `po_number` column under the same label, so "PO Number"
                // meant different data on a phone and on a desktop.
                if (type.hasPoNumberField)
                  Row(
                    children: [
                      Expanded(child: numberField),
                      SizedBox(width: InSpacing.md(context)),
                      Expanded(
                        child: LabeledField(
                          label: context.tr('po_number'),
                          child: TextField(
                            controller: _poNumber,
                            decoration: billingFieldDecoration(
                              context,
                              label: context.tr('po_number'),
                              errorText: vm.fieldErrorFor('po_number'),
                            ),
                            onChanged: vm.setPoNumber,
                            autocorrect: false,
                            textInputAction: TextInputAction.done,
                            onSubmitted: _saveOnEnter(context),
                          ),
                        ),
                      ),
                    ],
                  )
                else
                  numberField,
                SizedBox(height: InSpacing.md(context)),
                _DiscountRow<T>(type: type, vm: vm, controller: _discount),
                if (partialVm != null &&
                    placement == BillingDocPartialPlacement.afterDiscount) ...[
                  SizedBox(height: InSpacing.md(context)),
                  ...stackedPartial(),
                ],
                if (autoBillMode != null) ...[
                  SizedBox(height: InSpacing.md(context)),
                  autoBillMode(context),
                ],
                _TaxSurchargeSection<T>(vm: vm),
                SizedBox(height: InSpacing.lg(context)),
                // No Design picker here: it is the Settings tab's first field, and
                // a second copy on this tab showed it twice on phones and tablets.
                _customFields(context, vm),
              ],
            ),
          ),
          SizedBox(height: InSpacing.md(context)),
          BillingDocItemsSummaryCard(
            lineItems: vm.draft.lineItems,
            onOpenItems: widget.onOpenItems,
            onPickItems: widget.onPickItems,
          ),
        ],
      ),
    );
  }
}

class _ContactsTab<T extends BillingDocFields> extends StatelessWidget {
  const _ContactsTab({required this.type, required this.vm});
  final BillingDocType type;
  final BillingDocEditViewModel<T> vm;

  @override
  Widget build(BuildContext context) =>
      _PartyContacts<T>(type: type, vm: vm, dense: false);
}

class _ItemsTab<T extends BillingDocFields> extends StatelessWidget {
  const _ItemsTab({
    required this.type,
    required this.vm,
    required this.onPickItems,
    required this.onCreateTask,
    required this.allowOptionalLines,
  });
  final BillingDocType type;
  final BillingDocEditViewModel<T> vm;
  final VoidCallback onPickItems;
  final ValueChanged<LineItem>? onCreateTask;
  final bool allowOptionalLines;

  @override
  Widget build(BuildContext context) {
    return BillingDocEditItemsBody(
      heroTag: type.mobilePickerFabHeroTag,
      onPickItems: onPickItems,
      footer: DefaultLineTaxOffer<T>(type: type, vm: vm, pinned: true),
      child: _ItemsEditor<T>(
        type: type,
        vm: vm,
        onPickItems: onPickItems,
        onCreateTask: onCreateTask,
        allowOptionalLines: allowOptionalLines,
      ),
    );
  }
}

class _NotesTab<T extends BillingDocFields> extends StatelessWidget {
  const _NotesTab({required this.type, required this.vm});
  final BillingDocType type;
  final BillingDocEditViewModel<T> vm;

  @override
  Widget build(BuildContext context) {
    // Widget-order Tab traversal: this ListView leaves off-screen markdown
    // fields built-but-unlaid, and reading-order traversal would call
    // `FocusNode.rect` on their host nodes → `hasSize` assertion. Source
    // order == visual order here, so the Tab sequence is unchanged.
    return FocusTraversalGroup(
      policy: WidgetOrderTraversalPolicy(),
      child: ListView(
        addAutomaticKeepAlives: false,
        padding: EdgeInsets.all(InSpacing.lg(context)),
        children: [
          // One shared card around the four editors, like the Details tab's.
          DashboardCardShell(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: _notesFields(context),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _notesFields(BuildContext context) => [
    MarkdownNotesField(
      registerBeforeSaveHook: vm.addFlushHook,
      label: context.tr('public_notes'),
      value: vm.draft.publicNotes,
      onChanged: vm.setPublicNotes,
    ),
    SizedBox(height: InSpacing.lg(context)),
    MarkdownNotesField(
      registerBeforeSaveHook: vm.addFlushHook,
      label: context.tr('private_notes'),
      value: vm.draft.privateNotes,
      onChanged: vm.setPrivateNotes,
    ),
    SizedBox(height: InSpacing.lg(context)),
    MarkdownNotesField(
      registerBeforeSaveHook: vm.addFlushHook,
      label: context.tr('terms'),
      value: vm.draft.terms,
      onChanged: vm.setTerms,
      defaultValue: _cascadeText(vm, type.termsCascadeKey),
      defaultText: _editDefaultText(vm, type.termsCascadeKey),
      onSaveAsDefault: _saveAsDefault(context, type, vm, terms: true),
    ),
    SizedBox(height: InSpacing.lg(context)),
    MarkdownNotesField(
      registerBeforeSaveHook: vm.addFlushHook,
      label: context.tr('footer'),
      value: vm.draft.footer,
      onChanged: vm.setFooter,
      defaultValue: _cascadeText(vm, type.footerCascadeKey),
      defaultText: _editDefaultText(vm, type.footerCascadeKey),
      onSaveAsDefault: _saveAsDefault(context, type, vm, terms: false),
    ),
  ];
}

class _PdfTab<T extends BillingDocFields> extends StatelessWidget {
  const _PdfTab({required this.type, required this.vm, required this.slots});
  final BillingDocType type;
  final BillingDocEditViewModel<T> vm;
  final BillingDocEditSlots slots;

  /// The preview's last good render, in the view model's `formUiState`, so
  /// the remount a stay-in-editor Save makes shows it instead of a spinner
  /// (docs/after-saving.md).
  BillingDocPdfMemo get _memo =>
      vm.formUiState.putIfAbsent('billing_doc_edit.pdf', BillingDocPdfMemo.new)
          as BillingDocPdfMemo;

  @override
  Widget build(BuildContext context) {
    // The server cannot render a document without its party.
    if (_partyIdOf(type, vm.draft).isEmpty) {
      return Center(
        child: Padding(
          padding: EdgeInsets.all(InSpacing.lg(context)),
          child: Text(
            context.tr(
              type.party == BillingDocParty.client
                  ? 'please_select_a_client'
                  : 'select_a_vendor_first',
            ),
            style: TextStyle(color: context.inTheme.ink3),
          ),
        ),
      );
    }
    final deliveryNoteAvailable = slots.deliveryNoteAvailable;
    // The session's renders: the record screen's render of this document is
    // on screen at once, refreshed as the draft's; and the draft's is there
    // for the record screen after (docs/pdf-preview-refresh.md).
    final renderCache = context.read<Services?>()?.pdfRenders;
    final renderKey = PdfRenderKey(
      companyId: vm.companyId,
      type: type,
      id: vm.draft.id,
      source: PdfRenderSource.draft,
    );
    return deliveryNoteAvailable == null
        ? BillingDocPdfView(
            entity: type,
            entityNumber: vm.draft.number,
            contentRevision: vm.draft,
            // The form is ahead of the server's saved copy, which is all the
            // delivery note can render.
            hasUnsyncedChanges: vm.isDirty || vm.draft.isDirty,
            fetcher: slots.pdfFetcher(context),
            memo: _memo,
            renderCache: vm.draft.id.isEmpty ? null : renderCache,
            renderKey: renderKey,
          )
        : BillingDocPdfView(
            entity: type,
            entityNumber: vm.draft.number,
            contentRevision: vm.draft,
            // The form is ahead of the server's saved copy, which is all the
            // delivery note can render.
            hasUnsyncedChanges: vm.isDirty || vm.draft.isDirty,
            deliveryNoteAvailable: deliveryNoteAvailable(),
            fetcher: slots.pdfFetcher(context),
            memo: _memo,
            renderCache: vm.draft.id.isEmpty ? null : renderCache,
            renderKey: renderKey,
          );
  }
}

/// The narrow edit header's draft-PDF button, sitting between `Save` and the
/// `⋮` (invoiceninja/app#140). Built by each edit screen's
/// `actionsBuilder` under the same `narrow` bool that drops
/// [BillingDocEditLayout.showPdfTab], so exactly one of the two surfaces
/// exists at any width. Gated on the document's party: the server cannot
/// render a document without it.
Widget billingDocDraftPreviewButton(
  BillingDocType type,
  BillingDocEditViewModel<BillingDocFields> vm,
  BillingDocPdfFetcher fetcher, {
  bool deliveryNoteAvailable = false,
}) => BillingDocPreviewButton(
  entity: type,
  entityNumber: vm.draft.number,
  enabled: _partyIdOf(type, vm.draft).isNotEmpty,
  deliveryNoteAvailable: deliveryNoteAvailable,
  fetcher: fetcher,
);
