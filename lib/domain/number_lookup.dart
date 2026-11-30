/// The answer to "is this number already another record's?" — see
/// `NumberAvailabilityRepository` (docs/form-fields.md § A number the server
/// holds unique is checked before the save).
enum NumberLookup {
  /// Another record of the company holds it: the server would refuse the
  /// save. Blocks Save.
  taken,

  /// The server answered and no other record holds it.
  free,

  /// The server could not be asked (offline, a timeout, an error) and no
  /// stored record holds it. Never blocks: the outbox's 422 is the backstop.
  unknown,
}
