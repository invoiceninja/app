import 'package:flutter_test/flutter_test.dart';

import 'package:admin/ui/features/settings/views/advanced/e_invoice/e_invoice_constants.dart';

/// Unit coverage for [visibleEInvoiceTypes] — the pure filter behind the
/// E-Invoice type dropdown. Mirrors React's `shouldShowPEPPOLOption` /
/// `shouldShowVERIFACTUOption` gating: PEPPOL needs Enterprise access + a
/// PEPPOL-network country; VERIFACTU needs the build flag + hosted + Spain;
/// an already-selected value always stays so the user can switch away.
void main() {
  // Defaults to the most-restrictive state so each test overrides only the
  // dimension it exercises.
  List<String> visible({
    String? selectedType,
    String? countryId,
    bool hasEnterpriseAccess = false,
    bool isHosted = false,
    bool verifactuFlagEnabled = false,
  }) => visibleEInvoiceTypes(
    selectedType: selectedType,
    countryId: countryId,
    hasEnterpriseAccess: hasEnterpriseAccess,
    isHosted: isHosted,
    verifactuFlagEnabled: verifactuFlagEnabled,
  );

  const germany = '276'; // PEPPOL-network country
  const france = '250'; // PEPPOL-network country (e-invoicing mandate)
  const usa = '840'; // neither PEPPOL nor Spain
  const spain = kEInvoiceCountryIdSpain; // '724' — not a PEPPOL country

  group('PEPPOL gating', () {
    test('shown with Enterprise access in a PEPPOL country', () {
      expect(
        visible(countryId: germany, hasEnterpriseAccess: true),
        contains(kEInvoiceTypePEPPOL),
      );
    });

    test('shown for France with Enterprise access on hosted (regression — '
        'was omitted from kPeppolCountries, blocking French PEPPOL '
        'onboarding)', () {
      expect(
        visible(countryId: france, hasEnterpriseAccess: true, isHosted: true),
        contains(kEInvoiceTypePEPPOL),
      );
    });

    test('shown for Finland with Enterprise access (React ba20e15a added '
        'FI to PEPPOL_COUNTRIES; the server registers FI)', () {
      expect(
        visible(countryId: '246', hasEnterpriseAccess: true, isHosted: true),
        contains(kEInvoiceTypePEPPOL),
      );
    });

    // invoiceninja/ui#3305: a self-hosted French company can't register on
    // the PEPPOL network.
    test('hidden for France on self-hosted', () {
      expect(
        visible(countryId: france, hasEnterpriseAccess: true),
        isNot(contains(kEInvoiceTypePEPPOL)),
      );
      // Still offered when already saved, so the user can switch away.
      expect(
        visible(
          countryId: france,
          hasEnterpriseAccess: true,
          selectedType: kEInvoiceTypePEPPOL,
        ),
        contains(kEInvoiceTypePEPPOL),
      );
    });

    test('hidden without Enterprise access even in a PEPPOL country', () {
      expect(
        visible(countryId: germany, hasEnterpriseAccess: false),
        isNot(contains(kEInvoiceTypePEPPOL)),
      );
    });

    test('hidden in a non-PEPPOL country even with Enterprise access', () {
      expect(
        visible(countryId: usa, hasEnterpriseAccess: true),
        isNot(contains(kEInvoiceTypePEPPOL)),
      );
    });

    test('hidden when country is null', () {
      expect(
        visible(countryId: null, hasEnterpriseAccess: true),
        isNot(contains(kEInvoiceTypePEPPOL)),
      );
    });

    test('already-selected PEPPOL stays visible (switch-away safety)', () {
      // Lapsed plan + wrong country, but PEPPOL is the saved value.
      expect(
        visible(
          selectedType: kEInvoiceTypePEPPOL,
          countryId: usa,
          hasEnterpriseAccess: false,
        ),
        contains(kEInvoiceTypePEPPOL),
      );
    });
  });

  group('VERIFACTU gating', () {
    test('shown only with flag + hosted + Spain', () {
      expect(
        visible(countryId: spain, isHosted: true, verifactuFlagEnabled: true),
        contains(kEInvoiceTypeVERIFACTU),
      );
    });

    test('hidden when the build flag is off', () {
      expect(
        visible(countryId: spain, isHosted: true, verifactuFlagEnabled: false),
        isNot(contains(kEInvoiceTypeVERIFACTU)),
      );
    });

    test('hidden when not hosted', () {
      expect(
        visible(countryId: spain, isHosted: false, verifactuFlagEnabled: true),
        isNot(contains(kEInvoiceTypeVERIFACTU)),
      );
    });

    test('hidden outside Spain', () {
      expect(
        visible(countryId: germany, isHosted: true, verifactuFlagEnabled: true),
        isNot(contains(kEInvoiceTypeVERIFACTU)),
      );
    });

    test('already-selected VERIFACTU stays visible (switch-away safety)', () {
      expect(
        visible(
          selectedType: kEInvoiceTypeVERIFACTU,
          countryId: spain,
          verifactuFlagEnabled: false,
        ),
        contains(kEInvoiceTypeVERIFACTU),
      );
    });
  });

  group('always-on standards', () {
    test('EN16931 is always offered regardless of plan/country', () {
      final result = visible(countryId: null);
      expect(result, contains(kEInvoiceTypeEN16931));
    });

    test('the OrderX quote standards are not invoice types', () {
      // CreateEDocument has no OrderX branch for an invoice: picked here, it
      // silently produced a ZUGFeRD EN16931 file. React offers them only as
      // the quote type.
      final result = visible(
        countryId: germany,
        hasEnterpriseAccess: true,
        isHosted: true,
        verifactuFlagEnabled: true,
      );
      for (final orderX in kEQuoteTypes) {
        expect(result, isNot(contains(orderX)), reason: orderX);
        expect(kEInvoiceTypes, isNot(contains(orderX)), reason: orderX);
      }
    });

    test('a company that saved an OrderX type still sees it, last', () {
      // Saved before the list dropped them: a blank picker would hide what
      // the company has, and the note under it says what invoices get.
      for (final orderX in kEQuoteTypes) {
        final result = visible(countryId: germany, selectedType: orderX);
        expect(result.last, orderX);
        expect(result.where((t) => t == orderX), hasLength(1));
        expect(eInvoiceTypeIsQuoteOnly(orderX), isTrue);
      }
      expect(eInvoiceTypeIsQuoteOnly(kEInvoiceTypeEN16931), isFalse);
      expect(eInvoiceTypeIsQuoteOnly(null), isFalse);
      // An offered type is not repeated.
      expect(
        visible(
          selectedType: kEInvoiceTypeEN16931,
        ).where((t) => t == kEInvoiceTypeEN16931),
        hasLength(1),
      );
    });

    test('preserves the canonical order of kEInvoiceTypes', () {
      final result = visible(
        countryId: germany,
        hasEnterpriseAccess: true,
        isHosted: true,
        verifactuFlagEnabled: true,
      );
      var lastIndex = -1;
      for (final type in result) {
        final index = kEInvoiceTypes.indexOf(type);
        expect(
          index,
          greaterThan(lastIndex),
          reason: '$type is out of canonical order',
        );
        lastIndex = index;
      }
    });
  });
}
