# Page transitions — how a page moves on, and what moves with it

Companion to CLAUDE.md § Design system (v2). The rule lives there; this doc carries what a frame-by-frame capture showed, the mechanism behind each fault, the shape that replaced it, and how to capture it again.

| Piece | File |
|---|---|
| The phone's list ⇄ record transition, the iOS edge swipe | `MasterDetailLayout._buildNarrow` and its `_narrow` controller, `lib/ui/core/list/master_detail_layout.dart` |
| The per-platform look (Cupertino / fade-forwards / fade) | `NarrowPaneStyle`, `NarrowPanePrimary`, `NarrowPaneSecondary` in `lib/ui/core/list/narrow_pane_transition.dart` |
| A page's last frame, after its widgets are gone | `LastFrameBoundary` in `lib/ui/core/widgets/last_frame_boundary.dart`, around the narrow shell in `scaffold_with_nav.dart` |
| A pane's record / create page moving itself only in a pane already open | `paneRoutePage(paneRoot: true)` → `_PaneRootPage` in `lib/app/router.dart`, `PaneArrivalScope` in `master_detail_layout.dart` |
| A settings page's push | `_SettingsPage` in `lib/ui/features/settings/settings_routes.dart` |
| The backdrop a fading page shows | `pageTransitionsTheme` in `lib/app/theme.dart` |

## A phone's list ⇄ record move is `MasterDetailLayout`'s one controller; on touch a pane's root page moves itself only in a pane already open

### What the capture showed (December 2026)

Every frame of each transition, iOS and Android, at 390 × 844:

| Moment | Before |
|---|---|
| List → record | The list went off stage on the tap's first frame. Two or three frames of empty page, then the record slid in over nothing — the list never moved. |
| Record → list (`←`, Android back, any `go`) | A cut. No frame in between. |
| iOS edge swipe on a record | Nothing at all. |
| Any Android push or pop | Faded through **white** for 450 ms, then snapped to the cream page colour on the last frame. |
| Settings drill-down | Its own ease-out slide of the new page, over an index that did not move, on a different curve and clock from every other push; no iOS swipe back. |
| Tablet (touch, slide-over pane) | Two slides at once: the pane's 220 ms ease-out, and inside it the record's own 500 ms Cupertino push. |
| Desktop `/new` | The same doubling: the pane's slide plus the platform push (Cupertino on macOS, zoom on Windows). |

### Why

The list and the record are not two pages of one Navigator. The list is `MasterDetailLayout`'s own child; the record is the only page of the entity `ShellRoute`'s Navigator, beside it. Because the app navigates with `go()`, `/clients` and `/clients/:id` are *siblings* (`buildEntityRouteBlock`), so that Navigator never holds a page below the record:

- The record's push played **inside** the pane, over the pane's own empty `bg` — and the layout had already taken the list off stage, because nothing told it a transition was running.
- On the way back, `hasPane` turned false and the pane went straight into the hidden host. Whatever the Navigator animated, it animated off stage.
- `CupertinoPageRoute`'s back swipe is enabled only when the route is not first. The record always is.
- `FadeForwardsPageTransitionsBuilder` and `ZoomPageTransitionsBuilder` paint `backgroundColor ?? colorScheme.surface` behind the page being covered while it fades. `colorScheme.surface` is `InTheme.surface`, the white of a card; the pages are `InTheme.bg`.
- A settings route was a `CustomTransitionPage`, which is not a `MaterialRouteTransitionMixin` route, so the page under it was never told to move — and the slide it played was not the platform's.

### The shape now

**One controller, two pages.** `_narrow` runs 0 (list) → 1 (record). The record is wrapped in `NarrowPanePrimary` and the list in `NarrowPaneSecondary`, both reading `_narrow`, so the list and the record cannot drift apart. They replay the platform's own transition with Flutter's own widgets — `CupertinoPageTransition` on iOS (the record slides in over a third-width parallax of the list under the edge shadow), `FadeForwardsPageTransitionsBuilder.buildTransitions(null, …)` on Android — at the platform's own length (500 ms / 450 ms), the same as the editor's push inside the pane. A pointer in a narrow window gets the wide pane's 90 ms fade in and 120 ms fade out.

**The record's page moves itself only in a pane already open.** `/:id` and `/new` are always the pane Navigator's root page (`_PaneRootPage`, from `paneRoutePage(paneRoot: true)`). On touch, when one arrives *with* the pane — the phone's `_narrow` or the tablet's `_slide` running forward, or the pane opening this frame under reduced motion or in a fold split — `PaneArrivalScope` says so, and the route takes no duration and holds its own animation at complete. The layout carries it in. Zero duration, not merely a held animation, because a push whose animation starts at 0 is built off stage for a frame; under reduced motion that was a blank frame. When it *replaces* another root page in a pane already open (a create form landing on its saved record, a record's "New" form), it is the platform's push, as it was before. Either way it stays a `MaterialRouteTransitionMixin` page underneath, so an editor pushed over it still parallaxes it (iOS) or fades it out (Android). A first cut used `NoTransitionPage`, which ignores the covering animation as well: the frames showed the record frozen while the editor faded in over it, the two pages' text overlapping. The editor (`/:id/edit`) is a real push and keeps the platform's. With a pointer, every pane page fades in 90 ms (`/new` used to take the platform push).

**A root page paints its own page colour.** Nothing in a record or create form paints a background; the pane's `bg` sits *behind* its Navigator. So a root page pushed over another (a create form landing on its saved record) was see-through. The frames showed the record's header drawn over the form's Save button for the whole push, before and after the first round of fixes. `paneRoutePage(paneRoot: true)` wraps the page in `_OpaquePanePage`, a `Material(color: bg)`, as the editor route already was. On Android, fade-forwards still overlaps the two pages for roughly the first 100 ms, because the old page fades out over the first quarter while the new one fades in from the start. That is the platform's own transition, not a missing surface.

**What sits under an opening record.** From this list: the live list, painted until the record is in place, then off stage. From another branch (a dashboard row, a client's invoice): `LastFrameBoundary.captureAncestor` — the last frame of the screen the user left, read from the boundary `ScaffoldWithNav` puts around the narrow shell. A layout that was off stage at its last build (`TickerMode`) was a hidden branch, so a record appearing as it returns was opened from elsewhere. A branch coming back to the record it was left on does not move (the drawer).

**What goes away on close.** By the time the URL says "list", go_router has torn the record down, so `_closeNarrow` reads the pane's `LastFrameBoundary` — the layer still holds last frame's pixels — and slides that image away over the live list. This is why every close animates, whatever started it: the pane `←`, Android back (`SystemBackGate` → `history.back()` → `go`), a deep link. A close while off stage (a company switch) snaps.

`LastFrameBoundary` is a `RenderRepaintBoundary` that reads its retained `layer` with `OffsetLayer.toImageSync` without `toImageSync`'s `!debugNeedsPaint` assert. A pending repaint is exactly when it is called; the layer is not replaced until the next paint. The image is disposed one frame after the widget drawing it goes. A renderer that cannot rasterise a layer synchronously returns null, and the move becomes a cut.

**The iOS edge swipe.** A `Listener` over the start edge (`max(safe inset, 20)`, Flutter's width) feeds a `HorizontalDragGestureRecognizer` only while the record is the pane's only page — on an editor, the pane Navigator has the record to swipe back to and runs Flutter's own swipe. The drag drives `_narrow` linearly. Release uses Flutter's rule (`_CupertinoBackGestureController.dragEnd`): a fling of at least one width per second decides by direction, otherwise past halfway closes, with a 350 ms `fastEaseInToSlowEaseOut` settle. A committed swipe finishes sliding the live record out and *then* navigates, as the wide pane's `_closePaneAnimated` does, so the URL never changes under a page that might still come back. A create form with unsaved work springs back and its discard prompt decides.

**Settings.** `_SettingsPage` is a `PageRoute` with `MaterialRouteTransitionMixin` whose `buildTransitions` returns the child on a wide window and the theme's platform transition otherwise. iOS gets the parallax and the edge swipe; Android gets fade-forwards.

**The backdrop.** `buildInTheme` sets `pageTransitionsTheme` to the platform defaults with `fallbackColor` / `backgroundColor: tokens.bg`.

| | iOS | Android | Pointer, narrow window | Reduced motion |
|---|---|---|---|---|
| list → record | Cupertino, 500 ms | fade-forwards, 450 ms | 90 ms fade | cut |
| record → list | Cupertino reverse | fade-forwards reverse | 120 ms fade | cut |
| edge swipe | tracks the finger | — (system back) | — | — |

### What is still a cut

Opening a record or a create form from *another* branch used to be a cut too: the new branch's Navigator puts up its first page without a transition. A capture of the flow "new client → Save → New invoice → Save → Enter payment → Save" showed it at both cross-branch steps. Those now slide in over the frozen frame (above).

- **Back to another branch.** `←` goes *up* to the record's own list, which animates. History back from a record opened off the dashboard switches branch, and a branch switch does not animate. Doing it would take a shell-level transition that knows the history direction.

### Capturing it frame by frame

The capture that found all of this was a throwaway widget test, not a screen recording. It mounts the real `buildEntityRouteBlock`, `MasterDetailLayout`, `paneRoutePage` and `buildInTheme` inside a `StatefulShellRoute` under a `LastFrameBoundary`, with stand-in list and record screens. It runs under `TargetPlatformVariant` iOS / Android / macOS, steps `tester.pump(16.667 ms)` until no frame is scheduled, and saves each frame with `captureImage(find.byType(MaterialApp))` → `toByteData(png)` inside `tester.runAsync`. A short PIL script then lays the frames out as contact sheets. Five things make the frames honest:

- Load the bundled fonts with a `FontLoader`, as `billing_doc_edit_tab_strip_width_test.dart` does, plus `MaterialIcons-Regular.otf` from the Flutter SDK's `bin/cache/artifacts/material_fonts/`. Without them every label is a black bar and every icon an empty box.
- `debugDisableShadows = false` for the run (reset before the test ends), or the Cupertino edge shadow is a black stroke.
- `tester.view.physicalSize = logical * dpr` with `devicePixelRatio = dpr`, and a `FakeViewPadding` for the notch.
- A swipe needs timestamped pointer events (`createGesture`, `moveBy(…, timeStamp:)`, `up(timeStamp:)`). Without them the velocity tracker returns nonsense and the release looks like a flick back, for Flutter's own swipe too.
- Sample a background pixel across the frames to catch a colour flash. That is how the white backdrop showed up.

### Pinned by

- `test/ui/core/list/master_detail_layout_narrow_transition_test.dart` — the list painted under an opening record and off stage after; no second push inside the pane; the iOS parallax; a frozen frame over the list on any close (`go`, `←`); a frozen frame of the other branch under a cross-branch open; reduced motion cuts; the iOS swipe commits on a flick and springs back when held short; Android has no swipe.
- `test/app/pane_route_transitions_test.dart` — a root page outside an arriving pane is the platform push on touch, fades with a pointer, and paints its own `bg`.
- `master_detail_layout_narrow_transition_test.dart` also pins that an editor pushed over a record still moves the record.
- `test/ui/features/settings/settings_routes_test.dart` — the settings push parallaxes and swipes back on narrow iOS and is still on wide.
