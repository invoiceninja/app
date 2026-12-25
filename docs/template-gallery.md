# Template gallery

Companion to CLAUDE.md § Strict rules (the online-only exceptions to the Drift rule). The template gallery is the community gallery on invoiceninja.org (the "User Portal", repo `~/Code/user-portal`): invoice designs, templates, email styles and client portal styles that users browse and add. This doc covers how the app reads it, when any of it shows, and how Add goes through the user's server. The plan behind it is `~/Code/user-portal/PLAN.md` (sections 3c, 3d, 3g, 3h, 3j, 5a) and the API contract is `~/Code/user-portal/docs/gallery-api.md`.

## The gallery is read online, straight from invoiceninja.org

`GalleryClient` (`lib/data/services/gallery/gallery_client.dart`) is its own `http.Client`, never `ApiClient`: the gallery is not the user's server, so no token, no company and nothing about the caller is ever sent (gallery-api.md, principle 2), and none of `ApiClient`'s session handling (401 → logout, `X-API-PASSWORD`) applies. It reads `/categories`, `/browse`, `/items/{id}`, `/sets/{id}` and `/sets`, all public GETs with open CORS.

Nothing is stored in Drift. Gallery data is public, read-only and never edited or synced, so it is held in memory by `GalleryRepository` (`lib/data/repositories/gallery_repository.dart`): the category list for the session, and each item with its content for five minutes once fetched (a published version is immutable, but it can be withdrawn). That makes it the third online-only exception to "Drift is the only thing the UI reads from", after DocuNinja and in-person payments.

The base URL is `IN_GALLERY_API_URL` (`kGalleryApiUrl`), default `https://www.invoiceninja.org/api/v1`. Local development points it at the User Portal under Herd: `"IN_GALLERY_API_URL": "http://user-portal.test/api/v1"` in `dev.json` (see `dev.json.example`). The website link ("Open on invoiceninja.org") is derived from it (`galleryWebsiteUrl`).

Models (`lib/data/models/gallery/gallery_models.dart`) are hand-written and tolerant: the API promises additive changes within `/v1`, so an unknown field is ignored and a missing one reads as empty rather than failing a page. `description`, `fields` (`uses_settings` / `partly_fixed` / `fixed`), a preview's `label` (`dark`, `purchase_order`) are read when present; at the time of writing the API does not serve them yet, and the screens simply leave those parts out.

## Nothing shows until the gallery is live

Until the cutover, `www.invoiceninja.org` is still the old WordPress site, and the app ships to the stores before launch. So **no entry point, page or link of the gallery shows until `GET /categories` returns the gallery's JSON** — a category list with something in it (every category is listed even when it's empty). The old site answers with HTML (or a 404), which fails the check.

- `GalleryRepository.ensureAvailable` runs the check once, single-flight, the first time anything gallery-shaped is drawn, and keeps a pass for the session. A failure is retried only after a back-off: 1 minute after no answer at all (offline), 30 minutes after an answer that wasn't the gallery's (the old site). Drawing a settings page never hammers the website.
- Every entry point is wrapped in `GalleryAvailable` (`lib/ui/features/gallery/widgets/gallery_gate.dart`), which draws nothing until the check passes. `GalleryFindMoreLink` and `GalleryBrowseButton` (`gallery_links.dart`) do this for you.
- Every `/gallery` route is wrapped in `GalleryGate`, and the route's redirect sends a known-unavailable gallery home — until its back-off is over (`GalleryRepository.checkDue`), when the gate asks again. While it asks it draws a bare spinner: no title, no link. It sends the user home only from a gallery page: the branch stays mounted, and a check can outlast the visit. For the same reason it asks again when it comes back on screen (`didChangeDependencies` on `TickerMode`): go_router doesn't rebuild a page it already has, so a page left with a failed check came back as an endless spinner. **The gate tells "not live" from "no answer"**: an answer that isn't the gallery's (the old site) sends a typed or restored `/gallery/...` address to the post-login route; no answer (offline, a 429, a 5xx — `lastFailureTransient`) from a gallery **already seen live this session** (`seenLive`) shows an offline page with Back and Retry, so a link followed on a bad connection isn't lost. A gallery never seen live — every session before launch — goes home on any failure: not even an offline page shows. A transient failure backs off for a minute, a refusal for 30 (on the web a network error counts as a refusal: the old site's missing CORS headers look the same).
- No provider, no gallery: widgets read `context.read<GalleryRepository?>()`, so a widget test without one sees no link at all. The test fakes of `Services` throw on a new member, which is why the repository is also its own `Provider` in `main.dart`.

At cutover the check starts passing on the next launch (or after the back-off), with no app release.

## The Debug Panel's switch reads the preview site until then

**Debug Panel → Options → New features → Template gallery** (`Services.trials.gallery`) lets a build from the stores show the gallery before the cutover: while it is on, `GalleryRepository` asks the public gallery first and, only if that isn't live, the preview site (`kGalleryPreviewApiUrl`). Once the public one is live the switch does nothing, so it needs no cleaning up on anyone's device.

- **The card shows only on a server that has these features** (`AssistantController.serverKnowsAssistant`: the assistant and `POST /gallery/import` reached the server together). Adding a template there needs the server's own `USER_PORTAL_URL` pointed at the same preview; elsewhere Add falls back to the by-hand steps.
- The switch is an account preference: it survives a restart, and a sign-out forgets it, because the next sign-in may be to another server.
- Turning it off (`_onPreviewToggled`) starts over: the categories, the items and `seenLive` belong to the preview. An open gallery page leaves (`GalleryGate._onAvailable`). An answer asked for before a change of switch is thrown away (`_generation`).
- Links to the website go to whichever gallery is being read (`GalleryRepository.websiteUrl`), never to a constant. The preview's pages ask for its password; the API does not.

## Routes and entry points

The gallery is its own router branch (`FixedBranchKind.gallery`, `kBranchOrder` index 24) at `/gallery`, `/gallery/<id>` and `/gallery/set/<s-id>`. It is not a sidebar destination: the back arrow on `/gallery` goes back in history (`NavHistoryController.back`), and an item or set page goes *up* to `/gallery`. `?category=<slug>` opens a category; a slug the gallery no longer lists opens All. **A link that names nothing changes nothing**: go_router hands a parent route the whole URL, so an item page's (which has no `?category=`) once reset the category under it. The item and set pages are **keyed by id** in `galleryRoute()`: go_router keys a page on its route pattern, so a second link kept showing the first template, and Add added it. `set` fits the item-ID pattern, so it is reserved (`isGalleryItemId`) and the set route is matched first.

IDs and links are parsed in one leaf, `lib/domain/gallery/gallery_links.dart`: item IDs `[a-z0-9]{2,12}`, set IDs `s-[a-z0-9-]{2,40}`, and the website's own paths. The website's routes are stricter than gallery-api.md's pattern: an item page is `/templates/<id>/<slug>` (or `/t/<id>`), while `/templates/<category>/` — one segment — is a category page, so a link needs its slug to count as an item. **A pasted URL is parsed for its ID and never fetched.**

Entry points (PLAN 3c item 6), each drawing nothing until the gallery is live:

- Settings › Invoice Design › Custom Designs: **Browse templates**, and a row in the **New design** chooser. With no custom designs yet the button is in a card with New design, saying so, and the intro row holds neither; with some, both end the intro row (New design last; in a pane under 600 px Browse is in the chooser only). Never the button twice.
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

## Add asks the user's server to import by ID, and never retries on its own

**Add goes through the user's Invoice Ninja server, never straight from the app into a design**: `POST /api/v1/gallery/import {"id": …}` (invoiceninja/invoiceninja#13552, merged 2026-12-11), an item ID or a set ID. The server fetches the item from invoiceninja.org itself, checks it and creates ordinary designs; it keeps no gallery data, so there is no undo, level, "Use it for", preview or "already added". `ServerGalleryImportRepository` (`lib/data/repositories/gallery_import_repository.dart`) reads every answer into a `GalleryImportOutcome`; the merged PHP (`GalleryController`, `GalleryImporter`, `GalleryException`) is the contract, and `test/data/gallery/gallery_import_repository_test.dart` pins each shape:

| The server answers | Outcome | The dialog |
|---|---|---|
| 200 `{data: [...]}` — the skipped items, then the added ones (`id`, `status: added`, `kind`, `design_id`, `name`); the order is not relied on | `GalleryImportAdded` | Added, or *2 of 3 were added* with each reason; a set's styles (`not_a_design`) stay links, not failures |
| 404 `not_found`, 410 `withdrawn` (the message is the author's reason), 422 `requires_newer_version` / `not_a_design`, each `{message, code, data}` | `GalleryImportRefused` | *Couldn't add …* with the reason in the user's language |
| 404 with no `code` ("Route does not exist"), 405, a redirect | by hand, `notSupported` — remembered for that server | the by-hand steps (an older server) |
| 502 `gallery_unreachable` (also any malformed gallery answer or a blank / broken design: nothing saved) | by hand, `unreachable` | *Couldn't add …*, the steps, Try again |
| 503 `disabled` (`GALLERY_ENABLED=false`) | by hand, `disabled` | the steps, no Try again |
| any other 502 / 503, a 401 / 403 refusal | by hand, `unavailable` | the steps |
| sent, then a timeout; a 500 / 504; a 2xx it can't read | `GalleryImportNoAnswer` | *No answer from your server* |
| not sent (offline), 429, a 4xx with no code | `GalleryImportNotSent` | an error line above Add, which stays |

- **The import is not repeat-safe**: a second one adds a second copy ("Sidebar 2"). So a request that may have reached the server and lost its answer is never sent again on its own — the dialog says it may have been added and offers Open Custom Designs, and refreshes the designs in the background. Only a request that provably never left the device, or a refusal that saved nothing, leaves Add in place.
- **Support is learned from the import itself**, never probed first: an older server's 404 has no `code`, and every gallery error has one. `talksToGalleryEndpoints` is a kill switch (true since the merge); false sends every server to the by-hand steps without asking.
- **The server makes the name unique**, counting deleted designs too, so the dialog warns when one of the designs Custom Designs lists already has the name ("This adds a second one") and the Added state names the copy the server made.
- **After adding, the new designs are fetched into Drift** (`DesignRepository.refreshByIds` with the returned `design_id`s), so Custom Designs and every design picker list them at once rather than after the next `/refresh`. A failed fetch is left to that refresh.
- **Email and portal styles never reach the server** (it imports designs only): their Add is the by-hand steps, and a set lists them as links to their own pages.
- **The gate is the server's**: admin plus the API feature, as for creating a design. `galleryAddBlockedText` says so before asking (a non-admin is sent to an admin; a hosted plan without custom designs is told so); a refusal the app didn't foresee falls back to the by-hand steps.
- `startGalleryAdd` (`lib/ui/features/gallery/widgets/gallery_add_dialog.dart`) chooses; `GalleryAddViewModel` holds the one import and its outcome; the dialog closes into `showGalleryAddByHandDialog` / `showGallerySetByHandDialog` with the reason. The approved mockup is `~/Desktop/template-gallery-add-mockup/add-dialog.png`.

## By hand, Add gives the steps with the code to paste

Add says why it is by hand (a style, an older server, a server that couldn't reach the gallery or has adding turned off) and gives the steps with the code to paste — or, to someone who can't follow them, why: a non-admin is sent to an admin, and a hosted plan without custom designs is told so for a design or template.

- a design or template as the Custom Designs export (`Design.toApiJson`'s shape, `is_template` and `entities` kept, a block design's `blocks` inside `design`), which Settings › Invoice Design › Custom Designs › New Design › Import Design reads;
- an email style as its HTML (Email Design: Custom), a portal style as its CSS (Client Portal › Customize › Custom CSS).

The code is built by `galleryByHandCode` (`lib/domain/gallery/gallery_by_hand.dart`). Import Design used to save every pasted design as a plain design, which made a pasted statement template one no statement picker offered; `DesignEditViewModel.importFromJson` now keeps `is_template`.

## Sharing to the gallery

**Share to gallery goes from the app straight to invoiceninja.org (`POST /drafts`), never through the user's server, and sends the content alone** — a design's sections and blocks, a template's sections and `entities`, an email style's HTML, a portal style's CSS, and a name (PLAN 3g). Never the company's details, clients, the portal's header / footer / JavaScript, the server's address, a token, or the user's email: that goes only into the website link's `#email=` fragment, which no server sees, to pre-fill the sign-in.

- **Who and where.** Admins only (`mayShareToGallery`), once the gallery is live. A custom design's ⋮ menu (a built-in's says why it can't be shared), "Share this email style" under Email Design's Custom box, "Share this portal style" under Client Portal › Customize › Custom CSS. The email and portal links share the slot of the field they follow, so a hidden link costs no gap. "Share my look" (a set) waits for the drafts API to take more than one item.
- **The privacy check never blocks, and looks for each detail in the forms it takes in a document**: the website by its host with or without a scheme or `www.`; the phone by its digits whatever the separators (`tel:+12065550142` included); the email, website and phone inside links (`mailto:`, `tel:`, `https://`); the logo hosted on the server; this server's own host (pointed at, never rewritten); the name being sent. The rest of this bullet: `checkPrivacy` (`lib/domain/gallery/gallery_share.dart`) finds the company's own details — the exact values from its settings, on word boundaries, each with the `$company.*` placeholder the server fills (checked against `HtmlEngine`) — plus other email addresses and bank account numbers by shape, and embedded images big enough to be a logo. A design or email style gets one-click fixes (Replace, Remove it, Use the logo placeholder) and Keep; **a template is code, so it is only pointed at** (section and line, Open in editor). The state is not looked for (two letters match everywhere). **A logo is matched by length, never by its text**: a real logo is tens of KB, and a regex spelling it out is "too large" for Dart.
- **A plain detail is looked for in words, never in code** (`_codeRanges`): a city called Orange is not `color: orange`, a postal code 1000 not `z-index: 1000` or `&#1000;`, and replacing it there broke the design. A style sheet counts only in its quotes and comments, a tag only in the attributes people read or follow, a visual design's block only in its text. Links, phones and emails are looked for everywhere. Fixes are applied in the check's order, never the order they were tapped: the website's host can be part of the logo's URL.
- **A phone is its last nine digits, after up to five more** (a country code, a trunk `0`): matched by ten, no UK or German number was found even exactly as stored.
- **Only the fields the gallery takes are sent, where it takes them** (`lib/domain/gallery/gallery_content.dart`). Invoice Ninja keeps a visual design's `blocks` and their settings (`documentSettings`, `customCss`, …) inside `design`; the gallery keeps them beside it and refuses anything else as an unknown field, which made every visual design impossible to share. Adding by hand and importing a copied design move them back.
- **The gallery's own rules run before anyone leaves the app.** A `422 fails_rules` lists each finding (`field`, `message`) in the sheet with Open in editor; nothing is shared. A draft opens `/submit/d/<token>` in the browser, where sign-in, the description and the licence happen.
- **The sheet shows no preview image.** The app's preview would render the company's real details around fake data (the reason public previews come from moderation), so the sheet says previews are made during review.

## Tests

`test/domain/gallery/` (links, presentation, by-hand code), `test/data/gallery/gallery_client_test.dart` (parsing, error codes, the availability check and its back-off), `test/data/gallery/gallery_import_repository_test.dart` (every answer of the import) and `test/ui/features/gallery/` (the browse view model, the gate, the screens, the Add dialog's states, the designs fetched after adding, Add's copied code, the loading grid's geometry).
