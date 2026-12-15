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
