import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/version.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/import_api.dart';
import 'package:admin/domain/switch_import/switch_import.dart';
import 'package:admin/domain/upgrade/client_limit.dart';
import 'package:admin/domain/upgrade/client_usage.dart';
import 'package:admin/domain/upgrade/upgrade_launcher.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/unsaved_changes/unsaved_changes_guard.dart';
import 'package:admin/ui/core/widgets/file_drop_zone.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/clients/widgets/client_limit.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/import_column_map_fields.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/switch/switch_import_view_model.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/switch/switch_widgets.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/ui/features/settings/widgets/settings_form_shell.dart';
import 'package:admin/ui/features/settings/widgets/settings_screen_scaffold.dart';

/// Whether a server reporting [serverVersion] takes `skip_reminders` and
/// reports an import by its hash ([ServerFeatures.importStatusAndSkipReminders];
/// [since] is that constant, a parameter only so a test can try both states).
bool switchTracksImports(
  String? serverVersion, {
  String? since = ServerFeatures.importStatusAndSkipReminders,
}) => ServerFeatures.supportsReleased(serverVersion, since);

/// Builds the flow's view model; a test passes its own.
typedef SwitchViewModelFactory =
    SwitchImportViewModel Function(BuildContext context, SwitchSource source);

const _kAllStates = {'status': 'active,archived,deleted'};

SwitchImportViewModel _defaultViewModel(
  BuildContext context,
  SwitchSource source,
) {
  final services = context.read<Services>();
  final api = ImportApi(services.apiClient);
  return SwitchImportViewModel(
    source: source,
    runImport: api.startThirdPartyImport,
    preImport: api.preImportAll,
    runCsvImport: api.runImportAll,
    tracksImports: switchTracksImports(services.serverVersion.value),
    readStatus: api.importStatus,
    count: (entity) => switch (entity) {
      SwitchCountEntity.clients => services.clients.api.count(
        filters: _kAllStates,
      ),
      SwitchCountEntity.invoices => services.invoices.api.count(
        filters: _kAllStates,
      ),
      SwitchCountEntity.payments => services.payments.api.count(
        filters: _kAllStates,
      ),
      SwitchCountEntity.vendors => services.vendors.api.count(
        filters: _kAllStates,
      ),
      SwitchCountEntity.expenses => services.expenses.api.count(
        filters: _kAllStates,
      ),
      SwitchCountEntity.products => services.products.api.count(
        filters: _kAllStates,
      ),
    },
    isOnline: () => services.connectivity.isOnline,
  );
}

/// `/settings/import_export/switch/freshbooks`, `/wave` and `/xero`: the
/// upload, the Check and the Result of "Switch to Invoice Ninja" for a
/// product whose files the server's own importer, or its generic CSV import,
/// takes. Bound to the company it opened
/// in: a company switch starts it over.
class SwitchUploadScreen extends StatelessWidget {
  const SwitchUploadScreen({
    super.key,
    required this.source,
    this.createViewModel = _defaultViewModel,
  });

  final SwitchSource source;
  final SwitchViewModelFactory createViewModel;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AuthSession?>(
      valueListenable: context.read<Services>().auth.session,
      builder: (context, session, _) {
        final me = session?.currentCompany;
        final admin =
            me != null &&
            maySwitchImport(isAdmin: me.isAdmin, isOwner: me.isOwner);
        return SettingsScreenScaffold(
          titleKey: 'switch_to_invoice_ninja',
          title: Text(
            context.tr('switch_from', {'name': source.brandName}),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          body: SettingsFormShell(
            child: FormSectionSideLayout(
              enabled: false,
              child: !admin
                  ? SwitchNote(
                      key: const ValueKey('switch_admins_only'),
                      icon: Icons.lock_outline,
                      text: context.tr('switch_admins_only'),
                    )
                  : _SwitchFlow(
                      key: ValueKey('switch-${session!.currentCompanyId}'),
                      source: source,
                      session: session,
                      createViewModel: createViewModel,
                    ),
            ),
          ),
        );
      },
    );
  }
}

class _SwitchFlow extends StatefulWidget {
  const _SwitchFlow({
    super.key,
    required this.source,
    required this.session,
    required this.createViewModel,
  });

  final SwitchSource source;
  final AuthSession session;
  final SwitchViewModelFactory createViewModel;

  @override
  State<_SwitchFlow> createState() => _SwitchFlowState();
}

class _SwitchFlowState extends State<_SwitchFlow> {
  late final SwitchImportViewModel _vm = widget.createViewModel(
    context,
    widget.source,
  );

  late final UnsavedChangesGuard _guard = context
      .read<Services>()
      .unsavedChangesGuard;
  late final VoidCallback _unregisterGuard;

  @override
  void initState() {
    super.initState();
    // No leaving while files are going up: a part not yet sent would be
    // dropped silently, and the lock with it. The guard refuses the side
    // menu, the palette, the history arrows and a company switch; the
    // PopScope below, back.
    _unregisterGuard = _guard.register(
      isDirty: () => _vm.sending,
      source: _vm,
      blockedMessage: (context) => context.tr('switch_sending_wait'),
    );
  }

  @override
  void didUpdateWidget(covariant _SwitchFlow oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A "Switch to FreshBooks?" fix goes to that route; the same page stays
    // (one route pattern), and the files are judged again.
    _vm.source = widget.source;
  }

  @override
  void dispose() {
    _unregisterGuard();
    _vm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _vm,
      builder: (context, _) => PopScope(
        key: const ValueKey('switch_pop_scope'),
        canPop: !_vm.sending,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) unawaited(_guard.confirmIfDirty(context));
        },
        child: switch (_vm.step) {
          SwitchStep.upload => _UploadStep(vm: _vm),
          SwitchStep.check => _CheckStep(vm: _vm, session: widget.session),
          SwitchStep.result => _ResultStep(vm: _vm, session: widget.session),
        },
      ),
    );
  }
}

/// A count as the active company formats integers.
String _n(BuildContext context, int n) {
  final services = context.read<Services?>();
  final companyId = services?.auth.session.value?.currentCompanyId;
  final fmt = companyId == null ? null : services!.formatterIfReady(companyId);
  return fmt?.integer(n) ?? '$n';
}

String _counted(BuildContext context, String key, int n) =>
    context.tr(n == 1 ? '${key}_one' : key, {'count': _n(context, n)});

/// The en.json / pending key naming [kind].
String kindLabelKey(SwitchFileKind kind) => switch (kind) {
  SwitchFileKind.freshbooksClients => 'switch_kind_freshbooks_clients',
  SwitchFileKind.freshbooksInvoices => 'switch_kind_freshbooks_invoices',
  SwitchFileKind.waveCustomers => 'switch_kind_wave_customers',
  SwitchFileKind.waveAccounting => 'switch_kind_wave_accounting',
  SwitchFileKind.waveInvoices => 'switch_kind_wave_invoices',
  SwitchFileKind.waveVendors => 'switch_kind_wave_vendors',
  SwitchFileKind.zohoContacts => 'switch_kind_zoho_contacts',
  SwitchFileKind.zohoInvoices => 'switch_kind_zoho_invoices',
  SwitchFileKind.invoice2goInvoices => 'switch_kind_invoice2go_invoices',
  SwitchFileKind.freshbooksItems => 'switch_kind_freshbooks_items',
  SwitchFileKind.freshbooksExpenses => 'switch_kind_freshbooks_expenses',
  SwitchFileKind.xeroContacts => 'switch_kind_xero_contacts',
  SwitchFileKind.xeroInvoices => 'switch_kind_xero_invoices',
  SwitchFileKind.xeroItems => 'switch_kind_xero_items',
};

/// The records a generic CSV entity makes, as a plural label key.
String _entityLabelKey(String entity) => switch (entity) {
  'client' => 'clients',
  'invoice' => 'invoices',
  'product' => 'products',
  'expense' => 'expenses',
  _ => entity,
};

/// React's label for a server field (`formatImportMappingLabel`):
/// "Client - Name", the entity and the field translated, with its aliases.
String importFieldLabel(BuildContext context, String field) {
  final dot = field.indexOf('.');
  if (dot < 0) return context.tr(field);
  final entity = field.substring(0, dot);
  final property = field.substring(dot + 1);
  final key = switch (property) {
    'user_id' => 'user',
    'shipping_country_id' => 'shipping_country',
    'stock_notification' => 'stock_notifications',
    'stock_notification_threshold' => 'notification_threshold',
    'tax_id' => 'tax_category',
    'type_id' => 'type',
    _ => property,
  };
  return '${context.tr(entity)} - ${context.tr(key)}';
}

/// What a recognised file holds, in words: "214 clients", "1,032 invoices,
/// 3,410 lines, 968 paid".
String _holds(BuildContext context, SwitchFileReading r) {
  final parts = <String>[
    if (r.kind?.slot == 'client')
      _counted(context, 'switch_count_clients', r.clients),
    if (r.kind?.slot == 'invoice') ...[
      _counted(context, 'switch_count_invoices', r.invoices),
      _counted(context, 'switch_count_lines', r.lines),
      if (r.paid > 0)
        context.tr('switch_count_paid', {'count': _n(context, r.paid)}),
      if (r.expenses > 0)
        _counted(context, 'switch_count_expenses', r.expenses),
      if (r.creditNotes > 0)
        _counted(context, 'switch_count_credit_notes', r.creditNotes),
    ],
    if (r.kind?.slot == 'product')
      _counted(context, 'switch_count_products', r.products),
    if (r.kind?.slot == 'expense')
      _counted(context, 'switch_count_expenses', r.expenses),
  ];
  return parts.join(', ');
}

// ── Upload ────────────────────────────────────────────────────────────────

class _UploadStep extends StatelessWidget {
  const _UploadStep({required this.vm});

  final SwitchImportViewModel vm;

  @override
  Widget build(BuildContext context) {
    final steps = _ExportSteps(source: vm.source);
    final files = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FileDropZone(
          key: const ValueKey('switch_drop_zone'),
          allowedExtensions: const ['csv'],
          allowMultiple: true,
          enabled: !vm.sending,
          onFiles: vm.addSources,
        ),
        const SizedBox(height: InSpacing.sm),
        SwitchNote(
          icon: Icons.description_outlined,
          text: context.tr('switch_file_limit'),
        ),
        SizedBox(height: InSpacing.md(context)),
        _FoundCard(vm: vm),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SwitchStepBar(current: 1),
        SizedBox(height: InSpacing.lg(context)),
        LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth < 860) {
              // Files first on a phone: the steps are read once, the list
              // is what changes.
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  files,
                  SizedBox(height: InSpacing.lg(context)),
                  steps,
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: steps),
                SizedBox(width: InSpacing.lg(context)),
                Expanded(child: files),
              ],
            );
          },
        ),
        if (vm.prepareFailure case final f?) ...[
          SizedBox(height: InSpacing.md(context)),
          SwitchNote(
            key: const ValueKey('switch_prepare_failure'),
            warning: true,
            text: f.failure is SwitchOffline
                ? context.tr('switch_prepare_offline')
                : '${context.tr('switch_prepare_failed', {
                        'name': [for (final c in vm.csvFiles) c.name].join(', '),
                      })} '
                      '${_reason(context, f.failure)}',
          ),
        ],
        SizedBox(height: InSpacing.lg(context)),
        _Actions(
          secondaryLabel: context.tr('cancel'),
          onSecondary: vm.preparing ? null : () => context.go(kSwitchRoute),
          primaryKey: const ValueKey('switch_continue'),
          primaryLabel: context.tr('continue'),
          busy: vm.preparing,
          onPrimary: vm.canContinue ? () => unawaited(vm.toCheck()) : null,
        ),
      ],
    );
  }
}

/// "Export from FreshBooks": the numbered exports to make.
class _ExportSteps extends StatelessWidget {
  const _ExportSteps({required this.source});

  final SwitchSource source;

  @override
  Widget build(BuildContext context) {
    // (title, body, optional)
    final steps = switch (source) {
      SwitchSource.wave => const [
        ('switch_wave_customers', 'switch_wave_step_customers', false),
        ('switch_wave_accounting', 'switch_wave_step_accounting', false),
      ],
      SwitchSource.xero => const [
        ('contacts', 'switch_xero_step_contacts', true),
        ('invoices', 'switch_xero_step_invoices', true),
        ('products', 'switch_xero_step_items', true),
      ],
      _ => const [
        ('clients', 'switch_freshbooks_step_clients', false),
        ('invoices', 'switch_freshbooks_step_invoices', false),
        ('products', 'switch_freshbooks_step_items', true),
        ('expenses', 'switch_freshbooks_step_expenses', true),
      ],
    };
    final tokens = context.inTheme;
    return SwitchCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchHeading(
            context.tr('switch_export_from', {'name': source.brandName}),
          ),
          SizedBox(height: InSpacing.md(context)),
          for (var i = 0; i < steps.length; i++)
            Padding(
              padding: const EdgeInsets.only(
                bottom: InSpacing.sm + InSpacing.xs,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // A floor, not a fixed size: large text cut the digit.
                  Container(
                    constraints: const BoxConstraints(
                      minWidth: 26,
                      minHeight: 26,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.accentSoft,
                      borderRadius: BorderRadius.circular(InRadii.r1),
                    ),
                    child: Center(
                      widthFactor: 1,
                      heightFactor: 1,
                      child: Text(
                        '${i + 1}',
                        style: TextStyle(
                          color: tokens.accentInk,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: InSpacing.sm + InSpacing.xs),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          // Xero's are each optional, so none is marked.
                          steps[i].$3 && source != SwitchSource.xero
                              ? '${context.tr(steps[i].$1)} · '
                                    '${context.tr('optional')}'
                              : context.tr(steps[i].$1),
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: tokens.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          context.tr(steps[i].$2),
                          style: TextStyle(
                            fontSize: 13,
                            color: tokens.ink2,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          SwitchNote(text: context.tr(switchSourceNoteKey(source))),
        ],
      ),
    );
  }
}

/// "Found in your files": every file added, what it is and what it holds,
/// or what is wrong with it and the fix; then the files still missing.
class _FoundCard extends StatelessWidget {
  const _FoundCard({required this.vm});

  final SwitchImportViewModel vm;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final files = vm.files;
    final ready = files
        .where((f) => vm.statusOf(f) == SwitchFileStatus.ready)
        .length;
    return SwitchCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.all(InSpacing.lg(context)),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: InSpacing.sm,
              children: [
                SwitchHeading(context.tr('switch_found_in_files')),
                if (files.isNotEmpty)
                  Text(
                    context.tr('switch_files_ready', {
                      'count': '$ready',
                      'total': '${files.length}',
                    }),
                    style: TextStyle(fontSize: 13, color: tokens.ink3),
                  ),
              ],
            ),
          ),
          for (final f in files) ...[
            Divider(height: 1, color: tokens.border),
            _FileRow(vm: vm, file: f),
          ],
          if (vm.reading) ...[
            Divider(height: 1, color: tokens.border),
            Padding(
              padding: EdgeInsets.all(InSpacing.lg(context)),
              child: Row(
                children: [
                  const SwitchButtonSpinner(),
                  const SizedBox(width: InSpacing.sm),
                  Expanded(child: Text(context.tr('switch_reading'))),
                ],
              ),
            ),
          ],
          for (final k in vm.missingOptionalKinds) ...[
            Divider(height: 1, color: tokens.border),
            Padding(
              padding: EdgeInsets.all(InSpacing.lg(context)),
              child: Row(
                children: [
                  Icon(Icons.add, size: 18, color: tokens.ink3),
                  const SizedBox(width: InSpacing.sm),
                  Expanded(
                    child: Text(
                      key: ValueKey('switch_optional_${k.name}'),
                      context.tr('switch_optional_file', {
                        'kind': context.tr(kindLabelKey(k)),
                      }),
                      style: TextStyle(fontSize: 13, color: tokens.ink2),
                    ),
                  ),
                ],
              ),
            ),
          ],
          for (final k in vm.missingKinds) ...[
            Divider(height: 1, color: tokens.border),
            Padding(
              padding: EdgeInsets.all(InSpacing.lg(context)),
              child: Row(
                children: [
                  Icon(Icons.add, size: 18, color: tokens.ink3),
                  const SizedBox(width: InSpacing.sm),
                  Expanded(
                    child: Text(
                      context.tr('switch_missing_file', {
                        'kind': context.tr(kindLabelKey(k)),
                      }),
                      style: TextStyle(fontSize: 13, color: tokens.ink2),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({required this.vm, required this.file});

  final SwitchImportViewModel vm;
  final SwitchUploadedFile file;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final status = vm.statusOf(file);
    final kind = file.reading.kind;
    final kindName = kind == null ? '' : context.tr(kindLabelKey(kind));
    final String detail;
    Widget? fix;
    switch (status) {
      case SwitchFileStatus.ready:
        detail = capitalizeFirstLetter(
          '$kindName · ${_holds(context, file.reading)}',
        );
      case SwitchFileStatus.wrongSource:
        final other = kind!.source;
        // Leaving for another page waits while the files are going up.
        final sending = vm.sending;
        if (other == SwitchSource.other || !switchSourceLive(other)) {
          detail = context.tr('switch_problem_other_app', {'kind': kindName});
          fix = TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(64, 44)),
            onPressed: sending
                ? null
                : () => context.go(switchSourceRoute(SwitchSource.other)),
            child: Text(context.tr('switch_another_app')),
          );
        } else {
          detail = context.tr('switch_problem_wrong_source', {
            'kind': kindName,
            'name': other.brandName,
          });
          fix = TextButton(
            key: ValueKey('switch_to_${other.slug}'),
            style: TextButton.styleFrom(minimumSize: const Size(64, 44)),
            onPressed: sending
                ? null
                : () => context.go(switchSourceRoute(other)),
            child: Text(
              context.tr('switch_switch_to', {'name': other.brandName}),
            ),
          );
        }
      case SwitchFileStatus.notNeeded:
        detail = capitalizeFirstLetter(
          '$kindName · ${context.tr('switch_problem_not_needed')}',
        );
      case SwitchFileStatus.duplicate:
        detail = capitalizeFirstLetter(
          '$kindName · ${context.tr('switch_problem_duplicate')}',
        );
      case SwitchFileStatus.problem:
        detail = switch (file.reading.problem!) {
          SwitchFileProblem.notCsv => context.tr('switch_problem_not_csv'),
          SwitchFileProblem.unreadable => context.tr(
            'switch_problem_unreadable',
          ),
          SwitchFileProblem.tooLarge => context.tr('switch_problem_too_large'),
          SwitchFileProblem.unknownCsv => context.tr('switch_problem_unknown', {
            'name': vm.source.brandName,
          }),
        };
        // FreshBooks' items and expenses exports are never recognised by
        // their columns (they could not be verified): the user says which.
        final assignable = vm.assignableTo(file);
        if (assignable.isNotEmpty) {
          fix = Wrap(
            spacing: InSpacing.sm,
            children: [
              for (final k in assignable)
                TextButton(
                  key: ValueKey('switch_assign_${k.name}'),
                  style: TextButton.styleFrom(minimumSize: const Size(64, 44)),
                  onPressed: vm.busy || vm.preparing
                      ? null
                      : () => vm.assign(file, k),
                  child: Text(
                    context.tr(
                      k.slot == 'product'
                          ? 'switch_assign_products'
                          : 'switch_assign_expenses',
                    ),
                  ),
                ),
            ],
          );
        }
    }
    final ok = status == SwitchFileStatus.ready;
    // Beside the name at a large text size it broke the name inside a word.
    final stacked = MediaQuery.textScalerOf(context).scale(1) >= 1.3;
    final remove = TextButton(
      style: TextButton.styleFrom(minimumSize: const Size(64, 44)),
      onPressed: vm.busy || vm.preparing ? null : () => vm.remove(file),
      child: Text(context.tr('remove')),
    );
    return Padding(
      padding: EdgeInsetsDirectional.only(
        start: InSpacing.lg(context),
        end: InSpacing.sm,
        top: InSpacing.sm,
        bottom: InSpacing.sm,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              Icons.insert_drive_file_outlined,
              size: 20,
              color: tokens.ink3,
            ),
          ),
          const SizedBox(width: InSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  file.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: tokens.ink),
                ),
                const SizedBox(height: 2),
                Text(
                  detail,
                  style: TextStyle(
                    fontSize: 13,
                    color: ok ? tokens.ink2 : tokens.ink,
                  ),
                ),
                ?fix,
                if (stacked) remove,
              ],
            ),
          ),
          if (ok)
            Padding(
              padding: const EdgeInsets.all(InSpacing.sm + InSpacing.xs),
              child: Icon(
                Icons.check_circle,
                size: 20,
                color: tokens.paid,
                semanticLabel: context.tr('switch_ready'),
              ),
            ),
          if (!stacked) remove,
        ],
      ),
    );
  }
}

// ── Check ─────────────────────────────────────────────────────────────────

class _CheckStep extends StatelessWidget {
  const _CheckStep({required this.vm, required this.session});

  final SwitchImportViewModel vm;
  final AuthSession session;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final invoices = vm.invoiceReading;
    final importer = vm.sendsImporterPart;
    final clientFile = importer ? vm.fileForSlot('client') : null;
    final invoiceFile = importer ? vm.fileForSlot('invoice') : null;
    final csv = vm.csvFiles;
    final company = session.currentCompany?.displayName.trim() ?? '';
    final credit = invoices?.creditNotes ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SwitchStepBar(current: 2),
        SizedBox(height: InSpacing.lg(context)),
        SwitchCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SwitchHeading(context.tr('switch_check_title')),
              if (company.isNotEmpty) ...[
                const SizedBox(height: InSpacing.xs),
                Text(
                  context.tr('switch_importing_into', {'company': company}),
                  style: TextStyle(fontSize: 13, color: tokens.ink2),
                ),
              ],
              SizedBox(height: InSpacing.md(context)),
              if (clientFile != null)
                _CountRow(
                  label: context.tr('clients'),
                  value: _counted(
                    context,
                    'switch_count_clients',
                    vm.clientsInFiles,
                  ),
                  fileName: clientFile.name,
                ),
              if (invoiceFile != null)
                _CountRow(
                  label: context.tr('invoices'),
                  value: _holds(context, invoiceFile.reading),
                  fileName: invoiceFile.name,
                ),
              for (final f in csv) _CsvFileReview(vm: vm, file: f),
              SizedBox(height: InSpacing.md(context)),
              SwitchNote(text: context.tr('switch_numbers_kept')),
              for (final (key, text, count) in [
                ('switch_credit_notes', 'switch_xero_credit_notes', credit),
                ('switch_voided', 'switch_xero_voided', invoices?.voided ?? 0),
                ('switch_taxed', 'switch_xero_tax', invoices?.taxed ?? 0),
              ])
                if (count > 0) ...[
                  const SizedBox(height: InSpacing.sm),
                  SwitchNote(
                    key: ValueKey(key),
                    warning: true,
                    text: context.tr(text, {'count': _n(context, count)}),
                  ),
                ],
              const SizedBox(height: InSpacing.sm),
              SwitchNote(
                text: context.tr(switch (vm.source) {
                  SwitchSource.wave => 'switch_not_included_wave',
                  SwitchSource.xero => 'switch_not_included_xero',
                  _ => 'switch_not_included_freshbooks_quotes',
                }),
              ),
              // The generic files go in one request of their own, once the
              // importer's has been accepted.
              if (importer && csv.isNotEmpty) ...[
                const SizedBox(height: InSpacing.sm),
                SwitchNote(
                  key: const ValueKey('switch_parts_order'),
                  text: context.tr('switch_parts_order_freshbooks'),
                ),
              ],
            ],
          ),
        ),
        _ClientCap(clients: vm.clientsInFiles, session: session),
        SizedBox(height: InSpacing.md(context)),
        if (vm.offersSkipReminders)
          _SkipRemindersChoice(vm: vm)
        else
          const _RemindersNote(key: ValueKey('switch_reminders_check')),
        if (vm.failure case final failure?) ...[
          SizedBox(height: InSpacing.md(context)),
          _FailureNote(
            failure: failure,
            othersNotSent: vm.outcomes.length > 1,
            isOwner: session.currentCompany?.isOwner ?? false,
          ),
        ],
        SizedBox(height: InSpacing.lg(context)),
        _Actions(
          secondaryLabel: context.tr('back'),
          onSecondary: vm.busy || vm.locked ? null : vm.backToUpload,
          primaryKey: const ValueKey('switch_import'),
          primaryLabel: context.tr('import'),
          busy: vm.busy,
          // Off for good once an import may have reached the server, and
          // while a required field is unmatched.
          onPrimary: vm.canImport ? () => unawaited(_import(context)) : null,
        ),
      ],
    );
  }

  Future<void> _import(BuildContext context) async {
    final failure = await vm.runImport();
    if (!context.mounted) return;
    // The Free plan's client cap opens the Upgrade dialog, as everywhere.
    if (failure is SwitchRefused) showImportClientLimit(context, failure.error);
  }
}

/// "Clients: 214 clients" over the file it is in. Counts read left to
/// right; a label in Arabic or Hebrew keeps its own direction.
class _CountRow extends StatelessWidget {
  const _CountRow({
    required this.label,
    required this.value,
    required this.fileName,
  });

  final String label;
  final String value;
  final String fileName;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: InSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LtrText(
            '$label: $value',
            keepRtlScript: true,
            style: TextStyle(fontWeight: FontWeight.w500, color: tokens.ink),
          ),
          Text(fileName, style: TextStyle(fontSize: 13, color: tokens.ink3)),
        ],
      ),
    );
  }
}

/// A file going through the generic CSV import: what it holds, how many of
/// its columns the proposed map matched, a required field left unmatched
/// (Import stays off) with its fix, and the mapping review itself, open on
/// request or while a required field is unmatched.
class _CsvFileReview extends StatefulWidget {
  const _CsvFileReview({required this.vm, required this.file});

  final SwitchImportViewModel vm;
  final SwitchUploadedFile file;

  @override
  State<_CsvFileReview> createState() => _CsvFileReviewState();
}

class _CsvFileReviewState extends State<_CsvFileReview> {
  late bool _open =
      widget.vm.planFor(widget.file)?.unmatched.isNotEmpty ?? false;

  @override
  Widget build(BuildContext context) {
    final vm = widget.vm;
    final file = widget.file;
    final plan = vm.planFor(file);
    if (plan == null) return const SizedBox.shrink();
    final tokens = context.inTheme;
    final kind = file.reading.kind!;
    String label(String f) => importFieldLabel(context, f);
    return Padding(
      key: ValueKey('switch_csv_${kind.name}'),
      padding: const EdgeInsets.symmetric(vertical: InSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CountRow(
            label: context.tr(_entityLabelKey(plan.entity)),
            value: _holds(context, file.reading),
            fileName: file.name,
          ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: InSpacing.sm,
            children: [
              Text(
                key: ValueKey('switch_matched_${kind.name}'),
                context.tr('switch_matched_columns', {
                  'count': _n(context, plan.matched),
                  'total': _n(context, plan.columns),
                }),
                style: TextStyle(fontSize: 13, color: tokens.ink2),
              ),
              TextButton(
                key: ValueKey('switch_review_${kind.name}'),
                style: TextButton.styleFrom(minimumSize: const Size(64, 44)),
                onPressed: () => setState(() => _open = !_open),
                child: Text(
                  context.tr(
                    _open ? 'switch_hide_columns' : 'switch_review_columns',
                  ),
                ),
              ),
            ],
          ),
          for (final group in plan.unmatched)
            Padding(
              padding: const EdgeInsets.only(bottom: InSpacing.sm),
              child: SwitchNote(
                key: ValueKey('switch_unmatched_${kind.name}_${group.first}'),
                warning: true,
                text: group.length > 1
                    ? context.tr('switch_map_required_either', {
                        'field': label(group[0]),
                        'other': label(group[1]),
                      })
                    : context.tr('switch_map_required', {
                        'field': label(group[0]),
                      }),
              ),
            ),
          if (kind == SwitchFileKind.freshbooksExpenses &&
              plan.preview.available.contains('expense.client') &&
              !plan.map.containsValue('expense.client'))
            Padding(
              padding: const EdgeInsets.only(bottom: InSpacing.sm),
              child: SwitchNote(
                key: const ValueKey('switch_expenses_no_client'),
                text: context.tr('switch_expenses_no_client', {
                  'field': label('expense.client'),
                }),
              ),
            ),
          if (_open)
            Container(
              padding: const EdgeInsetsDirectional.symmetric(
                horizontal: InSpacing.sm,
              ),
              decoration: BoxDecoration(
                border: Border.all(color: tokens.border),
                borderRadius: BorderRadius.circular(InRadii.r2),
              ),
              child: ImportColumnMapFields(
                key: ValueKey('switch_map_${kind.name}'),
                columns: plan.preview.columns,
                sample: plan.preview.sample,
                available: plan.preview.available,
                map: plan.map,
                enabled: !vm.busy && !vm.locked,
                fieldLabel: label,
                hideFieldsMappedElsewhere: true,
                onChanged: (column, field) => vm.setColumn(file, column, field),
              ),
            ),
        ],
      ),
    );
  }
}

/// The Free plan's client cap, said before Import when it applies: how many
/// this import brings, against the cap and the clients already here.
class _ClientCap extends StatelessWidget {
  const _ClientCap({required this.clients, required this.session});

  final int clients;
  final AuthSession session;

  @override
  Widget build(BuildContext context) {
    final usage = context.watch<ClientUsage?>();
    final limit = usage?.limit ?? freePlanClientLimit(session);
    if (limit == null) return const SizedBox.shrink();
    final used = usage?.quota?.used;
    final over = used == null ? clients > limit : used + clients > limit;
    final params = {
      'count': _n(context, clients),
      'limit': _n(context, limit),
      'used': _n(context, used ?? 0),
    };
    final text = over
        ? context.tr(
            used == null
                ? 'switch_client_cap_over_unknown'
                : 'switch_client_cap_over',
            params,
          )
        : context.tr(
            used == null ? 'switch_client_cap_unknown' : 'switch_client_cap_ok',
            params,
          );
    final withheld = purchasesWithheld(context, session: session);
    return Padding(
      padding: EdgeInsets.only(top: InSpacing.md(context)),
      child: SwitchNote(
        key: const ValueKey('switch_client_cap'),
        icon: Icons.people_outline,
        warning: over,
        text: text,
        trailing: over && !withheld
            ? TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(64, 44)),
                onPressed: () => unawaited(launchUpgrade(context)),
                child: Text(context.tr('upgrade')),
              )
            : null,
      ),
    );
  }
}

/// "Don't schedule reminders for imported invoices", on by default, where
/// the server takes `skip_reminders`. A one-time clear: a later edit or a
/// change to the reminder settings schedules them again, so nothing here
/// ever asks the server to reschedule them.
class _SkipRemindersChoice extends StatelessWidget {
  const _SkipRemindersChoice({required this.vm});

  final SwitchImportViewModel vm;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Material(
      color: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(InRadii.r3),
        side: BorderSide(color: tokens.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: SwitchListTile(
        key: const ValueKey('switch_skip_reminders'),
        value: vm.skipReminders,
        onChanged: vm.busy ? null : (v) => vm.skipReminders = v,
        title: Text(context.tr('switch_skip_reminders')),
        subtitle: Text(context.tr('switch_skip_reminders_help')),
      ),
    );
  }
}

/// Reminders: the import emails no one, but the company's reminders apply to
/// unpaid imported invoices, and the app can't turn that off per import.
class _RemindersNote extends StatelessWidget {
  const _RemindersNote({super.key, this.skipped = false, this.after = false});

  /// The import was sent with `skip_reminders`.
  final bool skipped;

  /// Shown on Result, once the import is sent: no "before you import".
  final bool after;

  @override
  Widget build(BuildContext context) => SwitchNote(
    icon: Icons.notifications_none_outlined,
    text: context.tr(
      skipped
          ? 'switch_reminders_skipped'
          : after
          ? 'switch_reminders_after'
          : 'switch_reminders_note',
    ),
  );
}

class _FailureNote extends StatelessWidget {
  const _FailureNote({
    required this.failure,
    required this.isOwner,
    this.othersNotSent = false,
  });

  final SwitchImportFailure failure;

  /// Other files were waiting behind this one, and none was sent.
  final bool othersNotSent;

  /// Only the owner gets the email a "Wait for the email" speaks of.
  final bool isOwner;

  @override
  Widget build(BuildContext context) {
    final text = switch (failure) {
      SwitchOffline() => context.tr('switch_error_offline'),
      SwitchOutcomeUnknown(:final dropped) => context.tr(
        dropped ? 'switch_error_unknown' : 'switch_error_may_have_started',
      ),
      SwitchRefused(:final error) => _refusal(context, error),
    };
    return Semantics(
      container: true,
      liveRegion: true,
      child: SwitchNote(
        key: const ValueKey('switch_failure'),
        warning: true,
        text: [
          text,
          if (failure is SwitchOutcomeUnknown && !isOwner)
            context.tr('switch_email_to_owner'),
          if (othersNotSent) context.tr('switch_others_not_sent'),
        ].join(' '),
      ),
    );
  }

  String _refusal(BuildContext context, Object e) {
    if (e is DemoModeException) return context.tr('not_available');
    final lead = context.tr('switch_error_refused');
    final why = _serverWords(e);
    return why.isEmpty ? lead : '$lead $why';
  }
}

/// The server's own words for a refusal, or ''.
String _serverWords(Object e) {
  if (e is ValidationException) {
    final flat = e.fieldErrors.values
        .expand((v) => v)
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .join(' · ');
    if (flat.isNotEmpty) return flat;
  }
  if (e is ApiException && e.message.trim().isNotEmpty) {
    return e.message.trim();
  }
  return '';
}

/// Why a preparation or a part failed, in a sentence or none.
String _reason(BuildContext context, SwitchImportFailure f) => switch (f) {
  SwitchOffline() => context.tr('switch_prepare_offline'),
  SwitchOutcomeUnknown() => context.tr('switch_error_may_have_started'),
  SwitchRefused(:final error) =>
    error is DemoModeException
        ? context.tr('not_available')
        : _serverWords(error),
};

// ── Result ────────────────────────────────────────────────────────────────

class _ResultStep extends StatelessWidget {
  const _ResultStep({required this.vm, required this.session});

  final SwitchImportViewModel vm;
  final AuthSession session;

  @override
  Widget build(BuildContext context) {
    final status = vm.followsStatus && !vm.statusGone ? vm.status : null;
    final following = vm.followsStatus && !vm.statusGone;
    final state = status?.state;
    // The server emails the company's owner, whoever ran the import.
    final owner = session.currentCompany?.isOwner ?? false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SwitchStepBar(current: 3),
        SizedBox(height: InSpacing.lg(context)),
        if (!following)
          _Banner(
            key: const ValueKey('switch_banner_started'),
            tone: _Tone.good,
            title: context.tr('switch_started_title'),
            body: context.tr(
              owner ? 'switch_started_body' : 'switch_email_to_owner',
            ),
          )
        else if (state == ImportState.completed)
          _Banner(
            key: const ValueKey('switch_banner_finished'),
            tone: _Tone.good,
            title: context.tr('switch_finished_title'),
            body: context.tr(
              owner ? 'switch_finished_body' : 'switch_email_to_owner',
            ),
          )
        else if (state == ImportState.failed)
          _Banner(
            key: const ValueKey('switch_banner_failed'),
            tone: _Tone.bad,
            title: context.tr('switch_failed_title'),
            body: context.tr(
              owner ? 'switch_failed_body' : 'switch_email_to_owner',
            ),
          )
        else
          _Banner(
            key: const ValueKey('switch_banner_running'),
            tone: _Tone.busy,
            title: context.tr(
              state == ImportState.running
                  ? 'switch_status_running'
                  : 'switch_status_queued',
            ),
            body: context.tr(
              owner ? 'switch_status_body' : 'switch_email_to_owner',
            ),
          ),
        if (vm.outcomes.length > 1) ...[
          SizedBox(height: InSpacing.md(context)),
          _PartsCard(outcomes: vm.outcomes),
        ],
        SizedBox(height: InSpacing.md(context)),
        if (!following)
          _ArrivedCard(vm: vm)
        else if (state == ImportState.completed) ...[
          _CreatedCard(status: status!),
          if (status.errorCounts.values.any((n) => n > 0)) ...[
            SizedBox(height: InSpacing.md(context)),
            _NotImportedCard(status: status),
          ],
        ],
        SizedBox(height: InSpacing.md(context)),
        _RemindersNote(
          key: const ValueKey('switch_reminders_result'),
          skipped: vm.remindersSkipped,
          after: true,
        ),
        SizedBox(height: InSpacing.md(context)),
        SwitchCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.all(InSpacing.lg(context)),
                child: SwitchHeading(context.tr('switch_next_steps')),
              ),
              _NextStep(
                icon: Icons.palette_outlined,
                title: context.tr('switch_next_design'),
                body: context.tr('switch_next_design_body'),
                route: '/settings/invoice_design',
              ),
              _NextStep(
                icon: Icons.credit_card_outlined,
                title: context.tr('switch_next_payments'),
                body: context.tr('switch_next_payments_body'),
                route: '/settings/online_payments',
              ),
              _NextStep(
                icon: Icons.notifications_none_outlined,
                title: context.tr('switch_next_reminders_review'),
                body: context.tr('switch_next_reminders_review_body'),
                route: '/settings/templates_and_reminders',
              ),
            ],
          ),
        ),
        SizedBox(height: InSpacing.lg(context)),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: FilledButton(
            key: const ValueKey('switch_done'),
            style: FilledButton.styleFrom(minimumSize: const Size(120, 44)),
            onPressed: () => context.go('/settings/import_export'),
            child: Text(context.tr('done')),
          ),
        ),
      ],
    );
  }
}

/// Each part the import sent, or didn't, and where it ended up: the
/// source's importer call, then each generic CSV file, in order.
class _PartsCard extends StatelessWidget {
  const _PartsCard({required this.outcomes});

  final List<SwitchPartOutcome> outcomes;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return SwitchCard(
      key: const ValueKey('switch_parts'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchHeading(context.tr('switch_parts_title')),
          for (final (i, o) in outcomes.indexed) ...[
            SizedBox(height: InSpacing.md(context)),
            Row(
              key: ValueKey('switch_part_$i'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(
                    o.state == SwitchPartState.started
                        ? Icons.check_circle
                        : Icons.warning_amber_rounded,
                    size: 20,
                    color: o.state == SwitchPartState.started
                        ? tokens.paid
                        : tokens.warning,
                  ),
                ),
                const SizedBox(width: InSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        capitalizeFirstLetter(
                          [for (final k in o.kinds) context.tr(kindLabelKey(k))]
                              .join(', '),
                        ),
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: tokens.ink,
                        ),
                      ),
                      Text(
                        _partText(context, o),
                        style: TextStyle(fontSize: 13, color: tokens.ink2),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  static String _partText(BuildContext context, SwitchPartOutcome o) {
    switch (o.state) {
      case SwitchPartState.started:
        return context.tr('switch_part_started');
      case SwitchPartState.unknown:
        return context.tr('switch_part_unknown');
      case SwitchPartState.notSent:
        return context.tr('switch_part_not_sent');
      case SwitchPartState.refused:
        final why = o.failure == null ? '' : _reason(context, o.failure!);
        final lead = context.tr('switch_part_refused');
        return why.isEmpty ? lead : '$lead $why';
    }
  }
}

enum _Tone { good, busy, bad }

/// The Result's headline: started, importing, finished or failed.
class _Banner extends StatelessWidget {
  const _Banner({
    super.key,
    required this.tone,
    required this.title,
    required this.body,
  });

  final _Tone tone;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final (bg, fg, icon) = switch (tone) {
      _Tone.good => (tokens.paidSoft, tokens.paid, Icons.check_circle),
      _Tone.busy => (tokens.sentSoft, tokens.sent, Icons.sync),
      _Tone.bad => (
        tokens.warningSoft,
        tokens.warning,
        Icons.warning_amber_rounded,
      ),
    };
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        padding: EdgeInsets.all(InSpacing.lg(context)),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(InRadii.r3),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: fg),
            const SizedBox(width: InSpacing.sm + InSpacing.xs),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SwitchHeading(title),
                  const SizedBox(height: InSpacing.xs),
                  Text(body, style: TextStyle(color: tokens.ink2, height: 1.4)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A server that can't report the import: what arrived, read back from the
/// list totals once it lands. Best effort.
class _ArrivedCard extends StatelessWidget {
  const _ArrivedCard({required this.vm});

  final SwitchImportViewModel vm;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final arrived = vm.arrived;
    final anyCounted = vm.countedEntities.any(vm.counts);
    final notCounted = [
      for (final e in vm.countedEntities)
        if (!vm.counts(e)) e,
    ];
    final String? line = !anyCounted
        ? (vm.readBackOver ? context.tr('switch_counts_unavailable') : null)
        : arrived.isNotEmpty
        ? null
        : context.tr(
            vm.readBackOver
                ? 'switch_arrived_none_yet'
                : 'switch_arrived_waiting',
          );
    TextStyle small() => TextStyle(fontSize: 13, color: tokens.ink2);
    return SwitchCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchHeading(
            context.tr(
              vm.landed ? 'switch_arrived_done' : 'switch_arrived_title',
            ),
          ),
          SizedBox(height: InSpacing.md(context)),
          if (line != null) Text(line, style: small()),
          if (arrived.isNotEmpty)
            Wrap(
              spacing: InSpacing.md(context),
              runSpacing: InSpacing.md(context),
              children: [
                for (final e in vm.countedEntities)
                  if (arrived[e] case final n?)
                    _CountTile(
                      key: ValueKey('switch_arrived_${e.name}'),
                      label: context.tr(e.labelKey),
                      value: _n(context, n),
                    ),
              ],
            ),
          // A kind whose total couldn't be read before Import claims no
          // number.
          if (anyCounted && notCounted.isNotEmpty) ...[
            const SizedBox(height: InSpacing.sm),
            Text(
              key: const ValueKey('switch_not_counted'),
              context.tr('switch_not_counted', {
                'kinds': [
                  for (final e in notCounted) context.tr(e.labelKey),
                ].join(', '),
              }),
              style: small(),
            ),
          ],
          if (anyCounted) ...[
            const SizedBox(height: InSpacing.sm),
            Text(context.tr('switch_arrived_readback_note'), style: small()),
          ],
        ],
      ),
    );
  }
}

/// The server's own count of what the import created (`entity_count`,
/// plural keys such as `clients`).
class _CreatedCard extends StatelessWidget {
  const _CreatedCard({required this.status});

  final ImportStatus status;

  @override
  Widget build(BuildContext context) {
    return SwitchCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchHeading(context.tr('switch_arrived_done')),
          SizedBox(height: InSpacing.md(context)),
          Wrap(
            spacing: InSpacing.md(context),
            runSpacing: InSpacing.md(context),
            children: [
              for (final e in _plural(status.created).entries)
                _CountTile(
                  key: ValueKey('switch_created_${e.key}'),
                  label: context.tr(e.key),
                  value: _n(context, e.value),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// [created] under plural keys: Wave files an empty expenses run under
/// `expense`.
Map<String, int> _plural(Map<String, int> created) {
  final out = <String, int>{};
  for (final e in created.entries) {
    final k = e.key.endsWith('s') ? e.key : '${e.key}s';
    out[k] = (out[k] ?? 0) + e.value;
  }
  return out;
}

/// The rows the server refused, per entity, with its reasons ("Client
/// already exists"), each reason once with how often it came.
class _NotImportedCard extends StatelessWidget {
  const _NotImportedCard({required this.status});

  final ImportStatus status;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return SwitchCard(
      key: const ValueKey('switch_not_imported'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchHeading(context.tr('switch_not_imported')),
          for (final e in status.errorCounts.entries)
            if (e.value > 0) ...[
              SizedBox(height: InSpacing.md(context)),
              Text(
                '${context.tr(e.key)}: ${_n(context, e.value)}',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: tokens.ink,
                ),
              ),
              for (final reason in _reasons(status.errors[e.key]))
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    reason.$2 > 1
                        ? '${reason.$1} (${_n(context, reason.$2)})'
                        : reason.$1,
                    style: TextStyle(fontSize: 13, color: tokens.ink2),
                  ),
                ),
            ],
        ],
      ),
    );
  }

  /// Each distinct reason with how often it came, most common first; five
  /// at most.
  static List<(String, int)> _reasons(List<String>? errors) {
    final counts = <String, int>{};
    for (final r in errors ?? const <String>[]) {
      counts[r] = (counts[r] ?? 0) + 1;
    }
    final list = [for (final e in counts.entries) (e.key, e.value)]
      ..sort((a, b) => b.$2.compareTo(a.$2));
    return list.take(5).toList();
  }
}

class _CountTile extends StatelessWidget {
  const _CountTile({super.key, required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 120),
      child: Container(
        padding: const EdgeInsets.all(InSpacing.sm + InSpacing.xs),
        decoration: BoxDecoration(
          border: Border.all(color: tokens.border),
          borderRadius: BorderRadius.circular(InRadii.r2),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: TextStyle(fontSize: 13, color: tokens.ink2)),
            const SizedBox(height: InSpacing.xs),
            LtrText(
              value,
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w600,
                color: tokens.ink,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NextStep extends StatelessWidget {
  const _NextStep({
    required this.icon,
    required this.title,
    required this.body,
    required this.route,
  });

  final IconData icon;
  final String title;
  final String body;
  final String route;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: () => context.go(route),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: InSpacing.lg(context),
              vertical: InSpacing.sm + InSpacing.xs,
            ),
            child: Row(
              children: [
                Icon(icon, color: tokens.ink2),
                const SizedBox(width: InSpacing.sm + InSpacing.xs),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: tokens.ink,
                        ),
                      ),
                      Text(
                        body,
                        style: TextStyle(fontSize: 13, color: tokens.ink2),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, color: tokens.ink3),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Cancel or Back beside the primary, as every paired action is.
class _Actions extends StatelessWidget {
  const _Actions({
    required this.secondaryLabel,
    required this.onSecondary,
    required this.primaryKey,
    required this.primaryLabel,
    required this.onPrimary,
    this.busy = false,
  });

  final String secondaryLabel;
  final VoidCallback? onSecondary;
  final Key primaryKey;
  final String primaryLabel;
  final VoidCallback? onPrimary;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    // Side by side; one under the other where a label would not fit its half.
    return SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.end,
        spacing: InSpacing.md(context),
        runSpacing: InSpacing.sm,
        children: [
          OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, 44)),
            onPressed: onSecondary,
            child: Text(secondaryLabel),
          ),
          FilledButton(
            key: primaryKey,
            style: FilledButton.styleFrom(minimumSize: const Size(120, 44)),
            onPressed: onPrimary,
            child: busy
                ? Semantics(
                    label: primaryLabel,
                    child: const SwitchButtonSpinner(),
                  )
                : Text(primaryLabel),
          ),
        ],
      ),
    );
  }
}
