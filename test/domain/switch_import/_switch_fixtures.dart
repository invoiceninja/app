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
