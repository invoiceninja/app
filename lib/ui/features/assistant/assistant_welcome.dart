import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/assistant_controller.dart';
import 'package:admin/app/assistant_switch.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/services/assistant/assistant_api.dart';
import 'package:admin/domain/assistant/assistant_availability.dart';
import 'package:admin/domain/assistant/assistant_suggestions.dart';
import 'package:admin/domain/upgrade/upgrade_launcher.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/assistant/assistant_reply.dart';
import 'package:admin/ui/features/assistant/assistant_suggestion_chips.dart';
import 'package:admin/ui/features/settings/widgets/plan_gate_banner.dart';
import 'package:admin/utils/formatting.dart';

/// The assistant where there is no chat yet (docs/ai-assistant.md § Welcome):
/// what it is good for, then the one thing between the user and it. An admin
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

  /// The second step's button lands where the first one's was: a second click
  /// of that one is not an answer to this one.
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
      _arming?.cancel();
      _arming = onward ? Timer(_armDelay, () => _arming = null) : null;
    });
    if (!onward) return;
    // The button that led here is gone, and the focus with it.
    if (!Env.isTouchPrimary) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _takeFocus();
      });
    }
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _turnOn() async {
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

  /// What it can be asked, the user's own overdue figures first.
  List<AssistantSuggestion> _examples() {
    final can = _controller.abilities;
    final f = widget.formatter;
    final overdue = assistantStarters(
      can: can,
      today: Date.today(),
      overdue: _controller.overdue,
      money: f == null
          ? null
          : (amount, currencyId) => f.money(amount, currencyId: currencyId),
    ).where((s) => s.kind == AssistantSuggestionKind.overdue).firstOrNull;
    return [
      overdue ??
          const AssistantSuggestion(
            AssistantSuggestionKind.overdue,
            'assistant_starter_overdue',
          ),
      if (can.mayCreate)
        const AssistantSuggestion(
          AssistantSuggestionKind.create,
          'assistant_starter_create',
        )
      else
        const AssistantSuggestion(
          AssistantSuggestionKind.topDebtor,
          'assistant_starter_top_debtor',
        ),
      if (_controller.offers('review_account'))
        const AssistantSuggestion(
          AssistantSuggestionKind.review,
          'assistant_starter_review',
        )
      else
        const AssistantSuggestion(
          AssistantSuggestionKind.payments,
          'assistant_starter_payments',
        ),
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
    final gap = InSpacing.lg(context);
    final actions = _actions(context);
    final pitch = _Pitch(
      // Read on the step before.
      examples: _second ? null : _examples(),
      offersChanges: _controller.offersChanges,
      onWhatCan: widget.onWhatCan,
    );
    final ask = AnimatedSwitcher(
      duration: InMotion.of(context)(InMotion.base),
      layoutBuilder: (child, leaving) => Stack(
        alignment: AlignmentDirectional.topStart,
        children: [...leaving, ?child],
      ),
      child: KeyedSubtree(
        key: ValueKey(_step),
        child: _second
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [const _TurnedOn(), _ask(context)],
              )
            : _ask(context),
      ),
    );
    return Focus(
      focusNode: _focus,
      skipTraversal: true,
      child: LayoutBuilder(
        builder: (context, box) {
          final large = _isLargeText(context);
          // A phone on its side: what it does beside what is asked, so neither
          // is out of sight.
          final beside = box.maxWidth >= 640 && !large;
          // The buttons stay in view while the words scroll, but not where
          // that leaves the words no room: there they come after them.
          final pinned = beside || (box.maxHeight >= 480 && !large);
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
                            child: _Sized([
                              if (beside)
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(child: pitch),
                                    SizedBox(width: gap),
                                    Expanded(child: ask),
                                  ],
                                )
                              else ...[
                                pitch,
                                SizedBox(height: gap),
                                ask,
                              ],
                              if (!pinned && actions != null) ...[
                                SizedBox(height: gap),
                                actions,
                              ],
                            ]),
                          ),
                        ),
                      ),
                    ),
                    // What is agreed to goes on under the buttons.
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
      AssistantEntry.optIn => _Box(
        icon: Icons.lock_outline,
        children: [
          _Words(
            context.tr('assistant_optin_body', {
              'company': _controller.companyName,
            }),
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
              fontWeight: FontWeight.w600,
              height: 1.4,
            ),
          ),
        ],
      ),
      _ => _Box(
        icon: Icons.lock_outline,
        children: [
          Semantics(
            header: true,
            headingLevel: 2,
            // Arriving from the first step, it is what there is to hear.
            liveRegion: _second,
            child: Text(
              context.tr('assistant_consent_title'),
              style: TextStyle(
                color: theme.ink,
                fontWeight: FontWeight.w600,
                height: 1.4,
              ),
            ),
          ),
          const SizedBox(height: InSpacing.xs),
          _Words(context.tr('assistant_consent_body')),
          const SizedBox(height: InSpacing.sm),
          // What a build agrees to: the server stores chats from version 3.
          if (kAssistantConsentVersion >= 3) ...[
            _Words(context.tr('assistant_consent_saved')),
            const SizedBox(height: InSpacing.sm),
          ],
          _Words(context.tr('assistant_consent_body_2')),
          const SizedBox(height: InSpacing.sm),
          _Words(context.tr('assistant_consent_off_note')),
        ],
      ),
    };
  }

  /// Not now beside the one way on, under what stands in its way; null where
  /// there is none (a build that may not sell the plan).
  Widget? _actions(BuildContext context) {
    if (_step == AssistantEntry.upsell) {
      if (!_offersUpgrade(context)) return null;
      return ValueListenableBuilder(
        valueListenable: upgradeBusy,
        builder: (context, busy, _) => _Actions(
          label: context.tr('upgrade'),
          busy: busy,
          onNotNow: widget.onNotNow,
          onPressed: () => unawaited(_upgrade()),
        ),
      );
    }
    final optIn = _step == AssistantEntry.optIn;
    final busy = optIn ? _controller.isSwitching : _controller.isConsentBusy;
    final offline = !_controller.isOnline;
    final note = offline ? 'assistant_offline' : _errorKey;
    return _Actions(
      // A new button, so a key held on the first never presses the second.
      key: ValueKey(_step),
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
class _Sized extends StatelessWidget {
  const _Sized(this.children, {this.maxWidth = 960});

  final List<Widget> children;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => Center(
    heightFactor: 1,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Padding(
        padding: EdgeInsets.all(InSpacing.lg(context)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    ),
  );
}

/// What it is good for, in things to say to it. They are not buttons: there is
/// no chat to say them in yet.
class _Pitch extends StatelessWidget {
  const _Pitch({
    this.examples,
    required this.offersChanges,
    required this.onWhatCan,
  });

  /// Null where they were read already: only its name is left.
  final List<AssistantSuggestion>? examples;
  final bool offersChanges;
  final VoidCallback onWhatCan;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final examples = this.examples;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: theme.accentSoft,
        borderRadius: BorderRadius.circular(InRadii.r3),
      ),
      child: Stack(
        children: [
          // Decoration, in the room the words leave.
          if (examples != null && !_isLargeText(context))
            PositionedDirectional(
              bottom: -14,
              end: -18,
              child: ExcludeSemantics(
                child: Icon(
                  Icons.auto_awesome,
                  size: 132,
                  color: theme.accent.withValues(alpha: 0.12),
                ),
              ),
            ),
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              16,
              16,
              16,
              examples == null ? 16 : 8,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: theme.accent,
                        borderRadius: BorderRadius.circular(InRadii.r2),
                      ),
                      child: Icon(
                        Icons.auto_awesome,
                        size: 22,
                        color: theme.onAccent,
                      ),
                    ),
                    const SizedBox(width: InSpacing.sm + 4),
                    Expanded(
                      child: Semantics(
                        header: true,
                        headingLevel: 2,
                        child: Text(
                          context.tr('assistant_empty_heading'),
                          style: TextStyle(
                            color: theme.ink,
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                            letterSpacing: -0.2,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                if (examples != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    context.tr(
                      offersChanges
                          ? 'assistant_empty_body'
                          : 'assistant_empty_read',
                    ),
                    style: TextStyle(color: theme.ink2, height: 1.45),
                  ),
                  const SizedBox(height: 14),
                  for (final (i, e) in examples.indexed)
                    Padding(
                      padding: EdgeInsets.only(top: i == 0 ? 0 : 12),
                      child: _Example(e),
                    ),
                  SizedBox(
                    height: Env.isTouchPrimary ? InSpacing.xs : InSpacing.sm,
                  ),
                  AssistantWhatCanButton(onPressed: onWhatCan),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Fades out the last line in view while there is [more] to read.
class _MoreBelow extends StatelessWidget {
  const _MoreBelow(this.more);

  final ValueListenable<bool> more;

  @override
  Widget build(BuildContext context) {
    final surface = context.inTheme.surface;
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

class _Example extends StatelessWidget {
  const _Example(this.example);

  final AssistantSuggestion example;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return Row(
      children: [
        // Bare: in a tile it would look like a button.
        Icon(example.icon, size: 18, color: theme.accentInk),
        const SizedBox(width: InSpacing.sm + 4),
        Expanded(
          child: Text(
            example.label(context),
            style: TextStyle(
              color: theme.ink,
              fontWeight: FontWeight.w500,
              height: 1.3,
            ),
          ),
        ),
      ],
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
      style: TextStyle(color: context.inTheme.ink2, fontSize: 13, height: 1.5),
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
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.surfaceAlt,
        border: Border.all(color: theme.border),
        borderRadius: BorderRadius.circular(InRadii.r3),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: theme.ink2),
          const SizedBox(width: InSpacing.sm + 2),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: children,
            ),
          ),
        ],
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
    this.note,
    this.noteColor,
  });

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
    final notNow = OutlinedButton(
      style: OutlinedButton.styleFrom(minimumSize: const Size(64, 44)),
      onPressed: onNotNow,
      child: Text(context.tr('assistant_not_now')),
    );
    final go = FilledButton(
      style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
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
          : Text(label, textAlign: TextAlign.center),
    );
    // Very large text: each needs the whole width.
    final stacked = _isLargeText(context);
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
        if (stacked) ...[
          go,
          const SizedBox(height: InSpacing.sm),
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
