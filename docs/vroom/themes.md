# Chord theme decisions

The [native V module](../../hashish/internal/chord/themes.v) follows [Chord’s theme functions](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/surfaces/themes.ts) at the [recorded revision](upstream.json). See the [Pi license](PI-LICENSE).

## Choose a theme

Pass contributions to `active_theme` in registry order. Chord orders contributions by plugin name. The selected ID must match the current mode. An unset, missing or wrong-mode ID selects the first theme of that mode. When that mode has no contributions, `fallback_theme` supplies Chord’s neutral light or dark palette.

The browser uses a [separate V selector](../../cmd/vroom_canvas/themes.v) for Paper, Midnight and Grove in that order. The [shared fixture](../../hashish/internal/chord/testdata/pi-themes.json) checks these choices in both modes.

| Dashboard preference | Light appearance | Dark appearance |
| --- | --- | --- |
| System | Paper | Midnight |
| System · Grove | Grove | Midnight |

The fixture uses synthetic colors for selection tests. The [dashboard stylesheet](../../hashish/internal/canvas/dashboard.css) owns the rendered colors.

## Resolve colors

- `theme_variables` prefixes color roles with `--`, then applies web properties in the same namespace. Web properties win on a collision. Values are opaque strings. A renderer must authorize CSS values before applying them.
- `terminal_color` checks the terminal override, theme role and mode fallback in order. A malformed value stops the lookup. Missing or invalid colors return the terminal default for the requested layer, `39` for foreground and `49` for background.
- A one-to-three-digit decimal index from 0 through 255 retains its spelling. Six-digit hexadecimal colors use RGB at true color depth. At 256 colors the closest xterm cube color competes with the closest grey by squared RGB distance. Ties favor the lower cube component and then the cube over grey.

The native module returns data only. It emits no escape sequences, loads no plugin assets and performs no I/O. The [native surface host](surfaces.md) adds live registration, per-view selections, validated palette variables and styled terminal output. The host application decides where to apply the variables.

## Reproduce the checks

Use Node 24, a local Git repository containing the pinned Pi commit and the project’s V compiler.

```sh
node scripts/vroom-themes-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc hashish/internal/chord/themes_test.v
node test/integration/pane-themes.test.mjs
```

The [generator](../../scripts/vroom-themes-conformance.mjs) reads the pinned source and test palettes from Git objects. Use `--write` to regenerate the fixture after reviewing a pin change. The [native replay](../../hashish/internal/chord/themes_test.v) checks both fallback palettes, seven base roles, 24 selections, nine CSS maps and 96 terminal combinations. A single digest covers the ordered 256-color results for a 16 × 16 × 16 RGB sample and all 256 greys. The [browser module test](../../test/integration/pane-themes.test.mjs) shares eight of the 24 selection cases.
