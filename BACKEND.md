# Invoice Ninja — list filter & sort gaps (backend PR spec)

This file is the spec for an upstream PR against the Invoice Ninja API. It
finishes the datatable **search / filter / sort** feature: the official
clients expose filter UI for many params the list endpoints silently ignore.

**Read this first:** the actionable work is in
[§ Requested backend changes](#requested-backend-changes-pr-scope). The
per-endpoint tables and curls below are the supporting evidence. A separate
[§ Client-side mismatches — FIXED](#client-side-mismatches--fixed-not-part-of-this-pr)
section lists symptoms that were *client* bugs (already fixed and shipped in
the Flutter app) so they are explicitly **out of scope** here.

**Also in this file (non-filter backend asks, appended at the bottom):**
- Web platform CORS — `Idempotency-Key` not allow-listed (**O** since 2026-09-24: the client stopped sending it on web, so web writes work; still needed before the key can be honoured on web).
- Server-side `Idempotency-Key` dedupe — not implemented (**R**, retry-safety / duplicate creates); the server now has the machinery but keys it on a 1-second body hash, so the ask is smaller — see that section.
- OIDC sign-in — the callback hardcodes the React SPA, so no Flutter client (native **or** web) can complete it (**O**, blocks self-hosted SSO; same shape as the calendar-connect fix).
- Sign in with Apple tokens are never revoked when an account is deleted (**O**, § Sign in with Apple tokens; the client already sends the authorization code, a server branch is ready).
- OAuth re-authentication (`X-API-OAUTH-PASSWORD`) can never pass for a **Google** user — it wants an `id_token` the client can't produce, and its `Hash::check` arguments are swapped (**O**, § OAuth re-authentication; client offers Apple re-auth only).
- A payment's receipt goes out for a deleted or failed payment, and a client can pay the draft a quote was converted to (**O**, § Payments: receipts and rates, § Quotes; found building the AI assistant's changes, 2026-12-06).
- A table resized in the web app's notes editor loses its column widths on save: Purify drops TipTap's `colwidth` (**O**, § H24; one line in `$allowed_attributes`; found 2026-12-13).
- The vendor "payment processed" email: about 30 locales print `:payment _date` raw instead of the date, and the subject's bare-key `strtr` doubles a vendor name that contains a variable word (**O**, § The vendor payment email; found preparing the payment-type change, 2026-11-21).
- The date of service can't be added to a PDF's Invoice Details: `$actual_delivery_date` / `$invoice_period` have no dot, and `genericDetailsBuilder` indexes `explode('.', $variable)[1]` (**O**, § Date of service in Invoice Details; found for invoiceninja/app#224, 2026-12-02).
- A sign-in anywhere rotates the user's shared 30-day-old `is_system` token, signing out every other client (v1, React, each device), and the 403 it then gets has no `error_type` (**O**, § A sign-in anywhere rotates the token every other client holds; the Flutter app now signs out cleanly on it).
- Bulk `ids` are now existence-checked, so one stale id 422s the whole batch (**O**, shared-cache UX).
- No list route reads several records by id, so a list page resolves each row's client / vendor with its own `GET` (**O**, § H6; the client stores them in one write).
- `POST /api/v1/tasks/bulk` with `action=bulk_update` always **500s** — `Collection::first()` returns a model, not a collection (**SHIPPED** 2026-09-23, `87528bcf0c`, v5.13.44; the client now offers task Bulk Update on servers that have it).
- Company write — partial login envelope + full-replace PUT force a client fetch-gate (**O**).
- A Google, Microsoft or Apple sign-up drops `utm_*`, `rc`, `platform` and `token_name` (`LoginController` `$new_account`), so the tracking plan can't attribute an OAuth signup (**O**, § Signup attribution; the server ask to Dave; the client already sends them).
- E-Invoice PEPPOL — Singapore "government" classification rejected by `StoreEntityRequest` (**SHIPPED** 2026-09-08; the `in:` list now carries `government`).
- Dashboard net (ex-tax) chart totals — chart endpoints have no `net` param (**O**, feature request app#4).
- Purchase-order PDF line-item currency — a PO with an attached client prints line items in the *client's* currency while totals stay in the *vendor's* (**R**, PDF correctness).
- Company setting `documents_public_by_default` — no server-side default for a new document's `is_public` (**SHIPPED** 2026-09-08; the prop, its cast and the `SavesDocuments` fallback all landed, so the v2 toggle should now persist).
- `GET /api/v1/activities` — accepted **no filters at all**, incl. `user_id` (§ F3; caused app#45, client works around it); its `reactv2` window had **no cursor**, so Load more re-sent every row; the `user_id` filter, the restricted-user 500 and a `before` cursor are **SHIPPED** in v5.13.50 ([invoiceninja#13368](https://github.com/invoiceninja/invoiceninja/pull/13368), merged 2026-10-20; § F3, § F3f).
- `users.email_verified_at` — the only per-user verification signal, and it conflates four states, so no client can render a true "pending invite" (**O**, § F4; caused app#47, client now under-claims instead).
- `last_login` never means "last login" — `Carbon::parse(null)` reports **now**, and `UserFactory` seeds the column at creation (**SHIPPED** 2026-09-08, § F5; both halves fixed, but the transformer emits `0` rather than `null` for "never").
- `POST /api/v1/activities/entity` has **no notes filter** and its `rows` window covers all activity for the record, so a comment can fall out of it entirely (**SHIPPED** 2026-10-19 ([invoiceninja#13365](https://github.com/invoiceninja/invoiceninja/pull/13365)), 2026-10-18, § F3b — the client already sends the filter when the window is full); it **narrows by user instead of 403-ing**, so a restricted user silently sees only their own (**R**, § F3c); a note can never be **edited or deleted** (**O**, § F3d — [app#123](https://github.com/invoiceninja/app/issues/123)); and adding one **notifies nobody** (**O**, § F3e — [app#121](https://github.com/invoiceninja/app/issues/121)).
- "Restored quote" activities (type 24) — `QuoteRestoredActivity` never sets `quote_id`, and overwrites the restoring user with the quote's owner (**O**, § F3g; the client prints "restored quote —").
- Activity types 48–52 (user lifecycle) — the target's name now lands in `notes` (`fd8cd8ad6c`), but the template still reads `":user created user :user"` (**half shipped**, § F6; the client fills the second slot from `notes`).
- `TaskAssigned` is **dead code** — `TaskRepository::save` runs `fill()` before the `assigned_user_id` comparison that guards the dispatch, so assigning (or reassigning) a task has never notified anyone (**SHIPPED** 2026-10-19 ([invoiceninja#13365](https://github.com/invoiceninja/invoiceninja/pull/13365)), § F7 — [app#148](https://github.com/invoiceninja/app/issues/148); no client change).
- App Links — the two `.well-known` documents and the `/app/{path}` bridge page that make a shared record link open the app (**merged** as #12278, v5.13.44, but not yet live on `invoicing.co`: both documents 404 on 2026-10-15; § App Links). The F-Droid signing key joined the default fingerprints in [invoiceninja#13365](https://github.com/invoiceninja/invoiceninja/pull/13365) (merged 2026-10-19).
- Client / vendor contacts — portal login **persists** a `Str::random(6|15) . '@example.com'` address onto a contact that had none, so the user sees an email they never typed (**O**; client now hides it, and a forward fix needs a backfill).
- `POST /login/precheck` reports `secret_required` even in hosted mode, where `ApiSecretCheck` checks nothing (**O**, § H2; the client only labels the field, never blocks on it).
- Entity **revisions** — `Backup` stores a rendered HTML document, never an entity snapshot, and only for the five billing docs, so no client can offer client revisions or field-level diffs (**O**, § Entity revisions — [app#168](https://github.com/invoiceninja/app/issues/168)); the version list is also capped at 50 activities with no pagination, and free/trialing hosted accounts get no backups at all with no wire signal.
- Visual (block) designs — five renderer gaps the client now works around: no `tasks-table` renderer, an empty `blocks` list read as a block design, unguarded `properties`, a lone block's width ignored, unknown page sizes dropping the orientation; plus an archived design never reaching the refresh bundle (**O**, § Visual designer).
- Documents list — `GET /api/v1/documents` names no parent record, a deleted document leaves no trace a delta can see, `status=archived|deleted` reads a column the table doesn't have, and `type=` ANDs its values (the parent is **SHIPPED** 2026-10-19 ([invoiceninja#13365](https://github.com/invoiceninja/invoiceninja/pull/13365)), the rest **O**, § Documents list; the client fills "Linked to" from the records it has cached, and reads the parent once a server sends it).
- Run Template — the PDF is behind the *reports* permission while the job needs only `view`, a failed job polls as "still working" forever, and eight of the nine controllers authorize only the first record (**O**, § Run Template; found fixing [app#197](https://github.com/invoiceninja/app/issues/197)).
- Global search — without Elasticsearch `POST /api/v1/search` **ignores the query** and returns the whole company (up to 1000 clients with every contact, 3000 invoices, 3000 projects); with it, each hit's `name` is a translated pipe string and the score is dropped (**O**, § Global search; the client filters, parses and ranks on the device).
- Enable Banking ([invoiceninja#11988](https://github.com/invoiceninja/invoiceninja/pull/11988), open) — a Refresh spends two upstream calls per account before the throttle check, a non-React client is returned to `APP_URL`, reconnect can't preselect the bank, consent expiry isn't exposed; and Nordigen's descriptions join with a literal `\n` (**O**, § Enable Banking; unverified until probed, found 2026-12-03 building the app side).
- Found writing the new user guide (2026-12-14): `/update` runs migrations for anyone when `UPDATE_SECRET` is empty, the health check's Clear Cache does nothing, a reminder's late fee is added while that reminder is off, reminders turned on later never reach invoices already sent, vendors have a purge request but no route, and two Docker README errors (**O**, § Found writing the user guide).
- Found planning the user guide (2026-12-15): plan gates the server and the apps disagree on (PEPPOL, e-invoice files, portal domain, CSV reports, custom fields, designs, bulk email, schedules on Free), Free-plan settings dropped on save with no error, and the QuickBooks Automatic Taxes switch overwritten on sync (**O**, § Plan gates and settings found planning the user guide).
- Found writing the guide's error reference (2026-12-15): setup accepts PHP 8.1 though the release needs 8.2 (8.3 on v5-develop), the cron warning never comes back once cron stops, SMTP failures hidden (the test says only "Could not connect", self-hosted sends fail silently and still read Sent), the quote Approve message says "expired" for approved quotes, a catch-all "Attachment size is too large", login throttling answers 401/200 instead of 429, and smaller wording and logging slips (**O**, § Error messages found writing the user guide).
- Found in the user guide's final plan review (2026-12-15): self-hosted servers run `migrate --force` and clear caches every night (SchedulerCheck compares the version with a file path), and the white-label licence doesn't renew unless LICENSE_KEY is in .env, because applying it in the app doesn't save it there (**O**, § Found in the user guide's final plan review).
- Found writing the user guide (2026-12-17): 218 server bugs, verified against v5.14.1, grouped by area, most harmful first. The worst: a failed company restore leaves the company empty and tells nobody; a refund the gateway refuses is still saved as refunded; saving a pending payment marks it Completed; bouncing bank debits are retried without limit; a client's portal password is ignored by the contact's own link (**O**, § Found writing the full user guide).

**Shipped since this file was written** (kept for the record, no action left):
- **§§ A–E, E2, E3** — the list filter/sort PR, merged upstream 2026-05-17 (`db4aed2c5c`) + `tag_ids` 2026-06-01.
- **Calendar connect native callback** — `platform=flutter_native` on `/one_time_token`; both sides done.
- **Multi-rate inclusive tax** — server adopted the additive `InclusiveTax::backout` model 2026-07-09 (two small client-side residuals noted in that section).
- **`last_login`** (§ F5), **PEPPOL Singapore `government`**, and **`documents_public_by_default`** — all three landed server-side by 2026-09-08; see each section for the one client-visible caveat (`last_login` emits `0`, not `null`, for "never").
- **Found shipped 2026-09-28** (all released by v5.13.37, 2026-09-02): the PO PDF's vendor currency (`47fa071e6d`), `/refresh` minting the `is_system` token per (company, user) (`878b080b60`), bank-rule `is_empty` validation (§ U2) and five of the six reserved-date-keyword defects (§ Reserved date keywords), both in `fd8cd8ad6c`. The optional CORS `Access-Control-Expose-Headers: X-MINIMUM-CLIENT-VERSION` is also live (`app/Http/Middleware/Cors.php`).
- **Optional quote lines** (§ Optional quote lines) — `is_optional` modelled, left out of every total, and picked in the portal, in v5.14.0 (2026-11-25). It brought a new open item, § Optional quote lines: a confirmed selection locks the quote, and the app cannot see it.
- **`company_user.flutter_settings`** (§ H5) — the Flutter-only settings column and its dotted-path patch route, in v5.14.1 (2026-11-27). Used since 2026-12-08.
- **Found shipped 2026-11-29** (batch review against v5-develop `7891e63677`; each section's heading still reads O): the restored-quote activity (§ F3g, `43396edefd`), precheck `secret_required` in hosted mode (§ H2, `b3d9995322`), Apple token revoke (#13481), the endless-reminder template (§ Scheduled and bulk endless reminders), the activity-note `bank_transactions` filing (§ Activity notes (3), `c80e0fb4c8`), the previous period of a `custom` dashboard range and the B/JIS page sizes (§ Dashboard #4, § Visual designer #5), the Documents-list filters and `type=` OR, the `ClientExport` `' clients'` key, vendor contacts' `send_email` (`391244ce37`), the aging buckets' `CURDATE()` (now `companyToday()`), the unbraced `counter` repeat (`b0149a677b`), and the product bulk `set_tax_id` edit check (`ProductController::bulk` now filters by `can('edit')`). Reserved-keyword defect 4 is half done: `57b9422e0f` casts to `(int)`, so `:MONTH/n` no longer 500s, but `:MONTH/2026` still prints December.
- **In [invoiceninja#13524](https://github.com/invoiceninja/invoiceninja/pull/13524) (opened 2026-11-29)** — branch `fix/batch-2026-11-29` of the fork: the vendor payment email's doubled name, plus payment type and an escaped reference (§ The vendor payment email); `default_task_description`; report `custom` / `this_year` / `last_year` ranges dropping their last day on a datetime `date_key` (§ R, R18). Left out on purpose: the expense's public notes in the vendor email (they are client-facing, the notes of the invoice line the expense becomes, `ProjectRepository.php:165`), and the `blocks: []` fix (only designs our own client saved before 2026-10-08 carry it, so the app heals them instead).

**Provenance**
- **2026-05-15** — empirical curl probe vs `demo.invoiceninja.com`.
- **2026-05-17** — source-read of `app/Filters/*`; reclassified rows.
- **2026-05-17 (rev 2)** — every `app/Filters/...:line` citation
  re-verified TRUE against current source; client-side items confirmed
  fixed & shipped; restructured into this PR-scope spec; live re-probe
  refreshed the appendix to behavioral assertions.
- **2026-05-17 (rev 3)** — full 33-file `app/Filters` inventory +
  `app/Models/Client.php` schema cross-check. Corrected three claims:
  `currency_id`/`language_id` are `settings` JSON, not columns (§ A2);
  `assigned_user_id` already works via the column-guarded base
  `assigned_user_ids` (§ A3); expense `vendor_id` works via base, only
  `project_ids` is a real gap (§ C). All other claims (every
  `client_status` value set, the four `date_range` contracts, `status_id`
  Invoice-only, the ClientFilters/ExpenseFilters/TaskFilters method lists,
  `next_send_between` dual separator) verified TRUE.
- **2026-07-24** — backend catch-up review vs `v5-develop` HEAD `36f4a6b1c9`;
  §§ A–E / calendar / inclusive-tax re-verified against current server
  source and marked SHIPPED; §§ F, F1, F2, G, H re-verified still open.

The root failure mode: **`QueryFilters::apply()` does
`if (!method_exists($this,$name)) continue;`** — every unknown filter param
and every invalid `sort` column returns `200` with the unfiltered/default
set. Nothing 422s, so a client can't tell a typo/missing-filter from a real
empty result. That is why this list is needed and why the hygiene item is #1.

---

## Requested backend changes (PR scope)

> **STATUS 2026-07-24 — §§ A–E are SHIPPED upstream.** The filter PR
> specified below merged into the official `invoiceninja/invoiceninja`
> `v5-develop` as `db4aed2c5c` "List feature/sort" (2026-05-17), with
> `tag_ids` following in `273efd5ffb` (2026-06-01). Verified against the
> current server source: `ClientFilters` now has `group_settings_id`,
> `country_id`, `industry_id`, `size_id`, `classification`, `vat_number`;
> base `QueryFilters` has `custom_value1..4`, `client_ids`,
> `assigned_user_ids`, `tag_ids`, `updated_between`, `created_at`,
> `updated_at`, `date_range`, `due_date_range`; `ExpenseFilters` has
> `project_ids`, `vendor_ids`, `payment_type`; `ProjectFilters` has
> `assigned_user`; `TaskFilters` has `project_ids`. The Flutter client
> already consumes these (see `lib/ui/features/clients/client_filter_keys.dart`).
> **§§ F, F1, F2, G and H below remain open** — re-verified against current
> source on 2026-07-24. Kept in full as the record of what was asked for and
> why.


Each row: **R**equired / **O**ptional · target file · what to add · one
acceptance check. IDs in Invoice Ninja are Hashids — a CSV id filter must
decode via `$this->transformKeys(explode(',', $value))` (multi) or
`$this->decodePrimaryKey($value)` (single); see the existing
`QueryFilters::client_ids():446` / `ClientFilters::group():109` for the
pattern.

### A. `app/Filters/ClientFilters.php` — add the missing id/enum filters — **SHIPPED upstream**

`ClientFilters` has only `name`, `balance`, `between_balance`, `email`,
`client_id`, `id_number`, `number`, `group`, `filter`.

**A1 — Required: real-column filters that genuinely have no method.**
`clients.country_id`, `industry_id`, `size_id` (plain int FKs),
`classification`, `vat_number` (strings) are real columns
(`app/Models/Client.php` `$fillable`) with no filter method:

```php
public function country_id(string $value = ''): Builder
{
    if (strlen($value) == 0) return $this->builder;
    return $this->builder->whereIn('country_id', explode(',', $value)); // int FK, no decode
}
// same shape (int FK, no decode): industry_id, size_id
public function classification(string $value = ''): Builder
{
    if (strlen($value) == 0) return $this->builder;
    return $this->builder->whereIn('classification', explode(',', $value)); // string column
}
public function vat_number(string $value = ''): Builder
{
    if (strlen($value) == 0) return $this->builder;
    return $this->builder->where('vat_number', 'like', "%{$value}%");
}
```
- **R.** Make `id_number` and `number` LIKE/prefix (today `where('id_number',$v)`
  / `where('number',$v)` are exact — `number=000` returns 0, not `0001..`).
- **R (CSV gap).** `group_settings_id` — a single decoded `group=<hashid>`
  already works (`ClientFilters::group():109`); add a multi `group_settings_id`
  (`whereIn('group_settings_id', $this->transformKeys(explode(',', $v)))`).
- Accept: `clients?country_id=<id>` returns fewer rows than `clients` (today:
  unchanged — no method).

**A2 — `currency_id` / `language_id` are NOT columns.** Invoice Ninja stores
client currency/language inside the `clients.settings` JSON blob (`Client.php`
casts `settings => object`; there is no `currency_id`/`language_id` column).
A `whereIn('currency_id', …)` would error. Filtering these requires a JSON
path (`where('settings->currency_id', $v)`) **and** only matches clients with
an *explicit per-client override* — it does not reflect the
group→company settings cascade, so it's semantically partial. Treat as an
**Optional design decision**, not a one-line `whereIn`. (The Flutter client
gates these filters off until resolved.)

**A3 — `assigned_user_id` is NOT absent.** The inherited base
`QueryFilters::assigned_user_ids():435` is column-guarded and
`clients.assigned_user_id` exists, so
`clients?assigned_user_ids=<hashid,…>` **already filters today** (just
undocumented). **Optional:** add a singular `assigned_user_id` alias and
document it distinctly from the owner `user_id` (today both are conflated).
No Required backend work — the client can adopt `assigned_user_ids` now
(see § Client-side).

### B. Universal `custom_value1..4` filtering — **SHIPPED upstream**

No `custom_value*` filter method exists on the base or any entity (it's only
referenced inside `filter()` free-text search). Add to a shared trait / the
base so every entity with `custom_value1..4` columns (client, invoice, quote,
credit, payment, expense, PO, recurring, project, task, vendor) gets:

```php
public function custom_value1(string $v=''): Builder
{ return strlen($v)==0 ? $this->builder : $this->builder->where('custom_value1','like',"%$v%"); }
// custom_value2, custom_value3, custom_value4
```
- Accept: `invoices?custom_value1=<known>` narrows.

### C. `app/Filters/ExpenseFilters.php` — **SHIPPED upstream**

`categories` already exists (`:185`, CSV→`whereIn('category_id', transformKeys)`).
Inherited base methods already cover **single** `vendor_id`
(`QueryFilters:303`, decoded, column-guarded), `client_id` (`:294`) and CSV
`client_ids` (`:446`) — expenses have those columns, so those filters work
today. The genuine gap is **project filtering** — no `project_*` method
exists on `ExpenseFilters` or the base.

**R.** Add `project_ids` (the real gap):
```php
public function project_ids(string $v=''): Builder
{ if(strlen($v)==0) return $this->builder; return $this->builder->whereIn('project_id', $this->transformKeys(explode(',', $v))); }
```
**O.** Add a CSV `vendor_ids` convenience (single `vendor_id` already works
via base — this is only for multi-select):
```php
public function vendor_ids(string $v=''): Builder
{ if(strlen($v)==0) return $this->builder; return $this->builder->whereIn('vendor_id', $this->transformKeys(explode(',', $v))); }
```
- Accept: `expenses?project_ids=<id>` narrows (today: unchanged — no method);
  `expenses?vendor_id=<hashid>` already narrows via base.

### D. `app/Filters/ProjectFilters.php` — **SHIPPED upstream**

Add `assigned_user` / `assigned_user_ids` (mirror base
`QueryFilters::assigned_user_ids():435`). Accept: `projects?assigned_user_ids=<id>`
narrows.

### E. Base — `updated_between` — **SHIPPED upstream**

Only `created_between` exists (`QueryFilters:389`, 2-part on `created_at`).
Add the symmetric `updated_between` (2-part `start,end`, `whereBetween('updated_at',…)`).

### E2. Comparable date / numeric operators — **SHIPPED upstream** (was: in this fork)

`feat/list-filter-sort-gaps` now carries `QueryFilters::comparableDate()`
and rewires `created_at` / `updated_at` (base) + `date` / `due_date`
(`InvoiceFilters`, and new methods on `QuoteFilters` / `CreditFilters`)
through it. Contract the Flutter client relies on:

- **Canonical wire = PREFIX `op:value`** (`created_at=gte:2026-01-01`,
  `balance=gt:5000`). `op ∈ {lt,gt,lte,gte,eq}` via the existing
  `split()` / `operatorConvertor()`. `ClientFilters::balance()` already
  used this — the client now sends it (fixes the prior suffix
  `value:op` → `where(col,'=','op')` zero-row bug).
- **Bare value (no op prefix) keeps the historical default** — the date
  filters default to `>=`, so legacy `created_at=<date>` and other API
  clients are unchanged.
- **`whereDate` calendar-day semantics** for date-only values: `eq` is
  "that calendar day", `before`/`after` are day-granular. A value
  carrying a time component uses an exact `where`.
- **Malformed input is a silent no-op** (returns the unfiltered set, no
  422 — matches the framework's `method_exists` skip contract).
  `due_date()` previously had no try/catch and would 500 on an
  `op:value` wire; `comparableDate()` fixes that.
- **`split()` colon invariant:** a value must not itself contain `:`
  (the date filters use `explode(':', $v, 2)`; `balance` uses the
  unlimited `split()`). The client guarantees date-only / numeric
  values. The rolling **`rel:` relative token is resolved to an
  absolute value client-side** and never reaches the API.

Tests: `tests/Feature/QueryFilterEnhancementsTest.php` (created_at
gt/lte/eq-calendar-day, plain-date still `>=`, balance prefix, invoice
date/due_date, quote/credit date, malformed-is-safe).

### E3. `date_range` / `due_date_range` standardization — **SHIPPED upstream** (was: in this fork)

`feat/list-filter-sort-gaps` standardized the date-window filters on the
**base** `QueryFilters` so every entity behaves identically (resolves the
G.3 punch-list item below; the per-entity overrides described in the
Hygiene detail no longer apply on this branch):

- **`QueryFilters::date_range()`** (`:501`) is now arity-tolerant +
  column-aware: 2-part `start,end` → `whereBetween('date', …)`; 3-part
  `column,start,end` → `whereBetween(column, …)` when `column` is a real
  table column; 3-part placeholder `_,start,end` → defaults to `date`
  (absorbs the old Payment / Project / RecurringExpense contracts).
  Silent no-op on a non-existent column or unparseable bound.
- **`QueryFilters::due_date_range()`** (`:603`) now mirrors `date_range()`
  exactly, defaulting the column to `due_date`. This fixes the prior
  2-part-only guard that silently dropped the Flutter client's canonical
  3-part `due_date_range=due_date,<start>,<end>`. Inherited by
  Invoices / Quotes / Credits; no per-entity override needed.
- Flutter client wire: `date` "between" → `date_range=date,<s>,<e>`;
  `due_date` "between" → `due_date_range=due_date,<s>,<e>` (legacy 2-part
  `<s>,<e>` still parsed both client- and server-side).

Tests: `tests/Feature/QueryFilterEnhancementsTest.php` —
`testDateRange{Legacy,CanonicalThreePart}*`, `testPaymentLegacyThreePart*`,
`testDueDateRange{LegacyTwoPart,CanonicalThreePart,ThreePartOnQuotesAndCredits,MalformedIsSafeNoOp}`.

### F. `status_id` parity — **O**

`status_id` is defined **only** in `InvoiceFilters:148`. Optional: add the
same `whereIn('status_id', explode(',', $v))` to Quote/Credit/Payment/
PurchaseOrder/RecurringInvoice filters for cross-entity consistency. Low
priority — the official clients use the computed `client_status` for these.

### F1. `QuoteFilters::client_status` — missing `rejected` — **SHIPPED (server-side)**

`client_status` handles `sent / draft / approved / expired / upcoming /
converted` but has **no `rejected` branch**, so `client_status=rejected`
hits the global silent-no-op (returns the unfiltered set). Quotes do carry
`STATUS_REJECTED = 5` (set when a client rejects in the portal), and the
official clients expose a "Rejected" filter chip. Requested: add
`if (in_array('rejected', $status_parameters)) $query->orWhere('status_id',
Quote::STATUS_REJECTED);`.

**Raised from low priority (2026-09-14, invoiceninja/app#155.)** The closing
note here used to say the v2 client "already filters `rejected` locally as a
deliberate approximation (the chip narrows cached rows)" — that is no longer
true in either half. The chip was **removed**, precisely because it put
`client_status=rejected` on the wire, hit this silent no-op, and had its
locally-narrowed rows wiped by the next refresh. What ships now is a *tab*
(Quotes list + the consolidated dashboard panel), which sends **nothing** and
narrows the local cache only. That is correct but permanently under-reports a
count the dashboard displays, and no client-side change can fix it: nothing the
server exposes is a superset of "rejected". Adding the branch above lets the tab
declare `client_status: {'rejected'}` and drop out of `list_status_tabs_test`'s
`localOnly` set.

**UPDATE 2026-09-22.** The quote-cancellation work added a `cancelled` branch
to this same `client_status` method (`Quote::STATUS_CANCELLED = 6`), so the
method now handles `sent / draft / approved / cancelled / expired / upcoming /
converted`. **`rejected` was not added** — this item stays open and is now
about `rejected` alone. The v2 client ships `cancelled` as a server-backed tab
*and* chip and `rejected` as a local-only tab, which is the asymmetry this
section explains; see `docs/entity-lists.md` § Quote `rejected` is a tab but
not a chip.

**UPDATE 2026-10-15 — shipped.** The `rejected` branch landed a day after the
note above (`0809d57ea1`, 2026-09-23, tagged v5.13.44), in both
`QuoteFilters::client_status` and `BaseExport::addQuoteStatusFilter`. **Client
follow-up, not yet done:** the Rejected tab can declare
`client_status: {'rejected'}`, leave `list_status_tabs_test`'s `localOnly` set,
and become a chip — behind a ≥ 5.13.44 gate for self-hosted servers.

### F2. `app/Filters/PaymentFilters.php` — `company_gateway_id` — **O**

**Left out of the 2026-10-19 PR:** no client sends it yet, and v2 already
caches payments with `company_gateway_id`, so per-gateway tiles can be derived
locally.

`payments?company_gateway_id=<id>` is **silently ignored today** — confirmed
against the live demo server: a bogus id returns the full unfiltered set (same
silent-no-op as `status_id` above). The v2 client wants this to power
per-gateway stats on the Credit Cards & Banks detail (processed total + payment
count). Until it narrows server-side, the v2 client deliberately does **not**
render those tiles — a wrong, unfiltered number is worse than omitting them.

**O.** Add a single/CSV, hashid-decoded, column-guarded filter (mirrors
`ExpenseFilters::project_ids`):
```php
public function company_gateway_id(string $v=''): Builder
{ if(strlen($v)==0) return $this->builder; return $this->builder->whereIn('company_gateway_id', $this->transformKeys(explode(',', $v))); }
```
- Accept: `payments?company_gateway_id=<hashid>` narrows to that gateway's
  payments (today: unchanged — no method). A matching
  `client_gateway_tokens?company_gateway_id=` listing would also unblock the
  "clients with token billing" tile.

### F3. `GET /api/v1/activities` — no filters at all — **SHIPPED** in v5.13.50 (client works around it on older servers)

`ActivityController::index` takes a **bare `Illuminate\Http\Request`**, not a
filters class — unlike every other index controller. There is no
`app/Filters/ActivityFilters.php`, and `App\Models\Activity` (which extends
`StaticModel`) doesn't use the `Filterable` trait, so `Activity::filter($f)`
isn't even a callable scope. Consequently **every** param is ignored except
`rows` (sets `take()`, and only meaningfully on the `reactv2` branch — on the
default branch `listResponse`'s `paginate()` overrides it) and `reactv2`
(presence flag, switches to the `activity_string()` shape).

Live-probed 2026-08-23 vs `demo.invoiceninja.com`: `?user_id=<real actor>`,
`?user_id=<bogus>`, `?client_id=<real>`, `?entity=invoice` and no param at all
each return the **identical** 83-row company feed. Same silent-no-op as § F2.

This caused **invoiceninja/app#45** — the v2 client's per-user activity log
(`/settings/users/:id`) sent `?user_id=` and, trusting it, stamped every row
with the viewed user's name. Every user's Activity section listed every action
in the company, attributed to whoever was on screen.

**SHIPPED** in v5.13.50 ([invoiceninja#13368](https://github.com/invoiceninja/invoiceninja/pull/13368), `ebf1f17cfd`, merged 2026-10-20), but **not** as sketched
below: `QueryFilters::apply` ends in `withTrashed()` and `Activity` has no
`SoftDeletes`, so `Filterable` would throw. The PR applies `user_id` inline on
both branches, after the non-admin clamp, decoding each comma-separated id and
dropping any that don't decode (an array value is ignored). The original sketch,
kept for the record — add a `user_id` filter mirroring `app/Filters/TaskFilters.php:263`
(the wire format is hashed, so `decodePrimaryKey` is required):
```php
public function user_id(string $user = ''): Builder
{
    if (strlen($user) == 0) { return $this->builder; }
    return $this->builder->where('user_id', $this->decodePrimaryKey($user));
}
```
plus `use Filterable;` on `App\Models\Activity` and
`index(ActivityFilters $filters)` applying it on **both** branches. The
`reactv2` non-admin self-scope clamp (`if (!$user->isAdmin())
$activities->where('user_id', auth()->user()->id)`) must stay as the **outer**
bound so a client-supplied `user_id` can never widen a non-admin's scope.
The `activities` table already carries `index(['user_id','company_id'])`, so
the lookup is covered.
- Accept: `activities?user_id=<hashid>` narrows to that actor (today:
  unchanged — no method). A bogus id should return an empty set, not the
  full feed.

**Fixed client-side (no PR required):** the v2 client now reads the
denormalized `?reactv2` branch — whose nested `{label, hashed_id}` objects
carry each row's *true* actor — and filters to the viewed user locally, over a
fixed 250-row scan window. (The flat branch can't serve this even with the
filter above: its `user_id` column names the *record owner* on the 34-of-120
`activity_<N>` templates that have no `:user` token — ":contact viewed invoice
:invoice", "System failed to email invoice :invoice" — so filtering on it
re-attributes contact- and system-initiated rows to a person who didn't do
them. `activity_string()` omits the `user` object for exactly those.) Correct today; the server filter would just let it
stop over-fetching (and would fix the one residual: a rarely-active user in a
very busy account can fall outside the window).

**Adjacent bug spotted in the same path (not client-visible after the above) —
SHIPPED in v5.13.50 (invoiceninja#13368, `6789b0452e`), confirmed by a test that hit `Unknown
column 'assigned_user_id'`; `Activity` joins the tables-without-that-column list.**
`BaseController::listResponse` (`app/Http/Controllers/BaseController.php:1018`)
has no special case for `Activity`, so it falls through to the generic branch
and applies `$q->where('user_id', $user->id)->orWhere('assigned_user_id',
$user->id)`. The `activities` table has **no `assigned_user_id` column**
(`database/migrations/2014_10_13_000000_create_users_table.php:1075`), so any
user lacking `view_activity` who hits the non-`reactv2` path should take an
unknown-column SQL error. Confirmed 2026-10-19 by `ActivityApiTest`. Switching to
`reactv2` sidesteps it for the v2 client.

### F3b. `POST /activities/entity` — no notes filter, and the window is over *all* activity — **SHIPPED** 2026-10-19 ([invoiceninja#13365](https://github.com/invoiceninja/invoiceninja/pull/13365))

`ActivityController::entityActivity` (`app/Http/Controllers/ActivityController.php:86-104`):

```php
$default_activities = request()->has('rows') ? request()->input('rows') : 75;
$activities = $this->activityFeedQuery($default_activities)   // orderBy created_at DESC, take($n)
                   ->where("{$request->entity}_id", $request->entity_id);
```

One SQL statement, so the LIMIT applies to the record-scoped query — but there is no way to ask for
**notes only**. A comment is `activity_type_id = 141` and the client filters for it after the fetch,
so on a record whose newest rows are all invoice-created / email-sent / payment-applied, an existing
comment falls out of the window entirely and the app's Comments card and Comments tab both render a
silent zero. That is the surface invoiceninja/app#121 exists to make prominent, so the failure
is now visible rather than buried.

**Fixed client-side as far as it can be:** `kEntityActivityRows` sends `rows=200`, moving the cliff
out by 2.7× for one bounded payload. It is not a fix — a busy client can have 200 non-note rows.

**Ready for the PR** (2026-10-18), which accepts `activity_type_id` (comma-separated ints, applied
in SQL before `take()`): when the feed comes back a full 200 rows, `EntityActivityViewModel` asks
again with `activity_type_id: "141"` and merges the comments by `hashed_id`. An older server ignores
the param (demo 5.13.49 answered a `141` ask with types 4, 5, 10, 54), so `ActivitiesApi` narrows
client-side and stops asking for the session (`ignoresActivityTypeFilter`) —
`docs/comments-and-activity.md`.

**O.** Accept `activity_type_id` (or a `notes_only` flag) on this endpoint and apply it before the
`take()`, e.g. `->when($request->has('activity_type_id'), fn ($q) => $q->where('activity_type_id',
$request->activity_type_id))`. The `activities` table already indexes `client_id`.
- Accept: `POST /activities/entity {entity, entity_id, activity_type_id: 141}` returns only notes,
  and a record with 500 system rows and one comment returns that comment.

### F3c. `POST /activities/entity` narrows by user instead of 403-ing — **R (client-visible, no signal)**

Same controller: `if ($user->cannot('view', $entity)) { $activities->where('user_id',
auth()->user()->id); }`, and `ShowActivityRequest::authorize()` returns `true` unconditionally. So a
staff user without `view_client` gets a **200** carrying only the comments they wrote themselves.
Nothing on the wire distinguishes that from an empty feed, so no client-side logging can report it
and the user is told a record has one comment when it has twelve.

This also constrains the client's in-memory feed cache, which must key on the acting user rather
than the company — a company-scoped key would serve an admin's rows to a restricted user on the
same install.

**R.** Either 403 (consistent with the rest of the API) or return the narrowing in `meta` so a
client can say "showing only your own". The current shape is silent under-reporting.

### F3d. A comment can never be edited or deleted — **O** ([app#123](https://github.com/invoiceninja/app/issues/123))

`routes/api.php:181-184` exposes `activities` (index), `activities/entity`, `activities/notes` and
`activities/download_entity/{activity}` — and nothing else. No `Route::resource`, no bulk route, no
`PUT`/`PATCH`/`DELETE`. `ActivityController` has eight methods and none of them mutates an existing
row: every one of the ~22 `$activity->save()` sites in the backend is on a fresh `new Activity()`.
`Activity` does not use `SoftDeletes` and the `activities` table has neither `deleted_at` nor
`is_deleted` (`database/schema/mysql-schema.sql:61-92`), so even a soft delete has nowhere to land —
adding one needs a migration. The only rows that ever disappear go with a client purge, a company
purge or a company re-import; the only updates are FK rewrites during client/vendor merge and user
purge. React and the legacy Flutter app are add-only for the same reason (neither has an
`edit_comment` or `delete_comment` string). A typo, or a comment written on the wrong client, is
permanent on every client there is.

That was tolerable while comments were buried in an audit tab. They now sit above the fold on eleven
detail screens (invoiceninja/app#121), so the cost of a mistake is higher and more visible — and
app#123 is a beta user going to look for the buttons.

**Shipped client-side in the meantime** (app#123), which is the whole of what the app can do
honestly: a comment row carries a `⋯` menu with **Copy** (so a typo can be re-posted corrected) and
**View record**; a comment still queued in the outbox — and only while it has not gone on the wire —
can really be **deleted**, because dropping the outbox row means the note is never sent; and the Add
Comment dialog states in one line that a saved comment cannot be edited or deleted. That last line
exists only because this section is open, and goes when it closes.

**O.** `PUT`/`DELETE /activities/notes/{activity}` gated on `activity_type_id == 141` and the
authoring `user_id` (or `edit_all`), soft-deleting rather than hard-deleting so the audit trail
survives. Note this needs a `deleted_at` column on `activities` and `SoftDeletes` on the model —
`ActivityTransformer` exposes no `archived_at`/`is_deleted` today precisely because they don't exist.
- Accept: `DELETE /activities/notes/{activity}` on someone else's note returns 403; on your own it
  returns 200 and the row stops appearing in `POST /activities/entity`.

### F3e. Adding a comment sends no notification — **O (feature request, [app#121](https://github.com/invoiceninja/app/issues/121))**

`ActivityController::note()` (`:227-338`) validates, saves the `Activity` row, stamps the parent's
`client_id` / `project_id` / `vendor_id`, and returns `itemResponse`. There is no mail, no
notification, no event dispatch — so a comment left for a colleague is only seen if they happen to
open that record.

The reporter of app#121 asked for exactly this ("a proper convo system with email
notifications, ideally (internal and external would be cool)"). The client cannot do it; the app's
comments empty state now says so in as many words, which is the honest interim answer.

**O.** Dispatch on note creation, respecting the existing notification preferences: internal to the
company's users (excluding the author), and — if "external" is ever wanted — a separate, explicitly
opt-in flag, since these notes are internal by every current definition and none of the existing UI
warns otherwise.

### F3f. `GET /activities?reactv2` has no cursor, so a bigger window re-sends every row — **SHIPPED** in v5.13.50 ([invoiceninja#13368](https://github.com/invoiceninja/invoiceninja/pull/13368), `6ad717d58e`; client already uses it)

The `reactv2` branch is `orderBy('created_at','DESC')->take($rows)` and nothing
else: no `page`, no offset, no cursor. Without one, the `/activity` screen's
**Load more** re-asks for the newest `N + 250` rows and merges them into the
cached window (`mergeActivityWindow`, `lib/data/repositories/activity_window.dart`);
each step re-downloads every row before it, which is why that window is capped
at `kActivityWindowMax` (1000). The flat branch *does* page (`per_page` /
`page` through `listResponse`), but it carries no labels.

**The fix (shipped in v5.13.50).** Optional `before` — the **hashed id of an activity**
of the company — returns only the activities after it in feed order. The
server loads that row and compares its **stored** `created_at` exactly
(`created_at < X OR (created_at = X AND id < id)`), so there is no time-zone
conversion and no same-second race: `Activity` extends `StaticModel`, which
stores microseconds (`timestamp(6)`), while the payload's `created_at` is whole
seconds. The feed also orders by `id` after `created_at`, to match. An id that
isn't an activity of the company is a 422; without `before` nothing changes.
(The first draft, `before=<unix seconds>&before_id=<raw id>`, was dropped: Carbon
3 builds the timestamp in UTC while Eloquent stores wall-clock time, and the
row order inside a second follows microseconds, not ids.)
- Accept (`ActivityApiTest`): paging from a row inside a shared timestamp
  continues with the other row of that timestamp; two rows in the same second
  page by microseconds even when the earlier-written one is later; a
  non-admin's cursor stays inside their own rows; a foreign, undecodable,
  empty or array `before` is a 422.
- **Client:** `DashboardRepository.loadOlderActivities` sends `before` with the
  oldest held row's hashed id and appends the page (`appendOlderActivities`).
  A server without the cursor answers with the newest rows; `pageHonouredCursor`
  spots that, the company is remembered as cursor-less for the session, and
  Load more falls back to the growing window. With the cursor the cap is
  `kActivityCursorWindowMax` (2500). See `docs/activity-timeline.md`.

### F3g. "Restored quote" activities name no quote and the wrong person — **O**

`app/Listeners/Quote/QuoteRestoredActivity.php` (`v5-develop`, read
2026-11-17) has two defects in `handle()`, both visible in every feed:

1. **No `quote_id`.** It sets `client_id`, `company_id` and
   `activity_type_id` but never `$fields->quote_id`, unlike every sibling
   (`QuoteArchivedActivity` line 52, `InvoiceRestoredActivity`,
   `CreditRestoredActivity`). `activity_24` is `":user restored quote :quote"`,
   so the row has nothing to fill `:quote` with and nothing to link to:
   React prints the bare noun ("restored quote Quote"), and the row opens the
   client, not the quote.
2. **The wrong actor.** Line 51 sets `$fields->user_id` from
   `event_vars['user_id']` (the person who restored it), then line 53
   overwrites it with `$event->quote->user_id` — the quote's **owner**. Any
   restore by someone other than the owner is attributed to the owner.

- **Fix:** add `$fields->quote_id = $event->quote->id;` and delete line 53.
- Accept: restoring another user's quote writes an activity with that quote's
  `quote_id` and the restoring user's `user_id`.
- **Client:** nothing to undo. `ActivityFormatter` fills a token the row has
  no value for with an em dash (`kActivityMissingValue`), so the sentence reads
  "restored quote —" rather than naming a quote "Quote"; the actor stays wrong
  until the server fix, since the wire has no other copy of it.

### F4. No wire field expresses a "pending invite" — **O** (client now under-claims)

**Left out of the 2026-10-19 PR:** a derived `is_invite_pending` adds nothing the
response doesn't already carry (`email_verified_at`, `has_password`,
`oauth_provider_id`, `last_confirmed_email_address`), and it misreports an
invite whose email was corrected (`last_confirmed_email_address` gets the old,
never-confirmed address).

`UserTransformer` (`app/Transformers/UserTransformer.php:64`) exposes
`email_verified_at` via `User::getEmailVerifiedAt()`
(`app/Models/User.php:814-821`) — an integer Unix timestamp, or literal `null`.
That is the **only** per-user verification signal on the wire, and null on it
means four different things:

1. an invited user who never accepted;
2. a **hosted** account owner who never clicked the verification email —
   `CreateUser` back-dates the column only `if (Ninja::isSelfHost())`
   (`app/Jobs/User/CreateUser.php:70-72`);
3. **anyone who has ever changed their email address** — `UserController::update`
   nulls it and mails a fresh confirmation (`:174-176`);
4. self-hosted **account owners** created before that self-host branch landed
   (`9c2e5c2de4`, 2021-03-08) — there is no backfill migration. Only owners go
   through `CreateUser`; see the table below.

Note the asymmetry, because it is not the one you would guess. `POST
/api/v1/users` — the invite path — reaches `app/Factory/UserFactory.php:21-36`
via `StoreUserRequest::fetchUser()`, and that factory never touches
`email_verified_at`. So the *only* creation-time setter is `CreateUser`, which
runs at **account signup** and not for teammates:

| | account owner | invited teammate |
|---|---|---|
| **hosted** | null until they click — often forever | null until they click |
| **self-hosted** | back-dated at signup | null until they click |

Self-hosted is therefore where a null is *most* likely to mean a real
un-accepted invite, and hosted is where it is noisiest.

Cases 2-4 are active, working users. The v2 client badged all of them
"Pending invite" on the roster, which put an alarming label next to a live
audit trail — **invoiceninja/app#47**, reported as "this looks like the
account was compromised".

`confirmation_code` can't rescue it either: `UserRepository::save()` mints one
for *every* saved user (`app/Repositories/UserRepository.php:89-91`),
`VerifiesUserEmail::confirm()` sets `email_verified_at` **without** clearing it
(`app/Http/Controllers/Traits/VerifiesUserEmail.php:57` — only the
password-setting sibling at `:103-104` clears it), and it is not in the
transformer at all.

**O.** Expose a derived boolean the clients can trust — either
`'is_invite_pending' => $user->email_verified_at === null && $user->confirmation_code !== null`
(after making `confirm()` clear the code, so it stops meaning "was ever
invited"), or simply `'is_verified' => $user->isVerified()` plus honest client
wording. `last_confirmed_email_address` (`UserTransformer.php:71`) already
distinguishes case 3 and could stay as-is.
- Accept: two users, one invited-never-accepted and one who just changed their
  email, are distinguishable from the payload alone. Today they are identical.

**Fixed client-side (no PR required):** the roster badge now says only what the
flag supports — verification pending — on every platform. Since
invoiceninja/app#150 the client also *acts* on the flag, for the optional
"hide unverified users from Assigned User fields" preference, and it separates
case 1 from cases 2-4 without any server change by conjoining three fields the
transformer already sends: `has_password` (`UserFactory::create`, the invite
path, never sets a password, so every other case has one), `oauth_provider_id`
(an OAuth signup is password-less *and* unverified), and
`last_confirmed_email_address` (an OAuth user who changes their address trips
all three of the others at once, because `UserController::update` nulls
`email_verified_at` and the four `oauth_*` columns together). The **O** below
still stands and would let the client drop all three heuristics: a derived
`is_invite_pending` would answer directly what this has to infer. It deliberately does
**not** gate the per-user activity feed, since cases 2-4 legitimately have
history, and it is deliberately not suppressed per-platform either: per the
table above, the invite path leaves the column null on hosted and self-hosted
alike, so there is nowhere it would be safe to hide.

### F5. `last_login` never means "last login" — **SHIPPED (server-side)**

> **STATUS 2026-09-08 — done, both halves.** `app/Transformers/UserTransformer.php:58`
> is now `'last_login' => $user->last_login ? Carbon::parse($user->last_login)->timestamp : 0,`
> and `app/Factory/UserFactory.php:29` is now `$user->last_login = null;` — the
> seed is gone. The field is finally truthful.
>
> **One deviation from the spec below, and the client must handle it:** the
> transformer emits **`0`**, not `null`, for a user who has never signed in. So
> the v2 client's "never" test is `== 0`, not a null check — and `0` must render
> as `never`, not as an em dash (`—` means *absent*; "has never signed in" is a
> fact). `User.lastLogin` is `@Default(0) int` on the Flutter side, so convert
> through `epochSecondsToUtcOrNull` before formatting. Kept below as the record
> of the original ask.


Two independent defects, and both must be fixed or the field stays unusable.

**(a) `Carbon::parse(null)` returns *now*.** `app/Transformers/UserTransformer.php:58`:

```php
'last_login' => Carbon::parse($user->last_login)->timestamp,
```

`users.last_login` is `datetime` `nullable` with no default
(`database/migrations/2014_10_13_000000_create_users_table.php:272`), so a row
whose column is null silently reports the moment of the request. Live-probed
2026-08-23 vs `demo.invoiceninja.com`, whose users have a null column:
`GET /users` returned `1787485663`, then `1787485667` four seconds later —
tracking request time. The adjacent `getEmailVerifiedAt()`
(`app/Models/User.php:814-821`) already models this correctly by returning
`null` for a falsy column.

**(b) `UserFactory` seeds the column at creation.**
`app/Factory/UserFactory.php:29` sets `$user->last_login = now();` on a brand
new user, so a teammate created through `POST /api/v1/users` reports their
*creation* time from the very first request. Fixing (a) alone does not make
"never signed in" representable — it just swaps one wrong timestamp for
another.

**R.** Both:
```php
// UserTransformer.php:58
'last_login' => $user->last_login ? Carbon::parse($user->last_login)->timestamp : null,
```
```php
// UserFactory.php:29 — drop the seed
- $user->last_login = now();
```
`app/Listeners/User/UpdateUserLastLogin.php:58` already owns the column on a
real sign-in, so dropping the seed loses nothing. Precedent for (a) is in the
same directory: `app/Transformers/VendorTransformer.php:100` emits
`(int) $vendor->last_login` with no `Carbon::parse`, and does not have this bug.
- Accept 1: a seeded or migrated row with a null column reports `null`, and the
  value stops changing between two identical GETs. (This is what the demo probe
  above measures — run it before and after.)
- Accept 2: a user created via `POST /api/v1/users` who has never signed in
  reports `null`, not their creation timestamp.

Until then the field is unusable and the v2 client renders it nowhere — which
also rules it out as a "has never acted, so the empty activity log is real"
signal for § F4.

### F6. Activity types 48–52 discard the acted-upon user — **half shipped** (client consumes it)

> **STATUS 2026-09-28.** `fd8cd8ad6c` did the first half: each
> `app/Listeners/User/*UserActivity.php` now sets `$fields->notes` to the
> target's name. The retemplate did not happen — `lang/en/texts.php:771-775`
> still read `":user created user :user"` — so the server's own renderer still
> names the actor twice. The client fills the second `:user` from `notes`
> (`ActivityFormatter`); rows written before the fix have no `notes` and keep
> the actor-only fallback. Remaining ask: retemplate to `:user … :notes`.

`texts.activity_48..52` (`lang/en/texts.php:770-774`) are
`":user created user :user"`, `":user updated user :user"`, … — two different
people. The wire carries one. `Activity::activity_string()` resolves `:user`
through `matchVar()` to `$this->user`, the **actor**, and nothing else
(`app/Models/Activity.php:549`); `array_merge` collapses the duplicate token to
a single `user` object, so any renderer substitutes the actor into both slots
and prints "Alice created user Alice".

The target's identity is dropped before it reaches the DB. The six listeners in
`app/Listeners/User/` pass the acted-upon user only as the `$entity` argument
(e.g. `CreatedUserActivity.php:52-59`), and `ActivityRepository::save()` uses
`$entity` for just `account_id` and `createBackup()` — which returns
immediately for a `User` (`app/Repositories/ActivityRepository.php:82`). The
`activities` table has one user column, `user_id`
(`database/migrations/2014_10_13_000000_create_users_table.php:1053`).

**O.** `PurgedUserActivity.php:47-53` already solves this for `PURGE_USER`: it
stores the actor in `user_id` and the target's *name* in `notes`, which is why
`activity_166` (`"User :notes was purged by :user"`) renders correctly. Do the
same for 48–52 — set `$fields->notes = $event->user->present()->name();` in
each listener and retemplate to `":user created user :notes"`.
- Accept: an admin creating a user produces a row naming both people. Today it
  names the admin twice.

**Fixed client-side (no PR required):** `ActivityFormatter` falls back to an
actor-only sentence ("Alice created a user") when the template still carries
two `:user` tokens. The check counts tokens rather than hardcoding the types,
so the translated template comes back on its own once this ships.

### F7. `TaskAssigned` never fires — assigning a task notifies nobody — **SHIPPED** 2026-10-19 ([invoiceninja#13365](https://github.com/invoiceninja/invoiceninja/pull/13365)) ([app#148](https://github.com/invoiceninja/app/issues/148))

`TaskRepository::save` has two branches — the calendar-event one under a cache lock
(`app/Repositories/TaskRepository.php:181-196`) and the ordinary one (`:197-202`) — and **both** run
`$task->fill($data); $task->saveQuietly();`, at `:187` and `:200`. The notification guard sits after
them, at `:204`:

```php
if (isset($data['assigned_user_id']) && $data['assigned_user_id'] != $task->assigned_user_id) {
    TaskAssigned::dispatch($task, $task->company->db)->delay(2);
}
```

`assigned_user_id` is `$fillable` (`app/Models/Task.php:105`), so by the time the comparison runs
`fill()` has already copied `$data['assigned_user_id']` onto the model and the two sides cannot
differ. `grep -rn "TaskAssigned" app/` finds exactly one dispatch site, so
`app/Jobs/Task/TaskAssigned.php` is unreachable: no assignment notification has ever been sent, on
create **or** on reassignment — the latter being the case a user is most likely to report.

Nothing changes client-side. The app has always sent `assigned_user_id` on every task write
(`Task.toApiJson`), and app#148 added the picker that makes an assignment easy to set from an
invoice or quote line, which is what surfaced this.

**SHIPPED** 2026-10-19 (invoiceninja#13365), as proposed here, dispatching after the final save so a new task has its
number. The fix as proposed: Capture the previous value *before* `fill()` — e.g.
`$previous = $task->assigned_user_id;` above the branch — and compare against that after the
save. Note `getOriginal('assigned_user_id')` is not a substitute: `saveQuietly()` resyncs the
original before the guard runs.

### H. `task_statuses/sort` endpoint — **O** (client now works around it)

There is **no** `POST /api/v1/task_statuses/sort` route (only `tasks/sort`
exists; `routes/api.php` registers the `task_statuses` resource + `/bulk`
only, and `TaskStatusController` has no `sort` method). The v2 client
previously POSTed there to persist drag-reorder of task statuses (Settings →
Task Statuses and the kanban column headers) → **404** (treated as a
conflict on outbox drain).

**Fixed client-side (no PR required):** the v2 client now reorders a status
the way `TaskStatusController::update` already supports — a single
`PUT /api/v1/task_statuses/{id}` carrying the moved status's new
`status_order`, which trips `$task_status->isDirty('status_order')` and runs
`TaskStatusRepository::reorder()` to shift + renumber every sibling (1..N).
The client sends the insertion slot = the moved status's new successor's
current `status_order`. **O.** If you later add a `task_statuses/sort` route
mirroring `TaskController::sort` (`{status_ids}` → renumber), the client
could batch a multi-move into one request; until then per-move PUTs are
correct and sufficient (status counts are tiny).

### H2. `POST /login/precheck` reports `secret_required` in hosted mode — **O** (client works around it)

**Left out of the 2026-10-19 PR:** cosmetic only — React and v2 both ignore the
flag on hosted, so it shows only when someone reaches hosted through the
self-hosted toggle, and login is never blocked.

`LoginController::precheck` returns `'secret_required' => (bool) config('ninja.api_secret')`,
but `ApiSecretCheck::handle` passes every request through when `Ninja::isHosted()`, whatever
`API_SECRET` is set to. So a hosted server with `API_SECRET` configured reports a secret that
none of its routes will check. The React client never notices (it only shows the secret field
when it is itself self-hosted); the v2 login's step 2 does, when a user reaches the hosted server
through the Self-Hosted toggle.

**Client-side (no PR required):** the v2 login uses `secret_required` to hide the API secret
field when false, and when true only to *label* it required and move focus to it on Enter — it
never blocks a login on it (it does block on a confirmed-but-empty TOTP code, which comes from
the user's own record). A wrong or
missing secret comes back from `/login` as the 403 "Invalid secret". **O.** Report
`secret_required` as `config('ninja.api_secret') && !Ninja::isHosted()`, mirroring the
middleware.

### H3. Quote `cancel` exists on `v5-develop` only — **released in 5.13.44+** (client gates on it)

`BulkActionQuoteRequest`'s `action` rule on the released 5.13.43 (`v5-stable`) has no `cancel`,
so a quote Cancel there is a 422; `v5-develop` accepts it and logs activity 170 ("quote
cancelled"). On **self-hosted**, the quote list's bulk Cancel and the single-quote action are
offered only when the server reports a version ≥ 5.13.44 (`ServerFeatures.quoteCancel`,
`lib/app/version.dart`); an unknown version counts as unsupported. **Hosted is exempt**: it runs
current code (React offers Cancel there with no gate), but its `x-app-version` is set from an
`APP_VERSION` env value that lags — `invoicing.co` sent `5.13.32` on 2026-10-01, which hid Cancel
from every hosted user until the exemption. **O (hosted):** keep `APP_VERSION` in step with the
deployed code, so the header can be trusted. Drop the self-hosted gate once every supported
install is past 5.13.44. The same helper gates the task calendar's `activity_dates` month fetch
at 5.13.43, with the same hosted exemption.

### H4. Free-text `filter=` matches one phrase everywhere but clients — **Declined** ([invoiceninja/invoiceninja#13433](https://github.com/invoiceninja/invoiceninja/pull/13433), closed 2026-11-09; client works around it, permanently)

`ClientFilters::filter` splits the search on spaces and requires every word to match some column;
every other entity's `filter()` LIKEs the whole text, so `filter=s22 120hz` finds nothing for
"Samsung Galaxy S22 5G OLED 120Hz Screen" (user feedback, 2026-11). The PR gave every `filter()` a
`QueryFilters::whereEveryWord()` (AND of words, each OR'd across the filter's columns). **Declined for
cost:** on a production dataset the filter already takes ~3 s to establish that nothing matches
(it scans joined tables and JSON columns, so no B-tree index helps), and repeating the OR chain per
word took the page SELECT from 3.1 s to 6.0 s for two words and to 13.0 s for five; the maintainer's
view is that this workload wants Elasticsearch. **Client, for good:** every local search matches
each word on its own, every repository but clients sends only its most selective word
(`serverSearchTerms`) and pages through the superset, and a search whose answer is already local
makes no request at all (`SearchFetchMemo`) — `docs/local-search-matching.md` § Every list search
matches each word on its own and § A search the cache already holds in full makes no request.
`serverSplitsSearchWords` stays `true` only on `ClientRepository`.

### H5. `company_user.settings` is replaced whole, and a non-admin's save without it blanks it — **O** (client works around it)

Found 2026-11-19 fixing [app#198](https://github.com/invoiceninja/app/issues/198) (saved views lost on sign-out, now synced under `settings.flutter_saved_views`). Read from the server source, not measured.

- **Whole-object replace.** `UserRepository::save` (`PUT /users/{id}`) and `CompanyUserController::update` (`PUT /company_users/{id}`) both set `company_user.settings` to the request's object. Every client sends a copy it loaded earlier. React's User Details sends the user as it was at page load (its later `/refresh` calls do not update that copy), so a React save puts back every `flutter_` key as it stood then. The client merges saved views by id with tombstones (`docs/user-settings-storage.md` § Saved views are merged by id, never adopted whole), but nothing can merge a key whose newer value the server has already thrown away.
- **A non-admin's save blanks it.** The non-admin branch of `UserRepository::save` does `$cu->settings = $data['company_user']['settings'] ?? '';`, so a `company_user` body without `settings` (just notifications, say) erases the whole object: columns, accent colour, dashboard, saved views. Neither client sends one today; it is a trap for the next one that does.

**Ask:** merge top-level keys (`array_merge($cu->settings, $request settings)`, null removing a key) on both routes, or add a `PATCH` that does; and leave `settings` untouched when the request does not carry it.

**Proposed instead (2026-11-19):** a column only the Flutter apps write. [invoiceninja#13472](https://github.com/invoiceninja/invoiceninja/pull/13472) adds `company_user.flutter_settings` and `PUT /company_users/{user}/flutter_settings`, which patches by dotted path (null removes a path). The column is not fillable, so React's whole-user save cannot reach it. The app moves onto it once a release carries it.

**STATUS 2026-11-28: SHIPPED in v5.14.1** (2026-11-27): `03b3d5ec2f` plus `a26d5745a8` ("keep objects as objects, and an empty string as a value": the patch is read from the raw JSON body, so `{"x":""}` stores `""` and only a JSON `null` removes a path). `CompanyUserTransformer` now emits `flutter_settings` (an empty object when unset) beside `settings` / `react_settings`, so `/login` and `/refresh` carry it. The route authorizes only the user themselves (`auth()->user()->id == $this->user->id`) and answers with the `UserTransformer` user. The app has not moved yet. Gate on the field being present in `company_user`, not on a version: on 2026-11-28 `invoicing.co`'s `X-APP-VERSION` still read 5.13.49.

### H6. No list route reads several records by id — **O** (client batches its writes instead)

Found 2026-11-30 profiling a 5,000-client / 10,000-invoice account on a slow Windows laptop. Read from the server source, not measured.

A list page mounts a name label per row, and each resolves its client (vendor, project, …) by id. With no way to ask for several ids, the client sends one `GET /clients/{id}` per uncached id: up to 50 per invoice page. (It now stores them in one write, `docs/sync.md` § Ids asked for together are stored in one write, but the requests remain.)

- `ClientFilters::client_id` takes one id (and maps it to `id`).
- `QueryFilters::client_ids` filters `client_id`, which `clients` does not have (`tableColumns()` check), so on `/clients` it is a silent no-op.
- `QueryFilters::with` is an `orWhereIn` merged into an otherwise unfiltered list, so `?with=a,b,c` returns the whole list with those rows added, not just them.
- `VendorFilters` / `ProjectFilters` have no id filter at all.

React avoids the lookups by embedding: `GET /invoices?include=client.group_settings,project`.

**Ask:** override `client_ids` in `ClientFilters` as `whereIn('id', transformKeys(explode(',', …)))` (as `client_id` already maps to `id`), and the same `vendor_ids` / `project_ids` on their own filters. The client would then fetch a slice as `GET /clients?client_ids=…&per_page=<slice size>&status=active,archived,deleted`.

### H7. A client logo upload resets the client's settings overrides — **O** (client works around it)

Found 2026-12-01 adding Company Details at client scope ([invoiceninja#13499](https://github.com/invoiceninja/invoiceninja/discussions/13499)). Read from the server source, not measured.

The logo goes up as `POST /clients/{id}` multipart (`_method=PUT`, `company_logo`), which React and admin-portal both send with no other field. `UpdateClientRequest::prepareForValidation` then seeds `$input['settings']['currency_id']` with the company's currency because `settings` is absent, so `ClientController::update` → `ClientRepository::save` fills `settings = {currency_id}` and `uploadLogo` adds the logo: every other client override (language, payment terms, terms, name, its own currency) is gone. `GroupSettingController::update` guards against exactly this (`if (!$request->file('company_logo'))` skips the save); the client route does not.

The app follows the upload with `PUT /clients/{id}` `{settings: <the local row's overrides + the new logo>}` (`restoreClientSettingsAfterLogo`).

**Ask:** skip `client_repo->save` when the request carries `company_logo` (as the group controller does), or only seed `settings.currency_id` when the request carries `settings`.

### H8. Portal access hardening (`temporary_url`, key login, OTP) — **O** (on `turbo124/v5-develop` only; the client ships ahead of it)

Dave's 2026-12 portal work (commits `146d3185fe`, `85441767c4`, `94fd2a2e74` on his fork) replaces `client_hash` / permanent `key_login` access with `POST /one_time_token/temporary_url` and adds `enable_portal_key_login` / `portal_link_otp_after_days`. The client side, and how it works against servers before and after, is `docs/viewing-the-portal-as-a-contact.md`. Dave's answers (2026-12-03): existing companies stay off and his next release shows a modal about it; no vendor `contact_key` (the vendor portal is its purchase orders); the bare-string response is final; it ships in his next release.

Open:

1. **Both keys are missing from `CompanySettings::$free_plan_casts`**, so `filterSaveableSettings` strips them on a free hosted save. Dave: "I'll add it to the freeplan casts." Verify on staging before hosted goes live.
2. **A save that leaves the keys out resets them.** `CompanySettingsSaver::saveSettings` rebuilds from `CompanySettings::defaults()`, and an installed admin-portal build (built_value) drops settings keys it doesn't model — so its company save turns the OTP off and key login off. This app's save carries them through `rawSettings`. **Declined** (Dave, 2026-12-03: "an edge case I can live with"). Asked: keep the stored value of these two when a save omits them, as `pdf_variables` is kept. The updated admin-portal sends both back, so only installs that never update are affected.
3. **Unverified / optional:** the dashboard target redirects without `silent`, so browsing the portal from it stamps documents Viewed; `loginUsingId(…, true)` remembers the admin's browser as the client; the link is reusable for its five minutes (`Cache::get`, not `pull`); `view` (not `edit`) is enough to act as the contact.

### H9. The client portal's dashboard message is plain text — **O** (feature request, beta feedback 2026-12-06)

`resources/views/portal/ninja2020/dashboard/index.blade.php` prints `custom_message_dashboard` as `<pre>{{ … }}</pre>`, so a link in it is not clickable and nothing can be laid out. The ask: render it as the portal's custom header and footer are (`PortalHtmlSanitizer`), and the three invoice / quote messages with it. It already cascades: the view reads the client's merged settings (`PortalComposer`), so the app offers it at group and client scope (React: company only).

### H10. The PDF drops the words "values" and "labels" from public notes — **O** (bug, beta feedback 2026-12-08)

`PdfBuilder::getTableTotals` prints public notes through `str_replace(["labels", "values"], ["", ""], …)`, and terms through `str_replace("labels", "", …)`, so those words vanish from the PDF wherever they appear, inside other words too ("Our values" prints "Our "). Seen on the Business design (a quote's public notes); the editor and the record screen show the text intact. The replace looks meant for the `$labels` / `$values` tokens only. Fix: drop the replace, or match only the tokens.

### H11. Only four custom fields per record — **O** (feature request, beta feedback 2026-12-10)

A user wants more than four custom fields on an invoice (a project number, a name, production details, a location and more). Every entity has exactly four columns (`custom_value1..4`), `company.custom_fields` labels four slots per entity (`invoice1..4`), and the PDF variables are `$invoice.custom1..4` (`HtmlEngine`, `MakesInvoiceValues` for line items). React and both apps share the limit. The ask: more slots, which means a migration on every entity table, four more keys per entity in `custom_fields`, the PDF variables, the filters (`custom_value*` in `QueryFilters`) and the exports. The client draws each slot from the company's `custom_fields`, so it would follow once the server sends more.

### H12. No date range custom field type — **O** (feature request, beta feedback 2026-12-10)

The same user wants a custom field holding a span, from one date to another. The types are `single_line_text`, `multi_line_text`, `switch`, `dropdown` (an option list) and `date`, and the PDF prints each through `Helpers::formatCustomFieldValue`, which formats a `date` with the company's date format and prints anything else verbatim. A range the client stored on its own (`2026-12-01|2026-12-05`) would print raw on the PDF, so it waits for the server: a `date_range` type, stored as two ISO dates, printed as two formatted dates. Today two `date` fields (from / to) do it, at the cost of two of the four slots (H11).

### H13. A deleted project still holds its number — **O** (feature request, invoiceninja/app#243)

`UpdateProjectRequest` (and the store request) checks `number` with `Rule::unique('projects')->where('company_id', …)`, which counts deleted and archived projects, so a number used once can never be reused. The user asks for deleted projects to free their number. Fix: ignore `is_deleted` rows in the rule (and decide whether archived ones count). The app shows the 422 under the field.

### H14. No preset public notes for new quotes or invoices — **O** (feature request, beta feedback 2026-12-10)

A user wants every new quote to start with the same public notes (a text or a table to fill in). The settings have preset terms and footers per document type (`quote_terms`, `quote_footer`, `invoice_terms`, …, applied in `QuoteService::fillDefaults` / `InvoiceService::fillDefaults`), but public notes only ever come from the client's own `public_notes`. `purchase_order_public_notes` exists in `CompanySettings` but nothing reads it except `MapSettings` (purchase orders take the vendor's notes). The ask: `quote_public_notes` and `invoice_public_notes` (and `credit_`), used by `fillDefaults` when the document has none and the client has none, and the PO one actually applied. The app would show them as Company Details → Defaults fields, beside the terms and footers.

### H15. A new quote never takes the client's public notes — **O** (bug, found 2026-12-10)

`QuoteService::fillDefaults` copies `client->public_notes` only `if (! isset($this->quote->public_notes))`, and every client sends the key on create (the app sends `public_notes: ""`), so it is always set and never filled. `InvoiceService::fillDefaults` uses `empty()` and fills it. Fix: `empty()` for the quote, as for the invoice.

### H16. A multi-line custom field prints on one line — **O** (bug, beta feedback 2026-12-10)

A multi-line text custom field (`<entity>N|multi_line_text`) keeps its line breaks as typed in every client (the app's field takes Enter as a new line), but the PDF joins the lines: `Helpers::formatCustomFieldValue` has no `multi_line_text` case, so the value goes into the HTML as it is, where a newline is only a space. A user types `<br>` to get a second line, which then shows as `<br>` in every client. Fix: a `multi_line_text` case that keeps the line breaks (`nl2br` on the escaped value, or `white-space: pre-line` on the custom field's element in the templates).

### H17. Turnstile is checked only when a token is sent — **O** (spam signups, 2026-12-09)

Dave reported spam account creation. `AccountController::store` verifies a Cloudflare Turnstile token only `if ($request->has('cf-turnstile-response'))`, so a signup that sends none goes through. React sends its token as `cf-turnstile`, which the server never reads, so React's check is not verified either; `CreateAccountRequest` has the `cf-turnstile` rule commented out. Since 5.1.43 the app sends its token under both names (docs/signup-turnstile.md). **Asks:** require a token on hosted signups (either name); add `admin.invoicing.co` to the allowed hostnames of site key `0x4AAAAAAAO8cuP69uruzdUz` (React's), which the app's check runs on; and pick the moment to enforce, since app versions already installed send no token and their email signup would then fail until they update. Google, Microsoft and Apple signups (`/oauth_login`) check no token.

### H18. An approved quote's invoice reaches the client at once, with reminders — **O** (feature request, beta feedback 2026-12-08)

With `auto_convert_quote` on (the default), `QuoteService::approve` converts the quote, calls `markSent()` on the new invoice (which runs `setReminder()`) and the portal redirects the client to it (`ClientPortal/QuoteController::approve`). A German user asked that the client not get the invoice right away; a business may need to review it first. The app now says all this in Workflow Settings ("Convert approved quotes to invoices"). **Ask:** a choice to convert an approved quote into a draft invoice: not marked sent, no reminders, no redirect (the portal then shows the quote as approved).

### H19. No legal note for reverse charge or tax exemption — **O** (feature request, beta feedback 2026-12-10)

A German user selling to clients in other countries must print a note such as "Reverse charge" / "Steuerschuldnerschaft des Leistungsempfängers" on those invoices, and writes it into each group's footer by hand. The tax rules already know the case (`app/DataMapper/Tax/*/Rule.php` mark an EU business sale as reverse charge; the line item tax category has `reverse_tax`), and the e-invoice sends `vat_reverse_charge`, but nothing prints it. **Ask:** when a document's tax treatment is reverse charge (or exempt), add the localized legal note to the PDF (a `$reverse_charge_note`-style variable, or automatically near the totals), in the client's language. Today a per-client or per-group footer or terms (client ⋮ → Settings → Company Details → Defaults) does it by hand.

### H20. No donation receipt or cancellation invoice document type — **O** (feature request, beta feedback 2026-12-10)

The same user also issues donation receipts ("Spende" / Zuwendungsbestätigung) and cancellation invoices ("Stornorechnung"). Neither is a document type: the server has invoices, quotes, credits, purchase orders and recurring invoices; `cancel` sets an invoice's status and makes no document. A credit is the closest to a cancellation invoice, and Custom Labels can rename "Credit" (but for every credit). **Ask:** a cancellation document generated from an invoice (a credit linked to it, titled as a cancellation, numbered in its own series), which German practice expects; donation receipts are rarer and could stay an invoice with its own design.

### H21. No push for the task timer on the lock screen, Dynamic Island and Android — **O** (held: Hillel 2026-12-10, "anything which needs backend changes hold off")

The task timer is coming to the iPhone's Live Activity (Lock Screen, Dynamic Island, StandBy, the Watch's Smart Stack) and Android's ongoing notification (design: `~/.claude/plans/timer-everywhere-design/`). Each updates itself only while the app runs on that phone, so a timer stopped on the Mac, the web or another phone keeps ticking on a phone whose app is asleep, and an iPhone's activity is also mirrored into its Mac's menu bar beside the Mac's own ninja. **Asks, in order:** (1) push-to-update on hosted: on any change to a task's `time_log` that starts or stops a timer, send the user's registered iPhones an ActivityKit `update` / `end` push (APNs, `liveactivity` push type, the activity's push token, which the app registers per device) and the Play build an FCM data message, so the timer stops everywhere within seconds; a route to register and drop those tokens per device and user. (2) Later, push-to-start as an opt-in ("Show timers started on other devices", off by default), since Apple requires an alert with it. Self-hosted servers can't send Apple pushes (no key) and the F-Droid build has no FCM, so both keep the honest fallback: the timer corrects itself when the app next runs. Until (1) ships the iPhone part is on TestFlight only; whether it goes public without push is Hillel's call.

### H22. The bug-report form has no Linux (or macOS) option for the Flutter app — **O** (held: Hillel 2026-12-10)

invoiceninja/invoiceninja's issue form offers the interface "Flutter (Android/iOS/Windows Desktop)", so a Flatpak user on Arch Linux had nowhere to say so (invoiceninja/app#247, transferred from the main repo). **Ask:** add Linux and macOS to that option (`.github/ISSUE_TEMPLATE`), or point Flutter app reports at invoiceninja/app.

### H23. Calculate Taxes gives 0% silently when no tax region is selected, and clears the default tax — **O** (found 2026-12-10, invoiceninja/app#247; held)

A German company with Calculate Taxes on and no region ticked under it got 0% on every line: `BaseRule::isTaxableRegion` is false unless the client's region has `tax_all_subregions` or its subregion `apply_tax`, and nothing tells the user. Every company save carrying `calculate_taxes: true` also blanks `settings.tax_name1..3` / `tax_rate1..3` (`UpdateCompanyRequest::prepareForValidation`), so the Default Tax Rate the user picked came back empty (the app now hides that picker while the switch is on, React still shows it). The user wanted "the standard tax on everything unless a product or line overrides it" with automatic taxes. **Asks:** select the company's own country (or say why it's 0%) when Calculate Taxes is turned on; consider honouring a default rate for domestic sales instead of clearing it.

### H24. The web app's resized table columns lose their widths on save — **O** (bug, found 2026-12-13)

React's notes editor (TipTap, `resizable: true`) stores a dragged column width only as `colwidth="200"` on each cell, plus `<col style="width: 200px">` in a `<colgroup>` it regenerates on every save. `Purify::clean` (`app/Services/Pdf/Purify.php`, run on `public_notes` / `private_notes` / `terms` / `footer` by `Request.php`) has no `colwidth` in `$allowed_attributes`, so the cell attribute is dropped on the first save. On reopen, TipTap 3.35.1 (the version React's lockfile resolves) reads a width back only from the cell's `colwidth` or a `<col width="…">` *attribute* (`utils/parseColwidth.ts`), never from the `<col style>` it writes. So every resized table reverts to equal columns the next time the record is opened and saved. Measured with the real `Purify::clean` over a TipTap table: `colwidth` gone, the `<col style>` kept. **Fix (one line):** add `'colwidth' => ['*']` to `$allowed_attributes`. The Flutter app does not depend on it: it writes widths as a cell `style="width: …"`, which both Purify and TipTap keep.

### H25. A line can link only one task (or expense) to its invoice — **O** (candidate for Release 3; Hillel to decide; found 2026-12-14)

`InvoiceService::linkEntities` (run on every invoice save from `BaseRepository::save`) clears `invoice_id` on every task and expense linked to the invoice, then sets it again from the lines' `task_id` / `expense_id`, one per line (`app/DataMapper/InvoiceItem.php`). So an invoice cannot carry one line for several tasks: all but one would stay uninvoiced, unlocked and billable again. The app's task line grouping therefore splits or heads lines and never merges them (`docs/invoice-task-lines.md`); expense grouping (Release 2) has the same limit. **Ask, if combined lines are wanted:** let a line carry several ids (for example a `task_ids` array beside `task_id`, linked by `linkEntities` and kept by `InvoiceItem`), or a separate `invoice_id` link the client sets on the tasks that `linkEntities` does not clear.

### R. Reports — what the client works around — **O**

Found while rebuilding the Reports screen (2026-10), from `app/Export/CSV/BaseExport.php`, the
`Reports/*Controller`s, `app/Services/Report/*` and probes of `demo.invoiceninja.com`. Each row
is something the client now works around; none blocks it. Ordered by what a fix would buy.
`docs/reports.md` has the client side of each.

| # | What the server does | What it costs | Fix |
|---|---|---|---|
| R1 | **A preview cell's `id` is the field name, and `hashed_id` is null for the row's own entity** (`BaseExport::processMetaData`). | A row cannot be linked to its record. The client asks for `<entity>.id` as an extra column (a second request the first time, because a non-empty `report_keys` pins the column set) and strips it back out. | Put the row's own hashed id in `hashed_id`. One line. |
| R2 | **`product.id` in `report_keys` returns the raw integer**; `product.hashed_id` returns the hashed one. `RecurringInvoiceItemExport` resolves its parent under the `invoice.` prefix. | Per-report exceptions in the client's row-id table. | Hash `product.id` like every other entity's; accept `recurring_invoice.id` on the item export. |
| R3 | **No cell carries its currency.** The row's currency is a separate ISO-code column whose key differs by report (`client.currency_id`, `payment.currency`, `expense.currency_id`, `vendor.currency`). | The client keeps a per-report "which column is the currency" declaration; a report with none is treated as the company's currency. | A `currency_id` on money cells (or on the row). |
| R4 | **Numbers are formatted with the *company* currency's separators and precision**, whatever the row's currency, and per-row exchange rates arrive rounded. `ClientExport` / `CreditExport` re-format an already formatted string for `display_value`. | The client parses with the company currency's notation and ignores `display_value` for figures; converted cross-currency totals are not offered because the rates would make them wrong. | Send the raw decimal in `value`. |
| R5 | **Service reports have no JSON form** (profit and loss, aged receivables ×2, client balance, client sales, tax summary, user sales; `ProductSalesExport` has no `returnJson` either). | The client reads the CSV back with a generic heading / facts / table parser and falls back to the download when a file does not fit. Headers are localized, so nothing can be matched by name. | `?output=json` for the service reports, even as `{sections: [{title, currency, columns, rows}]}`. |
| R6 | **A failed report job has no failure signal** — the hash is never written, so `reports/preview/{hash}` and `exports/preview/{hash}` answer 409 "Still working" for ever. | The client polls to its budget and offers *Keep waiting*, which can never succeed. | Write a failure marker under the hash and answer 422/500 with a message. |
| R7 | **Profit and loss requires `is_income_billed` and `include_tax`** (422 without them) **but never reads `include_tax` or `is_expense_billed`** (`ProfitLoss.php`). `TaxPeriodReport` reads `is_income_billed` unguarded. | Two of the three P&L toggles did nothing; the client stopped offering them and always sends what is required. | Either honour them or stop requiring them; guard the tax-period read. |
| R8 | **Filters accepted and ignored**: `include_deleted` on payments, contacts and documents; the date range on the aged-receivable summary and the project report; a status value the report does not know (recurring `draft`, expense `uncategorized`, quote `cancelled`) returns *everything* rather than nothing. | The client offers only the filters a report honours (`ReportDefinition.filterFields`), audited by hand. | Reject or honour; an unknown status should match no rows. |
| R9 | **Purchase-order reports filter on `client_id`**, not the vendor; **the task report has no project filter**. | Neither filter can be offered on the server's reports (Task Items, built on the device, filters by project itself). | `vendors` on the PO exports; `projects` on the task export. |
| R10 | **`ARDetailReport` calls `count()` on `clients` when it is a string** (TypeError → the job dies → R6). | The client offers that report a single-client filter (`client_id`) rather than the multi-select. | Normalize `clients` to an array. |
| R11 | **The activity report's `date` is written in the company's display format**, not ISO — and so are the task report's `task.start_date` / `task.end_date` (`TaskExport::iterateLogs` formats them with `date_format_id`). | The client shows the activity column as text; it re-parses the task dates with the company's `format_dart` pattern (`withCompanyDates`) — `d-m-Y`'s `18-10-2026` had read as the year 18. | ISO in `value`, formatted in `display_value`. |
| R12 | **The optional `created_at` column answers with the header `"texts."`** — the key is in none of the report-key maps, so `ctrans('texts.')` resolves nothing. | The client relabels it. | Add the keys. |
| R13 | **A missing `send_email` is taken for `true`** (`GenericReportRequest::prepareForValidation`, likewise the product-sales and project requests), and the email branch answers `{"message": "working..."}` — the same key and shape a job id arrives in. A user with neither admin rights nor `view_reports` has it forced to `true` and their filters blanked. | Any client that omits the key to mean "no" gets the report emailed instead of returned, and polls the words "working..." as a job id. This shipped: opening a file-only report emailed it. The client now always sends the key and refuses to poll a reply that is not a token. | Default a missing `send_email` to `false`; answer the email branch with a distinct key (`{"queued": true}`) or status (202). |
| R14 | **The task report filters whole tasks by `calculated_start_date`** (the earliest entry's day) **and writes every entry of a matched task** — there is no per-entry range (`TaskExport::addDateRange` / `iterateLogs`). | "My hours last week" is not answerable: a task begun earlier is missing however much of it was last week, and a task kept brings entries outside the range. The client builds **Task Items** on the device instead (`/tasks?activity_dates` into Drift, each entry tested on its own day), which therefore has no server file, email or schedule. | Accept `activity_dates` on `reports/tasks` (or a `reports/task_items` route) and drop the entries outside the range in `iterateLogs` — then the client can offer the file, the email and a weekly timesheet schedule. |
| R15 | **Every entry row of the task report carries the task's whole `task.duration`** (`$task->calcDuration()`). Since 5.13.44 (`8a2d48a36c`) the export writes entry rows only when `task.time_log` is asked for, and otherwise one row per task — whose `task.start_time`, `task.end_time` and `task.duration_words` are blank, since `TaskDecorator` has none of the three. | Summed, a ten-entry task counted ten times; the client always asks for the entry rows on screen and merges them into one per task (`collapsedToRecords`). Its downloaded or emailed file is the server's one-row form, so those three columns are blank in it. | `task.duration` per entry on an entry row (it is `task.time_log`); add `start_time`, `end_time` and `duration_words` to `TaskDecorator`. |
| R16 | **Grouped and typed-XLSX task output loses the entry rows**: `buildRow` captures `raw_rows` in `convertFloats` before `iterateLogs` runs. | `groupedReturnJson` and the emailed spreadsheet of an *expanded* report are a row per task with the entry fields blank. | Capture the raw rows per entry. |
| R17 | **`calculated_start_date` is NULL on every task not saved since the column was added** (`2023_07_18_214607`, no backfill), and `activity_dates` requires it. | Such a task is in no ranged task report, and in Task Items only if the device already holds it. | Backfill it from `time_log`. |
| R18 | **A `custom` range on a timestamp `date_key` drops its last day.** `BaseExport::addDateRange`'s `custom` case is `whereBetween($date_key, [Carbon::parse($start), Carbon::parse($end)])`, and a bare end date parses to 00:00 — the same bug `created_between` had (shipped in #13365). Measured 2026-11-18 on the demo: clients report `2026-11-18…2026-11-18` → 0 rows, `…2026-11-18 23:59:59` → 25. | Every custom range on clients / contacts / vendors / products / activity / documents / credits lost its last day, and a one-day range (Today) matched nothing. The client sends `<date> 23:59:59` for a timestamp key (`ReportDefinition.rangeEndsAtTimestamp`). React has the same bug. | `->endOfDay()` the end when it has no time part. |
| R19 | **No `today` range anywhere** — not in `BaseExport::addDateRange`, not in `MakesDates::calculateStartAndEndDates` (charts, schedules, statements). An unknown token falls back to this year (reports) or this month (charts, schedules). | The reports' Today is sent as a `custom` range; the dashboard does not offer Today; a schedule made from Today is seeded with fixed dates, so a daily "today's report" email is not possible. | Add `today` (and `yesterday`) to both switches. |
| R20 | **`status=overdue` on a report takes in what isn't overdue** (`BaseExport::addInvoiceStatusFilter`): `due_date < Carbon::now()` is true from midnight of the due day itself, and the ungrouped `orWhere('partial_due_date', '<', now())` matches any invoice whose deposit date has passed, whatever its status (paid, cancelled, draft). | The AI assistant's `build_report` refuses `overdue` and points to the invoice list. The Reports screen still offers it. | The predicate of `InvoiceFilters::overdue`, in one nested `orWhere`. |

The report routes are throttled at 20 a minute. The client's auto-run is debounced, superseded
rather than queued, and never retried on its own, and a comparison is a second request — so a
reader changing filters quickly can still reach the limit; a 429 is shown as a state with a
Retry.

### G. Hygiene — highest leverage

1. **R (non-breaking first).** Unknown filter param → surface in a
   `meta.warnings: []` envelope key (always-on, additive, safe). Then add an
   **opt-in strict mode** (`?strict=true` or `X-Strict-Filters: 1`) that
   `422`s on unknown param / invalid sort. A hard 422 by default would break
   existing integrations that lean on silent-ignore — ship the warning
   envelope first.
2. **R.** Invalid/unknown `sort` column: same — echo the applied sort in
   `meta` and/or warn; today it silently falls back to
   `ensureDefaultOrder()` → `orderByDesc(getQualifiedKeyName())`
   (effectively `<table>.id DESC`), so the client can't detect disagreement.
3. ~~**R.** Standardize `date_range` to **one** contract — recommend 3-part
   `column,start,end` with `column` defaulting to `date` — and apply it on
   the base so all entities behave identically.~~ **SHIPPED in this fork —
   see § E3** (`date_range` + `due_date_range` now unified on the base;
   the four-contract divergence below is the pre-fork state).
4. **O.** `filter=<text>` OR-scope: today LIKE on the primary display column
   only; users expect e.g. an invoice search to match the client name.
5. **O.** Honor `*` as a wildcard in LIKE filters (or document that values
   are always `%v%`-wrapped) — `name=Bob*` returns 0 today (literal `*`).
6. **R.** Publish the per-endpoint **filter + sortable-column contract** in
   the public API reference (today aspirational on most list endpoints) and
   document `status` (lifecycle) vs `client_status` (computed business
   status) — the overload is correct server-side but undocumented and the
   official clients historically conflated them.

**Compatibility constraint:** the official React client already emits
`project_ids`, `assigned_user_ids`, `client_ids`, `categories`,
`date_range` (with column), `created_between`, lifecycle on `status`. Prefer
these exact names for any new param — see [§ React-parity](#react-parity-note).

See [§ Acceptance & rollout](#acceptance--rollout) for done-criteria.

---

## How to verify a row

Self-contained — runs against the public demo (canned read-only creds; the
demo dataset resets periodically so assert **behavior** — "narrows vs
baseline" / "unchanged" / "422" — not exact counts):

```
BASE=https://demo.invoiceninja.com/api/v1
curl "$BASE/clients?per_page=100" \
  -H "Content-Type: application/json" \
  -H "X-API-SECRET: password" \
  -H "X-API-TOKEN: TOKEN" \
  -H "X-Requested-With: XMLHttpRequest"
```

A row is **fixed** when changing the param value changes the response
(different count/order, or 422 on a malformed value). Today almost every
unknown param returns 200 with the unfiltered set — that's the bug class.

## What the base `QueryFilters` already provides

`app/Filters/QueryFilters.php` is inherited by **every** per-entity
`*Filters`. Each method is **column-guarded** (`in_array('<col>',
Schema::getColumnListing($table))`) → it works on **any** entity whose table
has that column, even with no entity-specific method. This is load-bearing:
it means `assigned_user_ids` already filters clients, `vendor_id` already
filters expenses, etc. — those are *not* gaps.

| Param | Behavior | Source |
|---|---|---|
| `status=active,archived,deleted` | Entity **lifecycle** (`deleted_at`/`is_deleted`). Distinct param from computed `client_status`; never collide server-side. | `QueryFilters.php:172` |
| `created_at=<date\|ts>` | `created_at >= Carbon::parse(value)`. **Plain value only** — an operator suffix (`:gt`) throws and is swallowed → unfiltered. | `:238` |
| `updated_at=<date\|ts>` | `updated_at >= value`. Same plain-value contract. | `:257` |
| `created_between=<start>,<end>` | `whereBetween('created_at', …)`. **2-part.** No `updated_between` exists. | `:389` |
| `date_range=<start>,<end>` | `whereBetween('date', …)`. **2-part, base contract** (overridden inconsistently — see Hygiene). | `:415` |
| `due_date_range=<start>,<end>` | `whereBetween('due_date', …)`. 2-part. | `:463` |
| `client_id=<id>` | single, decoded hashid, column-guarded. | `:294` |
| `vendor_id=<id>` | single, decoded hashid, column-guarded → **filters expenses/POs today**. | `:303` |
| `client_ids` / `assigned_user_ids` | multi, CSV of **hashids** (`transformKeys`), column-guarded → `assigned_user_ids` **filters clients today** (clients.assigned_user_id exists). | `:446` / `:435` |
| (dispatch) | Unknown param → `if (!method_exists(...)) continue;` (**silent 200**). Invalid `sort` → `ensureDefaultOrder()` → `orderByDesc(getQualifiedKeyName())` ≈ `<table>.id DESC`. | `:88` / `:123` |

`per_page` is capped `min(abs(input), 5000)`, default 20
(`app/Http/Controllers/BaseController.php:606`).

## Legend

- ✅ Works — server honors the param.
- ⚠️ Partial — works with unexpected semantics (exact where LIKE expected).
- ❌ Silently ignored — 200 OK, set unchanged, **no server method exists**
  (genuine backend gap → in PR scope).
- 🔁 Historical — server supports it; the symptom was a *client* wire-format
  / param-name mismatch, **already fixed & shipped client-side** (see
  § Client-side — FIXED). **No backend action.**
- 🚫 Not implemented.
- **untested** — wanted by the app; no controlled probe yet.

## Per-endpoint evidence (supporting detail)

Skipping small reference endpoints (designs, payment_terms, tax_rates,
webhooks, tokens, schedulers, subscriptions, company_gateways,
expense_categories, transaction_rules) — state filtering only.

### GET /api/v1/clients — `app/Filters/ClientFilters.php`

`ClientFilters` adds only `name`, `balance`, `between_balance`, `email`,
`client_id`, `id_number`, `number`, `group`, `filter`. Rest is inherited or
absent (→ § A).

| Param | Current | Backend ask |
|---|---|---|
| `filter=<text>` | ✅ LIKE on `name` | OR name + number + contact name/email (G.4) |
| `name=<text>` | ✅ LIKE | keep |
| `status=active,archived,deleted` | ✅ base `:172` lifecycle | keep (correct lifecycle param) |
| `number=<value>` | ⚠️ exact (`number=000`→0) | LIKE/prefix (§ A) |
| `id_number=<value>` | ⚠️ exact (`:91`) | LIKE substring (§ A) |
| `email=<value>` | ⚠️ exact, via `whereHas('contacts', email = v)` relationship (`:71`) | LIKE substring on the contact email |
| `balance=gt\|lt\|gte\|lte\|eq:<n>` | ✅ **prefix**-operator (`ClientFilters::balance:43` + `QueryFilters::split` — `explode(':')[0]` is the operator); a value with no `:` is silently dropped, not treated as `=`. `between_balance` uses `min:max` (`:60`) | keep; document both shapes (this row read "suffix-operator" until the Clients status tab started depending on it) |
| `created_at=<date>` plain | ✅ base `:238` | keep |
| `created_between` | ✅ base `:389` | keep |
| `country_id` `industry_id` `size_id` | ❌ no method (real int-FK columns) | § A1 (Required) |
| `classification` `vat_number` | ❌ no method (real string columns) | § A1 (Required) |
| `group_settings_id` | ⚠️ single decoded `group=` works (`:109`); no CSV | § A1 (CSV gap) |
| `currency_id` `language_id` | 🚫 not columns — in `clients.settings` JSON | § A2 (Optional, JSON, partial) |
| `assigned_user_id` | ⚠️ works via inherited base `assigned_user_ids` (`QueryFilters:435`, column-guarded); undocumented | § A3 (Optional alias only) |
| `custom_value1..4` | ❌ no method anywhere | § B (Required) |
| `user_id` vs `assigned_user_id` | ⚠️ both unchanged | disambiguate owner vs assignee, or deprecate one |

### GET /api/v1/invoices — `app/Filters/InvoiceFilters.php`

| Param | Current | Backend ask |
|---|---|---|
| `filter` | ✅ LIKE on `number` | OR + client name + po_number (G.4) |
| `client_id`/`client_ids` · `status_id` (`:148`) · `client_status` (draft\|paid\|unpaid\|overdue\|cancelled) · `overdue` · `status` lifecycle · `date`/`due_date` `>=` · `due_date_range` | ✅ | keep |
| `overdue` (note) | ✅ `InvoiceFilters::overdue():197` is a **no-arg** method; the dispatcher calls it whenever `overdue` is present and **ignores the value** (`overdue=false` still filters to overdue). Send only when active. | keep |
| `date_range=<s>,<e>` 2-part | ✅ inherits base `:415` (re-probed: far-future range → 0) | keep; standardize arity (G.3) |
| `project_id`/`project_ids` | ❌ no method | add `project_ids` (hashid CSV) |
| `start_date`/`end_date` | 🔁 no such method — the window is `date_range` (historical client naming; now sends `date_range`) | none (use `date_range`); optional aliases |
| `custom_value1..4` | ❌ | § B |

### GET /api/v1/quotes · /credits — `Quote/CreditFilters.php`

`filter`, `client_id`, `status` lifecycle, `created_between`, `client_status`
(quote `draft\|sent\|approved\|expired\|upcoming\|converted`; credit
`draft\|sent\|partial\|applied`), `date_range` (base 2-part) → ✅ keep.
`status_id` ❌ → § F (optional). `custom_value1..4` ❌ → § B.

### GET /api/v1/payments — `app/Filters/PaymentFilters.php`

`filter`, `client_id`, `status` lifecycle, `client_status`
(`pending\|cancelled\|failed\|completed\|partially_refunded\|refunded\|partially_unapplied`)
→ ✅. `date_range` ⚠️ **3-part** `_,start,end` (`PaymentFilters:275`, uses
`$parts[1]`,`$parts[2]`, `isset($parts[2])` required; a 2-part value
silently no-ops) → standardize (G.3). `status_id` ❌ → § F. `custom_value*`
❌ → § B.

### GET /api/v1/expenses — `app/Filters/ExpenseFilters.php`

`filter`, `client_id`, `status` lifecycle, `client_status`,
`payment_type`, `amount`, `number`, `has_invoices`, `match_transactions`
→ ✅. `categories=<id,id>` ✅ (`:185`, hashid CSV→`whereIn('category_id',…)`;
canonical name — `category_id` was never a method; the client now sends
`categories`, fixed). `project_ids`/`vendor_ids` ❌ → § C.
`custom_value1..4` ❌ → § B.

### Task scheduling fields — what exists, and the one gap

`tasks.due_date` (DATE) and `tasks.estimated_duration` (unsigned int, **seconds**)
shipped 2026-08-31 (`2026_08_31_002012_add_due_date_to_tasks_table.php`); both
are `$fillable`, validated `bail|sometimes|nullable|…`, and in `TaskTransformer`
(read from the server checkout, not asserted from memory). A demo-server `GET
/api/v1/tasks` row carries both keys — `due_date: ''`, `estimated_duration: null`
— so the fields are deployed on hosted. This client reads and writes them
(invoiceninja/app#149).

**The gap: there is no scheduled start *time*.** `due_date` is date-only and
`estimated_duration` has no anchor, so a job booked for 14:00–16:00 can only be
expressed as a future `time_log` block — and `Request::checkTimeLog` forbids a
running entry that precedes anything, so starting work on such a task must
consume the block, losing the booked clock time for good. A nullable
`tasks.scheduled_start` (DATETIME) would close it; nothing else can, since the
time-log entry is capped at four elements (`StoreTaskRequest.php`) and
`TaskMeta` is a closed single-field DTO.

Two smaller notes. `TaskRepository::roundTimeLog` rounds each entry's end
*after* `checkTimeLog` has run, so a **stored** log can overlap even though a
submitted one cannot — a client reading "the last entry's stop is the max stop"
relies on that not happening. And `is_date_based` is parsed by this client's
`TaskApi` and read nowhere; React sets it for quick-log and weekly entries.

### GET /api/v1/tasks — `app/Filters/TaskFilters.php`

Canonical server names: `project_tasks=<hashid>` (single, `:97`,
`where('project_id', decode)`) ✅; `task_status=<hashid,…>` (CSV, `:236`,
`whereIn('status_id', transformKeys)` **plus `whereNull('invoice_id')`** —
filtering by status also hides invoiced tasks, server-side) ✅;
`client_status=invoiced\|uninvoiced\|is_running` ✅; `assigned_user`,
`user_id`, `hash`, `number` ✅. `project_id`/`status_id` 🔁 — no such method;
this was the headline "visible UI bug" but it was a *client* param-name
mismatch, **fixed & shipped** (client now sends `project_tasks`/`task_status`).
Optional: add `project_ids`/`status_id` aliases for cross-entity
consistency. `custom_value1..4` ❌ → § B.

### GET /api/v1/projects — `app/Filters/ProjectFilters.php`

`filter`, `client_id`, `number`, `status` lifecycle → ✅.
`date_range=<col>,<start>,<end>` ⚠️ **3-part with explicit column**
(`ProjectFilters:152`, `$parts[0]` must be a real column) → standardize
(G.3). `assigned_user`/`assigned_user_ids` ❌ → § D.

### GET /api/v1/recurring_invoices · /recurring_expenses

`filter`, `client_id`, `status` lifecycle, `client_status` ✅.
`next_send_between` ✅ but accepts **both** `|` and `,` separators — pick one
+ document. `frequency_id`, `product_key` (rec. invoices) ✅. `date_range`
(recurring_expenses) ⚠️ **2-part `$parts[0],$parts[1]`**
(`RecurringExpenseFilters:243`) — a *fourth* contract → standardize (G.3).
`custom_value1..4` ❌ → § B.

### GET /api/v1/purchase_orders · /vendors · /products · /bank_transactions

| Endpoint | Notable gaps |
|---|---|
| purchase_orders | `status_id` ❌ (use `client_status=draft\|sent\|accepted\|cancelled` — a plain `whereIn`; `sent` exact only from 5.13.44, `8fd2c0ede3`; `received` has no branch); no `date()` / `due_date()` comparison — only the base `date_range` / `due_date_range` windows (the client converts a comparator to the window that means the same); `custom_value1..4` ✅ via base (§ B) |
| vendors | `number` ⚠️ exact (confirmed on the demo server); `vat_number`/`id_number` substring ❌; `country_id`/`currency_id` ❌; `assigned_user_ids`, `custom_value1..4`, `created_at`/`updated_at` and `created_between`/`updated_between` ✅ via base |
| products | `product_key` ✅ exact; `filter` ✅ LIKE on product_key/notes; no enum filters needed |
| bank_transactions | `name` ✅; `client_status=unmatched\|matched\|converted\|deposits\|withdrawals` ✅; `bank_integration_ids` ✅; `date_range` ⚠️ Payment-style 3-part → standardize (G.3) |

### Two base `QueryFilters` gaps the client works around — **O**

**2026-10-19:** a comma list in `client_id` still matches nothing, but no client
sends one (v2 uses `client_ids`), so it was left out of the PR.

- **`created_between` / `updated_between` drop the window's last day.** Both
  run `whereBetween(column, [Carbon::parse($start), Carbon::parse($end)])` on a
  TIMESTAMP column, and a bare end date parses to its 00:00 — so
  `created_between=2026-10-16,2026-10-16` matched nothing created on the 16th
  (measured on the demo server, 5.13.47: 0 rows, against 25 with
  `…,2026-10-16 23:59:59`). The client appends ` 23:59:59` to a bare end date
  (`timestampWindowsForServer`). React sends the same bare dates and has the
  same bug. Fix: `->endOfDay()` the end bound when it has no time part.
  **SHIPPED** 2026-10-19 ([invoiceninja#13365](https://github.com/invoiceninja/invoiceninja/pull/13365)) as `col >= start AND col < end + 1 day` for a bare end date; an
  end with a time is still compared exactly, so the client's suffix means the
  same on both servers and stays for older ones.
- **`client_id` takes one id.** It runs `decodePrimaryKey($client_id)` on the
  whole value, so `client_id=a,b` decodes nothing and every list answered it
  with zero rows (measured on all nine client-scoped lists). The list param is
  `client_ids` (5.13.13+), and the client now sends several clients there
  (`clientScopeForWire`). Not a defect as such — but `client_id` could reject
  a comma list with a 422 instead of returning an empty page.

### GET /api/v1/activities — no filters class

No `app/Filters/ActivityFilters.php` exists; the controller never invokes the
filter pipeline. `user_id` ❌, `client_id` ❌, `entity`/`entity_id` ❌ (those
belong to `POST /activities/entity`, whose `ShowActivityRequest` whitelists
domain entities only — **`user` is not among them**, so there is no per-entity
route to a user's log). `rows` ⚠️ (honored only on the `reactv2` branch),
`reactv2` ✅ (presence flag → `activity_string()` shape, unpaginated),
`per_page`/`page`/`include=user` ✅ (generic, default branch only). See § F3.

### GET /api/v1/users — verification & last-login fields

`email_verified_at` `int|null` — the only verification signal, and it conflates
"never accepted an invite" with three flavours of active-but-unconfirmed user
(§ F4). `last_login` ⚠️ **always populated, often wrong** — `Carbon::parse(null)`
returns now, so a user who has never signed in reports the request time
(§ F5). `last_confirmed_email_address` `string` — non-empty means the user
changed their address and hasn't re-confirmed. `confirmation_code` ❌ not
exposed.

## Client-side mismatches — FIXED (not part of this PR)

These were **Flutter client** bugs (wrong param name / wire format) against
already-working server params — all fixed & committed 2026-05-17. Listed so
the backend reviewer knows they need **no backend work**. *(Flutter-repo
context — not required to action this PR.)*

1. ✅ Lifecycle now sent on `status` (was `client_status` on Client/Vendor,
   nothing elsewhere — archived/deleted views were silently empty).
   Resolves the quote/payment `client_status` collision.
2. ✅ Client `created`/`updated` send a plain date (no `:gt`); server `>=`.
3. ✅ Tasks send `project_tasks` (single) + `task_status`.
4. ✅ Expenses send `categories` (CSV). Expense **`vendor_id`** (single) and
   `client_id`/`client_ids` already work via the inherited base methods;
   only `project_ids` is a real backend gap → § C.
5. ✅ Invoices/quotes send the (working) 2-part `date_range`; the dashboard
   invoice KPI sends a closed `date_range`.

**Available with no backend change (client can adopt now):**
`assigned_user_ids` (CSV hashids) already filters **clients** and any entity
whose table has `assigned_user_id`, via the column-guarded base
`QueryFilters::assigned_user_ids:435`. Single `vendor_id` already filters
**expenses**. These need only a client-side wiring change, not a PR.

## Sort

App sends `sort=<field>|asc|desc`. Confirmed honored: `name`, `number`,
`updated_at`, `created_at`, `balance`, `amount`, `date`, `product_key`.
Per-entity `sort()` validates against `Schema::getColumnListing` +
`client.`/`contact.`/`documents` prefixes; **unknown column → silent
`ensureDefaultOrder()`** (`QueryFilters:123`). Clients sort the cache
locally, so server disagreement is invisible → see Hygiene G.2.

Unverified columns the app sends: Clients `paid_to_date`, `contact_*`,
`last_login_at`, `custom1..4`; document entities `due_date`,
`partial_due_date`, `paid_to_date`, `po_number`, `assigned_user_id`,
`custom_value1..4`; Recurring `next_send_date`, `frequency_id`,
`remaining_cycles`; Payments `applied`, `refunded`, `type_id`; Expenses
`payment_date`, `category_id`; Tasks `task_status_id`; Projects `due_date`,
`budgeted_hours`. Invoice `status_id` sort renders a *computed* status
client-side — expose `calculated_status_id` server-side or document the
mismatch.

## Cross-cutting API hygiene

1. Unknown filter param: `meta.warnings[]` (non-breaking), then opt-in
   strict `422` (`QueryFilters::apply:88`). **The single highest-leverage
   change.**
2. Invalid sort column: warn / echo applied sort (`:123`).
3. **`date_range` has four incompatible contracts** — standardize (3-part
   `column,start,end`, default `date`):
   - base `QueryFilters::date_range:415` — 2-part `start,end`, hard `date`.
   - `PaymentFilters::date_range:275` — 3-part `_,start,end`.
   - `ProjectFilters::date_range:152` — 3-part `column,start,end`.
   - `RecurringExpenseFilters::date_range:243` — 2-part `$parts[0],$parts[1]`.
4. `number=<value>` → LIKE/prefix across entities (currently exact).
5. `filter=<text>` OR-scope beyond the primary display column.
6. `*` wildcard in LIKE (`name=Bob*` → 0 today).
7. `updated_between` (only `created_between` exists).
8. Uniform hashid CSV multi-value across all id filters.
9. Document `status` vs `client_status` + per-endpoint contract publicly.

## React-parity note

The official React client emits, per its DataTable: `per_page`, `page`,
`filter`, `sort=<f>|<dir>`, `status` (lifecycle), `include`,
`without_deleted_clients`; Tasks `project_ids`/`assigned_user_ids`/
`client_ids`; Expenses `categories`; date pickers `date_range` (with
column) + `created_between`. **New params must use these exact names** so
both official clients converge.

## Acceptance & rollout

- **Per change:** the acceptance curl in § A–F changes the result set
  (narrows / 422 on malformed) where today it is unchanged. Add/extend the
  backend's own filter feature tests alongside.
- **Hygiene 422:** ship `meta.warnings[]` (additive, no version bump) first;
  gate hard `422` behind opt-in (`?strict=true` / header) so existing API
  consumers don't break. Document in the API changelog.
- **`date_range` standardization:** keep accepting the legacy per-entity
  shapes for one deprecation cycle (parse 2-part *and* 3-part); log a
  deprecation warning via the `meta.warnings[]` channel.
- **Naming:** match the React param names (§ React-parity) so the PR doesn't
  fork client behavior.

## Appendix — reproducible curls (behavioral)

Auth headers from § How to verify. Demo resets — assert the **direction**,
not the count. Last reproduced 2026-05-17: clients/invoices/tasks baseline
≈25, expenses ≈72.

```bash
# Genuine gaps — param has no method, set is UNCHANGED vs baseline:
curl "$BASE/clients?per_page=100&country_id=840"          # unchanged  → § A
curl "$BASE/clients?per_page=100&custom_value1=zzz"       # unchanged  → § B
curl "$BASE/expenses?per_page=100&project_ids=<id>"       # unchanged  → § C
# Base filters that DO work (regression guards, keep working):
curl "$BASE/clients?per_page=100&created_at=2030-01-01"   # → 0 (>=)
curl "$BASE/invoices?per_page=100&date_range=2100-01-01,2100-12-31" # → 0
curl "$BASE/tasks?per_page=100&project_tasks=<projectId>" # narrows
curl "$BASE/expenses?per_page=100&categories=<catId>"     # narrows (source-verified; demo had no category data to probe)
# Hygiene target — today returns 200 + unfiltered; after PR: meta.warnings[] / 422 in strict mode:
curl "$BASE/clients?per_page=100&bogus_param=1"           # 200 unchanged (the bug)
```

`<id>`/`<projectId>`/`<catId>` = a value from a `?per_page=1` baseline call.

## OAuth — Microsoft / Azure (client-side gap, not a server gap)

FEATURES.md's Microsoft row stays ❌ deliberately. (admin-portal offered
Microsoft sign-in on **web only**, via `msal_js`; this app's web build is
email/password only by decision, 2026-09-25.) The `/api/v1/oauth_login` and
`/api/v1/connected_account?provider=microsoft` exchanges already work
(identical to the shipped Google/Apple path — `AuthService.oauthLogin`,
`UsersApi.connectOauth`). The blocker is **client-side token acquisition**:
there is no maintained native Flutter MSAL SDK (admin-portal is web-only
`msal_js`; `aad_oauth` is deprecated/unmaintained, webview-based). Until a
stable native Flutter MSAL option exists, Microsoft sign-in cannot be
shipped to the verified standard Google/Apple were — so it is NOT flipped.
No server change is required; this note exists only so the gap is traceable.

---

## OAuth re-authentication for Google users can never pass — **O (server bug; client works around it)**

**Verified 2026-10-19 — worse than described below.** Besides the swapped
`Hash::check` and the id-token-only verification, the identity check is
`MultiDB::hasUser(['oauth_user_id' => sub, …])`, which passes for **any** Google
user known to the server, not the signed-in one; and the `!oauth_password_required`
branch at `PasswordProtection.php:86` is dead code (`:63` already admits those
users). A fix must compare `sub` with `auth()->user()->oauth_user_id`.

**Provenance** — 2026-09-25, reading `app/Http/Middleware/PasswordProtection.php`
(official `v5-develop`) while porting admin-portal's OAuth options.

When a company turns on `oauth_password_required`, a password-protected route
accepts an OAuth user's re-authentication in `X-API-OAUTH-PASSWORD`. The Google
branch cannot succeed, for two independent reasons:

1. It takes the header as an **`id_token`** (`$google->getTokenResponse(...)`).
   `google_sign_in` v7 on this client yields only an access token, and the
   server's `id_token` route rejects v7-issued JWTs anyway (see
   `lib/data/services/google_oauth.dart`), so the app has no value to send.
2. Its password check has its arguments swapped:
   `Hash::check(auth()->user()->password, $x_api_password)` hashes the stored
   hash and compares it with the typed password, so it is false for every
   password.

Apple (`Socialite::driver('apple')->userFromToken`) and Microsoft work. The
client therefore offers "Confirm with Apple" only; a Google user without a
password on such a company is told to set one (`PasswordSubject`,
`confirm_password_sheet.dart`). When the setting is off (the default) no
credential is needed and the client now sends none.

**Wanted:** accept a Google access token here (the `harvestUser` path
`oauth_login` already uses), and swap the `Hash::check` arguments.

---

## Sign in with Apple tokens are never revoked when an account is deleted — **O (server branch ready, not yet a PR)**

**Provenance** — 2026-11-20, launch plan E3. Apple's account-deletion guidance
(App Review 5.1.1(v)) asks an app that offers Sign in with Apple to revoke the
user's Apple tokens when the account is deleted. Deleting the last company
(`DELETE /api/v1/companies/{id}`, `CompanyController::destroy`) deletes the
account, and nothing told Apple.

**Client side (done):** the Danger Zone's "Confirm with Apple" now sends Apple's
`authorizationCode` in the delete body as `apple_authorization_code`, and on the
web also `apple_redirect_uri` (the sign-in window's return URL, which Apple
needs to redeem a web code). The identity token still rides
`X-API-OAUTH-PASSWORD`. A server without the change ignores both fields
(`DestroyCompanyRequest` had no rules), so the client ships first.

**Server side:** branch `feat/apple-token-revoke`, commit `50c9e962bc` (worktree
`~/Code/invoiceninja-backend-apple-revoke`, unpushed). When the delete takes the account
and the user is an Apple user, `OAuth::revokeAppleToken` runs after the
response: it exchanges the code at `/auth/token` with an ES256 client-secret JWT
for the client ID the identity token names (bundle ID or Services ID), then
revokes the refresh token at `/auth/revoke`. Best effort, logged, never blocks
the delete. Needs `APPLE_TEAM_ID`, `APPLE_SIGN_IN_KEY_ID` and
`APPLE_SIGN_IN_PRIVATE_KEY` on hosted; without them nothing is sent.

**Not covered:** an Apple user who set a password confirms with it, so no code
is sent; deleting a company that leaves the account standing revokes nothing.

---

## Web platform CORS — `Idempotency-Key` not allow-listed — **R (server gap, blocks web writes)**

**Verified 2026-10-19.** Still open: `app/Http/Middleware/Cors.php:26` (the
pre-flight allow-list) lacks `Idempotency-Key` **and** `X-API-OAUTH-PASSWORD`.
`config/cors.php` is not wired. Pair it with the dedupe middleware above.

> **UPDATE 2026-09-24 — no longer blocking.** The client now omits
> `Idempotency-Key` on web (`ApiClient(sendIdempotencyKey:)` defaults to
> `!kIsWeb`), since the server ignores it anyway (§ Server-side
> `Idempotency-Key` dedupe) and it was the only header failing preflight. Web
> writes therefore work against every server version. The change below is
> still wanted — together with the dedupe — before the client can send the key
> on web again; the "no client change needed" note at the end of this section
> is superseded.

**Provenance** — 2026-05-19, live `OPTIONS` preflight probe vs
`demo.invoiceninja.com` while adding the web platform target.

The web build runs at a browser origin and calls the API cross-origin, so
every request is subject to CORS preflight. `ApiClient._buildHeaders`
(`lib/data/services/api_client.dart:756-768`) sends `Idempotency-Key` on
**every outbox write** (stable per outbox row, the M1 retry-safety
contract — see CLAUDE.md § Sync). The demo server's preflight response
does **not** allow that header:

```
$ curl -s -i -X OPTIONS 'https://demo.invoiceninja.com/api/v1/clients' \
    -H 'Origin: https://admin.example.com' \
    -H 'Access-Control-Request-Method: POST' \
    -H 'Access-Control-Request-Headers: idempotency-key'
access-control-allow-origin: *
access-control-allow-methods: POST, GET, OPTIONS, PUT, DELETE
access-control-allow-headers: X-CLIENT-PLATFORM,X-React,X-API-PASSWORD-BASE64,
  X-API-COMPANY-KEY,X-CLIENT-VERSION,X-API-SECRET,X-API-TOKEN,X-API-PASSWORD,
  DNT,User-Agent,X-Requested-With,If-Modified-Since,Cache-Control,Content-Type,
  Content-Disposition,Range,X-CSRF-TOKEN,X-XSRF-TOKEN,X-LIVEWIRE,X-Socket-ID
```

`Idempotency-Key` is absent → the browser blocks every web write
(create/update/delete) at preflight. All other admin-client headers
(`X-API-TOKEN`, `X-API-PASSWORD-BASE64`, `X-CLIENT-*`, `X-API-SECRET`,
`X-Requested-With`, `Content-Type`) **are** allowed, so reads and login
work; only writes are blocked.

**Required change** — add `Idempotency-Key` to the API's CORS
`Access-Control-Allow-Headers` list (the middleware/config that produces
the header set above; mirror how `X-API-TOKEN` is registered).

**Optional, same change site — already live** (`Cors.php` sets
`Access-Control-Expose-Headers: X-APP-VERSION,X-MINIMUM-CLIENT-VERSION,Content-Disposition`
on every non-OPTIONS response; the probe below only looked at the preflight).
The original ask, for the record: add
`Access-Control-Expose-Headers: X-MINIMUM-CLIENT-VERSION`. There is no
`Access-Control-Expose-Headers` in the response today, so the
`x-minimum-client-version` response header (read on every request to throw
`ClientTooOldException` — CLAUDE.md § Sync) is invisible to JS on web. It
fails open (the min-version gate silently never trips on web) rather than
breaking anything, so this is **O**, not **R**. Pagination needs nothing
here — the keyset cursor reads `data.last` from the body, not a header.

**Acceptance** — re-run the curl above with
`Access-Control-Request-Headers: idempotency-key`; `Idempotency-Key` must
appear in the returned `access-control-allow-headers`. Then a web build
create/edit/delete must complete instead of failing with a console CORS
preflight error.

Until this ships, web is **read + login only**; outbox drains will fail at
the network layer (surfaced as transient sync errors). Client code needs
no change — `Idempotency-Key` stays sent unconditionally; it is correct
and required for retry safety on every platform.

## Server-side `Idempotency-Key` dedupe — not implemented — **R (retry-safety gap)**

**Verified 2026-10-19.** Still open, and the "1-second body hash" below is not a
dedupe window: the `Atomic` lock (`StoreInvoiceRequest` / `StorePaymentRequest`)
is **deleted when the request succeeds**, so it only blocks two identical
requests in flight at once and stores no response to replay — it can't be
re-keyed onto the header. The fix is a new middleware (replay a stored 2xx;
429 + `Retry-After` while in flight, never 409, which the outbox parks; key on
token + method + **full URL**, because chunked uploads reuse one key across
`?chunk_number=`; never cache a 4xx such as the 412 password prompt). Payments
already have durable dedupe: a body `idempotency_key` with a unique index — v2
could send its outbox key there today.

> **UPDATE 2026-09-08 — the server now has the machinery; it just isn't keyed
> on the header.** `StoreInvoiceRequest.php:100-104` and
> `StorePaymentRequest.php:143-147` (and the `?paid=true` invoice update) now
> take a lock via `Atomic::set` — Redis `SET NX EX 1` — keyed on
> `"|INVOICE|" . hash('sha256', json_encode($input)) . "|" . $company_key`
> (the body minus `lock_key`), and throw
> `DuplicatePaymentException('Duplicate request.', 429)` on a hit: **429** with the bare body
> `{"message":"Duplicate request"}` (no `errors` object, so it is not a 422
> validation envelope).
>
> That is real dedupe, but two properties make it miss the case this section is
> about. The TTL is **1 second**, and the key is the **request body** rather
> than the `Idempotency-Key` header the client already sends. The v2 client maps
> 429 → `RateLimitedException` and re-parks the outbox row for `Retry-After` or
> **30 s** (`lib/data/repositories/sync_repository.dart:1169`), so a retry after
> a lost response lands well outside the window and **still creates a
> duplicate** — exactly the failure below.
>
> **The ask is therefore much smaller than originally written:** key the
> existing `Atomic` lock on `(token, Idempotency-Key)` instead of the body hash,
> widen the TTL, and store the response so a key hit replays it rather than
> 429-ing. No client change — the header is already sent on every mutation on
> every platform.


The client sends `Idempotency-Key: <uuid>` on every outbox mutation, stable
across retries (generated once at outbox-row creation — CLAUDE.md § Sync).
The intent is exactly-once semantics: a request that times out *after* the
server committed (or whose response is lost) is retried with the same key,
and the server should return the original result instead of re-executing.

**Verified gap** (deep-review 2026-06-10, `~/Code/invoiceninja-fork`): no
code path reads the `Idempotency-Key` header — `grep -ri "idempotency"
app/` returns nothing. Every retry re-executes the handler, so:

- `POST /api/v1/clients` (etc.) retried after a timeout-after-commit
  **creates a duplicate entity**;
- non-idempotent actions (`/payments/refund`, `bulk` actions, `/email`)
  can double-fire.

The client cannot fully compensate: it retries on
timeouts/5xx/connection-reset precisely because it cannot know whether the
first attempt committed.

**Required change** — middleware (or base-request hook) that, for mutating
verbs, caches `(token, Idempotency-Key) → response` for ~24h and replays
the cached response on a key hit. Laravel packages exist
(`square1-io/laravel-idempotency`-style) or it's ~50 lines with the cache
facade.

**Acceptance** — send the same `POST /api/v1/clients` twice with one
`Idempotency-Key`: exactly one client row exists; both responses carry the
same entity id.

Until this ships, a retried create after a lost response duplicates the
entity. Client mitigation already in place: stable keys per row (so the fix
is purely server-side) and single-flight drains minimizing concurrent
retries.

## Company write: partial envelope + full-replace PUT force a fetch-gate — **WITHDRAWN (was a client bug)**

> **STATUS 2026-08-12 — nothing for the backend to do; ask (a) was already
> satisfied.** The premise below — "the `/login` + `/refresh` company envelope
> omits ~29 server-only columns" — was **wrong**. `/login` and `/refresh`
> build the company through the same `CompanyUserTransformer` →
> `CompanyTransformer` as `GET /companies/{id}`, so every one of those columns
> was always on the wire. Live probe against `demo.invoiceninja.com`
> (`POST /api/v1/login?first_load=true`) returns `smtp_host`,
> `enable_applying_payments`, `auto_start_tasks`, `convert_expense_currency`
> and 33 others on `data[0].company`. It was the **client model** that dropped
> them: `CompanyEnvelopeApi` didn't declare the fields, so
> `_persistAndActivate` wrote table defaults into the row on every full sync —
> which is how issue #29 (users losing their SMTP settings on each app launch)
> happened. Fixed client-side 2026-08-12: the envelope now declares all 37,
> and the full-sync re-seed prunes instead of wiping. Point 2 below
> (full-replace PUT) still stands as a description of server behavior, but
> with a correct cached row it's no longer a footgun. Kept as the record, and
> as a caution: check the client model before filing a "the API doesn't
> return X" gap.

**Provenance** — 2026-06-11, pre-beta deep-review finding #40 + source-read
of `lib/data/models/api/login_response_api_model.dart` (`CompanyEnvelopeApi`)
vs `company_api_model.dart` (`CompanyApi`), and `company_sync_dispatcher.dart`.

The Account-Management screens (Enabled Modules / Security / Overview /
Analytics) edit **top-level company columns** and save the **whole company**
via `PUT /api/v1/companies/{id}` (`draft.toApiJson()`). Two server behaviors
combine into a data-loss footgun the client now has to work around:

1. **The `/login` + `/refresh` company envelope omits ~29 server-only
   columns** that the full `GET /api/v1/companies/{id}` returns *(corrected
   2026-08-12: the **response** carries them; only the client's
   `CompanyEnvelopeApi` model didn't declare them)*: the SMTP
   block (`smtp_host`/`smtp_port`/`smtp_encryption`/…), the expense block
   (`mark_expenses_*`/`convert_expense_currency`/`expense_mailbox*`/…), the
   task-invoicing block (`auto_start_tasks`/`invoice_task_*`/…), and
   `enable_applying_payments` / `convert_payment_currency`. Verified: all four
   probe fields (`smtp_host`, `enable_applying_payments`,
   `convert_expense_currency`, `auto_start_tasks`) are present in `CompanyApi`
   and **absent** from `CompanyEnvelopeApi`. So after login the cached company
   row carries Drift **table defaults** for those columns until a separate
   `GET` backfills them.
2. **`PUT /companies/{id}` full-replaces top-level columns from the body** —
   it does not merge-patch. Evidence: removing an e-invoice certificate needs
   its own PUT carrying an explicit `{"e_invoice_certificate": null}` because
   "a plain company PUT never sends that key" (`company_sync_dispatcher.dart`
   :156-165) — an omitted key is not cleared, and a *defaulted* key
   overwrites the server's real value.

Together: a user who opens an Account-Management tab and toggles one switch
before a canonical `GET` has landed (or while offline, where it never lands)
PUTs the whole cached row — shipping the **defaulted** SMTP / expense / task /
payment-conversion columns and silently wiping the server's real settings.

**Client mitigation already shipped (so this is O, not R):** the v2 client
gates those four screens' controls behind a successful canonical
`GET /companies/{id}` this session (`CompanyRepository.canonicalFetched` +
`CompanySettingsGate`) — controls stay disabled until the real values are in
hand, and disabled offline. Correct, but it makes those settings
**uneditable offline** and adds a fetch-latency gate.

**Optional backend changes that would let the client drop the gate** (either
suffices):
- **(a) Complete the envelope** — include the omitted top-level columns in
  the `/login` + `/refresh` company payload (`first_load` already enriches
  the envelope with reference data; extend it to the full company column
  set). Then the cached row is always safe to PUT.
- **(b) Support a partial/merge update** — honor a field-subset body on
  `PUT /companies/{id}` (or a `PATCH`) that updates only the keys present and
  leaves omitted columns untouched. Then the client can send a one-field diff
  regardless of what else is cached.

**Acceptance** — (a) a fresh `/login?include_static=true&first_load=true`
returns `smtp_host` / `enable_applying_payments` / `auto_start_tasks` /
`convert_expense_currency` in each company; **or** (b) `PUT /companies/{id}`
with a body of `{"enabled_modules": <n>}` leaves `smtp_host` unchanged on the
server. Either unblocks removing the client-side fetch-gate.

---

## Calendar connect — callback must reach native/Flutter clients — **SHIPPED (both sides)**

> **STATUS 2026-07-24 — done, no action left.** Server side:
> `OneTimeTokenRequest` accepts `platform` (`in:flutter_native,react`) and
> `CalendarConnectionController::redirectToClient` sends the callback to
> `config('ninja.calendar.native_redirect')` — default
> `invoiceninja://calendar_connection/complete` — when
> `platform === 'flutter_native'`, falling back to the React/web `react_url`
> redirect otherwise. Client side: `CalendarConnectionRepository.buildAuthorizeUrl`
> already passes `platform`, and `/calendar_connection/complete` is a
> registered route (`lib/app/router.dart`). Kept below as the record of the
> original ask.


**Provenance** — 2026-06-14, porting React PR `invoiceninja/ui#3180`
("Connect Google/Microsoft calendar → convert event to task") to the Flutter
client.

The OAuth handshake is server-mediated (Socialite) and ends with the
authenticated, security-critical `POST /api/v1/calendar_connection/{provider}/complete`
that relays a one-time `handoff` (the server asserts the completing user
started the flow — `CalendarConnectionService::completeConnection`). To get
the `handoff` to the front end, `CalendarConnectionController::callback`
(`routes/web.php` → `app/Http/Controllers/CalendarConnectionController.php`)
**always** redirects to `config('ninja.react_url')`:

```
{ninja.react_url}/#/calendar_connection/complete?calendar_connection=pending&provider=<p>&handoff=<h>
```

That target reaches the React SPA only. The Flutter clients need the handoff
delivered to *them*:

- **Native (macOS/iOS/Android/Windows)** — there is no full-page redirect to
  ride. The app opens the system browser (Google blocks OAuth in embedded
  webviews) and catches a **custom-scheme deep link**. The client registers
  `invoiceninja://calendar_connection/complete` (Info.plist + AndroidManifest;
  on Windows via MSIX `protocol_activation` plus the app_links second-instance
  forward in `windows/runner/main.cpp`) and bridges it into its router
  (`lib/app/app_deep_links.dart`). The server must redirect there for
  native callers. Windows caveat: only packaged (MSIX/Store) installs register
  the scheme — `flutter run -d windows` dev builds can't complete the flow.
- **Web (Flutter) and Linux** — reuse the existing `react_url` redirect:
  the flow lands on `/#/calendar_connection/complete` in the browser,
  **provided `react_url` resolves to the Flutter web app's origin**. Linux
  deliberately rides this path too (the client omits `platform` there): an
  AppImage can't reliably register an `x-scheme-handler`, and the GTK runner
  is `G_APPLICATION_NON_UNIQUE`, so the native callback would strand the
  browser. The desktop app picks the connection up on the next
  `loadStatus()`.

**The change (implemented; PR-ready against `invoiceninja/invoiceninja:v5-develop`).**
Native clients declare themselves so the callback can deliver the handoff to the
app; everything else keeps today's React behavior:

1. `POST /api/v1/one_time_token` accepts an optional `platform` (validated
   `in:flutter_native`). The Flutter client sends
   `{"context":"calendar_<provider>","platform":"flutter_native"}` on **native
   only** (web omits it). It's bound to the `state` cache in
   `CalendarConnectionService::buildAuthorizationUrl`.
2. The public `callback` reads the `state` cache non-destructively (`Cache::get`,
   not `pull`) and picks the redirect: `flutter_native` → the allow-listed custom
   scheme `config('ninja.calendar.native_redirect')` (default
   `invoiceninja://calendar_connection/complete`); anything else (web / React /
   absent) → `react_url`, unchanged.
3. The target comes from config, never client input (no open-redirect); the
   `state.user_id` binding in `completeConnection` is untouched, so a hijacked
   scheme still yields a useless handoff.

Only one env var is needed: `CALENDAR_NATIVE_REDIRECT` (defaults to the scheme
above). The client side — scheme registration (Info.plist + AndroidManifest) and
the deep-link bridge (`lib/app/app_deep_links.dart`) — is already in place.

**Acceptance** — a `one_time_token` minted with `platform=flutter_native`
produces a callback `302` to `invoiceninja://calendar_connection/complete?...handoff=...`;
a request with no platform still redirects to `react_url`.

## OIDC sign-in — callback hardcodes the React SPA, so no Flutter client can complete it — **O (blocks self-hosted SSO on every Flutter target)**

**Verified 2026-12-02.** Still open on `v5-develop` (the redirect is the last line of `handleOidcProviderCallback`); no server PR yet. The full server + app plan is `docs/oidc-sign-in.md`. A plain
copy of the calendar-connect fix is **not** enough: the OIDC exchange code is a
bearer credential (`POST /oidc/exchange` is unauthenticated and returns a
company token), and a custom-scheme redirect can be claimed by another app, so
the native flow needs PKCE-style binding (`code_challenge` stored with the
exchange code, `code_verifier` required at exchange).

Found 2026-09-08 while auditing the generic-OIDC feature added in Aug–Sep 2026
(`avanzzada/feat/oidc-sso`, PR #12073).

**This is the calendar-connect gap again, one feature over.** That one is
§ Calendar connect above, marked SHIPPED on both sides; the fix here is a direct
copy of it.

Everything except the return leg already works for a Flutter client:

- `GET /api/v1/oidc/config` → `{oidc_enabled, oidc_provider_label}` — enough to
  render or hide the button and label it with the operator's provider name.
- `POST /api/v1/oidc/exchange {code}` → `{token}` — a one-shot swap of a 64-char
  code (60 s TTL, `Cache::pull`) for a real CompanyToken, which the v2 client can
  feed straight into its existing `loginWithToken` path.

The break is in between. `LoginController::handleOidcProviderCallback`
(`app/Http/Controllers/Auth/LoginController.php:1160`) ends with:

```php
$exchange_code = Str::random(64);
Cache::put('oidc.exchange.' . $exchange_code, $company_token->token, now()->addSeconds(60));

return redirect(config('ninja.react_url') . '/oauth-callback?code=' . $exchange_code);
```

`ninja.react_url` is unconditional — there is no `platform` parameter anywhere
in the OIDC flow. So the code is delivered only to the React SPA, and **no
Flutter client can receive it: not native, and not Flutter web either**, since
that build is not served from `react_url`.

The comment above those lines is right about *why* the code exists (keeping the
CompanyToken out of browser history, Referer headers and access logs), and this
ask does not change that — only where the code is delivered.

**Required change** — mirror what calendar connect already does. Accept a
`platform` value (`in:flutter_native,react`) on the OIDC start route
(`GET /auth/oidc`), carry it through the provider round trip the way
`CalendarConnectionService::platformForState()` carries it on `state`, and in
`handleOidcProviderCallback` redirect to a native scheme when it is
`flutter_native`:

```php
$redirect = $platform === 'flutter_native'
    ? config('ninja.oidc.native_redirect', 'invoiceninja://oidc/complete')
    : config('ninja.react_url') . '/oauth-callback';

return redirect($redirect . '?code=' . $exchange_code);
```

A `config('ninja.oidc.native_redirect')` default of `invoiceninja://oidc/complete`
matches the existing `ninja.calendar.native_redirect` convention.

**Acceptance** — starting the OIDC flow with `platform=flutter_native` and
completing it at the IdP redirects the system browser to
`invoiceninja://oidc/complete?code=<64 chars>`, and `POST /api/v1/oidc/exchange`
with that code returns the CompanyToken exactly once.

**Client status** — v2 has the deep-link plumbing already (`app_deep_links.dart`
handles this exact shape for calendar, including the cold-start double-delivery
de-dup) and an existing `AuthRepository.loginWithToken`. The login-screen
control is designed (a secondary `OutlinedButton` under the primary, labelled
from `oidc_provider_label`, rendered only when `oidc_enabled`) but **will not
ship until this lands** — a button that cannot complete its flow is worse than
no button.

## E-Invoice PEPPOL — Singapore "government" classification rejected by `StoreEntityRequest` — **SHIPPED (server-side)**

> **STATUS 2026-09-08 — done, no client work.** `app/Http/Requests/EInvoice/Peppol/StoreEntityRequest.php:92`
> is now `'classification' => ['required', Rule::in(['business', 'individual', 'government'])]`.
> Both clients already send `government` for the SG CorpPass choice, so SG
> government onboarding works with no change on either side. The low-severity
> client polish noted below (no inline `classification` field error on a 422) is
> moot for the common case. Kept below as the record of the original ask.


`POST /api/v1/einvoice/peppol/setup` is validated by
`app/Http/Requests/EInvoice/Peppol/StoreEntityRequest.php`, whose rule is
`'classification' => ['required', 'in:business,individual']`. For a Singapore
company the onboarding UI offers **business** or **government** (CorpPass);
React (`Onboarding.tsx`) and the Flutter client (`peppol_onboarding_card.dart`,
`buildPeppolSetupPayload`) both send `classification: 'government'` for that
choice — which is **not** in the `in:` list, so the setup `422`s on the
`classification` field. The request already has SG-aware rules in the same
method (`id_number` / `c5_signer_*` required-if-SG, `vat_number` not required
when SG), so SG support is clearly intended; the `in:` list was simply never
widened.

**Required change** — widen the rule to accept `government` for SG, e.g.
`'classification' => ['required', $this->isSingapore() ? 'in:business,government' : 'in:business,individual']`
(or just add `government` to the list). This is a **shared** client/server gap
(React sends the same value), not a Flutter rebuild regression — do **not**
change either client to stop sending `government`.

**Client side** — the Flutter SG `peppolSetupDirect` path currently surfaces a
422 only as a generic `could_not_save` toast (no inline `classification`
field error); once the server accepts `government` this is moot for the common
case. Tracked as low-severity client polish.

**Acceptance** — a Singapore company completing PEPPOL onboarding with the
**Government** entity type returns `200` (legal entity created) instead of a
`422` on `classification`.

## Dashboard net (ex-tax) chart totals — chart endpoints have no `net` param — **O (feature request, [app#4](https://github.com/invoiceninja/app/issues/4))**

**Provenance** — 2026-07-03, feature request app#4 ("Dashboard with net
values"): *"a setting to see the dashboard with net values only (without
taxes)."* Source-read of `app/Services/Chart/*` + `app/Http/Controllers/ChartController.php`
+ `app/Http/Requests/Chart/*` against `~/Code/invoiceninja` (`v5-develop`).

The dashboard KPIs (Outstanding / Overdue / Paid-this-month) and hero chart
are **server-aggregated** — the Flutter client posts to
`/api/v1/charts/totals_v2` and `/charts/chart_summary_v2`
(`lib/data/services/dashboard_api.dart`) and never holds the full invoice
set, so it **cannot** compute net locally (the old admin-portal only could
because it loaded every entity via `per_page=999999`, which this rebuild
forbids). `ChartQueries` hardcodes **gross** everywhere —
`SUM(invoices.amount)` (invoiced), `SUM(invoices.balance)` (outstanding),
`payments.amount - payments.refunded` (revenue), and the expense `CASE` adds
tax back on. There is no `net`/`include_taxes` param and no `net_amount`
field. So net is a **server** feature; the client change afterward is tiny
(one query param — see § acceptance).

**Required change** — add a `net` flag (default `false` = gross → fully
backward-compatible; unknown query params are already silently ignored, so a
newer client that sends `net=true` to an un-upgraded server degrades safely
to gross). `net=true` returns ex-tax values in the **same response fields** —
no shape change. (Alt name `include_taxes`, default `true`, would mirror the
existing `include_drafts`; `net` is recommended for clarity.)

**1 — Request validation.** In both `app/Http/Requests/Chart/ShowChartRequest.php`
(`rules()` L35-43, `prepareForValidation()` L45-71) and
`ShowCalculatedFieldRequest.php` (L35-46 / L48-77), mirror `include_drafts`:

```php
// rules()
'net' => 'bail|sometimes|boolean',
// prepareForValidation()
$input['net'] = filter_var($input['net'] ?? false, FILTER_VALIDATE_BOOLEAN);
```

**2 — Thread controller → service.** `app/Http/Controllers/ChartController.php`
— pass `$request->input('net', false)` as a new 5th `ChartService` arg in
`totalsV2()` (L63), `chart_summaryV2()` (L75), `calculatedFields()` (L174).
**Fold in a pre-existing bug:** `chart_summaryV2()` builds `ChartService`
**without** the `include_drafts` arg (L75), so the hero chart silently ignores
the drafts toggle the client already sends (`DashboardApi.fetchChartSummary`;
pinned by `dashboard_api_test` › chart — carries the drafts switch). That half
is **SHIPPED** 2026-10-19 ([invoiceninja#13365](https://github.com/invoiceninja/invoiceninja/pull/13365)); `net` is still open — thread **both** here:

```php
$cs = new ChartService($user->company(), $user, $admin_equivalent_permissions,
        $request->input('include_drafts', false), $request->input('net', false));
```

`app/Services/Chart/ChartService.php` — add the ctor arg (L28):

```php
public function __construct(public Company $company, private User $user,
    private bool $is_admin, private bool $include_drafts = false, private bool $net = false) {}
```

**3 — `ChartQueries` SQL.** Build each amount expression in PHP conditioned on
`$this->net` and interpolate into the existing SQL (every query's structure,
params, exchange-rate wrapper, and `GROUP BY` stay byte-identical — only the
summed expression changes). `invoices.total_taxes` is a real column
(`decimal(13,3)`, confirmed).

- **Invoiced** — `getInvoicesQuery` (L444), `getAggregateInvoicesQuery` (L416),
  `getInvoiceChartQuery` (L563), `getAggregateInvoiceChartQuery` (L536). Exact:
  ```php
  $amount = $this->net ? '(invoices.amount - invoices.total_taxes)' : 'invoices.amount';
  // ... SUM({$amount}) ...  (aggregate variants keep the / COALESCE(NULLIF(exchange_rate,0),1) wrapper)
  ```
- **Outstanding** — `getOutstandingQuery` (L321), `getAggregateOutstandingQuery`
  (L347), `getOutstandingChartQuery` (L500), `getAggregateOutstandingChartQuery`
  (L468). Balance is a partial of gross → prorate by the invoice's net ratio
  (partial-payment safe, div-by-zero guarded):
  ```php
  $balance = $this->net
      ? 'COALESCE(invoices.balance * (invoices.amount - invoices.total_taxes) / NULLIF(invoices.amount, 0), invoices.balance)'
      : 'invoices.balance';
  ```
- **Expenses** — `getExpenseQuery` (L25), `getAggregateExpenseQuery` (L58),
  `getExpenseChartQuery` (L162), `getAggregateExpenseChartQuery` (L106). The
  gross `CASE` adds tax to exclusive-tax rows; net is its symmetric inverse
  (matches admin-portal `expense.netAmount = uses_inclusive ? amount - tax : amount`):
  ```php
  $tax = '((COALESCE(expenses.tax_amount1,0) + COALESCE(expenses.tax_amount2,0) + COALESCE(expenses.tax_amount3,0)) '
       . '+ ((expenses.amount * COALESCE(expenses.tax_rate1,0)/100) + (expenses.amount * COALESCE(expenses.tax_rate2,0)/100) + (expenses.amount * COALESCE(expenses.tax_rate3,0)/100)))';
  $expense = $this->net
      ? "CASE WHEN expenses.uses_inclusive_taxes = 0 THEN expenses.amount ELSE expenses.amount - {$tax} END"
      : "CASE WHEN expenses.uses_inclusive_taxes = 0 THEN expenses.amount + {$tax} ELSE expenses.amount END"; // gross == today
  // aggregate/chart variants keep their outer * exchange_rate wrapper; swap only the inner CASE
  ```
- **Revenue / Payments — "net everything", the hard part** — `getRevenueQuery`
  (L394), `getAggregateRevenueQuery` (L373), `getPaymentQuery` (L210),
  `getAggregatePaymentQuery` (L235), `getPaymentChartQuery` (L287),
  `getAggregatePaymentChartQuery` (L261). Payments carry **no** tax split, so
  net requires allocating each payment across the invoices it paid via the
  `paymentables` pivot (per-allocation `amount`/`refunded`; `paymentable_type`
  stored as the morph alias `'invoices'` — verified against
  `PaymentService`/`RefundPayment` which query `where('paymentable_type','invoices')`;
  `Payment::invoices()` morphs to `Invoice`). Weight each allocation by the
  invoice's net ratio and pass the **unapplied** remainder through untaxed.
  E.g. `getRevenueQuery`:
  ```sql
  -- gross today: sum(payments.amount - payments.refunded) as paid_to_date
  SELECT
      SUM( COALESCE(alloc.net_applied, 0)
           + ((payments.amount - payments.refunded) - COALESCE(alloc.gross_applied, 0)) ) as paid_to_date,
      payments.currency_id AS currency_id
  FROM payments
  JOIN clients ON payments.client_id = clients.id
  LEFT JOIN (
      SELECT pt.payment_id,
             SUM(pt.amount - pt.refunded) AS gross_applied,
             SUM((pt.amount - pt.refunded) * (i.amount - i.total_taxes) / NULLIF(i.amount, 0)) AS net_applied
      FROM paymentables pt
      JOIN invoices i ON i.id = pt.paymentable_id AND pt.paymentable_type = 'invoices'
      WHERE pt.deleted_at IS NULL
      GROUP BY pt.payment_id
  ) alloc ON alloc.payment_id = payments.id
  WHERE payments.company_id = :company_id AND payments.is_deleted = 0 AND clients.is_deleted = 0
    AND payments.status_id IN (1,4,5,6) AND (payments.date BETWEEN :start_date AND :end_date)
  GROUP BY payments.currency_id
  ```
  The other five payment queries take the same `alloc` subquery (chart variants
  keep `GROUP BY payments.date`; aggregate variants keep the `* exchange_rate`
  wrapper). **Edge cases the maintainer must decide:** (a) **credits**
  (`paymentable_type='credits'`, which also have `total_taxes`) — apply the
  same ratio, or leave as-is; (b) **unapplied** payment balance — no invoice, so
  treated as already tax-free (the `- gross_applied` remainder term); (c)
  **refunds** — handled via `pt.refunded` / `payments.refunded`.
  **Simpler fallback** if the allocation join is deemed too heavy: apply a
  company/window net ratio `SUM(invoices.amount - invoices.total_taxes) / NULLIF(SUM(invoices.amount),0)`
  to the existing gross payment sums — cheaper, less exact.

**Phasing (recommend splitting the PR).** *Phase 1* — `totals_v2` +
`chart_summary_v2` (the built-in KPIs + hero chart, highest value). *Phase 2* —
`calculated_fields`: `ChartService::getCalculatedField()` (L343) dispatches into
the `ChartCalculations` trait, where each money-format calc
(`active_invoices`, `outstanding_invoices`, `completed_payments`,
`invoiced_expenses`, …) needs the same net treatment — larger surface, can land
second.

**Acceptance** — against a server **with** the PR, two `POST /api/v1/charts/totals_v2`
over one date range differing only by `net`:

```bash
curl -sX POST "$BASE/api/v1/charts/totals_v2?net=false" -H "$AUTH" -H 'Content-Type: application/json' \
  -d '{"start_date":"2026-01-01","end_date":"2026-12-31","date_range":"custom"}' | jq '.data["999"].invoices, .data["999"].revenue'
curl -sX POST "$BASE/api/v1/charts/totals_v2?net=true"  -H "$AUTH" -H 'Content-Type: application/json' \
  -d '{"start_date":"2026-01-01","end_date":"2026-12-31","date_range":"custom"}' | jq '.data["999"].invoices, .data["999"].revenue'
```

`net=true` must return `invoices.invoiced_amount` reduced by exactly the summed
`invoices.total_taxes` for the window, `outstanding.amount` and
`revenue.paid_to_date` reduced proportionally, and (for a company with any
taxed line) net < gross on every money field. `net=false` must be byte-identical
to today's response (regression guard). (The demo/production server won't
reflect this until the change is **deployed** — a client sending `net` sees no
change until then.)

**Client follow-up (already scoped, not blocking this PR)** — once `net` ships,
the Flutter change clones the `includeDrafts` plumbing: a `showNet` bool on
`DashboardFilter` (folded into `filterHash` so the cache re-keys), sent as
`net=<bool>` on the three chart calls, plus a Gross/Net control in the
dashboard settings popover. No Drift schema/migration (the cache is keyed by
`filterHash`; `nav_state` is schemaless JSON).

## Recurring-invoice `amount` stored as `Σ(cost×quantity)` — drops discounts + all taxes — **WITHDRAWN (not a bug)**

> **STATUS 2026-10-18 — nothing to fix; the stored `amount` is the real total.** The
> request still computes `Σ(cost×quantity)` in `prepareForValidation()`, but only the
> `amount` validation rule ever sees it: `RecurringInvoiceRepository::save` →
> `BaseRepository::alternativeSave` runs `$model->calc()->getRecurringInvoice()`
> (`BaseRepository.php:454`, at `8d25716ef4`), and `InvoiceSum::setCalculatedAttributes`
> overwrites `amount` with `getTotal()` before the final save. The audit below read the
> request and stopped there. Kept as the record, and as a caution: trace the save path to
> the last write before filing a "stored value is wrong" gap.

**Provenance** — 2026-07-07, financial-calculation audit (follow-up to
[#12072](https://github.com/invoiceninja/invoiceninja/issues/12072)). Source-read of
`~/Code/invoiceninja` (`v5-develop`), verified against actual line numbers.

**Problem.** When a recurring invoice is created or updated, the server computes
and persists `amount` from **line-item subtotal only**, ignoring line + invoice
discounts, all line/invoice taxes (inclusive and exclusive), and custom
surcharges. The stored figure the API/UI reports then **disagrees with the
invoices the template actually generates**, because the send path recomputes
correctly.

**Evidence.**
- `app/Http/Requests/RecurringInvoice/StoreRecurringInvoiceRequest.php:115` —
  `$input['amount'] = $this->entityTotalAmount($input['line_items']);` (also
  `UpdateRecurringInvoiceRequest.php:106`), inside `prepareForValidation()`, which
  first zeroes `$input['amount'] = 0` (L88) then overwrites it.
- `app/Utils/Traits/CleanLineItems.php:88-97` — `entityTotalAmount()` is literally
  `foreach ($items as $item) { $total += ($item['cost'] * $item['quantity']); }` —
  no discount, no tax, no surcharge.
- Correct engine: `app/Helpers/Invoice/InvoiceSum.php::_calculateTotal` — applies
  discounts + taxes. It is what the **send** path uses:
  `app/Jobs/RecurringInvoice/SendRecurring.php:61` →
  `$this->recurring_invoice->calc()->getRecurringInvoice()`.

**Repro.** Recurring invoice, 1 line (qty 2 × cost $50 = $100 subtotal), 10%
invoice discount (−$10), 10% invoice tax on the discounted base (+$9). Correct
total **$99**. Server stores **$100** (subtotal only). When `SendRecurring` fires,
the generated invoice is **$99** — so the recurring record overstates by $1.

**Client impact.** The new Flutter app already computes the correct total via
`lib/domain/billing/totals_calculator.dart` and stamps it onto the draft
(`recurring_invoice_edit_view_model.dart:149-153`, `copyWithStampedTotals`);
`prepareForValidation()` then discards it. No client change is needed once the
server is fixed — the client is already correct.

**Required change.** In `prepareForValidation()` compute `amount` through the full
`InvoiceSum` pipeline (as the send path does), not `entityTotalAmount()`. Add a
feature test asserting a discounted/taxed recurring invoice stores the same
`amount` the generated invoice carries.

## Multi-rate **inclusive** tax extraction is mathematically incoherent (expense + invoice line-item + invoice-level) — **SHIPPED server-side**

> **STATUS 2026-07-24 — the server adopted the additive model.**
> `App\Helpers\Invoice\InclusiveTax::backout` (2026-07-09, `a6ab6c1ca9` /
> `c6d62cc43f` / `29552f4dc3`) is now the single source of truth, and all
> three paths route through it: invoice line item
> (`InvoiceItemSumInclusive`), invoice level (`InvoiceSumInclusive`) and
> expense (`Expense::getNetAmount` → `inclusiveTaxTotal`). The model matches
> what this app shipped on the same day: each component is
> `round(amount x rate_i / (100 + Sum r), precision)`, tax-anchored, with the
> net absorbing the sub-cent residual.
>
> **Two residual notes, both client-side follow-ups rather than server asks:**
>
> 1. **The invoice-level divisor is not name-gated.**
>    `InvoiceSumInclusive::calculateTaxes` feeds the raw
>    `[tax_rate1, tax_rate2, tax_rate3]` into `backout` and applies the
>    `strlen(tax_name) > 1` gate only when deciding which component to *add*.
>    So a rate carrying a blank / 1-char name still shrinks the shared base
>    for the tiers that do survive the gate. Arguably surprising, but it is
>    the stored behavior, so this app now mirrors it exactly
>    (`computeTaxBreakdown` in `lib/domain/billing/totals_calculator.dart`).
> 2. **Expense precision.** The server backs expense tax out at the client's
>    **currency precision**; `expenseTierTaxAmount`
>    (`lib/domain/expense_tax_math.dart`) hardcodes 2 decimals. Identical for
>    2-decimal currencies, divergent for JPY (0) / BHD (3). Threading
>    precision through touches every caller — not yet done.
>
> React remains unfixed. Kept below as the record of the original analysis.


**Provenance** — 2026-07-07, financial-calculation audit. This is the general
form of [#12072](https://github.com/invoiceninja/invoiceninja/issues/12072) (filed
against React for expenses); source-read confirms the same shape server-side and
across every client.

**Problem.** With **two or more inclusive tax rates** on one base (expense, invoice
line item, or invoice level), each rate is extracted **independently from the same
gross** and the results are summed: `taxᵢ = amount − amount/(1 + rateᵢ/100)`. The
resulting net reconciles to **no** valid multi-rate inclusive model — it is neither
compound (tax-on-tax) nor a shared-base extraction — because each tax is computed
as though it were the only tax, then all are subtracted together.

**Evidence (all four codebases agree — so the fix must be server-first).**
- Backend: `app/Models/Expense.php::getNetAmount` / `calcInclusiveLineTax`;
  `app/Helpers/Invoice/InvoiceItemSumInclusive.php:261,270,278` (per-rate
  `calcInclusiveLineTax($this->item->tax_rateN, $amount)` against the same
  `$amount`); `app/Helpers/Invoice/InvoiceSumInclusive.php` (invoice level).
- Clients mirror it faithfully: React `invoice-item-sum-inclusive.ts` /
  `useCalculateExpenseAmount.ts`; new Flutter
  `lib/domain/billing/totals_calculator.dart` + `lib/domain/expense_tax_math.dart`.

**Repro.** Gross $1000, two 10% inclusive rates. Current: tax₁ = tax₂ =
`1000 − 1000/1.10 = 90.91`, total tax $181.82, **net $818.18**. That is neither
compound (`1000/1.10² = 826.45`) nor shared-base additive
(`1000/(1+0.10+0.10) ≈ 833.33`, tax₁ = tax₂ = 83.33). Only the additive result is
internally consistent. The **Decision** below adopts its reconciling rounded
form — `net = round(gross − Σtax) = 833.34` (833.34 + 166.66 = 1000) — not the
raw 833.33 (which would leave a 1¢ gap).

**Decision (2026-07-09): additive shared-base, net = gross − Σtax → 833.34.**
Matches the backend helper `app/Helpers/Invoice/InclusiveTax.php` (`backout()`):
- per-rate `taxᵢ = round(gross × rateᵢ/(100+Σr), p)` (≡ `round(rateᵢ/100 × gross/(1+Σr/100), p)`), each rounded independently → **83.33** each;
- `net = round(gross − Σtax, p)` — the net absorbs the rounding residual → **833.34** (833.34 + 166.66 = 1000, reconciles). Symmetric equal-rate taxes.
Applied per rate-group: expense; invoice line item; invoice level (name-gated to `strlen(tax_nameN) ≥ 2`).

**Client status — DONE.** Both Flutter apps implement this model (verified
against `InclusiveTax::backout()`); the new app, since 2026-12-15, computes
each share exactly as `amount × rateᵢ / (100 + Σr)`, rounded once, and gives no
tax only when `100 + Σr ≤ 0`, mirroring `backout()`'s `$denominator <= 0`
clause (since `36bd871b14`, 2026-08-08; before it, `combined_rate <= 0`):
- New app: `lib/domain/expense_tax_math.dart` (`expenseTierTaxAmount`) and
  `lib/domain/billing/totals_calculator.dart` (`_taxAmount` + threaded
  `itemRateSum` / `invoiceRateSum`); net via `gross − taxAmountSum`
  on the expense/recurring-expense getters and `amount − taxAmount` on the
  invoice. Covered by new multi-rate tests. Note `invoiceRateSum` is
  deliberately **not** name-gated: `InvoiceSumInclusive::calculateTaxes` passes
  all three raw rates into `backout()` and applies the `strlen(tax_nameN) ≥ 2`
  gate only afterwards, when deciding which component lands in `total_taxes` —
  so a blank-named rate still shrinks the shared base.
- Old app (`admin-portal`): `expense_model.dart`, `invoice_model.dart`
  (`InvoiceItemEntity.taxAmount`), `mixins/invoice_mixin.dart`.

**Server + React — TODO (must match to the penny).** The server already ships
`InclusiveTax::backout()`; wire it uniformly through `InvoiceSumInclusive`,
`InvoiceItemSumInclusive`, and `Expense::getNetAmount`. Note `getNetAmount`
already derives `gross − Σtax`, so only the per-rate extraction needs to become
additive — the net derivation stays as-is (→ 833.34). React must adopt the same.
**Data implications:** this changes computed tax on existing multi-rate-inclusive
documents — needs a migration/reporting review, not a silent swap. Single-rate
inclusive (the common case) is unaffected — all models already agree there.

## Purchase-order PDF renders line items in the attached client's currency instead of the vendor's — **SHIPPED**

> **STATUS 2026-09-28.** `47fa071e6d` (2026-07-17) makes
> `PdfConfiguration::setCurrencyForPdf()` return the vendor's currency for every
> purchase order before the client branch is reached. The PO's own
> `currency_id` is still not consulted — the vendor's currency is.

**Provenance** — 2026-07-17, user report (PO/2026/0006) + source-read of
`~/Code/invoiceninja` (`v5-develop`), verified against actual line numbers.

**Problem.** A purchase order is a **vendor** document — every money value on its
PDF should be the vendor's currency. But when a PO also carries a `client_id`
(legitimately used for the drop-ship "ship to" block), the PDF renders **line-item
cells in the client's currency** while **totals stay in the vendor's currency**. A
USD-vendor PO with an EUR client attached prints EUR unit costs / line totals under
a USD subtotal/total — mixed currency on one document. The overview/detail and the
app's edit screen are correct (the edit-screen client-side fix shipped alongside
this note); this is purely the server-rendered PDF.

**Evidence.**
- `app/Services/Pdf/PdfConfiguration.php:172-179` — `setCurrencyForPdf()`:
  `$this->currency = $this->client ? $this->client->currency() : $this->vendor->currency();`
  — the client wins whenever present, and the PO's own `currency_id` (fillable at
  `app/Models/PurchaseOrder.php:212`, transformed at
  `app/Transformers/PurchaseOrderTransformer.php:152`) is ignored. The PO branch of
  `setEntityType()` (`:264`) sets `$this->client = $this->entity->client ?? null`.
- Line-item cells format via `$this->service->config->formatMoney(...)` in
  `app/Services/Pdf/PdfBuilder.php` (unit_cost `:1065`, cost `:1069`, line_total
  `:1071`, gross_line_total `:1085`, tax_amount `:1091`, discount `:1098`) → the
  client currency above.
- Totals come from `VendorHtmlEngine` (`app/Utils/VendorHtmlEngine.php`), which
  formats every total with `Number::formatMoney($value, $this->vendor)` (subtotal
  `:179`, total `:223`, balance_due `:205/210`) → always the vendor currency.
  `PdfService` selects `VendorHtmlEngine` for a `PurchaseOrderInvitation`
  (`:98-104`, `:207-214`). Hence the split.

**Repro.** Create a PO for a USD vendor; attach a client whose currency is EUR
(via API/import or a drop-ship link — the field is `fillable`). Generate the PDF
(`POST /api/v1/live_preview/purchase_order`, or the emailed/downloaded PDF): line
items print `€`, subtotal/total print `$`.

**Client impact.** None — the Flutter app forwards correct data. It never sets a PO
`client_id` itself (the PO editor hardcodes it empty) and never sends a
`currency_id`; it only round-trips a `client_id` already present on the server
record (which the server also needs for the ship-to block, so the client can't just
drop it). Only the server can make the line items match the vendor-currency totals.

**Required change.** In `PdfConfiguration::setCurrencyForPdf()`, special-case a
purchase order to use the **vendor's** currency (or the PO's own `currency_id`) for
`$this->currency`, so line-item cells and the `VendorHtmlEngine` totals agree. Add a
feature test: a PO with a differing-currency client attached renders unit costs and
line totals in the vendor currency, matching the subtotal/total.

## Broken bulk actions surfaced by the 2026-07-15 deep review

These client actions send server-valid-looking requests that the API rejects or
mishandles. Client-side mitigations were applied where noted; the server fixes
below are still needed.

### Cross-type clone (`clone_to_quote` / `clone_to_invoice`) 500s (review #17)
`InvoiceController::performAction` / `QuoteController` handle `clone_to_quote` /
`clone_to_invoice` inside the **bulk** action by mutating `$this->entity_transformer`
to the target type and returning `itemResponse($clonedEntity)`. In the bulk
response wrapper this 500s (transformer/response-type mismatch), so the old
client "Clone to quote" / "Clone to invoice" produced a success toast then a dead
outbox row — nothing was created. **Client FIXED (no longer server-blocked):** the
two cross-type clones now build the target draft **locally** (`cloneToQuote` /
`cloneToInvoice` in `billing_cross_clone.dart`) and open it in the target's create
form — exactly like the already-working invoice→credit/recurring/PO clones — so
they never hit the broken server bulk path. The server bug is still worth fixing
(any API consumer using `clone_to_quote`/`clone_to_invoice` 500s), but it no
longer blocks the client.

> **UPDATE 2026-09-08 — do NOT prune the dormant `cloneTo` handlers, and note
> the server picture has changed.** The earlier note here said they were "safe
> to prune in a follow-up". Two findings from the validation sweep argue against
> that. First, the **bulk allowlists have diverged from their own controllers**:
> `BulkActionQuoteRequest` dropped `clone_to_invoice` while `QuoteController::action()`
> still handles it, and the new `BulkInvoiceRequest` allowlist omits
> `clone_to_quote` while `InvoiceController::performAction()` still handles it —
> so both now 422 on `/bulk` despite being implemented. (`clone_to_purchase_order`
> was *added* to the invoice list on 2026-09-05, so the feature is being extended
> upstream, not retired.) Second, the **single-record route has no allowlist at
> all** — `GET /api/v1/{entity}/{id}/{action}` (`routes/api.php:258, 316, 358, 363`)
> goes through `Action*Request`, which validates no action name, so every
> cross-type clone still works there today.
>
> The v2 client's dormant path calls `bulkActionOne` — i.e. `/bulk` — so it
> targets precisely the endpoint that broke. Keeping the handlers costs nothing
> (an unknown mutation kind fails closed at `sync_repository.dart:986`, marking
> the row dead), while deleting them would foreclose the working route. **If the
> server-clone path is ever revived, point it at `GET /{entity}/{id}/{action}`,
> not `/bulk`.**
>
> Server-side ask, unchanged in spirit: make the bulk allowlists match what the
> controllers actually implement, so `/bulk` and `/{id}/{action}` agree.

> **UPDATE 2026-12-04 — the same-type bulk `clone_to_invoice` saves nothing.**
> Measured on the assistant server branch: `POST /invoices/bulk
> {action: clone_to_invoice}` answers 200 with the **source** invoice and the
> company's invoice count is unchanged. `performAction` returns
> `itemResponse(CloneInvoiceFactory::create(...))`, the factory only
> `replicate()`s (never saves), and the bulk loop discards the return value.
> `GET /invoices/{id}/clone_to_invoice` likewise answers an unsaved template
> (`id: ""`). So the AI assistant's `clone_invoice` builds the copy on the
> device and saves it with `invoices.store` (`docs/ai-assistant-actions.md`
> row 6); a server test (`testTheBulkCloneSavesNothingSoTheAppStoresTheCopy`)
> pins the behaviour. Server-side ask: either save the clone in the bulk path
> and answer with it, or drop `clone_to_invoice` from `BulkInvoiceRequest`.

### `payment_schedule` scheduler update ignores row edits (review #13)
`UpdateSchedulerRequest` for `template == 'payment_schedule'` overwrites
`parameters.schedule` with the existing stored value (only name + auto_bill are
editable on update). So editing an existing schedule's installment rows is
silently discarded. **Client mitigation:** the edit screen makes existing rows
read-only. If per-row edits should be supported, the server must accept an updated
`parameters.schedule` on update.

### Recurring-invoice `template` bulk action unsupported (review #19)
`BulkRecurringInvoiceRequest` action whitelist has no `template`, and the
controller has no template branch, so the client's "Run template" 422'd into a
dead outbox row. **Client mitigation:** the action was removed from the recurring-
invoice menu. (The `/api/v1/templates` route is a design-preview engine, a
different feature.) If "run template" should exist for recurring invoices, add a
server action/endpoint.

### Bank-rule `is_empty` operator: save 422s (review U2) — **SHIPPED**

> **STATUS 2026-09-28.** `fd8cd8ad6c` relaxed both requests to
> `required_unless:rules.*.operator,is_empty` (with a feature test), and the
> client offers `is_empty` for DEBIT criteria again. A self-hosted server older
> than that still 422s the save, which surfaces on the form.
`ProcessBankRules::matchStringOperator` supports `'is_empty' => empty($bt_value)` (matches on the transaction's empty field, ignoring the rule value), but the store/update request validates `rules.*.value` as required, and `ConvertEmptyStringsToNull` turns the empty value → null, so saving a rule that uses `is_empty` 422s and parks in the outbox. The engine supports the operator; the request validation should allow an empty/absent `value` when the operator is `is_empty` (e.g. `required_unless:rules.*.operator,is_empty`). **Client mitigation:** the `is_empty` operator is no longer offered for DEBIT (bank-transaction-field) rule criteria, since it always 422'd. CREDIT criteria keep it (their `value` carries a non-empty `$invoice.*`/`$payment.*`/`$client.*` placeholder the server accepts). Re-add the DEBIT option once the request validation is relaxed.

### Dashboard `totals_v2` exposes no overdue count/amount (review U7)
`ChartQueries::getOutstandingQuery` / `getAggregateOutstandingQuery` return only an `outstanding` bucket — `SUM(balance)` + `COUNT(*)` over `status_id IN (2,3)` (sent + partial) with the invoice **issue** `date` in the dashboard window. There is **no** overdue dimension (`due_date < today`), so `/api/v1/charts/totals_v2` gives the dashboard no genuine overdue count/amount to bind to. **Client mitigation:** the KPI tile that reused `outstanding_count` under an "Overdue" label (whose number and drill-through disagreed) is relabeled **"Unpaid"** (a count of unpaid invoices) and drills through to the same windowed-unpaid list as the sibling "Outstanding" amount tile. If a true Overdue KPI is wanted, `totals_v2` should add an overdue `{amount, count}` bucket (`due_date < today AND status_id IN (2,3)`), after which the client can restore an "Overdue" tile bound to it.

---

## Bulk `ids` are now existence-checked — one stale id rejects the whole batch — **O (shared-cache UX)**

Found 2026-09-08 while auditing the backend validation sweep (v5.13.22 →
v5.13.37), not by a client failure.

A large number of `Bulk*Request` classes were newly wired or newly tightened to

```php
'ids' => ['required','bail','array','min:1',
          Rule::exists('<table>','id')->where('company_id', $user->company()->id)],
'ids.*' => ['bail','integer'],
```

covering vendors, tokens, webhooks, recurring expenses, expense categories,
locations, users, and the new `Design` / `Document` / `GroupSetting` /
`PaymentTerm` / `TaskScheduler` / `TaxRate` bulk requests. Several of these
controllers previously did not type-hint a request class at all, so the rules
are effectively new.

**Why this bites a client rather than a script.** An offline-first client sends
ids straight out of its local cache. That cache legitimately holds a row another
user hard-deleted or purged since the last sync — that is the normal state of a
shared workspace, not a client bug. Previously the server skipped such an id and
processed the rest; now the **entire batch 422s**, so a multi-select archive of
40 rows fails in full because one of them is stale. The user has no way to tell
which id was the problem (the error names `ids`, not an index) and no way to
recover except deselecting rows at random or forcing a full resync.

**Requested change** — for bulk actions, skip ids that do not resolve rather
than rejecting the request, and report what was skipped: either process the
resolvable subset and return the affected count (plus a `meta.skipped_ids[]`),
or keep the hard failure but name the offending indices so a client can drop
them and retry automatically. The former matches the pre-sweep behaviour and is
what every multi-select UI assumes.

**Acceptance** — `POST /api/v1/clients/bulk` with `action=archive` and an `ids`
array containing 39 live ids and 1 purged id archives the 39 and reports the 1,
instead of returning 422 and archiving none.

**Client status** — v2 sends ids from its Drift cache on every multi-select
action. No client change is planned beyond making sure the server's message
reaches the user; a client-side existence pre-check is not possible offline and
would race even when online.

## `POST /api/v1/tasks/bulk` with `action=bulk_update` always 500s — **SHIPPED (server-side)**

**UPDATE 2026-10-15.** Fixed upstream as asked (`87528bcf0c`, 2026-09-23, tagged
v5.13.44): the guard is now `->company()->get()->contains(fn => cannot edit)`.
The client wires task Bulk Update behind `ServerFeatures.taskBulkUpdate`
(5.13.44; hosted always). The malformed `new_value` rule noted at the end is
still there, and still harmless.

Found 2026-09-08 by source inspection; not client-triggerable today (the v2
client only wires `bulk_update` for clients and recurring invoices), reported
because any other API consumer hits it.

`app/Http/Requests/Task/BulkTaskRequest.php:62-75`:

```php
$permissions = Task::withTrashed()
                ->whereIn('id', $this->transformKeys($this->ids))
                ->get()
                ->first(function ($task) use ($user) {
                    return $user->cannot('edit', $task);
                });

if ($permissions->isEmpty()) {
```

`Collection::first(callable)` returns a **`Task|null`**, not a Collection. When
no task fails the permission check it is `null` → `Call to a member function
isEmpty() on null`; when one does it is a `Task` → `BadMethodCallException`.
Either way every `bulk_update` on tasks returns **500**.

The predicate is also inverted relative to its message: `first()` finds the
first task the user *cannot* edit, so the guard should fail when that is
**non-null**.

**Required change**

```php
$unauthorized = Task::withTrashed()
                ->whereIn('id', $this->transformKeys($this->ids))
                ->get()
                ->first(fn ($task) => $user->cannot('edit', $task));

if ($unauthorized !== null) {
    $validator->errors()->add('ids', 'You are not authorized to update these tasks.');
}
```

**Acceptance** — `POST /api/v1/tasks/bulk` with `action=bulk_update`, a valid
`column`/`new_value` and ids the caller may edit returns 200 and applies the
update; the same call with an id the caller may not edit returns 422 on `ids`.

Note the adjacent `'new_value' => ['required_if:action,bulk_update|string']` in
the same file is a malformed rule — the `|` sits inside an array element, so the
whole string is treated as one rule name and `new_value` is never actually
required. Harmless, but worth fixing in the same pass.

## `POST /api/v1/emails` with `entity=recurring_invoice` always fatals — **WITHDRAWN (by design)**

**Withdrawn 2026-10-19:** the maintainer ruled that a recurring invoice is not
emailed: "There is a send_now action available, but only if the Recurring
Invoice is in a draft state" (invoiceninja/invoiceninja#13368). The fix was
reverted from the PR (`2eb293f7ea`) and the v2 client's Send Email action on a
recurring invoice removed. React and admin-portal never offered one. The rest of
this entry is the original report.

**Status before withdrawal:** reproduced by a test (`markSent()` on `RecurringService`
is the first throw). Two more defects sat behind it: `resolveClass()` fell back
to `Invoice::class`, so the queued job loaded *the invoice sharing the recurring
invoice's id*, and `EmailObject`'s typed `$invitation` / `$entity` refused a
recurring invoice. The PR uses `get_class($entity_obj)` (deleting
`resolveClass()`), skips `markSent()` / `entityEmailEvent()` / `last_sent_date`
for a recurring invoice (`last_sent_date` is its cycle cursor), adds the
`HtmlEngine` variables arm and widens the two types. Tests: `InvoiceEmailTest`.
Separately, `entity=payment` passes validation and then 500s (`Payment` has no
`invitations()`); not in the PR.

Found 2026-09-14 by source inspection while fixing invoiceninja/app#146.
Was client-triggerable: the v2 client offered **Send Email** on a recurring
invoice (`/recurring_invoices/:id/email`), which enqueued an `emailEntity`
outbox row that could only die.

`app/Http/Requests/Email/SendEmailRequest.php:34` accepts the entity:

```php
'recurring_invoice' => RecurringInvoice::class,
```

so validation passes and `EmailController::send` hydrates a `RecurringInvoice`.
It then calls, inside the per-invitation loop and **before** dispatching any
mail (`app/Http/Controllers/EmailController.php`):

```php
$entity_obj->invitations()
    ->whereHas('contact', …)
    ->each(function ($invitation) use ($entity_obj, $mo, $template) {
        $entity_obj->service()->markSent()->save();   // <-- here
        …
        Email::dispatch($mo, $invitation->company);
```

`RecurringInvoice::service()` returns `RecurringService`
(`app/Models/RecurringInvoice.php:808-811`), which has **no `markSent()`** and no
`__call` — `Invoice`, `Quote`, `Credit` and `PurchaseOrder` each have one on
their own service, `RecurringService` does not. So the call raises
`Error: Call to undefined method App\Services\Recurring\RecurringService::markSent()`
and the request 500s with nothing sent.

Knock-on: a `RecurringInvoiceInvitation` can therefore never receive a
`sent_date` from this path (`SendRecurring` marks the **generated child
invoice** sent, not the template), so a recurring invoice's own email history is
permanently empty.

**Required change** — either give `RecurringService` a `markSent()` that stamps
the template's invitations (mirroring `Invoice::markInvitationsSent`), or skip
the `markSent()` call for `RecurringInvoice` in `EmailController::send`. The
latter is the smaller fix and matches the semantics: a recurring invoice has no
draft→sent status to advance.

**Acceptance** — `POST /api/v1/emails` with `entity=recurring_invoice` and a
valid `entity_id` returns 200, the mail is delivered to the template's
contacts, and each of its invitations carries a `sent_date`.

### Client status

The v2 client has no Send Email on a recurring invoice; Send Now on a draft is
the only send. The `/recurring_invoices/:id/email` route redirects to the record
so a restored or linked URL from an older build still lands somewhere, and an
`emailEntity` row already queued for one dead-letters on drain (no handler).
The Email History tab on a recurring invoice reads "No emails have been sent",
which stays accurate; the generated invoices carry their own history.

## Scheduled and bulk endless reminders send the initial invoice template — **In PR** (`fix/email-and-activity-gaps`)

The scheduler only accepts the template name `reminder_endless`
(`StoreSchedulerRequest::$templates`), and bulk email (`BulkInvoiceRequest`)
accepts it too, but `Invoice\SendEmail::resolveTemplateString` matched only
`endless_reminder` and fell through to `email_template_invoice`. Every client
hit it: React's schedule form and bulk email, Flutter v1's bulk email, and v2's
`scheduleEmailRecord` (which maps `endless_reminder` to `reminder_endless`
because that is all the scheduler takes). The PR adds the
`'reminder_endless' => 'email_template_reminder_endless'` arm; events and
activity 66 already accept both spellings. Test: `InvoiceEmailTest`.

## `status_id` is implemented only on invoices — recurring-invoice + bank-transaction status filters are silently ignored — **fixed client-side**

> **STATUS 2026-09-28.** Both lists now rewrite the chip onto `client_status`
> at fetch time — `TransactionListViewModel._toServerFilters` (status and
> `base_type`) and `RecurringInvoiceListViewModel._toServerFilters` — and a
> selected status tab's own keyword wins the status dimension. Nothing server-side
> is needed; § F (`status_id` parity) stays optional.

Found while auditing filter semantics for the list status tabs (invoiceninja/app#98).

`status_id()` exists on `app/Filters/InvoiceFilters.php` alone; it is **not** on
`QueryFilters`, so no other entity inherits it. The app nonetheless sends it for two
entities:

- `RecurringInvoiceStatusFilterKey` (`lib/ui/features/recurring_invoices/widgets/recurring_invoice_filter_keys.dart`) → `status_id=1|2|3`
- `TransactionStatusFilterKey` (`lib/ui/features/transactions/widgets/transaction_filter_keys.dart`) → `status_id=1|2`

Both are dropped on the floor server-side. The chips still *work* because each list
re-applies the same predicate against the local Drift cache, so the only symptom is that
the fetch isn't narrowed — the user pages through every row to find the matching ones,
and on a large account a status that sorts late may never appear.

Both filter classes do expose `client_status`, with plain `whereIn('status_id', …)`
semantics that match the app's local predicates exactly:

- `RecurringInvoiceFilters::client_status` → `draft|active|paused|completed`
- `BankTransactionFilters::client_status` → `unmatched|matched|converted` (+ `deposits`/`withdrawals` on `base_type`)

**No server change needed** — this is a client-side fix: point both FilterKeys at
`client_status` and map their values. The status *tabs* for those two entities already use
`client_status`, so the two surfaces currently disagree about which param to send. Worth
its own PR; tracked here so the next person auditing filter coverage doesn't re-derive it.

## `/refresh` mints the `is_system` token per **company**, not per (company, user) — **SHIPPED**

> **STATUS 2026-09-28.** `878b080b60` (2026-09-01) rewrote both `refresh` and
> `refreshReact` to walk the user's own `company_user` rows and check
> `$company_user->tokens()` (keyed on `user_id`) per `company_id` — the
> (company, user) pair this section asked for. The client's tolerance stays.

**Provenance** — 2026-08-11, tracing
[app#16](https://github.com/invoiceninja/app/issues/16) ("Couldn't switch
companies") through `~/Code/invoiceninja` (`v5-develop`).

`CompanyUserTransformer::includeToken` resolves the session token for the
**(company_id, user_id)** pair:

```php
// app/Transformers/CompanyUserTransformer.php:82-93
$token = $company_user->tokens()
                      ->where('company_id', $company_user->company_id)
                      ->where('user_id', $company_user->user_id)
                      ->where('is_system', 1)
                      ->first();
```

`/api/v1/login` backfills on exactly that pair before transforming, so a login
response always carries a token for every company the user belongs to:

```php
// app/Http/Controllers/Auth/LoginController.php:690-695  (hydrateCompanyUser)
$cu->each(function ($cu) {
    if (CompanyToken::query()->where('company_id', $cu->company_id)
                             ->where('user_id', $cu->user_id)
                             ->where('is_system', true)->doesntExist()) {
        (new CreateCompanyToken($cu->company, $cu->user, ...))->handle();
    }
});
```

`/api/v1/refresh` (and `refreshReact`) backfills on the **company alone**:

```php
// app/Http/Controllers/Auth/LoginController.php:484-488  (also :444-448)
$cu->first()->account->companies->each(function ($company) use ($cu, $request) {
    if ($company->tokens()->where('is_system', true)->count() == 0) {
        (new CreateCompanyToken($company, $cu->first()->user, ...))->handle();
    }
});
```

So when a company already has an `is_system` token belonging to a **different**
user in the account, the check short-circuits, no token is minted for the
requesting user, and `includeToken` transforms `null` → the response carries
`"token": null` for that `data[N]` entry. Reproduces on any multi-user account
where user A signed in before user B.

**Client symptom (now defended, but the data is still wrong).** `token` was a
required field, so a null dropped the whole company entry during deserialization;
a full `/refresh` then wiped it from the local cache and pruned its cached token.
The company disappeared from the switcher entirely and the user could not switch
into it. The client is now tolerant (`UserCompanyApi.token` defaults to an empty
token, and the cached token from login survives), but a client that has never
seen a login-issued token for that company still has no way to authenticate into
it.

**Requested change.** Make the `/refresh` backfill match `/login` — key the
`doesntExist()` check on `(company_id, user_id)` rather than `company_id` alone,
in both `refresh()` and `refreshReact()`. Cheap and strictly additive: it can
only mint tokens that `/login` would already have minted on the next sign-in.

**Acceptance.** On a multi-user account where user A holds the only `is_system`
token for company X, `POST /api/v1/refresh?current_company=false` as user B
returns a non-null `data[N].token.token` for company X, and that token
authenticates a subsequent `GET /api/v1/clients` scoped to company X.

---

## Company setting `documents_public_by_default` — upload visibility default — **SHIPPED (server-side)**

> **STATUS 2026-09-08 — done, exactly as asked.** `app/DataMapper/CompanySettings.php:549`
> declares `public bool $documents_public_by_default = true;` and `:552` registers
> the `'bool'` cast — so `CompanySettingsSaver` now accepts the key instead of
> dropping it. `app/Utils/Traits/SavesDocuments.php:41` and `:74` apply it as the
> fallback: `$is_public ??= (bool) $company->getSetting('documents_public_by_default');`.
>
> **Client impact — verify this, it was a visible bug.** Per § Client status
> below, the v2 toggle did not merely no-op: it *reverted* on screen right after
> the "Saved" toast, because the server echoed a settings blob with the key
> missing. That should now persist. The client side is already built
> (`lib/ui/features/settings/views/basic/company_details/documents_screen.dart`,
> `apiKey: 'documents_public_by_default'`), so there is nothing to write — just
> confirm the switch holds after a save against a current server. Kept below as
> the record of the original ask.


**Symptom.** Every document uploaded through any Invoice Ninja client lands
**public** — visible to the client in the portal and eligible for email
attachment. There is no account-level way to say "make my attachments private
by default"; the only recourse is flipping each file after the fact via
`PUT /api/v1/documents/{id}` with `is_public:false`.

**Ask.** A new company settings prop, `documents_public_by_default` (bool,
default `true` so behavior is unchanged for existing accounts), used as the
fallback `is_public` whenever an upload request omits it.

### Why the clients can't do this alone

`CompanySettingsSaver` drops any settings key that isn't declared server-side.
Both of its loops iterate `CompanySettings::$casts` rather than the inbound
payload — `validateSettings()` (`app/Utils/Traits/CompanySettingsSaver.php:115`)
does `foreach ($casts as $key => $value) { … if (!property_exists($settings,$key)) continue; }`,
and `checkSettingType()` (:179) does the same before `saveSettings()` (:47)
rebuilds the object from `CompanySettings::defaults()`. A key absent from
`$casts` is never inspected, never copied, and silently vanishes on the next
`PUT /api/v1/companies/{id}`.

So until the prop exists server-side, a client can render the toggle but the
value will not round-trip.

### Required change

1. **`app/DataMapper/CompanySettings.php`** — add **both**, together:
   - the property, near the other bool defaults (~L458–488):
     `public $documents_public_by_default = true;`
   - the cast, in `public static $casts` (L550+):
     `'documents_public_by_default' => 'bool',`

   Both are needed: `defaults()` (L894) reflects over `get_class_vars()` and
   then runs `setCasts($data, self::$casts)`, so a `$casts` key with no
   matching property hits an undefined property.

2. **`app/Utils/Traits/SavesDocuments.php`** — resolve the default from the
   company instead of the literal `true`:
   - `saveDocuments($document_array, $entity, $is_public = true)` (L21) — the
     default param.
   - `saveDocument()` (L58) — currently `$is_public = true;` as a hardcoded
     local with no way to override; needs a signature change.

3. **The ~20 controller call sites** that pass
   `$request->input('is_public', true)` swap the literal fallback for the
   company setting — `CompanyController.php:441` and `:686`,
   `InvoiceController.php:1091` / `:1095`, `QuoteController.php:1030`,
   `ClientController.php:312`, `ExpenseController.php:614`,
   `PaymentController.php:779`, `ProductController.php:554`,
   `ProjectController.php:601`, `TaskController.php:632`,
   `VendorController.php:584`, `RecurringInvoiceController.php:622`,
   `RecurringExpenseController.php:612`, `GroupSettingController.php:151` and
   `:224`. The repository-side callers (`BaseRepository.php:239`/`:243`,
   `PaymentRepository.php:131`, …) pass no third arg at all, so fixing the
   `SavesDocuments` default covers them.

4. **Decide on `CompanySettings::$free_plan_casts`** (L820). Omitting the key
   means `UpdateCompanyRequest::filterSaveableSettings()` silently `unset()`s
   it for free hosted accounts — the toggle would appear to save and then
   revert.

5. **No data migration.** `setProperties()` (L925) backfills the declared class
   default into any pre-existing settings blob that lacks the key.

### Acceptance

```
# 1. round-trip
curl -X PUT ".../api/v1/companies/{id}" -d '{"settings":{"documents_public_by_default":false, ...}}'
curl ".../api/v1/companies/{id}"      # settings.documents_public_by_default == false
# 2. behavior
curl -X POST ".../api/v1/clients/{id}/upload" -F '_method=PUT' -F 'documents[]=@a.pdf'
# the created document has is_public == false
# 3. explicit override still wins
curl -X POST ".../api/v1/clients/{id}/upload" -F '_method=PUT' -F 'is_public=1' -F 'documents[]=@a.pdf'
# the created document has is_public == true
```

### Client status

Both Flutter clients ship the setting and its toggle (Settings → Company
Details → Documents):

- **admin-portal (v1)** sends `is_public` explicitly on every upload
  (`'is_public': isPrivate ? '0' : '1'` in all 15 repositories), seeded from
  the new setting in `DocumentGrid`. It therefore works **today**, without
  step 3 — and note this means v1 would otherwise have overridden any
  server-side default on every request.
- **admin (v2)** sends no `is_public` on upload, deliberately: the multipart
  body carries only `_method=PUT` + `documents[]`, so the server's fallback is
  what applies. Its toggle **visibly reverts until this ships** — not merely
  inert. `CompanySettingsSaver` drops the key, `CompanyRepository.applyUpdateResponse`
  replaces the local settings blob with the server's echo, and the field's
  `defaultValue: true` then re-renders the switch ON immediately after the
  "Saved" toast. Nothing to fix client-side; it resolves the moment steps 1–2
  land.

## Reserved date keywords in descriptions / terms — six defects in `processReservedKeywords` — **five shipped; defect 4 open**

**2026-10-22 — upstream added two caps, mirrored.** `ac46351c0b` (Sep 9) leaves a value over 16,384 bytes whole and looks at only the first 32 `[…]` groups and the first 32 `:` tokens per pass. `expandDatePlaceholders` now does the same. Defect 4 and the bare-number `:WEEK±n` / `:*_BEFORE/_AFTER±n` are still open on `origin/v5-develop` (`c6b2d781d9`), so those stay raw.

**2026-10-19 — defect 4 is a crash, not just a float.** `month()` throws on a
float, so `Rent :MONTH/2026` 500s the save of a new invoice's line items
(`BaseRepository.php:222`) and `Rent :MONTH/:YEAR` loses its slash. `intdiv`
would only swap the crash for a wrong month (`month(0)` is December); the
safer fix keeps the slash as text when the division isn't exact. Its own PR.

> **STATUS 2026-09-28.** `fd8cd8ad6c` (2026-09-01, released in v5.13.37)
> fixed defects 1 (`Str::replaceFirst`, so `/2` no longer erases the field),
> 2 (`[MONTHYEAR|MONTHYEAR-n]`), 3 (`:QUARTER±n` → `Qn`), 5 (one untranslated
> `-` separator for ranges and windows alike) and 6 (`startOfMonth()` anchor),
> each pinned in `tests/Unit/HelpersTest.php`. Still open: **4** (`:YEAR/n` is a
> float), and `:WEEK±n` / `:*_BEFORE/_AFTER±n` still render a bare number
> (`strtr` has no raw entry for those keys). The client now mirrors the new
> output — the `-` separator, subtracted ranges, and `±n` on `:MONTHYEAR`,
> `:MONTH`, `:YEAR`, `:QUARTER` — and leaves the rest raw
> (`lib/domain/date_placeholders.dart`). The two related gaps below are
> untouched.

Found while implementing client-side rendering of these keywords for
[app#93](https://github.com/invoiceninja/app/issues/93). All line
references are `app/Utils/Helpers.php` on `v5-develop` unless noted. Nothing
here blocks the client — we render only the unambiguous half of the grammar and
leave the rest as the raw token — but each one is visible to a paying customer
on a rendered PDF.

**1. `[MONTHYEAR|MONTHYEAR/2]` destroys the whole field.** `:292` calls
`preg_quote($match)` **without** the delimiter argument, so a `/` on the right
side is not escaped while `/` is the pattern delimiter. The result is the
malformed pattern `/\[MONTHYEAR\|MONTHYEAR/2]/`; `preg_replace` emits "Unknown
modifier '2'" and returns `null`, `$value` becomes `null`, and the description /
terms block renders **empty**. Fix: `preg_quote($match, '/')`.

**2. `[MONTHYEAR|MONTHYEAR-2]` renders a dangling separator.** `:272` sets the
right side only when there is *no* operator, and `:277` only when the operator is
`+`. With `-`, `*` (or a bare `/`, which never gets that far — see 1) both
branches are skipped, `$_right` stays `''`, and `:289` renders
`"August 2026 to "`. Fix: handle `-`/`*` or fall back to the no-operator value.

**3. `:QUARTER+n` renders a bare integer, not `Qn`.** `:370-388` ends with
`$output = $final_date->quarter`, so `:QUARTER` → `Q3` but `:QUARTER+1` → `4`.
This contradicts the shipped help text (`lang/en/texts.php:105` promises
`"Retainer payment for :QUARTER+1" >> "Retainer payment for Q2"`), and
`tests/Unit/HelpersTest.php:70` currently pins the wrong behaviour. Fix:
`'Q' . $final_date->quarter`, and update the test.

**4. `:YEAR/n` renders a float.** `:348` is plain `/`, no `intdiv`, no rounding —
`:YEAR/4` → `506.5`.

**5. Separator is inconsistent, and the translated one is the wrong string.**
The bracket-range form hardcodes lowercase `' to '` (`:289`), while every
literal range (`:MONTH_BEFORE`, `:WEEK`, …) uses `ctrans('texts.to')`. So a
single description can read "August 2026 to August 2027" next to
"25/08/2026 To 31/08/2026". Worse, `texts.to` is the **email-recipient** label:
`de` "An", `fr` "À", `es` "Para", `ja` "宛先" (*addressee*) — so a translated PDF
renders "15. Juli 2026 **An** 14. Aug 2026". Needs a dedicated range-separator
key, used by both paths.

**6. Month offsets overflow at month end.** `Carbon::createFromDate($y, $m)`
(`:239`, `:268`, `:273`, `:286`) passes `$day = null`, which Carbon resolves to
*today's* day-of-month rather than the 1st; `addMonths()` then overflows. On
Jan 31, `[MONTHYEAR|MONTHYEAR+1]` → `2026-03-03` → "January 2026 to **March**
2026". Same class of bug in `:MONTH_BEFORE` / `:MONTH_AFTER` via
`subMonth()`/`addMonth()`. Fix: anchor to day 1, or
`Carbon::useMonthsOverflow(false)`. Note this also makes the range output depend
on the real wall clock even when `$currentDateTime` was supplied explicitly.

### Two related gaps (not defects in the same function)

- **`UpdateOrCreateProduct.php:96-107`** skips the auto-product-update when the
  notes contain a placeholder, but its list is `[':MONTH', ':YEAR', ':QUARTER',
  ':WEEK']` — it omits `MONTHYEAR`. A product whose notes are *only* a bracket
  range (`[MONTHYEAR|MONTHYEAR+12]`) matches nothing and gets clobbered with the
  already-expanded line-item text.
- **`RecurringExpenseToExpenseFactory.php:74-276`** is a diverged fork of the
  same grammar: 7 tokens instead of 11 (no `_BEFORE`/`_AFTER` on month or year),
  different `:WEEK` windows (8-day, off by one), no `</`-stripping workaround,
  and it never received the December 2025 quarter-wrap fix. Worth collapsing
  onto `Helpers::processReservedKeywords`.

### Client status

No server change is required for the client to be correct. `admin` (v2) renders
the keywords for *display only* (`lib/domain/date_placeholders.dart`), matching
the server where the server is right and leaving the raw token where it is not.
Since the 2026-09-28 status note above that covers ranges (`±n`), the bare and
fixed-window literals, and `±n` arithmetic on `:MONTHYEAR` / `:MONTH` / `:YEAR`
/ `:QUARTER`; if defect 4 and the `:WEEK±n` family ship, the client's
`_arithmeticPattern` can widen to match.

---

## Client / vendor contacts — portal login persists a `<random>@example.com` address — **O (data pollution; client now hides it)**

**Symptom.** A contact the user left without an email comes back from the API
carrying one — `dq9GHaI6Dncm0Zd@example.com` — which then renders in every admin
client as if the user had typed it (invoiceninja/app#116). It is not
transient: it is written to `client_contacts.email` and returned on every
subsequent `GET`, for ever.

**Where it is minted.** Fourteen sites, each of them followed by a `save()`:

| File | Lines | Generator |
|---|---|---|
| `app/Http/Controllers/ClientPortal/InvitationController.php` | 112 | `Str::random(15) . "@example.com"` |
| `app/Http/Controllers/VendorPortal/InvitationController.php` | 58 | `Str::random(15)` (note the `save()` is outside the `if`) |
| `app/Http/Middleware/ContactKeyLogin.php` | 57 (15); 77, 97, 115, 129, 144 (6) | magic-link, contact-key, `client_hash` logins |
| `app/Http/Middleware/VendorContactKeyLogin.php` | 55 (15); 71, 86, 104, 118, 129 (6) | vendor twin |

The condition is `empty($contact->email)`, evaluated on **every** portal visit,
not just at creation. A contact reaches an empty email trivially:
`contacts.*.email` is `bail|nullable|distinct|sometimes|email`
(`StoreClientRequest.php:59`, `UpdateClientRequest.php:72`) and
`ClientContactFactory::create()` never sets one. (The separate "always keep one
blank contact" row in `ClientContactRepository.php:126` writes a literal single
space, and `empty(' ')` is false, so that row is *immune* — these are two
different behaviours.)

**Why it looks like a bug rather than a convention.** The server already treats
these as junk everywhere except the admin API:

- `app/Utils/HtmlEngine.php:568-570` and `VendorHtmlEngine.php:272-274` blank
  `$email` when it contains `example.com`, before rendering a PDF.
- `app/Jobs/Mail/NinjaMailerJob.php:814-817` refuses to send to one — but only
  inside `if (Ninja::isHosted())` (opened at :808).
- `app/Transformers/ClientContactTransformer.php:36` returns it **raw**.

So the PDF hides it and the API does not. That asymmetry is the whole defect.

**Second-order problem — self-hosted really does mail these.**
`app/Services/Email/Email.php:468-480` returns early for `Ninja::isSelfHost()`
*before* reaching `hasInValidEmails()` (:525-537, which rejects `@example.`), so
a self-hosted install sends invoice mail to a documentation-reserved domain:
guaranteed hard bounces against the customer's own sending reputation and SMTP
quota, for an address the customer never entered.

**There is no schema reason for it.** `client_contacts.email` is
`->string('email', 100)->nullable()`
(`database/migrations/2014_10_13_000000_create_users_table.php:373`).

**Requested change**, in order of preference:

1. Stop persisting. Keep the value in memory for the login if the `contact`
   guard needs a non-null username, and drop the `->save()`.
2. Failing that, scrub on the way out — apply the `HtmlEngine.php:568` test in
   `ClientContactTransformer` / `VendorContactTransformer` so the API and the
   PDF agree.
3. Move the `@example.` guard in `Email.php` **above** the `isSelfHost()`
   early return, so self-hosted installs stop bouncing mail at `example.com`.
4. Either way a **backfill** is needed: a forward fix leaves every address
   already written into existing databases in place.

**Client status.** `admin` (v2) hides these client-side as of
invoiceninja/app#116 — `isPortalPlaceholderEmail`
(`lib/data/models/value/parsing.dart`) matches the generator's exact shape (6 or
15 `[A-Za-z0-9]` with at least one uppercase, at `example.com`) at the
`Contact.fromApi` / `VendorContact.fromApi` seam, and **re-emits the raw value
on save** rather than clearing it. Deliberately narrow: the seeded demo dataset
is Faker data whose every contact sits at `example.com`/`.net`/`.org`, so a
blanket rule would blank 96 real addresses. The client fix is a mitigation, not
a substitute for 1–4 — it cannot help the React client, the portal profile form,
or anyone reading the database directly.


---

## Scheduled emails drop the subject/body the user edited — **O (silent data loss in the composer)**

**Status 2026-10-19:** a fix is written and tested (the four `SendEmail`
services take optional subject/body/cc; `EmailRecord` passes them, CC only on
self-host or premium, checked when the email is sent), but it is **held back
until a related scheduler change lands upstream**, so it isn't in the public PR.
Correction to the section below: the client did **not** send the edits; since
2026-10-19 `scheduleEmailRecord` sends `subject`, `body` and `cc_email` (a list —
the scheduler won't split a comma string). Older servers store and ignore them,
so the composer keeps its `scheduled_email_ignores_edits` warning.

**Provenance** — 2026-09-11, found while working on invoiceninja/app#139
(template variables as chips in the Send Email composer), verified against
`v5-develop`.

The composer lets the user edit the subject and body, then either Send or
Schedule. Send honours the edits (`EmailController::send` uses `subject` / `body`
when longer than 3 characters). Schedule does not: the app sends them with the
scheduler payload, but `app/Services/Scheduler/EmailRecord.php` (lines ~40-42)
calls only `sendEmail(email_type: $template)`, so the scheduled email goes out
with the saved template and the user's edits are silently discarded.

**Requested change.** Persist the optional `subject` / `body` (and `cc_email`)
overrides on an `email_record` schedule's `parameters` and pass them through to
the send, exactly as the immediate send does.

**Acceptance.** Schedule an invoice email with an edited subject; when the
scheduler fires, the delivered email carries the edited subject.

**Client status.** `admin` (v2) now asks before scheduling after an edit
("Scheduled emails are sent with the saved template, so your edits … won't be
included"), rather than dropping the edit silently. Remove that confirmation
(`BillingDocEmailScreen._schedule`) once this ships.

## Reports: no entity report exposes a "date created" column — **O (client works around it; also affects React)**

**Provenance** — 2026-09-11, invoiceninja/app#138 ("a `report` to show new
`clients` in a given period"), verified against `v5-develop` and live against
`demo.invoiceninja.com`.

Every entity report already *filters* on a date — `ClientExport::$date_key` is
`created_at`, and `BaseExport::addDateRange()` applies
`whereBetween('created_at', …)`. Verified live: `POST /api/v1/reports/clients`
with `date_range: 'last_year'` returns 0 rows on the demo account while `'all'`
returns all of them. So "new clients in a period" is already the clients report
with a range applied.

What no report can do is **group or chart by that date**, because the column is
not in the default column set. `BaseExport::$client_report_keys` — and every
other `*_report_keys` map in that file — carries no `created_at` or
`updated_at`. `DocumentExport` is the lone exception in the whole export layer
(`'created_at' => 'created_at'`, formatted `Y-m-d H:i:s`), which shows there is
no objection in principle. The legacy Flutter client had `created_at` as a
**default** column on its client report, because it built reports from its own
store rather than from this endpoint.

**Requested change.** Add `'created_at' => 'client.created_at'` (and ideally
`updated_at`, and the same pair across the other `*_report_keys` maps), and
format it as a date rather than emitting the raw model value — `ClientTransformer`
returns `(int) $client->created_at`, so today the cell is a unix timestamp and
`buildHeader()` resolves the header to `ctrans('texts.')`, i.e. the literal
string `"texts."`.

**Acceptance.** `POST /api/v1/reports/clients?output=json` with
`report_keys: []` returns a `client.created_at` column whose `display_value` is
a formatted date and whose header is the translated "Date Created".

**Client status.** `admin` (v2) works around this as of #138: the user can opt
the column in, and the app sends the server's own returned column set plus
`client.created_at` explicitly. That works today — the server honours an
arbitrary `client.*` key because `buildRow()` falls through to the transformed
model — and the app already parses an epoch-seconds `*_at` value and substitutes
its own header. The workaround **pins** the column set for as long as it is on
(a column added server-side later would not reach that user), and it is
preview-only: `serverReportKeys()` and `serverGroupBy` strip the column from
export / email / schedule, because the CSV would otherwise carry a raw epoch and
`BaseExport::groupRows` groups on the exact value with no date bucketing. React
has no workaround and shows no such column at all.

## Reports: `addQuoteStatusFilter` has no `cancelled` arm — **SHIPPED (server-side)**

**UPDATE 2026-10-15.** Fixed upstream (`87528bcf0c` / `0809d57ea1`, 2026-09-23,
tagged v5.13.44): the method now has both a `cancelled` and a `rejected` arm.
**Client follow-up done 2026-11-09:** the report status filter (and the
scheduled-report editor) offers quote `cancelled` behind
`ServerFeatures.quoteReportCancelledStatus` (≥ 5.13.44; hosted always)
(`lib/domain/reports/report_filter_options.dart`).

**Provenance** — 2026-09-22, alongside the quote-cancellation client work,
verified against `v5-develop` HEAD.

`Quote::STATUS_CANCELLED = 6` shipped, and `app/Filters/QuoteFilters.php:108`
gained a matching `client_status` branch — so the **list** filters correctly.
The **report** path is a *different method* and did not:
`BaseExport::addQuoteStatusFilter` (`app/Export/CSV/BaseExport.php:1158`) still
handles only `sent / draft / approved / expired / upcoming / converted`. Its
invoice twin `addInvoiceStatusFilter` (`:1302`) **does** have a `cancelled`
arm, which is what makes the asymmetry easy to miss.

Requested, mirroring that arm:
```php
if (in_array('cancelled', $status_parameters)) {
    $quote_filters[] = Quote::STATUS_CANCELLED;
}
```

**Acceptance check.** `POST /api/v1/reports/quotes` with `status: 'cancelled'`
returns only cancelled quotes. Today it returns **every** quote: the method's
body is a single `$query->where(function ($q) { … })`, an unmatched value fires
no branch, and Laravel's `addNestedWhereQuery` drops an empty group
(`if (count($query->wheres))`) — so the filter silently disappears rather than
matching nothing. That is the general rule worth recording here: **an unmatched
value in any `addXStatusFilter` helper means UNFILTERED, not empty.**

**Client status.** v2 deliberately omits `cancelled` from the quote report's
status options (`report_filter_options.dart`) until this ships — offering it
would return the whole table under a "Cancelled" heading, on both the Reports
screen and scheduled reports. The comment there points back at this section.

## Reports: two smaller defects found alongside — **O**

**`ClientExport` can never honour a caller-supplied `date_key`.**
`ClientExport.php:141` calls `$this->addDateRange($query, ' clients')` — with a
**leading space**. `BaseExport::addDateRange` gates the override on
`columnExists($table_name, $this->input['date_key'])`, i.e.
`Schema::hasColumn(' clients', …)`, which is always false. Every other export
passes a clean table name (`'invoices'`, `'client_contacts'`, `'expenses'`, …).
Harmless today only because `created_at` is the sole date the clients report
could sensibly use — but `date_key` is accepted, documented and silently
ignored there. One-character fix.

**Two reports' date ranges are inert.** `ProjectReport::getPdf()`
(`app/Services/Report/ProjectReport.php`) documents `date_range`, `start_date`
and `end_date` in its input contract and never calls `addDateRange`; it filters
only by `projects` and user permissions. `ARSummaryReport` does the same — it
even declares `public string $date_key = 'date'` — and its only date predicate
is the aging buckets' `whereBetween('due_date', …)`. Of the seven classes in
`app/Services/Report/`, those are the only two that never call `addDateRange`.
Both clients render a Date Range control for both reports, and it does nothing.
Either apply the range or drop the params from the documented contracts.

**Client status.** v2 names the filtered date column under the Date Range
control from a per-report table mirroring each export's `$date_key`, and
deliberately renders nothing for `project` or `aged_receivable_summary_report`
rather than naming a column the server ignores.

## App Links — `.well-known` documents + an `/app/{path}` bridge page — **merged, not yet live**

**UPDATE 2026-10-15.** Merged upstream as #12278 (`8fd1cb0508`, tagged v5.13.44;
routes in `routes/web.php`, config under `ninja.app_links.*`). Not deployed on
`invoicing.co` yet: both `/.well-known/assetlinks.json` and
`/.well-known/apple-app-site-association` returned 404 on 2026-10-15. See
`APP_LINKS.md` for the deploy order once they serve.

**Provenance** — 2026-09-14, invoiceninja/app#144, written against `v5-develop`
and verified with live probes of `invoicing.co`.

A record link shared out of the apps was `invoiceninja://app/invoices/<id>?company=<id>`,
and **no messenger linkifies a custom scheme** — WhatsApp, Element, Slack and mail
clients match `http(s)` — so it arrived as inert text the recipient had to copy by
hand. The link is now an ordinary https URL on the sender's own instance:

```
https://invoicing.co/app/invoices/rlNbW6Jayg?company=VolejRejNm
https://billing.example.com/app/invoices/rlNbW6Jayg?company=VolejRejNm
```

**Required change** (three routes, no database, no session — written in
`hillelcoren/invoiceninja-backend`):

```php
Route::get('.well-known/assetlinks.json', [AppLinksController::class, 'assetLinks']);
Route::get('.well-known/apple-app-site-association', [AppLinksController::class, 'appleAppSiteAssociation']);
Route::get('app/{path?}', [AppLinksController::class, 'bridge'])->where('path', '[A-Za-z0-9/_-]*');
```

Four things about it are load-bearing:

- **Both documents are served by a route, not as files in `public/`.** Verified
  live: `https://invoicing.co/.well-known/apple-developer-merchantid-domain-association`
  returns 200 (so `.well-known` does reach Laravel) — but as
  `application/octet-stream`, and Apple rejects a non-JSON association file.
- **The Apple document is scoped to `/app/*`**, never a wildcard: a wildcard would
  make the admin app swallow every client-portal and payment link on iOS.
- **Neither is throttled.** Google and Apple fetch them to verify the app and
  Android re-verifies on every app update; a 429 reads as a failed verification.
- **The bridge page is what keeps self-hosted installs in the feature.** Android
  and Apple both need the host as a build-time literal in the app, so only the
  hosted domain can ever be verified; everywhere else the browser loads
  `/app/{path}`, which offers the `invoiceninja://` launch and then continues to
  the web client. It also forwards `server=<origin>` on that scheme URL, because a
  custom-scheme link carries no origin and company hashids are per-instance — two
  self-hosted servers with default salts number their companies identically, so
  without it a link from one could open a *different* company's record on another.

**`/app` is now a contract spanning two repos and nothing can check both.** The
Dart constant (`kAppLinkPathPrefix`), the Android `pathPrefix`, the Apple
`components` entry and this route must agree; `test/lint/universal_links_test.dart`
sees the first three. The same applies to `AppLinkPath::routeMap()`, which
translates an app route to the web client's — they differ on four screens, and a
new entity needs a new entry or its links lose the `/edit` the web client needs.

**Acceptance.** `curl -s https://invoicing.co/.well-known/assetlinks.json` returns
JSON (not the SPA shell) carrying the Play **app signing** SHA-256 and the F-Droid
signing key's (`D1:7F:AC:8D:…:C1:7D`, in the default from [invoiceninja#13365](https://github.com/invoiceninja/invoiceninja/pull/13365) — a host that sets
`APP_LINKS_ANDROID_FINGERPRINTS` must append it);
`curl -sI …/apple-app-site-association` reports `application/json` with no
redirect; `adb shell pm get-app-links com.invoiceninja.admin` reports `verified`;
and `https://<any instance>/app/invoices/<id>?company=<id>` renders a page
offering the app and continuing to that instance's web client.

**Client status.** Shipped on the app side (the `/app/` claim, both `app_links`
shims, the share sheet). Until this deploys, a shared link is tappable but 404s in
a browser, and only the hosted host can open the app at all. The manual console
steps — the Apple capability and the Play fingerprints `assetlinks.json` needs —
are in `APP_LINKS.md`, which also records the F-Droid fingerprint. Nothing differs
on the F-Droid build: same manifest, same `autoVerify` filter.


## Entity revisions — backups are rendered HTML, not data, and cover five entity types — **O (client ships PDF-only history)**

[app#168](https://github.com/invoiceninja/app/issues/168) asks for WordPress-style revisions
on `invoice`, `quote` **and `client`**: keep the old values when a record is edited badly, and show
what changed, "comparable to how Git commits or WordPress revisions document modifications".

The Flutter client now ships the half that is possible — a History tab on the five billing documents
listing each saved version, opening it via
`GET /api/v1/activities/download_entity/{activity_id}`. The other half is blocked here, in three
separate ways.

### 1. There is no data snapshot to diff or restore

`ActivityRepository::createBackup()` renders the document to HTML via `PdfService` and stores the
**file**; `Backup::storeRemotely()` keeps only `filename` + `disk`. The two columns that sound like
data are both dead:

- `json_backup` (mediumText) is assigned `''` at creation and hardcoded to `''` again in
  `InvoiceHistoryTransformer`.
- `html_backup` was dropped from the table by
  `2022_11_06_215526_drop_html_backups_column_from_backups_table.php`, and the transformer still
  emits the key, marked `//deprecated`.

So a client can show a user *what the document looked like*, and nothing else. Field-level "what
changed" needs the server to persist the entity JSON it already has in hand at backup time.

**Ask:** populate `json_backup` with the transformed entity at `createBackup()` time (the model is
already `fresh()` there), and expose it on `InvoiceHistoryTransformer` behind an opt-in include so
existing payloads don't grow. A client can diff two snapshots itself; it cannot invent them.
- Accept: `GET /invoices/{id}?include=activities.history` returns a non-empty `json_backup` for a
  backup created after the change, and two consecutive versions differ only in the fields that were
  edited.

### 2. Only five entity types get a backup at all

`createBackup()` branches on `Invoice` / `Quote` / `Credit` / `RecurringInvoice` (stored against the
client) and `PurchaseOrder` (against the vendor). Everything else returns without writing a row —
**including `Client`**, which has no `history()` relation either. Verified live: a client activity's
`download_entity` returns 404 `{"message":"No backup exists for this activity"}`.

Note a probe trap: `GET /clients/{id}?include=activities.history` *does* return populated history
objects, because a client's activity feed contains its **invoices'** activities. That is not client
revision history and reads as a false positive.

**Ask:** the issue's client case needs a backup (or a snapshot table) for at least `Client`, and
ideally any entity with an edit screen. Without §1 this is not worth doing on its own — an HTML
render of a client record is not a useful artifact.

### 3. Two silent limits the client can only paper over

**The version list is capped at 50, with no pagination.** `Invoice::activities()` and its four
siblings are `->orderBy('id','DESC')->take(50)`, and no request parameter widens it. A long-lived
document silently loses its oldest versions. The client now prints a footer saying the list is
capped, which is honesty, not a fix.
- **Ask:** accept `rows` (or standard pagination) on the nested `activities` include, as
  `POST /activities/entity` already accepts `rows`.

**Free and trialing hosted accounts get no backups, and nothing on the wire says so.**
`createBackup()` returns early on `$account->isFreeHostedClient()` — `plan` free/null/empty **or**
`plan_expires` more than 12 hours past. For those accounts the tab can never fill, and no field in
any payload distinguishes "never edited" from "backups are switched off for you". The client infers
it from the plan slug, which duplicates a server rule it cannot see and will drift if the server's
predicate changes.
- **Ask:** expose the effective flag (e.g. `account.stores_backups`, or a `meta` entry on the
  history include) so a client can explain an empty list without re-deriving the plan logic.
  Note the client-side predicate must be slug-only: `isFreeHostedClient()` has **no trial branch**,
  so a trial-aware check reports access for exactly the user whose list is empty.

## A per-client summary endpoint — counts and past due in one call — **O (client derives both today)**

**Provenance** — 2026-10-06, the client record screen redesign (`docs/detail-screen-layout.md`),
read against `v5-develop`.

The client record screen shows two things the API has no direct answer for, and gets each the
long way round:

1. **How many records each related tab holds.** Eight requests per client opened —
   `GET /api/v1/{invoices,quotes,payments,recurring_invoices,credits,projects,tasks,expenses}?client_id=<id>&status=active&per_page=1`
   — each read only for `meta.pagination.total`. Every one runs the full list query, its
   transformer and its paginator to return a single integer.
2. **How much of the balance is past due.** There is no such figure on the client. The app fetches
   the client's Sent and Partial invoices (`client_status=unpaid`), and shows the late part only
   when that fetch was complete in one page **and** the balances sum to `client.balance`
   (`ClientService::calculateBalance` is the same sum). Otherwise it shows nothing. A client with
   fifty or more unpaid invoices therefore never gets the figure at all.

### Requested change

`GET /api/v1/clients/{client}/summary` (or an `?include=summary` on the client transformer —
whichever is cheaper to keep fast), returning for the authenticated user's visible records:

```json
{
  "counts": {
    "invoices": 12, "quotes": 3, "payments": 9, "recurring_invoices": 1,
    "credits": 1, "projects": 2, "tasks": 31, "expenses": 0
  },
  "past_due": { "amount": "1240.00", "count": 2 }
}
```

- `counts` — active (not archived, not deleted) records with this `client_id`, under the same
  permission scoping the list endpoints apply, so a count never exceeds what the list will show.
- `past_due` — over invoices with `status_id IN (2, 3)`, `is_deleted = 0`, `balance > 0` and a due
  date before today in the company's timezone: the predicate `InvoiceFilters::overdue` already
  uses. Note that filter ORs `due_date` with `partial_due_date`; the apps treat the partial due
  date as taking precedence when set. Either is fine as long as the figure and the `overdue` list
  filter agree with each other.
- **`amount` should be what is late, not the balance of late invoices.** When only the deposit's
  date has passed (`partial_due_date < today <= due_date`, `partial > 0`), the late amount is
  `min(partial, balance)` — a $10,000 invoice with a $1,000 deposit a week overdue is $1,000 past
  due. The app applies that rule today (`lateAmountOf`, `lib/domain/clients/client_past_due.dart`);
  `count` is still of invoices.

### Client status

Working without it: `ApiClient.getListTotal` + `RelatedTabCountsViewModel` for the counts,
`clientPastDue` for the figure. With the endpoint, both collapse to one request and the past-due
line stops being "proven or withheld".

## 401 and 403 are the wrong way round — a client cannot tell a dead session from a refused request — **O (clients sniff the message)**

**Verified 2026-10-19.** `Handler.php:231-232` maps `AuthorizationException` to
401 for JSON requests only (non-JSON gets Laravel's 403). Flipping it breaks
React's Peppol onboarding, which shows `peppol_not_paid_message` only on a 401
(`Onboarding.tsx:477`), and ~19 existing test assertions; the least disruptive
form adds `error_type` (`forbidden` on that path, `invalid_token` on
`TokenAuth`'s 403s) rather than changing a status Flutter v1 relies on.

**Provenance** — 2026-10-06, read against `v5-develop`; found chasing a sign-out on company switch
in the Flutter app.

- `TokenAuth` answers an unknown token, and a token whose user is gone, with **403**
  (`"Invalid token"`, `"User inactive"`).
- `Handler` renders every `AuthorizationException` — a policy or `authorize()` saying *this user may
  not do this to this record* — as **401** (`"This action is unauthorized."`).

HTTP has these the other way: 401 is "who are you", 403 is "I know who you are, and no". Both
first-party clients were built to the convention, so both sign the user out on 401 — which on this
server is the permission denial. In a multi-company client it fires for any request that names a
record in a company other than the token's, e.g. a screen still open from before a company switch.
React reloads on a company switch and so rarely sees it; the Flutter app did, and signed users out.

### Requested change

Either order fixes it; the first is the smaller change for existing clients.

1. Render `AuthorizationException` as **403**, leaving `TokenAuth` as it is, and add a stable
   `error_type` (`"forbidden"` vs `"invalid_token"`) so a client can tell the two 403s apart without
   reading English.
2. Or swap them outright: 401 for token failures, 403 for authorization.

### Client status

The Flutter app matches the one message exactly (`This action is unauthorized.` →
`PermissionDeniedException`, no sign-out) and asks `/ping` before any other 401 ends the session.
Since 2026-11-21 it also ends the session on a 403 whose message is exactly `Invalid token` /
`Invalid Token` (docs/sync.md § A dead token is a 403 and ends the session like a 401) — the
same English-message sniff an `error_type: "invalid_token"` would replace.

---

## A sign-in anywhere rotates the token every other client holds — **O (client signs out cleanly; the server should not kill a token in use)**

**Provenance** — 2026-11-21, read against `v5-develop`; found chasing Flutter 5.1.32 users stuck on
"Failed to load: Invalid token" and a Contact Us toast "Invalid Token".

- Since `273efd5ffb` (2026-06-01, v5.13.23) `LoginController::hydrateCompanyUser` (`:600`) calls
  `CompanyTokenRotator::rotateDueTokensForUser($user)` on **every** sign-in — `finalizeLogin`
  (password), the socialite and OAuth paths, and account creation. `/refresh` does not rotate.
- That replaces each of the user's `is_system` company tokens whose `created_at` is 30+ days old
  with `Str::random(64)`.
- The `is_system` token is one per (company, user), shared by **every client the user runs**: the
  v2 Flutter app on each device, the v1 app, React. So a sign-in on any one of them, once the token
  is 30 days old, kills the session on all the others. Their next request gets 403
  `{"message":"Invalid token"}` (`TokenAuth.php:46`) or, hosted, 403 `{"message":"Invalid Token"}`
  (`SetDb.php:32`) — with **no `error_type`**, and as a 403, which every first-party client was
  built to read as "refused", not "signed out" (§ 401 and 403 are the wrong way round).
- Effect before the client fix: the Flutter app stayed signed in with every request failing, and
  the user had to sign out by hand. v1 and React behave the same way on a 403.

### Requested change

1. **Don't rotate a token that is still in use** — rotate only one idle for N days
   (`company_tokens.updated_at` / a `last_used_at`), or rotate the *signing-in* client's token
   only. Or give each client its own token (`CreateCompanyToken` per device / user agent, the way
   API tokens already work), so rotating one never touches the others.
2. **Mark the 403**: `error_type: "invalid_token"` on `TokenAuth`'s and `SetDb` /
   `SetDbByCompanyKey`'s "Invalid token" answers, so a client can end the session on that signal
   instead of an English message (also asked in § 401 and 403 are the wrong way round).

### Client status

The Flutter app (2026-11-21) ends the session on the exact message, keeping local data and unsynced
changes, and tells the user on the sign-in screen; a rotation still signs every other client out.

### Plan: per-device tokens, after launch

- A grace period for the old token ([invoiceninja#13483](https://github.com/invoiceninja/invoiceninja/pull/13483), with React's [web#3487](https://github.com/invoiceninja/web/pull/3487)) was closed on 2026-11-22. David's reason: "This is very expensive, would require additional indexes and additional scans per request."
- He suggested either disabling rotation for a given platform, or **per-device tokens, so that a rotation on one device would not impact another**.
- **The plan after launch** is a server PR for per-device tokens:
  - each sign-in gets its own system token, so a rotation replaces only the signing-in device's token;
  - `/logout` still ends them all.
- Until then, a user with two apps signs in again about once a month. The data and unsynced changes stay.

---

## Activity notes — two entities are filed under an unrelated expense, one is dropped — **(1) and (2) SHIPPED 2026-10-19 ([invoiceninja#13365](https://github.com/invoiceninja/invoiceninja/pull/13365)); (3) O**

**Provenance** — 2026-10-07, read against `v5-develop` (`ActivityController::note`,
`StoreNoteRequest`, `ShowActivityRequest`); found putting the comments card on every record screen
in the Flutter app.

`POST /activities/notes` accepts fourteen `entity` values. Three of them do not do what the caller
expects:

- **`recurring_expenses`** — the note is saved with `recurring_expense_id = <id>` **and**
  `expense_id = <the same id>`. The two tables number independently, so the note appears in the
  activity feed of whichever *expense* happens to share that numeric id — a different record,
  possibly for a different vendor or client.
- **`purchase_orders`** — the same: `purchase_order_id = <id>` and `expense_id = <id>`. Every comment
  on a purchase order is also a comment on an unrelated expense.
- **`bank_transactions`** — passes validation, then falls through the controller's `switch` (there
  is no `BankTransaction` case, and `activities` has no `bank_transaction_id` column). Nothing is
  saved and the response is empty.

And one cannot be read back: `ShowActivityRequest` (`POST /activities/entity`) whitelists
`invoice, quote, credit, purchase_order, payment, client, vendor, expense, task, project,
subscription, recurring_invoice` — no `recurring_expense`. A note on one is written and then shown
nowhere, except on the wrong expense.

### Requested change

1. In `ActivityController::note`, drop the `expense_id` assignment from the `RecurringExpense` and
   `PurchaseOrder` cases.
2. Add `recurring_expense` to `ShowActivityRequest`'s `entity` list (the rule below it already
   resolves the table and model from the name).
3. Either remove `bank_transactions` from `StoreNoteRequest`'s list, or add the column and the case.

### Client status

The Flutter app posts notes for ten entities, purchase orders and recurring expenses among them, so
on a server without (1) it produces the stray rows described above. Ready for the PR (2026-10-18):
a recurring expense now mounts the same comments card and Comments / Activity tabs an expense has;
on a server without (2) the 422 on `entity` reads as "not available from this server" (no Retry)
and the card stays hidden, so it lights up with no client change. An expense's own feed drops a
note carrying a `purchase_order` / `recurring_expense` ref (`isMisfiledExpenseNote`), which covers
the rows (1) leaves behind unless the PR's optional cleanup runs. It offers no notes on a bank
transaction.

---

## Dashboard — six things the client now works around — **O**

**Provenance** — 2026-10-07, the dashboard redesign. Source-read of
`app/Services/Chart/ChartQueries.php`, `app/Utils/Traits/MakesDates.php`,
`app/Filters/InvoiceFilters.php` / `QuoteFilters.php` and
`app/Http/Requests/Email/SendEmailRequest.php` against `~/Code/invoiceninja`
(`v5-develop`), plus read-only probes of `demo.invoiceninja.com`. Each item
names what the Flutter client does instead, so it can be undone when the server
changes.

**1. `outstanding` in `totals_v2` is scoped to invoices *dated in the window*,
and no figure answers "what is owed today".** `getOutstandingQuery` filters
`invoices.date BETWEEN :start AND :end`. Under "This Month" the Outstanding
figure therefore left out everything still unpaid from before the 1st — an
overdue August invoice was in the past-due list and missing from the figure
beside it. *Client:* a second `totals_v2` call over an open window and reads
only its `outstanding` bucket (`DashboardApi.fetchOutstandingTotals`).

**2. `date_range: all_time` ends today, so it cannot be that window.** Measured
on the demo account (its seed invoices are post-dated): `all_time` came back
`end_date: 2026-10-07` with `outstanding` 334.00 / 1 invoice, while
`{date_range: custom, start_date: 2000-01-01, end_date: 2099-12-31}` returned
9,727.00 / 4 — the four the `upcoming` list holds. An invoice dated next week
and already sent is owed. *Client:* sends `custom` 1970-01-01 → 2099-12-31.
*Ask:* either an `outstanding_as_of_today` bucket that ignores the window, or
an `all_time` that has no upper bound.

**3. Preset windows are recomputed from the preset's name, and do not match
their labels.** `calculateStartAndEndDates` ignores the dates the client sends
unless `date_range` is `custom`; `last7` is `subDays(7)`..today — eight days —
and likewise for 30 / 90 / 365. The header named one window and the figures
summed another. *Client:* every preset except all-time is sent as `custom` with
its own dates (`_windowBody`).

**4. …but the calculated fields cannot follow, because the previous period of a
`custom` range is the range itself.** `calculatePreviousPeriodStartAndEndDates`
has no arm for `custom` and returns the current window, so a "previous period"
card would equal its "current" twin. *Client:* the dashboard-card requests keep
sending the preset name (`_periodBody`) — which means a metric card's window can
differ by a day from the figures above it, and its previous period is the
server's (the whole prior window), not the like-for-like span the figures use.
*Ask:* step a custom range back by its own length.

**5. `upcoming` is not ordered.** `InvoiceFilters::upcoming` and the
`QuoteFilters` equivalent call `orderBy` *inside* the nested `where` closure,
where Laravel discards it, so the list arrives newest-created first. The
dashboard's five "upcoming" rows were not the five due next. *Client:* sorts the
page it has soonest-first (`DashboardRepository._soonestFirst`) — which is only
right while the whole list fits one page of 50; past that the true next-due
invoice can be on page two. *Ask:* move the `orderBy` out of the closure.
(Related, and by design as far as the source shows: `upcoming` includes a sent
invoice with **no** due date. The client labels those "No due date set".)

**6. `include_drafts` reaches the totals and nothing else.** Already noted under
"Dashboard net (ex-tax) chart totals" above — `chart_summary_v2` is called
without the argument (**SHIPPED** 2026-10-19 ([invoiceninja#13365](https://github.com/invoiceninja/invoiceninja/pull/13365)); the client already sends it) — and
equally true of the list endpoints and the calculated fields. *Client:* the switch sits with the figures it changes rather
than as a page-wide filter.

**Not shipped because of the server: a "To invoice" tab.** The calculated fields
that would feed it (`logged_tasks`, `invoiced_tasks`, `pending_expenses`) are
raw sums across currencies with no client or project scoping, and "logged minus
invoiced" is not "unbilled" (a task can be logged and non-billable). Counts are
currency-safe but there is no count of *billable, uninvoiced* time. *Ask:* an
`uninvoiced_tasks` / `uninvoiced_expenses` pair returning a count and a
per-currency amount.

**Related, not a defect:** `SendEmailRequest` refuses a user holding
`disable_emails` before it looks at the record. Every Send Email action in the
client now gates on that token too (`AuthCompany.maySendEmails`); it used to
offer the action and fail on send.

## Visual designer — five renderer gaps the client works around — **O**

The block renderer (`app/Services/Pdf/JsonDesignService.php`,
`JsonToSectionsAdapter.php`), read at `fd321ae8e1` and probed against the demo
server on 2026-10-08 with `POST /api/v1/preview?html=true`. Probe table and the
client-side rules: `docs/invoice-designer.md`. Each of these also affects the
React builder.

1. **No `tasks-table` renderer.** `convertBlockToSection` has arms for
   `table` but not `tasks-table`, and `detectTableType` returns `'product'`
   on every path, so `getFilteredLineItems('product')` (types 1/4/5/6) is the
   only filter that ever runs. A task line (type 2) is printed by **no**
   block: an invoice of billed time renders an empty products table. Both
   builders offer a "Tasks" block; the Flutter one now hides it.
   *Ask:* a `tasks-table` arm calling the table converter with
   `$tableType = 'task'`.
2. **`isset($design['blocks'])` is true for `[]`.** `PdfService::isJsonDesign`
   and both `PreviewController` branches test key presence, so a Twig design
   whose JSON happens to carry an empty `blocks` list renders as an empty block
   design. The Flutter client sent that key with every design until
   2026-10-08; designs it saved before then still carry it.
   *Ask:* `!empty($design['blocks'])`.
3. **`$block['properties']` is read unguarded** by every converter, and
   `convertSpacerBlock` reads `$props['height']` the same way — a block
   without them is an HTTP 500 for the whole document rather than an empty
   cell. *Ask:* `$block['properties'] ?? []` and `$props['height'] ?? '0px'`.
4. **A block alone in its row gets no width.** The single-block branch of
   `generateBaseTemplate` emits only the `rowAlign` margin, on a full-width
   div where it does nothing, so `gridPosition.w` and `x` have no effect; a
   multi-block row honours `w`. A half-width block alone on its row therefore
   prints full width. *Ask:* emit `width: {w/12}%` there too.
5. **An unknown `pageSize` drops the orientation.** `cssSizeFor` returns null
   for a size outside its allow-list (the React builder offers `B5`, `B4`,
   `JIS-B5`, `JIS-B4`), and the fallback is `A4 portrait` whatever
   `pageLayout` says. *Ask:* keep the orientation on the fallback, or accept
   the sizes the builders offer.

Smaller, same pass: `documentSettings.secondaryFont` is written nowhere in the
output, and a `qrcode` block's `size` is ignored (the SVG is always 150px).

Also found on this pass, not a renderer gap: **an archived design never
reaches the refresh bundle.** `Company::designs()` is a plain `hasMany` on a
`SoftDeletes` model and the `company.designs` closures in
`BaseController::refreshResponse` add no `withTrashed()`, so a design archived
on one device stays an active row on every other (the bundle is upsert-only
and the row simply stops arriving) — it keeps showing in the design pickers
there. The client's Custom Designs → Show archived runs a full
`GET /designs` sweep, which heals it, but nothing prompts that. *Ask:*
`->withTrashed()` on the `company.designs` closures, so an archive travels
with the delta like any other change.

## Documents list — `GET /api/v1/documents` names no parent record, and a deleted document leaves no trace — **O (client fills "Linked to" locally)**

**2026-10-19:** the parent half shipped in invoiceninja#13365 (`documentable_type`,
`documentable_id`). Also open: `without_deleted_clients`, `without_deleted_vendors`,
`filter_deleted_clients=true` and `with_trashed=false` 500 on `/documents`
(`Document` has no `client`/`vendor` relation or `is_deleted` column). No client
sends them, and a silent no-op would be the wrong fix, so they stay out of PRs
until the filters can mean something.

**Provenance** — 2026-10-17, the Flutter v2 Documents list (beta feedback: admin-portal had it on
the menu and v2 did not; `docs/documents-list.md`), read against `v5-develop`. The demo returned
200 for every probe below, but holds zero documents, so nothing here is confirmed against data.

The list shows every uploaded file in the company. Four things make the client work around the
endpoint rather than use it:

1. **No parent link.** `DocumentTransformer::transform` (`app/Transformers/DocumentTransformer.php:33`)
   emits `id`, `user_id`, `project_id`, `vendor_id`, `name`, `type`, `size`, … but not
   `documentable_type` / `documentable_id`, though both are columns on `documents`. So a list of
   files cannot say what each is attached to — admin-portal's "Linked to" column only ever filled
   in for files it had also loaded through their record. The documents report doesn't help:
   `DocumentExport` gives `record_type` as a class basename and has `record_name` commented out
   (`app/Export/CSV/DocumentExport.php:135-144`), so no record id either.
2. **A delete leaves no tombstone.** `DocumentRepository::delete`
   (`app/Repositories/DocumentRepository.php:22-26`) calls `forceDelete()`, so an
   `updated_at >= <watermark>` delta can never report it. Every client caching the list keeps a
   deleted file until it re-downloads the whole list, and the first sign is a 400 on download.
3. **`status` / `is_deleted` / `without_deleted_clients` read what a Document doesn't have.**
   `QueryFilters::status` (`app/Filters/QueryFilters.php:237-262`) uses `is_deleted` for
   `archived` and `deleted`, `is_deleted()` (`:437`) filters on it directly, and
   `without_deleted_clients()` (`:491`) goes through a `client` relation — but the `documents`
   table has no `is_deleted` column and a Document no `client`. Each should fail the query on
   MySQL. (Archive and restore are already no-ops for a document — `DocumentRepository::archive` /
   `restore` are empty — so a document is only ever active.)
4. **`type=` ANDs its values.** `DocumentFilters::type` (`app/Filters/DocumentFilters.php:74`) adds
   one `where` per comma-separated value, so `type=pdf,image` matches nothing; every other list
   filter that takes a list ORs it.

### Requested change

- **Parent:** emit `documentable_type` as the snake-case entity name (`invoice`,
  `recurring_invoice`, `purchase_order`, `group_setting`, `company`, …) and `documentable_id` as the
  hashed id. Additive; the Flutter client already reads both when present (`DocumentApi`, which maps
  `group_setting` to a group). **SHIPPED** 2026-10-19 ([invoiceninja#13365](https://github.com/invoiceninja/invoiceninja/pull/13365)) (`fix/api-gaps-from-v2-apps`, 2026-10-18);
`document_repository_test` › a server that names the parent pins the wire keys.
- **Deletes:** either soft-delete documents (`is_deleted` + `deleted_at`, as every other entity),
  or expose the ids deleted since a timestamp so a delta can carry them.
- **Filters:** override `status`, `is_deleted` and `without_deleted_clients` in `DocumentFilters`
  (no-ops, or `status=active` only), so a generic client request cannot 500.
- **`type`:** OR the values (`whereIn` / a grouped `orWhere`), matching the other list filters.

### Client status

Working without all four (`docs/documents-list.md`): "Linked to" is filled from the records the app
has cached (the `/refresh` delta's records each carry their whole `documents` array, a record tab's
own changes, and a pass over the cached `documents` columns), and shows a dash otherwise; deleted
files are removed by a parent whose array no longer lists them, by a full Sync that walked the whole
list, or when a download 400s; the list never sends a lifecycle status or `excludeDeletedClients`;
and it offers no `type:` filter.

## Native passkeys — Android origin, `get_login_creds`, excludeCredentials — **PR ready (`feature/native-passkeys`)**

The apps' passkeys (docs/passkeys.md) need three small server changes, each a commit with its own tests, on `hillelcoren/invoiceninja-backend` branch `feature/native-passkeys` (worktree `~/Code/invoiceninja-backend-passkeys`):

1. **Accept the Android app's origin.** lbuchs/webauthn accepts `android:apk-key-hash:<hash>` only for hashes passed to `addAndroidKeyHashes()`, which nothing called, so every native Android ceremony died on `in_array(): … null given`. The hashes now derive from `APP_LINKS_ANDROID_FINGERPRINTS`, and both options responses list them as `android_origins` — the app refuses to start an Android ceremony unless they include its own (a rejected sign-in counts toward the login lockout).
2. **`get_login_creds` in `assetlinks.json`**, only on the host that is the passkey relying party. Hosted output is byte-identical (its RP is `app.invoicing.co`, which serves its own files).
3. **excludeCredentials at registration**, so iCloud Keychain / Google Password Manager stop silently replacing an account's passkey and leaving a dead row.

A self-hosted server still on `.env.example`'s `REACT_URL=http://localhost:3001` has RP ID `localhost`, which no app or browser elsewhere can use; the fix is to set `REACT_URL` to APP_URL. A server-side fallback was written and left out to keep the PR minimal (branch `backup/native-passkeys-v3`).

## Optional quote lines (`is_optional`) — the server's totals still count them — **O**

**STATUS 2026-11-25: (1), (2) and (3) shipped in v5.14.0** (`153b80c57a` "Optional quote items",
merged as `9101e3e5ac`). `InvoiceItem::$is_optional` defaults to `false` (so the app's
`serverModelsOptionalLines` signal fires); `InvoiceItemSum` / `InvoiceItemSumInclusive` zero an
optional line (`line_total`, `gross_line_total`, `tax_amount`, `net_cost` all `0`) and skip it in
the amount-discount and tax passes; `CleanLineItems::entityTotalAmount` and the PDF's task-quantity
total skip it too. Checked against the real code: `test/domain/billing/totals_parity_test.dart` runs
four optional cases (exclusive and inclusive, percent and amount discounts) through
`tool/totals_oracle.php` and the app agrees on every total. The portal's pick (`QuoteOptions::apply`)
rewrites `line_items` to the chosen lines (each `is_optional: false`) and keeps the offer in
`backup.option_selection`. One new problem came with it, logged as its own item below
(§ Optional quote lines: a confirmed selection locks the quote, and the app cannot see it).

**Provenance** — 2026-11-09, spec from the team: a new line item prop `is_optional` (bool, default
false) marks a quote line the client may choose to include when approving it in the portal. Nothing
on `origin/v5-develop`, any server branch or React models it yet.

**What the client does now.** The v2 app has an Optional toggle on quote lines and leaves an
optional line out of the quote's subtotal, taxes, discount base and total
(`BillingDocTotals.totalsInput`). It sends `is_optional: true` only on a line that has it (the
server keeps unknown line keys; `CleanLineItems` fills only the `InvoiceItem` defaults), and carries
the line's other unmodelled fields through an edit untouched.

**It offers the toggle only once the server models the field**, detected rather than versioned
(`QuoteRepository.serverModelsOptionalLines`): when (1) below ships, `cleanLineItem` writes
`is_optional: false` onto every line it saves, and a stored quote or invoice carrying that `false`
is the proof — the app itself never sends `false`, and today's server echoes only what it is sent.
So the toggle appears at the first document saved after the upgrade. **Keep the default `false`
in `InvoiceItem`** (not `null`, and not omitted when false): that is the signal. **And ship (1)
and (2) together:** the signal proves only the field, so a server with (1) and not (2) would get
the toggle while still counting optional lines in its own totals — the mismatch the gate exists to
prevent. Nothing the client can read proves (2) before an optional line exists.

**Needed server-side**, so the stored and printed totals agree with the app's:
1. `InvoiceItem::$is_optional` (+ its cast), so the flag survives `cleanLineItem` explicitly.
2. `InvoiceSum` / `InvoiceSumInclusive` skip an optional line in every total (subtotal, line and
   document taxes, the discount base), and the PDF marks it.
3. Approval and conversion: the portal's selection turns a chosen optional line into an ordinary
   one and drops the rest, before the quote is approved or converted.

Until (2) ships, a quote with an optional line shows one total in the app and another in its PDF
and list row.

## Optional quote lines: a confirmed selection locks the quote, and the app cannot see it — **O (found 2026-11-25, read against v5-develop `c77d7d4409`, v5.14.0)**

**What the server does.** Once a client confirms their optional picks in the portal,
`QuoteRepository::save` calls `QuoteOptions::assertEditable`: it `fill`s a clone with the request
data and refuses the save with a 422 (`quote_options_locked`, on the first field that differs) if any
`SCOPE_FIELDS` attribute or `backup` `!=` the stored one. `hasOptionSelection()` stays true after
approval (`state` → `accepted`, `confirmed_at` kept), so the lock never ends.

**What it did to the app (fixed client-side, 2026-11-25).** The comparison is of the *request*,
after `cleanItems` fills each absent `InvoiceItem` key with its default. The app left out the
server-computed line keys (`line_total`, `gross_line_total`, `tax_amount`, `net_cost`,
`is_amount_discount`), so they arrived as `0` / `false` against the stored values and **every** app
save of such a quote was refused, a `private_notes` edit included. React echoes those keys, and now
so does the app (`kServerComputedLineItemKeys`, carried in `LineItemApi.extra`). Checked by running
an app payload through the server's own `CleanLineItems` and the lock's comparison: an untouched
line now passes, an edited one is still refused (as it should be), and the old payload was refused.

**Still asked of the server:** expose the selection on the quote (e.g. `option_selection: {state,
confirmed_at, selected_options}`). `QuoteTransformer` does not serialise `backup`, so nothing tells
the app (or React) that a quote is locked; the first sign is a refused scope edit. With it the edit
screen could show the quote as locked and say why.

## Found during the 2026-11-17 redesign round — **O (unverified until the batch review)**

Collected while building Hillel's page redesigns (dashboard, clients, invoices, expenses, payments,
projects, tasks, activity, settings). Each entry is what an agent or reviewer reported from reading
`/Users/hillel/Code/invoiceninja` (`v5-develop`); none has been re-read by a second pass yet. The
batch review re-reads each one, confirms the line and the fix, and promotes it to **O** or drops it.
Already filed elsewhere in this file: the restored-quote activity (§ F3g) and net dashboard totals
(§ Dashboard net (ex-tax) chart totals).

### Due date before the document date is rejected on update but accepted on create

`Update{Invoice,Quote}Request` carry `due_date … after_or_equal:date`; the `Store*` requests, and
credits and purchase orders in both directions, have no date-order rule. So an invoice created with a
due date before its date saves, and the next edit of it 422s. **Fix:** the same rule on the Store
requests (and decide credits/POs). **Client:** the billing-doc editor validates date order inline for
invoices and quotes (`billingDocDateOrderErrors`), including `partial_due_date` strictly
`before:due_date`.

**2026-11-29 — not the one-line fix it looks like.** The Store requests also validate every row of the
CSV, Freshbooks, Invoice2Go, Zoho, Invoicely and Wave importers (`BaseImport` runs
`$this->request_name::runFormRequest`, ~624 / ~764), and a v4 export often has due < date (215 of 400
invoices in `tests/Feature/Import/invoice.csv`). The rule on Store would silently drop those rows, so
it needs David's call: the HTTP create only, or relax Update instead.

### Editing a bank transaction breaks its expense link

**O (found 2026-12-22, read against v5-develop `7891e63677`; not run).** `bank_transactions.expense_id`
holds hashed ids, comma-joined (`MatchBankTransactions::coalesceExpenses`), and
`BankTransactionTransformer` returns it as stored. But it is fillable, and
`UpdateBankTransactionRequest::prepareForValidation` runs `decodePrimaryKeys`, which decodes it. So a
PUT that sends the transaction back whole, as React's edit page does, stores a raw id: the link to
the expense opens nothing, and `BankTransactionRepository::unlink` (which decodes the column) no
longer finds the expense, whose `transaction_id` stays set, so it can't be linked again. A joined
list fails to decode; what is then stored was not established. A PUT from an older copy, with the
field blank, wipes the link; blank `vendor_id` and `ninja_category_id` go the same way, and a
rule-matched withdrawal left with no category then can't be converted. **Fix:** drop all three from
the request in `UpdateBankTransactionRequest` (rules, match and unlink own them; React's edit page
sets none of them). **Repair:** for a Converted transaction, rebuild `expense_id` wherever it differs
from the expenses (`withTrashed`) whose `transaction_id` is the transaction: a bare number, a blank, a
joined list that failed to decode, a number with a hash appended. For an Unmatched one, unlinked after
the break, clear `transaction_id` on the expenses still naming it. **Client:** the app stopped sending `expense_id`, `vendor_id` and
`ninja_category_id` on an edit in 5.1.49; every earlier version, and React, still sends them.

### Linking an expense to a bank transaction from the expense side is one-sided

`UpdateExpenseRequest` accepts `transaction_id` but nothing sets `bank_transactions.expense_id` or the
transaction's converted status; `StoreExpenseRequest` ignores the field. A link made from the expense
leaves the transaction unmatched. **Fix:** either link both sides in `ExpenseRepository` or reject the
field on expenses. **Client:** the expense editor shows Banking read-only (with a View link) and never
writes `transaction_id`/`bank_id`.

### Vendor contacts can't stop receiving email

`VendorContactRepository::save` sets `send_email = true` on every vendor contact, so a CC-only or
"don't email" vendor contact reverts on save. **Fix:** persist the sent value like
`ClientContactRepository`. **Client:** vendor contacts keep the two switches instead of the client
contacts' To / CC / None radio, which would not survive a save.

### Dashboard aging buckets ignore `partial_due_date`

`AnalyticsQueries::getAgingBucketTotals` (and the aggregate) bucket by `due_date` only, so an
invoice whose deposit is overdue but whose final due date is ahead counts as Current. Every other
overdue path coalesces `partial_due_date`. **Client:** the Outstanding card's past-due figure prefers
the needs-attention band's proven sum; the bar can disagree slightly with it.

### Dashboard aging buckets use the server's date, not the company's

The same queries compare against `CURDATE()`, the database server's day, not the company timezone,
so around midnight an invoice can sit a bucket early or late. **Fix:** pass the company's local date.

### `InvoiceFilters::overdue` and the app disagree on deposits

`InvoiceFilters::overdue` (`app/Filters/InvoiceFilters.php` ~200, the `orWhere('partial_due_date',
'<', $now)` ~211) treats an invoice as overdue when its due date **or** its partial due date has
passed. The app (and the Past Due pill) take the partial due date first when one is set, so the
server returns a few extra rows (passed due date, deposit still ahead). **Decide** which is right;
today the client marks the Overdue tab's mapping `widened: true` and drops the extras on the device.

### A number pattern with an unbraced `counter` repeats the same number forever

`GeneratesCounter` (~770, ~810, ~854) tests `stripos($pattern, 'counter')` to decide whether to
append `{$counter}`, but `applyNumberPattern` (~588–607) only replaces the braced tokens. So
`INV-$counter`, or any literal containing the word "counter", suppresses the append, every
document gets the same literal number, and `checkEntityNumber` (~284) loops on the collision. Line
~770 has a `strlen > 1` guard that ~810 and ~854 lack. **Fix:** test for the braced token.
**Client:** the generated-number preview mirrors `GeneratesCounter`, so it shows the repeat.

### `enable_client_portal` is documented as switching off the whole portal

`app/Http/Controllers/OpenAPI/CompanySettingsSchema.php` (~128) says it toggles the entire portal;
`ClientPortalEnabled` only guards the list routes (`routes/client.php` ~56–108), so invitation links,
the document view and uploads still work with it off. **Fix:** the schema text (docs only).
**Client:** the portal settings stay visible (disabled where useful) when it is off, never hidden.

### Not a bug: `email_receipt` is read only when a payment is created

`PaymentRepository::applyPayment` reads `email_receipt` only for a new payment (~338,
`! $is_existing_payment`) — verified 2026-11-17. A re-save with it set emails nothing; the old
client's "Send Email" on a saved payment toasted success and sent nothing. **Client fix:** Send
Email now queues `POST /payments/bulk {action: 'email'}` (as React does). Recorded so nobody
"fixes" the server for it.

### Product bulk `set_tax_id` has no edit check — **O (found in the v5.1.31 review; send privately)**

`ProductController::bulk` (around line 479 on v5-develop) applies `set_tax_id` to every id in the request without the `$user->can('edit', $product)` check the other bulk actions use, so a user who may only view products can change their tax category. The app only offers the action with `edit_product`, so this is server-side only. Report it to David privately (permissions), with the one-line guard as the fix.

### Product bulk `set_tax_id`'s `tax_id` rule is malformed — **O (found 2026-11-21)**

`BulkProductRequest` (~38) has `'tax_id' => 'nullable|required_if:action,set_tax_id,in:1,2,3,4,5,6,7,8,9'`: the `in:` list is run together with `required_if`'s arguments (no `|`), so it is read as more values of `action`, and no `in:` check ever runs — any `tax_id` is accepted. Fixed as written (`|in:1,…,9`), it would 422 a bulk set to `10` (`PRODUCT_INTRA_COMMUNITY`, which `BaseRule::tax` and the e-invoice standards already use, and which the app now offers). **Fix:** `required_if:action,set_tax_id|in:1,2,3,4,5,6,7,8,9,10`. **Client:** nothing to do; the bulk Set Tax Category offers 1–10.

## Run Template — a job the caller may start but not read back, a failure that looks like progress, and a first-record-only permission check — **O (found fixing [app#197](https://github.com/invoiceninja/app/issues/197), verified 2026-11-18 against v5-develop)**

Run Template is `POST /api/v1/<entities>/bulk {action: template, ids, template_id, send_email}`,
which dispatches `App\Services\Template\TemplateAction` and answers `{message: <uuid>}`; the PDF
is then polled from `POST /api/v1/templates/preview/<uuid>` (`TemplatePreviewController`: 409
"Still working....." until `templates/<uuid>.pdf` exists, then streamed once and deleted). The
client contract and why it is no longer an outbox mutation: `docs/running-a-template.md`.

### 1. The PDF is guarded by the *reports* gate, the job only by `can('view')`

`TemplatePreviewController::__invoke` takes a `ReportPreviewRequest`, whose `checkAuthority()`
admits only `isAdmin() || hasPermission('view_reports')` and refuses `isFreeHostedClient()`. The
bulk `template` branch only asks `can('view')`. So a staff user without View Reports — or anyone on
a free hosted plan — can start the job, and the server renders the PDF, writes it to storage and
then refuses to hand it over: a 403 for a file nobody will ever read. **Fix:** a
`TemplatePreviewRequest` that authorizes the user who started the job (cache `hash → user_id` at
dispatch, as reports could too), or at most `can('view')` on the records. **Client:** reads the
same gate up front (`runTemplatePdfBlock`); without it Send Email is locked on and the dialog says
why, and a 403 that gets through is shown once, with no Retry.

### 2. A failed job looks exactly like a running one

`TemplateAction` has `$tries = 1` and no `failed()`; when it throws — a deleted template, an id list
that resolves to no rows (`$first_entity->client` on null), a Twig error in the design — no file is
written, and `templates/preview/<uuid>` answers 409 "Still working" forever. The client can only
time out (it gives up after two minutes and says the template is taking too long). **Fix:** in
`failed()`, put the error under the hash (e.g. `Cache::put($hash, ['error' => …])`) and have the
preview route return it as a 422, as the report preview could.

### 3. Every controller but `InvoiceController` authorizes the first record only — **send privately**

`Quote`, `Credit`, `PurchaseOrder`, `Client`, `Payment`, `Task`, `Project` and `Expense`
controllers all guard the branch with `$user->can('view', $<entities>->first())`, then dispatch
every requested id (`QuoteController` passes the raw request `$ids`). A user who may view one record
can render — or email to themselves — others they may not. `InvoiceController` filters the
collection with `can('view')` per record first, and is the pattern to copy. **Client:** no change;
it only ever sends records the user can see.

### 4. Smaller

- `TemplateAction` loads the design with `Design::withTrashed()->find(…)` — no `company_id` scope
  and no `is_template` check, so a deleted template still renders, and an id from another company
  is not refused. **Fix:** scope to the company (and to templates), skip trashed.
- `send_email: true` mails the PDF to the user who ran it (`sendEmail()` addresses
  `$user->email`), never to a client, and the subject/body reuse "Please see attached file to check
  your report." — worth a template-specific string. Not a bug; recorded because "Send Email" on a
  billing document reads as "send to the client".
- Recurring invoices still have no `template` action (§ Recurring-invoice `template` bulk action
  unsupported, above); the client no longer offers it anywhere.

## Global search: the fallback ignores the query, and an ES hit is a translated string — **O (client works around both)**

Found 2026-11-20 from beta feedback ("typing *Pro* lists every client"), confirmed against
`app/Http/Controllers/SearchController.php` on `v5-develop` and a probe of the demo.

1. **Without Elasticsearch, `search` is never read.** `__invoke` falls back to `clientMap` /
   `invoiceMap` / `projectMap` when `scout.driver` isn't `elastic` (or ES throws), and none of the
   three takes the query: the answer is up to 1000 clients (`take(1000)`) with every contact, 3000
   invoices and 3000 projects, ordered by `updated_at` / `id`. The demo returns 26 clients, 116
   contacts, 26 invoices and 25 projects for any query. Every self-hosted server without ES pays
   that payload on every keystroke a client sends. **Ask:** apply `search` to the three maps (a
   `LIKE` on name / number / contact name + email, as the list filters already do), and cap each
   group at a page.
2. **An ES hit's `name` is a display label, not data.** `toSearchableArray` builds it as
   `ctrans('texts.invoice') . " " . $number . " | " . $client . " | " . $amount . " | " . $date`
   (and `Client | <name> | <vat>`, `Project <n> | <name> | <client>`, a task's
   `| [ <project> ] | <client> ]` with stray brackets), translated into the company locale. A
   client has to split it on ` | ` to show a number, a client and an amount. **Ask:** return the
   structured fields beside it — `number`, `client_name`, `amount`, `date`, `status_id`.
3. **The score is thrown away.** The 100 hits come back grouped in a fixed key order (clients
   first), so a client can't tell the best hit from the 100th. **Ask:** return `_score` per hit
   (or the groups in score order), and say when the answer hit `size => 100`.

**Client-side (shipped):** `SearchResponse.serverFiltered` tells the two answers apart by the
`quotes` key (only the ES branch emits it). The palette fetches the fallback once per open and
filters it on the device, parses both shapes and ranks every hit itself
(`lib/ui/features/shell/widgets/search_palette_results.dart`, docs/search-palette.md). If the
server starts filtering the fallback, nothing breaks: the device filter is a no-op over an
already-matching set, and the palette caches the answer only when it holds a record that matches
none of the query (`answerIgnoresQuery`) — a filtered fallback is simply asked again per query.

## The vendor payment email — a raw `:payment _date` in ~30 locales, and a doubled vendor name — **O (found 2026-11-21, against v5-develop ceaaca51ea)**

Both live in `app/Jobs/Expense/VendorExpenseNotify.php`, the job behind an expense's "Notify vendor when paid". They turned up while we prepared the payment-type change (branch `feat/vendor-notification-payment-type`), which touches neither.

**1. About 30 locales print the placeholder, not the date.** Their `vendor_notification_body` reads `:payment _date`, with a space Transifex put in. Laravel only replaces `:payment_date`, so the vendor sees the raw token.
- German, for example: "Zahlung für $100.00 vom :payment _date verarbeitet."
- zh_TW: "已處理$100.00的付款，日期為:payment _date。"
- Fix: correct the string in Transifex for each affected locale and re-import. No code change.
- `grep -l ':payment _date' lang/*/texts.php` lists them.

**2. A bare-key `strtr` over the subject doubles parts of a vendor's name.** `$mo->variables` carries bare keys (`vendor`, `amount` and so on), and they are `strtr`'d over the subject as well as the `:`-prefixed placeholders. So a word in the vendor's name that matches a key is replaced a second time: a vendor named "the vendor co" becomes "the the vendor co co".
- Fix: prefix the keys with `:` (or `$`), as the body's placeholders are, so only real placeholders match.

**Also seen, lower priority:**
- `email_template_body` and `email_template_subject` are swapped in that job.
- Company custom translations are loaded before `App::setLocale(vendor locale)`, so a vendor in another language may get the company's override in the wrong language.

**3. A receipt split into several expenses emails the vendor once per expense (request, found 2026-12-22 against 7891e63677).** `ExpenseRepository::save` dispatches the job for every expense saved with a new `payment_date` while `notify_vendor_when_paid` is on. The app's Split into expenses creates one paid expense per part of a receipt, so the vendor gets one email per part, each with only that part's amount, for a single payment.
- **Ask, for a later release:** a way to create the parts together and send one email with their total. For example a `split_id` the parts share, with the job collecting them, or a flag on create that skips the email for all but one part and an amount for that one to state.

**Client status:** the split dialog says before Create that the vendor will be emailed once for each expense (`docs/splitting-an-expense.md`). Nothing else on the client side; the app only sets the company's "Notify vendor when paid".

## Future features asked for in the old app's store reviews — **O (after launch; found 2026-11-22 reviewing 418 v1 reviews across the App Store, Play and Microsoft)**

Not bugs: features real users asked for, each needing the server first. Collected for after launch.

**1. Product categories.** A user can't group products, for example "Parts" and "Labour". One Play review (1★) gave up over it: "it doesn't give option of creating product categories which is a must have". The server has no product category: `products` has `tax_id`, which is the tax category, but nothing for grouping. A start would be a per-company category list, bundled like `expense_categories`, plus `products.category_id`, a filter, and a CSV import column. The clients would then add a picker, a list column and a filter.

**2. Import column mapping that fills itself in.**
- Two reviews complained. "Importing and mapping is wildly inaccurate, tedious and frustrating" (Play 3★). "When I import invoices the import fields don't autopopulate" (Microsoft 4★).
- The app already applies the `hints` that `POST /api/v1/preimport` returns (`ImportController::setImportHints`). So what's left is how well the server matches.
- **Worth doing:**
  - Collect the headers that real exports use: QuickBooks, FreshBooks, Wave, Zoho and Excel templates.
  - Add them as synonyms.
  - Treat a tie between equal scores as a hint to the field the entity's own prefix names, not as no hint at all.

**Client status:** nothing to do until the server has them.

## Free plan data — a null `plan_expires` reads as expired, and old accounts may have no client cap — **O (found 2026-11-23 reviewing the client-limit feature, read against v5-develop)**

**1. A paid account with no `plan_expires` is sent as `plan: ''`.** `Account::getPlan()` checks `Carbon::parse($this->plan_expires)->lt(now())`. `Carbon::parse(null)` is "now", which is already earlier than the `now()` it is compared with. So a `pro` or `enterprise` account whose `plan_expires` is null comes back from `AccountTransformer` (`'plan' => $account->getPlan()`) as an expired plan.
- `isFreeHostedClient()` reads the raw `plan` and treats the account as paid, so the server lets it add clients.
- Every client, this app and React included, reads the transformed `plan` and shows such an account as Free, with the client cap.
- **Fix:** treat a null `plan_expires` as no expiry in `getPlan()`, or backfill expiry dates. That is safe for free accounts too: their raw plan is `free` (or empty), so they still read as Free.

**2. `accounts.hosted_client_count` is nullable and only `CreateAccount` sets it.** An older free account may have it null or 0.
- `CanStoreClientsRule` (`count < hosted_client_count`) then refuses **every** client create. The staging account `large@example.com` (plan `''`, count 0, 4,523 clients) is refused this way.
- **Fix:** backfill `hosted_client_count = config('ninja.quotas.free.clients')` where it is null or 0, or have the rule fall back to the quota.

**Client status:** the app shows no cap and blocks nothing when `hosted_client_count` is 0, and passes the server's own refusal message through, with Upgrade. It can't tell case 1 apart from a real free account.

## Signup attribution — the OAuth create drops `utm_*`, `rc`, `platform` and `token_name` — **O (server ask to Dave; found 2026-11-30 for the Jan 1 tracking plan, read against v5-develop 7891e636)**

**The ask:** a Google, Microsoft or Apple sign-up should store the same attribution an email sign-up stores, so the tracking plan's Registration completed and First payment events can read it.

**What happens today:**
- An email sign-up (`/api/v1/signup`) stores everything. `AccountController::store` passes `$request->all()` (query and body) to `CreateAccount`, which fills `utm_source`…`utm_content` and `platform` (`Account::$fillable`) and sets `referral_code` from `rc`.
- An OAuth sign-up (`/api/v1/oauth_login`) stores none of it. Each `LoginController` `$new_account` array (Apple `:531`, Microsoft `:666`, Google `:789`) holds only `first_name`, `last_name`, `password`, `email`, `oauth_user_id` and `oauth_provider_id`, and `CreateAccount` fills the account from that array alone.
  - So `utm_*`, `rc`, the `platform` column and `token_name` are dropped, from React and from both Flutter apps.
  - The `AccountPlatform` metric still gets `platform`, because `CreateAccount.php:143` reads the global `request()`.
- Apple creates an account on a plain sign-in too (`loginOrCreateFromSocialite` has no `create` check); Google and Microsoft create only with `create=true`.

**Fix:**
1. Add `platform`, `rc`, `utm_*`, `signup_channel` and `token_name` from the request to all three `$new_account` arrays, Apple's login-creates path included.
2. When the request has no `platform`, fall back to the `X-CLIENT-PLATFORM` header, then `X-React` → `react`, else `www`. That is the chain `QueryLogging.php:80-84` already uses, and it covers OAuth sign-ups from every app version, legacy included (legacy sends `iOS`, `Android`, `Web`; compare case-insensitively).
3. Store `signup_channel` (Ben's column, `string|max:32`, any value: `web`, `app_store`, `testflight`, `mac_app_store`, `google_play`, `android_foss`, `microsoft_store`, `snap`, `flatpak`, `appimage`, `unknown`).

**Until it ships,** a native OAuth sign-up has a null `platform`. A null platform must never count as web when the server decides which accounts reach the ad platforms.

**Client status:** done. The app already sends every field on the OAuth create and on every Apple sign-in: the `utm_*` and `rc` in the query, as React does, and `platform` and `signup_channel` in the body. It is stored as soon as the server passes them through (`docs/signup-attribution.md`).

## Date of service in Invoice Details — the two variables can't be listed there — **O (found 2026-12-02 for invoiceninja/app#224, read against v5-develop)**

German and EU VAT law wants the date of service (or the service period) printed on every invoice. The app now puts the field on the Details card for every company (`docs/date-of-service.md`), and `HtmlEngine` already renders it: `$actual_delivery_date` (from `e_invoice.Invoice.Delivery.0.ActualDeliveryDate`) and `$invoice_period` (from `e_invoice.Invoice.InvoicePeriod.0`).

But neither can go in Settings → Invoice Design → Invoice Details, the list a user picks the PDF's details rows from. `PdfBuilder::genericDetailsBuilder` takes `explode('.', $variable)[1]` for every entry. A dotless variable has no index 1, which is a PHP warning, and Laravel's handler turns it into an exception. So today the dates reach the PDF only through a hand-edited custom design.

**Required change:** add `$invoice.actual_delivery_date` and `$invoice.invoice_period` (and the `$credit.` pair) as aliases in `HtmlEngine`, with their `_label`s, so they can be listed like `$invoice.po_number`. Alternatively, guard the `explode` for dotless variables. Once either exists, the app's Invoice Details picker (and React's) can offer them.

## Enable Banking — asks for the open PR, before it merges — **O (found 2026-12-03 building the app side; read against the PR head `aa618287a2` and v5-develop 696a27dffd, not probed)**

[invoiceninja#11988](https://github.com/invoiceninja/invoiceninja/pull/11988) adds Enable Banking beside Yodlee and GoCardless. The app supports it already (`docs/bank-feed-providers.md`); these are cheapest to fix before the PR merges. Nothing here has been posted on the PR.

1. **A Refresh spends the bank's daily allowance.** `BankIntegrationController::refreshAccounts` calls `refreshAccountsEnableBanking($user)` before the `throttle_polling:{account_key}` check, and it makes a `/details` and a `/balances` call per account each time. PSD2 lets a third party read an account without the customer present about four times a day, so a few Refresh taps can leave the scheduled sync with nothing. **Ask:** move the call below the throttle check, as the transaction dispatch is.
2. **A non-React client is returned to the server root.** `ConnectEnableBankingBankIntegrationRequest` (and Nordigen's) set the redirect to `react_url/#/settings/bank_accounts` only with `X-REACT`, else `config('ninja.app_url')`. A phone user finishes in a browser tab on the server root, and a self-hosted web user gets a second copy of the app. **Ask:** for a token minted with `platform=flutter_native|flutter_web` (already allowed by `OneTimeTokenRequest`), render the handler's own success page ("Return to application.") instead of redirecting.
3. **Reconnect can't preselect the bank.** The connect request reads `aspsp_name` / `aspsp_country` only from its own cache, and `provider_name` is "<bank> <CC>" with a fallback of `EnableBanking`, so a client can only guess the pair, and a wrong guess is a hard `aspsp-invalid` page. **Ask:** store the ASPSP name and country on the integration and reuse them on a reconnect (the way Nordigen's `institution_id` works).
4. **Consent expiry is invisible until it happens.** The session's `valid_until` isn't stored or exposed, so no client can warn before the 90 to 180 days run out. **Ask:** expose it on the bank integration.
5. **Nordigen (existing):** `TransactionTransformer` joins the description lines with a single-quoted `'\n'`, which is a literal backslash and `n`, not a newline. Enable Banking's transformer uses a real `"\n"`.

**Client status:** done and inert until a server sends `enablebanking_enabled: true`. The app mints `{context: 'enablebanking'}`, opens `/enablebanking/connect/{hash}`, offers Enable Banking on self-hosted only (React parity), never calls `refresh_accounts` after a connect, and confirms the result itself on return by re-reading `/bank_integrations`.

## AI assistant — server asks beyond the open PR — **O (2026-12-04; the PR is [invoiceninja#13549](https://github.com/invoiceninja/invoiceninja/pull/13549))**

The app's assistant (`docs/ai-assistant.md`) runs its tool calls itself, through MCP with the user's token, and reaches Anthropic through the PR's relay. Hosted needs, before the beta:

1. **`MCP_ENABLED=true`** on invoicing.co (MCP answers 404 otherwise; the app hides the assistant, reason `mcp_off`).
2. **`https://admin.invoicing.co` in `MCP_ALLOWED_ORIGINS`**, or the web app's MCP calls are refused (reason `web_origin`).
3. **`ANTHROPIC_API_KEY`** in the hosted env, and a runtime that holds a 10–60 s streamed reply (`X-Accel-Buffering: no`, `fastcgi_read_timeout` / `proxy_read_timeout` ≥ 200 s).

Phase 4 (not asked yet):

- **Self-hosted:** the same three env vars on the customer's server (`ANTHROPIC_API_KEY`, `MCP_ENABLED`, `MCP_ALLOWED_ORIGINS`), and a default `MCP_ALLOWED_ORIGINS` that includes `APP_URL`, so a self-hosted web app works without editing it.
- **`_meta.read_only_operations`** on MCP's tool list, so a client can tell reads from writes without hard-coding the operations.

**Client status:** done and inert until `/refresh` reports `assistant.available`.

## Quotes — what converting and sending one leaves behind — **O (found 2026-12-06 building the AI assistant's quote changes, read against v5-develop; 1 and 2 not reproduced)**

1. **Two requests at once convert a quote twice.** `QuoteController::bulk` loads the quotes, then checks `isConvertable()` on those copies and converts, with no lock: a double tap, or a user and the portal's `auto_convert_quote`, can each pass the check and leave two invoices, the quote naming only the last. **Ask:** lock and re-read the row in `ConvertQuote::run` (`lockForUpdate`), and check `invoice_id` there.
2. **Deleting the invoice doesn't release an archived quote.** `MarkInvoiceDeleted::triggeredActions` finds the quote through `Invoice::quote()`, a `hasOne` that leaves out soft-deleted rows, so where `auto_archive_quote` archived it the quote stays Converted, naming a deleted invoice, and can't be converted again. **Ask:** `->withTrashed()`. A released quote also always goes back to Sent, even if it was approved.
3. **A draft can go out already expired.** `BulkActionQuoteRequest` refuses to send a quote past its valid-until, but a blank one passes and `Quote\MarkSent` then dates it from the quote's own date plus the `valid_until` setting, so an old draft is emailed as a quote its client can't accept. **Ask:** count from the day it is sent, or check after dating it.
4. **A spent email quota blocks every bulk change to quotes** (and to invoices). `QuoteController::bulk` tests `emailQuotaExceeded()` without asking whether the action emails, so on hosted even archiving or converting is refused.

5. **A client can open and pay the draft a quote became.** `portal/ninja2020/quotes/show.blade.php` shows any converted quote as Approved with a View Invoice button, `ShowInvoiceRequest` checks the client but no status, and `Invoice::isPayable()` takes a draft, so an invoice the user is still preparing can be read and paid. A quote never sent shows up too: converting it moves it off Draft, the only status `Livewire/QuotesTable` hides. **Ask:** hide the button, and refuse `invoice.show`, while the invoice is a draft.

**Client status:** the assistant works around 2 (its undo says to restore the quote first) and 3 (it flags the row), warns of 5 on its card, re-reads before it converts, and never retries.

## Payments: receipts and rates — **O (found 2026-12-06 building the AI assistant's payment changes; 1 and 2 are pinned by tests on the assistant branch, 3 and 4 read against it)**

1. **A receipt is emailed whatever became of the payment.** `PaymentController::bulk` with `email` (or `email_receipt`) sends one for any payment the user may edit, loaded `withTrashed()`: deleted, failed, cancelled, pending or refunded in full. **Ask:** skip those.
2. **Creating a payment emails the client by default.** With no `email_receipt`, `PaymentRepository::applyPayment` follows `client_manual_payment_notification`, which is `true` in `CompanySettings`: an integration that only records money emails people. **Ask:** none, unless it is meant to be opt-in; every client should send the key.
3. **"Send to all contacts" can email a deleted or locked contact.** `EmailPayment::emailAllContacts` takes the first invoice's invitations, whose `contact` is loaded with trashed ones, and checks `send_email` but neither `deleted_at` nor `is_locked`; which invoice is first has no stated order. **Ask:** the checks `SendEmail` makes, and an order. The other path, to the client's one main contact, doesn't check `is_locked` either, so someone who unsubscribed in the portal is still emailed receipts.
4. **A payment's exchange rate is always today's.** `processExchangeRates` passes `$payment->date`, still the factory's today (the request isn't filled in yet), and `CurrencyApi::exchangeRate` ignores the date anyway, so a payment entered for last month is converted at this month's rate.
5. **A receipt over the hosted email quota is dropped silently.** `InvoiceController::bulk` and `QuoteController::bulk` refuse once `emailQuotaExceeded()`; `PaymentController::bulk` and `store` don't, and `NinjaMailerJob::preFlightChecksFail` then drops it: the user is told it was sent. **Ask:** the same refusal for `email` / `email_receipt`.
6. **Question: does deleting a payment reverse its France e-reporting?** `PaymentRepository` records each application (`FrancePaymentApplicationRecorder::recordMovement`), and the matching reversal in `DeletePaymentV2` is commented out.

**Client status:** the assistant leaves the payments of 1 out, always sends `email_receipt`, shows no recipients it can't tell, and lists and flags the locked contacts of 3.

## Expenses: filters and ids — **O (found 2026-12-06 building the AI assistant's expenses; 1 is pinned by a test on the assistant branch, 2 read against it)**

1. **`client_status=paid` lists nearly every expense.** `ExpenseFilters` ORs `payment_date` not null with `transaction_reference != ''` *and* `transaction_reference` not null, and `ExpenseFactory` saves `''`, so any expense made through the API counts as paid (`unpaid` is right). **Ask:** drop the `orWhereNotNull('transaction_reference')`.
2. **`vendor_id` is saved unchecked.** `StoreExpenseRequest` checks `client_id`, `category_id` and `project_id` against the company, but fills any `vendor_id`, another company's included. **Ask:** `exists:vendors,id,company_id,…`.

**Client status:** the assistant doesn't offer `paid`, and reads the vendor with the user's own token before it sends its id. The app's own Paid filter still sends `paid`.

## A vendor created without a country is in Afghanistan — **O (found 2026-12-07 reviewing the AI assistant; reproduced on its branch)**

`VendorFactory` sets `country_id = 4`, so `VendorRepository::save`'s fallback to the company's country only runs for one that sends the key blank. An API client that leaves it out gets Afghanistan. **Ask:** drop that line from the factory, as `ClientFactory` has `null`.

**Client status:** the app's form always sends the key, and the assistant sends the company's country.

## Tasks, projects and archives — **O (found 2026-12-06 building the AI assistant's changes to them; 1, 2 and 4 are pinned by tests on the assistant branch, the rest read against it)**

1. **A task's first start leaves `is_running` off.** `TaskRepository::start` takes a task with no time yet through its first branch, which saves the running entry and never sets the flag (the second branch, which does, is then skipped). So `client_status=is_running` misses it, and so does `activity_dates`, until the task is next saved. React's Start (`PUT …?start=true`) goes through it too. **Ask:** `$task->is_running = true;` in that branch.
2. **`projects/bulk` with `invoice` saves nothing.** It answers 200 with an invoice that has no id (`ProjectRepository::invoice` builds it and nobody saves it). React opens it in its form; an integration or an AI client reads a success. **Ask:** a description that says so, or a save.
3. **Deleting an invoice leaves its archived tasks and expenses billed.** `MarkInvoiceDeleted::cleanup` clears `invoice_id` through `tasks()` and `expenses()`, which leave out soft-deleted rows, while the same class and `linkEntities` bill them `withTrashed()`. They can never be billed again. **Ask:** `->withTrashed()`.
4. **`tasks/bulk` start ignores the rules a save is held to.** It appends a running entry after one booked ahead, or rounded up past now, and from then on every save of that task is refused as an overlap (`Request::checkTimeLog`). **Ask:** the same check, or skip the task.
5. **`tasks/bulk` stop fails on a task whose `time_log` is empty or null**: `end(null)` is a TypeError (a 500), and it stops the rest of the batch. `Task::isRunning()` has the same.
6. **The portal links a billed task to its draft.** `livewire/tasks-table.blade.php` shows the link when the invoice is `!= DRAFT || != CANCELLED || !is_deleted`, which is always true, so a client whose portal lists tasks can open a draft (and pay it, `Invoice::isPayable`), or be sent to a deleted invoice. **Ask:** `&&`.
7. **Restoring a client sends what piled up.** `RecurringInvoicesCron` takes every active recurring invoice whose `next_send_date` has passed, with no lower bound, so one held back for months by its client's archive goes out within the hour, once a run until it has caught up. **Question:** intended?

**Client status:** the assistant finds running tasks by their time log, builds a project's invoice itself, bills no archived work, starts no task of 4, stops only what runs, and flags 6 and 7 on their cards.

## A recurring invoice with a gateway fee before its other lines is saved at 0 — **O (found 2026-12-07 building the AI assistant's recurring invoices; reproduced on its branch)**

`CleanLineItems::cleanFeeItems` unsets the lines of types 3 and 4 and keeps the others' keys, so with a fee anywhere but last the list has gaps and is no longer a list: `POST /recurring_invoices` then answers with an `amount` of 0. **Ask:** `array_values($items)`.

**Client status:** the assistant leaves those lines out itself.

## Cash-flow forecast and client payment analytics — wrong or missing figures — **O (found 2026-12-06 for the AI assistant's outlook; read against v5-develop, not probed)**

All in `app/Services/Chart/`. The app works around 2 and 3, and the dashboard leaves out 5; it can't around 1 or 4.

1. **One finished schedule drops every one after it.** In `CashFlowForecastService::projectRecurringInvoices` (and `projectRecurringExpenses`), a schedule whose cycles run out before the window, or with a frequency not in the table, hits `break 2` inside the `while`, which leaves the `foreach` too. Every later recurring invoice is then missing from the forecast, and which ones depends on the row order. **Fix:** `continue 2`.
2. **Late money lands on the server's date, not the company's.** `projectOutstandingInvoices` uses `Carbon::now()` (UTC on hosted) for anything past its expected date. A client whose "today" is already tomorrow asks from a `start_date` past it, and all of the overdue money is left out. **Fix:** `companyToday()`, as `getOpenQuotesForForecasting` does.
3. **Weekly and monthly grids can lose the last bucket.** `buildBucketGrid` steps from `start_date`, so Dec 6 to Mar 5 by month makes no March bucket, and what falls on Mar 1 to 5 is dropped. **Fix:** step from the start of the first week or month.
4. **`client_payment_analytics` lists every client that ever paid, unpaged.** Past about 2,300 clients it outgrows MCP's `max_response_bytes` (1 MB), and the assistant's `late_payers` can't answer. **Ask:** optional `client_id` and `limit`.
5. **Expenses are converted the wrong way.** `normalizeToCompanyCurrency` divides by `exchange_rate`, which is right for an invoice. An expense's rate runs the other way: `ChartQueries` and `ProfitLoss` multiply by it. ¥100,000 at 0.0067 is forecast as about $14.9M, not $670. **Fix:** multiply in `projectRecurringExpenses` and `projectOneOffExpenses`.

Two figures worth knowing about, neither a bug: `weighted_*` multiplies what a client owes by `min(paid invoices / 30, 1)`, so a new client's invoices count for almost nothing; and "late" goes by the *first* payment, so an invoice paid in part on time and the rest late is on time.

**Client status:** done. The app asks by the day from yesterday, reads `amount` and never `weighted_*`, and never shows the risk score.

## Saving a task again can zero its shortest time entries — **O (found 2026-12-07 building task merging; read against v5-develop, not probed)**

`TaskRepository::roundTimeLog` runs on every entry of every save. With `task_round_to_nearest` set and `task_round_up` off, `if ($interval <= $this->task_round_to_nearest) return $start_time;` also catches an interval *equal* to the increment. So under 15-minute rounding down, 20 minutes is stored as 15, and the next save of that task, for any reason, stores it as 0. **Fix:** `<` in place of `<=`.

**Client status:** task merging reads the kept task back and empties nothing when its time is not what was sent. An ordinary edit has no such guard.

## Gmail can't auto-forward to the expense mailbox — **O (found 2026-12-14 for the mailbox recipe; release 3 candidate, ask Hillel before any PR)**

Gmail turns on forwarding to a new address only after that address confirms with a code Gmail mails to it. `InboundMailEngine` drops mail with no attachment, so the confirmation is never seen and Gmail users can't forward receipts to the mailbox automatically. **Ask:** keep mail from `forwarding-noreply@google.com` (or any mail with no attachment, for a short time after the mailbox is set up) and show it somewhere the user can read the code, such as the system log or a notice on Expense Settings.

**Client status:** the recipe's Gmail tab says it can't be set up yet and offers forwarding by hand (`docs/expense-mailbox.md`).

## Footer variables are not expanded in HTML designs — **O (found 2026-12-17 from user feedback; read against v5-develop and probed with a `live_preview` on the demo, which saves nothing)**

A `$variable` typed in an invoice's **Footer** prints as raw text (`$invoice.number`, `$number`), while the same token in Terms or Public Notes is filled in.

- `PdfBuilder.php:2318-2319` runs one `strtr` pass over the document. The footer arrives as the *value* of `$entity_footer` (`HtmlEngine.php:825`, e.g. `clean.html:420`), and `strtr` does not rescan text it has just put in, so a token inside the footer is never reached.
- Terms and notes are put in the DOM before that pass (`PdfBuilder.php:1531`, `1535`), which is why they work. Only JSON designs run a second pass (`PdfBuilder.php:2336`).
- Demo probe: notes and terms printed the number (`0025`); the footer printed `$invoice.number … $number` unchanged, for an HTML footer and a plain-text one.

**Ask:** run the footer through the same substitution when `$entity_footer` is built, or a second pass for HTML designs. No app change: the editor sends the token intact.

## Found writing the user guide — **O (found 2026-12-14 checking the guide's pages against the code; read against v5-develop `a6b7cea2d4` and invoiceninja/dockerfiles `debian` `dc540b8`, not probed)**

1. **`/update` runs migrations for anyone when `UPDATE_SECRET` is empty.** `SetupController::update` compares `request()->input('secret') != config('ninja.update_secret')`, and the config falls back to `''`, so `GET /update?secret=` passes and runs `migrate --force`, `db:seed --force` and `cache:clear` for a guest (throttled to 10 a minute). `.env.example` ships `UPDATE_SECRET=secret`, which anyone can guess. **Ask:** refuse when the secret is empty, compare with `hash_equals`, and ship no default value.
2. **The health check's Clear Cache does nothing.** Both apps call `GET /api/v1/ping?clear_cache=true` (React `AboutModal.tsx`, the new app's `system_api.dart`), but `PingController::index` never reads the flag and nothing else does. **Ask:** clear the cache when it's set (as `/update` does), or say so and the apps drop the button.
3. **A reminder's late fee is added while that reminder is off.** In `ReminderJob::sendReminderForInvoice`, `setLateFee` runs (line 151) before the `enable_reminderN` / paid-hosted check (159–162), so on a reminder's date the fee is added even when that reminder's email is switched off, or on a free hosted plan that sends none. **Question:** intended? If not, **ask:** add the fee only when the reminder is enabled.
4. **Reminders turned on later never reach invoices already sent.** An invoice's `next_send_date` is set when it's sent. `UpdateReminders` reschedules every sent invoice, but only `POST /invoices/update_reminders` dispatches it, and neither React nor the new app calls that endpoint; a company save reschedules only with `sync_send_time` (the send time). **Ask:** dispatch `UpdateReminders` when a reminder setting changes in a company, group or client save, so every client gets it.
5. **Vendors can't be purged.** `PurgeVendorRequest` exists, but there is no `vendors/{vendor}/purge` route (only clients, users and companies have one). **Ask:** the route, or drop the request class. (FEATURES.md already says no app purges a vendor.)
6. **Docker (invoiceninja/dockerfiles, `debian`): the README's first-run steps fail.** It says an unset `IN_USER_EMAIL` / `IN_PASSWORD` falls back to `admin@example.com` / `changeme!`, but `debian/scripts/init.sh` stops with "Initialization failed - Set IN_USER_EMAIL and IN_PASSWORD in .env". Its sample `APP_URL` uses port 8003, the sample `debian/.env` 8012, and `docker-compose.yml` publishes 80. **Ask:** make the README match `init.sh` and use one port.

**Client status:** the guide warns about 3 and 4 and documents the working way for 6. The new app should call `POST /invoices/update_reminders` after a reminder setting changes until 4 is fixed on the server.

## Plan gates and settings found planning the user guide — **O (found 2026-12-15 by the guide's plan research, read against v5-develop `a6b7cea2d4`, Web `54c54e6a1`, new app `3e76225eb`; not probed)**

Full detail: `~/.claude/plans/user-guide/research/plans/` (`matrix.yaml`, `questions-for-dave.md`). The guide documents the stricter gate until Dave decides.

1. **Free-plan settings are dropped on save with no error.** `UpdateCompanyRequest` / `StoreClientRequest` / `UpdateClientRequest` keep only `CompanySettings::$free_plan_casts` on Free (about 180 of 277 settings are dropped: reminders, late fees, email templates, number patterns, design styling, portal options, signatures, e-invoice types). The save answers 200, so a client shows the change until it reloads. **Ask:** answer with which keys were dropped (or 403 them), so the apps can say "needs Pro".
2. **PEPPOL: the server allows any paid plan, the apps say Enterprise.** `StoreEntityRequest.php:36`, `RetrySendRequest.php:32` check `isPaid()`; Web, the new app and `peppol_plan_warning` say Enterprise. **Ask:** one tier, enforced on the server.
3. **E-invoice files (ZUGFeRD, XRechnung, Facturae):** `e_invoice_type` is a paid-only setting (Pro) on the server; the new app gates the whole E-Invoicing screen as Enterprise. **Ask:** pick one.
4. **Portal subdomain (Pro) and own domain (Enterprise) are gated only in the apps:** `UpdateCompanyRequest.php:76-81` has no plan check. **Ask:** enforce on the server.
5. **CSV reports run on Free:** `GenericReportRequest.php` (invoices, clients, AR, tax…) has no plan check while ReportPreview, ProfitLoss, ProjectReport and ProductSales refuse Free; Web disables them all. **Ask:** gate it, or allow it in Web.
6. **App-only gates:** custom fields, the four free designs and calendar connection are blocked only in the apps; the server saves them on Free. **Ask:** server gates, or confirm they're free.
7. **Bulk email isn't gated** though `pro_plan_feature_15` lists it as Pro. **Ask:** gate it or drop it from the Pro list.
8. **Schedules on Free are saved and never run** (`CompanyTaskRunner.php:65`; no check in `StoreSchedulerRequest`). **Ask:** refuse the save on Free.
9. **Portal uploads on Pro are dropped with no error.** Documents are always Enterprise (Hillel, 2026-12-15), but `client_portal_enable_uploads` and `vendor_portal_enable_uploads` are ordinary paid settings, so Pro can turn them on. The portal then shows the upload box, `StoreUploadRequest::authorize` checks only the setting, and `SavesDocuments::saveDocuments` returns without saving because the account lacks `FEATURE_DOCUMENTS`: the client sees success and the file is gone. Same for `embed_documents`, `document_email_attachment` and `invoice_expense_documents`, which do nothing without documents. **Ask:** refuse the upload (403 or a validation error) without the documents feature, and gate those settings as Enterprise.
10. **Self-hosted tax data:** `ClientController.php:395` (`updateTaxData`) uses `isPaid()`, so a manual tax-data update needs a white-label license on self-hosted while automatic lookups don't. **Question:** intended?
11. **QuickBooks Automatic Taxes:** the new app's switch is overwritten by the server on every sync (found in the app-support research; `~/.claude/plans/user-guide/research/app-support/app-gaps.md`). **Ask:** keep the user's value.

**Client status:** the guide marks each feature with the stricter tier until these are settled; the apps already block 2-6 on their side.

## Error messages found writing the user guide — **O (found 2026-12-15 by the guide's error-reference research, read against v5-develop `a6b7cea2d4`; not probed)**

Full detail and sources: `~/.claude/plans/user-guide/research/errors/` (`errors.yaml`, `summary.md`). The guide's error pages (`/docs/errors/`) describe today's behaviour; each fix here changes a page.

1. **Setup and the health check accept PHP 8.1; the release needs 8.2, and v5-develop 8.3.** `SystemHealth.php:41` has `$php_version = 8.1`; `composer.json` requires `^8.2` on v5-stable and v5.14.1, `^8.3` on v5-develop. A server below the requirement passes setup, then every page fails with "Composer detected issues in your platform" (23,188 forum views). **Ask:** read the minimum from composer.json (or keep it in step with each release).
2. **"The crons need to be enabled" never comes back.** `is_scheduler_running` is only ever set to true (`Kernel.php:154`), so once cron has run the warning stays off even after cron stops. **Ask:** a last-run timestamp, warn when it's older than a few minutes.
3. **The SMTP test hides the reason.** Every failure answers "Could not connect to SMTP server" (`SmtpController.php:74-91`); the real error goes only to the log, which invoicing.co users can't read. **Ask:** return the transport's message (sign-in refused, can't connect, certificate).
4. **Self-hosted SMTP failures are silent.** A `TransportException` only writes the system log (`NinjaMailerJob.php:224-229`): no "Unable to deliver" email and the invoice still reads Sent. **Ask:** treat it like a bounce (notify, mark the invitation).
5. **Failed permission checks answer 401, not 403** (`Handler.php:231-232`), and Web signs out on 401, so a teammate missing a permission can be signed out instead of told. **Ask:** 403 for authorization failures. Needs a repro.
6. **Self-hosted Peppol says "Enterprise plan required for PEPPOL"**; on a self-hosted server the requirement is the white-label license (`Account::isPaid()`). **Ask:** say "needs a white-label license" when self-hosted.
7. **Approve says "expired" for any status but Draft or Sent** (`QuoteController.php:786-789`, `texts.quote_unapprovable`), including Approved and Converted quotes. **Ask:** a message per status.
8. **Client wording shown to the user:** "The quote has expired, please contact the merchant." appears when you email or convert your own expired quote. **Ask:** a user-facing message.
9. **"Attachment size is too large." is a catch-all** for any PHP `ErrorException` while sending (`NinjaMailerJob.php:247-257`). **Ask:** keep it for the size case, log and report the rest as they are.
10. **Login throttling answers 401 (app) and 200 (portal API)**; both should be 429 so clients can say "wait and try again".
11. **Possibly:** the locked-invoice 422 sends `errors.number` as a string, not a list (`InvoiceController.php:437`), so a client that reads `errors.number[0]` shows "T". Needs checking.
12. **Small:** "Minimum required payment is :amount" prints an unformatted number; the quota email says it resets at 23:00 UTC but the job runs at 23:30; every gateway failure is logged as `TYPE_PAYTRACE` (`BaseDriver.php:555`); the APP_URL trailing-slash check reads `env('APP_URL')`, which is null once config is cached, so it never fires.

**Client status:** the error pages quote each message as it is today and say what it really means. Web-side issues (every 403 shown as "not authorized", sign-out on 401 and 429, hidden e-invoice refusals) are in `~/.claude/plans/user-guide/research/app-support/app-gaps.md`.

## Found in the user guide's final plan review — **O (2026-12-15, read against tag v5.14.1)**

1. **Self-hosted servers migrate and clear caches every night.** `app/Jobs/Util/SchedulerCheck.php:48` runs at 01:10 and checks `config('ninja.app_version') != base_path('VERSION.txt')`, a version number against a file path, so it is always true: every night it runs `migrate --force`, `clear-compiled`, `route:clear` and `config:clear`. Probably meant to compare with the file's contents (`trim(file_get_contents(base_path('VERSION.txt')))`). Effect: pending migrations run unattended at night after a code update, before the admin has run them; a config cache is dropped nightly. The guide doesn't document it until this is settled (questions-for-dave.md #15).
2. **The white-label licence only renews with LICENSE_KEY in .env.** `VersionCheck` calls `WhiteLabelRenewalService` daily with `config('ninja.license_key')`; applying the licence in the app (`LicenseController`) doesn't store the key anywhere the renewal reads. Without LICENSE_KEY in .env, white-label is removed when the year ends and the Invoice Ninja logos come back with no warning. Fix: store the applied key on the account and renew from it, or warn in the app that LICENSE_KEY is needed. The guide's white-label section tells self-hosters to put LICENSE_KEY in .env meanwhile.

## Found writing the full user guide — **O (2026-12-17, 218 bugs, read against tag v5.14.1)**

Read against invoiceninja tag `v5.14.1` (refs are `path:line` there); each checked against `origin/v5-develop` (2026-12-17) and ~/Code/admin/BACKEND.md. Found by the user guide's writers and fact-checkers (reports.json, 2026-12-17), merged and re-verified in the code. Not probed on a running server.

**Counts:** 355 reports. **Kept: 218 bugs.** **Dropped as duplicate: 96** (60 merged into a kept bug, 36 already in ~/Code/admin/BACKEND.md). **Dropped as wrong or fixed: 41** (7 not supported by the code, 21 fixed on the current branch, 13 not a bug).

Each bug: what happens to a user, the code reference, a fix idea. "(not run)" means read in the code but only partly confirmed. Areas are ordered by their worst bug; bugs within an area most harmful first.

### Import, export and restore

1. **A failed company restore leaves the company empty and tells nobody.** handle() purges clients, products, expenses and more, then imports. Any exception after the purge (for example import_users refusing a user 'already attached to a different account') is only nlog'd: the data is gone and no failure email is sent. Code: `app/Jobs/Company/CompanyImport.php:385 (handle) ; app/Jobs/Company/CompanyImport.php:407 (catch) ; app/Jobs/Company/CompanyImport.php:744 (purgeCompanyData)`. Fix: Run the checks that can fail before purging (or wrap in a transaction), and email CompanyImportFailure from the catch. Same on v5-develop. _(from: import-export)_

2. **A product CSV import blanks every field the file doesn't map on products it updates.** ProductTransformer returns '' or 0 for unmapped columns and the repository saves them all, so updating prices with a two-column file wipes notes, cost, stock and taxes. Code: `app/Import/Transformer/Csv/ProductTransformer.php:27 (transform) ; app/Import/Providers/BaseImport.php:555 (ingestProducts)`. Fix: Only include keys whose column is mapped when updating an existing product. _(from: import-export)_

3. **A data restore duplicates payment gateways (and tax rates and designs).** purgeCompanyData doesn't remove company_gateways, tax_rates or designs, and the import always creates new rows, so each restore adds another copy beside the existing ones. Code: `app/Jobs/Company/CompanyImport.php:744 (purgeCompanyData) ; app/Jobs/Company/CompanyImport.php:1081 (import_company_gateways)`. Fix: Purge those tables too, or match existing rows before creating. _(from: import-export)_

4. **Vendor CSV import never detects duplicates.** The transformer tests isset($data->name) on an array, which is always false, so importing the same file again adds every vendor again. Code: `app/Import/Transformer/Csv/VendorTransformer.php:30`. Fix: Use $data['vendor.name']. _(from: import-export)_

5. **An empty cell in a mapped date column becomes today.** isset() is true for '', and parseDate('') falls to Carbon::parse(''), which is now. An empty due date makes the invoice due today; an empty expense payment date marks the expense paid today. Code: `app/Import/Transformer/BaseTransformer.php:82 (parseDate) ; app/Import/Transformer/Csv/InvoiceTransformer.php:91 ; app/Import/Transformer/Csv/ExpenseTransformer.php:66`. Fix: Test with !empty() (or use parseDateOrNull) for optional dates. _(from: import-export)_

6. **Invoice CSV rows with an empty invoice number are merged into one invoice.** groupInvoices groups by the number, so all rows with a blank number become one invoice with all their lines. The 'No invoice number' error is commented out. Code: `app/Import/Providers/BaseImport.php:271 (groupInvoices)`. Fix: Restore the error for an empty number, or group each blank row on its own. _(from: import-export)_

7. **The CSV separator is misread when the header has a period or comma, such as 'Invoice No.'.** detectDelimiter cuts the text to the first line, then calls strstr(..., "\n") on it, which returns false, so the first of , . ; | found in the header wins. A semicolon file with 'Invoice No.' is split on periods. Code: `app/Http/Controllers/ImportController.php:527 (detectDelimiter) ; app/Import/Providers/BaseImport.php:170 (detectDelimiter)`. Fix: Count each delimiter in the first line and pick the highest count. _(from: import-export)_

8. **Recurring invoice CSV values are case-sensitive and 'opt_in' isn't accepted.** 'Weekly' becomes monthly, 'opt_in'/'opt_out' (the API's own values) become off, and an empty remaining_cycles cell becomes 0, all without a message. Code: `app/Import/Transformer/BaseTransformer.php:165 (getFrequency) ; app/Import/Transformer/BaseTransformer.php:219 (getRemainingCycles) ; app/Import/Transformer/BaseTransformer.php:229 (getAutoBillFlag)`. Fix: strtolower/trim the values (the code is there, commented out), accept opt_in/opt_out, and treat '' as endless (-1). _(from: import-export)_

9. **The QuickBooks backup .zip import probably corrupts the zip.** (not run) ImportController::import runs readFileWithProperEncoding on every uploaded file. Zip bytes aren't valid UTF-8, so they are converted from Windows-1252 before caching, and QBBackup then opens a damaged archive. Code: `app/Http/Controllers/ImportController.php:462 (import) ; app/Import/Providers/QBBackup.php:31`. Fix: Skip the encoding step for the zip (store the raw bytes). _(from: import-export)_

10. **A CSV import duplicates archived clients and products.** hasClient, getClient and hasProduct use the SoftDeletes default scope, so an archived client or product isn't found and a new one is created. Code: `app/Import/Transformer/BaseTransformer.php:331 (hasClient) ; app/Import/Transformer/BaseTransformer.php:249 (getClient) ; app/Import/Transformer/BaseTransformer.php:388 (hasProduct)`. Fix: Add withTrashed() (keeping is_deleted = false) to those lookups. _(from: import-export)_

11. **An import whose upload expired from the cache still emails 'Import completed'.** preimport caches the file for 20 minutes. If the mapping is submitted later, getCsvData returns null, counts are 0, and finalizeImport still sends the success email with no error. Code: `app/Http/Controllers/ImportController.php:88 (preimport) ; app/Import/Providers/BaseImport.php:123 (getCsvData) ; app/Import/Providers/BaseImport.php:1126 (finalizeImport)`. Fix: Fail the import (or the mapping request) with 'the upload expired, upload again' when the cache is empty. _(from: import-export)_

### Taxes

12. **Calculate Taxes in Norway or Iceland (and Liechtenstein) fails with class not found.** InvoiceItemSum lists NO, IS and LI as tax jurisdictions and builds App\DataMapper\Tax\NO\Rule, which doesn't exist, so saving an invoice errors; Web offers the switch there. Code: `app/Helpers/Invoice/InvoiceItemSum.php:109 ; app/Helpers/Invoice/InvoiceItemSum.php:227 (shouldCalculateTax)`. Fix: Remove NO, IS and LI from $tax_jurisdictions until rules exist (or add the rule classes). _(from: taxes)_

13. **Australian rule: overseas clients get 10% GST when their region is off, and Override Tax drops the line's rate.** AU calculateRates never looks at the client's country, and BaseRule::tax falls back to domestic taxByType for a region that's off, so US, EU and UK clients pay GST; AU override() returns without copying the line's rates, so the line gets whatever the rule last held. Code: `app/DataMapper/Tax/AU/Rule.php:214 (override) ; app/DataMapper/Tax/AU/Rule.php:224 (calculateRates) ; app/DataMapper/Tax/BaseRule.php:403`. Fix: Call parent::override($item) in AU, and treat a foreign client with region off as zero rated. _(from: taxes)_

14. **UK rule: Reduced Tax charges 0% and Isle of Man clients are charged 0%.** GB calculateRates never sets reduced_tax_rate (5% in TaxModel) and handles only client_subregion 'GB', while resolveRegions gives 'IM' for the Isle of Man, which falls to 'tax exempt'. Code: `app/DataMapper/Tax/GB/Rule.php:262 (calculateRates) ; app/DataMapper/Tax/GB/Rule.php:109 (taxReduced)`. Fix: Read reduced_tax_rate from the subregion, and treat IM like GB. _(from: taxes)_

15. **UK companies with inclusive prices never get taxes calculated.** InvoiceItemSumInclusive's $tax_jurisdictions has no GB, so Calculate Taxes silently does nothing for them. Code: `app/Helpers/Invoice/InvoiceItemSumInclusive.php:68`. Fix: Add GB (and keep the two lists in sync). _(from: taxes)_

16. **EU rule: a client whose country isn't ticked gets the VAT rate on the line but no VAT in the total.** (not run) setEntity blanks tax_name1 for a region that's off, the rule still sets the rate, and only named taxes reach the tax map, so the line shows e.g. 19% while the invoice total has no VAT. Code: `app/DataMapper/Tax/BaseRule.php:160 (setEntity) ; app/DataMapper/Tax/DE/Rule.php:56 (init) ; app/Helpers/Invoice/InvoiceItemSum.php:356 ; app/Helpers/Invoice/InvoiceSum.php:417`. Fix: Zero the rates too when the region is off (or don't calculate at all). _(from: taxes)_

17. **EU companies: seller_subregion defaults to 'CA', so domestic B2B clients get reverse charge.** (not run) A new company's TaxModel has seller_subregion 'CA' and nothing sets it from the company country, so a client in the company's own country with a valid VAT number is taxed at 0% until the user sets it. Code: `app/DataMapper/Tax/TaxModel.php:18 ; app/Jobs/Company/CreateCompany.php:74 ; app/DataMapper/Tax/DE/Rule.php:250`. Fix: Default seller_subregion to the company's country (and fill it on country change). _(from: taxes)_

18. **Credits for US clients get no calculated sales tax.** (not run) configTaxData stores tax_data only on invoices and quotes, so a credit's rule gets new Response(null) and a 0 rate. Code: `app/DataMapper/Tax/BaseRule.php:236 (configTaxData)`. Fix: Store tax_data on credits too (and recurring invoices already use the client's). _(from: taxes)_

19. **Turning on a client's Tax Exempt removes tax from PDFs of invoices already sent or paid.** (not run) calc() zeroes taxes for an exempt client whatever the status, and the PDF is built from calc(), so old invoices print without tax and with a smaller total than the stored amount. Code: `app/Helpers/Invoice/InvoiceItemSum.php:338 ; app/Helpers/Invoice/InvoiceSum.php:134 ; app/Utils/HtmlEngine.php:90`. Fix: Skip the exempt override when isTaxImmutable() (or the invoice is locked/sent). _(from: taxes)_

20. **A Greek company's VAT prints as 'IVA'.** GR/Rule.php's default tax_name1 is 'IVA' (copied from Spain) and init uses it for domestic sales; TaxModel uses the Greek name. Code: `app/DataMapper/Tax/GR/Rule.php:43`. Fix: Set tax_name1 to 'ΦΠΑ' (or the TaxModel name). _(from: taxes)_

21. **$tax_info adds the German small-business sentence (§ 19 UStG) for any company.** taxLabel appends small_company_info whenever regions->EU->has_sales_above_threshold is false, which is the default, with no check of country or setting. Code: `app/Utils/HtmlEngine.php:1060 (taxLabel)`. Fix: Only add it for a German company that opted in as a small business. _(from: taxes)_

### Payment links and subscriptions

22. **A recurring pre-payment in the portal is charged one more time than the client chose.** (not run) The form says 'The number of times this payment will be made', but the first payment isn't counted: the recurring invoice gets remaining_cycles = N and then sends N more times. Code: `app/Services/Payment/UpdateInvoicePayment.php:141 ; app/Models/RecurringInvoice.php:611 ; resources/views/portal/ninja2020/pre_payments/index.blade.php:72`. Fix: Store remaining_cycles - 1 when it isn't -1. _(from: client-portal)_

23. **A new payment link made without touching Remaining Cycles creates recurring invoices that never bill.** (not run) SubscriptionFactory doesn't set remaining_cycles, the transformer turns null into 0, and Web posts that 0 back. The recurring invoice then gets 0 and RecurringService::start returns early, so it stays Draft. Code: `app/Factory/SubscriptionFactory.php:24 (no remaining_cycles) ; app/Transformers/SubscriptionTransformer.php:76 ; app/Services/Subscription/SubscriptionService.php:1070 ; app/Services/Recurring/RecurringService.php:57`. Fix: Set remaining_cycles = -1 in SubscriptionFactory. _(from: payment-links)_

24. **Seats bought on the purchase page are billed once: the recurring invoice has quantity 1.** Only the first invoice uses the chosen quantity; convertInvoiceToRecurring and plan changes build lines with a new SubscriptionRepository whose quantity is 1. Code: `app/Livewire/BillingPortalPurchase.php:480 ; app/Services/Subscription/SubscriptionService.php:1063 ; app/Services/Subscription/SubscriptionService.php:909`. Fix: Pass the quantity through to convertInvoiceToRecurring and keep it on plan changes. _(from: payment-links)_

25. **Proration of a discounted invoice multiplies by the discount, not by what is left after it.** With 10% off, the unused share is credited at 10% of its cost instead of 90%. Code: `app/Services/Subscription/SubscriptionService.php:552 (calculateDiscountRatio) ; app/Services/Subscription/SubscriptionService.php:529`. Fix: Multiply by (1 - ratio). _(from: payment-links)_

26. **A downgrade that needs no payment deletes the last paid invoice and its gateway payment.** (not run) createChangePlanCreditV2 deletes the last invoice and its payments, so money the gateway took disappears from reports and paid-to-date, and the used part of the period is no longer invoiced. Code: `app/Services/Subscription/SubscriptionService.php:624 ; app/Services/Subscription/SubscriptionService.php:629`. Fix: Keep the invoice and payment; issue a credit for the unused share instead. _(from: payment-links)_

27. **?locale= on the purchase page doesn't translate it and breaks checkout for a new buyer.** setLocale only returns the locale and never applies it. createBlankClient then writes $data['settings']['language_id'] on a stdClass, an error for any new email. Code: `app/Http/Controllers/ClientPortal/SubscriptionPurchaseController.php:94 ; app/Livewire/BillingPortalPurchase.php:340 ; app/Livewire/BillingPortalPurchasev2.php:831`. Fix: App::setLocale() the result, and use $data['settings']->language_id. _(from: payment-links)_

28. **The purchase page address the apps copy (/purchase) ignores optional products, stock, Registration Required and Steps.** Those payment link settings work only at /purchase/v2 or /v3, which no app shows, so a user sets them and the copied link silently ignores them. Code: `app/Transformers/SubscriptionTransformer.php:63 (purchase_page) ; app/Http/Controllers/ClientPortal/SubscriptionPurchaseController.php:24 (index has no registration check)`. Fix: Point purchase_page at the page that honours the settings, or return each page's URL. _(from: payment-links)_

29. **/purchase/v3 ignores free trials and the is_eligible webhook, gets stuck at a 0 total, and duplicates clients.** (not run) The v3 flow never reads trial_enabled (charges at once) or calls isEligible; the Cart hides Next when the total is 0; with Registration Required off, a known email gets a new client. Code: `app/Livewire/BillingPortal/Payments/Methods.php:48 (handleSelect) ; app/Livewire/BillingPortal/Cart/Cart.php:60 ; resources/views/billing-portal/v3/cart/cart.blade.php:39 ; app/Livewire/BillingPortal/Authentication/RegisterOrLogin.php:67`. Fix: Port the trial and eligibility steps from v1/v2, allow Next at 0, and look up the contact by email first. _(from: payment-links)_

30. **After the first renewal, the plan-change screen shows the full price with no credit for unused days.** (not run) calculateUpgradePriceV2 takes a paid invoice with first() and no order (normally the oldest, long expired), while createChangePlanInvoice prorates the newest. Code: `app/Services/Subscription/SubscriptionService.php:333 ; app/Services/Subscription/SubscriptionService.php:807`. Fix: orderBy('id', 'desc') in calculateUpgradePriceV2. _(from: payment-links)_

31. **plan_paid isn't sent for a payment entered by hand, and is sent for a bank debit still pending.** PaymentRepository fires no InvoiceWasPaid, so Enter Payment never triggers plan_paid; attachInvoices fires it whatever the payment status, so a debit that later fails has already unlocked the plan. Code: `app/Repositories/PaymentRepository.php:338 (only PaymentWasCreated) ; app/PaymentDrivers/BaseDriver.php:290 ; app/Listeners/Invoice/InvoicePaidActivity.php:62`. Fix: Fire InvoiceWasPaid on manual payments that pay the invoice, and only for Completed payments in attachInvoices. _(from: payment-links)_

32. **The plan-change page shows a total reduced by the client's credit, but a card is charged the full difference.** (not run) calculateUpgradePriceV2 subtracts outstanding credit, but a card payment uses no credit (credit_totals 0 unless paying with credit), and the credit stays unused. Code: `app/Services/Subscription/SubscriptionService.php:348 ; app/Services/ClientPortal/InstantPayment.php:205`. Fix: Apply the credit to the plan-change invoice first, or don't subtract it from the shown price. _(from: payment-links)_

33. **The standard purchase page allows one seat more than Max Seats Limit.** updateQuantity tests quantity > max_seats_limit before incrementing, so at the limit it still goes up by one. Code: `app/Livewire/BillingPortalPurchase.php:575`. Fix: Use >=. _(from: payment-links)_

34. **Allow Query Overrides does nothing.** Web shows the switch and it is stored and returned, but nothing reads allow_query_overrides. Code: `app/Transformers/SubscriptionTransformer.php:59 ; app/Models/Subscription.php:110`. Fix: Implement it or drop the field. _(from: payment-links)_

35. **The client gets no email for a cancellation refund.** handleCancellation puts 'email_receipt' in the array as a value (key 0), and RefundPayment checks array_key_exists('email_receipt'). Code: `app/Services/Subscription/SubscriptionService.php:1322 ; app/Services/Payment/RefundPayment.php:61`. Fix: 'email_receipt' => 'true'. _(from: payment-links)_

36. **plan_expired is never sent in half-hour time zones, and comes a day early at UTC and west of it.** SubscriptionCron runs at :01 every hour and acts only between 00:00 and 00:30 local, which India (+5:30) or Nepal never hit. The due_date range ends at tomorrow 00:00 UTC, so at UTC and in the Americas an invoice due tomorrow is reported today. Code: `app/Jobs/Cron/SubscriptionCron.php:85 ; app/Jobs/Cron/SubscriptionCron.php:93 ; app/Console/Kernel.php:115`. Fix: Widen the window to the hour, and compute the due_date range in the company's time zone. _(from: payment-links)_

37. **/purchase/v2?email= shows the code box though no code was sent.** render() sets the email from the query on every render, and the view then shows 'we sent a code'; only handleEmail sends one. Code: `app/Livewire/BillingPortalPurchasev2.php:855 ; app/Livewire/BillingPortalPurchasev2.php:291`. Fix: Prefill the email in mount() without skipping the send step, or call handleEmail(). _(from: payment-links)_

### E-invoicing

38. **Bulk emailing invoices with VeriFactu on handles only the first unfiled invoice.** return false inside the LazyCollection each() after sendVerifactu() ends the loop: the remaining invoices are not marked sent, filed or emailed, with no error. Code: `app/Jobs/Invoice/BulkInvoiceJob.php:85`. Fix: Use return (or return true) so the loop moves to the next invoice. _(from: e-invoicing-countries)_

39. **With VeriFactu on, cancelling an invoice for a non-EU client, or one without VAT or ID number, files nothing with the AEAT.** (not run) Sending files any invoice when the company has VeriFactu on, but HandleCancellation uses Invoice::verifactuEnabled(), which also needs an EU client with a VAT or ID number. Such an invoice is cancelled locally only, and the filed record is never cancelled. Code: `app/Services/Invoice/HandleCancellation.php:38 ; app/Models/Invoice.php:991-996 ; app/Models/BaseModel.php:265`. Fix: Use the same test as sending: company->verifactuEnabled() plus hasSentAeat(). _(from: e-invoicing-countries)_

40. **Facturae writes the PROPONENTE role as PAGADOR, sets the payment due date to the invoice date, and fails with no transfer payment means.** (not run) A public body's proposing unit goes out as role 03 (payer) instead of 04, and the payment due date is the invoice date. Also setPayments() is typed ': self' but returns nothing when the company has no code 30 or 58 payment means, which throws a TypeError, so no Facturae file is made. Code: `app/Services/EDocument/Standards/FacturaEInvoice.php:38 ; app/Services/EDocument/Standards/FacturaEInvoice.php:267 ; app/Services/EDocument/Standards/FacturaEInvoice.php:251-279 (setPayments)`. Fix: Map PROPONENTE to ROLE_PROPONENTE, use due_date ?? date, and add return $this at the end of setPayments(). _(from: e-invoicing-countries)_

41. **SEPA payment means without an account holder name the payee 'SEPA_CREDIT_TRANSFER'.** Desktop and Mobile drop empty fields, so account_holder is missing for code 58 and the server stores the literal 'SEPA_CREDIT_TRANSFER' as the account name. It goes into the Peppol file and the EPC QR code names it as payee. Web sends '' and gets the company name instead. Code: `app/Http/Controllers/EInvoiceController.php:130 ; app/Helpers/Epc/EpcQrGenerator.php:75 ; Admin lib/ui/features/settings/views/advanced/e_invoice/payment_means_card.dart:125-128`. Fix: Fall back to the company name (or leave Name unset) when account_holder is missing or empty; also read bic_swift with ?? '' since the apps omit it when empty. _(from: invoice-design)_

42. **Peppol invoices ignore the order reference and the e-invoice line fields set on the invoice.** (not run) run() replaces InvoiceLine with PeppolLineBuilder output that never reads the invoice's e_invoice lines, and setOrderReference() overwrites OrderReference with the PO number or invoice number. Web offers both fields for PEPPOL. Code: `app/Services/EDocument/Standards/Peppol.php:372 ; app/Services/EDocument/Standards/Peppol.php:616-626 (setOrderReference)`. Fix: Only set OrderReference when the stored document has none, and merge stored e_invoice line fields into the built lines (or hide the fields for PEPPOL in the apps). _(from: e-invoicing-core)_

43. **On a self-hosted server, a refused Peppol send falls into the hosted code path.** (not run) The self-host 'if ($r->failed())' block writes the failure activity but doesn't return, so the quota check runs next: it can email the owner 'no credits' or call Storecove directly and log a second failure. Code: `app/Services/EDocument/Jobs/SendEDocument.php:173-192`. Fix: Return after writing the failure activity in the self-host branch. _(from: e-invoicing-core)_

44. **Peppol sends that stop early leave no reason on Activity.** (not run) Adapter errors (nexus, transform) only nlog and return. When credits run out or the client fails checkDeliveryNetwork, sendEvent never dispatches the job at all. The invoice shows a red 'sending failed' mark with no reason. Code: `app/Services/EDocument/Jobs/SendEDocument.php:129-132 ; app/Models/BaseModel.php:260 (sendEvent) ; app/Models/Company.php:1048 (peppolSendingEnabled)`. Fix: writeActivity(EINVOICE_DELIVERY_FAILURE) with the adapter errors, and record a skipped send (no credits, unroutable client) instead of dropping it silently. _(from: e-invoicing-core)_

45. **The VAT number entered during Peppol registration isn't saved to the company.** setup() has the vat_number line commented out, so a VAT number typed in the form never reaches settings. Validation then reports VAT Number missing, while Web has locked the field once legal_entity_id is set. Code: `app/Http/Controllers/EInvoicePeppolController.php:113 (setup) ; React src/pages/settings/company/components/Details.tsx:109-111`. Fix: Restore $settings->vat_number = $request->vat_number ?? $company->settings->vat_number. _(from: e-invoicing-core)_

46. **The save that turns VeriFactu on doesn't set Lock Invoices to When Sent.** filterSaveableSettings also requires $this->company->verifactuEnabled(), which reads the saved (old) setting, so only a later save locks invoices. Until then sent invoices stay editable after filing. Code: `app/Http/Requests/Company/UpdateCompanyRequest.php:253 (filterSaveableSettings)`. Fix: Drop the verifactuEnabled() part and check only the incoming e_invoice_type. _(from: e-invoicing-countries)_

47. **Facturae for an individual seller uses the client's postal code as the seller's.** The seller's address in the file has the buyer's postal code. Code: `app/Services/EDocument/Standards/FacturaEInvoice.php:523 (setIndividualSeller)`. Fix: Use $company->settings->postal_code, as the legal entity seller does at line 485. _(from: e-invoicing-countries)_

48. **ZUGFeRD and XRechnung from a company with no VAT number carry 'DE' alone as the seller VAT ID.** addVatCountryPrefix() prefixes an empty string, so a Kleinunternehmer without a VAT ID gets a VA registration of 'DE', which validators reject. Code: `app/Services/EDocument/Standards/ZugferdEDocument.php:643-654 (setCompanyTaxRegistration) ; app/Services/EDocument/Standards/ZugferdEDocument.php:767-768`. Fix: Skip addDocumentSellerTaxRegistration when the VAT number is empty. _(from: e-invoicing-countries)_

49. **Peppol invoices to German public bodies put the PO number in BuyerReference (BT-10), not the Leitweg-ID.** (not run) XRechnung rules require the Leitweg-ID in BT-10 for German public bodies; DE.php routes on it but never puts it in BuyerReference, so the receiver may reject the invoice. Code: `app/Services/EDocument/Standards/Peppol.php:619 (setOrderReference) ; app/Services/EDocument/Standards/Peppol/DE.php:48 (senderMutations)`. Fix: For a DE government client, set BuyerReference to the routing_id (Leitweg-ID) in DE receiverMutations. _(from: e-invoicing-countries)_

50. **FACT1 (Romania) writes county RO-B and city SECTOR1 for almost every address.** resolveSubEntityCode() looks the city up in an array keyed by county code and returns the county name, else RO-B. resolveSectorCode() checks the state against industry names and returns SECTOR1 otherwise, which becomes the CityName. Addresses outside Bucharest come out wrong. Code: `app/Services/EDocument/Standards/RoEInvoice.php:150-160 ; app/Services/EDocument/Standards/RoEInvoice.php:284-290 (createParty)`. Fix: Map the state (county) to its RO-xx code for CountrySubentity, use the real city as CityName, and use SECTORn only for Bucharest. _(from: e-invoicing-countries)_

51. **FatturaPA hard-codes regime RF01, cash payment MP01 and one VAT summary at the highest rate; credits come out as ZUGFeRD.** Invoices with mixed VAT rates get one DatiRiepilogo with all taxes under the top rate, every invoice says paid in cash, and a credit with FatturaPA selected is built as ZUGFeRD. Code: `app/Services/EDocument/Standards/FatturaPA.php:136 ; app/Services/EDocument/Standards/FatturaPA.php:264-280 ; app/Jobs/EDocument/CreateEDocument.php:122-137`. Fix: Build one DatiRiepilogo per rate, read regime and payment method from settings, and add a FatturaPA arm to the Credit branch. _(from: e-invoicing-countries)_

52. **With VeriFactu on, emailing an unfiled invoice drops the subject, body, CC and template chosen in the dialog.** (not run) EmailController returns early after sendVerifactu(); SendToAeat later emails the invoice with the default template. Code: `app/Http/Controllers/EmailController.php:75-79 ; app/Services/EDocument/Standards/Verifactu/SendToAeat.php (createInvoice)`. Fix: Store the EmailObject fields (subject, body, cc, template) with the primed invitations and use them when SendToAeat emails. _(from: e-invoicing-countries)_

53. **Card payment means (codes 54 and 55) never store the card details.** in_array($code, ['54,55']) compares with one string '54,55', so the card type and holder are never saved. Code: `app/Http/Controllers/EInvoiceController.php:110`. Fix: Use ['54', '55']. _(from: e-invoicing-core)_

54. **VeriFactu validation always asks a Spanish client for a VAT number, even an individual with an ID number.** The elseif fires whenever vat_number is empty, so a person with only ID Number still gets 'VAT Number' as a missing field. Code: `app/Services/EDocument/Standards/Validation/Verifactu/EntityLevel.php:215-218 (testClientState)`. Fix: Make the elseif apply only to non-individual clients. _(from: e-invoicing-countries)_

55. **A French public body client with no SIRET passes Peppol validation.** (not run) FR::getCandidates returns the fixed Chorus Pro address for government, so validateReceiverRoutingIdentifiers always passes, though the final recipient's SIRET is needed. Code: `app/Services/EDocument/Standards/Peppol/FR.php:42-44 ; app/Services/EDocument/Standards/Peppol/BaseCountry.php:125-135`. Fix: For government clients, also require a valid 14-digit SIRET in id_number. _(from: e-invoicing-countries)_

56. **A Steuernummer with slashes in ID Number is written as a seller global ID with scheme 0088 (GLN).** The ZUGFeRD and XRechnung file claims the tax number is a GLN. Code: `app/Services/EDocument/Standards/ZugferdEDocument.php:836-845 (setIdNumber)`. Fix: Don't add a global ID for a tax number; keep only the FC tax registration. _(from: e-invoicing-countries)_

### Self-host config and operations

57. **Self-hosted servers send each invited user's name and email to app.invoiceninja.com with no way to turn it off.** Every time a teammate is added or invited on a self-hosted server, their first name, last name and email are posted to Invoice Ninja's license server without their knowledge. Dave should confirm it's intended. Code: `app/Services/User/UserService.php:47 (invite) ; app/Utils/Ninja.php:157 (registerNinjaUser)`. Fix: Skip it on self-hosted servers, or add an opt-out setting and say so in the docs. _(from: self-host-config)_

58. **The account's report_errors setting doesn't stop error reports from going to Sentry.** (not run) A self-hoster who turns error reporting off still sends exception reports to sentry2.invoicing.co (the default DSN); report_errors only changes the user scope on the report. Code: `app/Exceptions/Handler.php:133-152 (report) ; config/ninja.php:68 (default sentry_dsn)`. Fix: Return before captureUnhandledException when the account's report_errors is false on self-hosted servers. _(from: self-host-config)_

59. **Per-company <id>_MAIL_ settings in .env never apply to client emails.** A self-hoster who sets 1_MAIL_HOST and friends for a company still sends that company's invoices, quotes and notifications through the main MAIL_ settings. Only AdminEmail still reads them. Code: `app/Jobs/Mail/NinjaMailerJob.php:446 (setMailDriver returns on 'default' before setSelfHostMultiMailer at :570) ; app/Services/Email/Email.php (no per-company prefix code) ; app/Services/Email/AdminEmail.php:358`. Fix: Call setSelfHostMultiMailer in the 'default' case of both mailers (and read the values through config, not env(), so a cached config works), or remove the feature. _(from: self-host-config)_

60. **The nightly DiskCleanup job deletes nothing: it passes the disk name as the folder.** Company export zips (full company data) pile up in backups/ forever, filling the disk and keeping data the owner expects to be gone. Code: `app/Jobs/Util/DiskCleanup.php:41 (handle) ; app/Jobs/Company/CompanyExport.php:810-812 (writes backups/ on protected_download_disk when self-hosted)`. Fix: Storage::disk($disk)->deleteDirectory('backups') (or delete files older than a day), using the same disk CompanyExport writes to. _(from: self-host-config)_

61. **PDF_GENERATOR=gotenberg is ignored for statements, Run Template and old invoice versions, and the health check calls it SnapPDF.** A self-hoster using Gotenberg (often because Chromium isn't installed) gets statement, template and history PDFs from SnapPDF, which fail without Chromium; the health check reports the wrong engine. Code: `app/Services/Client/Statement.php:180 (convertToPdf) ; app/Services/Template/TemplateService.php:304 (getPdf) ; app/Http/Controllers/ActivityController.php:235 (downloadHistoricalEntity) ; app/Utils/SystemHealth.php:204 (getPdfEngine)`. Fix: Add a gotenberg branch (GotenbergPdf) to each, or route them through PdfService; report Gotenberg in getPdfEngine. _(from: self-host-config)_

62. **With EXPANDED_LOGGING on, the QuickBooks callback writes the OAuth code and the access token to the log.** Anyone who can read invoiceninja.log (or a log shared for support) gets a live QuickBooks access and refresh token. Code: `app/Http/Controllers/ImportQuickbooksController.php:96 ; app/Http/Controllers/ImportQuickbooksController.php:123 (onAuthorized)`. Fix: Remove both nlog calls (or log only the realm id). _(from: self-host-features)_

63. **ninja:check-data without --fix still changes data, and --fix=true doesn't repair balances.** An admin who runs the plain check expecting a read-only report gets invitations restored or created, company tokens created and company_user rows force-deleted; balances are only fixed with --client_balance / --paid_to_date. Code: `app/Console/Commands/CheckData.php:460 (checkEntityInvitations) ; app/Console/Commands/CheckData.php:221 (checkCompanyTokens) ; app/Console/Commands/CheckData.php:783 (checkInvoiceBalances)`. Fix: Gate every write on --fix, and let --fix=true imply the balance repairs (or document the flags in the command's help). _(from: self-host-config)_

64. **.env.example lists POSTMARK_API_TOKEN, which nothing reads; the code reads POSTMARK_SECRET.** A self-hoster who fills in POSTMARK_API_TOKEN to send through Postmark gets no token and email fails. Code: `.env.example:37 ; config/services.php:38 ; config/postmark.php:14`. Fix: Rename the line in .env.example to POSTMARK_SECRET. _(from: self-host-config)_

65. **The self-hosted Peppol pull skips about a third of its four-hour runs because of rand() in the schedule.** everyFourHours(rand(0, 59)) is evaluated again on every schedule:run, so each minute of an eligible hour has a 1 in 60 chance; about 37% of windows get no run (and some get two), delaying received Peppol documents. Code: `app/Console/Kernel.php:149`. Fix: Use a fixed offset (for example derived from APP_KEY or a constant) instead of rand(). _(from: self-host-config)_

66. **Docker: running php artisan optimize by hand caches an empty Chromium path, so PDFs fail until restart.** (not run) SNAPPDF_CHROMIUM_PATH is exported only in the container entrypoint, and the sample .env has it commented out, so a docker exec optimize caches no browser path. Code: `invoiceninja/dockerfiles debian (dc540b8): debian/scripts/init.sh:44-46 ; debian/.env:60 ; config/ninja.php:198`. Fix: Set SNAPPDF_CHROMIUM_PATH in the image's ENV (or uncomment it in debian/.env) instead of exporting it in init.sh. _(from: self-host-config)_

67. **REQUIRE_HTTPS only redirects the / route; the client portal and other pages still serve over http.** A self-hoster who relies on REQUIRE_HTTPS=true (set by setup) still serves the client portal over plain http when it's opened with an http link. Code: `app/Http/Controllers/BaseController.php:1128 (flutterRoute, the only reader of ninja.require_https)`. Fix: Enforce it in a global middleware (redirect when ! isSecure()), or rename and document it as covering only the app's start page. _(from: self-host-config)_

68. **Without the Saxon extension, Peppol validation fails every invoice with the raw PHP error 'Class "Saxon\SaxonProcessor" not found'.** A self-hoster without Saxon sees every invoice marked invalid with a PHP class error instead of a clear 'Saxon is not installed' message or a skipped check. Code: `app/Services/EDocument/Standards/Validation/XsltDocumentValidator.php:87-118 (validateSchema) ; app/Services/EDocument/Standards/Validation/Peppol/EntityLevel.php:176`. Fix: Check class_exists('Saxon\SaxonProcessor') first and either skip the schematron pass or return a readable message. _(from: self-host-features)_

### Reports

69. **Profit and loss counts an expense converted for a client at the client's currency, not the company's.** expenseData multiplies amount by exchange_rate whatever invoice_currency_id is. Both apps set that rate toward the client's currency, so a $100 expense converted to C$136 is counted as $136 in a USD company. Code: `app/Services/Report/ProfitLoss.php:513 (expenseData) ; app/Services/Report/ProfitLoss.php:578 (getConvertedTotal)`. Fix: Use exchange_rate only when invoice_currency_id is the company currency; otherwise convert currency_id to the company currency. _(from: expenses)_

70. **Tax Period report on the accrual basis adds foreign-currency invoices unconverted.** Only the cash path converts (with the payment's rate). Accrual events carry no invoice rate, so a EUR invoice's tax is added to USD figures as is and shown with the company's currency symbol. Code: `app/Services/Report/TaxPeriodReport.php:925 (processTransactionEvent) ; app/Listeners/Invoice/InvoiceTransactionEventEntry.php:136 (getMetadata)`. Fix: Store the invoice's exchange_rate in the event metadata and convert on accrual too. _(from: reports)_

71. **Some scheduled reports are accepted on save, then silently deleted on their first run.** StoreSchedulerRequest accepts report_name task, vendor, purchase_order, purchase_order_item, recurring_invoice_item and project, but EmailReport::run has no case for them, so the schedule is force-deleted with no message. Code: `app/Http/Requests/TaskScheduler/StoreSchedulerRequest.php:101 ; app/Services/Scheduler/EmailReport.php:118 (match default) ; app/Services/Scheduler/EmailReport.php:160 (cancelSchedule)`. Fix: Add the missing exports to the match (task as tasks), or remove them from the rule. _(from: reports)_

72. **Tax Period report ignores most date ranges.** This Month returns last month; Last 7 Days and Last 30 Days as the apps send them (last7_days, last30_days) and 'all' fall to the default, this calendar year to date. Code: `app/Services/Report/TaxPeriodReport.php:536 (calculateDateRange) ; app/Services/Report/TaxPeriodReport.php:594`. Fix: Handle last7_days, last30_days, this_month and all, or reject ranges the report doesn't support so the apps can hide them. _(from: reports)_

73. **Include Deleted on the credits report returns only deleted credits.** CreditExport filters where('is_deleted', include_deleted), so turning it on swaps the active credits for the deleted ones. Code: `app/Export/CSV/CreditExport.php:112 (init)`. Fix: Add the is_deleted = 0 filter only when include_deleted is off, as InvoiceExport does. _(from: reports)_

74. **An emailed Projects report PDF is attached as text/csv.** SendToAdmin::resolveMimeType knows only xlsx and csv, so project_report.pdf goes out with a CSV MIME type and some mail clients open it wrongly. Code: `app/Jobs/Report/SendToAdmin.php:193 (resolveMimeType) ; app/Http/Controllers/Reports/ProjectReportController.php:26`. Fix: Add a .pdf case (application/pdf). _(from: reports)_

75. **Download emails say the link expires in 1 hour; it lasts 12.** Every ZIP download email (documents, invoices, quotes, credits, purchase orders, reports) prints download_timeframe '...expire in 1 hour', but ZipEntity publishes it for 12 hours. Code: `app/Jobs/Entity/ZipEntity.php:407 (publish) ; lang/en/texts.php:3729`. Fix: Change the text to 12 hours (or the expiry to 1 hour). _(from: reports, small-client-facing)_

### Clients

76. **A typed exchange rate or public notes on a new invoice, quote or credit is overwritten on first save.** alternativeSave merges the client defaults over the request, so the typed exchange rate becomes today's rate and typed public notes become the client's public notes when the client has any. Code: `app/Repositories/BaseRepository.php:188 (array_merge($data, $company_defaults)) ; app/Models/Client.php:1017 ; app/Models/Client.php:1021`. Fix: array_merge($company_defaults, $data), or only fill keys the request left empty. _(from: clients)_

77. **Updating a client without settings.currency_id resets its currency to the company's.** A PUT that leaves out settings.currency_id (or clears it) stores the company currency over the client's own, even when only another field was sent, and ignores the group's currency (create checks the group). Code: `app/Http/Requests/Client/UpdateClientRequest.php:159 (prepareForValidation) ; app/Http/Requests/Client/StoreClientRequest.php:176`. Fix: Only fill currency_id when the key is sent empty, and then from the group first, as StoreClientRequest does. _(from: clients, developers)_

78. **Cloning a client skips the Free plan's client limit (and the create permission).** Bulk clone saves a new client without CanStoreClientsRule, and needs only edit permission on the source. Code: `app/Http/Requests/Client/BulkClientRequest.php:41 ; app/Repositories/ClientRepository.php:277 (clone)`. Fix: Apply CanStoreClientsRule and a create check for action clone. _(from: clients)_

79. **Blank terms or footer on a group act differently for quotes and invoices.** (not run) A blank group value reaches the document; QuoteService::fillDefaults tests only isset() so the quote stays blank, while InvoiceService::fillDefaults tests empty() and falls back to merged settings. Code: `app/Services/Quote/QuoteService.php:247 ; app/Services/Quote/QuoteService.php:251 ; app/Services/Invoice/InvoiceService.php:628`. Fix: Use the same empty() test in QuoteService::fillDefaults. _(from: clients)_

### Payments and refunds

80. **A gateway refund the gateway refuses is still saved as refunded, then answered with 401.** The payment's refunded amount and status change, credits and invoices are reopened and an activity is written, although no money went back. The error then comes as a 401, so Web signs the user out, and a retry records the refund twice. Code: `app/Services/Payment/RefundPayment.php:140 (processGatewayRefund adds to refunded before checking success) ; app/Services/Payment/RefundPayment.php:59 (chain saves) ; app/Services/Payment/RefundPayment.php:93 (finalize throws last) ; app/Exceptions/PaymentRefundFailed.php:48 (401)`. Fix: Check the gateway response before changing anything (or wrap run() in a transaction and throw before save), and answer 422. _(from: payments)_

81. **Any save of an existing payment resets its status to Completed.** Editing a Pending bank debit (even just its note) marks it Completed, so a later Stripe failure webhook is ignored and the invoice stays paid. Refunded and Partially Refunded payments also go back to Completed. Code: `app/Repositories/PaymentRepository.php:233 (applyPayment) ; app/PaymentDrivers/Stripe/Jobs/PaymentIntentFailureWebhook.php:70`. Fix: Set STATUS_COMPLETED only when the payment is new. _(from: payments)_

82. **Deleting the payment Mark Paid made doesn't reschedule the invoice's reminders.** Mark Paid clears next_send_date; deleting its payment reopens the invoice but never sets it again, so no reminders go out until someone saves the invoice. Code: `app/Services/Invoice/MarkPaid.php:171 ; app/Services/Payment/DeletePaymentV2.php:236 (adjustInvoices sets the status, no setReminder)`. Fix: Call setReminder() on each reopened invoice in DeletePaymentV2::adjustInvoices (and RefundPayment::adjustInvoices). _(from: payments)_

### PDF and designs

83. **The Swiss QR bill always says CHF and country CH, whatever the invoice currency or client country.** A EUR invoice prints a slip in CHF for the EUR amount, and a foreign debtor is given country CH. When the public notes hold $swiss_qr (to place the slip), that text becomes the slip's message. Code: `app/Helpers/SwissQr/SwissQrGenerator.php:99 (debtor 'CH') ; app/Helpers/SwissQr/SwissQrGenerator.php:107 ('CHF') ; app/Helpers/SwissQr/SwissQrGenerator.php:167`. Fix: Use the client's currency code (CHF or EUR, refuse others) and the client's country ISO code; strip $variables from the notes before using them as the message. _(from: invoice-design)_

84. **A delivery note for an invoice with a visual (block) design prints the whole invoice, prices included.** (not run) GenerateDeliveryNote asks PdfService for 'delivery_note', but a JSON design goes through JsonDesignService, which sets document_type to json_design and never looks at the delivery note type. The goods recipient gets prices and totals. Code: `app/Services/Invoice/GenerateDeliveryNote.php:66 ; app/Services/Pdf/PdfService.php:243 (init) ; app/Services/Pdf/PdfService.php:326`. Fix: When document_type is delivery_note, skip the JSON path (use the built-in delivery note sections) or give the block renderer a delivery note mode. _(from: invoice-design)_

85. **Variables typed in an invoice footer print as text on built-in and HTML designs.** $client.name or $payment_qrcode in the footer show literally on the PDF. They work in terms, public notes and in visual designs, so users keep asking why the footer is different. Code: `app/Services/Pdf/PdfBuilder.php:2318 (updateVariables) ; app/Utils/HtmlEngine.php:825`. Fix: Run the label and value strtr on the footer value before it is inserted (as PdfBuilder.php:1531 does for public notes), or do a second pass like updateJsonDesignVariables. _(from: invoice-design)_

86. **Update all records for quotes and credits checks the group's invoice design, and the company level overwrites client-level designs.** Setting a default quote or credit design skips or includes clients by their group's invoice_design_id, not quote_design_id or credit_design_id. At company level, records of clients with their own design are changed too. Code: `app/Http/Controllers/DesignController.php:631 (default, quote arm) ; app/Http/Controllers/DesignController.php:661 (credit arm) ; app/Http/Controllers/DesignController.php:591-600`. Fix: Use '$.quote_design_id' and '$.credit_design_id' in those arms, and also exclude clients whose own settings set that design id. _(from: invoice-design)_

87. **The default delivery note never prints the shipping country.** The address block on a delivery note ends at the city and postal code; the country line is always empty. Code: `app/Services/Pdf/PdfBuilder.php:1963 (clientDeliveryDetails) ; app/Utils/HtmlEngine.php:617`. Fix: Use $this->service->html_variables['values']['$client.shipping_country'] directly (it is already a string), as shippingDetails() does at line 2030. _(from: invoices)_

88. **The Client Balance row in invoice, quote and credit details is hidden whenever the document's own balance is 0.** entityVariableCheck drops the prefix of $client.balance and tests $entity->balance, so on a paid invoice the client's outstanding balance row disappears even if the client still owes money. Code: `app/Services/Pdf/PdfBuilder.php:1506 (entityVariableCheck) ; app/Services/Pdf/PdfBuilder.php:1914 (genericDetailsBuilder)`. Fix: Skip the emptiness check for $client.* variables (or check the client's balance for $client.balance). _(from: invoice-design)_

89. **Page numbering alignment set on a group or client is ignored.** Page numbering on or off follows the resolved settings, but the alignment always comes from the company. Code: `app/Utils/Traits/Pdf/PageNumbering.php:33`. Fix: Read page_numbering_alignment from $settings (the resolved settings) like page_numbering. _(from: invoice-design)_

90. **$invoices.amount, $invoices.balance and $invoices.due_date run several invoices together in payment emails.** A payment for two invoices prints 'Inv #0001 $100.00Inv #0002 $50.00' with no separator. Code: `app/Mail/Engine/PaymentEmailEngine.php:390 (formatInvoiceField)`. Fix: Join the entries with '<br>' (or ', '). _(from: invoice-design)_

91. **Embed Documents checks the plan for images but not for attached PDFs.** Embedded images need FEATURE_DOCUMENTS, but public PDFs are merged into the invoice PDF for any account with embed_documents on (for example after a downgrade). Code: `app/Utils/HtmlEngine.php:1202 (generateEntityImagesMarkup) ; app/Jobs/Entity/CreateRawPdf.php:180-187`. Fix: Add the same hasFeature(FEATURE_DOCUMENTS) check before documentMerge. _(from: invoice-design)_

### Banking

92. **A money-in rule can match another client's invoice, and Auto Convert pays it.** (not run) When no matching invoice belongs to the client the rule found (by email or ID number), matchCredit falls back to the first matching invoice of any client. With Auto Convert on, that invoice is paid. Code: `app/Services/Bank/ProcessBankRules.php:165 (matchCredit) ; app/Services/Bank/ProcessBankRules.php:180 ; app/Services/Bank/ProcessBankRules.php:197 ; app/Services/Bank/ProcessBankRules.php:258`. Fix: Use the ->first() fallback only when the rule has no client condition. _(from: banking)_

93. **Bank CSV import with separate credit and debit columns gives every withdrawal an amount of 0.** calculateAmount tests isset() on the credit cell, which is true for an empty string, so it returns 0 and never reads the debit column. Code: `app/Import/Transformer/Bank/BankTransformer.php:62 (calculateAmount)`. Fix: Use the first of the credit/debit cells that is non-empty. _(from: banking)_

94. **Bank CSV import misreads the type for amounts with thousands separators or a mixed-case type.** A credit of '1,234.50' fails is_numeric and becomes a withdrawal; a base_type of 'Debit' isn't matched (== 'DEBIT') and a positive amount makes it a deposit. Code: `app/Import/Transformer/Bank/BankTransformer.php:76 (calculateType) ; app/Import/Transformer/Bank/BankTransformer.php:84`. Fix: Parse the cell with getFloat before testing, and compare base_type case-insensitively. _(from: banking)_

95. **Convert on rule-matched transactions does nothing for payment matches and drops the vendor.** convert_matched passes only id, invoice_ids and ninja_category_id. A deposit matched to an existing payment (payment_id) matches no branch; a withdrawal rule with only a vendor converts nothing; one with a category loses the vendor. The apps still report success. Code: `app/Repositories/BankTransactionRepository.php:48 (convert_matched) ; app/Jobs/Bank/MatchBankTransactions.php:114 (handle)`. Fix: Pass payment_id and vendor_id from the transaction too. _(from: banking)_

96. **Deleted GoCardless (Nordigen) transactions come back at the next sync.** The duplicate check adds where('is_deleted', 0), so a deleted transaction isn't seen and is imported again (5-day window, or full history after a reconnect). Yodlee's check includes deleted rows. Code: `app/Jobs/Bank/ProcessBankTransactionsNordigen.php:379 (processTransactions)`. Fix: Drop the is_deleted condition, as ProcessBankTransactionsYodlee::isDuplicateTransaction does. _(from: banking)_

97. **A payment created from a bank transaction has no payment type.** createPayment sets a local $payment_type_id = 1 (Bank Transfer) and never assigns it, so type_id stays null. Code: `app/Jobs/Bank/MatchBankTransactions.php:384 (createPayment)`. Fix: $payment->type_id = PaymentType::BANK_TRANSFER. _(from: banking)_

98. **A failed match leaves the earlier ticked invoices marked Sent.** checkPayable calls markSent() on each invoice before testing isPayable(), so when a later invoice isn't payable the match fails but drafts before it are already Sent. Code: `app/Jobs/Bank/MatchBankTransactions.php:148 (checkPayable)`. Fix: Check every invoice first, then mark them sent. _(from: banking)_

99. **The import email never shows the number of bank transactions imported.** CsvImportCompleted reads entity_count['transactions'] but Csv.php writes 'bank_transactions'; the row is also labelled 'Documents'. Code: `app/Mail/Import/CsvImportCompleted.php:83 ; app/Import/Providers/Csv.php:116 ; resources/views/email/import/csv_completed.blade.php:70`. Fix: Read 'bank_transactions' and label it texts.transactions. _(from: banking)_

### Client portal

100. **The portal password set for one client or group is ignored by the contact's own portal link.** With Portal Password on for a client or group but off for the company, the contact link (key_login, also the dashboard link) signs the contact in with no password. Invoice links do ask for it. Code: `app/Http/Middleware/ContactKeyLogin.php:92 (key_login branch) ; app/Http/Middleware/ContactKeyLogin.php:72 ; app/Http/Middleware/ContactKeyLogin.php:141`. Fix: Read $client_contact->client->getSetting('enable_client_portal_password') in all three branches, as InvitationController::genericRouter does. Same code on v5-develop. _(from: client-portal)_

101. **The company's Google Analytics key loads Universal Analytics, so a G- measurement ID records nothing.** Universal Analytics was shut down in 2024. The portal loads analytics.js with ga('create', key), and payments post to the v1 /collect endpoint, so a GA4 ID gets no page views or revenue. Only TRACKING_ID in .env uses gtag. Code: `resources/js/clients/analytics-consent.js:47 ; app/Listeners/Payment/PaymentNotification.php:192 ; config/ninja.php:48`. Fix: Load gtag.js for google_analytics_key too, and send payments with the GA4 Measurement Protocol (or drop the payment hit). _(from: client-portal)_

102. **On a self-hosted server, the contact login link and pay link ignore the company's Domain URL.** $contact.login_url, the dashboard link, $payment_link, $payment_button and the payment QR code always use APP_URL, while invoice and quote links use portal_domain. Clients see two different addresses. Code: `app/Models/ClientContact.php:366 (getLoginLink) ; app/Utils/Traits/Inviteable.php:52 (getPaymentLink)`. Fix: Use the same portal_domain fallback as Inviteable::getLink in both methods. Same code on v5-develop. _(from: client-portal)_

103. **The portal's analytics consent banner links to Invoice Ninja's privacy policy, not the company's.** A customer of the merchant is sent to invoicing.co's privacy policy (also on self-hosted servers) when deciding on the merchant's analytics. Code: `resources/views/portal/ninja2020/components/analytics-consent.blade.php:19`. Fix: Link client_portal_privacy_policy when it is set, else hide the link (or use the hosted one only on hosted). _(from: client-portal)_

104. **A PO number of 1 or 2 characters typed when approving a quote is dropped without a message.** The client types a short PO number, approves, and the quote is saved without it. Code: `app/Http/Controllers/ClientPortal/QuoteController.php:439 (approve)`. Fix: Accept any non-empty value (trim it), or show a validation error. _(from: client-portal)_

105. **Invoice portal page lists private expense and task files that the client can't open.** With 'add documents to invoice' on, the expense and task loops show every file, private ones included. The client sees the names, and clicking gives a 403 because ShowDocumentRequest refuses private files. Code: `resources/views/portal/ninja2020/components/entity-documents.blade.php:55 ; resources/views/portal/ninja2020/components/entity-documents.blade.php:78 ; app/Http/Requests/ClientPortal/Documents/ShowDocumentRequest.php:33`. Fix: Filter both loops with where('is_public', 1), or let ShowDocumentRequest allow files of an expense or task billed on the client's invoice. _(from: expenses, small-client-facing)_

106. **The portal upload box lists SVG as allowed, but the server refuses it.** The page lists svg; StoreUploadRequest's mimes rule has no svg, so the upload fails with a validation error. Code: `resources/views/portal/ninja2020/upload/index.blade.php:6 ; app/Http/Requests/ClientPortal/Uploads/StoreUploadRequest.php:43`. Fix: Remove svg from the text (SVG can carry scripts) or allow it. _(from: small-client-facing)_

107. **The client's Documents tab: the OR clause escapes the company scope and the name filter.** (not run) documents() chains ->company()->whereHasMorph(...)->orWhereHasMorph(Client...) without grouping. The client's own files skip the company scope (safe only because client ids are unique), and the filter applies only to them, so searching still lists every invoice, quote and expense file. Code: `app/Http/Controllers/ClientController.php:491 (documents)`. Fix: Wrap both morph conditions in one where(function ...) group. _(from: small-client-facing)_

### Self-host setup and updates

108. **The in-app updater doesn't check the release's PHP requirement before unpacking it.** When a release needs a newer PHP (v5-develop already requires ^8.3), the updater replaces the files on an older PHP and the whole site stops with Composer's platform error. Code: `app/Http/Controllers/SelfUpdateController.php:49 (update)`. Fix: Read the release's PHP requirement (or a min_php field from the version server) and refuse the update when phpversion() is lower. _(from: self-host-updates)_

109. **REACT_URL=http://localhost:3001 from .env.example sends OIDC sign-in and Web password resets to localhost.** On a manual install, setup never rewrites REACT_URL, so after a password reset started in Web, and after every OIDC sign-in, the browser is sent to localhost:3001 and the user lands on a dead page. Code: `.env.example:9 ; config/ninja.php:8 ; app/Http/Controllers/Auth/ResetPasswordController.php:159 (sendResetResponse) ; app/Http/Controllers/Auth/LoginController.php:1054 (handleOidcProviderCallback)`. Fix: Drop REACT_URL from .env.example (the config already falls back to APP_URL), or have setup write it with APP_URL. _(from: self-host)_

110. **Setup overwrites the MAIL_ settings in .env with MAIL_MAILER=smtp and empty values, though the form has no mail fields.** Mail settings a self-hoster put in .env before running setup are wiped, so the server stops sending email until they are added again. Code: `app/Http/Controllers/SetupController.php:109 (doSetup $env_values) ; resources/views/setup/index.blade.php:54 (includes _database and _account, not _mail)`. Fix: Only write MAIL_ keys when the request has mail fields (or drop them from $env_values). _(from: self-host)_

111. **The in-app updater never runs queue:restart, so Supervisor or Redis workers keep running the old code.** After an in-app update, long-running queue workers keep the old code in memory and can fail or misbehave against the migrated database until restarted by hand. Code: `app/Http/Controllers/SelfUpdateController.php:127-133 (update, the Artisan calls) ; app/Console/Commands/PostUpdate.php:76 (does queue:restart)`. Fix: Call Artisan::call('queue:restart') after the migrations, as ninja:post-update does. _(from: self-host-updates)_

112. **ninja:post-update hides a failed migration and never clears cached routes.** If the migration fails, the command still finishes quietly (the reason only goes to nlog, which is off by default), so the admin thinks the update worked; cached routes from optimize stay stale. Code: `app/Console/Commands/PostUpdate.php:50-54 (handle, migrate catch)`. Fix: Print the error and exit non-zero when migrate fails; add route:clear. _(from: self-host-updates)_

113. **Setup writes .env values in double quotes without escaping, so a database password with " or \ breaks .env.** (not run) A self-hoster whose DB password contains a double quote or backslash finishes setup with a .env that no longer parses (or a changed password), and the site stops working. Code: `app/Utils/Traits/AppSetup.php:85 (updateEnvironmentProperty)`. Fix: Escape \ and " (and $) before wrapping the value in quotes. _(from: self-host)_

### Reminders and late fees

114. **Endless reminder only fires on one exact UTC day, measured from a different date than it was scheduled from.** (not run) It never starts when no numbered reminder ran (reminder_last_sent is null); it stops for good if the scheduler misses that day, if the invoice was emailed by hand and then saved (scheduled from last_sent_date, checked against reminder_last_sent), or if Send Time minus the UTC offset is 24 h or more (8 PM in Detroit); in UTC+7 and later it goes out at midnight UTC, hours after Send Time. Code: `app/Utils/Traits/MakesReminders.php:143 (checkEndlessReminder, eq today) ; app/Utils/Traits/MakesReminders.php:125 (reminder_last_sent) ; app/Services/Invoice/UpdateReminder.php:164 (last_sent_date + offset) ; app/Jobs/Util/ReminderJob.php:138 (returns without setReminder)`. Fix: Check 'due on or before today' (client date) from the same date UpdateReminder uses, and call setReminder when no template matched. _(from: self-host-config, reminders)_

115. **A reminder with Send Email on and Schedule 'disabled' blocks the endless reminder.** Web saves schedule 'disabled', but UpdateReminder only skips a reminder whose schedule is '' or whose switch is off, so the endless reminder is never scheduled. Code: `app/Services/Invoice/UpdateReminder.php:161`. Fix: Treat 'disabled' like '' (in UpdateReminder and inReminderWindow). _(from: reminders)_

116. **ninja:send-reminders skips the checks the hourly job makes.** It ignores send_reminders, adds late fees for reminders that are switched off, adds the endless fee with no email, has no same-day guard, and when no template matches it calls touchReminder('invoice'), which marks reminder 1 as sent. Code: `app/Console/Commands/SendRemindersCron.php:81 (touchReminder) ; app/Console/Commands/SendRemindersCron.php:82 (calcLateFee) ; app/Console/Commands/SendRemindersCron.php:85`. Fix: Make the command call ReminderJob's per-invoice logic instead of its own copy. _(from: self-host-config)_

117. **Quote reminders add the time zone and Send Time offset twice.** Each date already has the offset, then next_send_date gets it again, so a 6 AM reminder in Detroit goes out around 4 to 5 PM. Code: `app/Services/Quote/UpdateReminder.php:165`. Fix: Drop the second addSeconds($offset). _(from: reminders)_

118. **Quote reminder late fee settings are saved but never applied.** Web shows Late Fee Amount and Percent for the quote reminder, but QuoteReminderJob has no fee code, so nothing happens. Code: `app/Jobs/Util/QuoteReminderJob.php:114 (sendReminderForQuote) ; app/DataMapper/CompanySettings.php:528`. Fix: Hide the fields for quote reminders (a fee on a quote makes little sense) or drop the settings. _(from: reminders)_

119. **Sync Send Time doesn't move quote reminders.** Changing Send Time with Sync Send Time on reschedules invoices and recurring invoices only; quote reminders keep the old hour until each quote is saved. Code: `app/Http/Controllers/CompanyController.php:474`. Fix: Also run setReminder for sent quotes with a future next_send_date. _(from: email)_

### QuickBooks

120. **Refunds never reach QuickBooks.** (not run) A partly refunded payment is pushed with TotalAmt = payment amount and pivot amounts unreduced; a fully refunded one is skipped, so the earlier full payment stays in QuickBooks. Code: `app/Services/Quickbooks/Transformers/PaymentTransformer.php:63 (ninjaToQb) ; app/Services/Quickbooks/Transformers/PaymentTransformer.php:75 ; app/Services/Quickbooks/Models/QbPayment.php:85 (syncToForeign)`. Fix: Push amount minus refunded (and pivot amount minus refunded), and create a QuickBooks refund receipt or reduce the payment for STATUS_REFUNDED. _(from: integrations)_

121. **Custom surcharges aren't sent to QuickBooks.** QuickbooksInvoiceMapper::map adds the item lines and a discount line only, so an invoice with a surcharge has a lower total in QuickBooks and Check Record reports a mismatch. Code: `app/Services/Quickbooks/Mapping/QuickbooksInvoiceMapper.php:47 (map) ; app/Services/Quickbooks/Mapping/QuickbooksInvoiceMapper.php:66`. Fix: Add a line per non-zero custom_surcharge1..4. _(from: integrations)_

122. **A payment is pushed unapplied when its invoice was blocked by a number collision.** (not run) QbInvoice::syncToForeign 'continue's on a DocNumber collision without throwing; the payment push then skips the invoice (no qb_id) and creates a payment with no line. Code: `app/Services/Quickbooks/Models/QbInvoice.php:141 (syncToForeign) ; app/Services/Quickbooks/Transformers/PaymentTransformer.php:58`. Fix: Hold the payment (mark it failed) when a linked invoice has no qb_id. _(from: integrations)_

123. **Changes pushed while the QuickBooks connection is expired are not retried after reconnecting.** (not run) The job builds QuickbooksService outside the per-record try; with an expired token it throws, the job fails after its retries and failed() only logs. Nothing re-queues those records after the user reconnects. Code: `app/Jobs/Quickbooks/BatchPushToQuickbooks.php:133 (handle) ; app/Jobs/Quickbooks/BatchPushToQuickbooks.php:393 (failed) ; app/Services/Quickbooks/QuickbooksService.php:184 (checkToken)`. Fix: Mark each record's sync status as failed (so Force Push shows), or queue them for a push after reconnect. _(from: integrations)_

124. **An invoice line with no product key creates a new QuickBooks item on every push.** (not run) findOrCreateProduct finds nothing for an empty key, and qbTransform names the item 'Product ' . uniqid(), so each push of the invoice adds another item. Code: `app/Services/Quickbooks/Transformers/ProductTransformer.php:33 (qbTransform) ; app/Services/Quickbooks/Models/QbProduct.php:200 (findOrCreateProduct)`. Fix: Map blank lines to one fixed item (for example 'Services') and reuse it. _(from: integrations)_

125. **The quickbooks/settings route points to a method that doesn't exist.** POST /api/v1/quickbooks/settings calls QuickbooksController::settings, which isn't defined, so it answers 500. No app calls it. Code: `routes/api.php:374`. Fix: Remove the route (or add the method). Same on v5-develop. _(from: integrations)_

### Recurring invoices

126. **Update Prices writes the product's price unconverted on a recurring invoice in another currency.** A recurring invoice for a client in another currency gets the company-currency price as its line cost. Code: `app/Services/Recurring/UpdatePrice.php:36 (run)`. Fix: Convert by the recurring invoice's exchange_rate (when convert_products is on), as adding a product does. _(from: recurring-invoices)_

127. **Send Now can print the previous month in item descriptions for clients west of UTC.** (not run) triggeredActions returns after sendNow before converting next_send_date, so it stays at midnight UTC; transformItems converts it to the client's zone, and :MONTH for a July 1 start gives June. Code: `app/Services/Recurring/RecurringService.php:123 (returns before line 130) ; app/Factory/RecurringInvoiceToInvoiceFactory.php:154 (transformItems)`. Fix: Set next_send_date via scheduledDateTimeUtc before sendNow, or use next_send_date_client in transformItems. _(from: recurring-invoices)_

128. **Increase Prices and Update Prices do nothing for a non-admin but answer 200 'Update in progress.'.** The job is dispatched only for admins, yet the response is a success, so Web and the new app show the change as done. Code: `app/Http/Controllers/RecurringInvoiceController.php:426 ; app/Http/Controllers/RecurringInvoiceController.php:430`. Fix: Return 403 for non-admins (or check edit permission per record and dispatch). _(from: recurring-invoices)_

129. **Creating a recurring invoice doesn't validate e_invoice.** (not run) StoreRecurringInvoiceRequest has no e_invoice rule (Update uses ValidInvoiceScheme), so a bad relative service period can be stored and then breaks each generated invoice in transformEInvoice. Code: `app/Http/Requests/RecurringInvoice/StoreRecurringInvoiceRequest.php:45 (rules, no e_invoice) ; app/Http/Requests/RecurringInvoice/UpdateRecurringInvoiceRequest.php:76 ; app/Factory/RecurringInvoiceToInvoiceFactory.php:105`. Fix: Add the same ValidInvoiceScheme rule to the Store request. _(from: recurring-invoices)_

130. **Giving a completed recurring invoice more cycles makes it Active on save but Paused through Bulk Update.** The same change gives two statuses depending on the screen used; after a save it can start sending at once, after Bulk Update it waits for Start. Code: `app/Models/RecurringInvoice.php:448 (calculateStatus) ; app/Http/Controllers/RecurringInvoiceController.php:463 (bulk)`. Fix: Use one rule for both paths. _(from: recurring-invoices)_

### Auto-bill

131. **Auto-bill's 3-try limit never stops a bank debit that keeps bouncing.** (not run) A Pending debit (GoCardless, Stripe SEPA, BACS, ACH) counts as success and resets auto_bill_tries to 0. When it later fails, the webhook reopens the invoice but leaves auto-bill on, so the account is debited again at the next run, indefinitely. Code: `app/Services/Invoice/AutoBillInvoice.php:193 (reset on any returned payment) ; app/PaymentDrivers/Stripe/Jobs/PaymentIntentFailureWebhook.php:70 (no auto-bill handling)`. Fix: Reset the counter only on a Completed payment, or count a failed async debit as a try in the failure webhooks. _(from: online-payments)_

132. **GoCardless and Mollie auto-bill errors are swallowed.** tokenBilling catches the API exception (cancelled mandate, etc.), writes a system log and returns null: no failure email, no invoice activity, and after 3 tries auto-bill turns off silently. Code: `app/PaymentDrivers/GoCardlessPaymentDriver.php:268 ; app/PaymentDrivers/MolliePaymentDriver.php:273 ; app/Services/Invoice/AutoBillInvoice.php:181 (InvoiceAutoBillFailed only on an exception)`. Fix: Rethrow (or sendFailureMail and return false) in those catch blocks. _(from: online-payments)_

133. **On single-database servers, deposit invoices are queued for auto-bill even when the client has no saved payment method.** (not run) The partial-due query lacks the gateway_tokens filter the multi-DB query has. Each run uses a try and throws 'no payment method', and after 3 tries auto-bill is switched off on the invoice, so it stays off after the client adds a card. Code: `app/Jobs/Cron/AutoBillCron.php:54 (no gateway_tokens filter; multi-DB has it at 103) ; app/Services/Invoice/AutoBillInvoice.php:115`. Fix: Add whereHas('client', has gateway_tokens) to the single-DB partial query. _(from: online-payments)_

134. **Money amounts under 1.00 are cast to int: auto-bill skips small balances and small credits, and a credit with cents left is marked Applied.** Auto-bill never charges a balance under 1.00 and ignores credits or unapplied payments totalling under 1.00. A credit with, say, 0.50 left after a portal payment is set to Applied. Code: `app/Services/Invoice/AutoBillInvoice.php:91 ; app/Services/Invoice/AutoBillInvoice.php:372 ; app/Services/Invoice/AutoBillInvoice.php:446 ; app/Services/Credit/ApplyPayment.php:77`. Fix: Compare floats (or BcMath) with 0 instead of (int) casts. _(from: online-payments, credits)_

135. **Stripe ACSS auto-bill returns nothing, so a successful charge counts as a failed try.** ACSS::tokenBilling creates the Pending payment but doesn't return it: the try counter isn't reset, no success event fires, and on an instalment invoice auto-bill turns off after 3 successful charges. Still the case on v5-develop. Code: `app/PaymentDrivers/Stripe/ACSS.php:319 (no return) ; app/Services/Invoice/AutoBillInvoice.php:189`. Fix: Return the payment from processSuccessfulPayment / tokenBilling (not the redirect). _(from: online-payments)_

### Invoices and numbering

136. **{$group_counter} for a client with no group restarts at 1 and overwrites the company counter.** For a client without a group, every new number starts the search at 1 and the result is saved into the company's own counter, so the company counter is pushed back for everyone; after 100 taken numbers the number gets a random suffix. Code: `app/Utils/Traits/GeneratesCounter.php:765 (getNextEntityNumber, group_counter branch: $counter = 1, $counter_entity = company) ; app/Utils/Traits/GeneratesCounter.php:360 (incrementCounter)`. Fix: When the client has no group, read the counter from the same entity it writes to (the company), or fall back to {$counter}. _(from: invoices)_

137. **Reset Counter 'Three Years' resets the counter every year.** A company or client set to reset numbers every three years gets its counter reset yearly, so numbering restarts two years early. Code: `app/Utils/Traits/GeneratesCounter.php:473 (resetCounters, default case) ; app/Utils/Traits/GeneratesCounter.php:559 (resetCompanyCounters, default case)`. Fix: Add a FREQUENCY_THREE_YEARS case with addYears(3) to both switches. _(from: invoices)_

138. **Restoring a deleted invoice doesn't relink its tasks and expenses.** Deleting clears invoice_id on the invoice's tasks and expenses, restoring doesn't put it back, so they show as uninvoiced and can be billed a second time (until the restored invoice is saved again). Code: `app/Services/Invoice/MarkInvoiceDeleted.php:279 (cleanup) ; app/Services/Invoice/HandleRestore.php:36 (run, no linkEntities)`. Fix: Call service()->linkEntities() in HandleRestore::run after the restore. _(from: get-started)_

139. **Restoring a deleted invoice whose payment was deleted fails silently.** Restore answers 200 with the invoice still deleted, so the user sees no error and the invoice stays gone. Code: `app/Services/Invoice/HandleRestore.php:44 (run, deletes again and returns) ; app/Repositories/InvoiceRepository.php:119 (restore returns it unchanged)`. Fix: Refuse with a 422 in ActionsInvoice::invoiceRestorable (or the request) when a payment was deleted and paid_to_date is 0. _(from: invoices)_

140. **checkEntityNumber adds the random suffix on the 100th try even when that number is free.** A free number found on the last pass still gets '_xxxxx' appended. Code: `app/Utils/Traits/GeneratesCounter.php:297 (checkEntityNumber: returns the suffixed number before testing $check)`. Fix: Return $number unsuffixed when $check is false on that pass. _(from: invoices)_

### Vendors and purchase orders

141. **An expense converted from a foreign-currency purchase order keeps an exchange rate of 1.** PurchaseOrderExpense sets currency_id to the vendor's and saves quietly; processExchangeRates never runs, so profit and loss counts it one to one. Code: `app/Services/PurchaseOrder/PurchaseOrderExpense.php:42 ; app/Services/PurchaseOrder/PurchaseOrderExpense.php:68`. Fix: Set exchange_rate and invoice_currency_id as ExpenseRepository::processExchangeRates does. _(from: vendors-pos)_

142. **Paying an expense converted from a purchase order leaves the tax as the order's balance.** PurchaseOrderExpense sets the expense amount net of tax (exclusive taxes); marking it paid sets the order balance to order amount minus expense amount, which is the tax. The vendor's paid email also states the net amount. Code: `app/Services/PurchaseOrder/PurchaseOrderExpense.php:34 (run) ; app/Repositories/ExpenseRepository.php:82 (save) ; app/Jobs/Expense/VendorExpenseNotify.php:73`. Fix: Compare with the expense's gross total (amount plus tax amounts) in both places. _(from: vendors-pos)_

143. **Purchase orders sent in bulk or by schedule use the company's language.** SendEmail sets vendor_id from $invitation->vendor->vendor_id, but PurchaseOrderInvitation has no vendor relation, so it is null and EmailDefaults::setLocale falls back to the company. A single send from EmailController uses the vendor's language. Code: `app/Services/PurchaseOrder/SendEmail.php:62 ; app/Services/Email/EmailDefaults.php:85 (setLocale)`. Fix: Use $invitation->contact->vendor_id. Same code on v5-develop. _(from: vendors-pos)_

144. **Add to Inventory creates a duplicate of an archived product, or a product with no name.** PurchaseOrderInventory looks up product_key without withTrashed, so an archived product gets a new twin; a line with no product key creates a nameless product. Code: `app/Services/PurchaseOrder/PurchaseOrderInventory.php:26 (run)`. Fix: Use withTrashed() (not deleted) and skip lines with an empty product_key. _(from: vendors-pos)_

145. **The vendor portal shows a Received purchase order as 'Sent'.** stringStatus and badgeForStatus have no STATUS_RECEIVED case and default to Sent. Code: `app/Models/PurchaseOrder.php:275 (stringStatus) ; app/Models/PurchaseOrder.php:292 (badgeForStatus)`. Fix: Add a Received case to both. _(from: vendors-pos)_

### Expenses

146. **Creating an expense in the client's currency overwrites its invoice currency with the company's.** (not run) processExchangeRates runs whenever exchange_rate is 1 or missing, so an expense in CAD for a CAD client (company in USD) gets invoice_currency_id = USD and a CAD to USD rate, while foreign_amount stays. Billing it (the new app uses amount x rate when foreign_amount > 0) puts about C$81 on a CAD invoice for a C$113 expense. Code: `app/Repositories/ExpenseRepository.php:115 (processExchangeRates) ; app/Repositories/ExpenseRepository.php:128`. Fix: Skip the lookup when invoice_currency_id was sent (or equals currency_id); only fill the company rate when no conversion was asked for. _(from: expenses)_

147. **On multi-database servers (hosted), recurring expenses of a deleted vendor or client keep generating.** The multi-database branch of RecurringExpensesCron lacks the client and vendor is_deleted checks that the single-database branch has. Code: `app/Jobs/Cron/RecurringExpensesCron.php:93 (handle, multi-db query)`. Fix: Add the same two where() groups to the multi-db query. _(from: vendors-pos)_

148. **A recurring expense that runs out of cycles stays Active.** The cron lowers remaining_cycles to 0 and stops, but never sets status_id to Completed, so Web keeps showing Active. Code: `app/Jobs/Cron/RecurringExpensesCron.php:142 (generateExpense)`. Fix: Set status_id = STATUS_COMPLETED when remaining_cycles reaches 0, as recurring invoices do. _(from: expenses)_

149. **The expense mailbox allow and block lists can't hold a domain, though matching checks domains.** InboundMailEngine matches the sender's domain against each entry, but UpdateCompanyRequest only accepts full addresses (and TLDs of 2 to 4 letters, no spaces after commas), so 'example.com' is refused on save. Code: `app/Http/Requests/Company/UpdateCompanyRequest.php:94 ; app/Services/InboundMail/InboundMailEngine.php:297`. Fix: Allow bare domains (and longer TLDs, spaces) in the regex. _(from: expenses)_

### Email

150. **The 'Gmail token invalid' email to the owner is never sent, and Microsoft has no such notice.** When the Gmail connection breaks, emails silently go out from the default sender and the owner is never told. The repeat guard is also 24 minutes, not a day. Code: `app/Models/Account.php:595 (gmailCredentialNotification returns when Cache::get($this->key) is null; nothing writes that key) ; app/Models/Account.php:614 (60 * 24 seconds) ; app/Jobs/Mail/NinjaMailerJob.php:797 (Gmail exception branch, no notice)`. Fix: Drop the Cache::get($this->key) guard, use 60 * 60 * 24, and call the notice from the Gmail exception branch and setOfficeMailer. _(from: email)_

151. **With the Custom email design, files too large to attach are dropped from manual sends with no download link.** Documents over the attachment limit are left out of the email, and the custom template never prints the links, so the client gets neither the file nor a link. Code: `app/Services/Email/EmailMailable.php:68-91 (content builds links) ; resources/views/email/template/custom.blade.php:1 (prints only $body) ; app/Services/Email/EmailDefaults.php:184`. Fix: Append the links to the body for the custom template, as TemplateEmail::buildLinksForCustomDesign does. _(from: email)_

152. **With Merge E-Invoice and PDF on and a type that can't be merged (Facturae, FatturaPA, FACT1), the XML is neither embedded nor attached.** The client gets a PDF with no e-invoice at all, and nothing tells the user. Code: `app/Services/EDocument/ZugferdPdfMerger.php:41 (shouldMerge) ; app/Services/Email/EmailDefaults.php:386 ; app/Mail/TemplateEmail.php:176`. Fix: Skip the attachment only when ZugferdPdfMerger::shouldMerge() is true, not whenever the merge setting is on. _(from: e-invoicing-core)_

153. **Unsubscribed contacts still get payment receipts, statements and payment failed emails.** A contact who unsubscribed (is_locked) keeps receiving these emails, while invoice, quote, credit and reminder sends skip them. Code: `app/Jobs/Payment/EmailPayment.php:60 (handle, and emailAllContacts at :121) ; app/Services/Client/ClientService.php:288 (buildStatementMailableData) ; app/Jobs/Mail/PaymentFailedMailer.php:118`. Fix: Filter out contacts with is_locked in those three senders. _(from: email)_

154. **On invoicing.co a company's own SMTP server is blocked once the daily quota is passed, though SMTP sends aren't counted.** A company sending through its own SMTP server stops sending when the shared quota is exceeded. Code: `app/Services/Email/Email.php:516 (preFlightChecksFail) ; app/Jobs/Mail/NinjaMailerJob.php:868 (preFlightChecksFail)`. Fix: Add 'smtp' to the uncapped list in both checks. _(from: email)_

155. **Variables in the email signature are not replaced in emails sent from the Send Email screen.** A signature with $user.signature or other variables shows the raw variable names in manual, bulk and scheduled sends; automatic emails replace them. Code: `app/Services/Email/Email.php:194 (copies email_signature as is) ; app/Services/Email/EmailDefaults.php:237 (setVariables skips the signature) ; app/Mail/TemplateEmail.php:106`. Fix: Run strtr on the signature with the same variables in EmailDefaults::setVariables. _(from: email)_

156. **Manual, bulk and scheduled emails attach the e-invoice XML even when Attach UBL/E-Invoice is off.** With e-invoicing on and Merge off, emails sent by hand always carry the XML, while recurring invoices and reminders need the switch on, so the switch seems to do nothing. Code: `app/Services/Email/EmailDefaults.php:386 (setAttachments) ; app/Mail/TemplateEmail.php:176`. Fix: Add the ubl_email_attachment check to EmailDefaults::setAttachments. _(from: email, e-invoicing-core)_

157. **The reactivate-email endpoint answers HTTP 200 when Postmark refuses.** The 400 sits inside the JSON body instead of the status, so the apps report success while the address stays blocked. Code: `app/Http/Controllers/ClientController.php:478 (reactivateEmail)`. Fix: response()->json(['message' => $e->getMessage()], 400) _(from: email)_

158. **The SMTP test ignores an unsaved From address and uses the saved one (or the user's email).** The test can pass with the old From while real sends with the new From are refused by the SMTP server, or fail the other way. Code: `app/Http/Controllers/SmtpController.php:66 (check)`. Fix: Read custom_sending_email and email_from_name from the request first, as the other fields do. _(from: email)_

159. **The Postmark webhook throws a TypeError (500) instead of 403 when the token isn't POSTMARK_SECRET.** (not run) in_array() gets null because nothing in this repo writes the client_postmark_keys cache entry, so a company's own Postmark bounce webhooks are never accepted and unknown tokens get a 500. Code: `app/Http/Controllers/PostMarkController.php:70 (webhook)`. Fix: Cache::get('client_postmark_keys', []) and fill that cache from companies' Postmark keys (or look the key up directly). _(from: email, self-host-config)_

160. **TemplateEmail prints the PHP text {ctrans('texts.download_files')} instead of 'Download Files'.** Clients see literal PHP code above the download links in custom-design automatic emails. Code: `app/Mail/TemplateEmail.php:68 (buildLinksForCustomDesign)`. Fix: '<li>' . ctrans('texts.download_files') . '</li>' _(from: email)_

### Accounts, sign-in and permissions

161. **Notifications set to 'Owned by user' for All Events never send invoice, quote, credit or purchase order emails.** Users who chose this get only payment and stock emails; created, sent, viewed, approved, expired and overdue emails for their own records never arrive. Code: `app/Utils/Traits/Notifications/UserNotifies.php:50-52 (findUserNotificationTypes, empty branch for owned or assigned records)`. Fix: In that branch, merge in all_user_notifications (call addSpecialUserPermissionForEntity), as findUserEntityNotificationType does. _(from: account)_

162. **Purge Data leaves recurring expenses behind, and they keep creating expenses.** After purging, recurring expenses survive (no client or vendor foreign key cascades them) and the cron keeps adding expenses linked to deleted vendors and clients. Code: `app/Http/Controllers/MigrationController.php:144 (purgeCompanySaveSettings) ; database/schema/mysql-schema.sql:1808`. Fix: Add $company->recurring_expenses()->forceDelete() (and check other tables with no client/vendor cascade). _(from: account)_

163. **POST /api/v1/logout (End All Sessions) has no admin check.** Any teammate's token, or any API token, rotates every system token in the company and signs everyone out. Both apps only offer it to admins. Code: `app/Http/Controllers/LogoutController.php:58 (index) ; routes/api.php:331`. Fix: Require isAdmin() (or owner) before rotating the tokens. _(from: account)_

164. **The API treats View All (and Edit All) as granting view_dashboard and view_reports.** hasPermission builds view_all from any view_ permission, so a user given View All but not Dashboard or Reports can still read the charts and run reports, while both apps show them as separate choices. Code: `app/Models/User.php:645 (hasPermission) ; app/Http/Requests/Chart/ShowChartRequest.php:32 ; app/Http/Requests/Report/GenericReportRequest.php:121`. Fix: Exclude view_dashboard and view_reports from the _all expansion. _(from: account)_

165. **Turnstile on client portal registration is skipped when the field is left out.** The rule is 'sometimes', so a bot that omits cf-turnstile-response registers without the check. Code: `app/Http/Requests/ClientPortal/RegisterRequest.php:76 ; app/Http/Controllers/Auth/ContactRegisterController.php:53`. Fix: Make it 'required' whenever the widget is shown (site key set and the host matches). _(from: self-host-config)_

166. **Self-hosted two-factor setup skips the phone and confirmed-email checks, but enabling still requires them.** The user scans the QR code and enters a valid code, then is told to add a phone number or confirm their account. Code: `app/Http/Controllers/TwoFactorController.php:34 (setupTwoFactor) ; app/Http/Controllers/TwoFactorController.php:69 (enableTwoFactor)`. Fix: Apply the same rules in both: drop the phone and email checks from enableTwoFactor when self-hosted. _(from: account)_

### Tasks, projects and products

167. **Recurring invoices made as drafts never take stock out, but deleting them adds stock back.** With Auto Email off, stock is not reduced when the draft is made; a later save nets to zero and deleting the draft adds stock that was never removed, so counts end up too high. Code: `app/Jobs/RecurringInvoice/SendRecurring.php:85 (adjustInventory only in the auto_email_invoice branch) ; app/Http/Controllers/InvoiceController.php:446 (update) ; app/Services/Invoice/MarkInvoiceDeleted.php:48`. Fix: Call adjustInventory() for every invoice SendRecurring creates, as InvoiceController::store does. _(from: projects-products)_

168. **Product Sales report: profit, markup and net total ignore quantity, and a percent discount is taken off the unit price.** A line of 6 at $38 with cost $21.50 shows $16.50 profit, not $99; product totals sum these per-unit figures, and a percent discount computed on the whole line is subtracted from one unit's price. Code: `app/Export/CSV/ProductSalesExport.php:274 (decorateAdvancedFields, markup/net_total/profit) ; app/Export/CSV/ProductSalesExport.php:341 (calculateDiscount)`. Fix: Work per line: net_total = price*qty - discount, profit = net_total - cost*qty, markup from those. _(from: reports, projects-products)_

169. **Non-billable time entries are printed on server-built task invoices.** Task::description keeps every entry when allow_billable_task_items is on (the default), the reverse of Web, so the Invoice Outstanding Tasks schedule lists unticked entries while billing only billable hours. Code: `app/Models/Task.php:454 (description)`. Fix: return $billable || ! allow_billable_task_items (as React useInvoiceTask.ts does). _(from: tasks)_

170. **Deleting the company's first task status moves its tasks onto that same status.** The replacement is TaskStatus::first(), which can be the status being deleted, so its tasks end up on a deleted status and disappear from Web's board. Code: `app/Repositories/TaskStatusRepository.php:27 (delete)`. Fix: Exclude $task_status->id and order by status_order when picking the replacement. _(from: tasks)_

171. **Deleting an invoice made before Track Inventory was on adds stock it never took.** handleDeletedInvoice adds the lines back whenever track_inventory is on now, so old invoices inflate stock when deleted (and edits of old invoices do the same). Code: `app/Services/Invoice/MarkInvoiceDeleted.php:47 ; app/Jobs/Inventory/AdjustProductInventory.php:60 (handleDeletedInvoice)`. Fix: Record on the invoice (e.g. a flag) that it took stock, and only give stock back for those. _(from: projects-products)_

172. **Auto-update products copies custom values 2 to 4 only when custom value 1 is filled.** Custom values 2-4 on a line are not saved to the product unless value 1 is set, and when value 1 is set an empty value 2-4 overwrites the product's. Code: `app/Jobs/Product/UpdateOrCreateProduct.php:121 ; app/Jobs/Product/UpdateOrCreateProduct.php:125 ; app/Jobs/Product/UpdateOrCreateProduct.php:129`. Fix: Test strlen($item->custom_valueN) in each check. _(from: projects-products)_

173. **Low-stock email goes to only the first teammate who opted in.** After the first matching company user, the product id is added to $notified_products, so every other user with the inventory notification gets nothing. Code: `app/Jobs/Inventory/AdjustProductInventory.php:173 (notifyStocklevels)`. Fix: Mark the product as notified after the loop over company users, not inside it. _(from: projects-products)_

174. **Receiving a purchase order creates a duplicate of an archived product instead of restocking it.** The product lookup leaves out archived products, so a new active product with the same key is created and the archived one's stock is not updated. Code: `app/Services/PurchaseOrder/PurchaseOrderInventory.php:27 (run)`. Fix: Look the product up withTrashed() (skipping is_deleted), as the product key is unique per company. _(from: projects-products)_

175. **Project analytics credit a task's hours to its creator, not the assigned user.** Team contribution lists hours under whoever created the task; a non-admin's figures include only tasks they created, not ones assigned to them, unlike the rest of the app's 'own records' rule. Code: `app/Services/Chart/ProjectAnalyticsService.php:294 (buildTaskMetrics) ; app/Services/Chart/ProjectAnalyticsService.php:151 (tasks)`. Fix: Use assigned_user_id ?: user_id for the team bucket, and include assigned_user_id in the non-admin filter. _(from: projects-products)_

176. **Track Inventory help says stock updates when invoices are sent; it updates on every save.** Users expect drafts not to touch stock, but saving any invoice, draft included, changes the stock count. Code: `lang/en/texts.php:4509 (track_inventory_help) ; app/Http/Controllers/InvoiceController.php:254 (store calls adjustInventory)`. Fix: Change the text to 'update when invoices are saved' (server lang, React en.json, new app assets/i18n/en.json:5469). _(from: projects-products)_

### Templates (Run Template and Twig)

177. **company.* is never available to Twig in a template.** build() renders the <ninja> blocks in parseNinjaBlocks() before processScalars() sets data['company'], so {{ company.name }} prints nothing, though the docs promise it. Code: `app/Services/Template/TemplateService.php:190-201 (build) ; app/Services/Template/TemplateService.php:1421 (processScalars)`. Fix: Call processScalars() before parseNinjaBlocks(). _(from: developers-templates)_

178. **A second Run Template for the same company and record type is dropped while one runs.** WithoutOverlapping(...)->dontRelease() deletes the overlapping job, so no PDF is written and the preview endpoint answers 'Still working' forever. Code: `app/Services/Template/TemplateAction.php:230-232 (middleware)`. Fix: Key the lock by the job hash, or release the job instead of dropping it. _(from: developers-templates)_

179. **currency_code isn't set for delivery note templates or for ninja blocks in designs.** (not run) format_currency(x, currency_code) gets null there and throws, so the PDF fails, while the same code works in the preview and in Run Template. Code: `app/Services/Invoice/GenerateDeliveryNote.php:47-52 ; app/Services/Pdf/PdfBuilder.php:269-276 (parseTwigElements)`. Fix: addGlobal('currency_code', client currency) in both places, or set it by default in TemplateService::setCompany. _(from: developers-templates)_

180. **project.invoices and project.quotes in a template include archived and deleted records.** Project::invoices() and quotes() use withTrashed(), and the template data has no is_deleted field, so deleted invoices print in project reports and totals. Code: `app/Models/Project.php:212-220 ; app/Services/Template/TemplateService.php:1322-1323`. Fix: Filter is_deleted (and optionally archived) records in transformProject, or add is_deleted to the data. _(from: developers-templates)_

181. **A client template without ##statement## gets no client records.** Run Template on clients passes {clients: ...}, but preProcessDataBlocks has no 'clients' arm and maps it to [], so loops print nothing. Code: `app/Services/Template/TemplateService.php:598-617 (preProcessDataBlocks) ; app/Services/Template/TemplateAction.php:224`. Fix: Add a 'clients' arm (getClient for each) or refuse a client template without ##statement##. _(from: developers-templates)_

182. **The template preview's sample data doesn't match real data.** Sample quote, credit and payment clients have no currency, so format_currency(x.client.currency) throws only in the preview. Sample task time_log has a numeric duration and no duration_raw, the reverse of real data. Sample quotes have status_id but no status. Working templates show errors and broken ones look fine. Code: `app/Services/Template/TemplateMock.php:26 (credit_data) ; app/Services/Template/TemplateMock.php:32 (payment_data) ; app/Services/Template/TemplateMock.php:36 (task_data) ; app/Services/Template/TemplateMock.php:40 (quote_data) ; app/Models/Task.php:546-549`. Fix: Regenerate the mock data from the real transformers (processQuotes, processTasks, getClient). _(from: developers-templates)_

183. **t() in Run Template uses the server's language, not the client's.** (not run) Twig renders in parseNinjaBlocks() before resolveHtmlEngine, where the engines set the locale, so labels come out in the queue worker's default language. Code: `app/Services/Template/TemplateService.php:137-139 (t function) ; app/Services/Template/TemplateService.php:190-201 (build)`. Fix: Set App locale (and translations) from the client or company before parseNinjaBlocks(). _(from: developers-templates)_

184. **Payment template data: balance takes refunds off but balance_raw doesn't.** A template that does math on balance_raw shows a different figure from balance for any refunded payment. Code: `app/Services/Template/TemplateService.php:837 ; app/Services/Template/TemplateService.php:842 (transformPayment)`. Fix: Use amount - refunded - applied for balance_raw too. _(from: developers-templates)_

### Inbound mail and receipt scanning

185. **GLOBAL_INBOUND_BLACKLIST has no effect: the engine reads global_inbound_blocklist, which doesn't exist.** A self-hoster's server-wide block list for incoming mail is silently ignored. Code: `app/Services/InboundMail/InboundMailEngine.php:45 ; config/ninja.php:263`. Fix: Read ninja.inbound_mailbox.global_inbound_blacklist (or rename the config key). _(from: expenses, self-host-features)_

186. **Receipt scanning uses Mindee API v1, which no longer takes new accounts.** (not run) A new self-hoster can't get a key that works with the integration, so receipt scanning can't be turned on. Code: `app/Services/EDocument/Imports/MindeeEDocument.php:63-65 (run, Mindee\Client with InvoiceV4) ; composer.lock:7354 (mindee/mindee v1.22.0)`. Fix: Move to the Mindee v2 API and SDK. _(from: self-host-features)_

187. **Postmark inbound: mail whose To has a display name or several addresses is dropped silently, and Postmark is told Success.** The company is found from ToFull[0].Email, but the engine is given the raw To line, which fails FILTER_VALIDATE_EMAIL, so the receipt never becomes an expense and nothing is logged in System Logs. Code: `app/Http/Controllers/PostMarkController.php:314 (inboundWebhook) ; app/Services/InboundMail/InboundMailEngine.php:57 (isInvalidOrBlocked) ; app/Services/InboundMail/InboundMailEngine.php:161`. Fix: Set $inboundMail->to = $input['ToFull'][0]['Email'] (and use it for saveMeta). _(from: self-host-features)_

188. **Brevo inbound: the company-key check is inverted, so a company's own Brevo key is never used.** With a company Brevo key set, attachments are fetched with the server's BREVO_SECRET; without that in .env, every attachment download fails. Code: `app/Jobs/Brevo/ProcessBrevoInboundWebhook.php:159 (handle)`. Fix: strlen(...) >= 2 ? company secret : config('services.brevo.secret') _(from: self-host-features)_

189. **The first parsed e-invoice in an emailed receipt is treated as not parsed (array_search used as a boolean).** For the first attachment, the file is saved again on the expense and the email subject and body aren't added to the notes; the duplicate check for a later attachment that matches it also fails. Code: `app/Services/InboundMail/InboundMailEngine.php:216 ; app/Services/InboundMail/InboundMailEngine.php:238 (createExpenses)`. Fix: Use in_array($expense->id, $parsed_expense_ids, true). _(from: expenses, self-host-features)_

190. **An expense made from an emailed receipt that can't be parsed gets no expense number.** These expenses show up without a number in lists and exports. Code: `app/Services/InboundMail/InboundMailEngine.php:235 ; app/Services/InboundMail/InboundMailEngine.php:259 (createExpenses)`. Fix: Set $expense->number = $this->getNextExpenseNumber($expense) before save (the trait is already imported). _(from: expenses)_

### Gateways

191. **The Stripe webhook Invoice Ninja creates on self-hosted servers misses events the driver handles.** charge.refunded, payment_intent.partially_funded, payment_method.detached, payment_method.updated and customer.deleted are never sent, so refunds made in Stripe's dashboard and removed cards never reach Invoice Ninja unless added by hand. The job runs only when the gateway is created, not on update. Code: `app/PaymentDrivers/Stripe/Jobs/StripeWebhook.php:43 ($events) ; app/PaymentDrivers/StripePaymentDriver.php:911 (charge.refunded handled) ; app/Http/Controllers/CompanyGatewayController.php:237 (store only)`. Fix: Add the handled events to $events, and run StripeWebhook from update too so existing endpoints are refreshed. _(from: online-payments)_

192. **PayPal Express (gateway 15) is listed on self-hosted installs but has no driver, so saving it fails.** (not run) PaymentLibrariesSeeder makes it visible again (undoing migration 2024_08_26), but there is no PayPalExpressPaymentDriver. store() saves the gateway, then calls getAvailableMethods() on false: a 500 with the half-made gateway left on the company. Code: `database/seeders/PaymentLibrariesSeeder.php:115 (15 in the visible list) ; app/Models/CompanyGateway.php:216 (driver returns false) ; app/Http/Controllers/CompanyGatewayController.php:220 (no guard, update has one at 457)`. Fix: Drop 15 from the seeder's visible list and guard store() like update(). _(from: online-payments)_

193. **CBA PowerBoard advertises gateway refunds but its refund() is empty.** (not run) The apps offer Gateway Refund; refund() returns null, so RefundPayment reads success from null and fails (an error, or the refund recorded locally with no money returned). Code: `app/Models/Gateway.php:261 (case 64, refund true) ; app/PaymentDrivers/CBAPowerBoardPaymentDriver.php:153`. Fix: Implement refund() or set 'refund' => false for 64. _(from: online-payments)_

194. **The gateway seeder hides CHIP, CBA PowerBoard and Blockonomics.** Their migrations set CHIP and PowerBoard visible, but PaymentLibrariesSeeder (run on install and by /update) hides every id not in its list, and 64, 65 and 68 aren't there. So fresh or updated self-hosted servers don't offer them. (LawPay, 66, is hidden by its own migration, so that one looks intended.) Code: `database/seeders/PaymentLibrariesSeeder.php:115 ; database/migrations/2026_05_15_000000_add_chip_gateway.php:24 ; database/migrations/2024_09_06_042040_cba_powerboard.php:48`. Fix: Add 64, 65 and 68 to the visible list (if they are meant to be offered). _(from: online-payments, contribute)_

195. **Import Customers says an email will follow, but none is sent.** The response is 'we'll send you an email once it completes'; the import runs after the response and no driver sends a mail. Code: `app/Http/Controllers/CompanyGatewayController.php:654 (importCustomers returns texts.import_started)`. Fix: Use a message without the email promise, or send one when done. _(from: online-payments)_

### API and webhooks

196. **The Expired Quote webhook (event 23) is offered but never sent.** Integrations that subscribe to Expired Quote never get a call. Code: `app/Console/Commands/SendRemindersCron.php:208 (webHookExpiredQuotes is empty) ; app/Console/Commands/SendRemindersCron.php:228 (only dispatch, reached from the unused webHookOverdueInvoices) ; app/Models/Webhook.php:96`. Fix: Dispatch EVENT_EXPIRED_QUOTE from QuoteCheckExpired, or stop offering the event. _(from: developers)_

197. **GET /api/v1/statics returns the self-hosted server's license_key to any token.** Any teammate, or any API token, can read the white-label license key and use it on another install. Code: `app/Http/Controllers/StaticController.php:71`. Fix: Return license_key only to admins (or not at all). _(from: developers)_

198. **429 answers to JSON callers drop the Retry-After header.** API clients can't tell how long to wait after being throttled, though CORS exposes Retry-After. Code: `app/Exceptions/Handler.php:228 (render)`. Fix: Pass $exception->getHeaders() as the response headers. _(from: developers)_

199. **Emailing a purchase order sends the Sent Purchase Order webhook with the client included instead of the vendor.** Integrations get no vendor data when the PO is emailed, but do when it's marked sent. Code: `app/Http/Controllers/EmailController.php:159 ; app/Services/PurchaseOrder/MarkSent.php:39`. Fix: sendEvent(Webhook::EVENT_SENT_PURCHASE_ORDER, 'vendor'). _(from: developers)_

200. **Approve Quote webhooks leave out the client, unlike every other quote event.** Integrations reading client data from the quote payload get none on approval. Code: `app/Listeners/Quote/QuoteApprovedWebhook.php:45 ; app/Observers/QuoteObserver.php:68`. Fix: Pass 'client' as the includes argument. _(from: developers)_

201. **The log message for a webhook suspended by 404, 405 or 410 is garbled.** The text reads '... => status code. This webhook is now suspended.404 This webhook call will be suspended...'. Code: `app/Jobs/Util/WebhookSingle.php:173 (postData)`. Fix: "... => status code {$code}. This webhook is now suspended until further action is taken." _(from: developers)_

### Credits

202. **Auto-bill spends expired credits.** applyCreditPayment takes any credit with a balance, with no due_date check, while the portal, the credit balance and the new-payment list leave expired credits out. Code: `app/Services/Invoice/AutoBillInvoice.php:434 (applyCreditPayment) ; app/Services/Client/ClientService.php:208 (getCredits filters due_date)`. Fix: Use ClientService::getCredits() (or the same due_date filter). _(from: credits)_

203. **Undoing a payment sets its credit to Sent even when other payments still use part of it.** A credit partly used by another payment shows Sent instead of Partial after one payment is deleted or refunded. Code: `app/Services/Payment/DeletePaymentV2.php:133 (updateCreditables) ; app/Services/Payment/RefundPayment.php:318 ; app/Services/Payment/RefundPayment.php:341`. Fix: Set Sent only when balance equals amount, else Partial. _(from: credits)_

204. **Restoring an archived (not deleted) credit adds its balance to the client's credit_balance again.** Archiving never subtracts it, but restore always runs restoreCredit(), so credit_balance is too high until the nightly check fixes it. Code: `app/Repositories/CreditRepository.php:66 ; app/Services/Credit/CreditService.php:331`. Fix: Call restoreCredit() only when the credit was deleted (is_deleted). _(from: credits)_

205. **use_credits_payment = Always never makes credit the only option in the portal.** The code clears a local $payment_urls instead of $this->payment_urls, so Always behaves like Show Option. Code: `app/Services/Client/PaymentMethod.php:205`. Fix: $this->payment_urls = []; _(from: credits)_

206. **An expired credit stays in the stored credit_balance of an inactive client.** The nightly recalculation covers only clients updated in the last day, so a credit that expires on an untouched client is never taken off. Code: `app/Jobs/Ninja/CompanySizeCheck.php:65 ; app/Jobs/Ninja/CompanySizeCheck.php:108`. Fix: Also recalculate clients with a credit whose due_date was yesterday. _(from: credits)_

207. **Clients whose only credit is archived are offered Apply Credit, which applies nothing and leaves an empty payment.** (not run) getCreditBalance counts archived credits (withTrashed) so the portal shows the credit option, but applyCredits uses getCredits, which leaves them out; credit_response has already saved a payment. Code: `app/Services/Client/ClientService.php:197 (withTrashed) ; app/Services/Payment/PaymentService.php:143 (getCredits) ; app/Http/Controllers/ClientPortal/PaymentController.php:231`. Fix: Use the same query (no archived credits) in both. _(from: credits)_

208. **Deleting an expired credit can push credit_balance negative.** (not run) After the nightly job drops an expired credit from credit_balance, deleting it subtracts its balance again. Code: `app/Services/Credit/CreditService.php:269 (deleteCredit) ; app/Jobs/Ninja/CompanySizeCheck.php:65`. Fix: Skip the adjustment for an expired credit, or recalculate with getCreditBalance(). _(from: credits)_

### Quotes

209. **Converting or approving a quote yourself copies unchosen optional lines to the invoice.** Without a portal selection, the invoice gets the optional lines still flagged is_optional (counted as 0), so it carries lines the client never accepted; inventory also counts them. Code: `app/Factory/CloneQuoteToInvoiceFactory.php:50 (create copies every quote attribute, line_items included) ; app/Services/Quote/ConvertQuote.php:46 (run)`. Fix: Drop is_optional lines (or the unselected ones) when cloning a quote to an invoice. _(from: quotes)_

210. **Approving through a quote save (?approve=true) ignores the quote's status.** PUT /quotes/{id}?approve=true approves an expired, rejected, cancelled or converted quote, which the approve action refuses with 'quote_unapprovable'. Code: `app/Services/Quote/TriggeredActions.php:57 (the status check on line 56 is commented out)`. Fix: Restore the in_array(status_id, [SENT, DRAFT]) check, or answer 400 like performAction. _(from: quotes)_

211. **Bulk approve silently skips quotes that can't be approved.** Bulk approve of an expired, rejected or converted quote returns 200 with the list and changes nothing; the 400 from performAction is dropped. Code: `app/Http/Controllers/QuoteController.php:656 (bulk ignores performAction's return) ; app/Http/Controllers/QuoteController.php:787 (approve returns 400)`. Fix: Validate approvability in BulkActionQuoteRequest::withValidator, as cancel does. _(from: quotes)_

212. **Approving a quote yourself is logged as the contact approving it.** approveWithNoCoversion passes the first invitation's contact, so activity 29 reads ':contact approved quote', and the user's approval can't be told from the client's. Code: `app/Services/Quote/QuoteService.php:200 (approveWithNoCoversion) ; app/Listeners/Quote/QuoteApprovedActivity.php:54`. Fix: Pass no contact for a user approval and log a user activity (or a different activity type). _(from: quotes)_

213. **Converting a cancelled or already converted quote says 'The quote has expired'.** ConvertableQuoteRule uses quote_has_expired for every quote isConvertable refuses, so a cancelled or converted quote gets a wrong, client-worded message. Code: `app/Http/ValidationRules/Quote/ConvertableQuoteRule.php:36`. Fix: Pick the message by reason (expired, cancelled, already converted). Related to BACKEND 'Error messages' 7 and 8. _(from: quotes)_

### Contributor code

214. **payware is missing from CompanyGateway::$gateway_consts, so include=system_logs on a payware gateway errors.** Loading a payware gateway with its system logs hits an undefined array key. Code: `app/Models/CompanyGateway.php:185 (system_logs) ; database/seeders/PaymentLibrariesSeeder.php:96`. Fix: Add 'b0a6294fca4488c2bab58f3e11e3c623' => SystemLog::TYPE_PAYWARE (and use ?? for unknown keys). _(from: contribute)_

215. **The Sample payment driver's CreditCard method names don't match what its PaymentDriver calls.** A contributor who copies the Sample gets calls to authorizeResponse() and paymentResponse(), which CreditCard doesn't have (it defines authorizeRequest and processPaymentResponse). The TYPE_PAYTRACE log part of #583 is already in BACKEND.md. Code: `app/PaymentDrivers/Sample/CreditCard.php:33 ; app/PaymentDrivers/Sample/CreditCard.php:37 ; app/PaymentDrivers/Sample/PaymentDriver.php:75 ; app/PaymentDrivers/Sample/PaymentDriver.php:85`. Fix: Rename the CreditCard methods to authorizeResponse and paymentResponse (as real drivers do). _(from: contribute)_

216. **composer.json lists a path repository ../admin-api that only exists on the team's machines.** (not run) In a public checkout, composer update or composer require should stop with 'The url supplied for the path (../admin-api) repository does not exist'. Code: `composer.json:231-234 (repositories)`. Fix: Move the path repository to a local composer config (or the merge-plugin include) that isn't committed. _(from: contribute)_

### Dashboard and search

217. **Dashboard payments figure counts pending payments, the chart doesn't.** The revenue totals include status 1 (pending) while the payment chart uses 4,5,6, so the line doesn't add up to the figure. Code: `app/Services/Chart/ChartQueries.php:480 (getRevenueQuery) ; app/Services/Chart/ChartQueries.php:377 (getPaymentChartQueryForAllCurrencies)`. Fix: Use one status list in both. _(from: basics)_

218. **Include Drafts raises the outstanding count but not the outstanding amount.** (not run) Drafts have balance 0, so SUM(balance) stays the same while COUNT(*) goes up, and the two figures disagree. Code: `app/Services/Chart/ChartQueries.php:402 (getOutstandingQuery)`. Fix: Sum amount for drafts (or leave drafts out of the count). _(from: basics)_

### Dropped as wrong or fixed

- Fixed: PaymentFailedMailer crashes when there is no payment hash and a teammate gets payment failure emails: it reads invitations on $invoice,... (fixed on v5-develop (7ba38fbc68): the loop no longer reads $invoice->invitations and the hash branch uses $invoice?->invitations?->first().)
- Fixed: When a late fee goes on a new invoice because the overdue one is locked, the reminder email is about the fee invoice, and the overdue... (fixed on v5-develop (1a00bb0701): addFeeToNewInvoice now calls setReminder on the overdue invoice. Emailing the fee invoice looks deliberate.)
- Fixed: A quote whose client confirmed optional items and then expired is stuck: you can't change Valid Until and the client can't restart. Only... (fixed on v5-develop (e79004b27d): due_date is no longer a locked field and the lock applies only to approved or converted quotes.)
- Fixed: Lock Invoices set to When Sent doesn't stop Calculate Taxes from changing a partly paid invoice. (fixed on v5-develop (1a00bb0701): isTaxImmutable now returns true when isLocked(), which counts partial for when_sent.)
- Fixed: Turning on Calculate Taxes for a US company can skip the lookup of the company's own address, and then no US sales tax is calculated,... (fixed on v5-develop (85441767c4): CompanySettingsSaver refreshes tax data when calculate_taxes turns on or address fields change, in one branch.)
- Fixed: Run Template on expenses always fails in v5.14.1: the job throws a TypeError, so no PDF is made and the app waits forever. Fixed on... (Fixed on v5-develop (6cc802d47e): TemplateService::$entity now allows Expense.)
- Fixed: ZUGFeRD and XRechnung files leave out the client's second address line. (Fixed on v5-develop (fb522d8d7d, PR #13548): setDocumentBuyerAddress now passes client->address2.)
- Fixed: A pay link (/client/pay/{key}: $payment_link, $payment_button, payment QR code) signs the contact in to the whole portal without the... (fixed on v5-develop: payInvoice now calls passwordResponse (85441767c4))
- Fixed: Restoring onto a different server skips the attached files inside the .zip. It downloads them from the old server's address instead, and... (fixed on v5-develop: storeImportedDocumentBytes falls back to the zip's documents/ copy (b24fcc3b23))
- Fixed: A scheduled report on Last 30 Days covers January 1 to today; profit and loss does the same for Last 7, 30 and 365 days. Fixed on... (fixed on v5-develop: last30_days added to BaseExport (c8031781fb) and last7_days/last30_days/last365_days to ProfitLoss (5ccbba6997))
- Fixed: Custom ranges on created_at reports drop the last day (clients, contacts, vendors, products, documents, activity, customer balance).... (fixed on v5-develop (c8031781fb); also BACKEND.md R18)
- Fixed: Profit and loss, accrual: all invoices in one currency are converted at one invoice's rate. Fixed on v5-develop, unreleased. (fixed on v5-develop: each invoice converted at its own rate in P&L and User Sales (5ccbba6997))
- Fixed: Aged Receivable Detailed: Age is positive for invoices that aren't due. Fixed on v5-develop, unreleased. (fixed on v5-develop: ARDetailReport no longer uses abs() (ca1bc42a76))
- Fixed: Privacy: emailing a purchase order that has a client on it copies the CLIENT's CC Only contacts, so they see your costs, and leaves out... (fixed on v5-develop: EmailDefaults::setCc uses the vendor's CC contacts for purchase orders (4fb258474a))
- Not a bug: The reason an OIDC sign-in failed is dropped unless EXPANDED_LOGGING is on (nlog is the project's debug log and is off by default by design; the user still gets 'OIDC sign-in failed.' and EXPANDED_LOGGING shows the reason.)
- Not a bug: Failed jobs aren't stored by default, so queue:retry has nothing to run and the health check always shows 0 failed jobs. (QUEUE_FAILED_DRIVER=null is a deliberate default (SystemHealth.php:134 comments on it); a design choice, not broken code.)
- Not a bug: The verifyTwoFactor docblock says the TOTP check covers passkey sign-in too, but apiLogin skips it for passkeys. Either the doc is... (Only the docblock is wrong: a passkey is itself a second factor, so skipping TOTP for it is reasonable. Code-comment nit.)
- Not a bug: A user locked with company_user.is_locked gets 'User access locked' (403), but no app can set or clear the lock, and Web shows only the... (company_user.is_locked is only set by the Pancake import or the attach API; no unlock control is a missing feature, and Web's generic 403 text is already noted in BACKEND.md 'Error messages' client status (app-gaps.md).)
- Not a bug: Statics::company($locale) ignores its $locale argument. Names come from whatever locale the Locale middleware or User::getLocale set. In... (Unused $locale argument and unused $data['static'] are code nits; callers already run under the user's locale, no visible effect.)
- Not a bug: The overdue task filter includes invoiced tasks. (Overdue is a due-date filter; statuses combine with AND, so overdue plus uninvoiced gives the narrower list.)
- Not a bug: Last save wins, silently: a change made offline can replace what a teammate saved in the meantime. The app's 'Conflicting changes'... (No optimistic locking on updates is a missing server feature, not a defect.)
- Not a bug: A signed invoice's stored PDF is the unsigned render. Only quotes and purchase orders serve the DocuNinja-signed file. (Looks deliberate: an invoice changes after signing (payments, status), and the signed copy is kept as a document and attached separately as -signed.pdf. Same on v5-develop.)
- Not a bug: Designs and templates with Twig errors save without any check; the error appears only in the preview. (Missing feature (no Twig lint on design save); the preview already shows the error.)
- Not a bug: Rules have no explicit order. credit_rules() and debit_rules() don't call orderBy, so 'oldest rule wins' depends on the database's... (no orderBy, but rows come back in primary key order (creation order); no user-visible effect)
- Not a bug: A custom label row left empty prints as a blank label on PDFs and in emails instead of falling back to the standard word. (a blank label override is a valid way to hide a label; falling back would break that. The new app drops blank rows itself)
- Not a bug: A custom switch field on a client prints a bare 'No' in the client details for every client where nobody set it. (an unset switch is off, so 'No' is its value; custom field values print without labels for every field type)
- Not a bug: Webhook retries: a 5xx answer is logged and never retried, but other unexpected exceptions retry. The two may be the wrong way round: a... (deliberate: the 5xx branch logs 'no retry attempted'; retrying 5xx is a design choice to raise, not a defect)
- Wrong: BaseDriver::createPayment calls confirmGatewayFee before its duplicate transaction_reference check. A repeated webhook or callback can... (ConfirmGatewayFee is idempotent per payment hash (skips when a line with that hash exists), so a repeated webhook doesn't add the fee twice.)
- Wrong: A surcharge with Charge taxes on isn't taxed when the invoice has taxes only on its lines, and nothing tells the user. (v5.14.1 taxes the surcharge from the first line's tax categories when the invoice has no invoice-level tax (InvoiceItemSum::applyTaxedSurchargeTaxes, HarvestsSurchargeTaxCategories).)
- Wrong: Cancel on an archived invoice does nothing and returns success. (ActionInvoiceRequest and BulkInvoiceRequest both answer 422 'This invoice cannot be cancelled' when invoiceCancellable is false.)
- Wrong: delivery_note_design_id is a list value, not a key, in $free_plan_casts, so it may not be kept on the Free plan. I didn't trace the filter. (CompanySettings.php:929 is in $string_casts, not $free_plan_casts (828-912); no design id is a Free setting.)
- Wrong: Marking an invoice sent through a save with ?mark_sent=true never sends the Peppol (or VeriFactu) e-invoice: TriggeredActions calls... (mark_sent sets $this->updated = true, and TriggeredActions::run ends with sendEvent(EVENT_SENT_INVOICE) at line 110, which dispatches SendEDocument.)
- Wrong: Expense::stringStatus puts Paid before Invoiced and Pending, and Archived last, unlike both apps. (Expense::stringStatus has no caller at v5.14.1: exports and templates don't use it, so no screen, file or template shows a different status)

### Already in BACKEND.md

- .env.example ships UPDATE_SECRET=secret, and an empty UPDATE_SECRET matches /update?secret= (BACKEND.md 'Found writing the user guide' #1 (/update with empty UPDATE_SECRET, sample value 'secret').)
- Setup and the health check accept PHP 8.1, but the release refuses to run below 8.2 (BACKEND.md 'Error messages found writing the user guide' #1 (health check accepts PHP 8.1).)
- SchedulerCheck runs migrate and clears the config, route and view caches every night on self-hosted servers, so... (BACKEND.md 'Found in the user guide's final plan review' #1 (SchedulerCheck compares version with a path).)
- is_scheduler_running is never set back to false, so the cron warning never returns after cron stops (BACKEND.md 'Error messages found writing the user guide' #2 (is_scheduler_running never reset).)
- The quota email says the limit resets at 23:00 UTC; the job runs at 23:30. (BACKEND.md 'Error messages found writing the user guide' #12 (quota email says 23:00, job runs 23:30).)
- An SMTP failure on a self-hosted server leaves the invoice marked Sent, with no retry and no message to the user.... (BACKEND.md 'Error messages found writing the user guide' #4 (self-hosted SMTP failures are silent).)
- BaseDriver::processUnsuccessfulTransaction logs every gateway's failure as PayTrace, so Square and Eway declines... (BACKEND.md 'Error messages found writing the user guide' #12 (every gateway failure logged as TYPE_PAYTRACE).)
- The Docker sample .env sets APP_URL=http://localhost:8012, but docker-compose.yml publishes port 80 (BACKEND.md 'Found writing the user guide' #6 (Docker sample APP_URL port 8012 vs published port 80).)
- Arithmetic on a date-range keyword prints a bare number: :MONTH_AFTER+1 gives 8. (BACKEND 'Reserved date keywords': :*_BEFORE/_AFTER±n still render a bare number.)
- Reminders turned on later don't reach invoices already sent: a settings save doesn't rework the dates.... (BACKEND 'Found writing the user guide' 4 (reminders turned on later; UpdateReminders not dispatched). Quotes are the same gap.)
- Deleting the invoice of an archived quote leaves the quote Converted and linked to the deleted invoice, so it can't... (BACKEND 'Quotes: what converting and sending one leaves behind' 2.)
- Restoring a client archived for months makes its active recurring invoice catch up: one invoice per missed date, on... (BACKEND 'Tasks, projects and archives' 7.)
- Deleting an invoice doesn't release its archived tasks or expenses: they stay marked as invoiced. (BACKEND 'Tasks, projects and archives' 3.)
- The portal's invoice link on a task is meant to be hidden for draft, cancelled or deleted invoices, but the... (BACKEND 'Tasks, projects and archives' 6.)
- Search covers no payments or products, and without Elasticsearch no quotes, expenses, credits, vendors or tasks either. (BACKEND 'Global search' 1 covers the fallback (clients, invoices, projects only); no payments or products in search is a feature gap.)
- Update Tax Details silently does nothing on a self-hosted server without a white-label license. (BACKEND 'Plan gates and settings' 10 (updateTaxData uses isPaid()).)
- Visual designs never print task lines. This is already in the app's BACKEND.md; listed because users lose billed... (BACKEND.md, Visual designer: five renderer gaps, item 1 (no tasks-table renderer).)
- A failed Run Template is silent: the preview endpoint keeps answering 409 'Still working' after the job has failed,... (BACKEND.md, Run Template, item 2 (a failed job looks exactly like a running one).)
- The is_expense_billed option of the profit and loss report does nothing. Expenses are always counted by expense date. (BACKEND.md section R (Reports), row R7: P&L never reads include_tax or is_expense_billed)
- The Paid expense filter also returns expenses whose transaction_reference is an empty string. (BACKEND.md 'Expenses: filters and ids' item 1 (client_status=paid with transaction_reference ''))
- An expense's exchange rate is the latest one, not the bill date's: CurrencyApi::exchangeRate accepts a date but... (BACKEND.md 'Payments: receipts and rates' item 4: CurrencyApi::exchangeRate ignores the date (same fix covers expenses))
- Task report rows repeat the task's whole duration on each time entry, so a sum of Duration is too high in Web. (BACKEND.md section R, row R15: every task entry row carries the whole task.duration)
- A vendor's portal upload without the documents feature (any hosted plan below Enterprise) is dropped, but the vendor... (BACKEND.md 'Plan gates and settings found planning the user guide' item 9 (portal uploads dropped without the documents feature))

## Found verifying the user guide's app bug list — **O (found 2026-12-17 checking bugs-app.md against v5-develop; read, not probed)**

Each was confirmed in the server source while fixing the app side (the app no longer offers the broken action, or shows it read-only).

### France e-reporting switch can't stay on
- Server: `app/Http/Requests/Company/UpdateCompanyRequest.php:147-148` forces `france_reporting_enabled` to false on every company save (`FRREPORTING:: - force false`); its validation is commented out (`:109-125`). Also on v5-develop.
- What happens: the switch, shown in both the web app (`FranceReporting.tsx`) and the new apps, turns itself back off after a save.
- Ask: either honour the flag, or remove the switch from both clients until France e-reporting ships.

### Entity tags variables are mocked for the preview but never defined on a real PDF
- Server: app/Utils/HtmlEngine.php:713/:737 define only $product.tags and $task.tags; app/Utils/VendorHtmlEngine.php:384 only $product.tags; app/Services/Pdf/PdfMock.php:333-525 mocks $client.tags, $company.tags, $invoice.tags, $quote.tags, $credit.tags, $vendor.tags, $purchase_order.tags (added in 48a159ea19, with tests/Pdf/PdfmockTest.php).
- What happens: a design that uses them previews correctly but the real PDF prints the shorter variable's value plus ".tags" (for example "Acme Corp.tags", since $client is defined at HtmlEngine.php:576). The app stopped offering them (commit 15f40ec66).
- Ask: define these in HtmlEngine / VendorHtmlEngine (tag names joined, as MakesInvoiceValues::formatTagsForDisplay does for lines), or drop them from PdfMock.

### A restore of a deleted payment answers 200 and changes nothing
- Server: app/Repositories/PaymentRepository.php:404-411 (restore returns early when is_deleted); PaymentController bulk then returns the payment unchanged with 200.
- What happens: a client that sends restore for a deleted payment is told it worked. The app no longer offers it (commit 19e9639b3 (+ 31c061481, the payment detail screen test)), but the API gives no signal.
- Ask: answer 400/422 ("a deleted payment can't be restored") instead of a silent 200, as BulkInvoiceRequest does for invoices.

### Bulk quote actions drop a refusal
- Server: app/Http/Controllers/QuoteController.php:653-657 (bulk runs performAction per quote and ignores its response); :786-789 (approve answers 400 quote_unapprovable for any status other than draft or sent, which includes an expired quote, status -1).
- What happens: a bulk approve of an expired quote answers 200 with the unchanged quote, so a client can't tell it was refused. The app no longer offers it (commit 3bba27b7d).
- Ask: validate in BulkActionQuoteRequest (as BulkInvoiceRequest does for cancel / restore), or collect refusals and answer 422.

### QuickBooks settings: `with()` cannot clear the income account and drops most sync directions
- **Server:** `app/DataMapper/QuickbooksSettings.php:87-110` (`with`).
- **What happens:** the income account is set with `$changes['qb_income_account_id'] ?? $stored`, so a null (React's blank choice, `QuickBooksDetails.tsx:108-111`) keeps the old account. An empty string is stored, and `QuickbooksService::getIncomeAccountId` (`:679`) then hands it to `QbProduct` as an empty `IncomeAccountRef`. The vendor, quote, sales, purchase order, expense and expense category directions, and the default taxable / exempt codes, are dropped without an error.
- **Ask:** treat an explicit null as "use the first income account" (as `companySync` does). Either keep the other directions or refuse them with a 422.

### France e-reporting is forced off on every company save
- **Server:** `app/Http/Requests/Company/UpdateCompanyRequest.php:147-148` (`FRREPORTING:: - force false`), with the validation and normalisation commented out (`:109-125`, `:150-157`).
- **What happens:** for a French PEPPOL company, Web and the app both show the E-Reporting switch. It saves as on and comes back off with no message.
- **Ask:** when will this be turned back on, and until then should both apps hide the switch?

### A task can't be saved with the invoice it is on unless its client matches
- **Server:** `app/Http/Requests/Request.php:103` (`invoice_id`), run by `UpdateTaskRequest` through `globalRules`. Read 2026-12-23, not probed.
- **What happens:** with Lock Invoiced Tasks off, a client that sends the whole task back (React does) gets a 422 on `invoice_id` when the task has no client, or one that isn't the invoice's. A task with no client can be invoiced, so its status can't be changed afterwards. The app leaves `invoice_id` out of these updates.
- **Ask:** on an update, accept the `invoice_id` the task already has.

### A tax set on the whole invoice makes an invalid ZUGFeRD / XRechnung file (BR-CO-14)
- **Server:** `app/Services/EDocument/Standards/ZugferdEDocument.php` (`invoiceLineTradeTaxClassification`, `reconcileDocumentTaxAmountsToTarget`), v5.14.1 and v5-develop. Read 2026-12-23, not run; reported on the forum (topic 23720).
- **What happens:** the VAT breakdown is built from each line's own `tax_name1` / `tax_rate1`. A line with none is exempt (E, 0%), even when the invoice itself carries the tax (`invoice.tax_rate1`), so the breakdown says 0.00 while the total tax says 18.62. The correction after it gives up above 1.00, and with no taxed group. The validator refuses the file with BR-CO-14. The tests set the tax on the line only.
- **Ask:** use the invoice's own tax for a line that has none, on the line and in the breakdown, with a test for a tax set on the invoice.

### Services to an EU business are K on Peppol and AE on ZUGFeRD / XRechnung
- **Server:** `app/Services/EDocument/Standards/Peppol/PeppolTaxCalculator.php` (`getExemptionReasonMetadataForItem`) against `ZugferdEDocument::invoiceLineTradeTaxClassification` (since `531d336a79`). Read 2026-12-23, not run.
- **What happens:** for a 0% line to a business in another EU country, ZUGFeRD tells goods (K) from services and digital products (AE). Peppol gives K, intra-community supply, for both, unless the line's category is Reverse Charge.
- **Ask:** the same split on Peppol. The line's own tax category also stays Services or Physical Goods in both apps, which a German user (2026-12-23) read as the switch not having happened.
