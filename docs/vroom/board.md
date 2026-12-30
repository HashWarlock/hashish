# Product boards

Use a board to keep editable diagrams in one product Vroom. A second authorized handle can read a saved change as soon as it commits. Moving a cursor or previewing a shape never changes the saved revision. The [Billing example](../../examples/vroom/board/main.v) uses synthetic identities and removes its private test directory on exit.

```sh
.tools/v/v -cc gcc run examples/vroom/board
```

## Choose the scope on the host

1. Select a private directory controlled by the trusted Vroom host. On Unix its group and other permission bits must be zero. On Windows give only the host account access using the directory ACL.
2. Construct `VroomBoardScope` from the signed-in product session. Supply a product key, room and board UUIDs, a validated principal digest and one kind from `person`, `agent` or `server`. Only an agent has a session UUID. A shared URL or transcript hint carries no rights.
3. Call `open_vroom_board(root, scope, create, authorize)!`. Only use `create` for an authorized creation request. The callback returns `VroomBoardGrant` for the exact scope and a positive generation. Return an empty grant on failure. Increment the generation whenever authority changes. Keep the callback available while its live events may still be delivered.
4. Run each handle and the board relay on one serialized event loop. Authorization callbacks must be synchronous and free of side effects. Separate handles may use independent SQLite connections. Close each handle at the end of its session. Closing also clears its local undo and redo history.

| Operation | Required grant |
| --- | --- |
| Open, read, point, poll | Read, draw, or a person's wipe grant |
| Create or open with creation enabled | Make and permission to read |
| Add, change, erase, restore, undo, redo, sketch | Draw |
| Clear the board | Wipe, person only |
| Retire a board | Retire, person or server |

An operation checks authority when it starts and before releasing a read or committing a write. A changed generation fails the operation. The host owns all identities, grants, timestamps and paths. Keep credentials in the system keystore. The board accepts none.

## Save and read

Create a normalized item with `vroom_board_draw(input)!`. The input uses board coordinates. Supported kinds are `rect`, `ellipse`, `line`, `pencil` and `text`. Keep the returned item, including its ID, until the write completes. Retrying the same ID acknowledges it without changing its position or author.

```v
item := hashish.vroom_board_draw({
    'kind': json2.Any('rect')
    'x': 18
    'y': 10
    'w': 160
    'h': 60
    'color': 'orange'
    'fill': 'tint'
})!
receipt := board.edit('add', [item], 0)!
page := board.read(hashish.VroomBoardRead{first: 100})!
assert page.revision == receipt.revision
```

Use `edit(action, values, expected_revision)` with a current revision for optimistic concurrency. On conflict, read again before deciding whether to retry. Passing `-1` requests an edit against the latest committed state. A change names `item` and just the fields to replace. Erase and restore take IDs. Clear and retire take an empty array. The receipt reports the resulting revision, affected IDs and whether anything changed.

Reads use ascending stacking order. Set `after` to the last returned `z`, optionally set an unrotated region and use `more` for the remaining count. A page is a SQLite snapshot. Check revisions between pages if the list must be consistent. Region filtering tests rotated bounds. The host loads the ordered candidate rows before applying the region and page limit.

`undo(expected_revision)` and `redo(expected_revision)` apply to one open handle. They skip replaced IDs and conflicting field changes. Repeated edits in a gesture unwind in reverse order. Each stack holds up to 100 gestures and 512 KiB of serialized entry data. A single oversized gesture is excluded. Stack history ends on close. Saved items, erased rows, author and stacking position survive reopening.

## Limits and recovery

The [store](../../hashish/internal/roomboard/store.v) uses one private SQLite file under `.hashstack` per product, room and board. It checks file identity, schema version, scope, incarnation and retirement. A failed write rolls back the transaction. Reopening a missing board fails. Retirement removes live and erased items and keeps a tombstone to prevent resurrection. Deletion here is logical and does not promise secure erasure of disk blocks.

| Limit | Value |
| --- | ---: |
| Items in one edit | 500 |
| Items on a board | 5,000 |
| Saved pencil points per stroke / per board | 2,000 / 200,000 |
| Unicode characters per text item / per board | 2,000 / 500,000 |
| Most recent erased items available for restore | 1,000 |

## Live editing

Create one `board.relay(clock)!` per workspace and board, shared by its holders. The clock returns nondecreasing milliseconds. Use `relay.send(handle, event)!` for cursors, strokes, shapes, transforms, ends and cancellations. The relay stamps the authenticated caller. It accepts up to 60 ordinary events per caller per second across reopened handles. End and cancel bypass the rate limit. The draw check still applies.

Start with `relay.poll(handle, 0)!`, then use the returned `through` position. The result includes recent events and a current snapshot of cursors, in-progress strokes and shapes. Transforms are events only. A lost window sets `missed`. Reread the board and replace transient state with the current snapshot. Stop displaying a draft when its committed item arrives. The host rechecks sender permissions and generations at delivery, and checks the reader's grant. The event window keeps at most 512 messages, 4 MiB of encoded events and ten seconds of history. A restart discards it. This is an in-process relay with no remote transport.

## Agent views

`vroom_board_shown` rounds a saved item for an authorized reader and replaces pencil coordinates with a point count. `vroom_board_card_count` and `vroom_board_card_id` extract transcript display hints. Apply reference permissions before exposing a view or navigating to another board.

`vroom_board_picture(items)` fits the permitted items to a region with a margin. Use `vroom_board_render(items, frame, scale)` for a specific view. Call `png()` on the result. The grid, outlines, fills, arrows and stroke font are drawn in V. The longest side is limited to 1,600 pixels and the scale to two pixels per unit. After 40 million blended pixels the renderer skips subsequent items and reports `left`. V also stops exceptionally expensive individual items after a bounded overrun and counts a partial item as omitted. Tell the reader when the picture is incomplete.

## Verification scope

The [reference comparison](plugin-testing.md#test-product-boards) executes Pi's original test bodies against local adapters. The [measurements](quality.md#product-boards) distinguish native runs, type checks and formal decision proofs. The board API, [page](#mount-a-board-page), local relay and agent image renderer are available to a native host. The organization map does not yet mount this as a collaborative browser editor. The native worker and private typed queue run locally. Production workspace admission, remote relay and session routing, persistent page slots and platform accessibility remain separate integration work.

The [Pi notice](PI-LICENSE) applies to the port. The [stroke font](../../hashish/internal/roomboard/font.v) credits Dr. A. V. Hershey of the U. S. National Bureau of Standards and James Hurt of Cognition, Inc. for the font and its data format.

## Host a shared board

Run the [billing example](../../examples/vroom/board-host/main.v) with `.tools/v/v -cc gcc run examples/vroom/board-host`. It uses temporary data and a local model callback.

Create one `vroom_board_host(root, scope, resolve, clock)!` per board and serialize its operations on one event loop. Only the trusted host supplies a scope and workspace. Keep the board UUID and home room fixed even when a linked workspace opens the board. Derive each principal and agent session from authenticated context. Use a monotonic millisecond clock.

The synchronous resolver returns `VroomBoardAuthority` for that exact scope and workspace. Check product membership, room and reference visibility, board kind, current effective role, and, separately, permission to send to the session. Return an empty value on failure. Increase the positive generation whenever the authority changes, including revocation followed by a new grant. Keep both callbacks free of side effects.

| Effective role | Board operations |
| --- | --- |
| No access, invisible, wrong kind or server caller | None |
| Viewer | Read, watch changes, point, report a viewport, prepare a selection subject to session checks |
| Participant | Also draw, edit, erase, restore and sketch |
| Editor | Also create in the home workspace |
| Admin | Also clear and retire for people. Agents retain editor rights. Retirement is restricted to the home workspace. |

Call `host.hold(actor, workspace, create)!`, then use `members()` to inspect grants. Release every hold and close the host when done. One host accepts up to 1,024 simultaneous holds and 256 distinct workspaces. A hold shares the board's committed rows with other authorized holds. `items()` reads metadata to detect retirement and independent writers. A gap in the revision sequence forces a fresh scan. The counters in `stats()` distinguish full loads from commits applied to the cache. The last release clears the cache.

### Track viewers

`look(tab, input)` accepts a viewport with `x`, `y`, `w` and `h` and a cursor with `x` and `y` or JSON null. The host binds the tab to a caller. `here()` publishes the first view immediately, coalesces movements over 100 milliseconds and drains due changes on a read. `leave(tab)` and release remove views immediately. A reconnect may recover a cursor for the same workspace, actor and grant generation. Motion and pointer history stay local. `reload()` drops transient state and keeps holds. A remote transport must supply its own event scheduling and disconnect cleanup.

### Edit text

`text_open(id)` returns a view of one text item. Read `snapshot()` for its words and next sequence. Apply `splice(sequence, start, remove, insert)` using Unicode scalar indices in that snapshot. Disjoint changes can merge. On conflict, read the current snapshot before proposing a new edit. A restored item has a new lineage. A closed or revoked editor must open a new view. This implementation does not exchange Pi's collaborative mutation protocol or remote text cursors.

### Send a region

A person can call `prepare({requestId, region, note})` on the home board. The note is optional. Use `ready()` inside the destination's admission transaction to get the escaped input and typed `pi.canvas.send` entry. Confirm the board is still visible, lives in the same session and still grants Send after any wait.

The private V adapter `vroom_board_send(selection, turns)!` verifies the destination store, product and session. It rechecks the selection under the turn lock and queues the escaped text with a board-specific pseudonymous sender. It returns the queue key. Reusing the same key and content after restart returns the original admission. A different payload for that key fails. A different board or sender gets an independent key. The private queue limits the encoded text, including the sender, to 1,024 bytes. It retains the model input only. Use the typed adapter below to keep the entry metadata and two model blocks.

### Preserve the typed entry

Use `vroom_board_send_typed(selection, turns)!` to retain the board, title, region, optional note and author alongside the two model text blocks. The private queue checks the binding and active grant while holding the turn lock. It rebuilds both escaped blocks from the typed data at admission and on journal recovery. A model callback receives a list of content blocks. The default author is a board-specific pseudonym named `Contributor`. The host can set `share_sender` only when it has explicit permission to include the sender's principal and display name in the transcript and model input. Advance the authority generation when that permission changes.

Read the committed input with `vroom_board_entry(selection, turns)!`. This requires an active selection, the same scope and identical content. Queued inputs have no readable entry until placed. After an abort, a pending board input remains available for the next boundary. Ordinary queued text is withdrawn. This rule applies to an already admitted input. Changing the sender's permission does not erase history. Apply session access policy to every subsequent use of that history.

Choose one delivery method for a request. The text and typed adapters have separate queue keys. A selection accepts a nonempty request ID up to 160 Unicode scalars and an optional nonempty note up to 4,000. The typed draft also passes the session's size and structure checks. Never share the session root, a raw selection or the host callbacks with a client.

## Run a board worker

The [worker example](../../examples/vroom/board-worker/main.v) shows a local agent drawing a gateway, a role downgrade and a person sending a private review through a restarted session.

```sh
.tools/v/v -cc gcc run examples/vroom/board-worker
```

1. Bind `vroom_board_worker(root, actor, broker)!` to a trusted product, session and principal. The broker must enforce the approved registry, membership and requested workspace before reserving a new board or locating an existing one. `reserve` supplies an unused board ID and a host for it. `locate` supplies the authorized home, display workspace, board ID and host. Reuse one serialized host per board.
2. Offer only allowed names from `vroom_board_tools()`. Pass the complete tool name and validated JSON to `worker.call(name, input)!`. The worker checks the route and resolves current grants. Writes require Draw. Make checks creation rights in the destination. A role downgrade or a cancellation during a cursor walk stops the edit before commit.
3. Use `answer.output` for the model, `answer.structured_output` for typed consumers and `answer.subject` for a board reference. Only Read and View are replay safe. After an interrupted write, consult the committed revision before considering another attempt.

| Tool suffix after `pi__canvas__board__` | Behavior |
| --- | --- |
| `make` | Create a board by name, optionally in an authorized workspace. |
| `read` | Read compact rows in paint order. Pass `next` back as `after` while `more` is positive. |
| `view` | Return an image of the selected region and one page of compact rows. The cursor pages the rows only. |
| `draw` | Add a validated batch. A present viewer can see a bounded cursor walk. |
| `change` | Apply changes to existing items after resolving access. |
| `erase` | Remove the selected items. |

The compact item budget is 50 KiB per call, with room for at least one item on a nonempty page. Call `worker.mention(board, bytes, images)!` for a bounded reference. Pass zero images for text only. A hidden or missing board returns the same unavailable result. Reference expansion is separate from a live subscription. A production host must bind the broker to the product catalog, implement its own scheduling and deliver events to remote viewers.

## Mount a board page

Run `.tools/v/v -cc gcc run examples/vroom/board-view` for a [two-person example](../../examples/vroom/board-view/main.v). A second reader sees the release note, sees it disappear after Undo and cannot change the board. The example uses temporary storage. An application should supply its private, durable board directory.

1. Authenticate the person. Resolve the current product, workspace and board on the host. Use one serialized board host and create a separate hold for each open view. Bind `vroom_board_screen(hold, size)!` to that session. Supply the measured surface width and height in CSS pixels. An optional `stored` camera comes from a private slot keyed by person, product, workspace and board. The first view fits the items if no camera was saved.
2. Serve `vroom_board_shell(title)!` inside the page, `vroom_board_styles()` as CSS and `vroom_board_module()` as a same-origin ES module. Give the parent a definite height and a column flex layout. Set private responses to `Cache-Control: no-store`. Use a strict script policy. The style layer uses inline sizes and coordinates.
3. Pass the JSON from `screen.view()!` to the browser. The [adapter](../../hashish/internal/roomboard/screen.mjs) receives just the root element, that projection and an authenticated request function.

```js
import {mountBoard} from './board.mjs';
const surface = mountBoard(root, initial, async ({tab, serial, event}) =>
  await sendToThisView({tab, serial, event}));
```

4. Route `sendToThisView` to the **same** screen. Authenticate and check origin, CSRF, input size, JSON syntax and the request envelope before calling `screen.dispatch(tab, serial, event)!`. The tab and serial protect command order. Authority always comes from the current hold. Return the fresh projection as JSON. On denial or an uncertain reply, fail the request. The adapter removes the stale page. Reopen with current authorization and read the board before retrying an edit.
5. Call `surface.refresh()` on invalidation, including a role change or a remote edit. The adapter serializes requests. Set up disconnection, timeouts and cleanup on the host too. On unmount call `surface.close()`. Save `screen.camera()!` only while authorized, then call `screen.close()` and `hold.release()`. Close the shared board host after its last user leaves.

| Input | Result |
| --- | --- |
| P, T, E | Select pen, text or eraser when permitted. Pick a color and stroke width from the toolbar. |
| Space and drag, middle button, wheel | Pan the board. A reader can also drag with one finger. |
| Pinch, Ctrl and wheel, +, −, 0, Shift+1 | Zoom at the pointer or center, reset zoom or fit the contents. |
| Ctrl or Cmd with Z, Shift+Z, Y | Undo or redo the current hold’s edits. |
| Escape in a text field | Finish the label or apply the shared edit. Disjoint text changes can rebase. Conflicts stop the write. |
| A participant’s name | Follow their view until they leave, you press their name again or you move the board. |
| Clear board | An administrator confirms the exact reviewed revision. A concurrent change invalidates confirmation. |

[V](../../hashish/internal/roomboard/screen.v) validates permissions, handles camera and edit decisions, and emits escaped SVG and participant names. Local pointer previews are immediate. Completed gestures go to V on release, with at most 16,384 point pairs per pointer. A long pen stroke becomes overlapping segments with one undo. An eraser gesture over the edit limit is rejected. The page transmits a full projection after each command, including camera updates. The host still owns event delivery, durable camera storage, selection delivery to the agent and integration with the organization map. The [browser comparison](plugin-testing.md#replay-the-board-page) runs without an external service.
