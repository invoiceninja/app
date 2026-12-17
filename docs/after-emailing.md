# After emailing an invoice

Companion to CLAUDE.md § Strict rules. What a desktop does with an invoice once
the server has emailed it (Device Settings → Forms → **After Emailing an
Invoice**): print it, save its PDF to a folder, or both. Asked for by a desktop
user on 5.1.46: "Is it possible for an invoice to be printed automatically and
a PDF saved to the computer once it has been sent?" The file-saving rules it
shares with a download are in `docs/file-downloads.md`.

## It fires only on the send the server accepted, on the device that sent it

**`AfterEmailingRunner` (`lib/app/after_emailing_runner.dart`) listens to
`SyncRepository.landed` and acts on an `email_entity` row of an invoice — no
other signal.** `landed` carries a row only as the server confirms it and it is
deleted, so:

- a send queued offline fires when it is finally sent; one that fails, is
  refused (422) or is discarded never fires;
- the outbox is this device's, so only the computer that sent the invoice
  prints or saves it — another signed-in device never hears of it;
- a bulk Email is one outbox row per invoice, so each invoice is printed and
  saved once, one after another (a queue of one at a time; the same invoice
  handed over again before it is done is done once);
- a row settled by hand (Check / Resend on an unconfirmed send) is not on
  `landed`, and sets nothing off.

`LandedMutation` carries the row's `companyId` and `entityId` for this; the
entity id is real by then (`OutboxDao.rewriteTempIdInPayloads`). Scheduled
emails (`schedule_email`) are sent by the server later, not by this device, and
set nothing off.

## It never holds the send, and never retries

**The work starts after the row is deleted and runs beside the drain, so the
next outbox row goes while a PDF downloads; each failure is one toast and
nothing is tried again.** The listener only queues; a failure is logged and
becomes an `AfterEmailingNotice`, which `AfterEmailingHost` (mounted with the
shell's other hosts in `sync_event_listener.dart`) turns into one toast that
names the invoice and what to do. Nothing it does can throw into the outbox.

| Problem | What happens |
|---|---|
| The PDF can't be fetched | nothing printed or saved; "download it from the invoice" |
| The chosen printer is gone | the print dialog opens instead; a warning naming the printer |
| The printer refuses / throws | an error; the save still runs |
| Save on with no folder | an error pointing at Device Settings |
| The folder is gone (or its macOS bookmark no longer resolves) | an error naming the folder |
| The write fails | an error naming the folder |

## The PDF is the one Download PDF fetches, under the sending company's token

**The runner's PDF source in `Services.build` reads the invoice from Drift and
calls `InvoicesApi.downloadPdf` with its `storedPdfInvitationKey`, inside a
`RequestScope(companyId)`** — the stored render the client got (signature,
merged documents, e-invoice), and `ApiClient` refuses to send it under another
company's credentials after a switch. The read happens after the email
handler's reply was applied, so the invoice is the sent one. Generic by
design: `kAfterEmailingEntityTypes` and that one source are all a quote or
credit would add.

## The file is the invoice number, never written over

**Saved as `<number>.pdf` through `sanitizeFileName` (`INV/2026/7` →
`INV-2026-7.pdf`), and a name already taken gets ` (1)`, ` (2)`… through
`writeUniqueFile` (`lib/utils/unique_file.dart`), the same writer a desktop
download uses.** The name is what the request asked for, not the server's
`Invoice_0042.pdf` a download takes (`docs/file-downloads.md` § A billing
document is saved under the name the server gave it); a number-less invoice
(rare: the server numbers one when it is sent) falls back to `invoice_<id>`.

## Silent printing is `printing`'s direct print, and the dialog is the fallback

**A printer chosen once in the card is printed to with
`Printing.directPrintPdf` (no dialog) when `Printing.info()` reports
`directPrint` and `canListPrinters`; no printer chosen, a printer no longer
listed as available, or a platform that can't, opens `Printing.layoutPdf` —
the dialog Print PDF opens.** In `printing` 5.15.1 all three desktops report
both:

- **macOS** — `NSPrintOperation` with the panel and progress hidden when a
  printer is named (`PrintJob.swift`); needs `com.apple.security.print`,
  which both entitlements files already carry.
- **Windows** — the spooler, no `PrintDlg` when a printer is named
  (`print_job.cpp`); `usePrinterSettings: true` keeps the printer's own paper.
- **Linux** — GTK's print backends (CUPS); a sandbox without CUPS access
  lists no printers, so the card's picker is empty and the dialog is used.

Where `info()` says no, the card hides the printer row and says the dialog
opens each time. None of this is exercised on real hardware by the tests: the
printer is an interface (`AfterEmailingPrinter`) with a fake.

## A folder picked on macOS stays writable through a security-scoped bookmark

**The sandboxed Mac app is granted a folder from the open panel for that
launch only, so the card makes an app-scoped security-scoped bookmark of it at
the pick (`com.apple.security.files.bookmarks.app-scope`) and the write
resolves it, starts access, writes with `dart:io`, and stops.** The native
half is `macos/Runner/NinjaFolderAccess.swift` (Foundation only, channel
`invoice_ninja/folder_access` wired in `MainFlutterWindow.swift`); a stale
bookmark (folder moved or renamed) is followed and replaced by a fresh one,
and a folder that is gone is a toast. Windows and Linux keep the path. This is
the documented sandbox route, no temporary exception; the Downloads Folder
card still shows Downloads read-only on macOS (it predates this, and could
adopt the same bookmark).

## Desktop only, a device preference, off by default

**`DevicePrefKeys.afterEmailing` (JSON `AfterEmailingPrefs`, device scope,
owned by `AfterEmailingController`) — the printer and folder are this
computer's, so a sign-out keeps them; the card and the runner both gate on
`Env.isDesktop`, so a phone or the web shows nothing and acts on nothing.**

Pinned by `test/app/after_emailing_runner_test.dart` (the trigger through the
real outbox: an offline send waits, a refused one never fires; names; every
failure's notice), `test/domain/after_emailing_test.dart`,
`test/ui/features/settings/widgets/after_emailing_section_test.dart`,
`test/ui/features/after_emailing/after_emailing_host_test.dart`, the
`device_prefs_wipe_test` probe, and `native_tests/apple`'s
`NinjaFolderAccessTests`.
