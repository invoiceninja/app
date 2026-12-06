import 'dart:async';

import 'package:admin/data/services/request_scope.dart';
import 'package:admin/domain/assistant/assistant_device_tools.dart';

/// Answers one device tool for [companyId].
typedef AssistantDeviceHandler =
    Future<AssistantDeviceOutcome> Function(
      String companyId,
      AssistantDeviceCall call, {
      required Future<void> stopped,
    });

/// Runs a conversation's device tools (docs/ai-assistant.md § Tools run on the
/// device), each by its handler, for its company only: a conversation that
/// outlives a company switch learns nothing about the other company, and what
/// a handler requests is sent with its own company's token or not at all.
class AssistantDeviceTools implements AssistantDevicePort {
  const AssistantDeviceTools({
    required this.companyId,
    required this.isActive,
    required this.handlers,
    this.timeout = const Duration(seconds: 75),
  });

  final String companyId;

  /// Whether [companyId] is still the company on screen.
  final bool Function() isActive;
  final Map<String, AssistantDeviceHandler> handlers;
  final Duration timeout;

  @override
  Future<AssistantDeviceOutcome> run(
    AssistantDeviceCall call, {
    required Future<void> stopped,
  }) async {
    const switched = AssistantDeviceRefused(
      'The user switched to another company.',
    );
    if (!isActive()) return switched;
    final handler = handlers[call.tool];
    if (handler == null) {
      return const AssistantDeviceRefused('This app version cannot run it.');
    }
    AssistantDeviceOutcome outcome;
    try {
      outcome = await RequestScope(
        companyId,
      ).run(() => handler(companyId, call, stopped: stopped)).timeout(timeout);
    } on TimeoutException {
      outcome = const AssistantDeviceRefused('It took too long.');
    } catch (_) {
      // Never its message, which could hold what it read.
      outcome = const AssistantDeviceRefused('It could not be worked out.');
    }
    // Before and after: a switch while it ran may have mixed the two.
    return isActive() ? outcome : switched;
  }
}
