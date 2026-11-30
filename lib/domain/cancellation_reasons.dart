/// Why an account is being cancelled: the list Cancel Account offers
/// (docs/signup-attribution.md § Cancel Account). A leaf: it imports nothing.
library;

/// One reason. [slug] is what the server stores (`cancellation_reason`), so
/// it is frozen once a build ships; [labelKey] and [detailKey] are
/// translation keys.
class CancellationReason {
  const CancellationReason(this.slug, this.labelKey, {this.detailKey});

  final String slug;
  final String labelKey;

  /// The prompt of the text box shown under this reason once it is picked,
  /// or null when the reason takes no detail.
  final String? detailKey;

  /// Other's box is a few sentences; the rest take a name or two.
  bool get detailIsMultiline => slug == 'other';
}

/// The reasons, in the order they are shown: fixed (so counts stay
/// comparable over time), Other last.
const List<CancellationReason> kCancellationReasons = [
  CancellationReason(
    'business_closing',
    'cancellation_reason_business_closing',
  ),
  CancellationReason(
    'double_entry_accounting',
    'cancellation_reason_double_entry_accounting',
  ),
  CancellationReason('too_expensive', 'cancellation_reason_too_expensive'),
  CancellationReason(
    'missing_features',
    'cancellation_reason_missing_features',
    detailKey: 'cancellation_reason_features_prompt',
  ),
  CancellationReason('too_hard', 'cancellation_reason_too_hard'),
  CancellationReason(
    'switching_tools',
    'cancellation_reason_switching_tools',
    detailKey: 'cancellation_reason_tool_prompt',
  ),
  CancellationReason('payment_issues', 'cancellation_reason_payment_issues'),
  CancellationReason('temporary_need', 'cancellation_reason_temporary_need'),
  // Its own key, not Transifex's `other`: that one is blank or English in a
  // dozen locales, and a dangling adjective in Japanese ("他の").
  CancellationReason(
    'other',
    'cancellation_reason_other',
    detailKey: 'cancellation_reason_other_prompt',
  ),
];

/// The `cancellation_message` the server emails to Invoice Ninja's staff:
/// the reason's English label ([englishLabel] resolves it), then the detail
/// the user typed, if any. English whatever the user's language, so every
/// email reads the same. Empty with no reason, as the field was before.
String cancellationMessage({
  required CancellationReason? reason,
  required String detail,
  required String Function(String key) englishLabel,
}) {
  if (reason == null) return '';
  final label = englishLabel(reason.labelKey);
  final typed = detail.trim();
  return typed.isEmpty ? label : '$label: $typed';
}
