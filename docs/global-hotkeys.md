# Global shortcuts

Companion to CLAUDE.md § Tasks layout view. Desktop-wide shortcuts that work while another app is in front (Tasks Release 2, area 4): "Start or stop the timer" and "Log time or start a timer". The rules are `lib/domain/hotkeys/global_hotkey.dart`; the registration and what a press does are `lib/app/global_hotkeys.dart` and `lib/app/menu_bar/menu_bar_timer_host.dart`; the card is `lib/ui/features/settings/widgets/global_hotkeys_section.dart`; the runners are `macos/Runner/NinjaGlobalHotkeys.swift`, `windows/runner/flutter_window.cpp` (+ `global_hotkey_keys.h`) and `linux/runner/running_copy*.{h,cc}`. The design is `~/.claude/plans/tasks-expenses/tasks-r2-design/` (area 4).

## A global shortcut is registered only through the system's documented API, and on Linux it is a command the user binds

**Mac.** Carbon `RegisterEventHotKey` on the application's event target. It needs no Accessibility permission, so the app asks nothing and nothing it does sits outside Apple's documented APIs (the review rule in `feedback_apple_review_safe`). A press arrives as `kEventHotKeyPressed` with our signature ('NJHK') and goes to Dart as `pressed` on `invoice_ninja/hotkeys`. The keys are ANSI key codes, positions on the keyboard, so the card records a Mac chord by the key's position (`PhysicalKeyboardKey`), named as on a US keyboard: on an AZERTY, QWERTZ or Dvorak layout the logical key would name another key than the one that fires. Windows registers the layout's own virtual key, so it records the logical key.

**Windows.** `RegisterHotKey` on the runner's window with `MOD_NOREPEAT`; `WM_HOTKEY` goes to Dart as `pressed`. The key and modifier mapping is `global_hotkey_keys.h`, plain C++ the native tests run (`native_tests/cpp`).

**Linux: the command path only, for now.** The app registers nothing; the card says "Your desktop doesn't let apps set shortcuts. Add one in your system's keyboard settings that runs:" and gives the command for the package in use (`linuxHotkeyCommand`): `flatpak run com.invoiceninja.InvoiceNinja --toggle-timer` for the Flatpak, `invoiceninja --toggle-timer` for the Snap (snapd puts the snap's app, named for the snap, on the PATH, and `snap/local/keyring-backend` passes arguments on with `exec "$@"`), the AppImage's own path (`APPIMAGE`), else the binary's path. `--log-time` likewise. A launch with either flag hands it to the copy already running over its running-copy socket (`running_copy.cc`: a third field after the screen and the token, which an older copy never reads), and exits; with no copy running, the app simply opens. The running copy runs the action, coming forward only for Log time.

- **Why not XGrabKey or the GlobalShortcuts portal (deferred).** Wayland is now the default session on GNOME and KDE, and XGrabKey does nothing there (it would only work under X11 or XWayland for keys sent to X clients). The XDG GlobalShortcuts portal needs a D-Bus session-handle flow (CreateSession, BindShortcuts, the Activated signal) whose availability and permissions differ between the Flatpak and Snap sandboxes and the desktops, and it can't be tested here. Both are for a later release.
- **The sandboxes.** The socket is `$XDG_DATA_HOME/com.invoiceninja.admin/show.sock` (`g_get_user_data_dir`), which inside a Flatpak is the app's own `~/.var/app/com.invoiceninja.InvoiceNinja/data` and inside a Snap its revision's `$SNAP_USER_DATA`: both copies of one package see the same file, so a second `flatpak run` or `invoiceninja` reaches the first with no new permission and no manifest change. **Not tested inside a real Flatpak or Snap from here** (no Linux machine in this session); it was reasoned from where each sandbox puts `XDG_DATA_HOME` and is to be checked on a Linux box before 5.1.47's notes promise it. No Flathub packaging was changed.

  **How to check it on a Linux machine** (each package, X11 and Wayland):
  1. Start the app from its launcher and sign in.
  2. In a terminal, run the card's command (`flatpak run com.invoiceninja.InvoiceNinja --toggle-timer`, or `invoiceninja --toggle-timer` for the Snap). It should return at once, without a second window; the timer of your last task starts, and the tray says "Started …" for five seconds.
  3. Run it again: the timer stops ("Stopped … · 0:01").
  4. Run `--log-time`: the window comes to the front with the timer panel's field focused.
  5. Quit the app and run `--toggle-timer`: the app opens and nothing is started (expected).
  6. Bind the command in the desktop's keyboard settings (GNOME: Settings → Keyboard → Custom Shortcuts) and press the keys: the same as step 2.

  A failure at step 2 that opens a second window, or the store-lock screen, means the second launch did not find the first's socket: compare `ls "$XDG_DATA_HOME/com.invoiceninja.admin"` inside both (`flatpak enter`, or `snap run --shell invoiceninja`).

## What a press does

- **Start or stop the timer** (default ⌃⌥⌘T on a Mac, Ctrl+Alt+Shift+T elsewhere): stops the user's newest running timer, or, with none running, starts their most recently worked task again (worked: a booking ahead is a plan, and starting it would claim it), through the same start and stop every other surface uses. Only the user's own tasks (`isOwnTimer`), synced, not invoiced, theirs to edit. Nothing changes behind the app lock: the window comes forward to unlock. What it did shows at the top of the menu bar's (or the tray's) menu for five seconds ("Stopped Homepage redesign · 1:12", `MenuBarTimer.showNotice`); no notification.
- **Log time or start a timer** (no default): brings the window forward and opens the timer panel with its quick entry field focused (`TimerPanelController.requestEntryFocus`).

## The card

Device Settings → Time Tracking → Global shortcuts, on the desktop only. Each action: its chord as key caps (or "Not set"), Record (then "Press the keys…", Esc cancels; a modifier alone waits for its key), Clear, and Reset when changed. A chord is checked by `globalHotkeyRejection` before it is saved (a real modifier; two with a letter or digit; none of the system's own chords; these rules are not the in-app shortcuts', which refuse every Alt chord and would refuse the defaults), and the runner's answer is the last word: one another app holds reads "Another app uses these keys. Try another." The choice is `DevicePrefKeys.globalHotkeys` (device scope: kept on a sign-out, like the in-app shortcuts).

## The menu teaches the shortcut

While Start or stop the timer is registered, the menu bar's Resume item shows its chord: on the Mac as the item's key equivalent (`NinjaMenuBarTimer.keyEquivalent`), on Windows in the row's time slot, which the tray menu draws after a tab as its accelerator column (`TrayState._shortcutLabel`; a tab in a title would be drawn as a space). The shortcut starts the very task Resume names (`MenuBarTimer.resumeTaskId`), and Resume skips bookings ahead as the shortcut does (`lastWorked`), so the chord drawn beside it is true. The state carries it as `resumeShortcut` (`GlobalHotkey.encode`), blank while locked or unregistered; Linux registers none, so shows none. Tests: `MenuBarTimerTests.testResumeShowsTheShortcut`, `tray_bridge_test`.

**The task open in its edit form is the form's.** Its timer is a draft until Save (invoiceninja/app#204), so Start or stop the timer neither stops nor starts it: with it the newest running timer, the window comes forward on it, as the menu's "Open to stop" does; and it is never the task started (`MenuBarTimer.editingTaskId`).

