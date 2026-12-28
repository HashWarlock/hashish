# Live Vroom views

A signed-in native application can open several views of one product room. Each view chooses its own theme, language and terminal color depth. Updating the registered plugins refreshes the open views and keeps their choices. Withdrawing a theme returns the view to the next available theme. The selected theme takes effect again if it returns.

Run the [public V example](../../examples/vroom/surfaces/main.v) from the repository root.

```sh
.tools/v/v -cc gcc run examples/vroom/surfaces
```

```text
Billing  |  1,234 checks
Billing  |  1.234 Tests
Billing  |  Tests 1.234
Billing  |  1.234 Tests
```

The example switches to German, applies a temporary product override, then withdraws it. The same client stays open throughout. It also checks the active theme and retirement of a held reference.

## Host responsibilities

Use `hashish.new_vroom_surfaces(principal, product, room, authorize)` on one UI event loop. The host resolves the principal from the signed-in session and supplies the current product slug and room UUID. Keep all calls and callbacks on that event loop.

The authorization callback receives those three values followed by the plugin and build. Empty plugin and build strings request current room read access. Otherwise check the exact plugin and registered build digest for that viewer and room. The example uses synthetic registrations. A production host must bind the supplied V code to its approved build and consult the live grants. A digest string by itself grants nothing.

- Create a `VroomSurfacePack` for each approved build. Use `theme` for a palette and `catalog` for literal strings and trusted, compiled V functions. The host executes these functions in process. Only install trusted code. There is no dynamic script loader or isolation boundary here.
- Call `reload` with the complete set. Omitting a pack withdraws it. Conflicting or unauthorized candidates leave the installed set in place. Loss of an active grant closes the session at the next check. Wire revocation events to `close` for immediate removal and clear any previously displayed content in the host application.
- Call `mount` with settings, message data and a drawing callback. Use `choose` to change preferences and `set` to replace the watched message. The client receives an initial frame and subsequent changed frames. Use `text` for plain text or `terminal` for filtered text with trusted ANSI styling. Treat report fields as data. Escape text for the destination and never insert it directly into HTML.
- `hold` returns a generation-scoped handle to the current view. `read` rechecks access. The handle expires on unmount, close or the start of any reload, including one that fails. It holds no message callback or saved frame.
- `on_reload` returns a subscription. Each apply advances the revision at start and again at settlement. Use `stop` to unsubscribe, `unmount` to release a view and `close` to retire the host. These operations are safe inside callbacks. Other nested operations are refused. A failed drawing callback detaches that view alone.

The host keeps preferences and messages in memory for the life of a view. It does not change the persisted room transcript or the browser dashboard. The [surface decisions](../../hashish/internal/contracts/surfaces.v) and [sequence proofs](../../test/verification/surface_steps.v) cover the access, revision and delivery conditions. Tests exercise actual callbacks, formatting and display cleanup.

## Input limits

The host accepts 64 packs, 128 themes, 256 catalogs, 4,096 message entries and 256 views and reload listeners combined. Namespaces and message keys are limited to 256 bytes. Each message has exactly `namespace`, `key` and `params`. The first catalog of a declaration fixes the available keys. Parameters are at most 32 strings, finite numbers, booleans or null values. Each string argument and rendered result is limited to 4,096 bytes.

Message functions receive the formatting locale and an argument list. Validate the argument types and count for each key before indexing. Return a V error for invalid input. Failed overrides fall through to the original when available. Reports omit error details. The host copies the message data, checks access before and after rendering, and strips terminal controls and invisible direction overrides before adding color.

Palette entries use `#rrggbb`. A missing base role inherits the built-in color for its mode. Terminal overrides may also use palette indices from 0 through 255. A web override changes the CSS variable only. No script or CSS expression is accepted as a value.

## Regional formatting

Use `hashish.vroom_number`, `hashish.vroom_date` and `hashish.vroom_time` with the formatting locale supplied to the callback. A German catalog can render values in Swiss German for a viewer who prefers `de-CH`. Formatters are local to the call.

The [pinned comparison](../../scripts/vroom-surfaces-conformance.mjs) covers `en-US`, `en-GB`, `en-IN`, `de-DE`, `de-AT`, `de-CH`, `fr-FR`, `es-ES`, `pt-BR`, `ja-JP`, `ko-KR`, `zh-Hans` and `zh-TW`. The [formatter](../../hashish/internal/chord/format.v) accepts selected base tags and aliases too. It rejects unsupported tags and out-of-range values. The formatter recognizes supported locale tags directly. Other spellings still pass through canonicalization. Numbers use default decimal grouping with up to three fractional digits and absolute value at most 9,007,199,254,740,991. Dates and times use short Gregorian styles and UTC milliseconds for years 1000 through 9999. Other Intl options, calendars and time zones remain outside this profile.

See the [measurement procedure](quality.md#live-native-views) and [acceptance matrix](acceptance.md).
