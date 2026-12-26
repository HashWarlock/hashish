# Review a Dispatch comment together

Use a clean, private copy of the Dispatch sample. Follow [My Map setup](../../docs/map.md) to bind two different signed-in users to `mapper` and `curator` and pin the reviewed policy. Run the commands below from the repository with `PRODUCT` pointing to that private copy. The browser equivalent is `hashish map --root "$PRODUCT"` in each approved session.

The mapper places Dispatch at (120, −60), checks the layout and posts a comment pinned to the bundled product revision. The CLI operates on the single-product board. Use a [multi-product canvas](../../docs/map.md#add-products-to-the-canvas) to draw connections.

```sh
bin/hashish run examples/map/move.json --root "$PRODUCT"
bin/hashish run examples/map/view.json --root "$PRODUCT"
bin/hashish run examples/map/comment.json --root "$PRODUCT"
bin/hashish run examples/map/context.json --root "$PRODUCT"
```

The move uses revision zero for the first placement. To move Dispatch again, read the current revision in `layout.positions` and put it in a copy of `move.json`. See [conflicting edits](../../docs/map.md#resolve-a-conflicting-edit).

The submission returns `pending`. The context packet contains no matching evidence. In the curator's session inspect the message, its author and its target before accepting it.

```sh
bin/hashish run examples/map/view.json --root "$PRODUCT"
bin/hashish run examples/map/review.json --root "$PRODUCT"
```

The mapper can now retrieve the accepted observation as untrusted evidence, open a linked case and look up similar work.

```sh
bin/hashish run examples/map/context.json --root "$PRODUCT"
bin/hashish run examples/map/case.json --root "$PRODUCT"
bin/hashish run examples/map/index.json --root "$PRODUCT"
```

The new path is `v1/operations/ownership/route-exceptions/dispatch/handoff-22`. Reusing the same comment request is safe. The review and case opening are single-use. For a different record, copy its `id` and `hash` from `view.json` output and use a new UUID for the comment and review. The [integration fixture](../../test/integration/map.mjs) exercises all seven requests and verifies exclusion after a catalog revision.
