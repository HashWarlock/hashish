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

## Approved browser scripts

On **My Map**, select **Coding** on a product that has a component or API. It opens **Components** for that product. The Vrooms icon opens the product’s room directory. Use [Map shortcuts](plugins.md#choose-map-shortcuts) to hide either action. If the optional script fails, open the product and expand **Components** directly. Use **Refresh** to retry. A missing or incorrect build approval prevents publication at host startup.

### How the map loads an action

1. The [host](../../hashish/internal/canvas/facets.v) pairs the embedded source with a separately reviewed plugin name and SHA-256 pin. The [V registry](../../hashish/internal/chord/registered.v) checks all pairs before publishing. Each source must be valid UTF-8 with no NUL, between 1 and 1,048,576 bytes. Up to 64 distinct names are allowed. A name uses dot-separated segments starting with a lowercase letter and containing lowercase letters, digits, hyphens or underscores. The total limit is 128 bytes.
2. The host wraps the approved expression as a Chord registration and computes browser subresource integrity over the **wrapped bytes**. The URL contains the plugin name and **source digest**. The public manifest is part of the app script. Like other static files, the embedded script is available by exact GET on the local host. It contains no room data, credentials or sign-in state. The server never resolves a client path on disk.
3. The [map session](../../hashish/internal/engine/map_slots.v) computes eligible product IDs from the freshly authorized snapshot. It checks the signed-in identity, direct `map.view` access and either visible components or permission to read the room directory. Product data cannot specify a script or alter its approval.
4. The [browser adapter](../../cmd/vroom_facets/loader.js) shares one in-flight request for the approved script. It uses the existing same-origin content policy and the browser's integrity check. The [V WebAssembly decisions](../../cmd/vroom_facets/choices.v) require a single callable registration with the expected name and digest from the loading element. Repeated registrations, mismatches, load errors and a five-second timeout retire that load.
5. The adapter provides only `@hashish/vroom/map` through `require`. Its default export must be a facet with a setup function. Setup declares one synchronous action matching the approved name, either `components` or `rooms`. The host owns the button, localized label and navigation. Removing access retires the action for the affected product. A delayed load cannot reattach a withdrawn button.

The [example](../../hashish/internal/canvas/components.js) runs in the page's JavaScript context. Only trusted, build-reviewed code belongs there. The import list does not isolate a script from browser globals. The current app loads each of two embedded actions on demand. External scripts, arbitrary plugin installation, combined bootstrap bundles, plugin stylesheets and terminal script isolation remain separate work.

See [validation and local measurements](quality.md#registered-browser-scripts) for the pinned script comparison and reproduction commands.

## Reproduce the checks

Use Node 24, a local Git repository containing the pinned Pi commit and the project’s V compiler.

```sh
node scripts/vroom-themes-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc hashish/internal/chord/themes_test.v
node test/integration/pane-themes.test.mjs
```

The [generator](../../scripts/vroom-themes-conformance.mjs) reads the pinned source and test palettes from Git objects. Use `--write` to regenerate the fixture after reviewing a pin change. The [native replay](../../hashish/internal/chord/themes_test.v) checks both fallback palettes, seven base roles, 24 selections, nine CSS maps and 96 terminal combinations. A single digest covers the ordered 256-color results for a 16 × 16 × 16 RGB sample and all 256 greys. The [browser module test](../../test/integration/pane-themes.test.mjs) shares eight of the 24 selection cases.
