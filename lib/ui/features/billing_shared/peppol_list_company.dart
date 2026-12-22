import 'package:admin/data/models/domain/company.dart';
import 'package:admin/ui/core/list/generic_list_view_model.dart';
import 'package:admin/ui/features/settings/views/advanced/e_invoice/e_invoice_constants.dart';

/// Tracks the active company's e-invoicing, for a list whose rows show the
/// PEPPOL sent / failed mark (`PeppolStatusScope`) or offer the document's XML.
/// Read from the company stream the list already holds, so no row reads the company.
mixin PeppolListCompany<T> on GenericListViewModel<T> {
  bool _companyUsesPeppol = false;
  String? _companyEInvoiceType;
  bool _companyEInvoiceEnabled = false;

  /// The company's `e_invoice_type` is `PEPPOL` — the company layer, which is
  /// the tier React reads.
  bool get companyUsesPeppol => _companyUsesPeppol;

  /// The company's `e_invoice_type`, for the row actions that depend on it
  /// (VERIFACTU allows Delete on a draft invoice only).
  String? get companyEInvoiceType => _companyEInvoiceType;

  /// The company's `enable_e_invoice`, which offers a row's e-invoice download
  /// (the switch React reads for it).
  bool get companyEInvoiceEnabled => _companyEInvoiceEnabled;

  @override
  void onCompanyChanged(Company? company) {
    super.onCompanyChanged(company);
    final type = company?.settings.eInvoiceType;
    final next = type == kEInvoiceTypePEPPOL;
    final enabled = company?.settings.enableEInvoice ?? false;
    if (next == _companyUsesPeppol &&
        type == _companyEInvoiceType &&
        enabled == _companyEInvoiceEnabled) {
      return;
    }
    _companyEInvoiceEnabled = enabled;
    _companyUsesPeppol = next;
    _companyEInvoiceType = type;
    notifyListeners();
  }
}
