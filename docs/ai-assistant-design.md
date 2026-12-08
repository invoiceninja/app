# AI assistant — design principles, card spec and the pre-launch UX list

Companion to CLAUDE.md § AI assistant, `docs/ai-assistant.md` (how it works) and
`docs/ai-assistant-actions.md` (what it can do). This is how the assistant should look and feel:
the principles every new feature follows, the one card spec all changes render through, the
answer components, and the UX work to do before building the rest of the launch list. From an
independent UX review on 2026-12-06.

## The look

From Hillel's designs of 2026-12-08 (consent, an overdue list, the account review, a new account's,
a new invoice). `assistant_style.dart` has what they share, and everything in the chat is made of
it: a page a shade off the cards on it (`assistantPage`, `assistantCard`), cards of one radius
(`AssistantCard`), amounts in the words' own face with tabular figures, never the app's mono one
(`assistantAmountStyle`), headings in small capitals (`AssistantCaps`). The user's messages are the
accent, so their words are `onAccent`. Nothing is a pill (CLAUDE.md § Design system (v2)).

## Principles

1. **Show, don't narrate.** Records, totals, findings and charts are app-rendered components; the
   model writes at most 1–3 sentences that add judgement or a next step, never a restatement of
   the rows.
2. **Every answer ends with a way forward.** No dead ends: a refusal or "I can't change settings"
   always carries a link to where the user can (`open_screen`) or a suggested next action.
3. **The app owns numbers.** Anything a decision rests on comes from Drift, `computeTotals` or the
   report engine, formatted by `Formatter`; a model-typed figure is commentary only.
4. **Risk is visible before the button, not after.** Every card says who is affected (only you /
   your books / your client) and whether it can be undone, in the same place and words on all
   cards.
5. **Say what the answer covers.** Tool rows name what was read; a device-computed check states its
   coverage ("based on the 1,240 invoices on this device").
6. **Context in, not typing.** The record on screen, the list selection and the user's own data
   shape the starters and the attached context.
7. **Same grammar on every card.** One anatomy, one set of states, one copy pattern; a new action
   is a spec entry, not a widget.
8. **Quiet by default.** Amber means "this surprises or reaches outside"; neutral facts are never
   amber.

## The card spec (`AssistantCardSpec`: declarative, one widget renders all)

**Anatomy, top to bottom:**
1. **Header:** the action name as a small tag in capitals (`AssistantCaps`, which knows each
   language's and is read as written), the company after it (multi-company only), and at the end
   **Edit in form** where it opens one, then a ⋮ with Technical details.
2. **Subject:** one bold line, 20 px — the record ("Acme Corp", "Copy of 0042") or the count
   ("2 invoices").
3. **Effect line:** one plain sentence, ink2 ("Records a payment for each balance"). A new invoice
   or quote has its number and dates there instead; what saving it does is by its button.
4. **Body**, one of:
   - **Rows** (list kind): number · client · amount; skipped rows greyed with the reason. Where it
     emails them, a quiet **Preview** under the recipients.
   - **Lines** (create kind): lines, subtotal, tax, total.
   - **Fields** (client / product / task): label–value pairs.
5. **Exceptions:** amber flags only for surprises (values from records, a receipt email, product
   updates, e-invoice skips). At most 3; more collapse to "+2 notes".
6. **Risk footer:** fixed copy by tier (below), over the buttons on the page's colour; an icon only
   where it reaches outside.
7. **Actions:** Cancel, Retry where it couldn't be read, and the primary — verb +
   count + object ("Email 3 invoices"). Filled is for what happens at the tap (a change, consent,
   Send) and for an answer's one most useful step, worded so that it never sounds done
   ("Draft reminders"); the rest is tinted or outlined.

**Risk tiers** (declared per tool, test-pinned):

| Tier | Covers | Footer | Primary | ⌘↵ from composer |
|---|---|---|---|---|
| T1 internal, reversible | create draft, archive/restore, timers, save a view | "Only changes your account. You can undo it." | filled | allowed |
| T2 books | mark paid / sent, payment, convert a quote or bill a project (the client can pay the draft in the portal) | "Changes balances. To undo: <inverse>." | filled | allowed |
| T3 outward | email, reminders, receipts (a payment that emails one too) | "Your client receives this. It can't be unsent." | filled + send icon | never (card focus only) |

A change whose tier's footer isn't true of it has its own words (a quote marked sent moves no
balance), in the same place; one with no undo button names the way back.

**States:**
- **Loading:** a skeleton body; the primary disabled, its label already shown.
- **Ready.**
- **Read failed:** Retry; no approve.
- **Running:** spinner in the primary; everything else inert.
- **Done:** the receipt.
- **Partly done:** done and skipped lists.
- **Unknown:** amber, "Couldn't confirm. Check <link>"; no retry.
- **Not done:** the reason.
- **Declined:** one line, "Cancelled. Nothing changed."

**Receipt:**
- A check and the past-tense headline ("Marked 2 invoices paid").
- Record links, and skipped rows with their reasons.
- An undo row:
  - an Undo button when the inverse is an allowed action (archive ↔ restore, start ↔ stop,
    Delete draft);
  - else one sentence on how to reverse it;
  - for T3, "Sent to … Can't be unsent."
- Up to 2 follow-up chips; Delete draft after them, quiet.

**Copy patterns:**
- Title = the action noun; primary = verb + count + object; effect = present tense ("Records…",
  "Sends…"); receipt = the past tense of the primary; skip reasons = short fragments ("Already
  paid").
- Never "Are you sure"; never the model's words on a card.
- Keys: `assistant_<tool>_{title,effect,primary_one,primary_many,done,undo}`, so a new action is
  six keys plus a spec entry.

## Answer components (for #8–#14)

Defined once like the card spec. The model places one by the `[[results:ref]]` it already writes, and
one it doesn't place is drawn under the reply (docs/ai-assistant.md § Answers):

| Component | For | What it is |
|---|---|---|
| `LinkChip` (built: `links`; with values, `settings`) | #8, #9 | a breadcrumb ("Settings › Invoice Design › Footer") + Open, which flashes the field |
| `FindingsList` (built: `findings`) | #10 review my account, #11 feature check | sections Money at risk / Setup / Housekeeping / Could help you; a card each, the money's with what it comes to; each row: title with count and amount, a one-line why, one fix button, the first filled (or the row itself opens what there is to view); a new account's, only things to set up, is a checklist with its progress; passed checks collapse to "12 checks passed"; at most 3 suggestions, each with its evidence line and "Skip" (remembered per user as a `flutter_` setting) |
| `MiniReport` (built: `report`) | #12 custom reports | a small chart, the top 5 rows and the total from `ReportEngine`, with Open full report and Save this view — never an auto-open, which on a phone throws the user out of the chat |
| `Breakdown` (built: `breakdown`) | #14 explain an invoice or a quote | a waterfall: lines → discounts → tax (inclusive noted) → surcharges → total → paid → balance, from `computeTotals`; the items open in place |
| `FollowUpChips` | everywhere | 1–3 next steps the app builds from the result type (overdue → "Draft reminders for these 3"; a draft → "Email it"; a create receipt → "Email it to Acme"); a tap sends the text and the normal card follows |
| cash-flow strip (built: `cashflow`; late payers, `payers`) | #13 | a bar each for by now, 30, 60 and 90 days, with its assumption stated (the server's: each client's average days to pay, from the invoice date); who paid late most often, with the way to what is overdue |

## Before building #7 (Must)

1. **Link labels never read as a bare type ("Client", "Invoice").** Fall back to the Drift label,
   else the model's own anchor text (`assistant_reply.dart`, and the touch chips).
2. **No preamble in the answer.** Words before a tool call ("Checking.") don't merge into the final
   text: the system prompt forbids preambles, and text before a `tool_use` that duplicates the tool
   row is dropped.
3. **No re-listing.** When `[[results]]` is shown, the reply adds only what the rows don't (the
   overdue total, the oldest by N days, a suggestion). Cap replies at about 60 words unless asked.
4. **Follow-up chips** (`FollowUpChips`, above): the read → write bridge, and what #10, #13 and
   #14 lean on.
5. **Result rows say what they show.**
   - The date row reads "Due Oct 31 · 36 days late", with a status pill.
   - One money style everywhere: the app's own (`moneyTextStyle`, the typewriter face).
   - The "Balance" total moves inside the list's border, aligned with the amounts
     (`AssistantResultRows`).
6. **Card header.**
   - The company name sits at the end at its own width (today it starts mid-row).
   - Sentence case, 12 px w600, never `toUpperCase()`.
7. **Build `AssistantCardSpec` and the risk tiers, and move the six existing kinds onto it**,
   before adding any new action.
8. **Show request** moves into the card's ⋮ → Technical details.
9. **No dead-end refusals.** Every refusal and out-of-scope answer offers "What can the assistant
   do?" and, once #8 ships, a link to the right screen.
10. **The empty state sells the product.**
    - Title: "Ask, check or get things done".
    - The placeholder doesn't repeat the title.
11. **Starters from the user's data and role**, at most 4, computed from Drift when the panel opens:
    - a money starter with real figures ("3 invoices overdue · $9,840. Which ones?");
    - Review my account (#10);
    - one "do" starter, only with create permission;
    - one rotating discovery starter.

    On a record screen, record starters ("Explain this total", "Has Acme paid late before?",
    "Remind about this").
12. **The context chip names the record** ("Invoice 0042 · Acme"), not "Viewing: Invoice".
13. **Coverage disclosure** on device-computed answers (#10, #11, #13): "Checked N invoices on this
    device. Sync for a full check." whenever the cache isn't complete.
14. **The pending note** reads "Replying replaces this change", not "Sending this cancels the
    change above".

## Should (alongside the launch list)

- **Phones:**
  - A long create card collapses past 5 lines ("+6 more lines").
  - The action row pins while the card's button is off screen (the Review chip becomes the
    approve bar).
- **Tool rows become sources:** tapping "Read 3 invoices" shows the query in words and opens the
  matching filtered list.
- **Reply actions** (a quiet icon row: copy and a flag, which reports a problem) gain 👍 and 👎
  (👎 reports); this feeds the eval loop.
- **Header:** show "Beta" while in beta.
- **Money in prose:** the projector gives the model pre-formatted amounts in the company's format,
  so a "1.234,56 €" company doesn't read "$1,234.56".
- **Ways in:**
  - Built: global search's last row ("Ask the assistant: <query>"), and ⌘J in the sidebar row's tooltip.
  - A list's multi-select bar: "Ask about 5 selected".

## Could (after launch)

- Slash commands (`/remind`, `/review`, `/report`) with a type-ahead.
- Remembered preferences ("always CC my accountant"), shown and editable, with their own consent
  wording.
- A one-line card variant for a single internal, reversible change (a timer, archive one record).
- Chained proposals: after a receipt, the next card ("Created 0049. Email it to Acme?"), still one
  change at a time.
- Voice: OS dictation already works in the composer; no custom mic unless asked for.
- Before a daily digest: a dot on the entry when the account review has new money-at-risk
  findings.
