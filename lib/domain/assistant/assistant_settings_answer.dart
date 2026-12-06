import 'package:admin/domain/assistant/assistant_answer.dart';

/// One setting as the company has it, and where it is changed.
class AssistantSetting {
  const AssistantSetting(this.link, this.value);

  final AssistantLink link;

  /// As its page shows it: "Net 30", "Enabled", the whole of a footer.
  final String value;
}

/// How the company is set up (`get_settings`): each setting with its value,
/// and a link to where it is changed. The model reads the values the projector
/// lets through; the app shows them all.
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
      {'setting': s.link.title, 'value': s.value, 'where': s.link.crumb},
  ];

  @override
  Map<String, Object?> get modelMeta => {'note': ?note};
}
