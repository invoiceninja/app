# Muted text contrast

Companion to CLAUDE.md § Design system (v2). Why the muted ink (`InTheme.ink3`) has the values it has, what else it draws, and the test that holds it.

## Muted text clears 4.5:1 on every ground it is drawn on

**`ink3` is text, so every preset holds it at 4.5:1 or better on the page, a card, a field, the neutral, accent and amber fills, and a row under the pointer (`test/app/muted_ink_contrast_test.dart`).** It was tuned as a colour for hints and icons, then spread to client names, paid amounts, times and a form's help lines. It measured 3.98:1 on a white card and 3.62:1 on the page in Sand, and under 4.5:1 somewhere in all six presets. Android and WCAG both ask 4.5:1 of small text.

| Preset | Was | Now | On the page | On a card | On a field |
|---|---|---|---|---|---|
| Sand | `#857F73` | `#6D685E` | 5.0 | 5.5 | 5.3 |
| Mist | `#7A7E85` | `#63676C` | 4.9 | 5.7 | 5.3 |
| Paper | `#7C7C82` | `#69696E` | 5.5 | 5.2 | 5.0 |
| Espresso | `#857F73` | `#9B968B` | 6.3 | 5.7 | 5.1 |
| Midnight | `#7A7E88` | `#90939B` | 6.2 | 5.6 | 5.1 |
| Carbon | `#7D7D7D` | `#929292` | 6.8 | 6.2 | 5.8 |

Each keeps its preset's hue and saturation and moves only in lightness, just far enough, so it stays a clear step (about 1.6:1) from `ink2`.

- **The light presets' `draft` is the same grey and moved with it**: the hand-drawn Archived labels write it on `draftSoft`, where it read 3.3:1.
- **What else `ink3` draws only gets clearer**: the off switch's outline and knob, the desktop scroll bar's thumb, row icons and chevrons, the Expenses line in the dashboard chart. Disabled is still `ink4`, which none of them reach.
- **The step from an idle icon (`ink3`) to a selected one (`ink`) narrowed** from about 4:1 to 2.7–3.2:1, still the strongest cue without a hue (`SidebarNavItem`).
- **A user's own surface colour (`CustomToken.surface`) is not re-checked.**
- `ink2` stays the choice for a label that names a value or a line that carries real information; `ink3` is for what supports it.
