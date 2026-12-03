/// A browser tab opened while the user's tap still counts, and pointed at
/// its page once the page's address is known.
///
/// A web build cannot open a tab after an `await`: `window.open` outside the
/// tap's user activation is blocked once the browser's window for it passes
/// (about five seconds in Chrome, one in Safari), and url_launcher opens with
/// `noopener`, so it cannot even tell. A flow that has to fetch the address
/// first (a `one_time_token` for a bank connect) therefore opens an empty tab
/// from the tap, then navigates it — docs/bank-feed-providers.md.
///
/// Conditional-import seam in the house style (default file = web, the
/// `dart.library.io` override = native, where [openPendingBrowserTab] returns
/// null and the caller launches the system browser as usual).
library;

export 'package:admin/ui/core/utils/pending_browser_tab_web.dart'
    if (dart.library.io) 'package:admin/ui/core/utils/pending_browser_tab_io.dart';

/// An empty tab waiting for its address.
abstract interface class PendingBrowserTab {
  /// The user closed it (or it can no longer be reached).
  bool get isClosed;

  /// Points the tab at [url], first cutting its link back to this window.
  void navigate(String url);

  /// Closes the tab — the flow failed or was abandoned.
  void close();
}

/// Opens a [PendingBrowserTab], or null where none can be opened: a native
/// build, or a browser that blocked even a tab opened from the tap.
typedef PendingBrowserTabOpener = PendingBrowserTab? Function();
