import 'package:admin/ui/core/utils/pending_browser_tab.dart';

/// Native half of the [PendingBrowserTab] seam: there is no tab to hold
/// open — the caller launches the system browser once the address is known.
PendingBrowserTab? openPendingBrowserTab() => null;
