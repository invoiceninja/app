# Upstream-bug workarounds

The single registry of workarounds this app carries for **open upstream bugs/limitations** — in Flutter, Dart, third-party pub packages, or platform SDKs — that we expect to **remove once the upstream ships a fix**.

Keep it current (see CLAUDE.md § Strict rules): whenever you add, change, or remove such a workaround, update the matching entry here.

## How to use this file

Each entry tags every code change as:

- **MUST-REVERT** — the actual workaround; undo it when the upstream is fixed.
- **KEEP** — an independent improvement made along the way that is correct regardless; leave it.

Each entry gives a **minimal revert** (undo just the workaround) and, where relevant, a **full revert** (exact prior state). When the changes are committed, record the **commit SHA(s)** so `git revert <sha>` is a one-shot undo — ideally commit each workaround on its own so the revert is clean.

When an upstream fix ships: follow the revert, verify, then **delete the entry**.

> Not here: permanent adaptations we will *not* revert (see "Considered but not tracked" below), and **server-side** changes we're waiting on our backend partner for — those live in [`BACKEND.md`](../BACKEND.md).

### Entry template

```
## <short title>
- Issue / waiting on: <link(s) + status>   • Found: <date / "pre-existing"> • Flutter: <version>
- Symptom: <what breaks, and how it surfaces>
- Root cause: <one line>
- Commit ref: <sha(s), or "not yet committed">
- Change(s):
  - `<file>` — **MUST-REVERT** | **KEEP**: <what changed>
- Revert: <minimal steps> (+ full-revert / ordering notes if relevant)
- Recheck trigger: <when/how to test whether upstream is fixed>
```

---

## 1. Flutter 3.44: dev-dependency plugin still emitted into GeneratedPluginRegistrant

- Issue / waiting on: [flutter/flutter#186800](https://github.com/flutter/flutter/issues/186800) (open, P1), [#169336](https://github.com/flutter/flutter/issues/169336), [#175621](https://github.com/flutter/flutter/issues/175621) (closed as a duplicate). Fix PR [#194204](https://github.com/flutter/flutter/pull/194204) still open. • Found: 2026-06-11 • Flutter: 3.44.1, still present in 3.47.7
- Symptom: release build fails at `:app:compileReleaseJavaWithJavac` — `package dev.flutter.plugins.integration_test does not exist`. `flutter clean` does **not** help. Affects Android **and** iOS/macOS release builds.
- Root cause: dev-dependency plugins are dropped from the release native classpath but still emitted into `GeneratedPluginRegistrant.java`.
- Commit ref: _not yet committed — fill in the SHA(s) when committed._
- Changes:
  - `pubspec.yaml` — **MUST-REVERT**: `integration_test` moved `dev_dependencies` → `dependencies` (+ explanatory comment).
  - `android/app/build.gradle.kts` — **KEEP**: release signing falls back to debug when `key.properties` is absent; removed the dead double-assigned `signingConfig`. (Independent hardening; enables the CI release gate.)
  - `.github/workflows/ci.yaml` — **KEEP**: `build-android` gate now `flutter build apk --release` (was `--debug`).
- Revert (minimal, recommended): move `integration_test` back to `dev_dependencies`, delete its comment, run `flutter pub get` (regenerates `pubspec.lock` + `.flutter-plugins-dependencies`), confirm `flutter build appbundle` succeeds.
  - Full revert ("undo everything"): `git revert` the workaround commit(s), or also restore the original `build.gradle.kts` signing block and the `ci.yaml` `--debug` line — note that reintroduces the prior crash-when-`key.properties`-absent and the weaker debug-only gate, so **KEEP** is recommended over a full revert.
  - **Revert ordering (important):** don't revert until dev + CI are on a Flutter version that fixed the issue. The CI `apk --release` gate fails if the bug is still present — that's the built-in safety check.
- Recheck trigger: when the issues close — temporarily move `integration_test` back to `dev_dependencies` and run `flutter build appbundle`.

## 2. isolate_manager: transitive `dart:html` blocks `flutter build web --wasm`

- Issue / waiting on: `re_editor` (`^0.10.0`; 0.10.0 still asks for `isolate_manager: ^4.1.5+1`, rechecked 2026-10-23) to resolve a wasm-clean `isolate_manager` (≥6, on `package:web`), or `isolate_contactor` to drop `dart:html`. No single tracking bug — watch `re_editor`'s pub releases / its `isolate_manager` constraint. Context: `dart:html` is unavailable under dart2wasm ([flutter#148825](https://github.com/flutter/flutter/issues/148825), [#160318](https://github.com/flutter/flutter/issues/160318)). • Found: pre-existing
- Symptom: `flutter build web --wasm` fails (`dart:html` not available) via `re_editor` → `isolate_manager` 4.x → `isolate_contactor`.
- Root cause: `re_editor`'s transitive `isolate_manager` 4.x pulls `isolate_contactor`, which uses `dart:html`.
- Change:
  - `pubspec.yaml` `dependency_overrides:` — **MUST-REVERT**: `isolate_manager: ^6.3.2`.
- Revert: remove the override line; `flutter pub get`; confirm `flutter build web --wasm` still compiles.
- Recheck trigger: when a `re_editor` release pulls `isolate_manager` ≥6 transitively — drop the override and build `--wasm`.

## 3. super_editor: published package lags Flutter 3.44 IME

- Issue / waiting on: a pub.dev `super_editor` release that supports the Flutter 3.44 IME surface (`TextInputConnection.updateStyle`). The published package ([superlistapp](https://github.com/superlistapp/super_editor)) ships dev-only releases that lag 3.44; active dev is the [Flutter-Bounty-Hunters fork](https://github.com/Flutter-Bounty-Hunters/super_editor). Watch: [pub.dev/packages/super_editor/versions](https://pub.dev/packages/super_editor/versions). • Found: pre-existing • **Rechecked 2026-10-23:** pub now has `0.3.0-dev.52` (2026-06-11), which does implement `updateStyle`, so the original reason is gone. The pin stays for what came after it: FBH `stable` moved to `8705fe9…` (27 commits past the old `2408aa52…` pin), carrying the mobile caret-ticker, BlinkController, floating-cursor and pre-layout auto-scroll fixes, none of which dev.52 has.
- Symptom: the pub `super_editor` won't compile under Flutter 3.44 — its `TextInputConnectionDecorator` misses the `TextInputConnection.updateStyle` override.
- Root cause: the canonical (superlistapp) package stalled pre-3.44; the 3.44 IME surface only exists on the FBH fork.
- Change:
  - `pubspec.yaml` `dependency_overrides:` — **MUST-REVERT**: `super_editor` git pin (FBH `stable` @ `8705fe9da3633e20ef7b32b934f3d933fa3bab94`). Powers the rich-text editor (`super_editor` + `super_editor_markdown`; see CLAUDE.md § Rich text editing). `super_editor: any` in `dependencies` pairs with this pin.
- Revert: remove the git override; set `super_editor:` in `dependencies` to the released pub version (currently `any`); `flutter pub get`; build + sanity-check the markdown editor (e.g. an email/invoice template override field).
- Recheck trigger: when a pub.dev `super_editor` release includes the `stable` fixes above — drop the override, run the markdown and template-variable tests (§9), and build.

## 4. Flutter desktop integration tests: one file per `flutter test` invocation

- Issue / waiting on: [flutter/flutter#135673](https://github.com/flutter/flutter/issues/135673), closed 2026-08-27 by [#189192](https://github.com/flutter/flutter/pull/189192). That fix was not in 3.47.7 (its `desktop_device.dart` has no `SingleLaunchLogReader`) and **is in 3.50.0** (checked 2026-11-15, the pin since then), so the workaround is ready to try reverting; it stays until a local bare-glob run proves it, since integration tests run locally only on request. • Found: pre-existing • Flutter: 3.50.0
- Symptom: `flutter test integration_test/ -d macos` (bare glob) runs only the FIRST file; later files die with "Error waiting for a debug connection" — the tool reuses a debug-connection stream that breaks on the second app launch.
- Root cause: the desktop integration runner can't relaunch the app across multiple files in one invocation.
- Change:
  - `tools/run_integration_local.sh` — **MUST-REVERT**: runs one file per invocation (the upstream-recommended workaround) with a per-file timeout.
- Revert: replace the per-file loop with the bare-glob `flutter test integration_test/ -d <device>`.
- Recheck trigger: now (Flutter 3.50.0 carries the fix) — the next time the macOS suite is run on request, try the bare glob.

## 5. Dart analyzer lags the 3.11 parser on null-aware elements

- Issue / waiting on: analyzer/SDK version lag (no issue number cited in-tree). • Found: pre-existing • **Ready to revert (rechecked on Flutter 3.47.7):** the syntax is accepted. `lib/` already uses one (`?sum` in `needs_attention_band.dart`), and both `flutter analyze` and `build_runner` (analyzer 10.2.0) pass over it. Dropping the ignore leaves 58 info-level `use_null_aware_elements` hits, a mechanical `dart fix --apply --code=use_null_aware_elements`. It's left for its own change.
- Symptom: `?'key': value` (null-aware map/collection elements) is parser-supported in Dart 3.11 but the bundled analyzer rejects it, so the `use_null_aware_elements` lint can't be satisfied.
- Root cause: the bundled analyzer trails the language parser for this syntax.
- Change:
  - `analysis_options.yaml` — **MUST-REVERT**: `use_null_aware_elements: ignore` (with the "re-enable when the analyzer catches up" comment).
- Revert: remove that `ignore` line after a Dart/analyzer bump; run `flutter analyze`.
- Recheck trigger: after each SDK bump — drop the ignore and analyze.

## 6. local_auth_windows / cppwinrt plugins: `<experimental/coroutine>` hard-errors on MSVC 14.51

- Issue / waiting on: [flutter/flutter#186452](https://github.com/flutter/flutter/issues/186452) (VS 18.6 / MSVC 14.51 breakage), [microsoft/cppwinrt#1520](https://github.com/microsoft/cppwinrt/issues/1520) (root cause), and a `local_auth_windows` release that migrates off the deprecated experimental coroutine header. #186452 was closed as not planned and cppwinrt#1520 is closed, but `local_auth_windows` 2.0.2 still builds with `/await` (its `windows/CMakeLists.txt` lines 65-66, rechecked 2026-10-23 with `local_auth` 3.0.2). • Found: 2026-07-09 • Flutter: 3.44.1, still needed on 3.47.7
- Symptom: `flutter build windows` (the CI `build-windows` gate + the `deploy-msstore` job) fails compiling `local_auth_windows_plugin.vcxproj` with `error C2338: static assertion failed: 'error STL1011: The /await compiler option, <experimental/coroutine>, ... are deprecated ...'`. Surfaces on CI (`windows-latest` now ships Visual Studio 18 / MSVC 14.51) and on any dev machine with VS ≥ 18.6.
- Root cause: `local_auth_windows` 2.0.1 compiles WinRT coroutines (`/await` + `cxx_std_20`, `#include <pplawait.h>` / `<ppltasks.h>`, `co_await` / `winrt::fire_and_forget`, bundled cppwinrt 2.0.220418.1) through the deprecated `<experimental/coroutine>` header; MSVC 14.51 turned that deprecation into a hard `static_assert` unless `_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS` is defined.
- Commit ref: _not yet committed — fill in the SHA when committed._
- Change(s):
  - `windows/CMakeLists.txt` — **MUST-REVERT**: `add_compile_definitions(_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS)` placed immediately before `include(flutter/generated_plugins.cmake)`, so every plugin subdirectory inherits it (directory-scoped, forward-proof against sibling cppwinrt plugins tripping the same assert).
- Revert: delete that `add_compile_definitions(...)` line and its comment block; rebuild `flutter build windows`.
- Recheck trigger: when `local_auth_windows` publishes a release whose changelog cites the C++20 `<coroutine>` migration (or MSVC 14.51 / VS 18.6) — bump `local_auth`, drop the line, and rebuild `flutter build windows`.

## 7. RawAutocomplete: no way to reopen the options view without changing the text

- Issue / waiting on: no dedicated tracker for "show/reopen the options view on demand". Closest open issues: [flutter/flutter#140662](https://github.com/flutter/flutter/issues/140662) (let `Autocomplete`/`RawAutocomplete` distinguish focus from tap), [#99164](https://github.com/flutter/flutter/issues/99164) (missing features desktop/web users expect). What we actually need is a public `showOptions()` / controller on `RawAutocompleteState`. 3.47 added no such API; its only `autocomplete.dart` change wraps the options overlay in `ExcludeFocus`. • Found: 2026-08-15 (invoiceninja/app#34) • Flutter: 3.44.1, still needed on 3.47.7
- Symptom: after the user picks an option, tapping the same field again reopens nothing at all — neither the text nor the focus changed, so no code path recomputes the options.
- Root cause: `RawAutocomplete` recomputes `_options` **only** from its `TextEditingController` listener, and `_onChangedField` early-returns unless `value.text != _lastFieldText` (`packages/flutter/lib/src/widgets/autocomplete.dart`). `_canShowOptionsView` additionally requires `_options` to be non-empty, and nothing else can populate it.
- Commit ref: _not yet committed — fill in the SHA when committed._
- Change(s):
  - `lib/ui/core/widgets/searchable_dropdown_field.dart` — **MUST-REVERT**: `_reopenOptions()` plus its `onTap:` wiring on the field, and the `_resetHighlight` flag with the post-frame `_highlight?.value = 0` it drives (dead code without the bounce, which is the only thing that can reopen the list on a carried-over highlight).
  - `lib/ui/core/widgets/client_picker_field.dart` — **MUST-REVERT**: the same `_reopenOptions()` + `onTap:`.
  - `searchable_dropdown_field.dart` — **KEEP**: `_isPristine`, the hoisted-and-checked committed option, the committed row's direct `onChanged`, `OptionsViewOpenDirection.mostSpace`, no self-`Align`, the text-scaled row extent, and the suffix arrow. **KEEP** in `client_picker_field.dart`: `_isPristine` (the only part of the #34 fix that file needed). All of it is correct regardless of what the SDK does about reopening.
- Revert: delete `_reopenOptions()` and the `onTap: _reopenOptions` lines in both files, plus `_resetHighlight` and its post-frame callback (and the "tapping again after a pick reopens the list" test). Everything else stays — the pristine rule alone still handles first-focus and refocus.
- Recheck trigger: when `RawAutocomplete` exposes a way to show its options view imperatively (or recomputes on focus) — drop the two hooks and confirm `test/ui/core/widgets/searchable_dropdown_field_test.dart` still passes, in particular "tapping again after a pick reopens the list". Note the public `showOptions()` / controller surface this waits on would also supply a first-class *hide*, which is the other half of the same missing API — see the `onTapOutside` bullet under **Considered but NOT tracked** below. They are separate problems (reopen vs. close) and the fixes are independent; don't collapse them.

## 8. Flutter SwiftPM: generated package manifest ignores the project's iOS deployment target

- Issue / waiting on: [flutter/flutter#162196](https://github.com/flutter/flutter/issues/162196) (open, P3 — "Xcode build does not update the generated package's supported platforms"). Related, already-fixed context: [#162072](https://github.com/flutter/flutter/issues/162072). • Found: 2026-08-25 • Flutter: 3.44.1. **Dormant since 3.47.7:** the bug is still open, but Flutter's own iOS default is now 15.0 (`darwin.dart` → `Version(15, 0, null)`), so `flutter pub get` writes the manifest at `.iOS("15.0")`. That is above `file_picker`'s 14.0, which matches the project's migrated 15.0, so the archive error can't occur until some plugin declares a floor above 15.0. The script stays as the guard for that case.
- Symptom: a hand-built iOS **Product → Archive** from Xcode fails during Swift package resolution — `The package product 'file-picker' requires minimum platform version 14.0 for the iOS platform, but this target supports 13.0` — even though `ios/Podfile` and all three project-level `IPHONEOS_DEPLOYMENT_TARGET` entries in `ios/Runner.xcodeproj/project.pbxproj` are already `14.0`. CLI builds (`tools/build_release.sh ios` → `flutter build ipa`) and CI (`appstore-ios.yml`, which carries its own `--config-only` step) are unaffected, so it only bites a developer archiving from the IDE.
- Root cause: `flutter_tools` writes `ios/Flutter/ephemeral/Packages/FlutterGeneratedPluginSwiftPackage/Package.swift` — the top-level SwiftPM package the Runner target links — at its **hardcoded** iOS default (`packages/flutter_tools/lib/src/darwin/darwin.dart` → `ios => Version(13, 0, null)`), and raises it to the project's real target only in `SwiftPackageManager.updateMinimumDeployment`, which is called from a single site inside `flutter build ios`/`ipa`/`run` (`packages/flutter_tools/lib/src/ios/mac.dart`). Xcode's archive path never calls it, and every `flutter pub get` regenerates the manifest back down to 13.0. The 14.0 floor itself is legitimate: `file_picker` ≥ 12 declares `.iOS("14.0")` and is the only plugin in the graph above 13.0.
- Commit ref: _not yet committed — fill in the SHA when committed._
- Change(s):
  - `tools/prepare_ios_archive.sh` — **MUST-REVERT**: new script. Runs `flutter build ios --release --config-only`, then verifies the regenerated manifest against the project's `IPHONEOS_DEPLOYMENT_TARGET` and against the highest iOS floor declared by any package under `ios/Flutter/ephemeral/Packages/.packages/`, exiting non-zero (and naming the package) when the manifest can't clear it. The verification half is what makes it more than a one-line wrapper: it predicts the *next* occurrence, when some plugin bumps past the project target.
  - `docs/setup.md` § Release builds with Sentry — **MUST-REVERT**: the `**iOS archives need one terminal command first (SwiftPM).**` paragraph (run `tools/prepare_ios_archive.sh` before each Xcode archive).
  - `docs/setup.md` § Platform targets — **KEEP**: the `**Minimum OS versions.**` paragraph. Recording the minimum OS versions (iOS 15.0 / macOS 12.0 since Flutter 3.47) is correct regardless of upstream, and its absence is what made "raise the deployment target" look like the fix when it was already done.
  - `CLAUDE.md` Quick Index — **MUST-REVERT**: the "iOS Product → Archive failing on a plugin's minimum platform version" row.
- Revert: delete `tools/prepare_ios_archive.sh`, the `docs/setup.md` § Release builds with Sentry paragraph, the script mentions in § Platform targets and § iOS / macOS — App Store & TestFlight, and the `CLAUDE.md` Quick Index row; keep the § Platform targets paragraph itself. Nothing in `lib/` or the Xcode/Podfile build config is touched — the workaround is a manual step plus the script that performs and checks it.
- **Do not** try to automate this with a Runner scheme pre-action or a build-phase script. Xcode resolves the Swift package graph *before* either runs, so a hook can only ever fix the *next* archive — and a `flutter build … --config-only` pre-action is the exact thing that previously hung iOS archives (see the header comment in `tools/xcode_inject_sentry_dsn.sh`). Hand-editing the manifest is also futile: it is gitignored (`ios/.gitignore`) and rewritten by the next `flutter pub get`.
- Recheck trigger: when #162196 closes — bump Flutter, run `flutter pub get`, confirm `grep 'iOS(' ios/Flutter/ephemeral/Packages/FlutterGeneratedPluginSwiftPackage/Package.swift` reports `14.0` without a `flutter build`, then archive from Xcode with no prep step.

---

## 9. super_editor: the markdown serializer has no hook for inline placeholders

- Issue / waiting on: no upstream issue filed — `serializeDocumentToMarkdown` (pinned FBH `2408aa52…`, and still on `8705fe9…` and `main` as of 2026-10-23) hard-wires `AttributedText.toMarkdown()`, which writes each inline placeholder as a literal U+FFFC; there is no attribution or placeholder serializer parameter (the Quill serializer has `serializeInlinePlaceholder`, the markdown one doesn't). Copy (`TextNode.copyContent` → `toPlainText()`) puts U+FFFC on the clipboard for the same reason. • Found: 2026-09-11 (invoiceninja/app#139) • Flutter: 3.44.1
- Symptom: a template-variable chip (a `TemplateVariablePlaceholder`) would serialize as `￼` instead of its `$token`; a copied chip pastes back as a stray `￼`.
- Root cause: no placeholder hook in the markdown serializer.
- Commit ref: (this change)
- Change(s):
  - `lib/ui/core/widgets/template_variables/markdown_template_variables.dart` — **MUST-REVERT** (the detokenize half): `detokenizeTemplateVariables` widens every chip back into its token (and drops a stray U+FFFC) before each serialize; `MarkdownTextField._serialize()` routes every serialize through it. **KEEP**: tokenize-on-seed, the chip builder, the tap delegate and hit-test — those are the feature, not the workaround.
- Revert: when the serializer can encode a placeholder, serialize `TemplateVariablePlaceholder` through that hook instead and delete `detokenizeTemplateVariables`/`detokenizeTemplateVariableText`; keep the byte-identical round-trip test (`test/ui/core/widgets/template_variables/markdown_template_variables_test.dart`) and make it pass. A chip that copies as its token would also lift the copy/paste limitation.
- Recheck trigger: any super_editor bump — run that test file first.

## 10. super_editor: `LinkifyReaction` links a typed `$client.name`

- Issue / waiting on: not filed upstream — `LinkifyReaction` (`default_document_editor_reactions.dart`) runs linkify with `looseUrl: true`, whose pattern (`…{2,256}\.[a-z]{2,4}\b`) accepts `client.name`, `client.city`, `invoice.date`, and links the whole space-delimited word as `https://` + the word (paste goes through the same loose match). • Found: 2026-09-11 (invoiceninja/app#139) • Flutter: 3.44.1
- Symptom: typing `Dear $client.name, ` in any markdown field saved `[$client.name,](https://$client.name,)`; the server substitutes the token in both halves and the email or PDF shows broken link markup.
- Root cause: a loose-URL heuristic meeting Invoice Ninja's `$entity.field` variable syntax.
- Commit ref: (this change)
- Change(s):
  - `markdown_template_variables.dart` — **KEEP**: `TemplateVariableLinkScrubReaction` (installed right after `LinkifyReaction` on every `MarkdownTextField`) removes a link whose URL is `https://` + its own text when that text holds a variable; `healTemplateVariableLinks` applies the same predicate on seed. Correct whatever linkify does — a real URL never matches.
- Revert: nothing to revert; if super_editor ever stops linking such words, the reaction simply finds nothing. Keep the regression tests ("the unguarded editor links a typed variable — the bug" will then fail and should be flipped, not deleted).
- Recheck trigger: a super_editor or linkify bump. Last: FBH `8705fe9…` (2026-10-23) — the regression tests still pass.

## 11. app_links: no cold-start link under the iOS scene lifecycle, and no macOS universal links at all

- Issue / waiting on: <https://github.com/llfbandit/app_links> — its macOS `application(_:continue:restorationHandler:)` is **commented out** in the shipped source (`AppLinksMacosPlugin.swift`, still so in 7.2.2). • Found: 2026-09-14 (invoiceninja/app#144) • app_links: 6.4.1 • Flutter: 3.44.1
- **iOS half retired 2026-10-23** (app_links 7.2.2, Flutter 3.47.7): 7.x registers `addSceneDelegate` and reads the launch URL from `connectionOptions` itself, so the `ios/Runner/SceneDelegate.swift` override was deleted (the file is an empty `FlutterSceneDelegate` subclass again). Verified on the iOS 26.4 simulator: a terminated app opened by `xcrun simctl openurl … invoiceninja://app/zzz_nope` logged `DeepLinkRouter` "unrecognised deep link" — delivered twice, 20 ms apart, as on macOS / Windows, which `DeepLinkRouter`'s in-flight de-dup already handles (`docs/deep-links.md`). `test/lint/universal_links_test.dart` now fails if the hand-over comes back.
- Symptom (macOS, still open): a claimed https link brings the app forward and then does nothing, which is worse than not claiming it. (iOS, before 7.x: a link tapped with the app **not running** did nothing at all.)
- Root cause: on macOS there is no built-in deep linking to fall back on (no `FlutterDeepLinkingEnabled` exists in that embedder), and the plugin's handler is commented out. On iOS 6.x the plugin registered only as a `UIApplicationDelegate`, and under `UIScene` the launch URL arrives only in `connectionOptions`.
- Commit ref: (this change)
- Change(s):
  - `macos/Runner/AppDelegate.swift` — **MUST-REVERT** once the plugin ships its macOS handler: implements `application(_:continue:restorationHandler:)` and forwards to `AppLinks.shared.handleLink(link:)`. **Revert it together with the `applinks:` entry in `macos/Runner/Release.entitlements`** — the entitlement without a handler is the regression described above.
- Revert: delete the override (leaving `AppDelegate` with its two existing overrides), then confirm a universal link on a macOS release build. `test/lint/universal_links_test.dart` asserts the shim exists, so it fails first and points here.
- Recheck trigger: an `app_links` bump — check its macOS plugin for an uncommented `continue userActivity`.

## 12. printing: every native `sharePdf` writes the caller's file name as a raw path component, and swallows the failure

- Issue / waiting on: <https://github.com/DavBfr/dart_pdf> — no sanitisation on any platform and no error surfaced on three of four. macOS `PrintJob.swift:195-203` concatenates `NSTemporaryDirectory() + name` and `catch { print(…); return }`; iOS `PrintJob.swift:256-264` uses `appendingPathComponent(name)` with the same silent `return`; Android `PrintingJob.java:329,360` does `new File(shareDirectory, name)` inside `catch (IOException e) { e.printStackTrace(); }`; Windows `print_job.cpp:298-304` does `temp + "\\" + name` with an **unchecked** `ofstream` and then `ShellExecute`s a path that was never written. • Found: 2026-09-19 • printing: 5.14.3, **unchanged in 5.15.1** (rechecked 2026-10-23: macOS `PrintJob.swift:230`, iOS `:299`, Android `PrintingJob.java:329`, Windows `print_job.cpp:342-345` — the line numbers moved, nothing else did)
- Symptom: Share / Download on a PDF does **nothing at all** — no share sheet, no file, no error, nothing in the log the user can see. Reachable with ordinary data: a saved-version label on the History tab is rendered through the company's `date_format_id`, which is `/`-separated on four of the fourteen formats **including the server's default** (`dd/MMM/yyyy`) and `:`-separated on all of them; and a document *number* pattern is a company setting, so `INV/2026/0001` is an ordinary European scheme. On Windows the colon alone breaks it for every company.
- Root cause: `/` and `\` are path separators, so the name becomes a path into a directory that does not exist; `:*?"<>|` are rejected outright by Win32. None of the four implementations validates, and three catch-and-discard the write error.
- Commit ref: (this change)
- Change(s):
  - `lib/utils/file_names.dart` — **KEEP**: `sanitizeFileName`, which is correct regardless of what `printing` does. Also handles the Win32 reserved device names (`NUL.pdf` cannot be created even though every character is legal), a leading dot, a trailing dot or space, and a length cap.
  - the eleven call sites that interpolate a number or a date into a PDF file name (`lib/ui/features/billing_shared/pdf/billing_doc_pdf_view.dart`, `clients/views/client_statement_screen.dart`, and the download action + bulk-list action for each of invoice / quote / credit / purchase order / recurring invoice) — **KEEP**: route the name through it.
  - `test/lint/pdf_file_name_sanitized_test.dart` — **KEEP**: fails the build on a twelfth interpolated name that skips it.
- Accepted trade, recorded so it is not rediscovered: the mapping is **lossy**. Every illegal character becomes `-` and runs of `[-\s_]` collapse, so `INV/2026/1` and `INV-2026-1` — two numbers that can legitimately coexist in one company — both produce `invoice_INV-2026-1.pdf`, and two shared PDFs overwrite each other in the share directory. (A desktop *download* no longer collides: it is written into the downloads folder and a name already taken gets ` (1)` — #15, `docs/file-downloads.md`.) Strictly better than the current "nothing happens at all", and percent-encoding would produce names nobody can read.
- Revert: nothing to revert even if upstream fixes it — sanitising a file name before handing it to a platform is right either way. If `printing` ever starts *reporting* the failure, the value of the entry is that the silence was the reason this went unnoticed; delete the entry then and keep every change.
- Recheck trigger: a `printing` bump — check whether `sharePdf` sanitises or at least returns `false` on a write failure. If it reports errors, consider surfacing one instead of relying solely on sanitisation.

## 13. flutter_tools: the AOT snapshot embeds the absolute project path, so an APK depends on where it was built

- Issue / waiting on: none filed as of 2026-10-15. F-Droid's Flutter template works around it rather than citing an issue (`templates/build-flutter.yml` in fdroiddata: "Use the same build path as upstream for reproducible build"). • Found: 2026-10-15 (invoiceninja/app#175) • Flutter: 3.44.1, still present in 3.47.7 (a release arm64 `libapp.so` carries `file:///<project>/.dart_tool/flutter_build/dart_plugin_registrant.dart`)
- Symptom: two builds of one commit at different paths differ in `lib/<abi>/libapp.so` alone (measured on the arm64 split: 1 of 522 entries). F-Droid publishes our signed APK only when its own rebuild is byte-identical, so a build at any other path is a version F-Droid silently skips.
- Root cause: the generated `.dart_tool/flutter_build/dart_plugin_registrant.dart` is compiled in as a `file://<project>/…` URI rather than a package-relative one, and the URI survives into the snapshot (`strings libapp.so | grep file://`).
- Commit ref: (this change)
- Change(s):
  - `tools/foss/com.invoiceninja.admin.yml` — **MUST-REVERT**: every block's `prebuild:` and `build:` move the source to `/build/com.invoiceninja.admin` (`sudo:` creates `/build`), export `PUB_CACHE=$(pwd)/.pub-cache`, and move it back.
  - `test/lint/fdroid_recipe_test.dart` — **MUST-REVERT** with it: the assertions that both steps run at that path.
- Revert: drop the `mv`/`pushd`/`popd` lines and the `/build` lines of `sudo:` from all three blocks, and the matching test assertions. Then prove it by building one commit at two paths and comparing (`docs/fdroid.md` § The F-Droid APK is built by F-Droid's own tooling). Keep `PUB_CACHE` inside the project either way: F-Droid's scanner only sees a pub cache that lives in the build directory.
- Recheck trigger: a Flutter bump — check whether `strings` of a release `libapp.so` still shows a `file://` path to the project.

## 14. printing: `PdfPreview` drops a re-raster requested while one is running

- Issue / waiting on: <https://github.com/DavBfr/dart_pdf> — none filed as of 2026-10-27. `PdfPreviewRaster._raster` begins `if (_rastering) return;` and nothing re-queues the skipped request (`lib/src/preview/raster.dart:97-101`). • Found: 2026-10-27 • printing: 5.15.1
- Symptom: a PDF preview keeps showing the previous document after new bytes arrived. `PdfPreviewCustom.didUpdateWidget` re-rasters whenever the `build` callback changes identity (`custom.dart:157-166`), 300 ms later; if a raster of the old bytes is still running then (a multi-page document, slow Android, web pdf.js), the new one is skipped and never retried.
- Root cause: a single-flight guard with no "dirty" flag to run again once the in-flight raster ends.
- Commit ref: (this change)
- Change(s):
  - `lib/ui/features/billing_shared/pdf/billing_doc_pdf_view.dart` — **KEEP**: `_build`, the callback handed to `PdfPreview.build`, is created only where `_bytes` is assigned. The view used to pass `(_) => bytes` from `build()`, so the scrim's own `setState` and every parent rebuild queued a raster of the *old* bytes just ahead of the new ones. A stable callback is right regardless of the bug (it also stops each rebuild resetting the preview's zoom); it narrows the race to two real byte changes inside one raster, which is what remains open. Pinned by "PdfPreview gets a new build callback only with new bytes" in `test/ui/features/billing_shared/billing_doc_pdf_view_test.dart`. See `docs/pdf-preview-refresh.md`.
- Revert: nothing to revert when upstream fixes it — keep the stable callback; delete this entry.
- Recheck trigger: a `printing` bump — check `_raster` for a pending/dirty re-run after the in-flight raster completes.

## 15. printing: on Windows and Linux `sharePdf` opens a temp copy instead of sharing or saving

- Issue / waiting on: <https://github.com/DavBfr/dart_pdf> — none filed as of 2026-10-29. Windows `print_job.cpp:334-360` writes `%TEMP%\<name>` and `ShellExecute "open"`s it; Linux `linux/print_job.cc:250-264` writes `/tmp/<name>` and `xdg-open`s it. `PdfPreview`'s Share button (`PdfShareAction`, `lib/src/preview/actions.dart`) calls it. • Found: 2026-10-29 (beta report) • printing: 5.15.1
- Symptom: Download PDF, and the preview's Share, "just launch the PDF" and save nothing the user can find.
- Root cause: desktop has no share sheet, so the package falls back to opening the file.
- Commit ref: (this change)
- Change(s):
  - `lib/ui/core/utils/save_bytes.dart` / `save_download.dart` — **KEEP**: a desktop download is written into the downloads folder (`bytesSaver`, `downloadPdf`), the old app's behaviour; correct whatever the package does.
  - `allowSharing: … && !pdfShareOpensTempCopy()` on every `PdfPreview` (`billing_doc_pdf_view.dart`, `client_statement_screen.dart`, `document_viewer.dart`, `design_live_preview_pane.dart`, `live_pdf_preview_pane.dart`, `wysiwyg_preview_sheet.dart`) — **MUST-REVERT** if the package gains a real desktop share: drop the `pdfShareOpensTempCopy()` term (the Download buttons stay).
  - `test/lint/desktop_downloads_test.dart` — **KEEP** its `sharePdf` check; drop the `PdfPreview` gate check with the revert.
- Revert: remove the `pdfShareOpensTempCopy()` term at the six sites, `pdfShareOpensTempCopy` itself and the lint's second check.
- Recheck trigger: a `printing` bump — check `PrintJob::sharePdf` on Windows and `share_pdf` on Linux for anything but write-and-open.

## 16. Flutter 3.47: Impeller garbles text on Intel Macs, so macOS stays on Skia

- Issue / waiting on: [flutter/flutter#191538](https://github.com/flutter/flutter/issues/191538) (Impeller whole-window corruption on Intel Macs, closed 2026-08-25, fixed on main at 3.48.0-1.0.pre-404, in no 3.47.x hotfix). Same symptom in other apps: [flutter_server_box#1798](https://github.com/lollipopkit/flutter_server_box/issues/1798) (Intel + AMD, garbled glyphs, Impeller MetalSDF). • Found: 2026-11-03 (user report, 5.1.21) • Flutter: 3.47.7
- Symptom: on a MacBook Pro 16" 2019 (Intel UHD 630 + AMD Radeon Pro, macOS 26.7.2), much of the text renders as smeared, striped glyph noise: sidebar labels, list cells, dialog text. Other runs of text on the same screen render cleanly. Every release from 5.1.17 (the first built on 3.47) is affected.
- Root cause: Flutter 3.47 made Impeller the default macOS renderer ([#186546](https://github.com/flutter/flutter/pull/186546)) and always renders its text through SDF glyphs ([#186265](https://github.com/flutter/flutter/pull/186265), no opt-out). Before 3.47 the app rendered with Skia on every Mac. Apple Silicon is unaffected.
- Commit ref: e5ee0624
- Change(s):
  - `macos/Runner/Info.plist` — **MUST-REVERT**: `FLTEnableImpeller` = `false`, which puts every Mac back on Skia (Metal), the renderer the app used through 5.1.16. This applies to every Mac, not just Intel. An Intel-only switch would mean overriding `FlutterDartProject.enableImpeller`, a private selector, from the runner.
- Revert: delete the `FLTEnableImpeller` key. Do it only on a Flutter release that contains the fix for #191538, and only after the app has been run on an Intel Mac with an AMD GPU. Flutter has said the Skia fallback will be removed, so this cannot stay for good.
- Recheck trigger: any Flutter bump. Check the release notes for #191538 or Intel Impeller fixes, then launch the build on an Intel Mac with the key removed.

## 17. Flutter focus traversal measures focus nodes that were never laid out

- Issue / waiting on: no upstream issue filed yet (none found 2026-11-09). • Found: 2026-11-09 (Sentry FLUTTER-ADMIN-H, J, S, Z: 116 events, 13 users, macOS and Linux, 5.1.20–5.1.22) • Flutter: 3.47.7
- Symptom: Tab, Shift+Tab (including macOS `insertTab:` from a text field) or an arrow key throws `Bad state: RenderBox was not laid out: RenderSemanticsAnnotations#…` from `FocusNode.rect`, and keeps throwing on every later press.
- Root cause: the `Overlay` never lays out a page covered by an opaque page (every page below the top of a restored or deep-linked stack, and stacked pages in a `StatefulShellRoute` branch), and a widget mounted on a page after it was covered is never laid out either. `ModalRoute` marks only its own scope `skipTraversal`, so `DirectionalFocusTraversalPolicyMixin` (which reads `nearestScope.traversalDescendants`, expanding scopes) and a reading-order sort inside a covered page's own scope both call `FocusNode.rect` on those nodes. In release `RenderBox.size` throws `StateError`; in debug, an assertion.
- Commit ref: 6c0e5833
- Change(s):
  - `lib/ui/core/widgets/laid_out_traversal_policy.dart` — **MUST-REVERT**: `LaidOutReadingOrderTraversalPolicy`. `sortDescendants` drops never-laid-out nodes (an unmeasurable current node goes first, so Tab steps off it). `inDirection` sets them `skipTraversal` for the length of the synchronous call and is a no-op from an unmeasurable node.
  - `lib/main.dart` — **MUST-REVERT**: one `FocusTraversalGroup(policy: _traversalPolicy)` over the router builder's tree; each Navigator copies the enclosing policy.
  - `test/ui/core/widgets/laid_out_traversal_policy_test.dart` — the stock-policy group pins the bug. When it starts failing, upstream has fixed it.
  - `lib/ui/core/widgets/release_error_widget.dart` — **KEEP**: `_RenderErrorBox` lays its hidden panel out at the panel's minimum instead of leaving it unlaid. Harmless once fixed (focus is excluded from the hidden panel anyway), so nothing to revert.
- Revert: delete the policy file and its test, and drop the `FocusTraversalGroup` wrapper and `_traversalPolicy` from `main.dart`.
- Recheck trigger: any Flutter bump. The stock-policy tests in the test file fail once traversal stops measuring unlaid nodes.
- Not covered: FLUTTER-ADMIN-P (iPad), where Scribble's `_ScribbleFocusableState.bounds` measures every registered `EditableText`, including one on a covered page. That path goes through no traversal policy. Its own fix is flutter/flutter#196220.

## 18. super_editor: pasting over a selection that ends at a node's end with upstream affinity leaves the selection on a deleted node

- Issue / waiting on: super_editor upstream fix not yet filed. • Found: 2026-11-09 (Sentry FLUTTER-ADMIN-V and FLUTTER-ADMIN-W, one macOS user, 5.1.20) • super_editor: FBH `stable` @ 8705fe9d
- Symptom: ⌘V over a selection running from the start of one block to the end of another throws `Null check operator used on a null value` in `InspectDocumentSelection.getNodesInContentOrder` (from the IME serializer), then `Exception: Can't handle pasting text within node of type: null` from `PasteEditorCommand`.
- Root cause: `DeleteContentCommand` compares the range's ends with the node's `beginningPosition` / `endPosition` using `==`, which includes affinity, while `CommonEditorOperations.getDocumentPositionAfterExpandedDeletion` uses `isEquivalentTo`. An end at offset `length` with upstream affinity (⌘A, a drag or Shift+End to the end of a line) makes the deletion empty the bottom node and delete the top one, while the paste position is computed in the top node. The duplicate `_getDocumentPositionAfterExpandedDeletion` in `text.dart` (used by `InsertCharacterAtCaretRequest`) also keeps the *base* node for a whole-node selection, so a reversed selection dangles there too. That path is reached only with the keyboard input source and the mobile toolbar's space, not by IME typing, which this app uses.
- Commit ref: 28eb37cc
- Change(s):
  - `lib/ui/core/widgets/selection_edge_affinity.dart` — **MUST-REVERT**: `withDownstreamEdgeAffinity`, which gives an expanded selection's endpoints at a text node's start or end downstream affinity. At a node's edge both affinities draw the same caret and highlight.
  - `lib/ui/core/widgets/markdown_text_field.dart` — **MUST-REVERT**: `_normalizeSelectionEdges`, a second `selectionNotifier` listener on each composer.
  - `test/ui/core/widgets/selection_edge_affinity_test.dart` — the "unpatched super_editor" test pins the bug; the rest run 648 selections through delete and paste.
- Revert: delete the helper and its test, and drop `_normalizeSelectionEdges` and its listener from `markdown_text_field.dart`.
- Recheck trigger: any super_editor SHA bump. The pinning test fails once `DeleteContentCommand` compares edges with `isEquivalentTo`.

## 19. mek_stripe_terminal: no collect / confirm split, and an Android cancel that never answers

- Issue / waiting on: [BreX900/mek-packages#171](https://github.com/BreX900/mek-packages/pull/171) (open). • Found: 2026-11-09 • mek_stripe_terminal: 5.7.3
- Symptom: 5.7.3 offers only `processPaymentIntent` (read and charge in one call), so the server can't check the invoice (`finalize`) between reading the card and charging it. On Android, cancelling `processPaymentIntent` never completes.
- Root cause: mek 5.x exposes only `processPaymentIntent`, though both of Stripe's SDKs still have `collectPaymentMethod` / `confirmPaymentIntent`; the Android `stop*` handlers wait for a callback a successful cancel never sends.
- Commit ref: 0129615f
- Change(s):
  - `packages/store_services/pubspec.yaml` — **MUST-REVERT**: `mek_stripe_terminal` as a git dependency on `hillelcoren/mek-packages` @ `6b0d37ed` (branch `fix/reinit-and-main-thread`: #171's `3f2cf999` plus the three commits below; `path: mek_stripe_terminal`), instead of a pub version.
  - `packages/store_services/android/src/main/AndroidManifest.xml` — **KEEP** while `StripeTerminalPlugin.neededFor` asks for fine location: Stripe Terminal 5.8 declares `ACCESS_FINE_LOCATION` with `maxSdkVersion="30"`, so the merged manifest dropped it on Android 12+ and every reader permission request came back refused. `tools:remove="android:maxSdkVersion"` keeps it on every version, as with 5.6.0. Check the merged manifest after any Stripe Terminal bump.
  - `pubspec.lock` — **MUST-REVERT**: the git pin that comes with it.
- Revert: depend on the first pub release with `collectPaymentMethod` / `confirmPaymentIntent`, `flutter pub get`, `tools/prepare_foss.sh --update-lock`, then build Android release and iOS.
- Repinning the fork locally: after changing the git `ref`, delete `build/mek_stripe_terminal` (or `flutter clean`) before an Android build. Gradle's incremental Kotlin cache keeps the previous commit's sources (pub checks each ref out to its own path) and fails with "Conflicting declarations". CI builds clean.
- Fixed in the fork on top of #171, not yet offered upstream (the PR text is ready; offer it after #171 lands):
  - `d47509bb` (Android + iOS): mek's `initialize` on an already-initialized SDK only cleaned up, so the SDK kept the first Flutter engine's token handler. With the engine destroyed while the process lived (Back on the root activity, Android 8–11), every later connection-token request went to a dead engine and a Bluetooth reader never connected again until the process died. The delegate is now one shared object rebound by every `initialize`, and only the engine it is bound to cleans up on detach.
  - `8f815343` (iOS): the `stop*` handlers took the cancelable out of its dictionary on the cooperative thread pool while the operation's completion removed it on the main queue — a data race that could crash when Cancel met a finishing read. It is now taken on the main thread.
  - `6b0d37ed` (Android): Stripe Terminal 5.6.0 → 5.8.2. Play flags 5.6.0 on every release built with it (a bad offline database migration, [stripe/stripe-terminal-android#731](https://github.com/stripe/stripe-terminal-android/issues/731), fixed in 5.7.0).
- The pinned commit is also the tag `invoiceninja-pin-6b0d37ed` on the fork (the earlier `invoiceninja-pin-8f815343` and `invoiceninja-pin-3f2cf999` stay, for older builds), so a rebase or a deleted branch can't strand every store `pub get`: never delete or move any of them, and rebase on another branch.
- Versions: Android pins Stripe Terminal 5.8.2 (our fork's `build.gradle.kts`; mek upstream is still on 5.6.0); iOS resolves 5.8.1 through SwiftPM `from: "5.6.0"`, held by the committed `Package.resolved`. mek's subproject `buildscript` asks for AGP 9.0.1 / Kotlin 2.3.20 against the app's AGP 8.11 / Kotlin 2.2; it builds because the parent classloader wins — recheck after an AGP or Flutter bump.
- Recheck trigger: each mek_stripe_terminal release, and when #171 is merged.

## 20. super_keyboard compiles against Android SDK 34, which AGP 9 refuses

- Issue / waiting on: no upstream issue filed yet; super_keyboard 0.4.2 (latest, pulled in by super_editor) still sets `compileSdk = 34`. • Found: 2026-11-12 • Flutter: 3.47.7, AGP 9.1.1
- Symptom: `flutter build apk` fails at `:super_keyboard:checkDebugAarMetadata`: "Dependency ':flutter_plugin_android_lifecycle' requires libraries and applications that depend on it to compile against version 36 or later of the Android APIs. :super_keyboard is currently compiled against android-34."
- Root cause: AGP 9 checks every library module's compileSdk against its dependencies' AAR metadata; AGP 8.11 didn't, so a plugin pinned to 34 built until the AGP 9.1.1 bump that Flutter 3.50 requires.
- Commit ref: bd44f623
- Change(s):
  - `android/build.gradle.kts` — **MUST-REVERT**: a `subprojects { afterEvaluate { … } }` block raises any Android library module whose compileSdk is below 36 to 36. compileSdk only chooses the API stubs compiled against; minSdk and targetSdk, which set runtime behaviour, are untouched.
- Revert: delete that block once super_keyboard (and any other plugin it caught) compiles against 36 or later, and confirm `flutter build apk --debug` still passes.
- Recheck trigger: any super_editor / super_keyboard bump; grep the resolved `super_keyboard-*/android/build.gradle` for `compileSdk`.

## 21. Dart 3.14's AOT compiler crashes on a `final` local assigned inside a pattern switch

- Issue / waiting on: [dart-lang/sdk#64917](https://github.com/dart-lang/sdk/issues/64917) (a 40-line plain-Dart repro: `dart compile aot-snapshot` crashes on 3.14.0, compiles on 3.13.5). • Found: 2026-11-12 • Flutter: 3.50.0 (Dart 3.14.0); 3.47.7 compiles the same code.
- Symptom: every release build on 3.50 (Android arm / arm64 / x64, Linux, Windows, macOS) fails with `linearscan.cc: 3013: error: unreachable code` and "AOT snapshotter exited with code -6". Debug builds and tests don't compile ahead of time, so only a release build shows it; the CI trial (`gh workflow run ci.yaml -f flutter_version=3.50.0`, `docs/upgrading-to-flutter-3-50.md`) found it.
- Root cause: in the register allocator (`runtime/vm/compiler/backend/linearscan.cc`). `gen_snapshot --trace_compiler` on the app's kernel named the last function it started: `SearchableDropdownField`'s `onSelected` closure, which declared `final T item;`, assigned it in one case of a `switch` over the sealed `_Opt<T>`, returned from the other case, then captured `item` in a `setState` closure. The reduced repro in the issue needs the closure capturing the local and two call sites; without either it compiles.
- Commit ref: da6bef16
- Change(s):
  - `lib/ui/core/widgets/searchable_dropdown_field.dart` — **KEEP**: each case of `onSelected` does its own work, so nothing is assigned across the switch. Same behaviour, and clearer code, so there is nothing to revert.
- Revert: nothing to revert. Until a Dart release fixes it, don't reintroduce the shape: a `final` local left unassigned, then assigned inside a pattern `switch` that returns from another case.
- Recheck trigger: any Flutter / Dart bump. Run the CI trial or `flutter build apk --release` on it; the crash names no file, so find the function with `gen_snapshot --trace_compiler` on the build's `app.dill` (the last "Precompiling optimized function" line before the error).

## 22. Dependencies still on the framework's Material read a theme material_ui never provides

- Issue / waiting on: each dependency's own move to `package:material_ui` (super_editor, printing, fl_chart, re_editor, flutter_widget_from_html_core, and 25 other packages that still import `package:flutter/material.dart`; none had moved on 2026-11-15). • Found: 2026-11-15 • Flutter: 3.50.0, material_ui 1.11.0
- Symptom: with the app on material_ui, a legacy widget's `Theme.of` falls back to the framework's default `ThemeData` (purple, light) and its `MaterialLocalizations.of` throws. Measured: super_editor's mobile caret and handles turned near-black in dark mode (`markdown_text_field_test`), the #108 bug back again.
- Root cause: material_ui is a separate copy of Material, so its `Theme` and `MaterialLocalizations` are different inherited types from the framework's (`docs/upgrading-to-flutter-3-50.md` § Material moves to material_ui).
- Commit ref: (this change)
- Change(s):
  - `lib/app/legacy_material_theme.dart` — **MUST-REVERT**: `LegacyMaterialTheme` maps the nearest material_ui theme into a framework `Theme` (colour scheme, text theme, selection colours, `primaryColor`, density, platform), and `kLegacyMaterialLocalizationsDelegates` lists the framework's Material / Cupertino localizations. It is the only `lib/` file that imports the framework's Material, under `// ignore: deprecated_member_use`.
  - `lib/main.dart` — **MUST-REVERT**: `LegacyMaterialTheme` over every route in `MaterialApp.builder`, and the legacy delegates beside material_ui's.
  - `lib/ui/core/widgets/markdown_text_field.dart` — **MUST-REVERT**: the caret override is `LegacyMaterialTheme(primaryColor: t.accent)` instead of a `Theme` copy. When super_editor moves, it goes back to `Theme(data: Theme.of(context).copyWith(primaryColor: t.accent))`, since super_editor will then read material_ui's `Theme`.
  - `test/ui/core/widgets/markdown_text_field_test.dart` — **MUST-REVERT**: asserts on the framework's `Theme` (`legacy.Theme.of`).
  - `test/ui/features/shell/sidebar_footer_actions_widget_test.dart` — **KEEP**: `_tooltip` finds a material_ui `Tooltip` by message, because flutter_test's `find.byTooltip` reads an `excludeFromSemantics` tooltip's message off the framework's `Tooltip` type only. Keep it until flutter_test matches material_ui's type.
- Revert: when every dependency the app draws with has moved, delete `legacy_material_theme.dart`, its two uses in `main.dart`, and the caret override's swap, then run `flutter analyze` (nothing else should import the framework's Material) and `markdown_text_field_test`.
- Recheck trigger: any bump of super_editor, printing, fl_chart, re_editor or flutter_widget_from_html_core. List the stragglers by grepping each resolved package's `lib/` for `package:flutter/material.dart`.

## 23. Flutter 3.50: the Linux engine exports an unwinder, so a plugin's C++ exception aborts the app

- Issue / waiting on: [flutter/flutter#196402](https://github.com/flutter/flutter/issues/196402) (open, filed 2026-11-11 with a `flutter create` plugin repro on x64); fix [#196451](https://github.com/flutter/flutter/pull/196451) (open, hides libunwind with `--exclude-libs`). The cause is the clang roll [#192607](https://github.com/flutter/flutter/pull/192607), which linked libunwind into the Linux engine. • Found: 2026-11-16 (invoiceninja/app#194, 5.1.27 Flatpak) • Flutter: 3.50.0; 3.47.7 is not affected.
- Symptom: on Linux, any keyring failure (no Secret portal, a locked keyring, a denied Secret Service) closes the app before its first frame, so no window appears. The terminal shows `terminate called after throwing an instance of 'LibsecretError'`. Before 3.50 the same failure showed the keyring screen (`SecureStorageUnavailableApp`). Every Linux package is affected (Flatpak, Snap, AppImage); the Flatpak and Snap reach the keyring through the portal, so they meet the failure more often.
- Root cause: 3.50's `libflutter_linux_gtk.so` exports ten LLVM libunwind functions (`_Unwind_RaiseException`, `_Unwind_Resume`, `_Unwind_GetIP`, …) on x64 and arm64; 3.47.7's exports none (`nm -D --defined-only`, release engines `371f7720` and `deb28748`). The runner's `DT_NEEDED` lists the plugins and the engine before libstdc++ and libgcc_s, so libstdc++'s `__cxa_throw` binds `_Unwind_RaiseException` to the engine's copy. libstdc++'s personality routine then reads that unwinder's context through libgcc_s calls the engine does not export (`_Unwind_GetIPInfo`), finds no handler, and calls `std::terminate`. `flutter_secure_storage_linux` 3.0.3 reports every libsecret error by throwing `LibsecretError` and catching it in its method handler, so the catch never runs.
- Reproduced: the published 5.1.27 Flatpak (aarch64) in Docker under headless sway with no Secret portal aborts at launch. With `--env=LD_PRELOAD=/usr/lib/aarch64-linux-gnu/libgcc_s.so.1`, or with `libgcc_s.so.1` added as the binary's first `DT_NEEDED` (`patchelf --add-needed`), the same run logs `libsecret_error: … ServiceUnknown` and shows the keyring screen. With a working portal the unpatched build reaches sign-in.
- Commit ref: c5ba949c (shipped in 5.1.28)
- Change(s):
  - `linux/runner/CMakeLists.txt` — **MUST-REVERT**: `target_link_options(… "LINKER:--push-state,--no-as-needed,-lgcc_s,--pop-state")` makes libgcc_s the executable's first `DT_NEEDED`, so every `_Unwind_*` reference in the process binds to it. Checked with clang and both GNU ld and lld.
  - `test/lint/linux_unwinder_link_order_test.dart` — **MUST-REVERT** its first test with the option; **KEEP** the second, which requires the check below in every workflow that builds Linux.
  - `tools/check_linux_keyring_failure.sh` — **KEEP**: launches the built bundle under Xvfb on a session bus that can start no service, and fails unless the app logs `libsecret_error` and is still running. It also checks the `DT_NEEDED` order while the engine exports `_Unwind_*`, and says so when the engine stops. Run by `ci.yaml` (build-linux), `appimage.yml` and `snapcraft.yml`, before anything is published. Against the published 5.1.27 bundle it fails on both checks; with libgcc_s first it passes.
- Revert: delete the link option and the lint's first test once a Flutter release's `libflutter_linux_gtk.so` no longer exports `_Unwind_*` (`nm -D --defined-only libflutter_linux_gtk.so | grep _Unwind_` prints nothing).
- Recheck trigger: any Flutter bump. Run the `nm` line on the new release engine (`linux-x64-release/linux-x64-flutter-gtk.zip`). After a build, `readelf -d build/linux/x64/release/bundle/admin | grep NEEDED` must list `libgcc_s.so.1` first.

## 24. The Linux app spins in fontconfig before its first frame on some machines with WOFF / WOFF2 fonts (cause not identified)

- Issue / waiting on: [flutter/flutter#193732](https://github.com/flutter/flutter/issues/193732) (open; a stock `flutter create` app on Ubuntu 24.04 with JetBrains Mono `.woff2` webfonts in `~/.local/share/fonts/webfonts`; the title does not say so, the last comment does). • Found: 2026-11-16 (invoiceninja/app#194, the Flatpak on Debian sid, GNOME Wayland; from 5.1.25, so Flutter 3.47 too)
- Symptom: the app starts, logs `Using the Impeller rendering backend`, and never shows a window. The process stays alive with its main thread at about 100% of one core. Both reporters' `gdb` backtraces: `gtk_widget_realize` → `libflutter_linux_gtk.so` → `FcPatternGetString`. Both get a working app by rejecting the WOFF / WOFF2 files with a fontconfig rule. On #194's machine the same version's AppImage opens.
- Root cause: **not known.** The engine builds Skia's `SkFontMgr_fontconfig` on the platform thread while the view is realized, and three places in it call `FcPatternGetString` (Skia `0e5d8d1be81b`, `src/ports/SkFontMgr_fontconfig.cpp`). One of them, `GetFamilyNames`, loops `for (int id = 0;; ++id)` and leaves only on `FcResultNoId`, so a pattern with no `family` element would spin it for good. That is a real defect by reading, and it is what the guard below acts on, but it is **not shown to be what happens on either reporter's machine**.
- What was tried, 2026-11-16, none of it reproducing the hang:
  - All 18 JetBrains Mono webfonts (static and variable `.woff2`) on `ubuntu:24.04` (fontconfig 2.15): every one is listed with a family, and a copy of the `GetFamilyNames` loop ends on each.
  - A stock Flutter 3.50.0 `flutter create` app (linux-arm64, release, under Xvfb) with those fonts installed: starts normally, main thread asleep after 25 s.
  - Fonts with an empty or missing `name` table on `debian:sid-slim` (fontconfig 2.17.1): fontconfig names them after their file.
  - The one thing that does produce a family-less pattern is a `<match target="scan">` rule that deletes `family`; a loop written as Skia's never leaves it.
- Commit ref: 35fcadfd (shipped in 5.1.30)
- Change(s):
  - `linux/runner/font_guard.cc`, `font_guard.h`, the call in `linux/runner/main.cc` — **MUST-REVERT** (or replace, once the cause is known): before anything else runs, lists the fonts as the engine will (`FcInitLoadConfigAndFonts`) and, only when one has no family element, writes `<cache dir>/<app id>/fonts.conf` (an `<include>` of the configuration fontconfig would have read, plus a `<rejectfont><glob>` per offending file) and sets `FONTCONFIG_FILE` to it. A machine with no such font is untouched; the scan took 4 ms in the container. `INVOICENINJA_NO_FONT_GUARD=1` skips it. **It may do nothing for #194**: it is correct for the defect it targets and harmless otherwise, and whether it helps there waits on the reporter.
  - `linux/runner/CMakeLists.txt` — **MUST-REVERT** with it: `pkg_check_modules(FONTCONFIG …)` and `NINJA_HAVE_FONTCONFIG`. Not `REQUIRED`: without fontconfig's development files the guard compiles to nothing.
- Confirmed 2026-11-17 from the reporter's backtrace: their frame #3 return address is the `FcPatternGetString` call in `GetFamilyNames`' loop over `FcSetSystem` (x86_64 release engine `371f7720`, offset `0x81f29f`), so on that machine the engine did see a pattern with no `family`. Still not reproduced: the Flathub 5.1.30 build (arm64, and x86_64 in a hand-built chroot) with their exact Debian font packages (`fonts-font-awesome`, `fonts-roboto-slab`, `fonts-material-design-icons-iconfont`, `fonts-materialdesignicons-webfont`), from a fresh cache and from one `fc-cache` built, starts normally. Their per-app cache (3,974 patterns, read with a parser of the le64 `FcCache` layout because `fc-cat` refuses a cache whose directory is missing) has a family on every pattern, sorted elements, and the WOFF directories populated.
- `fc-list` is not a proxy for what the app's process sees: inside the app, fontconfig's FreeType was PDFium's (entry 26), and an app-rebuilt cache records the WOFF folders as empty, which is why the reporter's later `fc-list | grep -ci woff` printed 0 with no rule anywhere. The 5.1.30 guard runs in-process and does see what the engine sees.
- Next step: the reporter's run of 5.1.30 with the WOFF fonts really visible (after `flatpak run --command=fc-cache com.invoiceninja.InvoiceNinja -f`). If it opens, the hang left with whatever cache state they had; if not, a fresh backtrace and their cache again.
- Recheck trigger: any Flutter bump, and any news on #193732.

## 25. go_router 18: `GoRouterState.of` never returns under a route that is on its way out of a nested navigator

- Issue / waiting on: [flutter/flutter#196038](https://github.com/flutter/flutter/issues/196038) (open, the same loop reached by leaving a nested `ShellRoute`; regression in 18.1.1), draft fix [flutter/packages#13565](https://github.com/flutter/packages/pull/13565), and the older [#159593](https://github.com/flutter/flutter/issues/159593) (the same loop from a `NavigatorObserver`). Ours is a third way in: a widget first built under a departing route. `GoRouterState.of`, `lib/src/state.dart`, go_router 18.1.4. • Found: 2026-11-16, on the web demo: opening a client and going back to Clients froze the page. Shipped in 5.1.26 to 5.1.29, every platform (go_router went 17.5.0 → 18.1.4 with the move to Flutter 3.50, commit 343a2436).
- Symptom: the app freezes for good, UI thread at 100%, when leaving a record screen. No exception, no log line.
- Root cause: `GoRouterState.of` loops `while (true)`: take the context's `ModalRoute`; if its page is in the nearest registry, return that state; otherwise `context = Navigator.maybeOf(context).context` and go round again. Two things stop the walk from ever rising. `Navigator.maybeOf` answers a navigator's own context with that same navigator, so the context stops changing; and a nested navigator's registry scope is an ancestor of that navigator, so from its context the lookup finds the inner registry, which does not hold the enclosing shell page. So once the innermost page is not in its registry, the loop never ends. A page leaves the registry when the URL moves on, unless a `GoRouterState.of` call had already tied it to its route, while the route stays mounted for its exit transition. Any widget in it that asks for the first time during that transition spins. Here: the embedded Invoices list in a client's tabs, first built as the client screen left (`EntityListScreenScaffold._maybeApplyListIntent`). The same applies to a dialog or menu pushed onto a nested navigator.
- Reproduced: `test/ui/core/utils/router_state_test.dart`'s first test, with `GoRouterState.of` in place of `routerStateOf`, never finishes (checked by hand; a hang can't be asserted). On the web demo, pausing the frozen page showed `GoRouterState.of` under `_maybeApplyListIntent` under `InvoiceListScreen` under `ClientDetailTabs`.
- Commit ref: e27c9f9e (shipped in 5.1.30)
- Change(s):
  - `lib/ui/core/utils/router_state.dart` — **MUST-REVERT**: `routerStateOf(context)` calls `GoRouterState.of` only under an active route whose settings are a `Page`, where the first pass of the loop returns; anywhere else it answers with `GoRouter.of(context).state`, the router's current state.
  - 19 files under `lib/` — **MUST-REVERT** with it: every `GoRouterState.of(` is `routerStateOf(`.
  - `test/lint/no_raw_go_router_state_of_test.dart` — **MUST-REVERT** with it: bans the raw call in `lib/`, since a new one can only fail by hanging.
  - `test/ui/core/utils/router_state_test.dart` — **KEEP** as a test of whatever replaces the wrapper.
- Revert: once a go_router release ends that loop (throws, or climbs past the navigator), replace `routerStateOf` with `GoRouterState.of` and delete the lint.
- Recheck trigger: any go_router bump. Read `GoRouterState.of`; then run the first test of `router_state_test.dart` with the raw call, under a timeout.

## 26. printing's prebuilt PDFium exports FreeType, and on Linux every font library in the process uses that copy

- Issue / waiting on: none filed. `printing` downloads [bblanchon/pdfium-binaries](https://github.com/bblanchon/pdfium-binaries), whose `libpdfium.so` exports its bundled FreeType's `FT_*` functions (153 in chromium/5200, the AppImage and Snap default; 154 in chromium/7520, Flathub's pin, and in the newest, chromium/8165). • Found: 2026-11-17 (invoiceninja/app#194) • Every Linux package.
- Symptom: none on its own that anyone reported. Inside the app, fontconfig reads fonts with a FreeType that cannot open WOFF / WOFF2, so a fontconfig cache the app rebuilds itself lists those folders as empty and the fonts vanish from it (for the Flatpak, its per-app cache; for the AppImage and Snap, possibly the user's shared `~/.cache/fontconfig`). GTK's text stack (cairo, HarfBuzz, Pango, and the system `libfreetype.so.6`'s own calls between its functions) also ran on PDFium's copy.
- Root cause: `libpdfium.so` is a `DT_NEEDED` of `libprinting_plugin.so`, which the runner links ahead of GTK. The dynamic linker searches the executable's dependencies breadth-first, so PDFium sits ahead of `libfreetype.so.6` (reached only through fontconfig, cairo and the rest) and wins every `FT_*` lookup. `LD_DEBUG=bindings` in the Flathub 5.1.30 build showed libfontconfig, libcairo, libharfbuzz, libpangoft2 and libfreetype binding to `libpdfium.so`.
- Checked: with the system FreeType loaded first (`LD_PRELOAD` in the Flathub build, then this change in a linux-arm64 release build), nothing binds to PDFium's FreeType, PDFium's own `FT_*` calls go to the system library (they are interposable), the app's cache rebuild keeps the WOFF fonts, and the window opens. PDFium 5200 and 7520 render the demo server's invoice, quote and credit PDFs, plus Type 1, CFF-embedded and non-embedded standard-14 test PDFs, with at most 1% of pixels changed by a channel delta of 3 or less (anti-aliasing rounding). Distro PDFium builds (Debian's) use the system FreeType the same way.
- Commit ref: c9950907 (shipped in 5.1.31)
- Change(s):
  - `linux/runner/CMakeLists.txt` — **MUST-REVERT**: `pkg_check_modules(FREETYPE REQUIRED freetype2)` and `target_link_options(… "LINKER:--push-state,--no-as-needed,-lfreetype,--pop-state")`, after the libgcc_s option, make the system `libfreetype.so.6` a direct dependency of the executable.
  - `test/lint/linux_unwinder_link_order_test.dart` — **MUST-REVERT** its FreeType test with the option.
  - `tools/check_linux_keyring_failure.sh` — **MUST-REVERT** the FreeType block with the option: while the bundle's `libpdfium.so` exports `FT_Init_FreeType`, the executable must list `libfreetype.so.6` in its `DT_NEEDED`; it says so when PDFium stops exporting.
- Revert: when `readelf --dyn-syms --wide build/linux/*/release/bundle/lib/libpdfium.so | grep ' FT_'` prints nothing, delete the three pieces above.
- Recheck trigger: any `printing` bump, and any change to the PDFium version Flathub pins.

## 28. Flutter: a spell-check result is applied outside a frame, and a mouse move before the next one crashes the hit test

- Issue / waiting on: [flutter/flutter#191881](https://github.com/flutter/flutter/issues/191881) (open); our report [#196223](https://github.com/flutter/flutter/issues/196223) and PR [#196219](https://github.com/flutter/flutter/pull/196219), whose hit-test fix the maintainer rejected (layout must never be marked dirty after the layout phase). The proposed upstream fix is `_performSpellCheck` going through `setState`. • Found: 2026-11-04 (Sentry FLUTTER-ADMIN-Y, -10, macOS, 5.1.21; spell check shipped in 5.1.20) • Flutter: 3.47.7, still present in 3.50.0
- Symptom: release `Null check operator used on a null value` in `TextPainter.getClosestGlyphForOffset` ← `RenderEditable.hitTestChildren` ← `GestureBinding._handlePointerEventImmediately`; debug `Text layout not available`, invalidated by `RenderEditable.text=` ← `EditableTextState._performSpellCheck`.
- Root cause: `_performSpellCheck` assigns `renderEditable.text` as soon as the service's future completes. Completed by a platform-channel reply, that is the idle phase, so a pointer event before the next frame hit tests a `TextPainter` with no layout.
- Commit ref: f7a129d2
- Change(s):
  - `lib/ui/core/widgets/spell_check.dart` — **MUST-REVERT**: `NativeSpellCheckService.fetchSpellCheckSuggestions` awaits `_untilFrame` (a `scheduleFrameCallback`) before returning a non-null result, so the assignment runs as a mid-frame microtask and layout follows in the same frame. The `untilFrame` constructor parameter exists only for the unit tests.
  - `test/ui/core/widgets/spell_check_test.dart` — **MUST-REVERT**: the service tests pass `untilFrame: () async {}`.
  - `test/ui/core/widgets/spell_check_hit_test_race_test.dart` — **KEEP**: hovers the field between the runner's reply and the next frame. It reproduces the crash without the workaround, and must keep passing once Flutter fixes it.
- Not covered: iOS and Android use Flutter's own `DefaultSpellCheckService`, inferred per field, which the app cannot wrap without breaking the configuration equality `EditableText` re-checks on. A touch landing in the same gap could still crash there; no reports so far.
- Revert: delete `_untilFrame`, `_untilNextFrame`, the `untilFrame` parameter and the two lines in `fetchSpellCheckSuggestions` (fold `_check` back in), and the `untilFrame:` arguments in `spell_check_test.dart`, on the first Flutter whose `_performSpellCheck` no longer assigns `renderEditable.text` directly.
- Recheck trigger: any Flutter bump. Read `EditableTextState._performSpellCheck` in `packages/flutter/lib/src/widgets/editable_text.dart`, then run the race test with the wait removed.

## 29. material_ui: a `Scaffold` whose drawer is removed while open still thinks it is open

- Issue / waiting on: none filed yet • Found: 2026-11-18 • Flutter: 3.50.0, material_ui 1.11.0 (the `Scaffold` the app uses)
- Symptom: every top-level screen passes `drawer: globalNav ? null : const AppDrawer()`. Unfolding a foldable (or widening a window) with the drawer out crosses 600, which removes the drawer; folding back brought it back already open (docs/foldables.md).
- Root cause: `ScaffoldState._drawerOpened` is only reset by the drawer's own close animation; removing the `drawer:` disposes the `DrawerController` without resetting it, `closeDrawer()` is a no-op while there is no drawer, and the next `DrawerController` is built from the stale `true`.
- Commit ref: f32d10d6
- Change(s):
  - `lib/ui/core/widgets/stale_drawer_guard.dart` — **MUST-REVERT**: notes a drawer disposed while its Scaffold says open, and closes the drawer that comes back (it animates shut rather than snapping).
  - `lib/ui/features/shell/widgets/app_drawer.dart` — **MUST-REVERT**: wraps the `Drawer` in `StaleDrawerGuard`.
  - `test/ui/core/widgets/stale_drawer_guard_test.dart` — **MUST-REVERT** the "without the guard the drawer comes back open (the bug)" case; **KEEP** "with the guard it comes back closed" (rewritten without the guard) and "a drawer the user opens normally stays open".
- Revert: drop the `StaleDrawerGuard` wrapper in `AppDrawer`, delete the widget and the "without the guard" case, and run the "comes back closed" case against a bare drawer.
- Recheck trigger: any Flutter or material_ui bump — run `stale_drawer_guard_test`; the "without the guard" case fails once the `Scaffold` resets itself.

## 30. Flutter Linux engine: the software renderer starts Impeller anyway, and the first frame aborts

- Issue / waiting on: [flutter/flutter#196905](https://github.com/flutter/flutter/issues/196905) (open; reproduced on a stock `flutter create` app, 3.50.0 release, and still in `master`; also seen as a side note in flutter#191775) • Found: 2026-11-18 (forum thread 23658, post 6: `FLUTTER_LINUX_RENDERER=software` on 5.1.30, NVIDIA, Flatpak, KDE Wayland) • Flutter: 3.50.0
- Symptom: with `FLUTTER_LINUX_RENDERER=software` the app aborts on launch with `Impeller DlText cannot be drawn to a Skia canvas`. 5.1.31 avoided it only where the runner itself picked software (its NVIDIA workaround for flutter/flutter#195885, removed with the move to Flutter 3.50.1, which fixed that compositor bug); a user who set the variable by hand, on any GPU, still hit it.
- Root cause: `fl_engine_new_full` reads `FLUTTER_LINUX_RENDERER` and picks the software backing store, but the engine's command line is built from `fl_dart_project_get_enable_impeller` alone (`TRUE` by default), so `--enable-impeller` goes out with a renderer that only Skia can draw into. `FLUTTER_ENGINE_SWITCHES` is compiled out of release builds, so a user has no switch of their own to turn Impeller off.
- Commit ref: (this change)
- Change(s):
  - `linux/runner/my_application.cc` — **MUST-REVERT** (harmless to keep): `match_impeller_to_renderer()` runs before `fl_view_new` and turns Impeller off whenever `FLUTTER_LINUX_RENDERER` is `software`, whoever set it.
- Revert: delete `match_impeller_to_renderer` and its call once the engine stops passing `--enable-impeller` with the software renderer.
- Recheck trigger: any Flutter bump. Read `fl_engine_new_full` and the switch list in `fl_engine_start` (`engine/src/flutter/shell/platform/linux/fl_engine.cc`): if `kSoftware` already forces Impeller off, revert.

## 31. Flutter: an `OverlayPortal` in a parked keep-alive row is never laid out but still hit-tested

- Issue / waiting on: [flutter/flutter#193566](https://github.com/flutter/flutter/issues/193566) (open, P2; reproduced on 3.47 and on our 3.50.0). The hit-test guard in [flutter#193673](https://github.com/flutter/flutter/pull/193673) was approved and then dropped on 2026-11-19: the framework team will fix parked keep-alive subtrees at the `RenderObject` level under [flutter#182403](https://github.com/flutter/flutter/issues/182403), which needs a design doc first, so expect it to take a while • Found: 2026-11-19 (Sentry FLUTTER-ADMIN-1F, Windows 5.1.30: 61 hit-test errors in one second while a user was creating a quote) • Flutter: 3.50.0
- Symptom: the app stops reacting to the mouse. Every pointer event throws `Null check operator used on a null value` in `RenderBox.hitTest` (release) / `Cannot hit test a render box that has never been laid out` (debug), under `_RenderTheaterMixin.hitTestChildren`.
- Root cause: a lazy list parks a row that asks to be kept alive (a hovered `InkWell`, a focused text field) when one frame scrolls it past the cache extent, without laying it out. If the row showed a `Tooltip` (any `OverlayPortal`) in that frame, the new `_RenderDeferredLayoutBox` is laid out only through its surrogate inside the parked row, so it never gets a size, and the `Overlay` hit-tests it anyway. A row that is a relayout boundary (a fixed `itemExtent`) is still laid out from the dirty list and is safe.
- Commit ref: (this change)
- Change(s):
  - `addAutomaticKeepAlives: false` on ~60 lazy lists across `lib/` — **KEEP**: none of them hold state that must outlive scrolling, so disposing a row is what they want anyway.
  - `test/lint/lazy_list_keep_alives_test.dart` — **KEEP**: every `ListView` / `SliverList` / `SliverChild*Delegate` decides (off, a fixed extent, or `// lint: allow-keep-alives <reason>`).
  - `test/ui/core/list/lazy_list_keep_alive_freeze_test.dart` — **MUST-REVERT** the "with keep-alives on, the parked row breaks hit-testing" case (it asserts the bug); **KEEP** the other two.
- Revert: when the framework skips or lays out a deferred child whose surrogate is parked, drop that one test case. The opt-outs and the lint can stay; the `// lint: allow-keep-alives` sites could then drop their markers.
- Recheck trigger: any Flutter bump — run `lazy_list_keep_alive_freeze_test`; its first case fails once #193566 is fixed.

## 32. fl_chart: a touch on the first frame of a bar chart's transition indexes the new data with the old bar positions

- Issue / waiting on: none filed yet • Found: 2026-11-28 (Sentry FLUTTER-ADMIN-1H, macOS 5.1.34: `RangeError (length): Invalid value: Not in inclusive range 0..10: 11` in `BarChartPainter.handleTouch`, a click on a report chart just after it re-ran) • fl_chart 1.3.0
- Symptom: a click or hover on a report's column chart right after a re-run that left fewer periods (or fewer comparison rods) throws a `RangeError` while handling the gesture.
- Root cause: `BarChartPainter.paint` caches `_groupBarsPosition` from the *animated* `data`, and `handleTouch` walks those positions while indexing `targetData.barGroups[i].barRods[j]`. On the first frame of a transition the animated data is the old data unchanged (`Tween.transform(0)` returns `begin`), so the old chart's extra bars index past the new data. The loop returns at the first bar under the pointer, so only a touch past the surviving bars reaches the bad index.
- Commit ref: (this change)
- Change(s):
  - `lib/ui/features/reports/widgets/charts/report_series_plot.dart` — **MUST-REVERT**: `_bars` keys the `BarChart` on `(n, comparisons.length)`, so a shape change mounts a fresh chart with nothing to animate from. A change of values alone still animates; a chart that gains periods remounts too, though only a loss can crash, so it drops that 250 ms transition.
  - `test/ui/features/reports/report_series_plot_test.dart` — **KEEP**: "a touch right after a period drops out does not throw" clicks where the dropped bar was, on the transition's first frame. It reproduces the crash without the key, and must keep passing once fl_chart is fixed.
- Revert: drop the `key:` on the `BarChart` in `_bars`, on the first fl_chart whose `handleTouch` reads positions and rods from the same data.
- Recheck trigger: any fl_chart bump — remove the key and run the test above.

## 33. Flutter: a menu taller than the screen

- Issue / waiting on: not filed. • Found: 2026-12-06 (beta feedback, iPhone) • Flutter: 3.50.1, `material_ui` 1.11.1
- Symptom: a long `⋮` menu on a notched phone cannot be scrolled to its end. A quote's Delete sat below the bottom of the screen.
- Root cause: `_MenuLayout.getConstraintsForChild` sizes the menu to the whole overlay less `reservedPadding` (8 a side by default), while `getPositionForChild` starts one too tall to fit at the safe area's top. The end is off screen by the notch's height, and scrolling moves the list inside that panel, not the panel.
- Commit ref: (this change)
- Change(s):
  - `lib/ui/core/widgets/back_dismissible_menu_anchor.dart` — **MUST-REVERT**: `reservedPadding` is the default 8 plus the window's padding and view insets (`MediaQueryData.fromView`: an anchor inside an `AppBar` sees a `MediaQuery` with the padding removed, so reading the context's reserved nothing for a bar's menu).
  - `test/ui/core/widgets/back_dismissible_menu_anchor_test.dart` — **KEEP**: a menu taller than the screen ends inside the safe area.
- Revert: drop the `reservedPadding:` argument and its constant; the test says whether upstream still needs it.
- Recheck trigger: each Flutter / `material_ui` bump.

## 34. Stripe Terminal: consumer rules keep whole third-party libraries

- Issue / waiting on: not filed with Stripe. Terminal 6.x already drops the `kotlin.**`, `okio.**`, `javax.**`, `dagger.**` and `com.squareup.**` blankets, but its Tap to Pay artifact still keeps `com.google.android.gms.**` and `com.google.android.play.**` whole. • Found: 2026-12-11 (Play Console: DEX optimization "Low", 13%) • Flutter: 3.50.2, Stripe Terminal 5.8.2 via `mek_stripe_terminal`
- Symptom: Play rates the store build's DEX optimization and obfuscation at 13%, below its 25% threshold, and warns it may limit visibility and publishing.
- Root cause: every `stripeterminal-*` AAR's consumer rules carry `-keep class kotlin.** { *; }` and the like, applied to the whole app; R8 cannot override a keep rule (`docs/android-code-shrinking.md`).
- Commit ref: (this change)
- Change(s):
  - `android/app/build.gradle.kts` — **MUST-REVERT**: `keepRules { ignoreFrom(...) }` on the release build type, `stripeTerminalModules`, `hasStripeTerminal` and the `FilterStripeTerminalRules` task that feeds R8 the filtered copy.
- Revert: delete those four pieces once the Stripe artifacts the app links no longer keep any of the dropped packages whole, then rebuild and re-measure (`docs/android-code-shrinking.md` § Stripe Terminal's consumer keep rules reach R8 only through the filtered copy built in `android/app/build.gradle.kts`).
- Recheck trigger: each `mek_stripe_terminal` / Stripe Terminal bump.

## 35. super_editor: a stylesheet rule's `maxWidth` (any key but `textStyle` / `padding`) never overrides an earlier rule

- Issue / waiting on: [super_editor#3208](https://github.com/Flutter-Bounty-Hunters/super_editor/issues/3208), fix PR [#3209](https://github.com/Flutter-Bounty-Hunters/super_editor/pull/3209) (merged to `main` 2026-12-21 as `374ec14`; not yet on `stable`, which the app pins, and `main` has diverged from it by 800+ commits) (`packages/super_editor/lib/src/default_editor/layout_single_column/_styler_shylesheet.dart`, `_mergeStyles`; still present on `main` 2026-12-13). ProseMirror document port planned (#2955), which may change this layer. • Found: 2026-12-13, pre-existing • super_editor: `8705fe9`
- Symptom: every notes field wider than ~664 px (desktop: Defaults, billing-doc notes, templates) drew its content centred at 640 px, tables included.
- Root cause: `_mergeStyles` merges `TextStyle` and `CascadingPadding` with the later rule winning, but for any other key keeps the *first* value: its comment says "Try to merge. If we can't, then overwrite", and there is no overwrite branch. The default stylesheet's all-block rule sets `maxWidth: 640`, so `MarkdownTextField`'s later `maxWidth: double.infinity` was ignored.
- Commit ref: the commit `git log --grep 'upstream-workarounds entry 35'` finds (a commit cannot carry its own hash; `git revert` of it drops the `addRulesBefore` rule and its test)
- Change(s):
  - `lib/ui/core/widgets/markdown_text_field.dart` `_buildStylesheet` — **MUST-REVERT**: an `addRulesBefore` rule setting `maxWidth: double.infinity` (wins under first-wins). The same key stays in the `addRulesAfter` rule (**KEEP**), which wins once upstream overwrites, so the fix can land upstream without breaking this.
- Revert: once the `stable` the app pins carries `374ec14` (or its cherry-pick), delete the `addRulesBefore` rule.
- Recheck trigger: a super_editor bump; check `_mergeStyles` for an `else` that overwrites.

## 36. iOS 26: Control Center draws no image for the extension's custom symbols

- Issue / waiting on: not filed (Feedback Assistant, Hillel) • Found: 2026-12-19 (device check 2, iPhone 16 Pro, iOS 26.6) • Xcode 26 SDK
- Symptom: the Task Timer Control showed no icon. SpringBoard logged `No image named 'ninja.doze' found in asset catalog` for `HomeWidgets.appex`, though `assetutil --info` on its `Assets.car` lists both symbols as Vector Glyph renditions.
- Root cause: unknown. A `Label { } icon: { Image(...) }` and a `Label(_:image:)` both failed; SF Symbols draw.
- Commit ref: (this change)
- Change(s):
  - `ios/HomeWidgets/Controls.swift` — **MUST-REVERT**: `TaskTimerControl` draws `play.fill` / `stop.fill` instead of the ninja. `ios/HomeWidgets/Symbols.xcassets` stays in the extension, unused, for the revert.
- Revert: `Label("Task Timer", image: value.mode == .running ? "ninja.awake" : "ninja.doze")`, then check Control Center and its edit mode on a device.
- Recheck trigger: each iOS major, or once the cause is found.

## 37. watchOS 26: a toolbar inside a vertical-page TabView's page draws every bottom-bar button as a circle

- Issue / waiting on: not filed (Feedback Assistant, Hillel) • Found: 2026-12-20 (watchOS 26.4 Simulator, 41 and 45 mm) • Xcode 26 SDK
- Symptom: on the watch's Still on it? and Just stopped pages, Keep going read "K…" and Undo "↶ …": each labelled bottom-bar button was squeezed to a circle. The same toolbar on a page outside a TabView, or on the TabView itself, sizes each button to its label.
- Root cause: unknown (the toolbar's item sizing inside `TabView` `.verticalPage`).
- Commit ref: (this change)
- Change(s):
  - `ios/InvoiceNinjaWatch/Views/RunningView.swift`, `IdleView.swift` — **MUST-REVERT**: `RunningPages` and `IdlePages` put page 0's bottom bar (`RunningCorner`, `StoppedCorner`) on the TabView, shown only while page 0 is selected; the page itself (`ownBar: false`) draws none.
  - `ios/InvoiceNinjaWatch/Views/WatchUI.swift` `CornerFit` — **KEEP**: which label fits is measured against the room the screen leaves, whatever the toolbar proposes.
- Revert: move the `ToolbarItemGroup(placement: .bottomBar)` back into `RunningPage` / `JustStoppedPage` (drop `ownBar`), then shoot `still` and `stopped` at 41 mm (`docs/watch-apps.md` § Every screen is rendered from the real views).
- Recheck trigger: each watchOS major.

## 38. super_editor: a mouse drag scrolls within 100 px of an edge, with no setting

- Issue / waiting on: a gutter parameter on `SuperEditor` / `SuperReader` (their `AutoScrollController` takes one, but they build it themselves). Not reported upstream yet. • Found: 2026-12-30 (beta feedback)
- Symptom: selecting text with the mouse in a notes field that is scrolled down pulls the text up from under the pointer; the two 100 px bands cover a 200 px field.
- Files:
  - `lib/ui/core/widgets/editor_scroll_controller.dart`: **MUST-REVERT**, with its use in `_EditorHost` (`markdown_text_field.dart`). It re-scales the steps the package's ticker makes through `jumpTo`.
  - `test/ui/core/widgets/editor_drag_scroll_test.dart`: **KEEP**: it states the behaviour, whoever provides it.
- Revert: pass a 20 px gutter to the editor and the reader, and drop the controller.
- Recheck trigger: any super_editor bump. A changed default gutter or speed also breaks the constants there, and the test fails.

## 39. Dart VM: an isolate killed while it attaches a finalizer crashes the process
- Issue / waiting on: [dart-lang/sdk#64897](https://github.com/dart-lang/sdk/issues/64897) (open; a fix is up for review as [CL 575960](https://dart-review.googlesource.com/c/sdk/+/575960)) • Found: 2026-12-30 • Flutter: 3.50.2
- Symptom: `EXC_BAD_ACCESS` at `0x7` in `NativeFinalizer::RunCallback`, under `Isolate::RunAndCleanupFinalizersOnShutdown`. It took `isolate_kill_test` down about once in twenty runs. In the app it could only happen on quit, when the VM kills drift's isolates and one is in the middle of preparing a statement. Sentry had no such event from 5.1.40 to 5.1.51, and the store is safe: a commit is durable or rolled back.
- Root cause: `attach` adds to a Dart set that counts a slot before it fills it. A kill between the two leaves an empty slot, which the shutdown code reads without checking.
- Not the crash `sqlite3` 3.9.2 fixed (FLUTTER-ADMIN-Q, FLUTTER-ADMIN-14): that one is inside `sqlite3_finalize`.
- Files:
  - `test/data/db/isolate_kill_test.dart`: **KEEP**: it prepares every statement before the kill can come, so it tests only `sqlite3`'s close. That shape still crashes `sqlite3` 3.7.1 within seconds and passed 5,592 kills on 3.9.3.
- Revert: nothing in the app; delete this entry.
- Recheck trigger: a Flutter bump whose Dart includes the fix, or a Sentry event with `RunAndCleanupFinalizersOnShutdown` in it.

## Considered but NOT tracked (permanent adaptations — do not revert)

These look workaround-shaped but are correct-forever (or inherent), not "waiting on an upstream fix". Listed so they aren't re-litigated:

- `lib/app/mdi_icons.dart` — Flutter 3.44 made `IconData` `final`; Material Design Icons are vendored as a TTF + plain `const IconData`. Permanent (CI guards re-adding `material_design_icons_flutter`).
- `Material(type: MaterialType.transparency)` ink-ancestor wraps (`lib/ui/core/detail/entity_detail_tabs.dart`, `lib/ui/core/list/master_detail_layout.dart`, `lib/ui/features/settings/widgets/form_section.dart`, …) — the correct, long-standing Flutter pattern so an `InkWell` has a surface to paint ink on.
- `lib/ui/core/utils/text_input_focus.dart` — walks the element tree because `EditableText` hosts its `focusNode` on an inner `Focus` widget; by-design Flutter behavior.
- `lib/utils/formatting.dart` `.999999` rounding nudge — corrects inherent binary-float accumulation, not a package bug.
- `lib/utils/legacy_html_markdown.dart` — folds HTML into markdown before super_editor deserializes a note field. Not a package bug: the React client edits `public_notes` / `terms` / `footer` with TinyMCE and the pre-v5 apps used Quill, so HTML is a permanent inbound shape for fields this app stores as markdown. (`markdown`'s `HtmlBlockSyntax` parses a block-level tag as raw HTML running to the next blank line and super_editor's block visitor drops raw text — so `<ul>` used to delete the list *and* everything after it, invoiceninja/app#107; and `InlineHtmlSyntax` isn't in the default inline set, so `<strong>` renders verbatim.) The adapter stays even if super_editor ever grows HTML support.
- `lib/ui/core/widgets/markdown_text_field.dart` scoped `Theme(primaryColor: t.accent)` around the editor sliver — super_editor's **documented default** for the mobile caret, drag handles and magnifier is `Theme.of(context).primaryColor`, and `buildInTheme` leaves that to Flutter, which derives it as `colorScheme.surface` in dark mode: the caret was painted in the field's own background colour (invoiceninja/app#108). Not a package bug and nothing to revert — any host that leaves `ThemeData.primaryColor` underived in a dark theme hits it. (The obvious-looking `DefaultCaretOverlayBuilder` override beside it is desktop-only; `primaryColor` is the one seam that also reaches the Android handles and `SuperReader`.) Scoped rather than set globally in `buildInTheme` for a concrete reason: `printing` is the only other dependency that reads `ThemeData.primaryColor`, and `PdfPreview` uses it as its action-bar background — the app mounts three of those and sets `actionBarTheme` nowhere, so a global accent would have turned that bar blue in dark mode.
- `onTapOutside: dismissPickerOnTapOutside(focusNode)` on every `RawAutocomplete` field (`lib/ui/core/widgets/picker_dismissal.dart`; call sites in `searchable_dropdown_field.dart`, `client_picker_field.dart`, `tag_picker_field.dart`, and both cells in `line_item_editor/line_item_table_desktop.dart`) — on **native** Android/iOS touch the options popover had no dismissal path whatsoever. `_canShowOptionsView` is `hasFocus && options.isNotEmpty`, so only a pick, a `DismissIntent` (Escape — a hardware keyboard) or focus loss closes it; `_EditableTextTapOutsideAction` deliberately does **not** unfocus for a `PointerDeviceKind.touch` event on android/iOS/fuchsia unless `kIsWeb`; and a list with anything in it has no way out (`_optionsFor` never returns empty, and the tax cell prepends a "none" row; the create-bearing pickers can go empty, but not by any route a user can aim for). The list stayed up until the user picked something or left the screen — invoiceninja/app#130, reported against Activity's User filter but true of all ~120 picker call sites. **Not tracked** because `onTapOutside` is the *designed* seam for exactly this, the SDK behaviour it replaces is intentional and won't be "fixed" (a soft keyboard must not close on a stray tap), and the hooks stay correct either way — off native touch they reproduce the SDK default verbatim. Safe because `RawAutocomplete` wraps both the field and the options overlay in `TextFieldTapRegion` (same default `groupId: EditableText`), so a tap on an option row is inside the group. Pinned by `test/lint/picker_popover_wiring_test.dart`. Distinct from entry 7 above, which is about *reopening* the same overlay.
- `BackDismissiblePickerOverlay` in the same file, mounted inside every `RawAutocomplete`'s `optionsViewBuilder` — the back half of the bullet above, and **not tracked for the same reason plus a stronger one**: `RawAutocomplete` has no back seam at all to wait on (`autocomplete.dart` and `editable_text.dart` contain no `PopScope`, `BackButtonListener` or `NavigatorPopHandler`), and a `ChildBackButtonDispatcher` *is* the designed way for a non-route overlay to be consulted before `Router` pops. On Android, back with a popover open ran `SystemBackGate` → `NavHistoryController.back()` and left the screen — or `SystemNavigator.pop()` and exited the app, on a session restored straight onto that screen (invoiceninja/app#134). `BackDismissibleOverlay` in the same file is the general form and carries the sharp edge: a mounted wrapper out-ranks **every** modal route above it, so a menu row that pushes a date picker must dismiss *before* it awaits (`FilterSuggestionMenu.onDismiss`, `segment_menu.dart`). Its two non-picker hosts are `token_search_field.dart`'s suggestion and segment menus, pinned by `test/lint/overlay_back_dismiss_test.dart`. `back_dismissible_menu_anchor.dart` does the same job for `MenuAnchor` and is likewise absent from this ledger for the same reason — nothing to revert if Flutter changes, since a `ChildBackButtonDispatcher` is the designed seam. Note entry 7's hoped-for imperative `showOptions()` / controller API would supply the *hide* half of this too; if it lands, revisit both together — but the back **routing** would still need a hook, so this one shrinks rather than disappears.
- "Embed Foundation Extensions" ordered **before** "Thin Binary" in the Runner target (`ios/Runner.xcodeproj/project.pbxproj`, invoiceninja/app#173) — Flutter's `xcode_backend.sh embed_and_thin` script phase declares no outputs, so an extension embedded after it gives Xcode's "Cycle inside Runner; building could produce unreliable results". Placing the embed phase ahead of it is the configuration Flutter's own app-extension guidance prescribes, not a bug awaiting a fix. Pinned by `test/lint/share_target_wiring_test.dart`; see `docs/sharing-files-into-the-app.md`.
- `apksigner sign --alignment-preserved` from build-tools 35.0.0 (`tools/fdroid_build.sh sign`) — build-tools ≥ 35 re-pads every APK entry by default, so the signed APK no longer matches F-Droid's unsigned rebuild and the copied signature never verifies (the apksigcopier README documents the cause). F-Droid's docs say to stay on build-tools 34, but 34 has no `--alignment-preserved` at all ("Unsupported option", checked). Preserving the alignment AGP produced is correct for a signature meant to be transplanted, so this is permanent, not a pin awaiting a fix. See `docs/fdroid.md` § Signing the F-Droid APK.
- clipboard-read-hang test technique (`test/ui/core/widgets/copyable_value_test.dart`) — `Clipboard.getData()` hangs under the widget-test fake-async zone; assert the `setData` channel call instead. A technique, nothing to revert.
- Capped transitive dependencies / `intl: any` (the comment block at the top of `pubspec.yaml`) — version ceilings imposed by upstreams (freezed/pdf/qr_flutter/SDK pins), not workarounds. The routine-bump recipe lives in `docs/setup.md` § Dependency updates.
- CI macOS integration suite — **decided, not a pending workaround**: the macOS-desktop integration suite is intentionally NOT run on CI and the diagnostic forensics step was removed (2026-06-14). A headless hosted `macos-26` runner has no Metal device (`MTLCreateSystemDefaultDevice()` nil → the app can't launch; `actions/runner-images#1779`, `flutter/flutter#118469`), and the earlier Metal-toolchain-install / Impeller-vs-Skia hardening was tried and removed as insufficient. The suite runs locally only — see `docs/integration-tests.md`. (Don't re-add it to CI without a GPU-capable runner.)

## See also

- [`BACKEND.md`](../BACKEND.md) — **server-side** changes we're waiting on our backend partner for (web CORS `Idempotency-Key`, server-side idempotency dedup, company write-envelope completion, list filter/sort gaps). A separate category from third-party upstream; don't duplicate those here.
