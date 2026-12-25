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
         │                            └─ AssistantTurnStream ← socket `assistant.turn` + GET /api/v1/assistant/messages/{id}
         ├─ AssistantToolPort       ClientPrefetchingToolPort → McpToolPort → McpClient → POST /api/v1/mcp
         └─ AssistantDevicePort     AssistantDeviceTools (lib/app) → a handler on this device
```

- The **server** (invoiceninja/invoiceninja#13549) holds the Anthropic key and
  the conversation, adds the model, system prompt and tools, writes each reply
  in a queued job that sends its text over the user's socket channel, meters it
  and enforces consent and the switches. It never runs a tool.
- The **app** runs every tool call itself through the MCP endpoint, with the
  user's own token, or answers it on the device (§ Tools run on the device),
  so the assistant can see and do only what the user can, and a write can only
  happen after the user taps its card.
- Each request runs in a fresh `RequestScope` for the conversation's company:
  one sent after a company switch is refused, never sent with the other
  company's token (`company_switched`).

## Curated tools

The model sees 53 curated tools (`App\Services\Assistant\AssistantTools`),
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
keys, each to its own document only. A bulk change's actions and templates are
pinned per document too (`_floorBulk`): quotes only `email` (as `quote`),
`mark_sent` and `convert_to_invoice`, never `approve`, `cancel` or `delete`;
payments only `email`, with no template. A payment's store is pinned by value
too (`_checkPayment`): an amount above zero, invoices of `{invoice_id, amount}`
adding up to no more than it, a date, and `email_receipt` always stated. So is
a new client's, product's, vendor's or expense's, by its own entry
(`AssistantRecordSpec.keys` and `check`): one contact, with a name, an email and
a phone number and nothing else (never a portal password, a lock or a right to
sign), a client's currency and payment terms and no other setting, never a
product's stock or image, never an expense's invoice, bank transaction or
exchange rate, never more of a task's time log than one entry. An archive may
be of any type of record (`_anyBulk`), and only that bulk action of it. An
`invoice_project` proposal is only the read of the project; the `invoices.store`
the app builds may name the task or expense each line bills, which no other
create may. A `make_invoice_recurring` proposal is the read of the invoice too,
and a recurring invoice's store is pinned by value (`checkAssistantSchedule`):
no query, its five schedule keys always sent, and `auto_bill` only ever `off`
(§ Confirm cards). It has no bulk call at all, an archive's included.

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

The server keeps the conversation (`assistant_conversations`, and
`assistant_messages`: a row is a message and its reply, encrypted), and the app
sends only what is new: the user's words, the results of the calls the last
reply made, or both (`AssistantRequest`). A user has one message in progress
per company, which the database enforces. It is deleted within a day of its
last message, when a new chat's first message replaces it, and when the user
turns the assistant off for themselves.

What Anthropic insists on is the server's to keep (its `AssistantTranscript`
and `AssistantReply`): the user and the model take turns; every `tool_use` has
one `tool_result`, before any user text; each block is replayed as the JSON it
arrived as, since thinking is signed against everything before it; only a whole
reply that says or calls something is kept, or the text shown of one that was
stopped; a refusal drops the words that caused it and withholds the results it
followed, but never a change's outcome.

The app's `AssistantTranscript` keeps the rest: the calls still open, and what
the user typed, which the taint check reads. `AssistantLoop` owns what the
server has not taken yet, so that nothing is lost, the outcome of a change least
of all:

- **A request the server refused** stays (`_unsent`). Retry sends it as it was;
  a new message carries it along.
- **One whose answer never came** may have landed. It is sent again under its
  own `idempotency_key`, which the server takes once, before anything else is.
- **One the server took** is never sent again: Retry asks for its reply
  (`/retry`), which the server writes again only if it stopped or failed.
- **The app sends a result for every call**, with its own reason for one that
  didn't run. The server fills in what is missing, but says of a change in the
  write log that its outcome is unknown, never that it wasn't made, or the model
  would propose the payment or email again.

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
expired ones. A payment's status reads as a word too, and its `invoice_ids` are
the invoices it paid, which is how the model finds one by the other. A vendor is
its name, number and currency: never a contact, a phone number or an address. An
expense has no notes or reference either; its vendor's and category's names are
this device's (`nameLookup`), and its `total`, taxes included, is what it is
totalled by. The server's `paid` filter lists expenses that aren't, so it isn't
offered. A task's `time` is what was worked on it by now (a booking isn't),
`running`, `billed` and `mine` are there only when true, and its time log, whose
notes may be private, and whose it is never are. What is running is found by its
time log (`_runningEntry`): the server's own flag misses some. A recurring
invoice's status and frequency are words, the day of its next invoice is there
only while it is active (a paused or completed one keeps the day it would have
been) and of its first while it is a draft, and they are never totalled: each
bills as often as its own frequency says. Completed ones are listed only when
asked for (by status, number or a word), and sorted by what goes out next, only
the active ones. Under a
result list the UI
draws those totals only when they cover every row shown
(`AssistantProjection.totalsCoverRows`), per currency, and only of what the
rows show: an invoice that owes nothing shows its amount, so the list has a
Total due when every row shows what is owed, a Total when every row shows its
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
the model is told and what "Skip" is kept by, so it is never renamed.

- **Passed means there is nothing, not that nothing was seen.** A check passes
  only where a Sync has walked every list it reads to the end
  (`sync_state.last_full_sync_at`); otherwise it is *unproven*: never counted
  among "12 checks passed", listed under a line of its own when that is opened
  ("5 checks found nothing on this device", the row itself where none passed),
  told to the model as `checks_not_proven`, and the coverage note says what was
  looked at. A bounced
  email is never passed: what became of one is as old as its invoice's last
  sync. What comes with the company (settings, gateways, banks) and the outbox
  are always known.
- **A Sync isn't proof of what it leaves out.** Its lists are asked for
  `without_deleted_clients`, which on the server drops an *archived* client's
  records too (`QueryFilters`). The clients themselves are all synced, with
  their balances: a deleted one that owes keeps "unpaid invoices of deleted
  clients" from passing, and an archived one that does the checks of what is
  owed (overdue, failed and unapplied payments, credits). No balance tells of a
  draft, a quote, a recurring invoice or an expense, so any archived client
  keeps those from passing (`AssistantCheck.leavesOut`). Where that is the only
  reason left (`AssistantGap`), the card says whose records aren't checked, and
  neither it nor the model advises a Sync, which would change nothing.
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
  "Skip" as a suggestion does: put away on this review and the next ones,
  under "1 thing hidden", with Show again. What is the same thing in both
  (online payments, reminders) is put away in both. Money at risk and
  housekeeping can't be, nor can what stopped working (a lost bank connection, a
  gateway left in test mode).
- **Amounts are per currency, or none:** where this device can't tell every
  record's currency, the count alone is said. A schedule's are never added up
  (cycles differ).
- **Off reminders are a finding only with something overdue.** They are judged
  as `ReminderJob` does: `send_reminders`, a reminder enabled, and a paid plan
  on hosted; the company's own, not a client's or group's.
- **A row that is only looked at opens when tapped; a button does something.**
  View is the whole row with a chevron. What sends, sets up or adds has its
  button, and the first of those is filled.
- **The words are calm.** What, how much, one line of why; never what the law
  or the tax office wants; never a plan sold.

**`feature_usage`** suggests only from evidence: the account's own count is in
the line under each. Absence can't be read from a device that may not hold
everything, so where it holds none of a record and isn't fully synced the
server is asked how many there are (`BaseEntityApi.count`, at most four
one-row requests, all at once, 8 s); unknown is not suggested. An account with
no invoices has "nothing to suggest yet", never praise, and only a Sync proves
it has none: until then it is "nothing to suggest right now", with the advice to
Sync. "Skip" patches
`flutter_assistant.dismissed.<id>` (docs/user-settings-storage.md) and can be
taken back on the spot; where it can't be saved, it is put back. The recurring
one's button asks for that client's invoice to be made recurring, where the
assistant can and the client has a name of its own to say; else it opens a new
one.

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
- **Nobody is said to pay on time.** A deposit on time hides a late balance, and
  an invoice with no due date counts as paid and never late, so none late proves
  nothing: it reads "0 of 1 paid after the due date" or "None found", and the
  card and the model's note say both limits.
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
- **The server's tax is the tax.** It taxes surcharges where the taxes are on the
  lines (`applyTaxedSurchargeTaxes`; every surcharge of a PEPPOL client), which
  `computeTotals` doesn't. Where its `total_taxes` is further from the taxes'
  steps than rounding, they are one step, "Tax", of that figure; unless they come
  to the total as they are (an old document can have no `total_taxes`).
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
above the composer until something is said (the two scroll together where a
keyboard or large text leaves them too little room). Taking the chip away, New chat, or
going on to another record lets go of it; a list, or the record it was asked
over (an invoice in a client's own list), doesn't.

## Asking from search

Global search ends with "Ask the assistant: …" and what was typed
(`PaletteAskAssistant`), in All only, never for a pasted link, and only where
`AssistantEntry.offersShortcut`. Choosing it opens the assistant and asks
(`askAssistant`). **Nothing is sent before the user has agreed**: the consent
comes first, and the question is in the composer after it. It also waits there
offline, behind a reply being written, or a change waiting for approval,
which a message would decline; text already there is kept, above it. The question is
only ever what the user typed and chose: no link or URL carries one.

## Streaming

A reply is not the response to a request. Holding a PHP-FPM worker open for a
whole reply didn't scale, so the server takes the message and answers at once,
and a queued job makes the one streaming call to Anthropic, saving the reply's
text as it goes and broadcasting it on the user's existing socket channel
(agreed with the server maintainer on #13549).

- **Send.** `POST /assistant/messages` gets **202** `{conversation_id,
  message_id, attempt, channel, event}`. Every refusal the server can decide first
  (consent, plan, limits, `tools_changed`, `too_long`) comes back on the POST.
  `message_in_progress` (409) names the reply in the way: one this app started,
  in any conversation, is stopped and the message sent; another app's is the
  user's to stop ("Stop it and send").
- **Parts.** A socket message (event `assistant.turn` on
  `private-user-{account_key}-{user_id}`, the **user's own** account key, the one
  `routes/channels.php` authorizes, never the company's, which differs for a
  user invited from another account) is `{message_id, attempt, offset, text,
  done}`: `attempt` is the 202's (one left over from before a Retry is dropped),
  `offset` counts the characters (code points, not UTF-16 units) before `text`.
  The first, sent before Anthropic is asked, is empty; the last is `done`. What
  is broadcast was saved first. The event keeps its name: an app that doesn't
  know one refreshes.
- **Fetch.** `GET /assistant/messages/{id}` is `{status, stop_reason,
  error_type, retry_after, text, tool_calls}`, the thinking left out; 404
  `conversation_not_found` once it was deleted.
- **Stop.** `DELETE /assistant/messages/{id}`: the user can send again at once,
  and the job hangs up on Anthropic at its next look (`flush_ms`).

`AssistantTurnStream` (`lib/data/services/assistant/assistant_turn_stream.dart`)
is one reply as the loop's `AssistantModelStream`:

- **The server's copy is what counts.** A part that follows on from what is held
  is shown; one that doesn't, or that says the reply ended, is a reason to
  fetch, and so is silence: 4 s without a first part, 10 s after one, then every
  5 s (the model can think for a while). Without a socket it is polled every
  second. All of it is `AssistantTurnTimings`.
- **It is never given up on a clock alone**: only once a fetch, itself sent
  four minutes after it was, finds it unfinished (or a few in a row fail). An
  answer to an earlier fetch may be as old as the moment the phone was put away. So a phone put away for an hour comes
  back to its reply.
- **How it ends** is `status`: `done` runs its calls; `stopped` is the user's
  Stop, or else reads interrupted; `refused` is the model's; `failed` is the
  server's `error_type`, read as a refusal on the POST is (a reply that broke
  off partway reads interrupted), or, with none, a reply that couldn't be used
  (`stop_reason` says why).
- **Stop** ends it here at once; the next message waits until the server has
  stopped it too. Every request runs in the conversation company's
  `RequestScope`, so after a company switch the DELETE is refused before it is
  sent: that reply runs to its end.
- **Socket wiring.** `RealtimeService` implements `AssistantTurnSocket`: it
  decodes user-channel events named `assistant.turn` onto `assistantTurns` (and,
  like the download notice, never schedules the `/refresh` doorbell,
  docs/realtime-updates.md), and `carries(channel)` says whether the channel the
  202 named is joined right now. The port listens **before** the POST
  (`AssistantTurnInbox`), since a fast reply's first parts can beat the 202 back.

Tests script the model's own events and read what it was sent through
`test/_assistant_server.dart`, the server's side of a conversation in Dart;
widget and controller tests script a reply as an SSE body through
`test/_assistant_turn_harness.dart`.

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
conversation the server keeps has every block.

**A link reads by what the app knows.** `recordLabel`: the rows this
conversation read, else this device's record (`AssistantDeviceRecords`: an
invoice's, a quote's or a payment's number and client, an expense's number and
vendor, a task's number and first words, a client's, vendor's or project's name,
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
isn't whole, or past a card's 25, offers nothing for all of it, but for
reminders: of a long overdue list the page shown is offered where every row of
it is late and they come worst first (the longest due, or the most owed), so
that "these 25" are the right 25. Such a list says how much of it is shown
("Showing 25 of 42", or the 5 on screen before Show all), never a total, with
**View All** to the app's own list
where one shows just that (`assistantListOf`), and "Show the next 17" under it,
once all of this page shows,
and on the receipt of reminders for the whole page. A reminder is only
for what is due; nothing the user may not do (`AssistantAbilities`: the
conversation's changes, the company's permissions, and on an e-invoicing
company no email, reminder or mark sent, since a row doesn't say whether its
invoice was filed). One unpaid invoice is also offered a payment, one payment
its receipt, one task its timer (stopped if it runs), one project its invoice.
Approved quotes are converted and draft ones emailed. A
tap sends the chip's
words as the user's message, and the normal card follows. A receipt has its
own (`receiptFollowUps`): a new client is billed and a new vendor paid (put in
the composer, for the user to finish), a new invoice or quote is emailed or marked sent,
one marked sent is emailed, and so are the invoices quotes were converted to
("Email the new invoice": "it" could be the quote); a payment recorded without
a receipt offers one; until the user says something else.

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
- Tapping the entry opens the panel or the phone page, whatever its state
  (`openAssistantEntry`): where there is no chat yet, that shows the welcome
  (below). On a phone the dashboard's app bar carries the same entry
  (`AssistantAppBarButton`) beside Search — the drawer row alone is easy to
  miss. Both carry a "new" dot until it is first opened, for whoever may use it
  or turn it on.
- While the panel is closed, the row (and the phone icon) shows what the
  conversation is doing (`AssistantController.activity`): an accent dot
  while a change waits for approval, a neutral one while it works. The
  collapsed rail draws no trailing widget, so there the state rides on the
  row's count dot (a count of one, in the matching tone).
- The panel fades in over `kPaneRouteFade` (90 ms) when it opens; the
  content's width never animates.
- The Debug Panel's **AI assistant** switch (Options tab, New features;
  `Services.trials.assistant`) turns on all of it: a self-hosted server, which
  it skips until phase 4, and changes (§ Writes). The card shows only where the
  server has the assistant (`serverKnowsAssistant`); the switch survives a
  restart and a sign-out forgets it.

## Back to the chat

Docked, what an answer opens opens beside the chat. As a sheet or a phone's
page the chat closes first, so `AssistantReturn` keeps a way back: whatever
closes it says what for (`leaving`), and from the moment that place is on
screen

- the shell draws `AssistantReturnButton` in the bottom-start corner, opposite
  a screen's FAB: above the safe area and any bar the screen pins there (as a
  toast), the phone's timer dock, and the timer pill where the user moved that to
  the same corner. It carries the activity dot, is its icon alone while the user
  scrolls down, and is not drawn over the keyboard, the drawer, or a sheet or
  menu on one of the shell's own navigators. It opens the chat over the
  place, leaving nothing: an editor's changes stay as they are.
- on a phone, where the chat was a page, **every Back from that place brings
  it back** (`NavHistoryController.reopens`), over the place it was open on:
  Android's, the sidebar's arrow, and the record's own leading arrow and the
  iPhone's edge swipe, which go up to its list everywhere else. An
  iPhone has no other back. One history, so Android's back and the sidebar's
  arrow stay the same thing (docs/architecture.md). A settings page or a list has
  no arrow of its own to go back by; the button is the way.

Either way the chat opens where it was left (`AssistantReadingPlace`).

Both go, for good, once the chat is open again, the user goes back past the
place, goes to another part of the app (its own section, or a record reached from
it, is not one; another list, the dashboard or Settings is), has opened three
more places, signs out, switches company or turns the assistant off.

A laptop's sheet closes rather than staying beside the record: with the chat's
400 gone the content is too narrow for a list and a record, so every layout under
it would flip each time (why `Breakpoints.assistantDock` is where it is).

## Welcome

Where there is no chat yet the panel shows `AssistantWelcome`: what it is good
for, with three things to say to it, and Continue; then, on a page of its own, the
one thing in the way (the consent's points numbered, `_Facts`). A plan without it
has both on one page.

- **What is agreed to is never behind the button that agrees**: that button is
  pinned to nothing. It comes after the words, at the end of the page where they
  fit, else past all of them.

- **An admin whose company has it off** turns it on there, and then agrees for
  themselves, two steps in one place: the widget is the same one, so the second
  replaces the first where it stood. A page's button ignores half a second of
  clicks, as the last page's was where it is, and the keyboard starts on none.
- **The switch saves the whole company** (`saveAssistantSwitch`, which the
  Settings page uses too), so it reads the server's copy first and saves nothing
  it couldn't read; the consent is asked for only once the server has the switch,
  which it would refuse before. For a minute, a `/refresh` already under way can't
  turn it off again here. Turned on in Settings, the assistant opens.
- **A plan without it** says which plans have it, with Upgrade only where the
  store rules and the user's role let it (`planGateCopyOf`).
- The first page's buttons, and the upgrade's, stay in view while the words
  scroll, but for very large text and short windows, where they come after them; a
  phone on its side puts a plan's two halves side by side.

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
chips under it, not inline links, but for those its rows or answer already show
(or, a client, whose they are); then its next steps, the first picked out, then
Copy and Report. Text direction follows each message's own
text. In a chat that takes no more (a day old, too long, other tools), Send
starts another. The composer stays open while a reply is written: Send appears beside Stop
once there is something to send, with "Sending stops this reply", and stops it,
waits, then sends (`AssistantViewModel.send`, `interrupts:`). Only the composer
does: a suggestion's chip still waits, and nothing interrupts a change being
made. Offline, nothing can be sent or approved — the composer says so —
while the transcript stays readable and its records still open. A user with
more than one company sees the company's name under the panel's title: a
conversation belongs to one company.

The list is reversed (and shrink-wrapped, so a short chat starts at the top),
the newest message at the bottom. A reply is followed until the user's own
message reaches the top of the view (its last lines, where it takes more than
a third of it), and held there, so a long answer is read from its start; a
change's card that is taller than the view is held by its own top instead,
unless more than half a view was said before it, so nobody sees its button
without seeing who it is for (`_FollowingList`). The held offset is worked out
as the list is laid out (`_PlacedScrollPosition`), from each row's real height:
set after the frame, every streamed line would be drawn in the wrong place
first. A view that changes height keeps its top still, or its end when it was at
the end (the keyboard opens to answer what the reply asks). Scrolling takes
over, until the next message; there is a way on: a small arrow ("Jump to
latest"), which follows the end from there, or, while a card waits, a dock on top of the composer
(`_ReviewDock`) with whom it is for and what it comes to. Its Review stops at the
top of a tall card, then goes on to its buttons; a new invoice or quote that has
been drawn, with no amber note, can be saved from the dock itself, as nothing is
sent and it can be deleted. Anything else is looked at first. The
view model keeps the place (`AssistantReadingPlace`), so a panel closed and
opened is where it was, unless more was said meanwhile.
Scrolled up, the newest row's height is measured (`_OnHeightChange`,
on every row so the tree never changes, reported only for the newest), and
whatever it grows by — a streaming reply, a card folding into its receipt —
is added to the offset, so what the user went back to read stays put. The
list's own extent is an estimate, which is why it isn't used for this.

The empty state offers at most six starters (`assistantStarters`), plain
questions the assistant answers well, never one as broad as "Review my account"
(it is for a new account only): what is overdue with its real figures ("3
invoices overdue · $9,840. Which ones?", sent as it reads, like every starter;
the biggest currency's, from Drift by the Overdue tab's own predicate, less
those whose client or its group isn't on this device, which may be in any
currency: with nothing else overdue, the fixed question, and with nothing
overdue at all, "List all payments received this week" instead), "Create an
invoice for…" with changes on and the permission, which fills the composer for
the user to finish rather than sending, then what is due this week, which client
owes the most, the quotes still waiting (where quotes can be read) and the
clients with unbilled time (where tasks can). An account with no invoices at
all is offered only what works without any: to create one, the review, where a
setting is. None on this device says nothing of an account that has just signed
in, so there the server is asked how many there are (`hasNoInvoices`); unknown
is not new. A project's own are to bill it and what is unbilled on it, a task's
its timer. They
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
the local time it resets (`Retry-After`), today's or tomorrow's, or the day a
monthly one does. A spend breaker (below) pauses it for everyone: 503 `paused`,
whose wait runs to the next hour or the next day, and the chat says when it is
back ("The assistant is paused for now. It's back at 7:00 PM."), never why.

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
invoice the sixth, create a quote the seventh; email quotes, mark quotes sent
and convert quotes to invoices are #15 to #17 of that list, enter a payment and
email payment receipts #18 and #19, add a client, a product, an expense or a
vendor #20, #21, #24 and #27, add a task or a project, run timers and bill a
project #22, #23, #25 and #26, archive and restore #28, recurring invoices #29
and #30). Off in every build until launch; the Debug Panel's
AI assistant switch (`Services.trials.assistant`) turns it on, starting a new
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
  is read again, never called skipped. After a lost answer no email is
  confirmed: an invoice that was already sent reads the same either way, and
  a draft that is now sent was only marked so.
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
  invoice, quote, payment). The entry gives the MCP tool and route, its record type and
  why a user without its permission can't save one; from it come the mapping
  (`_createDocument`), the save and its settling (`_store`: the client's
  drafts of that document, the id MCP named), what refreshes, the editor Edit
  in form opens and the draft Delete draft deletes. Its words are its card's
  `AssistantCardRecord`. A new document is an entry here and what the compiler
  then asks for.
- **Adding a record that is no document is one path too**
  (`lib/domain/assistant/assistant_record.dart`): an `AssistantRecordSpec` per
  tool in `kAssistantRecords` says what its request may hold, how the model's
  input becomes it, which records it names, what the card shows, what finds one
  like it, and how the one it made is told from another. From it come the
  mapping, the floor, the plan (`recordPlanFor`), the run and its settling. A new
  one is an entry there, its `AssistantCardSpec` (a `fields` body), its draft for
  Edit in form (`assistantRecordDraft`), and what the compiler then asks for.
- **A record it names is never guessed at.** An expense's vendor, category,
  client and project are read as its card is drawn; one that isn't there, is
  deleted or isn't the user's to see stops it, and the model hears which
  (`AssistantRecordProblem.text`). It is no failed read: Retry would never help.
- **One like it is linked, not refused** (the same or a similar name, or the
  same contact's email; the same product key; an expense of the same vendor,
  amount and day, or with no vendor the same notes or category; a task of the
  same words, client and project; a project of the client's), from the server
  and from what this device hasn't sent yet. At the tap it is looked for again,
  and a new one since the card was drawn sends nothing, unless this
  conversation's own cards added it: two taxis in one day are two expenses.
- **Edit in form asks about unsaved changes before it stages the draft**
  (`openAssistantDraft`), the same new form's own included: kept, the card waits
  as it was and no later New form opens on the draft. Nor does another
  company's: a switch drops what is staged.
- **A bulk change is one path over the documents it changes**
  (`kAssistantBulkTools`: each tool's `AssistantDoc` and `AssistantBulkKind`; an
  archive's document is in its call, `assistantBulkOf`):
  the read (`AssistantDocFacts`), the plan, the recipients, the run, its
  settling, the receipt and the refresh. A document's own part is why one is
  left out (`_skipInvoice`, `_skipQuote`, `_skipPayment`, `_skipTask`; an
  archive's, `_skipArchive`, are the same for all), and its words: `AssistantDoc`'s keys
  for a skip, `AssistantCardRecord`'s for a card, each with a default true of
  any record.
- **A record whose client the user may not see is left out**, saying so
  (`AssistantToolFailed.denied`): the card couldn't say whom it reaches, and
  reading it again would never help, so it is no failed read to retry.
- **A document the user can't create is refused on its card**, which says why
  (`AssistantCardData.blockedKey`): no create permission, or its module is off
  for the company, where the server would save what the app then can't show.
  A change to several is refused the same way where their module is off, or
  the invoices' for a conversion. The run checks it again (`blockedKey`).
- **A create card shows the invoice the server will save.** Its client is
  refreshed from the server first, and the card applies what the server
  does on save (`AssistantCreateDefaults`): the client's inclusive-tax
  cascade, the company's default tax tiers (which the app adds to the
  request, as its own New Invoice does — the server adds none), the client's
  own public notes over the request's, no taxes for a tax-exempt client, a
  total to the nearest 0.05 where the client's settings say so. One the user
  didn't date is sent the day the card was drawn (`AssistantCardData.date`):
  the server's own would be the company's day, or the next one.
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
- After a change the invoices and their clients refresh (quotes: the quotes,
  and the invoices they became; a payment: it, and the invoices it paid), and the `/refresh` delta brings the payments. The refresh runs after the outcome is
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
| the body by kind: `rows` (a bulk change's records), `lines` (a new document), `fields` (a new record: label and value pairs from what its plan shows, `AssistantRecordDraft.shown`), `custom` (`kAssistantCustomBodies`, the duplicate and a payment); the loading skeleton and the failed read | `assistant_card_body.dart` |
| the receipt, with a `followUps` slot under a change that was made, and an Undo button for an archive | `assistant_receipt.dart` |

- **The tier decides three things:** the footer's fixed words, the send icon
  on the button, and whether the composer's Cmd/Ctrl+Enter may approve it
  (`assistantComposerApproves`: never T3, which a client receives; its card
  still takes the chord while it has focus). A card with nothing left to
  approve shows no footer. A change its tier's words aren't true of has its
  own (`riskKey`: a quote marked sent moves no balance, a converted one can be
  paid), and a T1 with no undo button says how ("Only changes your account. To undo: …").
- **A write tool with no spec can't be approved:** its card reads "Update the
  app to do this here."
- **The tier is the card's, not only the tool's** (`assistantCardTier`): a mark
  paid, or a payment, that emails a client a receipt is T3, and its footer still
  says how to undo the payment. A draft whose saving updates products (a new invoice or
  quote, or a copy) says that deleting it doesn't restore their prices, not
  "You can undo it."
- **What differs by data, not by tool, is read from the data:** a reminder's
  name and notes from its plan, the receipt-email note and the tier from
  `receiptClients`, a total to check from the copy or the lines. No card
  code names a tool except `kAssistantCustomBodies`.
- **At most three amber notes show**, the gravest first (why it can't be
  approved, then what nobody typed); "+2 notes" opens the
  rest. Every value that came from a record is one note, and so is every
  client sent a receipt, so neither can be pushed behind the fold by others.
- **Neutral facts are not amber:** how a draft is numbered and dated, what a
  copy leaves out, and a notice that only says how things are (a limit, a refusal,
  a chat that is over). Amber is for what went wrong.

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
contact the read didn't return makes the recipients unknown, never a skip.

**Preview** on an invoice, reminder or quote email card
(`showAssistantEmailPreview`) shows what each client will get: subject and
body, one record at a time. It asks `POST /api/v1/templates` for the record and
the card's template (`AssistantBulkPlan.previewTemplate`) with a blank subject
and body, which the server fills as it does on sending: the client's saved
template (client, group, company), else its default in the client's language.
That only reads, and the model is never asked. It draws through the app's email
preview (`TemplatePreviewBody`), where no link or script works. It closes with
its card. What the server's preview can't know is said in it: a draft's number
(and a due date the email names) is assigned on sending, and the server fills in
the first invited contact, so one that goes to anyone else says whose details
those are. A payment's receipt has no Preview: it is sent by another path
(`EmailPayment`) than `TemplateEngine` renders, which picks no partial-payment
template and words the button in the company's language, not the client's. Nor
has a receipt sent as a payment is recorded, which doesn't exist yet.

An email, URL or IBAN the user never typed is
flagged. Enter never approves, not even on the focused button: Cmd/Ctrl+Enter
does while the card has focus (the button shows it, dimmed, with a
keyboard), and Esc cancels. Once settled, the card becomes the app's receipt
(never the model's): what was done, links to the records, what was skipped
and why. Every card can show the exact request it sends (its ⋮ →
**Technical details**, default taxes included), and a mark-paid card of more than one invoice
totals what it records per currency. Receipts: a create's links what it saved
("Invoice 0058 · Acme", "Draft invoice · Acme" while it has no number) and,
last, offers **Delete draft** (the invoice menu's own queued delete, confirmed, and
only while the server still has it as an undeleted draft the user may edit,
asked before the dialog and again after it — otherwise, or offline, the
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
cancel or delete on the invoice screen. Marking sent, an invoice or a quote,
also starts the reminder schedule (`setReminder`), which emails the client
later: the card says so where the client's settings have it on
(`send_reminders`, and one of `enable_reminder1-3` / `_endless`, or
`enable_quote_reminder1`).

**The assistant never charges a card, but sending an invoice can let the server
do it.** `AutoBillCron` charges a sent invoice with `auto_bill_enabled` once it
is due, never a draft. So a draft with it that is emailed or marked sent is
flagged on its row ("Auto-bill is on: the client's saved card can be charged when
it's due"), and one it was turned on for since the card was drawn isn't sent. A
reminder takes no draft, so it changes nothing. A new invoice (a copy or a
project's included) gets the flag from its client's `auto_bill_standard_invoices`
(`InvoiceService::fillDefaults`), never from the invoice it copies, and is a
draft: the card that sends it says so.

The changes to quotes follow the quote menu's rules, which are the server's:
one quote it won't take makes it refuse the whole request
(`BulkActionQuoteRequest`), so each is left out with its reason. It judges the
valid-until date by the client's day, which on the last one may not be this
device's: a 422 reads "past its valid until date" (`assistant_quote_refused`,
`assistant_convert_refused`). None touches a balance or files anything, so an
e-invoicing company is no different.

- **Email** sends the quote template to the recipients the card lists, as an
  invoice's does. Left out: a quote past its valid-until date, whatever its
  status (the server refuses it); a cancelled one; one already converted, whose
  client is owed the invoice now. One the client approved says so, and one they
  rejected is flagged (they can't accept it any more). A draft's row says it is
  marked sent, numbered, and valid until when: the server dates a blank one from
  the quote's *own* date as it sends it (`Quote\MarkSent`), so an old draft can
  go out already expired, which the row flags.
- **Mark sent** takes drafts only, and shows the same dates. It sends nothing,
  but the client's portal lists a quote once it is sent and it can't go back to
  draft, which is what the footer says.
- **Convert** saves one draft invoice per quote (`convert_to_invoice`): the same
  lines, dated today, numbered as a new invoice is, nothing emailed or filed.
  Drafts, sent, approved and rejected quotes convert, as in the menu; the row
  says which the client hasn't approved and flags a rejected one, and one with
  optional items nobody chose, which aren't billed. The card names the products
  saving it updates, a client whose own notes go on the invoice, and that the
  settings archive a converted quote (`auto_archive_quote`). It is T2: a draft is owed by nobody, but the client's portal shows a converted quote
  as approved, even one never sent, with a View Invoice button that opens the
  draft, and paying it there marks it sent (`ShowInvoiceRequest` asks no status,
  `Invoice::isPayable` takes a draft). Deleting the new invoice puts its quote
  to sent, whatever it was (`MarkInvoiceDeleted::triggeredActions`), though not
  while the quote is archived, so where one is, or will be, the undo says to
  restore it first.
- **A quote is never converted twice.** The quotes are re-read at the tap, and
  one that has an invoice by then is left out; the server refuses one too. A
  conversion is settled by the `invoice_id` each quote reads back with, after a
  lost answer as well, and never sent again. The receipt links the invoices
  (`AssistantWriteOutcome.created`, by quote id: the two types' ids can be
  equal) and flags one saved with another total; the model is told each new
  invoice's id.

A payment card (`enter_payment`, `lib/domain/assistant/assistant_payment.dart`)
records money the user received. It is `payments.store` and nothing more: never
a charge, a refund or a credit.

- **It shows** the client, the amount, the date, the type, the reference, each
  invoice with whether it is paid in full or what is left, and what of the
  payment stays unapplied (the server keeps it on the payment).
- **One payment is one change.** An invoice that can't take its part (another
  client's, a draft, paid, cancelled, deleted, owing less than it, or being
  edited or unsynced here) stops the whole payment: leaving it out would quietly
  leave its money unapplied. A card that can't be approved says why, and the
  model hears why when the user declines it or writes back.
- **A receipt only if asked.** The server emails one by default when
  `email_receipt` is left out (`client_manual_payment_notification`, on in a new
  company), so the app always sends it, `false` unless the user asked. Asked,
  the card is T3 and lists who gets it. Without one it says the client still
  sees the payment in their portal.
- **The client's currency, or not at all.** The server saves a payment in the
  client's currency. One whose currency this device can't tell, or a currency
  the user named that isn't it, is refused.
- **Manual Overpayments off** (`enable_applying_payments`) refuses money left
  over, as the app's own form does. No type named: the client's Default Payment
  Type, as the server's mark paid takes it. A type is found by the company's,
  the server's or the English name, and an unknown one goes back to the model.
- **At the tap everything is read again.** A balance that changed (the receipt
  says what is owed now), other recipients, or a payment of the same client,
  amount and day recorded since, and nothing is sent. One already there when the
  card was drawn, or waiting unsent on this device, is flagged.
- **A lost answer is settled by what the payment is**
  (`AssistantPaymentPlan.made`): the client's payments of that day are listed
  before and after, and exactly one new one, entered by this user by hand with
  the same amount, type, reference and invoices, is it. Anything else stays
  unknown, and nothing is sent twice.

- **An amount finer than its currency goes back** (the card would round it, and
  the server save it as it is), unless it is just what an invoice still owes. A
  document's prices may be finer, which the server keeps: its card shows them to
  all their decimals.
- The check for a payment already there sees what the user may: without
  `view_payment` the server lists only their own, never a colleague's.

A receipts card (`email_payment_receipts`) is an email card over payments:
`payments.bulk` `email`, not `email_receipt`, which only rides a create
(docs/entering-a-payment.md). The server emails the receipt of any payment,
whatever became of it, so the app leaves out the deleted, cancelled, failed,
pending and refunded ones; a partly refunded one is flagged. Recipients are
`EmailPayment`'s (`assistantReceiptContacts`): the client's main contact, or,
with `payment_email_all_contacts` and an invoice paid, everyone invited to that
invoice; where that can't be told the card says so. Unlike an invoice's email it
goes to a contact who unsubscribed (`is_locked`) too, so the card lists them, and
flags it. The invoices it paid may ride along as PDFs.

The six cards that add a record (`create_client`, `create_product`,
`create_vendor`, `create_expense`, `create_task`, `create_project`) list what is
saved and what the server fills in, are T1, offer Edit in form, and say to
archive or delete the record from its own screen to undo them. None emails
anyone, but for the teammate a task is assigned to, whom the card flags.

- **A client or a vendor** has at most one contact, whom the server emails
  invoices (or purchase orders) to from then on. One that names no currency or
  country gets the company's, which the card shows. Text with a `<` is refused
  (the server strips a name from there on), and invisible characters are dropped.
- **A product**: the server takes two with one key, so the card says when there
  is one. Its price shows all its decimals.
- **An expense** takes the company's expense settings (inclusive taxes, should be
  invoiced, invoice documents, mark paid and its payment type), under what the
  user said. The server applies none of them to an expense it is sent: React and
  the app's own New Expense do, so this does. Convert currency only opens a
  section of those forms, and tax by amount only changes how theirs is typed. Its
  currency is the user's, else its vendor's, else the company's; the exchange rate
  is the server's. Its client is its project's.
- **An expense saved as paid can email its vendor** (`notify_vendor_when_paid`).
  Where it would, it is saved as not paid, and the card says to mark it paid on
  its own screen.
- **A task** is added with at most one entry of time worked
  (`assistant_task_time.dart`), told by this device's clock, as the task editor
  tells it, and fixed when the card is drawn: approving it an hour later logs
  the same time. A start with no end is until then ("since 9"): the model is
  told the day, not the time. The server rounds an entry's end by the client's settings
  (`roundTimeLog`), so the card shows it rounded, and time rounded down to
  nothing isn't logged. Only a timer is told by the tap. Its rate, named or not,
  is the one it would be billed at (task, project, client, group, company).

**Timers** (`start_tasks`, `stop_tasks`) are the server's bulk actions, which
answer 200 for a task they leave alone, so each is settled by its time log. The
server starts one whatever its log holds; the app only where its own Start would
simply add an entry (docs/task-scheduling.md), since over a booking or a rounded
end the task could not be saved again. It leaves the status alone, where the
app's Start moves a task to In progress. A colleague's task, which a user with
the permission may run, is flagged as theirs. The elapsed time on a stop card is as
of the read, and the card says the clock runs on. The tasks refresh after, so
the app's own timer, the lists and the home-screen widget follow.

**Billing a project** (`invoice_project`, `assistant_project_invoice.dart`) saves
the invoice the project's own Invoice Project opens in the editor: the same
lines, by the same code (`assistantProjectLines`), from a fresh read of its
unbilled tasks and expenses rather than this device's. Saving it is what bills
them (`InvoiceService::linkEntities` by each line's `task_id` / `expense_id`),
and deleting the draft takes that back (`MarkInvoiceDeleted`), though only for
those not archived, which is why none is billed. T2 for the same reason a
conversion is: a client whose portal lists tasks (`enable_client_portal_tasks`)
finds a link to the draft there.

- **Nothing is billed twice.** A task or an expense on a line of an invoice this
  device hasn't synced (queued, unconfirmed or failed; the project's own Invoice
  Project, or Add to invoice) is left out as unsynced
  (`OutboxDao.unsyncedIdsAmong`): the server still lists it as unbilled.
- **An expense is billed in the client's currency or not at all.** A line has no
  currency, so one in another, with no conversion the line would take
  (`invoice_currency_id` and a `foreign_amount`, which the server leaves at zero
  when it sets the rate itself), would be billed at its face value.
- **A part of the work is never billed unsaid.** To a user without `view_task`
  (or `view_expense`) the server lists only what they added or are assigned,
  with no sign that there is more (`BaseController::listResponse`), so the card
  says nobody else's is billed (`AssistantWriteGates.ownOnly`).
- What it billed is refreshed by a page or two of the project's billed work past
  ten records (`assistantRefresh`), never one request each.

**Archive and restore** (`archive_records`, `restore_records`) are one pair of
tools for every type. What they do, by the server: the record leaves the lists
(`BaseRepository::archive`) and nothing else changes. What is owed stays owed
and can be paid in the portal. But the jobs that email clients leave archived
records out, and a client's too: reminders and late fees (`ReminderJob`,
`QuoteReminderJob`) and recurring invoices (`RecurringInvoicesCron`). So
archiving a client or a sent invoice or quote says those stop, and restoring it
that they start again, at once for a recurring invoice that fell due meanwhile;
that card's footer says so too. Auto-bill is another matter: an archived invoice
isn't charged, but an archived **client's** invoices are (`AutoBillCron` asks only
about the invoice, and `Invoice::client()` is `withTrashed`), which that card
says. The server's restore also brings back a deleted record, undoing what
deleting it did, so a deleted one is never sent.

**A restore never charges a card.** Left out, for the user to do from its own
screen (`assistant_restore_charges`):

- an invoice still to be paid that auto-bills (`auto_bill_enabled`, something
  owed), or whose payment schedule charges the card (`PaymentSchedule`, which
  runs whatever that flag says; the read asks for it with `show_schedule`);
- a client with an active recurring invoice that auto-bills (none is sent while
  the client is archived), or an unpaid invoice that does;
- a client for whom that can't be told: the lists couldn't be read, or hold only
  the user's own (no `view_recurring_invoice` or `view_invoice`).

**Undo** on the receipt (`undoAssistantArchive`) is the app's own queued restore
or archive of each record that still is as the change left it, with the same
rule about cards. So a card that archives a client, or an invoice on auto-bill,
doesn't promise it: "To undo: restore it from its own screen." One that took back only some says how many, and names each it
left with why.

A duplicate card is for a copy of one invoice (`clone_invoice`), saved as
a new draft with `invoices.store`: the server's bulk `clone_to_invoice`
saves nothing (`CloneInvoiceFactory` replicates without saving, and the bulk
answer lists the source), so the copy is the invoice menu's Clone, saved,
built on the device from a fresh read of the invoice (`assistantCloneData`,
`lib/domain/assistant/assistant_clone.dart`). The card names the invoice it
copies ("Copy of 0042", then its number, client, amount and line count), says the copy
is a draft dated the day the card was drawn, numbered on save or when sent, due from the client's
terms, with the same lines, notes, terms, discount and taxes, and that
documents and payments aren't copied and the original isn't changed; it
flags the client's own public notes, which the server puts over the copy's.
A deleted or missing invoice, a deleted client, or a user without
`create_invoice` can't be approved. **Technical details** shows the store it
sends. At the tap the invoice is read again, and a copy that would differ
from the one approved is not sent. It is settled as a create, and its
receipt is a create's: its link, **Delete draft**, and the saved total,
flagged where it differs from the original's.

A recurring invoice is saved as a draft (`create_recurring_invoice` from lines,
`make_invoice_recurring` from an invoice; `assistant_recurring.dart`), and
starting it is the user's, on its own screen: from then on clients are billed
with nobody looking.

- **Nothing sent from here can start one, send one or charge a card**
  (`testARecurringDraftIsNeverSentUntilItIsStarted` on the server, with its
  control). The server saves a new one as a draft whatever `status_id` says, and
  its cron takes only active ones. Three things would undo that
  (`testWhatWouldStartOrChargeARecurringInvoice`), so the floor refuses each:
  `start` or `send_now`, in the query or the body (MCP's guard looks only at
  `action`); `remaining_cycles` of 0, saved as completed, which any later edit to
  more makes active; and `auto_bill` left out, which takes the client's own
  setting. So `auto_bill` is always `off`, and the card says so where the
  client's default isn't. No archive or restore either: restoring one that was
  running resumes its billing.
- **The card says when:** how often and until when ("Every month, until you stop
  it"), the first invoice's day, the next two (the
  31st drifts to the 28th after a February, as the server steps it), the day each
  is due where the user set one; then, in one note, what happens once it is started (emailed, or left as a
  draft, by `auto_email_invoice`; only marked sent where nobody invited has an
  address, or Peppol's own setting skips the email) and by when to start it,
  since the missed ones then go out one per hourly run. Where the company waits
  for the last to be paid (`stop_on_unpaid_recurring`) neither the next dates nor
  that holds, so the card says it waits instead. Where the client's send time
  dates them a day off (24 is just before midnight, 0 is midnight in UTC), it
  flags the day the first is really dated. A client who already has one that isn't over is
  flagged, with links.
- **An archived client's can't be approved.** The cron passes over it, started or
  not, so nothing the card promises would come true, and restoring the client is
  one tap; the model is told to offer that. Checked again at the tap.
- **A first day is never in the past.** A new one's is the user's to say; one
  made from an invoice goes out a period after the invoice's date, or as many as
  it takes to be today or later. One that passed while the card waited saves
  nothing (`assistant_recurring_past`), and the day sent is the day the card
  showed.
- **Made from an invoice,** it is what `clone_invoice` copies, read again at the
  tap: changed since, nothing is sent. The server leaves gateway fees out of a
  recurring invoice, so the total the card shows does too, and so it does a late
  fee, which was that invoice's alone. Nor does it carry an optional line nobody
  chose on the quote it came from, which the invoice doesn't bill (nor does a
  copy). A line that names a
  month or a year (`namesAPeriod`) will name it every time, which the card says
  there (`:MONTH` and `:YEAR` in a
  new one's lines are filled per invoice).
- Otherwise it is a create: the same taxes, flags, lost answers, **Delete
  draft** and (a new one's) **Edit in form**. It takes no stock, which moves only
  when an invoice is sent. Its receipt says to open it and press Start; the
  app's own confirmation of that is the last check.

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
and exactly one new draft, the user's own and of the card's total, is the
invoice it made — but only when the
listing before held fewer than a full page (25), since past a full page an
older draft would read as new. None, two, a colleague's, another total, a
card that can't tell the total (taxes the server works out), or a full page
stays unknown and asks the user to check that client's invoices.

A create card whose client this device can't load even after refreshing it
fails to load (and offers Retry) instead of showing the company's defaults
as the client's. One whose client doesn't exist says so instead: reading it
again would never help.

A request the server says it just took (429 "Duplicate request") is an unknown
outcome, settled by reading back. A refused one says why: the first field's
error, not "The given data was invalid."

On a phone, a reply still being written when the app goes to the background
carries on: the server finishes it, and it is there when the app comes back. The
lookups it asked for are ended as Interrupted, with Retry, since the OS is about
to cut them (`AssistantLifecycleObserver`).
A change being made carries on.

## Motion and feel

Everything moves through `InMotion` (`assistant_motion.dart`), so reduced
motion changes state without moving anything:

- A message, a reply and a card fade in and rise 8 px, once — each item
  remembers it appeared (`shown`), so a rebuild or a row scrolled back into
  view stays still.
- While the assistant works, three dots pulse (`AssistantTypingDots`), but not
  while a lookup's own row spins. After 4 s without either changing they say
  "Working…", after 12 s that it can take a minute (`AssistantWaiting`); a
  screen reader hears each line once a reply. The dots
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
- New chat shows once there is a chat to leave, and forgets it, and deletes it
  from the server, only when something is said in the new one: until then Undo
  stands in its place (`undoNewChat`). The app itself keeps a chat only in
  memory. "Turn off for me" asks first.

## Consent

Every user agrees before their first message (the welcome's consent), recorded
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
`ASSISTANT_EVAL_URL` and `_TOKEN` are set, so CI never runs it.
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
  message is then refused `assistant_disabled`, one already queued too; the app
  stays and says it is turned off right now (a refresh doesn't carry this
  switch).
- One change kind: `ninja:assistant off --tool=email_invoices` — cards for
  it are refused at tap time (`write_disabled`, "This action is turned off").
- One account: `ninja:assistant block --account=<key>` (`allow` lets an
  account in during the beta, `clear` drops the override).
- The beta: `ninja:assistant beta-on` / `beta-off`; off opens it to every
  eligible plan.
- **Trying it in production:** `ASSISTANT_ACCOUNT_KEYS` in `.env`, account keys
  separated by commas. While it is set only those accounts have the assistant,
  whatever the beta says, and nobody else sees any sign of it.
- A bad app version, for one change: `ninja:assistant block-version
  --tool=<tool> --client-version=<x.y.z>` (`unblock-version` undoes it).
- `ninja:assistant status` prints them all.
- Limits per account in `config/assistant.php`: `requests_per_minute`,
  `input_tokens_per_minute` (0 turns it off; the first turn of a minute
  always passes), the daily budgets and breakers.
- **The consent text is version 3 on the server** (`config/assistant.php`), the
  first to store the conversation there, and 3 in the app
  (`kAssistantConsentVersion`) since the server's side was merged
  (invoiceninja/invoiceninja#13549): an app at 2 or below, which speaks the
  older protocol, asks to be updated, and a user who agreed to 2 is asked
  again. At 3 the consent also shows `assistant_consent_saved` (English only
  until legal signs off the wording). When the text changes again, raise both,
  in the release that carries it: everyone is asked again.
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

- A reply is written by a queued job (`StreamAssistantTurn`, `tries` 1,
  `timeout` `stream_seconds` + 30): the POST answers 202 at once, and no PHP-FPM
  or nginx timeout bounds a reply. **On hosted, give it a queue of its own** —
  `ASSISTANT_QUEUE=assistant` and a supervisor (or `queue:work
  --queue=assistant`) with `timeout` ≥ 210 s, `tries` 1 and `stopwaitsecs` above
  that: each reply holds its worker until it is written, so on the shared queue
  a few would hold up every other job, invoice emails among them. How many
  workers it has is how many replies run at once; nothing else caps them. The
  connection's `retry_after` must exceed the job timeout (a job delivered twice
  still runs once: only one can claim its message).
- **Streaming as it is written needs a real worker.** On the `sync`
  connection (upstream's default, a self-hosted server with no worker) the
  controller runs the job *after* the 202 is sent
  (`dispatch()->afterResponse()`, with `ignore_user_abort` and a raised time
  limit), in the request's own PHP-FPM process: it works, but the reply
  arrives by polling, and that process is held for the reply. That needs
  FastCGI (PHP-FPM) to send the 202 first; under mod_php the client waits
  for the whole reply.
- Live delivery needs a real broadcaster (`BROADCAST_DRIVER=pusher` on hosted);
  with `log` or `null` nothing is broadcast (the log broadcaster would write the
  conversation to the log) and the app polls.
- Every `flush_ms` (`ASSISTANT_FLUSH_MS`, 500) a running reply reads its row,
  and writes it if there is new text: about 40 small writes a second at 20
  replies.
- A message that waits longer than `queue_wait_seconds` for a worker
  (`ASSISTANT_QUEUE_WAIT_SECONDS`; unset, 60 s hosted and 120 s self-hosted,
  where the worker may be a cron `queue:work --stop-when-empty` that starts once
  a minute; never more than 135 s) fails `upstream_busy`, unsent. The deadline
  counts from the request, so queue time comes out of the 180 s.
- **A lost job or a killed worker locks nobody out.** Its message is overdue
  once it has waited that long, or run 210 s, and fails when it is next read or
  another is sent; Stop frees the user at once. A worker that comes back after
  finds its attempt over, and writes nothing.
- Conversations idle for `conversation_hours` (23) are over, and deleted hourly
  on every database (`PruneAssistantConversations`). A changed `APP_KEY` ends
  them all: the app starts a new chat.
- **What is counted** (`AssistantMeter`), in `assistant_usages`: a finished
  reply's reported usage, in the transaction that ends it; one cut short with
  text shown, its input and at least the output it ran (per model attempt, the
  larger of the relayed characters and the seconds run ×
  `cut_output_tokens_per_second`, so hidden thinking counts). One that gave the
  user nothing (stopped or out of time before any text, declined, unusable)
  costs them nothing but costs us: it goes in `unanswered_micros`, limited to
  the same daily amounts. Anthropic's own failures go in neither. The hourly
  limit counts every reply.
- **What hosted may cost** (`monthly_share`, `ASSISTANT_MONTHLY_SHARE`, 0.25):
  an account may spend that share of its plan's price (`plan_prices`, kept in
  step with the pricing page by hand) in a calendar month (UTC), both columns
  counted; a trial `trial_cents` ($1) in all. Past it, `budget_exhausted` with a
  `Retry-After` of the month's, or the trial's, end. The daily amounts still
  apply, and a self-hosted server has none.
- The per-minute request and input-token limits count only messages that are
  taken: a 409, 503 or budget 429 spends none of them.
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
  unlimited unless set. A tripped one refuses 503 `paused` until the next hour
  or day, and logs one WARNING a period (`Assistant paused: …`).
- `ended_by` in the turn log: `upstream` (it finished), `client` (it was
  stopped), `deadline`, `upstream_cut` (the connection ended mid-reply),
  `upstream_error` (Anthropic's own error event), `refused` and `unreachable`
  (Anthropic never began), `queue_wait`, `gate` (turned off while it waited) and
  `error`.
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
   can delete; a mark paid created a payment, as entering one did: delete it
   (the receipt email and the sent status stay); an email can't be unsent.

**The turn log line** (`assistant turn`, no message content): account,
a hashed user, client version and platform, status, `error_type`,
`stop_reason`, how the stream ended, model, cost in micro dollars, input
and cache-read tokens, `cache_read_percent`, `ttfb_ms` (first byte
relayed), `queue_ms`, `reads_proposed` / writes proposed, Anthropic's
`request-id`, seconds. A message that was taken has `status` 202 and, as
`outcome`, how its reply ended. Every refusal writes the line too, with its
`error_type`, so a spike of refusals shows in the same place. Useful alerts:
spend per hour above twice the week's usual; a spend breaker tripping;
`upstream_*` errors above 5% for 5 minutes; `queue_ms` climbing (too few workers);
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

- **Translations.** The 44 `_app_pending_<locale>.json` overlays have the
  strings of the first phase; the rest are English until they are translated.
  The four that say what data goes where (`assistant_consent_body`,
  `assistant_consent_saved`, `assistant_optin_body`, `assistant_report_body`)
  wait for the legal sign-off.
- **Past chats.** The server keeps a chat only while it goes on (a day at most),
  and the app starts a new one each time it is opened.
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

