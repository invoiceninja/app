# Date of service

Companion to CLAUDE.md § Forms. Where an invoice's or credit's date of service lives, how one From / Until pair maps onto the server's two encodings, and why a recurring invoice's period is different (invoiceninja/app#224).

## Why it is on the Details card

EU VAT law requires the date of service, or the service period, on every invoice, paper ones included. In Germany that's §14(4) Nr. 6 UStG: without it the customer can't reclaim input VAT, and the fix is a cancelling invoice plus a new one. The field used to live only on the E-Invoice tab. That tab is shown only when the company files e-invoices (`eInvoiceTabVisible`: `enable_e_invoice` or a PEPPOL `e_invoice_type`), so a company sending PDFs couldn't enter it at all.

So `BillingServiceDatesField` is on the Details card for `BillingDocType.hasServiceDates` (invoice, credit), on a phone right under the date and due date, and on desktop last in the dates card, where it leaves the three cards lined up row by row (date | number, due date | PO number, partial | discount).

## Only companies that need the date of service see it

Everyone else had two more boxes on every invoice, and the cards no longer ended level. `offersServiceDates` shows it to a company that files e-invoices, and to one in the EU; a document that already has one always shows it, so nothing entered is ever hidden. Once shown it stays while the form is open, so clearing it doesn't take the focused field away. React shows it only on its E-Invoice tab, which is what left a German company sending PDFs with nowhere to enter it.

## One pair, two encodings

The server stores two things in `e_invoice`:

- a delivery date, `Invoice.Delivery.0.ActualDeliveryDate` (EN 16931 BT-72);
- a billing period, `Invoice.InvoicePeriod.0.StartDate/EndDate` (BG-14).

These are the paths React's E-Invoice tab writes. `ServiceDates` (`lib/domain/billing/service_dates.dart`) maps the pair onto them:

- **One date** (only From, only Until, or both equal) is written as the delivery date.
- **Two different dates** are written as the period.
- **Writing one always clears the other.** `ZugferdEDocument::setDocumentServiceDates` prefers a period when one is set, and the PDF prints `$actual_delivery_date` and `$invoice_period` separately, so leaving both set would let them disagree. On read, a period wins too.

The widget holds the pair as the user typed it. A lone Until is stored as the delivery date and reads back as From, so re-reading the draft would jump the date into the other box. The draft is re-adopted only when it stops matching what the pair stores (a discard, a reload).

The flat keys older builds wrote (`invoice_period_start`, `invoice_period_end`, `actual_delivery_date`) have no server consumer. They're read as a fallback and cleared on the next write.

## A recurring invoice's period is a template

`RecurringInvoiceToInvoiceFactory::transformEInvoice` reads only `Invoice.InvoicePeriod.0.Description`, as `"<start>|<end>"`. It applies each half (comma-separated steps) to "now" in the client's timezone with PHP's `DateTime::modify`, and stores the resulting dates on each generated invoice. So "first day of last month" / "last day of last month" bills last month on every cycle.

React edits that string as two free-text boxes, and so does the recurring invoice's E-Invoice tab here.

Only a complete pair is written. `modify('')` throws on PHP 8.3, and the store request doesn't validate `e_invoice`, so a saved `"start|"` would stop every cycle from generating its invoice. A half-filled pair waits in the flat `invoice_period_start` / `_end` keys, which the server ignores. The boxes show `ValidInvoiceScheme`'s errors, which come back under `e_invoice.InvoicePeriod.Description.0.StartDate` / `EndDate`. The date pickers it used to have could only write a fixed date, which would repeat on every invoice. A recurring invoice's delivery date is never copied onto the invoices it creates, so it has no field.

## Tasks fill it in, for every task on the invoice

**When tasks go onto an invoice or credit whose date of service is blank, it gets the first and last day they bill time on (invoiceninja/app#274); a date somebody typed is never replaced.**

- **Every way in does it:** Invoice task and Add to invoice (`TaskActions`), Invoice project and its Add to invoice (`ProjectActions`), and the editor's Add items sheet (`openLineItemPicker`), all through `add_unbilled/task_service_dates.dart`. The user sees the dates on the Details card before saving.
- **It covers the tasks already there too.** December's tasks added to an invoice that holds November's would otherwise state December alone. So a stored date that is exactly what the tasks already there give grows with the new ones, and any other was typed and stays. When a task already on the invoice isn't on the device, nothing is filled in.
- **The days are the ones "One per day" makes lines for** (`taskBilledDays`): a booking, a non-billable entry and a task billed on its estimate name no day.
- **Only for a company that is offered the field** (`offersServiceDates`), so nobody else gets a value they can't see.
- Taking a task line off again leaves the dates as they are.
- **A period per line** (BG-26) needs the server: a line item has nowhere to keep one.

## Printing it

`HtmlEngine` renders `$actual_delivery_date` and `$invoice_period`, so a custom design can print them. They can't be added to the Invoice Details list in Settings → Invoice Design, because the server's details builder needs a dotted `$invoice.` variable. That ask is in `BACKEND.md` (the "Date of service in Invoice Details" section); once it ships, the picker can offer them.

## Tests

- `test/domain/billing/service_dates_test.dart` covers the mapping.
- `test/ui/features/billing_shared/edit/billing_service_dates_field_test.dart` covers a lone Until staying in Until, clearing the legacy keys, and the recurring template (only a complete pair is written).
- `billing_doc_edit_desktop_details_test.dart` covers who sees it.
- `test/ui/features/billing_shared/task_service_dates_test.dart` covers the dates tasks fill in.
