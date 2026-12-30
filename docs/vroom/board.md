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

The [reference comparison](plugin-testing.md#test-product-boards) executes Pi's original test bodies against local adapters. The [measurements](quality.md#product-boards) distinguish native runs, type checks and formal decision proofs. The board API, local relay and agent image renderer are available to a native host. The organization map does not yet mount this as a collaborative browser editor. Remote relay, production workspace admission, worker tool and mention dispatch, session sends, viewer presence, persistent page slots and platform accessibility remain separate integration work.

The [Pi notice](PI-LICENSE) applies to the port. The [stroke font](../../hashish/internal/roomboard/font.v) credits Dr. A. V. Hershey of the U. S. National Bureau of Standards and James Hurt of Cognition, Inc. for the font and its data format.
