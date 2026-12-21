// The header rows and rows are the server's own importer fixtures
// (invoiceninja tests/Feature/Import/*.csv), trimmed.

const freshbooksClients =
    'Organization,First Name,Last Name,Email,Phone,Street,City,'
    'Province/State,Country,Postal Code,Notes\n'
    'Marge Simpson,Marge,Simpson,marge@simpsons.com,867-5309,2587 Sesame '
    'Street,Springfield,Illinois,United States,,\n'
    'X-Men,Scott,Summer,ssummers@xavierscool.edu,987654321,,,,United States,,\n'
    // A second contact of the same organization: one client.
    'X-Men,Jean,Grey,jgrey@xavierscool.edu,,,,,United States,,\n'
    // No organization: a client of its own.
    ',Lone,Wolf,lone@example.com,,,,,,,\n';

const freshbooksInvoices =
    'Client Name,Invoice #,Date Issued,Invoice Status,Date Paid,Item Name,'
    'Item Description,Rate,Quantity,Discount Percentage,Line Subtotal,'
    'Tax 1 Type,Tax 1 Amount,Tax 2 Type,Tax 2 Amount,Line Total,Currency\n'
    'X-Men,0000001,2021-01-28,sent,,General Car Repair,Bumper paint touch '
    'up,65.00,10.00000000,0.0000,650.00,,0.00,,0.00,650.00,USD\n'
    'X-Men,0000001,2021-01-28,sent,,Painting Service,25 hours painting,98.00,'
    '5.00000000,0.0000,490.00,,0.00,,0.00,490.00,USD\n'
    'Marge Simpson,0000002,2021-01-28,paid,2021-02-01,Repair,"Fix, polish",'
    '10.00,1,0,10.00,,0.00,,0.00,10.00,USD\n';

const waveCustomers =
    'customer_name,email,contact_first_name,contact_last_name,'
    'customer_currency,account_number,phone\n'
    'Homer Simpson,homer@simpsons.com,Homer,Connery,USD,,555-875-5245\n'
    'Jessica Jones,jessica@jones.com,Jessica Jones,,AUD,,555-867-5309\n';

const waveAccountingHeader =
    'Transaction ID,Transaction Date,Account Name,Transaction Description,'
    'Transaction Line Description,Amount (One column), ,Debit Amount (Two '
    'Column Approach),Credit Amount (Two Column Approach),Other Accounts for '
    'this Transaction,Customer,Vendor,Invoice Number,Bill Number,Notes / '
    'Memo,Amount Before Sales Tax,Sales Tax Amount,Sales Tax Name,'
    'Transaction Date Added,Transaction Date Last Modified,Account Group,'
    'Account Type,Account ID\n';

const waveAccounting =
    '$waveAccountingHeader'
    '1,2021-01-28,Sales,Mark - 2,Mark - 2 - Repair,294.00,,,294.00,'
    '"Accounts Receivable, Services",Mark,,2,,,294.00,,,2021-01-28,'
    '2021-01-28,Income,Income,\n'
    '1,2021-01-28,Sales,Mark - 2,Mark - 2 - Supply,20.00,,,20.00,'
    '"Accounts Receivable, Services",Mark,,2,,,20.00,,,2021-01-28,'
    '2021-01-28,Income,Income,\n'
    '1,2021-01-28,Accounts Receivable,Mark - 2,Mark - 2,314.00,,314.00,,'
    'Sales,Mark,,2,,,314.00,,,2021-01-28,2021-01-28,Asset,'
    'System Receivable Invoice,\n'
    '2,2021-01-29,Sales,Lucas - 3,Lucas - 3 - Repair,98.00,,,98.00,'
    'Accounts Receivable,Lucas,,3,,,98.00,,,2021-01-29,2021-01-29,Income,'
    'Income,\n'
    '3,2015-12-30,Computer,-hjj,-hjj,96.00,,96.00,,Owner,,,,,,96.00,,,'
    '2015-12-30,2022-02-10,Expense,Operating Expense,\n'
    '3,2015-12-30,Owner,-hjj,-hjj,96.00,,,96.00,Computer,,,,,,96.00,,,'
    '2015-12-30,2022-02-10,Equity,Business Owner Contribution and Drawing,\n';

// Xero's exports: the header rows of real exports (contacts: the template
// Xero says the export matches, `*ContactName` kept as a real capture keeps
// it; invoices: real SalesInvoices_*.csv; items: real InventoryItems-*.csv).
// The rows are made up. See docs/switching-from-another-app.md.

const xeroContactsHeader =
    '*ContactName,AccountNumber,EmailAddress,FirstName,LastName,'
    'POAttentionTo,POAddressLine1,POAddressLine2,POAddressLine3,'
    'POAddressLine4,POCity,PORegion,POPostalCode,POCountry,SAAttentionTo,'
    'SAAddressLine1,SAAddressLine2,SAAddressLine3,SAAddressLine4,SACity,'
    'SARegion,SAPostalCode,SACountry,PhoneNumber,FaxNumber,MobileNumber,'
    'DDINumber,SkypeName,BankAccountName,BankAccountNumber,'
    'BankAccountParticulars,TaxNumber,AccountsReceivableTaxCodeName,'
    'AccountsPayableTaxCodeName,Website,LegalName,Discount,CompanyNumber,'
    'DueDateBillDay,DueDateBillTerm,DueDateSalesDay,DueDateSalesTerm,'
    'SalesAccount,PurchasesAccount,TrackingName1,SalesTrackingOption1,'
    'PurchasesTrackingOption1,TrackingName2,SalesTrackingOption2,'
    'PurchasesTrackingOption2,BrandingTheme,DefaultTaxBills,DefaultTaxSales,'
    'Person1FirstName,Person1LastName,Person1Email,Person1IncludeInEmail,'
    'Person2FirstName,Person2LastName,Person2Email,Person2IncludeInEmail,'
    'Person3FirstName,Person3LastName,Person3Email,Person3IncludeInEmail,'
    'Person4FirstName,Person4LastName,Person4Email,Person4IncludeInEmail,'
    'Person5FirstName,Person5LastName,Person5Email,Person5IncludeInEmail\n';

/// [cells] after the first, as a row of the contacts header's 73 columns.
String _xeroContact(String name, String email, String first, String last) {
  final cells = List.filled(73, '');
  cells[0] = name;
  cells[2] = email;
  cells[3] = first;
  cells[4] = last;
  cells[6] = '1 Main St';
  cells[10] = 'Wellington';
  return '${cells.join(',')}\n';
}

final xeroContacts =
    '$xeroContactsHeader'
    '${_xeroContact('Ridgeway University', 'ap@ridgeway.example', 'Ann', 'Lee')}'
    '${_xeroContact('Bayside Club', 'club@bayside.example', 'Bo', 'Ray')}'
    '${_xeroContact('PowerDirect', 'bills@power.example', '', '')}';

const xeroInvoicesHeader =
    'ContactName,EmailAddress,POAddressLine1,POAddressLine2,POAddressLine3,'
    'POAddressLine4,POCity,PORegion,POPostalCode,POCountry,SAAddressLine1,'
    'SAAddressLine2,SAAddressLine3,SAAddressLine4,SACity,SARegion,'
    'SAPostalCode,SACountry,InvoiceNumber,Reference,InvoiceDate,DueDate,'
    'PlannedDate,Total,TaxTotal,InvoiceAmountPaid,InvoiceAmountDue,'
    'InventoryItemCode,Description,Quantity,UnitAmount,Discount,LineAmount,'
    'AccountCode,TaxType,TaxAmount,TrackingName1,TrackingOption1,'
    'TrackingName2,TrackingOption2,Currency,Type,Sent,Status\n';

String _xeroLine(
  String contact,
  String number,
  String paid,
  String item,
  String type,
  String status, {
  String tax = '0.00',
}) {
  final cells = List.filled(44, '');
  cells[0] = contact;
  cells[18] = number;
  cells[20] = '14/08/2026';
  cells[21] = '28/08/2026';
  cells[23] = '150.00';
  cells[25] = paid;
  cells[27] = item;
  cells[28] = 'Consulting';
  cells[29] = '1.00';
  cells[30] = '75.00';
  cells[35] = tax;
  cells[40] = 'NZD';
  cells[41] = type;
  cells[42] = 'Unsent';
  cells[43] = status;
  return '${cells.join(',')}\n';
}

/// Four invoice numbers in five rows: INV-0001 (two lines, paid, one line
/// taxed), INV-0002, a credit note and a voided invoice.
final xeroInvoices =
    '$xeroInvoicesHeader'
    '${_xeroLine('Ridgeway University', 'INV-0001', '150.00', 'DEV', 'Sales invoice', 'Paid', tax: '11.25')}'
    '${_xeroLine('Ridgeway University', 'INV-0001', '150.00', 'DES', 'Sales invoice', 'Paid')}'
    '${_xeroLine('Bayside Club', 'INV-0002', '0.00', 'DEV', 'Sales invoice', 'Awaiting Payment')}'
    '${_xeroLine('Bayside Club', 'CN-0001', '0.00', 'DEV', 'Sales credit note', 'Awaiting Payment')}'
    '${_xeroLine('Bayside Club', 'INV-0003', '0.00', 'DEV', 'Sales invoice', 'Voided')}';

const xeroItems =
    'ItemCode,ItemName,Quantity,PurchasesDescription,PurchasesUnitPrice,'
    'PurchasesAccount,PurchasesTaxRate,SalesDescription,SalesUnitPrice,'
    'SalesAccount,SalesTaxRate,InventoryAssetAccount,CostOfGoodsSoldAccount,'
    'Status,InventoryType\n'
    'DEV,Development,,,,,,Development hour,75.00,200,15% GST on Income,,,'
    'Active,Untracked\n'
    'DES,Design,,,,,,Design hour,90.00,200,15% GST on Income,,,Active,'
    'Untracked\n';

/// A CSV the app can't recognise (FreshBooks' items export columns could
/// not be verified, so the user says what it is): the columns FreshBooks'
/// own items import names.
const freshbooksItemsLike =
    'Name,Description,Rate\n'
    'Repair,Fix and polish,65.00\n'
    'Painting,Per hour,98.00\n';

/// The same for expenses: the columns a third-party guide gives FreshBooks'
/// expenses import. Never recognised either.
const freshbooksExpensesLike =
    'Date,Merchant,Description,Category,Amount\n'
    '2026-01-04,Office Depot,Paper,Office Supplies,24.10\n';
