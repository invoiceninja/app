import 'package:flutter/widgets.dart';

import 'package:admin/app/assistant_controller.dart';
import 'package:admin/app/env.dart';

/// Ends an assistant reply that is still streaming when a phone or tablet
/// app goes to the background: the OS is about to cut the connection, and a
/// reply cut that way would sit "working" until its idle timeout. Ending it
/// now marks it Interrupted, with Retry, and drops the partial turn
/// (docs/ai-assistant.md § Motion and feel).
///
/// Desktop and web keep streaming: a window in the background still runs.
/// A change being made is never stopped — only the reply.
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
