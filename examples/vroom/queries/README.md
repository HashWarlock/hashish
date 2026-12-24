# Query a stopped Durable store

From the repository root, run these examples against the [synthetic store](../recovery). On Windows, use `bin\hashish.exe`.

```sh
bin/hashish vroom query-store examples/vroom/recovery examples/vroom/queries/document.json
bin/hashish vroom query-store examples/vroom/recovery examples/vroom/queries/scan-documents.json
bin/hashish vroom query-store examples/vroom/recovery examples/vroom/queries/scan-conversations.json
```

| Request | Expected result |
| --- | --- |
| [Current document](document.json) | Document 3 has version 2 and one delta since its base. Its committed value is `{"count":3}`. The fifth update lacks a commit marker. |
| [Documents at sequence 2](scan-documents.json) | Conversation 1 lists the plan’s metadata. Its `latest` history setting prevents reading its earlier content. |
| [First conversation](scan-conversations.json) | The page contains conversation 1. The store has no further conversations. |

Stop writers before querying your own files. Use `--root` to select a private directory that contains both the store and the request. Queries leave the source unchanged. **Results may contain private content.** Keep terminal output and redirected files private.

## Commit a change to a new copy

Recover the synthetic store first to discard the unconfirmed update. The [commit request](commit.json) requires sequence 4 and sets the count to 4. Choose fresh directory names for both copies.

```sh
bin/hashish vroom recover-store examples/vroom/recovery restored
bin/hashish vroom commit-store restored examples/vroom/queries/commit.json updated
bin/hashish vroom query-store updated examples/vroom/queries/document.json
```

The receipt `[0,5]` assigns the first batch to sequence 5. The query returns `{"count":4}` in the document’s `value` field. The restored copy still holds `{"count":3}`. A stale sequence or an invalid batch prevents publication of the entire request.
