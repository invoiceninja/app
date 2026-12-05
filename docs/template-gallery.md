# Template gallery

Companion to CLAUDE.md § Strict rules (the online-only exceptions to the Drift rule). The template gallery is the community gallery on invoiceninja.org (the "User Portal", repo `~/Code/user-portal`): invoice designs, templates, email styles and client portal styles that users browse and add. This doc covers how the app reads it, when any of it shows, and what Add does today. The plan behind it is `~/Code/user-portal/PLAN.md` (sections 3c, 3d, 3g, 3h, 3j, 5a) and the API contract is `~/Code/user-portal/docs/gallery-api.md`.

## The gallery is read online, straight from invoiceninja.org

`GalleryClient` (`lib/data/services/gallery/gallery_client.dart`) is its own `http.Client`, never `ApiClient`: the gallery is not the user's server, so no token, no company and nothing about the caller is ever sent (gallery-api.md, principle 2), and none of `ApiClient`'s session handling (401 → logout, `X-API-PASSWORD`) applies. It reads `/categories`, `/browse`, `/items/{id}`, `/sets/{id}` and `/sets`, all public GETs with open CORS.

Nothing is stored in Drift. Gallery data is public, read-only and never edited or synced, so it is held in memory by `GalleryRepository` (`lib/data/repositories/gallery_repository.dart`): the category list for the session, and each item with its content once fetched (a published version is immutable). That makes it the third online-only exception to "Drift is the only thing the UI reads from", after DocuNinja and in-person payments.

The base URL is `IN_GALLERY_API_URL` (`kGalleryApiUrl`), default `https://www.invoiceninja.org/api/v1`. Local development points it at the User Portal under Herd: `"IN_GALLERY_API_URL": "http://user-portal.test/api/v1"` in `dev.json` (see `dev.json.example`). The website link ("Open on invoiceninja.org") is derived from it (`galleryWebsiteUrl`).

Models (`lib/data/models/gallery/gallery_models.dart`) are hand-written and tolerant: the API promises additive changes within `/v1`, so an unknown field is ignored and a missing one reads as empty rather than failing a page. `description`, `fields` (`uses_settings` / `partly_fixed` / `fixed`), a preview's `label` (`dark`, `purchase_order`) and `GET /sets` are read when present; at the time of writing the API does not serve them yet, and the screens simply leave those parts out.

## Nothing shows until the gallery is live

Until the cutover, `www.invoiceninja.org` is still the old WordPress site, and the app ships to the stores before launch. So **no entry point, page or link of the gallery shows until `GET /categories` returns the gallery's JSON** — a non-empty category list. The old site answers with HTML (or a 404), which fails the check.

- `GalleryRepository.ensureAvailable` runs the check once, single-flight, the first time anything gallery-shaped is drawn, and keeps a pass for the session. A failure is retried only after a back-off: 1 minute after no answer at all (offline), 30 minutes after an answer that wasn't the gallery's (the old site). Drawing a settings page never hammers the website.
- Every entry point is wrapped in `GalleryAvailable` (`lib/ui/features/gallery/widgets/gallery_gate.dart`), which draws nothing until the check passes. `GalleryFindMoreLink` and `GalleryBrowseButton` (`gallery_links.dart`) do this for you.
- Every `/gallery` route is wrapped in `GalleryGate`, and the route's redirect sends a known-unavailable gallery home. **The gate tells "not live" from "no answer"**: an answer that isn't the gallery's (the old site) sends a typed or restored `/gallery/...` address to the post-login route; no answer (offline, a 429, a 5xx — `lastFailureTransient`) from a gallery **already seen live this session** (`seenLive`) shows an offline page with Back and Retry, so a link followed on a bad connection isn't lost. A gallery never seen live — every session before launch — goes home on any failure: not even an offline page shows. A transient failure backs off for a minute, a refusal for 30 (on the web a network error counts as a refusal: the old site's missing CORS headers look the same).
- No provider, no gallery: widgets read `context.read<GalleryRepository?>()`, so a widget test without one sees no link at all. The test fakes of `Services` throw on a new member, which is why the repository is also its own `Provider` in `main.dart`.

At cutover the check starts passing on the next launch (or after the back-off), with no app release.

## Routes and entry points

The gallery is its own router branch (`FixedBranchKind.gallery`, `kBranchOrder` index 24) at `/gallery`, `/gallery/<id>` and `/gallery/set/<s-id>`. It is not a sidebar destination: the back arrow on `/gallery` goes back in history (`NavHistoryController.back`), and an item or set page goes *up* to `/gallery`. `?category=<slug>` opens a category; a slug the gallery no longer lists opens All. `set` fits the item-ID pattern, so it is reserved (`isGalleryItemId`) and the set route is matched first.

IDs and links are parsed in one leaf, `lib/domain/gallery/gallery_links.dart`: item IDs `[a-z0-9]{2,12}`, set IDs `s-[a-z0-9-]{2,40}`, and the website's own paths. The website's routes are stricter than gallery-api.md's pattern: an item page is `/templates/<id>/<slug>` (or `/t/<id>`), while `/templates/<category>/` — one segment — is a category page, so a link needs its slug to count as an item. **A pasted URL is parsed for its ID and never fetched.**

Entry points (PLAN 3c item 6), each drawing nothing until the gallery is live:

- Settings › Invoice Design › Custom Designs: **Browse templates** on the intro row, a row in the **New design** chooser, and a hint on an empty list.
- **Find more** under each Invoice Design picker, opening its category (`kGalleryCategoryForPicker`).
- **Find email styles** under Email Design's style, and **Find portal styles** under Client Portal › Customize › Custom CSS (self-hosted only, where that field shows).

## Deep links and the import box

**A link opens a gallery page; it never adds anything.** invoiceninja.org's "Add to Invoice Ninja" builds `<the user's server>/app/gallery/<id>` (`https://invoicing.co/app/…` for the cloud), and `/app/gallery/set/<s-id>` for a set. `parseAppDeepLink` accepts `/gallery`, `/gallery/<id>` and `/gallery/set/<s-id>` as non-record targets (like `/docuninja/<id>`), lowercased, with no company to switch to; `DeepLinkRouter` holds them behind the auth and lock gate and refuses one meant for another server, as it does a record link (docs/deep-links.md). The item page is where Add happens, so a link always lands on a page the user confirms from.

**Custom Designs' Import Design also takes a template ID or a gallery link** once the gallery is live, and its hint says so (`gallery_import_hint`). `resolveDesignImport` (`lib/domain/gallery/gallery_import.dart`) decides: an ID or link opens the item or set in the in-app gallery — the URL is parsed for its ID and never fetched; a gallery **envelope** (the website's "Copy design code", `{"gallery": …, "kind": …, "content": …}`) is unwrapped into the Custom Designs export shape and imported as before, a template kept a template; an email or portal style's envelope opens its page, which says where it goes (or, before the gallery is live, says it isn't a design — imported as JSON it would open a blank design); anything else is today's design JSON, untouched. A template's envelope never carries `blocks` into the import: they would send it to the visual designer, which saves a plain design. A bare word mixing capitals and lowercase (`Wpmbk5ezJn`, an Invoice Ninja id) is not taken for a gallery ID. The visual designer's own Import (which replaces the design being edited) unwraps an envelope too but takes no ID or link: leaving the editor for a gallery page would drop the user's edits.

A link names the gallery, an item or a set and nothing more: `/app/gallery?category=` opens the gallery on All, since `parseAppDeepLink` drops a query (the website never builds one). Before the gallery is live an ID or link is just text that isn't JSON, as it always was.

## What the screens say, and where it comes from

Categories, their labels and counts come from `GET /categories`, never from a list of our own. The words are PLAN 3h's (Templates, Set, Version, Add; never entities, package, revision or Twig). The rules that turn an item into words are in `lib/domain/gallery/gallery_presentation.dart`, a leaf returning translation keys:

- **The card subtitle** is what the item is for (`galleryKindKeys`): "Invoice design", "Statement", "Statement · also invoices" for a template verified as an invoice design too.
- **Works for** maps each `works_for` target to the place it is used *in this app* (`galleryWorksFor`): Settings › Invoice Design › Statement Design, the Run Template action on a list, Email Design, Client Portal › Customize. Receipts add "Attached to payment emails when Attach PDF is on".
- **Requires Invoice Ninja X or newer** shows only above `kGalleryBaselineVersion`, so universal items stay uncluttered. The baseline is the first server release that can add from the gallery; update it when that release is known.

Preview images come from the gallery's media host. On the web, `Image.network` uses `WebHtmlElementStrategy.fallback`: when the media host sends no CORS headers the image is still drawn as a plain `<img>` — a preview is only looked at, never read back.

## Add, until the server can add from the gallery

**Add goes through the user's Invoice Ninja server, never straight from the app into a design** (PLAN 5a): the server fetches the item from the gallery itself, checks it again, creates the copy, sets "Use it for" at the chosen level and keeps a backup for Undo. Those endpoints (`GET /api/v1/gallery/items`, `POST …/preview`, `POST …/import`, `POST …/imports/{id}/undo`) are server PR A and don't exist yet.

- **Until the app is wired to PR A, every server gets the by-hand steps.** `ServerGalleryImportRepository.talksToGalleryEndpoints` is `false`, so `isSupported()` answers false without asking: a build that knew only that the endpoints exist would open the dialog on a server that has them and fail every call. Flip it in the change that implements `info` / `preview` / `add` / `undo` (and renders the PDF preview).
- **`startGalleryAdd`** (`lib/ui/features/gallery/widgets/gallery_add_dialog.dart`) asks `GalleryImportRepository.isSupported()`. `ServerGalleryImportRepository.probe()` (used once it's switched on) answers it by requesting the endpoint: a server without it 404s or redirects (unsupported, cached), a non-admin's 403 still proves it exists, and offline is not cached. **Unsupported → the by-hand steps** (`showGalleryAddByHandDialog`, below); supported → the confirm dialog. Every server today is unsupported.
- **The confirm dialog is built against `FakeGalleryImportRepository`**, an in-memory stand-in shaped like PLAN 5a. `--dart-define=IN_GALLERY_FAKE_IMPORT=true` uses it in a running app, with the current values read from this device's settings, to see and try the dialog before PR A. The app's side of the contract is `lib/domain/gallery/gallery_add.dart` (`GalleryAddRequest.toJson`: `ids`, `set_id`, `use_for`, `level`, `restyle_existing`, `change_overrides`, `settings`); PR A should match it, or it changes here.
- **What the dialog shows (PLAN 3h, 3j):** the header (name, creator, version, Safety-checked); the server's preview with sample data; one **Where** row (All clients / A group / One client), which re-reads the current values for that level and drops purchase-order designs below the company; **Use it for**, the item's main purpose pre-ticked, each target with what it uses now ("now: Plain (from the company)"); **What happens** — the copy line, email/portal replace with a backup, the portal check, Turn on Attach PDF for a receipt when it's off, Also restyle documents (invoice/quote/credit/PO only), Change the clients with their own setting too, the portal sign-in tick before a group or client gets a portal style, English-only labels; the fixed-fields line highlighted right above Add.
- **Blocking states replace Add**: not an admin ("Ask an admin of …"), a hosted plan without custom designs (Upgrade, withheld on a store build that sells nothing), a server older than the item's `min_version` ("This server runs 5.13.2"). A blocked dialog still says what Add would do.
- **Outcomes:** already added (when, and Add another copy), added (with Undo and Open it), a set's partial result ("2 of 3 added") with each failure's reason — the server's safety check (Report a problem), the server couldn't reach the gallery (Add it by hand), plan, version, withdrawn.
- **Record previews** ("Preview with: one of your invoices") wait for the server's preview endpoint: the fake has no records to render.

**By hand.** With no endpoints, Add says so and gives the steps with the code to paste:

- a design or template as the Custom Designs export (`Design.toApiJson`'s shape, `is_template` and `entities` kept, a block design's `blocks` inside `design`), which Settings › Invoice Design › Custom Designs › New Design › Import Design reads;
- an email style as its HTML (Email Design: Custom), a portal style as its CSS (Client Portal › Customize › Custom CSS).

The code is built by `galleryByHandCode` (`lib/domain/gallery/gallery_by_hand.dart`). Import Design used to save every pasted design as a plain design, which made a pasted statement template one no statement picker offered; `DesignEditViewModel.importFromJson` now keeps `is_template`.

## Sharing to the gallery

**Share to gallery goes from the app straight to invoiceninja.org (`POST /drafts`), never through the user's server, and sends the content alone** — a design's sections and blocks, a template's sections and `entities`, an email style's HTML, a portal style's CSS, and a name (PLAN 3g). Never the company's details, clients, the portal's header / footer / JavaScript, the server's address, a token, or the user's email: that goes only into the website link's `#email=` fragment, which no server sees, to pre-fill the sign-in.

- **Who and where.** Admins only (`mayShareToGallery`), once the gallery is live. A custom design's ⋮ menu (a built-in's says why it can't be shared), "Share this email style" under Email Design's Custom box, "Share this portal style" under Client Portal › Customize › Custom CSS. The email and portal links share the slot of the field they follow, so a hidden link costs no gap. "Share my look" (a set) waits for the drafts API to take more than one item.
- **The privacy check never blocks, and looks for each detail in the forms it takes in a document**: the website by its host with or without a scheme or `www.`; the phone by its digits whatever the separators (`tel:+12065550142` included); the email, website and phone inside links (`mailto:`, `tel:`, `https://`); the logo hosted on the server; this server's own host (pointed at, never rewritten); the name being sent. The rest of this bullet: `checkPrivacy` (`lib/domain/gallery/gallery_share.dart`) finds the company's own details — the exact values from its settings, on word boundaries, each with the `$company.*` placeholder the server fills (checked against `HtmlEngine`) — plus other email addresses and bank account numbers by shape, and embedded images big enough to be a logo. A design or email style gets one-click fixes (Replace, Remove it, Use the logo placeholder) and Keep; **a template is code, so it is only pointed at** (section and line, Open in editor). The state is not looked for (two letters match everywhere). **A logo is matched by length, never by its text**: a real logo is tens of KB, and a regex spelling it out is "too large" for Dart.
- **The gallery's own rules run before anyone leaves the app.** A `422 fails_rules` lists each finding (`field`, `message`) in the sheet with Open in editor; nothing is shared. A draft opens `/submit/d/<token>` in the browser, where sign-in, the description and the licence happen.
- **The sheet shows no preview image.** The app's preview would render the company's real details around fake data (the reason public previews come from moderation), so the sheet says previews are made during review.

## Tests

`test/domain/gallery/` (links, presentation, by-hand code), `test/data/gallery/gallery_client_test.dart` (parsing, error codes, the availability check and its back-off) and `test/ui/features/gallery/` (the browse view model, the gate, the screens, Add's copied code, the loading grid's geometry).
