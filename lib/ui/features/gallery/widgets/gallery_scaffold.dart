import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/nav_history_controller.dart';
import 'package:admin/app/router.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/repositories/gallery_repository.dart';
import 'package:admin/data/services/gallery/gallery_client.dart';
import 'package:admin/domain/gallery/gallery_links.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/utils/external_url.dart';

/// The frame every gallery page shares: its own `Scaffold` (nothing above a
/// full page brings one on a narrow viewport, CLAUDE.md § Design system), a
/// back arrow — the gallery is not a sidebar destination — and a way out to
/// the website.
class GalleryScaffold extends StatelessWidget {
  const GalleryScaffold({
    super.key,
    required this.title,
    required this.body,
    this.isRoot = false,
    this.showSiteLinkLabel = false,
    this.siteUrl,
    this.actions = const [],
  });

  final String title;
  final Widget body;

  /// The browse page: its back arrow goes back in history. An item or set
  /// page goes *up*, to the gallery.
  final bool isRoot;

  /// Spell out "invoiceninja.org" rather than show the icon alone.
  final bool showSiteLinkLabel;

  /// The page this screen mirrors on the website; the gallery's home when
  /// null.
  final String? siteUrl;
  final List<Widget> actions;

  void _back(BuildContext context) {
    if (!isRoot) {
      // Up, to the URL parent: the history controller replaces rather than
      // appends (docs/architecture.md § Navigation).
      context.go(kGalleryRoute);
      return;
    }
    final history = context.read<NavHistoryController?>();
    if (history != null && history.canGoBack) {
      history.back();
      return;
    }
    final services = context.read<Services?>();
    context.go(defaultPostLoginRoute(services?.auth.session.value));
  }

  @override
  Widget build(BuildContext context) {
    final given = siteUrl ?? '';
    final site =
        context.read<GalleryRepository?>()?.websiteUrl ?? galleryWebsiteUrl();
    final url = given.isNotEmpty ? given : '$site/templates/';
    final host = Uri.tryParse(url)?.host.replaceFirst('www.', '') ?? '';
    final open = context.tr('gallery_open_website');
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: context.tr('back'),
          icon: const BackButtonIcon(),
          onPressed: () => _back(context),
        ),
        title: Text(title),
        actions: [
          ...actions,
          if (showSiteLinkLabel)
            TextButton.icon(
              onPressed: () => openExternalUrl(context, url),
              icon: const Icon(Icons.open_in_new, size: 18),
              label: Text(host),
              iconAlignment: IconAlignment.end,
            )
          else
            IconButton(
              tooltip: open,
              icon: const Icon(Icons.open_in_new),
              onPressed: () => openExternalUrl(context, url),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: body,
    );
  }
}
