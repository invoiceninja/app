import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// The shell's strips across the top of the content (offline, certificate,
/// Cloudflare, session expiry, web app) above the screen, with the top safe
/// inset paid once.
///
/// A strip pays the inset itself, inside its own tint (its `SafeArea`), so
/// it never sits under the status bar or the notch. The screen below used
/// to be handed the same inset, and its app bar paid it again: a blank band
/// the height of the status bar under the offline strip on a phone. So while
/// any strip shows, the screen is handed no top inset; while none does, its
/// app bar pays it as before (docs/sidebar-and-shell.md § The shell's strips
/// pay the top inset, and the screen below them does not).
///
/// Whether a strip shows is each strip's own business (a stream, a setting),
/// so it is read from the strips' laid-out height, not asked of them: the
/// strips are laid out before the screen in the same pass (they are the
/// column's fixed children, the screen its flexible one), and the screen is
/// built by a [LayoutBuilder], whose builder runs at its layout. A strip
/// appearing or going changes the screen's height, so its constraints, and
/// the builder runs again. The screen is always under the same
/// [MediaQuery], only its padding varies, so nothing below it remounts.
class ShellBanners extends StatefulWidget {
  const ShellBanners({super.key, required this.banners, required this.child});

  /// The strips, top to bottom. Each renders nothing while it has nothing to
  /// say.
  final List<Widget> banners;

  /// The screen below them, which fills the rest.
  final Widget child;

  @override
  State<ShellBanners> createState() => _ShellBannersState();
}

class _ShellBannersState extends State<ShellBanners> {
  /// Kept across builds: the strips may keep their layout while the screen
  /// is rebuilt, and the builder must then still see their height.
  final _BannersHeight _height = _BannersHeight();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _ReportHeight(
          height: _height,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: widget.banners,
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, _) => MediaQuery.removePadding(
              context: context,
              removeTop: _height.value > 0,
              child: widget.child,
            ),
          ),
        ),
      ],
    );
  }
}

class _BannersHeight {
  double value = 0;
}

/// Records its child's height at each layout.
class _ReportHeight extends SingleChildRenderObjectWidget {
  const _ReportHeight({required this.height, super.child});

  final _BannersHeight height;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderReportHeight(height);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderReportHeight renderObject,
  ) {
    renderObject.height = height;
  }
}

class _RenderReportHeight extends RenderProxyBox {
  _RenderReportHeight(this.height);

  _BannersHeight height;

  @override
  void performLayout() {
    super.performLayout();
    height.value = size.height;
  }
}
