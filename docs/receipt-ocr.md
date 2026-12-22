# Receipt OCR

Companion to CLAUDE.md § Strict rules (the store-SDK rule) and § Forms. How New Expense reads a
receipt photo or PDF on the device and fills its fields. The rules are in `lib/domain/expenses/`
(`receipt_parser.dart`, `receipt_fill.dart`, `vendor_matcher.dart`, `receipt_scanner.dart`); the
engines answer one channel from each runner; the form side is `ExpenseEditViewModel`'s receipt
section and `receipt_read_banner.dart`.

## Receipt OCR fills only fields that are unedited and blank, never creates or guesses a vendor, and writes the receipt's number to private notes — never Number or transaction reference

- **Blank and untouched only** (`fillExpenseFromReceipt`). A field is filled when it holds its
  empty value (`emptyExpense()`'s) *and* is not one the user is in. "Equals `createBaseline`"
  is not the test: the baseline *is* the staged draft, so on a "New expense" from a vendor or a
  clone it would have overwritten the vendor and the copied amount. The date's empty value is the
  form's today default, so a clone's or prefilled draft's date is never replaced.
- **A field the user is in is left alone.** `InDateField` commits on blur, and a picker's typed
  query isn't in the draft until a pick — so a half-typed value equals the baseline and would be
  overwritten under the caret. `ReceiptFieldFocus` tells the view model which fields have focus
  (`noteReceiptFieldFocus`); the amount and its three tax slots count as one, while the
  currency and the date — drawn on the amount's row — keep scopes of their own, so typing a date
  never holds a read off the amount, nor the amount off the date. The amount and the taxes are
  two `ReceiptFieldFocus` scopes for one field set (`ExpenseTaxSection.wrapAmountFields`), so the
  view model counts scopes per field: focus moving between them reports the gain before the loss,
  and a plain set forgot the field while the user was still in it.
- **A late result never lands on a finished form.** Native OCR can't be cancelled, so every read
  carries a generation; Cancel, Discard (`reset`), removing the file and `dispose` bump it, and a
  stale result is dropped. A result arriving after a save started (a save counter captured when
  the read began), once the record turned out to exist (`!acceptsDocuments`), or after its file
  was removed is dropped too. Only one automatic read runs at a time (`_autoReadPending`), and a
  file counts as read only once a result was applied.
- **The receipt's number goes to private notes** ("Receipt #1001", app-local
  `receipt_number_note`). The expense Number is the company's own counter and unique per company
  (`StoreExpenseRequest` → a 422 for two receipts both numbered 1001); a non-empty transaction
  reference marks the expense paid (`Expense.isPaid`).
- **Vendors** (`matchVendor`): only an active local vendor, only on an exact folded match or when
  the receipt line starts with every word of the vendor's name, only when one vendor fits best, and
  never a name under three letters. A wrong vendor would also bring its currency. No match →
  "On receipt: <name>" under the field with a Create action that opens the name dialog first (a
  till prints `Wholefds Mkt`). Never created on its own. No category guessing.
- **Currency**: the receipt's ISO code or unambiguous symbol, else the vendor's (the picker's
  step), never `$`/`kr`/`¥`/`R`/`Fr`; a currency equal to the company's is not reported. An invoice
  currency already picked gets a fresh `crossCurrencyRate`.
- **Taxes**: none when `enabled_expense_tax_rates` is 0. One tax at exactly one of the company's
  rates stays By rate under the company's name for it — but only when the printed amount is what
  that rate on the total comes to, to the cent (`_rateAgrees`): a US grocery receipt prints
  8.625% with 0.56 tax on 14.23 because the food is untaxed, and By rate would tax all of it.
  Anything else is By amount, one tier per printed tax, extra lines summed into the last tier.
  Inclusive is set (a receipt total includes its tax) only when the amount came from this read
  or was blank — a net amount the user typed stays net — and never when the user set the switch
  themselves; the read's own edits never latch "user touched".
- **Undo** takes back the newest read only (each read keeps its own before/after), restoring
  each field it filled while that field still holds the read's value — an edit made since is
  kept. Taxes go back per slot; the tax mode and the inclusive switch only when no filled slot
  was edited since, and the switch only if the user hasn't touched it. A currency the read set
  takes its rate back only if no rate was typed since, and the converted amount is recomputed
  from the amount the form holds now. The file's Read button comes back.
- **Markers**: "From receipt" under each filled field, "From receipt — check" for a guess
  (a fallback total, a total with an empty tip line, an ambiguous date, sums that don't add up),
  with the reason on the line under it. A marker stays while the
  user is in the field and goes when they leave it changed — not on the first keystroke, which
  would shift the form under a finger. The amount and all three tax slots count as
  one field. Markers and the strip go once the form can no longer take a receipt.

Tests: `receipt_parser_test.dart`, `receipt_fill_test.dart`, `vendor_matcher_test.dart`,
`receipt_scanner_test.dart`, `receipt_text_recognizer_test.dart`, `expense_receipt_read_test.dart`,
`receipt_read_banner_test.dart`.

## A receipt value that fails its arithmetic is flagged, and a tax that fails is offered with Use, never filled

Before a read fills anything, `checkReceiptArithmetic` (`lib/domain/expenses/receipt_checks.dart`)
puts it through two checks, each figure allowed one coin of rounding. The coin is the receipt's
currency's, else the expense's, else the company's (`ReceiptFillContext.companyCurrencyId`): a
yen receipt is checked to the yen, never to two places.

- **Subtotal + tax = total**, when the receipt prints all three. The parser reads the subtotal
  (`ReceiptScan.subtotal`, from a SUBTOTAL / NET row above the total row, with cents where the
  currency has them, so `Terms: Net 30` is not one) for this alone; it never fills a field. A
  subtotal equal to the total (`SUBTOTAL 42.30 / TOTAL 42.30 / GST INCL. 3.85`) already holds the
  tax, so it is set aside and the taxes are checked on total − taxes.
- **Each tax agrees with its rate** on the net: the subtotal, else total − the taxes.
- **Split rates agree together.** Two or more different rates that each tax their own lines
  (7% food and 19% the rest, 5.5% and 20%, 8% and 10%) are no rate of the whole net, but the
  bases their amounts imply (Σ amount × 100 / rate) add up to it, within each amount's rounding
  grown by its rate. Then every one of them agrees. Without this a German grocery receipt filled
  no tax at all.

What follows:

- **The sums agree:** every printed tax fills, even one whose rate covers only some lines
  (untaxed groceries), and a total found without a TOTAL line becomes sure.
- **The sums fail:** the total still fills — it is the labelled figure the user paid — marked
  "check" with the sums under it (`ReceiptCheckReason.totalsDiffer`). A tax that agrees with its
  own rate still fills: with a tip, the tax is right and only the total differs. A tax nothing
  vouches for is not filled.
- **A tax off its own rate** beside other taxes is not filled. It is offered under the taxes
  ("On receipt: PST 7% 1.40 · Use", with what the rate comes to; in a right-to-left layout the
  amount, like the date in "On receipt: :date", is held in a left-to-right isolate added at render
  time, `_isolated`, so its sign and symbol stay put), and Use puts it in the first
  free slot By amount, marked From receipt, undone with the rest of the read
  (`useReceiptOfferedTax`). Use switches the form to By amount after turning on inclusive taxes
  (while the amount is still the one read), so a tax the user set By rate keeps what it comes to
  on the inclusive total. Undo takes back the slot Use filled and the read's own untouched slots;
  a slot the user typed into is theirs. A tax of the user's own that Use turned into an amount,
  still as Use left it, gets its rate back, and the mode and the inclusive switch go back with it
  (`beforeUse` / `afterUse` on the read): the amount it was worked out on is going too, so the
  frozen amount would sit over a total that is gone. One the user changed since keeps the mode
  Use left. The strip writes an offered rate in the company's number format (`5,5%`); the
  label Use writes into the tax name stays as read (`PST 5.5%`), since it is data. A tax with no
  free slot (every enabled tier taken) is still named in the strip.
- **A receipt's only tax off its rate, with no subtotal,** fills and is flagged
  (`taxRateDiffers`): a rate printed for some lines only is common, and the amount is usually
  right. Leaving it blank regressed the untaxed-groceries receipt.
- **Nothing to check against** (no subtotal, no rate): fills as before.

Every "check" carries its reason on a second line under the marker (`receiptCheckReasonText`):
the sums, "no TOTAL line", a blank tip line, or the other way a date reads. The strip adds one
line: "Totals match: …", or "Totals don't match: check the amount, PST 7% not filled" — "Taxes
don't match their rates: …" when no subtotal was printed, as then no totals were compared. Rates
are written in the company's number format (`5,5 %`). Use has a 44 px target on touch and a
screen-reader label naming the tax and its amount.

Tests: `receipt_checks_test.dart`, `receipt_fill_test.dart` § arithmetic,
`receipt_parser_test.dart` § subtotal, `receipt_read_banner_test.dart` § arithmetic checks.

## When a receipt is read

- **On its own**: the first readable file added to a pristine New Expense (`draft ==
  createBaseline`, not prefilled, nothing read yet) — however it arrived: Scan Receipt, a share
  from another app, a desktop drop, the phone tiles. It starts after `seedCompanyDefaults`, so the
  company's tax-mode defaults don't fight the read. Scan Receipt and a share stage the files with
  a blank draft; the screen drops that draft (`stagedExpenseDraft`), because a staged draft makes
  the form `prefilled`, which would stop the read and the date fill.
- **Otherwise**: a **Read receipt** button on the file's row (`_PendingDocumentRow`), for a file
  that is a JPEG / PNG / GIF / WebP / HEIC / PDF by its first bytes (`ReceiptScanner.isReadable`;
  HEIC not on Windows, which needs the Store's HEIF/HEVC extensions). Hidden once that file was
  read; back after Undo. Sized from the row's own width: the file size gives way below 420 px,
  and below 340 px the button is an icon with a `read_receipt` tooltip.
- **On a saved expense**: a Read receipt icon on each readable file of the Edit Expense
  Documents card (`ReadSavedReceiptButton`, through `EntityDocumentsTab.rowAction`), and the
  strip's offer, "This expense has a receipt that hasn't been read", while the expense has no
  amount (a mailbox expense the server couldn't read). The file is fetched first
  (`DocumentsApi.download`): the outbox keeps no copy, so it needs a connection, and offline the
  icon is disabled and says so. The read fills only blank, untouched fields; the date the
  expense holds is never replaced, and the receipt's own date is offered under it with Use. The
  strip adds "Save to keep these values": nothing reaches the record until Save.
  - "Needs a connection" only for a fetch that never reached the server (`NetworkException`);
    a refusal (a file deleted on the server, a 403) is an ordinary failed read.
  - A file is "Already read" only once a read of it landed (`_AppliedReceiptRead
    .savedDocumentId`), so a cancel, a read that found nothing or an Undo leaves it to try again.
  - A Save tapped while the file downloads stops the read, as one tapped while the engine reads.
  - Save on a form that stays open (After Saving: Edit Record) ends the read in
    `adoptSavedRecord`: no strip, markers, Undo or date offer survive into the saved record.
  - A read whose one finding is a different date shows no strip, only the date's offer, which
    goes once the field holds that date.
  - HEIC files get no button on Windows, where the engine can't read them.
  - The connection stream is held per row in widget state; `isOnlineStream` is a new stream
    and probe each time it is read, and the row rebuilds on every keystroke.
- Nowhere without an engine.
- **Said up front**: where the form can read one (`canReadReceipt`), the Documents card opens
  with one line — "We'll fill in the amount, date and tax from a receipt." (app-local
  `receipt_fill_hint`) — because nothing else tells a user the photo they attach fills the form.
  Not over the plan-gate banner, which takes no files; the title stays "Documents".

The strip (`ReceiptReadBanner`, state `ReceiptBannerState`) sits in the edit scaffold's banner
slot (`bannerBuilder`): reading (Cancel); filled (the values as the read left them, not the live
draft — the matched vendor's own name, the month as a word via `Formatter.dateWithMonthName` so a
swapped day and month shows, amount and date each in `LtrText`; Undo, Hide); a vendor-only read
("On receipt: <name>"; Hide); or failed (Hide). A new read replaces the previous strip; a failure
wins over an older fill. Undo and Hide are disabled while a save runs. Hidden on a phone while
the keyboard is up — read from the window (`View.of(context).viewInsets`), because the Scaffold
strips the keyboard from its body's MediaQuery, and rebuilt on `didChangeMetrics`. It never moves
focus, scrolls or opens the keyboard.

**Announced once per state of each read** (keyed on `receiptReadId`), from a listener on the view
model rather than the build — so a strip hidden behind the keyboard still tells a screen reader
the read finished — and with no `liveRegion`, which would speak it again on every rebuild.

## Engines, per platform

The same channel and engines read business cards on New Client (`docs/business-card-ocr.md`); `ReceiptTextRecognizer` is the app's one on-device recognizer, and the rows are rebuilt by the shared `lib/domain/ocr/ocr_rows.dart`.

One channel, `invoice_ninja/receipt_ocr`: `isAvailable` → bool; `recognize {path?, bytes?}` →
`[{text, x, y, w, h}]`, normalised, top-left origin; errors carry a code only (`no_language`,
`unsupported_image`, `failed`) — **never recognised text, which is personal data, and nothing
logs it**. `ChannelReceiptTextRecognizer` latches "unsupported" on a `MissingPluginException`,
`unavailable` or `no_language`.

| Platform | Engine | Where | Notes |
|---|---|---|---|
| iOS | Vision `VNRecognizeTextRequest` (accurate) | `AppDelegate.swift` `ReceiptOcr` | languages auto-detected on 16+; on 15 the device's matched to `supportedRecognitionLanguages()` by language (`fr-CA` → `fr-FR`), Chinese by script, English last, and a refused list retried in `en-US`. iOS 15 has no Japanese/Korean/Russian |
| macOS | the same Vision code | `MainFlutterWindow.swift` `NinjaReceiptOcr` | auto-detect on 13+, the same matching on 12 |
| Android | ML Kit `text-recognition` 16.0.1, bundled | `packages/store_services/android` `ReceiptOcrPlugin` | Latin script only; ~7–11 MB of native code per ABI; its `.so` is 16 KB-aligned on the 64-bit ABIs (`0x4000`, checked with `llvm-readelf -l`) |
| Windows | `Windows.Media.Ocr` via WRL | `windows/runner/receipt_ocr.cpp` | the user's OCR language packs; none → `no_language` |
| Linux, web, F-Droid | none | — | the feature hides itself |

- **Orientation and size.** Apple: `CGImageSourceCreateThumbnailAtIndex` with
  `…WithTransform` applies EXIF orientation and downsamples to 3000 px in one step. Android:
  `ExifInterface.rotationDegrees` into `InputImage.fromBitmap`, decoded with `inSampleSize`.
  Windows: `GetSoftwareBitmapTransformedAsync(RespectExifOrientation)`, scaled to the smaller of
  `OcrEngine.MaxImageDimension` and 3000. A 48 MP photo decoded whole is ~190 MB. Apple decodes
  the primary image (`CGImageSourceGetPrimaryImageIndex`), not index 0, which in a HEIC can be a
  thumbnail.
- **Threads.** Apple: a background queue, each job in an `autoreleasepool`, replies on main.
  Android: one executor thread, which alone touches the recognizer (closed on it at detach); any
  `Throwable`, OOM included, replies `failed`. Windows: no C++/WinRT — the runner builds without
  exceptions (`_HAS_EXCEPTIONS=0`) and C++/WinRT throws — so the raw ABI through WRL, on one MTA
  worker waiting on each async op in 100 ms slices that notice shutdown and cancel; the handler's
  state is shared, not on the waiter's stack. Replies are posted back to the window with a
  registered message (`ReceiptOcr::DoneMessage()`) and sent on the platform thread; the destructor
  joins the worker before the window goes.
- **Paths, not bytes**, for a file on disk (no 25 MB copy over the channel); bytes for a
  rasterised PDF page or a web/test bytes source.
- **PDF**: `Printing.raster` at 200 dpi — the first page and the last of the first 20, only
  those two encoded to PNG — vendor and date from the first page, total and its taxes from the
  last page with a sure total, else the last with any (`ReceiptScanner._merge`), so a guessed
  largest amount on a terms page never beats a labelled TOTAL.

## The parser rebuilds rows before it reads anything

No engine returns "TOTAL" and its amount together: Vision returns them as separate observations,
ML Kit groups text by column. `rebuildRows` groups fragments by vertical centre into printed rows,
left to right; every rule matches rows. The fixtures under `test/fixtures/receipts/vision/` are
receipts rendered and read by Vision on macOS (`receipt_parser_test.dart` loads them all), so they
carry real engine output, slanted pages included — not hand-typed lines. Captured with a
throwaway Swift script (render with AppKit, `VNRecognizeTextRequest`, dump top-left boxes); add
ML Kit and Windows captures under their own engine folders when a device is at hand.

Rules worth knowing before changing one:

- **Amounts** are read with the currency's `precision` (0 JPY, 3 KWD/BHD/OMR): the last `.`/`,`
  followed by exactly that many digits is the decimal point. `1.234` is 1234 at 2 and 1.234 at 3.
  Space, NBSP and `'` grouping, refunds (`-` either side), zeros ignored.
- **Total**: the last row with a total keyword (many languages) and no exclusion (SUBTOTAL, NET,
  TOTAL HT, excl., savings, discount, CHANGE, CASH, TIP…); an amount a row lower is taken only from
  a row that is just a number. Fallback: the largest decimal amount in the lower 60 % that isn't
  excluded — marked to check. An empty TIP line marks the total to check.
- **Date**: the company's order decides `03/04`; a €/£ receipt hints day-first on an `mdy`
  company; still ambiguous → check. Month names come from a small hand-held table (11 languages),
  not `intl`'s locale data; exact names and common abbreviations are checked before prefixes, so
  English `Mar` is March, not Finnish `marraskuu`. `15-Mar-2026` and `15MAR26` read too, and `Feb23'19` on a receipt with no other date (`Rioja '16` is a vintage). Within 2 years back and 1 day ahead. A row with a DATE keyword wins.
- **Tax** rows: rate and amount; an amount equal to or above the total is the total again
  ("Total incl. VAT"); `VAT No`/`USt-IdNr` rows without a `%` are identifiers. CGST and SGST at
  the same rate are two taxes. Beside a total printed with cents, a bare whole number is no tax
  (`Gst 2` is two guests) unless subtotal + it = total; where nothing is printed with cents it is one.
  A rate printed again beside the total never blanks the tax it had. `Taxes 5.00` and `Total Taxes`
  are taxes; `Total taxes comprises`, `Total (includes all taxes)` and `Subtotal before taxes` are not
  (`_taxesRow`).
- **The VAT table** most European receipts end with is known by its arithmetic, not its headings
  (`_vatRows`): under a tax word, a row where the rate of one amount is another. Its closing `TOTAL
  20,83 4,79` is the last TOTAL printed and not the receipt's (it was filled as the total on three of
  fifteen real Portuguese receipts). What keeps it from doing harm:
  - **One account of the tax is used, never two.** A receipt can say it as a line per tax, as their
    sum (`Total Taxes`) and as the table, under different names and in halves (CGST 9% + SGST 9%, or
    GST 18%). Merging them counted a tax twice, so the lines win when any of them has an amount, then
    the table, then the sum; a line that is the sum of the others is dropped.
  - **A row that says anything has to name the tax.** Only a one-letter code, a currency or `Total`
    may stand beside the numbers: an invoice line, a card surcharge, a discount and a tip are rates of
    an amount too.
  - **The three that add up name the base.** Swiss tables print the gross first, and at 2.6% the tax
    is as near to the rate of the gross as of the net.
  - **It vouches, and never contradicts.** Its base is the subtotal only when base + tax = total;
    otherwise something is untaxed, rounded for cash or paid by voucher, which is no fault of the
    total.
- **Vendor**: the first of the top six rows with letters that isn't boilerplate, a phone, a URL,
  an address or a date; processor prefixes (`SQ *`, `TST*`) and store numbers dropped; an
  all-caps line title-cased, dotted abbreviations (`S.A.`) kept.

## ML Kit lives only in `packages/store_services/android`, which `prepare_foss.sh` removes before F-Droid's scan

ML Kit is Google's proprietary SDK, so it stays out of the F-Droid build entirely — and being a
Gradle artifact, not a pub package, none of the pub-level boundary checks can see it:

- It is declared in `packages/store_services/android/build.gradle` and nowhere else (the
  store package became an Android-only plugin; its Dart API is unchanged — the app reaches the
  plugin over the shared `invoice_ninja/receipt_ocr` channel). The FOSS twin is no plugin, so the
  F-Droid build gets a `MissingPluginException` and hides reading.
- `prepare_foss.sh` deletes that `android/` folder once the twin is in place (step 4) — F-Droid's
  scanner reads every `build.gradle` in the tree, built or not — and its `--restore` snapshot
  carries the folder back, uncommitted edits included.
- CI's FOSS classpath grep names `com.google.mlkit` and `com.google.android.datatransport`, and a
  step fails if the folder survived prepare. `store_sdk_boundary_test` fails ML Kit in any other
  `build.gradle*`, an `android/` in the twin, or a prepare script that stops deleting or
  snapshotting it. Details: `docs/fdroid.md` § What is non-free, and why.

## Privacy

All on the device; nothing is sent anywhere by the app. ML Kit's bundled model reports usage
through Google's `datatransport`, which merges `INTERNET` and `ACCESS_NETWORK_STATE` into the
manifest and starts `MlKitInitProvider` at launch — the Play Data safety form and the privacy
policy must say so.
An uploaded photo keeps its EXIF metadata, all but the location (`docs/photo-location.md`).
