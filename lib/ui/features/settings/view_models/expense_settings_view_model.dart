import 'package:decimal/decimal.dart';

import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/repositories/user_settings_repository.dart';
import 'package:admin/domain/expense_invoice_line_item.dart';
import 'package:admin/domain/expenses/expense_markup_default.dart';
import 'package:admin/ui/features/settings/view_models/settings_draft_view_model.dart';

/// State holder for Settings → Expense Settings. Mixes top-level `company.*`
/// expense toggles (mark_paid, should_be_invoiced, convert_expense_currency,
/// invoice_expense_documents, notify_vendor_when_paid, the mailbox block,
/// and the expense-tax pair) with the cascade
/// `company.settings.defaultExpensePaymentTypeId` field. All lifecycle plumbing
/// (load/watch/dirty/reset/save and the override-binding machinery) lives on
/// [SettingsDraftViewModel] — same one-line subclass pattern as
/// `TaskSettingsViewModel` / `ProductSettingsViewModel`.
///
/// Plus one field that is not the company's: the user's own default expense
/// markup ([ExpenseMarkupDefault], a synced `flutter_` setting). It is part of
/// the page's draft (dirty, Save, Discard and its Undo cover it), but it is
/// saved through [UserSettingsRepository.patchSettings], and only when it
/// changed, so a page whose only change is the markup sends no company PUT.
class ExpenseSettingsViewModel extends SettingsDraftViewModel {
  ExpenseSettingsViewModel({
    required super.repo,
    required super.companyId,
    this.userSettings,
    this.useCommaAsDecimalPlace = false,
    String Function(Decimal markup)? formatMarkup,
    this.markupNotSavedMessage = 'Your default markup could not be saved.',
  }) : _format = formatMarkup;

  /// What [submitError] says when the markup can't be kept: no settings row
  /// on the device yet (a login stores it), so `patchSettings` would write
  /// nothing.
  final String markupNotSavedMessage;
  String? _markupError;

  @override
  String? get submitError => _markupError ?? super.submitError;

  /// Null where the page is shown without one (a test): the markup is then
  /// never loaded or saved.
  final UserSettingsRepository? userSettings;

  /// How the markup is typed: the company's decimal separator.
  final bool useCommaAsDecimalPlace;

  final String Function(Decimal markup)? _format;

  Decimal? _markupSaved;
  String _markupText = '';
  bool _markupTyped = false;

  /// The default markup as typed; empty for none.
  String get markupText => _markupText;

  /// The default as last loaded or saved; null for none.
  Decimal? get markupSaved => _markupSaved;

  /// The typed default: zero for blank, null while it is no valid markup.
  Decimal? get markup => parseExpenseMarkupPercent(
    _markupText,
    useCommaAsDecimalPlace: useCommaAsDecimalPlace,
  );

  bool get markupValid => markup != null;

  bool get _markupDirty {
    if (!_markupTyped) return false;
    final typed = markup;
    if (typed == null) return true;
    return typed != (_markupSaved ?? Decimal.zero);
  }

  String _textFor(Decimal? markup) =>
      markup == null ? '' : (_format?.call(markup) ?? markup.toString());

  void setMarkupText(String text) {
    _markupText = text;
    _markupTyped = true;
    notifyListeners();
  }

  @override
  Future<void> load() async {
    await super.load();
    await _loadMarkup();
  }

  Future<void> _loadMarkup() async {
    final repo = userSettings;
    if (repo == null) return;
    Decimal? stored;
    try {
      stored = ExpenseMarkupDefault.fromSettings(
        await repo.getSettings(companyId),
      );
    } catch (_) {
      stored = null;
    }
    _markupSaved = stored;
    if (!_markupTyped) _markupText = _textFor(stored);
    notifyListeners();
  }

  @override
  bool get isDirty => super.isDirty || _markupDirty;

  @override
  void reset() {
    _markupTyped = false;
    _markupText = _textFor(_markupSaved);
    super.reset();
  }

  @override
  Object? draftSnapshot() => _ExpenseSettingsSnapshot(
    super.draftSnapshot(),
    _markupText,
    _markupTyped,
  );

  @override
  void restoreDraftSnapshot(Object snapshot) {
    if (snapshot is! _ExpenseSettingsSnapshot) return;
    _markupText = snapshot.markupText;
    _markupTyped = snapshot.markupTyped;
    final company = snapshot.company;
    if (company != null) {
      super.restoreDraftSnapshot(company);
    } else {
      notifyListeners();
    }
  }

  @override
  Future<Company?> save() async {
    final typed = markup;
    // The field shows why; Save is held back while it does.
    if (typed == null) return null;
    _markupError = null;
    final markupDirty = _markupDirty;
    Company? saved = initialCompany ?? const Company();
    if (super.isDirty) {
      saved = await super.save();
      if (saved == null) return null;
    }
    if (markupDirty) {
      final next = typed > Decimal.zero ? typed : null;
      final repo = userSettings;
      try {
        // `patchSettings` is a no-op without the row a login stores, and
        // answers false for that as for no change: ask first, so a default
        // that went nowhere never reads as saved.
        if (repo != null) {
          if (await repo.getSettings(companyId) == null) {
            throw StateError('no settings row');
          }
          await repo.patchSettings(
            companyId: companyId,
            patch: ExpenseMarkupDefault.patch(next),
          );
        }
      } catch (_) {
        _markupError = markupNotSavedMessage;
        notifyListeners();
        return null;
      }
      _markupSaved = next;
      _markupTyped = false;
      _markupText = _textFor(next);
      notifyListeners();
    }
    return saved;
  }
}

class _ExpenseSettingsSnapshot {
  const _ExpenseSettingsSnapshot(
    this.company,
    this.markupText,
    this.markupTyped,
  );
  final Object? company;
  final String markupText;
  final bool markupTyped;
}
