/// Carries how a report should open across the navigation that opens it: the
/// AI assistant ran it one way, and "Open full report" shows it that way.
///
/// Held in memory, never in the URL, which only says which handoff it is
/// (`/reports/invoice?handoff=3`): the address is remembered and gone back to,
/// and a report's whole arrangement is not one. Taken once; an address whose
/// handoff is gone opens the report as it was left. Provided at the app root
/// (`main.dart`) and read as `context.read<ReportHandoffController?>()`.
class ReportHandoffController {
  int _seq = 0;
  ({String report, Map<String, dynamic> state})? _waiting;

  /// The report [identifier] is to open in [state]
  /// (`ReportsViewModel.reportViewState`); the number to take it by.
  int offer(String identifier, Map<String, dynamic> state) {
    _waiting = (report: identifier, state: state);
    return ++_seq;
  }

  /// What [seq] hands over for [identifier], once; null when it is gone.
  Map<String, dynamic>? take(int seq, String identifier) {
    final waiting = _waiting;
    if (waiting == null || seq != _seq || waiting.report != identifier) {
      return null;
    }
    _waiting = null;
    return waiting.state;
  }
}
