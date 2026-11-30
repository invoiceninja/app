# When a billing-doc PDF preview re-renders

Companion to CLAUDE.md § Detail screens. The rule is there. This doc carries the mechanism behind it: the two revision seams on `BillingDocPdfView`, the render guard in `printing`, and what the user sees offline.

## A billing-doc PDF preview refetches when its document changes and keeps the last good render, marked stale, when that refresh fails

**A billing-doc PDF preview refetches when its document changes (`contentRevision`) and keeps the last good render, marked stale, when that refresh fails; a version switch (`revision`) still clears it.**

**The bug it fixes.** A user edited an invoice, added a line, and saved. The line-item list showed the new line, but the PDF beside it still showed the old invoice until the user backed out and reopened it. Here is why:

- `BillingDocPdfView` fetches once in `initState`.
- The wide record screen's `VersionedPdfPane` passed only `revision: activityId`, which is the selected history version. It is `null` for the live document and an edit doesn't change it.
- The editor is pushed over the record screen (`router.dart`, "the one page this Navigator pushes over another") and pops back to it, so the view's State survives the edit.
- The record screen did rebuild with the new row, and `_PdfPane` built a new fetcher around it. Nothing called that fetcher.

The five `/…/:id/pdf` route screens and the email screen's PDF tab had the same gap.

**There are two seams, because there are two kinds of change:**

| | `revision` | `contentRevision` |
|---|---|---|
| Means | a different document (a history version, the live one) | newer content of the same document |
| Fetch | at once | after `autoRefreshDebounce` (600 ms) |
| While loading | translucent scrim over the last good PDF | the last good PDF stays usable; a 2 px progress bar appears after 300 ms |
| On error | drops the PDF and shows `ErrorView` | keeps the PDF, shows "This preview doesn't include your latest changes" with Retry, and disables Print, Share and Download (disabled, not hidden: a button that came and went could change the bar's height) |

If both seams change in one rebuild, `revision` wins. Going back from a version to the live document changes both.

**Why an error drops the PDF on `revision` but keeps it on `contentRevision`.** A version whose backup file is missing returns 404 ("No backup exists"). If the view kept the old bytes, the live PDF would stay on screen under that version's title. Newer content is different: the PDF on screen is still this document, only older. The common way into this state is an edit made offline, because `live_preview` is a POST to the server. Before this fix, the offline user kept seeing the stale PDF with no warning. Clearing it for an error screen on every offline edit would make things worse.

**Recovery needs no trigger of its own.** When the outbox syncs, the server's echo changes the row again. That change is a new `contentRevision`, which refetches.

**A remount keeps the last render when its owner hands one over.** A view
given a `BillingDocPdfMemo` writes each good render to it, and a new view that
finds bytes there starts from them and refreshes quietly, as for a
`contentRevision` change. The edit screen keeps one in the form's
`formUiState`, so the remount a stay-in-editor Save makes does not flash a
spinner (docs/after-saving.md).

## The revision key is the whole freezed record

Every live caller passes the record itself:

- the edit screens pass `vm.draft`
- the record panes pass the watched row
- the `/pdf` routes pass the streamed row
- the email screen passes its streamed document

Two properties make this the right key:

- **A re-emit of an unchanged row doesn't refetch.** `BaseEntityRepository` returns the same decoded instance for an unchanged row, and freezed's `==` is deep otherwise: `DeepCollectionEquality` for lists and maps, value equality for `Date` and `Decimal`. The open re-check and a `/refresh` delta that rewrite an identical row therefore cost nothing (pinned by "the pane follows the record" in `test/ui/features/invoices/invoice_detail_screen_test.dart`).
- **A narrower key misses real changes.** A dirty row keeps its old `updatedAt` until the echo, so an `updatedAt` key would miss a second offline edit. A `toApiJson()` map compares by identity, so it would refetch on every rebuild.

The accepted cost is that a change which doesn't affect the PDF also refetches: private notes, a document upload, a client viewing the invoice (invitation dates arriving through a pushed `/refresh`). These refreshes are quiet and don't block the pane.

**What a save costs.** An online save waits for the server before the editor closes (`GenericEditViewModel.save`). Both the dirty write and the echo land while the editor still covers the pane, and the generation guard discards the first result. The user sees one refresh. Two visible refreshes happen only with an offline save, or one that hits the 30-second "Saving in background" timeout.

- The dirty render goes through `live_preview` of the local JSON. `storedPdfInvitationKey` is null while `isDirty`.
- The echo goes through `GET /api/v1/<entity>/<invitationKey>/download`. That is the server's own render: it carries the signature, any embedded documents and the e-invoice.
- That route renders on every call (`CreateRawPdf::handle`), so it is never stale after a save.

**A signed document goes back to the signed file.** Once DocuNinja signing completes, `CreateRawPdf` (`:107-125`) returns the stored signed PDF and skips rendering. Editing the document doesn't clear that state. So a signed invoice, quote or PO shows the edit while it is dirty, then the signed original after the echo. This is by design and matches React; it is not this bug coming back.

## The delivery note cannot show an unsynced edit

The delivery-note toggle fetches `GET /invoices/{id}/delivery_note`, which renders the server's saved copy, and `live_preview` has no delivery-note variant. While the record `isDirty` and the toggle is on, the view shows the stale notice without Retry, because retrying can't help, and keeps Print and Share off. The echo clears it. The input is `hasUnsyncedChanges` on `BillingDocPdfView`, which callers pass as the record's `isDirty`.

## PdfPreview gets a new build callback only with new bytes

`PdfPreview` re-renders (rasters) every page whenever its `build` callback changes identity. Its renderer skips a request that arrives while a render is running and never retries it (`docs/upstream-workarounds.md` #14).

The view used to pass `(_) => bytes` from `build()`, so a new callback was created on every frame. The scrim's own `setState` then queued a render of the old bytes just before the new bytes arrived, and on a slow device the new render was skipped. The pane showed the old invoice with the new bytes in memory: the same symptom as the original bug, by a different route.

`_build` is now created only where `_bytes` is assigned. The page images are replaced in place (`raster.dart`), so the scroll position survives a refresh, and an unrelated rebuild no longer resets the zoom.

**Nothing that comes and goes may resize the preview.** The toolbar sits above it and is there whenever a PDF is: the Invoice / Delivery Note choice, the stale notice (one line, its icon alone below 200 px with the sentence in its tooltip), and Print, Share, Download and Maximize — `PdfPreview(useActions: false)`, the package's bottom bar off, and no zoom control. A notice in a slot of its own above the preview would have resized it and forced every page to render again; inside the toolbar it changes nothing ("the stale notice never resizes the preview" in `billing_doc_pdf_view_test.dart`). The progress bar and the scrim come and go *after* the preview in its `Stack`, and cover only the preview: the toolbar's choice stays usable while the other document loads, and its Print, Share and Download are disabled until it has.

## A reopened document shows its last render at once

**What was slow.** Every open of a billing document's record screen, `J` / `K` back and forth included, was a full server render (`/download` or `live_preview`) behind a spinner. `BillingDocPdfMemo` kept a render across a remount, but only the editor had one.

**The cache.** `PdfRenderCache` (`lib/ui/features/billing_shared/pdf/pdf_render_cache.dart`, `Services.pdfRenders`) keeps the last renders by company, type, id and variant (the delivery note is its own render). Each entry remembers the record it was rendered from and its *source*: `record` (the record screens' `/download`, with the signature, embedded documents and e-invoice) or `draft` (the editor's `live_preview`).

| On mount, or on a version / variant switch | |
|---|---|
| no entry | the blank page (below), then the fetch, as before |
| an entry of the same source, rendered from a record `==` the one on screen, under 30 seconds old | shown, and **no fetch** |
| an entry of this content (a record `==` the one on screen) that is older, or of the other source | shown at once, **unconfirmed**: Print / Share / Download off, **no notice**, refreshed quietly; the actions come back when the refresh lands, and a failed refresh marks it stale (the notice, Retry) |
| an entry rendered from a different record (the record changed since) | shown at once, **marked stale** (the notice, Print / Share / Download off) and refreshed quietly; the mark goes when the refresh lands |
| an editor's `draft` render of other content, on a record screen | **not shown**: the blank page and a fetch. A draft the user discarded is not the record, even for a moment |

**Unconfirmed is not stale.** Past the 30-second window nearly every reopen is a render of exactly the content on screen, only old enough that a logo or design *might* have changed. Marking that stale put the amber "doesn't include your latest changes" notice on almost every open, for a render that almost always matched. So the view keeps two flags: `_unverified` (a render of this content waiting for its refresh) only holds the actions back, and the delayed refresh bar is what says a render is on its way; `_stale` (known to be other content, or a refresh that failed) also shows the notice. Both keep the actions off, because a render that may not match must never leave the app as this document.

**Why 30 seconds, not minutes.** A render can go out of date with no change to its record: a new company logo, a design edited on the server or in React, a client's language. Reusing a render for minutes would hide that on the next open. The window only has to cover `J` / `K` back and forth, which is seconds; past it every open shows the cached render at once and re-renders quietly behind it, so a change shows a moment later instead of never.

A render is written on every good fetch, filed under the record captured when the fetch went out. A saved version is never read from or written to it (`VersionedPdfPane` passes no key while one is selected).

**Bounds.** 10 renders and 32 MB in all, least recently used first; a render over 32 MB on its own is not kept. In memory only.

**Cleared** on every session end (the `onBeforeLogout` hook, beside the activity and version caches: a PDF is the document itself) and on every company switch (`onActiveCompanyChanged`). A generation bump stops a prefetch still on the wire from writing back. Pinned by `test/app/pdf_render_cache_wiring_test.dart`.

**The neighbours.** Once the record's own render is in and the pane has stayed 600 ms, `VersionedPdfPane` renders the rows before and after it in the list beside it (`MasterDetailNavController.nextId` / `prevId`, the rows `J` / `K` land on) into the cache. A row already cached or on its way costs nothing, so walking a list costs one server render per step, the same as opening each row did; holding `J` steps faster than the dwell and renders nothing ahead. A row with an unsynced edit is not rendered ahead (its render would be a `live_preview` of a document about to change). Hovering a list row does not prefetch: each would be a server render the user may never look at.

**The page before the render.** `BillingDocPdfPlaceholder` replaces the first-load spinner: the toolbar's band, empty, then `PdfPreview`'s own backdrop and page (its grey gradient, the white page with its shadow, its margins), so the swap changes only what is printed on the page. A blank page read as an empty invoice, so faint static blocks stand where a document's header, addresses, lines and totals go, in the light palette whatever the theme (paper is light). A 2 px bar over the top of the page area, as the refresh bar is, says the render is on its way.

Tests: `test/ui/features/billing_shared/pdf_render_cache_test.dart`.
