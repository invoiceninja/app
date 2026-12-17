import 'package:admin/data/models/domain/company.dart';
import 'package:admin/ui/core/list/generic_list_view_model.dart';
import 'package:admin/ui/features/settings/views/advanced/e_invoice/e_invoice_constants.dart';

/// Tracks whether the active company sends by PEPPOL, for a list whose rows
/// show the PEPPOL sent / failed mark (`PeppolStatusScope`). Read from the
/// company stream the list already holds, so no row reads the company.
mixin PeppolListCompany<T> on GenericListViewModel<T> {
  bool _companyUsesPeppol = false;
  String? _companyEInvoiceType;

  /// The company's `e_invoice_type` is `PEPPOL` — the company layer, which is
  /// the tier React reads.
  bool get companyUsesPeppol => _companyUsesPeppol;

  /// The company's `e_invoice_type`, for the row actions that depend on it
  /// (VERIFACTU allows Delete on a draft invoice only).
  String? get companyEInvoiceType => _companyEInvoiceType;

  @override
  void onCompanyChanged(Company? company) {
    super.onCompanyChanged(company);
    final type = company?.settings.eInvoiceType;
    final next = type == kEInvoiceTypePEPPOL;
    if (next == _companyUsesPeppol && type == _companyEInvoiceType) return;
    _companyUsesPeppol = next;
    _companyEInvoiceType = type;
    notifyListeners();
  }
}
