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

## The screenshot hooks exist in the capture build only

The guide's screenshots come from a normal build of the app signed in to a local seeded server,
built by the guide's capture tool with `--dart-define=GUIDE_SHOTS=true`.
`GuideShotFlags.enabled` (`lib/app/guide_shot_flags.dart`) is that constant `||
(kDebugMode && _debugEnabled)`: false in every store, release and demo build and in an ordinary
debug run, so everything it guards compiles out; a debug test run may switch it on to test the
hooks themselves. No build script, workflow or store config passes the define
(`guide_shot_hooks_test` greps the repo for it), and nothing in the app names the capture bridge,
`globalThis.__guideShots`: the capture entrypoint (`tools/guide_shots/app/guide_shots_main.dart`,
untracked) installs it and forwards each call to `GuideShotHooks.run`.

Every hook is a command `GuideShotHooks.run(name, params)` runs, with string parameters, and
answers JSON. `main.dart` calls `GuideShotHooks.install` inside `if (GuideShotFlags.enabled)`; it
binds the router and `Services`, and off the web registers one VM-service extension
`ext.guideShots.<name>` per command for the iOS Simulator tool. No command saves to the server.

- **`selectTab {tab}`**: a record's tab by its `DetailTabIds` id (every `EntityDetailTabs` adds
  itself to `GuideShotFlags.tabStrips` in a capture build), else any `TabBar` on screen whose tab
  reads `tab` (an editor's, a gateway's); `?tab=<id>` on a record route does the same at open.
- **`openDialog {name, entity?, id?}`**: a dialog by the guide's `@name` — one registry, the
  names `HelpDialogs` holds plus the ones proposed to the guide and not yet claimed
  (`GuideShotDialogs.unclaimed`: Enter Payment, Apply Payment, Apply Credit, Refund, Clone, the
  Convert To verbs, New Transaction Rule, the company menu), which stay out of the help topics
  until the guide claims them. With `entity` and `id` the record's page opens first. A
  record-bound dialog opens through **the record's own action** (`GuideShotDialogs.record`, by
  the action's kind), so the shot is what a tap shows; a confirmed verb (Convert to Invoice)
  shows only its question and its answer is thrown away, so nothing runs whatever closes it.
  Then a screen's registered opener, then the app-wide ones built in. No screen registers one:
  Send Email (the record's own Send Email route), Run Template and Clone all open from the
  record's actions. A fly-out (Clone's) is looked for as a **group** first (in a window narrower than 600 its children are listed in the menu itself, and the menu holding them is opened): an invoice's quick
  actions show the group's plain `clone` as a tile, which comes first in the tree and would open
  the clone editor (`GuideShotDialogs.findFor`); a record whose Clone has no fly-out (a client)
  opens its clone editor, which saves nothing.
- **`dismiss`**: closes the menus, dialogs and sheets over the page with no answer, as Escape
  does — so none of them acts.
- **`openMenu {key}`, `openSearch {text}`, `selectRows {entity, ids}`**: the menu of a keyed
  control opened through its own `MenuController` (`record_actions`: the record's `⋮` or More;
  `record_actions.menu`: the compact bar's `⋮` alone; `row.<id>.menu`: a list row's `⋮`;
  `bulk_actions`; `company_menu`, the picker sheet on a phone, whose switcher is in the drawer),
  any other keyed control tapped once (`drawer_menu`, the phone's `☰`, opens the drawer); a key
  may be given whole or without its `guide.` prefix; Search (the command palette) with text typed into its
  field, so its `onChanged` lists results and nothing is chosen; a list's rows ticked through its
  view model's own `toggleSelected`, replacing the selection.
- **`rectOf {key}`** answers a keyed control's box in logical pixels, which are CSS pixels on the
  web and points on a phone, at any device pixel ratio: `{x, y, width, height}`. The guide rings
  what it cannot find by its text — menus, figures, columns, repeated labels — through these
  keys: the record and bulk action menus, the company switcher, Search, Save, the offline strip,
  Needs your attention, a client's standing card, a list's search field and status tabs,
  each list column's header (`GuideKeys.column(id)`, `guide.column.<ColumnDefinition.id>`), and
  the icon-only controls: a compact record bar's `⋮` (`guide.record_actions.menu`, which a
  record's editor carries too on its compact bar beside Save: the editor is pushed over its record
  in the same pane, so the two are never drawn together), each list
  row's `⋮` (`GuideKeys.rowMenu(id)`, `guide.row.<record id>.menu`) and the phone's `☰`
  (`guide.drawer_menu`). A row's `⋮` is named by its row through `GuideRowScope`, which the list
  scaffold puts above each row only in a capture build, so the key compiles out elsewhere.
- **What a text lookup sees** (`findText`, `countText`, `scrollTo {text}`, all through
  `GuideShotTree.texts`): each text drawn, once. The walk asks each element for the children it
  draws (`debugVisitOnstageChildren`, as `flutter_test`'s finders do), so an `OverflowView`'s
  measured-and-hidden button or unneeded "More" (both laid out, with a box at the bar's start),
  a dropdown's unchosen items (an `IndexedStack`) and a page under a full-screen one are left
  out; a scroll view is the exception, its rows below the fold still reached by `scrollTo` and
  `fillForm`. A screen reader already hears only the drawn children, so none of this needed a
  change in the app. A field's text counts too — a picker's chosen value
  (`SearchableDropdownField`, every picker built on it, a date) is an `EditableText`'s, painted
  with no `Text` — ringed at its text's box, not the field's; a password field's never is.
- **On the iOS Simulator** every command is a VM-service extension, `ext.guideShots.<command>`
  with string parameters (a list or map as JSON), answering `{"result": …}`: a debug simulator
  build with the define has them (`flutter run -d <sim> --dart-define=GUIDE_SHOTS=true`), since
  `install` registers them off the web. An `invoiceninja://` link reaches only records, so `go`
  is the way round the app. The mobile set adds `state`, `signIn {url, email, password}` (as the
  Self-Hosted form signs in, with no Welcome and the install strip dismissed on this device),
  `findText {text}` (the on-screen boxes of a text) and
  `scrollTo {key | text}` (a control under the first screenful brought into view, answering
  its box).
- **`fillForm {route?, fields}`** types each value into the text field its label, placeholder or
  key names, through the field's own editing path, so the form reacts as to typing; it never
  presses Save or submits, and the draft stays on this device, as any unsaved edit does.
- **`switchCompany {id | name, discard?}`** goes through `switchCompanyGuarded`, as the switcher
  does, and reopens the screen in the other company. **It never waits on a question**: an unsaved
  change on screen answers `{ok: false, why}` at once, or with `discard=true` is thrown away as the
  Discard dialog's Discard does (`UnsavedChangesGuard.discardWithoutAsking`); any other dialog the
  switch puts up (unsynced Outbox changes, the assistant still writing) is dismissed, which its
  guard takes as Cancel, and named in `why`; a switch still running after 30 s answers too. It used
  to await the guard's Discard dialog for ever: the E-Invoicing shot picks EN16931 and its `after`
  steps put PEPPOL back, but PEPPOL sits below the picker's first screenful once EN16931 is chosen,
  so the step found nothing, the change stayed, and the switch home hung.
- **`setOffline {on}`** holds the app offline (`GuideShotConnectivity`) **and** holds the sync
  engine's drains (`SyncRepository.holdDrains`), so a change made meanwhile waits in the Outbox
  and never leaves the device; `discardOutbox` drops it before going back online.
- **`confirmPassword {password}`** answers only a password prompt already on screen, by typing
  into its keyed field and pressing Enter; the app keeps it for its usual five minutes and
  nothing is stored for a later prompt.
- **`go`, `setScheme`, `settle`, `countText`, `rectOf`, `stayOffline`, `discardOutbox`**: a route;
  a palette, applied through `ThemeController.adoptSynced` with no stamp so the appearance sync
  uploads nothing; frames settled; text counted; a `GuideKeys` control's box in logical (CSS)
  pixels (the keys are `GuideKeys`, `lib/ui/core/guide_keys.dart`, a leaf any widget can import;
  never rename one); the app held offline through `GuideShotConnectivity`, which only a capture build's
  `Services` constructs; the outbox discarded through the sync engine, as a user's Discard does.

`test/ui/features/help/guide_shot_hooks_test.dart` proves each one inert outside a capture build,
drives each the way the tool does, and checks the guard in the source. The tool itself
(`tools/guide_shots`) stays out of this repo until Hillel approves it.
