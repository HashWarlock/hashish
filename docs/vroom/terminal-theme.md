# Terminal themes and personal choices

A terminal can follow the current light or dark theme as the available themes and a person's selection change. The [V terminal API](../../hashish/internal/chord/terminal_theme.v) builds on the existing [theme selectors](themes.md). The [choice model](../../hashish/internal/chord/terminal_theme_choice.v) holds preferences in memory. These components do not change the signed-in dashboard, its persisted settings or the built-in terminal viewer.

## Apply a theme

`terminal_theme(theme, depth)` creates a renderer. Its `fg(role, text)` and `bg(role, text)` wrap text with the active theme's foreground or background color and reset that layer to the terminal default. The renderer uses the role's terminal override, general color and fallback color in that order. Both true color and the 256-color palette are supported. Formatting preserves the input text. Sanitize untrusted values before styling and [filter output](terminal-filter.md) before display.

`on_change` returns a token. Calling `remove(token)` twice is safe. Each `set(theme)` installs the theme before notifying subscribers in registration order, even when the ID stays the same. A subscriber removed before its turn is skipped.

## Follow a registry

Serialize callbacks on the owning event loop. Treat theme values and their color maps as immutable.

1. Start `follow_active_theme(mode, changed)`. It immediately sends the neutral fallback to `changed`. A terminal owner can call `set` from this callback.
2. Pass contributions in plugin order to `set_registry`. An empty registry is a valid first value. Every delivery runs the selector again.
3. Use `set_pick` to deliver the principal's light and dark IDs. When the first pick keeps the same active theme, it skips a redundant write. Every later pick writes, even if only the other mode changed.
4. Call `set_mode` when the device preference changes. A missing selection uses the first contribution in that mode, then the neutral fallback.
5. Call `stop` to detach the writer and ignore further deliveries. The owner must also release any subscriptions it created on the host.

## Principal choices

`theme_choice` validates a closed JSON object with required `dark` and `light` fields. Each is either `null` for the first theme or a UTF-8 ID of up to 128 Unicode code points. An empty ID can name a contributed theme. A four-byte emoji counts as one code point. A base character and a combining mark count as two.

Use one `ThemeChoices` per authorized host. The host resolves the principal key from authenticated identity. Passing a client-supplied key would allow access to another person's preferences. `choose` validates the pick before changing state. `pick` returns the stored choice or a pair of absent IDs. The store retains the last 10,000 distinct principals to choose. Choosing again moves the key to the end. Reading keeps the order unchanged.

## Verification

Use the [pinned Pi revision](upstream.json) and Node 24. The [generator](../../scripts/vroom-terminal-theme-conformance.mjs) executes the original [terminal renderer](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/tui/theme.ts), [active-theme follower](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/surfaces/active-theme.ts) and [preference facet](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/surfaces/preference.ts) with synthetic deliveries and a memory document. It obtains the ID limit from [theme-choice.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/surfaces/theme-choice.ts) and runs Pi's code point length check. See the [Pi license](PI-LICENSE).

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-terminal-theme-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc hashish/internal/chord/terminal_theme_test.v
```

The [V tests](../../hashish/internal/chord/terminal_theme_test.v) replay the [fixture](../../hashish/internal/chord/testdata/pi-terminal-theme.json) in memory. Color sequences use hexadecimal encoding.

| Behavior | Comparison |
| --- | --- |
| Foreground and background | 210 pairs across two color depths |
| Subscription removal | Two ordered notification logs |
| Initial selection, reload, mode, choice and stop | 14 traces, 116 events, 100 writes including startup |
| Unicode ID limits | 48 lengths checked for each mode |
| Personal choices | 117 reads after nine updates, starting with 9,999 entries |

Native tests additionally check malformed JSON values, invalid UTF-8, invalid updates, subscription bounds, removal during delivery, late results and follower-to-terminal delivery.

## Limits

- V uses a token per registration. Registering the same callback twice creates two subscriptions. Additions during notification start with the next update. Pi uses JavaScript Set iteration. V caps simultaneous subscriptions at 256 and principal keys at 4,096 bytes.
- V rejects a pick before the initial registry delivery and ignores direct mode updates after stop. The owner supplies all registry and preference events. The comparison omits asynchronous host scheduling, writer failures, plugin activation and the remote wire protocol.
- The preference facet is modeled in memory. Document checkpointing, durable restoration, cross-device synchronization, account mapping and principal authorization remain host work.
