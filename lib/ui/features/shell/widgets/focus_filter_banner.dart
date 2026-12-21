import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/assistant_controller.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/focus_filter_controller.dart';
import 'package:admin/app/router.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/domain/focus_filter.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/features/shell/widgets/switch_company_guarded.dart';

/// Applies the Focus filter (docs/focus-filter.md), and is its banner.
///
/// Mounted with the shell's other strips, so it acts only in the signed-in,
/// unlocked app. When an activation wants a switch and the app is in front:
/// it switches silently (a toast with Undo) only when the change arrived
/// while the app was away and nothing would ask a question; otherwise it
/// shows the strip, whose Switch goes through `switchCompanyGuarded` and its
/// usual prompts. It never opens a dialog of its own.
///
/// The state lives in [FocusFilterController], not here: the wide and narrow
/// shells each mount one, and a resize swaps them.
class FocusFilterBanner extends StatefulWidget {
  const FocusFilterBanner({super.key});

  @override
  State<FocusFilterBanner> createState() => _FocusFilterBannerState();
}

class _FocusFilterBannerState extends State<FocusFilterBanner> {
  FocusFilterController? _controller;
  ValueListenable<bool>? _locked;
  AppLifecycleListener? _lifecycle;

  /// A check or a switch is running: nothing starts a second.
  static bool _busy = false;

  /// A check was asked for while one ran: run it again when that one ends,
  /// so a change that arrived meanwhile is never dropped.
  static bool _rerun = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _onResume);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = context.read<FocusFilterController?>();
    if (!identical(controller, _controller)) {
      _controller?.removeListener(_onChange);
      _controller = controller?..addListener(_onChange);
      controller?.start();
    }
    final locked = context.read<Services?>()?.auth.appLocked;
    if (!identical(locked, _locked)) {
      _locked?.removeListener(_onChange);
      _locked = locked?..addListener(_onChange);
    }
    _evaluateAfterFrame();
  }

  @override
  void dispose() {
    _controller?.removeListener(_onChange);
    _locked?.removeListener(_onChange);
    _lifecycle?.dispose();
    super.dispose();
  }

  Future<void> _onResume() async {
    // Whatever is found now changed while the app was away.
    await _controller?.refresh(inFront: false);
    _onChange();
  }

  /// The controller or the lock changed: redraw, then weigh the switch. Never
  /// a rebuild in the middle of a build (a notifier can fire from one).
  void _onChange() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) => _onChange());
      return;
    }
    setState(() {});
    _evaluateAfterFrame();
  }

  void _evaluateAfterFrame() {
    SchedulerBinding.instance
      ..addPostFrameCallback((_) => unawaited(_evaluate()))
      ..ensureVisualUpdate();
  }

  bool get _inFront =>
      SchedulerBinding.instance.lifecycleState == AppLifecycleState.resumed;

  /// Whether the switch may be weighed now: in front, signed in, unlocked.
  bool _mayAct(FocusFilterController controller) {
    final services = context.read<Services?>();
    if (services == null) return false;
    if (!_inFront || (_locked?.value ?? false)) return false;
    if (services.auth.session.value == null) return false;
    return controller.wantsSwitch && controller.offer == null;
  }

  Future<void> _evaluate() async {
    final controller = _controller;
    if (_busy) {
      _rerun = true;
      return;
    }
    if (!mounted || controller == null || !_mayAct(controller)) return;
    _busy = true;
    try {
      final services = context.read<Services>();
      final active = services.auth.session.value?.currentCompanyId;
      final seq = controller.filter.seq;
      // The same questions `switchCompanyGuarded` would ask, without asking:
      // a form with unsaved changes, the assistant making a change, and the
      // outgoing company's unsynced changes after one silent sync (the drain
      // the outbox prompt itself runs first).
      final assistant = context.read<AssistantController?>();
      bool editing() =>
          services.unsavedChangesGuard.hasUnsaved ||
          (assistant?.isWriting ?? false);
      var unsynced = false;
      if (active != null) {
        var pending = await services.sync.pendingCountFor(active);
        if (pending > 0 && await services.connectivity.isOnline) {
          try {
            await services.sync.drainOnce(companyId: active);
          } catch (_) {
            // Left for the count below, as the outbox prompt does.
          }
          pending = await services.sync.pendingCountFor(active);
        }
        unsynced = pending > 0;
      }
      if (!mounted || controller.filter.seq != seq || !_mayAct(controller)) {
        return;
      }
      // Asked again after the awaits: a form opened, or a change queued,
      // while the drain ran would otherwise bring the guarded switch's
      // prompt up with nothing in front of it.
      if (!unsynced && active != null) {
        unsynced = await services.sync.pendingCountFor(active) > 0;
        if (!mounted || controller.filter.seq != seq || !_mayAct(controller)) {
          return;
        }
      }
      final next = focusFilterStep(
        arrivedWhileAway: controller.arrivedWhileAway,
        unsynced: unsynced,
        editing: editing(),
      );
      if (next.step == FocusFilterStep.offer) {
        await controller.offerSwitch(next.wait!);
        return;
      }
      final switched = await _switch(controller, silently: true);
      if (!switched && controller.wantsSwitch) {
        await controller.offerSwitch(FocusFilterWait.ready);
      }
    } finally {
      _busy = false;
      if (_rerun) {
        _rerun = false;
        _evaluateAfterFrame();
      }
    }
  }

  /// Switches to the filter's company through the guarded switch, and moves
  /// the route with it as the company picker does. True when it switched.
  Future<bool> _switch(
    FocusFilterController controller, {
    required bool silently,
  }) async {
    final target = controller.target;
    if (target == null) return false;
    final services = context.read<Services>();
    final session = services.auth.session.value;
    final from = session?.currentCompany;
    final router = GoRouter.maybeOf(context);
    final location =
        router?.routerDelegate.currentConfiguration.uri.toString() ??
        '/clients';
    final toasts = Notify.capture(context);
    final loc = Localization.of(context);
    // Undo outlives this banner (a resize swaps the wide and narrow shells):
    // it switches back through the root navigator's context.
    final root = Navigator.maybeOf(context, rootNavigator: true);
    final outcome = await switchCompanyGuarded(
      context,
      target.id,
      companyName: target.displayName,
    );
    if (outcome != SwitchCompanyResult.ok) return false;
    await controller.markApplied();
    router?.go(
      companySafeLocation(location, services.entityRegistry.uiRoutePaths),
    );
    if (silently && loc != null) {
      toasts?.success(
        loc.lookup('focus_filter_switched', {'company': target.displayName}),
        action: from == null
            ? null
            : NotifyAction(
                loc.lookup('undo'),
                () => unawaited(_undo(controller, from, root)),
                undo: true,
              ),
      );
    }
    return true;
  }

  /// Undo: back to where the user was, and the filter paused until the Focus
  /// changes, so it never switches again under them.
  static Future<void> _undo(
    FocusFilterController controller,
    AuthCompany back,
    NavigatorState? root,
  ) async {
    final context = root != null && root.mounted ? root.context : null;
    await controller.pause();
    if (context == null || !context.mounted) return;
    final services = context.read<Services>();
    final router = GoRouter.maybeOf(context);
    final location =
        router?.routerDelegate.currentConfiguration.uri.toString() ??
        '/clients';
    final outcome = await switchCompanyGuarded(
      context,
      back.id,
      companyName: back.displayName,
    );
    if (outcome == SwitchCompanyResult.ok) {
      router?.go(
        companySafeLocation(location, services.entityRegistry.uiRoutePaths),
      );
    }
  }

  Future<void> _onSwitch() async {
    final controller = _controller;
    if (controller == null || _busy) return;
    _busy = true;
    try {
      await _switch(controller, silently: false);
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final wait = controller?.offer;
    final target = controller?.target;
    if (controller == null || wait == null || target == null) {
      return const SizedBox.shrink();
    }
    final from = context.read<Services?>()?.auth.session.value?.currentCompany;
    final reason = switch (wait) {
      FocusFilterWait.unsynced => context.tr('focus_filter_wait_unsynced', {
        'company': from?.displayName ?? context.tr('company'),
      }),
      FocusFilterWait.editing => context.tr('focus_filter_wait_editing'),
      FocusFilterWait.ready => context.tr('focus_filter_wait_ready'),
    };
    return _FocusFilterStrip(
      title: context.tr('focus_filter_banner_title', {
        'company': target.displayName,
      }),
      reason: reason,
      onNotNow: () => unawaited(controller.pause()),
      onSwitch: () => unawaited(_onSwitch()),
    );
  }
}

class _FocusFilterStrip extends StatelessWidget {
  const _FocusFilterStrip({
    required this.title,
    required this.reason,
    required this.onNotNow,
    required this.onSwitch,
  });

  final String title;
  final String reason;
  final VoidCallback onNotNow;
  final VoidCallback onSwitch;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Material(
      key: const ValueKey('focus_filter_banner'),
      color: tokens.accentSoft,
      // The same inset handling as `OfflineBanner`.
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: InSpacing.lg(context),
            vertical: InSpacing.sm,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsetsDirectional.only(top: 1),
                    child: Icon(
                      Icons.filter_alt_outlined,
                      size: 18,
                      color: tokens.accentInk,
                    ),
                  ),
                  const SizedBox(width: InSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            color: tokens.ink,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          reason,
                          style: TextStyle(color: tokens.ink2, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: InSpacing.xs),
              // Under the text, side by side, so a large text size never
              // squeezes the words beside them.
              Wrap(
                alignment: WrapAlignment.end,
                spacing: InSpacing.md(context),
                runSpacing: InSpacing.xs,
                children: [
                  OutlinedButton(
                    key: const ValueKey('focus_filter_not_now'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(64, 40),
                    ),
                    onPressed: onNotNow,
                    child: Text(context.tr('not_now')),
                  ),
                  FilledButton(
                    key: const ValueKey('focus_filter_switch'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(64, 44),
                    ),
                    onPressed: onSwitch,
                    child: Text(context.tr('focus_filter_switch')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
