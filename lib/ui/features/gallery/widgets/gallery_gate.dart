import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/router.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/repositories/gallery_repository.dart';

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

  @override
  void initState() {
    super.initState();
    _repo = context.read<GalleryRepository?>();
    final repo = _repo;
    if (repo == null) {
      _leave();
    } else if (repo.available.value != true) {
      unawaited(
        repo.ensureAvailable().then((ok) {
          if (!ok) _leave();
        }),
      );
    }
  }

  void _leave() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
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
      builder: (context, available, _) => available == true
          ? widget.child
          : const Scaffold(body: Center(child: CircularProgressIndicator())),
    );
  }
}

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
