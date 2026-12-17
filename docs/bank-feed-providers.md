# Bank-feed providers

Companion to CLAUDE.md § Architecture — at a glance. How the app connects a bank account through
Yodlee, GoCardless (Nordigen) or Enable Banking: which providers a server offers, what each one
differs in, how the browser round-trip works on every platform, and how the app learns the result.
Server-side asks are in `BACKEND.md` § Enable Banking.

## Every per-provider value lives in one table

`BankFeedProvider` (`lib/data/models/domain/bank_feed_provider.dart`) holds, per provider, the
`integration_type` the server stores, the `one_time_token` context its connect page checks, the
connect page's path, the translation keys of its name and its "Regions: …" line, and `fromWire`,
which reads an `integration_type` or the server's fallback `provider_name` (`EnableBanking`) in any
case. Labels (`labelKeyForProvider`), the connect URL (`connectUrl`), reconnect (`bankReconnectArgs`)
and the shared provider label (`bankProviderLabel`) all derive from it.

The `kBankIntegration*` names stay `const` strings, because `case` labels and test fixtures use
them; the enum is built from them, and `bank_account.dart` re-exports them.

Before the table, `connectBankUrl` sent every context that wasn't `yodlee` to `/nordigen/connect`,
and `bankReconnectArgs` threw on anything it didn't know — so the day a server shipped Enable
Banking, a reconnect toasted "An error occurred" and a self-hosted Connect opened Nordigen's page.

| Provider | `integration_type` | Token context | Connect page | Offered on |
|---|---|---|---|---|
| Yodlee | `YODLEE` | `yodlee` | `/yodlee/onboard/{hash}` | hosted |
| GoCardless | `NORDIGEN` | `nordigen` | `/nordigen/connect/{hash}` | hosted; self-hosted unless `nordigen_enabled` is false |
| Enable Banking | `ENABLEBANKING` | `enablebanking` | `/enablebanking/connect/{hash}` | self-hosted with `enablebanking_enabled` |

Enable Banking came with invoiceninja/invoiceninja#11988 (open at the time of writing; React's side
is invoiceninja/ui#3477). Its free tier covers a business's own accounts, which is why it is a
self-hosted provider.

## Which providers a server offers

`availableBankFeedProviders` (`lib/domain/bank_feed_providers.dart`) is the only place that decides.

- **Hosted** offers Yodlee and GoCardless and ignores the account flags — React's PR keeps hosted
  unchanged, and the server only allows Enable Banking on hosted for an enterprise account on a
  server that has its credentials, which invoicing.co does not plan to have.
- **Self-hosted** offers what `AccountTransformer` says the server has credentials for:
  `nordigen_enabled` (on `v5-develop` since v5.8.10, January 2024) and `enablebanking_enabled`.
- **`nordigen_enabled` is nullable on purpose.** A server older than v5.8.10 omits it, and reading
  that as false would take Connect away from servers where GoCardless works today. Null means
  "unknown, offer it as before". `enablebanking_enabled` is nullable too, but absent is never
  offered: no server without the PR can serve Enable Banking. Null says the server has never heard
  of it, which the explanation below uses.

Both flags ride the account envelope into `AuthSession` like `has_iap_plan`: the freezed field, the
`features_json` blob it persists in, and `_accountFromRow`, which reads them with a type check, never
a cast, so a bad stored value defaults instead of throwing out of the restore.

Plan gating is not decided here: Connect, Refresh and the per-row chip stay behind
`canConnectBankFeeds`, which self-hosted always has. On hosted it is the paid Enterprise slug
(`isEnterprisePlan`), **not** the trial-aware `hasEnterpriseAccess`: `NordigenController`'s connect
page and the nightly `BankTransactionSync` (Yodlee and GoCardless) want `isEnterprisePaidClient()`,
and a hosted trial is a Pro trial, so a trial's GoCardless connect was refused and no trial account
ever synced. React's Bank Accounts screen checks `enterprisePlan()`. The banner is
`PlanGateLevel.enterprisePaid`, so a trial is told why. Pinned by `bank_feed_providers_test`.

- **One provider** opens directly, as self-hosted always did.
- **Several** open a choice: each provider's name with its regions beneath (what a user actually
  picks by), and an open-in-new mark because the choice leaves for the browser. With GoCardless and
  Enable Banking both offered, a last line suggests trying the other for a bank the first doesn't list.
- **None** (self-hosted with neither key) opens an explanation — "No bank account provider is
  configured", with the server's own help lines — instead of a connect page that can only fail. The
  Enable Banking line shows only where the server sends `enablebanking_enabled` at all: 5.14.1 and
  `v5-develop` don't, and no key added to them can make it work, so a self-hoster was sent looking
  for one (`showBankProviderNotConfiguredDialog`).
  A self-hosted user is usually the admin who can add the credentials. The per-row Connect chip
  hides in that state (its rule: hidden, not disabled); the ⋮ item stays, since it is where the
  explanation lives.

## A web build opens the tab from the tap, before the token request

`window.open` after an `await` is blocked once the browser's allowance for the tap runs out (about
five seconds in Chrome, one in Safari — the same mechanism as `docs/docuninja.md` § On the web a
builder opened after an await is a toast button). url_launcher opens with `noopener`, so it reports
success either way and the click just does nothing.

So on web, `startBankConnect` opens an empty tab (`openPendingBrowserTab`,
`lib/ui/core/utils/pending_browser_tab.dart`) as soon as the provider is known — from the menu tap,
or from the dialog option's tap: `Navigator.pop` completes synchronously, so the `await showDialog`
continuation still runs inside that pointer event — and only then asks for the token (with a 20 s
timeout, not the client's 60 s). When the hash arrives:

- the tab is still open → `opener` cleared, then pointed at the connect page (opened without
  `noopener`, since that returns no handle; `about:blank` is same-origin until it navigates);
- the user closed it meanwhile → nothing is opened, watched or said;
- any other exit (an error, a refused token) → the tab is closed, so no blank tab is left behind;
- the browser refused even the tap's tab → a toast that stays until dismissed offers the page on an
  **Open** button, a fresh activation (the token behind it lasts an hour).

Native builds launch the system browser after the token, as before (`launchExternalUri`). A second
tap while a connect is in flight mints nothing.

## The app confirms the result itself when the user comes back

The server's connect pages never return to this app. A client without `X-REACT` — every Flutter
build — is redirected to `APP_URL` with `?action=…_connect&status=…`: on a phone that is a browser
tab on the server root, and on a self-hosted server whose `APP_URL` serves this web app it boots a
second copy in a new tab. Reading that query in the new tab would confirm in the wrong place.

So `BankConnectReturnWatch` (`lib/ui/features/bank_accounts/widgets/bank_connect_return_watch.dart`)
watches for the app's own return:

- A **baseline** is read from the store right after the token arrives, before the browser opens:
  the ids of linked accounts, and of accounts that need reconnecting.
- Then **every** `resumed`, for up to 30 minutes, re-reads `GET /bank_integrations` and compares.
  There is no "away for N seconds" rule: the browser can take focus before the launch call returns
  (macOS) or before the watch starts at all (the web tab), so a leave edge can't be relied on. The
  check is single-flight — a browser round-trip produces a burst of resumes — and the comparison
  runs even when the refresh fails, since the resume `/refresh` delta re-sends every bank
  integration anyway (it is skipped only inside `kMinRefreshGap`, and says nothing).
- A **new linked account** → "Bank accounts connected successfully" with **View**; a **baseline
  reconnect account now healthy** → "Bank connection renewed". Either carries "New transactions
  arrive within about an hour." when GoCardless or Enable Banking is involved, whose servers dispatch
  the first sync an hour after the connect; Yodlee's runs at once. The watch ends *before* it toasts,
  so a second resume can't toast again, and the "finish in your browser" toast goes with it.
- A result found while the **app lock** is up waits for it to lift (the soft lock can engage on that
  same resume and would bury the toast), and is dropped if the session changed meanwhile.
- The watch **ends** at its first result, after 30 minutes, or when the session goes or moves to
  another company or user — listened to, not checked on resume, or signing out and back in within
  the window would revive it. One watch at a time; a new connect replaces it.

It never calls upstream `refresh_accounts`: on Enable Banking that runs two upstream calls per
account before its throttle check, against the bank's PSD2 allowance of about four unattended reads
a day (`BACKEND.md` § Enable Banking).

## Enable Banking's wire values read as words

- `bank_account_type` is Enable Banking's ISO 20022 `cash_account_type` — `CACC` (the PR's default),
  `SVGS`, `CARD`, `CASH`, `LOAN`, `OTHR` — mapped in `labelKeyForAccountType` to Checking, Savings,
  Credit Card, Cash, Loan and Other. None collides with Yodlee's containers or Nordigen's `bank`.
- `bank_account_status` goes through `labelKeyForBankStatus`: `READY` / `ACTIVE` → Active, and the
  terminal `EXPIRED`, `REVOKED`, `CLOSED`, `CANCELLED`, `INVALID` as words; an unknown status shows
  as sent. Enable Banking leaves the status blank from the connect until its first sync, an hour
  later — the hour the account has a balance and no transactions — so a connected Enable Banking
  account with a blank status reads "Waiting for first sync". Only its connect leaves the status
  blank, so a blank Yodlee or GoCardless status still shows no row.
- `provider_name` is "<bank> <country>" ("ING NL"), or `EnableBanking` when the session named no
  bank; `bankProviderLabel` passes a bank's name through and translates a provider's own name, and
  the record header leaves it out when it is only the provider's name, which the next segment says.
- An `EXPIRED` account's reconnect banner says the bank's permission expired and that banks ask for
  it every 90 to 180 days, rather than "Connection lost": it is a planned renewal, not a fault.
- A reconnect re-picks the bank on the server's page — its connect request ignores
  `institution_id`, and the "finish in your browser" toast names the bank to choose again.
- Descriptions arrive as remittance lines joined with real newlines; one-line surfaces show them
  joined with ` · ` (`oneLine`, `lib/utils/search_fold.dart`), and the transaction's Details card
  keeps the lines as sent.
