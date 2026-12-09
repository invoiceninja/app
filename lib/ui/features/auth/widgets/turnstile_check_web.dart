import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui_web' as ui_web;

import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

const _viewType = 'invoiceninja-turnstile';
const _script =
    'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit';

web.HTMLDivElement? _box;
bool _registered = false;

/// On the web the check runs in this page, which is on a host its site key
/// allows (admin.invoicing.co), in a box the app shows ([turnstileView]).
/// Returns how to ask for another token.
VoidCallback renderTurnstile({
  required String siteKey,
  required bool dark,
  required void Function(String message) onMessage,
}) {
  final box = _box = web.HTMLDivElement()
    ..style.width = '100%'
    ..style.height = '100%';
  if (!_registered) {
    _registered = true;
    ui_web.platformViewRegistry.registerViewFactory(_viewType, (_) => _box!);
  }
  String? widget;
  void render() {
    final turnstile = web.window.getProperty<JSObject?>('turnstile'.toJS);
    if (turnstile == null) return;
    final options = JSObject()
      ..setProperty('sitekey'.toJS, siteKey.toJS)
      ..setProperty('theme'.toJS, (dark ? 'dark' : 'light').toJS)
      ..setProperty('appearance'.toJS, 'interaction-only'.toJS)
      ..setProperty(
        'callback'.toJS,
        ((JSString token) => onMessage('token:${token.toDart}')).toJS,
      )
      ..setProperty('expired-callback'.toJS, (() => onMessage('expired')).toJS)
      ..setProperty(
        'error-callback'.toJS,
        ((JSAny? code) {
          onMessage('error:${code ?? ''}');
          return true.toJS;
        }).toJS,
      )
      ..setProperty(
        'before-interactive-callback'.toJS,
        (() => onMessage('interactive')).toJS,
      );
    widget = (turnstile.callMethod<JSString?>(
      'render'.toJS,
      box,
      options,
    ))?.toDart;
  }

  if (web.window.hasProperty('turnstile'.toJS).toDart) {
    render();
  } else {
    final script = web.HTMLScriptElement()
      ..src = _script
      ..async = true;
    script.onload = ((web.Event _) => render()).toJS;
    script.onerror = ((web.Event _) => onMessage('error:load')).toJS;
    web.document.head!.append(script);
  }
  return () {
    final turnstile = web.window.getProperty<JSObject?>('turnstile'.toJS);
    if (turnstile != null && widget != null) {
      turnstile.callMethod<JSAny?>('reset'.toJS, widget!.toJS);
    }
  };
}

Widget turnstileView() => const HtmlElementView(viewType: _viewType);
