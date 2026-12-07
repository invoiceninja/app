import 'package:admin/domain/assistant/assistant_account_review.dart';
import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_device_records.dart';

/// What a finding's button does: goes somewhere, or asks the assistant. Never
/// a change by itself.
sealed class AssistantFix {
  const AssistantFix(this.labelKey);

  /// What the button says.
  final String labelKey;

  /// Where it goes, or would if nothing could be asked.
  AssistantLink get link;
}

class AssistantOpenFix extends AssistantFix {
  const AssistantOpenFix(super.labelKey, this.link);

  @override
  final AssistantLink link;
}

/// Sends [textKey], filled with [params], as the user's own message; what that
/// proposes is a card.
class AssistantSayFix extends AssistantFix {
  const AssistantSayFix(
    super.labelKey,
    this.textKey, {
    this.params = const {},
    required this.otherwise,
  });

  final String textKey;
  final Map<String, String> params;

  /// The button while nothing can be sent.
  final AssistantOpenFix otherwise;

  @override
  AssistantLink get link => otherwise.link;
}

/// The account looked over (`review_account`), or what could help
/// (`feature_usage`): a checklist the app draws. The model hears which
/// findings there are, how many and how much; never whose.
class AssistantFindingsAnswer extends AssistantAnswer {
  AssistantFindingsAnswer({
    required this.companyId,
    required this.findings,
    this.fixes = const {},
    this.passed = const [],
    this.unproven = const [],
    this.gap = AssistantGap.sync,
    this.notForThem = const [],
    this.coverage,
    this.suggestions = false,
    this.offersSuggestions = false,
    this.isNew = false,
  }) : dismissed = {for (final f in notForThem) f.check};

  static const String kKind = 'findings';

  final String companyId;
  final List<AssistantFinding> findings;

  /// What each finding's button does; one that isn't here has none.
  final Map<AssistantCheck, AssistantFix> fixes;
  final List<AssistantCheck> passed;
  final List<AssistantCheck> unproven;

  /// Why they are [unproven].
  final AssistantGap gap;

  @override
  final AssistantCoverage? coverage;

  /// What could help, rather than what is wrong.
  final bool suggestions;

  /// The user can ask what could help.
  final bool offersSuggestions;

  /// There is too little in the account to suggest anything from.
  final bool isNew;

  /// Found, and the user said before that it is not for them: put away, with
  /// the way to have each back.
  final List<AssistantFinding> notForThem;

  /// Found nothing on this device, which isn't all there is. What nothing
  /// ever proves isn't among them, or nothing could ever look good.
  List<AssistantCheck> get unchecked => [
    for (final check in unproven)
      if (check.provable) check,
  ];

  /// This device may not hold every record.
  bool get isPartial => !(coverage?.complete ?? true);

  /// What is not for them, said here or before, and what was opened: kept with
  /// the answer, whose reply can scroll away and come back.
  final Set<AssistantCheck> dismissed;
  bool showsPassed = false;
  bool showsUnproven = false;
  bool showsNotForThem = false;

  @override
  String get kind => kKind;

  // Nothing found is an answer too.
  @override
  bool get isEmpty => false;

  @override
  List<AssistantLink> get links => [
    for (final f in findings)
      if (fixes[f.check] case final fix?) fix.link,
  ];

  @override
  List<Map<String, Object?>> get modelRows => [
    for (final f in findings)
      {
        'section': f.check.section.name,
        'finding': f.check.id,
        if (f.count > 0) 'count': f.count,
        if (f.tally.amounts.isNotEmpty)
          'amounts': [
            for (final e in f.tally.amounts.entries)
              '${e.value} in '
                  '${e.key.isEmpty ? 'the company\'s currency' : 'currency_id ${e.key}'}',
          ].join('; '),
      },
  ];

  @override
  Map<String, Object?> get modelMeta {
    final note = [
      if (findings.isEmpty)
        suggestions
            ? isNew
                  ? 'There is too little in the account yet to suggest '
                        'anything from: say so kindly.'
                  : isPartial
                  ? 'Nothing on this device suggests anything: say that, no '
                        'more.'
                  : 'There is nothing to suggest: say so warmly.'
            : unchecked.isNotEmpty
            ? 'Nothing was found on this device: say that, no more.'
            : 'Nothing was found that needs doing: say so warmly.',
      if (unproven.isNotEmpty)
        'The ${unproven.length} checks_not_proven found nothing on this '
            'device, which may not hold every record: never call them passed'
            '${unchecked.isEmpty ? '.' : ', or the account all clear.'}',
      if (unchecked.isNotEmpty && gap != AssistantGap.sync)
        'Archived or deleted clients\' records are not checked, and a Sync '
            'does not change that: never suggest one.',
    ].join(' ');
    return {
      if (!suggestions) 'checks_passed': passed.length,
      if (unproven.isNotEmpty) 'checks_not_proven': unproven.length,
      if (note.isNotEmpty) 'note': note,
    };
  }
}
