import 'package:web/web.dart' as web;

import 'package:admin/ui/core/utils/pending_browser_tab.dart';

/// Web half of the [PendingBrowserTab] seam: `window.open('', '_blank')`
/// from the tap, so the tab exists before the `await` that finds its
/// address. Null when the browser refused even that (a strict pop-up
/// blocker); the caller then offers the address on a button, whose tap is a
/// fresh activation.
///
/// Opened without `noopener` — a `noopener` open returns no handle to
/// navigate — so [PendingBrowserTab.navigate] clears `opener` before it
/// leaves `about:blank`, which is same-origin until then.
PendingBrowserTab? openPendingBrowserTab() {
  try {
    final tab = web.window.open('', '_blank');
    return tab == null ? null : _WebTab(tab);
  } catch (_) {
    return null;
  }
}

class _WebTab implements PendingBrowserTab {
  _WebTab(this._tab);

  final web.Window _tab;

  @override
  bool get isClosed {
    try {
      return _tab.closed;
    } catch (_) {
      return true;
    }
  }

  @override
  void navigate(String url) {
    try {
      _tab.opener = null;
    } catch (_) {
      // Already cut, or not ours to cut: navigating still works.
    }
    _tab.location.href = url;
  }

  @override
  void close() {
    try {
      _tab.close();
    } catch (_) {
      // Gone already.
    }
  }
}
