import 'package:flutter/widgets.dart';

import 'package:admin/app/assistant_controller.dart';
import 'package:admin/app/env.dart';

/// Ends the lookups of an assistant reply when a phone or tablet app goes to
/// the background: the OS is about to cut their connections, and one cut that
/// way would sit "working" until its timeout. Ending them now marks the reply
/// Interrupted, with Retry (docs/ai-assistant.md § Motion and feel).
///
/// A reply still being written carries on: the server finishes it, and it is
/// there when the app comes back. Desktop and web keep running, and a change
/// being made is never stopped.
class AssistantLifecycleObserver with WidgetsBindingObserver {
  AssistantLifecycleObserver(this.assistant);

  final AssistantController assistant;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!Env.isMobile) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      assistant.interruptReply();
    }
  }
}
