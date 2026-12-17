import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:admin/data/services/connectivity_watcher.dart';

/// The user guide's screenshots need the app offline on demand — a queued
/// change, the offline banner, a draft — and the iOS Simulator can't cut one
/// app's network. In a capture build only (`GuideShotFlags.enabled`, the
/// `GUIDE_SHOTS` define), `Services` wraps the live watcher in this, and the
/// screenshot bridge flips [forced]. Every other build never constructs it
/// (docs/in-app-help.md).
class GuideShotConnectivity extends ConnectivityWatcher {
  GuideShotConnectivity(this._inner, this.forced);

  final ConnectivityWatcher _inner;

  /// True: report offline, whatever the device says.
  final ValueListenable<bool> forced;

  @override
  Future<bool> get isOnline async => forced.value ? false : _inner.isOnline;

  /// The device's own "back online", while not forced offline — and the
  /// switch turning off, so a queue held back by it drains.
  @override
  Stream<void> get onOnline {
    late StreamController<void> out;
    StreamSubscription<void>? sub;
    var wasForced = forced.value;
    void onForced() {
      if (wasForced && !forced.value) out.add(null);
      wasForced = forced.value;
    }

    out = StreamController<void>(
      onListen: () {
        sub = _inner.onOnline.listen((_) {
          if (!forced.value) out.add(null);
        }, onError: out.addError);
        forced.addListener(onForced);
      },
      onCancel: () async {
        forced.removeListener(onForced);
        await sub?.cancel();
      },
    );
    return out.stream;
  }

  @override
  Stream<bool> get isOnlineStream {
    late StreamController<bool> out;
    StreamSubscription<bool>? sub;
    var last = true;
    void emit() => out.add(forced.value ? false : last);
    void onForced() => emit();
    out = StreamController<bool>(
      onListen: () {
        sub = _inner.isOnlineStream.listen((online) {
          last = online;
          emit();
        }, onError: out.addError);
        forced.addListener(onForced);
      },
      onCancel: () async {
        forced.removeListener(onForced);
        await sub?.cancel();
      },
    );
    return out.stream;
  }
}
