import 'package:flutter/widgets.dart';

import 'package:admin/app/system_search/system_search_indexer.dart';
import 'package:admin/l10n/localization.dart';

/// Connects the device-search indexer to the widget tree: the app's words
/// (the bundled ones, as the home-screen widgets take, never a company's
/// Custom Labels: one index serves every company) and the app's lifecycle,
/// since a pass runs only in the foreground. Draws nothing; inert where the
/// platform has no device search.
class SystemSearchHost extends StatefulWidget {
  const SystemSearchHost({super.key, required this.indexer});

  final SystemSearchIndexer? indexer;

  @override
  State<SystemSearchHost> createState() => _SystemSearchHostState();
}

class _SystemSearchHostState extends State<SystemSearchHost> {
  AppLifecycleListener? _lifecycle;
  Localization? _localization;

  @override
  void initState() {
    super.initState();
    final indexer = widget.indexer;
    if (indexer == null || !indexer.supported) return;
    // A launch that starts hidden (the Mac's menu bar timer) runs no pass.
    final state = WidgetsBinding.instance.lifecycleState;
    indexer.setForeground(state == null || state == AppLifecycleState.resumed);
    _lifecycle = AppLifecycleListener(
      onResume: () => indexer.setForeground(true),
      onHide: () => indexer.setForeground(false),
      onPause: () => indexer.setForeground(false),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final indexer = widget.indexer;
    if (indexer == null || !indexer.supported) return;
    final localization = Localization.of(context);
    if (localization == null || identical(localization, _localization)) {
      return;
    }
    _localization = localization;
    indexer.setLocalization(
      localization.lookupBundled,
      localeTag: Localizations.localeOf(context).toLanguageTag(),
    );
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
