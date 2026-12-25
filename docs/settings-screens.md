# Settings screens

Companion to CLAUDE.md § Settings screens. The main file carries the 5-second decision tree, the three style names, and the User-Details anti-pattern. This doc carries the page skeletons (one recipe per style), the tabbed-shell pattern, and the rule for screens that mix top-level and cascade-aware fields.

## Smallest new-page skeleton

Each shape collapses to a short recipe. Don't write more than this — every other concern (Save button, dirty guard, FormSaveScope, override checkbox, company-switch rebuild, scope banner) already lives in the scaffold or the field widgets.

### Cascade-aware (`company.settings.*`)

Reference: `lib/ui/features/settings/views/basic/localization/localization_screen.dart`.

1. Add bindings for any new `company.settings.*` keys to `lib/ui/features/settings/widgets/settings_field_bindings.dart` (the `(read, write)` projection pair). Skip if the key is already there.
2. Write a one-line VM subclass: `class FooViewModel extends SettingsDraftViewModel { FooViewModel({required super.repo, required super.companyId}); }` — usually no body needed.
3. Build the screen as a `StatelessWidget` returning `CascadeSettingsScaffold(titleKey: 'foo', companyVmFactory: ({required repo, required companyId}) => FooViewModel(repo: repo, companyId: companyId), body: const _FooBody())`. **If your screen also touches top-level `company.*` fields (`sizeId`, `industryId`, anything not under `company.settings.*`), switch to the company-only skeleton instead** — `CascadeSettingsScaffold` swaps in `ClientSettingsDraftViewModel` at client scope where `updateCompany` is a no-op, so top-level edits would be silently dropped. See § Mixing both kinds of fields on one screen below.
4. The body is `SettingsFormShell(sections: [FormSection(title: ..., children: [OverridableTextField(apiKey: ..., label: ...), OverridableSearchableDropdownField<…>(apiKey: ..., ...), ...])])`. Drop in any `Overridable*` widget — the cascade-override semantics are wired by `OverridableField.bind` inside.
5. Export `const kFooSearchKeys = <String>[...]` from the screen file and add `'foo': [SettingsSearchTab('', kFooSearchKeys)]` to `kSettingsSearchCatalog` in `lib/ui/features/settings/settings_search_catalog.dart` (one `SettingsSearchTab` per tab for a tabbed page — see § Settings search catalog). Add the screen to `search_catalog_consistency_test`'s `_tabsUnderTest`.
6. Register the sidebar entry in `kSettingsSections` (also in `settings_search_catalog.dart`).

### Company-only (`company.*` top-level, no cascade)

Also the right pick when the page mixes `company.*` *and* `company.settings.*` and is offered at company scope only. Reference: `lib/ui/features/settings/views/basic/product_settings_screen.dart`. A mixed page a group or client may override too branches its shell on the level instead — § Mixing both kinds of fields on one screen.

1. Subclass `SettingsDraftViewModel` (same one-liner as above). The company-only VM is just a `SettingsDraftViewModel` — `updateCompany` is already on the base.
2. Wrap in `SettingsCompanyScopedHost<FooViewModel>(create: …, builder: (context, vm) => SettingsPageScaffold<FooViewModel>(titleKey: 'foo', viewModel: vm, body: const _FooBody()))`. The host owns the company-switch rebuild; do not use `CascadeSettingsScaffold` here. Pass `companyOnlyTitleKey: 'foo'` (a `TabbedSettingsShell` passes its title unless `companyOnly: false`): at group or client scope the host then refuses — the page becomes a `company_settings_only` notice under the scope banner, and the company VM is never built — so no route, search hit or Configure button can save company-wide fields under a group's or client's banner (`settings_company_scoped_host_test.dart`). User Details is the one opt-out: it edits the user.
3. Body uses plain `TextField` / `DropdownButtonFormField` / `SearchableDropdownField` that call `vm.updateCompany((c) => c.copyWith(...))`. No `Overridable*` widgets — top-level fields don't cascade.
4. Group cascade-aware (`company.settings.*`) and company-only fields into separate `FormSection`s if the page touches both, so the override-checkbox visibility lines up at client scope.
5. Search catalog + sidebar entry same as cascade-aware (steps 5–6).

### Device-local (no server, no VM)

Reference: `lib/ui/features/settings/views/basic/device_settings_screen.dart`.

1. Build the screen as a `StatelessWidget` returning `SettingsScreenScaffold(titleKey: 'foo', body: SettingsFormShell(sections: [FormSection(title: ..., children: [ThemeTile(), BiometricToggleTile(), ...])]))`. No VM, no `Provider`, no Save button.
2. Each tile reads + writes its own controller directly (`services.theme`, `services.locale`, `services.biometric`, …). New tiles belong as their own typed widget (`FooTile`) in `lib/ui/features/settings/widgets/`, not as inline `ListTile`s.
3. Pass `spacing: 0` to `FormSection` only when the tiles want their own row separators (a `Divider(height: 1)` between them, like `preferences_screen.dart`). Otherwise let `FormSection` auto-spacing handle it.
4. Search catalog + sidebar entry same as the server-backed shapes.

### Tabbed shells

Reference: `lib/ui/features/settings/views/basic/company_details/company_details_shell.dart`.

For company-only screens whose content is split across tabs, compose `TabbedSettingsShell<V>` (`lib/ui/features/settings/widgets/tabbed_settings_shell.dart`) with a `List<TabbedSettingsTab>` (each entry is `slug + labelKey + body` — the first tab uses an empty slug). Register the matching route entries with `tabbedSettingsRoutePair(...)` in `settings_routes.dart`. The shell owns the `TabController`, the URL ↔ tab-index sync, and the shared-page-key trick that keeps the draft VM alive across the bare-URL and per-tab routes — do not re-implement these inline. Per-screen specifics (e.g. Company Details' statics warm-up for the Size/Industry dropdowns) sit in a thin `StatefulWidget` wrapper around `TabbedSettingsShell`, not inside the shell itself.

### Bundled-entity CRUD (list + edit)

Reference: `lib/ui/features/settings/views/advanced/payment_terms_screen.dart` and `payment_terms_edit_screen.dart`.

For server-bundled reference entities reachable from the settings sidebar (payment terms, task statuses, group settings, tax rates, expense categories, schedules, …): the entity has a list screen at `/settings/<slug>` and an edit screen at `/settings/<slug>/new` + `/:id`. Both ends share the same chrome — `SettingsEntityListScaffold<T>` and `SettingsEntityEditScaffold<T, VM>` (both under `lib/ui/features/settings/widgets/`) — so a new entity only declares its rows, fields, and `canSave` predicate.

Use this pattern for entities that are **bundled** in `/refresh?first_load=true` (currently `task_statuses`, `company_gateways`, `payment_terms`; `tax_rates` and `designs` on deck per `lib/data/models/api/login_response_api_model.dart` § "Add new bundles here"). Full paginated entities (clients, invoices, products, …) still use `EntityListScreenScaffold` + `EntityEditScreenScaffold` from `docs/adding-an-entity.md`.

Both scaffolds take **extractor closures** (`idOf`, `isArchivedOf`, `isDeletedOf`) instead of marker interfaces. Keeps domain models free of mixin ceremony and reads naturally with freezed getters.

#### Edit screen — full skeleton

```dart
class TaxRatesEditScreen extends StatelessWidget {
  const TaxRatesEditScreen({this.existingId, super.key});
  final String? existingId;

  @override
  Widget build(BuildContext context) {
    final services = context.read<Services>();
    final companyId = services.auth.session.value?.currentCompanyId ?? '';
    final repo = services.taxRates;

    return SettingsEntityEditScaffold<TaxRate, TaxRateEditViewModel>(
      existingId: existingId,
      backRoute: '/settings/tax_rates',
      createTitleKey: 'new_tax_rate',
      editTitleKey: 'edit_tax_rate',
      wireName: 'tax_rate',
      watchById: (id) => repo.watch(companyId: companyId, id: id),
      refreshAll: () => repo.refreshAll(companyId: companyId),
      onArchive: (id) => repo.archive(companyId: companyId, id: id),
      onRestore: (id) => repo.restore(companyId: companyId, id: id),
      onDelete:  (id) => repo.delete(companyId: companyId, id: id),
      vmFactory: ({existing}) => TaxRateEditViewModel(
        repo: repo, companyId: companyId, existing: existing,
      ),
      isArchivedOf: (t) => t.archivedAt != null,
      isDeletedOf:  (t) => t.isDeleted,
      canSave: (vm) =>
          !vm.isSaving && vm.isDirty && vm.draft.name.trim().isNotEmpty,
      bodyBuilder: (context, vm) => [
        FormSection(
          title: context.tr('tax_rate'),
          children: [
            SettingsTextField(
              initialValue: vm.draft.name,
              labelKey: 'name',
              onChanged: vm.setName,
              errorText: vm.fieldErrorFor('name'),
              externalSyncKey: vm.original?.id,
            ),
          ],
        ),
      ],
    );
  }
}
```

The scaffold owns the load → vm-build → save lifecycle, the AppBar overflow + Save button, and the `FormSaveScope` + `SettingsFormShell` wrapping. `bodyBuilder` returns a list of `FormSection`s so a screen can compose multiple cards (e.g. "Tax rate" + "Advanced") if needed.

Use `SettingsTextField` (`lib/ui/features/settings/widgets/settings_text_field.dart`) instead of rolling a per-screen `_NameField`. It owns the `TextEditingController`, wires `FormSaveScope` for Enter-to-save, and **reseeds the controller when `externalSyncKey` changes** so external draft mutations (deep-link arrival, unsaved-changes-guard Discard) repopulate the field instead of being silently dropped. Pass `vm.original?.id` as the sync key.

#### List screen — full skeleton

```dart
class TaxRatesScreen extends StatelessWidget {
  const TaxRatesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final services = context.read<Services>();
    final companyId = services.auth.session.value?.currentCompanyId ?? '';
    final repo = services.taxRates;

    return SettingsEntityListScaffold<TaxRate>(
      titleKey: 'tax_rates',
      sectionTitleKey: 'tax_rates',
      newRoute: '/settings/tax_rates/new',
      newLabelKey: 'new_tax_rate',
      emptyIcon: Icons.percent_outlined,
      emptyTitleKey: 'no_tax_rates',
      emptyHintKey: 'no_tax_rates_hint',
      supportsArchive: true,
      // Guard the empty-companyId race during logout / pre-tenant-pick
      // — the scaffold fires refreshAll unconditionally in initState.
      refreshAll: () async {
        if (companyId.isEmpty) return;
        await repo.refreshAll(companyId: companyId);
      },
      stream: ({required includeArchived}) => includeArchived
          ? repo.watchAllIncludingArchived(companyId: companyId)
          : repo.watchAll(companyId: companyId),
      isArchivedOf: (t) => t.archivedAt != null,
      isDeletedOf:  (t) => t.isDeleted,
      rowBuilder: (t) => _TaxRateRow(key: ValueKey(t.id), rate: t),
      archivedRowBuilder: (t) =>
          _TaxRateRow.archived(key: ValueKey(t.id), rate: t),
    );
  }
}
```

The scaffold owns the `StreamBuilder`, the empty state, the `FormSection` container, the "+ New" tile, the Show Archived / Show Active toggle in the AppBar, and the archived section. The list card carries no heading when `sectionTitleKey == titleKey` (every screen but Group Settings) — it would only repeat the AppBar; the archived card keeps "Archived". An empty list is the shared `EmptyStateBody` (icon, title, `emptyHintKey`, the create button) centred inside that card at the top of the column — § The Tags page: a page-wide control on the intro row, the shared empty state in the card — never an `EmptyState` centred mid-page, which sat below the fold on a phone. A screen with `starters` (Schedules) has no generic empty title at all: the hint, one `ListTile` row per starter, then the same "+ New" row the populated list ends with. Each row builder is a thin `StatelessWidget` rendering a `ListTile` + `Divider` (see `_PaymentTermRow` for the canonical layout including the muted "Archived" pill for the `archivedRowBuilder` variant).

#### Reorderable lists

When the entity supports drag-to-reorder (task statuses today; schedules likely), pass an additional `onReorder` callback and a `reorderableRowBuilder: Widget Function(T item, int index)`. The scaffold owns the optimistic snapshot so the drag drop repaints instantly, and the row's `index` is what the caller wires into `ReorderableDragStartListener(index: index, ...)`. Reference: `task_statuses_screen.dart`.

## Mixing both kinds of fields on one screen

When a single page touches *both* `company.settings.*` (cascade-aware) and `company.*` (top-level) fields — e.g. Company Details "Details" tab — never let a `company.*` field render under a cascade VM. The cascade scaffolds swap in `GroupSettingsDraftViewModel` / `ClientSettingsDraftViewModel` at group / client scope, where `updateCompany` is a no-op (top-level fields don't apply per-group or per-client) — the UI would silently drop the user's edits to those fields. Two shapes:

- **Company scope only** → `SettingsPageScaffold<V>` with a company-only VM (`SettingsDraftViewModel` subclass) behind `SettingsCompanyScopedHost(companyOnlyTitleKey:)`, which refuses at scope (§ Company-only).
- **Overridable at group / client scope too** → branch the shell on `SettingsLevelController.isCompany`, read once (the route's `_SettingsLevelKeyed` remounts on a level flip): the company-only shell at company scope, `CascadeTabbedSettingsShell` / `CascadeSettingsScaffold` at scope. Bodies read `SettingsDraftHost` (both shells provide it), and every `company.*` field, card or tab is left out when `vm.isCascadeScope`. Company Details is the reference (invoiceninja/invoiceninja#13499 — a group or client is a brand of its own): `CompanyDetailsShell` keeps `TabbedSettingsShell` at company scope and drops the Documents tab (`company.documents`, which nothing prints at scope) at group / client scope; the Details tab drops the "business" card (`_SizeField`, `_IndustryField`) there, as React's `Details.tsx` and `useCompanyDetailsTabs.tsx` do. Mirror each gate in the search catalog (`clientEditable: false` on a tab, `keyGates` on a field).

Group cascade-aware and company-only fields into separate `FormSection`s so the override-checkbox visibility lines up and the company-only card can drop out whole.

Reminder: every new settings page must also contribute its field labels to `kSettingsSearchCatalog` — see CLAUDE.md § Settings search catalog.

## Adding a top-level `company.*` field

A field under `company.settings.*` round-trips automatically through the `settings` JSON blob. A **top-level** `company.*` field does not — it needs a dedicated column and five coordinated edits, and skipping any one of them loses the server's value silently:

1. `CompanyApi` declaration (`lib/data/models/api/company_api_model.dart`) with the wire `@JsonKey` name.
2. Domain `Company`: field + `fromApi` + `toApiJson()` (`lib/data/models/domain/company.dart`).
3. Drift column in `companies_table.dart` — plus a forward migration (`docs/migrations.md`), since the app is shipped.
4. `CompanyRepository`: the `updateCompany` companion, the `applyUpdateResponse` companion, and `_fromRow`.
5. **`CompanyEnvelopeApi` (`lib/data/models/api/login_response_api_model.dart`) *and* the `CompaniesCompanion.insert` in `AuthRepository._persistAndActivate`.**

Step 5 is the one that used to get skipped. `_persistAndActivate` re-writes the companies row from the envelope on every login/refresh, so a column the envelope doesn't declare lands its Drift **table default** — overwriting whatever the server actually sent. That's issue #29: the SMTP block was modelled everywhere except the envelope, so every app launch blanked the user's mail credentials, and a save made from that blanked draft pushed the blanks back to the server.

There is no "applyUpdateResponse-only" exemption. `/login` and `/refresh` build the company with the same `CompanyTransformer` as `GET /companies/{id}`, so every top-level column is already on the wire — declare it on the envelope and mirror it in the login insert. Sole exception: a **write-only** secret the server never returns (`e_invoice_certificate_passphrase` — only its `has_…` flag comes back). Verify with a probe (`docs/probing-the-demo-api.md`) if you're unsure a key is returned.

If the money/date `Formatter` reads the field, also overlay it from the row in `Services._buildFormatter`.

## Company Details style — when each option applies

- **Cascade-aware (fields on `company.settings.*`)** → wrap in `CascadeSettingsScaffold` (`lib/ui/features/settings/widgets/cascade_settings_scaffold.dart`). It picks the right VM for the active `SettingsLevelController` (your factory at company scope, the shared `ClientSettingsDraftViewModel` at client scope), delegates VM lifecycle (build, load, dispose, company-switch rebuild) to `SettingsCompanyScopedHost`, and hands the result to `SettingsPageScaffold`. Caller supplies just `titleKey`, `companyVmFactory`, and `body`. Reference: `lib/ui/features/settings/views/basic/localization/localization_screen.dart`.
- **Company-only (also touches top-level `Company` fields like `sizeId` / `industryId`)** → wrap in `SettingsPageScaffold<V>` directly with a company-only VM. The cascade scaffold isn't appropriate because the client scope wouldn't apply to top-level Company fields. Reference: `lib/ui/features/settings/views/basic/company_details/company_details_shell.dart` at company scope (which uses `SettingsCompanyScopedHost` directly because it needs to own its own `TabController` outside the scaffold); § Mixing both kinds of fields on one screen for its group / client branch.
- **Action-only sub-shape (no editable fields)**: some Company Details tabs render server state and trigger uploads instead of editing fields — `documents_screen.dart` and `logo_screen.dart` are the precedent. They're still Company Details style: same `SettingsFormShell` + `FormSection` chrome, same VM, same Save button (just no contribution to it). The upload is queued in the outbox straight from the screen, not through the draft: the company's logo as an `update` row with `_action: upload_logo`, a group's or client's as a `logo_upload` row to its own record (`uploadScopedLogo`, `logoUploadHandlers`). A client's logo upload is followed by a settings PUT — `POST /clients/{id}` with a file and no `settings` resets the client's overrides server-side (`restoreClientSettingsAfterLogo`).
- Body in either case: `SettingsFormShell(sections: [FormSection(title: ..., children: [...]), ...])`. The shell handles centering + max-width + padding; `FormSection` is the bordered card with header + divider + content column. **`FormSection` auto-inserts `InSpacing.lg` between adjacent children** — drop the manual `SizedBox(height: InSpacing.lg)` interleaves. Pass `spacing: 0` only when the section owns its own row separators (e.g. a `Divider` between tiles, like `preferences_screen.dart`).
- Field widgets — pick by **where the field is stored**:
  - `company.settings.*` (cascade-aware) → `OverridableTextField` / `OverridableDropdownField` / `OverridableSearchableDropdownField` / `OverridableMarkdownField`. They render the override checkbox at group/client scope and hide it at company scope, so one call site covers both.
  - `company.*` (top-level: `sizeId`, `industryId`, `customFields`, `legalEntityId`, …) → plain `DropdownButtonFormField` / `SearchableDropdownField` / `TextField` that call `vm.updateCompany((c) => c.copyWith(...))`. These do not cascade and do not get the override wrapper. Group cascade-aware and company-only fields into separate `FormSection`s when they're on the same screen — Company Details "Details" tab is the canonical example.

## Width cap: every body under `/settings/...` goes through `SettingsFormShell`

`SettingsFormShell` (`lib/ui/features/settings/widgets/settings_form_shell.dart`) wraps its body in `ListView → Align(topStart) → ConstrainedBox(maxWidth: 720)` and adds the outer `EdgeInsets.all(InSpacing.xl)` padding. **Every screen the user reaches from the settings sidebar renders its body through it** so the column width matches across Localization, Online Payments, Company Details, etc. With 960 px or more of content width the cap rises to 1000 and the sections go side by side — § A section can carry a description, and a wide page lays sections side by side.

This rule applies even when the surrounding chrome isn't the standard settings scaffold. The gateway-edit screen lives under `/settings/company_gateways/.../edit` but uses `EntityEditScreenScaffold` (the same chrome Clients / Products / Tasks use) because it's a full CRUD entity. `EntityEditScreenScaffold` deliberately does **not** constrain width (Clients / Products / Tasks live outside `/settings/...` and want the full window). To get the right look under `/settings/...`, each of the four gateway-edit tab bodies wraps in `SettingsFormShell`:

- Pure-`FormSection` bodies → `SettingsFormShell(sections: [FormSection(...), ...])`. Reference: `gateway_settings_tab.dart`, `gateway_required_fields_tab.dart`.
- Tabs with a leading non-section element (a Learn-more button, a chip selector) → `SettingsFormShell(child: Column(crossAxisAlignment: stretch, mainAxisSize: min, children: [..., FormSection(...), ...]))`. Reference: `gateway_config_form.dart`, `gateway_limits_fees_tab.dart`.

The anti-pattern: a top-level `ListView(padding: EdgeInsets.all(InSpacing.lg), children: [...])` inside a settings tab. The body stretches full-width on a wide window and visibly diverges from neighboring settings screens. The fix is mechanical: hand the same children to `SettingsFormShell` and drop the manual `ListView` + padding.

The TabBar above an entity's edit tabs stays full-width — TabBars conventionally span the full bottom of the AppBar (matches `CascadeTabbedSettingsShell` for Localization). Only the per-tab body gets capped.

### Settings content and tab strips are start-aligned, and a strip fades where it runs past the pane

The column sits at the **start** of the pane, not centred (D5 of the settings pass): on a wide pane a centred 720 px column split the spare width into two gutters and left the form floating away from the title and tabs above it. Every settings `TabBar` is `isScrollable` + `TabAlignment.start`, wrapped in `SettingsTabStrip` (`widgets/settings_tab_strip.dart`), which lays `ScrollEdgeFades` over it in the colour behind it (the AppBar's, or the scaffold's for a strip in a page body: Payment Link and Gateway edit). `settingsTabBarPadding()` insets the first label to `InSpacing.xl`, level with the content's edge. Device Settings alone takes no inset: its five tabs fit a 360 px phone with 4 px to spare, and the inset costs 12. `TabAlignment.start` asserts on a non-scrollable bar, which is why it is set per strip and not in `theme.dart`. The shells: `tabbed_settings_shell`, `cascade_tabbed_settings_shell`, `online_payments_shell`, `account_management_shell`, `device_settings_screen`, `custom_fields_shell`, `payment_link_edit_screen`, `company_gateway_edit_screen`.

## AppBar chrome: back arrow vs hamburger

`SettingsScreenScaffold` picks the leading widget; ~40 screens funnel through it,
so don't hand-roll one. The rule is **not** width alone (that was issue #40 —
the hamburger owned the slot at every narrow width, so the arrow could never
appear, and the screen offered no way back to the Settings menu):

- **Section list beside you** (`SettingsTwoPaneScope.of(context)`, published by
  `SettingsShell` from the `LayoutBuilder` that decides the split) → no leading.
  An arrow would be actively wrong there: `/settings` redirects straight back
  out to Company Details at that width.
- **Otherwise, a sub-page** (`Navigator.canPop()`) → `const BackButton()`. It
  pops, which runs the page's `PopScope` discard guard and matches what the
  Android back gesture does. Settings routes carry no `GoRoute.onExit`, so a
  `go()`-based back would skip the guard silently.
- **Otherwise, narrow** → `DrawerHamburger()` + the `AppDrawer`. This is the
  `/settings` index, a nav root. Sub-pages deliberately drop `drawer:` so the
  Scaffold's edge-drag can't fight the back gesture.
- An explicit `leading:` still wins at every width, for drill-ins that want an
  arrow even on two-pane.

`automaticallyImplyLeading` is **always false** here. Leave it inferred and
`AppBar` synthesizes its own back button from `impliesAppBarDismissal` — true on
every nested settings page — putting an arrow on the two-pane layout.

Settings destinations that are *entity lists* (Credit Cards & Banks, Payment
Links, Expense Categories) don't reach this scaffold; `settingsBackTargetFor`
(`settings_two_pane_scope.dart`) gives `EntityListScreenScaffold` the same
affordance. Note the arrow is structural **Up**, not history Back: landing on
the URL-parent makes `NavHistoryController` *replace* the entry rather than
append (CLAUDE.md § Strict rules).

## The `/settings` index: search lives in the AppBar

The index is the one settings screen that does **not** go through
`SettingsScreenScaffold` — it's a nav root and owns its own `Scaffold`. It also
owns the search chrome, and that placement is load-bearing:

- The field lives, always visible, in a 56 px `bottom: PreferredSize(...)` —
  the same shape as `EntityListAppBar`'s narrow chrome (a toolbar over a 56 px
  search row) — and ✕ joins `AppBar.actions` only while a search is open.
  **Neither may live in the scrolling body.** The magnifying glass used to be
  the `trailing:` of the in-list "Basic Settings" header, so it scrolled away
  and the user had to fling back to the top (issue #42). Later the phone kept a
  magnifier in `actions:` that revealed the field; that went too (settings pass
  O1) — a search box people can see is one they use, and the wide pane had
  already proved it.
- The 56 isn't arbitrary: minus the 8 px bottom pad it's the 48 px intrinsic
  height a `prefixIcon` forces. The `title:` slot clamps to `kToolbarHeight`
  and re-creates the clipping `SettingsSearchField`'s comment describes.
- Keep the `AppBar` inline. It derives `preferredSize` from `bottom` itself.
  `EntityListAppBar` is a custom `PreferredSizeWidget` only because its search
  row has to grow when filter chips wrap (`docs/list-search-field.md`); a
  settings search field is one line, always.

`SettingsSearchController` (`state/`) holds the open/closed flag, query and
focus node, because the trigger and the results no longer share a parent. The
invariant is **whoever creates the controller renders the trigger**: pass one to
`SettingsListSidebar` and it renders only list-or-results; pass none — the wide
280 px pane, which has no AppBar — and it owns the state *and* pins the screen
title and the **search field itself** above its scroll area. One nullable param,
not a second bool: a flag would allow two triggers, or none.

At both widths the field is **always visible** — there is no magnifier to
find first. Focusing it (a tap, a click, Tab, `/`) or typing into it opens the
search; ✕ (shown only while searching) and Esc close it, and on a phone ✕ and
Android back also drop focus, which is what puts the keyboard away. The field
is built once, outside the builder that swaps the section list for results, so
a keystroke never re-mounts it and focus stays put.

The pinned header carries the **screen** title, never a group label. Lifting
the first group header up into it was the obvious move and it's wrong: the
header doesn't scroll, so the label goes on claiming Basic Settings once the
user reaches Advanced. Every group header stays in the list, at both widths.

## The settings nav is React's Basic and Advanced halves

`SettingsSectionDef.group` is a `SettingsGroup` — `basic` (**Basic Settings**)
or `advanced` (**Advanced Settings**) — and the membership and order are the
React app's (`basic` / `advanced` in `src/components/layouts/common/hooks.ts`),
so a user moving between the two clients finds a page in the same half at the
same rank:

- **Basic**: Company Details, User Details, Localization, Payment Settings,
  Tax Settings, Product Settings, Task Settings, Tags, Expense Settings,
  Workflow Settings, Account Management, Backup | Restore, Import | Export —
  then Device Settings and Keyboard Shortcuts, which only this app has.
- **Advanced**: Invoice Design, Custom Fields, Generated Numbers, Client
  Portal, E-Invoicing, Email Settings, Templates & Reminders, Bank Accounts,
  Group Settings, Payment Links, Schedules, User Management, System Logs.

A five-topic split (Company / Billing / Documents / Products & Work / App &
Data) shipped for one round and was reverted on the owner's call: parity with
React beats a grouping only this app has. React's "Pro" badge beside the
Advanced header is not copied — the plan gate is a per-row lock here.

- The nav lists `SettingsGroup.values` in order and, inside a group,
  `kSettingsSections` in catalog order — so a section moves by moving its
  entry, and `kSettingsSections` is kept sorted by group.
- A group whose every section is out of scope draws no header (React hides
  Advanced the same way).
- A search hit for a whole section names its half as the subtitle
  (`settingsHitSubtitle`).
- Both labels are Transifex's `basic_settings` / `advanced_settings`.

Test: `settings_index_search_test.dart` pins both lists against React's.

## The phone settings home shows each section's current value

The narrow `/settings` index (`SettingsScreen`) draws what each page is set to
beside its title (R1 of the settings pass), so the home answers "what is my
currency / is a gateway connected" without a tap. `SettingsHomeSummaryViewModel`
(`view_models/`) lives in the screen's `State`, keyed on the active company,
and opens every source once — never in a `build`. All of them are local
(Drift's bundled tables, the company row, the statics cache, the theme
preference): **the home never makes a request.**

| Row | Shows |
|---|---|
| Localization | `USD · English` — the currency code (isolated LTR) and the picker's language name |
| Payment Settings | gateway count, or a warning icon when there are none (screen reader: `no_gateway_connected`) |
| Tax Settings | the named default rates in the slots the company shows, `VAT 20% · GST 5%` (`Formatter.percent`) |
| Account Management | the hosted plan (`planHeadlineKey`, + Free trial); nothing self-hosted |
| Invoice Design | distinct invoice / quote / credit / PO design names for enabled modules, two then `+n` |
| Client Portal | the portal host (`clientPortalUrl`), or Disabled |
| E-Invoicing | the format code while e-invoicing is on |
| Device Settings | Match system / Light / Dark |
| Custom Fields, User Management, Bank Accounts, Group Settings, Payment Links, Schedules | a trailing count of active rows (labelled slots for Custom Fields) |

- **A text value is a one-line `ink3` subtitle; a count is a trailing neutral
  number and a zero draws nothing; a problem is a trailing warning icon.** One
  per row.
- **Nothing is claimed before its source answers** — a count or warning
  appears only once its stream has emitted, so a company with gateways never
  flashes the warning.
- **The plan-gate lock wins** — a locked page shows the lock and no value.
- **Company scope only, phone home only.** At client or group scope a value
  would be the company's, not the one the page opens on; the wide nav sits
  beside the page itself, and search hits are about fields, not values.
- Tags are not bundled, so they stay plain rather than show a partial count.
- `SettingsHomeSources` is the seam: production builds it from `Services`, a
  widget test provides `Provider<SettingsHomeSources?>`.

Tests: `settings_home_summary_view_model_test.dart`,
`settings_index_search_test.dart`.

`SettingsScreen`'s `PopScope` makes Android back collapse an open search before
leaving, gated on `!SettingsTwoPaneScope.of(context)` — a resize past
`Breakpoints.settingsTwoPane` leaves the screen mounted but `Offstage` inside
`HiddenShellNavigator` (`settingsIndexRedirect` runs on *navigation* only), and
an invisible open search must not swallow the press. When `canPop` is true the
route bubbles to `SystemBackGate` exactly as before.

## The phone settings home is two grouped cards

On the phone home (the host-owned list in `SettingsScreen`) each half is one
inset card — `InRadii.r3`, `surface`, the `border` side `FormSection` uses —
under a small muted label (`ink3`, 13 px, never the accent heading or
uppercase), instead of one flat list. The wide nav keeps its flat rows and
accent headers: it sits beside the page it opens, with the open one tinted.

- **A row** (`_SettingsHomeRow`) is the icon, the name, the R1 value as a
  one-line `ink3` subtitle, the trailing count / warning / lock, and a `›`
  (`chevron_right` matches the text direction, so it mirrors in RTL).
- **56 px with a subtitle, 48 without**, as a `minHeight` — a large text
  scale grows the row instead of clipping it, but nothing pads it taller.
- Hairlines between rows start at the title, past the icon
  (`Divider.indent` is directional).
- **A screen reader hears one button per row** (`MergeSemantics` around a
  `button` node) and **each group label as a level-2 heading**.
- The company card and the search field stay above the groups.

Test: `settings_index_search_test.dart`.

## The phone settings home opens on the company card

The narrow `/settings` index (`SettingsScreen`, host-owned search) leads its list with a card for the active company: its avatar and name, and a second line that reads **Switch Company** at company scope or names the scope (**Client Settings: Acme**) when the settings are scoped to a client or group. A tap opens the existing `showCompanyPicker` sheet, whose "New company" row stays the only one — the card adds no second entry. The card is not drawn on the wide pane (the rail's switcher sits beside it) nor while a search is open (the results own the list). It is a local `Material` with a rounded-rectangle border and an `InkWell` (`Ink` is banned), and at least 44 px tall. Test: `settings_index_search_test.dart`.

## The wide nav's rule and a page's tab-strip rule are one line

On the two-pane layout the line under the nav's **Search Settings** field and
the line under a page's tab strip are one line across the window. They used
to miss by a few pixels: the nav stacked padding around its title and field
while the page had a 56 px toolbar and a 48 px strip.

- **Both come from `kSettingsHeaderHeight`** (`settings_tab_strip.dart`) =
  `kSettingsTitleBarHeight` (the AppBar's `toolbarHeight`, set explicitly in
  `SettingsScreenScaffold`) + `kSettingsTabStripHeight` (48, the strip's
  hairline included; `SettingsTabStrip` fixes its `preferredSize` and box to
  it). The nav's title row is the title bar's height — so the two titles share
  a centre line — and its search row is the strip's height minus the 1 px
  `Divider` under it.
- Never fix a near-miss with a padding tweak: change the constants, and both
  sides move together.
- The page's AppBar takes the top inset (a tablet's status bar); the nav adds
  the same `MediaQuery.paddingOf(context).top` above its block.
- The wide search field caps its prefix icon (`SettingsSearchField.fitsRow`):
  40 px with a pointer, `InSizes.touchTarget` on touch, so it fits the 47 px
  row; the icon's default minimum would make it 48.
- **An untabbed page draws no rule under its AppBar**, so there is nothing to
  near-miss: its 56 px title bar ends in a tone change and its first card
  starts well below the nav's rule (≥ 12 px clear, asserted).

Test: `settings_index_search_test.dart` (`the wide header rule`) measures the
nav's rule against the bottom of the `TabBar` (whose divider is its last pixel
row) on a tabbed page, and the untabbed case.

## Save leads the settings AppBar cluster, and Discard undoes rather than asks

A draft page's AppBar actions read, from the start of the end-aligned cluster, `[Save][Discard][page extras…][?]` (`SettingsPageScaffold`'s `_SaveDiscardCluster`, then `SettingsScreenScaffold`'s "Learn more" icon, which used to come first):

- **Save** is a `FilledButton` with `minimumSize: Size(64, 44)` (the theme's `Size.fromHeight(44)` is infinitely wide in a `Row`), enabled only while the draft is dirty, not saving, and past any `canSaveOverride`. It stays at the top on phones too — there is no bottom bar.
- **Discard** shows only while dirty. It opens no dialog: `runSettingsDiscard` takes `SettingsDraftHost.draftSnapshot()`, calls `reset()`, and toasts "Changes discarded" with an **Undo** that hands the snapshot to `restoreDraftSnapshot`. `DraftStreamHost`, `ClientSettingsDraftViewModel` and `GroupSettingsDraftViewModel` snapshot their (freezed, immutable) draft; every restore is ignored after dispose, because the toast outlives the page. User Details returns no snapshot while a new password is typed — the toast then has no Undo rather than holding the secret for its lifetime.
- **⌘S / Ctrl+S** is the Save button by keyboard (`_SaveShortcut`, D1 of the settings pass): the same gate — dirty, not saving, `canSaveOverride`, and never on a tab whose `saveVisible` hides Save — and the same `runSettingsSave`, bound around the whole page so a field in the AppBar keeps it, and listed in the `?` cheat sheet. Every cascade page has it too, because `CascadeSettingsScaffold` builds a `SettingsPageScaffold`. Like the entity edit screens, it needs focus inside the page.
- **Unsaved** sits beside the title on a wide pane (`UnsavedLabel.listening`, the same widget the entity edit screens use, driven by the host instead of a `GenericEditViewModel`); `SettingsScreenScaffold(titleTrailing:)` gates it on its own `LayoutBuilder`, never the window.
- `SettingsEntityEditScaffold` (tax rates, payment terms, the designer…) puts Save first too, `[Save][actionsBuilder…][⋮]`, at 44 px, with the same Unsaved label.

Tests: `settings_page_scaffold_test.dart`, `settings_docs_links_test.dart`.

## A section can carry a description, and a wide page lays sections side by side

`FormSection(description:)` draws one muted line or two under the title. Under a `SettingsFormShell` whose content is at least `kSettingsSideLayoutMinWidth` (960) wide, the shell raises its cap to `kSettingsSideLayoutMaxWidth` (1000) and publishes `FormSectionSideLayout`: each section puts its title and description in a 200 px start column, a 40 px gap, and the card (≥ 720) beside it holding only the fields — a `trailing` button moves to the top of the card. Narrower, everything stacks inside the card as before. The line is 960 because the settings pane measures ~927 px at 1440 but less at 1366 / 1280, where a 200 px column would starve a `FormFieldPair` (600 px).

- **The shell always mounts `FormSectionSideLayout` and only flips `enabled`, and under it a section builds one tree for both layouts**, so a resize across the line keeps every field's state and focus. Outside a shell there is no scope and a section is the plain card, because a `Row` with `Expanded` would throw where an edit form gives it unbounded width. A card's own fields sit under `enabled: false`, so a nested section never splits again.
- **A section title is a level-2 heading** (`header: true, headingLevel: 2`; the page title is level 1).
- **A section title must never repeat a field label inside it**: the search reveal flashes the first `RichText` on the page that reads the label, and the title comes first in either layout. Tax Settings' card around the Calculate Taxes switch is titled **Automatic Taxes** (`automatic_taxes`) for this reason.
- Descriptions are added only where they say something the title and labels don't, from the existing Transifex `*_help` keys first (the Custom Fields sections, Company Details' Business) and one app-local key (`company_contact_section_help`).
- Non-section content in a page body (a banner, a custom child) spans the full 1000 in side mode.

Tests: `settings_form_shell_reveal_test.dart` (side layout, reveal, heading level), `form_section_test.dart`.

## A page subtitle is the first line of the body, at company scope only

`SettingsFormShell(subtitle:)` draws the page's purpose as the first line of the scrolling body — never in the AppBar, which has no room on a phone. It speaks for the company, so the shell hides it at the client and group scopes. Every content page carries one, an app-local `<page>_subtitle` key, on its first tab only — which pages, and the wording rule, are § Every settings page opens with its intro row.

The subtitle shares its row with the page's actions — § A page's intro and its actions share one row.

## A page's intro and its actions share one row

Under the tab strip a settings page spends at most ONE row before its first card: the intro sentence (`subtitle:`) at the start, the page-level buttons at the end. Never a button alone on a row with the sentence on the next — that was Invoice Design's "Show Preview" bar over "The designs your documents print with…", and Company Details' "Preview a document" under its intro.

- **`SettingsFormShell(actions:)` is the slot**, drawn by `SettingsPageIntro` (`widgets/settings_page_intro.dart`). The sentence takes the width the actions leave and wraps; the actions are centred on its *first* line — on a phone too (a 390 px phone keeps the one row, the sentence wrapping in ~220 px beside Preview). Only when the sentence's column would drop under 140 px (2x text on a 320 px phone) do the actions drop under it, end-aligned — a custom two-child render object, because a `Row` cannot move them and a `Wrap` cannot let the sentence wrap beside them. No overflow at 320 px or 2x text.
- **A shell's page-wide action reaches the tab bodies through `SettingsPageActions`**, an inherited scope each `SettingsFormShell` reads and puts before its own actions (so a page's primary button, Custom Designs' New design, ends the row), then clears beneath itself so a nested shell doesn't repeat them. `CascadeSidePaneLayout` hands Invoice Design's Show Preview / Preview down this way; only while the preview pane is shown in the tablet band (no tab body on screen) does Hide Preview get a bar above the pane. `TabbedSettingsTab.topBarLeading` is gone: Custom Designs passes "New design" as its own `actions:`, and now renders through `SettingsFormShell` like every other tab.
- **The intro is hidden at group / client scope, the actions are not** — a page with actions and no sentence draws them at the end of the same row.
- **An action that belongs to one card goes in that card's header (`FormSection(trailing:)`), not on a row above it**: Templates & Reminders' Preview sits in the Template card (it previews the template picked right there); a gateway's Learn more sits in its Credentials card.
- None of these buttons is a search label, so the reveal (§ A search hit reveals its field by label, not by anchor) is unaffected; the intro keeps its `settings-page-subtitle` key.

- **Which row an action goes on is decided by what it acts on.** One that acts on the whole page goes on the intro row: Templates & Reminders' Preview (it previews the template the page edits), Keyboard Shortcuts' Reset all (both cards), E-Invoicing's user-guide link. One that acts on a single card stays in that card's header (`FormSection(trailing:)`): System Logs' refresh, which reloads that card's log. Templates & Reminders draws Preview on its intro row only while there is no side-by-side preview pane (under 1100 px); at 1100+ the editor column is a `SettingsFormShell` of its own beside the pane, so the intro sits over the editor and the pane starts level with it.

Tests: `widgets/settings_page_intro_test.dart` (first-line alignment, RTL, stacking at 320 px / 2x, the scope), `widgets/cascade_side_pane_layout_test.dart` (390 px phone shares the row; 320 px at 2x stacks).

## Every settings page opens with its intro row

Under the tab strip (or the AppBar) a settings page shows, at most, its intro row and then its first card — nothing else: no hint row, no lone link, no spacer. Templates & Reminders had Preview in the Template card's header and no sentence; E-Invoicing spent a row on its help link; Keyboard Shortcuts drew its hint as a custom icon row with Reset all in the General card's header. All three now go through `SettingsFormShell(subtitle:, actions:)` like every other page — never a per-page row.

- **Every content page has an intro sentence, on its first tab only.** The later tabs open straight on their first card; their tab label says what they hold, and repeating the page's sentence on each tab is noise. Pages with one: Company Details, User Details, Localization, Online Payments, Payment Types, Tax Settings, Product Settings, Task Settings, Tags, Expense Settings, Workflow Settings, Account Management (Plan), Analytics, Backup | Restore, Import | Export, Keyboard Shortcuts, Invoice Design, Custom Fields (Company), Generated Numbers, Client Portal, E-Invoicing, Email Settings, Templates & Reminders.
- **A pure list has none** — its empty state says what it is for, and a populated list explains itself: Tax Rates, Payment Terms, Task Statuses, Groups, Users, API Tokens, Webhooks, Schedules (its starters card leads with a hint), Payment Links, Credit Cards & Banks, Transaction Rules, Payment Gateways, System Logs. QuickBooks opens on its own connect card. Tags is a list with a sentence because its intro row carries the page-wide Type picker (§ The Tags page). Device Settings is outside this pass.
- **The wording: one short sentence, plain language, saying what the page controls** — "How your invoices, quotes and other records are numbered.", "What happens to your invoices and quotes automatically." Not an instruction ("Use this page to…"), not a feature list, no product names but the third-party ones a user has to recognise (Google Analytics, Matomo). A tip that is about one card is that card's `description:` (Keyboard Shortcuts' "single-key shortcuts still type…" is the General card's).
- The sentence speaks for the company, so it is hidden at client and group scope (§ A page subtitle is the first line of the body, at company scope only); the actions are not.

Test: `test/ui/features/settings/settings_intro_row_audit_test.dart` walks the real `/settings/...` routes at 390 px and checks, per page, (a) the sentence is there exactly on the pages above, (b) no button or link sits above the first card except in `SettingsPageIntro` (a `PlanGateBanner` aside), and (c) the first card starts one `InSpacing.lg` under the intro row, or at the shell's own padding when there is none. A new settings page goes in one of its two sets.

## The Tags page: a page-wide control on the intro row, the shared empty state in the card

Settings → Tags read as broken when empty: a lone "Type: Tasks" picker floated above the column — a `SettingsEntityListScaffold(banner:)`, which sits *outside* the `SettingsFormShell` and its 720 px cap, on its own padding — over a wide card holding a start-aligned 32 px icon, "No Tags", a hint and a button. Three rules came out of it.

- **A control that decides what the whole list shows belongs to the page, so it goes on the intro row.** `SettingsEntityListScaffold` takes `subtitle:` and `pageActions:` and hands both to every `SettingsFormShell` it builds (empty and populated), so the picker sits at the end of the intro row beside the page's sentence (`tags_subtitle`), inside the column, level with the card's end edge. It is a fixed 240 px wide: the intro row lays its actions out at their own width, and "Recurring Expenses" fits with the ▾. On a 390 px phone the sentence's column would fall under 140 px beside it, so the picker drops under the sentence, end-aligned (§ A page's intro and its actions share one row). `banner:` stays for what is *not* page content — a plan gate's `PlanGateBanner` spans the pane.
- **The empty state is the app's own vocabulary, centred in the card.** `_CardEmptyState` draws `EmptyStateBody` — the body, not `EmptyState`, whose own `SingleChildScrollView` is handed an unbounded height inside the shell's `ListView` — under a `Center`, with `InSpacing.lg` above and below. The card stays at the top of the column, so it never sits below the fold. This applies to every scaffold screen (Payment Terms, Tax Rates, Task Statuses, Group Settings, Schedules without starters, Users, API Tokens, Webhooks, Bank Accounts, Transaction Rules).
- **New Tag appears once per state**: the empty state's button when there is nothing, the "+ New Tag" row closing the card when there are rows — never both, and never a page action as well.

Tests: `test/ui/features/settings/views/tags_screen_layout_test.dart` (the picker in `SettingsPageIntro`, above the card and inside its end edge; the empty state centred in the card; one New Tag in each state; a 390 px phone without overflow).

## Payment Settings opens with a setup card of two navigation rows

`PaymentSetupCard` (`views/basic/online_payments/payment_setup_card.dart`) is the first card on the General tab: **Payment Gateways** and **Payment Types**, each a `SettingsNavRow` (`widgets/settings_nav_row.dart`) — a 36 px `accentSoft` icon square, the title over a one-line `ink2` status, an optional `LtrText` count, a chevron; a 56 px `minHeight`; an inset `InRadii.r2` `surfaceAlt` hover tile on a local transparent `Material`; one merged button for a screen reader (title, status, count).

- **The gateways row is the page's no-gateway warning.** With no active gateway it is titled Add Payment Gateway, reads `no_gateway_connected`, turns its square amber (`warningSoft` / `warning`) and goes to `kAddGatewayRoute`; so this page carries no `NoGatewayWarning` and no second Add target. Until Drift first answers it shows the title over a blank line of the same height — never the warning.
- **Everything is local**: active gateways from `companyGateways.watchPage` (stream made once per company, outside `build`), names via `resolveDisplayName` in the scope's `resolveGatewayOrder` order; types as the statics catalog minus `parseHiddenPaymentTypes` of the *live draft*, so hiding one shows at once. No catalog → no status.
- **At group / client scope only the gateways row shows**, titled `gateway_display_order` (the same route renders the reorder screen there), with `no_gateways_for_reorder_subtitle` when empty and never the warning.
- **Search keys follow the rendered labels**, state by state: `company_gateways` (some gateways, or not known yet), `add_gateway` (none), `gateway_display_order` (group / client scope) and `payment_types` (company scope) are each key-gated on the General tab, reading `SettingsSearchScope.isCascade` and `activeGatewayCount` (the settings index watches the active-gateway count; the command palette, which holds no Drift watch, leaves it unknown and is offered both gateway labels). `payment_setup_card_test` pumps every state and checks the offered keys against the labels on screen.

Tests: `widgets/settings_nav_row_test.dart`, `views/basic/payment_setup_card_test.dart`.

## Example placeholders only on fields with a format

A settings field gets an example placeholder through `exampleHint` (`e.g. https://example.com`) only when its value has a shape worth showing — today Company Details' Website and Email. Never on a cascade field showing an inherited value, and not on VAT / ID numbers, whose shape depends on the country.

## Anti-pattern: User Details ListView+ListTile shape (full version)

Do not introduce raw `ListView` + `ListTile` layouts (icon-leading row tiles, dividers between rows) for new settings panels. Even simple toggles or single actions belong inside a `FormSection` so the whole settings sidebar reads as one design system. The User Details and Preferences screens use FormSection cards now too — they're the right precedent, not the old pre-conversion shape.

A `ListTile` *itself* is fine when wrapped in a typed control widget (`ThemeTile`, `BiometricToggleTile`, `_LocaleTile` in Preferences) and dropped inside a `FormSection`. The anti-pattern is the unwrapped `ListView`-of-bare-`ListTile`s with no card chrome — that's what the old User Details screen was, and that shape doesn't come back.

This rule applies to **read-only diagnostic screens and action-only screens too**, not just editable forms. Even a single button or a list of key/value rows belongs inside a `FormSection` so the settings sidebar reads as one design system. References: `views/basic/account_management/overview_screen.dart` (single-action `FormSection` with `spacing: 0`) and `views/advanced/system_logs_screen.dart` (multiple `FormSection` cards of read-only rows, with a private `_DiagnosticRow` helper for the label/value layout).

## Device Settings is tabbed, and every tab opens with a card that always renders

Device Settings had grown to about 20 cards in one flat list. It is now six URL-driven tabs, shaped like `AccountManagementShell`: a `SettingsScreenScaffold` with a `TabBar` in `bottom:`, no VM (no tab has a draft), and routes from `tabbedSettingsRoutePair` on `kDeviceSettingsTabSlugs`. The tab is the route, so a restart restores it like any tabbed settings screen's.

| Tab (slug) | Sections, in order | Platform-gated parts |
|---|---|---|
| Appearance (`''`) | Appearance (Theme, Palette, Font size, Density, Custom colors) · Lists & dashboard (Status tabs, Show seconds, Hide Peppol sent status, Hide empty dashboard panels) · Main menu (Layout, Item order & visibility) · its title-less Menu counters card | Peppol row: PEPPOL companies only |
| Security (`security`) | Safeguards (Confirm actions, Biometric) · Trusted certificates | Biometric where available; certificates on native, once one is pinned |
| Phone (`phone`) | Phone numbers · Contacts · Home-screen widgets · Siri · Focus filter · Card readers · Mobile app | Contacts: iOS / Android · Widgets: iOS / Android / macOS · Card readers: store builds · Mobile app: everywhere but a phone |
| Forms (`forms`) | Items (Default tab, Spell check) · Users | Spell check only where a checker exists (not Linux, not web) |
| Data (`data`) | Sync (Force full sync, kept copies) · Downloads folder | Downloads folder: desktop only |
| Time Tracking (`time_tracking`; Time on a phone) | Running timer · Automatic timesheets · Meetings · Idle time · Global shortcuts · Budget alerts · Time check · Reminders | Running timer: iOS / Android · Budget alerts: everywhere, the rest gated |

- **Every tab opens with a card that renders on every platform**: Appearance, Safeguards, Phone numbers, Items, Sync. Time Tracking is the exception: it opens with Running timer on a phone, because the Quick Settings tile's long-press opens the tab for it, and Budget alerts is its card that always renders. No tab is ever empty, so neither a tab nor its `SettingsSearchTab` needs a platform gate. Only the cards and rows that hide themselves are gated, by key, through `_kDeviceSettingsKeyGates`. A new platform-gated card goes *after* an always-shown one. If a tab could ever be all gated cards, the shell has to drop that tab and the catalog has to gate its entry.
- **Each tab has its own colocated `kDeviceSettings<Tab>SearchKeys` constant**, spread into its own `SettingsSearchTab` with a `titleKey`. The consistency test scans each tab against the screen and the card widgets it mounts. A tab's own label is its `titleKey`, so `security` is not repeated as a field key.
- **A section's title never repeats its tab**: Security's first section is Safeguards, Data's is Sync. Every section carries a title and a `description:` (the side column on a wide page), since the redesign; the one title-less card is Menu counters, which continues Main menu.
- **The Running timer card is on Time Tracking, not Phone** (Dec 2026). Phone held four unrelated things (calls, contacts, the timer, widgets), and the tab about keeping time said nothing of the timer. No seventh tab: that would cut the strip again.
- **The strip is a width budget.** Six short labels with `labelPadding` at 10 a side fit a 390 px phone in English. "Time Tracking" as the sixth ran past every phone and was cut to "Time T", so under 600 px the tab says **Time** (`_TabDef.shortLabelKey`); a wider window, search results and the breadcrumbs keep the full name. Longer translations still scroll (`isScrollable`, start-aligned and faded, like the other settings shells — and with no start inset, which would cost 12 of the budget). A seventh tab or a longer label costs that fit, so measure before adding one.
- **Menu counters closes Appearance.** It alone can render 14 rows, so anything after it is a long way down on a phone.
- **One-control cards that act on the same thing are rows of one card.** Default tab and Spell check act on a billing document's items table (the Items card). Status tabs, Show seconds, Hide Peppol sent status and Hide empty dashboard panels change what a list or the dashboard shows (Lists & dashboard). A deliberate split stays separate: the Main menu card and the Menu counters card, and Users, whose `users` heading is a correctness choice (`assigned_users_section.dart`). Default tab is an `InSegmented` (§ The segmented picker), its row titled `default_tab` so search can still reveal it.
- **The page subtitle is on the first tab only** (`SettingsFormShell(subtitle:)`, `deviceSettingsSubtitle`): "Stored on this device. Your theme, palette and custom colors also sync with your account." (`device_settings_subtitle_synced_look`; `_web`: "in this browser"; invoiceninja/app#199 retired the old "never synced" keys). It promises *where* the settings live, never *for how long*: the `PrefScope.account` keys (the main menu, its counters, hide empty panels, …) are forgotten at a sign-out (`docs/device-preferences.md` § Device or account: what a sign-out keeps).
- **Menu counters follow the menu.** Rows come in `SidebarMenuController.entriesFor` order (`resolveMenuEntries`), so a rearranged menu reads the same here. Two columns only when each measured column is `kMenuCounterColumnMinWidth` (360) or more and never on a phone (`menuCountersTwoColumns`), filled top to bottom — the first half down the start column — which is also the focus order. At the shell's caps (a 760 px card beside the title column, 720 stacked) the counter area is under 744 px, so today the card is one column everywhere; the rule is there for a wider card. The header reads "N on" (rows whose mode isn't None, `menu_counters_on`) beside Reset, and its tip says right-click with a pointer and long-press on touch (two keys, each gated in the search catalog to the platform that draws it).

## The setting row

`SettingRow` (`widgets/setting_row.dart`) is a Device Settings row: a 20 px `ink3` icon, a title over an optional subtitle (and `details:` for a parameterised second line), and a control at the end. `SettingRow.toggle` is the switch row that replaced `SwitchListTile`: a plain Material `Switch`, the whole row toggles, one focus stop (the switch), one merged screen-reader node, and a 48 px floor.

- **Its card is a flush `FormSection`** (`flush: true`): no body padding and no gaps, so each row pads itself `InSpacing.lg` at the sides and its hover tint and `SettingRowDivider` (inset to the text column, in `border`) reach the card's edges; the card clips to its corners. `withSettingDividers` interleaves the dividers, so a row that does not apply is left out of the list, never passed as an empty box (it would still cost a divider — the PEPPOL row is decided around the card, not inside it). Content that is not a row (the business-hours pair, the hidden-users count) goes in a `SettingBlock`, padded like a row and starting at the text edge. In an ordinary card a row reads `FormSection.isFlush` and drops its side padding.
- **At least `InSizes.touchTarget` tall on touch** (`Env.isTouchPrimary`), 48 for a switch row.
- **Beside a tall text the icon and the control line up with the title** (from `_kTallText`, 72 px, Material's own figure for a list tile), and sit in the middle of a shorter one. Centred on ten lines of large text a switch floated beside a word of the help. Pinned by `test/ui/features/settings/widgets/setting_row_test.dart`.
- **Below `kSettingRowStackWidth` (520) a picker stacks under the text**, starting at the text edge, and an `InSegmented` there fills the line (`InSegmentedFill` + `FillIfFits`); one too wide even for that scrolls. `stackWhenNarrow: false` (a switch, a button, a chevron, a summary) keeps the control beside the text at every width.
- **Beside or below is measured, not guessed** (`_BesideOrBelow`): the control sits beside the text while the text keeps 140 px, else it drops under it. A fixed `Row` here put a 2x-text Customize button beside a 316 px row and wrapped the title one letter per line.

Tests: `test/ui/features/settings/views/basic/device_settings_screen_test.dart` (every tab at 320 / 390 / 720 / 1000 / 1440, at 2x text, right to left and dark; touch floors; stacking).

## The segmented picker

`InSegmented<T>` (`lib/ui/core/widgets/in_segmented.dart`) is every option picker on Device Settings: Theme, Palette, Font size, Density, Menu layout, Forms' Default tab. It is a restyled `SegmentedButton`, so focus, arrow keys, hover and the selected state a screen reader announces come from the framework.

- **A `surfaceAlt` track (`r2`) with the chosen option raised on a `surface` face (`r1`) in `ink` at weight 600.** The segment itself stays transparent and the face draws the selection, because a `SegmentedButton` segment is clipped square on its inner edges. Never a pill.
- **Equal segments, `kInSegmentWidth` (92) each, on a wide row; sharing the line under an `InSegmentedFill`** (a narrow `SettingRow`). Both go through `FillIfFits`, so a translation too long for the equal width keeps its natural width instead of ellipsising.
- **46 px tall on touch, 38 with a pointer, and the density is how.** A segment is a `TextButton` whose 40 px minimum `SegmentedButton` will not let a `minimumSize` lower (`segmentStyleFor` drops it), so the pointer size comes from `VisualDensity.compact` (−8) and the touch size from `standard` plus the track's 2 × 3 px. The tap target is pinned `shrinkWrap`, or the touch theme's `padded` target would pad the segment past the track (docs/touch-targets.md, traps 2 and 3).
- **A segment may carry a `swatch` (a dot ringed in `borderStrong`), an `icon`, or a `glyph` that replaces its words.** Palette's dots are each preset's own `bg` token of the brightness on screen (Sand / Mist / Paper in light, Espresso / Midnight / Carbon in dark), and its subtitle, "Background tint", is true in both — never "for light mode". Font size is four "A"s of increasing size, one per `kTextScaleOptions` step, each named for a screen reader (`semanticLabel`), with the step in effect as the row's subtitle.

## Settings search catalog

`lib/ui/features/settings/settings_search_catalog.dart` is the single source of truth for both the settings sidebar layout (`kSettingsSections`) and the in-app settings search (`kSettingsSearchCatalog`). Whenever you add, rename, or remove a user-facing field on any screen under `lib/ui/features/settings/views/**`, update the matching tab's entry.

- **The catalog is per tab.** A section maps to a list of `SettingsSearchTab(path, keys, titleKey:)`: `path` is the route below the section (`'address'`, `'integrations/analytics'`; `''` for the section's own page), so a hit opens the tab that holds the field — the old Flutter app did, React does, and this app used to stop at the section's first page. `settings_search_route_test` resolves every tab through the real router: the tab routes are regex-constrained (`:tab(address|logo|…)`), so a renamed slug is a route-error screen that replaces the whole app.
- **A tab carries the gates its shell applies** — `enabledBy` (modules, `any` rule), `clientEditable: false` (company-scope-only tabs), `hostedOnly` (Referral Program). A shell falls back to its first tab for a hidden slug, so an ungated hit opens the wrong page rather than failing. `SettingsSearchScope` applies section and tab gates in one place, for both the settings index and the command palette — they each used to carry a copy of the filter.
- **A field whose card renders only somewhere is gated by key** — `SettingsSearchTab.keyGates` maps the key to the predicate its card reads, handed the `SettingsSearchScope`. Device Settings' table is `_kDeviceSettingsKeyGates` in the catalog (the screen can't name the scope type without an import cycle): `spell_check` → `platformSupportsSpellCheck`, the Contacts sync keys → `contactsSyncSectionShown`, the Mobile App keys → `mobileAppSectionShown` (via `scope.showsMobileApp`), `downloads_folder` → `downloadsFolderSectionShown` (desktop; read-only on macOS, `docs/file-downloads.md`), `hide_peppol_sent_status` → `peppolStatusSectionShown` (via `scope.sendsPeppol`, which needs the company record, so both search callers watch it). Company Details → Documents gates `documents_public_by_default` on `documentsPublicByDefaultSupportedOn` (`scope.supportsDocumentsPublicByDefault`, from `Services.serverVersion`: hosted, or self-hosted from 5.13.32), and Payment Settings gates its setup-card labels (§ Payment Settings opens with a setup card of two navigation rows). Web and Linux used to be offered "Spell check" and land on a page without it. A gate that needs the scope fails open without one. The key stays in the colocated list, so the consistency scan still sees it — and a new key on a gated card needs its own line in the table (`settings_search_catalog_test` checks every key of the three cards). `platformSupportsSpellCheck` reads the binding's dispatcher, so a pure test that calls `searchSettings` needs `TestWidgetsFlutterBinding.ensureInitialized()`.
- Field entries are **localization keys** (not rendered labels) — search lowercases the resolved string per locale, and also matches the English string (`Localization.englishOf`), so a German UI still answers to the word the docs use.
- **Each tab spreads its screen's colocated `kFooSearchKeys` constant**, never an inline copy: `search_catalog_consistency_test` checks every tab against its constant and scans the screen's source for each key. Six lists once existed and were never spread, so nothing checked the inline duplicates.
- **A label is listed once per section.** A key on several tabs (Custom Fields' Label / Field Type / Date, Generated Numbers' Number Pattern) collapses to one row that opens the first tab the scope allows and names only the section — "Date · Custom Fields" used to appear ten times.
- **Sections and tabs are rows of their own**, matched on their title and on `kSettingsSearchKeywords` (English aliases keyed by `section` or `section/tab`, seeded from the server's `app/DataProviders/SettingsSearchMap.php`: "smtp" → Email Settings, "2fa" → Two-Factor). Nineteen sections could not be found by their own name before. A page's title therefore doesn't need to be in its key list.
- **Ranking**: a section whose name starts with the query, then labels that start with it, a word that starts with it, a substring, and last a match that spills into the tab / section title, a keyword or the English label. Ties keep catalog order. A multi-word query needs every word, in any order.
- **An empty query returns nothing**; the search UI shows the section list until something is typed. It used to list every field in the catalog.
- Adding a brand-new settings section means adding both a `SettingsSectionDef` entry and a `kSettingsSearchCatalog` entry (`settings_search_catalog_test` fails on a section with none).

## A search hit reveals its field by label, not by anchor

Opening a field hit scrolls its page to the field and flashes it (1600 ms: a translucent `accent` tint and outline over the field's row, held then faded — translucent because it paints in the foreground, over the field). There is no anchor on any field: `SettingsFormShell` — which every page under `/settings` renders through — walks its own element tree for the first laid-out `RichText` whose text is the field's label. That is why a catalog key must be the label the page renders, and why the consistency scan (a key must appear as `tr(key)` / `apiKey:` / `labelKey:` in the screen's source) is also what keeps the reveal working.

- **The request lives in memory, never in the URL** (`SettingsRevealController`, a `ChangeNotifierProvider` above the router in `main.dart`). `nav_state` and the history stack record the full location, so a `?field=` would replay the flash on every restart and every Back. The search records `(route, label, seq)` and *then* navigates; the page usually mounts because of it and finds the request waiting — the `ActivityRevealController` shape (`docs/comments-and-activity.md` § A one-shot reveal outlives its consumer). A request nobody takes goes stale after 3 s, so a refused or redirected navigation can't fire it on a later visit.
- **The page acts only on a settled target.** It looks once per frame (`ensureVisualUpdate` keeps frames coming) for up to 1.5 s of frame time — tab bodies and their view models arrive late — and only when the router's current path is the request's, `TickerMode` is on (read post-frame), and the label's rect is identical three frames running and wholly on screen (three, because a shell moves its `TabController` post-frame, so the outgoing tab can hold still for one frame before its slide starts). A `TabBarView` keeps the outgoing tab built while the incoming one slides in, and both render through `SettingsFormShell`: the slide is what tells them apart.
- **The flash is the shell's own `CustomPaint`, never a key on the field** — a key arriving on someone else's widget re-inflates it. The painter re-reads the target's transform on every paint, inside the scroll view, so it follows the field through the scroll. The box is the largest ancestor of the label no taller than one row (160 px): a text field's decorator, a switch tile, a card title's line.
- **No match is silent.** A label the page doesn't render (a collapsed disclosure, a key only an edit screen shows, Generated Numbers' `<entity>_number`) lands at the top of the tab, as before; the page consumes the request so it can't fire later. A screen reader hears the field's name either way (`SemanticsService.sendAnnouncement`).
- It is read as `context.read<SettingsRevealController?>()` — provider returns null for a missing nullable type — so a widget test that pumps a settings page bare gets no reveal rather than an error, and none of the ~90 `Services` fakes needed touching. Tests: `settings_form_shell_reveal_test.dart`.

The settings index answers `/` too: `SearchFocusRegistry.claim(node, onActivate:, fallback: true)` lets a claim *open* a field that isn't mounted yet. `SettingsScreen` claims on narrow and the wide pane's self-owned `SettingsListSidebar` on wide, each only while on stage (`TickerMode`, plus `!SettingsTwoPaneScope` for the narrow index, which a resize leaves mounted behind the pane). **Both claim as a fallback**: on a wide window a list beside the pane (Payment Links) claims too, both re-claim when the branch returns, and dependents are notified in no fixed order — a regular claim would let `/` open the settings search over the list the user is looking at. In the field, ↑ / ↓ move the selected row (wrapping), Enter opens it and Esc closes.

### A field drawn only under a parent toggle names that parent in its tab's `revealAs`

The reveal looks for a field's rendered label, so a field the page draws only while a toggle is on — Product Settings' Stock Notifications and Notification Threshold under Track Inventory, Default Quantity under Show Product Quantity — would be found only some of the time, and the rest of the time the hit would land at the top of the page with nothing flashed. `SettingsSearchTab.revealAs` maps such a key to its parent's key (`kProductSettingsRevealAs`, colocated with the screen's search keys); the hit still reads as the field searched for, and `SettingsSearchHit.revealKey` makes the opened page flash the parent, which is there whether or not the child is. Both keys must be in the tab's `keys` (`settings_search_catalog_test`).

Default Quantity followed (Product Settings): with Show Product Quantity off every picked product lands at a quantity of 1 regardless (`lineItemFromProduct`), so it is offered only under that toggle, and a search hit on it flashes the parent (`kProductSettingsRevealAs`). A **cascade** field is never hidden or disabled this way — it says when it applies instead (`applies_when_on`, as E-Invoice Type does under the e-invoicing switch); VeriFactu's lock is the only disable.

Stock Notifications became such a child in November 2026: the server reads `stock_notification` / `inventory_notification_threshold` only while inventory is tracked (`AdjustProductInventory` runs only then), so the screen offers them only under Track Inventory. Turning Track Inventory off hides them and keeps their values.

## A short settings choice may be segments instead

A fixed choice of two to four short options can be one `SegmentedButton` under its label — every option visible, one tap — through `SegmentedChoiceField<T>` (a top-level `company.*` field) or `OverridableSegmentedField<T>` (a cascade setting: override checkbox, 422 message), both in `widgets/segmented_choice_field.dart`. Never a hand-rolled `SegmentedButton`:

- **The labels are translated, so whether they fit is measured, never a px threshold.** `segmentsFit` lays each label out at the segment text style and the device's text scale; when the sum doesn't fit the field's width the same field renders the radio group CLAUDE.md § Two-choice fields → radio, not dropdown asks for. English "Exclusive / Inclusive" is segments on a phone; the four tax-rate counts are radios there.
- **A value never picked selects no segment** (Email Alignment has no default, and forcing one would write it on the next unrelated save). Tapping the selected segment does nothing; a choice can't be un-made.
- **A null `onChanged` disables both forms** — VeriFactu's locked Generate Number.
- **Segments may be a short form when the label above names the thing** — the tax-rate counts read "Off · 1 · 2 · 3" — and `fullLabelOf` keeps the long name ("Three Tax Rates") as each segment's tooltip and as the radio title where even the short form doesn't fit. The long labels ×3 were twelve radio rows on a phone.
- **Under 520 px the segments that fit stretch to the field's width** (`expandedInsets: EdgeInsets.zero`), as the inputs around them do. `SegmentedSettingRow` (still the Contacts scope row) and `SettingRow` do the same by measurement (`FillIfFits`, `lib/ui/core/widgets/fill_if_fits.dart`): segments that fit share the line, and a row whose natural width still doesn't fit keeps it and scrolls.
- The label is drawn above at both densities (`LabeledField` puts it inside the box under Compact, and a segmented control has no box), so a search hit can still find it.

In use: the three tax-rate counts and Inclusive Taxes (Tax Settings), Auto Bill On and Use Available Payments / Credits (Online Payments — the middle choice reads `show_option`, never the bare noun `option`), Enter Taxes (Expense Settings), Generate Number (Generated Numbers), Email Alignment (Email Settings). Deliberately not: recurring auto-bill (four options, two of them long), lock invoices, counter padding, tags type, task rounding, and Device Settings, whose pickers are `InSegmented` rows (§ The segmented picker).

## Backup | Restore is one page, and Import data says it replaces

Backup and Restore were two URL-driven tabs, each a single short card. They are now one page (`BackupRestoreShell` → `BackupSection`, `RestoreSection`); `/settings/backup_restore/restore` still resolves — a restored route or an old link can carry it — and scrolls to the Restore card. The search catalog has one tab, `kBackupRestoreSearchKeys`.

The Restore card offers exactly the server's two options (`app/Jobs/Company/CompanyImport.php`): Import settings overwrites the company's settings and logo, and Import data runs `purgeCompanyData` — every client, invoice, payment, product, project, task, vendor, expense and more is force-deleted — before it loads the backup's. There is no merge, so nothing offers or implies one: the toggle's help (`import_data_replaces_help`) and the confirmation (`restore_replaces_data_confirm`) both say the records are deleted first.

## Custom field placement — single home

All custom-field **definitions** live under `Settings > Custom Fields` (`lib/ui/features/settings/views/advanced/custom_fields/`) — the only surface where the per-entity (`user1`–`user4`, `client1`–`client4`, etc.) definitions are configured. Deviation from React (which also exposes a Custom Fields tab on Settings > User Details): the Flutter app drops that tab to keep every definition in one place. Per-user custom *values* (the four `user1…user4` inputs the React Details tab surfaces) also live alongside the generic custom-field rendering used elsewhere — not via a duplicate path on the profile screen.

## A new group lands on its record screen, Overview first

A group has a record screen (`GroupSettingsDetailScreen`, `lib/ui/features/group_settings/`) at `/settings/group_settings/:id`, on the record layout (`docs/detail-screen-layout.md`): its name, the Configure Settings tile, a standing card of its clients (a server total, blank until known) and the number of settings it overrides, above Overview / Clients / Documents. The name — the only field on the group itself — is edited at `…/:id/edit`, whose save pops back onto the record.

- **Saving a new group goes to that screen, not back to the list** (`SettingsEntityEditScaffold.onCreated`). Before this the create went back to the list and the user had to find the group again to configure it — and the `:id` route was the edit form, whose Overview tab was a `ListView` inside the tabs' shrink-wrapped `Column`, an unbounded viewport that rendered blank.
- **The route takes the id the save leaves behind.** Online the create has usually drained by the time `save()` returns, so `repo.resolveId(saved.id)` gives the server id; offline it gives the `tmp_` id and the record's row watch (`BaseEntityRepository.watch`) follows `id_remap` when the create syncs — the Clients tab is keyed on the record's id so it rebuilds with the server id.
- **Overview is the landing tab** — index 0, and settings-hosted screens have no `MasterDetailNavScope` tab memory to outrank it.
- Test: `test/ui/features/group_settings/group_settings_screens_test.dart` (online and offline).

## A group's Overview lists exactly the settings its checkboxes tick

The Overview (`GroupSettingsOverview`) lists every setting the group sets instead of inheriting, grouped under the settings page it lives on (`kSettingsSections` order, then Other), each with that page's Configure button.

- **Which keys:** `overriddenSettingKeys` reads `group.settings` through `CompanySettingsApi.fromJsonLenient(...).toJson()` and keeps the non-null entries — the same path `GroupSettingsDraftViewModel.isOverridden` takes, so a key the typed model does not know (no page can tick it) is not listed, and an explicit `false` or blank is.
- **Labels:** `kSettingOverrideSpecs` maps each wire key to the label its page draws and its section; the email templates, reminder rules and number patterns are composed (`First Reminder · Subject`, `Recurring Invoice · Number Pattern`). `group_setting_overrides_test` fails when a page binds an `apiKey` the map lacks, and when any model key would fall back to a worded key — a raw key never renders.
- **Values** (`settingOverrideValueText`) are formatted as the page shows them: currency `USD — US Dollar`, language / country / timezone by name, a date format as its worked example, payment types through `paymentTypeLabel`, designs and gateways by name, payment terms by the term's name or `30 Days`, coded choices through their translation, markup as one line of text. A credential is masked; custom CSS / JS and structured blobs read `Custom`; a lookup that cannot be answered reads `Unknown`, never the id.
- **None overridden** says so plainly (`group_overrides_none`) with the Configure Settings button.
- **A section whose page edits only the company gets a disabled Configure** with the reason as its tooltip (`company_settings_only`): a company-only page opened from a group would write company-wide values under the group's banner. `groupScopeEditable` keeps Configure for every `clientEditable` section plus E-Invoicing, which the sidebar hides at scope but whose page is a `CascadeSettingsScaffold` that saves to the group. The host refuses too (§ Company-only skeleton), as a backstop. Company Details used to be the case this guarded; it is cascade-aware at scope now (§ Mixing both kinds of fields on one screen), so every section a group key maps to has a Configure today. Test: `group_settings_screens_test` "offers Configure for Company Details, which saves to the group".

## Configure Settings on a group is the client's Settings action at group scope

`configureGroupSettings` sets `SettingsLevel.group` with the group's id and name and goes to Localization (or the section a Configure button names) — exactly what `ClientAction.settings` does for a client, so the settings list narrows, the scope banner reads "Group Settings: name", and every field carries its override checkbox. It is the record's quick-action tile and the Overview's buttons. An unsynced group cannot enter the scope (`requireSynced`; the tile and buttons are disabled and the not-synced banner says why): the pages at group scope ask the server about the group by id (the live PDF preview, the gateway order). Saving there writes `group.settings` through the outbox, and the Overview, watching the row, shows the change on return.

## A setting a free hosted plan strips is checked against the server's copy

**A company save that changes `hidden_payment_types`, a payment type's name in `translations`, or `documents_public_by_default` sends the outbox at once and reads the stored company back before it says "Saved"; a copy that no longer holds the change fails the save with "Upgrade to a paid plan…" (`upgrade_to_paid_plan`) and keeps the user's draft, dirty, over the server's copy** (`PlanGatedSettingsCheck`, mixed into `PaymentTypesSettingsViewModel` and `CompanyDetailsViewModel`; `SettingsDraftHost.submitNeedsPaidPlan`, read by `runSettingsSave` and the Payment Types dialog).

- **Why.** `UpdateCompanyRequest::filterSaveableSettings` keeps only `CompanySettings::$free_plan_casts` for a free hosted account and answers 200; `CompanySettingsSaver` then rebuilds the blob from `CompanySettings::defaults()`, and `CompanyRepository.applyUpdateResponse` writes that echo over the optimistic copy — so the hide, the rename or the switch flipped back a frame after "Saved". None of the three keys is in `$free_plan_casts` on any tagged server (v5.13.53 included); invoiceninja#13462 adds them on `v5-develop`, after which the same check finds the change kept. `CompanySettingsSaver` itself drops nothing it does not declare — a self-hosted server keeps all three.
- **Only when the change is in the draft.** `planGatedFingerprint` of the draft is compared with the baseline's; a save that leaves them alone sends nothing early. The check waits for the company to have no change left in the outbox (`CompanyRepository.hasUnacceptedEdit`, two drains at most, 15 s each — `kPlanGatedSendTimeout`). Offline, slow, or held back by another row, the save stays queued and reads "Saved", as every save does: the check fails only on proof.
- Pinned in `test/ui/features/settings/view_models/plan_gated_settings_check_test.dart`.

## A design picker offers what the server uses for its setting

**A design picker offers what the server uses for its setting (`designPickerOptions`, `lib/domain/design_picker_options.dart`): a statement template's entity is `client`, and delivery notes, receipts and refunds take templates only.** The pickers on Invoice Design → General once filtered every picker the same way (built-ins always, custom designs by `forEntity`), which hid every statement template: the statement picker filtered on `'statement'`, an entity no design carries. The server's `valid_entities` has no `statement`; `DesignFilters::entities` maps `?entities=statement` to `client`, which is how React finds them. The server rules, read from `~/Code/invoiceninja`:

| Setting | Server | Offered |
|---|---|---|
| invoice / quote / credit / PO design | `PdfConfiguration` loads any design by id | built-ins + custom designs whose `entities` name the document or nothing |
| `statement_design_id` | `Client\Statement`: a template goes through `templateStatement`, anything else through `getDesign()` (all 11 built-ins carry the `#statement-*-table` sections), joining its HTML sections and never reading `blocks` | built-ins + every HTML custom design + templates for `client`; **not a visual design**, which prints a blank statement |
| `delivery_note_design_id` | `GenerateDeliveryNote` uses it only when `is_template`; otherwise the invoice's own design in delivery-note mode | templates for `invoice` only |
| `payment_receipt_design_id` / `payment_refund_design_id` | `PaymentEmailEngine` attaches a PDF only for a template | templates for `payment` only |

**The static built-in catalog (`kBuiltInDesigns`) is left out once the server's own built-ins are there, never merged with them by id.** Nine of its eleven ids used to be made up, so nothing collided and every picker listed Bold, Modern and the rest twice; the second copy saved an id no server can decode (`decodePrimaryKey` returns a `JsonResponse`, which a document save then runs through `intval`). The ids are the real ones now, but a server with its own hash salt has others. A company that saved a bad one (`kUnreadableBuiltInDesignIds`) sees it named, with "Choose it again".

The blank row says what the server does without a design ("None (delivery notes use the invoice design)", "None (no receipt attached)") — at the company only: below it, blank removes the override and the company's design applies, so the row is "—". **The saved value stays in the list whenever the device can name it** (a built-in or an active design), so the form shows what is stored: a built-in or plain design saved on a template-only setting (the old app allowed it) is flagged `ignored` and the field says "Not used: …" under it, rather than blanking — a blank field over a stored value would survive any save of the page. A template whose `entities` name nothing is offered in every picker — the server's checks test only `is_template`. A template naming the document is a valid invoice / quote / credit / PO design: `PdfBuilder` runs `parseTwigElements` on every design (PLAN 3d). Not yet covered: an archived design saved as the value (`watchAll` is active-only, and the login bundle carries no archived rows) still shows blank, while the server keeps using it (`Design::withTrashed()`). Pinned by `test/domain/design_picker_options_test.dart` and `test/ui/features/settings/widgets/overridable_design_picker_test.dart`.

## A reminder setting change reschedules the invoices already sent

**A company, group or client save that changes a reminder setting (`kReminderSettingKeys`: `send_reminders`, `enable_reminder1/2/3`, `enable_reminder_endless`, `num_days_reminder1/2/3`, `schedule_reminder1/2/3`, `endless_reminder_frequency_id`) queues one `update_reminders` outbox row behind its own `update` row, and that row sends `POST /invoices/update_reminders`.**

- **Why.** The server works out an invoice's reminder dates (`next_send_date`, `UpdateReminder`) when the invoice is sent, and a settings save does not redo them, so reminders turned on later never reached invoices already sent. Only that endpoint dispatches `UpdateReminders`, which reschedules every sent and partial invoice of the company from the settings as they are then (it reads no body; admin only). The server-side fix is asked for in BACKEND.md § Found writing the user guide (item 4); keep this until it ships. Admin-portal called it after Templates & Reminders saved; React does not call it at all.
- **Why an outbox row, not a direct call.** Settings saves go through the outbox (`CompanyRepository.enqueueUpdate`, `GroupSettingRepository.save`, `ClientRepository.save`), so a direct call could reschedule before the save reached the server — or, offline, not at all. The row is queued in the save's transaction on the same record, so the per-record barrier (`hasEarlierActiveRowForEntity`) holds it until the save has landed, and it survives a restart offline. Precedent: `setDefaultDesign` at client and group scope.
- **The seam is the repository save, not a screen.** It reads the stored settings before writing (the company's full blob, a client's or group's sparse overrides) and compares the reminder keys as text (`reminderSettingsChanged`), so Templates & Reminders, the client edit form's Send Reminders, the assistant's settings tool and any later path all count, and a save that changes none queues nothing.
- **One per save, behind the newest.** A save that finds an `update_reminders` row still pending for its record replaces it with a new one behind itself, changed reminders or not: left in place it would reschedule before the later save landed. So saves queued offline send one.
- **Best effort after the save.** `sendReminderReschedule` retries only what is worth retrying (offline, 5xx, 429); a refusal — a 403 for a user who is not an admin, a server without the route — is logged and dropped, since the save itself has landed. The kind is `DeliverySafety.idempotent`: a replay works the same dates out again.
- **Not covered:** a save that dies (a 422) is not ordered ahead of the row, so it reschedules from the server's unchanged settings; the corrected re-save then compares against the failed values already in the local store and queues none. Moving a client to another group changes its inherited reminders without queuing one either.
- Pinned by `test/app/reminder_reschedule_wiring_test.dart` (the real `Services` graph: the request order at each level, none for an unrelated change, one after two offline saves, a 403 dropped).
