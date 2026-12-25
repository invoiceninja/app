# Windows hang reports

Companion to CLAUDE.md § Diagnostics log. CLAUDE.md carries the one rule; this doc carries why a Windows freeze needs its own reporting, how the runner notices one, what it writes, how Dart sends it, and how to check it on a real Windows machine.

## A Windows freeze reports itself (native watchdog, child-process minidump), sent only under the crash-report opt-in

**The failure it exists for.** A Windows 11 user on the Microsoft Store build (5.1.37, hosted) reported random freezes: nothing responds, the window can still be minimized, and once restored it is solid black. Sentry got nothing from Windows — no exception, no native crash. A freeze is not a crash: the Win32 message loop can stay alive while the Dart UI isolate is stuck in a loop or the raster thread is stalled in the GPU driver, so neither the Dart SDK nor sentry-native ever sees an event, and `sentry_flutter` has no app-hang detection on Windows (its ANR / app-hang integrations are Android and Apple only).

So the app watches itself:

```
Dart (root isolate)                         runner (windows/runner/hang_watchdog.cpp)
  Timer.periodic(1 s) ── ping {report,  ──▶  platform thread: Heartbeat() records it
                         framePending}       watchdog thread (500 ms tick):
                     ◀── true = a report         no ping for 12 s awake + on screen → "ui" hang
                         is ready                every ping says a frame is stuck 12 s → "raster" hang
                                                 → spawn InvoiceNinja.exe --in-hang-dump=<pid> <path>
                                                 → write hang-<utc>-<pid>.json beside the .dmp
next launch / on recovery:
  HangReportUploader ── captureAppHang ──▶ Sentry ("App hang (Windows)", .dmp attached)
```

| Piece | File |
|---|---|
| Heartbeat, frame-stall tracker, enable gate | `lib/app/hang_watchdog.dart` |
| Report pickup, event mapping, deletion | `lib/app/hang_reports.dart` |
| Wiring (after the first frame, `main.dart`) | `lib/app/hang_reporting.dart` |
| Sentry event + attachment | `packages/store_services/lib/src/crash_reporting.dart` → `captureAppHang` (the FOSS twin returns false) |
| Watchdog thread, dump writer, sidecar | `windows/runner/hang_watchdog.{h,cpp}`; the writer's entry is the first thing in `wWinMain` (`main.cpp`) |
| Tests | `test/app/hang_watchdog_test.dart`, `test/app/hang_reports_test.dart` |

### When it is a hang

- **12 s** (`HangDetector::kThresholdMs`, `windows/runner/hang_detector.h`, unit-tested in `native_tests/cpp`) of missing heartbeat — or of every heartbeat reporting a stuck frame — counted only while the window is **visible and not minimized** (`IsWindowVisible && !IsIconic`, neither of which sends the stuck window a message), the **input desktop is the user's own** (`OpenInputDesktop` names `Default`: not locked, not the UAC secure desktop) with no screensaver, and **no native debugger** is attached.
- **The clock is `QueryUnbiasedInterruptTime`**, which stops while the machine sleeps or hibernates, so a laptop closed for the night is not a 9-hour hang. A tick that took longer than 2 s (the watchdog itself starved, or suspended during a dump) counts as 2 s, never one jump over the threshold.
- **Armed by the first heartbeat.** The thread starts on the first `ping`, so a slow boot is never a hang and a build whose Dart side never pings runs no thread at all.
- **One report per episode.** Re-armed only once the heartbeat comes back (for a raster stall, once a heartbeat also says the frame got through).
- **Debug builds do not ping** (a paused breakpoint would be a hang) unless `IN_HANG_WATCHDOG=1` is set (`hangWatchdogEnabled`).

### Why there are two kinds

**`ui`** — the heartbeat stopped. Either the Dart UI isolate is busy (a sync loop, a giant decode) or the platform thread is (on Flutter's merged-thread Windows embedder these are the same thread). The sidecar's `messageLoopHung` (`IsHungAppWindow`: no message pumped for 5 s) tells the two apart, and `platformThreadCpuMs` against `cpuWindowMs` says whether that thread was spinning (near 100%) or waiting (near zero).

**`raster`** — the heartbeat carries on, because a stuck raster thread leaves Dart's timers running; only the screen stops changing. That is exactly the black-window symptom, so the heartbeat carries `framePending` from `FrameStallTracker`: a frame built for a vsync stamp (`currentSystemFrameTimeStamp`) with no `FrameTiming` whose `vsyncStart` covers it for 3 s. Matching by stamp, not by count, is what keeps a late timing batch for earlier frames from clearing a frame stuck behind them. A frame the engine discarded (a resize, a hidden window) never gets a timing, so while one is pending Dart forces a frame every 3 s — only while the app is not hidden — and a live raster thread answers it, clearing the flag; a stuck one cannot. The runner only counts `framePending` while heartbeats are arriving, and resets it after a `ui` episode, because once they stop the flag is stale.

### The dump is written by a child process, never in-process

`MiniDumpWriteDump` on its own process suspends every other thread while it reads them. If one of those threads holds a lock dbghelp needs — the process heap lock, the loader lock — the dump never finishes, the threads are never resumed, and a hang that would have cleared on its own becomes permanent. So the watchdog launches **this same exe** as `InvoiceNinja.exe --in-hang-dump=<pid> "<path>"`. `wWinMain` checks for that flag before anything else — before the single-instance check, which would otherwise forward the "launch" to the frozen window — opens the parent with `PROCESS_QUERY_INFORMATION | PROCESS_VM_READ`, writes the dump and exits. The parent waits up to 30 s and then gives up waiting, **but never kills the writer**: one killed mid-dump could leave the parent's threads suspended. dbghelp is loaded from System32 at run time (`LoadLibraryExW(..., LOAD_LIBRARY_SEARCH_SYSTEM32)`), so it is neither a startup import nor plantable beside the exe.

**Flags: `MiniDumpWithThreadInfo | MiniDumpWithUnloadedModules | MiniDumpIgnoreInaccessibleMemory`** on top of the normal dump — every thread's registers and stack, the module list, unloaded modules, and per-thread CPU times (spinning versus waiting). Expected at **1–4 MB** for this app's few dozen threads (an estimate until a real one is measured; the 10 MB attachment cap below has room either way). Deliberately *not* included:

| Left out | Why |
|---|---|
| `MiniDumpWithIndirectlyReferencedMemory` | Pulls in heap memory pointed at from the stacks — strings that can be client names, invoice text, tokens — and grows the file; it helps inspect variables, not find where a thread is stuck. |
| `MiniDumpWithProcessThreadData` | The PEB carries the environment block. |
| `MiniDumpWithHandleData` | Handle names include the paths of files the user opened. |
| Full memory | Hundreds of MB, and everything above. |

The GPU adapter list is read **once, when the watchdog thread starts**, while the process is healthy: a DXGI call during a GPU-driver hang could block on the same driver.

### What is written, and where

`%LOCALAPPDATA%\InvoiceNinja\hangs\` (beside the runner's `HKCU\Software\InvoiceNinja` window state; Dart asks the runner for it over `reportsDirectory`, so the two never disagree). Inside the MSIX package Windows redirects that path into the package's own `LocalCache` for reads and writes alike, and removes it on uninstall. Each report is `hang-<yyyymmdd-hhmmss UTC>-<pid>.json` plus `.dmp`; the runner keeps **at most five** (oldest pruned before each new one), and writes the sidecar through a temporary file and a rename, so Dart never reads half of one.

The sidecar, rewritten every 15 s while the hang lasts (so one the user ended by killing the app still says how long it went on):

| Field | Meaning |
|---|---|
| `kind` | `ui` or `raster` |
| `detectedAt`, `appVersion`, `pid`, `launchId` | when (UTC), which build (`FLUTTER_VERSION`), which process (`<pid>-<creation filetime>`, so a recycled pid is never mistaken for this launch) |
| `thresholdMs`, `stalledMs`, `durationMs`, `recovered` | how long before detection, how long in all, and whether it ended on its own |
| `messageLoopHung`, `windowMaximized`, `windowForeground`, `windowWidth`/`Height`, `windowDpi`, `monitorCount` | the window and display at detection |
| `cpuWindowMs`, `processCpuMs`, `platformThreadCpuMs`, `processors` | CPU since the last healthy heartbeat |
| `privateBytes`, `workingSetBytes`, `processUptimeMs` | memory, and how long the app had been running |
| `gpus` | up to four adapters: name, vendor / device id, video memory, user-mode driver version, `software` |
| `dump` / `dumpBytes`, or `dump: null` + `dumpError` | the dump's file name and size, or why there is none (`timeout`, `writer_exit_<n>`, `spawn_failed_<err>`, `stopped`) |

**Nothing is written without the opt-in.** Every `ping` carries `report`: crash reporting is running (a release build with a DSN) and the signed-in account has `report_errors` on (`sentryShouldSend`). A hang detected while it is false is not recorded at all — a memory dump is not written to disk for someone who never agreed to send one. `IN_HANG_WATCHDOG=1` forces it on, for reading reports on the machine.

### How a report reaches Sentry

`HangReportUploader.uploadPending` runs **10 s after the first frame** (an earlier run's reports) and **whenever a `ping` answers `true`** (a hang in this run has ended — the runner writes `recovered: true` first). It is unawaited, bounded at 2 minutes, single-flight (a call during a pass makes that pass look again), and catches everything. For each sidecar, oldest first:

1. A sidecar from **this launch** that has not recovered is skipped — the runner is still rewriting it.
2. While sending is not allowed (no DSN, no opt-in) nothing is read; a report older than **30 days** is deleted.
3. The event is `App hang (Windows)`, level `error` (or `fatal` when it never recovered — the user had to close the app), dated `detectedAt`, fingerprinted `['windows-app-hang', kind]` so each kind groups as one issue, tagged `hang_kind`, `hang_recovered`, `hang_dump`, `hang_app_version`, `message_loop_hung`, `window_maximized`, `monitor_count`, `gpu`, with the whole sidecar as the `app_hang` context. It goes through the same `beforeSend` gate and scrubber as every other event.
4. **The dump is attached only up to 10 MB** (`kMaxHangDumpBytes`): under the Sentry Dart SDK's own 20 MiB `maxAttachmentSize` (it drops a larger attachment silently) and far under a self-hosted Relay's 100 MB defaults. Larger, and the event still goes with `hang_dump: too_large`. It is a plain `event.attachment`, not `event.minidump`, so Sentry keeps the event's own title and grouping instead of reprocessing it as a native crash whose "crashed thread" would be the watchdog's.
5. `captureAppHang` returns true only for an id the server accepted. Then both files are deleted; otherwise the pass stops (offline, dropped, SDK not running) and everything waits for the next launch.

On self-hosted Sentry an attachment is downloadable by members whose role the organisation's **Attachments Access** setting allows; the event itself shows to everyone.

## A Windows crash reports itself the same way: the runner's crash filter writes a `crash-*` report, sent on the next start under the same opt-in

**Why.** The Microsoft Store's health page showed the new app crashing in 4.71% of sessions (December 2026, mostly 5.1.37) against 0.18% for the old app, and Sentry had none of it: a native crash kills the process before Dart can say anything. sentry_flutter's own native SDK (crashpad) is not the answer here. Its handler uploads straight from its own process, so the account's `report_errors` opt-in and the app's scrubber never see the event. Its default database is `.sentry-native` in the working directory too, which for an MSIX install is the read-only package folder.

- **The filter.** The `HangWatchdog` constructor installs a process-wide `SetUnhandledExceptionFilter` (once, after the engine and its plugins set theirs, and it chains to the previous one). Everything it needs, the exe path and the command line, is built at install, so a crash with a broken heap allocates nothing on the way.
- **Only under the opt-in.** The filter writes nothing unless the latest heartbeat said `report: true` (`g_crash_reports`). A crash before the first heartbeat, at boot, is not reported.
- **Out of process, as for a hang.** The crashing thread starts `InvoiceNinja.exe --in-crash-dump=<pid> <thread id> <EXCEPTION_POINTERS address>` and waits up to 20 s. The child reads the exception record out of the crashed process, finds the module the faulting address is in, and writes `crash-<utc>-<pid>.dmp` (with the crashing thread's context, `ClientPointers`) and the `.json` sidecar: `exceptionCode`, `module`, `moduleOffset`, `access` and `nearNull` for an access violation, `privateBytes`, `processUptimeMs`, the GPUs. The dump type is the hang dump's, with the same privacy limits.
- **Windows still gets it.** The filter returns what the previous filter returns, else `EXCEPTION_CONTINUE_SEARCH`, so Windows Error Reporting and the Store's crash numbers see every crash as before.
- **Fail-fast is not caught.** Heap corruption (`0xC0000374`) and `__fastfail` skip every exception filter; only a WER runtime-exception module could see them. The Store still counts them.
- **Sent as a minidump.** `HangReportUploader` picks up `crash-*` sidecars with the `hang-*` ones (a crash report is never "this launch's, still open"). The event is `App crash (Windows): <code> in <module>`, fingerprinted on the code and module, with the `app_crash` context. Its dump goes as Sentry's `event.minidump` attachment, so the server reads the crashing thread's stack from it. A hang's dump stays a plain attachment.
- **Checked in CI.** `tools/tray_smoke/check_windows_crash.ps1` (ci.yaml, after the tray check) runs the smoke build with `NINJA_CRASH_SMOKE=1`: it pings as an opted-in user, calls the C runtime's `strlen(NULL)` through `dart:ffi`, and the script fails unless a `crash-*` report names `0xC0000005` in `ucrtbase.dll`, a null read and a non-empty dump. A null read in Dart code itself (`Pointer.fromAddress(0).value`) is no test: on the first CI run it logged and the process kept running for two minutes, never reaching the filter, so the trigger is a native call, as the crashes it exists for are (a driver's, `sqlite3mc.dll`'s). `test/app/hang_reports_test.dart` covers the Dart side.

### Reading a dump

A Windows debugger (WinDbg: `~*k` for every thread's stack) or, on a Mac, rust-minidump: `cargo install minidump-stackwalk`, then `minidump-stackwalk --symbols-url https://msdl.microsoft.com/download/symbols hang.dmp`. Windows' own DLLs (`d3d11`, `dxgi`, `ntdll`, the GPU driver's user-mode DLL) symbolize from Microsoft's server. `flutter_windows.dll` needs the engine's symbols for the exact Flutter version. Dart frames live in `app.so`, which the Dart VM maps itself, so they show up as bare addresses outside any module. The thread to look at in a `raster` hang is the engine's raster thread, and in a `ui` hang the platform (main) thread and the `ui` thread. Thread names appear where the system dbghelp writes the thread-names stream.

### Checking it on a real Windows machine

The C++ was written without a Windows compiler. CI's `build-windows` job (`.github/workflows/ci.yaml`, a manual `workflow_dispatch` that can be run on any branch: `gh workflow run ci.yaml --ref <branch>`) is the compile gate; the Microsoft Store workflow is the only other Windows build.

1. Build a release (`flutter build windows --release`) or profile build — the watchdog does not run in debug — or run a debug build with `IN_HANG_WATCHDOG=1`.
2. Without a DSN or an opted-in account, set `IN_HANG_WATCHDOG=1` so reports are written anyway.
3. Open the Debug Panel (About → Debug Panel) and press **Simulate a 20-second freeze** (on its Options tab). The UI isolate spins for 20 s; after ~12 s a `.dmp` and `.json` appear in `%LOCALAPPDATA%\InvoiceNinja\hangs\` (inside the MSIX: `%LOCALAPPDATA%\Packages\<package family>\LocalCache\Local\InvoiceNinja\hangs\`), a short-lived second `InvoiceNinja.exe` shows in Task Manager while the dump is written, and after the freeze ends the sidecar reads `"recovered":true`.
4. With a DSN and the opt-in, the event arrives within a second of recovery and the files are deleted. Killing the app during the freeze instead leaves `"recovered":false`, sent at the next launch as `fatal`.
5. Minimize the window during a freeze and it is not counted until restored; lock the screen (Win+L) and it is not counted either.

A raster stall cannot be simulated from Dart; only a real one exercises that path. What is unverified until a Windows build runs: that it compiles under `/W4 /WX`, that the MSIX package can launch its own exe as the writer and open the parent, the dump's real size, and the GPU driver version reading.
