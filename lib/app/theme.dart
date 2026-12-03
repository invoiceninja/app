import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoPageTransitionsBuilder;
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';

/// External URLs the login screen needs.
const String kStatusUrl = 'https://status.invoiceninja.com';

/// The documentation site's root — React's login links here too. Not
/// `…/docs`: that base 404s.
const String kDocsUrl = 'https://invoiceninja.github.io';

/// Hosted React, "Invoice Ninja Web" on the invoicing.co landing page
/// (docs/web-deploy.md § Going live).
const String kHostedReactUrl = 'https://app.invoicing.co';

/// The invoicing.co landing page: both web apps, then every native app.
const String kHostedLandingUrl = 'https://invoicing.co';

/// Builds the v2 design-system [ThemeData] for the given palette.
///
/// All variants share radii, spacing, and Inter Tight typography; the
/// colors come from the [InTheme] argument and are attached as a
/// `ThemeExtension` so widgets can read them via `context.inTheme.<name>`.
/// Brightness is derived from the tokens so this stays a pure function of
/// the palette — callers don't need to keep brightness in sync.
///
/// [accentOverride] swaps the palette's default `accent` (and re-derives
/// `accentSoft` / `accentInk` from it) so a per-(company, user) preference
/// can override the v2 blue without forking the whole palette. See
/// [AccentColorController].
///
/// The override is the user's own pick, so it can be any colour — white
/// included — and so can a custom surface (`CustomToken.surface`). Whichever
/// accent is in force is floored at [kAccentSurfaceContrastFloor] against the
/// surface (see [withMinContrast]), and everything drawn on a filled accent
/// takes [InTheme.onAccent], never a hardcoded white (docs/accent-colour.md).
/// A stock preset clears every floor, so it comes back untouched.
///
/// [pointerScrollbars] (default: not a touch platform, `Env.isTouchPrimary`)
/// adds [pointerScrollbarTheme]; a touch platform keeps Material's scroll bar.
ThemeData buildInTheme(
  InTheme baseTokens, {
  Color? accentOverride,
  bool? pointerScrollbars,
}) {
  final accent = withMinContrast(
    accentOverride ?? baseTokens.accent,
    baseTokens.surface,
    kAccentSurfaceContrastFloor,
  );
  final tokens = accentOverride == null && accent == baseTokens.accent
      // The preset's own hand-tuned `accentSoft` / `accentInk` stay; only a
      // custom surface could have made the ink unreadable.
      ? baseTokens.copyWith(
          accentInk: withMinContrast(
            baseTokens.accentInk,
            baseTokens.surface,
            kAccentInkContrastFloor,
          ),
        )
      : baseTokens.copyWith(
          accent: accent,
          accentSoft: _deriveAccentSoft(accent, baseTokens),
          accentInk: _deriveAccentInk(accent, baseTokens),
        );
  final brightness = tokens.brightness;

  final colorScheme = ColorScheme(
    brightness: brightness,
    primary: tokens.accent,
    onPrimary: tokens.onAccent,
    secondary: tokens.ink,
    onSecondary: tokens.surface,
    tertiary: tokens.accentLime,
    onTertiary: tokens.ink,
    error: tokens.overdue,
    onError: Colors.white,
    // Soft error surface — matches how the app renders every other error
    // banner (`SaveFailedBanner`: `overdueSoft` ground, `overdue` accent).
    // Left unset, `errorContainer` falls back to `error` itself, so the
    // settings load-failure banner painted as white-on-saturated-red.
    errorContainer: tokens.overdueSoft,
    onErrorContainer: tokens.overdue,
    surface: tokens.surface,
    onSurface: tokens.ink,
    // Unset, this falls back to `onSurface` — so every "muted subtitle" that
    // asks for `onSurfaceVariant` rendered at full title brightness and the
    // hierarchy silently collapsed (13 sites, worst on dark where `ink` is
    // near-white).
    onSurfaceVariant: tokens.ink2,
    // The container ramp all falls back to `surface` when unset, which makes
    // a raised card invisible: `_StarterCard` asks for `surfaceContainerHigh`
    // and got #0E0E0E on the #000000 dark-Carbon background.
    surfaceContainerLowest: tokens.bg,
    surfaceContainerLow: tokens.surface,
    surfaceContainer: tokens.surfaceAlt,
    surfaceContainerHigh: tokens.surfaceAlt,
    surfaceContainerHighest: tokens.surfaceAlt,
    outline: tokens.border,
    outlineVariant: tokens.borderStrong,
  );

  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: tokens.bg,
    canvasColor: tokens.bg,
    dividerColor: tokens.border,
    extensions: [tokens],
    // The platform defaults, with the backdrop a fading page shows through
    // set to the page colour. Unset it is `colorScheme.surface` — the white
    // of a card, not the `bg` of a page — so every Android push and pop
    // flashed white for 450 ms and snapped back to `bg` on its last frame
    // (docs/page-transitions.md).
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        TargetPlatform.android: PredictiveBackPageTransitionsBuilder(
          fallbackColor: tokens.bg,
        ),
        TargetPlatform.iOS: const CupertinoPageTransitionsBuilder(),
        TargetPlatform.macOS: const CupertinoPageTransitionsBuilder(),
        TargetPlatform.windows: ZoomPageTransitionsBuilder(
          backgroundColor: tokens.bg,
        ),
        TargetPlatform.linux: ZoomPageTransitionsBuilder(
          backgroundColor: tokens.bg,
        ),
      },
    ),
  );

  // The v2 design system specifies Geist as the primary sans, with Inter
  // Tight as its declared fallback. Geist isn't bundled, so we use Inter
  // Tight — same geometric-humanist family — shipped as a bundled asset font
  // ([kSansFontFamily], see pubspec `fonts:`) so it loads from our own origin
  // instead of fetching from fonts.gstatic.com at runtime. The variable
  // font's `wght` axis is driven by each text style's `fontWeight`.
  final textTheme = base.textTheme.apply(
    fontFamily: kSansFontFamily,
    fontFamilyFallback: kScriptFallbackFonts,
    bodyColor: tokens.ink,
    displayColor: tokens.ink,
  );

  return base.copyWith(
    textTheme: textTheme,
    primaryTextTheme: textTheme,

    // Flat header app-wide: kill M3's "scrolled under" tint so an AppBar
    // never changes color when content scrolls beneath it. `surfaceTint`
    // transparent + zero scrolled-under/base elevation keeps the bar a
    // constant, flat color. `centerTitle: false` pins left-aligned titles
    // on every platform — without it macOS/iOS center the title whenever an
    // AppBar has fewer than 2 actions, so action-less screens (Reports,
    // Settings, Outbox) drifted out of line with the action-bearing list
    // screens. (Per-AppBar `style`/properties can still override.)
    // An app bar's title is 18 px semibold, one size for every page's title
    // (Settings, Activity, a phone's record): Material's 22 px regular made
    // those pages read as another app beside the 16-18 px semibold titles of
    // the edit and record headers.
    appBarTheme: AppBarTheme(
      centerTitle: false,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      titleTextStyle: textTheme.titleLarge?.copyWith(
        fontSize: 18,
        fontWeight: FontWeight.w600,
        color: tokens.ink,
      ),
    ),

    inputDecorationTheme: InputDecorationTheme(
      // A field is raised a step off its card: `surfaceAlt` inside a
      // `borderStrong` outline (`inFieldBorder`), so it reads as a place to
      // type on the card it sits on. It was the page colour, a darker well,
      // which in the dark themes read as a hole and set the field apart from
      // the pickers and editors drawn on `surface`.
      filled: true,
      fillColor: tokens.surfaceAlt,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: 14,
        vertical: InSizes.fieldPadV,
      ),
      labelStyle: textTheme.bodyMedium?.copyWith(color: tokens.ink3),
      floatingLabelStyle: textTheme.bodySmall?.copyWith(color: tokens.ink2),
      // `ink3`, not `ink4`. A hint tells the user what the field expects, so
      // it's content — but `ink4` measures 2.00-2.32:1 against surface across
      // the six variants, below even the 3:1 non-text floor, and this one
      // line styles every placeholder in the app. `ink4` stays correct for
      // what it's used for elsewhere (disabled sidebar rows, muted cells, a
      // drag handle) where low contrast is the intent. `ink3` lands at
      // ~4.0-4.7:1.
      hintStyle: textTheme.bodyMedium?.copyWith(color: tokens.ink3),
      // Hover moves the border, never the fill: see `inFieldBorder`.
      hoverColor: Colors.transparent,
      border: inFieldBorder(tokens),
    ),

    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: tokens.accent,
        foregroundColor: tokens.onAccent,
        // `Size.fromHeight(44)` is `Size(double.infinity, 44)` — full-width by
        // default. Fine for Column-stacked form buttons (login, settings);
        // crashes inside a `Row` (Row gives non-flex children unbounded
        // `maxWidth`, which the button then tries to enforce). When putting
        // a FilledButton in a Row, override per-call with e.g.
        // `style: FilledButton.styleFrom(minimumSize: const Size(64, 44))`.
        minimumSize: const Size.fromHeight(44),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(InRadii.r2),
        ),
        textStyle: textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
      ),
    ),

    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: tokens.ink,
        side: BorderSide(color: tokens.border),
        // See FilledButton note above — `Size.fromHeight(40)` is
        // `Size(double.infinity, 40)` and crashes inside a Row.
        minimumSize: const Size.fromHeight(40),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(InRadii.r2),
        ),
        textStyle: textTheme.labelLarge,
      ),
    ),

    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: tokens.ink2,
        textStyle: textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w500),
        // M3 defaults a TextButton's highlight to a stadium (pill); the design
        // system is rounded rectangles only (CLAUDE.md § Design system).
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(InRadii.r2),
        ),
      ),
    ),

    cardTheme: CardThemeData(
      color: tokens.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: tokens.border),
        borderRadius: BorderRadius.circular(InRadii.r3),
      ),
      margin: EdgeInsets.zero,
    ),

    // M3's default `SegmentedButton` silhouette is a `StadiumBorder` (pill).
    // The v2 design system uses rounded rectangles for every button family —
    // mirror the `InRadii.r2` corner used by `FilledButton` / `OutlinedButton`
    // above so all the button shapes line up. Per-widget `style` still wins
    // via Flutter's effectiveValue chain, so individual call sites can still
    // override (e.g. ThemeTile's per-segment minimumSize for uniform width).
    // The selected segment is a raised neutral (`borderStrong`) with ink
    // text, not Material's near-white fill: a segmented control is a choice
    // among equals, and the bright segment read as the screen's primary
    // action. Matches the designs' period and filter toggles.
    // One switch, visible off as well as on, and never mistakable for on.
    // The Material default drew an off switch as a `surfaceAlt` track and a
    // `border` thumb on the card, which in the dark themes nearly vanished
    // ("24 Hour Time", "CC Only"); the filled `borderStrong` track that
    // replaced it read as a second "on" colour beside the accent. Off is now
    // the M3 outline shape: a `surface`-filled track, a 2 px `ink3` outline
    // and M3's small unselected knob in `ink3` — 3.5:1 or better against the
    // card and the page in all six presets (`switch_theme_contrast_test`).
    // On is an accent track with an `onAccent` knob (white on the stock
    // accent; near-black on a pale one). Every switch is a
    // plain `Switch` — `Switch.adaptive` draws a `CupertinoSwitch` on Apple
    // platforms, which this theme does not reach.
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled)
            ? tokens.ink4
            : states.contains(WidgetState.selected)
            ? tokens.onAccent
            : tokens.ink3,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? tokens.accent
            : tokens.surface,
      ),
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? Colors.transparent
            : states.contains(WidgetState.disabled)
            ? tokens.ink4
            : tokens.ink3,
      ),
      trackOutlineWidth: const WidgetStatePropertyAll(2),
    ),

    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(InRadii.r2),
        ),
        selectedBackgroundColor: tokens.borderStrong,
        selectedForegroundColor: tokens.ink,
        foregroundColor: tokens.ink2,
        side: BorderSide(color: tokens.border),
      ),
    ),

    // Snackbar styling lives in `lib/ui/core/widgets/notify.dart` — the
    // `Notify.success/error/warning/info` helpers render their own card and
    // pass `backgroundColor: transparent` so the shell here just controls
    // float + rounded shape for any direct `SnackBar` usage that bypasses
    // the helper.
    // Material waits 0 ms, so a tooltip fired for every control the pointer
    // merely crossed. A call site sets `InTooltip.hintDelay` only when the
    // tooltip repeats or adds to a visible label (`docs/tooltip-delays.md`).
    tooltipTheme: const TooltipThemeData(waitDuration: InTooltip.labelDelay),

    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(InRadii.r2),
      ),
    ),

    // `MenuAnchor` / `SubmenuButton` drive the entity action menus (list-row
    // `⋮` and the detail-header "More" overflow) and the reports date-preset
    // picker. M3 defaults render a sharp-cornered surface — pin the v2
    // rounded-rect (`InRadii.r2`), the design system's surface/border, and a
    // popup-row-like padding so the fly-out matches the rest of the chrome.
    // The pointer platforms' scroll bar: thicker, in ink rather than a 10%
    // wash, growing with a track under the pointer (docs/scrollbars.md). It
    // never sets `thumbVisibility` — "Always show scroll bars" pins each
    // thumb in `InScrollbar`, where a controller can be checked first.
    scrollbarTheme: (pointerScrollbars ?? !Env.isTouchPrimary)
        ? pointerScrollbarTheme(tokens)
        : null,
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(tokens.surface),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(2),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            side: BorderSide(color: tokens.border),
            borderRadius: BorderRadius.circular(InRadii.r2),
          ),
        ),
      ),
    ),
    // Applies to both `MenuItemButton` (leaf rows) and `SubmenuButton`
    // (the "Clone" parent) — `SubmenuButton` reads `MenuButtonTheme` too.
    menuButtonTheme: MenuButtonThemeData(
      style: MenuItemButton.styleFrom(
        foregroundColor: tokens.ink,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        minimumSize: const Size(0, 44),
      ),
    ),
  );
}

/// Blend an alpha-tinted version of [accent] over the palette's surface so
/// `accentSoft` (hover/selected backgrounds) tracks the override. The default
/// per-palette `accentSoft` values were chosen at ~15% saturation against
/// each surface — `Color.alphaBlend` reproduces that without a per-swatch
/// lookup table.
/// The pointer platforms' scroll bar, from [tokens] (docs/scrollbars.md):
/// an [InSizes.scrollbarThumb] thumb in `ink3` at rest, `ink2` and
/// [InSizes.scrollbarThumbActive] under the pointer, `ink` while dragged, over
/// a faint track that shows only under the pointer or a drag. Rounded at
/// [InRadii.r0] — a rounded rectangle, never a pill.
///
/// The theme of every stock `Scrollbar`, and what `InScrollbar` paints from.
ScrollbarThemeData pointerScrollbarTheme(InTheme tokens) {
  bool active(Set<WidgetState> s) =>
      s.contains(WidgetState.hovered) || s.contains(WidgetState.dragged);
  return ScrollbarThemeData(
    thickness: WidgetStateProperty.resolveWith(
      (s) => active(s) ? InSizes.scrollbarThumbActive : InSizes.scrollbarThumb,
    ),
    thumbColor: WidgetStateProperty.resolveWith(
      (s) => s.contains(WidgetState.dragged)
          ? tokens.ink
          : s.contains(WidgetState.hovered)
          ? tokens.ink2
          : tokens.ink3,
    ),
    trackVisibility: WidgetStateProperty.resolveWith(active),
    trackColor: WidgetStatePropertyAll(tokens.ink.withValues(alpha: 0.06)),
    trackBorderColor: WidgetStatePropertyAll(tokens.border),
    radius: const Radius.circular(InRadii.r0),
    crossAxisMargin: 2,
    interactive: true,
  );
}

Color _deriveAccentSoft(Color accent, InTheme base) {
  final alpha = base.brightness == Brightness.light ? 0x26 : 0x33; // ~15% / 20%
  return Color.alphaBlend(accent.withAlpha(alpha), base.surface);
}

/// Lighten [accent] for dark backgrounds (the default dark palettes nudge
/// the accent up by ~25% lightness for active-state legibility); deepen it
/// for light backgrounds so the active-state ink reads as a saturated form
/// of the same hue. Then keep going until it reads as text on the surface
/// ([kAccentInkContrastFloor]) — a pale accent shifted by 0.18 alone was
/// still too faint to read.
Color _deriveAccentInk(Color accent, InTheme base) {
  final hsl = HSLColor.fromColor(accent);
  final adjusted = base.brightness == Brightness.dark
      ? hsl.withLightness((hsl.lightness + 0.18).clamp(0.0, 1.0))
      : hsl.withLightness((hsl.lightness - 0.18).clamp(0.0, 1.0));
  return withMinContrast(
    adjusted.toColor(),
    base.surface,
    kAccentInkContrastFloor,
  );
}

/// The least contrast an overridden accent keeps against the surface. Set
/// just under the faintest light-mode swatch (`#84CC16` lime, 1.89:1 on the
/// paper surface), so no palette pick is ever altered on a light preset; on a
/// dark one only `#1F2937` slate (1.14:1, invisible there) is lifted.
/// `accent_legibility_test` pins both.
const double kAccentSurfaceContrastFloor = 1.8;

/// WCAG AA for body text: what a derived `accentInk` reaches on the surface.
const double kAccentInkContrastFloor = 4.5;
