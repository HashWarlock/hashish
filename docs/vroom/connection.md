# Chord connection lifecycle

The [V connection loop](../../hashish/internal/chord/connection.v) implements the decisions in Pi’s pinned [`keepConnected`](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/surfaces/connection.ts). It accepts timestamped events and returns ordered instructions for a client. The [native Vroom follower](link.md#recover-a-live-reader) drives the loop over a local Chord process. It owns its clock and serializes timers, incoming bytes, controls and retry answers. The browser has a separate refresh policy.

## Drive one connection

Create one `chord.ConnectionLoop{}` per client session. Start it once. Call `advance` from a single event queue and apply each returned batch in order. Queue callbacks that arrive during a batch until the batch completes. Supply the monotonic time at delivery in milliseconds. Set `offline` when the device is known to be offline.

| Intent | Client action | Event to send back |
| --- | --- | --- |
| `watch`, `unwatch` | Attach or remove the wake listener. | Send `wake` when the client becomes visible, reconnects to a network or changes networks. |
| `report` | Display `state` as connecting, connected or waiting. | None |
| `open` | Start a link and retain its ID. | Send `opened`, `received` for each frame including pings, and `closed` with that link ID. |
| `close` | End the named link immediately. The loop already accounts for the local close. | A later close notification is harmless. |
| `schedule`, `cancel` | Set or clear a one-shot timer by ID. `due_ms` is an absolute deadline on the same clock. | Send `timer` with the scheduled ID at or after the deadline. Even a timer due now gets a separate turn. |
| `can_retry` | Ask the application asynchronously whether to keep trying. | Return `retry_allowed`, `retry_denied` or `retry_rejected` with the question ID. |

The client sends `start`, `wake` and `stop` with ID zero. All other events echo the ID issued for their handle. Keep IDs local to one loop. A stale link, superseded timer or earlier policy answer cannot act on its replacement. An early timer event leaves the deadline armed. A backward clock or an unsafe time near the integer limit returns an error before state changes.

## Timing and recovery

* A connection attempt times out after **20 seconds**. Opening the link cancels the timeout. A connection open for at least **10 seconds** resets the next retry delay.
* The delay starts at **250 ms** and doubles to **5 seconds**. A known offline device waits 5 seconds. A wake starts a pending retry immediately. The first close within 26 seconds of a wake also schedules an immediate attempt. Each close advances the delay, including an immediate or offline retry.
* On an open link, a wake schedules a silence check after at least **1 second**, once the most recent frame would be more than **25 seconds** old. A new wake replaces the check. A fresh frame during the grace period can keep the link open. A wake while connecting leaves the handshake deadline alone.
* The retry timer runs while the application checks whether to continue. Multiple closes share one pending question. A denied retry stops even a replacement that has already connected. A rejected promise permits another attempt. This check only controls reconnects. Each client still has to authenticate and enforce product permissions independently.
* Send `stop` to remove the listener, cancel active timers and close the link. Stopping an active attempt reports waiting once. Check `stopped()` to distinguish a terminal loop from one awaiting a retry. Starting again requires a new instance.

## Verify against the pinned source

Run from the Hashish root with Node 24, V and a local Pi repository containing the [pinned commit](upstream.json).

```sh
node scripts/vroom-connection-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc hashish/internal/chord/connection_test.v
```

The [comparison script](../../scripts/vroom-connection-conformance.mjs) verifies the Chord tree, loads the connection module from Git and executes it with a controlled clock, links, timers and promises. It records observable effects, including cancellation of live timers and the order of state changes. Use `--write` to regenerate the [fixture](../../hashish/internal/chord/testdata/pi-connection.json) after reviewing a source update.

The [native tests](../../hashish/internal/chord/connection_test.v) replay **32 traces, 261 events and 633 intents**. They check the displayed state, active link and timer after each event. Separate V cases cover invalid timestamps, stale IDs, one-time startup, terminal shutdown and 2,000 consecutive drops. The comparison performs no network I/O. The [live host tests](../../hashish/internal/engine/follow_test.v) run separately over real child pipes with a controlled clock. They interrupt a page, check retry timing, inject old callbacks, take the reader offline, wake it and exhaust its retry budget. The [signed-in test](../../test/integration/vroom-link.mjs) changes access during an outage. Automatic browser lifecycle signals and remote connectivity remain open.

For an authenticated gateway, see [relay admission and revocation](bridge.md#connect-the-relay). The host supplies both socket adapters and restricts access to a fixed product endpoint.
