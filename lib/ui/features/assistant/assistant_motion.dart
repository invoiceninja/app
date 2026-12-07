import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/l10n/localization.dart';

/// Something new in the conversation — a message, a card — fades in and
/// rises 8 px, once (docs/motion-and-haptics.md: `base`, `out`). [seen] says
/// whether it already appeared, so a row rebuilt or scrolled back into view
/// stays still; [onShown] records that it has. Reduced motion shows it at
/// once.
class AssistantAppear extends StatefulWidget {
  const AssistantAppear({
    super.key,
    required this.seen,
    required this.onShown,
    required this.child,
  });

  final bool seen;
  final VoidCallback onShown;
  final Widget child;

  @override
  State<AssistantAppear> createState() => _AssistantAppearState();
}

class _AssistantAppearState extends State<AssistantAppear>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  /// Made once with the controller — never per build, where each would add a
  /// listener to the controller that nothing removes.
  CurvedAnimation? _curve;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started || widget.seen) return;
    _started = true;
    final duration = InMotion.of(context)(InMotion.base);
    widget.onShown();
    if (duration == Duration.zero) return;
    final controller = AnimationController(vsync: this, duration: duration);
    _controller = controller;
    _curve = CurvedAnimation(parent: controller, curve: InMotion.out);
    // Kept to the end: dropping the transition once it finished would
    // change the tree under the row and reset its state.
    controller.forward();
  }

  void _release() {
    _curve?.dispose();
    _curve = null;
    _controller?.dispose();
    _controller = null;
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curve = _curve;
    if (curve == null) return widget.child;
    return FadeTransition(
      opacity: curve,
      child: AnimatedBuilder(
        animation: curve,
        builder: (context, child) => Transform.translate(
          offset: Offset(0, 8 * (1 - curve.value)),
          child: child,
        ),
        child: widget.child,
      ),
    );
  }
}

/// The wait for a reply: the dots, with words beside them once it is long.
///
/// A screen reader hears each of its two lines once a reply: [heard] holds
/// those it has, and outlives this, which comes and goes between lookups.
class AssistantWaiting extends StatefulWidget {
  const AssistantWaiting({super.key, required this.heard});

  final Set<String> heard;

  @override
  State<AssistantWaiting> createState() => _AssistantWaitingState();
}

class _AssistantWaitingState extends State<AssistantWaiting> {
  String _line = 'assistant_working';
  bool _shown = false;
  late bool _live = widget.heard.add(_line);
  late final List<Timer> _timers;

  @override
  void initState() {
    super.initState();
    _timers = [
      Timer(const Duration(seconds: 4), () => setState(() => _shown = true)),
      Timer(const Duration(seconds: 12), () {
        setState(() {
          _line = 'assistant_working_long';
          _live = widget.heard.add(_line);
        });
      }),
    ];
  }

  @override
  void dispose() {
    for (final timer in _timers) {
      timer.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    liveRegion: _live,
    label: context.tr(_line),
    child: ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            const AssistantTypingDots(),
            if (_shown) ...[
              const SizedBox(width: InSpacing.sm),
              Expanded(
                child: AssistantAppear(
                  key: ValueKey(_line),
                  seen: false,
                  onShown: () {},
                  child: Text(
                    context.tr(_line),
                    style: TextStyle(color: context.inTheme.ink2, fontSize: 13),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

/// Three dots that pulse in turn while the assistant works on a reply.
///
/// It repeats forever, so it runs only while the app is `resumed` and motion
/// is not reduced (docs/motion-and-haptics.md § An animation that repeats
/// forever…), and rests as three still dots otherwise.
class AssistantTypingDots extends StatefulWidget {
  const AssistantTypingDots({super.key});

  @override
  State<AssistantTypingDots> createState() => _AssistantTypingDotsState();
}

class _AssistantTypingDotsState extends State<AssistantTypingDots>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _sync();

  void _sync() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final moving =
        (lifecycle == null || lifecycle == AppLifecycleState.resumed) &&
        !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    if (moving && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!moving && _controller.isAnimating) {
      _controller
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = context.inTheme.ink2;
    return ExcludeSemantics(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < 3; i++) ...[
              if (i > 0) const SizedBox(width: 4),
              Opacity(opacity: _opacity(i), child: _dot(color)),
            ],
          ],
        ),
      ),
    );
  }

  /// Each dot brightens in its third of the cycle; at rest all are dim.
  double _opacity(int i) {
    if (!_controller.isAnimating) return 0.45;
    final t = (_controller.value * 3 - i) % 3;
    final phase = t < 1 ? t : 0.0;
    return 0.3 + 0.7 * (phase < 0.5 ? phase * 2 : (1 - phase) * 2);
  }

  static Widget _dot(Color color) => Container(
    width: 6,
    height: 6,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}
