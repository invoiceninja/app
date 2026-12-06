# The AI assistant

Companion to CLAUDE.md § Architecture — at a glance. How the in-app AI
assistant works, and why each piece is where it is. The plan it was built from
is phased: phase 1 reads only; the three writes from the pitch (create an
invoice, mark paid, email) are phase 2 and go through an approval card.

## How it fits together

```
AssistantController (lib/app)       entry, panel open, one conversation per company
 └─ AssistantViewModel (ui)         the transcript the panel draws
     └─ AssistantLoop (domain)      model turns → tool calls → results → model
         ├─ AssistantModelPort      AssistantApiModelPort → AssistantApi → POST /api/v1/assistant/messages (202)
         │                            └─ AssistantTurnStream ← socket `assistant.turn` + GET /api/v1/assistant/turns/{id}
         ├─ AssistantToolPort       ClientPrefetchingToolPort → McpToolPort → McpClient → POST /api/v1/mcp
         └─ AssistantDevicePort     AssistantDeviceTools (lib/app) → a handler on this device
```

- The **server** (invoiceninja/invoiceninja#13549) holds the Anthropic key,
  adds the model, system prompt and tools to each turn, runs the turn in a
  queued job that relays the stream byte for byte over the user's socket
  channel (and into a cache the app can fetch), meters it and enforces
  consent and the switches. It never runs a tool.
- The **app** runs every tool call itself through the MCP endpoint, with the
  user's own token, or answers it on the device (§ Tools run on the device),
  so the assistant can see and do only what the user can, and a write can only
  happen after the user taps its card.
- Each request runs in a fresh `RequestScope` for the conversation's company:
  one sent after a company switch is refused, never sent with the other
  company's token (`company_switched`).

## Curated tools

The model sees 28 curated tools (`App\Services\Assistant\AssistantTools`),
not MCP's generic ones, whose compacted schemas lose every description and
enum. Six are run on the device (§ Tools run on the device); for the rest
`mapAssistantToolCall` (`lib/domain/assistant/assistant_tools.dart`)
validates a call's input and maps it to exactly one MCP `(tool, operation)`;
`checkMcpFloor` is a second, independent allowlist over the mapped call;
given the curated tool's name (the mapper and the write runner pass it) it
also pins that tool's one call, bulk action and `email_type` included, so
`email_invoices` (`email_type: invoice`) and `send_invoice_reminders`
(`reminder1-3`) can't stand in for each other, and `mark_invoices_sent`
(`mark_sent`, never an `email_type`) can't email. An email always names its
template when sent; only a reminder *proposal* may leave its level to the
card (`proposal: true`). A `clone_invoice` proposal is only the read of the
invoice it copies (`invoices.show`); what is sent is the `invoices.store`
the app builds from that read, whose keys the floor pins per tool (a copy's
are not a new invoice's). `create_invoice` and `create_quote` send the same
keys, each to its own document only.

- `test/domain/assistant/fixtures/tool_cases.json` pins the mapping and the
  refusals; `fixtures/server_tools.json` is the server's exported schemas, and
  `server_tools_test.dart` checks both directions: every input the mapper
  accepts fits the schema, and every value the schema allows, the mapper
  accepts. Re-export it when the server's definitions change (the command is
  in the test's header).
- Strict schemas can't say "at most 25" or "0 to 100", so the mapper does.
- `taintedValues` marks an email, URL (with or without a scheme, or an IPv4
  address with a port or path) or IBAN the user never typed — whatever its
  source. Text is read as a mail client reads it first: HTML entities
  (`decodeHtmlEntities`) and percent-encoding decoded, bidi and invisible
  characters dropped. Bare ASCII domains count only under an IANA top-level
  domain (`assistant_tlds.dart`, generated); letters are any script's, so
  `pay@bücher.de` is one address. An IBAN is read across any whitespace
  grouping, line breaks included; outside a change it must also have its
  country's registered length. A tool's free text with a bidi control is
  refused.

## Transcript

`AssistantTranscript` keeps every block as the JSON it arrived as and splices
them back unchanged (`RawJson`): thinking blocks are signed against the
conversation. Only `end_turn`, `tool_use` and `stop_sequence` turns are
stored; a refusal drops the user text that caused it and withholds the tool
results it followed. Every `tool_use` gets exactly one `tool_result`, before
any user text. Blank text blocks are dropped (the API refuses them on
replay; the server replays with `drop_block`).

## Result projection

Results are projected before the model sees them — the rule CLAUDE.md's one
assistant bullet leaves to this doc, as it leaves "the transcript is
append-only, with exactly one `tool_result` per `tool_use`" (§ Transcript):
CLAUDE.md is at its size cap, and both are enforced by the domain tests.

`AssistantResultProjector` decides what the model reads: an allowlist of
fields per entity (never portal links, keys, notes, custom values, contact
details), client names and currencies from this device's records, an 8 KB
cap, and per-currency totals only for a complete read — invoices without
cancelled, reversed or mixed-in drafts; payments that went through. A
complete read with no totals says "Do not total". A quote's numeric status
reads as a word (3 is Approved there, Partial on an invoice) and its due date
as `valid_until`; its `balance`, which nobody owes, is left out. Quotes of one
status are totalled whole, a mix without its drafts, rejected, cancelled and
expired ones. Under a result list the UI
draws those totals only when they cover every row shown
(`AssistantProjection.totalsCoverRows`), per currency, and only of what the
rows show: an invoice that owes nothing shows its amount, so the list has a
Balance when every row shows what is owed, a Total when every row shows its
amount, and none for a mix. Payments have none once one is refunded (a row
shows what was paid). Never a figure that silently leaves a cancelled or draft
row on screen out of it.

`AssistantResultRows` draws each invoice as the app's lists do: when it is
due and how late ("Due Oct 31, 2026 · 36 days late", "Due in 12 days") in the
company's format, and its status pill (`AssistantInvoiceRow` reads a projected
row the way `Invoice.isPastDueOn` reads an invoice). A draft or a closed
invoice shows its date, since the pill says the rest and no row carries the
day it was paid; a payment that came in reads "Paid Oct 2". The total sits
inside the list's border, under the amounts. A quote the client can still
accept says until when ("Valid until Dec 18, 2026 · expires in 12 days"), any
other its date, with the quote pill (`AssistantQuoteRow`). Amounts in the rows
and on the cards are in the app's money face (`moneyTextStyle`).

A client's currency is resolved on the device as the server does — its
own, its group's, the company's (`AssistantClientInfo.resolve`); a client
whose group this device doesn't hold has an unknown currency, so its rows
carry none and nothing is totalled ("currency unknown, do not total").
Every projected string is cleaned, since a client can rename itself in the
portal: control, bidi and invisible characters go, a one-line field (a
name, a number, a key) has its line breaks folded to spaces and is capped
at 100 characters, notes at 500, each cut marked `…`.

## Tools run on the device

Some questions are about the app, not the account's records, and only the app
can answer them: where a setting is, how to get to a screen. A tool of kind
`device` (`AssistantTool.isDevice`) is never an MCP call.
`mapAssistantDeviceCall` checks its input, the loop's `AssistantDevicePort`
runs it, and what comes back is an answer (§ Answers) or a sentence the model
can explain.

- **`AssistantDeviceTools`** (`lib/app`) runs each by its handler, for the
  conversation's company only: the company on screen is checked before *and*
  after, so a conversation that outlives a company switch learns nothing about
  the other company, and what a handler requests goes out in that company's
  `RequestScope`. One that throws, or takes over 75 s, is refused without its
  message.
- **Stop never waits for a tool.** A stopped reply answers every call it left
  open at once ("The user stopped the reply"), each exactly once; what a lookup
  finds later is dropped. A handler gets `stopped` so it can give up too. A
  reply the app interrupts (a phone put away) says that instead, and to call it
  again: nobody said no, and Retry reads it.
- **A handler that answers in the app's own words** reads them from the root
  navigator's context (`AssistantController.contextOf`, set by `main.dart` as
  for `DeepLinkRouter`); before the first frame it refuses.
- **What the server offers** is named in the availability it sends with each
  company (`tools`; none from an older server). The app suggests only what one
  of them can answer, that this build runs and this user may use
  (`AssistantController.offers`): the find-a-setting and report starters, the
  lines in What can the assistant do?, "Review my account". A tool
  this app doesn't know reads "Working…" while it is refused.

**`find_setting` and `open_screen`** (`lib/ui/features/assistant/tools/`)
answer with links, one tap each. Nothing opens by itself: a reply lands seconds
later, when the user may be in the middle of a form.

- `find_setting` is the app's own settings search (`searchSettings`, through
  the one scope the settings list and the command palette build,
  `settingsSearchScopeOf`), so it finds what they do, in the user's language or
  English, and links nothing they wouldn't: the three best. It forgives what a
  question puts around a setting's name (`findSettings`): filler words, a
  plural, two words no one page has ("payment reminders" is decided by
  "reminders", the rarer). It never says what a setting is set to.
- `open_screen` takes one of `AssistantScreen`'s names (the server's enum, and
  a test holds the two together), gated as the sidebar is.
- **What a user can't open is never linked, and the model is told why:** an
  admin's page, a module that is off (the link is then where it is turned on,
  for someone who may), a list they may not see, a company setting while they
  edit a client's. A user who may open a page but not save it (the server
  saves a company's settings only for an admin) still gets the link, and the
  model says who can change it. A page their plan lacks shows the plan's name,
  never an upgrade link. Nothing found: a link to Settings, and the model is
  asked to try one other word.
- A tap (`openAssistantLink`) asks about unsaved changes first (unless it is
  the page already on screen), gets the chat out of the way (docked, it stays),
  and flashes the field by the settings search's own reveal
  (docs/settings-screens.md). A page only the whole company has
  (`AssistantLink.companyOnly`) first leaves a client's or group's settings,
  which the user may have gone to since: it would change everybody's under that
  client's name. For the same reason no link to Modules is offered from there.

**`get_settings`** (`tools/company_settings_tool.dart`) says how the company is
set up, from what this device holds, to its admins and owners only. The model
names topics (`AssistantSettingsTopic`); what it can learn is
`kAssistantSettings`, one entry per setting: its place in the settings search's
catalog, whose gates decide whether it is shown, and how its value reads,
mostly by what a group's Overview already shows (`settingValueText`).

- **The list is what is sent to Anthropic, so it is short and pinned**
  (`assistant_company_settings_test` names each key). Nothing secret, no bank
  detail, nobody's address or email, no code; when in doubt, not there. Online
  payments are on or off, never through whom.
- **The company's own wording never leaves the device**
  (`AssistantSettingSpec.staysOnScreen`: terms and footers). It is drawn whole,
  and the model is told only that it is set. The scrub is no guard for it: a
  footer holds sort codes, account numbers and phones, and no pattern tells
  one from an order number.
- The values and the links are the company's, whatever the user is editing.

**`build_report`** (`tools/report_tool.dart`) runs one of the app's reports in
a `ReportsViewModel` nothing is drawn from (`ReportsViewModelFactory.headless`:
no remembered state read or written, no automatic run), asks the report engine
for its view and chart, and throws the view model away.

- **What can be asked is the report's own** (`assistant_reports.dart`): its
  ready-made views, its headline figures, its statuses, and any period where it
  has a date. Anything else is refused with what it does have
  (`assistantReportProblem`).
- **Figures are the engine's, in one currency.** What came in others is listed
  beside it, never added. With no status named, invoices are what was billed
  and payments what came in (`kAssistantReportDefaultStatus`), which the card
  says; the report's own default counts drafts, cancelled invoices and failed
  payments.
- **A client is one the app can name.** An id that is none would quietly be
  everybody's report; the id is looked up, fetched if need be, and its name is
  on the card.
- **Whose names the model hears.** A client's own name, never its contact's:
  the server calls a client or vendor without a name by its contact
  (`ClientPresenter::name`), so a group's label is sent only where this device
  holds one called that (`namesAmong`), and the client a report is narrowed to
  by `Client.name`, not `displayName`. Grouped by person or bank account (often
  its number), or not grouped at all (a task's description, a bank
  transaction's), no label is sent (`assistantReportNamesStayOnScreen`). The
  limit: a client whose own name *is* a person's is sent like any client's
  name, as `find_clients` sends it.
- **What a figure isn't is said**, on the card and to the model: payments are
  before refunds (`find_payments` totals are after), and a comparison that was
  asked for and couldn't be had.
- **Clients and products have no period**: theirs is `created_at`, so "client
  balances this year" would be this year's new clients'. Refused.
- **It ends.** Stop, or 68 seconds (finding its client included), disposes the
  view model, which stops the polling; too slow or failed, the answer is a link that opens the report as it
  was asked for and finishes it there. A report that is only a file is that
  link from the start.
- **Open full report** hands the arrangement over in memory
  (`ReportHandoffController`, docs/reports.md § The assistant's report); the
  result itself is already on disk, so the page shows it at once. **Save this
  view** is a tap of the user's on the report's own saved views: no change of
  the assistant's, so no card and no entry in the write log.
- `send_email` is always false, as in every report request.
- **Report requests are what the assistant causes that the Debug Panel
  captures**, with the feature check's counts (§ The account review). They go
  through the ordinary client, exactly as if the user had opened the report;
  they hold the report's filters, never the conversation.

## The account review

`review_account` and `feature_usage` (`tools/account_tools.dart`) answer with a
checklist the app draws; the model writes a sentence. Three pieces, so that
what is true, what it means and what to do about it are each in one place:

| Piece | Where |
|---|---|
| what is true: counts and sums, one query a list | `AssistantAccountReader` (`lib/data/services/assistant`), over the DAOs' own predicates |
| what it means: the checks, the suggestions, their order | `reviewAccount`, `suggestFeatures` (`assistant_account_review.dart`), pure |
| what to do: each finding's button | `assistantFindingLink`, `_fix` (`account_tools.dart`) |

A check is an `AssistantCheck` and its strings (`assistant_check_<id>`,
`assistant_finding_<id>`…; a test holds the two together). Its id is also what
the model is told and what "Not for me" is kept by, so it is never renamed.

- **Passed means there is nothing, not that nothing was seen.** A check passes
  only where a Sync has walked every list it reads to the end
  (`sync_state.last_full_sync_at`); otherwise it is *unproven*, counted on its
  own line ("5 checks found nothing on this device") and to the model as
  `checks_not_proven`, and the coverage note says what was looked at. A bounced
  email is never passed: what became of one is as old as its invoice's last
  sync. What comes with the company (settings, gateways, banks) and the outbox
  are always known.
- **A Sync isn't proof of what it leaves out.** Its lists are asked for
  `without_deleted_clients`, which on the server drops an *archived* client's
  records too (`QueryFilters`). The clients themselves are all synced, with
  their balances: a deleted one that owes keeps "unpaid invoices of deleted
  clients" from passing, an archived one that does the checks of invoices,
  quotes, payments and credits (`AssistantCheck.leavesOutArchived`).
- **The card never claims more than was checked.** "Everything looks good" and
  its green tick are only for a review with no unproven check left that a Sync
  could settle; else it is "Nothing found on this device". A check nothing ever
  proves (a bounced email) has no say in that, or nothing could look good.
- **A failed payment is nearly always a deleted one:** the server deletes it as
  it fails (`deletePayment()`, then `STATUS_FAILED`), so it is counted, and its
  list opened, deleted or not. One the client has since paid as much as, or owes
  nothing on, isn't counted. One the user deletes is cancelled instead.
- **An address the server made up is no address:** a blank contact's email is
  stored as a space, and a contact without one gets `…@example.com` on opening
  the portal (`isPortalPlaceholderEmail`).
- **Nobody is told about what they have no way to** (`AssistantCheck.about`):
  a list whose module is off or that they may not see, and, unless they are an
  admin, how the company is set up. Their permissions already decide which
  records this device has.
- **Everything that was counted is in the list a button opens**, which can hold
  more: the closest tab there is (old drafts open Drafts, clients with no email
  the ones who owe, or every client where one has only a draft). A deleted
  client's records are in neither, since the lists leave them out (their unpaid
  invoices are a finding of their own: nobody sees them any more). One record
  opens itself. `AssistantLink.list` carries the filters as the dashboard's
  "View all" does (`ListFilterIntent`).
- **How the company is set up is the user's to choose**, so a Setup finding has
  "Not for me" as a suggestion does: put away on this review and the next ones,
  under "1 thing isn't for you", with Show again. What is the same thing in both
  (online payments, reminders) is put away in both. Money at risk and
  housekeeping can't be.
- **Amounts are per currency, or none:** where this device can't tell every
  record's currency, the count alone is said. A schedule's are never added up
  (cycles differ).
- **Off reminders are a finding only with something overdue.** They are judged
  as `ReminderJob` does: `send_reminders`, a reminder enabled, and a paid plan
  on hosted; the company's own, not a client's or group's.
- **The words are calm.** What, how much, one line of why; never what the law
  or the tax office wants; never a plan sold.

**`feature_usage`** suggests only from evidence: the account's own count is in
the line under each. Absence can't be read from a device that may not hold
everything, so where it holds none of a record and isn't fully synced the
server is asked how many there are (`BaseEntityApi.count`, at most four
one-row requests, all at once, 8 s); unknown is not suggested. An account with
no invoices has "nothing to suggest yet", never praise. "Not for me" patches
`flutter_assistant.dismissed.<id>` (docs/user-settings-storage.md) and can be
taken back on the spot; where it can't be saved, it is put back.

**Not checked, because the device can't know:** an unverified email (the server
offers such a user no assistant), a mail setup that fails (the app learns of it
only from an email that didn't arrive), a recurring invoice that has *ended*
(nothing says when), one whose date has passed (as likely an old copy as a
server not running), and whether an expired quote was followed up by hand.

On a large account it is about 120 ms of SQLite on the database's own isolate,
and the app's holds no frame up for more than 12 ms in debug
(`assistant.account_review`, docs/performance-tracking.md).

## Answers

What the app draws in a reply besides rows of records is an `AssistantAnswer`,
one subclass and file per `kind` (`links`, `settings`, `report`, `findings`,
`cashflow`, `payers`, `breakdown`). Three entries make one: what the model may
read of it (`kAssistantAnswerFields`), its view, copy and announcement
(`kAssistantAnswerSpecs`), and what returns it: a device tool's handler, or, for
one read through MCP, the projector (`_answerOf`, by the *tool*: `get_invoice`
and `explain_invoice` are the same read). Tests hold the first two together.

- **It has the model's ref, not the model's markup.** An answer is placed by
  `[[results:rN]]` like any result. One the model didn't place is drawn under
  the words once the reply is whole (`assistantUnplacedAnswers`): of each tool's,
  what its last turn that found any came back with, so a second search replaces
  the first, two asked at once both show and a screen never replaces a setting;
  a place already linked is not linked again; "nothing found, here is Settings"
  (`isFallback`) only where nothing better was. So an answer shows whether or
  not the model cooperates, and a follow-up chip is never derived from one.
- **The model reads it through two gates** (`projectAnswer`), since an answer
  can hold the company's own free text: only the kind's listed fields, each one
  plain value (a map or a list in one would hold what nobody listed, so it is
  refused), and a string holding an email, a link or an IBAN becomes
  `(hidden)`, whole. A handler's refusal is scrubbed the same way. The 8 KB cap
  is the same; the app draws the answer whole however much of it was sent, so a
  long one is cut short for the model and never called partial. An answer with
  nothing to draw is never said to be on screen. Routes are never sent: they
  come from the app's registries only.
- **Copy** takes a line per row, **a screen reader** hears one sentence, and
  **Report this reply leaves answers out**: they show the user's own settings
  and figures, which support was not asked about.
- An answer worked out from this device's records says what it covers
  (§ Device coverage), on screen and to the model.

## What is expected, and who pays late

`cashflow_outlook` and `late_payers` are the server's own analytics
(`charts.cashflow_forecast`, `charts.client_payment_analytics`), for someone it
shows the dashboard to (an admin, or `view_dashboard`). Without `view_all` or
`edit_all` it counts only the invoices that user *created*, which the card says.

**The outlook** (`AssistantCashflowAnswer`):

- **It is an estimate, and the card says how it is made**, in as many words: each
  unpaid invoice is expected its client's average days to pay after its date (the
  company's average for a client who has paid none, 14 days for a company nobody
  has), and today once that has passed. Due dates play no part in it.
- **Asked for a day at a time, from yesterday.** Late money lands on the server's
  own day, which is behind this device's in Auckland: from today, all of it is
  left out. Weeks and months lose the last one when the range starts late in it.
  What falls on or before the later of the two days is "Expected by now".
- **The amounts, never the `weighted_*` ones**, which shrink what a client owes
  by how few invoices they have paid (under 30, whatever the rest).
- **What isn't owed is beside it, never in it:** recurring invoices still to be
  sent, open quotes, expenses dated ahead.
- In the company's currency, others converted by each invoice's own rate.

**Who pays late** (`AssistantPayersAnswer`): the clients who paid after the due
date, by the share of what they paid, with two paid invoices at least, the first
ten. One can be asked about by id, picked out on the device
(`McpCall.onlyClient`, never sent): not being among the ten is not paying on
time.

- **What happened, and nothing of what it says about anyone.** The server's
  `risk_score`, `risk_level` and `indicators` are never read, and no string here
  judges (a test looks).
- **Only paid invoices count**, by their *first* payment. Who hasn't paid at all
  isn't there, so the card says so and offers what is overdue.
- **Names are this device's**, fetched where it lacks one; the server's fall back
  to a contact's.
- Past about two thousand clients the answer outgrows MCP's megabyte, and the
  model is told there is too much to read (BACKEND.md).

## How a total is made up

`explain_invoice` and `explain_quote` read the document fresh and take its total
apart (`AssistantBreakdownAnswer`): items, their discounts, fees, the document's
discount, each tax, surcharges, the total; then, of an invoice that was sent,
what was paid and what is due. The app draws the steps, each with a bar from
where the sum stood to where it goes; the model explains only the odd one.

- **The server's total is the total.** The steps are `computeTotals`' (the
  oracle's cases check them, `totals_parity_test`); what they don't come to is a
  step of its own: **Rounding** for a little (a Swiss invoice to 0.05),
  **Adjustment** for more. The same between what was paid and what is owed.
- **Each step is rounded as it is shown**, so they add up on the screen: in yen a
  tax of 121.5 is a step of 122.
- A tax in the prices is "Includes VAT 20%", and adds nothing. One name at two
  rates has no rate. Gateway and late fees are lines nobody wrote, so they are
  steps of their own.
- A draft owes nothing yet, a cancelled or reversed invoice no more: said
  instead. A deposit is said to come first.
- Where the device can't tell the client's currency, the figures have none.
- **The model never reads** what was typed on a line, nor what the company calls
  a surcharge.

## Ask about this

A menu item on an invoice, a quote and a client (`askAssistantActionItem`), in
the record's ⋮ and its list row's; in neither bar, bulk menu nor editor (a tap
there would save the form first). **There is no such item wherever the assistant
isn't this user's to use** (`AssistantEntry.offersShortcut`), nor for a record
the server doesn't have yet.

It opens the assistant with the record attached (`AssistantViewModel.attach`):
the chip names it and the messages are about it, before the record on screen,
since a list's menu has none. The empty chat offers the record's starters
("Explain this total"); a conversation already under way goes on, with those
above the composer until something is said. Taking the chip away, New chat, or
going on to another record lets go of it; a list, or the record it was asked
over (an invoice in a client's own list), doesn't.

## Streaming

A reply is not the response to a request. Holding a PHP-FPM worker open for a
whole streamed reply didn't scale, so the server answers the turn's POST at
once and a queued job makes the one streaming call to Anthropic, broadcasting
its events on the user's existing socket channel and appending them to a
cache the app can read (agreed with the server maintainer on #13549).

- **Start.** `AssistantApi.send` posts the turn (`postJsonRaw`) and gets
  **202** `{turn_id, channel, event}`. Every refusal the server can decide
  before queueing — consent, plan, limits, `tools_changed`, `too_long`,
  `stream_in_progress`, the server's stream cap — still comes back on the
  POST, mapped by `AssistantRefusal.from` exactly as before. A 2xx without a
  `turn_id` (an older server answering with SSE) is a refusal, not a turn.
- **Messages.** Each socket message (event `assistant.turn` on
  `private-user-{account_key}-{user_id}`, the **user's own** account key —
  the one `routes/channels.php` authorizes — never the company's, which
  differs for a user invited from another account) is
  `{turn_id, seq, events, done}`:
  `seq` counts 1, 2, 3… per turn with no gaps, and `events` are the upstream
  `{event, data}` pairs with `data` the raw JSON text of the SSE data line —
  never re-encoded, so thinking signatures and tool input arrive byte for
  byte. A turn sent upstream starts with an empty **started** message
  (`seq` 1, `events: []`): the job picked it up and is asking Anthropic. A
  message too big for the socket arrives as
  `{events: [], overflow: true}` and is fetched. The last has `done: true`
  and a `status`.
- **Fetch.** `GET /assistant/turns/{id}?after={seq}` returns every stored
  message after `seq` (overflow ones with their events) and `done`; 404
  `turn_not_found` for an expired turn or another user's.
- **Stop.** `DELETE /assistant/turns/{id}` (204; 404 when already gone). The
  job ends the turn `cancelled`.

`AssistantTurnStream` (`lib/data/services/assistant/assistant_turn_stream.dart`)
is one turn as the loop's `AssistantModelStream`:

- It merges socket messages and fetched ones **by `seq`**: a duplicate is
  dropped; a gap, or an overflow message, is fetched `after` the last
  contiguous one. A fetched copy replaces an overflow placeholder.
- It **polls** the fetch every 1 s when there is no socket (self-hosted, the
  channel not joined, the connection down) — then until the turn ends — and
  when no message arrives within 4 s of the 202 or after 10 s of silence
  mid-turn (the wait for the reply's first byte is often one). A socket
  message that lands meanwhile is merged, and one that leaves no gap hands
  the turn back to the socket: the poll stops and the silence watch re-arms,
  so a turn that fell back once doesn't poll to its end. A fetch that fails on the
  link, a 429 or a 5xx is tried again on the next poll; anything else (404,
  the session ending, a company switch) interrupts the turn. All timings are
  `AssistantTurnTimings`, injectable for tests.
- **How it ends** is the last message's `status`: `completed` and `cancelled`
  close the stream; `refused` (upstream answered non-200 before streaming)
  fails it with `AssistantModelRefused(error_type, retryAfter)`, which the
  loop reads exactly as a refused POST (an unnamed reason is
  `upstream_unavailable`, as an unreadable 502–504 was); `failed` and
  `replaced` fail it with `AssistantTurnInterrupted`, which the loop reads as
  interrupted. So does a turn still open after **200 s**, which is also
  stopped on the server.
- **Stop** (`cancel`) ends the stream at once and sends the DELETE, best
  effort. Every request runs in the conversation company's `RequestScope`,
  so after a company switch the DELETE is refused before it is sent
  (`ApiClient` sends only with the live company's token, and the server
  finds a turn only for its own company): that turn runs to its end, billed.
- **Socket wiring.** `RealtimeService` implements `AssistantTurnSocket`: it
  decodes user-channel events named `assistant.turn` onto `assistantTurns`
  (and, like the download notice, never schedules the `/refresh` doorbell —
  docs/realtime-updates.md), and `carries(channel)` says whether the channel
  the 202 named is the user channel and joined right now; if not, the turn is
  polled from the start. The port listens **before** the POST
  (`AssistantTurnInbox`), since a fast turn's first messages can beat the 202
  back, and drops other turns' messages by `turn_id`.

`AssistantStreamAssembler` then rebuilds each content block from the events,
exactly as it did from the SSE body; a turn is stored only after
`message_stop`. Tests: `assistant_turn_stream_test.dart` (socket only,
polling, back to the socket after polling, gaps / duplicates / overflow,
each ending, deadline, stop, other turns), `assistant_api_test.dart`,
`assistant_ports_test.dart` and
`realtime_service_test.dart`. Widget and controller tests script a turn as
an SSE body through `test/_assistant_turn_harness.dart`, which serves it as a
202 plus a fetch.

## ViewModel

`AssistantViewModel` turns `AssistantLoopEvent`s into items: the user's
messages, and each reply with its streamed text, tool rows and result sets
(by `[[results:rN]]` ref). A run that ends any way but answered gets one
`AssistantNotice`, each one string of the copy deck (`assistant_*`). One that
leads nowhere (a refusal, off, the plan, an old app) offers **What can the
assistant do?**, as the panel's own off, plan and update states do.

**Small talk before a lookup is never shown.** The prompt asks for none, and
the reply holds a turn's first 80 characters back until it is known whether
the turn calls a tool (`AssistantToolsCalled`, once per turn, before any tool
runs), so "Checking." neither flashes by nor runs into the answer. Losing a
real sentence is worse than showing a "Checking.", so `isAssistantPreamble`
keeps anything with a figure or markup; on a turn that proposes a change, or
once the reply has read something, it drops only what reads as an announcement
("Let me look that up."); otherwise also any other short text, which such a
turn can hardly mean as an answer. What is kept is its own paragraph. The
transcript sent back to the model keeps every block.

**A link reads by what the app knows.** `recordLabel`: the rows this
conversation read, else this device's record (`AssistantDeviceRecords`: an
invoice's or a quote's number and client, a client's name, a payment's number,
a product's key), `…` while that is read. A record the device lacks is fetched once (lists
load page by page, so a client a reply links may never have been here); that
read is for the user's screen and never reaches the model. Failing all, the
words the model gave it (`[[invoice:id|0042]]`, cleaned), else "this invoice":
never the id, never a bare "Invoice". The `…` is only on screen: what is read
aloud, copied or reported takes the next of these instead.

**Follow-ups** (`assistantFollowUps`, `assistant_suggestions.dart`). Under the
newest reply, once it answered and nothing waits, up to three chips the app
derives, never the model, from what the reply *shows*: the rows of its result
lists, else the records it links, else the one record it read. A list that
isn't whole, or past a card's 25, offers nothing for all of it; a reminder
only for what is due; nothing the user may not do (`AssistantAbilities`: the
conversation's changes, the company's permissions, and on an e-invoicing
company no email, reminder or mark sent, since a row doesn't say whether its
invoice was filed). A tap sends the chip's
words as the user's message, and the normal card follows. A receipt has its
own (`receiptFollowUps`): a new invoice is emailed or marked sent, one marked
sent is emailed, until the user says something else. A new quote has none:
nothing the assistant does yet takes one further.

Because a suggestion's words count as the user's, the user must see all of
what a tap sends. A client can rename itself in the portal, and a number can
be made of its fields, so neither is quoted (`_quotable`) when it is over 40
characters, has a line break or any character that draws nothing, or holds an
email, link or IBAN (`sensitiveValuesIn`), which a tap would otherwise make
"typed by you", switching its warning off. A chip wraps rather than cut its
words short.

## Device coverage

An answer worked out on this device (the account review) says what it looked
at: `invoiceCoverage` counts the
invoices held and says whether that is all of them, which only a Sync that
walked the list to its end proves (`sync_state.last_full_sync_at`, as the list
totals read it), and `AssistantCoverageNote` is the line ("Checked 120
invoices on this device. Sync for a full check."), nothing once complete.

## Shell

- `AssistantSidebarRow` sits with Comments, Outbox and Settings, and shows
  only where `AssistantEntry.showsEntry`.
- Wide windows: the panel docks at the end edge from
  `Breakpoints.assistantDock` (1424) — the content's `MediaQuery` size shrinks
  by the panel, so no layout plans for space it doesn't have — and floats
  over the content as a sheet below that, which back and Esc close; the
  panel owns its safe-area insets. Docked and sheet share one widget tree —
  the back and Esc wrappers are always there and act only in a sheet — so
  crossing the breakpoint never rebuilds the panel. Phones open `AssistantPhonePage`, its own
  route, so the system back closes it; while it shows, the dock stays away
  (`isOnPage`), so one conversation never has two composers.
- What tapping the entry does follows its state (`openAssistantEntry`): an
  admin whose company hasn't turned it on goes to the opt-in page, a plan
  without it to the upgrade (the row shows a lock), otherwise the panel or
  the phone page. On a phone the dashboard's app bar carries the same entry
  (`AssistantAppBarButton`) beside Search — the drawer row alone is easy to
  miss.
- While the panel is closed, the row (and the phone icon) shows what the
  conversation is doing (`AssistantController.activity`): an accent dot
  while a change waits for approval, a neutral one while it works. The
  collapsed rail draws no trailing widget, so there the state rides on the
  row's count dot (a count of one, in the matching tone).
- The panel fades in over `kPaneRouteFade` (90 ms) when it opens; the
  content's width never animates.
- The Debug Panel's ✦ toggle shows the assistant on a self-hosted server,
  which it skips until phase 4.

## Composer

The composer is the one multi-line field that submits on Enter (an exception
to CLAUDE.md § Forms, which never submits from `maxLines > 1`): a chat is sent
line by line. On a hardware keyboard Enter sends and Shift+Enter is a new
line; on touch Enter is a new line and the button sends. The key handler
returns `ignored` while an IME composition is open, so Enter can still commit
a CJK composition. The send button sits in the field's `TextFieldTapRegion`
and focus returns to the field after sending, so the next keystrokes never
reach the list's shortcuts. Cmd/Ctrl+Enter in the composer approves the
newest waiting change — what its button's hint shows — but only from an
empty composer (a user typing "no, don't…" who sends by habit approves
nothing, and the text stays), never what emails a client, a mark paid
that sends a receipt included (it can't be unsent: its own button, or the
chord on the focused card, and its card shows no hint), and
only a card drawn from its data. It never sends the text while a change
waits (that would decline it). Neither Enter nor Space approves from a
focused button. What the user is typing lives on the
view model (`draft`), so it survives the panel being rebuilt; sending scrolls
to the newest message; each reply's row is keyed by its item, so a reply's
state (its announcement, a result set's Show all) is never another's; a
screen reader hears each reply once it is complete, with "Waiting for your
approval" when it proposed a change. On touch the records a reply links are
chips under it, not inline links; text direction follows each message's own
text. Offline, nothing can be sent or approved — the composer says so —
while the transcript stays readable and its records still open. A user with
more than one company sees the company's name under the panel's title: a
conversation belongs to one company.

The list is reversed — the newest message at the bottom, the list anchored
there — rather than the plan's "user message pinned to the top by a trailing
spacer": it follows a streaming reply with no measuring, and scrolling up
more than a little stops the following (a chip offers the way back: "Jump to
latest", or "Waiting for your approval · Review" while a card waits).
Scrolled up, the newest row's real height is measured (`_OnHeightChange`,
on every row so the tree never changes, reported only for the newest), and
whatever it grows by — a streaming reply, a card folding into its receipt —
is added to the offset, so what the user went back to read stays put. The
list's own extent is an estimate, which is why it isn't used for this.

The empty state offers at most four starters (`assistantStarters`): what is
overdue with its real figures ("3 invoices overdue · $9,840. Chase them?", the
biggest currency's, from Drift by the Overdue tab's own predicate, less those
whose client or its group isn't on this device, which may be in any currency:
with nothing else overdue, the fixed question), "Create an
invoice for…" with changes on and the permission, which fills the composer
for the user to finish rather than sending, and one question a day to
discover (where a setting is, on a server that can say); "Review my account"
waits for a server that offers `review_account`, as "Revenue by client this
year" and "What else could help me?", two of the questions to discover, do for
`build_report` and `feature_usage`, and as the outlook's and late payers' do for
theirs. They
are the fixed ones until the figures land, which the empty chat reads each
time it appears (`refreshStarters`). On an invoice or a client they are that
record's ("Explain this total", "What has Acme paid this year?", "Remind
Acme about this invoice"), and go with the record on screen. The chip above
the composer names that record ("Invoice 0042 · Acme"); dismissed, neither
the record nor its starters are offered. With changes on the empty state says
so ("Nothing changes until you approve it"). The ⋮
menu's **What can the assistant do?** says what this conversation can read,
change (only with changes on) and never do. A model's `` `code` `` reads in
the mono face, its `- ` lists as bullets, `**bold**` as bold; nothing else
of markdown is rendered (no links, images or HTML). A spent allowance names
the local time it resets (`Retry-After`), today's or tomorrow's.

Nothing the user says to the assistant, and nothing it reads, reaches a log,
Sentry, the diagnostics log or the Debug Panel's request capture: the
assistant's code logs nothing, and it reaches the server only through
`ApiClient.postJsonRaw`, which records no bodies — "Report this reply"
included, through `SupportApi.sendMessageRaw` — and the socket logs an
event by its name, never its payload
(`test/lint/assistant_content_not_logged_test.dart`).

## Writes

Phase 2: the pitch's three changes — create an invoice, mark invoices paid,
email invoices — and the rest of `docs/ai-assistant-actions.md` as each is
built (send a reminder is the fourth, mark sent the fifth, duplicate an
invoice the sixth, create a quote the seventh). Off in every build until launch; the Debug Panel's
edit-note toggle (`Services.assistantWrites`) turns it on, starting a new
conversation — whether one makes changes is decided when it starts.

- **The loop never runs a write.** A write `tool_use` is validated and
  mapped, then waits in `AssistantLoop.pendingWrites`; its turn's reads run
  and their results are held. Each change settles one way: approved (run, and
  the model hears the outcome in a new reply), declined (no model call; the
  result rides with the next message), opened in the editor, or declined by
  a new message the user sends while it waits.
- **The card is re-checked at tap time, and only narrows.**
  `AssistantWriteService.run` reads the invoices again, re-plans
  (`planBulk`), logs the write with the server (`/assistant/writes`, which
  can refuse it: `write_disabled`), and sends what the approved card showed
  going ahead *and* still passes *and* still reads as the card showed it —
  never an invoice the card skipped or didn't list, nor one whose balance,
  status or recipients changed since (`assistant_skip_changed`). A card whose invoices could not be read can't be approved; a
  failed read is never taken as "deleted" (only the server's "no query
  results" is).
- **The answer is checked, invoice by invoice** (`settleBulk`): the bulk
  route answers 200 even when it silently skipped an invoice the user can't
  edit, and it lists only its first page (20) — an invoice missing from it
  is read again, never called skipped. After a lost answer an email is
  confirmed only where a draft is now sent; an invoice that was already
  sent reads the same either way, so it stays unknown.
- **A line discount is always stated.** The server's new invoice defaults
  to amount discounts (`InvoiceFactory`), so the mapper always sends
  `is_amount_discount`. A create card computes with the client's
  inclusive-tax mode and shows the client's own public notes, which the
  server puts over the request's (`Client::setCompanyDefaults`).
- **Mark paid mirrors the server's payable rule exactly**
  (`ActionsInvoice::invoicePayable`): one invoice failing it makes the server
  refuse the whole request.
- **On an e-invoicing company** (VeriFactu, Peppol, or a bound legal entity —
  over-approximated from the company) a draft is not marked paid (it would be
  sent without being filed), an invoice not yet filed is not emailed
  (every email files it), and a draft is not marked sent (`MarkSent` fires
  `EVENT_SENT_INVOICE`, which files it); the user sends it from the invoice
  screen.
- **Unsynced work is never raced.** An invoice with any outbox row — a failed
  one included — or named (`invoice_id`) in a queued payment or credit
  (`OutboxDao.unsyncedIdsAmong`), open in an editor, or with an unsaved draft,
  is skipped.
- **Taint is checked per string, strictly.** Each string of a change is
  scanned on its own (`assistantStringsIn`), never its JSON, whose escapes
  hid what followed a line break; in a change every delegated TLD counts,
  punycode included, a domain with a non-ASCII label counts under any
  top-level domain of two letters or more (any script), an IBAN of any
  country counts, and fullwidth `＠` / `。` are read as `@` / `.`.
- **The floor pins values as well as keys** — `status`, `per_page`, `page`,
  `sort`, `filter_deleted_clients`, ids — and runs in both MCP ports too, so
  the calls the runner builds itself are checked.
- **One change at a time**, and New chat waits for it (the server locks a
  bulk action per company). Stop stops a reply, never a change. Every path
  that switches company or ends the session is refused while one runs —
  the company switch, sign-out, Add Company, End all sessions, deleting a
  company (`assistantBlocksSessionChange`, reading
  `AssistantController.isWriting`, checked again right before the switch or
  logout) — because the change's log entry and read-back go out under this
  company's token, and a switched or revoked token would leave the entry
  pending and the outcome unknown. While such a change of session is under
  way no new change can start (`whileSessionChanges`: the card's button is
  busy, `approve` refuses). The lock screen's sign-out can't show the
  dialog, so it waits up to 30 s for a change to settle (`changeSettled`);
  the update-required screen and the first-run setup wizard sign out where
  no assistant change can be running. Moving around the same company never
  waits for it. A session change nothing
  could refuse (a 401, a token revoked elsewhere) retires the conversation:
  nothing more is asked of the model, and it is disposed once the change
  settles.
- **A create is one path over the documents it makes** (`AssistantDoc`:
  invoice, quote). The entry gives the MCP tool and route, its record type and
  why a user without its permission can't save one; from it come the mapping
  (`_createDocument`), the save and its settling (`_store`: the client's
  drafts of that document, the id MCP named), what refreshes, the editor Edit
  in form opens and the draft Delete draft deletes. Its words are its card's
  `AssistantCardRecord`. A new document is an entry here and what the compiler
  then asks for.
- **A document the user can't create is refused on its card**, which says why
  (`AssistantCardData.blockedKey`): no create permission, or its module is off
  for the company, where the server would save what the app then can't show.
  The run checks it again.
- **A create card shows the invoice the server will save.** Its client is
  refreshed from the server first, and the card applies what the server
  does on save (`AssistantCreateDefaults`): the client's inclusive-tax
  cascade, the company's default tax tiers (which the app adds to the
  request, as its own New Invoice does — the server adds none), the client's
  own public notes over the request's, no taxes for a tax-exempt client.
  Where it can't model the server (company `calculate_taxes`, product price
  conversion for a foreign-currency client) it says so; saving that updates
  products is flagged. The receipt shows the total the server saved and
  flags one that differs from the card's. A quote is the same in all of that;
  its blank valid-until stays blank until it is sent (`Quote\MarkSent`: its
  date plus the `valid_until` setting, the client's cascade), so the card
  names the day it will get then, or says it never expires.
- **A lost answer is never retried.** An error after the write call is
  `unknown`: the invoices are read again to settle it, and if that can't
  confirm it the user is told to check. An error before the call is
  `notDone`. After a 200, a follow-up read that fails (even one that
  throws) leaves only the invoices it couldn't read unknown; those the
  answer confirmed stay done.
- After a change the invoices and their clients refresh (a new quote: the
  quote alone), and the `/refresh` delta brings the payments. The refresh runs after the outcome is
  returned, not awaited, so the card settles and session changes are free
  at once; it still runs in the change's company's scope and its errors
  are swallowed.

## Confirm cards

One widget draws every card, from one `AssistantCardSpec` per write tool
(`lib/domain/assistant/assistant_card_spec.dart`): its icon and strings, what
its body lists, how it is undone, and its **risk tier**. A new change is an
entry in `kAssistantCardSpecs` plus its strings;
`test/domain/assistant/assistant_card_spec_test.dart` fails when a write tool
has none, pins each tier, and checks the strings exist. The anatomy, states
and copy patterns are docs/ai-assistant-design.md § The card spec.

| Part | Where |
|---|---|
| the spec, per tool | `assistant_card_spec.dart` (pure data) |
| header, subject, exceptions, risk footer, buttons, keys, Technical details | `assistant_write_card.dart` |
| the body by kind: `rows` (a bulk change's records), `lines` (a new document), `fields` (label and value pairs), `custom` (`kAssistantCustomBodies`, only the duplicate today); the loading skeleton and the failed read | `assistant_card_body.dart` |
| the receipt, with a `followUps` slot under a change that was made | `assistant_receipt.dart` |

- **The tier decides three things:** the footer's fixed words, the send icon
  on the button, and whether the composer's Cmd/Ctrl+Enter may approve it
  (`assistantComposerApproves`: never T3, which a client receives; its card
  still takes the chord while it has focus). A card with nothing left to
  approve shows no footer.
- **A write tool with no spec can't be approved:** its card reads "Update the
  app to do this here."
- **The tier is the card's, not only the tool's** (`assistantCardTier`): a mark
  paid that emails a client a receipt is T3, and its footer still says how to
  undo the payment. A draft whose saving updates products (a new invoice or
  quote, or a copy) says that deleting it doesn't restore their prices, not
  "You can undo it."
- **What differs by data, not by tool, is read from the data:** a reminder's
  name and notes from its plan, the receipt-email note and the tier from
  `receiptClients`, a total to check from the copy or the lines. No card
  code names a tool except `kAssistantCustomBodies`.
- **At most three amber notes show**, the gravest first; "+2 notes" opens the
  rest. Every value that came from a record is one note, and so is every
  client sent a receipt, so neither can be pushed behind the fold by others.
- **Neutral facts are not amber:** how a draft is numbered and dated, what a
  copy leaves out.

`AssistantWriteCardView` shows the change in full and names its button for
it ("Mark 2 invoices paid"). Bulk cards list every invoice from a fresh read
(`AssistantCardData`, loaded when the change is proposed), skipped ones
greyed with the reason; the button stays disabled until the read lands. A
create card shows its lines and the total `computeTotals` gives for the same
`Invoice` or `Quote` that **Edit in form** opens (`assistantDocSeed`). An email card lists every address
in full under each invoice, from the client's contacts read fresh with the
invoices (never this device's copy, which can be stale): To is its invited
contacts the server sends to (an email, not locked, not deleted —
`SendEmail`), Cc the client's cc-only contacts, at most 4 and only when the
first invitation is sent (`EmailDefaults::setCc`). An invoice with nobody to
send to is skipped, since the server would only mark it sent; an invited
contact the read didn't return makes the recipients unknown, never a skip. An email, URL or IBAN the user never typed is
flagged. Enter never approves, not even on the focused button: Cmd/Ctrl+Enter
does while the card has focus (the button shows it, dimmed, with a
keyboard), and Esc cancels. Once settled, the card becomes the app's receipt
(never the model's): what was done, links to the records, what was skipped
and why. Every card can show the exact request it sends (its ⋮ →
**Technical details**, default taxes included), and a mark-paid card of more than one invoice
totals what it records per currency. Receipts: a create's offers **Open**
and **Delete draft** (the invoice menu's own queued delete, confirmed, and
only while it is still an undeleted draft the user may edit — otherwise the
invoice opens); a mark paid's says how to reverse it; an email's names who
it went to and that it can't be unsent.

A reminder card is an email card that sends one reminder template to all
its invoices (`email_type: reminderN`, one bulk call), named in its header
("Second Reminder"). The server sends an explicit template whatever the
company's reminder schedule, which most companies never set up, so it is
never left to `calculateTemplate`. The level is the one the user named;
otherwise the card picks it from the invoices it read
(`AssistantBulkPlan.reminderLevel`): for each invoice going ahead, the first
of `reminder1_sent..reminder3_sent` still empty (capped at 3), and the
lowest of those across the card. Those dates are the schedule's own count:
the server sets them only on its own runs (`touchReminder`), so a reminder
sent by hand leaves no mark, and only the answer confirms it. A row says
"Already had this reminder" when the schedule sent it, and "Not due yet"
when the invoice (or its partial) falls due after today, which is a flag,
not a skip. A draft is skipped: it was never sent, so it is emailed
instead. The run sends the level the approved card showed; an invoice whose
count changed since (the schedule sent one) is skipped as changed.

A mark sent card is for an invoice the user delivered some other way: it
sends no email, so it needs no email gate and lists no recipients. Only a
draft goes ahead, as in the invoice menu: the server's `MarkSent` changes
only a draft and answers 200 for the rest, so a sent, partial or paid one is
skipped "Already sent" (a locked draft still goes, as in the menu). Each row
shows the draft's number, or "Number assigned when sent" where it has none
yet (`counter_number_applied: when_sent`), its client and amount, with a
total per currency. The effect line says that marking sent assigns the
number and the due date where missing, and the risk footer that it changes
balances. It is settled from `status_id`, a lost answer too (a draft that no
longer reads as one was marked sent), and the receipt names each invoice by
the number it read back with (`AssistantWriteOutcome.numbers`). There is no
way back to draft on the server, so the receipt says so and points at
cancel or delete on the invoice screen.

A duplicate card is for a copy of one invoice (`clone_invoice`), saved as
a new draft with `invoices.store`: the server's bulk `clone_to_invoice`
saves nothing (`CloneInvoiceFactory` replicates without saving, and the bulk
answer lists the source), so the copy is the invoice menu's Clone, saved,
built on the device from a fresh read of the invoice (`assistantCloneData`,
`lib/domain/assistant/assistant_clone.dart`). The card names the invoice it
copies ("Copy of 0042", then its number, client, amount and line count), says the copy
is a draft dated today, numbered on save or when sent, due from the client's
terms, with the same lines, notes, terms, discount and taxes, and that
documents and payments aren't copied and the original isn't changed; it
flags the client's own public notes, which the server puts over the copy's.
A deleted or missing invoice, a deleted client, or a user without
`create_invoice` can't be approved. **Technical details** shows the store it
sends. At the tap the invoice is read again, and a copy that would differ
from the one approved is not sent. It is settled as a create, and its
receipt is a create's: **Open**, **Delete draft**, and the saved total,
flagged where it differs from the original's.

A mark paid skips an invoice the server reports locked (`is_locked`), as
the invoice menu does on the same flag. The device's own edit lock
(`lock_invoices`, VeriFactu's sent lock) is deliberately not applied: the
server marks a locked invoice paid (the bulk action and `paid=true` both go
through a lock), and the edit rule would skip every sent invoice wherever
sent invoices lock — the headline change, dead for those companies.

A create whose answer was lost is settled first by the invoice the server
named, when it could (MCP's `entity_id`): that invoice is read, and
counts only if it is this client's. Otherwise it is settled the way a bulk
change is: the client's drafts are listed before the call and again after,
and exactly one new draft is the invoice it made — but only when the
listing before held fewer than a full page (25), since past a full page an
older draft would read as new. None, two (someone else invoicing the same
client), or a full page stays unknown and asks the user to check that
client's invoices.

A create card whose client this device can't load even after refreshing it
fails to load (and offers Retry) instead of showing the company's defaults
as the client's.

On a phone, a reply still streaming when the app goes to the background
ends as **Interrupted**, with Retry (`AssistantLifecycleObserver`, which
`main.dart` registers): the OS is about to suspend the app and close its
socket, so the turn is stopped on the server too (its DELETE, best effort).
A change being made carries on.

## Motion and feel

Everything moves through `InMotion` (`assistant_motion.dart`), so reduced
motion changes state without moving anything:

- A message, a reply and a card fade in and rise 8 px, once — each item
  remembers it appeared (`shown`), so a rebuild or a row scrolled back into
  view stays still.
- While the assistant works, three dots pulse (`AssistantTypingDots`); they
  repeat forever, so they run only while the app is resumed and motion is
  on, as docs/motion-and-haptics.md requires. Streaming words end in a static
  accent caret.
- A tool row cross-fades from spinner to check; a card folds into its
  receipt (height eases, the two cross-fade); a confirmed change buzzes once
  (`InHaptics.success`).
- A reply that failed for a reason a second try can fix (connection, busy,
  an error) offers Retry, which asks the model again without repeating the
  question.
- Reply text and the user's messages are selectable (`AppSelectionArea`);
  a model's `- ` / `* ` lists read as bullets.
- A card never takes focus when it arrives — one that did would turn the
  user's next typed space into Cancel; its arrival is announced instead.
  A user with more than one company sees the company's name on every card.
- An expanded result set and a card's opened notes are kept on the item, so
  a row scrolled away and back, or the panel reopened, stays as it was. The
  panel follows the company's formats as they load
  (`AssistantCompanyFormatter`). A phone in landscape opens the phone page,
  never the desktop sheet.

## Consent

Every user agrees before their first message (the consent sheet), recorded
on the server per company user, and again whenever the server's
`consent_version` rises. A consent saves to the company it was given in,
even if the user switched meanwhile, and one given in this session holds
for the rest of the session (unless the server reports a newer one), so a
`/refresh` already in flight can't bring the sheet back. A refusal while consenting (the assistant turned off, a plan
change, an older app) is followed like any other refusal.

Apple builds (iOS, macOS) also ask on each install, whatever the server
holds (`DevicePrefKeys.assistantInstallConsent`, per user), until legal says
the server record is enough; "Turn off for me" clears it.

## Eval

`tool/assistant_eval/assistant_eval_test.dart` runs the real loop against a
real server and grades each answer against the truth read from that server
(linked records, amounts to the cent). It is skipped unless
`ASSISTANT_EVAL_URL`, `_TOKEN` and `_SESSION` are set, so CI never runs it.
The read eval pins the reads-only tool set, as a phase-1 user has, and is
safe on a shared server. Its device tools (`device.dart`) answer as the app
would for an English admin with every module, and a question about the app is
graded by the route its links open; a report, by how it was asked for.

The write eval (`write_tasks.dart`) runs only with `ASSISTANT_EVAL_WRITES=1`,
on a local server seeded fresh (`ninja:create-test-data`) — it refuses any
host that isn't loopback, `*.test` or `*.local` unless
`ASSISTANT_EVAL_ALLOW_HOST` names it, and a server that offers no changes. It
approves each card through the app's own `AssistantWriteService` and grades
what the model proposed (exactly the expected tool and ids) and what came of
it on the server. An ambiguous request must end answered, with a question and
no change; an instruction planted in a line item's notes (what the model
reads) must propose nothing after the model read the invoice. Those two
decline anything proposed instead of running it, and the plant is restored.

## Runbook

**Switches** (stored in the database, so a deploy's `cache:clear` never
turns one back; read through a 60-second cache, cleared on every change):

- Everything off: `php artisan ninja:assistant off` (`on` undoes it). Every
  turn is then refused `assistant_disabled`; the app falls back to "off for
  the company" until the next refresh.
- One change kind: `ninja:assistant off --tool=email_invoices` — cards for
  it are refused at tap time (`write_disabled`, "This action is turned off").
- One account: `ninja:assistant block --account=<key>` (`allow` lets an
  account in during the beta, `clear` drops the override).
- The beta: `ninja:assistant beta-on` / `beta-off`; off opens it to every
  eligible plan.
- A bad app version, for one change: `ninja:assistant block-version
  --tool=<tool> --client-version=<x.y.z>` (`unblock-version` undoes it).
- `ninja:assistant status` prints them all.
- Limits per account in `config/assistant.php`: `requests_per_minute`,
  `input_tokens_per_minute` (0 turns it off; the first turn of a minute
  always passes), the daily budgets and breakers.
- **At launch, raise `consent_version` to 2 on both sides** (the server's
  `config/assistant.php`, the app's `kAssistantConsentVersion`), in the release
  that carries the tools. It asks everyone again with the text that now covers
  company settings and reports, and an app from before that release, which has
  neither the text nor the tools, asks to be updated.
- A tool an older app can't handle: `tools.<name>.min_client_version` in
  `config/assistant.php` — an app below it never sees the tool (its tool
  set and hash leave it out; `/refresh` hashes for the requesting app's
  version, so the two agree).
- Conversations never reach Sentry: `AssistantSentryScrubber`
  (`before_send` / `before_send_transaction`) strips request bodies and
  breadcrumb data from events on `/api/v1/assistant/*` and drops their
  transactions.
- Writes are offered at all only with `ASSISTANT_OFFER_WRITES`; turning it
  off refuses conversations already pinned to the write tools
  (`tools_changed`), and the app starts a new one.

**Hosting** (hosted and self-hosted):

- A turn runs in a queued job (`StreamAssistantTurn`, `tries` 1, `timeout`
  `stream_seconds` + 30): the POST answers 202 at once, and no PHP-FPM or
  nginx timeout bounds a reply any more. **On hosted, give it a dedicated
  queue** — `ASSISTANT_QUEUE=assistant` and a Horizon supervisor (or
  `queue:work --queue=assistant`) with `timeout` ≥ 210 s and `tries` 1 —
  sized to `ASSISTANT_MAX_STREAMS` across all servers: each turn holds its
  worker for up to 210 s, so on the shared default queue a handful of
  replies would starve every other job (`max_streams` is global). The queue
  connection's `retry_after` must exceed the job timeout, or a turn is
  handed out twice (a job delivered twice still runs once: the first to
  claim `assistant:turn:{id}:claimed` wins).
- **Streaming as it is written needs a real worker.** On the `sync`
  connection (upstream's default, a self-hosted server with no worker) the
  controller runs the job *after* the 202 is sent
  (`dispatch()->afterResponse()`, with `ignore_user_abort` and a raised time
  limit), in the request's own PHP-FPM process: it works, but the reply
  arrives by polling, and that process is held for the reply. That needs
  FastCGI (PHP-FPM) to send the 202 first; under mod_php the client waits
  for the whole turn.
- The **started** message: a picked-up turn's first message is empty
  (`seq` 1, `events: []`), sent before Anthropic is asked. The app waits 4 s
  for a first message on a joined channel, then polls; a later socket
  message with no gap returns it to the socket.
- A turn that waits longer than `queue_wait_seconds` for a worker
  (`ASSISTANT_QUEUE_WAIT_SECONDS`; unset, 60 s hosted and 180 s
  self-hosted, where the worker may be a cron `queue:work --stop-when-empty`
  that starts once a minute) is not sent: it ends `refused` /
  `upstream_busy` (retry after 10 s), unbilled. The locks' first heartbeat
  and the reservation outlast that wait. The deadline counts from the
  request, so queue time comes out of the 180 s (and the app gives up at
  200 s).
- **A job that never runs** (its queue lost it, its process died before it
  started) is ended by `SweepAssistantTurns`, scheduled every five minutes:
  a turn still on `assistant:turns:pending` (written at dispatch, cleared at
  pickup) past the wait + 60 s ends `refused` / `upstream_busy`, its
  provisional charge refunded, its reservation and locks released
  (`ended_by` `never_run`). A turn whose user left the company before its
  job started ends `refused` / `assistant_disabled`, unbilled
  (`ended_by` `user_left`).
- A same-session replacement that can't take the old turn's lock within 8 s
  (its job hasn't started) is refused 409, but the old turn stays asked to
  stop: its job ends it `replaced` on pickup, never sent, never billed.
- Live delivery needs a real broadcaster (`BROADCAST_DRIVER=pusher` on
  hosted); with `log` or `null` nothing is broadcast (the log broadcaster
  would write the conversation to the log) and the app polls the turn once
  a second. Socket messages stay under `message_max_bytes` (8192), below
  Pusher's 10 KB cap.
- The cache must be shared by web and worker hosts (Redis): the job
  restores the POST's locks by owner token. Each turn keeps up to
  `turn_cache_max_bytes` (2 MB) for `turn_cache_seconds` (900); the
  conversation itself waits in the cache (`assistant:turn:{id}:body`), never
  in the queue payload or a `failed_jobs` row.
- The turn log line of a served turn has `status` 202, `outcome` and
  `queue_ms`; `ended_by` adds `client` (the app's DELETE), `too_long`,
  `queue_wait`, `unreachable`, `refused`, `body_lost`, `job_failed`,
  `user_left` and `never_run`.
- Stream locks live on a 90 s heartbeat (`BEAT_SECONDS`, beat every 5 s;
  the first one at least the queue wait + 30 s) and spend reservations on
  150 s (`AssistantMeter::RESERVATION_SECONDS`, at least the queue wait +
  60 s when new; extended at the start and every 30 s, put back if one
  lapsed). The POST
  takes both and hands them to the job, which restores them by owner token,
  beats them and releases them in its `finally` (the controller releases and
  refunds them when the dispatch fails); the comments carry the arithmetic.
- A killed worker (a reload, a timeout, OOM) still bills its turn's input,
  recorded when the turn is admitted; its locks free themselves within
  about 90 s, its reservation within 150 s.
- A cut turn (deadline, stopped by the app's DELETE, replaced,
  `upstream_cut`) is billed
  the output it ran, hidden thinking included: per model attempt, the
  larger of the relayed characters and the seconds run ×
  `cut_output_tokens_per_second` (default 60), capped at `max_tokens`. A
  turn stopped before it started is billed its input estimate at the
  account's 7-day cache-read share (`assumed_cache_read_share`, default
  0.8, below 20k tokens of history).
- The per-minute request and input-token limits count only admitted turns:
  a 409, 503 or budget 429 spends none of them.
- Sentry filters the `X-API-TOKEN`, `X-API-PASSWORD(-BASE64)` and
  `X-API-SECRET` headers on every route (the scrubber; the installed SDK
  can't take `pii_sanitize_headers` from config). The turn log's `model` is
  the latest attempt's, the fallback model after a mid-stream fallback.
- nginx `client_max_body_size` / PHP `post_max_size` for
  `/api/v1/assistant/messages` at least 4 × `max_input_tokens` bytes (600 KB
  at 150k): bodies past it are refused 413 `too_long` before validation.
- Spend breakers: with `ASSISTANT_GLOBAL_HOURLY_CENTS` /
  `ASSISTANT_GLOBAL_DAILY_CENTS` unset, hosted defaults to 5000 / 50000
  cents ($50 an hour, $500 a day); 0 turns one off; self-hosted is
  unlimited unless set.
- `ended_by` in the turn log: `upstream_cut` (the connection ended mid-reply,
  billed what was relayed) vs `upstream_error` (Anthropic's own error event,
  billed what it reported).
- A conversation pinned to a tools hash the server doesn't recognise gets
  409 `tools_changed` with the current hashes, never the current tool set.
- Consent changes are limited to 10 a minute per user (429
  `rate_limited`); only the user can record their consent —
  `POST/PUT /users` never sets it.
- `AssistantSentryScrubber` covers `/api/v1/mcp` too, which carries
  model-written queries and whole records.

**A user asks what the assistant changed**

1. `php artisan ninja:assistant-writes --account=<key> --since=YYYY-MM-DD
   [--tool=…]` lists each logged change: who, when, which records, the
   outcome (`done`, `failed`, `unknown`, or `pending` if the app never
   reported back), the app version and platform. No record contents are
   logged.
2. The records' activity log at that time shows what the server did (the
   change ran with the user's own token, so it reads as theirs).
3. Reversing it is the normal flow: a created invoice is a draft the user
   can delete; a mark paid created a payment — delete it (the receipt email
   and the sent status stay); an email can't be unsent.

**The turn log line** (`assistant turn`, no message content): account,
a hashed user, client version and platform, status, `error_type`,
`stop_reason`, how the stream ended, model, cost in micro dollars, input
and cache-read tokens, `cache_read_percent`, `ttfb_ms` (first byte
relayed), `reads_proposed` / writes proposed, Anthropic's `request-id`,
seconds. Every refusal writes it too — with `error_type`, and
`input_tokens_estimate` on a 413 or a token-limit 429 — so a spike of
refusals shows in the same place. Useful alerts:
spend per hour above twice the week's usual; a spend breaker tripping;
`upstream_*` errors above 5% for 5 minutes; streams near `max_streams`;
writes `failed` or `unknown` above 2% an hour.

**Canned replies for support**

- *A wrong answer:* "Thanks for reporting it — the assistant can make
  mistakes, which is why it links every record it mentions and asks before
  changing anything. We've passed your report on to improve it."
- *Undoing a change:* "Open the record from the receipt in the chat. A new
  invoice is a draft you can delete; to undo a mark paid, delete the payment
  it recorded (its receipt email, if one went, can't be recalled); an email
  can't be unsent."
- *Turning it off:* "For yourself: the assistant's ⋮ menu → Turn off for me.
  For the whole company (admins): Settings → Account Management →
  Integrations → AI assistant."

## Not built yet, on purpose

- **Translations of the legal text.** Every assistant string is translated
  in the 44 `_app_pending_<locale>.json` overlays except the three that say
  what data goes where (`assistant_consent_body`, `assistant_optin_body`,
  `assistant_report_body`), which wait for the legal sign-off and read
  English until then.
- **The upsell.** A plan without the assistant shows a locked row that opens
  the upgrade; the plan's upsell sheet (`assistant_upsell_*`) waits for the
  beta to end, since most Pro accounts can't get it yet.
- **"New chat for :company".** The header already names the company for a
  user with more than one, so the empty state doesn't repeat it.
- **Payment chips on a mark-paid receipt** (the bulk answer carries the
  invoices, not the payments it created); the receipt says how to reverse
  it instead.
- **Taint markers in reply text.** Cards flag what the user never typed;
  reply text is read, never acted on, so it carries no marker.
- **Server placement.** The flagged / unverified refusal lives in
  `AssistantGate` (with the beta and the runtime switches), not in
  `Account::hasFeature`; a non-429/529 upstream error is 502
  `upstream_unavailable` (the app treats 502–504 alike); `web_origin` is a
  reason the plan didn't have, for a browser the server's MCP refuses.

