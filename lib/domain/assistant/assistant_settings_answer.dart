import 'package:admin/domain/assistant/assistant_answer.dart';

/// One setting as the company has it, and where it is changed.
class AssistantSetting {
  const AssistantSetting(this.link, this.value, {this.said});

  final AssistantLink link;

  /// As its page shows it: "Net 30", "Enabled", the whole of a footer.
  final String value;

  /// What the model is told it is, where that isn't [value]: text the company
  /// wrote itself can hold anything (bank details, a phone, an address), so it
  /// stays on screen.
  final String? said;
}

/// How the company is set up (`get_settings`): each setting with its value,
/// and a link to where it is changed. The app shows every value; the model is
/// told [AssistantSetting.said] of the ones that stay on screen, and reads the
/// rest through the projector.
class AssistantSettingsAnswer extends AssistantAnswer {
  const AssistantSettingsAnswer(this.settings, {this.note});

  static const String kKind = 'settings';

  final List<AssistantSetting> settings;

  /// What else the model should know, in a sentence or two.
  final String? note;

  @override
  String get kind => kKind;

  @override
  bool get isEmpty => settings.isEmpty;

  @override
  List<AssistantLink> get links => [for (final s in settings) s.link];

  @override
  List<Map<String, Object?>> get modelRows => [
    for (final s in settings)
      {
        'setting': s.link.title,
        'value': s.said ?? s.value,
        'where': s.link.crumb,
      },
  ];

  @override
  Map<String, Object?> get modelMeta => {'note': ?note};
}
