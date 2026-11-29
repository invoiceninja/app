# Bottom-sheet safe area

Companion to CLAUDE.md § Design system (v2) (the bottom-sheet safe-area rule). Why a tall bottom sheet drew under the status bar, why a `SafeArea` inside it could not help, and what keeps every sheet below it.

## A scroll-controlled bottom sheet passes `useSafeArea: true`

**The symptom.** 5.1.36's Upgrade sheet on an iPhone, opened from Plan → Change Plan: the "Upgrade" title was drawn on top of the clock and the TestFlight back link, and the plan list ran up behind the status bar. The sheet already wrapped its body in a `SafeArea`.

**The mechanism** (Flutter 3.50.1, `packages/flutter/lib/src/material/bottom_sheet.dart`):

- `showModalBottomSheet` defaults to `useSafeArea: false`. In that mode `ModalBottomSheetRoute.buildPage` hands the sheet `MediaQuery.removePadding(context: context, removeTop: true, child: content)`, so every `SafeArea` inside the sheet reads a top inset of 0 and pays nothing at the top. The SDK's own doc on `useSafeArea` says so.
- A sheet that is **not** scroll-controlled is capped at `_kDefaultScrollControlDisabledMaxHeightRatio` (9/16 of the screen) and never reaches the status bar, so the default is harmless there.
- An `isScrollControlled: true` sheet may be as tall as the screen. A long list, a large text scale or the keyboard pushing the sheet up takes it under the status bar and the notch, with nothing left to stop it.

**The fix.** `useSafeArea: true` makes the route wrap the sheet in `SafeArea(bottom: false)`: the top, left and right insets are paid by the route (a landscape notch included), and they are removed from the sheet's `MediaQuery`. The **bottom** inset is still the sheet's own to pay, with `SafeArea(top: false)` around its content, which is what keeps a last button out of the home indicator or the Android gesture bar (`customize_menu_sheet.dart` measures that case). A `DraggableScrollableSheet` inside such a sheet sizes its fractions against the area below the status bar, which is what they should mean.

**What pins it.** `test/lint/sheet_safe_area_test.dart` fails on any `showModalBottomSheet` that passes an `isScrollControlled:` other than a literal `false` without `useSafeArea: true`. A sheet that really must draw edge to edge opts out with `// lint: allow-sheet-under-status-bar <reason>` on the call's line or the one above. When this landed, 32 of the 41 scroll-controlled sheets in `lib/` were missing it; the rest (`show_company_picker.dart`, `welcome_dialog.dart` and others) already passed it.

**Not covered here.** A full-screen `showDialog` keeps its own default `useSafeArea: true`. The command palette's deliberate `useSafeArea: false` (`command_palette.dart`) is a dialog, not a sheet, and owns its insets per branch.
