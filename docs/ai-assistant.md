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
  panel owns its safe-area insets. Phones open `AssistantPhonePage`, its own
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
reach the list's shortcuts.

## Eval

`tool/assistant_eval/assistant_eval_test.dart` runs the real loop against a
real server and grades each answer against the truth read from that server
(linked records, amounts to the cent). It is skipped unless
`ASSISTANT_EVAL_URL`, `_TOKEN` and `_SESSION` are set, so CI never runs it.

## Runbook

- Turn it off for everyone: `php artisan ninja:assistant off`; one write:
  `ninja:assistant off --tool=email_invoices`; one account:
  `ninja:assistant block --account=<key>`; a bad client version:
  `ninja:assistant block-version --tool=… --client-version=…`.
- What a user's assistant changed: `php artisan ninja:assistant-writes
  --account=<key> --since=YYYY-MM-DD`.
