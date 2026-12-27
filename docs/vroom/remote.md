# Follow a product through the map

A separate client on the same computer can follow an authorized Vroom without opening its product directory. The map selects the product from its launch portfolio. A separate V process serves that room's committed pages. Each connection has one read-only watch and one method to ask for the latest revision.

## Try it

Use the [normal launcher setup](README.md#launch-from-a-product) with a signed-in user and an approved agent that can directly run both `map.view` and `vroom.read`. Start the map with the optional relay enabled.

```sh
HASHISH_VROOM_LINKS=1 bin/hashish vroom
```

In PowerShell, set `$env:HASHISH_VROOM_LINKS = "1"` for the launcher and run `.\bin\hashish.exe vroom`. The setting also works with [portfolio and worker sessions](workers.md). The default launcher leaves the relay disabled. The browser's **Follow room** control continues to work independently.

In a second terminal, run the [V example](../../examples/vroom/remote/main.v) from the repository root. Substitute the selected product and room IDs. You can find the room ID in the room link or with `hashish vroom list` in the selected product.

```sh
.tools/v/v run examples/vroom/remote dispatch <room-id>
```

Paste the private launcher URL at the hidden prompt. Use only the URL from your own running map. The client also accepts the URL on a private input pipe. It refuses non-loopback URLs, redirects and automatic retries. Never pass the URL in arguments or put it in a file, logs, screenshots or a shared Vroom. Anyone holding this URL can use **all** of that map session's permissions, including writes through the regular map API.

For a room with three entries, the client prints the following summary and exits.

```text
First page  |  3 entries
Current revision  |  3
Link released
```

The first page contains up to 16 entries. The method reads the latest revision separately, so the two numbers may differ. The example verifies the sequence, reads the head, acknowledges one page and releases. To follow changes continuously, retain the cursor as described below.

## How the relay works

1. The [loopback server](../../hashish/internal/canvas/server.v) checks the exact Host, Origin, private map header and JSON content type. It serializes map requests. There is no listener on a public interface.
2. The [map host](../../hashish/internal/engine/remote_host.v) accepts only a product from its fixed portfolio, the signed-in account, the approved policy and a direct read skill. It checks current owner grants. It never accepts a principal, credential, forwarded origin, filesystem path or command from a frame.
3. The [relay](../../hashish/internal/engine/remote_link.v) starts the installed V executable with private pipes, a restricted environment and a binding for this product, room, subject, agent and policy approval. Each downstream link has its own upstream connection. The [product host](../../hashish/internal/engine/room_link.v) authenticates independently through the system keystore and checks each page and revision query through the broker.
4. The relay checks the product, room, revision and entry order, then rechecks authorization after assembling the response. Observed loss of access closes the affected subject's links for this product. A previously granted link never comes back. Sign in again if necessary and request a fresh link. A response already delivered cannot be recalled.
5. The map records the admission checks as `vroom.route` and the product records reads as `vroom.link`. The signed-in user's [metrics](durable-telemetry.md) contain counts and timing. Link keys, private URLs and page contents stay out of the measurements.

## Wire contract

Send JSON to `POST /link` at the exact launcher origin. Include `Content-Type: application/json`, `Origin` and `X-Hashish-Map` with the launcher's fragment value. The body has only a sequence number and a list of [protocol 5](link.md) text tuples. Start without an `X-Hashish-Link` header. Use a new lowercase UUID in the greeting. The second tuple names the product and room.

```json
{
  "sequence": 0,
  "frames": [
    ["h",5,"00000000-0000-4000-8000-000000000123",1],
    ["H",1,"hashish.vroom.watch",2,"1f2270ae50d2c9df",
      [0,{"since":0}],["hashish",{"product":"dispatch","room":"00000000-0000-7000-8000-000000000001"}]]
  ]
}
```

This version 2 fingerprint identifies the Hashish contract. The local version 1 [pipe](link.md) is unchanged. The relay removes the address before sending the hold upstream. Only the relay can add a [private trace carrier](telemetry-link.md#trace-a-revision-request) to a revision request on the supervised pipe. The returned object has `next`, `closed` and `frames`. The opening response alone also supplies a random 256-bit `link` value. Keep it in memory and send it as the single `X-Hashish-Link` header on later posts alongside the original map header. Serialize calls and pass the preceding response's `next` as `sequence`. An opening response can arrive before the product has produced its first page.

| Direction | Frame | Meaning |
| --- | --- | --- |
| Client | Empty frame list | Poll the existing link. Use a shorter interval while awaiting a result. |
| Server | `["h",5,uuid,8]` | At most eight live revision calls on this client. |
| Server | `["b",records]` or `["s",records]` | The initial snapshot or a root replacement in the [watch page format](link.md#write-a-client). |
| Client | `["a"]` | Acknowledge exactly one applied page. The server holds later state behind it. |
| Client | `["c",id,1,0]` | Read the latest revision after binding. Use increasing nonnegative safe integers as IDs. |
| Server | `["r",id,[0,n]]` | The product's current revision. This leaves the applied cursor unchanged. |
| Client | `["x",id]` | Remove a queued call or discard its in-flight result. |
| Either | `["p"]`, `["P"]` | Ping and pong. Reply to a ping even when holding an unacknowledged page. |
| Client | `["R",1]` | Release the hold and end the link. Pending work is discarded. |

For example, the next request after applying a first page can be `{"sequence":1,"frames":[["a"],["c",1,1,0]]}`. Save only revisions that the client has actually applied. If the connection is lost, reopen at the last saved revision. Deduplicate by product, room and revision. A lost response may have advanced the server. Repeating an HTTP turn cannot acknowledge later state.

## Limits and scope

- Poll at least every few seconds while active. A link expires after 30 seconds without a turn. The protocol sends a heartbeat after 15 seconds of silence. At most eight links can share a map process.
- A request is limited to 8 KiB and 16 frames. Use plain JSON tuples and unsigned integers. No binary segments, compressed parts, principal overrides, tracing attachments or extra methods are accepted. A page is subject to the existing 4 MiB link limit. Messages on a link are private data.
- The [call queue](../../hashish/internal/chord/remote_calls.v) follows the product's one-call window. Waiting requests leave in order. Aborts remove waiters before giving back credit. Up to eight sent calls can still have replies on the pipe, including cancelled calls. The generic queue supports unadvertised windows with a 4,096-call safety cap.
- An invalid turn number is refused without advancing the cursor. A failed admitted exchange retires the connection. Access checks happen at exchanges and product reads. This provides no out-of-band revocation notification, durable session key, public network service or device pairing.
- These checks cover one watch, one state member and one method. Arbitrary host addresses, shared holds, dynamic rebinding, forwarded identities, general RPC and off-device synchronization remain open.

## Verification

The [reference script](../../scripts/vroom-remote-conformance.mjs) runs pinned Pi 1.11.0 code from [Git objects](upstream.json) under Node 24. It supplies synthetic decision, channel, contract and state adapters. It compares 24 call schedules with 2,113 operations, eight route changes during admission, four revocation keys, two child principals and a bound page followed by eight replacements. The Pi hold receives no further update after release. See the [source ledger](comparisons.md) and [license](PI-LICENSE).

The [native map tests](../../hashish/internal/engine/map_test.v) use real product processes and synthetic identities. The [signed-in integration](../../test/integration/vroom-remote.mjs) uses two isolated credential stores, three clients and private loopback sessions. The [V contracts](../../hashish/internal/contracts/remote.v) and [sequence models](../../test/verification/remote_steps.v) check admission, expiry, sequence numbers, window limits, cancellation, stale replies and revocation. They assume the identity, equality, clock and decoded frame inputs are correct. Native process behavior, OS security, networking and parsing are tested separately.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-remote-conformance.mjs "$PI_REPO" --check
.tools/v/v -cc gcc hashish/internal/canvas/server_test.v
.tools/v/v -cc gcc hashish/internal/engine/map_test.v
.tools/v/v -cc gcc hashish/internal/engine/room_link_test.v
HASHISH_REMOTE_BENCH=1 .tools/v/v -cc gcc hashish/internal/chord/remote_calls_test.v
bash scripts/verify.sh --recovery
bash scripts/verify.sh --sequences
```

The benchmark times 128 groups of eight submissions, each with one queued cancellation. It reports 100 samples after ten warmups. The timer covers local queue decisions and checks. HTTP, sign-in, database reads and process startup are measured separately in the integration run.
