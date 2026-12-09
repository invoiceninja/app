# Cloudflare Turnstile on signup

Companion to CLAUDE.md § Strict rules. How an email signup proves a person is making it, what the server checks, and why Linux signs up in the browser.

## An email signup carries a Turnstile token, sent under both names, and a device with no web view signs up in the browser

Spam accounts were being created through `POST /api/v1/signup` (December 2026). The server checks a Cloudflare Turnstile token when one is sent (`AccountController::store` reads `cf-turnstile-response`); React sends its token as `cf-turnstile`, which the server does not read. Requiring a token is the server's change (Dave's); the app only has to send one.

- **The site key is React's** (`VITE_CLOUDFLARE_SITE_ID`, `0x4AAAAAAAO8cuP69uruzdUz`, `kTurnstileSiteKey`). It is public: every page showing the check carries it. Cloudflare's widget settings must list `admin.invoicing.co` as an allowed hostname, or the check fails with error 110200.
- **Where it runs.** On the web the check renders in the page itself (`turnstile_check_web.dart`, an `HtmlElementView`). On iOS, Android, macOS and Windows a web view loads `https://admin.invoicing.co/turnstile` (the Worker serves `turnstile.html` there, and redirects the `.html` address to it) (`web/turnstile.html`, deployed with the hosted web app only: the self-hosted tarball leaves it out, since a self-hosted server offers no signup and its gate refuses an `.html` under `public/`): the check only runs on a host its key allows, and a page loaded from a string has none on WebView2. The page reports over WebView2's `chrome.webview.postMessage` or `webview_flutter`'s `Turnstile` channel: `ready`, `interactive`, `token:<t>`, `expired`, `error:<code>`.
- **Out of sight unless it asks.** `appearance: interaction-only`: most people never see it. The web view is laid out at one pixel while it checks (a web view of no size may run nothing) and grows to Cloudflare's box when the page says `interactive`.
- **Both names.** The body sends the token as `cf-turnstile-response` (what the server checks) and `cf-turnstile` (what React sends), so either server change works.
- **The server is the gate, so the app fails open.** `SignupViewModel.submit` waits up to 15 s for a token (`TurnstileController.waitForToken`; no limit while Cloudflare is asking the person something). A check that fails or times out sends the signup without one, and the server decides: a wrong hostname or a Cloudflare outage must never stop signups from the app, and a bot does not use the app anyway.
- **One token, one try.** A fresh one is asked for after every attempt.
- **Linux has no web view the app ships** (docs/windows-web-view.md), so its signup screen keeps the Google / Microsoft sign-up buttons and replaces the email form with a button to the web app's signup (`kBrowserSignupUrl`), which shows the check; the new account then signs in.
- **Social signups are not covered.** Google, Microsoft and Apple create accounts through `/oauth_login`, which checks no token; the provider's own sign-in is the bar there.
