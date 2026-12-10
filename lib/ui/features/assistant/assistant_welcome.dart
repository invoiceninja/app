import 'dart:async';

import 'package:admin/app/assistant_controller.dart';
import 'package:admin/app/assistant_switch.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/services/assistant/assistant_api.dart';
import 'package:admin/domain/assistant/assistant_availability.dart';
import 'package:admin/domain/upgrade/upgrade_launcher.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/assistant/assistant_reply.dart';
import 'package:admin/ui/features/assistant/assistant_style.dart';
import 'package:admin/ui/features/settings/widgets/plan_gate_banner.dart';
import 'package:admin/utils/formatting.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

/// The assistant where there is no chat yet (docs/ai-assistant.md § Welcome):
/// what it is good for, then, on a page of its own, the one thing between the
/// user and it, so that nobody agrees to what they were not shown. An admin
/// turns it on for the company, and each person agrees for themselves, in
/// that order and in the same place; a plan without it says which plans have
/// it.
class AssistantWelcome extends StatefulWidget {
  const AssistantWelcome({
    super.key,
    required this.controller,
    required this.formatter,
    required this.onNotNow,
    required this.onWhatCan,
  });

  final AssistantController controller;
  final Formatter? formatter;
  final VoidCallback onNotNow;
  final VoidCallback onWhatCan;

  @override
  State<AssistantWelcome> createState() => _AssistantWelcomeState();
}

class _AssistantWelcomeState extends State<AssistantWelcome> {
  final _focus = FocusNode(debugLabel: 'Assistant welcome');
  final _scroll = ScrollController();

  /// Whether there is more to read below.
  final _more = ValueNotifier(false);

  /// What went wrong with the last tap.
  String? _errorKey;

  /// The step on screen, and whether the one before it led here.
  late AssistantEntry _step = widget.controller.entry;
  bool _second = false;

  /// Whether what it is good for was read, and left.
  bool _read = false;

  bool get _pitching => !_read && _step != AssistantEntry.upsell;

  /// A page's button lands where the last one's was: a second click of that
  /// one is not an answer to this one.
  Timer? _arming;
  static const _armDelay = Duration(milliseconds: 500);

  AssistantController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _controller
      ..focusWelcome = _takeFocus
      ..addListener(_onController);
    // After the frame: the read tells the panel above this one.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_controller.refreshStarters());
    });
  }

  @override
  void dispose() {
    _controller.removeListener(_onController);
    if (_controller.focusWelcome == _takeFocus) _controller.focusWelcome = null;
    _arming?.cancel();
    _focus.dispose();
    _scroll.dispose();
    _more.dispose();
    super.dispose();
  }

  bool _onMetrics(ScrollMetrics metrics) {
    if (metrics.axis == Axis.vertical) _more.value = metrics.extentAfter > 1;
    return false;
  }

  /// On the welcome, never on a button: a key pressed as it opens agrees to
  /// nothing.
  void _takeFocus() => _focus.requestFocus();

  void _onController() {
    final step = _controller.entry;
    if (step == _step) return;
    final onward =
        _step == AssistantEntry.optIn && step == AssistantEntry.consent;
    setState(() {
      _step = step;
      _second = onward;
      // What was wrong with the last one.
      _errorKey = null;
      if (onward) {
        _turnPage();
      } else {
        _arming?.cancel();
        _arming = null;
      }
    });
  }

  /// To what is asked.
  void _onRead() => setState(() {
    _read = true;
    _turnPage();
  });

  void _turnPage() {
    _arming?.cancel();
    _arming = Timer(_armDelay, () => _arming = null);
    // The button that led here is gone, and the focus with it.
    if (!Env.isTouchPrimary) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _takeFocus();
      });
    }
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _turnOn() async {
    if (_arming != null) return;
    setState(() => _errorKey = null);
    String? error;
    try {
      error = switch (await _controller.setForCompany(on: true)) {
        AssistantSwitchResult.saved => null,
        AssistantSwitchResult.queued ||
        AssistantSwitchResult.failed => 'assistant_error',
        AssistantSwitchResult.refused => 'assistant_not_offered',
      };
    } catch (_) {
      error = 'assistant_error';
    }
    if (mounted) setState(() => _errorKey = error);
    _enter();
  }

  Future<void> _allow() async {
    if (_arming != null) return;
    setState(() => _errorKey = null);
    String? error;
    try {
      await _controller.giveConsent();
    } on AssistantRefusal catch (e) {
      error = e.type == AssistantErrorType.assistantDisabled
          ? 'assistant_off'
          : 'assistant_error';
    } catch (_) {
      error = 'assistant_error';
    }
    if (mounted) setState(() => _errorKey = error);
    _enter();
  }

  /// Into the chat, with the keyboard, once there is one.
  void _enter() {
    if (_controller.entry != AssistantEntry.chat || Env.isTouchPrimary) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _controller.focus());
  }

  Future<void> _upgrade() async {
    final router = GoRouter.maybeOf(context);
    String? path() => router?.routerDelegate.currentConfiguration.uri.path;
    final before = path();
    await launchUpgrade(context);
    // It went to the Plan page, which is behind this one.
    if (mounted && path() != before) widget.onNotNow();
  }

  /// What it can be asked: plain things, each of which it answers well.
  List<String> _examples() {
    final can = _controller.abilities;
    return [
      'assistant_starter_overdue',
      can.mayCreate
          ? 'assistant_example_create'
          : 'assistant_starter_top_client',
      'assistant_starter_payments_week',
      // Where a setting is, the server can say.
      _controller.offers('find_setting')
          ? 'assistant_example_reminders'
          : _controller.offers('find_quotes')
          ? 'assistant_starter_quotes_waiting'
          : 'assistant_starter_due_week',
    ];
  }

  /// Whether this plan's upgrade may be offered here: to the owner, on a build
  /// that may sell it.
  bool _offersUpgrade(BuildContext context) {
    final session = context.read<Services?>()?.auth.session.value;
    return session != null &&
        planGateCopyOf(context, PlanGateLevel.pro, session).cta;
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    const gap = 20.0;
    final pitch = _Pitch(
      examples: _examples(),
      offersChanges: _controller.offersChanges,
      onWhatCan: widget.onWhatCan,
    );
    final upsell = _step == AssistantEntry.upsell;
    return Focus(
      focusNode: _focus,
      skipTraversal: true,
      child: LayoutBuilder(
        builder: (context, box) {
          final large = _isLargeText(context);
          // A phone on its side: what it does beside which plans have it, so
          // neither is out of sight.
          final beside = upsell && box.maxWidth >= 640 && !large;
          final asks = !upsell && !_pitching;
          // The buttons stay in view while the words scroll, but not where
          // that leaves the words no room, nor where they are what is agreed
          // to: there they come after them.
          final pinned = !asks && (beside || (box.maxHeight >= 480 && !large));
          // Side by side where height is short.
          final actions = _actions(context, inRow: beside);
          final ask = _ask(context);
          final words = AnimatedSwitcher(
            duration: InMotion.of(context)(InMotion.base),
            layoutBuilder: (child, leaving) => Stack(
              alignment: AlignmentDirectional.topStart,
              children: [...leaving, ?child],
            ),
            child: KeyedSubtree(
              key: ValueKey((_step, _pitching)),
              child: _pitching
                  ? pitch
                  : beside
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: pitch),
                        const SizedBox(width: gap),
                        Expanded(child: ask),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (upsell) ...[
                          pitch,
                          Divider(height: 29, color: theme.border),
                        ],
                        if (_second) const _TurnedOn(),
                        ask,
                      ],
                    ),
            ),
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: NotificationListener<ScrollMetricsNotification>(
                        onNotification: (n) => _onMetrics(n.metrics),
                        child: NotificationListener<ScrollUpdateNotification>(
                          onNotification: (n) => _onMetrics(n.metrics),
                          child: SingleChildScrollView(
                            controller: _scroll,
                            child: _Sized(
                              [
                                words,
                                if (!pinned && actions != null)
                                  Padding(
                                    padding: const EdgeInsets.only(top: gap),
                                    child: actions,
                                  ),
                              ],
                              maxWidth: beside ? 960 : 560,
                              // At the end of the page, where that is in view.
                              minHeight: asks ? box.maxHeight : 0,
                            ),
                          ),
                        ),
                      ),
                    ),
                    // It goes on below.
                    PositionedDirectional(
                      start: 0,
                      end: 0,
                      bottom: 0,
                      child: _MoreBelow(_more),
                    ),
                  ],
                ),
              ),
              if (pinned && actions != null) ...[
                Divider(height: 1, color: theme.border),
                _Sized([actions], maxWidth: 560),
              ],
            ],
          );
        },
      ),
    );
  }

  /// What the user is asked, word for word, or which plans have it.
  Widget _ask(BuildContext context) {
    final theme = context.inTheme;
    return switch (_step) {
      AssistantEntry.optIn => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Heading(context.tr('assistant_consent_heading')),
          const SizedBox(height: 12),
          _Box(
            icon: Icons.lock_outline,
            children: [
              _Words(
                context.tr('assistant_optin_body', {
                  'company': _controller.companyName,
                }),
              ),
            ],
          ),
        ],
      ),
      AssistantEntry.upsell => _Box(
        icon: Icons.workspace_premium_outlined,
        children: [
          Text(
            context.tr('assistant_plan'),
            style: TextStyle(
              color: theme.ink,
              fontSize: 15,
              fontWeight: FontWeight.w600,
              height: 1.4,
            ),
          ),
        ],
      ),
      _ => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Heading(
            // Turned on by now, it is only theirs to start.
            context.tr(
              _second
                  ? 'assistant_consent_heading_on'
                  : 'assistant_consent_heading',
            ),
          ),
          const SizedBox(height: InSpacing.xs),
          _Words(context.tr('assistant_consent_ai')),
          const SizedBox(height: 12),
          _Facts([
            ('assistant_fact_sent', 'assistant_fact_sent_body'),
            // What a build agrees to: the server stores chats from version 3.
            if (kAssistantConsentVersion >= 3)
              ('assistant_fact_deleted', 'assistant_consent_saved'),
            ('assistant_fact_approve', 'assistant_fact_approve_body'),
            // Hosted pays for it: a self-hosted server's own key has no limit.
            if (_controller.isHosted)
              ('assistant_fact_limit', 'assistant_fact_limit_body'),
            ('assistant_fact_off', 'assistant_fact_off_body'),
          ]),
        ],
      ),
    };
  }

  /// Not now under the one way on, or beside it ([inRow]), under what stands in
  /// its way; null where there is none (a build that may not sell the plan).
  Widget? _actions(BuildContext context, {required bool inRow}) {
    if (_step == AssistantEntry.upsell) {
      if (!_offersUpgrade(context)) return null;
      return ValueListenableBuilder(
        valueListenable: upgradeBusy,
        builder: (context, busy, _) => _Actions(
          inRow: inRow,
          label: context.tr('upgrade'),
          busy: busy,
          onNotNow: widget.onNotNow,
          onPressed: () => unawaited(_upgrade()),
        ),
      );
    }
    if (_pitching) {
      return _Actions(
        key: const ValueKey('pitch'),
        inRow: inRow,
        label: context.tr('assistant_continue_button'),
        busy: false,
        onNotNow: widget.onNotNow,
        onPressed: _onRead,
      );
    }
    final optIn = _step == AssistantEntry.optIn;
    final busy = optIn ? _controller.isSwitching : _controller.isConsentBusy;
    final offline = !_controller.isOnline;
    final note = offline ? 'assistant_offline' : _errorKey;
    return _Actions(
      // A new button, so a key held on the first never presses the second.
      key: ValueKey(_step),
      inRow: inRow,
      note: note == null ? null : context.tr(note),
      noteColor: offline ? null : context.inTheme.overdue,
      label: context.tr(optIn ? 'assistant_enable' : 'assistant_consent_allow'),
      busy: busy,
      onNotNow: widget.onNotNow,
      // Nothing is sent offline, nor as the user leaves the company.
      onPressed: offline || _controller.sessionChanging
          ? null
          : () => unawaited(optIn ? _turnOn() : _allow()),
    );
  }
}

bool _isLargeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(14) > 20;

/// [children] down the middle: a phone on its side is far wider than they need.
/// The first at the top of [minHeight], the last at its end.
class _Sized extends StatelessWidget {
  const _Sized(this.children, {required this.maxWidth, this.minHeight = 0});

  final List<Widget> children;
  final double maxWidth;
  final double minHeight;

  @override
  Widget build(BuildContext context) => Center(
    heightFactor: 1,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth, minHeight: minHeight),
      child: Padding(
        padding: const EdgeInsets.all(kAssistantPad),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    ),
  );
}

/// What a page asks, which is what there is to hear as it is turned to.
class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    headingLevel: 2,
    liveRegion: true,
    child: Text(
      text,
      style: TextStyle(
        color: context.inTheme.ink,
        fontSize: 24,
        fontWeight: FontWeight.w700,
        height: 1.2,
      ),
    ),
  );
}

/// What it is good for, in things to say to it. They are not buttons: there is
/// no chat to say them in yet.
class _Pitch extends StatelessWidget {
  const _Pitch({
    required this.examples,
    required this.offersChanges,
    required this.onWhatCan,
  });

  /// Their keys.
  final List<String> examples;
  final bool offersChanges;
  final VoidCallback onWhatCan;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: theme.accent,
              borderRadius: BorderRadius.circular(InRadii.r3),
            ),
            child: Icon(Icons.auto_awesome, size: 22, color: theme.onAccent),
          ),
        ),
        const SizedBox(height: 16),
        Semantics(
          header: true,
          headingLevel: 2,
          child: Text(
            context.tr('assistant_welcome_heading'),
            style: TextStyle(
              color: theme.ink,
              fontSize: 26,
              fontWeight: FontWeight.w700,
              height: 1.2,
            ),
          ),
        ),
        const SizedBox(height: InSpacing.sm),
        Text(
          context.tr(
            offersChanges ? 'assistant_welcome_body' : 'assistant_empty_read',
          ),
          style: TextStyle(color: theme.ink2, fontSize: 16, height: 1.5),
        ),
        const SizedBox(height: 20),
        AssistantCaps(context.tr('assistant_for_example')),
        const SizedBox(height: InSpacing.sm),
        for (final (i, key) in examples.indexed)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 6),
            child: _Example(context.tr(key)),
          ),
        const SizedBox(height: InSpacing.xs),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: AssistantWhatCanButton(onPressed: onWhatCan),
        ),
        const SizedBox(height: 12),
        // It knows the business only as the account is set up.
        Text(
          context.tr('assistant_works_from_settings'),
          style: TextStyle(color: theme.ink2, fontSize: 14, height: 1.45),
        ),
      ],
    );
  }
}

/// Fades out the last line in view while there is [more] to read.
class _MoreBelow extends StatelessWidget {
  const _MoreBelow(this.more);

  final ValueListenable<bool> more;

  @override
  Widget build(BuildContext context) {
    final surface = context.inTheme.assistantPage;
    return IgnorePointer(
      child: ValueListenableBuilder(
        valueListenable: more,
        builder: (context, more, _) => AnimatedOpacity(
          opacity: more ? 1 : 0,
          duration: InMotion.of(context)(InMotion.fast),
          child: Container(
            height: 32,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [surface.withValues(alpha: 0), surface],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Something to say to it, in its own words.
class _Example extends StatelessWidget {
  const _Example(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.accentSoft,
        borderRadius: BorderRadius.circular(InRadii.r3),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Text(
          '“$text”',
          semanticsLabel: text,
          style: TextStyle(color: theme.accentInk, fontSize: 15, height: 1.35),
        ),
      ),
    );
  }
}

/// What the user agrees to, a point at a time.
class _Facts extends StatelessWidget {
  const _Facts(this.facts);

  /// The keys of each point and what it means.
  final List<(String, String)> facts;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return AssistantCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, (title, body)) in facts.indexed) ...[
            if (i > 0) Divider(height: 1, thickness: 1, color: theme.border),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ExcludeSemantics(
                    child: Container(
                      width: 32,
                      height: 32,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: theme.brightness == Brightness.light
                            ? theme.bg
                            : theme.assistantPage,
                        borderRadius: BorderRadius.circular(InRadii.r2),
                      ),
                      child: Text(
                        '${i + 1}',
                        textScaler: TextScaler.noScaling,
                        style: TextStyle(
                          color: theme.ink,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 3,
                      children: [
                        Text(
                          context.tr(title),
                          style: TextStyle(
                            color: theme.ink,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            height: 1.35,
                          ),
                        ),
                        _Words(context.tr(body)),
                      ],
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

/// A paragraph the user is agreeing to, as it is written: one not translated
/// yet reads its own way.
class _Words extends StatelessWidget {
  const _Words(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: Text(
      text,
      textDirection: assistantTextDirection(text),
      style: TextStyle(color: context.inTheme.ink2, fontSize: 14, height: 1.5),
    ),
  );
}

/// The first step, done: the second looks much like it.
class _TurnedOn extends StatelessWidget {
  const _TurnedOn();

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: InSpacing.sm + 2),
      child: Row(
        children: [
          Icon(Icons.check_circle, size: 18, color: theme.paid),
          const SizedBox(width: InSpacing.sm),
          Expanded(
            child: Text(
              '${context.tr('assistant')} · ${context.tr('active')}',
              style: TextStyle(color: theme.paid, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

/// The calm box the words that matter sit in.
class _Box extends StatelessWidget {
  const _Box({required this.icon, required this.children});

  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return AssistantCard(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 20, color: theme.ink2),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: children,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Actions extends StatelessWidget {
  const _Actions({
    super.key,
    required this.label,
    required this.busy,
    required this.onNotNow,
    required this.onPressed,
    required this.inRow,
    this.note,
    this.noteColor,
  });

  /// Beside each other, rather than one under the other.
  final bool inRow;
  final String label;
  final bool busy;
  final VoidCallback onNotNow;

  /// Null where it can't be done now.
  final VoidCallback? onPressed;

  /// Why not, or what went wrong.
  final String? note;
  final Color? noteColor;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(InRadii.r3),
    );
    final notNow = TextButton(
      style: TextButton.styleFrom(
        minimumSize: const Size(64, 44),
        foregroundColor: theme.ink,
        shape: shape,
      ),
      onPressed: onNotNow,
      child: Text(
        context.tr('assistant_not_now'),
        style: const TextStyle(fontSize: 15),
      ),
    );
    final go = FilledButton(
      style: FilledButton.styleFrom(
        minimumSize: Size(64, inRow ? 44 : 52),
        shape: shape,
      ),
      onPressed: busy ? null : onPressed,
      child: busy
          ? SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: theme.ink3,
                semanticsLabel: label,
              ),
            )
          : Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 16),
            ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (note case final note?) ...[
          Semantics(
            liveRegion: true,
            child: Text(
              note,
              style: TextStyle(color: noteColor ?? theme.ink2, height: 1.4),
            ),
          ),
          const SizedBox(height: InSpacing.sm + 2),
        ],
        if (!inRow) ...[
          go,
          const SizedBox(height: InSpacing.xs),
          notNow,
        ] else
          Row(
            children: [
              notNow,
              SizedBox(width: InSpacing.md(context)),
              Expanded(child: go),
            ],
          ),
      ],
    );
  }
}
