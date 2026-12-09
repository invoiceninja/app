import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_windows/webview_flutter_windows.dart';

import 'package:admin/ui/core/widgets/windows_web_view.dart';
import 'package:admin/ui/features/auth/widgets/turnstile_check_web.dart'
    if (dart.library.io) 'package:admin/ui/features/auth/widgets/turnstile_check_io.dart'
    as platform;

final _log = Logger('Turnstile');

/// Cloudflare's site key for Invoice Ninja's signups, React's
/// (`VITE_CLOUDFLARE_SITE_ID`). Not a secret: every page that shows the check
/// carries it.
const String kTurnstileSiteKey = '0x4AAAAAAAO8cuP69uruzdUz';

/// The page the native apps show the check on: on a host the site key allows,
/// as a page loaded from a string has none on Windows (`web/turnstile.html`).
/// Without `.html`: the hosted site's Worker answers that with a redirect here.
const String kTurnstilePage = 'https://admin.invoicing.co/turnstile';

/// Whether this device can show Cloudflare's Turnstile: a web view on iOS,
/// Android, macOS and Windows, or the page itself on the web. Not Linux, which
/// has no web view the app ships, so email signup goes to the browser there
/// (docs/signup-turnstile.md).
bool get turnstileAvailable {
  if (kIsWeb) return true;
  if (isWindowsWebView) return true;
  return defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.macOS;
}

/// Where the check stands.
enum TurnstileState {
  /// Running, out of sight; most people are never asked anything.
  checking,

  /// It wants the person to do something, so it shows.
  asking,

  /// A token, waiting for the signup to take it.
  passed,

  /// It could not run, or would not pass.
  failed,
}

/// The check a signup carries (docs/signup-turnstile.md): a token, once
/// Cloudflare has one, and a fresh one after each try.
class TurnstileController extends ChangeNotifier {
  TurnstileState _state = TurnstileState.checking;
  TurnstileState get state => _state;

  String? _token;

  /// The token to send, or null.
  String? get token => _token;

  /// Why it failed, Cloudflare's code.
  String? _error;
  String? get error => _error;

  VoidCallback? _reset;
  bool _disposed = false;

  /// What the page said.
  @visibleForTesting
  void handle(String message) {
    if (_disposed) return;
    if (message.startsWith('token:')) {
      _token = message.substring(6);
      _error = null;
      _state = TurnstileState.passed;
    } else if (message == 'expired') {
      _token = null;
      _state = TurnstileState.checking;
    } else if (message.startsWith('error:')) {
      _token = null;
      _error = message.substring(6);
      _state = TurnstileState.failed;
      _log.info('Turnstile failed: $_error');
    } else if (message == 'interactive') {
      _state = TurnstileState.asking;
    } else {
      return;
    }
    notifyListeners();
  }

  /// The token, as soon as there is one, or null if the check fails or
  /// [timeout] passes first. While Cloudflare is asking the person something
  /// it waits for the answer, however long.
  Future<String?> waitForToken({
    Duration timeout = const Duration(seconds: 15),
  }) async {
    bool settled() => _token != null || _state == TurnstileState.failed;
    if (settled()) return _token;
    final done = Completer<String?>();
    void listen() {
      if (!done.isCompleted && settled()) done.complete(_token);
    }

    addListener(listen);
    final timer = Timer(timeout, () {
      if (_state != TurnstileState.asking && !done.isCompleted) {
        done.complete(null);
      }
    });
    try {
      return await done.future;
    } finally {
      timer.cancel();
      removeListener(listen);
    }
  }

  /// A token goes with one signup only: another is asked for, after one the
  /// server took or refused, or a check that failed.
  void reset() {
    _token = null;
    _error = null;
    _state = TurnstileState.checking;
    _reset?.call();
    notifyListeners();
  }

  void _attach(VoidCallback reset) => _reset = reset;

  @override
  void dispose() {
    _disposed = true;
    _reset = null;
    super.dispose();
  }
}

/// Cloudflare's Turnstile, on the signup form: out of sight while it checks,
/// and Cloudflare's own box when it asks something. It sends what happens to
/// [controller].
class TurnstileCheck extends StatefulWidget {
  const TurnstileCheck({required this.controller, super.key});

  final TurnstileController controller;

  @override
  State<TurnstileCheck> createState() => _TurnstileCheckState();
}

class _TurnstileCheckState extends State<TurnstileCheck> {
  WebViewController? _flutter;
  WebviewController? _windows;
  StreamSubscription<dynamic>? _messages;
  bool _released = false;

  String get _url {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final lang = Localizations.localeOf(context).toLanguageTag();
    return Uri.parse(kTurnstilePage)
        .replace(
          queryParameters: {'theme': dark ? 'dark' : 'light', 'lang': lang},
        )
        .toString();
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onState);
  }

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (kIsWeb) {
      widget.controller._attach(
        platform.renderTurnstile(
          siteKey: kTurnstileSiteKey,
          dark: Theme.of(context).brightness == Brightness.dark,
          onMessage: widget.controller.handle,
        ),
      );
    } else if (isWindowsWebView) {
      unawaited(_startWindows(_url));
    } else if (turnstileAvailable) {
      _startFlutter(_url);
    }
  }

  void _onState() {
    if (mounted) setState(() {});
  }

  void _startFlutter(String url) {
    final WebViewController controller;
    try {
      controller = WebViewController();
    } on Object catch (e) {
      // No web view plugin (a widget test): the check cannot run.
      _log.info('Turnstile has no web view: $e');
      widget.controller.handle('error:webview');
      return;
    }
    controller
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel(
        'Turnstile',
        onMessageReceived: (m) => widget.controller.handle(m.message),
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onWebResourceError: (e) {
            if (e.isForMainFrame ?? true) {
              widget.controller.handle('error:network');
            }
          },
        ),
      );
    if (defaultTargetPlatform != TargetPlatform.macOS) {
      controller.setBackgroundColor(Colors.transparent);
    }
    unawaited(controller.loadRequest(Uri.parse(url)));
    widget.controller._attach(
      () => unawaited(controller.runJavaScript('resetTurnstile()')),
    );
    _flutter = controller;
  }

  Future<void> _startWindows(String url) async {
    final controller = await startWindowsWebView();
    if (controller == null) {
      widget.controller.handle('error:webview');
      return;
    }
    if (!mounted || _released) {
      unawaited(disposeWindowsWebView(controller));
      return;
    }
    _windows = controller;
    _messages = controller.webMessage.listen((m) {
      if (m is String) widget.controller.handle(m);
    });
    widget.controller._attach(
      () => unawaited(controller.executeScript('resetTurnstile()')),
    );
    try {
      await controller.setBackgroundColor(Colors.transparent);
      await controller.loadUrl(url);
    } catch (e) {
      widget.controller.handle('error:webview');
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _released = true;
    widget.controller.removeListener(_onState);
    widget.controller._attach(() {});
    unawaited(_messages?.cancel());
    if (_windows case final windows?) unawaited(disposeWindowsWebView(windows));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final asking = widget.controller.state == TurnstileState.asking;
    final Widget view = switch ((_flutter, _windows)) {
      (final flutter?, _) => WebViewWidget(controller: flutter),
      (_, final windows?) => Webview(windows),
      _ when kIsWeb => platform.turnstileView(),
      _ => const SizedBox.shrink(),
    };
    // Cloudflare's box is 300 × 65. Out of sight it is still laid out, at one
    // pixel: a web view of no size may run nothing.
    return AnimatedSize(
      duration: const Duration(milliseconds: 150),
      child: SizedBox(
        height: asking ? 72 : 1,
        width: 320,
        child: Opacity(opacity: asking ? 1 : 0, child: view),
      ),
    );
  }
}
