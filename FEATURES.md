# Feature parity tracker

Working tracker comparing every user-facing feature across the three Invoice Ninja admin clients:

- **React** — the web client at `/Users/hillel/Code/react`
- **Flutter v1** — the legacy Redux-based admin app at `/Users/hillel/Code/admin-portal`
- **Flutter v2** — this rebuild (`/Users/hillel/Code/admin`)

## Legend

| Symbol | Meaning |
|---|---|
| ✅ | Implemented end-to-end |
| 🟡 | Partial — UI scaffolded but missing functionality, gated by another module, or known-incomplete |
| ❌ | Not implemented (no screen, no model, no route) |
| — | N/A (feature doesn't apply to this app — e.g. biometric lock on the web, cookie banner on desktop) |

The **Live E2E** column tracks *true* automated coverage by the live
`integration_test/` suite that runs the real app against
`demo.invoiceninja.com` (see `integration_test/demo/` + `support/demo_harness.dart`):

- ✅ — covered end-to-end by a passing live test (real UI → network → assertion).
- 🟡 — partially exercised (e.g. the list/screen mounts and renders without error, but rows/behaviour aren't asserted).
- blank — not yet covered by a live test (the default; most rows).
- — — N/A (no meaningful live assertion possible for this row).

Only flip a cell here when a test genuinely asserts the behaviour; blank is the honest default.

The **AI review** column tracks whether a feature's Flutter v2 implementation
has had a deep AI review of code correctness:

- ✅ — code reviewed in depth and confirmed correct.
- blank — not yet reviewed (the default; most rows).

Only flip a cell to ✅ when a genuine deep correctness review was done; blank is
the honest default.

## Categories

1. [Authentication & session](#authentication--session)
2. [Dashboard](#dashboard)
3. [Clients](#clients)
4. [Invoices](#invoices)
5. [Quotes](#quotes)
6. [Credits](#credits)
7. [Recurring invoices](#recurring-invoices)
8. [Payments](#payments)
9. [Projects](#projects)
10. [Tasks](#tasks)
11. [Vendors](#vendors)
12. [Purchase orders](#purchase-orders)
13. [Expenses](#expenses)
14. [Recurring expenses](#recurring-expenses)
15. [Bank transactions](#bank-transactions)
16. [Products](#products)
17. [Documents (uploaded files)](#documents-uploaded-files)
18. [Documents (DocuNinja)](#documents-docuninja)
19. [Reports](#reports)
20. [Settings — Basic](#settings--basic)
21. [Settings — Advanced](#settings--advanced)
22. [Payment gateways](#payment-gateways)
23. [Sync & offline](#sync--offline)
24. [Cross-cutting](#cross-cutting)
25. [Platform / mobile specific](#platform--mobile-specific)

---

## Authentication & session

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Email / password login | ✅ | ✅ | ✅ | ✅ | ✅ |
| Signup / account creation | ✅ | ✅ | ✅ | ✅ | |
| Sign up with Google / Apple (`oauth_login?create=true` + terms) | ✅ | ✅ | ✅ | | |
| Signup attribution: platform, install channel, referral code and the web page's UTM tags on every sign-up path (docs/signup-attribution.md) | 🟡 | 🟡 | ✅ | | |
| OAuth — Google | ✅ | ✅ | ✅ | ✅ | |
| OAuth — Microsoft / Azure | ✅ | ✅ | 🟡 |  | Self-hosted web only (MSAL popup), when the server sets `MICROSOFT_CLIENT_ID`; off on hosted, whose Microsoft users use Invoice Ninja Web — docs/web-deploy.md § Web sign-in |
| OAuth — Apple (Sign in with Apple) | ✅ | ✅ | ✅ | ✅ | |
| Two-factor authentication (TOTP / Google Authenticator) | ✅ | ✅ | ✅ | ✅ | |
| Two-step login (email → Continue → only the credentials the account needs, via `/login/precheck`) | ✅ | ❌ | ✅ | | |
| Self-hosted server with an untrusted TLS certificate (plain-language reason and fix; trust that exact certificate; revoke in Device Settings) | — | 🟡 | ✅ | | |
| Self-hosted server behind Cloudflare's "Verify you are human": the check in a real web view (iOS, Android, macOS, Windows), its clearance replayed on API calls, changes held until it passes — invoiceninja#13484 | — | ❌ | 🟡 | | Untested against a live challenged zone; TLS-fingerprint binding would need the `fetch()` fallback (`docs/cloudflare-challenge.md`) |
| Passkey login | ✅ | ❌ | 🟡 | | App complete; shown per platform only once proven to work (docs/passkeys.md): Windows and web on the RP's host, the hosted Flutter web page as a related origin once the server lists it, iOS/macOS once app.invoicing.co serves `webcredentials`, Android once the server PR and that host's `get_login_creds` are live; never F-Droid/Linux |
| Generic OIDC sign-in (self-hosted identity provider) | ✅ | ❌ | ❌ | | Blocked: the server returns the code to React's own `/oauth-callback` only (BACKEND.md § OIDC); plan in `docs/oidc-sign-in.md` |
| Disable 2FA from login (SMS reset for a lost authenticator) | ✅ | ✅ | ✅ | | |
| Two-factor SMS verification | ✅ | ✅ | ✅ | ✅ | |
| Account phone verification (hosted: a new account's email is refused until its phone is verified; a sidebar notice opens the number-then-code dialog, `POST /verify` + `/verify/confirm`) | ✅ | ✅ | ✅ | | React's `VerifyPhone` banner, v1's drawer warning; missing from v2 until 2026-12. Like React, asked only once the user's email is confirmed; v2 also shows it on Send Email and turns a refused send's toast and Outbox row into the Verify action |
| Confirm your email notice (hosted: `email_verified_at` unset; Resend Email, `POST /user/{id}/reconfirm`) | ✅ | ✅ | ✅ | | React's `VerifyEmail` banner, v1's full-screen Confirm Email; v2 in the sidebar and on Send Email, and on a send refused for it |
| Password reset / recovery email | ✅ | ✅ | ✅ | ✅ | |
| Biometric lock (Touch ID / Face ID / fingerprint) | — | ✅ | ✅ | ✅ | |
| Demo-account access | ✅ | ✅ | ✅ | ✅ | ✅ |
| Logout | ✅ | ✅ | ✅ | ✅ | ✅ |
| Idle session timeout (web only — the phone and desktop apps never sign out for being idle, as v1) | ✅ | ✅ | ✅ | ✅ | |
| Session-about-to-expire warning with Stay Logged In (web, 2 minutes before the idle timeout) | ❌ | ✅ | ✅ | | |
| Soft lock after inactivity — locks the app in place after Never / 1 / 5 / 15 / 30 / 60 minutes without signing out (open editors, timers and sync carry on underneath); unlock with the device's biometrics or passcode, or Sign out (confirmed, unsynced work prompted) from the lock. Device Settings → Security, only where the device can verify its owner | — | — | ✅ | | `docs/soft-lock.md` |
| Single-flight 401 → logout coordination | ✅ | ✅ | ✅ | ✅ | |
| A 401 that refuses one request ends nothing — the session is checked with `/ping` before a 401 signs anyone out (the task timer's "Insufficient permissions" used to) | — | — | ✅ | | |
| Sign-in screen says why the last session ended on its own (inactivity, or a rejected session with the request) | — | — | ✅ | | |
| A dead token (403 "Invalid token", e.g. rotated by the server after a sign-in elsewhere) ends the session like a 401, keeping local data, and the sign-in screen says so | ❌ | ❌ | ✅ | | |
| Minimum-client-version gate | ✅ | ✅ | ✅ | ✅ | |
| Multi-company switching within session | ✅ | ✅ | ✅ | ✅ | |
| Focus filter (iPhone, iPad from iOS 17, Mac from macOS 14): a Focus such as Work picks the company; the app switches to it the next time it is in front (silently only with nothing unsynced or unsaved, with Undo; else a banner), the switcher lists only it with Show all, and a restart under the same Focus never switches again | — | — | ✅ | | `docs/focus-filter.md`; Device Settings → Focus filter. Notification filtering by company is later |
| Password confirmation modal for destructive actions | ✅ | ✅ | ✅ | ✅ | Purge, merge, document deletes, users, API tokens; an ordinary delete asks "Are you sure?" (#260) |
| Password cache TTL (5 min) for chained destructive ops | ✅ | ✅ | ✅ | ✅ | |
| GDPR data export / account closure flow | ✅ | ❌ | ✅ | ✅ | |
| OAuth user confirms without a password (skipped when `oauth_password_required` is off; Apple re-auth; "set a password" otherwise) | ❌ | ✅ | ✅ | | |

> Google sign-in / sign-up runs on Android, iOS and macOS (v1: Android and iOS only); the Mac signs in with the iOS client ID. The client IDs are per-build dart-defines, so a build without them (a fork, F-Droid) hides the buttons — `docs/setup.md` § Google Sign-In client IDs. Microsoft sign-in is web-only, as in v1 (MSAL popup). On web, Google and Apple sign in on the hosted page only (Apple once its Services ID is set up), and Microsoft also on a self-hosted server with `MICROSOFT_CLIENT_ID` — docs/web-deploy.md § Web sign-in.

---

## Dashboard

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Dashboard overview screen | ✅ | ✅ | ✅ | ✅ | ✅ |
| Figures — Outstanding beside Invoices · Payments · Expenses for the period | ✅ | ✅ | ✅ | ✅ | ✅ |
| Outstanding as of today — everything unpaid, whatever the date range (post-dated invoices included) | ❌ | ❌ | ✅ | | |
| A figure is a placeholder until it loads and a dash with Retry when it cannot — never `$0.00` | — | — | ✅ | | |
| Delta chip (period-over-period change) | ✅ | ✅ | ✅ | ✅ | |
| Like-for-like trend — a period still in progress is compared with the same days of the one before (Oct 1–7 vs Sep 1–7), and both windows are named | ❌ | ❌ | ✅ | | |
| Sparkline charts on KPIs | ✅ | ✅ | 🟡 | ✅ | v2 has the widget but draws none: the chart series and the figures count different payment statuses, so a sparkline under a figure would not add up to it |
| Recent payments card | ✅ | ✅ | ✅ | ✅ | |
| Upcoming invoices card | ✅ | ✅ | ✅ | ✅ | |
| Upcoming quotes card | ✅ | ✅ | ✅ | ✅ | |
| Upcoming recurring invoices card | ✅ | ✅ | ✅ | ✅ | |
| Expired quotes card | ✅ | ✅ | ✅ | ✅ | |
| Past-due invoices card | ✅ | ✅ | ✅ | ✅ | v2: the Past Due tab of the needs-attention band |
| Needs-attention auto-detected items | ✅ | ✅ | ✅ | ✅ | |
| Needs-attention band leading the page — Past Due · Due Soon · Quotes Expiring with exact counts: side by side on desktop (all visible at once, a long list running over two or three columns), tabs that switch rows in place on a phone; "N changes could not be saved" alert | — | — | ✅ | | |
| Daily money brief — who to remind about late invoices today, one client at a time, then quotes, work to invoice and what is due; an optional morning message on this device | — | — | ✅ | | `docs/money-brief.md` |
| Act from a dashboard row — Remind (opens the next unsent reminder), Enter Payment, Call; the record is re-read first, so a row paid elsewhere says so | — | — | ✅ | | |
| Activity feed (recent entity changes) | ✅ | ✅ | ✅ | ✅ | |
| Global activity feed screen (day-grouped, filterable) | ❌ | 🟡 | ✅ | | |
| Global activity feed — timeline of the loaded window (tap or drag a period to filter), date-range (quick ranges or custom), category and record-type filters with counts, repeated events folded, filters as a side rail on wide panes, Load more (250 at a time; up to 2500 where the server pages the feed, else 1000) | — | — | ✅ | | Pages with the feed's `before` cursor where the server has it, else re-asks for a bigger window; past the cap the Activity report takes over (BACKEND.md § F3f) |
| Dashboard date range filter | ✅ | ✅ | ✅ | ✅ | |
| Dashboard — arrows beside the date range: one period back or forward, whole months for a month, quarter or year, else the same number of days | ❌ | ❌ | ✅ | | invoiceninja discussion 13244 |
| Chart Day/Week/Month grouping | ✅ | ✅ | ✅ | ✅ | v2 draws the nearest grouping with 4 to 31 slots (one month by month is a single slot, a year by day 365 points) and the control shows the one in effect |
| Cash flow chart — a straight line per series (Invoiced · Payments · Expenses, a point per slot, empty slots on the baseline, ending at today), a Net received headline, legend chips toggling each series, a tooltip naming a slot's dates and every value (hover, or tap on touch) | — | — | ✅ | | |
| Configurable dashboard cards (Dashboard Fields) | ✅ | ✅ | ✅ | ✅ | |
| Dashboard cards — task estimate / due / overdue metrics (6 server fields added 2026-08-31) | ✅ | — | ✅ | | React on its develop branch (ui#3356), unreleased |
| Reorder + show/hide dashboard panels (synced across devices) | — | — | ✅ | ✅ | |
| Hide a dashboard panel (or the needs-attention band) from its own ⋮ menu — Hide with Undo, Customize opens the Panels tab | — | — | ✅ | | |
| Hide empty dashboard panels — list panels with nothing to show are left off, with an "N empty panels hidden" link on phones (device-local; on by default on phones, off on tablets / desktop) | — | — | ✅ | | |
| Dashboard prefs synced server-side (cross-device) | ✅ | ✅ | ✅ | ✅ | v2: the cards, the chart grouping, the legend and the panel arrangement, under its own `flutter_dashboard` key in `company_user.settings` (not shared with React's `react_settings`, which v2 never writes); the date range stays per device. v1 keeps its cards in `company_user.settings` in another format, which v2 leaves alone (`docs/dashboard-panels.md`) |
| Task calendar panel — month grid, days colour-coded by hours booked | — | — | ✅ | | |
| Invoices and Quotes panels — a half-width card each, status tabs with live counts, most recent first | ❌ | ❌ | ✅ | | app#155 |
| A list panel spanning a two-column row flows its rows into two columns | — | — | ✅ | | |
| Dashboard panel order — a new panel lands at its declared slot, not last | — | — | ✅ | | |
| Dashboard — Expected Payments panel: what unpaid invoices should bring in over 90 days, week by week, by how long each client usually takes to pay (server 5.13.10+) | ❌ | ❌ | ✅ | | |
| Quick-create `+` — a floating button (phone layout) opens a sheet of everything the user may create, gated by module and `create_*` permission; replaces the app-bar New Invoice icon and the New Client / Enter Expense tiles (app#164). The wide layout shows the same creates as buttons in its fixed top bar | ✅ | ❌ | ✅ | | |
| Panel → filtered list deep-links (View All / KPI cards carry matching filters) | — | — | ✅ | ✅ | |
| "View All (N)" carries the server's count; upcoming invoices and quotes are listed soonest-first | — | — | ✅ | | |
| Date range, currency and Include Drafts shown in the page above the figures they change (no settings cog) | — | — | ✅ | | |
| Freshness label (last data update) | ❌ | ✅ | ✅ | ✅ | |
| Responsive single-column mobile layout | — | ✅ | ✅ | ✅ | |

---

## Clients

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Client — list | ✅ | ✅ | ✅ | ✅ | ✅ |
| Client — detail | ✅ | ✅ | ✅ | ✅ | ✅ |
| Client — redesigned record screen: quick-action tiles (New Invoice / Enter Payment / Email / Call / Statement / Portal, by what applies), standing card whose figures open their tab and that ends level with the tiles beside it, contacts / details / address as equal cards on a wide window, tab strip pinned while the list scrolls | — | — | ✅ | | |
| Client — past-due amount and invoice count under the balance (shown only when provable from a complete fetch; an overdue deposit counts as the deposit, not the invoice), opening exactly those invoices | — | — | ✅ | | Derived client-side; exact once the server has a per-client summary (BACKEND.md § A per-client summary endpoint) |
| Client — how long they usually take to pay, and how often late, under the balance | ❌ | ❌ | ✅ | | |
| Client — how many related records a client has, per entity (v2: server totals as badges on the record's tabs, no badge when unknown; v1: "N Active • M Archived" on the client overview, from its fully-loaded local store) | ❌ | ✅ | ✅ | | |
| Client — email a contact (`mailto:`, picker when several) and open an address in maps from the record | ❌ | ✅ | ✅ | | |
| Client — view shows every field edit can set (payment terms, group, assigned user, industry, size, task rate, valid VAT, reminders, quote valid-until, portal last login, contact custom fields) | 🟡 | 🟡 | ✅ | | React shows payment terms, group, task rate and contact custom fields; v1 shows group, assigned user, task rate and custom fields |
| Client — refresh the record (pull-to-refresh, `R`), quiet re-check on open | — | ✅ | ✅ | | |
| Client — deleted record is read-only behind one banner with Restore (for a user who may edit); archived says when; an offline open says "No internet connection" + Retry rather than "not found" | — | — | ✅ | | The unreachable / Retry state applies to every detail screen |
| Client — `[` / `]` step through the record's tabs (by character too, for layouts that type a bracket with AltGr / Option); all-tabs list when the strip overflows | — | — | ✅ | | Tab keys apply to every detail screen |
| Client — edit | ✅ | ✅ | ✅ | ✅ | ✅ |
| Client — create | ✅ | ✅ | ✅ | ✅ | ✅ |
| Client — clone | ✅ | ❌ | ✅ | ✅ | |
| Client — merge two clients | ✅ | ❌ | ✅ | ✅ | |
| Client — statement PDF | ✅ | ✅ | ✅ | ✅ | |
| Client — run template (one client or a list selection; the PDF opens in the app or is emailed to you; a `##statement##` template renders statements) | ✅ | ✅ | ✅ | | docs/running-a-template.md |
| Client — comments / internal notes | ✅ | ✅ | ✅ | ✅ | |
| Client — private notes as a highlighted callout (lock, the chosen tone, amber by default) under the standing card, above the fold; the Notes card keeps the public notes | 🟡 | ✅ | ✅ | | React: a plain Private Notes card on the client page; docs/detail-screen-layout.md |
| Client — documents / attachments | ✅ | ✅ | ✅ | ✅ | |
| Client — activity / audit feed | ✅ | ✅ | ✅ | ✅ | |
| Client — ledger tab (running balance, filter chips, tap-through) | ❌ | ✅ | ✅ | ✅ | React has no client ledger tab (only the vendor has a Ledger); checked 2026-12-15 |
| Client — email history | ✅ | ✅ | ✅ | | |
| Client — contact unsubscribed/bounce indicator | ✅ | ❌ | ✅ | | |
| Client — email bounce reactivate | ✅ | ❌ | ✅ | | |
| Client — custom fields | ✅ | ✅ | ✅ | ✅ | |
| Custom fields — a web address (`https://…`, `www.…`) opens on a tap, on every record and its contacts | ❌ | ❌ | ✅ | | invoiceninja discussions 13441, 13275 |
| Client — group assignment | ✅ | ✅ | ✅ | ✅ | |
| Client — multiple contacts | ✅ | ✅ | ✅ | ✅ | |
| Client — import contact from device address book (iOS + Android) | ❌ | ✅ | ✅ | | |
| Client — scan a business card into New Client on iPhone, iPad and Android (read on the device; a review of every value with Use as, blank fields only unless a row is ticked to replace; From card markers and Undo; Scan Business Card in the phone create sheet); not on desktop, web or F-Droid | — | — | ✅ | | `docs/business-card-ocr.md` |
| Client contacts — sync out to the device address book (caller ID) | ❌ | ❌ | ✅ | | |
| Client — call from the list row on a phone: one tap for a single number, a contact picker when there are several | ❌ | ❌ | ✅ | | |
| Log a phone call against a record — direction, time, contact (pre-filled from the record's client or vendor contacts, including those with no stored number), duration and a summary, written into the activity feed | ❌ | ❌ | ✅ | | |
| Offer to log a call on return from the dialer (dismissible toast, device-local preference) | ❌ | ❌ | ✅ | | |
| Phone numbers — tap to call, plus a Send SMS action on contact rows | ❌ | 🟡 | ✅ | | |
| Client/Vendor — contact CC-only | ✅ | ✅ | ✅ | — | — |
| Client — multiple shipping / billing locations | ✅ | ✅ | ✅ | ✅ | |
| Invoice / quote / credit / recurring invoice — choose one of the client's locations | ✅ | ✅ | ✅ | | app#227 |
| Invoice / quote / credit / recurring invoice — project picked beside the client (only that client's; picking it first brings the client; New Project inline) | 🟡 | 🟡 | ✅ | | app#270. React and v1 have it in Settings |
| Client — shipping address on the record (billing + shipping, Copy Billing) | ✅ | ✅ | ✅ | ✅ | |
| Client — settings editor (currency / language / classification / size / industry / tax flags) | ✅ | ✅ | ✅ | ✅ | |
| Client — saved payment methods (gateway tokens) card | ✅ | ✅ | ✅ | ✅ | |
| Client — payment terms override | ✅ | ✅ | ✅ | ✅ | |
| Client — currency override (cascade) | ✅ | ✅ | ✅ | ✅ | |
| Client — portal-access toggle / portal password | ✅ | ✅ | ✅ | ✅ | |
| Client — open client portal (primary contact, signed one-time login via `temporary_url`; React still opens `key_login`, which a server with the portal change sends to sign-in) | 🟡 | ✅ | ✅ | | |
| Client — archive | ✅ | ✅ | ✅ | ✅ | |
| Client — restore | ✅ | ✅ | ✅ | ✅ | |
| Client — delete | ✅ | ✅ | ✅ | ✅ | |
| Client — purge (hard delete, admin only) | ✅ | ✅ | ✅ | ✅ | |
| Client — bulk archive / restore / delete | ✅ | ✅ | ✅ | ✅ | |
| Client — bulk update (mass-edit fields) | ✅ | ✅ | ✅ |  | |
| Client — bulk assign group (a group is required — the single-client dialog keeps "(none)") | ✅ | ✅ | ✅ | | docs/bulk-actions.md |
| Client — Check VAT (VIES lookup of the saved VAT number; EU clients; sets Valid VAT number) | ✅ | ❌ | ✅ | | Hosted, or self-hosted ≥ 5.13.45; React since release 23.11.2026.1 (`VatValidation.tsx`) |
| Client — Check PEPPOL delivery (can an e-invoice reach this client; hosted, PEPPOL company) | ✅ | ❌ | ✅ | | React since release 23.11.2026.1 |
| Client — import (CSV / JSON) | ✅ | 🟡 | ✅ | ✅ | |
| Client — cross-entity "New invoice / recurring / quote / credit / payment / task / expense" | ✅ | ✅ | ✅ | ✅ | |
| Client — view client invoices / quotes / payments / credits / recurring / projects / tasks / expenses | ✅ | ✅ | ✅ | ✅ | |
| Client — tags (attach via picker, list `tag_ids` filter + column, detail chips) | ✅ | — | ✅ | | |
| Client — list columns for country, currency, language, group and classification (each a name resolved on the device; currency and language the client's own) | 🟡 | ✅ | ✅ | | invoiceninja/app#254. React has no Classification column, and its Language falls back to the company's |
| Client — create inline from the billing-doc Client picker, auto-selected on the document (invoice / quote / credit / recurring) | ✅ | ✅ | ✅ | | |
| Client — create inline from the task / project Client picker, auto-selected | ✅ | ✅ | ✅ | | |

---

## Invoices

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Invoice — list | ✅ | ✅ | ✅ | ✅ | 🟡 |
| Invoice — detail | ✅ | ✅ | ✅ | ✅ | ✅ |
| Invoice — edit (line items, dates, totals) | ✅ | ✅ | ✅ | ✅ | |
| Line item — free-text row on phone (not only picked Products / Tasks / Expenses) | ✅ | ✅ | ✅ | ✅ | |
| Line item — text-only row on phone (`Add Text`: description with no product / cost / quantity, full-screen spell-checked editor; the card shows the text, not `$0.00 × 0`) | — | — | ✅ | | |
| Line items — find on the record screen (⌘F / Ctrl+F, or the Find button on a long document): searches item, description, custom values and figures, highlights every hit, steps between them; invoice / quote / credit / recurring invoice / purchase order | ✅ | — | ✅ | | Browser Ctrl+F in React; a Flutter web page has no text for the browser to find (docs/find-in-line-items.md) |
| Line items — find on the edit screen (⌘F / Ctrl+F with no click first, from any field): switches to the Items tab on a phone, tints every matching line and outlines the current one, counts matching lines ("2 of 4"), steps between them (following a hit onto the Products / Tasks / Expenses tab it is on); desktop table and phone cards; invoice / quote / credit / recurring invoice / purchase order | ✅ | — | ✅ | | Beta feedback: Ctrl+F in the editor did nothing. Rows are tinted, not characters marked, because each line is a row of editable fields (docs/find-in-line-items.md) |
| Line item — tap a line on the record screen (invoice / quote / credit / purchase order / recurring invoice Overview) to open the edit screen with that line's editor up; inert for a deleted record or one the user may not edit, and a locked invoice gets its dialog | — | ✅ | ✅ | | |
| Billing-doc edit — Products / Tasks line-item tabs: an invoice, quote or recurring invoice always offers Tasks (React parity, app#231); new Tasks rows are hourly (`type_id` 2, the PDF task table) with Service / Rate / Hours columns, and Hours takes `1:30` / `90m` | ✅ | ✅ | ✅ | | |
| Line item — optional quote lines (`is_optional`): an Optional toggle in the row menu (wide) or the line editor (phone), the line marked and left out of the quote's subtotal, taxes and total; kept only when cloning to a quote. Offered only once the server is seen to model the field (its saved lines carry `is_optional: false`), so it turns itself on when the server ships it | ❌ | ❌ | ✅ | | Lines: server 5.14.1 models `is_optional` and leaves them out of totals; React does not offer it yet (2026-12). The product's Optional switch needs server 5.14.2 |
| Line item — Past Prices: what this client was charged for the product before, from the row menu or beside the price; tap one to use it | ❌ | ❌ | ✅ | | invoiceninja#11016 |
| Document totals — the profit and its share of the price, where product costs are used (edit screen only, never printed) | ❌ | ❌ | ✅ | | invoiceninja#2002 |
| Product — Optional (`is_optional`): a switch on the product form (and a list column and detail row); picked onto a quote, the product is an optional line. Shown from server 5.14.2 (not exempt on hosted yet), and only when quotes are on | — | ❌ | ✅ | | Server field announced 2026-12-04, not pushed yet |
| Line item — fields the app does not model (`unit_code`, `income_account_id`, `tags`, `date`, `sort_id`, anything new) carried through an edit untouched; the server replaces `line_items` whole, so a save used to wipe them | ✅ | ❌ | ✅ | | |
| Line items — dragging a line to the top or bottom of the screen scrolls the editor (desktop table and phone cards; also payment link steps and the settings field lists) | ✅ | ✅ | ✅ | | Beta feedback: a long list had to be reordered a screen at a time (docs/reordering-long-lists.md) |
| Line item — tax columns follow `enabled_item_tax_rates` instead of always showing one | ✅ | ✅ | ✅ | ✅ | |
| Line item tax category (Calculate Taxes on): a line's tax slot is a Tax Category picker, not rates, unless the line is Override Tax, which keeps its rate pickers and a switch back; wide table and phone editor, client documents only (a purchase order is never calculated); a blank category shows, and new lines, picked products, tasks and expenses get, the one the server assigns (`CleanLineItems`: Services on an hourly line, else Physical Goods); a hint under the items says category lines are calculated on save | ✅ | ✅ | ✅ | | The server replaces every non-Override line's `tax_name`/`tax_rate` on save (`InvoiceItemSum::calcTaxesAutomatically`), so rates typed there were silently discarded. Like React, the picker follows the switch alone, even where the server skips the calculation (a free hosted account, a paid or cancelled invoice, an unsupported region); Override reaches rates there |
| Line item — spell check underlines the item name and description (iOS / Android; macOS also flags grammar; Windows), right-click suggestions on the desktop, Device Settings switch | ✅ | ❌ | ✅ | | |
| Line item — custom fields (`product1..4`, `task1..4` on hourly lines): typed columns in the wide table (scrolls sideways when narrow), typed fields in the phone editor, values on the phone card and the detail view; expense lines carry the expense's custom values | 🟡 | ✅ | ✅ | | |
| Line item — the wide table draws the company's Invoice Design columns (Product Columns; Quote Product Columns on an unsynced quote; Task Columns on the Tasks tab), in their order, with Item / Unit Cost / Quantity, the enabled taxes, Discount and every defined custom field forced in; a hidden column's values are kept and saved; Edit Columns in the table header is a menu: a checkbox per custom field hides it on this device (per company and product / task table), and for an admin the Invoice Design tab | ✅ | ✅ | ✅ | | invoiceninja/app#216: it drew every field, too narrow with many custom fields and taxes. Ported from React's `useProductColumns` / `useTaskColumns`; the phone cards and the line editor still show every field. The custom-field toggles go past React, which can't hide them; a device preference rather than the PDF list, because the server seeds that list for every company (docs/line-item-columns.md) |
| Line item: lines typed by hand with no tax are offered the default tax rate ("2 lines have no tax", Add VAT 20%), one tap, on all five documents; exempt clients, tax-free categories and untouched saved lines left alone | ❌ | ❌ | ✅ | | invoiceninja#13241, #10123; docs/default-line-tax-offer.md |
| Billing-doc edit — items-section FAB → tabbed multi-select picker (Products / Tasks / Expenses; tasks client-scoped to uninvoiced, expenses to billable and uninvoiced (`client_status=pending`, never non-billable overhead), the filter in the query so an older unbilled row is not lost behind 250 newer billed ones; exclude already-attached; Select All per tab; projectId carry-over) — Tasks / Expenses on invoice / quote / credit / recurring, products only on a PO | 🟡 | 🟡 | ✅ | ✅ | React and v1 offer logged tasks and expenses on the invoice only |
| Billing-doc edit — Add Items sorted by item, price or a product custom field (an article number), remembered | ❌ | ❌ | ✅ | | Beta feedback |
| Billing-doc edit — the product pickers (Add Items, the line item table) also find a product by the name of its tag | ❌ | ❌ | ✅ | | invoiceninja discussion 13369 |
| Billing-doc edit — Add Items has a row of product tags to tap, narrowing the products with the search | ❌ | ❌ | ✅ | | user feedback |
| Editors — "Unsaved" and "Saved · 18:56" at the title, under it in a side pane and on a phone | ❌ | ❌ | ✅ | | invoiceninja/app#272; docs/after-saving.md |
| Billing-doc edit — create a product from the items picker (`Create "<text>"`, prefilled dialog) | ✅ | — | ✅ | | |
| Billing-doc edit — scan a product's barcode with the phone's camera in Add Items (the code searched like typed text; the one product whose key or custom field is the code ticked; iOS 16+ and store Android builds) | ❌ | ❌ | ✅ | | invoiceninja#2579, docs/barcode-scanning.md |
| Billing-doc edit — default items tab (Products / Tasks) as a device preference | ✅ | — | ✅ | | |
| Billing-doc edit — picker Tasks tab grouped by project with per-project select-all | ❌ | ❌ | ✅ | | |
| Billing-doc detail — call the client/vendor from the header: one tap for a single number, a contact picker when there are several — invoice / quote / credit / recurring / PO | ❌ | ❌ | ✅ | | |
| Billing-doc detail — the document's private notes as a highlighted callout (lock, the chosen tone, amber by default) under the standing card, above the fold, instead of a card at the foot of the profile — invoice / quote / credit / recurring / PO | ❌ | ✅ | ✅ | | v1: `IconMessage` at the head of the overview; docs/detail-screen-layout.md |
| Billing-doc detail — who viewed it and when: a `Viewed <date>` line in the header on every status, and a `Viewed` pill that opens the Activity tab and flashes the entry — invoice / quote / credit / PO | ❌ | ❌ | ✅ | | |
| Billing-doc edit — document-level tax rates (1–3) + custom surcharges (1–4) + inclusive-taxes toggle (Settings tab), gated on company `enabled_tax_rates` / surcharge custom-fields — invoice / quote / credit / recurring / PO | ✅ | ✅ | ✅ | | |
| Billing-doc edit — a new document takes the Default Tax Rates (client → group → company), re-applied when the client (a PO's vendor) changes and cleared for a tax-exempt one; with line-item taxes only, a picked product's blank tax slots take the company default — invoice / quote / credit / recurring / PO | ✅ | 🟡 | ✅ | | v1 has no line-item default and doesn't clear for an exempt vendor. A clone (Clone, Clone to …, Rectify) keeps its source's rates; a draft built from a product / task / expense / project takes the defaults (invoiceninja/app#178) |
| Billing-doc edit — a new document shows the defaults the server fills in for a blank field: terms and footer muted in their fields, payment terms (`Net 30` / Due on Receipt) or quote validity under the due date — invoice / quote / credit / recurring / PO | 🟡 | ✅ | ✅ | | React shows only a payment-terms tooltip |
| Billing-doc edit — the client's (a PO's vendor's) private and public notes, read-only under the picker, on a new and a saved document; the private notes as a highlighted account alert (lock, the chosen tone, clamped with More, copyable) — invoice / quote / credit / recurring / PO | ❌ | ✅ | ✅ | | v1's phone layout showed them only on a new document (invoiceninja/app#201); docs/detail-screen-layout.md |
| Billing-doc detail — Maximize in the side PDF pane's toolbar opens the document (or the version it shows) full size | — | — | ✅ | | |
| Invoice — create | ✅ | ✅ | ✅ | ✅ | |
| Edit/create screen action bar (Save & mark sent/paid/cancel/auto-bill via save query-param; email/clone/etc. after-save) — all entities | ✅ | ✅ | ✅ | | |
| Invoice — clone to new invoice | ✅ | ✅ | ✅ | ✅ | |
| Invoice — clone to quote | ✅ | ✅ | ✅ | ✅ | |
| Invoice — clone to credit | ✅ | ❌ | ✅ | ✅ | |
| Invoice — clone to credit fills the PEPPOL credit note's billing reference | ✅ | — | ✅ | | |
| Invoice — clone to recurring invoice | ✅ | ✅ | ✅ | ✅ | |
| Invoice — clone to purchase order | ✅ | ❌ | ✅ | ✅ | |
| Invoice — mark sent | ✅ | ✅ | ✅ | ✅ | |
| Invoice — mark paid | ✅ | ✅ | ✅ | ✅ | |
| Invoice — mark partial payment | ✅ | ✅ | ✅ | ✅ | |
| Invoice / quote / credit — deposit as a share of the total (`25%`, or the field's % menu) | ❌ | ❌ | ✅ | | invoiceninja#5315; worked out once, then an amount |
| Invoice — refund / credit application | ✅ | ✅ | ✅ | ✅ | |
| Invoice — cancel | ✅ | ✅ | ✅ | ✅ | |
| Invoice — bulk cancel from the list (sent / partial only, never paid or unsaved) | ✅ | ✅ | ✅ | | docs/bulk-actions.md |
| Invoice — bulk Enter Payment beside Mark Paid: one payment for the selection's client, each invoice applied at what it owes (invoices of two clients are refused) | ✅ | ✅ | ✅ | | Beta feedback; docs/bulk-actions.md |
| Invoice — rectify (reversal / correction) | ✅ | ❌ | ✅ | ✅ | |
| Invoice — email to client | ✅ | ✅ | ✅ | ✅ | |
| Send Email — saved messages: keep a subject and body under a name and pick it on a later send (synced, the user's own) | ❌ | ❌ | ✅ | | invoiceninja#1938, #7539; hosted Free can't change an email's text, so it isn't offered there |
| Invoice / quote — Send Email on a draft dated before today offers today's date (due dates keep their distance) | ❌ | ❌ | ✅ | | invoiceninja#11675; not on a locked invoice |
| Invoice — schedule email (delayed send) | ✅ | ❌ | ✅ | ✅ | |
| Invoice — change template / design | ✅ | ✅ | ✅ | ✅ | |
| Invoice — run template (one invoice or a list selection; the PDF opens in the app or is emailed to you) | ✅ | ✅ | ✅ | | docs/running-a-template.md |
| Invoice — auto-bill with gateway | ✅ | ✅ | ✅ | ✅ | |
| Invoice — view / download PDF | ✅ | ✅ | ✅ | ✅ | |
| Billing documents — a download takes the server's file name (the one its email and portal carry) | ✅ | ❌ | ✅ | | |
| Invoice — PDF version history (older versions) | ✅ | ✅ | ✅ | | |
| Invoice — print | ✅ | ✅ | ✅ | ✅ | |
| Invoice — audit trail / history | ✅ | ✅ | ✅ | ✅ | |
| Invoice — email history | ✅ | ✅ | ✅ | | |
| Invoice — email bounce indicator + reactivate | ✅ | ✅ | ✅ | | |
| Invoice — list bounce status badge | 🟡 | ✅ | ✅ | | |
| Invoice / credit — list PEPPOL sent / failed icon (`backup.guid`), hideable | ✅ | ❌ | ✅ | | React on its develop branch (ui#3410), unreleased. v2: beside the status pill in the table and the phone row; hidden from Device Settings → Appearance → Lists & dashboard (PEPPOL companies only). Not a link — a row already has one destination |
| Invoice / quote / recurring — list footer totals, incl. Net Amount | ✅ | ❌ | ✅ | | v2 totals the *selected* rows (Amount, Net Amount, and Balance on invoices and credits) in a bar under the list, one line per currency — on credit and purchase-order lists too (a PO in its vendor's currency) — the lists load as you scroll, so there is no page to total. React totals the page and adds currencies together |
| Invoice — guided step-by-step editor (Who → Items → Payment → Notes → Send) | ✅ | ❌ | ❌ | | React release 23.11.2026.1 (on main): its default for users created since 2026-08-09; others turn it on in User Details › Preferences › Show Advanced Invoice Editor |
| Invoice — activities | ✅ | ✅ | ✅ | ✅ | |
| Invoice — payment schedule view | ✅ | ✅ | ✅ | ✅ | |
| Invoice — unapplied payments view | ✅ | ✅ | ✅ | ✅ | |
| Invoice — documents / attachments | ✅ | ✅ | ✅ | ✅ | |
| Lists — a paperclip on a record that has documents (invoices and every other list with documents, the task board's cards), without turning on a column | ❌ | ✅ | ✅ | | |
| Invoice — e-invoice (UBL / Factur-X) | ✅ | ❌ | ✅ | ✅ | |
| Invoice — download e-invoice (the XML, from the record and the list row; e-invoicing on) | ✅ | ❌ | ✅ | | Needs an invitation key, so not on a record that never synced |
| Invoice / credit — validate e-invoice (reads the server's 422 report; credits too) | ✅ | — | ✅ | | |
| Invoice / credit — date of service or service period on the Details card for every company (one From / Until pair; React has it on the E-Invoice tab only) | 🟡 | ❌ | ✅ | | invoiceninja/app#224, `docs/date-of-service.md` |
| Invoice — Peppol delivery | ✅ | ❌ | ✅ | ✅ | |
| Invoice — Verifactu (Spain) compliance | ✅ | ❌ | ✅ | ✅ | |
| Invoice — archive / restore / delete | ✅ | ✅ | ✅ | ✅ | |
| Invoice — bulk actions | ✅ | ✅ | ✅ | ✅ | |
| Invoice — import (CSV) | ✅ | 🟡 | ✅ | ✅ | |
| Invoice — custom fields | ✅ | ✅ | ✅ | ✅ | |
| Invoice — tags (attach via picker, list `tag_ids` filter + column, detail chips) | ✅ | — | ✅ | | |
| Invoice — Last Sent Date list column (sortable) | ✅ | ✅ | ✅ | | |
| Invoice — Is Viewed list column (the date a contact opened it, or No, also once paid) | ✅ | ✅ | ✅ | | `is_viewed`, the id React and v1 store, so a saved layout carries over. As React: the date, from the last viewed invitation in server order (`resourceViewedAt`), in the company date format |

---

## Quotes

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Quote — list | ✅ | ✅ | ✅ | ✅ | 🟡 |
| Quote — detail | ✅ | ✅ | ✅ | ✅ | ✅ |
| Quote — edit | ✅ | ✅ | ✅ | ✅ | |
| Quote — create | ✅ | ✅ | ✅ | ✅ | |
| Quote — clone to quote | ✅ | ✅ | ✅ | ✅ | |
| Quote — clone to invoice | ✅ | ✅ | ✅ | ✅ | |
| Quote — convert / approve to invoice | ✅ | ✅ | ✅ | ✅ | |
| Quote — mark sent | ✅ | ✅ | ✅ | ✅ | |
| Quote — cancel (Sent only, irreversible; hosted, or a self-hosted server ≥ 5.13.44 — 5.13.43 rejects it) | ✅ | — | ✅ | | |
| Quote — bulk cancel from the list (skips non-Sent / expired; hosted, or self-hosted ≥ 5.13.44) | ✅ | — | ✅ | | |
| Quote — bulk convert to project (skips quotes already on a project; projects module on) | ✅ | ✅ | ✅ | | docs/bulk-actions.md |
| Quote — email to client | ✅ | ✅ | ✅ | ✅ | |
| Quote — past its valid-until date: Mark Sent / Email not offered, and a past date can't be saved | ❌ | — | ✅ | | The server rejects all three (5.13.44); React offers them and shows the error |
| Quote — schedule email | ✅ | ❌ | ✅ | ✅ | |
| Quote — change template / design | ✅ | ✅ | ✅ | ✅ | |
| Quote — run template (one quote or a list selection; the PDF opens in the app or is emailed to you) | ✅ | ✅ | ✅ | | docs/running-a-template.md |
| Quote — view / download PDF | ✅ | ✅ | ✅ | ✅ | |
| Quote — download e-quote (the XML, from the record and the list row) | ✅ | ❌ | ✅ | | |
| Quote — PDF version history (older versions) | ✅ | ✅ | ✅ | | |
| Quote — activities | ✅ | ✅ | ✅ | ✅ | |
| Quote — email history | ✅ | ✅ | ✅ | | |
| Quote — email bounce indicator + reactivate | ✅ | ✅ | ✅ | | |
| Quote — list bounce status badge | 🟡 | ✅ | ✅ | | |
| Quote — `Rejected` status tab + sidebar counter | ❌ | ❌ | ✅ | | Local-only until the server adds `client_status=rejected` (BACKEND.md § F1) |
| Quote — documents / attachments | ✅ | ✅ | ✅ | ✅ | |
| Quote — archive / restore / delete | ✅ | ✅ | ✅ | ✅ | |
| Quote — bulk actions | ✅ | ✅ | ✅ | ✅ | |
| Quote — import (CSV) | ✅ | 🟡 | ✅ | ✅ | |
| Quote — custom fields | ✅ | ✅ | ✅ | ✅ | |
| Quote — list columns for private notes + vendor | ✅ | ✅ | ✅ | | |
| Quote — Last Sent Date list column (sortable) | ✅ | ✅ | ✅ | | |
| Quote — Is Viewed list column (the date a contact opened it, or No, also once approved) | ✅ | ✅ | ✅ | | `is_viewed`, the id React and v1 store, so a saved layout carries over. As React: the date, from the last viewed invitation in server order (`resourceViewedAt`), in the company date format |
| Quote — tags (attach via picker, list `tag_ids` filter + column, detail chips) | ✅ | — | ✅ | | |

---

## Credits

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Credit — list | ✅ | ✅ | ✅ | ✅ | 🟡 |
| Credit — detail | ✅ | ✅ | ✅ | ✅ | 🟡 |
| Credit — edit | ✅ | ✅ | ✅ | ✅ | |
| Credit — create | ✅ | ✅ | ✅ | ✅ | |
| Credit — clone to credit | ✅ | ✅ | ✅ | ✅ | |
| Credit — clone to invoice | ✅ | ❌ | ✅ | ✅ | |
| Credit — apply to invoice | ✅ | ✅ | ✅ | ✅ | |
| Credit — mark paid (negative credits) | ✅ | ✅ | ✅ | ✅ | |
| Credit — partial deposit / partial due date | ✅ | ✅ | ✅ | ✅ | |
| Credit — email to client | ✅ | ✅ | ✅ | ✅ | |
| Credit — email history | ✅ | ✅ | ✅ | | |
| Credit — email bounce indicator + reactivate | ✅ | ✅ | ✅ | | |
| Credit — list bounce status badge | 🟡 | ✅ | ✅ | | |
| Credit — change template / design | ✅ | ✅ | ✅ | ✅ | |
| Credit — run template (one credit or a list selection; the PDF opens in the app or is emailed to you) | ✅ | ✅ | ✅ | | docs/running-a-template.md |
| Credit — view / download PDF | ✅ | ✅ | ✅ | ✅ | |
| Credit — PDF version history (older versions) | ✅ | ✅ | ✅ | | |
| Credit — activities | ✅ | ✅ | ✅ | ✅ | |
| Credit — e-invoice / Peppol | ✅ | ❌ | ✅ | ✅ | |
| Credit — download e-credit (the XML, from the record and the list row) | ✅ | ❌ | ✅ | | |
| Credit — documents / attachments | ✅ | ✅ | ✅ | ✅ | |
| Credit — archive / restore / delete | ✅ | ✅ | ✅ | ✅ | |
| Credit — bulk actions | ✅ | ✅ | ✅ | ✅ | |
| Credit — bulk mark paid (negative credits only) | ❌ | ✅ | ✅ | | docs/bulk-actions.md |
| Credit — custom fields | ✅ | ✅ | ✅ | ✅ | |
| Credit — list columns for public / private notes, project, vendor, assigned user | ✅ | ✅ | ✅ | | |
| Credit — Is Viewed list column (the date a contact opened it, or No) | ✅ | ✅ | ✅ | | `is_viewed`, the id React and v1 store, so a saved layout carries over. As React: the date, from the last viewed invitation in server order (`resourceViewedAt`), in the company date format |
| Credit — tags (attach via picker, list `tag_ids` filter + column, detail chips) | ✅ | — | ✅ | | |

---

## Recurring invoices

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Recurring invoice — list | ✅ | ✅ | ✅ | ✅ | 🟡 |
| Recurring invoice — detail | ✅ | ✅ | ✅ | ✅ | 🟡 |
| Recurring invoice — edit | ✅ | ✅ | ✅ | ✅ | |
| Recurring invoice — create | ✅ | ✅ | ✅ | ✅ | |
| Recurring invoice — clone | ✅ | ✅ | ✅ | ✅ | |
| Recurring invoice — start / activate | ✅ | ✅ | ✅ | ✅ | |
| Recurring invoice — stop / pause | ✅ | ✅ | ✅ | ✅ | |
| Recurring invoice — send now | ✅ | ✅ | ✅ | ✅ | |
| Recurring invoice — bulk update prices / increase prices | ✅ | ✅ | ✅ | ✅ | |
| Recurring invoice — bulk update (mass-edit taxes, custom fields, notes, terms, footer, remaining cycles, auto bill) | ✅ | ❌ | ✅ | | Fields are the server's own whitelist (`statics.bulk_updates`); Auto Bill also sets `auto_bill_enabled`, as the edit form does |
| Recurring invoice — filter by status | ✅ | ✅ | ✅ | ✅ | |
| Recurring invoice — change template / design | ✅ | ✅ | ✅ | ✅ | |
| Recurring invoice — view next-occurrence schedule | ✅ | ✅ | ✅ | ✅ | |
| Recurring invoice — view / download PDF | ✅ | ✅ | ✅ | ✅ | |
| Recurring invoice — PDF version history (older versions) | ✅ | ❌ | ✅ | | |
| Recurring invoice — activities | ✅ | ✅ | ✅ | ✅ | |
| Recurring invoice — email history | ✅ | ✅ | ✅ | | |
| Recurring invoice — email bounce indicator + reactivate | ✅ | ✅ | ✅ | | |
| Recurring invoice — documents / attachments | ✅ | ✅ | ✅ | ✅ | |
| Recurring invoice — e-invoice | ✅ | ❌ | ✅ | ✅ | |
| Recurring invoice — archive / restore / delete | ✅ | ✅ | ✅ | ✅ | |
| Recurring invoice — bulk actions | ✅ | ✅ | ✅ | ✅ | |
| Recurring invoice — import | ✅ | 🟡 | ✅ | ✅ | |
| Recurring invoice — custom fields | ✅ | ✅ | ✅ | ✅ | |
| Recurring invoice — list columns for public / private notes, project, vendor, assigned user | ✅ | ✅ | ✅ | | |
| Recurring invoice — tags (attach via picker, list `tag_ids` filter + column, detail chips) | ✅ | — | ✅ | | |

---

## Payments

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Payment — list | ✅ | ✅ | ✅ | ✅ | 🟡 |
| Payment — detail | ✅ | ✅ | ✅ | ✅ | ✅ |
| Payment — edit | ✅ | ✅ | ✅ | ✅ | |
| Payment — the invoices and credits it paid, each a link to its record: on the record's Details card (up to three by name with the amount, past that a count; the Invoices tab lists them all) and on a saved payment's editor (number, the invoice's date, amount) | ✅ | ✅ | ✅ | | Beta feedback 2026-12-05: on a desktop Save keeps the editor open, so the record's tab was out of sight. React shows them on its payment edit page (`PaymentOverviewInvoice`) |
| Payment — record manual payment | ✅ | ✅ | ✅ | ✅ | |
| Payment — fee on a new payment (an amount, `2.9%` or `2.9%+0.30`), also saved as a paid expense | ❌ | ❌ | ✅ | | invoiceninja#7788; needs the Expenses module and `create_expense` |
| Payment — apply to specific invoice | ✅ | ✅ | ✅ | ✅ | |
| Payment — new payment starts from an invoice (fills the client, currency and full balance) | ✅ | ❌ | ✅ | | v2: an Invoice picker under Client ("or"), unpaid invoices newest first, narrowed to the chosen client; it gives way to the allocations section once two invoices are allocated |
| Payment — select several invoices at once: a checklist of the client's open invoices (number, date, open amount, Select All, a filter past six), with the total ticked and, once an amount is typed, what it leaves unapplied — rows stop being offered once it is used up, so no invoice is allocated zero | ✅ | ❌ | ✅ | | React: a ticked table on the create screen; v1 and v2 had only one picker row per invoice |
| Payment — invoice pickers show each invoice's open amount on the right, never cut off, and match it when typed | 🟡 | ✅ | ✅ | | React's label shows the invoice total, not its balance, and searches the number only |
| Payment — currency conversion: the converted amount is editable and sets the rate (6 places); the section opens itself when the company's Convert currency setting is on | ✅ | ✅ | ✅ | | React takes no notice of the setting; v1 rounds the rate to 2 places |
| Payment — apply unapplied funds to the oldest unpaid invoice from the record, naming the invoice and the amount before anything moves | — | — | ✅ | | It applied on one tap before; an allocation cannot be undone from the app |
| Payment — Enter Payment from a payment (record tile, menu, and the editor, where it saves first): the next payment for the same client, with what its invoices still owe allocated (the client alone while the payment is unsynced) | — | — | ✅ | | Beta feedback: several payments in a row, or one invoice paid by cash + card + cheque |
| Payment — refund (partial / full) | ✅ | ✅ | ✅ | ✅ | |
| Payment — email receipt | ✅ | ✅ | ✅ | ✅ | |
| Payment — collect a card in person on an invoice (Stripe Terminal: Tap to Pay on Android and iPhone, Bluetooth readers); the amount charged is always the amount asked for, no surcharge | ❌ | ❌ | 🟡 | | Server invoiceninja#13435 merged 2026-12-11 (`docs/in-person-payments.md`); 🟡 until it is live on hosted |
| Email — no address on file: inline Add email (writes the invited contact), bulk sends skip those documents; recurring Send Now offers Send anyway (the invoice is still created) | ✅ | — | ✅ | | |
| Payment — new payment for a client defaults its Type to that client's last manual payment type (a type set on the client wins; then the group / company default), with a "Last used for this client" hint | ❌ | ❌ | ✅ | | app#191 — `docs/payment-types.md` |
| Payment — Type picker shows every type without typing, under the company's own names, with hidden types left out (still searchable) and a Manage payment types link | 🟡 | ❌ | ✅ | | React's create dropdown shows renamed types; neither hides types |
| Payment — view payment method / gateway used | ✅ | ✅ | ✅ | ✅ | |
| Payment — activities / audit trail | ✅ | ✅ | ✅ | ✅ | |
| Payment — documents / attachments | ✅ | ✅ | ✅ | ✅ | |
| Payment — archive / restore / delete | ✅ | ✅ | ✅ | ✅ | |
| Payment — delete hidden when it is applied to a deleted invoice (the server refuses it) | ✅ | — | ✅ | | |
| Payment — bulk actions | ✅ | ✅ | ✅ | ✅ | |
| Payment — bulk email receipt | ✅ | ✅ | ✅ | | docs/bulk-actions.md |
| Payment — run template (one payment or a list selection; the PDF opens in the app or is emailed to you) | ✅ | ✅ | ✅ | | docs/running-a-template.md |
| Payment — import (CSV) | ✅ | 🟡 | ✅ | ✅ | |
| Payment — custom fields | ✅ | ✅ | ✅ | ✅ | |
| Payment — list column for private notes | ✅ | ✅ | ✅ | | |
| Payment — Invoice Number list column (the invoice the payment is applied to, linked; `+N` for the rest) | ✅ | ✅ | ✅ | | v1's `invoice_number` column id, so a layout saved there carries over |
| Record tabs (a client's Payments, Invoices…) show the columns chosen on that entity's main list, without the column naming the record itself | ❌ | ✅ | ✅ | | v1 had its own Columns button on the tab; v2 keeps one layout per entity, edited on the main list |
| Record tabs (a client's Invoices, Payments…) share that entity list's saved sort, and a row's number opens the record beside the tab like the rest of the row; the list beside a record shows the record's scope without saving it as the list's filter | 🟡 | ✅ | ✅ | | Beta feedback. React keeps a tab's filters and sort per record (`withRecordScopedFilters`) |
| Payment — tags (attach via picker, list `tag_ids` filter + column, detail chips) | ✅ | — | ✅ | | |

---

## Projects

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Project — list | ✅ | ✅ | ✅ | ✅ | 🟡 |
| Project — detail | ✅ | ✅ | ✅ | ✅ | ✅ |
| Project — edit | ✅ | ✅ | ✅ | ✅ | |
| Project — create | ✅ | ✅ | ✅ | ✅ | 🟡 |
| Project — clone | ✅ | ✅ | ✅ | ✅ | |
| Project — create inline from the task, Quick Log Time, expense and recurring-expense Project picker (name, client, task rate), selected at once | ✅ | ✅ | ✅ | | |
| Project — "New task" shortcut (prefills project) | ✅ | ✅ | ✅ | ✅ | |
| Project — view project tasks | ✅ | ✅ | ✅ | ✅ | |
| Project — invoice project (bill all tasks) | ✅ | ✅ | ✅ | ✅ | |
| Project — add project's tasks to an existing invoice (single + bulk) | ❌ | ❌ | ✅ | | |
| Project — run template | ✅ | ✅ | ✅ | ✅ | |
| Project — time summary | ✅ | ✅ | ✅ | ✅ | |
| Project — budget / hours-worked tracking | ✅ | ✅ | ✅ | ✅ | |
| Project — budgeted amount (money budget) | ❌ | ❌ | ✅ | | |
| Project — analytics tab: forecast (finish date, days ahead/behind, velocity), burn-up (hours or money, every line switchable, due-date marker), money (margin, budget vs actual, billing progress), time (hours, health and its inputs, team and task distribution, velocity), expenses (by category, cumulative) | ✅ | ❌ | ✅ | | One scrolling tab (React develop folds its Money / Time / Expenses tabs into one). A figure over nothing reads as a dash, not the server's 0; a user who may not see money gets the forecast and the hours burn-up, from their own time (`docs/project-analytics.md`) |
| Project — estimated vs. logged hours card, and the estimate as a dashed burn-up line | ✅ | ❌ | ✅ | | |
| Project — quick-add a task from the Tasks card (Enter adds, keeps focus; first status, project's client + rate) | ✅ | ❌ | ✅ | | |
| Project — finishing its last open task offers to archive it | ❌ | ❌ | ✅ | | invoiceninja/app#264; docs/tasks-views.md |
| Project — start a timer on a new task from the quick-add (created running, In progress; replaces the Tasks list's New there) | — | — | ✅ | | |
| Project — hours follow the device hours-format preference (decimal / H:MM); Details shows an inherited task rate with its source | — | — | ✅ | | |
| Project — documents / attachments | ✅ | ✅ | ✅ | ✅ | |
| Project — activities | ✅ | ✅ | ✅ | ✅ | |
| Project — comments (add a comment, log a call) | ❌ | ❌ | ✅ | | The server accepts `projects` in `StoreNoteRequest`; React has no note action on a project, and v1's is commented out of `project_model.dart` |
| Project — custom fields | ✅ | ✅ | ✅ | ✅ | |
| Project — list columns for every editable field (public / private notes, custom fields, colour, budgeted amount) | 🟡 | 🟡 | ✅ | | |
| Project — tags (attach via picker, list `tag_ids` filter + column, local sort) | ✅ | — | ✅ | | |
| Project — archive / restore / delete / purge | ✅ | ✅ | ✅ | ✅ | |
| Project — bulk actions | ✅ | ✅ | ✅ | ✅ | |

---

## Tasks

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Task — list | ✅ | ✅ | ✅ | ✅ | 🟡 |
| Task — kanban board view | ✅ | ✅ | ✅ | ✅ | |
| Task — Start / Resume inside the rounded-up tail of the entry just stopped continues that entry instead of refusing an overlap (round-up interval from client → group → company; never a booking or a typed block), with Undo | — | — | ✅ | | invoiceninja/app#220 |
| Task — daily view | ✅ | ❌ | ✅ |  | |
| Task — weekly view | ✅ | ❌ | ✅ |  | |
| Task — Log time from the daily / weekly view: a quick-log dialog that adds a duration to an existing task or a new one, without leaving the view | 🟡 | ❌ | ✅ |  | React's `QuickLogTimeModal` only creates a new task |
| Task — weekly view shows hours as decimal or HH:MM (toggle) | ✅ | ❌ | ✅ | | React on its develop branch (ui#3422), unreleased. v2's switch sits in the grid's Total row and is remembered per account |
| Task — daily Timeline: the day on an hour axis; drag to log, move and resize time (snapped to 15 min, Alt for 1), overlaps with the task's own time refused before saving, keys and screen-reader actions, Undo; offline through the outbox | — | — | ✅ |  | React's daily view is a list |
| Task — choose time entries in the time log, or across tasks on the Day list and timeline, and change them together (Billable, Description, Shift times, Merge, Split, Move to task, Delete), each previewed; Split on the timeline with a split line; Merge tasks and Move time work offline | — | — | ✅ |  | React has no entry-level bulk edit |
| Task — quick entry in plain words ("2h acme homepage", "9-11:30 panel upgrade yesterday") in the timer panel and the command palette, previewed before it logs | — | — | ✅ |  | |
| Task — pinned timers: a task and a description started in one tap from the timer panel (up to 8 per company, kept on the device), pinned from the running timer or a start row, reordered and edited; listed in the macOS menu bar and the Windows / Linux tray, and as Android launcher shortcuts (Start or Stop <pin>, a tinted icon, started with Undo) | — | — | ✅ |  | docs/pinned-timers.md |
| Task — global shortcuts to start or stop the timer and to log time from anywhere on the desktop, rebindable in Device Settings | — | — | 🟡 |  | Mac and Windows register the keys; Linux binds a command (`--toggle-timer`, `--log-time`) in the system's keyboard settings — XGrabKey and the GlobalShortcuts portal deferred (Wayland is the default; the portal's session flow differs between sandboxes) |
| Task — calendar view | ✅ | ❌ | ✅ |  | |
| Task — calendar Week on the timeline lane (Month \| Week, Log time in the header, day totals, due tasks and calendar events above each day); drag a month chip or a weekly cell to another day to move that day's time | — | — | ✅ |  | React's calendar is a month grid |
| Task — calendar places a task on every day one of its time entries touches (hosted, or self-hosted ≥ 5.13.43, fetches the month by `activity_dates`) | ✅ | ❌ | ✅ |  | |
| Task — calendar month window fetched from the server (`date_range` on `calculated_start_date`), shared by the calendar view and the dashboard panel | — | — | ✅ |  | |
| Task — meetings from the device's calendar to log as time (iOS, macOS, Android): a Meetings to log card on the Day list, dashed suggestions on the Day and Week timelines, logged to a task or a new task with the client preselected from the attendees' email domains on the device; hide with Undo, per-calendar choice, Device Settings card, Already logged in the Outbox | — | — | 🟡 |  | Tasks R3b, docs/device-meetings.md. Partial until checked on devices (EventKit, CalendarContract `UID_2445`) and the store privacy labels are updated |
| Task — remembers the chosen view (list / daily / weekly / calendar / kanban) | ❌ | 🟡 | ✅ |  | |
| Task — connect Google/Microsoft calendar + convert event to task (hosted only; the native callback shipped server-side 2026-07-24) | ✅ | ❌ | ✅ |  | |
| Task — detail | ✅ | ✅ | ✅ | ✅ | ✅ |
| Task — edit | ✅ | ✅ | ✅ | ✅ | |
| Task — create | ✅ | ✅ | ✅ | ✅ | 🟡 |
| Task — clone | ✅ | ✅ | ✅ | ✅ | |
| Task — fill in a new task from an earlier one (Copy from a task) | — | — | ✅ | | Request 12307; blank fields only (docs/tasks-views.md) |
| Task — timer start | ✅ | ✅ | ✅ | ✅ | |
| Task — timer stop | ✅ | ✅ | ✅ | ✅ | |
| Task — timer resume from time log | ✅ | ✅ | ✅ | ✅ | |
| Task — a new time entry keeps its end when its duration is set; Duration menu to 12 hours, on the phone's sheet too | ❌ | ❌ | ✅ | | invoiceninja/app#257 |
| Task — timer controls offered only to users who may edit the task (row and kanban toggles, ⋮ menu, bulk, the shell pill's Stop / Stop all) | — | — | ✅ | | |
| Task — time-log entries (edit each row) | ✅ | ✅ | ✅ | ✅ | |
| Task — due date (`tasks.due_date`) | ✅ | ❌ | ✅ |  | Server field added 2026-08-31; React on its develop branch, unreleased |
| Task — `Overdue` status tab + sidebar counter (due date passed, not invoiced; local-only) | ✅ | ❌ | ✅ |  | |
| Task — due-date range filter (`due_date:` → `due_date_range`) | ✅ | ❌ | ✅ |  | |
| Task — estimated duration (`tasks.estimated_duration`) | ✅ | ❌ | ✅ |  | Allocated time, beside worked time on the detail strip; React on its develop branch, unreleased |
| Task — booked time vs. time worked (a future time-log block is a booking, not hours) | ❌ | ❌ | ✅ |  | app#149; billing counts worked time only |
| Task — starting a booked job claims the booking instead of overlapping it | ❌ | ❌ | ✅ |  | The server rejects a running entry beside a future block |
| Task — `Upcoming` status tab + sidebar counter | ❌ | ❌ | ✅ |  | app#149 |
| Task — "Due now" on the shell timer pill | ❌ | ❌ | ✅ |  | app#149 |
| Task — the running timer in the Mac's menu bar: stop, switch, resume or start a task, time totals for the day, week and month beside the same point in the one before, and an offer to stop when the Mac slept; its icon is the logo, animated (Device Settings turns off either) | — | — | ✅ | | invoiceninja#3142; `docs/menu-bar-timer.md` |
| Task — the same timer in Windows' taskbar, by the clock: the time on hovering, and the Mac's menu; closing the window keeps the app running while a timer does; its icon is the ninja, animated as on the Mac | — | — | ✅ | | invoiceninja#3142; `docs/menu-bar-timer.md` § On Windows the timer is an icon by the clock, and Dart builds its menu |
| Task — the same timer in Linux's system tray, where the desktop has one (KDE, Xfce, Ubuntu; GNOME with the AppIndicator extension); its icon is the ninja, animated as on the Mac | — | — | ✅ | | invoiceninja#3142; `docs/menu-bar-timer.md` § On Linux the timer is in the system tray, over D-Bus, where there is one |
| Task — the running timer on the iPhone's Lock Screen and Dynamic Island (Live Activity), StandBy and the Smart Stack, view-only on Apple Watch; names hidden on the Lock Screen unless Show names; "Still on it?" after 2 / 4 / 6 h or never; the ninja wakes on a start (wake or crack neck, sunrise for the morning's first; the day's first start expands the Island), winks then turns to its stamped back on a stop (a breath out after 4 h), salutes on Keep going, all still with Animate the Icon off or Reduce Motion | — | — | ✅ | | One activity for all the user's timers, started and ended by the app from the snapshot; Stop, Keep going and Undo Stop as LiveActivityIntents writing the queued command at the tap; the stopped summary for 15 min. The moves are the Mac's cast and odds cut to the phone's (NinjaCast.swift). Device-untested: redaction, Always-On, StandBy, the Smart Stack, real update timing and the alert's sound. Public once push-to-update works on hosted (D1, held). `docs/timer-everywhere.md` |
| Task — the timer on an Apple Watch app (complications, Smart Stack, Double Tap, the Stop timer App Intent): start a recent task or a booked job (From the booking / From now), stop, stop at, switch, Wrong task?, Undo Stop, Change end time, Still on it?; works with the iPhone away, a refused start named with its span | — | — | 🟡 | | Phone side done; the watchOS app (`InvoiceNinjaWatch`, watchOS 11) built and tested on the watchOS Simulator: every screen in the Option 1 "Workout" layout (5.1.48: leading-aligned, corner buttons, Stopped earlier? and Switch to under the crown, the wax seal on a stop, pinned timers started on the wrist, the outlined and one-colour ninja), the four complication families and the Smart Stack card, the Stop timer App Intent (Siri, Action button, a watchOS 26 Control), Double Tap, offline queue, "Not recorded" notices. Device-untested; not built: Send to iPhone (no contract message), Add face, Auto-Launch; the iPhone drain from a watch wake is spike-gated (D2); ships only once its two App Store profiles exist. `docs/watch-apps.md` |
| Task — the timer on a Wear OS app (tile, complications, Ongoing Activity), the same actions as the Apple Watch | — | — | 🟡 | | Built: the Wear OS app in `wear/` (Compose for Wear OS 4+, its own store-only Gradle build), running / two timers / the start list with booked jobs asked on the wrist / Switch / Stopped at / Undo from 800 ms / Change end time / Wrong task? / Still on it? / where the time is / Always-On / first run, a tile with names, four complication types, an Ongoing Activity and its own Still on it? and Not recorded; JVM, Robolectric and render tests, a Wear emulator launch smoke in CI. Not yet: a run paired with a phone, the phone's Device Settings rows and one-time tip for a Wear watch, and Play publishing (off until `WEAR_PLAY_ENABLED`). `docs/watch-apps.md` |
| Task — a booking under way started From the booking (its booked start kept and billed) or From now, on the phone and the watch | — | — | ✅ | | `planTaskStart(claimFrom:)`, `bookedStartChoice`, the phone's booking question (`showBookedStartDialog`); a booking later today still starts from now in one tap. `docs/task-scheduling.md` |
| Task — the running timer in Android's status bar, the shade and on the Lock Screen (a Live Update where Android 16+ promotes it), bridged to Wear OS: Stop, Stop all, Switch, Still on it? with Keep going, Undo Stop for 15 min; a Stop syncs at once; Device Settings → Timer notification, and the first timer asks for notifications once | — | — | ✅ | | 5.1.44. MetricStyle on Android 17, ProgressStyle (task against its estimate) on 16, a plain ongoing notification before; names follow the system's sensitive-content setting. A Stop drains only the queued commands through a short service borrowing the app's one engine. `docs/timer-everywhere.md` |
| Task — Android Quick Settings tile "Task timer": stop the running timer or resume the last task from the shade (Stop with no unlock, Resume after one), the task named only while the phone is unlocked; Add from Device Settings (Android 13+), long-press opens it; F-Droid too | — | — | 🟡 | | Built for Android 8 on; ✅ once the device checks pass (the drain from a tile on Android 14 to 16, the Lock Screen's unlock and names, the Add dialog, a Resume with the app killed, the F-Droid build). `docs/timer-everywhere.md` |
| Task — start or stop the timer without opening the app: the Task Timer Control (Control Center, Lock Screen, Action button) and Siri (Start My Timer, Start a Pinned Timer, Stop My Timer); a press while timers run stops all of the user's own | — | — | 🟡 | | Built for iPhone (iOS 17 Siri, iOS 18 the Control); ✅ once the device checks pass (the Live Activity from a closed app, the Control on iOS 18 and 26). `docs/timer-everywhere.md` |
| Task — the shell's floating timer minimizes (duration and Stop only) and moves to the other bottom corner by its grip, both remembered on the device | — | — | ✅ | | Beta request: it covered a side pane's last field on desktop |
| Task — the phone's timer bar opens a panel of all your timers: Stop, Stop all, Undo Stop (8 s on the bar, 15 min in the panel), Switch or start a recent or due task, find-or-make a task, Still on it?, another company's timer stopped in place; the tablet / desktop pill opens it as a popover; Timers on the Tasks app bar and Start a timer in the `+` sheet open it with nothing running | — | — | ✅ | | Only your own timers, plus any started on this device. `docs/mobile-timer-panel.md` |
| Task — kanban drag-to-reorder within status | ✅ | ✅ | ✅ | ✅ | |
| Task — kanban filter by project / client / assignee | ✅ | ✅ | ✅ | ✅ | |
| Task — kanban card names the client and the project | ❌ | ✅ | ✅ |  | app#195 |
| Task — kanban card shows the assignee | ❌ | ❌ | ✅ |  | |
| Task — kanban column header totals the time worked | ❌ | ❌ | ✅ |  | |
| Task — kanban card drags whole (no handle); the board scrolls at its edges under a drag | ✅ | ✅ | ✅ |  | |
| Task — kanban on a phone shows one column at a time and snaps to it | — | ❌ | ✅ |  | |
| Task — kanban loads every open task itself (no partial board) | ✅ | ✅ | ✅ |  | |
| Task — kanban drag works while a filter is applied | ✅ | ✅ | ✅ |  | |
| Task — kanban "Move to" from the card's ⋮ menu (and for screen readers), with the task's other actions | ❌ | ❌ | ✅ |  | |
| Task — kanban stays behind an open task (side panel on wide) | ✅ | ❌ | ✅ |  | |
| Task — kanban "No status" column for tasks on no column | ❌ | ❌ | ✅ |  | |
| Task — kanban collapsible columns | ❌ | ❌ | ✅ |  | |
| Task — kanban lanes: group by client / project / assignee | ❌ | ❌ | ✅ |  | |
| Task — kanban choose which fields a card shows | ❌ | ❌ | ✅ |  | |
| Task — kanban inline add: type a title in the column, Enter, keep going | ❌ | ❌ | ✅ |  | |
| Task — narrow panes collapse the Project / Client / Assignee filters to an AppBar icon + removable chips | ❌ | ❌ | ✅ | | |
| Task — invoice from task | ✅ | ✅ | ✅ | ✅ | |
| Task — create/convert a quote or invoice line item into a dated task | ❌ | ❌ | ✅ | | |
| Task — set the status and assignee while creating one from a quote / invoice line | ❌ | ❌ | ✅ | | |
| Task — add to existing invoice | ✅ | ✅ | ✅ | | |
| Task — bulk invoice / add to invoice from a multi-select (multi-client rejected, multi-project grouped) | ✅ | ✅ | ✅ | | |
| Task — invoice task lines: one per task, one per day (dated lines), or one per task grouped by project or by person, chosen in Add items, Add to invoice and Device Settings, remembered on the device; Invoice task says which in a toast whose Change makes the lines again | — | — | ✅ | | Never merges two tasks into a line: the server links a task to its invoice only through a line's `task_id` (BACKEND.md H25, docs/invoice-task-lines.md) |
| Task — weekly timesheet: Copy last week (rows, or rows and hours at last week's times, never over a day with time), Add row (find or create), and saved row templates, kept on the device | — | — | ✅ | | Tasks Release 1; docs/tasks-views.md § The weekly sheet copies, adds rows and keeps templates |
| Task — budget display and alerts: what is left of the task's estimate and the project's hours and money budget in the timer panel, the task form and the weekly sheet; an in-app alert as a threshold (default 80 % and 100 %) is crossed | — | — | ✅ | | Tasks Release 1; docs/budget-alerts.md; the background notification is held back with the reminders |
| Task — reminders: Start tracking? during work hours with no timer running, Log today's time when today has little logged (local notifications, off by default; Linux only while open; not on web) | — | — | 🟡 | | Built, held back from 5.1.46 behind `kRemindersShipped` until a device check; docs/tracking-reminders.md |
| Task — idle detection on the desktop: "You were away" after the chosen idle time or a sleep, with Discard and continue, Stop at, Keep, or a new entry for that time; the menu bar's sleep offer folds into it | — | — | ✅ | | Tasks Release 1; docs/idle-detection.md. Linux: GNOME only |
| Task — Time check: overlapping, very long and empty entries of the last days flagged beside the Day view (a panel when wide, a banner and its own page when narrow, marks on the week), each with a one-tap fix and Undo, or Looks right | — | — | ✅ | | Tasks Release 3a; docs/time-audit.md |
| Task — merge the selected tasks into one (its time, descriptions and estimate; the others emptied and archived) | ❌ | ❌ | ✅ | | invoiceninja#4926, #12286; online only, one client, no overlapping time |
| Task — move some of its time to another task (⋮ → Move Time) | ❌ | ❌ | ✅ | | invoiceninja#9205; online only, not a running entry, not to or from an invoiced task |
| Task — generated line items carry the project header + time-log details per Task Settings (`invoice_task_project` / `_project_header` / `_datelog` / `_timelog` / `_hours` / `_item_description`) | 🟡 | ✅ | ✅ | | |
| Time fields — the mouse wheel and the up / down keys change the hour or the minutes | ❌ | ❌ | ✅ | | invoiceninja/app#273 |
| Task — list `client:` filter | ✅ | ✅ | ✅ | | |
| Task — status colors | ✅ | ✅ | ✅ | ✅ | |
| Task — change the status from a list row's or kanban card's ⋮ menu | ❌ | ❌ | ✅ | | Beta feedback |
| Task list — sort by status, in the board's column order | ❌ | ❌ | ✅ | | Beta feedback |
| Task list — sort by date and due date | ✅ | ❌ | ✅ | | app#229 |
| Task list — End Date column and sort: when the task was last worked on | ❌ | ❌ | ✅ | | app#233 |
| Task — colour-coded built-in statuses (Backlog / Ready to do / In progress / Done) | ❌ | ❌ | ✅ | | |
| Task — assignee | ✅ | ✅ | ✅ | ✅ | |
| Task — assigned user on the detail screen | ✅ | ✅ | ✅ | | |
| Task — assigned-user initials avatar on list rows | ❌ | ❌ | ✅ | | |
| Task — list `assigned_user` column | ✅ | ❌ | ✅ | | |
| Task — link to project (with project rate) | ✅ | ✅ | ✅ | ✅ | |
| Task — link to client | ✅ | ✅ | ✅ | ✅ | |
| Task — documents / attachments | ✅ | ✅ | ✅ | ✅ | |
| Task — activities | ✅ | ✅ | ✅ | ✅ | |
| Task — comments (add a comment, log a call) | ❌ | ❌ | ✅ | | The server accepts `tasks` in `StoreNoteRequest`; React has no note action on a task, and v1's is commented out of `task_model.dart`. The note is also stamped with the task's client and project, so it shows in their feeds |
| Task — custom fields | ✅ | ✅ | ✅ | ✅ | |
| Task — list columns for custom fields, invoice, is-invoiced, is-running, date | ✅ | ✅ | ✅ | | |
| Task — tags (attach via picker, list `tag_ids` filter + column, local sort) | ✅ | — | ✅ | | |
| Task — archive / restore / delete / purge | ✅ | ✅ | ✅ | ✅ | |
| Task — bulk actions | ✅ | ✅ | ✅ | ✅ | |
| Task — an invoiced task can be edited unless Lock Invoiced Tasks is on; the list shows its status as Invoiced | ✅ | ❌ | ✅ | | invoiceninja/app#266; its client stays the invoice's, and its timer never starts |
| Task — bulk update (mass-edit status, client, project, assigned user; invoiced tasks skipped) | ✅ | ❌ | ✅ | | Hosted, or self-hosted ≥ 5.13.44 (task `bulk_update` 500'd before) |
| Task — run template (one task or a list selection; the PDF opens in the app or is emailed to you) | ✅ | ✅ | ✅ | | docs/running-a-template.md |
| Task — invoice only the time up to the end of last month (the billed time moves to its own task; online, asked only when there is time on both sides) | — | — | ✅ | | docs/invoice-task-lines.md § Billing a task up to the month's end |
| Task — an invoiced task continues on a new one like it, its timer running | — | — | ✅ | | |
| Task — import (CSV) | ✅ | 🟡 | ✅ | ✅ | |

---

## Vendors

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Vendor — list | ✅ | ✅ | ✅ | ✅ | 🟡 |
| Vendor — detail | ✅ | ✅ | ✅ | ✅ | ✅ |
| Vendor — private notes as a highlighted callout (lock, the chosen tone, amber by default) under the standing card, above the fold; the Notes card keeps the public notes | ❌ | ✅ | ✅ | | docs/detail-screen-layout.md |
| Vendor — edit | ✅ | ✅ | ✅ | ✅ | ✅ |
| Vendor — create | ✅ | ✅ | ✅ | ✅ | ✅ |
| Vendor — clone | ✅ | ❌ | ✅ | ✅ | |
| Vendor — ledger tab (expenses + POs spend roll-up) | — | — | ✅ | ✅ | |
| Vendor — comments / internal notes | ✅ | ✅ | ✅ | ✅ | |
| Vendor — log a phone call into the activity feed | ❌ | ❌ | ✅ | | |
| Vendor — documents / attachments | ✅ | ✅ | ✅ | ✅ | |
| Vendor — activities | ✅ | ✅ | ✅ | ✅ | |
| Vendor — "New expense / purchase order / recurring expense" shortcuts (prefill vendor) | ✅ | ✅ | ✅ | ✅ | |
| Vendor — merge into another vendor | ✅ | ✅ | ✅ | ✅ | |
| Vendor — portal link (open primary contact portal, signed one-time login; React opens `key_login`) | 🟡 | ✅ | ✅ | ✅ | |
| Vendor — call from the list row on a phone: one tap for a single number, a contact picker when there are several | ❌ | ❌ | ✅ | | |
| Vendor — currency / language / classification / tax-exempt / routing id | ✅ | ✅ | ✅ | ✅ | |
| Vendor — custom fields | ✅ | ✅ | ✅ | ✅ | |
| Vendor — view vendor expenses / POs / recurring expenses | ✅ | ✅ | ✅ | ✅ | |
| Vendor — archive / restore / delete | ✅ | ✅ | ✅ | ✅ | No app purges a vendor: the server has no vendor purge route (only clients, users and companies have one) |
| Vendor — bulk actions | ✅ | ✅ | ✅ | ✅ | |
| Vendor — import (CSV) | ✅ | 🟡 | ✅ | ✅ | |
| Vendor — tags (attach via picker, list `tag_ids` filter + column, detail chips) | ✅ | — | ✅ | | |

---

## Purchase orders

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Purchase order — list | ✅ | ✅ | ✅ | ✅ | 🟡 |
| Purchase order — detail | ✅ | ✅ | ✅ | ✅ | 🟡 |
| Purchase order — edit | ✅ | ✅ | ✅ | ✅ | |
| Purchase order — create | ✅ | ✅ | ✅ | ✅ | |
| Purchase order — create the vendor inline from the Vendor picker (new orders; it locks once saved) | ✅ | ✅ | ✅ | | |
| Purchase order — clone | ✅ | ✅ | ✅ | ✅ | |
| Purchase order — convert to expense | ✅ | ✅ | ✅ | ✅ | |
| Purchase order — view linked expense | ✅ | ✅ | ✅ | ✅ | |
| Purchase order — view source invoice (`invoice_id`, set by `clone_to_purchase_order`) | — | — | ✅ | | |
| Invoice / quote — convert to purchase order (keeps the client and links back; line cost from product cost; notes/terms blanked; PO design) | ✅ | — | ✅ | | |
| Purchase order — view source quote (`quote_id`) | ✅ | — | ✅ | | |
| Purchase order — add to inventory (→ received) | ✅ | ✅ | ✅ | ✅ | |
| Purchase order — email to vendor | ✅ | ✅ | ✅ | ✅ | |
| Purchase order — schedule email | ✅ | ❌ | ✅ | ✅ | |
| Purchase order — mark sent | ✅ | ✅ | ✅ | ✅ | |
| Purchase order — accept (vendor-portal only; no admin action) | ✅ | ❌ | — | ✅ | |
| Purchase order — vendor portal link (signed one-time login) | ✅ | ✅ | ✅ | ✅ | |
| Purchase order — download e-purchase-order (e-invoice) | ✅ | ❌ | ✅ | | |
| Purchase order — change template / design | ✅ | ✅ | ✅ | ✅ | |
| Purchase order — run template (one purchase order or a list selection; the PDF opens in the app or is emailed to you) | ✅ | ✅ | ✅ | | docs/running-a-template.md |
| Purchase order — view / download PDF | ✅ | ✅ | ✅ | ✅ | |
| Purchase order — PDF version history (older versions) | ✅ | ✅ | ✅ | | |
| Purchase order — activities | ✅ | ✅ | ✅ | ✅ | |
| Purchase order — email history | ✅ | ✅ | ✅ | | |
| Purchase order — email bounce indicator + reactivate | ✅ | ✅ | ✅ | | |
| Purchase order — list bounce status badge | 🟡 | ✅ | ✅ | | |
| Purchase order — documents / attachments | ✅ | ✅ | ✅ | ✅ | |
| Purchase order — archive / restore / delete | ✅ | ✅ | ✅ | ✅ | |
| Purchase order — bulk actions | ✅ | ✅ | ✅ | ✅ | |
| Purchase order — import | ✅ | 🟡 | ✅ | ✅ | |
| Purchase order — custom fields | ✅ | ✅ | ✅ | ✅ | |
| Purchase order — list columns for public / private notes, project, assigned user | ✅ | ✅ | ✅ | | |
| Purchase order — Expense list column (the expense it was converted to, by number, linked) | ❌ | ✅ | ✅ | | Beta-user request |
| Purchase order — Is Viewed list column (the date a vendor contact opened it, or No) | ❌ | ✅ | ✅ | | `is_viewed`, v1's id, so a layout saved there carries over. Reads as the invoice column does |
| Purchase order — tags (attach via picker, list `tag_ids` filter + column, detail chips) | ✅ | — | ✅ | | |

---

## Expenses

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Expense — list | ✅ | ✅ | ✅ | ✅ | 🟡 |
| Expense — detail | ✅ | ✅ | ✅ | ✅ | ✅ |
| Expense — edit | ✅ | ✅ | ✅ | ✅ | |
| Expense — edit date / number / assigned user (the form had none of the three until app#172) | ✅ | ✅ | ✅ | | |
| Expense — new expense takes the company's Expense Settings defaults (mark paid + default payment type, invoiceable, invoice documents, tax by amount; not on a clone) | ✅ | ✅ | ✅ | | |
| Expense — mark paid defaults the payment date to the expense date, which follows date changes until edited | — | — | ✅ | | |
| Expense — create | ✅ | ✅ | ✅ | ✅ | |
| Expense — clone | ✅ | ✅ | ✅ | ✅ | |
| Expense — clone to recurring expense | ✅ | ✅ | ✅ | ✅ | |
| Expense — categorize | ✅ | ✅ | ✅ | ✅ | |
| Expense — mileage calculator (distance or odometer readings × rate fills the amount and a line of the notes; the rate and unit are remembered per company and sync) | ❌ | ❌ | ✅ | | invoiceninja#2053, #4809 |
| Expense — mileage vehicles (each with its own unit, rate and start address; added, edited, removed and the default set in Expense Settings or the Mileage dialog; the rate last used becomes the first vehicle; synced per user per company) | — | — | ✅ | | `docs/mileage-distance.md` |
| Expense — mileage rate presets (IRS, HMRC, CRA, France's barème by fiscal horsepower), the company's country first; a tiered rate's band picked per trip; a rate in another currency converted to the expense's at the form's exchange rate, or left to type; a rate you type always wins | — | — | ✅ | | `docs/mileage-distance.md` |
| Expense — mileage distance by road from Apple Maps on iOS, iPadOS and macOS (Get distance, on a tap; no location permission; typed elsewhere) | — | — | ✅ | | `docs/mileage-distance.md` |
| Expense — mileage Trip to client (To from the client's shipping, else billing, address; with no client, pick one and it becomes the expense's client) | — | — | ✅ | | `docs/mileage-distance.md` |
| Expense — several receipts attached to a new expense become an expense each, entered one after another | ❌ | ❌ | ✅ | | invoiceninja#2505 |
| Expense — New Expense's Split into expenses: one receipt shared out by amount over several expenses, each with its own category, client, project and notes and the receipt attached; a personal part can be left out; tax shared by amount, or entered per expense when there are two | ❌ | ❌ | ✅ | | By item waits for item reading; `docs/splitting-an-expense.md` |
| Expense — New Expense asks when it may be a duplicate (the same receipt file, or the same vendor and amount within 3 days): Keep both, Open it, or Attach to it; never blocks Save | — | — | ✅ | | `docs/expense-duplicates.md` |
| Expense — a saved expense that looks like an older one (mostly mailbox-made) is marked Possible duplicate on the list, and its record offers Open, Move receipt (to the older one, then delete this one; online) and Keep both | — | — | ✅ | | `docs/expense-duplicates.md` |
| Expense — review inbox (`/expenses/review`, the Expenses list's Review button): receipts paired with transactions (Confirm, Confirm N for the exact ones, Confirm with the bank amount on a tip, Choose another, Not a pair; Undo before sending and after landing), transactions that need a receipt or an expense (Create expense in place, with Scan), receipts that need details, and possible duplicates; Filters (account, Show older, dismissed with Restore) and keys; on the device and checked against the server once a session; the Expenses sidebar badge counts it (the default with a bank account) and the dashboard's Expenses to review panel opens it by kind | — | — | ✅ | | Release 3; `docs/expense-review-inbox.md` |
| Expense — a new expense takes the vendor's most used category over the past year when it is more than half of their expenses (else their last one, else a bank rule matching the vendor's name), and Should be invoiced from the client's history when at least 3 of their expenses agree 3 in 4; never over the user's own pick | ❌ | ❌ | ✅ | | invoiceninja#2140; the device's history at once, then one fetch of the vendor's or client's newest page a session, whatever the device holds, which replaces the answer while the field still holds it; `docs/expense-value-sources.md` |
| Expense — bulk change category (works offline; a category is required, as on the server) | ✅ | ❌ | ✅ | | Beta feedback; one `bulk_categorize` outbox row per expense (docs/bulk-actions.md) |
| Expense — link to vendor | ✅ | ✅ | ✅ | ✅ | |
| Expense — link to project / client | ✅ | ✅ | ✅ | ✅ | |
| Expense — create a vendor / client / category inline from its picker, auto-selected (also on recurring expenses and bank transaction → Create Expense) | ✅ | ✅ | ✅ | | v1 created a vendor or category from the typed name and opened the full client screen; v2 does the first two the same way (an exact name is selected, an archived one's name refused) and opens the New Client dialog (`docs/pickers.md`) |
| Expense — convert / add to invoice | ✅ | ✅ | ✅ | ✅ | |
| Expense — bulk invoice / add to invoice from the list (one client, billable + uninvoiced only; skipped rows and missing currency conversions reported) | ✅ | ✅ | ✅ | | |
| Expense — markup when billing: built into each line's price (rounded to the invoice currency), from the company's default in Expense Settings, with an optional minimum amount (each expense gets whichever is higher), changeable in Add items and Add To Invoice; until the server has the company settings, from the user's own default (synced, per company; empty is none) with no minimum; one-tap Invoice expense applies the default, says so in its toast and offers Remove | ❌ | ❌ | ✅ | | `company.settings.default_expense_markup` / `minimum_expense_markup`, asked of the server and used once it sends them; `flutter_expense_billing.markup` until then (docs/invoice-task-lines.md, docs/user-settings-storage.md) |
| Expense — invoice expense lines: one per expense, or grouped under headings by category, vendor or date, chosen in Add items (a sheet on a phone) and Add To Invoice, remembered on the device, used by Invoice expense | ❌ | ❌ | ✅ | | Never merges two expenses into a line: the server links an expense to its invoice only through a line's `expense_id` (docs/invoice-task-lines.md) |
| Expense — New Expense from inside an invoice: on the Add items sheet's Expenses tab, a short form (amount, tax, receipt, vendor, category, description) already set to the invoice's client and to be invoiced; the new expense is ticked and the sheet stays open | ❌ | ❌ | ✅ | | Offline too (docs/invoice-task-lines.md) |
| Expense — invoice line text: an expense with no public notes is billed with its category, vendor and date instead of a blank line, offered on the expense form with Use and editable per line in Add To Invoice | ❌ | ❌ | ✅ | | docs/invoice-task-lines.md |
| Expense — run template | ✅ | ✅ | ✅ | ✅ | |
| Expense — documents / receipts attachment | ✅ | ✅ | ✅ | ✅ | |
| Expense (and every record's Documents tab, Company Details → Documents) — on a phone or tablet, take a photo or pick from the photo library: Camera / Photos / Files; a photo survives until an offline upload is sent (v1's library picker was iOS-only) | — | ✅ | ✅ | | |
| Expense — attach documents while creating (queued with the form, uploaded on save; works offline) — app#173 | — | — | ✅ | | |
| Expense — Scan Receipt in the dashboard's create menu: camera, then New Expense with the photo attached (phone / tablet) | — | — | ✅ | | |
| Expense — read a receipt photo or PDF into New Expense on the device (amount, date, tax, vendor match, currency; Undo; iOS, Android store builds, macOS, Windows) | — | — | ✅ | | |
| Expense — receipt read cross-checked: subtotal + tax = total and each tax against its rate; a failing total flagged with the sums, a failing tax offered with Use instead of filled, every "check" with its reason | — | — | ✅ | | `docs/receipt-ocr.md` |
| Expense — read a receipt on a saved expense (mailbox-created or older): Read receipt on each readable file of Edit Expense, offered when the amount is blank; fills only blank fields, offers the receipt's date | — | — | ✅ | | `docs/receipt-ocr.md` |
| Expense — each value says where it came from: From receipt, From bank (amount, date, currency of the linked transaction), From rule (vendor, category the matching bank rule set, or a new expense's category from a rule matching the vendor), From history with its evidence ("7 of 9 Uber expenses", "12 of 14 Acme expenses billed") | — | — | ✅ | | `docs/expense-value-sources.md` |
| Expense — comments | ✅ | ✅ | ✅ | ✅ | |
| Expense — activities | ✅ | ✅ | ✅ | ✅ | |
| Expense — custom fields | ✅ | ✅ | ✅ | ✅ | |
| Expense — archive / restore / delete / purge | ✅ | ✅ | ✅ | ✅ | |
| Expense — bulk actions | ✅ | ✅ | ✅ | ✅ | |
| Expense — bulk update (mass-edit taxes, custom fields, notes, invoiceable, inclusive taxes, client, project) | ✅ | ❌ | ✅ | | Fields are the server's own whitelist (`statics.bulk_updates`) |
| Expense — bulk Mark Paid (one payment date, type and reference; already paid ones left out) | — | — | ✅ | | Request 13265; one ordinary update per expense, works offline (docs/bulk-actions.md) |
| Expense — import (CSV) | ✅ | 🟡 | ✅ | ✅ | |
| Expense — import suppliers' e-invoices (XML, or a PDF with one inside; admins, Import & Export) | ✅ | ❌ | ✅ | | React takes XML only. The server imports in the background; a self-billed invoice becomes an invoice |
| Expense — tags (attach via picker, list `tag_ids` filter + column, detail chips) | ✅ | — | ✅ | | |
| Expense — list columns Payment Type, Transaction Reference, Net Amount, Exchange Rate, Should Be Invoiced and Tax Name / Rate 1-3, each sortable (admin-portal's column ids) | ✅ | ✅ | ✅ | | Beta-user request |

---

## Recurring expenses

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Recurring expense — list | ✅ | ✅ | ✅ | ✅ | 🟡 |
| Recurring expense — detail | ✅ | ✅ | ✅ | ✅ | 🟡 |
| Recurring expense — edit | ✅ | ✅ | ✅ | ✅ | |
| Recurring expense — edit number / assigned user (no date: the server stamps each generated expense with the run day) | ✅ | ✅ | ✅ | | |
| Recurring expense — new one takes the company's Expense Settings defaults (invoiceable, invoice documents, tax by amount; the server marks generated expenses paid itself) | ✅ | ✅ | ✅ | | |
| Recurring expense — create | ✅ | ✅ | ✅ | ✅ | |
| Recurring expense — clone | ✅ | ✅ | ✅ | ✅ | |
| Recurring expense — clone to single expense | ✅ | ✅ | ✅ | ✅ | |
| Recurring expense — start / activate | ✅ | ✅ | ✅ | ✅ | |
| Recurring expense — stop / pause | ✅ | ✅ | ✅ | ✅ | |
| Recurring expense — frequency configuration | ✅ | ✅ | ✅ | ✅ | |
| Recurring expense — comments | ✅ | ✅ | ✅ | ✅ | |
| Recurring expense — documents | ✅ | ✅ | ✅ | ✅ | |
| Recurring expense — activities | ✅ | ✅ | ✅ | ✅ | |
| Recurring expense — custom fields | ✅ | ✅ | ✅ | ✅ | |
| Recurring expense — archive / restore / delete / purge | ✅ | ✅ | ✅ | ✅ | |
| Recurring expense — bulk actions | ✅ | ✅ | ✅ | ✅ | |
| Recurring expense — tags (attach via picker, list `tag_ids` filter + column, detail chips) | ✅ | — | ✅ | | |
| Recurring expense — Mark paid: payment type and transaction reference, carried to each expense it creates (no payment date: the server never copies it, so v1 hides it too) | ✅ | ✅ | ✅ | | React also shows a Date the server ignores |

---

## Bank transactions

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Bank transaction — list | ✅ | ✅ | ✅ | ✅ | 🟡 |
| Bank transaction — create | ✅ | ✅ | ✅ | ✅ | |
| Bank transaction — edit / categorize | ✅ | ✅ | ✅ | ✅ | |
| Bank transaction — import (CSV) | ✅ | ✅ | ✅ | ✅ | |
| Bank transaction — import (OFX / QIF / QFX) — neither React nor v1 has it; both import CSV only | ❌ | ❌ | ❌ |  | |
| Bank transaction — match to invoice (Create Payment) | ✅ | ✅ | ✅ | ✅ | |
| Bank transaction — link existing payment | ✅ | ✅ | ✅ | ✅ | |
| Bank transaction — match to expense | ✅ | ✅ | ✅ | ✅ | |
| Bank transaction — Create Expense sets project, client and should-be-invoiced | ✅ | — | ✅ | | |
| Bank transaction — after a conversion, move to the next unconverted row (wide); a queued conversion shows as pending | ✅ | — | ✅ | | |
| Bank transaction — link existing expense | ✅ | ✅ | ✅ | ✅ | |
| Bank transaction — transaction rules (auto-match) | ✅ | ✅ | ✅ | ✅ | |
| Bank transaction — bulk archive / restore / delete | ✅ | ✅ | ✅ | ✅ | |
| Bank transaction — bulk convert / unlink | ✅ | ✅ | 🟡 | ✅ | Unlink is bulk; convert is one row at a time by design (it creates payments / expenses and confirms each) |
| Bank account — read-only detail with embedded transactions | ✅ | ✅ | ✅ | ✅ | |
| Bank transaction — tags (attach via picker, list `tag_ids` filter + column, detail chips) | ✅ | — | ✅ | | |
| Bank transaction — empty state adapts to whether a bank feed is linked, with a connect CTA | — | — | ✅ | ✅ | |

---

## Products

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Product — list | ✅ | ✅ | ✅ | ✅ | 🟡 |
| Product — detail | ✅ | ✅ | ✅ | ✅ | ✅ |
| Product — edit | ✅ | ✅ | ✅ | ✅ | |
| Product — create | ✅ | ✅ | ✅ | ✅ | ✅ |
| Product — clone | ✅ | ✅ | ✅ | ✅ | |
| Product — new invoice / quote / purchase order (prefills product) | ✅ | ✅ | ✅ | | |
| Product — set tax category | ✅ | ✅ | ✅ | | |
| Product — bulk set tax category | ❌ | ✅ | ✅ | | docs/bulk-actions.md |
| Product — documents / attachments | ✅ | ✅ | ✅ | ✅ | |
| Product — tax category | ✅ | ✅ | ✅ | ✅ | |
| Product — stock / inventory tracking | ✅ | 🟡 | ✅ | ✅ | |
| Product — stock shown when selecting products (invoice line items) | ✅ | ✅ | ✅ | | |
| Reserved date keywords (`[MONTHYEAR\|MONTHYEAR+12]`, `:MONTH`, `:QUARTER`, `:WEEK`, `:MONTH_BEFORE`/`_AFTER`, `:YEAR_BEFORE`/`_AFTER`, `:WEEK_BEFORE`/`_AHEAD`) rendered as dates on read-only surfaces — product list / detail / pickers, billing-doc line items, terms + public notes | ❌ | ❌ | ✅ | ✅ | |
| Reserved date keyword **arithmetic** (`:MONTH+2`, `:QUARTER-1`) rendered rather than left raw — `±n` on `:MONTHYEAR` / `:MONTH` / `:YEAR` / `:QUARTER`; `:WEEK±n`, `:*_BEFORE/_AFTER±n` and `*` / `/` stay raw (still wrong upstream) | ❌ | ❌ | 🟡 | | |
| Reserved date keywords expanded in **custom field values** (server does this at PDF render for every non-date/switch custom field) — read-only only: detail rows, list columns, read-only line items; for the prefixes the server expands (client / vendor / payment / invoice-family / product / task line values, not contact / expense / project); same arithmetic limits as above | ❌ | ❌ | ✅ | | |
| Product — low-stock / out-of-stock list filter + row highlight | — | — | ✅ | | |
| Product — stock value (qty × price) column + detail row | — | — | ✅ | | |
| Product — custom fields | ✅ | ✅ | ✅ | ✅ | |
| Product — activities | ✅ | ✅ | ✅ | ✅ | |
| Product — archive / restore / delete / purge | ✅ | ✅ | ✅ | ✅ | |
| Product — bulk actions | ✅ | ✅ | ✅ | ✅ | |
| Product — import (CSV) | ✅ | 🟡 | ✅ | ✅ | |
| Product — tags (attach via picker, list `tag_ids` filter + column, detail chips) | ✅ | — | ✅ | | |
| Product — group list by custom field / tags (collapsible sections + counts) | — | — | ✅ | | |
| Product — filter by custom field value (pick from list) | ❌ | ✅ | ✅ | | |

---

## Documents (uploaded files)

The company-wide list of every uploaded file, whatever record it is attached to — admin-portal's **Documents** menu entry. (React's **Documents** is DocuNinja, the e-signature product below; it has no list of uploaded files.) Uploading happens on each record's own Documents tab — see each entity's "documents / attachments" row. `docs/documents-list.md`.

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Documents — attach files while creating any record (invoice, quote, credit, recurring invoice, purchase order, client, vendor, product, project, task, payment, expense, recurring expense): a Documents card / tab on the create form, uploaded on save, works offline (`docs/attaching-documents.md`) | — | — | ✅ | | |
| Documents — paste a screenshot or copied files with ⌘V / Ctrl+V (record tab, edit and create forms, company documents) | ❌ | ❌ | ✅ | | admin-portal#640; desktop and web |
| Documents — add a run template's PDF to the record it was run on | ❌ | ❌ | ✅ | | app#237; one record, through the outbox |
| Documents — main-menu entry, after Transactions; hidden with the Documents module (bit 128), no create "+" | ❌ | ✅ | ✅ | | |
| Documents — list: paged, name search, sort, columns (name, linked to, size, width, height, private, created; type, hash, id, uploader, updated) | ❌ | ✅ | ✅ | | |
| Documents — record screen: details, linked-to record, inline PDF / image preview | ❌ | ✅ | ✅ | | |
| Documents — view (in-app viewer) and download | ❌ | ✅ | ✅ | | |
| Documents — rename | ❌ | ✅ | ✅ | | |
| Documents — rename from a record's own Documents tab and its edit form (dialog shows the file, words selected, works offline) — app#206 | ❌ | ✅ | ✅ | | `docs/document-thumbnails.md` |
| Documents — thumbnails: a photo or a PDF's first page beside each file (record tab, edit form, Documents list), tap to open; Device Settings → Show Document Preview — app#206 | 🟡 | 🟡 | ✅ | | React: png / jpg, opt-in. v1 drew the server's `preview`, which the server no longer generates. Memory-only, capped (`docs/document-thumbnails.md`) |
| Documents — on an existing record's edit form (invoice, quote, credit, recurring invoice, purchase order, client, vendor, product, project, task, payment, expense, recurring expense): the record's own documents, upload / view / rename / public-private / delete at once — app#205 | 🟡 | 🟡 | ✅ | | React and v1: the billing documents' edit screens only (`docs/attaching-documents.md`) |
| Documents — make public / private | ✅ | ❌ | ✅ | | React per file on a record's Documents tab (`DocumentsTable.tsx`); it has no Documents list |
| Documents — delete (single and bulk, password-gated) | ❌ | ✅ | ✅ | | |
| Documents — bulk download (server zips and emails a link) | ❌ | ✅ | ✅ | | |
| Documents — "Linked to" for every file (server sends no parent; v2 fills it from cached records — BACKEND.md § Documents list) | — | 🟡 | 🟡 | | |
| Documents — a file deleted elsewhere drops out (on Sync, its record's refresh, or a failed download) | — | — | ✅ | | |

---

## Documents (DocuNinja)

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| DocuNinja — document list | ✅ | ❌ | ✅ |  | Sidebar "DocuNinja" (hosted only): Join, company setup, plan wall, then the list with search, status filter and paging, each row's actions, and bulk archive / restore / delete (templates and users too) |
| DocuNinja — create document | ✅ | ❌ | ✅ |  | Upload is native: the drop zone above the list (files become a document at once) or the `+` dialog (name, files), with password-protected PDFs; the fields are placed in the builder |
| DocuNinja — create blueprint / template | ✅ | ❌ | ✅ |  | Templates list, Invoice Ninja design or your own, Options, Use Template, Clone to Template; fields are placed in the builder |
| DocuNinja — drag-and-drop document builder | ✅ | ❌ | ✅ |  | React's builder, in the app (iOS, Android, macOS, Windows); Linux and the web open it in the browser |
| DocuNinja — signature field mapping | ✅ | ❌ | ✅ |  | Use Template opens the builder, which maps the template's signers itself |
| DocuNinja — sign document | ✅ | ❌ | 🟡 |  | Your own invitation opens React's sign page, in the app where the builder is; a native signer is not built |
| DocuNinja — PDF preview / render | ✅ | ❌ | ✅ |  | The signed PDF of a completed document; the audit log downloads |
| DocuNinja — user management for docs | ✅ | ❌ | ✅ |  | Owner: users list, seat limit, grant access, bulk archive / restore / delete, role, permissions, notifications, and the saved signature and initials (drawn, uploaded or typed) |
| DocuNinja — document email templates | ✅ | ❌ | ✅ |  | DocuNinja settings (admin): email settings, email templates, notifications, widget defaults, reminder schedules |
| DocuNinja — delete document | ✅ | ❌ | ✅ |  | With send, resend, void, clone, options (description, expiry), archive and restore on the detail page |
| DocuNinja — "Authorized to sign" per invited contact on invoices, quotes, credits, recurring invoices and POs (when DocuNinja is on) | ✅ | ❌ | ✅ | | An unread value shows as a dash; the contact forms' toggle shows only while DocuNinja is on |
| DocuNinja — "Signed Document" pill on a signed invoice / quote / purchase order | ✅ | ❌ | ✅ | | Opens the signed PDF; React's opens the DocuNinja document (docs/docuninja.md) |

---

## Reports

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Report — activity | ✅ | ❌ | ✅ | ✅ | v1's report list never had this one (checked against its `kReport*` constants). v2 shows it on screen as a searchable log. |
| Report — client | ✅ | ✅ | ✅ | ✅ | ✅ |
| Report — contact | ✅ | ✅ | ✅ | ✅ | |
| Report — credit | ✅ | ✅ | ✅ | ✅ | |
| Report — document | ✅ | 🟡 | ✅ | ✅ | |
| Report — expense | ✅ | ✅ | ✅ | ✅ | |
| Report — invoice | ✅ | ✅ | ✅ | ✅ | |
| Report — invoice item | ✅ | ✅ | ✅ | ✅ | |
| Report — quote | ✅ | ✅ | ✅ | ✅ | |
| Report — quote item | ✅ | ✅ | ✅ | ✅ | |
| Report — recurring invoice | ✅ | ✅ | ✅ | ✅ | |
| Report — recurring invoice item | ✅ | ❌ | ✅ | ✅ | v1's report list never had this one (checked against its `kReport*` constants). |
| Report — payment | ✅ | ✅ | ✅ | ✅ | |
| Report — product | ✅ | ✅ | ✅ | ✅ | |
| Report — product sales | ✅ | ❌ | ✅ | ✅ | v1's report list never had this one (checked against its `kReport*` constants). |
| Report — product inventory valuation total (stock value) | — | — | ✅ | | |
| Report — task | ✅ | ✅ | ✅ | ✅ | One row per task — the server's default answer is a row per time entry, each with the task's whole duration, which v2 merges (and from 5.13.44 the server collapses itself once `task.time_log` is not asked for). Time per entry is Task Items. |
| Report — tag filter (every tag-bearing report, and scheduled reports → `tag_ids`) | ✅ | — | ✅ | | |
| Report — vendor | ✅ | ✅ | ✅ | ✅ | |
| Report — purchase order | ✅ | ✅ | ✅ | ✅ | |
| Report — purchase order item | ✅ | 🟡 | ✅ | ✅ | |
| Report — profit / loss | ✅ | ✅ | ✅ | ✅ | |
| Report — client balance | ✅ | ❌ | ✅ | ✅ | v1's report list never had this one (checked against its `kReport*` constants). |
| Report — client sales | ✅ | ❌ | ✅ | ✅ | v1's report list never had this one (checked against its `kReport*` constants). |
| Report — aged receivable (detailed) | ✅ | ❌ | ✅ | ✅ | v1's report list never had this one (checked against its `kReport*` constants). |
| Report — aged receivable (summary) | ✅ | ❌ | ✅ | ✅ | v1's report list never had this one (checked against its `kReport*` constants). |
| Report — user sales | ✅ | ❌ | ✅ | ✅ | v1's report list never had this one (checked against its `kReport*` constants). |
| Report — tax summary | ✅ | ❌ | ✅ | ✅ | v1's report list never had this one (checked against its `kReport*` constants). |
| Report — tax period | ✅ | ❌ | ✅ | ✅ | |
| Report — project | ✅ | ❌ | ✅ | ✅ | v1's report list never had this one (checked against its `kReport*` constants). |
| Report — custom column selection | ✅ | ✅ | ✅ | ✅ | |
| Report — columns from the related client / vendor (e.g. client city on Payments) | ✅ | ✅ | ✅ | — | v2 lists them under More Fields in the column picker and fetches them on pick; a client's balance repeats on each of its rows, so it is shown per row and never totalled. |
| Report — a payment's invoices on Payments (invoice number, applied amount and date, the invoice's own fields) | ✅ | ❌ | ✅ | — | Picking one turns each payment into a row per applied invoice (server 5.13.23+). v2 counts the payment's own amount once per payment in totals, groups, comparisons and the chart, dims it on the rows that repeat it, and always sends the invoice number with any invoice column. |
| Report — date range filters (preset + custom) | ✅ | ✅ | ✅ | ✅ | |
| Report — export to PDF / CSV | ✅ | ✅ | ✅ | ✅ | v2 reads the file's type from the file (the server chooses it) and also writes the view on screen — filtered, sorted, arranged — as a CSV locally. |
| Report — email-scheduled delivery | ✅ | 🟡 | ✅ | ✅ | |
| Report — Attach PDF (the invoice, quote, credit and purchase order reports zip every document's PDF and email it with the CSV) | ✅ | ❌ | ✅ | | React `Reports.tsx`; v2 `report_payload.dart` |
| Report — Attach XML (the invoice report zips every e-invoice XML and emails it with the CSV) | ✅ | ❌ | ❌ | | React `Reports.tsx`; server `InvoiceExport.php` `queueXmls` |
| Report — grouping by dimension | ✅ | ✅ | ✅ | ✅ | |
| Report — multi-entity filtering | ✅ | ✅ | ✅ | ✅ | |
| Report — typed status filter (multi-select) | ✅ | ✅ | ✅ | — | |
| Report — currency-aware grand totals | — | ✅ | ✅ | — | v2 totals per currency from each row's own currency column, reads a mixed result in one currency at a time, and counts a line-item report's parent amounts once. |
| Report — column reorder | ✅ | ❌ | ✅ | — | |
| Report — per-column table filters (type-aware) | ❌ | ✅ | ✅ | — | |
| Report — chart (bar + time-series) | ❌ | ✅ | ✅ | — | v2's form follows the data: a trend for a date grouping, a ranking for a category, groups over time for a split, and the largest rows when ungrouped. |
| Report — chart series: record count | ❌ | ❌ | ✅ | — | v1 computes a `count` total but its chart picker only offers numeric *columns*, so it can't be charted there |
| Report — chart fills empty periods with zero | ❌ | ❌ | ✅ | — | v1 sidesteps gaps with a real time axis rather than filling them; v2 plots period buckets by index, so it fills |
| Report — date subgroup granularity (day / week / month / quarter / year) | ❌ | ✅ | ✅ | — | |
| Report — split a grouping by period (e.g. hours per user per month) | ❌ | ❌ | ✅ | — | v1's subgroup only buckets a *date* group column; v2 also splits any non-date grouping by one of the report's date columns (`<group> · <period>` rows). Local-only: exports stay grouped by the primary column |
| Report — names the date field the range filters | ❌ | 🟡 | ✅ | — | v1 shows a date-field dropdown only when a report has more than one date column |
| Report — date-created column (client report) | ❌ | ✅ | ✅ | — | v2 also offers it on the contact, vendor and product reports (fetched on pick) |
| Report — gallery by purpose, with starter views ("by month", "by client"), recent and saved | ❌ | ❌ | ✅ | — | React and v1 pick a report from a dropdown |
| Report — runs on opening; last result shown at once from disk, and kept when a refresh fails | ❌ | ✅ | ✅ | — | v1 computes locally, so it has no run to wait for; React has a Preview button |
| Report — a row opens its record | 🟡 | ✅ | ✅ | — | React links only a credit's number, and by its number rather than its id |
| Report — row search, multi-column sort, column resize, groups that open in place | 🟡 | 🟡 | ✅ | — | React: sort + resize; v1: sort + drill |
| Report — table header and totals stay pinned; first column held while the rest scroll | ❌ | ❌ | ✅ | — | |
| Report — file-only reports read back on screen (P&L, aged receivables, client balance / sales, tax summary, user sales, product sales) | ❌ | — | ✅ | — | React downloads them; v1 has none of them. Projects (PDF) and tax period (XLSX) remain downloads in v2 |
| Report — compare to the previous period (like-with-like for a period in progress) | ❌ | ❌ | ✅ | — | |
| Report — saved report views | ❌ | ❌ | ✅ | — | |
| Report — durations in hours (decimal or H:MM, per the weekly timesheet's hours-format switch) | ❌ | ❌ | ✅ | — | cells, totals, headlines and the files written on the device; was `1d 13h 30m` / h:mm:ss |
| Report — open a report by name from the command palette | ❌ | ❌ | ✅ | — | |
| Report — shows an existing email schedule of the report | ❌ | ❌ | ✅ | — | |
| Report — credit item | ❌ | ✅ | ✅ | — | The server has no endpoint either: v2 builds it on the device from `/credits?date_range=`, a row per line item with its net and gross totals, tax, profit and markup ("Credit Items"). Download this view / group totals only — no server file, email or schedule. |
| Report — task item | ❌ | ✅ | ✅ | — | The server has no endpoint either: v2 builds it on the device from `/tasks?activity_dates`, a row per time entry kept or dropped by its own day ("Task Items"). Download this view / group totals only — no server file, email or schedule. An Amount at each task's rate, and an Uninvoiced view by client with a way to the tasks to invoice. |
| Report — invoice tax / payment tax | ❌ | ✅ | ❌ | — | v1 computes it from its local store; the server's tax summary and tax period reports cover the ground |
| Report — expense tax | ❌ | ✅ | ✅ | — | The server has no endpoint either: v2 builds it on the device from `/expenses?date_range=`, a row per tax line of each expense, its net and amount totalled once per expense ("Expense Tax"). Listed only when expense taxes are on. Download this view / group totals only — no server file, email or schedule. |
| Report — recurring expense | ❌ | ✅ | ✅ | — | The server has no endpoint either: v2 builds it on the device from `/recurring_expenses`, the range on the next send date ("Recurring Expenses"). Download this view / group totals only — no server file, email or schedule. |
| Report — transaction | ❌ | ✅ | ✅ | — | The server has no endpoint either: v2 builds it on the device from `/bank_transactions?date_range=`, deposits and withdrawals totalled apart ("Transactions"). Download this view / group totals only — no server file, email or schedule. |

---

## Settings — Basic

Field-level breakdown of every option under each settings panel. Source of truth for v2: `lib/ui/features/settings/settings_search_catalog.dart` and the per-screen `kFooSearchKeys` constants colocated next to each screen. Multi-tab panels are split per-tab.

### Company Details

#### Company Details — Details tab

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Name | ✅ | ✅ | ✅ | ✅ | |
| ID Number | ✅ | ✅ | ✅ | ✅ | |
| VAT Number | ✅ | ✅ | ✅ | ✅ | |
| QR IBAN (Swiss only) | ✅ | ✅ | ✅ | ✅ | |
| BESR ID (Swiss only) | ✅ | ✅ | ✅ | ✅ | |
| Website | ✅ | ✅ | ✅ | ✅ | |
| Email | ✅ | ✅ | ✅ | ✅ | |
| Phone | ✅ | ✅ | ✅ | ✅ | |
| Classification (dropdown) | ✅ | ✅ | ✅ | ✅ | |
| Size (dropdown) | ✅ | ✅ | ✅ | ✅ | |
| Industry (dropdown) | ✅ | ✅ | ✅ | ✅ | |

#### Company Details — Address tab

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Address 1 | ✅ | ✅ | ✅ | ✅ | |
| Address 2 | ✅ | ✅ | ✅ | ✅ | |
| City | ✅ | ✅ | ✅ | ✅ | |
| State / Province | ✅ | ✅ | ✅ | ✅ | |
| Postal Code | ✅ | ✅ | ✅ | ✅ | |
| Country | ✅ | ✅ | ✅ | ✅ | |

#### Company Details — Logo tab

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Logo upload | ✅ | ✅ | ✅ | ✅ | |
| Logo crop / size | ✅ | ✅ | ✅ | ✅ | |

#### Company Details — Defaults tab

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Invoice Terms (markdown) | ✅ | ✅ | ✅ | ✅ | |
| Invoice Footer (markdown) | ✅ | ✅ | ✅ | ✅ | |
| Quote Terms (markdown) | ✅ | ✅ | ✅ | ✅ | |
| Quote Footer (markdown) | ✅ | ✅ | ✅ | ✅ | |
| Credit Terms (markdown) | ✅ | ✅ | ✅ | ✅ | |
| Credit Footer (markdown) | ✅ | ✅ | ✅ | ✅ | |
| Purchase Order Terms (markdown) | ✅ | ✅ | ✅ | ✅ | |
| Purchase Order Footer (markdown) | ✅ | ✅ | ✅ | ✅ | |

#### Company Details — Documents tab

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Document upload | ✅ | ✅ | ✅ | ✅ | |
| Document list / preview | ✅ | ✅ | ✅ | ✅ | |
| Document download | ✅ | ✅ | ✅ | ✅ | |
| Document delete | ✅ | ✅ | ✅ | ✅ | |
| Documents public by default (company setting) | ✅ | ✅ | ✅ | | |

#### Company Details — Custom Fields tab

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Custom Field 1 (label + type) | ✅ | ✅ | ✅ | ✅ | |
| Custom Field 2 (label + type) | ✅ | ✅ | ✅ | ✅ | |
| Custom Field 3 (label + type) | ✅ | ✅ | ✅ | ✅ | |
| Custom Field 4 (label + type) | ✅ | ✅ | ✅ | ✅ | |
| Custom fields — offer to add newly labelled invoice / product / surcharge fields to the PDF | ✅ | — | ✅ | | |

### User Details

#### User Details — Details tab

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| First Name | ✅ | ✅ | ✅ | ✅ | |
| Last Name | ✅ | ✅ | ✅ | ✅ | |
| Email | ✅ | ✅ | ✅ | ✅ | |
| Phone | ✅ | ✅ | ✅ | ✅ | |
| Language (the user's own: without an App Language override the app shows it ahead of the company's, as Web does; labelled Document language until 2026-12) | ✅ | ✅ | ✅ | ✅ | |
| Signature (image / text) | ✅ | ✅ | ✅ | ✅ | |
| Sign Out (action) | ✅ | ✅ | ✅ | ✅ | |

#### User Details — Password tab

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Current Password | ✅ | ✅ | ✅ | ✅ | |
| New Password | ✅ | ✅ | ✅ | ✅ | |
| Confirm Password | ✅ | ✅ | ✅ | ✅ | |

#### User Details — Connect tab

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Connect Google (OAuth) | ✅ | ✅ | ✅ | ✅ | |
| Connect Microsoft (OAuth) | ✅ | ✅ | 🟡 | ✅ | Self-hosted web, when the server sets `MICROSOFT_CLIENT_ID` (MSAL popup) |
| Connect Gmail (OAuth) | ✅ | ✅ | ✅ | ✅ | |
| Connect Email (OAuth) | ✅ | ✅ | ✅ | ✅ | |
| Disconnect | ✅ | ✅ | ✅ | ✅ | |

> v2 Connect tab: **Google connect** (in-app), **Gmail / Microsoft mailer connect** (the server's browser flow at `<base>/auth/{google|microsoft}`, as v1 did — native iOS/macOS show "use the web app"), and **all disconnects**. Connecting a Microsoft *sign-in* is hosted-web only, as in v1 (MSAL popup); the native apps say to use the web app.

#### User Details — Two-Factor tab

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Enable Two-Factor Authentication | ✅ | ✅ | ✅ | ✅ | |
| Two-factor setup / verification | ✅ | ✅ | ✅ | ✅ | |
| Manage passkeys (list, add this device, remove) | ✅ | ❌ | 🟡 | | Add gated like passkey login (docs/passkeys.md); list and remove work wherever the server has the routes |

#### User Details — Notifications tab

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| All Events (master toggle) | ✅ | ✅ | ✅ | ✅ | |
| All Notifications (master toggle) | ✅ | ✅ | ✅ | ✅ | |
| User Logged In | ✅ | ✅ | ✅ | ✅ | |
| Task Assigned | ✅ | ✅ | ✅ | ✅ | |
| Disable Recurring Payment Notification | ✅ | ✅ | ✅ | ✅ | |
| E-Invoice Received | ✅ | ✅ | ✅ | ✅ | |
| Invoice Created | ✅ | ✅ | ✅ | ✅ | |
| Invoice Sent | ✅ | ✅ | ✅ | ✅ | |
| Invoice Viewed | ✅ | ✅ | ✅ | ✅ | |
| Invoice Late | ✅ | ✅ | ✅ | ✅ | |
| Payment Success | ✅ | ✅ | ✅ | ✅ | |
| Payment Failure | ✅ | ✅ | ✅ | ✅ | |
| Payment Manual | ✅ | ✅ | ✅ | ✅ | |
| Quote Created | ✅ | ✅ | ✅ | ✅ | |
| Quote Sent | ✅ | ✅ | ✅ | ✅ | |
| Quote Viewed | ✅ | ✅ | ✅ | ✅ | |
| Quote Approved | ✅ | ✅ | ✅ | ✅ | |
| Quote Expired | ✅ | ✅ | ✅ | ✅ | |
| Quote Rejected | ✅ | ✅ | ✅ | ✅ | |
| Credit Created | ✅ | ✅ | ✅ | ✅ | |
| Credit Sent | ✅ | ✅ | ✅ | ✅ | |
| Credit Viewed | ✅ | ✅ | ✅ | ✅ | |
| Purchase Order Created | ✅ | ✅ | ✅ | ✅ | |
| Purchase Order Sent | ✅ | ✅ | ✅ | ✅ | |
| Purchase Order Viewed | ✅ | ✅ | ✅ | ✅ | |
| Purchase Order Accepted | ✅ | ✅ | ✅ | ✅ | |
| Inventory Threshold | ✅ | ✅ | ✅ | ✅ | |

#### User Details — Preferences tab

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Theme (light / dark / system) | ✅ | ✅ | ✅ | ✅ | |
| Customizable presets (per light/dark colour overrides) | — | — | ✅ | ✅ | |
| App Language | ✅ | ✅ | ✅ | ✅ | |
| Accent Color | ✅ | ✅ | ✅ | ✅ | |

### Localization

#### Localization — Settings tab

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Currency | ✅ | ✅ | ✅ | ✅ | |
| Currency Format (symbol / position / decimals) | ✅ | ✅ | ✅ | ✅ | |
| Language | ✅ | ✅ | ✅ | ✅ | |
| Timezone | ✅ | ✅ | ✅ | ✅ | |
| Date Format | ✅ | ✅ | ✅ | ✅ | |
| Military / 24-hour time | ✅ | ✅ | ✅ | ✅ | |
| Rappen Rounding (Swiss) | ✅ | ✅ | ✅ | ✅ | |
| Decimal Comma | ✅ | ✅ | ✅ | ✅ | |
| First Month of the Year (fiscal start) | ✅ | ✅ | ✅ | ✅ | v2 now drives dashboard This/Last Year + report year grouping onto the fiscal year (was a stored-but-inert field); quarters stay calendar-aligned, matching React/v1 |
| First Day of the Week (week start) | ❌ | 🟡 | ✅ | ✅ | v1 dropdown is commented out + the value is unused; React has no such setting. v2 adds the control and honors it in dashboard chart weeks, report week grouping, and the date-range calendar grid |

#### Localization — Custom Labels tab

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Predefined label overrides (~40 keys: address, amount, balance, country, credit, date, description, discount, due date, email, hours, ID number, invoice, item, line total, paid to date, partial due, phone, PO number, product, quantity, quote, rate, statement, subtotal, surcharge, tax, terms, total, unit cost, valid until, VAT number, website, etc.) | ✅ | ✅ | ✅ | ✅ | |
|  ↳ overrides applied in-app (not just stored + sent to the server) | ✅ | 🟡 | ✅ | — | | invoiceninja/app#84. v2 applies the company's labels to every string in the app, following saves, syncs and company switches; withheld while the app shows another language than the company's (React applies them in any language). v1 applies them at the line-item table only. Server-rendered output (PDF, email, portal) honors the full set on all three |
| Free-form custom labels | ✅ | ✅ | ✅ | ✅ | |
| Country-specific label aliases | ✅ | ✅ | ✅ | ✅ | |

### Online Payments

#### Online Payments — General tab

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Auto Bill Standard Invoices | ✅ | ✅ | ✅ | ✅ | |
| Auto Bill Recurring Invoices | ✅ | ✅ | ✅ | ✅ | |
| Auto Bill On (dropdown) | ✅ | ✅ | ✅ | ✅ | |
| Use Available Payments | ✅ | ✅ | ✅ | ✅ | |
| Use Available Credits | ✅ | ✅ | ✅ | ✅ | |
| Configure Gateways (link) | ✅ | ✅ | ✅ | ✅ | |
| Payment setup card (gateways + payment types, with status) | — | — | ✅ | | |
| Admin Initiated Payments | ✅ | ✅ | ✅ | ✅ | |
| Client Initiated Payments | ✅ | ✅ | ✅ | ✅ | |
| Minimum Payment Amount | ✅ | ✅ | ✅ | ✅ | |
| Allow Over Payment | ✅ | ✅ | ✅ | ✅ | |
| Allow Under Payment | ✅ | ✅ | ✅ | ✅ | |
| Minimum Under Payment Amount | ✅ | ✅ | ✅ | ✅ | |
| Convert Currency | ✅ | ✅ | ✅ | ✅ | |
| One Page Checkout | ✅ | ✅ | ✅ | ✅ | |
| Unlock Invoice Documents After Payment | ✅ | ✅ | ✅ | ✅ | |

#### Online Payments — Defaults tab

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Default Payment Type | ✅ | ✅ | ✅ | ✅ | |
| Default Expense Payment Type | ✅ | ✅ | ✅ | ✅ | |
| Invoice Payment Terms | ✅ | ✅ | ✅ | ✅ | |
| Quote Valid Until | ✅ | ✅ | ✅ | ✅ | |
| Configure Payment Terms (link) | ✅ | ✅ | ✅ | ✅ | |

#### Payment Types

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Hide payment types the company never uses from the payment and expense Type pickers (`settings.hidden_payment_types`) | ✅ | ❌ | ✅ | | app#191; the selected value always shows. React: Payment Settings › Payment Types (`PaymentTypes.tsx`) |
| Rename a payment type (`settings.translations`, which the server prints on PDFs, the portal and emails) | ✅ | ❌ | ✅ | | React: Payment Settings › Payment Types › Rename (`RenamePaymentTypeModal.tsx`, 2026-11-26); FPX and Stripe Bank Transfer can't be renamed |

#### Online Payments — Emails tab

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Online Payment Email | ✅ | ✅ | ✅ | ✅ | |
| Manual Payment Email | ✅ | ✅ | ✅ | ✅ | |
| Mark Paid Payment Email | ✅ | ✅ | ✅ | ✅ | |
| Send Emails To (all contacts / primary) | ✅ | ✅ | ✅ | ✅ | |

### Tax Settings

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Invoice Tax Rates (0 / 1 / 2 / 3) | ✅ | ✅ | ✅ | ✅ | |
| Invoice Item Tax Rates (0 / 1 / 2 / 3) | ✅ | ✅ | ✅ | ✅ | |
| Expense Tax Rates (0 / 1 / 2 / 3) | ✅ | ✅ | ✅ | ✅ | |
| Inclusive Taxes toggle | ✅ | ✅ | ✅ | ✅ | |
| Tax Name (per rate) | ✅ | ✅ | ✅ | ✅ | |
| Tax Rate percentage (per rate) | ✅ | ✅ | ✅ | ✅ | |
| Calculate Taxes (auto / manual) | ✅ | ✅ | ✅ | ✅ | The setting itself; the document editor's side is the "Line item tax category" row — before it, v2 offered rate pickers the server's calculation overwrote |
| Seller Subregion (EU VAT) | ✅ | ✅ | ✅ | ✅ | |
| Reduced Rate (per region, when Calculate Taxes on) | ✅ | ✅ | ✅ | ✅ | |
| Tax rate CRUD (manage rate list) | ✅ | ✅ | ✅ | ✅ | 🟡 |

### Product Settings

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Track Inventory | ✅ | ✅ | ✅ | ✅ | |
| Stock Notifications | ✅ | ✅ | ✅ | ✅ | |
| Notification Threshold (when Stock Notifications on) | ✅ | ✅ | ✅ | ✅ | |
| Show Product Discount | ✅ | ✅ | ✅ | ✅ | |
| Show Product Cost | ✅ | ✅ | ✅ | ✅ | |
| Show Product Quantity | ✅ | ✅ | ✅ | ✅ | |
| Default Quantity | ✅ | ✅ | ✅ | ✅ | |
| Show Product Description | ✅ | ✅ | ✅ | ✅ | |
| Fill Products | ✅ | ✅ | ✅ | ✅ | |
| Update Products | ✅ | ✅ | ✅ | ✅ | |
| Convert Products | ✅ | ✅ | ✅ | ✅ | |
| Convert To (currency, when Convert Products on) | ❌ | ✅ | — | | Removed from v2 (2026-12): the server never reads `convert_rate_to_client` and React has no such choice; v2 always converts a filled product company → client, as React does |

### Task Settings

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Default Task Rate | ✅ | ✅ | ✅ | ✅ | |
| Default Task Description (overridable per group / client from server 5.14.2; a new task's description starts with the client → group → company value and follows the client until edited) | — | — | ✅ | | |
| Auto Start Tasks | ✅ | ✅ | ✅ | ✅ | |
| Show Task End Date | ✅ | ✅ | ✅ | ✅ | |
| Show Task Item Description | ✅ | ✅ | ✅ | ✅ | |
| Show Task Billable | ✅ | ✅ | ✅ | ✅ | |
| Round Tasks | ✅ | ✅ | ✅ | ✅ | |
| Rounding Direction (up / down, when Round Tasks on) | ✅ | ✅ | ✅ | ✅ | |
| Task Round To Nearest (preset seconds / custom) | ✅ | ✅ | ✅ | ✅ | |
| Round To Seconds (when "Custom" selected) | ✅ | ✅ | ✅ | ✅ | |
| Configure Statuses (link) | ✅ | ✅ | ✅ | ✅ | |
| Manage Tags (Settings → Tags; list / create / edit / recolor / archive, entity-type picker over all 14 tag-bearing types, admin-gated) | ✅ | — | ✅ | | Shown to every admin at company scope, whatever modules are on, as in React (it used to need Tasks or Projects) |
| Global tags (Settings → Tags: Global in the Type picker and the default, a Type field on New Tag, read-only on edit) | ✅ | — | ✅ | | A Global tag (`entity_type: global`) can go on any record; React's create defaults to it |
| Tags — a comma splits typed or pasted text into separate tags; a tag name can't contain one | ✅ | — | ✅ | | |
| Show Tasks Table | ✅ | ✅ | ✅ | | |
| Invoice Task Datelog | ✅ | ✅ | ✅ | ✅ | |
| Invoice Task Timelog | ✅ | ✅ | ✅ | ✅ | |
| Invoice Task Hours | ✅ | ✅ | ✅ | ✅ | |
| Invoice Task Item Description | ✅ | ✅ | ✅ | ✅ | |
| Invoice Task Project | ✅ | ✅ | ✅ | ✅ | |
| Project Location | ✅ | ✅ | ✅ | ✅ | |
| Lock Invoiced Tasks | ✅ | ✅ | ✅ | ✅ | |
| Add Documents to Invoice | ✅ | ✅ | ✅ | ✅ | |
| Show Tasks in Client Portal | ✅ | ✅ | ✅ | ✅ | |
| Tasks Shown in Portal | ✅ | ✅ | ✅ | ✅ | |

### Expense Settings

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Should Be Invoiced (default invoiceable) | ✅ | ✅ | ✅ | ✅ | |
| Mark Paid (default) | ✅ | ✅ | ✅ | ✅ | |
| Default Expense Payment Type | ✅ | ✅ | ✅ | ✅ | |
| Convert Currency | ✅ | ✅ | ✅ | ✅ | |
| Add Documents to Invoice | ✅ | ✅ | ✅ | ✅ | |
| Notify Vendor When Paid | ✅ | ✅ | ✅ | ✅ | |
| Expense Mailbox Active | ✅ | ✅ | ✅ | ✅ | |
| Expense Mailbox (email address) | ✅ | ✅ | ✅ | ✅ | |
| Inbound Mailbox — Allow Company Users | ✅ | ✅ | ✅ | ✅ | |
| Inbound Mailbox — Allow Vendors | ✅ | ✅ | ✅ | ✅ | |
| Inbound Mailbox — Allow Clients | ✅ | ✅ | ✅ | ✅ | |
| Inbound Mailbox — Whitelist | ✅ | ✅ | ✅ | ✅ | |
| Inbound Mailbox — Blacklist | ✅ | ✅ | ✅ | ✅ | |
| Inbound Mailbox — Allow Unknown | ✅ | ✅ | ✅ | ✅ | |
| Expense Mailbox — auto-forward recipe (Outlook steps, why Gmail can't yet, other apps) and a warning when forwarded mail would be dropped | — | — | ✅ | | `docs/expense-mailbox.md` |
| Enter Taxes | ✅ | ✅ | ✅ | ✅ | |
| Inclusive Taxes | ✅ | ✅ | ✅ | ✅ | |
| Configure Categories (link) | ✅ | ✅ | ✅ | ✅ | |

### Workflow Settings

#### Workflow Settings — Invoices tab

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Auto Email Invoice | ✅ | ✅ | ✅ | ✅ | |
| Stop on Unpaid | ✅ | ✅ | ✅ | ✅ | |
| Auto Archive Paid Invoices | ✅ | ✅ | ✅ | ✅ | |
| Auto Archive Cancelled Invoices | ✅ | ✅ | ✅ | ✅ | |
| Lock Invoices (off / when sent / when paid / end of month) | ✅ | ✅ | ✅ | ✅ | Enforced: client-side cascade computation hard-blocks edit entry (action menu + deep-link guard) + repo/outbox backstop; reason-specific dialog/banner |
| Global Tag Inheritance | ✅ | — | ✅ |  | Company-level toggle (`settings.global_tag_inheritance`), company scope only — server reads it via `Company::getSetting()`, no client/group cascade. Server applies the tag cascade on entity create (`BaseRepository`); client only persists the flag. App now surfaces tags on all 14 tag-bearing entities, so the inherited tags are visible across the board |

#### Workflow Settings — Quotes tab

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Auto Convert Quote | ✅ | ✅ | ✅ | ✅ | |
| Auto Archive Quote | ✅ | ✅ | ✅ | ✅ | |
| Use Quote Terms | ✅ | ✅ | ✅ | ✅ | |

### Account Management

#### Account Management — Plan

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Plan tier (Free / Pro / Enterprise) | ✅ | ✅ | ✅ | ✅ | |
| Free trial banner | ✅ | ✅ | ✅ | ✅ | |
| Plan expires-on date | ✅ | ✅ | ✅ | ✅ | |
| Hosted account billing — Billing History (pay / download plan invoices), payment methods, account-wide user list | ✅ | ❌ | ❌ | | Hosted billing app's `/api/client/account_management/*`, not the open-source server; v2 sends plan changes to the portal |
| Plan expiry read as the server does (UTC day + 23 h grace) — it read as expired a day early | ✅ | — | ✅ | | |
| Plan expired — pay-now footer in the sidebar (hosted owners, once `plan_expires` passes; React's banner opens its in-app Billing History) | ✅ | — | ✅ | | |
| Hosted — ask for the user's first and last name (once per launch; required before upgrading) | ✅ | — | ✅ | | |
| Days-left countdown | ✅ | ✅ | ✅ | ✅ | |
| Change Plan (action) | ✅ | ✅ | ✅ | ✅ | |
| Upgrade Plan (action) | ✅ | ✅ | ✅ | ✅ | |
| Free plan limits said up front (signup line; Plan card with live "3 of 5 clients used"; clients-list usage line; Upgrade dialog before a New client the server would refuse; an account over the cap told its clients are kept; the `limit_clients` 422 with Upgrade; a hosted trial's end) | ❌ | ❌ | ✅ | | |
| Pro/Enterprise gating: advanced-settings banner + field disable | ✅ | ✅ | ✅ | ✅ | |
| Pro/Enterprise gating: sidebar lock icons + search-result tier chips | ✅ | — | ✅ | ✅ | |
| Pro/Enterprise gating: trial-aware (trialing users keep paid features) | ✅ | ✅ | ✅ | ✅ | |
| Self-hosted license state (White labeled vs Free) | ✅ | 🟡 | ✅ | | |
| Pro/Enterprise gating: single source of truth (`domain/plan_gate.dart`) | — | — | ✅ | ✅ | |
| Reports gated at Pro on hosted (banner; nothing runs; Export / Email / Schedule disabled) | ✅ | ✅ | ✅ | ✅ | |
| Document/attachment upload gated at Enterprise on hosted (paid; a trial does not attach, as the server has it) | ✅ | ✅ | ✅ | ✅ | |
| E-invoice settings gated at Enterprise on hosted | ✅ | — | ✅ | ✅ | |
| E-invoicing settings at company level only; PEPPOL hidden for self-hosted companies in France | ✅ | — | ✅ | | |
| State-aware upgrade copy (trial / trialing / expired-renew / upgrade) | ✅ | ✅ | ✅ | ✅ | |
| Hosted upgrade via App Store / Play IAP (Windows / Linux / web → portal; macOS is a store-billing build) | — | ✅ | ✅ | ✅ | Built; off at launch (no purchase UI until the hosted billing turns purchases on) |
| Manage an App Store subscription in-app (the App Store subscriptions page on iOS and macOS, Play's on Android) | — | — | ✅ | | |
| Store build launches without in-app purchases: no Upgrade / Buy / Restore, trial or "upgrade elsewhere" copy until the hosted config sells to the account; plan-gated prompts name the plan, limits stay stated, Manage subscription stays (desktop / web / F-Droid unchanged) | — | — | ✅ | | docs/in-app-purchases.md |
| Move a Legacy-app Google Play subscription to the new app (the purchase sheet says the Legacy one is cancelled and its unused time refunded; Android only) | — | — | 🟡 | | App side done; the hosted config's `replaces_v1_play` is in admin-module#39 (f671a3f, S8), and the app fails closed until that deploys with `NINJA_IAP_PLAY_MIGRATION_REFUND` on |
| Purchase sheet disclosure (each plan's name, billing period and price, the store's auto-renew and cancel terms, privacy policy and terms links) | — | 🟡 | ✅ | | v1 shows Apple's renewal text and a terms link |
| Store purchases delivered from app start (renewals, approvals and interrupted purchases; Restore on the Plan tab) | — | ❌ | ✅ | | |
| Privacy policy and terms of service links in the app (sign-up, About, purchase sheet) | ✅ | ✅ | ✅ | | |
| `premium_business_plus` / `white_label` treated as full paid tiers | — | — | ✅ | ✅ | |
| Trial-expires-soon urgent footer (≤3 days) | ✅ | ✅ | ✅ | ✅ | |
| Purchase License (self-hosted white label) | ✅ | ✅ | ✅ | ✅ | Hidden on store builds |
| Apply License (redeem key) | ✅ | ✅ | ✅ | ✅ | Hidden on store builds |
| Renew a lapsed white-label license | — | — | ✅ | | |
| Purchase White Label CTA in shell chrome (self-hosted, unlicensed, admin) | ✅ | ✅ | ✅ | | Hidden on store builds |

#### Account Management — Overview

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Account ID (read-only) | ✅ | ✅ | ✅ | ✅ | |
| Account email (read-only) | ✅ | ✅ | ✅ | ✅ | |
| Set Default Company | ✅ | ✅ | ✅ | ✅ | |
| Make the self-hosted server open Invoice Ninja Web, and Switch back (`set_react_as_default_ap`; owner / admin, not white-labeled; confirmed; web offers a reload) | ❌ | 🟡 | ✅ | | v1 sets it, no way back |
| Activate / deactivate company | ✅ | ✅ | ✅ | ✅ | |
| Enable PDF Markdown | ✅ | ✅ | ✅ | ✅ | |
| Enable Email Markdown | ✅ | ✅ | ✅ | ✅ | |
| Include Drafts in lists | ✅ | ✅ | ✅ | ✅ | |
| Include Deleted in lists | ✅ | ✅ | ✅ | ✅ | |
| Force Full Sync | ✅ | ✅ | ✅ | ✅ | |

#### Account Management — Enabled Modules

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Module toggles (invoices, recurring, quotes, credits, projects, tasks, vendors, POs, expenses, recurring expenses) | ✅ | ✅ | ✅ | ✅ | |

#### Account Management — Integrations

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Google Analytics Tracking ID | ✅ | ✅ | ✅ | ✅ | |
| Matomo Site ID | ✅ | ✅ | ✅ | ✅ | |
| Matomo URL | ✅ | ✅ | ✅ | ✅ | |
| API Tokens (CRUD) | ✅ | ✅ | ✅ | ✅ | |
| API Tokens — show / copy a saved token's full value on Edit (fetched from `GET /tokens/{id}`, never stored), plus a copyable Endpoint row | ✅ | 🟡 | ✅ | | |
| API Webhooks (CRUD) | ✅ | ✅ | ✅ | ✅ | |
| API Webhooks — several events on a new webhook, saved as one webhook each | ❌ | ❌ | ✅ | | invoiceninja#12030; the server's webhook has one event |
| API Docs (link) | ✅ | ✅ | ✅ | ✅ | |
| Zapier integration | ✅ | ✅ | ✅ | ✅ | |
| More from Invoice Ninja: WordPress plugin link (admins on Pro / Enterprise / self-hosted, plus a setup card on API Tokens) and Chrome extension link (desktop Chrome, never native macOS / iOS; also on Task Settings) — `docs/companion-apps.md` | — | — | ✅ | | |
| QuickBooks integration | ✅ | ❌ | ✅ | ✅ | |
| QuickBooks — sync directions (client, invoice, product, payment: the four the server keeps) + import + income account, Automatic Taxes read-only | ✅ | ❌ | ✅ | | |
| QuickBooks — invoice tab: sync status + Check Record / Force Link / Force Pull / Force Push | ✅ | — | ✅ | | |

#### Account Management — Security

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Password Timeout | ✅ | ✅ | ✅ | ✅ | |
| Web Session Timeout | ✅ | ✅ | ✅ | ✅ | |
| Require Password with Social Login | ✅ | ✅ | ✅ | ✅ | |
| End All Sessions (action) | ✅ | ✅ | ✅ | ✅ | |

#### Account Management — Referral

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Referral Program (enable) | ✅ | ✅ | ✅ | ✅ | |
| Referral Code (read / copy) | ✅ | ✅ | ✅ | ✅ | |
| Hidden on self-hosted | ✅ | 🟡 | ✅ | | |

#### Account Management — Danger Zone

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Purge Data (clear all company data) | ✅ | ✅ | ✅ | ✅ | |
| Delete Company | ✅ | ✅ | ✅ | ✅ | |
| Cancel Account (close account entirely) | ✅ | ✅ | ✅ | ✅ | |
| Cancel Account: why are you leaving, from a reason list with a detail box (asked only when the account itself goes) | ❌ | 🟡 | ✅ | | React's box is never sent (its delete posts `{}`); v1 sends free text |
| Delete note for a plan billed in a store (names only this build's store; Manage subscription on store builds) | — | — | ✅ | | |

### Backup & Restore

#### Backup & Restore — Backup tab

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Backup (email download link) | ✅ | ✅ | ✅ | ✅ | |

#### Backup & Restore — Restore tab

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Restore (.zip upload) | ✅ | 🟡 | ✅ | ✅ | |
| Export (action) | ✅ | 🟡 | ✅ | ✅ | |
| Import Settings (file upload) | ✅ | ❌ | ✅ | ✅ | |
| Import Data (file upload) | ✅ | 🟡 | ✅ | ✅ | |
| Company Backup File (display) | ✅ | 🟡 | ✅ | ✅ | |

### Import & Export

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Import — CSV (per-entity column mapping) | ✅ | 🟡 | ✅ | ✅ | |
| Import — third-party (FreshBooks / Invoice2Go / Invoicely / Wave / Zoho / QuickBooks backup) | ✅ | ✅ | 🟡 | ✅ | FreshBooks and Wave moved into Switch to Invoice Ninja; Zoho, Invoicely and Invoice2go under its Another app; the QuickBooks backup type (no producer) is not offered |
| Switch to Invoice Ninja (slice 1): pick a source, FreshBooks and Wave uploaded through the server's importers (files recognised and counted on the device), Check with the client cap and the reminders note, Import into a new company, Result with next steps and what arrived read back | — | — | ✅ | | Skip reminders and the import's live status wait on a server release (`ServerFeatures.importStatusAndSkipReminders` is null); QuickBooks opens today's screen (its tile only on paid hosted or self-hosted); docs/switching-from-another-app.md |
| Switch to Invoice Ninja (slice 2): Xero (contacts, sales invoices, products and services) and FreshBooks' items and expenses through the server's generic CSV (`preimport` + `import` with a `column_map`, React's shapes), every file in one preimport and one import (the server runs them in one job), each map proposed from the export's known columns and the server's hints and reviewed on Check ("Matched 9 of 11 columns", an unmatched required field blocks Import; Xero credit notes, voided and taxed invoices named), after FreshBooks' own import; each part's outcome on Result | — | — | 🟡 | | Xero is hidden (`kSwitchXeroReady`) until it is run end to end against a real server; Xero contacts have no supplier column, so suppliers come over as clients; FreshBooks' items and expenses export columns are unverified, so the user marks those files (Import as products / expenses); docs/switching-from-another-app.md |
| Import — company migration (.zip) | ✅ | ✅ | ✅ | ✅ | |
| Export — CSV (per-entity, date-range filter) | ✅ | ✅ | ✅ | ✅ | |
| Export — `All time` date range, the default once a date column is chosen | ✅ | — | ✅ | | |
| Export — CSV options (attach documents, include deleted) | ❌ | ✅ | ✅ | ✅ | |

### Device Settings

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Theme (light / dark / system, local) | — | ✅ | ✅ | ✅ | |
| Theme, palette and custom colours follow you to your other devices (synced with the account; the accent stays per company) | ✅ | ❌ | ✅ | | |
| Private notes colour: the callout on a record and in the editor in amber, blue, green or red, each a status tone legible in every light and dark palette (Device Settings → Appearance; on this device, like text size) | — | — | ✅ | | Beta feedback: v1's blue back, and a choice |
| Font Size (text scale, local) | — | ✅ | ✅ | ✅ | |
| Density — Normal / Compact for entity lists, record screens and the dashboard, for more on screen (local; Device Settings, and offered in the first-run Welcome) | — | — | ✅ | | |
| Scroll bars on desktop and desktop web — a bolder thumb that grows with a track under the pointer, the wide table's row bar on the card's edge, and an Always Show Scroll Bars switch (local, off by default; touch unchanged) | — | — | ✅ | | |
| Show seconds — adds seconds to the kanban cards' timers, durations past a day and time-entry start / end times (local, off by default; running timers always tick seconds) | — | — | ✅ | | |
| Downloads folder — a desktop Download is saved straight into it, with the path and an Open action in the toast; Windows / Linux can choose the folder, macOS shows Downloads read-only (local) | — | ✅ | ✅ | | |
| Biometric Authentication toggle | — | ✅ | ✅ | ✅ | |
| Lock after inactivity — Never / 1 / 5 / 15 / 30 / 60 minutes (local; asks the device's own authentication before turning on; hidden where the device has none — Linux, web) | — | — | ✅ | | `docs/soft-lock.md` |
| Confirm actions — "Are you sure?" before Approve / Mark Sent / Cancel / Send Now / Archive / Delete etc. (local, on by default) | — | — | ✅ | | |
| After Saving — Save keeps an edit screen open (Edit Record) or goes to the record (View Record); automatic is Edit Record on a tablet or desktop and View Record on a phone; an action's save (Mark Sent, Email, …) always goes to the record (local; React always stays, v1's setting was desktop-only, invoiceninja/app#202) | ✅ | ✅ | ✅ | | |
| Print After Saving — a Save of an invoice, quote, credit, recurring invoice or purchase order also prints it, after the save and before After Saving's navigation (local, off by default) | — | — | ✅ | | |
| After Emailing an Invoice (desktop) — once the server has sent an invoice this computer emailed (bulk: each one; queued offline: when it is sent), print it to a printer chosen once with no dialog (the print dialog when none is chosen or it is gone) and / or save its PDF to a chosen folder as `<number>.pdf`, never overwriting; macOS keeps the folder with a security-scoped bookmark (local, off by default) | — | — | ✅ | | |
| Sync (pushes queued edits, re-downloads, shows last-updated) | — | ✅ | ✅ | ✅ | ✅ |
| Contacts sync — push client contacts to the device address book, under a label, with an All / Assigned-to-me scope (mobile only, local, off by default) | — | — | ✅ | | |
| Phone numbers — tap to call / Message, an optional confirm, and an outside-business-hours warning in the contact's timezone (local; tap-to-call defaults on for touch, off on desktop). Also gates the billing-doc header and list-row call buttons | — | — | ✅ | | |
| Hide unverified users — keep people with no sign-in evidence out of Assigned User fields, with a live count of who is affected (local, off by default) | — | — | ✅ | | |
| Dashboard — hide empty panels (local; on by default on phones, off on tablets / desktop; also in the dashboard's Customize → Panels) | — | — | ✅ | | |
| Signing out keeps this device's look and feel (theme, colours, language, font size, list density, keyboard shortcuts, sidebar, status tabs, phone numbers) and forgets the account's own choices (menu, counters, Tasks layout, dashboard, users, contacts sync, confirm actions) | — | — | ✅ | | |

---

## Settings — Advanced

Field-level breakdown of every option under each advanced settings panel. Source of truth for v2: `lib/ui/features/settings/settings_search_catalog.dart` and per-screen `kFooSearchKeys` constants.

### Invoice Design

#### Invoice Design — General Settings tab

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Invoice Design (template picker) | ✅ | ✅ | ✅ | ✅ | |
| Quote Design | ✅ | ✅ | ✅ | ✅ | |
| Credit Design | ✅ | ✅ | ✅ | ✅ | |
| Purchase Order Design | ✅ | ✅ | ✅ | ✅ | |
| Delivery Note Design | ✅ | ✅ | ✅ | ✅ | |
| Statement Design | ✅ | ✅ | ✅ | ✅ | |
| Payment Receipt Design | ✅ | ✅ | ✅ | ✅ | |
| Payment Refund Design | ✅ | ✅ | ✅ | ✅ | |
| "Update all records" on design change → POST /designs/set/default (all scopes: company / group / client) | ✅ | ✅ | ✅ | | |
| Page Layout (portrait / landscape) | ✅ | ✅ | ✅ | ✅ | |
| Page Size (A4 / Letter / etc.) | ✅ | ✅ | ✅ | ✅ | |
| Font Size | ✅ | ✅ | ✅ | ✅ | |
| Logo Size | ✅ | ✅ | ✅ | ✅ | |
| Primary Font | ✅ | ✅ | ✅ | ✅ | |
| Secondary Font | ✅ | ✅ | ✅ | ✅ | |
| Primary Color | ✅ | ✅ | ✅ | ✅ | |
| Secondary Color | ✅ | ✅ | ✅ | ✅ | |
| Show Paid Stamp | ✅ | ✅ | ✅ | ✅ | |
| Show Shipping Address | ✅ | ✅ | ✅ | ✅ | |
| Share Invoice Quote Columns | ✅ | ✅ | ✅ | ✅ | |
| Empty Columns (hide / show) | ✅ | ✅ | ✅ | ✅ | |
| Page Numbering | ✅ | ✅ | ✅ | ✅ | |
| Page Numbering Alignment | ✅ | ✅ | ✅ | ✅ | |
| Invoice Embed Documents | ✅ | ✅ | ✅ | ✅ | |

#### Invoice Design — PDF Variable tabs

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Client Details columns | ✅ | ✅ | ✅ | ✅ | |
| Company Details columns | ✅ | ✅ | ✅ | ✅ | |
| Company Address columns | ✅ | ✅ | ✅ | ✅ | |
| Invoice Details columns | ✅ | ✅ | ✅ | ✅ | |
| Quote Details columns | ✅ | ✅ | ✅ | ✅ | |
| Credit Details columns | ✅ | ✅ | ✅ | ✅ | |
| Vendor Details columns | ✅ | ✅ | ✅ | ✅ | |
| Purchase Order Details columns | ✅ | ✅ | ✅ | ✅ | |
| Product Columns selector | ✅ | ✅ | ✅ | ✅ | |
| Quote Product Columns selector | ✅ | ✅ | ✅ | ✅ | |
| Task Columns selector | ✅ | ✅ | ✅ | ✅ | |
| Total Fields selector | ✅ | ✅ | ✅ | ✅ | |
| Reset field list to default — per tab, restores backend `getEntityVariableDefaults` | — | — | ✅ | | |
| Tag variables on PDFs (the line items' `$product.tags` / `$task.tags` only, across the line-item column tabs and the custom-design editor autocomplete; opt-in, not default-selected. `$client.tags`, `$company.tags` and the document tags exist only in the server's preview mock, so a real PDF printed the shorter variable plus `.tags`: not offered) | ❌ | ❌ | ✅ | | |
| Custom Designs (CRUD: header / body / footer / includes / product / task) | ✅ | ✅ | ✅ | ✅ | |
| Custom design editor — live PDF preview of in-progress design | ✅ | ❌ | ✅ | ✅ | |
| Custom design editor — syntax-highlighted code editor + line numbers | ✅ | ❌ | ✅ | ✅ | |
| Custom design editor — tabbed sections + per-section help | ✅ | ❌ | ✅ | ✅ | |
| Custom design editor — start-from (built-in / custom / blank) | ✅ | 🟡 | ✅ | ✅ | |
| Custom design editor — "Edit a copy" of a built-in | ✅ | ❌ | ✅ | ✅ | |
| Custom design editor — variables reference (tap to insert) | ✅ | ❌ | ✅ | ✅ | |
| Custom design — import / export design JSON | ✅ | ❌ | ✅ | ✅ | |
| Custom design editor — inline 422 Twig/HTML error per section | ✅ | ❌ | ✅ | ✅ | |
| Custom design editor — unsaved-changes guard + "used for" warning | 🟡 | 🟡 | ✅ | ✅ | |
| **WYSIWYG invoice designer** — three-pane drag/drop builder | ❌ | ❌ | ✅ | — | React: only on unmerged branches (`invoice-designer`, `designer-2.0`), not develop or main (checked 2026-12-15) |
| WYSIWYG — block types (logo, info blocks, products table, totals, text, divider, spacer, etc.). The Tasks table is withheld in v2 until the server can print one (`BACKEND.md`) | ❌ | ❌ | ✅ | — | |
| WYSIWYG — free-position grid canvas (any x / y / height). v2 dropped it: the server prints rows and never reads `x` or `h` (`docs/invoice-designer.md`) | ❌ | ❌ | — | — | |
| WYSIWYG — row canvas: a scrolling true-size page (size, orientation, margins, font), rows drawn as the server prints them, empty space as gap cells | — | ❌ | ✅ | — | |
| WYSIWYG — drag from the palette or the page to a new row or beside a block, with an insertion bar, edge auto-scroll, long-press drag on touch | ❌ | ❌ | ✅ | — | |
| WYSIWYG — corner + edge resize handles (height included). v2: width handles on every boundary in a row; a block's height is its content's, as in the PDF | ❌ | ❌ | — | — | |
| WYSIWYG — width handles on row boundaries, gap cells included (12-column snap, per-block minimums) | — | ❌ | ✅ | — | |
| WYSIWYG — ghost preview + alignment guides during drag (free grid only; v2 shows an insertion bar instead) | ❌ | ❌ | — | — | |
| WYSIWYG — undo/redo with Cmd-Z / Cmd-Shift-Z + Cmd-S; covers property and page-setting edits, one step per gesture; deleting a block offers Undo | ❌ | ❌ | ✅ | — | |
| WYSIWYG — keyboard: arrows move the selection, Alt+arrows move the block, Shift+←/→ change width, Enter edits text, Delete / Esc / ⌘D — all standing down while a property field has focus | — | ❌ | ✅ | — | |
| WYSIWYG — fix-overlaps toolbar action (rows cannot overlap, so v2 has nothing to fix) | ❌ | ❌ | — | — | |
| WYSIWYG — server-PDF live preview button | ❌ | ❌ | ✅ | — | |
| WYSIWYG — type-specific property editors (text / info / table / total / image / logo) | ❌ | ❌ | ✅ | — | |
| WYSIWYG — document settings panel (page layout / size / margins / fonts) | ❌ | ❌ | ✅ | — | |
| WYSIWYG — phone outline: rows as reorderable cards that keep their side-by-side blocks, same block menu as the canvas | — | ❌ | ✅ | — | |
| WYSIWYG — tablet layout: canvas full width, palette as an Add block sheet, property panel as a drawer | — | ❌ | ✅ | — | |
| WYSIWYG — Twig coexistence banner on legacy custom designs | ❌ | ❌ | ✅ | — | |
| WYSIWYG — Pro gate (Save disabled for free users) | ❌ | ❌ | ✅ | — | |
| WYSIWYG — export design JSON (copy to clipboard or download .json file) | ❌ | ❌ | ✅ | — | |
| WYSIWYG — Total block keepTogether page-break switch | ❌ | ❌ | ✅ | — | |
| WYSIWYG — import design JSON from the WYSIWYG toolbar (overwrite-confirm) | ❌ | ❌ | ✅ | — | |
| WYSIWYG — free-user PDF preview watermark | ❌ | ❌ | ✅ | — | |
| WYSIWYG — Total block-level alignment (left/center/right table positioning) | ❌ | ❌ | ✅ | — | |
| WYSIWYG — Total block-level fontSize default | ❌ | ❌ | ✅ | — | |
| WYSIWYG — document `embedDocuments` toggle | ❌ | ❌ | ✅ | — | |
| WYSIWYG — document `hideEmptyColumns` toggle | ❌ | ❌ | ✅ | — | |
| WYSIWYG — top bar packs design name + actions on one row (tablet+) | ❌ | ❌ | ✅ | — | |
| WYSIWYG — table columns reorder + delete | ❌ | ❌ | ✅ | — | |
| WYSIWYG — total items reorder + show/hide | ❌ | ❌ | ✅ | — | |
| WYSIWYG — info-block fieldConfigs reorder + hideIfEmpty toggle | ❌ | ❌ | ✅ | — | |
| WYSIWYG — image / logo source + maxWidth + align + objectFit | ❌ | ❌ | ✅ | — | |
| WYSIWYG — table column add (catalog picker) + remove | ❌ | ❌ | ✅ | — | |
| WYSIWYG — image upload (base64 → properties.source) | ❌ | ❌ | ✅ | — | |
| WYSIWYG — variable picker for info-block fieldConfigs | ❌ | ❌ | ✅ | — | |
| WYSIWYG — starter gallery with page thumbnails (Blank / Standard / Bold / Minimal / Quote-friendly), and Replace layout from the builder | ❌ | ❌ | ✅ | — | |
| WYSIWYG — real QR rendering via `qr_flutter` | ❌ | ❌ | ✅ | — | |
| WYSIWYG — Google Fonts loading for `documentSettings.primaryFont`/`secondaryFont` | ❌ | ❌ | ✅ | — | |
| WYSIWYG — `design.blocks` + `documentSettings` schema round-trip | ❌ | ❌ | ✅ | — | |
| WYSIWYG — per-row inline expansion (Info / Total / Table rows expand with chevron) | ❌ | ❌ | ✅ | — | |
| WYSIWYG — `CellTypographyEditor` sub-cards (labelStyle / valueStyle on field configs + table columns) | ❌ | ❌ | ✅ | — | |
| WYSIWYG — renderer cascade applies nested `labelStyle` / `valueStyle` on the canvas | ❌ | ❌ | ✅ | — | |
| WYSIWYG — `$..._label` token map translates row labels (`$subtotal_label` → "Subtotal") | ❌ | ❌ | ✅ | — | |
| WYSIWYG — QR code 5-preset picker (payment link / SEPA / Swiss / SPC / Verifactu) | ❌ | ❌ | ✅ | — | |
| WYSIWYG — block-level styling (lineHeight, padding, title sub-group, border editors) | ❌ | ❌ | ✅ | — | |
| WYSIWYG — desktop drag-and-drop image upload (`desktop_drop`) | — | ❌ | ✅ | — | |
| WYSIWYG — text-content 300 ms debounce on the canvas | ❌ | ❌ | ✅ | — | |
| WYSIWYG — table border width clamped to `[0, 20]` + page margins/padding clamped to `[0, 500]` | ❌ | ❌ | ✅ | — | |
| WYSIWYG — a saved visual design reopens in the builder (`Visual` pill in the list); Save keeps the builder open | ❌ | ❌ | ✅ | — | |
| WYSIWYG — a new visual design applies to invoices, quotes, credits and purchase orders, with an Applies-to control | ❌ | ❌ | ✅ | — | |
| WYSIWYG — block menu (⋮ / right-click): move up / down, join the row above / below, own row, position left / centre / right, wider / narrower, duplicate, delete | — | ❌ | ✅ | — | |
| WYSIWYG — row grip: drag a whole row, duplicate / delete it, remove its gaps | — | ❌ | ✅ | — | |
| WYSIWYG — property panel in two tabs (Block / Page), colour picker (in this design / company colours / custom), steppers with presets, margins as one inset with presets | ❌ | ❌ | ✅ | — | |
| WYSIWYG — searchable variable picker showing each field's value, with the company's own custom-field names | ❌ | ❌ | ✅ | — | |
| WYSIWYG — the page is filled in with one of the company's recent invoices (picker under the canvas), and the server preview renders the same invoice | — | ❌ | ✅ | — | |
| WYSIWYG — preview in place of the canvas (Design / Preview switch), document type remembered, Retry on failure | ❌ | ❌ | ✅ | — | |
| WYSIWYG — layout suggestions (no line items, no totals, two totals, logo without a company logo), with one-press fixes | — | ❌ | ✅ | — | |
| WYSIWYG — "Use this design for…" (sets the default design per document type, optionally existing documents) and a Used-for indicator | — | ❌ | ✅ | — | |
| WYSIWYG — fields written by another client (`customCss`, `region`, `builderGridVersion`, unknown block types) survive a save | — | ❌ | ✅ | — | |
| WYSIWYG — custom CSS field (Page → Advanced) | ❌ | ❌ | ✅ | — | |
| Custom designs — Show archived, with Restore | ✅ | ❌ | ✅ | — | |
| Design pickers offer what the server uses: statement templates (stored as `client`), template-only delivery notes / receipts / refunds, a saved value the server ignores flagged "Not used" | ✅ | ❌ | ✅ | | docs/settings-screens.md |
| Custom designs — Import design keeps a template a template (`is_template`) | ✅ | ✅ | ✅ | | |

#### Template gallery (invoiceninja.org)

Shown only once the new invoiceninja.org serves the gallery API (docs/template-gallery.md).

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Gallery — browse by the gallery's categories, search, sort (Popular / Newest), paged cards with official previews | ❌ | — | ✅ | | |
| Gallery — Sets category | ❌ | — | 🟡 | | Needs `GET /sets` on the gallery API |
| Gallery — item detail: previews, Works for (with where in the app), Adapts to you, About, version, Requires, set, report a problem | ❌ | — | ✅ | | About and Fields show once the API serves them |
| Gallery — set page | ❌ | — | ✅ | | |
| Gallery — Add: by-hand steps with Copy design code (email / portal styles, a server without the import, one that can't reach the gallery) | ❌ | — | ✅ | | |
| Gallery — Add: the server imports by ID (an item or a set) into Custom Designs: name-clash warning, added / partly added / refused, no answer (check before retrying), older server or unreachable gallery → by hand, new designs fetched into the pickers | ❌ | — | ✅ | | invoiceninja/invoiceninja#13552; no undo, levels or Use it for (the server keeps nothing) |
| Gallery — entry points: Custom Designs (intro row, New design chooser, empty list), Find more under each design picker, Email Design, Client Portal › Customize | ❌ | — | ✅ | | |
| Gallery — deep links `/app/gallery/<id>` and `/app/gallery/set/<s-id>` (the website's Add) open the item or set behind the auth and company gate | ❌ | — | ✅ | | docs/deep-links.md |
| Gallery — Import design takes a template ID, a gallery link (parsed, never fetched) or the website's design code | ❌ | — | ✅ | | |
| Gallery — Share to gallery (custom design menu, Email Design, Client Portal CSS): privacy check with placeholder fixes, the gallery's rules shown in the app, finish on invoiceninja.org | ❌ | — | ✅ | | |
| Gallery — Share my look (a set) | ❌ | — | ❌ | | Needs set drafts on the gallery API |

### Custom Fields

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Company custom fields (4 slots: label + type) | ✅ | ✅ | ✅ | ✅ | |
| Client custom fields (4 slots) | ✅ | ✅ | ✅ | ✅ | |
| Contact custom fields (4 slots) | ✅ | ✅ | ✅ | ✅ | |
| Location custom fields (4 slots) | ✅ | ✅ | ✅ | ✅ | |
| Product custom fields (4 slots) | ✅ | ✅ | ✅ | ✅ | |
| Invoice custom fields (4 slots) | ✅ | ✅ | ✅ | ✅ | |
| Invoice surcharge custom fields (4 slots, with Charge taxes toggle) | ✅ | ✅ | ✅ | ✅ | |
| Payment custom fields (4 slots) | ✅ | ✅ | ✅ | ✅ | |
| Project custom fields (4 slots) | ✅ | ✅ | ✅ | ✅ | |
| Task custom fields (4 slots) | ✅ | ✅ | ✅ | ✅ | |
| Vendor custom fields (4 slots) | ✅ | ✅ | ✅ | ✅ | |
| Vendor contact custom fields (4 slots) | ✅ | ✅ | ✅ | ✅ | |
| Expense custom fields (4 slots) | ✅ | ✅ | ✅ | ✅ | |
| User custom fields (4 slots) | ✅ | ✅ | ✅ | ✅ | |
| Custom field types (single line / multi line / switch / date / dropdown) | ✅ | ✅ | ✅ | ✅ | |
| Module-gated tabs (hide Tasks / Vendors / Expenses / Projects when module disabled) | — | ✅ | ✅ | ✅ | |
| Non-Pro plan banner with upgrade link | ✅ | — | ✅ | ✅ | |
| 422 field errors → auto-jump to offending tab | — | — | ✅ |  | |

### Generated Numbers

#### Generated Numbers — Global

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Number Padding (digits) | ✅ | ✅ | ✅ | ✅ | |
| Number Counter (shared / per-entity) | ✅ | ✅ | ✅ | ✅ | |
| Recurring Prefix | ✅ | ✅ | ✅ | ✅ | |
| Reset Counter (frequency) | ✅ | ✅ | ✅ | ✅ | |

#### Generated Numbers — Per entity

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| File Names — PDF / e-invoice file name pattern per document type, presets, simplified names (shown once the server supports it, invoiceninja/invoiceninja#13474) | — | — | ✅ | | |
| Client Number — pattern + counter + reset | ✅ | ✅ | ✅ | ✅ | |
| Invoice Number — pattern + counter + reset | ✅ | ✅ | ✅ | ✅ | |
| Recurring Invoice Number | ✅ | ✅ | ✅ | ✅ | |
| Quote Number — pattern + counter + reset | ✅ | ✅ | ✅ | ✅ | |
| Credit Number — pattern + counter + reset | ✅ | ✅ | ✅ | ✅ | |
| Payment Number — pattern + counter + reset | ✅ | ✅ | ✅ | ✅ | |
| Project Number — pattern + counter + reset | ✅ | ✅ | ✅ | ✅ | |
| Task Number — pattern + counter + reset | ✅ | ✅ | ✅ | ✅ | |
| Vendor Number — pattern + counter + reset | ✅ | ✅ | ✅ | ✅ | |
| Purchase Order Number | ✅ | ✅ | ✅ | ✅ | |
| Expense Number — pattern + counter + reset | ✅ | ✅ | ✅ | ✅ | |
| Recurring Expense Number | ✅ | ✅ | ✅ | ✅ | |

### Client Portal

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Client Portal (enable / disable) | ✅ | ✅ | ✅ | ✅ | |
| Dashboard (show in portal) | ✅ | ✅ | ✅ | ✅ | |
| Portal Mode (iframe / domain / subdomain) | ✅ | ✅ | ✅ | ✅ | |
| Subdomain | ✅ | ✅ | ✅ | ✅ | |
| Subdomain availability check (debounced) | ✅ | ✅ | ✅ | ✅ | |
| Domain (custom) | ✅ | ✅ | ✅ | ✅ | |
| Login URL display | ✅ | ✅ | ✅ | ✅ | |
| Client Document Upload | ✅ | ✅ | ✅ | ✅ | |
| Vendor Document Upload | ✅ | ✅ | ✅ | ✅ | |
| Accept Purchase Order Number | ✅ | ✅ | ✅ | ✅ | |
| Mobile Version | ✅ | ✅ | ✅ | ✅ | |
| Preference Product Notes For HTML View | ✅ | — | ✅ | ✅ | |
| Enable Client Profile Update | ✅ | ✅ | ✅ | ✅ | |
| Terms of Service / Privacy Policy | ✅ | ✅ | ✅ | ✅ | |
| Client Registration | ✅ | ✅ | ✅ | ✅ | |
| Registration Fields (20-field hide / optional / require matrix) | ✅ | ✅ | ✅ | ✅ | |
| Registration URL display | ✅ | ✅ | ✅ | ✅ | |
| Enable Portal Password | ✅ | ✅ | ✅ | ✅ | |
| Sign In With Contact Links (`enable_portal_key_login`, company-only, asks before turning on; shown only where the server enforces it) | ❌ | ✅ | ✅ | | |
| Email a Code for Older Links (`portal_link_otp_after_days`, company-only) | ❌ | ✅ | ✅ | | |
| Contact-links-changed notice (one-time, per company, admins; the web app gets one with the server release) | ❌ | — | ✅ | | |
| Show Accept Invoice Terms | ✅ | ✅ | ✅ | ✅ | |
| Show Accept Quote Terms | ✅ | ✅ | ✅ | ✅ | |
| Require Invoice Signature | ✅ | ✅ | ✅ | ✅ | |
| Require Quote Signature | ✅ | ✅ | ✅ | ✅ | |
| Require Purchase Order Signature | ✅ | ✅ | ✅ | ✅ | |
| Signature on PDF | ✅ | ✅ | ✅ | ✅ | |
| Messages (welcome message editor) | ✅ | ✅ | ✅ | ✅ | |
| Header (HTML editor) | ✅ | ✅ | ✅ | ✅ | |
| Footer (HTML editor) | ✅ | ✅ | ✅ | ✅ | |
| Custom CSS | ✅ | ✅ | ✅ | ✅ | |
| Custom JavaScript | ✅ | ✅ | ✅ | ✅ | |

### Email Settings

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Send From Gmail | ✅ | ✅ | ✅ | ✅ | |
| Microsoft / Outlook OAuth | ✅ | ✅ | ✅ | ✅ | Hosted only, as in React (a self-hosted company already on it still sees it, to move off it) |
| Postmark API key | ✅ | ✅ | ✅ | ✅ | |
| Mailgun API key + domain | ✅ | ✅ | ✅ | ✅ | |
| SMTP server configuration | ✅ | ✅ | ✅ | ✅ | |
| Send test email for Gmail / Microsoft / Postmark / Mailgun / SES (`/api/v1/mailer/check`) | ✅ | — | ✅ | | |
| From Name | ✅ | ✅ | ✅ | ✅ | |
| Reply To Email | ✅ | ✅ | ✅ | ✅ | |
| Reply To Name | ✅ | ✅ | ✅ | ✅ | |
| BCC Email | ✅ | ✅ | ✅ | ✅ | |
| Attach PDF | ✅ | ✅ | ✅ | ✅ | |
| Attach Documents | ✅ | ✅ | ✅ | ✅ | |
| Attach UBL | ✅ | ✅ | ✅ | ✅ | |
| Email Signature (HTML editor) | ✅ | ✅ | ✅ | ✅ | |
| Email Design (template picker) | ✅ | ✅ | ✅ | ✅ | |
| Email Alignment | ✅ | ✅ | ✅ | ✅ | |
| Show Email Footer | ✅ | ✅ | ✅ | ✅ | |
| Enable E-Invoice (send UBL with email) | ✅ | ✅ | ✅ | ✅ | |
| Send Test Email button | ✅ | ✅ | ✅ | ✅ | |
| Send-Time sync to existing entities (inline checkbox) | ✅ | — | ✅ | ✅ | |
| Password / secret reveal toggle | — | — | ✅ | ✅ | |
| Inline `$body` validation chip on custom style | — | — | ✅ | ✅ | |
| Pro / Enterprise gating chip on SMTP option | — | — | ✅ | ✅ | |
| OAuth Connect (browser flow, refresh on return) | ✅ | 🟡 | ✅ | ✅ | |

### Templates & Reminders

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Template editor (subject + body, per entity type) | ✅ | ✅ | ✅ | ✅ | |
| Template variables reference | ✅ | ✅ | ✅ | ✅ | |
| Template variables render as chips — friendly labels, tap to change / remove (with Undo), Insert variable, default template shown as muted chips until customised | — | — | ✅ | | |
| Send Email — subject and body variables show the document's real values (server probe), unknown tokens flagged, rendered subject shown under the field | — | — | ✅ | | |
| Send Email — CC address validated against the server's own list grammar (comma/space separated) before sending | — | — | ✅ | | |
| Send Email — CC limited to 4 and off on hosted non-premium; custom subject/body noted as unused on unpaid hosted; CC-only contacts on their own line | ✅ | — | ✅ | | |
| Send Email — the client's other contacts offered under the CC field | — | — | ✅ | | invoiceninja/app#275 |
| Send Email — live preview is its own tab beside PDF and History on every layout | — | — | ✅ | | |
| First reminder rule (days before / after due + email) | ✅ | ✅ | ✅ | ✅ | |
| Second reminder rule | ✅ | ✅ | ✅ | ✅ | |
| Third reminder rule | ✅ | ✅ | ✅ | ✅ | |
| Endless reminder | ✅ | ✅ | ✅ | ✅ | |
| Quote reminder 1 | ✅ | ✅ | ✅ | ✅ | |
| Send Reminders (master toggle) | ✅ | ✅ | ✅ | ✅ | |
| Late Fees (auto-apply on reminder) | ✅ | ✅ | ✅ | ✅ | Invoice reminders only: v2 leaves them off the First Quote Reminder, whose fee no server code reads (React shows it) |
| Live HTML preview (mobile WebView) | ✅ | ✅ | ✅ | ✅ | |
| Markdown-rendered preview fallback (desktop) | — | ✅ | ✅ | ✅ | |
| Recurring invoice reminder customization | ✅ | ✅ | ✅ | ✅ | |

### Bank Accounts

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Bank account list | ✅ | 🟡 | ✅ | ✅ | 🟡 |
| Connect bank (Yodlee / GoCardless / Enable Banking) | ✅ | 🟡 | ✅ | ✅ | |
| Connect Enable Banking (self-hosted) — offered from the server's `enablebanking_enabled`, awaiting invoiceninja/invoiceninja#11988 (React: invoiceninja/ui#3477, open) | ❌ | — | 🟡 | | |
| Bank connect — confirms the result on return from the browser; web opens the tab from the tap | ❌ | — | ✅ | | |
| Bank connect — a self-hosted server with no provider configured explains itself | ❌ | — | ✅ | | |
| Refresh accounts (upstream provider sync) | ✅ | ❌ | ✅ | ✅ | |
| Manual bank account fields | ✅ | ✅ | ✅ | ✅ | |
| Edit / archive / delete bank account | ✅ | ✅ | ✅ | ✅ | |
| Transaction rules list | ✅ | 🟡 | ✅ | ✅ | |
| Create transaction rule (auto-match) | ✅ | 🟡 | ✅ | ✅ | |
| Transaction rule — live "matches N" preview (debit, local) | — | — | ✅ | ✅ | |
| Bank transaction — matched-rule chip on detail (deep-link) | — | — | ✅ | | |
| Reconnect (Yodlee / Nordigen / Enable Banking OAuth) | ✅ | 🟡 | ✅ | ✅ | |
| Per-row Connect action on an unlinked account | — | — | ✅ | ✅ | |
| Plan / feature gating (enterprise) | ✅ | 🟡 | ✅ | ✅ | |

### E-Invoice

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| E-Invoice Settings (format selection: UBL / Factur-X / etc.) | ✅ | ❌ | ✅ | ✅ | |
| Merge to PDF | ✅ | ❌ | ✅ | ✅ | |
| Peppol registration (EU countries) | ✅ | ❌ | ✅ | ✅ | |
| Peppol registration (Singapore CorpPass) | ✅ | ❌ | ✅ | ✅ | |
| Verifactu (Spain) configuration | ✅ | ❌ | ✅ | ✅ | |
| France e-reporting (10-day / monthly schedule) | ✅ | ❌ | ✅ | | |
| E-invoice certificate upload + passphrase | ✅ | ❌ | ✅ | ✅ | |
| Payment means (IBAN / BIC / card) | ✅ | ❌ | ✅ | ✅ | |
| Additional tax identifiers | ✅ | ❌ | ✅ | ✅ | |
| Peppol — buy credit packs (500 / 1000) | ✅ | ❌ | ✅ | ✅ | Hidden on store builds |
| E-invoice compliance fields per entity | ✅ | ❌ | ✅ | ✅ | |
| Credit — Peppol billing reference (origin invoice + issue date) | ✅ | ❌ | ✅ | | |
| Recurring invoice — Peppol period (Description encoding) | ✅ | ❌ | ✅ | | |

### Group Settings

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Group list (Groups) | ✅ | ✅ | ✅ | ✅ | |
| Group create / edit (Name) | ✅ | ✅ | ✅ | ✅ | |
| Group Currency override | ✅ | ✅ | ✅ | ✅ | |
| Group Language override | ✅ | ✅ | ✅ | ✅ | |
| Group Country override | ✅ | ✅ | ✅ | ✅ | |
| Group archive / restore / delete | ✅ | ✅ | ✅ | ✅ | |
| Assign clients to group | ✅ | ✅ | ✅ | ✅ | |
| Group-level cascading settings override | ✅ | ✅ | ✅ | ✅ | |
| Group → Clients tab (members + New client shortcut) | ✅ | ✅ | ✅ | | |
| Group documents (upload / manage) | ✅ | ✅ | ✅ | | |
| Group record screen — a new group lands on it, Overview tab first (offline under its `tmp_` id; React lands on the edit form) | ❌ | ✅ | ✅ | | |
| Group Overview lists every overridden setting by page, with its label and value, or says it overrides none (v1: a fixed subset of fields) | ❌ | 🟡 | ✅ | | |
| Group → Configure Settings enters group scope (banner, narrowed settings list, override checkboxes) | ✅ | ✅ | ✅ | | |
| Group / client override of Company Details — name, IDs, contact, address, logo, default terms (Size, Industry, Documents stay company-only; invoiceninja/invoiceninja#13499) | ✅ | ✅ | ✅ | | |

### Payment Links

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Payment link list | ✅ | ✅ | ✅ | ✅ | 🟡 |
| Create recurring payment link | ✅ | ✅ | ✅ | ✅ | |
| Subscription pricing / frequency | ✅ | ✅ | ✅ | ✅ | |
| Edit / cancel subscription | ✅ | ✅ | ✅ | ✅ | |
| Clone payment link | ❌ | ❌ | ✅ | | |
| Payment link — bulk archive / restore / delete | ✅ | ✅ | ✅ | | |
| Configurable checkout flow (Steps) | ✅ | — | ✅ | ✅ | |
| Webhook configuration (URL + headers) | ✅ | ✅ | ✅ | ✅ | |

### Schedules

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Schedule list | ✅ | ✅ | ✅ | ✅ | 🟡 |
| Create email schedule | ✅ | ✅ | ✅ | ✅ | |
| Schedule frequency / timing | ✅ | ✅ | ✅ | ✅ | |
| Schedule rows show the document number for email-record / payment-schedule schedules | ✅ | — | ✅ | | |
| Report-delivery schedule | ✅ | ✅ | ✅ | ✅ | |
| Email-record schedule (single invoice / quote / credit / PO) | ✅ | ✅ | ✅ | ✅ | |
| Invoice-outstanding-tasks schedule | ✅ | ✅ | ✅ | ✅ | |
| Payment-schedule (split invoice into dated installments) | ✅ | ✅ | ✅ | ✅ | |
| Pause / resume schedule | — | — | ✅ | ✅ | |
| Starter cards on empty state | ✅ | — | ✅ | ✅ | React on its develop branch (ui#3405), unreleased |

### User Management

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| User list | ✅ | ✅ | ✅ | ✅ | |
| Create / invite user | ✅ | ✅ | ✅ | ✅ | |
| User role assignment (admin / staff) | ✅ | ✅ | ✅ | ✅ | |
| Per-module permission grid | ✅ | ✅ | ✅ | ✅ | |
| Edit user details (Enterprise) | ✅ | ✅ | ✅ | ✅ | |
| Bulk user management | ✅ | ✅ | ✅ | ✅ | |
| User activity log | — | — | ✅ | ✅ | |
| User last-login shown on the detail screen (`0` = Never) | ✅ | ❌ | ✅ | | |
| Owner + current user shown in roster (badged, not selectable) | ❌ | ❌ | ✅ | | |
| Remove / revoke user | ✅ | ✅ | ✅ | ✅ | |

### Payment Terms

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Payment term list | ✅ | ✅ | ✅ | ✅ | 🟡 |
| Create / edit payment term (Name) | ✅ | ✅ | ✅ | ✅ | |
| Net-days / due-day configuration | ✅ | ✅ | ✅ | ✅ | |
| Archive / restore / delete | ✅ | ✅ | ✅ | ✅ | |

### Task Statuses

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Task status list | ✅ | ✅ | ✅ | ✅ | 🟡 |
| Create / edit task status (Name) | ✅ | ✅ | ✅ | ✅ | |
| Task status color picker | ✅ | ✅ | ✅ | ✅ | |
| Task status reordering | ✅ | ✅ | ✅ | ✅ | |
| Task status archive / restore / delete | ✅ | ✅ | ✅ | ✅ | |

### Expense Categories

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Expense category list | ✅ | ✅ | ✅ | ✅ | 🟡 |
| Create / edit expense category (Name) | ✅ | ✅ | ✅ | ✅ | |
| Expense category color | ✅ | ✅ | ✅ | ✅ | |
| Expense category archive / restore / delete / purge | ✅ | ✅ | ✅ | ✅ | |
| Expense category — bulk delete | ✅ | ✅ | ✅ | | |

### System Logs

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| App Version (display) | ✅ | ✅ | ✅ | ✅ | |
| Server Version (display) | ✅ | ✅ | ✅ | ✅ | |
| Pending Outbox count (display) | — | ✅ | ✅ | ✅ | |
| Dead-letter count (display) | — | ✅ | ✅ | ✅ | |
| Full-sync status (display) | — | ✅ | ✅ | ✅ | |
| View system / error logs (server feed + local diagnostics) | ✅ | ✅ | ✅ | ✅ | |
| Client system logs (detail tab) | ❌ | ✅ | ✅ | ✅ | |
| API call logs | ✅ | ✅ | ✅ | ✅ | |
| User action audit trail | ✅ | ✅ | ✅ | ✅ | |
| Outbox / diagnostics snapshot export | — | 🟡 | ✅ | ✅ | |
| Filter the log feed by category / outcome | ❌ | ❌ | ✅ | ✅ | |

---

## Payment gateways

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Gateway list | ✅ | ✅ | ✅ | ✅ | 🟡 |
| Gateway detail | ✅ | ✅ | ✅ | ✅ | 🟡 |
| Webhook URL (copy to clipboard) | ✅ | ✅ | ✅ | ✅ | |
| Gateway edit | ✅ | ✅ | ✅ | ✅ | |
| Gateway fees, limits & fee taxes (per payment type) | ✅ | ✅ | ✅ | ✅ | |
| Gateway create / add | ✅ | ✅ | ✅ | ✅ | |
| Duplicate-gateway warning on add | ✅ | ❌ | ✅ | ✅ | |
| Gateway disconnect / deactivate (Stripe Connect: hosted admins with a connected account; `/api/v1/stripe/disconnect` — the old unprefixed path 404'd) | ✅ | ✅ | ✅ | | |
| Gateway archive / restore | ✅ | ✅ | ✅ | ✅ | |
| Gateway — bulk delete | ✅ | ✅ | ✅ | | |
| Gateway purge | ✅ | ✅ | ✅ | ✅ | |
| Import customers from gateway | ✅ | ✅ | ✅ | ✅ | |
| Verify customers at gateway | ✅ | ✅ | ✅ | ✅ | |
| OAuth setup launcher | ✅ | ✅ | ✅ | ✅ | |
| Stripe Connect flow | ✅ | ✅ | ✅ | ✅ | |
| Stripe (standard mode) | ✅ | ✅ | ✅ | ✅ | |
| PayPal | ✅ | ✅ | ✅ | ✅ | |
| Authorize.Net | ✅ | ✅ | ✅ | ✅ | |
| Multi-gateway priority ordering | ✅ | ✅ | ✅ | ✅ | |
| Gateway webhook supported-events list (detail) | ✅ | ✅ | ✅ | ✅ | |
| Gateway system logs (detail) — newest 50 of the provider's `type_id`, fetched server-side | ✅ | ✅ | ✅ | ✅ | |
| Gateway clone | ✅ | ❌ | ✅ | ✅ | |

---

## Sync & offline

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Outbox queue UI (pending / in-flight / dead) | — | ✅ | ✅ | ✅ | |
| Manual retry of failed sync | — | ✅ | ✅ | ✅ | |
| Discard stuck / dead outbox rows | — | ✅ | ✅ | ✅ | |
| 409 conflict resolution sheet | — | 🟡 | ✅ | ✅ | |
| 412 password gate (re-prompt for password) | ✅ | ✅ | ✅ | ✅ | |
| 422 field-level validation errors | ✅ | ✅ | ✅ | ✅ | |
| Save never waits for the server — an edit form's save completes on the local write and syncs in the background; a rejection lands inline while the form is open, else a toast naming the record ("Could not save INV-0042") | — | — | ✅ | | |
| Server save rules checked on the device before saving (money caps, partial due date needs a due date, project of the client, next send date, contact emails, payment overpaying an invoice) | — | — | ✅ | | |
| Unique number checked before saving (invoice, quote, credit, PO, recurring, payment, client number / ID number, vendor, expense, recurring expense, project, task — Drift, then the server, deleted records included) | — | — | ✅ | | |
| Idempotency keys on mutations | ✅ | 🟡 | ✅ | ✅ | |
| Background outbox drain when online | — | ✅ | ✅ | ✅ | ✅ |
| Automatic delta refresh — every 5 min while foregrounded plus once on resume, consuming the entity deltas the `/refresh` response already carries (no extra requests) | — | ✅ | ✅ | | |
| Company-switch sync parity (prompt for pending) | — | ✅ | ✅ | ✅ | |
| Per-company FIFO outbox ordering | — | 🟡 | ✅ | ✅ | |
| Offline editing (full CRUD without network) | — | 🟡 | ✅ | ✅ | |
| "Unsynced" indicator on rows with a pending/rejected outbox edit | — | — | ✅ | | |
| Encrypted local database (SQLCipher) | — | ❌ | ✅ | ✅ | |
| Linux keyring — a Flatpak or Snap whose Secret portal fails keeps the database key in the host keyring instead (with access granted), and remembers where; the keyring screen offers Try again, Quit, the packaging's one command with Copy, and, before any local data exists, keeping the key in the app's own folder by consent | — | — | ✅ | | Customer lockout on Linux Mint 20: gnome-keyring 3.36's portal reads only a keyring named "login" (docs/flatpak.md) |
| Unsynced changes survive a local-database reset (quarantine + salvage; native only, web still loses them). The outcome is told once after boot, and kept copies are listed — and deletable — in Device Settings → Data | — | — | 🟡 | | |
| Unsaved edits survive a crash, a force-quit, an OS kill or a power cut — every entity editor keeps its unsaved changes in the encrypted local database (a moment after the last change, and on going to the background or quitting); reopening the editor (or the once-per-launch toast) offers Restore / Discard, and Restore only fills the form, laying the user's changes over the record as stored now (`docs/unsaved-edit-drafts.md`) | — | — | ✅ | | |
| A change that may already have reached the server is held for review, never re-sent on its own (Outbox Check / Resend / Discard, edit-form banner, sign-out prompt) | — | — | ✅ | | |
| Failed changes older than 90 days are offered for bulk discard in the Outbox (were deleted silently at launch) | — | — | ✅ | | |
| One-tap Sync in the sidebar (push + download, shared progress) | — | — | ✅ | | |
| Single-company drawer compaction — hides the company header row, moving Sync into the toolbar row and the switcher into the footer | — | — | ✅ | | |

---

## Cross-cutting

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Global search / command palette | ✅ | ✅ | ✅ | ✅ | |
| Settings search | ✅ | ✅ | ✅ | ✅ | |
| Settings search opens the tab holding the field, then scrolls to it and flashes it | 🟡 | 🟡 | ✅ | | |
| Settings search finds sections by name and by keyword ("smtp", "2fa"), ranks prefix matches first, matches English labels in any locale | 🟡 | — | ✅ | | |
| Settings search from the keyboard — `/` opens it, ↑/↓ select, Enter opens, Esc closes | — | — | ✅ | | |
| New-record forms open with the caret in the first field to fill (desktop and web; a picker's list stays closed until typed into; opened on a client, the next field) — invoiceninja/app#250 | ❌ | 🟡 | ✅ | | `docs/create-form-focus.md`; v1 did payments, clients, expenses and products |
| Settings — Learn more link to each section's user-guide page | ✅ | — | ✅ | | |
| Dark mode / light mode toggle | ✅ | ✅ | ✅ | ✅ | |
| Sidebar footer theme quick-switch (light/dark/system + settings shortcut) | — | — | ✅ | | |
| Selectable sidebar counters (per-row: overdue / unpaid / draft / assigned-to-me / low stock / …, colour-coded, right-click or Settings → Device Settings) | — | — | ✅ | | |
| Menu layout — list or a denser grid of icon-above-label tiles, device-local (Settings → Device Settings → Menu) | — | — | ✅ | | |
| Customizable main menu — drag to reorder every nav destination, switch to hide the ones you don't use | — | — | ✅ | | |
| Multi-language UI (40+ locales) | ✅ | ✅ | ✅ | ✅ | |
| Company switcher | ✅ | ✅ | ✅ | ✅ | |
| Keyboard shortcuts | ✅ | ✅ | ✅ | ✅ | |
| Customizable keyboard shortcuts (Settings → Keyboard Shortcuts; rebind/clear/reset globals, assign 14 create actions, conflict detection, device-local persist) — feeds live handlers + hint bar + `?` dialog | ✅ | — | ✅ | | |
| Keyboard-shortcut discoverability — hold ⌘/Ctrl hint bar · Enter hint on dialog primaries · hover shortcut tooltips | — | — | ✅ | | |
| ⌘P / Ctrl+P in a billing document's editor — save, then print (the menu's Print PDF); with ⌘S, fires with no click into the form | — | — | ✅ | | |
| Browser-style back/forward history (Cmd/Alt+←/→ · sidebar arrow buttons · mouse back/forward thumb buttons · Android system back gesture) | — | — | ✅ | ✅ | |
| Recently-viewed entities (command palette "Recent" group, persisted, company-scoped) | ❌ | ✅ | ✅ | ✅ | |
| Real-time WebSocket / Pusher notifications (v1's `web_socket_refresh.dart` returns before doing anything; v2 is hosted-only like React, and turns each event into a delta refresh — no in-app notification bell yet) | ✅ | ❌ | ✅ |  | |
| Real-time — download-ready notice (bulk PDF / export) as a toast with a Download action, on the user's own channel | ✅ | ❌ | ✅ |  | |
| Live UI refresh on server-side change (hosted: lists, detail screens and dashboard KPIs follow a broadcast change within seconds — docs/realtime-updates.md) | ✅ | ❌ | ✅ |  | |
| Push notifications (FCM / APNs) | 🟡 | ❌ | ❌ |  | |
| Deep links (open a record from a shared link — https or `invoiceninja://`) | — | ❌ | ✅ |  | v1 has no incoming-link handling at all — its only URL scheme is the Google OAuth callback |
| Copy Internal Link on a record — shareable deep link, auto-switches company | — | — | ✅ | | https link (`/app/…`) on touch shares via the system sheet; #144 |
| Share / Copy Client (Vendor) Portal Link from a billing document's, client's or vendor's menu and contact rows | — | — | ✅ | | named apart from the Internal Link; contact picker when several |
| View client / vendor from a record's actions menu | ✅ | ✅ | ✅ | | Replaced the narrow row's tappable client name (#128); permission-gated, excluded from edit screens |
| Client / vendor frozen once the record is saved (locked row + reason, taps through to the record) | ✅ | ❌ | ✅ | | The server pins `client_id` / `vendor_id` on UPDATE for invoice / quote / credit / recurring / payment, `vendor_id` for PO, and silently ignores it for project; #158. React renders a read-only `ClientSelector`; the lock glyph + reason + Clone pointer are v2-only |
| Paste a record link into the command palette (covers web / Linux) | — | — | ✅ | | both link shapes |
| AI assistant: ask about invoices, quotes, payments, clients, products, expenses, vendors, projects and tasks in plain language, answered with linked records (docked panel, sheet, phone page; consent; admin opt-in; Cmd/Ctrl+J); finds a setting or screen and links to it; tells an admin how the company is set up; runs a report and charts it; reviews the account (a checklist, each item with its fix) and suggests features from the user's own records; estimates what unpaid invoices should bring in and when, says which clients have paid late, and takes the total of an invoice or a quote apart; dictated to with a microphone beside Send (iOS, macOS, Android); "Ask about this" on an invoice, quote or client. Reads in every build; the pitch's three changes (create, mark paid, email), send a reminder, mark sent, duplicate an invoice, create a quote, email quotes, mark them sent or convert them to invoices, save a recurring invoice as a draft (or make an invoice one), enter a payment and email payment receipts, add a client, a product, a vendor, an expense, a task or a project, start and stop timers, invoice a project's work, and archive or restore records are built behind approval cards and off until launch (Debug Panel toggle). On for self-hosted servers since 5.1.50, questions only, with a page that says how to set it up and how to connect an AI app over MCP (Account Management → Integrations → AI) | — | — | 🟡 | | `docs/ai-assistant.md`; server invoiceninja/invoiceninja#13549 |
| Command palette ranks and groups results on the device (filters the server's query-blind fallback; Top hits; categories capped at 4 with Show all) | 🟡 | 🟡 | ✅ | | beta feedback 2026-11-20 — `docs/search-palette.md` |
| Command palette category bar (Tab / Shift+Tab, counts, Esc back to All, ⌘↓ next group) and "Search Clients for '…'" into the full list | ❌ | ❌ | ✅ | | |
| Command palette is a full-screen page in any narrow or short window, not only on a phone | — | — | ✅ | | |
| Detail screen hydrates an uncached record on arrival (deep link / dashboard tap / restored route) | — | — | ✅ | | |
| Record screens — one layout for every entity: quick-action tiles for what is done most (only those that apply), a standing card of the figures that matter, profile cards always shown and level on a wide window, the tab strip pinned with counts, one banner for deleted / archived / not-yet-synced | — | — | ✅ | | Client first (§ Clients), then vendor, project, task, expense, recurring expense, product, payment, invoice, quote, credit, recurring invoice, purchase order, bank account, transaction, expense category, gateway, payment link — docs/detail-screen-layout.md |
| Record screens — pull-to-refresh / `R` and a quiet re-check on open, on every entity | — | ✅ | ✅ | | v1 has pull-to-refresh on its view screens; `R` and the re-check on open are new. Bank accounts and transactions gained a by-id re-fetch for this |
| Record screens — a total the device adds up itself is shown only once every row behind it is in (a vendor's total expenses, a project's hours and uninvoiced amount) | — | — | ✅ | | Fetches the missing pages scoped to the record; withheld past 1,000 rows |
| Select and copy text on a record screen (long-press on touch, drag with a mouse; tap a labelled value to copy it whole) | ✅ | 🟡 | ✅ | | v1 copies a whole value on tap only; touch list rows stay unselectable (tap = open, long-press = multi-select); #188 |
| Native share sheet | — | ✅ | ✅ | ✅ | v2: PDFs via `Printing.sharePdf`, record links via `share_plus` on touch |
| Responsive layout — mobile | ✅ | ✅ | ✅ | ✅ | |
| Responsive layout — tablet | ✅ | ✅ | ✅ | ✅ | |
| Responsive layout — desktop | ✅ | ✅ | ✅ | ✅ | |
| Column picker on lists | ✅ | ✅ | ✅ | ✅ | |
| Lists — Shift-click selects every row between two | ❌ | ❌ | ✅ | | admin-portal#528 |
| Amount fields work out arithmetic (`120*1.2`, `200-10%`) | ❌ | ❌ | ✅ | | invoiceninja#11081 |
| Resizable list columns: drag a header's edge (pointer or touch), saved per device, double-click resets; spare width widens the text columns | ✅ | ❌ | ✅ | | |
| List columns — custom fields under the company's configured label, values formatted by type (date / Yes-No), unconfigured slots hidden | ✅ | 🟡 | ✅ | | |
| List columns — record metadata on every entity (state, created, archived, deleted, documents, created-by, assigned user) | ✅ | ✅ | ✅ | | |
| List filter — checkbox multi-select for status / state | — | — | ✅ | ✅ | Lifecycle set is never empty (#126): clearing it returns to Active, so archived / deleted are opt-in; a key at its default renders no chip |
| List status tabs — one-tap strip above 14 lists (All + per-status live counts, which follow the search and filters), device-toggleable | ❌ | ❌ | ✅ | | Clients → Outstanding narrows the fetch exactly (`balance=gt:0`); Overdue hydrates the invoices its cross-entity predicate reads (#119) |
| List totals line — per-currency figure on every money list (Outstanding / Open / Credit Balance / Unapplied / Active / Uninvoiced), phone under the title, desktop at the end of the status-strip row; client balance red only when an invoice is overdue | — | — | ✅ | | Server `charts/entity_totals` where present, else a Drift sum that under-reports until a Sync; Clients / Invoices keep `totals_v2` (`docs/entity-lists.md` § A money list's totals line) |
| List filter — client country/industry/size/classification/vat/group/assigned/custom + number/id_number (exact) | ✅ | ✅ | ✅ | ✅ | v5 filter PR (number/id_number exact-match) + denormalized cols |
| List filter — expense project / vendor | ✅ | ✅ | ✅ | ✅ | v5 `project_ids`/`vendor_ids` |
| List filter — canonical `date_range` (`column,start,end`) | — | — | ✅ | ✅ | legacy 2-part still parsed |
| List filter — date "is between" comparator (date + due_date + client created/updated) | — | — | — | ✅ | unified into `DateColumnFilterKey`; dual-calendar popover; replaced bespoke payment date_range key; clients folded the standalone "updated between" entry into the operator (`created_at_range`/`updated_at_range`, mirrored locally); server `date_range`/`due_date_range` standardized 3-part in fork (BACKEND.md § E3) |
| List search field — `key:value` filter chips with a suggestion popup (suggested filters first, type-hints, multi-select with "Only"), typed amounts / dates, full keyboard (Enter · Tab · ↓ · two-stage Esc · armed Backspace) | — | — | ✅ | | The popup is placed in the layout pass under the text being typed and kept inside the box; the list header grows a row when chips wrap; a chip's body edits and only ✕ removes (`docs/list-search-field.md`) |
| List search field — a typed search survives adding a filter, as a removable `Search for "…"` chip (text that only found the filter is dropped); the filter being built shows as a chip under its own name, never `client:`; ←/→ walk the chips (Delete removes, Enter edits) | — | — | ✅ | | Focus never leaves the text field — the highlight is the controller's (`docs/list-search-field.md`) |
| List search field — ⌘/Ctrl+V and the context menu's Paste read a query: filters become chips, the rest lands at the caret; quoted values keep their spaces | — | — | ✅ | | Desktop; on the web the browser owns the paste. Right-click Paste only, before |
| List and picker search match every word, in any order and any field (`s22 120hz`); the server is sent the most selective word and the list pages through the rest, with Load more when that runs long | ❌ | 🟡 | ✅ | | v1 split on spaces but needed every word in one field; React matches one phrase. `docs/local-search-matching.md` |
| List filter — rolling date windows (Today, This week / month / quarter / year, the last of each; This / Next week and month on due dates) that keep meaning "this month" in a saved view; the range picker's presets roll too, and All time clears | — | — | ✅ | | One token per window bound (`rel:m0s,rel:m0e`); the company's week start and fiscal year are captured when picked |
| List filter — a period typed after a date key (`date:this month`, `date:last quarter`, `date:last 7 days`), matched as you type with the dates each covers | — | — | ✅ | | Active language and English; a paste needs quotes (`date:"this month"`); Last 7 / 30 / 365 days are the range picker's presets |
| List search field — `acme status:` keeps `acme` as the search and opens Status | — | — | ✅ | | The longest trailing key name wins (`due date:` is Due Date) |
| List filter — client / vendor / project values found on the server too, not only among those already loaded | — | — | ✅ | | First page of `?filter=`, so a client found by contact email shows too; a client chip naming an uncached or archived client fetches it and shows its name (vendor / project chips not yet) |
| List empty state — a search that finds nothing offers All statuses and Show archived beside Clear filters, each widening only its own filter | — | — | ✅ | | Once archived is shown, Include deleted takes Show archived's place |
| List end — a searched or filtered list that hides archived records says so under its last row, with Show archived | — | — | ✅ | | Closes the gap when a search matches some active rows; not on Documents (no lifecycle) |
| List filter — payment and bank-transaction date sent to the server as a window | — | — | ✅ | | Neither server has a `date()` filter; it was filtered locally only, chaining pages to find older rows |
| List filter — purchase order status / vendor / client / date / due date | 🟡 | ❌ | ✅ | | React has a status filter only. Sent is sent to the server only from 5.13.44 (exact there); a date comparator travels as the window that means the same |
| List filter — vendor number (exact) / created / updated | — | — | ✅ | | |
| List filter — expense date and custom fields | — | — | ✅ | | |
| Billing lists — Number sorts as a number (10 after 9, 15/2026 after 2/2026), and a draft with no number yet leads a newest-first list | 🟡 | ✅ | ✅ | | Beta feedback. React sorts through the server's numeric sort, which puts an unnumbered draft last |
| Saved views (filter + sort + columns) | ✅ | ✅ | ✅ | ✅ | Synced in `company_user.settings.flutter_saved_views`, so they survive a sign-out and follow the user to other devices (app#198) |
| Bulk-actions framework | ✅ | ✅ | ✅ | ✅ | |
| PDF generation | ✅ | ✅ | ✅ | ✅ | |
| In-app PDF preview / viewer | ✅ | ✅ | ✅ | ✅ | |
| CSV export | ✅ | ✅ | ✅ | ✅ | |
| Sentry / error-tracking integration | ✅ | ✅ | ✅ | ✅ | |
| Windows freeze (app hang) reports — a native heartbeat watchdog writes a minidump, sent to Sentry under the crash-report opt-in | — | — | 🟡 | | Unverified on a Windows build until CI's `build-windows` runs it (`docs/windows-hang-reports.md`) |
| Per-entity activity / audit feed | ✅ | ✅ | ✅ | ✅ | |
| Per-entity comments / internal notes | ✅ | ✅ | ✅ | ✅ | |
| Per-entity logged phone calls (a call-shaped activity note, with a Calls lens on the activity feed) | ❌ | ❌ | ✅ | | |
| Per-entity comments card + Comments tab (comments surfaced on the record, not only in the activity feed) | — | — | ✅ | | |
| Per-entity comment row actions (copy a comment, open the record it was filed against, delete one still queued offline) | — | — | ✅ | | Edit/delete of a *synced* comment is server-blocked — the API has no update or delete route for an activity note and `activities` has no soft-delete column (BACKEND.md § F3d) |
| Teammates' new comments flagged (a "N new" tag on the record's Comments card, and a sidebar Comments inbox with an unread count that lists recent teammate comments and opens their records) | ❌ | ❌ | ✅ | | Read state is device-local and per user. The inbox is admin-only: the server narrows the company activity feed to the caller's own rows for a non-admin, so it could never hold a teammate's comment; their record cards still flag new ones. See docs/comments-and-activity.md |
| Unsaved-changes guard on navigation | ✅ | ✅ | ✅ | ✅ | |
| Phone-number input with validation | ✅ | ✅ | ✅ | ✅ | |
| Signature pad | ✅ | ✅ | ✅ | ✅ | |
| Image crop editor | ✅ | ✅ | ✅ | ✅ | |
| QR code generation | ✅ | ✅ | ✅ | ✅ | |
| Accent color customization | ✅ | ✅ | ✅ | ✅ | |
| Help / tooltip system | ✅ | ✅ | ✅ | ✅ | |
| Help panel: the user guide's section for the screen showing (record tab and dialog included), "Common on this screen", search, Open the full guide, Was this helpful?; docked beside the content on desktop (sharing the dock with the AI assistant), a sheet on phones | ❌ | ❌ | 🟡 | | Built behind the new-guide switch (`IN_GUIDE_URL`), off until the guide launches; `docs/in-app-help.md` |
| Help from every screen: a **?** in each header, F1, Help in the command palette, the sidebar's User Guide, and Invoice Ninja Help in the Mac's Help menu | ❌ | ❌ | 🟡 | | The ? shows with the switch on; until then F1, the palette, the sidebar and the Help menu open today's guide pages |
| Help offline: the user guide's text kept on the device (refreshed by ETag at most daily) and answered by topic with no network | — | ❌ | 🟡 | | Behind the switch; `help_bundles` table |
| Help links name a topic in the new guide (`/docs/go/<topic>`, with the app, palette, accent and hosting, nothing about the user) | ❌ | ❌ | 🟡 | | Behind the switch; today's links stay the default |
| Onboarding tour (coach marks over the UI) | ❌ | 🟡 | ❌ | ✅ | React has no general tour, only first-use coach marks on DocuNinja screens; v2 removed it (product decision): the first-run Welcome and the setup checklist below replace it without coach marks |
| New-company setup wizard (two steps: business name / currency / invoice language, then logo; live invoice preview; admins only) | ✅ | ✅ | ✅ | | rebuilt Nov 2026, not yet AI-reviewed; docs/first-run-welcome.md |
| First-run Welcome for an existing account (Get started, or What's changed for a previous-app user; sheet on phones; reopen from About / palette) | — | — | ✅ | | docs/first-run-welcome.md |
| Dashboard setup checklist for a new company (clients, logo, payment terms and reminders, first sent invoice, online payments; ticks from local data) | — | — | ✅ | | The terms step opens Payment Settings › Defaults (Invoice Payment Terms revealed) and Templates & Reminders; done once default payment terms are set or an invoice reminder is on |
| Contact-us dialog | ✅ | ✅ | ✅ | ✅ | |
| About dialog | ✅ | ✅ | ✅ | ✅ | |
| Contact Us — attach images and an opt-in screenshot of the app, marked up with pen, box and redact | 🟡 | ❌ | ✅ | | React attaches images and a screenshot without markup; `docs/feedback-screenshots.md` |
| Contact Us from a collapsed sidebar (Help menu), the command palette ("feedback", "help") and About; a failed send offers the support forum | ❌ | ❌ | ✅ | | app#191 |
| What's new dialog after an update (bundled release notes, highlights that open the feature; About and the command palette reopen it) | — | — | ✅ | | |
| Health check dialog (self-hosted diagnostics) | ✅ | ✅ | ✅ | ✅ | |
| Self-hosted server update (Update Available card in the sidebar, Update App / Force Update in About, password-confirmed `/self-update`; Docker shows the pull commands) | ✅ | ✅ | ✅ | | |
| Trial-footer indicator | ✅ | ✅ | ✅ | ✅ | |
| Cookie / privacy banner | ✅ | — | — |  | |
| Migration import from competitors (FreshBooks / Wave / CSV) | ✅ | ❌ | ✅ | ✅ | |
| Clipboard copy actions | ✅ | ✅ | ✅ | ✅ | |
| Toast notifications | ✅ | ✅ | ✅ | ✅ | |
| Markdown editor (rich text) | ✅ | ✅ | ✅ | ✅ | |
| HTML source view for notes / terms / footer / templates — a table is kept intact instead of flattened (invoiceninja/app#174) | ✅ | ✅ | ✅ | | |
| Rich text — format menu with the web app's list (Paragraph, Heading 1–4, Preformatted), headings at the web app's sizes; a heading picked again is a paragraph; a sheet on touch | ✅ | ❌ | ✅ | | Before this, headings typed with `#` drew as body text; `docs/rich-text-editing.md` |
| Billing editor — the Terms / notes card can be made taller by dragging its bottom edge, and stays that way (wide screens) | — | — | ✅ | | Beta feedback; `PaneResizeHandle` |
| Rich text — tables shown and edited visually (React's Insert table, add / delete row and column, delete table); a table made elsewhere is never rewritten | ✅ | ❌ | 🟡 | | v2: a table opens in the note as itself, survives every edit around it, and a deletion offers Undo; its cells are edited in Source Code until the table editor lands. `docs/rich-text-editing.md` |
| Restore-on-restart (resume last screen) | 🟡 | ✅ | ✅ | ✅ | |
| Encrypted local persistence | — | ❌ | ✅ | ✅ | |

---

## Platform / mobile specific

| Feature | React | Flutter v1 | Flutter v2 | AI review | Live E2E |
|---|---|---|---|---|---|
| Biometric lock (Touch ID / Face ID / fingerprint) | — | ✅ | ✅ | ✅ | |
| Push notifications (FCM / APNs) | — | ❌ | ❌ |  | |
| Native share sheet | — | ✅ | ✅ | ✅ | v2: PDFs via `Printing.sharePdf`, record links via `share_plus` on touch |
| Share files into the app → New Expense with them attached (Android share target, iOS Share Extension) — app#173 | — | — | ✅ | | images + PDFs; HEIC/HEIF etc. converted to JPEG; iOS needs the App Group + extension profile (`docs/store-deployment-setup.md` §3E) |
| Home-screen widgets (Business snapshot, Needs attention, Running timer with one-tap Stop and Start) | — | 🟡 | ✅ | | v1: one macOS dashboard number, disabled Aug 2025. v2: iOS, Android and macOS (three widgets; one-tap Stop, Start on a recent task, the session as the timer's big number with the task's total under it, today's total, past-due bar, Remind on a past-due invoice, the money brief's clients to remind in Needs attention's small and medium sizes; iOS also on the lock screen and a Control Center Stop), Device Settings → Home-screen widgets (Android: add one in a tap) — `docs/home-screen-widgets.md` |
| App-icon quick actions, iOS 18 Control Center controls, Siri / Shortcuts actions | — | — | ✅ | | New Invoice / Task / Expense on both platforms' icons; Control Center New Invoice / New Task; Siri / Shortcuts: new invoice, task, expense, unpaid invoices |
| Records in Spotlight: the device's search finds clients, vendors, invoices, quotes, credits, purchase orders and projects (names, numbers and dates only) and opens the record, switching company (iPhone, iPad, Mac; off by default, never under App Lock, emptied at every sign-out) | — | — | 🟡 | | Built; ✅ once the device checks pass (a locked iPhone shows nothing, results open warm and cold, a 20,000-item first index). Nothing on Android. `docs/system-search.md` |
| OS deep links (custom scheme) | — | ❌ | ✅ | ✅ | `invoiceninja://app/…`, now the fallback behind the https form; v1 registers a scheme for Google OAuth only |
| Universal / App Links (https) | — | ❌ | 🟡 | | client side done (`/app/` claim + shims); 🟡 until the server's `.well-known` routes deploy and the Apple capability is enabled — see `APP_LINKS.md` |
| Foldables: state survives a fold / unfold (list scroll and search, the field being typed in, an open record, the command palette, the drawer) | — | — | ✅ | | Android foldables and iPad windows today; the iPhone Duo once built with the iOS 27.1 SDK (CI `apple-ios` on Xcode 27.1) — `docs/foldables.md` |
| Foldables: book posture splits the list and the record (and settings) at the fold; dialogs open on their side of it | — | — | 🟡 | | works on Android foldables; the iPhone Duo waits on Flutter reporting its hinge (flutter/flutter#193025). Debug Panel → Simulate fold shows it anywhere — `docs/foldables.md` |
| Native window-state persistence (macOS + Windows) | — | ❌ | ✅ | ✅ | |
| Frameless app-painted title bar (macOS + Windows + Linux) | — | ❌ | ✅ | | nav arrows share the window caption band; band follows the light/dark theme |
| OAuth deep-link handler (callback URL) | — | ✅ | ✅ | ✅ | |
| F-Droid (FOSS) Android build — no Google Sign-In / Play Billing / Sentry, SQLite compiled from source | — | ✅ | 🟡 | | v1: whole-file `.foss` copies, F-Droid-signed; v2: `tools/prepare_foss.sh` swaps `packages/store_services` for its FOSS twin, and "Deploy to GitHub Releases" builds the per-ABI APKs with F-Droid's own `fdroid build` from `tools/foss/com.invoiceninja.admin.yml`, signs them with our key and checks them against a varied rebuild (#175) — 🟡 until the fdroiddata recipe is submitted (`docs/fdroid.md`) |
| Flathub (Flatpak) Linux build — built by Flathub from source, x86_64 + aarch64, release notes in the metainfo | — | ✅ | 🟡 | | v1: `com.invoiceninja.InvoiceNinja`, Flathub repackages a CI tarball (x86_64 only). v2: the same ID (v1's listing switches to this app, as the Snap does), built by Flathub from the release tag with flatpak-flutter and the FOSS graph; Deploy to all follows each release onto it. 🟡: the PR switching v1's manifest merged 2026-11-10 (`flathub/com.invoiceninja.InvoiceNinja#31`); ✅ once flathub.org lists 5.1.23 and the update workflow (#32) is in. Flathub is the first platform to production (`docs/flatpak.md`) |
| Web platform support (`flutter build web`) | ✅ | — | ✅ | | |
| Web persistence (drift WASM / IndexedDB, unencrypted) | — | — | ✅ | | |
| Web auth token storage (localStorage) | — | — | ✅ | | |
| Web data writes (sent without `Idempotency-Key`, the one header the API's CORS rejected — see BACKEND.md) | — | — | ✅ | | |
| Biometric / IAP / native-window / OAuth-login on web | — | — | — | | |
| Mobile-app promo on desktop / web (QR code or store button; iPhone-only on macOS per Apple 2.3.10) | — | 🟡 | ✅ | | v1's beta promo pitched this app; v2 pitches the phone app — `docs/mobile-app-promo.md` |
| Desktop-app promo on the phone apps (Share link or Copy Link; Mac only on iOS / iPadOS per Apple 2.3.10, Windows / Mac / Linux on Android) | — | — | ✅ | | the reverse of the mobile-app promo, on its schedule and entries (About, Device Settings, Integrations); Windows waits on the Microsoft Store going public — `docs/desktop-app-promo.md` |
| Web build banner suggesting Invoice Ninja Web (hosted) or the native app for the browser's OS, dismissible for good | — | ✅ | ✅ | | v1's "flutter web warning" strip; on self-hosted v1 offered to make React the account's default, v2 offers only the native app — `lib/domain/web_app_banner.dart` |
| Ask for a store review (native sheet on App Store / Play builds; a no-gating card on web, Windows, Linux, F-Droid; About + command palette link; off while `kAppIsBeta`) | — | ✅ | ✅ | | v1 was a dashboard card at 60 days / 1 yr / 2 yr; v2 asks after a confirmed win — `docs/review-prompt.md` |
