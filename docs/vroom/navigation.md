# Terminal navigation

[The V picker](../../hashish/internal/roomterminal/navigation.v) takes one key, a zero-based selection, the item count and the available number of body rows. It returns the selected index, the half-open range of rows to display and independent activation and cancellation flags. The host decides what an activation opens and where cancellation returns.

| Key | Result in the picker |
| --- | --- |
| Up or Down | Move one row. Wrap from the first row to the last or vice versa. |
| Page Up or Page Down | Move by the number of visible body rows. Stop at the first or last item. |
| Home or End | Jump to the first or last item. These shortcuts are Vroom additions. |
| Enter | Activate the highlighted row when it exists. |
| Escape or Ctrl+C | Signal cancellation, even on an empty list. The host can intercept Ctrl+C to quit. |
| Empty input | Recompute the selection and visible range after a resize or a change to the list. |

The selection stays near the middle of the visible rows until either edge prevents centering. For example, in a 20-item picker with six visible rows, index 10 shows indices 7 through 12. Page Down selects index 16. Another Page Down stops at 19, then Down wraps to zero.

If the list shrinks, the picker clamps the previous index to the last item. With no items it returns an empty range and index zero as a placeholder. A nonpositive height falls back to one body row. The calculations bound each addition before it runs, even when the size or requested index reaches the largest V integer.

## Reference behavior

The [Pi pin](upstream.json) covers two related sources used here.

- Roam’s [terminal keys](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/terminals/keys.ts) and [browser key names](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/src/api/v1/web/key-events.ts) supply the aliases, including `PgUp`, `PPage`, `NPage` and `C-[`.
- The same commit’s companion `packages/tui` supplies [SelectList](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/tui/src/components/select-list.ts), [key matching](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/tui/src/keys.ts) and [default bindings](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/tui/src/keybindings.ts). That package sits outside the three primary inventory trees. The picker uses its keyboard decisions and centering as a reference for Vroom.

The [comparison script](../../scripts/vroom-navigation-conformance.mjs) reads those five Git blobs at the pinned revision. It replays 18 Roam aliases, 21 complete legacy terminal sequences and 399 Pi picker outcomes. The sequence check includes Home and End recognition. The selection comparison omits these two jumps because Pi’s picker leaves them unbound. Empty-list comparisons use the observable selection, which is absent even if the upstream private cursor moves.

[Native tests](../../hashish/internal/roomterminal/navigation_test.v) replay the [saved fixture](../../hashish/internal/roomterminal/testdata/pi-navigation.json), cover the added jumps, and check 6,480 combinations of key, count, index and height. These are bounded tests. Rendering, mouse selection, customized bindings, Kitty protocol packets and host-specific input decoding are outside this comparison.

```sh
node scripts/vroom-navigation-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc hashish/internal/roomterminal/navigation_test.v
```
