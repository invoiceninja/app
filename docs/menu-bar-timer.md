# The menu bar timer

Companion to CLAUDE.md § Architecture — at a glance. The running task's timer in the Mac's menu bar, Windows' taskbar and Linux's system tray (invoiceninja/invoiceninja#3142): what it shows, whose timers count, and why closing the window stops quitting the app. Windows and Linux differ only as their own sections say.

- `macos/Runner/NinjaMenuBarTimer.swift` draws the icon and the menu, and counts the time; `NinjaTaskPrompt.swift` asks what to time; `NinjaMenuToggle.swift` is a row that leaves the menu open; `NinjaMenuBarIcon.swift` draws the icon and `NinjaMenuBarMoves.swift` holds its moves.
- `lib/app/menu_bar/menu_bar_timer.dart` decides what is drawn and carries out what is chosen; `lib/domain/menu_bar/menu_bar_state.dart` builds the state it sends.
- `lib/app/menu_bar/menu_bar_timer_host.dart` connects that to the strings and the router. Only `main.dart` mounts it, on macOS, Windows and Linux.

They talk over `invoice_ninja/menu_bar_timer`: Dart sends one whole state (`update`), and the Mac sends back `stop`, `stopAll`, `start`, `view`, `newTask`, `refresh` and `removed`. Nothing is sent while a timer merely runs.

## The menu bar timer shows only the user's own timers

`isOwnTimer`: assigned to them, or unassigned and created by them. The home-screen widgets also count a task the user created for a teammate; here that would put a whole team's timers in an owner's menu bar, under a Stop.

## The icon appears with the first timer and leaves after a fortnight without one

`DevicePrefKeys.menuBarTimerUsedOn` holds the last day a timer ran. Someone who never tracks time never sees the icon; someone who does finds it there on Monday to start from. It goes on a sign-out, without `view_task` or the Tasks module, and when Device Settings → Appearance → Show Timer in Menu Bar is off. Dragging it off the menu bar with ⌘ turns that switch off. While automatic timesheets records, the icon stays whatever the switch says, and can't be dragged off (`docs/automatic-timesheets.md` § The recording indicator can't be hidden while recording).

## A menu bar choice is checked against the data, because the menu can be older

The menu is built as it opens and never changes under the pointer, so it can be out of date by the time of the click. Every choice carries its company, and a stop the start of the entry it was made about: a timer restarted on a phone since is left alone.

## A menu bar start stays in the background, or opens the app to ask

`TaskActions.startInBackground` writes only a plain start. A booking to claim, or a task that can't be started, returns false having written nothing, and the app comes forward on the record, where the question and the Undo live. **Switch To** starts the new task first and stops the old one only if that worked, so a switch that fails loses no time.

## A new task is named in a box under the icon, not in the app

New Task opens `NinjaTaskPrompt` ("What are you working on?"), and Return makes the task, already running (`TaskActions.createInBackground`). With the company's Auto Start Tasks on, the task is made and running as soon as New Task is clicked (`beginTask`), and the box only names it; Esc leaves it running, unnamed. It is a non-activating panel: it takes the keyboard without bringing the app forward, which would pull the user out of their work and reopen a window they had closed. It says which timer it will stop, and stops it only once the new task is saved. The form would not do: its timer is a draft until Save, so the menu bar couldn't show it.

## A task open in its edit form is stopped there

Its form holds the timer as a draft until Save (invoiceninja/app#204), so the menu shows Open Task to Stop instead, and Stop All leaves it out. It can't be started from the menu either: Save would write the form's older time log over the new entry.

## A locked app names nothing in the menu bar

Anyone can read a menu bar. While either lock is on (`AuthRepository.appLocked`) `buildMenuBarState` sends no task, client or project name. The clock and Stop stay: the soft lock counts only activity in the app, so an hour in another app would otherwise hide the timer mid-job.

## After a long sleep the menu bar offers to stop when the Mac slept

Asleep (system or display) for 30 minutes with a timer running, the bar adds a `?` and the menu offers **Stop at 6:12 PM (When Your Mac Slept)** and **Keep All Time**. The locked menu offers it too, since a lock is what most mornings open on. It never stops a timer by itself. A wake of under ten minutes counts as one sleep, so a lid bumped at 11 PM doesn't move the offer to 11 PM.

## Closing the window hides the app only while the icon shows

`windowShouldClose` hides the window and `applicationShouldTerminateAfterLastWindowClosed` answers no; without the icon, closing quits as it always did. The first time, a popover under the icon says where the app went. The Dock icon, the Window menu, the menu's Open Invoice Ninja, and anything that brings the app forward (a link, a widget, ⌘Tab) show it again. A full-screen window leaves full screen first, or it leaves an empty black space.

## The bar shows the time, to the second, and never a name or money

The bar is on every shared screen. The time ticks seconds, as a running timer does everywhere in the app: in hours and minutes it sat at 0:00 for its first minute and read as stuck. The hour stays (0:01:01, not 1:01): a ✓ 42:17 doesn't tick, and could be minutes or hours of somebody's bill.

## The menu's time totals are the user's own, exact, and never a verdict

Today, This Week, This Month and Last Month, each on or off under Show Totals (`DevicePrefKeys.menuBarTotals`); `lib/domain/menu_bar/time_totals.dart` works them out. They count every task of the user's own, archived and invoiced ones included, and not bookings.

**A total that isn't known is a dash, never a zero.** The cache holds only the tasks the user has browsed, so the totals need one read of the tasks that can hold time since the earliest of them began (`TaskRepository.fetchWorkedSince`; time can't be logged on a task without changing it, and a month's margin allows for time entered ahead). It is made once a launch and again every six hours, with the `/refresh` deltas between; a total whose tasks weren't read today isn't known. Today alone shows whatever this Mac has.

**Compare shows the earlier time itself, not how far ahead or behind.** "▼ 4:30" is a stock ticker about somebody's work; two times in a column compare at a glance, and a short week is only a smaller number. It is the earlier period up to this same point: last week by this weekday and time, last month by this day and time, and for today the same weekday last week, since a Monday and a Sunday aren't alike. Dart sends the earlier period's spans already moved into this one, so the menu goes on counting them with nothing sent.

## The totals are ticked with the menu left open, and Show Totals is above them

A click on a menu's own row always closes it, so each choice is a view (`NinjaMenuToggle`), which a menu leaves to handle its own clicks; by keyboard, Return still closes it. The totals change as they are ticked (`refreshTotals`), the one time an open menu does, because the pointer is in the submenu and nothing moves under it. Show Totals comes first because an open menu's highlight stays where it was while its row moves: with the totals above, ticking one left a different row highlighted.

## The time sits on the side the menu bar grows towards

Left of the icon, or right of it on a Mac in a right-to-left language. An item's far edge is fixed, so with the time on that side the icon jumped along every time it came or went, in the middle of its own animation.

## The menu bar icon is the logo at its own proportions, and moves only when something changes

Its shapes are traced from the logo, and 28 pt wide because at 23 the eyes close up; the circle is left out, since inside it the envelope would be 13 pt. The eyes are dark on every bar: on a dark one they are cut out of a solid envelope, and on a light one, where that would make them white, the envelope is drawn in lines and the eyes filled in. `drawIcon` follows the bar's own appearance, which the wallpaper decides, not the system's.

It acts with its flap: shut is the plain envelope (no timer), lifted is the logo's brow (a timer running), thrown back is wide-eyed. Every edge is cut back a little from the trace, because at this size the logo's own weight reads light.

Each event (a start, a switch, a stop, nodding off, the menu opening, the Mac having slept) has a cast of moves in `NinjaMenuBarMoves.swift`. `NinjaMenuBarCast.next(event, date, random)` picks one by tier, favourites most often and a few less than one time in a hundred, and none again until three others have played; some moments have moves of their own, such as the first start of the day. A `Move` plays once, in at most two and a half seconds, starts from wherever the last one had got to, and is skipped with Reduce Motion or Device Settings → Appearance → Animate the Icon off. The image is one size throughout, or the time beside it would shift. Nothing moves unless something has just happened.

## Windows and Linux play the ninja from a Dart port that the Swift checks

The Swift is the reference and the Dart follows it, number for number: a change to the icon or a move is made in the Swift, ported to `lib/app/menu_bar/ninja/`, and the references made again on a Mac with `tools/ninja_parity/make_references.sh`. `ninja_parity_test.dart` fails until all three are done, since the references carry the SHA-256 of both Swift files.

- `ninja_pose.dart` is `Pose`, `Ease`, `Key` and `Move`; `ninja_moves.dart` every move, key for key; `ninja_cast.dart` `NinjaMenuBarCast`, draw for draw. None of them draws, so the logic is tested without rendering.
- `ninja_icon_renderer.dart` is `image(_:darkBar:)`, shape for shape and in the same order, on a `dart:ui` canvas. `NinjaIconRenderer.render(pose, pixelSize, bar)` gives straight RGBA, `pixelSize` wide and 22/34 of that high, with one scale for both, so the proportions are the logo's. The floating timer will use it at about 37 px (100%) and 56 px (150%). A `NinjaDrawing` changes only what a tray needs (a square box, a drop, whole-pixel eyes and props); `NinjaDrawing.mac`, the default, is the Swift's drawing and what the parity test checks.
- `ninja_playback.dart` plays a move from wherever the icon was, as `play(_:)` and `frame()` do.
- `ninja_tray.dart` is the ninja at tray sizes: `NinjaTraySize`, `NinjaSizeVariants` (the animator's triage, by the move's name in the cast and the size), `NinjaTrayClip` (a move as twelve frames a second) and `NinjaTrayIcon` (a frame in the logo's disc). `lib/app/menu_bar/tray_ninja.dart` plays it on the Windows and Linux trays; the floating window is the next step.

`make_references.sh` compiles `tools/ninja_parity/main.swift` with the two Swift files and writes `test/fixtures/ninja_parity`: for every move (59 and `hello`, each from where it would start, and six caught part way through another), five frames on a dark bar, a light one and a dark one mirrored, at 56 px; its poses at seventeen moments; and 526 picks of a cast fed known random numbers. The test checks the poses to six places and every pick exactly. Swift's `Int.random(in: 0..<n, using:)` is the top 64 bits of `n` times the generator's next number, so an LCG whose top 53 bits are made odd gives the same draws in Dart, `(m * n) >> 53`, and never a redraw.

The frames are compared as masks, since Quartz and Skia smooth edges differently. Every pixel at least half solid in one must have one at least a quarter solid within a pixel in the other, which every frame meets. Strict IoU at half alpha is at least 0.75, and the worst are lines a pixel thin, where the two put the half mark a pixel apart: `posted`'s slot, and `airmail` and `crane` edge-on on a light bar, whose mean alpha differs by 0.098. Run the test with `NINJA_PARITY_SHEETS=<dir>` to see the Swift's frames over the Dart's.

What the port has to do that isn't in the Swift's own lines:

- **The reference is the drawing handler run straight into a bitmap.** An `NSImage` drawn into a bitmap is cached and resampled, half a pixel out and blurred, which first read as a fifth of every frame wrong.
- **Swift's `min` and `max` keep the first value when the second is NaN** (`swiftMin`, `swiftMax`); a key over 0 seconds divides by zero.
- **The compositing operation is part of the graphics state**, saved and restored with the clip, so the renderer keeps its own stack beside the canvas's.
- **Defaults differ:** NSBezierPath's miter limit is 10 and Flutter's 4, and Skia strokes a width of 0 as a hairline, where Quartz shows nothing.
- **`appendArc(from:to:radius:)` has no Flutter twin**, so the envelope's rounded corners are worked out as tangent points and an arc between them.

## The tray ninja is the Mac's drawing at the logo's proportions, drawn in Dart and handed over as pixels

The Windows and Linux icon is the logo: its black disc, and inside it the Mac's envelope, white, its eyes cut out so the disc shows through them, with a grey ring around the disc on a dark taskbar so it doesn't sink into it (Linux panels could be any colour, so they always get the ring). `NinjaTrayIcon.render` draws it with `NinjaIconRenderer`, the Mac's own drawing, so every frame and every rest pose come from one renderer, and a still icon is exactly a move's last frame (`ninja_tray_test.dart` checks it).

- **One scale both ways, never a stretch.** The envelope is half the icon's height in whole pixels (`NinjaTraySize.envelope`), 1.34 times the logo's own zoom, so its top and bottom edges fall on whole pixels and the disc crops its corners. The old `.ico` drawing stretched it 1.12 (24, 32 px) to 1.22 times (16, 20 px) tall, its eyes up to 1.3 times wide and its brow steeper: the animator's `proportion-check.png` laid it over the logo.
- **KDE's 22 px is a drawing of its own,** not the 24 scaled: an envelope of 11, half a pixel up (`NinjaTraySize.nudge`) so its edges stay on whole pixels, acting as 24 does.
- **The eyes are put on whole pixels** (`NinjaDrawing.pixelsPerPoint`): a whole number of pixels across, centred on the grid, and a shut eye is still a whole row. Without it the logo's 2.2 px eyes and 0.6 px brow merge into one band at 16 px, as the logo itself does resampled.
- **Smoothed greys are pushed towards black or white** (the animator's `crispenGreys`: fully at 16 and 20, half above), so a line a pixel thin reads as a line.
- **At 16 and 20 a thin prop is a whole pixel** (`NinjaDrawing.simpler`): a letter's writing is one dark line, not three merged into a grey bar; the slot, a barbell's bar and a sword's cut are one pixel; a barbell's plates two. At 24 the shell game's cups have no faces (`cupsWithoutEyes`).

On Windows `TrayHost.iconSpec` asks the runner for the small-icon size at the taskbar's scale (`SM_CXSMICON` for its DPI: 16, 20, 24, 28, 32 or 40), the taskbar's colour, and Windows' animation switch; the runner sends `iconSpec` again when any of those change (a scale or theme change, `TaskbarCreated`), and Dart redraws. A frame goes over as straight RGBA (`icon`), and `tray_timer.cpp` makes it an icon with a 32-bit top-down DIB section (BGRA, straight alpha) and an empty mask, `CreateIconIndirect`, and `NIM_MODIFY`; the previous one is destroyed once the taskbar has its copy, the runner's last at exit, so no `HICON` leaks. It answers whether the taskbar took it. Until the first frame, and if Dart can draw none, the bundled `.ico` for the mood shows; `TrayBridge` draws before it sends `tray`, so in practice it never does.

On Linux every frame is drawn at six sizes, largest first (`LinuxTrayHost.defaultSizes`: 48, 32, 24, 22, 20, 16): KDE's panel asks for 22 (44 at twice), Ubuntu's 16 (32 at twice), and a panel picks the nearest. Each is `IconPixmap` ARGB32, big-endian.

## A tray's frames go one at a time, the newest winning, and a panel is told of a new icon only once it has read the last

`TrayNinja` draws a frame at every size and hands them over, then the next; a frame asked for while one is being drawn or shown waits, and one asked for after it replaces it, so a slow taskbar or panel gets the newest frame and the last (the rest pose) always arrives (`tray_ninja_test.dart`). A drawing held for several frames is sent once. A frame that fails to draw is logged once and the icon keeps what it had.

On Linux, `NewIcon` makes the panel read all six pixmaps (about 20 KB). `IconThrottle` (`status_notifier.dart`) sends it only once the panel has read the icon it was last told of (a `Get` of `IconPixmap`, or `GetAll`), or a second on if it never does; whatever it reads is the newest. A panel twelve times a second behind would otherwise fall further behind with every frame.

On a Mac, the in-process bus `linux_tray_host_test.dart` runs on never delivers a message over about 8 KB (a 48 px pixmap alone is 9 KB), so its tray is drawn at 22 and 16 only; the six sizes are what a real session bus carries, as the bundled icons (64 to 24 px, about 30 KB) always have.

## In a tray the ninja moves only when something happens, as the animator's triage has each move at each size

The cues are the Mac's (`NinjaMenuBarTimer.swift`), in `TrayBridge`: a start (the first of the day by the clock since the app opened), a switch, a stop chosen from the menu (`stopped`; then awake for three seconds, then a nap), any other stop (a nap), nodding off, the menu opening (Windows asks for it as it opens; Linux's dbusmenu sends `opened`), a long sleep with a timer on (`slept`, as the rest goes `wary`), the icon appearing with a timer running, and Animate the Icon switched on (`hello`). `NinjaCast` picks the move, draw for draw as on the Mac. Between events it is still: no timer is shut, running is the brow, after a long sleep wary.

Every move plays at twelve frames a second with the tray's rules (`NinjaTrayClip.trayPose`, the animator's `trayPose`): no squash or stretch, so a crouch is the whole envelope dropping in whole pixels (40% of its height at most for `deflate`); hops, slides and sinks in whole pixels; below 32 px no tilt, a turn that would be edge-on (all black, a flash on the taskbar) skips to the nearest instant with a face or a back, and a smiling eye is a shut one; at 32 a tilt is 5 degrees at most. Moves are sampled from the Mac's, except the four the animator timed by hand from exposure sheets (`tray.swift`): `wake`, `spin`, `wink` and `doze`, a drawing and how many frames it is held, with an anticipation frame before each big change and the end held at least three frames.

`NinjaSizeVariants.of(name, pixels)` is the triage (`all-moves/triage.tsv`), by the triage's column (16, 20, 24 or 32; KDE's 22 and Windows' 28 follow 24, 40 and 48 follow 32): as is; simplified, with a `NinjaTrayTweak` (a prop drawn bigger, a tilt become a pixel of side-to-side or bob, a moved prop, a capped drop, the sword's halves a pixel apart) or a drawing rule above; or falling back to the event's own move (`bubble` to `doze` at 16, `crane` to `wink` at 16, `shells` to `spin`, `parkour` to `wake`, `disguise` to `notice` at 16 and 20, `child` to `notice` at 16). `ninja_tray_test.dart` holds the triage and checks every move at every column against it. Run it with `NINJA_TRAY_SHEETS=<dir>` for contact sheets of the frames as played at 16, 20, 22, 24 and 32.

Where this differs from the triage: `wake`, `spin` and `doze` are "as is" there, and `wink` at 32 too, but play the animator's hand-timed sheets, which are those moves drawn for the tray; and the hand-pixelled notes (`fireworks`' bursts, `disguise`'s blot at 24) are left to the renderer's whole-pixel rules.

## Animate the Icon and reduced motion keep the tray icon still, at the rest the same renderer draws

Device Settings → Appearance → Animate the Icon shows on every platform with a tray (`menu_bar_animations_help_tray` says what turns it off there). With it off, or the system asking for less motion (Windows' "Animation effects", `SPI_GETCLIENTAREAANIMATION`, sent with the icon spec; on Linux GTK's, which Flutter reports as `disableAnimations`), no move plays: the icon goes straight to the rest for the state, drawn as a moving one ends.

## The tray ninja is drawn with the window hidden, which CI proves on Windows

Closing the window hides it while a timer runs, and the icon goes on moving, so `dart:ui` has to draw (`Picture.toImageSync`, `Image.toByteData`) with no window on screen. Those go through the engine's raster thread and its own resource context, not the window's surface, so nothing in them waits for the window. `tools/tray_smoke/main.dart`, once it is told its window was closed, starts a second timer (a switch) and logs every frame that reached the icon (`ICON <size> opaque=<pixels> set`); `check_windows.ps1` fails unless at least five frames with the disc in them reached the icon while the window stayed hidden, and none failed. The smoke runner ignores Windows' animation switch, since a CI machine may have it off. Linux renders by the same engine path; there is no Linux tray check in CI, so `linux_tray_host_test.dart` plays a start through `TrayBridge` and `LinuxTrayHost` over a real bus, frame by frame to the rest, and `tools/tray_smoke` runs on Linux by hand. If drawing ever fails, the failure is logged once and the icon keeps its last frame.

## On Windows the timer is an icon by the clock, and Dart builds its menu


`MenuBarTimer` and the state it sends are the Mac's. In between, `TrayBridge` (`lib/app/menu_bar/tray_bridge.dart`) does what Swift does there: `TrayState` (`lib/domain/menu_bar/tray_menu.dart`) turns the state into rows, and the bridge notices the computer having slept. `windows/runner/tray_timer.cpp` only draws: Dart sends it `tray` (the icon's mood and what hovering says), a click asks for `menu`, and the row chosen comes back as `chosen`.

- **No time beside the icon.** Windows allows no text there, so hovering shows it. The menu's times are hours and minutes, since an open menu can't count and seconds that stand still read as a stopped timer.
- **Closing hides the window only while a timer runs**, where on the Mac it does whenever the icon shows: there is no Dock to come back from, and Windows tucks new icons under the ^ arrow. `WM_CLOSE` is caught before Flutter sees it; Quit posts the same `WM_CLOSE` with `quitting_` set, so Dart is still asked and unsaved edits are kept. The runner asks Dart itself (`WaitsToClose`): Flutter asks only when the app's last window closes, and counts hidden ones, of which there are always more (the icon's own; GDI+'s, which the pasteboard plugin starts), so on Windows it never had, and the last second of typing was lost.
- **If the icon goes while the window is hidden** (a sign-out, the setting switched off), the window comes back, or nothing would bring it.
- **New Task is named in the app** (`showNameTaskDialog`), not in a box of its own.
- **A menu is shown from a posted message, never from Dart's reply.** Dart runs on the same thread, and a menu runs until it is closed.
- **The icon's owner is a window of its own, never shown.** A menu's owner has to come to the front or a click elsewhere won't close it, and the app's window would come too. It can't be message-only: those miss `TaskbarCreated` (Explorer restarted and forgot every icon, or the display's scale changed and it kept them, so the icon is deleted before it is added) and the taskbar changing colour.
- **Sleep** is a 30-second timer that stood still for half an hour, or the display being off that long (`kDisplayState`). A computer that wakes with its screen off, for an update at 3 AM, is still asleep: the offer is from when the screen went off.

The icon is the ninja, drawn in Dart frame by frame (below). The `.ico` files `tools/tray_icons/make_icons.sh` drew (the old, stretched drawing) are only what shows if Dart has drawn nothing, which `TrayBridge` avoids by drawing the first frame before it sends `tray`. The window's title must stay `Invoice Ninja`: `main.cpp` finds the running copy by it, hidden or not.

`tools/tray_smoke` is the Windows build's crash test: `main.dart` is the runner and the tray with nothing else of the app, and `check_windows.ps1`, run by `ci.yaml`, opens its menu, closes its window, restarts Explorer under it and quits it. It also fails unless the ninja's frames reach the icon, with the window shown and with it hidden.


## On Linux the timer is in the system tray, over D-Bus, where there is one

As on Windows, with `TrayBridge` and `TrayState` between, and another `TrayHost` at the far end: `LinuxTrayHost` (`lib/app/menu_bar/linux_tray_host_io.dart`), in Dart throughout. `StatusNotifier` (`lib/data/services/status_notifier.dart`) is the icon and menu, as `org.kde.StatusNotifierItem` and `com.canonical.dbusmenu`; `linux/runner/my_application.cc` hides, shows and quits the window. No tray package: they bring native libraries, and this is two objects on a bus. `linux_tray_host_test.dart` runs it against a real one.

- **Not every desktop has a tray.** KDE, Xfce and Ubuntu do; plain GNOME needs the AppIndicator extension. Without one nothing shows, and closing the window quits as it always did (`keepRunning` is sent only once a tray has taken the icon). If the tray goes, a hidden window stays hidden: GNOME takes its own away each time the screen locks, and opening the app is the way back. It comes back when the app takes the icon away.
- **The time is beside the icon where the desktop does that** (Ubuntu's `XAyatanaLabel`), to the second, and in the tooltip everywhere. The menu has no column for times, so they follow the name.
- **A row's id is never used for another row.** A desktop keeps the menu it was given, so a click can be of an older one; it still means what it said. Where only the wording has changed (the times, each minute) the rows keep their ids; where the rows have, an open menu keeps its old ones until it closes, since desktops would move them under the pointer.
- **It registers by object path, at Ayatana's** (`/org/ayatana/NotificationItem/…`): a snap may own no bus name and use no other path. A Flatpak needs `--talk-name=org.kde.StatusNotifierWatcher`, which is added by hand (docs/flatpak.md); without it there is no tray.
- **Opening the app again brings the running copy forward** (`linux/runner/running_copy.cc`), which is also the way back to a hidden window; it used to stop at the "already running" screen. Over a socket beside the store, not GApplication's own uniqueness, which needs a bus name. The second copy passes on its activation token, or Wayland won't let the window come to the front, and which screen it is on: a copy running at the office isn't brought forward by one opened from home.
- **Sleep** is noticed by the timer that stood still, and not by the display going off.
