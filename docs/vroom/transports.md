# Chord link transports in V

A link moves complete byte messages between two endpoints. Its owner decides when to run callbacks. The [channel](../../hashish/internal/chord/link_channel.v) handles protocol 5 framing, handshakes and liveness. The [room reader](../../hashish/internal/engine/room_link.v) alone decides which transcript the signed-in caller may read.

For an existing product and room, use the [follow example](link.md#try-it). The CLI uses redirected standard input and output. Installing an adapter does not enable a network service or grant access to a product.

## Behavior by adapter

| V implementation | Delivery | Termination |
| --- | --- | --- |
| [ByteLink and LinkEnd](../../hashish/internal/chord/link_end.v) | Register a receiver with `on_message`. Earlier messages arrive first. A new listener replaces the previous one. | Closing drops undelivered messages and clears the listeners. Registering `on_close` after closure runs it immediately. |
| [MemoryLink](../../hashish/internal/chord/link_memory.v) | `memory_link_pair()` gives two ends on one ordered queue. `pump(n)` on either end runs at most n tasks, including replies. Nested pumps return zero. | Local closure takes effect immediately. The peer closes in queue order after earlier sends. |
| [TellingLink](../../hashish/internal/chord/link_telling.v) | Wrap one end and let the wrapper own its close listener. Message delivery passes through unchanged. | Local `close()` calls `link_lost` before the listener. Peer closure calls the listener before `link_closed`. A silent `end()` runs only the listener. |
| [IpcLink](../../hashish/internal/chord/link_ipc.v) | Bind a port's byte and disconnect callbacks. Non-byte messages are ignored. A false send result means the message was queued. | A thrown send, failure callback or peer disconnect ends delivery once. Local close removes listeners before requesting disconnect. |
| [WebSocketLink](../../hashish/internal/chord/link_socket.v) | Supply an existing socket. The adapter requests binary buffers and queues outgoing frames while connecting. | A text frame or failed send requests closure. The adapter handles errors through the socket's final close, then removes remaining listeners. |

One owner must serialize a link's calls and notifications. The in-memory pair snapshots each send so callers can reuse buffers. V uses an explicit pump where Pi uses JavaScript microtasks. The queue never processes a reply recursively. The same endpoint may be closed inside a callback, including during an initial backlog.

## Limits and data access

Each buffered queue holds at most 65,536 messages and 8 MiB of payload. An individual frame can be at most 4 MiB. A zero-length message occupies a slot. Enqueue copies only the bytes in use. Exceeding a limit closes the affected endpoint. These limits apply separately to pending sends and messages that arrived before the receiver registered. The adapter cannot bound another process's own buffers.

The [CLI pipe](../../hashish/internal/engine/room_pipe.v) carries one binding for one product and room. Its control inbox accepts at most 32 pending messages of 1–6,144 bytes each. The launcher rechecks identity, product, policy and the direct read grant on every page. A link cannot grant its peer write access. `describe_message` returns the tuple without attached byte segments. Its JSON can still contain private data. Keep it out of activity and telemetry records.

## Verification

Run `bash scripts/verify.sh --recovery` from the repository root to prove the [send and queue decisions](../../hashish/internal/contracts/transport.v), [heartbeat and fence rules](../../hashish/internal/contracts/channel.v), [reconnect policy](../../hashish/internal/contracts/connection.v) and [reader acknowledgements](../../hashish/internal/contracts/chord_link.v). A queued pong can acknowledge only a ping already sent when it arrived. A Vroom page must contain consecutive revisions starting immediately after the requested cursor. Only an acknowledgement of the outstanding page can advance that cursor.

These proofs use the clock, frame sizes and registration IDs supplied by the adapters. Run the native tests to check the adapters and callback ordering.

The [public API inventory](transport-api.json) maps every symbol from the [pinned link entry point](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/link/index.ts) to a native declaration, test and scope note. **Matched** indicates the tested behavior for that symbol. **Adapted** identifies an intentional host, scheduling or safety difference. **Partial** indicates outstanding work. These statuses apply to individual symbols only.

The [comparison script](../../scripts/vroom-transport-conformance.mjs) reads the pinned Git objects and checks all 16 exports. It executes the reference endpoint code using deterministic ports. The [V replay](../../hashish/internal/chord/link_transport_test.v) checks each event at the step where it occurred, including callbacks that close their own link. The suite contains 41 named scenarios and 48 deterministic generated schedules.

| Source | Scenarios | Steps | Observed events |
| --- | ---: | ---: | ---: |
| Memory pair | 21 | 441 | 167 |
| Telling link | 22 | 309 | 102 |
| IPC | 22 | 325 | 219 |
| WebSocket | 24 | 324 | 313 |
| Total | 89 | 1,399 | 801 |

The reference script checks collection of tagged callback owners and payloads in Node 24. The V tests inspect listener fields, queue slots and capacity directly during an 80 MiB stream. These checks establish which application references remain reachable from a link. They do not measure when the collector returns pages to the operating system.

```sh
node scripts/vroom-transport-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc test hashish/internal/chord
HASHISH_LINK_IPC_TEST=1 .tools/v/v -cc gcc hashish/internal/chord/link_ipc_child_test.v
HASHISH_LINK_SOCKET_TEST=1 .tools/v/v -cc gcc hashish/internal/chord/link_socket_loopback_test.v
```

The optional tests require Node 24. The IPC fixture forks a real child with advanced serialization, echoes bytes, and races exit against 20 sends. The Linux WebSocket fixture uses a single ephemeral loopback connection and synthetic data. It checks a buffered hello, binary data including NUL, and close code 1009 on an oversized frame. Node supplies the test transports. V owns listener lifetime, ordering, limits and close decisions.

The [map tests](../../hashish/internal/engine/map_test.v) give two products the same room ID, then read through a memory pair with the real policy and storage engine and synthetic identities. The [signed-in integration](../../test/integration/vroom-link.mjs) repeats the pipe path using disposable OAuth users and the system keyring.

See [transport timings](quality.md#in-memory-link-transport) and the [port ledger](parity.md). The [portfolio relay](remote.md) adds authenticated loopback sessions and routes watches to product processes. A [native V plugin worker](workers.md#run-an-approved-v-plugin) uses a separate private pipe. General remote routing remains open.
