/// The assistant's tools the app answers itself, from what it already knows:
/// its own pages, its settings, its engines (docs/ai-assistant.md § Tools run
/// on the device). The model's call is checked here, run by an
/// [AssistantDevicePort], and its answer drawn by the app; the model reads only
/// what `AssistantResultProjector.projectAnswer` lets through.
library;

import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_reports.dart';
import 'package:admin/domain/assistant/assistant_screens.dart';
import 'package:admin/domain/assistant/assistant_settings_topics.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';

/// A device tool's call, its [input] checked.
class AssistantDeviceCall {
  const AssistantDeviceCall(this.tool, this.input);

  final String tool;
  final Map<String, Object?> input;

  @override
  String toString() => 'AssistantDeviceCall($tool, $input)';
}

/// Runs device tools. Implemented by `AssistantDeviceTools`; the eval and
/// tests pass their own.
abstract interface class AssistantDevicePort {
  /// Answers [call], or says why not. [stopped] completes when the user stops
  /// the reply: nobody waits for the answer any more.
  Future<AssistantDeviceOutcome> run(
    AssistantDeviceCall call, {
    required Future<void> stopped,
  });
}

sealed class AssistantDeviceOutcome {
  const AssistantDeviceOutcome();
}

class AssistantDeviceAnswered extends AssistantDeviceOutcome {
  const AssistantDeviceAnswered(this.answer);
  final AssistantAnswer answer;
}

/// Why it was not answered, in a sentence the model can explain.
class AssistantDeviceRefused extends AssistantDeviceOutcome {
  const AssistantDeviceRefused(this.message);
  final String message;
}

/// Validates [input] for the device tool [name]. Throws
/// [AssistantToolRefusal].
AssistantDeviceCall mapAssistantDeviceCall(
  String name,
  Object? input, {
  required AssistantPhase phase,
}) {
  final tool = assistantTool(name);
  if (tool == null || !tool.isDevice) {
    throw AssistantToolRefusal(
      AssistantRefusalCode.unknownTool,
      'Unknown tool "$name". This app version cannot run it.',
    );
  }
  if (tool.phase.index > phase.index) {
    throw AssistantToolRefusal(
      AssistantRefusalCode.notInPhase,
      'The tool "$name" is not available yet.',
    );
  }
  if (input is! Map) {
    throw const AssistantToolRefusal(
      AssistantRefusalCode.invalidInput,
      'Tool input must be an object.',
    );
  }
  final args = AssistantToolArgs(name, Map<String, Object?>.from(input));
  final checked = switch (name) {
    'find_setting' => {
      'query':
          args.optionalText('query', max: 100) ??
          (throw args.invalid('query is required.')),
    },
    'open_screen' => {
      'screen':
          args.optionalEnum('screen', {
            for (final s in AssistantScreen.values) s.id,
          }) ??
          (throw args.invalid('screen is required.')),
    },
    'get_settings' => {
      'topics': args.requiredEnums('topics', {
        for (final t in AssistantSettingsTopic.values) t.id,
      }),
    },
    'build_report' => _buildReport(args),
    // Nothing to ask: what is looked at is the app's own list.
    'review_account' || 'feature_usage' => const <String, Object?>{},
    _ => throw StateError('unmapped device tool $name'),
  };
  args.rejectUnknownKeys();
  return AssistantDeviceCall(name, checked);
}

/// Each value one of the app's; whether the report has it is the report's to
/// say ([assistantReportProblem]).
Map<String, Object?> _buildReport(AssistantToolArgs args) {
  final days = args.optionalDays();
  return {
    'report':
        args.optionalEnum('report', kAssistantReports.toSet()) ??
        (throw args.invalid('report is required.')),
    'group_by': ?args.optionalEnum(
      'group_by',
      kAssistantReportGroups.keys.toSet(),
    ),
    'measure': ?args.optionalEnum('measure', kAssistantReportMeasures),
    'range': ?args.optionalEnum('range', kAssistantReportRanges.keys.toSet()),
    'date_from': ?days?.$1,
    'date_to': ?days?.$2,
    'client_id': ?args.optionalId('client_id'),
    'status': ?args.optionalEnums('status', kAssistantReportStatuses),
    'compare': args.optionalBool('compare') ?? false,
  };
}
