# Vroom dashboard

After [signing in and launching Vroom](README.md#launch-from-a-product), select **Dashboard** at the top of My Map. Choose **Add tile** to pin a product, an active Vroom or a metric. Drag a tile onto another to change the order. Select a tile and choose **Small**, **Wide** or **Large** to change how much it shows. **Details** opens the underlying counts, record links or room shortcut. **Reset layout** restores the starting tiles and keeps your theme.

## Try it

1. Choose **Add tile** and search for a product, a room or a measure such as Components. Select an existing tile or add a new one.
2. Press **/** and enter `summary`. The chat displays the current tile's authorized data. If two products have a tile with the same name, include the product name or use the tile library.
3. Enter `move right`, `size wide` or `theme midnight`. Try `undo` to reverse one change. On a touch screen, use the directional pad to navigate. Toggle **Move tile** to move the selected tile with the pad.
4. Press **Alt + V** or the microphone button. Choose **Listen once**, speak one command and review the text. Edit it before pressing Enter. Press Alt + V again to cancel listening.

The chat recognizes a limited set of commands and tile questions locally. Type `help` for examples. The command log lives in the open dashboard and clears when the data changes. It never posts messages to a room, invokes a model, deploys services or approves a release. To talk with teammates, select a room tile and choose **Details → Open Vroom**.

Speech recognition needs a supported browser, a secure context and microphone access. A browser can send audio to its speech recognition provider. Avoid speaking sensitive information. Hashish stores no audio or command transcripts. Keyboard, touch and typed commands work without microphone access.

## Shortcuts

Click a tile to give the dashboard keyboard focus. Text fields retain their normal editing keys.

| Action | Keys |
| --- | --- |
| Select the nearest tile in a direction | Arrow keys |
| Move the selection in that direction | Shift + arrow |
| Inspect the focused tile | Enter |
| Add or find a tile | A |
| Cycle size | R |
| Cycle Paper, Midnight and Grove | T |
| Undo a layout change | Ctrl + Z or Command + Z |
| Focus chat | / |
| Start or stop voice input | Alt + V |
| Close a dialog or return from chat | Escape |
| Show shortcuts | ? |

## What persists

The native V host stores one personal layout per signed-in user and set of products in `.hashstack/dashboard.sqlite` in the primary product directory. It stores a scope digest, revision, theme and up to 48 unique tile IDs with sizes. Saving personal preferences does not change the shared product map. A stale revision triggers a reload so an older tab cannot silently overwrite the newer layout.

Each request checks every product through its own policy. Room tiles require `vroom.read` and case counts require `case.get`. Archived rooms and inaccessible tiles are hidden. They can return when access is restored unless the filtered layout has been saved in the meantime. Product, room and metric values come from refreshed map data. A saved tile grants no access to a source. Map dashboard operations appear in the normal authenticated trace.

The [two-product demo](../../products/README.md#board-storage-and-access) has a separate set of sample tiles. Try `why is Billing blocked?`, `add Billing` and **After fixes**. Layouts are personal there too. Only the service matrix's review marks and row order are shared. Native Vroom messages and credentials stay out of the demo.

## Verification

The [V contracts](../../hashish/internal/contracts/dashboard.v) cover routing, metric grants, layout validation, tile eligibility and revision transitions. Database I/O, rendering and speech recognition are outside these proofs. After building the CLI, use Node 24 with Playwright and Chromium for the optional browser checks.

```sh
.tools/v/v -cc gcc test hashish/internal/dashboard hashish/internal/canvas
bash scripts/verify.sh
node --test test/integration/canvas-ui.mjs
node --experimental-sqlite --test test/integration/dashboard-ui.mjs
```

The browser tests intercept network requests and simulate speech recognition. They exercise the shipped UI with synthetic identities and data. Set `CHROMIUM_PATH` if you use a system Chromium binary.
