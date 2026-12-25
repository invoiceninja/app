import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/router.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/repositories/gallery_repository.dart';
import 'package:admin/domain/gallery/gallery_links.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/empty_state.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_scaffold.dart';

/// Shows [child] only once the gallery is live (docs/template-gallery.md
/// § Nothing shows until the gallery is live): a gallery page reached
/// before then — a typed address, a stale restored route, a link — goes
/// home instead of showing a page that can't load.
class GalleryGate extends StatefulWidget {
  const GalleryGate({super.key, required this.child});

  final Widget child;

  @override
  State<GalleryGate> createState() => _GalleryGateState();
}

class _GalleryGateState extends State<GalleryGate> {
  GalleryRepository? _repo;
  bool _checking = false;
  bool _offline = false;

  @override
  void initState() {
    super.initState();
    _repo = context.read<GalleryRepository?>();
    if (_repo == null) {
      _leave();
    } else {
      _live = _repo!.available.value == true;
      _repo!.available.addListener(_onAvailable);
      if (!_live) unawaited(_check(force: false));
    }
  }

  @override
  void dispose() {
    _repo?.available.removeListener(_onAvailable);
    super.dispose();
  }

  /// Whether the gallery was live here.
  bool _live = false;

  /// A live gallery stops being one only when the Debug Panel's switch is
  /// turned off: check again, which leaves the page unless the public gallery
  /// answers.
  void _onAvailable() {
    final live = _repo!.available.value;
    if (live == true) {
      _live = true;
    } else if (live == false && _live) {
      _live = false;
      if (!_checking) unawaited(_check(force: false));
    }
  }

  /// The branch stays mounted when the user leaves it, and go_router doesn't
  /// rebuild a page it already has, so a link back to the same gallery page
  /// only brings this one back on screen — where a check that failed has to run
  /// again, or its spinner never ends.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final onScreen = TickerMode.valuesOf(context).enabled;
    final repo = _repo;
    if (onScreen && repo != null && !_checking && !_offline && repo.checkDue) {
      unawaited(_check(force: false));
    }
  }

  Future<void> _check({required bool force}) async {
    final repo = _repo!;
    setState(() {
      _checking = true;
      _offline = false;
    });
    final ok = force ? await repo.recheck() : await repo.ensureAvailable();
    if (!mounted) return;
    setState(() => _checking = false);
    if (ok) return;
    // No answer (offline, busy) from a gallery seen live this session: say
    // so and let them retry — the link they followed isn't lost. Anything
    // else goes home: an answer that isn't the gallery's means it isn't live,
    // and a gallery never seen live (before launch) never shows, offline
    // page included.
    if (repo.lastFailureTransient && repo.seenLive) {
      setState(() => _offline = true);
    } else {
      _leave();
    }
  }

  void _leave() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Only off a gallery page: the check can outlast the visit, and the user
      // may be in the middle of something else by now.
      final at = GoRouter.of(context).routerDelegate.currentConfiguration.uri;
      if (!_isGalleryPath(at.path)) return;
      final services = context.read<Services?>();
      context.go(defaultPostLoginRoute(services?.auth.session.value));
    });
  }

  @override
  Widget build(BuildContext context) {
    final repo = _repo;
    if (repo == null) return const SizedBox.shrink();
    return ValueListenableBuilder<bool?>(
      valueListenable: repo.available,
      builder: (context, available, _) {
        if (available == true) return widget.child;
        if (!_offline || _checking) {
          // Nothing of the gallery, not even its title: until the check
          // passes there may be no gallery.
          return Scaffold(
            body: Center(
              child: Semantics(
                label: context.tr('loading'),
                child: const CircularProgressIndicator(),
              ),
            ),
          );
        }
        return GalleryScaffold(
          title: context.tr('templates'),
          isRoot: true,
          body: EmptyState(
            icon: Icons.cloud_off_outlined,
            title: context.tr('gallery_offline_title'),
            subtitle: context.tr('gallery_offline_body'),
            action: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
              onPressed: () => _check(force: true),
              icon: const Icon(Icons.refresh),
              label: Text(context.tr('retry')),
            ),
          ),
        );
      },
    );
  }
}

bool _isGalleryPath(String path) =>
    path == kGalleryRoute || path.startsWith('$kGalleryRoute/');

/// Builds with whether the gallery is live, running the check the first
/// time it is drawn — for a surface whose *layout* changes with it (an intro
/// row that gains a button), where an invisible child would still cost a gap.
class GalleryLiveBuilder extends StatefulWidget {
  const GalleryLiveBuilder({super.key, required this.builder});

  final Widget Function(BuildContext context, bool live) builder;

  @override
  State<GalleryLiveBuilder> createState() => _GalleryLiveBuilderState();
}

class _GalleryLiveBuilderState extends State<GalleryLiveBuilder> {
  GalleryRepository? _repo;

  @override
  void initState() {
    super.initState();
    _repo = context.read<GalleryRepository?>();
    final repo = _repo;
    if (repo != null && repo.available.value != true) {
      unawaited(repo.ensureAvailable());
    }
  }

  @override
  Widget build(BuildContext context) {
    final repo = _repo;
    if (repo == null) return widget.builder(context, false);
    return ValueListenableBuilder<bool?>(
      valueListenable: repo.available,
      builder: (context, available, _) =>
          widget.builder(context, available == true),
    );
  }
}

/// Draws [builder]'s widget only while the gallery is live, and nothing at
/// all otherwise — for every way into the gallery (a "Find more" link, a
/// "Browse templates" row). Put it inside the slot of the thing it follows,
/// never as a list child of its own: a hidden child still costs its gap.
class GalleryAvailable extends StatelessWidget {
  const GalleryAvailable({super.key, required this.builder});

  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) => GalleryLiveBuilder(
    builder: (context, live) =>
        live ? builder(context) : const SizedBox.shrink(),
  );
}
