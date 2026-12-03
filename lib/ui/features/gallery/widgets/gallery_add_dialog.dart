import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/company_settings.dart';
import 'package:admin/data/models/domain/design.dart';
import 'package:admin/data/models/domain/group_setting.dart';
import 'package:admin/data/models/gallery/gallery_models.dart';
import 'package:admin/data/repositories/gallery_import_repository.dart';
import 'package:admin/data/services/gallery/gallery_client.dart';
import 'package:admin/data/static/built_in_designs_catalog.dart';
import 'package:admin/domain/gallery/gallery_add.dart';
import 'package:admin/domain/gallery/gallery_by_hand.dart';
import 'package:admin/domain/gallery/gallery_presentation.dart';
import 'package:admin/domain/upgrade/upgrade_launcher.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/utils/external_url.dart';
import 'package:admin/ui/core/widgets/client_picker_field.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/core/widgets/searchable_dropdown_field.dart';
import 'package:admin/ui/features/gallery/view_models/gallery_add_view_model.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_add_by_hand_dialog.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_card.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_preview_image.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_share_sheet.dart'
    show mayShareToGallery;
import 'package:admin/ui/features/settings/widgets/plan_gate_banner.dart'
    show openUpgradeFlow;
import 'package:admin/ui/features/settings/widgets/settings_field_bindings.dart';

/// Use the in-memory stand-in for the server's gallery endpoints, to see and
/// try the confirm dialog before PR A ships:
/// `--dart-define=IN_GALLERY_FAKE_IMPORT=true`.
const bool kGalleryFakeImport = bool.fromEnvironment('IN_GALLERY_FAKE_IMPORT');

FakeGalleryImportRepository? _fake;

/// One server repository per server: what one says about the gallery
/// endpoints says nothing about the next one signed in to.
final Map<String, ServerGalleryImportRepository> _serverRepos = {};

/// An Add already starting: a second tap waits for it rather than opening a
/// second dialog.
bool _starting = false;

/// Add, from an item or a set page: the confirm dialog when this server can
/// add from the gallery, the by-hand steps when it can't (PLAN 5a).
Future<void> startGalleryAdd(
  BuildContext context, {
  required List<GalleryItem> items,
  GallerySet? set,
}) async {
  if (_starting) return;
  Future<void> byHand() => set != null
      ? showGallerySetByHandDialog(context, set: set)
      : showGalleryAddByHandDialog(context, item: items.single);
  final services = context.read<Services?>();
  // No server to ask (a test harness): the by-hand steps.
  if (services == null) return byHand();
  final session = services.auth.session.value;
  final repo = kGalleryFakeImport
      ? _fake ??= FakeGalleryImportRepository(
          currentValuesOf: (level) => _localCurrentValues(services, level),
        )
      : _serverRepos[session?.baseUrl ?? ''] ??= ServerGalleryImportRepository(
          services.apiClient,
        );
  _starting = true;
  try {
    await _start(
      context,
      services,
      repo,
      items: items,
      set: set,
      byHand: byHand,
    );
  } finally {
    // Held until the dialog is gone, so a second tap never opens another.
    _starting = false;
  }
}

Future<void> _start(
  BuildContext context,
  Services services,
  GalleryImportRepository repo, {
  required List<GalleryItem> items,
  required GallerySet? set,
  required Future<void> Function() byHand,
}) async {
  final session = services.auth.session.value;
  // The server is asked once per server; the first time can take a moment,
  // so say so.
  final supported = await _withProgress(
    context,
    repo.isSupported().timeout(
      const Duration(seconds: 10),
      onTimeout: () => null,
    ),
  );
  if (!context.mounted) return;
  if (supported == null) {
    // No answer is not "can't": say the server didn't answer.
    Notify.capture(context)?.error(context.tr('gallery_add_offline'));
    return;
  }
  if (!supported) return byHand();
  if (repo is FakeGalleryImportRepository) {
    items.forEach(repo.knowItem);
  }
  final companyId = session?.currentCompanyId ?? '';
  final vm = GalleryAddViewModel(
    items: items,
    repository: repo,
    canAdd: mayShareToGallery(context),
    setId: set?.id,
    setName: set?.name,
    serverVersion: services.serverVersion.value,
  );
  unawaited(vm.load());
  final company = companyId.isEmpty
      ? null
      : await services.company.get(companyId);
  final formatter = companyId.isEmpty
      ? null
      : await services.formatterFor(companyId);
  if (!context.mounted) {
    vm.dispose();
    return;
  }
  await showDialog<void>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    builder: (_) => GalleryAddDialog(
      vm: vm,
      companyName: company?.settings.name ?? '',
      companyId: companyId,
      attachPdfOff: company?.settings.pdfEmailAttachment != true,
      companyIsEnglish: _isEnglish(company?.settings.languageId),
      purchasesWithheld: purchasesWithheld(context, listen: false),
      isHosted: session?.isHosted ?? false,
      formatDate: formatter == null
          ? _isoDate
          : (d) => formatter.date(d.toLocal().toIso8601String()),
    ),
  );
  vm.dispose();
}

/// English: the server's two English languages (`LanguageSeeder`: 1 United
/// States, 20 United Kingdom), or unset (the default, English).
bool _isEnglish(String? languageId) =>
    languageId == null || const {'', '1', '20'}.contains(languageId);

/// [work], with a barrier-dismissal-proof spinner over the page while it
/// runs longer than a moment.
Future<T> _withProgress<T>(BuildContext context, Future<T> work) async {
  var shown = false;
  final navigator = Navigator.of(context, rootNavigator: true);
  final timer = Timer(const Duration(milliseconds: 300), () {
    if (!context.mounted) return;
    shown = true;
    unawaited(
      showDialog<void>(
        context: context,
        anchorPoint: foldAnchorPoint(context),
        barrierDismissible: false,
        builder: (_) => const PopScope(
          canPop: false,
          child: Center(child: CircularProgressIndicator()),
        ),
      ),
    );
  });
  try {
    return await work;
  } finally {
    timer.cancel();
    if (shown) navigator.pop();
  }
}

/// What each target uses now at [level], read from this device's copy of the
/// settings — the fake's stand-in for the server's answer. A level without
/// its own value says where the value comes from.
Future<Map<GalleryUseTarget, String>> _localCurrentValues(
  Services services,
  GalleryLevel level,
) async {
  final companyId = services.auth.session.value?.currentCompanyId;
  if (companyId == null) return const {};
  final company = await services.company.get(companyId);
  final designs = await services.designs.watchAll(companyId: companyId).first;
  final names = <String, String>{
    for (final d in kBuiltInDesigns) d.id: d.name,
    for (final Design d in designs) d.id: d.name,
  };
  final settings = company?.settings ?? const CompanySettings();
  Map<String, dynamic>? own;
  Map<String, dynamic>? group;
  switch (level) {
    case GalleryCompanyLevel():
      break;
    case GalleryGroupLevel(:final id):
      own = await _groupSettings(services, companyId, id);
    case GalleryClientLevel(:final id):
      final client = await services.clients
          .watch(companyId: companyId, id: id)
          .first;
      own = client?.settings;
      final groupId = client?.groupSettingsId ?? '';
      if (groupId.isNotEmpty) {
        group = await _groupSettings(services, companyId, groupId);
      }
  }
  String label(GalleryUseTarget t, Object? value) {
    final v = value?.toString() ?? '';
    return switch (t) {
      GalleryUseTarget.email => v.isEmpty ? 'plain' : v,
      GalleryUseTarget.portal => v.trim().isEmpty ? '' : 'custom_css',
      _ => v.isEmpty ? '' : (names[v] ?? v),
    };
  }

  return {
    for (final t in GalleryUseTarget.values)
      t: switch ((own?[t.settingKey], group?[t.settingKey])) {
        (final Object o, _) when '$o'.isNotEmpty => label(t, o),
        (_, final Object g) when '$g'.isNotEmpty => '${label(t, g)}\u0000group',
        _ =>
          level is GalleryCompanyLevel
              ? label(t, settingsBindingOf(t.settingKey).read(settings))
              : '${label(t, settingsBindingOf(t.settingKey).read(settings))}'
                    '\u0000company',
      },
  };
}

Future<Map<String, dynamic>?> _groupSettings(
  Services services,
  String companyId,
  String id,
) async {
  final groups = await services.groupSettings
      .watchAll(companyId: companyId)
      .first;
  for (final g in groups) {
    if (g.id == id) return g.settings;
  }
  return null;
}

String _isoDate(DateTime d) => d.toLocal().toIso8601String().substring(0, 10);

/// The confirm dialog (PLAN 3h).
class GalleryAddDialog extends StatelessWidget {
  const GalleryAddDialog({
    super.key,
    required this.vm,
    required this.companyName,
    required this.companyId,
    required this.attachPdfOff,
    required this.companyIsEnglish,
    required this.purchasesWithheld,
    required this.isHosted,
    this.formatDate = _isoDate,
  });

  final GalleryAddViewModel vm;

  /// A date in the company's format (`Formatter.date`).
  final String Function(DateTime) formatDate;
  final String companyName;
  final String companyId;
  final bool attachPdfOff;
  final bool companyIsEnglish;
  final bool purchasesWithheld;
  final bool isHosted;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) {
        final t = context.inTheme;
        return PopScope(
          canPop: vm.phase != GalleryAddPhase.adding,
          child: AlertDialog(
            titlePadding: const EdgeInsetsDirectional.fromSTEB(24, 22, 16, 0),
            title: _Header(vm: vm),
            content: SizedBox(
              width: 760,
              child: SingleChildScrollView(
                child: DefaultTextStyle.merge(
                  style: TextStyle(color: t.ink2, height: 1.45),
                  child: _body(context),
                ),
              ),
            ),
            actions: [_footer(context)],
          ),
        );
      },
    );
  }

  Widget _body(BuildContext context) {
    switch (vm.phase) {
      case GalleryAddPhase.loading:
        return const Padding(
          padding: EdgeInsets.symmetric(vertical: 48),
          child: Center(child: CircularProgressIndicator()),
        );
      case GalleryAddPhase.failed:
        return _Line(
          icon: Icons.cloud_off_outlined,
          tone: _Tone.muted,
          text: context.tr(
            vm.failure == 'network'
                ? 'gallery_add_offline'
                : 'gallery_add_failed',
          ),
        );
      case GalleryAddPhase.done:
        return _Outcome(vm: vm, companyName: companyName);
      case GalleryAddPhase.ready:
      case GalleryAddPhase.adding:
        final already = vm.alreadyAdded;
        if (already != null) {
          return _AlreadyAdded(vm: vm, added: already, formatDate: formatDate);
        }
        return LayoutBuilder(
          builder: (context, c) {
            final form = _Form(
              vm: vm,
              companyName: companyName,
              companyId: companyId,
              attachPdfOff: attachPdfOff,
              companyIsEnglish: companyIsEnglish,
            );
            if (c.maxWidth < 620) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Preview(vm: vm, height: 220),
                  const SizedBox(height: 16),
                  form,
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 250, child: _Preview(vm: vm, height: 330)),
                const SizedBox(width: 24),
                Expanded(child: form),
              ],
            );
          },
        );
    }
  }

  Widget _footer(BuildContext context) {
    final t = context.inTheme;
    final close = OutlinedButton(
      style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
      // While adding, closing would hide the outcome and its Undo: the add
      // goes on regardless.
      onPressed: vm.phase == GalleryAddPhase.adding
          ? null
          : () => Navigator.of(context).pop(),
      child: Text(
        context.tr(vm.phase == GalleryAddPhase.done ? 'done' : 'cancel'),
      ),
    );
    Widget row(List<Widget> children) => Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: InSpacing.md(context),
      runSpacing: 8,
      children: children,
    );
    switch (vm.phase) {
      case GalleryAddPhase.loading:
        return row([close]);
      case GalleryAddPhase.failed:
        return row([
          close,
          PrimaryDialogAction(label: context.tr('retry'), onPressed: vm.load),
        ]);
      case GalleryAddPhase.done:
        final canUndo = vm.canUndo && !vm.undone;
        return row([
          if (canUndo)
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
              onPressed: vm.undoing ? null : vm.undo,
              icon: const Icon(Icons.undo, size: 18),
              label: Text(context.tr('gallery_add_undo')),
            ),
          if (vm.added.isNotEmpty && !vm.undone)
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
              onPressed: () => _openWhereAdded(context, vm),
              child: Text(context.tr('gallery_add_open_it')),
            ),
          PrimaryDialogAction(
            label: context.tr('done'),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ]);
      case GalleryAddPhase.ready:
      case GalleryAddPhase.adding:
        if (vm.alreadyAdded != null) {
          return row([
            close,
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
              onPressed: () => _openWhereAdded(context, vm),
              child: Text(context.tr('gallery_add_open_it')),
            ),
            PrimaryDialogAction(
              label: context.tr('gallery_add_another_copy'),
              onPressed: vm.addAnotherCopy,
              showEnterHint: false,
            ),
          ]);
        }
        final block = vm.block;
        if (block != null) {
          return Row(
            children: [
              Expanded(
                child: _Block(
                  block: block,
                  vm: vm,
                  companyName: companyName,
                  isHosted: isHosted,
                ),
              ),
              const SizedBox(width: 12),
              close,
              if (block == GalleryAddBlock.proRequired && !purchasesWithheld)
                Padding(
                  padding: EdgeInsetsDirectional.only(
                    start: InSpacing.md(context),
                  ),
                  child: PrimaryDialogAction(
                    label: context.tr('upgrade'),
                    onPressed: () => unawaited(openUpgradeFlow(context)),
                    showEnterHint: false,
                  ),
                ),
            ],
          );
        }
        final fixed = vm.chosen.any(
          (i) =>
              i.fields == GalleryFields.fixed ||
              (i.fields == null && i.kind == GalleryKind.template),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Shown prominently, right above Add, only when it applies
            // (PLAN 3h).
            if (fixed)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: t.accentSoft,
                  borderRadius: BorderRadius.circular(InRadii.r2),
                ),
                child: Text(
                  context.tr('gallery_add_fields_fixed'),
                  style: TextStyle(color: t.accentInk),
                ),
              ),
            row([
              close,
              PrimaryDialogAction(
                label: context.tr(vm.isSet ? 'gallery_add_set_button' : 'add'),
                icon: Icons.add,
                busy: vm.phase == GalleryAddPhase.adding,
                enabled: vm.canSubmit,
                showEnterHint: vm.canSubmit,
                onPressed: vm.submit,
              ),
            ]),
          ],
        );
    }
  }
}

/// Where the copy can be seen: Custom Designs, Email Settings, or the
/// portal's Customize tab.
void _openWhereAdded(BuildContext context, GalleryAddViewModel vm) {
  // What was added, not what was offered: a set's first item may have been
  // refused. Designs first — they're what Custom Designs shows.
  final kinds = {
    for (final r in vm.added.isEmpty ? vm.results : vm.added)
      ?vm.itemOf(r.id)?.kind,
  };
  final route =
      kinds.any((k) => k == GalleryKind.design || k == GalleryKind.template)
      ? '/settings/invoice_design/custom_designs'
      : kinds.contains(GalleryKind.emailStyle)
      ? '/settings/email_settings'
      : kinds.contains(GalleryKind.portalStyle)
      ? '/settings/client_portal/customize'
      : '/settings/invoice_design/custom_designs';
  Navigator.of(context).pop();
  context.go(route);
}

class _Header extends StatelessWidget {
  const _Header({required this.vm});

  final GalleryAddViewModel vm;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final single = vm.isSet ? null : vm.items.single;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.tr('gallery_add_title_from'),
                style: TextStyle(fontSize: 12.5, color: t.ink3),
              ),
              const SizedBox(height: 2),
              Semantics(
                header: true,
                headingLevel: 1,
                child: Text(
                  single?.name ??
                      context.tr('gallery_set_name', {
                        'name': vm.setName ?? '',
                      }),
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                    color: t.ink,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (single != null) ...[
                    Text(
                      context.tr('gallery_by', {'name': single.creator.name}),
                      style: TextStyle(fontSize: 13, color: t.ink2),
                    ),
                    if (single.creator.official)
                      Icon(Icons.verified_outlined, size: 15, color: t.accent),
                    Text('·', style: TextStyle(color: t.ink4)),
                    Text(
                      context.tr('gallery_version_n', {
                        'version': '${single.version}',
                      }),
                      style: TextStyle(fontSize: 13, color: t.ink2),
                    ),
                    Text('·', style: TextStyle(color: t.ink4)),
                  ],
                  Icon(Icons.verified_user_outlined, size: 15, color: t.ink3),
                  Text(
                    context.tr('gallery_safety_checked'),
                    style: TextStyle(fontSize: 13, color: t.ink3),
                  ),
                ],
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: context.tr('close'),
          onPressed: vm.phase == GalleryAddPhase.adding
              ? null
              : () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close),
        ),
      ],
    );
  }
}

class _Preview extends StatelessWidget {
  const _Preview({required this.vm, required this.height});

  final GalleryAddViewModel vm;
  final double height;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final url = vm.preview?.imageUrl;
    final first = vm.items.first;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: height,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: t.surfaceAlt,
            border: Border.all(color: t.border),
            borderRadius: BorderRadius.circular(InRadii.r2),
          ),
          child: url == null
              ? Center(
                  // Loading, or nothing to show (it failed, or the item has
                  // no image): never a spinner that can't end.
                  child: vm.preview == null && !vm.previewFailed
                      ? const CircularProgressIndicator()
                      : Icon(Icons.image_not_supported_outlined, color: t.ink4),
                )
              : DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.white, // paper — white in dark mode too
                    boxShadow: t.shadow1,
                  ),
                  child: GalleryPreviewImage(
                    preview: GalleryPreview(page: 1, url: url),
                    fit: BoxFit.contain,
                    semanticLabel: context.tr('gallery_preview_of', {
                      'name': first.name,
                    }),
                  ),
                ),
        ),
        const SizedBox(height: 8),
        Text(
          context.tr('gallery_add_preview_note'),
          style: TextStyle(fontSize: 12, color: t.ink3),
        ),
      ],
    );
  }
}

class _Form extends StatelessWidget {
  const _Form({
    required this.vm,
    required this.companyName,
    required this.companyId,
    required this.attachPdfOff,
    required this.companyIsEnglish,
  });

  final GalleryAddViewModel vm;
  final String companyName;
  final String companyId;
  final bool attachPdfOff;
  final bool companyIsEnglish;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final chosen = vm.shown;
    final targets = {for (final i in chosen) ...vm.useForOf(i.id)};
    final copies = chosen.where((i) => i.isPdf).toList();
    final englishOnly =
        !companyIsEnglish && chosen.any((i) => !i.adaptsTo.language);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Section(
          title: context.tr('gallery_add_where'),
          child: _WhereRow(
            vm: vm,
            companyName: companyName,
            companyId: companyId,
          ),
        ),
        _Section(
          title: context.tr(
            vm.isSet ? 'gallery_add_choose' : 'gallery_add_use_for',
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final item in vm.items) _ItemUses(vm: vm, item: item),
            ],
          ),
        ),
        _Section(
          title: context.tr('gallery_add_what_happens'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final item in copies)
                _Line(
                  icon: Icons.content_copy,
                  tone: _Tone.muted,
                  text: context.tr('gallery_add_copy_line', {
                    'name': galleryCopyName(item),
                  }),
                ),
              if (targets.contains(GalleryUseTarget.email))
                _Line(
                  icon: Icons.swap_horiz,
                  tone: _Tone.warn,
                  text: context.tr('gallery_add_replaces_email'),
                ),
              if (targets.contains(GalleryUseTarget.portal)) ...[
                _Line(
                  icon: Icons.swap_horiz,
                  tone: _Tone.warn,
                  text: context.tr('gallery_add_replaces_portal'),
                ),
                _Line(
                  icon: Icons.visibility_outlined,
                  tone: _Tone.muted,
                  text: context.tr('gallery_add_portal_check'),
                ),
              ],
              if (vm.offersAttachPdf && attachPdfOff)
                _CheckLine(
                  value: vm.turnOnAttachPdf,
                  onChanged: vm.setTurnOnAttachPdf,
                  text: context.tr('gallery_add_turn_on_attach_pdf'),
                  note: context.tr('gallery_receipt_note'),
                ),
              if (vm.offersRestyle)
                _CheckLine(
                  value: vm.restyleExisting,
                  onChanged: vm.setRestyleExisting,
                  text: context.tr('gallery_add_restyle'),
                ),
              if (vm.offersChangeOverrides)
                _CheckLine(
                  value: vm.changeOverrides,
                  onChanged: vm.setChangeOverrides,
                  text: context.tr('gallery_add_change_overrides', {
                    'count': '${vm.overridesBelow}',
                  }),
                ),
              if (vm.needsPortalAck)
                _CheckLine(
                  value: vm.portalAck,
                  onChanged: vm.setPortalAck,
                  text: context.tr('gallery_add_portal_ack'),
                ),
              if (englishOnly)
                _Line(
                  icon: Icons.translate,
                  tone: _Tone.muted,
                  text: context.tr('gallery_english_only'),
                ),
              if (!vm.isSet && targets.isEmpty && copies.isNotEmpty)
                _Line(
                  icon: Icons.info_outline,
                  tone: _Tone.muted,
                  text: context.tr('gallery_add_nothing_else'),
                ),
            ],
          ),
        ),
        if (vm.isSet && vm.chosen.length < vm.items.length)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              context.tr('gallery_add_set_count', {
                'count': '${vm.chosen.length}',
                'total': '${vm.items.length}',
              }),
              style: TextStyle(fontSize: 12.5, color: t.ink3),
            ),
          ),
      ],
    );
  }
}

/// One "Where" row (PLAN 3h): the company, then All clients / Clients in a
/// group / One client.
class _WhereRow extends StatefulWidget {
  const _WhereRow({
    required this.vm,
    required this.companyName,
    required this.companyId,
  });

  final GalleryAddViewModel vm;
  final String companyName;
  final String companyId;

  @override
  State<_WhereRow> createState() => _WhereRowState();
}

class _WhereRowState extends State<_WhereRow> {
  /// Made once: a stream created in build is a new query on every rebuild.
  Stream<List<GroupSetting>>? _groups;

  Stream<List<GroupSetting>> _groupsOf(Services services) =>
      _groups ??= services.groupSettings.watchAll(companyId: widget.companyId);

  GalleryAddViewModel get vm => widget.vm;
  String get companyName => widget.companyName;
  String get companyId => widget.companyId;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final services = context.read<Services?>();
    final level = vm.level;
    final kind = switch (level) {
      GalleryCompanyLevel() => 0,
      GalleryGroupLevel() => 1,
      GalleryClientLevel() => 2,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SegmentedButton<int>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(
              value: 0,
              label: Text(context.tr('gallery_add_all_clients')),
            ),
            ButtonSegment(
              value: 1,
              label: Text(context.tr('gallery_add_group')),
            ),
            ButtonSegment(
              value: 2,
              label: Text(context.tr('gallery_add_one_client')),
            ),
          ],
          selected: {kind},
          onSelectionChanged: (s) {
            switch (s.first) {
              case 0:
                vm.setLevel(const GalleryCompanyLevel());
              case 1:
                vm.setLevel(const GalleryGroupLevel('', ''));
              case 2:
                vm.setLevel(const GalleryClientLevel('', ''));
            }
          },
        ),
        if (level is GalleryGroupLevel && services != null) ...[
          const SizedBox(height: 10),
          StreamBuilder<List<GroupSetting>>(
            stream: _groupsOf(services),
            builder: (context, snap) {
              final groups = snap.data ?? const <GroupSetting>[];
              GroupSetting? selected;
              for (final g in groups) {
                if (g.id == level.id) selected = g;
              }
              return SearchableDropdownField<GroupSetting>(
                label: context.tr('group'),
                items: groups,
                initialValue: selected,
                displayString: (g) => g.name,
                idOf: (g) => g.id,
                emptyHintKey: 'gallery_add_no_groups',
                onChanged: (g) {
                  if (g != null) vm.setLevel(GalleryGroupLevel(g.id, g.name));
                },
              );
            },
          ),
        ],
        if (level is GalleryClientLevel) ...[
          const SizedBox(height: 10),
          ClientPickerField(
            companyId: companyId,
            selectedClientId: level.id,
            onSelected: (c) {
              if (c != null) {
                vm.setLevel(GalleryClientLevel(c.id, c.displayName));
              }
            },
          ),
        ],
        const SizedBox(height: 8),
        Text(
          context.tr(
            level is GalleryCompanyLevel
                ? 'gallery_add_where_company'
                : 'gallery_add_where_below',
            {'company': companyName},
          ),
          style: TextStyle(fontSize: 12.5, color: t.ink3),
        ),
      ],
    );
  }
}

/// An item's "Use it for" ticks, each with what it uses now; for a set, the
/// item's own tick first.
class _ItemUses extends StatelessWidget {
  const _ItemUses({required this.vm, required this.item});

  final GalleryAddViewModel vm;
  final GalleryItem item;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final info = vm.infoOf(item.id);
    final unavailable =
        info != null && (!info.planAllows || !info.serverVersionOk);
    final targets = vm.targetsOf(item);
    // A single item shows its uses even when blocked; a set's unavailable
    // item is left out (its row says why).
    final on = vm.isSelected(item.id) && (!vm.isSet || !unavailable);
    final whereRun = targets.isEmpty
        ? galleryWorksFor(item)
        : const <GalleryWorksForRow>[];
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (vm.isSet)
            _CheckLine(
              value: on,
              onChanged: unavailable ? null : (v) => vm.toggleItem(item.id, v),
              text: item.name,
              note: unavailable
                  ? context.tr(
                      !info.planAllows
                          ? 'gallery_add_item_needs_pro'
                          : 'gallery_add_item_needs_newer',
                    )
                  : galleryKindText(context, item),
              bold: true,
            ),
          if (on)
            Padding(
              padding: EdgeInsetsDirectional.only(start: vm.isSet ? 30 : 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final target in targets)
                    _CheckLine(
                      value: vm.useForOf(item.id).contains(target),
                      onChanged: (v) => vm.toggleTarget(item.id, target, v),
                      text: context.tr(target.labelKey),
                      note: _nowLabel(
                        context,
                        vm.currentValueOf(item.id, target),
                        target,
                      ),
                    ),
                  for (final row in whereRun)
                    _Line(
                      icon: Icons.place_outlined,
                      tone: _Tone.muted,
                      text: context.tr('gallery_add_find_it', {
                        'where': row.where
                            .map(
                              (k) => context.tr(k, {
                                for (final e in row.whereParams.entries)
                                  e.key: context.tr(e.value),
                              }),
                            )
                            .join(' › '),
                      }),
                    ),
                ],
              ),
            ),
          if (vm.isSet) Divider(height: 14, color: t.border),
        ],
      ),
    );
  }
}

/// "now: Built-in Clean (from the company)".
String _nowLabel(BuildContext context, String? raw, GalleryUseTarget target) {
  if (raw == null) return '';
  final parts = raw.split('\u0000');
  final value = parts.first;
  final worded = switch (target) {
    GalleryUseTarget.email => context.tr(value),
    GalleryUseTarget.portal =>
      value.isEmpty ? context.tr('gallery_add_none') : context.tr(value),
    _ =>
      value.isEmpty
          ? context.tr(
              target == GalleryUseTarget.statement
                  ? 'gallery_add_built_in_default'
                  : 'gallery_add_none',
            )
          : value,
  };
  final from = parts.length > 1
      ? context.tr(
          parts[1] == 'group'
              ? 'gallery_add_from_group'
              : 'gallery_add_from_company',
        )
      : null;
  return context.tr('gallery_add_now', {
    'value': from == null ? worded : '$worded $from',
  });
}

class _AlreadyAdded extends StatelessWidget {
  const _AlreadyAdded({
    required this.vm,
    required this.added,
    required this.formatDate,
  });

  final GalleryAddViewModel vm;
  final GalleryAlreadyAdded added;
  final String Function(DateTime) formatDate;

  @override
  Widget build(BuildContext context) {
    final item = vm.items.single;
    final date = formatDate(added.addedAt);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: _Line(
        icon: Icons.check_circle_outline,
        tone: _Tone.ok,
        text: context.tr('gallery_add_already', {
          'name': item.name,
          'version': '${added.version}',
          'date': date,
        }),
      ),
    );
  }
}

class _Block extends StatelessWidget {
  const _Block({
    required this.block,
    required this.vm,
    required this.companyName,
    required this.isHosted,
  });

  final GalleryAddBlock block;
  final GalleryAddViewModel vm;
  final String companyName;
  final bool isHosted;

  @override
  Widget build(BuildContext context) {
    final text = switch (block) {
      GalleryAddBlock.noPermission => context.tr('gallery_add_no_permission', {
        'company': companyName,
      }),
      GalleryAddBlock.proRequired => context.tr('gallery_add_needs_pro'),
      GalleryAddBlock.needsNewerServer => [
        context.tr('gallery_requires', {'version': vm.requiredVersion ?? ''}),
        if (vm.serverVersion != null)
          context.tr('gallery_add_server_runs', {'version': vm.serverVersion!}),
        context.tr(
          isHosted
              ? 'gallery_add_update_hosted'
              : 'gallery_add_update_self_hosted',
        ),
      ].join(' '),
    };
    return _Line(icon: Icons.lock_outline, tone: _Tone.warn, text: text);
  }
}

class _Outcome extends StatelessWidget {
  const _Outcome({required this.vm, required this.companyName});

  final GalleryAddViewModel vm;
  final String companyName;

  @override
  Widget build(BuildContext context) {
    if (vm.undone) {
      return _Line(
        icon: Icons.undo,
        tone: _Tone.muted,
        text: context.tr('gallery_add_undone'),
      );
    }
    final added = vm.added;
    final notAdded = vm.notAdded;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (vm.undoFailed)
          _Line(
            icon: Icons.error_outline,
            tone: _Tone.warn,
            text: context.tr('gallery_add_undo_failed'),
          ),
        if (vm.isSet && added.isNotEmpty && notAdded.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              context.tr('gallery_add_partial', {
                'count': '${added.length}',
                'total': '${vm.results.length}',
              }),
              style: TextStyle(
                color: context.inTheme.ink,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        for (final r in added)
          _Line(
            icon: Icons.check_circle_outline,
            tone: _Tone.ok,
            text: _addedLine(context, r),
          ),
        for (final r in notAdded)
          _Line(
            icon: Icons.error_outline,
            tone: _Tone.warn,
            text: [
              vm.itemOf(r.id)?.name ?? r.id,
              context.tr(switch (r.errorCode) {
                'plan_required' => 'gallery_add_item_needs_pro',
                'rejected' => 'gallery_add_rejected',
                'too_old' => 'gallery_add_item_needs_newer',
                'unreachable' => 'gallery_add_unreachable',
                'withdrawn' => 'gallery_withdrawn',
                _ => 'gallery_add_failed',
              }),
            ].join(': '),
            action: switch (r.errorCode) {
              'rejected' => (
                context.tr('gallery_report_problem'),
                () => openExternalUrl(
                  context,
                  '${galleryWebsiteUrl()}/report/${r.id}',
                ),
              ),
              'unreachable' => (
                context.tr('gallery_add_by_hand'),
                () {
                  final item = vm.itemOf(r.id);
                  if (item != null) {
                    unawaited(showGalleryAddByHandDialog(context, item: item));
                  }
                },
              ),
              _ => null,
            },
          ),
      ],
    );
  }

  String _addedLine(BuildContext context, GalleryAddItemResult r) {
    final item = vm.itemOf(r.id);
    final used = vm.useForOf(r.id).map((t) => context.tr(t.labelKey)).toList();
    final name = item?.name ?? r.id;
    return used.isEmpty
        ? context.tr('gallery_add_added', {'name': name})
        : context.tr('gallery_add_added_used', {
            'name': name,
            'uses': used.join(', '),
          });
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            headingLevel: 2,
            child: Text(
              title.toUpperCase(),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.7,
                color: t.ink3,
              ),
            ),
          ),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}

enum _Tone { ok, warn, muted }

class _Line extends StatelessWidget {
  const _Line({
    required this.icon,
    required this.tone,
    required this.text,
    this.action,
  });

  final IconData icon;
  final _Tone tone;
  final String text;
  final (String, VoidCallback)? action;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final color = switch (tone) {
      _Tone.ok => t.paid,
      _Tone.warn => t.warning,
      _Tone.muted => t.ink3,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, size: 18, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(text, style: TextStyle(color: t.ink)),
                if (action != null)
                  TextButton(
                    style: TextButton.styleFrom(padding: EdgeInsets.zero),
                    onPressed: action!.$2,
                    child: Text(action!.$1),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CheckLine extends StatelessWidget {
  const _CheckLine({
    required this.value,
    required this.onChanged,
    required this.text,
    this.note,
    this.bold = false,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String text;
  final String? note;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final enabled = onChanged != null;
    return MergeSemantics(
      child: InkWell(
        borderRadius: BorderRadius.circular(InRadii.r1),
        onTap: enabled ? () => onChanged!(!value) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Checkbox(
                value: value,
                onChanged: enabled ? (v) => onChanged!(v ?? false) : null,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        text,
                        style: TextStyle(
                          color: enabled ? t.ink : t.ink4,
                          fontWeight: bold ? FontWeight.w600 : null,
                        ),
                      ),
                      if (note != null && note!.isNotEmpty)
                        Text(
                          note!,
                          style: TextStyle(fontSize: 12.5, color: t.ink3),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
