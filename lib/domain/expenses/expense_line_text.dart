/// What an expense with no public notes says on a client's invoice, from its
/// own facts: "Parking (City Parking, Dec 12, 2026)", "City Parking, Dec 12,
/// 2026" with no category, "Parking (Dec 12, 2026)" with no vendor.
///
/// Empty when there is neither a category nor a vendor: a date alone
/// describes nothing. Never the cost or the tax, which beside a marked-up
/// price would show the client the markup.
///
/// Plain text in every language, as it is saved on the invoice: the names
/// are the user's own and [date] is already in the company's format.
String suggestedExpenseLineText({
  String category = '',
  String vendor = '',
  String date = '',
}) {
  final what = category.trim();
  final who = vendor.trim();
  final when = date.trim();
  // A category named after its vendor would say it twice.
  final from = who.toLowerCase() == what.toLowerCase() ? '' : who;
  if (what.isEmpty && from.isEmpty) return '';
  final rest = [
    if (from.isNotEmpty) from,
    if (when.isNotEmpty) when,
  ].join(', ');
  if (what.isEmpty) return rest;
  return rest.isEmpty ? what : '$what ($rest)';
}
