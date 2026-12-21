import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/welcome_controller.dart';
import 'package:admin/domain/setup_checklist.dart';
import 'package:admin/domain/terminal/terminal_eligibility.dart';
import 'package:admin/domain/upgrade/client_usage.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/l10n/tap_to_pay_names.dart';
import 'package:admin/ui/core/utils/haptics.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/features/clients/widgets/client_limit.dart';
import 'package:admin/ui/features/dashboard/view_models/setup_checklist_view_model.dart';
import 'package:admin/ui/features/dashboard/widgets/dashboard_density.dart';
import 'package:admin/ui/features/settings/state/settings_reveal_controller.dart';

/// The routes the checklist leads to.
const String kChecklistLogoRoute = '/settings/company_details/logo';
const String kChecklistInvoiceRoute = '/invoices/new';
const String kChecklistGatewayRoute = '/settings/company_gateways/new';
const String kChecklistClientRoute = '/clients/new';
// "Switch to Invoice Ninja": the checklist shows only to owners and admins,
// the ones who may import.
const String kChecklistImportRoute = '/settings/import_export/switch';

/// The terms step's two pages: the company's default payment terms (Payment
/// Settings › Defaults, where the field is revealed) and the reminders.
const String kChecklistTermsRoute = '/settings/online_payments/defaults';
const String kChecklistRemindersRoute = '/settings/templates_and_reminders';

/// The Tap to Pay on iPhone row's action: the enable screen, a full-screen
/// step on the root navigator (`showTapToPayEnableScreen`), not a path.
const String kChecklistTapToPayRoute = 'tap_to_pay_on_iphone';

/// The dashboard's first child on both layouts: the "Start getting paid"
/// checklist a new company gets after `/setup` (docs/first-run-welcome.md).
///
/// **Always one child.** The dashboard bodies are `ListView`s that match
/// children by index, so a slot that came and went would rebuild everything
/// below it; "off" is a zero-size box in the same place, as for
/// `DashboardAttentionSlot`.
class DashboardSetupChecklistSlot extends StatefulWidget {
  const DashboardSetupChecklistSlot({
    super.key,
    required this.companyId,
    required this.onNavigate,
  });

  final String companyId;
  final void Function(String route) onNavigate;

  @override
  State<DashboardSetupChecklistSlot> createState() =>
      _DashboardSetupChecklistSlotState();
}

class _DashboardSetupChecklistSlotState
    extends State<DashboardSetupChecklistSlot> {
  WelcomeController? _welcome;
  SetupChecklistViewModel? _vm;

  /// The card is collapsing (Hide or Done) before its state is written.
  bool _collapsing = false;

  /// Every step done was seen in this session: the card stays to say so, and
  /// Done (or the next visit) retires it.
  bool _celebrated = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    WelcomeController? welcome;
    try {
      welcome = context.read<WelcomeController?>();
    } on ProviderNotFoundException {
      welcome = null;
    }
    if (!identical(welcome, _welcome)) {
      _welcome?.removeListener(_onWelcome);
      _welcome = welcome?..addListener(_onWelcome);
      _sync();
    }
  }

  @override
  void didUpdateWidget(DashboardSetupChecklistSlot old) {
    super.didUpdateWidget(old);
    if (old.companyId != widget.companyId) {
      _dropVm();
      _celebrated = false;
      _sync();
    }
  }

  bool get _armed {
    final w = _welcome;
    if (w == null || widget.companyId.isEmpty) return false;
    return w.showsChecklist(widget.companyId);
  }

  bool get _isAdmin {
    try {
      final c = context.read<Services>().auth.session.value?.currentCompany;
      return c != null && (c.isAdmin || c.isOwner);
    } catch (_) {
      return false;
    }
  }

  void _onWelcome() {
    if (!mounted) return;
    _sync();
    setState(() {});
  }

  /// Opens the streams only while the card can show.
  void _sync() {
    // A checklist completed in this visit stays to say so until Done or the
    // dashboard goes; the record already says it's complete.
    if ((_armed || _celebrated) && _isAdmin) {
      if (_vm == null) {
        final services = context.read<Services>();
        _vm = SetupChecklistViewModel(
          db: services.db,
          companyId: widget.companyId,
          session: services.auth.session,
          welcome: _welcome!,
          drain: (id) => services.sync.drainOnce(companyId: id),
          // Default payment terms and the reminder switches live in the
          // company's settings blob.
          settings: services.company
              .watchCompany(widget.companyId)
              .map((c) => c?.settings),
          // Offered only to someone who can finish it here (the invoice
          // action's facts, iPhone only); never counted.
          tapToPay: () {
            final terminal = services.terminal;
            if (!terminal.canSetUpTapToPayOnIPhone(widget.companyId)) {
              return null;
            }
            return terminal.tapToPayReadyFor(widget.companyId);
          },
          tapToPayChanges: services.terminal,
        )..addListener(_onVm);
        // Only an iPhone that can take Tap to Pay on iPhone asks: Android and
        // every other iPhone make no call from here.
        if (isIPhonePlatform() &&
            (services.terminal.device?.tapToPay ?? false)) {
          services.terminal.ensureConfig(widget.companyId);
        }
      }
    } else if (!_collapsing) {
      _dropVm();
    }
  }

  void _onVm() {
    if (!mounted) return;
    final vm = _vm!;
    if (vm.loaded && completedCount(vm.rows) == countedTotal(vm.rows)) {
      if (!_celebrated) {
        // Once: the record is marked complete now, so the next visit shows
        // nothing and nothing buzzes again.
        _celebrated = true;
        unawaited(InHaptics.success());
        unawaited(_welcome?.noteChecklistCompleted(widget.companyId));
      }
    }
    setState(() {});
  }

  void _dropVm() {
    _vm
      ?..removeListener(_onVm)
      ..dispose();
    _vm = null;
  }

  @override
  void dispose() {
    _welcome?.removeListener(_onWelcome);
    _dropVm();
    super.dispose();
  }

  Future<void> _collapse(Future<void> Function() then) async {
    setState(() => _collapsing = true);
    await Future<void>.delayed(
      InMotion.of(context)(const Duration(milliseconds: 280)),
    );
    await then();
    if (!mounted) return;
    setState(() => _collapsing = false);
    _sync();
  }

  void _hide() {
    final welcome = _welcome;
    if (welcome == null) return;
    final companyId = widget.companyId;
    final hidden = context.tr('checklist_hidden');
    final undo = context.tr('undo');
    unawaited(
      _collapse(() async {
        await welcome.hideChecklist(companyId);
        if (!mounted) return;
        Notify.info(
          context,
          hidden,
          action: NotifyAction(
            undo,
            () => unawaited(welcome.unhideChecklist(companyId)),
          ),
        );
      }),
    );
  }

  void _done() {
    final welcome = _welcome;
    if (welcome == null) return;
    final companyId = widget.companyId;
    unawaited(
      _collapse(() async {
        _celebrated = false;
        await welcome.noteChecklistCompleted(companyId);
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final vm = _vm;
    final motion = InMotion.of(context);
    final show = vm != null && vm.loaded;
    return AnimatedSize(
      duration: motion(const Duration(milliseconds: 280)),
      curve: InMotion.move,
      alignment: AlignmentDirectional.topStart,
      child: !show || _collapsing
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.only(bottom: InSpacing.xl),
              child: _RevealOnce(
                child: SetupChecklistCard(
                  vm: vm,
                  onNavigate: widget.onNavigate,
                  onHide: _hide,
                  onDone: _done,
                ),
              ),
            ),
    );
  }
}

/// The card's first appearance: a fade and a 12 px rise after a beat, so it
/// arrives with the dashboard rather than with the frame.
class _RevealOnce extends StatefulWidget {
  const _RevealOnce({required this.child});

  final Widget child;

  @override
  State<_RevealOnce> createState() => _RevealOnceState();
}

class _RevealOnceState extends State<_RevealOnce>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: InMotion.slow,
  );
  Timer? _delay;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c.isAnimating || _c.value > 0 || _delay != null) return;
    if (!InMotion.of(context).enabled) {
      _c.value = 1;
      return;
    }
    _delay = Timer(const Duration(milliseconds: 120), () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _delay?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = CurvedAnimation(parent: _c, curve: InMotion.out);
    return FadeTransition(
      opacity: a,
      child: AnimatedBuilder(
        animation: a,
        builder: (context, child) => Transform.translate(
          offset: Offset(0, 12 * (1 - a.value)),
          child: child,
        ),
        child: widget.child,
      ),
    );
  }
}

/// The card itself: the six steps side by side, each under its segment of
/// the progress bar, and below them the one to do next with its button.
/// Tapping a step that isn't done shows that one instead.
///
/// Where six titles don't fit across (a phone, large text) a step is its
/// segment and its number, and the panel below names it.
class SetupChecklistCard extends StatefulWidget {
  const SetupChecklistCard({
    super.key,
    required this.vm,
    required this.onNavigate,
    required this.onHide,
    required this.onDone,
  });

  final SetupChecklistViewModel vm;
  final void Function(String route) onNavigate;
  final VoidCallback onHide;
  final VoidCallback onDone;

  @override
  State<SetupChecklistCard> createState() => _SetupChecklistCardState();
}

class _SetupChecklistCardState extends State<SetupChecklistCard> {
  /// Ticks to animate on this visit — read once, then remembered as shown.
  late final Set<String> _animate = widget.vm.newlyDone;

  /// The step the user tapped; null (or one done since) shows the next.
  SetupChecklistItem? _picked;

  @override
  void initState() {
    super.initState();
    if (_animate.isNotEmpty) unawaited(InHaptics.light());
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.vm.noteShown());
  }

  @override
  void didUpdateWidget(SetupChecklistCard old) {
    super.didUpdateWidget(old);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.vm.noteShown();
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final rows = widget.vm.rows;
    final steps = [
      for (final r in rows)
        if (r.counts) r,
    ];
    final optional = [
      for (final r in rows)
        if (!r.counts && !r.isComplete) r,
    ];
    final done = completedCount(rows);
    final total = countedTotal(rows);
    final allDone = done == total;
    final activeItem = activeChecklistItem(rows, picked: _picked);
    final active = steps.where((r) => r.item == activeItem).firstOrNull;
    final pad = InSpacing.lg(context);

    // A Material, so each step's ink paints on the card; the border is drawn
    // over the panel's fill, which the shape clips to the corners.
    return Material(
      key: const ValueKey('setup_checklist'),
      color: tokens.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: tokens.border),
        borderRadius: BorderRadius.circular(dashboardCardRadius(context)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final scale = MediaQuery.textScalerOf(context).scale(1);
          // About 112 px a title: two lines for the longest, not three.
          final roomy =
              constraints.maxWidth >=
              112 * steps.length * scale.clamp(1.0, 2.0);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsetsDirectional.fromSTEB(
                  pad,
                  InSpacing.sm,
                  // The button at the end brings its own padding.
                  allDone ? pad : InSpacing.sm,
                  0,
                ),
                child: _header(
                  context,
                  roomy: roomy,
                  allDone: allDone,
                  done: done,
                  total: total,
                ),
              ),
              Padding(
                // Each step's own padding makes up the rest, so a hovered
                // step's ink has room around its words.
                padding: EdgeInsets.symmetric(horizontal: pad - 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (index, row) in steps.indexed)
                      Expanded(
                        child: _Step(
                          row: row,
                          number: index + 1,
                          active: row.item == activeItem,
                          allDone: allDone,
                          animateTick: _animate.contains(row.id),
                          showTitle: roomy,
                          onTap: row.isComplete
                              ? null
                              : () => setState(() => _picked = row.item),
                        ),
                      ),
                  ],
                ),
              ),
              SizedBox(height: InSpacing.md(context)),
              if (active != null)
                _Panel(
                  key: const ValueKey('setup_checklist_panel'),
                  row: active,
                  roomy: roomy,
                  onNavigate: widget.onNavigate,
                  onRetry: () => unawaited(widget.vm.retryLogo()),
                ),
              for (final row in optional)
                _OptionalRow(row: row, onNavigate: widget.onNavigate),
            ],
          );
        },
      ),
    );
  }

  Widget _header(
    BuildContext context, {
    required bool roomy,
    required bool allDone,
    required int done,
    required int total,
  }) {
    final tokens = context.inTheme;
    final title = AnimatedSwitcher(
      duration: InMotion.of(context)(const Duration(milliseconds: 200)),
      layoutBuilder: (current, previous) => Stack(
        alignment: AlignmentDirectional.centerStart,
        children: [...previous, ?current],
      ),
      child: Semantics(
        key: ValueKey(allDone),
        header: true,
        headingLevel: 2,
        child: Text(
          context.tr(
            allDone ? 'checklist_done_title' : 'checklist_get_paid_title',
          ),
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: tokens.ink,
          ),
        ),
      ),
    );
    final progress = Text(
      context.tr('checklist_progress', {'count': '$done', 'total': '$total'}),
      style: TextStyle(fontSize: 13, color: tokens.ink3),
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        children: [
          Expanded(
            child: roomy
                ? title
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(height: InSpacing.xs),
                      title,
                      const SizedBox(height: 2),
                      progress,
                      const SizedBox(height: InSpacing.xs),
                    ],
                  ),
          ),
          if (roomy) ...[
            const SizedBox(width: InSpacing.sm),
            progress,
            SizedBox(width: allDone ? InSpacing.md(context) : InSpacing.xs),
          ],
          if (allDone)
            FilledButton(
              key: const ValueKey('setup_checklist_done'),
              style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
              onPressed: widget.onDone,
              child: Text(context.tr('done')),
            )
          else
            TextButton(
              key: const ValueKey('setup_checklist_hide'),
              onPressed: widget.onHide,
              child: Text(context.tr('hide')),
            ),
        ],
      ),
    );
  }
}

/// A step's title and the line under it.
(String, String) _copyFor(SetupChecklistItem item) => switch (item) {
  SetupChecklistItem.business => (
    'checklist_business_title',
    'checklist_business_body',
  ),
  SetupChecklistItem.clients => (
    'checklist_clients_title',
    'checklist_clients_body',
  ),
  SetupChecklistItem.logo => ('setup_logo_title', 'checklist_logo_body'),
  SetupChecklistItem.terms => ('checklist_terms_title', 'checklist_terms_body'),
  SetupChecklistItem.invoice => (
    'checklist_invoice_title',
    'checklist_invoice_body',
  ),
  SetupChecklistItem.payments => (
    'checklist_payments_title',
    'checklist_payments_body',
  ),
  // Never counted: its line says so.
  SetupChecklistItem.tapToPay => ('checklist_tap_to_pay_title', 'optional'),
};

/// A step's action: its label key and route; null for one with none.
(String, String)? _actionFor(SetupChecklistItem item) => switch (item) {
  SetupChecklistItem.business => null,
  SetupChecklistItem.clients => ('new_client', kChecklistClientRoute),
  SetupChecklistItem.logo => ('setup_add_logo', kChecklistLogoRoute),
  SetupChecklistItem.terms => ('payment_terms', kChecklistTermsRoute),
  SetupChecklistItem.invoice => ('create_invoice', kChecklistInvoiceRoute),
  SetupChecklistItem.payments => ('connect', kChecklistGatewayRoute),
  SetupChecklistItem.tapToPay => (
    'terminal_tile_turn_on',
    kChecklistTapToPayRoute,
  ),
};

/// A step's second, quieter way in: its button key, label key and route.
(String, String, String)? _secondaryFor(SetupChecklistItem item) =>
    switch (item) {
      SetupChecklistItem.clients => (
        'setup_checklist_import',
        'import',
        kChecklistImportRoute,
      ),
      SetupChecklistItem.terms => (
        'setup_checklist_reminders',
        'reminders',
        kChecklistRemindersRoute,
      ),
      _ => null,
    };

/// One step: its segment of the bar, then Done or its number, then its title
/// where there is room for six.
class _Step extends StatelessWidget {
  const _Step({
    required this.row,
    required this.number,
    required this.active,
    required this.allDone,
    required this.animateTick,
    required this.showTitle,
    required this.onTap,
  });

  final SetupChecklistRow row;
  final int number;

  /// The one the panel below is about.
  final bool active;
  final bool allDone;
  final bool animateTick;
  final bool showTitle;

  /// Null for a step that's done: there is nothing to show for it.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final motion = InMotion.of(context);
    final complete = row.isComplete;
    final failed = row.state == ChecklistRowState.failed;
    final error = Theme.of(context).colorScheme.error;
    final fill = allDone ? tokens.paid : tokens.accent;
    final segment = complete
        ? fill
        : active
        ? Color.lerp(tokens.border, tokens.accent, 0.4)!
        : tokens.border;
    final labelColor = failed
        ? error
        : complete
        ? (allDone ? tokens.paid : tokens.accentInk)
        : (active ? tokens.ink : tokens.ink3);
    final title = context.tr(_copyFor(row.item).$1);
    final label = switch (row.state) {
      ChecklistRowState.done => context.tr('done'),
      ChecklistRowState.uploading => context.tr('checklist_logo_uploading'),
      _ => '${context.tr('step')} $number',
    };
    final icon = switch (row.state) {
      ChecklistRowState.done => Icons.check,
      ChecklistRowState.uploading => Icons.cloud_upload_outlined,
      ChecklistRowState.failed => Icons.error_outline,
      ChecklistRowState.todo => null,
    };
    Widget? mark = icon == null
        ? null
        : Icon(icon, size: 14, color: labelColor);
    if (mark != null && complete && animateTick && motion.enabled) {
      mark = TweenAnimationBuilder<double>(
        tween: Tween(begin: 0.6, end: 1),
        duration: InMotion.base,
        curve: Curves.easeOutBack,
        builder: (context, v, child) => Transform.scale(
          scale: v,
          child: Opacity(opacity: ((v - 0.6) / 0.4).clamp(0, 1), child: child),
        ),
        child: mark,
      );
    }
    final style = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      color: labelColor,
    );

    final content = Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: 2,
        vertical: InSpacing.xs,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AnimatedContainer(
            duration: motion(const Duration(milliseconds: 300)),
            height: 4,
            decoration: BoxDecoration(
              color: segment,
              borderRadius: BorderRadius.circular(InRadii.r1),
            ),
          ),
          const SizedBox(height: InSpacing.sm),
          if (!showTitle)
            // A phone: the number or the mark; the panel names the step.
            Center(child: mark ?? Text('$number', style: style))
          else ...[
            Row(
              children: [
                if (mark != null) ...[mark, const SizedBox(width: 4)],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style,
                  ),
                ),
              ],
            ),
            const SizedBox(height: InSpacing.xs),
            // Clear of the next step's, where two titles would run together.
            Padding(
              padding: const EdgeInsetsDirectional.only(end: InSpacing.sm),
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.3,
                  fontWeight: FontWeight.w600,
                  color: active
                      ? tokens.ink
                      : (complete ? tokens.ink3 : tokens.ink2),
                ),
              ),
            ),
          ],
        ],
      ),
    );
    return Semantics(
      key: ValueKey('setup_checklist_step_${row.id}'),
      // One node, saying all of it: the mark and the colours say it only to
      // the eye, and a phone draws no title.
      label: '$title, $label',
      checked: complete,
      selected: active,
      button: onTap != null,
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(InRadii.r2),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: Env.isTouchPrimary ? InSizes.touchTarget : 0,
          ),
          child: content,
        ),
      ),
    );
  }
}

/// The step in hand, with its button: the next one, or the one tapped.
class _Panel extends StatelessWidget {
  const _Panel({
    super.key,
    required this.row,
    required this.roomy,
    required this.onNavigate,
    required this.onRetry,
  });

  final SetupChecklistRow row;

  /// The button goes beside the words; else under them, so it never squeezes
  /// them to a letter a line.
  final bool roomy;
  final void Function(String route) onNavigate;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final (titleKey, bodyKey) = _copyFor(row.item);
    final failed = row.state == ChecklistRowState.failed;
    final action = _actionFor(row.item);
    var body = context.tr(failed ? 'checklist_logo_failed' : bodyKey);
    // A new hosted Free plan account hears its client cap once, where it is
    // about to add clients (docs/free-plan-limits.md).
    final clientLimit = row.item == SetupChecklistItem.clients
        ? context.read<ClientUsage?>()?.limit
        : null;
    if (clientLimit != null) {
      body =
          '$body ${context.tr('free_plan_includes_clients', {'count': formatClientCount(context, clientLimit)})}';
    }

    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.tr(titleKey),
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: tokens.ink,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          body,
          style: TextStyle(
            fontSize: 13,
            height: 1.4,
            color: failed ? Theme.of(context).colorScheme.error : tokens.ink2,
          ),
        ),
      ],
    );
    // Payment Settings holds more than the terms; the field is revealed
    // (scrolled to and flashed) as a settings search hit's is.
    void go(String route) {
      if (route == kChecklistTermsRoute) {
        context.read<SettingsRevealController?>()?.reveal(
          route: route,
          label: context.tr('invoice_payment_terms'),
        );
      }
      onNavigate(route);
    }

    final second = _secondaryFor(row.item);
    final secondary = second == null
        ? null
        : TextButton(
            key: ValueKey(second.$1),
            style: TextButton.styleFrom(minimumSize: const Size(64, 44)),
            onPressed: () => go(second.$3),
            child: Text(context.tr(second.$2)),
          );
    final primary = action == null
        ? null
        : FilledButton(
            key: ValueKey('setup_checklist_${row.id}'),
            style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
            onPressed: () => go(action.$2),
            child: Text(context.tr(action.$1)),
          );
    final Widget buttons = failed
        ? OutlinedButton(
            key: const ValueKey('setup_checklist_retry'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, 44)),
            onPressed: onRetry,
            child: Text(context.tr('checklist_retry')),
          )
        : Wrap(
            spacing: InSpacing.sm,
            runSpacing: InSpacing.xs,
            // The filled button at the edge the eye is on: the end beside
            // the words, the start under them.
            children: roomy ? [?secondary, ?primary] : [?primary, ?secondary],
          );
    // The words lead where the button does: on a phone people tap the words,
    // not only the button beside them.
    final target = failed || action == null
        ? words
        : InkWell(
            key: ValueKey('setup_checklist_text_${row.id}'),
            borderRadius: BorderRadius.circular(InRadii.r2),
            onTap: () => go(action.$2),
            child: words,
          );
    final pad = InSpacing.lg(context);
    // Its own Material, so the words' ink paints over the fill.
    return Material(
      color: tokens.surfaceAlt,
      shape: Border(top: BorderSide(color: tokens.border)),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: pad, vertical: pad),
        child: roomy
            ? Row(
                children: [
                  Expanded(child: target),
                  SizedBox(width: InSpacing.lg(context)),
                  buttons,
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  target,
                  SizedBox(height: InSpacing.md(context)),
                  buttons,
                ],
              ),
      ),
    );
  }
}

/// The optional Tap to Pay on iPhone step, last and never counted: one target
/// that leads to its screen.
class _OptionalRow extends StatelessWidget {
  const _OptionalRow({required this.row, required this.onNavigate});

  final SetupChecklistRow row;
  final void Function(String route) onNavigate;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final (titleKey, bodyKey) = _copyFor(row.item);
    final action = _actionFor(row.item);
    return Semantics(
      button: true,
      child: InkWell(
        key: ValueKey('setup_checklist_row_${row.id}'),
        onTap: action == null ? null : () => onNavigate(action.$2),
        child: Container(
          constraints: const BoxConstraints(minHeight: InSizes.touchTarget),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: tokens.border)),
          ),
          padding: EdgeInsets.symmetric(
            horizontal: InSpacing.lg(context),
            vertical: InSpacing.sm,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    text: context.tr(titleKey, {
                      'name': tapToPayNameFor(context, titleKey),
                    }),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: tokens.ink,
                    ),
                    children: [
                      TextSpan(
                        text: ' · ${context.tr(bodyKey)}',
                        style: TextStyle(
                          fontWeight: FontWeight.w400,
                          color: tokens.ink3,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Icon(Icons.chevron_right, size: 20, color: tokens.ink3),
            ],
          ),
        ),
      ),
    );
  }
}
