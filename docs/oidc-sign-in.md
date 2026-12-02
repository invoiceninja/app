# OIDC sign-in (pending work)

Companion to CLAUDE.md § Deep links. This is a plan for work that is **not built yet**. It covers what the server already offers, the one server change that blocks every Flutter target, and the app work that follows. The server ask is also written up in `BACKEND.md` (the "OIDC sign-in" section), and the parity row is `FEATURES.md` "Generic OIDC sign-in".

**Status (2026-12-02):** blocked on the server. Nothing is built on either side, and there is no open server PR for the return leg.

## What the server already has

Self-hosted only, configured by env (`config/services.php` → `oidc`):
`OIDC_ISSUER` (or the older `OIDC_WELL_KNOWN`), `OIDC_CLIENT_ID`,
`OIDC_CLIENT_SECRET`, `OIDC_SCOPES`, `OIDC_PROVIDER_LABEL`, `OIDC_AUTO`.
The server PRs were #12073 (the provider), #13289, #13342 and #13398 (issuer,
auto login, label, docs) and #13389 (translation strings).

- `GET /api/v1/oidc/config` returns `{oidc_enabled, oidc_provider_label, oidc_auto}`. It is unauthenticated, so the login screen can ask before anyone signs in.
- `GET /auth/oidc` (a web route) starts the provider round trip through Socialite, and the provider redirects back to `<APP_URL>/auth/oidc`.
- `LoginController::handleOidcProviderCallback` matches the identity on `oauth_user_id`, or links an existing user by email when that user has no other OAuth provider. **It never provisions an account**: an unknown identity gets a 400 ("Ask an administrator to invite you first").
- It then stores the user's CompanyToken under a 64-char one-time code (60 s TTL) and redirects to `ninja.react_url/oauth-callback?code=…`.
- `POST /api/v1/oidc/exchange {code}` returns `{token}` once (`Cache::pull`, `throttle:30,1`). It is unauthenticated.

## Why no Flutter client can finish it

The redirect at the end of the callback always goes to `ninja.react_url`. Nothing in `/auth/oidc` carries a platform, so the code reaches only the React SPA. That rules out the native apps, and Flutter web too, because the Flutter web build isn't served from `react_url`.

## The server change

Copy calendar connect (`CalendarConnectionService::buildAuthorizationUrl` / `platformForState`, `CalendarConnectionController` lines ~170–191), plus one addition calendar connect didn't need:

1. **Platform.** `GET /auth/oidc?platform=flutter_native|flutter_web` binds the platform to the round trip. Calendar connect keys a cache entry on its own `state`; here Socialite's session state works, since it is the same browser. The callback then redirects:
   - `flutter_native` → `config('ninja.oidc.native_redirect')`, default `invoiceninja://oidc/complete`, with `?code=…`.
   - `flutter_web` → `rtrim(flutter_web_url ?: app_url, '/#') . '/#/oidc/complete?code=…'`.
   - anything else → React, as today.

   The `error` branch and every 400 in the callback should take the same redirect with `?error=<reason>`, so the app can show the reason instead of a JSON page left in the browser.
2. **PKCE-style binding, required for `flutter_native`.** The exchange code works as a bearer credential, and another app could register the `invoiceninja://` scheme and receive it. So:
   - the app sends `code_challenge` (S256) on `/auth/oidc`;
   - the server stores it next to the exchange code;
   - `/oidc/exchange` requires the matching `code_verifier` whenever a challenge was stored.

   React keeps working unchanged, since it never sends a challenge. Flutter web may send one too, which costs nothing.

Before writing the PR, read React's `develop` `/oauth-callback` page. Per the rule to send what React sends, the app should match React's exchange call (headers, body) rather than invent a shape.

## The app work (once the server ships)

1. **Discovery.** On the self-hosted login form, after the URL is entered, call `GET /api/v1/oidc/config`. When `oidc_enabled` is true, show "Sign in with <oidc_provider_label>" next to the other sign-in buttons. Never show it on hosted. A server that 404s the route (one older than the feature) simply hides the button. `oidc_auto` stays unused at first: auto-opening a browser at launch from a native app is hostile, so treat it like React's login page and decide later.
2. **Start.** Generate a `code_verifier` and keep it in memory for the attempt only. Then:
   - **native:** open `<base>/auth/oidc?platform=flutter_native&code_challenge=…&code_challenge_method=S256` in the system browser. Never an in-app web view: identity providers block embedded user agents (RFC 8252), and the system browser keeps the provider's own session and passkeys.
   - **web:** navigate the page to the same URL with `platform=flutter_web`. The verifier has to survive that full-page navigation, so keep it in `sessionStorage`.
3. **Return.** Add `parseOidcCompleteLink` next to `parseCalendarCompleteLink` in `lib/app/entity_links.dart`, on its own `oidc` host so it stays out of the record-link namespace (`docs/deep-links.md` § The route lives in the URI path, behind a constant host). Android needs a host-pinned VIEW filter for `invoiceninja://oidc` beside `calendar_connection`, and the link arrives through the trampoline like every other one (`docs/deep-links.md` § Android delivers a link to a trampoline, never to MainActivity). Cold-start double delivery must be harmless: the code is single-use, so drop a second delivery of the same code. On web, read it from the page URL once at boot and strip it, like `?company=`.
4. **Exchange and sign in.** `POST /oidc/exchange {code, code_verifier}`, then sign in with the returned token. **Don't reuse `loginWithToken` as-is**: it is documented as demo-only and skips the `onSigningIn` hook (a restored session is not a first run). Add an `oidcLogin` in `AuthRepository` that runs the same `refreshWithToken` → `_wipeIfIdentityChanged` → `_persistAndActivate` tail and *does* fire `onSigningIn`, the way `oauthLogin` does. This is an interactive sign-in, so the first-run Welcome must see it (CLAUDE.md § Strict rules).
5. **Errors.** Show an `?error=` return, an expired or used code, and "no account linked" on the login screen with the server's message. Each one is a toast plus the form, never a dead end.
6. **Password-protected actions.** An OIDC user has `oauth_provider_id = 'oidc'` and no password. `PasswordProtection` exempts them only when the company leaves `oauth_password_required` off, and it has no OIDC branch for `X-API-OAUTH-PASSWORD`. So with the setting on, an OIDC-only user can never delete or purge. `PasswordCache` should say that plainly instead of asking for a password the user doesn't have. File it in `BACKEND.md` next to the Google re-auth item.
7. **Bookkeeping.** Flip the `FEATURES.md` row. Add release notes, and a `docs/setup.md` note for self-hosters (the redirect URI the provider must allow stays `<APP_URL>/auth/oidc`, unchanged).

## Platform coverage and open questions

- **iOS, macOS, Android, Windows** receive `invoiceninja://` today (the calendar return proves it).
- **Linux receives no OS-delivered link** (`docs/deep-links.md` § The four pieces, deliberately split: the command palette is the only way in). Options:
  - a loopback redirect (`http://127.0.0.1:<port>`, RFC 8252 §7.3), which needs a third `platform` value and a port the server would redirect to;
  - "paste the link", which would be poor UX;
  - leave Linux out of the first release.

  Leaving it out is the recommended first step.
- **Flatpak**: whether the sandbox lets the portal open the system browser and come back. This is part of the Linux decision.
- **Hosted**: OIDC is env-configured per server, so hosted has none. Nothing to do.
- **2FA**: the callback issues a token without the app's 2FA step, the same as React. That is the server's policy, not the app's.

## Tests to write with it

- `parseOidcCompleteLink`: valid code, `error=` return, wrong host, a second delivery of the same code.
- `oidcLogin` fires `onSigningIn` and wipes on a different identity, mirroring the `oauthLogin` tests.
- PKCE: the verifier is S256 of the challenge, and is never persisted on native.
- Login screen: the button is hidden on hosted, on a 404 from `oidc/config`, and when `oidc_enabled` is false.
