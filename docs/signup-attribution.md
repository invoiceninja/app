# Signup attribution

Companion to CLAUDE.md § Strict rules. It answers: what does the app tell the server about where a new account came from, and what happens to it there? It covers the install channel, the referral code and campaign tags a sign-up carries, the campaign tags on links the app hands out, the privacy-manifest consequence, and the Cancel Account reasons, the other end of the same funnel. CLAUDE.md is at its size cap, so this doc is indexed from `docs/README.md` rather than from a bullet there (the `docs/project-analytics.md` precedent).

It came from the Jan 1 tracking plan (Nov 30, 2026). That plan's server events read the account's `platform`, `utm_*`, `referral_code` and, once stored, `signup_channel`. Those events are Registration completed, and First payment with `payment_source` `stripe` | `app_store` | `google_play`.

## What a sign-up sends

| Field | Where | Email signup (`/api/v1/signup`) | OAuth create (`/api/v1/oauth_login`) |
|---|---|---|---|
| `platform` (`Env.clientPlatform`) | body | always | with `create=true`, and on every Apple call |
| `rc` (referral code) | query | always, empty when none | with `create=true` or Apple, when one is set |
| `utm_source`, `utm_medium`, `utm_campaign`, `utm_content`, `utm_term` | query | web only, each when present | web only, with `create=true` or Apple |
| `signup_channel` | body | hosted only | hosted only, with `create=true` or Apple |

- **Apple is the odd one out.** `LoginController::loginOrCreateFromSocialite` creates an account for any Apple user it doesn't know, with no `create` check. Google and Microsoft create only with `create=true`. So every Apple `oauth_login` carries the sign-up fields, and plain Google and Microsoft sign-ins carry none.
- **The query matches React.** `Register.tsx` (React `origin/develop`) appends the page's `utm_*` and `rc` to the signup URL, and the server reads the query: `AccountController::store` passes `$request->all()` to `CreateAccount`.
- **The server accepts all of it today on `/signup`.** `platform` and `utm_*` are in `Account::$fillable`, `rc` becomes `referral_code`, and a key that isn't fillable (`signup_channel` until Ben adds the column) is silently dropped. `oauth_login` has no FormRequest, so no extra field can 422.
- **`token_name` is left as `<platform>_client`.** It's the name users see on their API tokens, so it never carries attribution.

## The page's campaign tags are read once at boot, before anything else

`signupUtmFrom` (`lib/domain/signup_attribution.dart`) reads `Uri.base` at the top of `main.dart`'s `_bootstrap`, ahead of `Services.build` and of `AppDeepLinks` handing `Uri.base` to `openWebInitialLocation`.

- **It reads only the query before the `#`.** The URL strategy is hash, so a link looks like `admin.invoicing.co/?utm_source=x#/signup`. A `utm_` inside the fragment is a route's query and is ignored.
- **It keeps only the five keys,** trimmed, capped at 100 characters, and present and non-empty. The server's columns are `varchar(255)` with no length rule.
- **Native builds have no page,** so the map is `{}` there.
- **The map lives in memory for the session and is never persisted.** It goes into `SignupAttribution` with the serving page's `rc` (`ServingServer.referralCode`), then through `Services.build(signupAttribution:)` into `AuthService`.
- **The invoicing.co landing page passes the tags on.** `forward()` (`tools/web_deploy/landing/landing.html`) appends every `utm_*` the visitor arrived with to its admin.invoicing.co link, ahead of the `#`. React's link also gets them inside the hash when it opens `#/register`, because React's hash router reads only the hash's query (see `docs/web-deploy.md`).
- **gclid and fbclid are not handled.** Neither React nor the server does today; click IDs for ad-platform conversions would be a server change plus both web apps.

## The install channel is a body field, never a header

`signup_channel` says which store the copy came from; `platform` already says which operating system.

- **It must not be a header.** The server's CORS preflight allow-list (`app/Http/Middleware/Cors.php`) names every header the web app may send, and a new `X-CLIENT-CHANNEL` would fail the preflight on every web sign-in and signup. That is the same reason the web skips `Idempotency-Key`.
- **The values are frozen once a build ships,** because the server stores what arrives: `web`, `app_store`, `testflight`, `mac_app_store`, `google_play`, `android_foss`, `microsoft_store`, `snap`, `flatpak`, `appimage`, `unknown`.
- **Detection is `installChannelFor` / `resolveInstallChannel`** (`lib/app/install_channel.dart`).
  - **Debug and profile builds are `unknown`.** On an iPhone even `flutter run` installs a sandbox receipt.
  - **iOS** reads `package_info_plus`'s `installerStore`: `com.apple.testflight` means TestFlight (App Review's installs too), the simulator means `unknown`, and anything else means the App Store, because iOS ships nowhere else and `com.apple` is only the plugin's "not a sandbox" fallback.
  - **macOS** is always the Mac App Store build (`store_build.dart`, `docs/setup.md`). The plugin returns null there, so Mac TestFlight testers report `mac_app_store`.
  - **Android follows the build, never the installer.** A store build is `google_play`, and the F-Droid build is `android_foss`; the GitHub Release APKs are the same F-Droid-built binary. The installer is unreliable (Aurora, backups, Smart Switch), and reading it is not something an F-Droid app should do.
  - **Windows** ships only through the Microsoft Store (`microsoft-store.yml`).
  - **Linux** uses `detectLinuxPackage` for Flatpak and Snap, and `runsFromAppImage` reads the `APPIMAGE` variable the type-2 runtime sets. A source build is `unknown`.
- **It is never resolved on the launch path.** The lookup is memoized, bounded at 500 ms and caught. `AuthService` awaits it only inside a hosted sign-up, after any sign-in window has opened: a browser blocks a popup that isn't opened from the tap. A failed lookup sends no channel and never fails a sign-up.

## The server's OAuth create drops attribution

Each `LoginController` `$new_account` array keeps only the name, email, password and the oauth ids: Apple at :531, Microsoft at :666, Google at :789 on `origin/v5-develop` 7891e636. `CreateAccount` then fills the account from that array alone.

- **So every OAuth signup loses `utm_*`, `rc`, the `platform` column and `token_name`.** The `AccountPlatform` metric still sees `platform`, because `CreateAccount.php:143` reads the global `request()`.
- **The app sends the fields anyway,** so they are stored the moment the server passes the request through. That fix is the server ask to Dave, logged in `BACKEND.md`.
- **Until then, a native OAuth signup has a null platform, and a null platform must never count as web** when the server decides which accounts reach the ad platforms. The web platforms are `react`, `www` and `web`, compared case-insensitively, because legacy Flutter web sends `Web`.

## Campaign tags on the app's own links are native only and fixed

`withCampaign` (`lib/domain/campaign_links.dart`) adds `utm_source=app&utm_medium=<qr|button|desktop_promo>` to invoiceninja.com download pages. The tags are applied where a link is handed out, never to the shared constants:
- the phone promo's QR, Open and Copy;
- the desktop promo's Share and Copy.

- **Never on the web.** A tag on a link from admin.invoicing.co to invoiceninja.com would start a new analytics session and take the credit from the ad that brought the visitor, and "app" would be the wrong label anyway. The web banner is therefore untagged.
- **Only invoiceninja.com.** Flathub takes no campaign parameter. Review, manage-subscription and referral links are not acquisition links (`rc` already marks a referral).
- **The tags are short** so the promo's QR code stays at version 4 (78 bytes at error correction L, 176 px); `campaign_links_test` pins it.
- **The landing page's direct store links carry each store's own parameter** (`tools/web_deploy/landing/apps.json`):
  - Play: a URL-encoded `referrer=utm_source%3Dinvoicing.co%26utm_medium%3Dlanding%26utm_campaign%3Dapps`;
  - the Microsoft Store: `cid=invoicing-landing`;
  - the App Store, once it links `apps.apple.com/app/id6778378660` directly: `pt=<provider token>&ct=invoicing-landing&mt=8` for iPhone, and `mt=12&platform=mac` for the Mac link; take both from the link App Store Connect generates.

  Its links to the invoiceninja.com `/apps/` pages stay untagged, for the analytics reason above. Each format is to be confirmed in its console.

## The privacy manifests declare the channel as other usage data

A sign-up now sends an attribution value linked to the account. Both `ios/Runner/PrivacyInfo.xcprivacy` and `macos/Runner/PrivacyInfo.xcprivacy` therefore declare `NSPrivacyCollectedDataTypeOtherUsageData`: linked, not tracking, purpose Analytics.

- **The App Store label already says so: no console change.** The App Store Connect answers already declare Usage Data → Other Usage Data, linked, Analytics (for Google Sign-In; `store-compliance-answers.md`), so the new manifest entry matches the label rather than adding to it. On Play the Play build sends the constant `google_play`, which is not device-derived data; mirroring it as App activity → Other actions, Analytics is optional.
- **One server decision would change a label:** sending in-app purchase first payments to GA4 adds an Analytics purpose to Purchases → Purchase History on both the App Store and Play labels (today App Functionality only), and if that GA4 property is linked to Google Ads or Signals it becomes tracking. Update both labels before that event ships.
- **None of this is tracking** under Apple's definition while it stays first-party.
- **It becomes tracking if the server sends an app-created account's identifiers** (a hashed email, a user id, a gclid) to an ad platform. That would mean ATT, `NSPrivacyTracking` and the "Data Used to Track You" label. So the Jan 1 plan sends identifier-bearing ad events only for accounts whose platform is a web value, and in-app purchase first payments go to GA4 only.

## Cancel Account

Cancel Account asks why, from a fixed list (`kCancellationReasons`, `lib/domain/cancellation_reasons.dart`). Three reasons open a text box under them: Missing features, Switching to another invoicing tool, and Other.

- **It is asked only when the delete takes the whole account on a hosted server.** The server deletes the account, force-deleting its users, when the company is the **account's** last (`CompanyController::destroy`, `$company->account->companies->count() == 1`). Only then does hosted dispatch `NinjaDeletedAccount` with `$request->except([apple fields])`.
  - That job (admin-module) emails Invoice Ninja's own admin "Reason: …" when the message is longer than 2 characters, and only when a ninja client record exists for the account.
  - A company deleted from an account that keeps others has its text thrown away.
  - `DestroyCompanyRequest` has no rules, so no 422 comes back.
- **The account count is per account, not per user.** `AuthRepository.deletesAccount` counts the companies in the session that share the active company's account id. `session.companies` alone lists every company the user belongs to, across accounts, so the owner of a one-company account who was also a member of someone else's company used to be told "Delete Company" and then lost the account. A company whose account is unknown counts as another account, so the remaining mistake is over-warning, never the reverse.
- **It is optional.** Delete stays enabled with no reason picked (Apple 5.1.1(v)). "Other" and "(Optional)" are app-local keys (`cancellation_reason_other`, `cancellation_reasons_optional`), not Transifex's `other` / `optional`, which are blank or wrong in a dozen locales.
- **What is sent:**
  - `cancellation_message` is the reason's **English** label (`Localization.englishOf`), then `: <detail>` when one was typed. The reader is Invoice Ninja staff, so every email reads the same.
  - `cancellation_reason` is the slug, left out with no reason. The job keeps it, though nothing stores it yet.
  - React's delete sends `{}` (`DangerZone.tsx`), so today the reasons come only from this app.
- **When the account goes, the app signs out,** even with companies from other accounts still in the session: the server deleted this user along with the account, so their token for those companies is dead. It decides before the delete (`accountGoes`) and revokes the Google grant as for a last company.
- **It is not a `RadioGroup`.** Below 600 px the dialog is a `showModalBottomSheet`, where `RadioGroup` crashes mid-frame (`overridable_radio_field.dart`). Each reason is an `InkWell` row under `Semantics(inMutuallyExclusiveGroup:, checked:)`, and `danger_zone_screen_test` runs the list in the phone sheet.
- **Picking the same reason again takes it back,** since it is optional.
- **The reasons are a list, not chips.** The design offered both; in German or French most of the nine fill a phone's width, so chips became a ragged list anyway.
- **The confirm field takes no focus on opening while a reason is asked for:** on a phone its keyboard covered the question.
- **"Export your data first" closes the dialog before it asks for the export,** and the toast says to wait for the email. The export is a queued job that loads the company when it runs, so one still queued when the company is deleted fails with nothing but a line in the server's log.
- **Focus stays on the reason just picked,** never jumping into its box: that would raise the keyboard over the sheet and pull a screen reader off the choice. Each box keeps its own controller, so typed text survives picking another reason and coming back.
