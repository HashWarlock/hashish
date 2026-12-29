# Terminal bridge

The [channel](../../hashish/internal/chord/tui_channel.v) and [terminal](../../hashish/internal/chord/tui_bridge_terminal.v) implement the client side of Chord’s [channel.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/tui/channel.ts) and [terminal.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/tui/terminal.ts). See the [pinned inventory](upstream.json) and [license](PI-LICENSE).

## Owner loop

Create a `sandbox_channel(start, send)` with typed launch metadata and a local callback. Pass the same channel by reference to `bridge_terminal(mut channel)`. Serialize all calls on one thread. The owner delivers each typed `LauncherMessage` through `channel.dispatch`. The callback receives each `SandboxMessage` in order. The [sandbox frame encoder](../../hashish/internal/chord/tui_channel_frame.v) converts it to bytes for the launcher's [pipe reader](pipe.md).

| Operation | Behavior |
| --- | --- |
| `on_input`, `on_resize`, `remove` | Register a listener and keep its token for removal. The terminal updates its dimensions before notifying its listeners. The channel retains the original launch dimensions. |
| `write` | Split complete writes at [frame boundaries](frames.md). The launcher must still [filter output](terminal-filter.md) before displaying it. |
| `request` | Assign a fresh ID to a fetch, base, copy, open or attach request. Its callback receives one reply, refusal or attachment. Unknown or repeated answers are ignored. |
| `open_socket` | Allocate a relay using the same ID sequence as requests. The returned `RelayLink` implements [ByteLink](../../hashish/internal/chord/link_end.v). |
| `outdated`, `exit` | Notify the owner. The owner controls restart or shutdown. |
| `disconnect` | On launcher loss, stop sending, release input and resize listeners, drop open relays and refuse outstanding requests. Further messages are ignored. Create a fresh channel for a new launcher. |

The relay queues owned copies of outgoing bytes until the open notification. Its opened callback runs before that backlog drains. Incoming frames signal receipt before reaching the current listener. Early frames wait for the first listener. A local close sends one close message. A remote drop ends the link without echoing the close. Either operation releases queued bytes. A close during delivery stops the remaining callbacks for that queue.

## Boundaries

- Only an authorized host may execute a request. The V bridge moves data and performs no clipboard operations, URL launches, file reads, network connections or plugin evaluation. Treat metadata, paths, text and attachment bytes as private. The built-in [Vroom terminal](terminal.md) operates independently.
- The native API uses callbacks and positive integer subscription tokens. Completion runs inline after removing the pending ID. Pi resolves a promise. Two registrations receive distinct tokens. A listener added during dispatch starts with the next event. Repeated removal is harmless.
- The native channel accepts positive dimensions, up to 256 subscriptions including the terminal’s size listener, 256 pending requests and eight concurrent relays. The launcher's independent action policy still applies. Request headers must fit 1 MiB after JSON escaping. An individual write can contain up to 17 MiB before splitting.
- Each relay limits messages to 4 MiB and each backlog to 65,536 messages and 8 MiB through the [queue contract](../../hashish/internal/contracts/transport.v). Overflow closes that relay. These limits and explicit cleanup on launcher loss are native safeguards.
- The separate [display renderer](terminal-prompts.md#render-a-terminal-plugin) runs one approved bundle in a restricted process over live pipes. This channel still needs persistent interactive I/O and remote launcher integration.

## Verification

Run from the Hashish root with Node 24, the pinned V compiler and a local Pi Git checkout containing the pinned revision.

```sh
node scripts/vroom-tui-channel-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc hashish/internal/chord/tui_channel_test.v
.tools/v/v -cc gcc hashish/internal/chord/tui_bridge_terminal_test.v
```

The [generator](../../scripts/vroom-tui-channel-conformance.mjs) runs Pi's channel, terminal, link and frame splitter against an in-memory launcher. It waits one promise turn after each event. The [replay](../../hashish/internal/chord/tui_channel_test.v) checks eight traces, 123 events and 91 ordered observations, including terminal sizes, listener replacement, stale replies, reconnecting with a new socket ID and closure during callbacks. All 40 emitted messages match the wire bytes built by Pi's test helper, accepted by Pi's frame reader and decoded by the V reader. Separate [native checks](../../hashish/internal/chord/tui_bridge_terminal_test.v) cover ownership, quotas and disconnect behavior. These are bounded comparisons.
