# In-app help — topics, links into the guide, the help panel

Companion to CLAUDE.md § In-app help. The rules sit there, one line each; this doc carries how each
works, the guide's contract behind it, and the test that pins it.

The user guide is a Laravel app (`~/Code/user-portal-docs-wt`, `https://invoiceninja.com/docs/` at
launch). The app talks to it in exactly three ways: links (`/docs/go/<topic>`), the help panel's
reads (`/docs/api/v1/help/…`, `/docs/api/v1/search.json`) and the panel's Yes / No
(`POST /docs/api/v1/feedback`). The guide's side of the contract is
`~/.claude/plans/user-guide/structure.md` §§ 2–3 and `HANDOFF.md` § 9.

## A help topic is derived from the route, and an id is never removed

`helpTopicForRoute` (`lib/domain/help/help_topics.dart`) turns the route *pattern* go_router matched
into the id, so a new route gets an id with no edit:

| Route | Topic |
|---|---|
| `/invoices` | `invoices` |
| `/invoices/new` | `invoices.new` |
| `/invoices/:id` | `invoices.view` |
| `/invoices/:id/edit` | `invoices.edit` |
| `/payments/:id/refund` | `payments.refund` |
| `/settings/client_portal/authorization` (a `:tab(...)`) | `settings.client_portal.authorization` |
| `/settings/tax_rates/:id` (the form itself) | `settings.tax_rates.edit` |
| `/reports/:report` | `reports.<identifier>` |
| `/tasks?view=weekly` | `tasks.weekly` (`?view=list` and `?view=full` send `tasks`) |
| `/sync/outbox`, `/too-old` | `sync.outbox`, `too_old` |

- A settings `/:id` is a read-only record only on the lists in `kHelpSettingsRecordViews`
  (gateways, expense categories, bank accounts, groups, payment links, users); everywhere else in
  settings the `/:id` *is* the form, so it reads `edit`. The test checks the set against the route
  tree.
- A record tab is not in the URL, so the caller passes the active `EntityDetailTab.id`; a tab
  other than the strip's landing tab is appended (`invoices.view.email_history`). The guide aliases `<entity>.view.<tab>` to the `.edit.<tab>`
  it claims for React's shape.
- A default settings tab has no slug, so it sends the bare section.
- The format is the guide's: `^[a-z0-9_@]+(\.[a-z0-9_@]+){0,5}$`, at most 120 characters.
  `helpTopicJoin` keeps the first six segments.

**The export.** `test/app/help/help_topic_routes_test.dart` walks the real router (every
`:tab(a|b)` alternative and every report spelled out), adds every record tab
(`kHelpRecordTabs`, pinned to the detail screens' sources), every settings search key and every
dialog, and checks each id. It compares the list with `test/app/help/help_topics_snapshot.txt`:

- a removed id fails the test — the guide never forgets an id, so ask it for an alias first;
- a new id fails it too, until the snapshot is regenerated:
  `HELP_TOPICS_UPDATE=1 flutter test test/app/help/help_topic_routes_test.dart`.

To send the guide its copy (`content/docs/topics/admin.json`):

```sh
HELP_TOPICS_OUT=/tmp/admin.json flutter test test/app/help/help_topic_routes_test.dart
```

It writes `{"app": "admin", "sha": "<HEAD>", "topics": [...]}`.

## A dialog's topic is an explicit name the guide has claimed

Dialogs have no route. `HelpDialogs` (`lib/domain/help/help_dialogs.dart`) names each with the `@`
segment the guide claims, and says how it is prefixed:

- **fixed** — the same wherever it opens: `app.@welcome`, `app.@command_palette`, `app.@help`,
  `app.@whats_new`, `app.@contact_us`, `app.@about`, `app.@comments_inbox`, `app.@quick_create`,
  `app.@keyboard_shortcuts`, `about.@health_check[.<row title key>]` (14 rows),
  `tasks.@timer_panel`, `recurring_invoices.@increase_prices`, `clients.@merge`,
  `vendors.@merge_into`, `tasks.edit.@move_time`, `tasks.@merge_tasks`,
  `tasks.edit.@merge_entries`, `tasks.edit.@split_entry`, `tasks.edit.@shift_times`,
  `tasks.weekly.@weekly_templates`;
- **root** — the screen's entity: `<root>.@run_template`, `<root>.@add_comment`,
  `<root>.@bulk_update` (the guide also claims `*.@run_template` and `*.@add_comment`);
- **screen** — the screen's own id when it is one the guide claims:
  `<invoices|quotes|credits|purchase_orders>.<view|edit>.@send_email`,
  `expenses.<new|edit>.@mileage`.

A new name has to be claimed by the guide before the app sends it. The same table is the demo
build's "open a dialog by name" hook, so a screenshot and the help panel call a dialog the same
thing.

## A link into the guide names a topic, behind the switch, and carries only the look

`lib/app/docs_links.dart` is the switch. `kGuideBaseUrl` (`--dart-define=IN_GUIDE_URL=…`) is empty
by default, and while it is every link stays on today's github.io page — `DocsLinks`, the sidebar's
`userGuideUrl`, the settings sections' `docsPath` — byte for byte (`test/app/docs_links_test.dart`).
With a base set, each link becomes `<base>/docs/go/<topic>?app=…&palette=…[&accent=…]&host=…&src=app`
(`guideUrl`, through `docsLinkFor(context, topic, legacy)`):

| Where | Topic |
|---|---|
| Login → Documentation | `login` |
| Sidebar User Guide, the command palette's | the screen's own topic (`currentHelpTopic`) |
| A settings page's Learn more `?` | the page's own topic — every settings page has one with the switch on |
| Client Portal → View Docs | `settings.client_portal.portal_domain` |
| E-Invoice help / the VERI*FACTU card | `settings.e_invoice` / `settings.e_invoice.verifactu` |
| The design editor's template help | `settings.invoice_design.custom_designs.edit` |
| Templates & Reminders → View Docs | `settings.templates_and_reminders` |
| Health Check rows | `about.@health_check.<title key>` — all 14 get a link with the switch on |

**The API reference is not the guide and not behind the switch:** `https://api-docs.invoicing.co/`
(the old github.io page 404s). The Flathub metainfo's `<url type="help">` stays on today's page
until the switch, when it becomes `https://invoiceninja.com/docs/` (store metadata can't carry a
topic).

**What the guide may learn** is `GuideLook.query` and nothing else: `app` (`desktop` on Mac,
Windows, Linux and the web build; `mobile` on phones and tablets), `palette` (the `LightVariant` /
`DarkVariant` name — a custom scheme sends its base), `accent` (`RRGGBB`, left out when it is the
default `2F7DC3`), `host` (`hosted` / `self`) and `src=app`. Never a user, a company or a self-hosted
server's address. `withGuideLook` adds the look only to a URL on the guide's own base.

**A record tab is reported, never read from the URL.** `EntityDetailTabs` notes its active tab in
`HelpTabTracker` (keyed by the location, on a tab change or post-frame — never in `build`, so the
strip takes no router dependency), and `currentHelpTopic` appends it when it is not the strip's
landing tab.

## The help panel shares the end-edge dock with the AI assistant, one panel at a time

`HelpPanelController` (`lib/app/help_panel_controller.dart`, built in `Services`, provided as
`HelpPanelController?`) holds whether the panel is open, its topic and history, its search and the
Yes / No given. Opening help closes the assistant; the assistant opening closes help (the controller
listens to it). `ScaffoldWithNav` draws whichever is open in the same 400 px end-edge slot, docked
from `Breakpoints.assistantDock` and as a sheet over the content below it — never two side panels.

Every entry point goes through `openHelp(context)` (`lib/ui/features/help/open_help.dart`):

| Entry | Where |
|---|---|
| **?** on every screen (`HelpButton`, key `help_button`) | list headers, the master-detail pane's chrome (record, edit, new), a phone's record and editor header, the dashboard, reports, the Tasks views, Activity, the Outbox, every settings page (its Learn more) |
| F1 (`ShortcutActionIds.openHelp`, rebindable) | `HelpShortcutHost`, mounted **above the router** in `main.dart`, so the key reaches it from inside a dialog too — the shell's `Shortcuts` never see a dialog's focus |
| Help in the command palette | after the palette closes, for the screen under it |
| The sidebar's User Guide | expanded and collapsed |
| Invoice Ninja Help in the Mac's Help menu | added by `MainFlutterWindow.connectHelpMenu` (the menu shipped empty, so macOS said "Help isn't available"); ⌘? and the `invoice_ninja/help` channel |

Wide and nothing modal: the dock. A phone: a bottom sheet (`useSafeArea: true`, 78 % high). A dialog
open over the app: a sheet of its own over it (the dock would sit under the dialog's barrier). With
the switch off, `openHelp` opens today's User Guide page for the route instead, and the **?** hides.

A dialog names itself with `HelpDialogScope` (every named dialog's `builder:` goes through
`helpScoped(HelpDialogs.x, …)`), so F1 inside it asks for `invoices.view.@send_email`, not the
screen.

What the panel renders is the guide's schema (`GET /docs/api/v1/help/schema.json`, version 1),
parsed by `HelpAnswer.fromJson` without ever throwing on a new type:

- a block type this build doesn't know is a **Read on the web** link to `page.url`; an inline type
  it doesn't know is its `text`, else its `content`, else nothing;
- a `shot` is its caption as a link, never an image;
- a `ui` inline shows this app's own label for the key (translated, Custom Labels), the guide's
  English when the key isn't ours;
- an `open` block navigates in the app when its route matches one (`router.configuration.findMatch`);
- `exact: false` puts "No article for this exact screen yet" above the broader answer; a 404 says
  the same with no answer, and search is right there;
- Yes / No posts `{"kind":"helpful","value":"yes|no","page":"<path>#<section>","app":…}` once per
  section.

The panel is **an online-first exception to "the UI reads Drift"**, like the template gallery: the
guide is public, read-only and never edited here. A topic is asked each time it opens, with the last
ETag (`If-None-Match`), and answered from the offline copy only when the guide can't be reached.

## The offline copy is a cache table, downloaded on first open and checked at most daily

`help_bundles` (schema v26 — see `docs/migrations.md`) holds one row per guide app: the guide's
`/docs/api/v1/help/<app>/bundle.json` verbatim, its ETag, the base it came from, and when it was
fetched and last checked. `HelpBundleStore` (`lib/data/repositories/help_bundle_store.dart`):

- downloads it on the panel's **first open** (`HelpPanelController.open` → `refreshBundle`), never
  before — nobody who never opens help pays for half a megabyte;
- re-checks it by ETag **at most daily**, from the panel and from start-up (`main.dart`
  → `checkBundleAtStartup`, which re-checks a stored copy and never downloads a first one); a 304
  counts as a check, a failure does not;
- answers a topic as the guide does: an exact alias, the topic, then each parent
  (`a.b.c` → `a.b` → `a`); `*` claims and aliases are skipped, since the broader topic answers well
  enough;
- never answers from a copy another base wrote (the preview, a local guide).

It is classified `cache` in `kTableRetention`: the guide can always send it again.

## The screenshot hooks exist in the demo build only

`GuideShotFlags.enabled` (`lib/app/guide_shot_flags.dart`) is `Env.isDemoBuild ||
(kDebugMode && _debugEnabled)`: constant-false in every store and release build, so everything it
guards compiles out; a debug test run may switch it on to test the hooks themselves. What it guards:

- `?tab=<EntityDetailTab.id>` on a record route opens that tab, and `GuideShotFlags.requestTab`
  moves the strip on screen;
- `GuideShotHooks.openDialog(context, '@name')` opens a dialog by the guide's name — the app-wide
  ones built in (Welcome, command palette, help, What's new, Contact Us, About, comments inbox,
  Keyboard Shortcuts, Health Check, timer panel, Add comment, Increase prices); a record-bound one
  (Send email, Mileage, the time fixes, Run template, Bulk update, the merges, weekly templates)
  is opened once its screen registers an opener with `GuideShotHooks.register`;
- `GuideShotHooks.install` registers the VM-service extensions the iOS Simulator tool drives
  (`ext.guideShots.go`, `selectTab`, `setScheme`, `settle`, `countText`, `openDialog`, `rectOf`,
  `stayOffline`, `discardOutbox`) — called from `main.dart` inside `if (GuideShotFlags.enabled)`;
- `GuideShotFlags.stayOffline` holds the app offline through `GuideShotConnectivity`, which only a
  demo build's `Services` constructs;
- `GuideShotHooks.discardOutbox` discards the active company's pending changes through the sync
  engine, as a user's Discard does;
- `GuideKeys` are the stable keys on the controls the guide rings (the **?**, the running-timer
  bar, a list's New button, the sidebar's User Guide), and `rectOf(key)` finds one.

`test/ui/features/help/guide_shot_hooks_test.dart` proves each one inert outside a demo build, and
checks the guard in the source. The tool itself (`tools/guide_shots`, `guide_shots_main.dart`)
stays out of this repo until Hillel approves it.
