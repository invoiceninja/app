import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/color_hex.dart';

/// Bundled font families (declared in pubspec `fonts:`), referenced by name so
/// they load from our own assets instead of fetching from fonts.gstatic.com.
/// [kSansFontFamily] is the primary UI typeface; [kMonoFontFamily] is the money
/// face ([moneyTextStyle]) and the face for code, keys, ids and other values
/// read character by character.
const String kSansFontFamily = 'Inter Tight';
const String kMonoFontFamily = 'JetBrains Mono';

/// Bundled fallbacks for the scripts neither face covers — Arabic (and
/// Persian), Hebrew, Thai, Lao, Khmer — so they render from our own origin on
/// web and in tests rather than via the engine's runtime download. Chinese
/// and Japanese are left to the system / engine fallback.
const List<String> kScriptFallbackFonts = [
  'Noto Sans Arabic',
  'Noto Sans Hebrew',
  'Noto Sans Thai',
  'Noto Sans Lao',
  'Noto Sans Khmer',
];

/// Canonical text style for any standalone currency/amount display: the
/// bundled [kMonoFontFamily] (JetBrains Mono), the typewriter face amounts have
/// always read in, so digits take one width and a column of amounts lines up.
/// Every money `Text` goes through this — pass the per-site size/weight/color;
/// never re-inline the family. Money rendered inside prose/activity spans is the
/// one exception (it stays in the body font).
///
/// JetBrains Mono has no glyph for some currency signs (₪ ₹ ₺ ₩ ₱ ₦), so
/// [kSansFontFamily] is the first fallback: the sign draws from Inter Tight and
/// the digits stay mono, rather than the engine picking an arbitrary system
/// font mid-amount. (It was Inter Tight with tabular figures for a day in Nov
/// 2026; Hillel brought the typewriter face back.)
TextStyle moneyTextStyle({
  double? fontSize,
  FontWeight? fontWeight,
  Color? color,
  double? height,
  double? letterSpacing,
}) => TextStyle(
  fontFamily: kMonoFontFamily,
  // Currency signs the mono face lacks come from the sans face; non-Latin
  // digit sets from the script fonts.
  fontFamilyFallback: const [kSansFontFamily, ...kScriptFallbackFonts],
  fontFeatures: const [FontFeature.tabularFigures()],
  fontSize: fontSize,
  fontWeight: fontWeight,
  color: color,
  height: height,
  letterSpacing: letterSpacing,
);

/// Invoice Ninja v2 design tokens — the single source of truth for the
/// visual language. (Originally ported from `docs/design/v2/tokens.jsx`;
/// those JSX mockups were removed in the "Clean up" pass, so this file is
/// now authoritative on its own.)
///
/// Read tokens through `context.inTheme.<name>` — the [BuildContext]
/// extension below resolves to the brightness-appropriate variant
/// automatically.
const List<Color> _kSeriesLight = [
  Color(0xFF2A78D6), // blue
  Color(0xFFEB6834), // orange
  Color(0xFF1BAF7A), // aqua
  Color(0xFFEDA100), // yellow
  Color(0xFFE87BA4), // magenta
  Color(0xFF008300), // green
  Color(0xFF4A3AA7), // violet
  Color(0xFFE34948), // red
];

/// The same eight hues, stepped for a dark surface — not a separate palette.
const List<Color> _kSeriesDark = [
  Color(0xFF3987E5),
  Color(0xFFD95926),
  Color(0xFF199E70),
  Color(0xFFC98500),
  Color(0xFFD55181),
  Color(0xFF008300),
  Color(0xFF9085E9),
  Color(0xFFE66767),
];

class InTheme extends ThemeExtension<InTheme> {
  const InTheme({
    required this.brightness,
    required this.bg,
    required this.surface,
    required this.surfaceAlt,
    required this.border,
    required this.borderStrong,
    required this.ink,
    required this.ink2,
    required this.ink3,
    required this.ink4,
    required this.accent,
    required this.accentInk,
    required this.accentSoft,
    required this.accentLime,
    required this.rail,
    required this.railInk,
    required this.railInk2,
    required this.paid,
    required this.paidSoft,
    required this.overdue,
    required this.overdueSoft,
    required this.draft,
    required this.draftSoft,
    required this.sent,
    required this.sentSoft,
    required this.partial,
    required this.partialSoft,
    required this.warning,
    required this.warningSoft,
    required this.shadow1,
    required this.shadow2,
  });

  /// Whether this palette is a light or dark variant. `buildInTheme` derives
  /// the `Brightness` for `ThemeData` from this field so the function stays a
  /// pure function of the tokens.
  final Brightness brightness;

  // Surfaces.
  final Color bg;
  final Color surface;
  final Color surfaceAlt;
  final Color border;
  final Color borderStrong;

  // Ink (four tones). [ink3], the muted one, is text too — client names,
  // times, a form's help lines — so every preset holds it at 4.5:1 or better
  // on the grounds it is drawn on (`muted_ink_contrast_test`,
  // docs/muted-text-contrast.md). It stays a clear step below [ink2]. [ink4]
  // is for what is disabled or decorative, never for words to read.
  final Color ink;
  final Color ink2;
  final Color ink3;
  final Color ink4;

  // Accent.
  final Color accent;
  final Color accentInk;
  final Color accentSoft;
  final Color accentLime;

  // Sidebar rail.
  final Color rail;
  final Color railInk;
  final Color railInk2;

  // Status pairs (the saturated tone + its soft background variant).
  final Color paid;
  final Color paidSoft;
  final Color overdue;
  final Color overdueSoft;
  final Color draft;
  final Color draftSoft;
  final Color sent;
  final Color sentSoft;
  final Color partial;
  final Color partialSoft;

  // Caution / low-stock semantic (amber). Distinct from the destructive
  // [overdue] red and the `sent` ochre so "low" reads as caution, not error.
  final Color warning;
  final Color warningSoft;

  // Elevation. Stored on the tokens because dark mode wants softer shadows.
  final List<BoxShadow> shadow1;
  final List<BoxShadow> shadow2;

  /// Foreground colour for content placed *on* the destructive [overdue]
  /// background (the FilledButton in Danger Zone, for example). The same
  /// `#FFFFFF` across every variant because both light and dark `overdue`
  /// resolve to a saturated red where white ink keeps WCAG-AA contrast.
  /// Implemented as a getter (not a field) so adding a new theme variant
  /// doesn't need to wire it through copyWith / lerp / every constant.
  Color get onOverdue => const Color(0xFFFFFFFF);

  /// The pen and box colour of a Contact Us screenshot's markup
  /// (docs/feedback-screenshots.md). The same in every theme: it is painted
  /// INTO the image that is sent, not onto the app's surfaces, so it must
  /// stand out on a light or dark screenshot alike. A getter for the same
  /// reason as [onOverdue].
  Color get annotationMark => const Color(0xFFE5241B);

  /// The fill of an *inverted* surface — the running-timer bar, drawn in the
  /// theme's ink so it reads as the one live thing on a screen of `surface`
  /// cards (docs/tasks-views.md § The running timer is an inverted bar). Near
  /// black in the light presets, near white in the dark ones. Getters, like
  /// [onOverdue], so a preset needs no new field: each is derived from tokens
  /// every preset already sets.
  Color get inverseSurface => ink;

  /// Text and icons on [inverseSurface]: the theme's card colour, so the pair
  /// is the ink-on-surface contrast every preset is already tuned for.
  Color get onInverse => surface;

  /// Secondary text on [inverseSurface] (the running task's description):
  /// [onInverse] at 72 %, which keeps at least 6:1 on every preset.
  Color get onInverseMuted => surface.withValues(alpha: 0.72);

  /// The caution colour on [inverseSurface]: the *other* brightness's
  /// [warning]. This brightness's own amber is tuned for a `surface` of the
  /// opposite lightness to [inverseSurface] — the light presets' `#B45309`
  /// reads about 3.5:1 on their near-black ink, the dark presets' `#E0A33E`
  /// about 2:1 on their near-white ink — while the swap gives about 8:1 on
  /// the light presets and 4.3-4.6:1 on the dark ones.
  Color get warningOnInverse => brightness == Brightness.dark
      ? InTheme.lightSand.warning
      : InTheme.darkCarbon.warning;

  /// Amber text on [warningSoft] (Time check's chip, day marks and kind
  /// lines): darker than [warning], which reads under 4.5:1 there. 6.0:1
  /// light, 7.3:1 dark. Every preset shares one [warningSoft] per
  /// brightness, so this needs no per-preset value.
  Color get warningInk => brightness == Brightness.dark
      ? const Color(0xFFE8B04F)
      : const Color(0xFF92400E);

  /// Small "done" text in green (a logged meeting's "Logged to …" line,
  /// docs/device-meetings.md): darker than [paid], which reads under 4.5:1 at
  /// 12 px. Shared by every preset, as [warningInk] is.
  Color get paidInk => brightness == Brightness.dark
      ? const Color(0xFF4CC38A)
      : const Color(0xFF17704A);

  /// Over budget on [inverseSurface] (the timer panel's cards): the other
  /// brightness's [overdue], for the reason [warningOnInverse] swaps its amber
  /// — a theme's own red is tuned for the opposite lightness to `ink`.
  Color get overdueOnInverse => brightness == Brightness.dark
      ? InTheme.lightSand.overdue
      : InTheme.darkCarbon.overdue;

  /// A running timer's clock, dot and estimate bar on [inverseSurface]: the
  /// fixed brand blue the Lock Screen, the Island and the widgets use, never
  /// the user's [accent] — the light tint on the light presets' near-black
  /// fill, the stock blue on the dark presets' near-white one
  /// (docs/mobile-timer-panel.md). A getter for the same reason as
  /// [onOverdue].
  Color get runningOnInverse => brightness == Brightness.dark
      ? const Color(0xFF2F7DC3)
      : const Color(0xFF7AB4E8);

  /// A running timer's block on a surface (the timeline lane): the stock
  /// brand blue, solid, in both brightnesses, never the user's [accent] — so
  /// running time is told from worked time (a soft fill) even when the accent
  /// is blue (docs/timeline-lane.md). [onRunningFill] goes on it.
  Color get runningFill => const Color(0xFF2F7DC3);

  /// Text and icons on [runningFill].
  Color get onRunningFill => const Color(0xFFFFFFFF);

  /// A running timer's dot on an ordinary surface — the task form's clock and
  /// pinned bar, a running time-log row: the stock brand blue on the light
  /// presets, and on the dark ones the light tint [runningOnInverse] already
  /// wears on its near-black fill. Never the user's [accent]. The stock blue
  /// is only about 3:1 on Espresso's [rowWash]; the tint is about 6:1.
  Color get runningOnSurface => brightness == Brightness.dark
      ? const Color(0xFF7AB4E8)
      : const Color(0xFF2F7DC3);

  /// A neutral row highlight: a wash of [ink] (~4 % light, ~8 % dark), the
  /// lift the entity lists' hover uses, so it reads over `bg` and `surface`
  /// alike. A running time-log row wears it; the colour that says "running"
  /// is its [runningOnSurface] dot, not the row.
  Color get rowWash =>
      ink.withAlpha(brightness == Brightness.light ? 0x0A : 0x14);

  /// The unfilled part of the estimate bar on [inverseSurface].
  Color get runningTrackOnInverse =>
      onInverse.withValues(alpha: brightness == Brightness.dark ? 0.14 : 0.18);

  /// A tonal button's fill on [inverseSurface] (the timer bar's Stop square).
  Color get onInverseTonal =>
      onInverse.withValues(alpha: brightness == Brightness.dark ? 0.10 : 0.14);

  /// A line on [inverseSurface]: the timer bar's grabber, an outlined button's
  /// edge on a timer card.
  Color get onInverseLine => onInverse.withValues(alpha: 0.28);

  /// Foreground colour for content placed *on* the filled [accent] background
  /// (the calendars' "today" marker, for example).
  ///
  /// Not [accentInk], however available that is: `accentInk` is the
  /// *text-on-surface* accent, derived by shifting `accent`'s HSL lightness by
  /// ±0.18 precisely *because* `accent` itself fails 4.5:1 as ink — so pairing
  /// the two gives about **2:1** in either brightness, and every other call
  /// site correctly pairs `accentInk` with `accentSoft`. Derived rather than a
  /// constant because `accent` is user-overridable per (company, user): a
  /// hardcoded white reads 4.34:1 on the stock blue but only 3.3:1 on the
  /// green swatch, where near-black gives 5.5:1. So this picks whichever of
  /// white / near-black actually wins for the accent in force. Note 4.34:1 is
  /// the *ceiling* for the stock blue — no foreground clears 4.5 against it —
  /// but it is double what `accentInk` manages, and the alternative is
  /// changing a user-chosen brand colour.
  Color get onAccent {
    final l = _relativeLuminance(accent);
    // Both ratios are scored against the colour that is actually RETURNED.
    // Comparing the dark candidate against pure black instead — its luminance
    // is 0.00768, not 0 — inflates it by ~15 %, and the crossover then lands
    // inside the band the STOCK accent sits in: `#2F7DC3` scored 4.84 against
    // black and picked dark at a real 4.20, when white was available at 4.34.
    // A selector that is wrong only on the default theme is the worst place
    // for it to be wrong.
    final onLight = _contrastRatio(l, _kOnAccentLightLuminance);
    final onDark = _contrastRatio(l, _kOnAccentDarkLuminance);
    return onLight >= onDark ? _kOnAccentLight : _kOnAccentDark;
  }

  /// The colours of a chart's series, in assignment order: the first series
  /// takes the first, the second the next, and a ninth does not exist — past
  /// eight a chart folds its tail into "Other" ([seriesOther]) rather than
  /// invent a hue.
  ///
  /// **For series that are identities** — these five clients, those three
  /// users. A series that *means* something keeps the colour that already
  /// means it everywhere else: paid is [paid], overdue is [overdue] (the
  /// dashboard's Overview chart is four such series and uses none of these).
  /// And never [accent]: that one is the user's own choice, so a green or a
  /// red accent would read as paid or overdue.
  ///
  /// **The order is the colour-blind safety mechanism, not a preference.**
  /// It was chosen by enumerating orderings and keeping one where every
  /// *adjacent* pair stays apart under simulated protanopia and deuteranopia
  /// (worst adjacent pair ΔE 9.1 light / 8.4 dark, against a target of 8;
  /// 19.6 / 19.3 with normal vision, against a floor of 15), and it was
  /// checked against the card surface of all six presets. Reordering, or
  /// swapping in a "nicer" hex, undoes that silently — `series_palette_test`
  /// holds the contrast half of it. Three of the light colours (aqua,
  /// yellow, magenta) sit under 3:1 on a white card by design, which is why a
  /// chart drawn with them always has its values in text beside it — a
  /// legend with figures, and the table.
  ///
  /// A getter keyed on [brightness], like [onOverdue], so a new preset needs
  /// no wiring. A user-overridden surface is not re-checked; the dark steps
  /// clear 3:1 on anything as dark as the three dark presets.
  List<Color> get series =>
      brightness == Brightness.dark ? _kSeriesDark : _kSeriesLight;

  /// The initials-avatar colours, soft tint + ink pairs, in seed-index order
  /// — see [InAvatarTint]. Index *n* is the same hue in light and dark, so an
  /// entity keeps its identity colour across themes.
  ///
  /// A getter keyed on [brightness], like [series], so a new preset needs no
  /// wiring. [avatarTintsFor] answers the same for a bare [Brightness].
  List<InAvatarTint> get avatarTints => avatarTintsFor(brightness);

  /// [avatarTints] for [brightness] — for a caller with no [InTheme] in scope.
  static List<InAvatarTint> avatarTintsFor(Brightness brightness) =>
      brightness == Brightness.dark ? _kAvatarTintsDark : _kAvatarTintsLight;

  /// The solid initials-avatar colours: 5.1.30's saturated swatches with
  /// white initials, in the same seed-index order (and hues) as
  /// [avatarTints]. Brightness-independent, as they were in 5.1.30. Only a
  /// wide entity-list row draws these (`InitialsAvatar(solid: true)`); every
  /// other avatar keeps the soft [avatarTints] (docs/row-actions-and-values.md
  /// § A wide row's avatar is solid).
  static const List<InAvatarTint> avatarSolids = _kAvatarSolids;

  /// The colour of whatever a chart folds together — "Other" — and of a
  /// series shown only for context (a previous period behind the current
  /// one). Neutral on purpose: it is not one of the things being compared.
  Color get seriesOther => ink4;

  // ───────────────────────── Light palettes ─────────────────────────
  //
  // Three light variants. They share brand accent + status colors + the dark
  // sidebar rail; they differ on surface family (warm beige / cool grey /
  // pure white) and the matching ink tones. `lightSand` is the original v2
  // light tokens — kept identical so existing builds look the same.

  /// Light · Sand — warm beige (v2 default; the original token set).
  static const InTheme lightSand = InTheme(
    brightness: Brightness.light,
    bg: Color(0xFFF6F4EF),
    surface: Color(0xFFFFFFFF),
    surfaceAlt: Color(0xFFFBF9F4),
    border: Color(0xFFE8E3D8),
    borderStrong: Color(0xFFD6CFBF),
    ink: Color(0xFF1A1814),
    ink2: Color(0xFF4A4540),
    ink3: Color(0xFF6D685E),
    ink4: Color(0xFFB5AE9F),
    accent: Color(0xFF2F7DC3),
    accentInk: Color(0xFF0E4A78),
    accentSoft: Color(0xFFE3EDF7),
    accentLime: Color(0xFFA8E22F),
    rail: Color(0xFF15140F),
    railInk: Color(0xFFE8E5DC),
    railInk2: Color(0xFF8A8678),
    paid: Color(0xFF1F8A5B),
    paidSoft: Color(0xFFE3F3EA),
    overdue: Color(0xFFC0392B),
    overdueSoft: Color(0xFFF9E6E2),
    draft: Color(0xFF6D685E),
    draftSoft: Color(0xFFEDEAE2),
    sent: Color(0xFFB07A1F),
    sentSoft: Color(0xFFF6EBD3),
    partial: Color(0xFF2A6FDB),
    partialSoft: Color(0xFFE2ECFB),
    warning: Color(0xFFB45309),
    warningSoft: Color(0xFFF6EBD3),
    shadow1: _lightShadow1,
    shadow2: _lightShadow2,
  );

  /// Light · Mist — cool blue-grey neutrals.
  static const InTheme lightMist = InTheme(
    brightness: Brightness.light,
    bg: Color(0xFFECEEF2),
    surface: Color(0xFFFFFFFF),
    surfaceAlt: Color(0xFFF5F7FA),
    border: Color(0xFFDDE2EA),
    borderStrong: Color(0xFFBFC7D3),
    ink: Color(0xFF16171A),
    ink2: Color(0xFF444649),
    ink3: Color(0xFF63676C),
    ink4: Color(0xFFADB2BA),
    accent: Color(0xFF2F7DC3),
    accentInk: Color(0xFF0E4A78),
    accentSoft: Color(0xFFE3EDF7),
    accentLime: Color(0xFFA8E22F),
    rail: Color(0xFF15140F),
    railInk: Color(0xFFE8E5DC),
    railInk2: Color(0xFF8A8678),
    paid: Color(0xFF1F8A5B),
    paidSoft: Color(0xFFE3F3EA),
    overdue: Color(0xFFC0392B),
    overdueSoft: Color(0xFFF9E6E2),
    draft: Color(0xFF63676C),
    draftSoft: Color(0xFFE6E9EE),
    sent: Color(0xFFB07A1F),
    sentSoft: Color(0xFFF6EBD3),
    partial: Color(0xFF2A6FDB),
    partialSoft: Color(0xFFE2ECFB),
    warning: Color(0xFFB45309),
    warningSoft: Color(0xFFF6EBD3),
    shadow1: _lightShadow1,
    shadow2: _lightShadow2,
  );

  /// Light · Paper — crisp near-white, neutral ink.
  static const InTheme lightPaper = InTheme(
    brightness: Brightness.light,
    bg: Color(0xFFFFFFFF),
    surface: Color(0xFFFAFAF9),
    surfaceAlt: Color(0xFFF4F4F3),
    border: Color(0xFFE5E5E4),
    borderStrong: Color(0xFFCECDCB),
    ink: Color(0xFF18181A),
    ink2: Color(0xFF45454A),
    ink3: Color(0xFF69696E),
    ink4: Color(0xFFB3B3B9),
    accent: Color(0xFF2F7DC3),
    accentInk: Color(0xFF0E4A78),
    accentSoft: Color(0xFFE3EDF7),
    accentLime: Color(0xFFA8E22F),
    rail: Color(0xFF15140F),
    railInk: Color(0xFFE8E5DC),
    railInk2: Color(0xFF8A8678),
    paid: Color(0xFF1F8A5B),
    paidSoft: Color(0xFFE3F3EA),
    overdue: Color(0xFFC0392B),
    overdueSoft: Color(0xFFF9E6E2),
    draft: Color(0xFF69696E),
    draftSoft: Color(0xFFEDEDEB),
    sent: Color(0xFFB07A1F),
    sentSoft: Color(0xFFF6EBD3),
    partial: Color(0xFF2A6FDB),
    partialSoft: Color(0xFFE2ECFB),
    warning: Color(0xFFB45309),
    warningSoft: Color(0xFFF6EBD3),
    shadow1: _lightShadow1,
    shadow2: _lightShadow2,
  );

  // ───────────────────────── Dark palettes ─────────────────────────

  /// Dark · Espresso — warm deep brown. Anchored on `rail`
  /// (`#15140F`, already the design system's "deep ink").
  static const InTheme darkEspresso = InTheme(
    brightness: Brightness.dark,
    bg: Color(0xFF15140F),
    surface: Color(0xFF1F1E18),
    surfaceAlt: Color(0xFF28261F),
    border: Color(0xFF2E2B22),
    borderStrong: Color(0xFF3A362B),
    ink: Color(0xFFF6F4EF),
    ink2: Color(0xFFC8C2B5),
    ink3: Color(0xFF9B968B),
    ink4: Color(0xFF5A554B),
    accent: Color(0xFF2F7DC3),
    accentInk: Color(0xFF7AB4E8), // lighter for dark active states
    accentSoft: Color(0xFF1B2C40),
    accentLime: Color(0xFFA8E22F),
    rail: Color(0xFF0A0907), // nudged darker so it differs from bg
    railInk: Color(0xFFE8E5DC),
    railInk2: Color(0xFF8A8678),
    paid: Color(0xFF1F8A5B),
    paidSoft: Color(0xFF1A3A2A),
    overdue: Color(0xFFE66055), // brighter for dark legibility
    overdueSoft: Color(0xFF3A1F1C),
    draft: Color(0xFFB5AE9F),
    draftSoft: Color(0xFF28261F),
    sent: Color(0xFFD49C42),
    sentSoft: Color(0xFF3A2D18),
    partial: Color(0xFF5994E8),
    partialSoft: Color(0xFF1B2A47),
    warning: Color(0xFFE0A33E),
    warningSoft: Color(0xFF332918),
    shadow1: _darkShadow1,
    shadow2: _darkShadow2,
  );

  /// Dark · Midnight — cool charcoal-navy.
  static const InTheme darkMidnight = InTheme(
    brightness: Brightness.dark,
    bg: Color(0xFF0F1115),
    surface: Color(0xFF181B21),
    surfaceAlt: Color(0xFF1F232B),
    border: Color(0xFF262A32),
    borderStrong: Color(0xFF34394A),
    ink: Color(0xFFECEEF2),
    ink2: Color(0xFFB7BCC8),
    ink3: Color(0xFF90939B),
    ink4: Color(0xFF4F535C),
    accent: Color(0xFF2F7DC3),
    accentInk: Color(0xFF7AB4E8),
    accentSoft: Color(0xFF18283F),
    accentLime: Color(0xFFA8E22F),
    rail: Color(0xFF060810),
    railInk: Color(0xFFE6E8ED),
    railInk2: Color(0xFF8388A0),
    paid: Color(0xFF1F8A5B),
    paidSoft: Color(0xFF18342A),
    overdue: Color(0xFFE66055),
    overdueSoft: Color(0xFF3A1F2A),
    draft: Color(0xFFADB2BA),
    draftSoft: Color(0xFF1F232B),
    sent: Color(0xFFD49C42),
    sentSoft: Color(0xFF332918),
    partial: Color(0xFF5994E8),
    partialSoft: Color(0xFF1B2A47),
    warning: Color(0xFFE0A33E),
    warningSoft: Color(0xFF332918),
    shadow1: _darkShadow1,
    shadow2: _darkShadow2,
  );

  /// Dark · Carbon — OLED-friendly neutral black (default).
  static const InTheme darkCarbon = InTheme(
    brightness: Brightness.dark,
    bg: Color(0xFF000000),
    surface: Color(0xFF0E0E0E),
    surfaceAlt: Color(0xFF161616),
    border: Color(0xFF1F1F1F),
    borderStrong: Color(0xFF2E2E2E),
    ink: Color(0xFFF2F2F2),
    ink2: Color(0xFFB8B8B8),
    ink3: Color(0xFF929292),
    ink4: Color(0xFF4E4E4E),
    accent: Color(0xFF2F7DC3),
    accentInk: Color(0xFF7AB4E8),
    accentSoft: Color(0xFF152538),
    accentLime: Color(0xFFA8E22F),
    rail: Color(0xFF000000),
    railInk: Color(0xFFE6E6E6),
    railInk2: Color(0xFF858585),
    paid: Color(0xFF1F8A5B),
    paidSoft: Color(0xFF153028),
    overdue: Color(0xFFE66055),
    overdueSoft: Color(0xFF2A1716),
    draft: Color(0xFFB8B8B8),
    draftSoft: Color(0xFF161616),
    sent: Color(0xFFD49C42),
    sentSoft: Color(0xFF2A2014),
    partial: Color(0xFF5994E8),
    partialSoft: Color(0xFF152038),
    warning: Color(0xFFE0A33E),
    warningSoft: Color(0xFF332918),
    shadow1: _darkShadow1,
    shadow2: _darkShadow2,
  );

  /// Back-compat aliases for the original two presets. New code should
  /// reference the named variants directly (or go through `LightVariant` /
  /// `DarkVariant`).
  static const InTheme light = lightSand;
  static const InTheme dark = darkCarbon;

  // Shadow lists are identical across same-brightness variants today, so
  // hoist them to avoid duplicating the constant literal six times.
  static const List<BoxShadow> _lightShadow1 = [
    BoxShadow(
      color: Color(0x0F14120C), // rgba(20,18,12,.06)
      offset: Offset(0, 1),
      blurRadius: 2,
    ),
  ];
  static const List<BoxShadow> _lightShadow2 = [
    BoxShadow(
      color: Color(0x1414120C), // rgba(20,18,12,.08)
      offset: Offset(0, 4),
      blurRadius: 16,
    ),
    BoxShadow(
      color: Color(0x0A14120C), // rgba(20,18,12,.04)
      offset: Offset(0, 1),
      blurRadius: 2,
    ),
  ];
  static const List<BoxShadow> _darkShadow1 = [
    BoxShadow(
      color: Color(0x4D000000), // rgba(0,0,0,.30)
      offset: Offset(0, 1),
      blurRadius: 2,
    ),
  ];
  static const List<BoxShadow> _darkShadow2 = [
    BoxShadow(
      color: Color(0x66000000), // rgba(0,0,0,.40)
      offset: Offset(0, 4),
      blurRadius: 16,
    ),
    BoxShadow(
      color: Color(0x33000000), // rgba(0,0,0,.20)
      offset: Offset(0, 1),
      blurRadius: 2,
    ),
  ];

  @override
  InTheme copyWith({
    Brightness? brightness,
    Color? bg,
    Color? surface,
    Color? surfaceAlt,
    Color? border,
    Color? borderStrong,
    Color? ink,
    Color? ink2,
    Color? ink3,
    Color? ink4,
    Color? accent,
    Color? accentInk,
    Color? accentSoft,
    Color? accentLime,
    Color? rail,
    Color? railInk,
    Color? railInk2,
    Color? paid,
    Color? paidSoft,
    Color? overdue,
    Color? overdueSoft,
    Color? draft,
    Color? draftSoft,
    Color? sent,
    Color? sentSoft,
    Color? partial,
    Color? partialSoft,
    Color? warning,
    Color? warningSoft,
    List<BoxShadow>? shadow1,
    List<BoxShadow>? shadow2,
  }) {
    return InTheme(
      brightness: brightness ?? this.brightness,
      bg: bg ?? this.bg,
      surface: surface ?? this.surface,
      surfaceAlt: surfaceAlt ?? this.surfaceAlt,
      border: border ?? this.border,
      borderStrong: borderStrong ?? this.borderStrong,
      ink: ink ?? this.ink,
      ink2: ink2 ?? this.ink2,
      ink3: ink3 ?? this.ink3,
      ink4: ink4 ?? this.ink4,
      accent: accent ?? this.accent,
      accentInk: accentInk ?? this.accentInk,
      accentSoft: accentSoft ?? this.accentSoft,
      accentLime: accentLime ?? this.accentLime,
      rail: rail ?? this.rail,
      railInk: railInk ?? this.railInk,
      railInk2: railInk2 ?? this.railInk2,
      paid: paid ?? this.paid,
      paidSoft: paidSoft ?? this.paidSoft,
      overdue: overdue ?? this.overdue,
      overdueSoft: overdueSoft ?? this.overdueSoft,
      draft: draft ?? this.draft,
      draftSoft: draftSoft ?? this.draftSoft,
      sent: sent ?? this.sent,
      sentSoft: sentSoft ?? this.sentSoft,
      partial: partial ?? this.partial,
      partialSoft: partialSoft ?? this.partialSoft,
      warning: warning ?? this.warning,
      warningSoft: warningSoft ?? this.warningSoft,
      shadow1: shadow1 ?? this.shadow1,
      shadow2: shadow2 ?? this.shadow2,
    );
  }

  @override
  InTheme lerp(ThemeExtension<InTheme>? other, double t) {
    if (other is! InTheme) return this;
    return InTheme(
      // Brightness can't lerp — snap at the halfway point. In practice the
      // two sides of the transition share brightness (we only lerp within a
      // theme variant change), so this branch rarely matters.
      brightness: t < 0.5 ? brightness : other.brightness,
      bg: Color.lerp(bg, other.bg, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceAlt: Color.lerp(surfaceAlt, other.surfaceAlt, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      ink2: Color.lerp(ink2, other.ink2, t)!,
      ink3: Color.lerp(ink3, other.ink3, t)!,
      ink4: Color.lerp(ink4, other.ink4, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentInk: Color.lerp(accentInk, other.accentInk, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      accentLime: Color.lerp(accentLime, other.accentLime, t)!,
      rail: Color.lerp(rail, other.rail, t)!,
      railInk: Color.lerp(railInk, other.railInk, t)!,
      railInk2: Color.lerp(railInk2, other.railInk2, t)!,
      paid: Color.lerp(paid, other.paid, t)!,
      paidSoft: Color.lerp(paidSoft, other.paidSoft, t)!,
      overdue: Color.lerp(overdue, other.overdue, t)!,
      overdueSoft: Color.lerp(overdueSoft, other.overdueSoft, t)!,
      draft: Color.lerp(draft, other.draft, t)!,
      draftSoft: Color.lerp(draftSoft, other.draftSoft, t)!,
      sent: Color.lerp(sent, other.sent, t)!,
      sentSoft: Color.lerp(sentSoft, other.sentSoft, t)!,
      partial: Color.lerp(partial, other.partial, t)!,
      partialSoft: Color.lerp(partialSoft, other.partialSoft, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      warningSoft: Color.lerp(warningSoft, other.warningSoft, t)!,
      // Shadows don't lerp cleanly when their list lengths match; we just
      // snap at the halfway point — the visual difference between light and
      // dark shadow alpha is subtle enough that this isn't noticeable.
      shadow1: t < 0.5 ? shadow1 : other.shadow1,
      shadow2: t < 0.5 ? shadow2 : other.shadow2,
    );
  }
}

/// The one border of a form field, for every state it can be in.
///
/// Resting is [InTheme.borderStrong] ([InTheme.border] when disabled); under
/// the mouse it is [InTheme.ink4];
/// focus is the accent at 1.5 px; an error is [InTheme.overdue], and stays so
/// under the mouse. Hover speaks through the border alone — the fill does not
/// move (`theme.dart` sets `hoverColor` transparent): the fill is what makes a
/// field read as a well on its card, a tint flashed a whole rectangle per
/// field as the mouse crossed a form, and focus already speaks through the
/// border, so rest, hover and focus are one ramp. The width changes for focus
/// only, or text would shimmer as the mouse passed. A disabled field does not
/// react: the stronger border says "you can type here".
///
/// Pass it as `InputDecoration.border` and set NO `enabledBorder` /
/// `focusedBorder` / `errorBorder`: `InputDecorator` resolves states only on
/// `border`, and any of the others, once set, wins over it.
InputBorder inFieldBorder(InTheme tokens, {double radius = InRadii.r2}) {
  return WidgetStateInputBorder.resolveWith((states) {
    final focused = states.contains(WidgetState.focused);
    final Color color;
    if (states.contains(WidgetState.error)) {
      color = tokens.overdue;
    } else if (focused) {
      color = tokens.accent;
    } else if (states.contains(WidgetState.hovered) &&
        !states.contains(WidgetState.disabled)) {
      color = tokens.ink4;
    } else if (states.contains(WidgetState.disabled)) {
      color = tokens.border;
    } else {
      color = tokens.borderStrong;
    }
    return InFieldOutlineBorder(
      borderRadius: BorderRadius.circular(radius),
      borderSide: BorderSide(color: color, width: focused ? 1.5 : 1),
    );
  });
}

/// The narrowest label gap [InFieldOutlineBorder] cuts. A real floating label
/// is several pixels wide even for one character at Compact's 12 px; the
/// label `LabeledField` hides at Comfortable measures 0, or `FLT_MIN`.
const double kMinFieldLabelGap = 1.0;

/// An [OutlineInputBorder] that cuts its label notch only for a label with
/// real width: a gap narrower than [kMinFieldLabelGap] draws the whole top
/// edge.
///
/// `LabeledField` draws a field's label above the box at the Comfortable
/// density and hides the decoration's own label at font size 0. The engine
/// (SkParagraph, native and CanvasKit alike) lays out a zero-size label that
/// holds a space at `FLT_MIN` (1.18e-38) wide rather than 0, and Material's
/// border cuts a notch for any extent above 0 — plus `gapPadding` on each
/// side, so every two-word label left an 8 px nick in the top edge near the
/// start (`docs/form-fields.md` § A label above the box cuts no notch in its
/// border). Under Compact the label floats inside the border and is wide, so
/// it keeps its notch.
///
/// Every outlined field in `lib/` uses this class, never a bare
/// [OutlineInputBorder] (`test/lint/field_outline_border_test.dart`): a
/// decoration's own `border` wins over the theme's.
class InFieldOutlineBorder extends OutlineInputBorder {
  const InFieldOutlineBorder({
    super.borderSide,
    super.borderRadius,
    super.gapPadding,
  });

  @override
  InFieldOutlineBorder copyWith({
    BorderSide? borderSide,
    BorderRadius? borderRadius,
    double? gapPadding,
  }) {
    return InFieldOutlineBorder(
      borderSide: borderSide ?? this.borderSide,
      borderRadius: borderRadius ?? this.borderRadius,
      gapPadding: gapPadding ?? this.gapPadding,
    );
  }

  @override
  InFieldOutlineBorder scale(double t) {
    return InFieldOutlineBorder(
      borderSide: borderSide.scale(t),
      borderRadius: borderRadius * t,
      gapPadding: gapPadding * t,
    );
  }

  // The focus and hover transitions lerp between two borders; the base class
  // returns a plain OutlineInputBorder, which would bring the nick back for
  // the length of the animation.
  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) {
    final lerped = super.lerpFrom(a, t);
    return lerped is OutlineInputBorder ? _of(lerped) : lerped;
  }

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) {
    final lerped = super.lerpTo(b, t);
    return lerped is OutlineInputBorder ? _of(lerped) : lerped;
  }

  static InFieldOutlineBorder _of(OutlineInputBorder border) =>
      border is InFieldOutlineBorder
      ? border
      : InFieldOutlineBorder(
          borderSide: border.borderSide,
          borderRadius: border.borderRadius,
          gapPadding: border.gapPadding,
        );

  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    double? gapStart,
    double gapExtent = 0.0,
    double gapPercentage = 0.0,
    TextDirection? textDirection,
  }) {
    super.paint(
      canvas,
      rect,
      gapStart: gapStart,
      gapExtent: gapExtent < kMinFieldLabelGap ? 0.0 : gapExtent,
      gapPercentage: gapPercentage,
      textDirection: textDirection,
    );
  }
}

/// Reads the brightness-appropriate tokens from the current [Theme].
extension InThemeContext on BuildContext {
  InTheme get inTheme => Theme.of(this).extension<InTheme>()!;
}

/// User-selectable light palette. Each value maps to a named [InTheme]
/// preset; the user's [CustomTheme] overrides (if any) layer on top via
/// [ThemeController.lightTokens]. Persisted as `DevicePrefKeys.lightVariant`.
enum LightVariant { sand, mist, paper }

/// User-selectable dark palette. See [LightVariant].
enum DarkVariant { espresso, midnight, carbon }

extension LightVariantTokens on LightVariant {
  InTheme get tokens => switch (this) {
    LightVariant.sand => InTheme.lightSand,
    LightVariant.mist => InTheme.lightMist,
    LightVariant.paper => InTheme.lightPaper,
  };
}

extension DarkVariantTokens on DarkVariant {
  InTheme get tokens => switch (this) {
    DarkVariant.espresso => InTheme.darkEspresso,
    DarkVariant.midnight => InTheme.darkMidnight,
    DarkVariant.carbon => InTheme.darkCarbon,
  };
}

/// The curated set of [InTheme] tokens a user can override on top of the
/// selected preset. Accent is intentionally **not** here — it stays the
/// existing per-user `accent_color` setting (applied through `buildInTheme`'s
/// `accentOverride:` so `accentSoft` / `accentInk` re-derive).
enum CustomToken { background, surface, ink, border }

/// First enum value in [values] whose `.name` equals [name], else null.
T? _byName<T extends Enum>(List<T> values, Object? name) {
  for (final v in values) {
    if (v.name == name) return v;
  }
  return null;
}

/// The user's per-brightness colour overrides. Each side holds a sparse map
/// of [CustomToken] → colour that layers on whatever preset is selected for
/// that side. Immutable app-config (not a freezed API/domain model);
/// persisted device-local as JSON (`DevicePrefKeys.customTheme`).
@immutable
class CustomTheme {
  const CustomTheme({
    this.lightOverrides = const {},
    this.darkOverrides = const {},
  });

  final Map<CustomToken, Color> lightOverrides;
  final Map<CustomToken, Color> darkOverrides;

  Map<CustomToken, Color> overridesFor(Brightness b) =>
      b == Brightness.dark ? darkOverrides : lightOverrides;

  /// [base] (the selected preset's tokens) with the [side] overrides applied.
  InTheme applyTo(InTheme base, Brightness side) {
    final ov = overridesFor(side);
    if (ov.isEmpty) return base;
    return base.copyWith(
      bg: ov[CustomToken.background],
      surface: ov[CustomToken.surface],
      ink: ov[CustomToken.ink],
      border: ov[CustomToken.border],
    );
  }

  CustomTheme copyWith({
    Map<CustomToken, Color>? lightOverrides,
    Map<CustomToken, Color>? darkOverrides,
  }) => CustomTheme(
    lightOverrides: lightOverrides ?? this.lightOverrides,
    darkOverrides: darkOverrides ?? this.darkOverrides,
  );

  /// Returns a copy with [token] on [side] set to [color].
  CustomTheme withOverride(Brightness side, CustomToken token, Color color) {
    final next = {...overridesFor(side), token: color};
    return side == Brightness.dark
        ? copyWith(darkOverrides: next)
        : copyWith(lightOverrides: next);
  }

  /// Returns a copy with [token] on [side] cleared (reverts to the preset).
  CustomTheme withoutOverride(Brightness side, CustomToken token) {
    final next = {...overridesFor(side)}..remove(token);
    return side == Brightness.dark
        ? copyWith(darkOverrides: next)
        : copyWith(lightOverrides: next);
  }

  static Map<String, dynamic> _encodeOverrides(Map<CustomToken, Color> ov) => {
    for (final e in ov.entries) e.key.name: formatHexColor(e.value),
  };

  static Map<CustomToken, Color> _decodeOverrides(Object? raw) {
    if (raw is! Map) return const {};
    final out = <CustomToken, Color>{};
    for (final e in raw.entries) {
      final token = _byName(CustomToken.values, e.key);
      final color = e.value is String ? parseHexColor(e.value as String) : null;
      if (token != null && color != null) out[token] = color;
    }
    return out;
  }

  /// Legacy blobs may carry `lightBase`/`darkBase`/an `accent` override key —
  /// [_decodeOverrides] silently drops unknown [CustomToken] names and the
  /// base keys are simply ignored, so old data degrades gracefully.
  String toJson() => jsonEncode({
    'light': _encodeOverrides(lightOverrides),
    'dark': _encodeOverrides(darkOverrides),
  });

  /// Tolerant decoder — a bad/legacy blob never breaks app start.
  factory CustomTheme.fromJson(String source) {
    try {
      final m = jsonDecode(source);
      if (m is! Map) return const CustomTheme();
      return CustomTheme(
        lightOverrides: _decodeOverrides(m['light']),
        darkOverrides: _decodeOverrides(m['dark']),
      );
    } catch (_) {
      return const CustomTheme();
    }
  }

  @override
  bool operator ==(Object other) =>
      other is CustomTheme &&
      mapEquals(other.lightOverrides, lightOverrides) &&
      mapEquals(other.darkOverrides, darkOverrides);

  @override
  int get hashCode => Object.hash(
    Object.hashAllUnordered(lightOverrides.entries.map((e) => e.key)),
    Object.hashAllUnordered(lightOverrides.values),
    Object.hashAllUnordered(darkOverrides.entries.map((e) => e.key)),
    Object.hashAllUnordered(darkOverrides.values),
  );
}

/// Default empty custom palette (no overrides — identical to the bare
/// presets).
const defaultCustomTheme = CustomTheme();

/// Brightness-independent dimensions — corner radii.
class InRadii {
  InRadii._();

  /// Marks too thin for [r1] to round as anything but a pill — a scroll
  /// bar's thumb, 10 px wide at rest (docs/scrollbars.md).
  static const double r0 = 3;

  static const double r1 = 6;
  static const double r2 = 10;

  /// Cards. 12, the radius the screen designs draw cards at; 14 rounded a
  /// card a step past its 10 px fields and buttons.
  static const double r3 = 12;
  static const double r4 = 20;
}

/// Brightness-independent dimensions — interactive sizes.
class InSizes {
  InSizes._();

  /// Minimum interactive size on a touch pointer: 48 on Android, Material's
  /// figure and what Android asks for, and 44 everywhere else, the iOS HIG
  /// minimum. Applied only when `Env.isTouchPrimary`, or on a control that is
  /// this size on every platform — pointer platforms keep their denser
  /// metrics. The platform rather than a constant, so it can't sit in a
  /// `const` expression. The sidebar keeps [sidebarTouchTarget]
  /// (docs/touch-targets.md).
  static double get touchTarget =>
      defaultTargetPlatform == TargetPlatform.android ? 48 : 44;

  /// The sidebar's own [touchTarget], 44 on Android too: it keeps the ~19 nav
  /// rows inside a phone viewport, and a 48 px button overflows the 64 px
  /// collapsed rail. See issue #11.
  static const double sidebarTouchTarget = 44;

  /// A button inside a form field, or on its label's line: as tall as the
  /// field's box, 44 on every platform (docs/form-fields.md), so a field with
  /// a button keeps the height of its neighbours.
  static const double fieldTarget = 44;

  /// A button in a wide screen's header, 44 on Android too: [headerBand] is
  /// what lines that header up with the sidebar's company row, and its 24 px
  /// of padding leave 45 for the row.
  static const double headerTarget = 44;

  /// A pointer platform's scroll bar thumb at rest, and under the pointer or
  /// a drag — Material's desktop 8 / 12 px made one step bolder, the fix for
  /// the beta report that the scroll bar was hard to find
  /// (docs/scrollbars.md). Touch platforms keep Material's.
  static const double scrollbarThumb = 10;
  static const double scrollbarThumbActive = 14;

  /// Vertical content padding of a form field. It was 14; with the label on
  /// its own line above the box the box needs no room for one, and every row
  /// of a form is 4 px shorter. The box's height is this twice plus a line of
  /// text, less what the platform's visual density takes (about 36 px on
  /// desktop), so nothing beside a field may assume a number: stretch it to
  /// the field instead (the Discount toggle, `IntrinsicHeight`).
  static const double fieldPadV = 12;

  /// Total height of the app's top header band — the sidebar's company-switcher
  /// row and the content pane's header, which sit side by side and must line up
  /// or the seam between them reads as a mistake.
  ///
  /// They do not derive it the same way, which is exactly why it is a shared
  /// constant rather than a coincidence: the content header is
  /// `12 + 44 (FilledButton floor) + 12 + 1 (bottom rule) = 69`, while the
  /// sidebar's is `8 + 46 (CompanySwitcherButton) + 8 = 62`. Left to their own
  /// arithmetic they drifted 7 px apart.
  ///
  /// A **floor**, never a fixed height: content that grows at a large text
  /// scale must be able to push past it rather than have its descenders sliced.
  ///
  /// This is the **total** including the 1-px rule at the bottom. The two sites
  /// draw that rule differently — the content header as a `Border` inside its
  /// own constrained box, the sidebar as a sibling `Container(height: 1)` — so
  /// the sidebar subtracts it. Comparing the constant against a screenshot is
  /// what it is for, which is why it counts the rule rather than excluding it.
  static const double headerBand = 69;

  /// The row inside [headerBand]: the band less its 12 px of padding above
  /// and below. The height of one line of the list header — the token search
  /// field with nothing wrapped, and the slot each button beside it is centred
  /// in. A **floor** for the same reason the band is: the search field grows
  /// past it when its chips wrap, and so does the header around it.
  static const double headerRow = headerBand - 24;
}

/// Brightness-independent dimensions — spacing scale.
///
/// `xs`, `sm`, `xl`, `xxl` are plain `static const` values for math
/// contexts (`kKanbanCardWidth`, gap calculations).
///
/// `md` and `lg` are **responsive** — they read [BuildContext] and
/// return different values above/below [Breakpoints.wide] (600 px):
///
/// | Token | narrow (<600) | wide (≥600) |
/// |-------|---------------|-------------|
/// | `md`  | 8 px          | 12 px       |
/// | `lg`  | 12 px         | 16 px       |
///
/// Wide values match the previous static constants, so desktop visuals
/// are unchanged. Narrow viewports breathe less — fewer wasted pixels
/// on phone-sized layouts. See **CLAUDE.md § Design system (v2)** for
/// the canonical card-padding rule.
///
/// Because `md` / `lg` now take a context they aren't compile-time
/// constants — drop `const` from any `EdgeInsets.all(InSpacing.lg(ctx))`
/// or `SizedBox(width: InSpacing.md(ctx))` literal that wraps them.
class InSpacing {
  InSpacing._();

  static const double xs = 4;
  static const double sm = 8;
  static const double xl = 24;
  static const double xxl = 32;

  /// Medium gap. 8 px narrow, 12 px wide.
  static double md(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= 600 ? 12 : 8;

  /// Large gap. 12 px narrow, 16 px wide. The canonical card-interior
  /// padding (see CLAUDE.md § Design system v2).
  static double lg(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= 600 ? 16 : 12;
}

/// Brightness-independent motion: the durations and curves every crafted
/// transition uses, so screens share one rhythm instead of each inventing
/// its own numbers (docs/first-run-welcome.md).
///
/// Read durations through [InMotion.of] wherever the motion is decorative:
/// it answers [Duration.zero] under `MediaQuery.disableAnimations`, so the
/// reduced-motion path is the same code with nothing moving.
class InMotion {
  const InMotion._(this._enabled);

  final bool _enabled;

  /// A quick acknowledgement: a crossfade, an exit.
  static const Duration fast = Duration(milliseconds: 150);

  /// An element entering or changing place.
  static const Duration base = Duration(milliseconds: 240);

  /// A larger surface moving, or a bar filling.
  static const Duration slow = Duration(milliseconds: 320);

  /// Things arriving.
  static const Curve out = Curves.easeOutCubic;

  /// Things leaving.
  static const Curve in_ = Curves.easeInCubic;

  /// Things travelling from one state to another.
  static const Curve move = Curves.easeInOutCubic;

  static InMotion of(BuildContext context) =>
      InMotion._(!(MediaQuery.maybeDisableAnimationsOf(context) ?? false));

  /// Whether decorative motion should play at all.
  bool get enabled => _enabled;

  /// [d] when motion is on, [Duration.zero] when the user asked for less.
  Duration call(Duration d) => _enabled ? d : Duration.zero;
}

/// Tooltip hover delays — two tiers, nothing in between (`docs/tooltip-delays.md`).
///
/// Material's own default is zero, which pops a tooltip the instant the
/// pointer crosses a control on its way somewhere else.
class InTooltip {
  InTooltip._();

  /// The tooltip is the control's only label: an icon button, the collapsed
  /// rail, truncated text. The theme default, so a `Tooltip` without its own
  /// `waitDuration` gets this.
  static const Duration labelDelay = Duration(milliseconds: 700);

  /// The tooltip adds to a label already on screen: a shortcut hint on a
  /// labelled button or row, what a count counts, "Copy", a format hint.
  static const Duration hintDelay = Duration(milliseconds: 1500);
}

/// One initials-avatar colour: a soft tinted [background] and the darker (in
/// light) or lighter (in dark) [ink] of the same hue drawn on it.
///
/// Read through [InTheme.avatarTints] (via `avatarTintFor` in
/// `lib/ui/core/widgets/avatar_tint.dart`) — never introduce a parallel
/// palette in feature code.
@immutable
class InAvatarTint {
  const InAvatarTint({required this.background, required this.ink});

  final Color background;
  final Color ink;
}

/// The eight avatar hues as soft tint + ink pairs, light then dark.
///
/// **Index *n* is the same hue in both lists** (jade, blue, amber, purple,
/// red, teal, forest, magenta) — `avatarTintFor` hashes a seed to an index, so
/// an entity keeps its hue across themes; only the lightness moves. Each pair
/// was derived from the old saturated swatch's hue (HLS lightness 0.88 /
/// 0.25 light, 0.24 / 0.82 dark) and clears WCAG AA 4.5:1 with room to spare
/// (5.4:1 at the weakest, teal light). The old white-on-swatch pairs did not:
/// white on the amber `#B07A1F` was ~3.7:1. `avatar_tint_test` holds every
/// pair to 4.5:1.
const List<InAvatarTint> _kAvatarTintsLight = [
  InAvatarTint(background: Color(0xFFCDF4E3), ink: Color(0xFF176845)), // jade
  InAvatarTint(background: Color(0xFFCDDCF4), ink: Color(0xFF12366D)), // blue
  InAvatarTint(background: Color(0xFFF4E5CD), ink: Color(0xFF6C4B13)), // amber
  InAvatarTint(background: Color(0xFFE1D2EF), ink: Color(0xFF41225E)), // purple
  InAvatarTint(background: Color(0xFFF4D1CD), ink: Color(0xFF681F17)), // red
  InAvatarTint(background: Color(0xFFCDEFF4), ink: Color(0xFF0C6774)), // teal
  InAvatarTint(background: Color(0xFFD7F0D1), ink: Color(0xFF2B5F20)), // forest
  InAvatarTint(
    background: Color(0xFFF2CEDB),
    ink: Color(0xFF651A35),
  ), // magenta
];

/// [InTheme.avatarSolids]: 5.1.30's `InAvatarPalette` swatches, white on
/// each — the solid look wide list rows keep. Same hue order as the tints.
const List<InAvatarTint> _kAvatarSolids = [
  InAvatarTint(background: Color(0xFF1F8A5B), ink: Color(0xFFFFFFFF)), // jade
  InAvatarTint(background: Color(0xFF2A6FDB), ink: Color(0xFFFFFFFF)), // blue
  InAvatarTint(background: Color(0xFFB07A1F), ink: Color(0xFFFFFFFF)), // amber
  InAvatarTint(background: Color(0xFF7A3FB0), ink: Color(0xFFFFFFFF)), // purple
  InAvatarTint(background: Color(0xFFC0392B), ink: Color(0xFFFFFFFF)), // red
  InAvatarTint(background: Color(0xFF0E7C8C), ink: Color(0xFFFFFFFF)), // teal
  InAvatarTint(background: Color(0xFF3F8B2F), ink: Color(0xFFFFFFFF)), // forest
  InAvatarTint(
    background: Color(0xFFD04A7A),
    ink: Color(0xFFFFFFFF),
  ), // magenta
];

const List<InAvatarTint> _kAvatarTintsDark = [
  InAvatarTint(background: Color(0xFF265440), ink: Color(0xFFB4EED5)), // jade
  InAvatarTint(background: Color(0xFF233757), ink: Color(0xFFB0CAF2)), // blue
  InAvatarTint(background: Color(0xFF574423), ink: Color(0xFFF1D9B1)), // amber
  InAvatarTint(background: Color(0xFF3E2C4F), ink: Color(0xFFD2BBE7)), // purple
  InAvatarTint(background: Color(0xFF542A26), ink: Color(0xFFEEB9B4)), // red
  InAvatarTint(background: Color(0xFF225259), ink: Color(0xFFAFEBF4)), // teal
  InAvatarTint(background: Color(0xFF314F2B), ink: Color(0xFFC2E8BA)), // forest
  InAvatarTint(
    background: Color(0xFF532837),
    ink: Color(0xFFECB6C9),
  ), // magenta
];

/// The two candidates [InTheme.onAccent] chooses between, and their
/// pre-computed luminances.
///
/// Near-black rather than pure black because nothing else in the palette is
/// `#000000`; its luminance is small but **not** zero, which is exactly the
/// assumption that made the first cut of the selector pick the wrong one on
/// the stock accent.
const Color _kOnAccentLight = Color(0xFFFFFFFF);
const Color _kOnAccentDark = Color(0xFF10161C);
const double _kOnAccentLightLuminance = 1;
const double _kOnAccentDarkLuminance = 0.00768;

/// Relative luminance per WCAG 2.x. `Color.r/g/b` are already 0..1.
double _relativeLuminance(Color c) {
  double channel(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b);
}

/// WCAG contrast ratio between two relative luminances, either order.
double _contrastRatio(double a, double b) {
  final hi = a > b ? a : b;
  final lo = a > b ? b : a;
  return (hi + 0.05) / (lo + 0.05);
}

/// WCAG 2.x contrast ratio between two colours (alpha ignored), either order.
double colorContrast(Color a, Color b) =>
    _contrastRatio(_relativeLuminance(a), _relativeLuminance(b));

/// [color], made opaque, with its HSL lightness walked away from [background]
/// one percent at a time until it reaches [minRatio] against it — darker on a
/// light background, lighter on a dark one; hue and saturation are kept.
/// Returned unchanged (but opaque) when it already clears [minRatio]; the
/// walk stops at black / white if the ratio is unreachable.
///
/// Exists because the accent is the user's own pick (`accent_color`, any hex
/// from the custom picker, React or v1): a white accent on a white card drew
/// the primary button, the tab underline and the active badge as nothing at
/// all (docs/accent-colour.md).
Color withMinContrast(Color color, Color background, double minRatio) {
  final opaque = color.withAlpha(0xFF);
  final bgL = _relativeLuminance(background);
  if (_contrastRatio(_relativeLuminance(opaque), bgL) >= minRatio) {
    return opaque;
  }
  // The direction is the background's, not the theme's brightness: a custom
  // surface can be anything. 0.179 is where black and white contrast equally.
  final darken = bgL > 0.179;
  final hsl = HSLColor.fromColor(opaque);
  var out = opaque;
  for (var step = 1; step <= 100; step++) {
    final l = (hsl.lightness + (darken ? -step : step) / 100).clamp(0.0, 1.0);
    out = hsl.withLightness(l).toColor();
    if (_contrastRatio(_relativeLuminance(out), bgL) >= minRatio) break;
    if (l == 0.0 || l == 1.0) break;
  }
  return out;
}
