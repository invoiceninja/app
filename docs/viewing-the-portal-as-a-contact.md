# Viewing the portal as a contact

Companion to CLAUDE.md § Deep links. The rule there says how an admin opens a client's or vendor's portal. This doc carries the server contract behind it (`one_time_token/temporary_url`), the fallback for older servers and when to delete it, the two company settings that decide what a link alone can open, the one-time notice about them, and what keeps the signed link out of logs.

## An admin opens a portal only through a signed `temporary_url` (`openPortalAsContact`), never with `client_hash`; `silent=true` is built only in `legacySilentLink`, reached only on a 404/405 from an older server

**Why.** Portal links leak. Email link trackers and security scanners open the links in an email and keep them, and anyone holding one got into the client's portal. Two shortcuts made it worse:

- `?client_hash=` signed the holder in past the portal password.
- `/client/key_login/{contact_key}` (every contact's `link`, and every email's `$portal_button`) signed them in forever.

The server change (Dave's 2026-12 portal work; `OneTimeTokenController::temporaryUrl`, `OneTimeUrlRequest`) does three things:

- it removes the hash login;
- it puts key login behind a company setting that is off by default, with no migration, so every existing company reads as off;
- it gives admins a short-lived way in instead.

**The contract** — `POST /api/v1/one_time_token/temporary_url`, `X-API-TOKEN` only (no password header), `throttle:api`:

| Target | Body |
|---|---|
| A document | `{context: "portal", entity: "invoice"\|"quote"\|"credit"\|"recurring_invoice"\|"purchase_order", key: <invitation.key>}` |
| A contact's dashboard | `{context: "portal", contact_key: <contact.contact_key>}` |

- **200** is a **bare `text/html` body**: an absolute URL, `<domain>/client|vendor/invitation_login/<hash>?expires=…&signature=…`.
  - It expires five minutes after it is minted. It is not single-use.
  - The server picks the client or the vendor portal.
  - Redeeming it signs that browser in as the contact (remembered), past the portal password and the emailed code.
  - A document target lands with `silent=true`, so the document is not stamped Viewed. A dashboard target lands without it, so documents browsed from there are stamped.
  - On self-host the domain is `APP_URL`, not `portal_domain`.
- **422** is a validation or `view`-policy failure. The `message` is always "The given data was invalid."; the reason is in `errors.contact_key` / `errors.entity`, which is what the toast shows (`portalErrorDetail`).
- **An older server answers 404 `{"message":"Method not supported for this route"}`.**
  - `Route::fallback` is GET-only, so the POST becomes a `MethodNotAllowedHttpException`, which `Handler.php` renders as a JSON 404 for a request that `expectsJson()`. The app sends `Accept: application/json`.
  - 405 is treated the same, for a proxy that keeps the status.
  - `PortalAccessApi.isUnsupported` names both.

**What the app does** (`lib/ui/core/utils/open_portal_as_contact.dart`, `lib/data/services/portal_access_api.dart`):

- **Every View Portal / Client Portal / Vendor Portal goes through `openPortalAsContact`:** the client and vendor actions and Contacts cards, the purchase order's Vendor Portal, and the billing documents' recipient rows.
- **The body is read as text** (`ApiClient.postText`). `postJson` would fail on a bare URL, and its `FormatException` would quote the URL into an error. The body is trimmed, unwrapped if JSON-quoted, and accepted only as an absolute http(s) URL (`parsePortalUrl`).
- **Only 404 / 405 opens the old way in:**
  - the contact's or invitation's own link plus `silent=true` (`legacySilentLink`), never `client_hash`;
  - on an old server the hash does nothing on a contact link either, since `ContactKeyLogin` matches `key_login` first (verified at `v5-stable`), and the document rows never sent it;
  - a new server that misroutes (a stale `route:cache`) gets the contact's own shareable link, which leaks nothing.
- **Other failures:**
  - A 422 toasts "Couldn't open the portal" with the server's reason.
  - A `NetworkException` (offline and timeout look alike, notably on web) toasts "Couldn't reach the server. Try again."
  - Anything else (5xx, a `throttle:api` 429, a body that is not a URL) gets the plain "Couldn't open the portal".
- **No key to ask with opens the fallback without a request** (an unsynced record; a vendor link the key can't be read from).
- **One in-flight open at a time** (released in `finally`). The active company is re-read after the request; a switch meanwhile opens nothing.
- **Web** opens the tab from the tap, before the request, and points it at the page afterwards (`openPendingBrowserTab`, as Bank connect does). A browser that blocks even that gets a "The portal is ready." toast whose Open is a fresh tap. A timer takes the toast down after 4.5 minutes, before the link dies.
- **Demo mode** reaches the API: all three calls are `readOnly`.
- **Sharing is unchanged.** Share / Copy Portal Link still hands out the bare contact or invitation link (`portal_link_action.dart`). With key login off, a client contact's link now opens the sign-in page and a vendor contact's an empty page. The settings subtitle says so.

**Vendor contacts carry no `contact_key`**, by design (Dave: "there is no portal for vendors, they can only ever land on the purchase order page"; `vendor.dashboard` is the purchase-order list). The server writes the raw key into the link (`VendorContact::getLoginLink`: `domain . '/vendor/key_login/' . key`), so `vendorContactKeyOf` reads it from the end of the path. The match is anchored at the end because the domain may carry a sub-path or a trailing slash. This is not a decode: no key is ever built or altered.

**Delete the fallback** (both `legacySilentLink` paths, here and in admin-portal's `lib/utils/portal.dart`) once `kMinServerVersion` includes Dave's release. Support detection then becomes a version check.

Pinned by `test/data/services/portal_access_api_test.dart`, `test/ui/core/utils/open_portal_as_contact_test.dart` and `test/app/logging_redact_test.dart`.

## The two Portal Links settings show only at company scope on a server that enforces them, and turning link sign-in on always asks

Client Portal → Authorization → **Portal Links** (`portal_links_section.dart`):

- **Sign In With Contact Links**: `enable_portal_key_login`, bool, default off.
  - The server refuses a *client* contact's key login while the **company's own** `enable_client_portal_password` is on, so the subtitle reads the company value, never a cascade.
  - Vendor key login checks only this setting (vendors have no portal password).
  - Turning it on always asks, whatever the Confirm-actions preference: `showConfirmActionDialog` reads no preference itself. The dialog's title is also its confirm button's label, so it has no "?".
- **Email a Code for Older Links**: `portal_link_otp_after_days`, int, 0 = off.
  - Invoice, quote, credit and recurring-invoice links (and `/client/pay`) ask for an emailed code once `sent_date` + N days has passed (`InvitationOtp`).
  - A never-sent invitation always asks, and a contact with no email is refused.
  - Purchase orders and receipts are not covered.
  - The switch writes 30 or 0. While it is on, the field never writes below 1. Off is an explicit 0, because a typed null is left out of the save and the stored value would come back.

**Why the gating:**

- **Company scope only.** The server reads both off the company alone (`Company::getSetting`), so a group or client value would be ignored.
- **Only once the server answers that it enforces them** (`PortalAccessApi.support == true`). An older server stores both keys and ignores them, and a switch there would promise a protection that isn't applied.
- **How support is learned.** `probe()` sends `{context: "portal"}` alone: a clean 422 (`contact_key` required) where the route exists, a 404 where it doesn't. It is memoized per server for the session, never throws and never notifies synchronously. It fires from the Client Portal shell, the settings search and the command palette, and from the change notice only when that is about to show (below).
- **Search.** The section is left out of the Authorization tab's list rather than rendered empty, which would still cost a section gap. Search gates the same two labels (`SettingsSearchScope.supportsPortalLinks`, default false), so a hit never opens a page without its field.

**Both keys survive any save.** `CompanySettingsSaver` rebuilds the settings from defaults, so a save that leaves a key out resets it. This app's company save merges `rawSettings` under the typed settings (`CompanyRepository.updateCompany`, since 5.1.10), so even a build that doesn't model a key sends it back. Pinned in `company_repository_test` (`the portal-link settings survive a save`).

Two cases this app cannot fix:

- An old-app (admin-portal) build that predates its own update drops unknown keys. A company save there resets both. Dave declined a server-side fix (2026-12-03, "an edge case I can live with"); the updated old app sends both back, so only installs that never update are affected.
- On a free hosted plan `filterSaveableSettings` strips both until Dave adds them to `$free_plan_casts`, as he said he would.

Pinned by `portal_links_section_test.dart` and the search catalog's `Portal Links is offered only…` test.

## Admins are told once per company that contact links now ask to sign in

`PortalLinksNoticeHost` sits in the shell beside `WhatsNewHost`. It shows "Contact Links Now Ask to Sign In" with **Not Now** / **Review Setting**, parity with the modal the web app shows after the server update.

**When it shows:**

- **Who:** an admin or the owner, on a non-demo session.
- **Server:** one that enforces the settings.
- **Setting:** only while the company's `enable_portal_key_login` is not on.
- **Timing:** after a 6 s settle, then at a quiet moment (`QuietMomentCheck`, which keeps it off `/settings` and forms).
- **Other dialogs:** it settles at 3 s (after What's New's 2 s, before the promo's 4 s) and stands down for a launch any automatic dialog already has (`AutomaticDialogs.shownThisLaunch`, the Welcome, What's New); the promo then stands down for the launch it showed.

**After it shows:**

- **Not Now, a tap outside, or Esc** marks it seen for that company (`PortalLinksNoticeController`, an account-scope device preference).
- **A teardown under the dialog** (a 401, the idle timeout) leaves it unseen.
- **Review Setting** goes through the unsaved-changes guard, resets the settings scope to the company, and opens `/settings/client_portal/authorization`.
- **A company that already turned key login on** is marked seen without a dialog, and without asking the server.

**The server is asked only when the notice is about to show.** The support probe is a POST, which the server logs. The host used to send it at every sign-in "so the answer is in by the time a quiet moment comes", so it went out on every launch the notice never showed on: another automatic dialog had the launch, no quiet moment came, or (an older server) never would. It now goes out from `_maybeShow`, after the company's own setting is read and only at a quiet moment no other dialog has. The round trip can outlast that moment, so the host checks again after it: another dialog that opened meanwhile has the launch, and a user who clicked or typed meanwhile gets the next check. Once shown the notice is marked seen and asks nothing again. Left as it is: on an older server, an admin's launch that reaches a quiet moment still asks once (`probe` remembers the answer for the session only). Remembering it per server would end that, and the version check above will replace the probe once `kMinServerVersion` includes the route.

Pinned by `portal_links_notice_host_test.dart`.

## The signed link never reaches a log

A debug capture is meant to be shared, and the signed URL, a `key_login` link, a `client_hash` and a `contact_key` each open a portal. One `redact()` in `lib/app/logging.dart` covers four places:

- captures;
- `Logger` / `bootLog`;
- the diagnostics log;
- Sentry.

It now strips:

- the last segment of an `invitation_login` or `key_login` path, escaped slashes included;
- `signature=` and `client_hash=` query values;
- quoted `contact_key` / `client_hash` values.

Nothing logs the URL, and `InvalidPortalUrlException` carries no part of the body.

## The old app (admin-portal) does the same, with today's exact URL as its fallback

`lib/utils/portal.dart` `viewPortalAsContact` works the same way, with these differences:

- **The status** comes from `WebClient`'s thrown `'<status>: …'` string.
- **The timeout** is its own 15 s, since `rawResponse` raises the client's timeout to 600 s.
- **The fallback** is exactly the URL each call site opened before, `client_hash` included where it was. Only an old server reaches it, so old-server behaviour is unchanged byte for byte.
- **On web** a blank window is opened from the tap (`WebUtils.openBlankWindow`).
- **The settings card** is shown on the same probe.
- **There is no change notice** (the app is being retired).

Use the pinned SDK there: `/Users/hillel/Code/flutter-3.41.9/bin/flutter`.
