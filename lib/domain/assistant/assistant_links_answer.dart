import 'package:admin/domain/assistant/assistant_answer.dart';

/// Where in the app something is: the settings `find_setting` found, the
/// screen `open_screen` named. The user taps one to go there; nothing opens by
/// itself.
class AssistantLinksAnswer extends AssistantAnswer {
  const AssistantLinksAnswer(this.links, {this.note}) : isFallback = false;

  /// Nothing was found: [links] are only a place to look. The model gets no
  /// rows, and [note] says why.
  const AssistantLinksAnswer.notFound(this.links, {required String this.note})
    : isFallback = true;

  static const String kKind = 'links';

  const AssistantLinksAnswer._(
    this.links, {
    required this.note,
    required this.isFallback,
  });

  @override
  final List<AssistantLink> links;

  /// What else the model should know, in a sentence or two.
  final String? note;

  @override
  final bool isFallback;

  @override
  AssistantLinksAnswer without(Set<(String, String?)> places) =>
      links.any((l) => places.contains(l.place))
      ? AssistantLinksAnswer._(
          [
            for (final l in links)
              if (!places.contains(l.place)) l,
          ],
          note: note,
          isFallback: isFallback,
        )
      : this;

  @override
  String get kind => kKind;

  @override
  bool get isEmpty => links.isEmpty;

  @override
  List<Map<String, Object?>> get modelRows => [
    if (!isFallback)
      for (final link in links)
        {
          'title': link.title,
          if (link.crumb.isNotEmpty) 'where': link.crumb,
          if (link.plan case final plan?) 'needs_plan': plan.name,
        },
  ];

  @override
  Map<String, Object?> get modelMeta => {'note': ?note};
}
