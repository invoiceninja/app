# First-run welcome — the setup wizard, the dashboard checklist and the Welcome

Companion to CLAUDE.md § Strict rules. That section carries the rule; this doc carries who gets which first impression, how a first run is told apart from a restored session or an update, why the wizard writes once and in that order, how the checklist reads its ticks, and how the Welcome keeps the other automatic prompts away.

| Who | What they get |
|---|---|
| A brand-new sign-up (an admin of an unnamed company) | `/setup`: **Your business** → **Add your logo**, beside a live invoice preview, then the dashboard led by the **Start getting paid** checklist, with the **Welcome** over it on **Get started**. |
| An existing account, new to this app | The **Welcome** on **Get started**: how this app works (search, offline, other devices, make it yours; on a phone the third row is the home-screen widgets, which nothing on screen gives away). |
| An existing account from the previous Flutter app | The same Welcome on **What's changed**: "All your data is already here", three highlights, "Can't find something?". |

| Piece | File |
|---|---|
| Who is who — pure | `lib/domain/welcome.dart` (`decideWelcome`, `SignInFacts`, `welcomeUserKey`) |
| The Welcome's rows and the store filter | `lib/domain/welcome_content.dart` |
| The record, a device preference | `lib/app/welcome_controller.dart` (`DevicePrefKeys.welcome`) |
| The sign-in hook | `AuthRepository.onSigningIn`, wired by `main.dart` |
| The wizard | `lib/ui/features/auth/views/setup_wizard_screen.dart`, `view_models/setup_wizard_view_model.dart`, `widgets/setup_wizard/` |
| The checklist | `lib/domain/setup_checklist.dart`, `lib/ui/features/dashboard/view_models/setup_checklist_view_model.dart`, `widgets/setup_checklist_card.dart` |
| The Welcome and its opener | `lib/ui/features/welcome/welcome_dialog.dart`, `welcome_host.dart` (built by `SyncEventListener`) |
| Motion and haptics | docs/motion-and-haptics.md |

## The Welcome is decided once per user per device, at an interactive sign-in, from the login response

**At a sign-in, never at a restore.** `AuthRepository.onSigningIn` fires from `login`, `loginWithPasskey`, `oauthLogin` and `signup` — after `_wipeIfIdentityChanged`, before `_persistAndActivate`, so the shell mounts on a decision already made — and never from `restore`, `refresh` or `loginWithToken`. A session that came back by itself is not a first run.

**Wired by `main.dart`, never by `Services.build`.** The CI smoke test builds the real `Services` and signs in through the form; a hook assigned in `Services.build` would pop the Welcome over it. Only `main()` arms it, as only `main()` calls `WhatsNewController.noteLaunch`.

**The decision, in order** (`decideWelcome`, table-tested in `test/domain/welcome_test.dart`):

1. An email sign-up (`/signup`) is a **new account**: `/setup`, then the Welcome on the dashboard. Until 5.1.41 it got no Welcome, the wizard being its welcome, and on a device that had just updated the first thing over a new account's dashboard was What's New. (Hillel, 2026-12-08: the Welcome instead.) An OAuth sign-up is **not** taken as one even with `create`: the server logs an existing Google or Microsoft user in before it reads the flag (`LoginController::handleGoogleOauth`), so "Sign up with Google" by someone who already has an account would have been filed as new and never greeted. A truly new OAuth account lands on `/setup` with its one unnamed company, and finishing the wizard re-labels it (below).
2. A `company_user.settings` carrying `flutter_welcome` (the Welcome's own server flag) or `flutter_dashboard` (this app's dashboard namespace) — recorded as seen, silently. `flutter_dashboard` is written only once the user customises the dashboard, so it proves they ran this app somewhere, not that every user of it carries it: an uncustomised user signing in on a second device is greeted once there, and `flutter_welcome` settles every device after. Both keys are also looked for in `company_user.react_settings`, where builds before November 2026 wrote them; nothing is written there any more (`docs/user-settings-storage.md`).
3. A `company_user.settings` holding `dashboard_fields_per_row_mobile` / `_desktop` is the **previous app**. Only admin-portal writes those. It also writes `report_settings`, `number_years_active` and `include_deleted_clients` — but so does React's user-create screen, for every user it makes, so they prove nothing. Most previous-app users leave no trace at all, which is why the guess only picks which of the Welcome's two tabs is selected, and both tabs sit at the top with equal weight.
4. Everything else is an **existing account**.

**No `created_at`.** An invited user's is their invite date, and a self-hosted admin who set up on the web looks new by it. An OAuth account created from either screen lands on `/setup` with an unnamed company, and finishing the wizard re-classifies it (`noteSetupCompleted`: a pending existing-account entry for a user with one company becomes a new account).

**Keyed by server and user** (`welcomeUserKey`): a hashed id is unique only within one server.

## An install that predates the Welcome is baselined, never greeted

`main.dart` calls `noteLaunch(existingInstall:, storedUserKey:)` on every launch, with What's New's `existingInstall` and the user named by the **stored identity** (`kAuthUserIdKey` + `kAuthBaseUrlKey`, `AuthRepository.storedWelcomeUserKey`). A 401, an idle re-lock and a timed-out restore all keep that identity, so the person this device last served is recorded as seen even when no session came back.

**Known gap.** A deliberate sign-out deletes the stored identity. A long-time user who signed out *before* updating to this build, then signs in again, is greeted once — unless a server flag (step 2 above) already covers them. Accepted: one Welcome to someone who knew the app is cheap, and the alternative — greeting nobody whose device predates the record — would silence every previous-app user who installs this app fresh.

## The record

`DevicePrefKeys.welcome` (`welcome_json`), `PrefScope.device`: a sign-out must not greet the same person again. Per user because the JSON is keyed by user.

```json
{"shownAt": 1731150000000,
 "users": {"https://invoicing.co#VolejRejNm": {"status": "pending", "kind": "from_old_app", "at": 1731150000000, "attempts": 1, "companies": 2}},
 "checklists": {"Xrtq1oa8Aq": {"armedAt": 1731150000000, "hidden": false, "doneShown": ["business", "logo"]}}}
```

- At most 25 users; the oldest go.
- A Welcome still pending after 30 days is no longer a first run.
- Three launches that stood down stop the automatic open — in total, not per version, because a pending Welcome holds the other prompts back. A stand-down lasts the whole process (`stoodDownThisLaunch`): the shell, and the host in it, is rebuilt after an unlock or a re-sign-in, and a new host must neither pop the Welcome up mid-session nor spend another attempt.
- Opening it from About or the palette reads it, even once it has stopped opening on its own (`currentPending`, not `autoOpens`).
- Malformed JSON reads as no record; nothing is written before `DevicePrefsStore.loadSucceeded`, or on a demo build or session.

## The wizard writes once, in a fixed order, after its finish moment

**Saving the name opens the gate.** `CompanyRepository.updateCompany` writes Drift first; the companies table notifies `auth.session`, the router's `refreshListenable`; and the `/setup` redirect leaves the moment `isCompanySetupRequired` is false. A wizard that saved its first step would be thrown out before its second. So `SetupWizardViewModel` holds a draft and writes it in one `commit()`:

1. `WelcomeController.noteSetupCompleted` — arms the company's checklist, and files a pending Welcome that was really a new account's as one. First, because the company save below unmounts the screen.
2. The user's name (`enqueueUpdate`, `requiresPassword: true`) when the wizard asked for it.
3. **One** company PUT: name, currency, invoice language.
4. The logo upload — **after** the PUT, which carries the company's current `settings.company_logo`; an upload sent first would be cleared by it. `setup_wizard_flow_test` pins the order.

`commit()` captures every repository at construction and never notifies after its first write. A kill mid-wizard loses at most a minute of typing; the name is never half-saved.

**The finish moment comes first.** About 450 ms — the button turns into a check, the progress fills, a success haptic, the content fades — then the commit, because nothing can animate on a screen the router is already tearing down.

**The wizard is where the name is collected** — whenever `needsUserName` holds (hosted, either name missing). `PUT /users/{id}` is password-protected: a fresh email sign-up primes `PasswordCache` (`SignupViewModel`) and an OAuth user is exempt. When neither holds — a login that landed on `/setup`, or a primed password that lapsed (five minutes, or the app went to the background: an Android file picker is a full-screen activity, and `PasswordCacheLifecycleObserver` clears the cache on `paused`) — Finish checks `nameNeedsPassword` and shows the password sheet while the wizard is still up. Declining skips the name, never the company.

**No name dialog on a new account's first dashboard.** The shell's missing-name prompt skips the launch that finished `/setup` (`setupCompletedThisLaunch`), as it skips one the Welcome has. A run of the real app showed why: a wizard that left the name out handed the user straight to a "User Details" dialog over the checklist.

**The name lands in the session at once** (`AuthRepository.noteQueuedUserName`). The shell's missing-name prompt reads the session, and the PUT is at least a round trip away when the router reaches the dashboard — without the local patch a new user was asked for the name they had typed a second earlier. The PUT's response, or the next `/refresh`, replaces it.

**A placeholder name is refused** (`isPlaceholderCompanyName`: blank, "Untitled Company", "Untitled"): the gate reads it as "not named yet", so a save would leave `/setup` shut with the wizard frozen on its finish. As a backstop, a wizard still up two seconds after its commit hands its controls back.

**Keyed on the active company.** Switching to another unnamed company from the ⋮ menu keeps the same `/setup` page; the screen rebuilds its view model for the new company rather than naming the old one.

**Only admins are gated.** `isCompanySetupRequired` requires `isAdmin || isOwner`: an invited user on an unnamed company could only fail a save the server refuses them, and used to be trapped there.

**Other choices**

- Two steps, one required field. No time zone (a locale carries none — it is in Localization settings), no subdomain, no address, no theme: each costs a decision before the first invoice.
- Currency and invoice language are one summary row with **Change** — confirmable at a glance. A new company already carries both: the server seeds them (`CompanySettings::defaults`, then `CreateCompany::applyCountryDefaults` from the sign-up's IP country), so the row shows the server's guess; the device-locale guess in `setup_defaults.dart` is only the fallback for a company that has none. "Invoice language" because it is the language invoices are sent in, not the app's.
- **The device's language wins over a different company language, and opens the row** (`deviceLanguageIdForNewCompany`). `CountryDefaults` seeds a language for Spain alone, so every other new company is English (`ninja.i18n.language_id`) — a Dutch user saw a Dutch login screen, signed up, and landed in English with the language folded away (`~/.claude/plans/ux-complexity-decision.md`). When the platform's first locale is a language the app ships (`kSupportedLocales`, never an opt-in-only one), the server has it, and it is a different *language* from the company's (English (UK) is not different from English), the wizard preselects it and expands the currency / language row, so the change is seen before Finish. It only preselects: nothing is written until the one commit, as above. `/setup` is reached only by an unnamed company, so a company that is already set up never has its language changed; one with no language at all keeps the old fallback, folded.
- Esc goes back a step only off step 1; on step 1 it belongs to the currency and language pickers.
- The preview is white paper in both themes, laid out left-to-right like the printed page (`// rtl: physical`); its total goes through `Formatter.money(currencyId:)`, so the format confirms the region.
- On any touch device — a phone, a landscape phone, an iPad — the logo step offers Photos and Files as two buttons (gated on `Env.isTouchPrimary`, never on width): a logo usually lives in Photos, which the iOS file picker cannot reach. On a narrow window the preview leads the step, its logo slot (44 px target) opening Photos.
- The step-2 primary is an outlined **Skip for Now** until a logo lands, then a filled **Finish Setup**: the heaviest button never says skip.
- Payments are a checklist row, not a step: Stripe and PayPal connect leave for the browser and would strand a user mid-wizard.
- `/setup` fades in (`CustomTransitionPage`) rather than sliding as a push with no back. The sign-up toast and the old "Welcome, :name!" toast are gone: sign-up into the wizard is one flow.
- `ValueKey('setup_company_name')` stays on step 1 and `ValueKey('setup_submit')` on the primary: the blocking CI smoke test finds them.

## The checklist reads its ticks from Drift, and a queued logo counts

The first child of both dashboard bodies, above the needs-attention band — and **always one child**, a zero-size box when off, for the same index-matching reason as `DashboardAttentionSlot`. It shows for an admin on a company whose `/setup` finished on this device, until hidden or done.

| Row | Done when |
|---|---|
| Set up your business | always — the wizard did it, so the bar starts with progress |
| Add your clients | an active client |
| Add your logo | the company has a logo, **or an `upload_logo` row is in the outbox** ("Uploading…"; `OutboxDao.watchLogoUploads` reads id and state only, never the base64 payload); a dead one shows **Retry**, which re-arms it as the Outbox screen does |
| Set terms and reminders | the company has default payment terms (`settings.payment_terms` not blank, Net 0 included) **or** an invoice reminder on (`enable_reminder1`–`3`, `enable_reminder_endless`), read from the company row's settings (`termsOrRemindersSet`) |
| Send your first invoice | an active invoice past draft (all invoices − drafts, through `watchBadgeCount`) |
| Get paid online | an active company gateway |

- In the order the work is done: clients, the logo, payment terms and reminders, the first invoice, being paid for it. Until 2026-12 it was ordered for the first **sent** invoice, with clients last because the invoice editor creates one inline.
- **Terms and reminders are a step because new users miss them most**, and they shape the first invoice (its due date, its reminders). Both start off on a new company (`CompanySettings::defaults()`: `payment_terms` `''`, every reminder false), so either one set is the user's own choice, and one made on the web counts too. Its button opens Payment Settings › Defaults and reveals Invoice Payment Terms (`SettingsRevealController`, as a settings search hit does), since that page holds much more; **Reminders** beside it opens Templates & Reminders, whose summary leads the page. A server whose `DEFAULT_PAYMENT_TERMS` is set (`config/ninja.php`) starts the step done.
- **A stepper, not a list** (a Claude Design redesign, 1b): the six steps side by side, each under its own segment of the bar, then one panel with the step in hand and its button. Tapping a step that isn't done shows it there; a done one is inert. A list of five rows with a button took half the first screen. The design's "about 6 min left" was left out: nothing measures it.
- Create buttons go through the dashboard's `_create`, never a bare `go` that could reuse a seeded form. The button sits beside the words where there is room and under them where there isn't (a phone, a long locale, a large text size). Each step is one screen-reader node carrying its title, its state and `checked`.
- A tick finished on another screen animates when the dashboard is next seen, once (`doneShown`).
- **Hide** collapses it, with Undo; Getting started (About, the palette) brings an incomplete one back.
- All six done: the record is marked complete at once (one success haptic, never again) and the card stays for that visit with **Done**; the next visit shows nothing.
- **The figures and the chart under it show, as zeros.** Until 2026-12-08 they stepped back while a new company had no invoices, and Hillel, on a test account, took the dashboard for broken.

## The Welcome opens on arrival or not at all, and holds the other prompts back

**On arrival.** `WelcomeHost` sits outermost in `SyncEventListener.build`, so never over `/login`, `/lock` or `/setup`. It opens 400 ms after the shell's first frame if `QuietMomentCheck` passes; if the user is already busy it retries for about four seconds, then stands down for the launch (an attempt). A welcome that turns up forty seconds into work is a pop-up. A launch that arrived by a link (`DeepLinkRouter.arrivedThisLaunch`) stands down at once and spends nothing: the user came for something specific.

**Below 600 px it is a bottom sheet**, a dialog above. A swipe down is a deliberate close; ✕, Esc and **Got it** are too — all mark it seen and set the server flag. A `null` result that wasn't a swipe is a teardown (a 401, the idle timeout: go_router replaces the shell page, which completes the Welcome's route without popping it, so `onPopInvokedWithResult` never fires) and leaves it pending. On a phone the footer is the reopen hint above a full-width **Got it**; wider, the hint at the start and Got it (a `PrimaryDialogAction`, autofocused on every device so a tablet's keyboard reaches Esc and Enter) at the end.

## The two lists are tabs at the top, and the one button closes

**The basics | What's changed** sit under the subtitle as an underlined tab pair (`_WelcomeListTabs`), the detected list selected. They used to be one list with a grey footer link to the other — "Used the previous app? See what's changed" — beside a blue **Let's go**. On the first TestFlight sign-in the owner read the link, tapped the button to see what had changed, and was simply let into the app: the link read as a caption, and "Let's go" as the way in to whatever had just been offered. Because the detection is a guess, the other list needs the same weight as the chosen one. Underlined tabs, not a segmented control: the density choice below is a segmented control, and that is a setting, where this is a place to look. A tab is not a close — it neither marks the Welcome read nor ends it.

**The button is Got it** (`welcome_got_it`; the `welcome_lets_go` ValueKey stays for the tests). **The footer says how to come back** — "To see this again, open About, then Getting Started", with both names from the app's own labels — because closing it, or tapping any row, ends it for good, and the way back is not one anyone would guess.

**On an app, "All your data is already here" is one line** (`welcome_data_body_short`: nothing to move, keep the previous app while you settle in). On a phone the two-line note, the density choice and the rows filled the sheet, and opening "Can't find something?" scrolled the note away. The web keeps `welcome_data_body`: there is no installed app to keep.

**Three rows a list**, best-in-class welcomes show three things and one button. What's changed leads with "All your data is already here" (the previous-app user's real question), showing sync progress while a pass runs. "Find anything fast" shows the command palette's **live** binding as caps — never ⌘K, which is Switch company — and nothing when unbound.

**The hold order.** While the Welcome may open, What's New stands down for the launch without spending an attempt (it would follow straight after); the Welcome's `markSeen` marks What's New read. The promo and the review prompt are held while it may open and for `kAutomaticPromptGap` (seven days) after it opens. The missing-name prompt skips a launch the Welcome has.

**Content** is `const` lists in `welcome_content.dart`, translated through `_app_pending.json` (unlike the English release notes), filtered by the release notes' `ReleaseNoteSurface` — no other store named on an Apple build, widgets only where there are widgets — plus `hideOnTouch` for the keyboard row (a phone browser is touch but not `nativePhone`), and gated by `welcomeActionReachable` (module, permission, admin). A row that opens a screen is a link to a screen reader; one that opens a dialog or the palette is a button. A sentence that names a screen takes its name from the app's own label (`titleTemplateKey` + `titleArgs`: "use :summary and :period" filled from the report gallery's keys). Nothing goes into `kReleaseNotes`. `welcome_content_test` resolves every route through the real router and checks every template placeholder has an argument.

**Its buttons have their own keys** (`setup_finish`, `setup_back`, `setup_change`, `welcome_got_it`, `checklist_retry`): several shared Transifex keys render wrong on these first screens (es `lets_go` reads "Sign in", ja `finish_setup` "setup has completed"), and an overlay cannot replace a real — if wrong — bundle translation.

## The density choice

The Welcome offers the Normal / Compact density (docs/list-density.md) as a control, **Fit more on screen** (`_DensityChoice` in `welcome_dialog.dart`). It came from a forum thread: a law firm moving from the previous app found 5.1 too loose on a desktop, and the setting that answers it was buried in Device Settings.

| Welcome | Pointer (desktop, web with a mouse) | Touch (phone, tablet) |
|---|---|---|
| What's changed | yes | yes |
| Get started | yes | no |

- **Who** is `welcomeOffersDensity` (`welcome_content.dart`), pure and table-tested. Every pointer user, not only the detected ones: previous-app detection is a guess (step 3 above), so most of those users land on Get started, and density is a desktop complaint. Touch gets it only on What's changed: the touch layout is the tuned default and the sheet is already tall, but someone known to come from the previous app had its denser rows on their phone too, and the preference is per device.
- **It takes a row's place** (`welcomeRowLimit`): the lists show two highlights when it shows, so the Welcome still shows three things and one button. What's changed orders Reports and the invoice designer before Works offline, so offline (true of the whole app, and on The basics too) is the row that gives way. On What's changed it sits under the data callout (the previous-app user's second question); on Get started it closes the list.
- **A tap applies it, nothing else does.** The same segments and controller as Device Settings → Density. The screen behind the Welcome is the preview: `ListDensityScope` sits above the router's Navigator, so the dashboard reflows around the dialog. A tap neither closes the Welcome nor counts as reading it, and the arm guard covers it like every other control. Nothing is pre-applied: a silent layout change on a guess is a worse first impression than one tap.
- **The controller is read by the opener** (`showWelcomeDialog`) and handed to `WelcomeCard`: the Welcome's route is on the root navigator, which can sit above where `Services` is provided. With none (a harness), the choice is left out and the lists keep three rows.
- **Layout.** In the dialog the control sits at the row's end, wrapping under the text below 460 px of row or above 1.3x text. In the sheet it is under the text, full width, at 44 px.
- Existing 5.1 users, who will not see the Welcome again, hear about it through the release notes instead.

## Motion and haptics

The wizard, the checklist and the Welcome are the first surfaces built on `InMotion` and `InHaptics`; the rule, the tokens and their motion table are in docs/motion-and-haptics.md.

## On a phone

A mobile review of the real widgets (iOS / Android metrics, notch and home-indicator insets, keyboard up, 2x text, landscape, dark, RTL) set these; each is invisible on a desktop.

- **The wizard splits only when the window is wide *and* tall** (≥ 720 × 560). A landscape phone is wide enough but, with the keyboard up, would leave the form one field's height; it gets the single column with the pinned footer, capped to the form's width.
- **Photos is one full-width button, Files a link under it** below about 400 logical px (text scale included); side by side they wrapped on a 360 px phone and broke words at 2x. The preview's logo slot shows an add-photo glyph where it is the way to add one.
- **The currency / language card is one target**, and opening it drops the keyboard and scrolls the pickers into view.
- **Display headings clamp at 1.5x text** (the wizard's step title, the Welcome's title), as iOS large titles scale less than body text; past 1.3x the Welcome gives its icon's width back to the title.
- **The success haptic fires after the commit**, a light one on the tap: never success, then an error.
- **The Welcome is a sheet on any phone** — decided on `shortestSide`, not width, so a landscape phone is not handed a dialog a row and a half tall. On touch a tap on the scrim closes it, counted as read like a swipe. "Can't find something?" scrolls itself into view once both size animations have run.
- **The checklist is short on a phone**: six titles don't fit across (titles show from about 112 px a step, 672 px for six), so a step is its segment and its number (or its tick), still a 44 px target, and the panel names the one in hand. Its words lead where its button does.

