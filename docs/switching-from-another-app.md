# Switching from another app

Companion to CLAUDE.md § Reference points. How "Switch to Invoice Ninja" (Settings > Import | Export) brings a user's records over from FreshBooks and Wave through the server's own importers, what the device does and does not do, and what the server can't tell the app. The approved design is option C of `~/.claude/plans/tasks-expenses/switch-design/options.md`; this is its first slice, app-only.

| Piece | File |
|---|---|
| Sources, file kinds, recognising a file and counting it (pure) | `lib/domain/switch_import/switch_import.dart` |
| The flow's state: files, Check, the import call, the read-back | `lib/ui/features/settings/views/basic/import_export/switch/switch_import_view_model.dart` |
| The entry card on Import \| Export | `.../switch/switch_entry_card.dart` |
| Where are you coming from? | `.../switch/switch_source_screen.dart` |
| Upload, Check and Result for FreshBooks and Wave | `.../switch/switch_upload_screen.dart` |
| Another app (Zoho, Invoicely, Invoice2go, any CSV) | `.../switch/switch_other_app_screen.dart`, `.../import_export/third_party_import_section.dart` |
| Routes (`/settings/import_export/switch[/:source]`) | `.../switch/switch_routes.dart`, `settings_routes.dart` |
| Tests | `test/domain/switch_import/`, `test/ui/features/settings/views/basic/import_export/switch/` |

## The device never re-implements a server importer: it recognises files and counts them, for display only

FreshBooks goes to `POST /api/v1/import` with `import_type=freshbooks`, `files[client]` and `files[invoice]`; Wave with `import_type=waveaccounting`, `files[client]` (the customers export) and `files[invoice]` (the accounting transactions export). That is React's `Import.tsx` call exactly (`IMPORTS` / `FILE_KEY`), through the same `ImportApi.runThirdPartyImport` the old "Import from another platform" card used. The files go byte for byte.

What the device does is read each file's header row and say which export it is, by the columns the server's transformers read (`app/Import/Transformer/Freshbooks`, `.../Wave`):

| Kind | Recognised by | Counted as |
|---|---|---|
| FreshBooks clients | `Organization`, `First Name`, `Last Name` | clients, grouped by Organization as `groupClients` does (a row with none is its own) |
| FreshBooks invoices | `Invoice #`, `Client Name`, `Date Issued` | distinct `Invoice #`, one line a row, invoices with a `Date Paid` |
| Wave customers | `customer_name`, `contact_first_name` | one client a row |
| Wave accounting transactions | `Transaction ID`, `Account Type`, `Account Group` | distinct `Invoice Number`, its `Income` rows as lines, transactions with an `Expense` row |
| Wave vendors | `vendor_name`, `contact_first_name` | not taken: vendors come from the accounting file |
| Zoho contacts / invoices, Invoice2go invoices | their own headers | named, and sent to Another app |

Wave payments are not counted: the importer treats every `System Receivable Invoice` row of an invoice as a payment, including the invoice's own receivable row, so any count the app showed would be the app's guess about server behaviour. The counts are said on the files list and on Check; nothing else is built from them.

A file is read as the server reads it (`ImportController::readFileWithProperEncoding`, `BaseImport::detectDelimiter`): a UTF-32 or UTF-16 byte-order mark says its encoding, otherwise UTF-8 when valid and Windows-1252 when not; the delimiter is the first of `,` `.` `;` `|` in the header line, so Excel's semicolon files are recognised and a tab-separated one is not (the server could not import it either). Wave's own invoices export (`Invoice Number`, `Customer Name`, `Invoice Total`, `Invoice Paid`) is taken in the `invoice` slot as the server's Wave transformer takes it, one line per invoice; one file a slot, so it and the accounting file can't both go. A file over 20 MB is not read. A name that is not `.csv` / `.txt`, or a NUL in the first 4 KB with no UTF-16 / UTF-32 mark, is "Not a CSV file". A header no export matches is "We can't tell which FreshBooks export this is". Another product's export is named with its fix ("This looks like a FreshBooks clients export. Switch to FreshBooks?"), and the fix keeps the files: every `:source` shares one page, so the view model's `source` changes in place and the files are judged again. A second file for a slot is left out (only the first is sent). A kind starting a line is capitalised there (`capitalizeFirstLetter`), since translations write the labels in lower case for use mid-sentence.

## An import that may have reached the server locks the flow: no second Import goes out

The server ignores `Idempotency-Key`, and its importers don't check every row for a duplicate (Wave's expenses, FreshBooks clients with no Organization), so a re-sent import can import twice. Only a request that never left (offline, `RequestNotSentException`) or a 4xx the server answered (422 and the like: nothing was imported) leaves Import open. A connection that dropped mid-send, a timeout, a 5xx (a proxy's 504 on a self-hosted server whose queue runs in the request), a 3xx, or a 2xx whose body won't parse may have started the import: Check says so ("We couldn't confirm the import, so it may have started. Wait for the email before importing again."), and the view model is `locked`: `runImport` refuses, Import and Back stay off for the life of the flow. Any answer at all locks it too.

## No hash is sent: with one, the server reads its cache and wants a column map

`ImportRequest` reads a request with a `hash` as the second half of a `preimport`: `column_map` and `skip_header` become required, and `ImportController::import` skips storing the uploaded files. So a third-party import sends no hash, as React does; the server makes its own. A released server answers only `import_started`, and completion is the owner's email (`CsvImportCompleted`).

## Skipping reminders and following the import light up only on a server that has them (`ServerFeatures.importStatusAndSkipReminders`), never by probing

A server PR (`invoiceninja-backend-import-switch`, `feat/import-switch-support`, not merged) adds three things: `skip_reminders` on `POST /import` (`sometimes|boolean`, so the multipart field is `1` / `0`; imported invoices and quotes get no `next_send_date`, once), a `hash` in the answer, and `GET /api/v1/import/{hash}` (`queued` / `running` / `completed` with `entity_count`, `error_count` and the first 100 `errors` per entity / `failed`; kept 24 hours, company-scoped, 404 otherwise). It also reports an existing Wave client as "Client already exists" instead of dropping it.

The app uses them only where `ServerFeatures.importStatusAndSkipReminders` says the server has them (`switchTracksImports`). That constant is **null until the PR ships in a release** (a TODO in `lib/app/version.dart`), which keeps both off everywhere, hosted included. It is never found by asking `GET /import/{hash}` and reading a 404: an old server's missing route and a new server's unknown hash answer the same.

With the capability:
- Check offers "Don't schedule reminders for imported invoices", **on by default**, in place of the plain reminders note; Import sends `skip_reminders` (`1` or `0`). Without it the field is never sent.
- Result follows `GET /import/{hash}` every 5 seconds (up to 3 hours, the job's own timeout): Waiting to start, Importing, then Import finished with the server's own counts (`entity_count`, put under plural keys: Wave files an empty expenses run as `expense`) and Not imported with each reason once and how often ("Client already exists (3)"), or The import didn't finish. A 404 (the import is gone), three failed reads in a row (a 403, an outage) or no final state in time gives the status up: Result falls back to the "we'll email you" banner and starts the read-back below, from the baseline taken before Import.
- The clear is one-time: a later edit, or a change to the reminder settings, schedules reminders again. So nothing after an import ever calls `update_reminders`; Result says that editing an invoice schedules its reminders again.

Without it, Check shows the plain reminders note and Result keeps "we'll email you" with the read-back below. Both states are tested (`switch_import_view_model_test.dart`, its "the server gate" group and the request tests, `switch_flow_test.dart`).

## Without the capability, what arrived is read back from list totals, best effort

Import reads the server's totals (`BaseEntityApi.count`, every state) for the kinds the importer creates (clients, invoices, payments, and for Wave vendors and expenses) all at once, awaited, just before the files go: a baseline read later would count the import's own records as already there. After Import it reads them every 20 seconds, up to 90 times (30 minutes). Once any total has risen, Result shows the rise per kind ("Arrived so far").

It stops ("What arrived") only when four reads in a row agree (a minute) **and** every kind the files promise (clients; invoices; FreshBooks payments for paid invoices; Wave expenses) has risen: the server imports clients, then invoices, then vendors, then expenses, with pauses between, and two equal reads 20 seconds apart stopped it with invoices missing. A kind whose total couldn't be read before Import claims no number and is named ("Not counted here: Payments"); the others are still read. If no total could be read, nothing is polled and Result says the email lists what arrived. The card says it is a read-back: records anyone else adds in those minutes count too.

## Reminders apply to unpaid imported invoices, and only a server with `skip_reminders` can leave them off

The import emails no one (the server marks invoices sent, it doesn't send them). But `BaseImport::actionInvoiceStatus` calls `setReminder()`, so when the company has reminders on, every unpaid imported invoice gets its reminders scheduled. On a server without `skip_reminders`, Check and Result both say so, and the source screen offers "Import into a new company" (owners who may add one, `canAddCompany == ok`): it runs `SettingsActions.addCompany` with `landOn` set to the picked source's route, so the upload opens in the new company, whose reminders the user can set first. Deleting that company is the undo; there is no Undo and no Stop in the flow.

## The client cap is said before Import

For a hosted Free plan (`freePlanClientLimit`), Check says the cap against the clients in the file and, when `ClientUsage` knows it, the clients already here: "This import has 12 clients. The Free plan allows 5 and this company has 4, so the import would be refused." with Upgrade (not on a store build that sells nothing, `purchasesWithheld`). The server refuses the whole file (`ValidatesClientImportLimit`, which groups FreshBooks clients by `Organization` and counts every Wave customer row, as the app does), and that 422 still opens the Upgrade dialog through `showImportClientLimit`. Self-hosted says nothing. See docs/free-plan-limits.md.

## Who sees it, and the rest of the gates

- Owners and admins only (`maySwitchImport`, the server's `ImportRequest::authorize`): the entry card is hidden for anyone else, and each route says "Only owners and admins can import." The setup checklist's Import goes straight to the source screen; the checklist itself shows only to owners and admins.
- QuickBooks opens today's QuickBooks screen where the account may use it (self-hosted, or a Pro / Enterprise plan or trial, React's `usePaidOrSelfhost`); otherwise its tile is left off, as React hides its QuickBooks integration. Xero is left off the picker (`kSwitchXeroReady`) until its import lands in slice 2, which also brings QuickBooks into this flow.
- Offline is checked at Import (nothing is sent). A dropped connection after the files went out is "may have started: wait for the email", never a retry, since the server ignores `Idempotency-Key`.
- The old "Import from another platform" card is gone from Import \| Export. Zoho, Invoicely and Invoice2go are under Another app; the QuickBooks backup type is not offered (no product produces it).
