/// A bank link the server will not make, or did not make: the transaction or
/// the expense is taken, deleted or of the wrong kind
/// (docs/expense-review-inbox.md § A refused link is its own settle path).
///
/// Thrown by the `linkToExpense` handler, which first applies the fresh copies
/// of both records it read. `SyncRepository._attempt` catches it before any
/// other failure path: the row is deleted, what its batch queued after it is
/// discarded, one notice names [reasonKey], and nothing counts it as landed.
/// It is never retried: a re-send meets the same records.
class LinkRefusedException implements Exception {
  const LinkRefusedException(this.reasonKey, {this.label});

  /// The translation key of the notice, e.g. `link_refused_expense_linked`.
  final String reasonKey;

  /// The expense it was about, as its notice names it: `#number`, else its
  /// vendor's name; null when neither is known. Two refusals of one bulk
  /// Confirm are then told apart.
  final String? label;

  /// This refusal naming [label].
  LinkRefusedException labelled(String? label) =>
      LinkRefusedException(reasonKey, label: label);

  @override
  String toString() => 'LinkRefusedException($reasonKey)';
}

/// The transaction could not be read back after the server answered a link
/// with nothing, so whether the link was made is unknown. Not settled as
/// landed — what the link's batch queued after it was built on the link —
/// but retried as [cause] would be: a re-sent link is harmless (the server
/// skips one that landed, and the read-back then finds it).
class LinkReadBackFailedException implements Exception {
  const LinkReadBackFailedException(this.cause);

  final Object cause;

  @override
  String toString() => 'LinkReadBackFailedException($cause)';
}
