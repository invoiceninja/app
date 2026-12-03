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
         ├─ AssistantModelPort      AssistantApiModelPort → AssistantApi → POST /api/v1/assistant/messages (SSE)
         └─ AssistantToolPort       ClientPrefetchingToolPort → McpToolPort → McpClient → POST /api/v1/mcp
```

- The **server** (invoiceninja/invoiceninja#13549) holds the Anthropic key,
  adds the model, system prompt and tools to each turn, relays the stream
  byte for byte, meters it and enforces consent and the switches. It never
  runs a tool.
- The **app** runs every tool call itself through the MCP endpoint, with the
  user's own token, so the assistant can see and do only what the user can,
  and a write can only happen after the user taps its card.
- Each request runs in a fresh `RequestScope` for the conversation's company:
  one sent after a company switch is refused, never sent with the other
  company's token (`company_switched`).

## Curated tools

The model sees 12 curated tools (`App\Services\Assistant\AssistantTools`),
not MCP's generic ones, whose compacted schemas lose every description and
enum. `mapAssistantToolCall` (`lib/domain/assistant/assistant_tools.dart`)
validates a call's input and maps it to exactly one MCP `(tool, operation)`;
`checkMcpFloor` is a second, independent allowlist over the mapped call.

- `test/domain/assistant/fixtures/tool_cases.json` pins the mapping and the
  refusals; `fixtures/server_tools.json` is the server's exported schemas, and
  `server_tools_test.dart` checks both directions: every input the mapper
  accepts fits the schema, and every value the schema allows, the mapper
  accepts. Re-export it when the server's definitions change (the command is
  in the test's header).
- Strict schemas can't say "at most 25" or "0 to 100", so the mapper does.
- `taintedValues` marks an email, URL (with or without a scheme) or IBAN the
  user never typed — whatever its source. Bare domains count only under an
  IANA top-level domain (`assistant_tlds.dart`, generated).

## Transcript

`AssistantTranscript` keeps every block as the JSON it arrived as and splices
them back unchanged (`RawJson`): thinking blocks are signed against the
conversation. Only `end_turn`, `tool_use` and `stop_sequence` turns are
stored; a refusal drops the user text that caused it and withholds the tool
results it followed. Every `tool_use` gets exactly one `tool_result`, before
any user text. Blank text blocks are dropped (the API refuses them on
replay; the server replays with `drop_block`).

## Result projection

`AssistantResultProjector` decides what the model reads: an allowlist of
fields per entity (never portal links, keys, notes, custom values, contact
details), client names and currencies from this device's records, an 8 KB
cap, and per-currency totals only for a complete read — invoices without
cancelled, reversed or mixed-in drafts; payments that went through. A
complete read with no totals says "Do not total".

## Streaming

`ApiClient.openStream` opens the SSE response; `SseParser` splits it;
`AssistantStreamAssembler` rebuilds each content block from its deltas. A
turn is stored only after `message_stop`. Cancelling a stream nobody has
listened to yet still closes the socket (`IOClient` acts on an abort only
once its body has a listener). The server's curl relay writes a keepalive
every 15 s and its header wait (20 s) is shorter than the app's (45 s).

## ViewModel

`AssistantViewModel` turns `AssistantLoopEvent`s into items: the user's
messages, and each reply with its streamed text, tool rows and result sets
(by `[[results:rN]]` ref). A run that ends any way but answered gets one
`AssistantNotice`, each one string of the copy deck (`assistant_*`).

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
newest waiting change — what its button's hint shows — and never sends the
text (which would decline that change). What the user is typing lives on the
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

Nothing the user says to the assistant, and nothing it reads, reaches a log,
Sentry, the diagnostics log or the Debug Panel's request capture: the
assistant's code logs nothing, and it reaches the server only through
`ApiClient.postJsonRaw` / `openStream`, which record no bodies
(`test/lint/assistant_content_not_logged_test.dart`).

## Writes

Phase 2: the pitch's three changes — create an invoice, mark invoices paid,
email invoices. Off in every build until launch; the Debug Panel's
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
  sent without being filed) and an invoice not yet filed is not emailed
  (every email files it); the user sends it from the invoice screen.
- **Unsynced work is never raced.** An invoice with any outbox row — a failed
  one included — or named (`invoice_id`) in a queued payment or credit
  (`OutboxDao.unsyncedIdsAmong`), open in an editor, or with an unsaved draft,
  is skipped.
- **Taint is checked per string, strictly.** Each string of a change is
  scanned on its own (`assistantStringsIn`), never its JSON, whose escapes
  hid what followed a line break; in a change every delegated TLD counts,
  punycode included, and fullwidth `＠` / `。` are read as `@` / `.`.
- **The floor pins values as well as keys** — `status`, `per_page`, `page`,
  `sort`, `filter_deleted_clients`, ids — and runs in both MCP ports too, so
  the calls the runner builds itself are checked.
- **One change at a time**, and New chat waits for it (the server locks a
  bulk action per company). Stop stops a reply, never a change. Every path
  that switches company or ends the session is refused while one runs —
  the company switch, sign-out, Add Company, End all sessions, deleting a
  company (`assistantBlocksSessionChange`, reading
  `AssistantController.isWriting`) — because the change's log entry and
  read-back go out under this company's token, and a switched or revoked
  token would leave the entry pending and the outcome unknown. Moving
  around the same company never waits for it. A session change nothing
  could refuse (a 401, a token revoked elsewhere) retires the conversation:
  nothing more is asked of the model, and it is disposed once the change
  settles.
- **A create card shows the invoice the server will save.** Its client is
  refreshed from the server first, and the card applies what the server
  does on save (`AssistantCreateDefaults`): the client's inclusive-tax
  cascade, the company's default tax tiers (which the app adds to the
  request, as its own New Invoice does — the server adds none), the client's
  own public notes over the request's, no taxes for a tax-exempt client.
  Where it can't model the server (company `calculate_taxes`, product price
  conversion for a foreign-currency client) it says so; saving that updates
  products is flagged. The receipt shows the total the server saved and
  flags one that differs from the card's.
- **A lost answer is never retried.** An error after the write call is
  `unknown`: the invoices are read again to settle it, and if that can't
  confirm it the user is told to check. An error before the call is
  `notDone`.
- After a change the invoices and their clients refresh, and the `/refresh`
  delta brings the payments.

## Confirm cards

`AssistantWriteCardView` shows the change in full and names its button for
it ("Mark 2 invoices paid"). Bulk cards list every invoice from a fresh read
(`AssistantCardData`, loaded when the change is proposed), skipped ones
greyed with the reason; the button stays disabled until the read lands. A
create card shows its lines and the total `computeTotals` gives for the same
`Invoice` that **Edit in form** opens. An email card lists every address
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
and why.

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
- On a keyboard, an email card — the one change that can't be undone —
  takes focus on Cancel when it arrives, but only from an idle, empty
  composer. A user with more than one company sees the company's name on
  every card.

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
safe on a shared server.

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
- Writes are offered at all only with `ASSISTANT_OFFER_WRITES`; turning it
  off refuses conversations already pinned to the write tools
  (`tools_changed`), and the app starts a new one.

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
and cache-read tokens, Anthropic's `request-id`, seconds. Useful alerts:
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
