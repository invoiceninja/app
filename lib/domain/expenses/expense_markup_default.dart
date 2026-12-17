import 'package:decimal/decimal.dart';

import 'package:admin/domain/expense_invoice_line_item.dart';

/// The markup a user bills expenses at by default, in their own synced
/// settings for the company (`company_user` settings, through
/// `UserSettingsRepository.patchSettings`): `flutter_expense_billing.markup`,
/// a percent as a string ("10", "12.5"). No key, or nothing usable, is no
/// markup. Set in Expense Settings; every way the user bills an expense in
/// the app starts from it (not the AI assistant's project invoice), and the
/// Add items sheet and the Add To Invoice dialog let it be changed for that
/// one bill (docs/invoice-task-lines.md).
abstract final class ExpenseMarkupDefault {
  static const String settingsKey = 'flutter_expense_billing';
  static const String _markup = 'markup';

  /// The stored default, or null for none: a missing or blank value, zero,
  /// or anything [isValidExpenseMarkupPercent] refuses (a hand edit, a
  /// corrupt store) is no markup, never an error.
  static Decimal? fromSettings(Map<String, dynamic>? settings) {
    final raw = settings?[settingsKey];
    if (raw is! Map) return null;
    final value = raw[_markup];
    if (value == null) return null;
    final parsed = Decimal.tryParse('$value'.trim());
    if (parsed == null ||
        parsed <= Decimal.zero ||
        !isValidExpenseMarkupPercent(parsed)) {
      return null;
    }
    return parsed;
  }

  /// For `patchSettings`: [markup] as the default, or the default removed
  /// when it is null or zero.
  static Map<String, Object?> patch(Decimal? markup) => {
    '$settingsKey.$_markup': markup == null || markup <= Decimal.zero
        ? null
        : markup.toString(),
  };
}
