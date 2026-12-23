# Follow a Vroom

Use a local link to follow one product's transcript from another process. The V executable reads the same committed entries as `vroom watch` and checks access on every page. A client supplies a revision and receives up to 16 entries at a time. Reads leave product files and room history unchanged.

## Try it

Sign in with `hashish login` for the chosen product. The approved mapper must have direct access to `vroom.read`. Copy a room ID from `hashish vroom list`. From the repository root, run the [Node example](../../examples/vroom/follow.mjs) with your product directory and the built CLI.

```sh
node examples/vroom/follow.mjs "$ROOM_ID" --once --root "$PRODUCT" --cli ./bin/hashish
node examples/vroom/follow.mjs "$ROOM_ID" 16 --root "$PRODUCT" --cli ./bin/hashish
```

Use `hashish.exe` on Windows. Add `--policy <file>` for a custom registry. The client uses the signed-in CLI's operating system keystore. Keep the local client and its pipes private. A reader of the raw frames can see the room's entries.

The first command prints a single summary. For a room with at least 16 revisions it looks like this.

```json
{"id":"00000000-0000-7000-8000-000000000001","since":0,"revision":16,"count":16}
```

The second command follows the same room after revision 16. Substitute the last revision you processed. Add a message in Vroom and watch the next summary appear. Press **Ctrl+C** to release the link. The example suppresses message content and private diagnostics and exits nonzero on failure. The caller is responsible for saving the last applied revision.

## Write a client

Launch `hashish vroom link <room-id> text` with redirected stdin and stdout, appending `--root` and `--policy` as needed. Choose `binary` to use the binary codec. Both directions carry **one standard, padded base64 frame per line**, including in text mode. The examples below show the decoded text tuples. Use LF or CRLF. The client may send at most 8,192 base64 characters per line.

1. Wait for `["h",5,"<server-uuid>",1]`. Reply with `["h",5,"<new-client-uuid>",1]` using a fresh lowercase UUID. The last value advertises a one-call window.
2. Send one hold. The second field identifies the binding. The type, version, fingerprint and address below identify the Hashish watch contract. Only the nonnegative integer `since` can be set in the parameters. Use zero for the beginning.
3. Apply the snapshot, save the revision and send `["a"]`. Each later state replaces the single member at its root. Check the product, room, exclusive cursor and contiguous revisions before applying it. Acknowledge only after applying the page.
4. Reply to `["p"]` with `["P"]` even while processing a page. The server pings after 15 seconds of silence and closes at 30 seconds. Send `["R",1]` to release binding 1, or close the input pipe. Protocol, authorization or revision errors close the stream with a nonzero status.

```json
["H",1,"hashish.vroom.watch",1,"8bb526bc07a20964",[0,{"since":0}],["hashish",{}]]
```

A snapshot at the current revision may be empty. Here the next update replaces that snapshot after a commit. The entry in this illustration is abbreviated.

```json
["b",[[1,[],[[0,[0,{"id":"<room-id>","product":"dispatch","since":16,"entries":[],"revision":16}]]]]]]
["s",[[1,[[0,[0,[["r",{"id":"<room-id>","product":"dispatch","since":16,"entries":[{"revision":17}],"revision":17}]]]]]]]]
```

There is at most one unacknowledged page. At the live edge the launcher checks for changes about once per second. A missing acknowledgment holds the cursor in place. On reconnect, use the last **applied** revision to resume. Reusing an earlier revision can replay entries. Identify each by product, room and revision. Fork cursors count only entries committed to the fork.

## Security and compression

The launcher selects the product, policy and room. The [Vroom adapter](../../hashish/internal/engine/room_link.v) pins the product and signed-in subject, invokes the approved read skill and checks access again before sending. A binding cannot change products, impersonate an actor, attach another origin, call tools or write to a room. A policy change prevents the next read. Already delivered entries remain with the recipient.

Only choose `text+deflate` or `binary+deflate` when the client supports raw DEFLATE. The server tries level 1 on JSON parts over 16 KiB and sends compressed data only when smaller. Plain parts stay `[0,value]`. In text mode, compressed parts are `[1,"<base64 of raw DEFLATE bytes>"]`. The binary codec uses the low bit of the part length. Only the owner opens a compressed part. The watch request itself must always use a plain cursor object.

Hashish caps a frame, a wire part and a decoded part at 4 MiB each. Use bounded inflation. The [owner implementation](../../hashish/internal/chord/link_part.v) rejects corrupt or trailing streams. The decoder also limits JSON depth and element count. Pi allows larger untrusted parts and can defer opening malformed plain parts until delivery. Hashish validates plain parts during decoding.

## Transport adapters

The [transport guide](transports.md) covers V memory links, close notifications, IPC and WebSocket adapters. It includes the source inventory and commands for the real child and loopback tests.

## Verify the port

[Source pin](upstream.json) · [Pi link sources](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/link) · [License](PI-LICENSE) · [Measurements](quality.md#chord-link-codecs)

```sh
node scripts/vroom-link-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc test hashish/internal/chord
node --test test/integration/vroom-follow.test.mjs
```

The comparison reads the pinned Git objects with Node 24. The V tests use a [checked-in fixture](../../hashish/internal/chord/testdata/pi-link.json) offline. They compare 85 frames across 20 kinds and four additional length boundaries, including raw segments and opaque compressed bytes. They reject 29 malformed text frames, 20 malformed binary frames, 8,394 truncated prefixes and two malformed plain parts. The channel suite replays 19 scenarios in each codec, checking ordered effects, lifecycle, fences, heartbeat and closure. V limits pending work, counts heartbeat bytes and refuses to credit unsolicited pongs toward future fences.

The [Linux integration](../../test/integration/vroom-link.mjs) uses disposable OAuth accounts, the native keystore and a second writer. It checks replay, pressure from unacknowledged pages, compression with an independent inflater, live commits, invalid input, release and permission loss.

This local subscription is specific to Hashish. The browser continues using its existing signed-in loopback API. Production network sessions, worker hosting, general remote calls and multi-host synchronization remain [open work](parity.md).
