# Replay a Durable session with Chord

Use `chord-store` to transfer one owner's product history to an empty local replica. The source keeps the original outbox, including the content of retired documents. The archive shows the retained state at one sequence. Both can contain private information. Keep them inside the same access boundary as the source.

## Try the V example

Run `.tools/v/v -cc gcc run examples/vroom/chord` from the Hashish checkout. The [example](../../examples/vroom/chord/main.v) creates a temporary directory, commits a release decision, retires it, reopens the replica and continues the session from its archive.

```text
Committed change 2
Committed change 3
Committed change 4
Replayed 4 commits
Archives match after reopening
Decision at change 3 is approved
The decision has been retired
Committed change 5
Resumed with entry 3 and preserved the earlier decision
```

Commit 1 declares six tables and their indexes. The decision is live at sequence 3. At sequence 4, the current lookup returns null. A rewindable record retains its history after retirement. A latest-only record retains its lifetime information and drops its revisions on retirement. A document created and retired at the same sequence is never current.

## Choose the store

Open `hashish.open_vroom_chord(root, name, mode, owner)!` and call `defer { store.close() }`. Copies share one synchronized session. A separate open has its own snapshot until `refresh()`. The host selects a trusted, existing private directory. Unix permissions must exclude group and other users. Use a private directory ACL on Windows.

| Mode | Access |
| --- | --- |
| `create` | Create a new source and declare the tables. An existing store is refused. |
| `import` | Initialize a new source from one private archive using the CLI. In V call `hashish.import_vroom_chord`. |
| `write` | Reopen a source. Check the expected sequence before each series. |
| `read` | Inspect a source or a replica. A missing store stays absent. |
| `replica` | Accept complete, consecutive transfers. The first valid transfer establishes the replica. Ordinary writes and minting are disabled. |

The name selects a logical store in Hashish Chord's private `.hashstack/vroom.sqlite`. Use 1–128 ASCII letters, digits, dots, underscores or hyphens. The owner is fixed at creation and accepts lowercase ASCII letters, digits and `@/._~-` up to 128 bytes. A name selects exactly one owner and an independent sequence. Choose another name for a second owner. Use different roots for independent copies on separate machines.

This local adapter interchanges Pi's Durable outbox commits and schema 4 archive parts. The SQLite file uses Hashish Chord's schema. It does not open Pi's physical Chord database or switch the storage of signed-in rooms. Access is local and controlled by the host filesystem. No owner name authenticates a user. Keep credentials in the system keystore.

## Commit and replay

For a new source on Linux or macOS, run the following commands. On Windows use `bin/hashish.exe` and an existing private directory.

```sh
dir=$(mktemp -d)
bin/hashish vroom chord-store create billing product --root "$dir" <<'EOF'
{"op":"status"}
{"op":"commit","expectedSequence":1,"batches":[[{"type":"conversation","value":{"id":1}}]]}
{"op":"outbox","after":0,"limit":64}
EOF
```

Each line returns a result or a generic error. Inspect the commit's `kind`, `stored` count and receipt pairs. A source series can stop at its first refused batch. Only the accepted prefix gets receipts. Callbacks run after the SQLite commit and outside the session lock. After a lost reply, reopen the store and check the sequence before retrying. An ID from `mintId` becomes durable when the next commit persists its watermark. Treat simultaneous writers as competitors and refresh after a conflict.

Use `outbox(after, limit)` to read up to 1,000 complete commits strictly after the cursor. Transfer at most 64 at once using `replica.apply_commits(cursor, page.as_array())!`. The return value is the new sequence. The CLI equivalent takes an object with `op` set to `applyBatch`, an integer `expectedSequence` and the `commits` array. The first page starts at zero and includes the declaration. Send the next page only after the previous one succeeds. A malformed suffix rejects the entire page. Reconnect with the same owner and resume from `status.lastSequence`.

Use `export_archive()` or `{"op":"export"}` on each store at the same sequence. The manifest reports the committed allocator. Pending ID reservations stay local to the writer. Compare the full manifest, table rows, indexes, document records, revisions and end count. The [Durable queries](jsonl-queries.md) work on a stable view. A replica validates its received data but cannot authenticate who sent it. Use a trusted channel.

## Restore a session

Use a fresh name and the original owner. The following commands continue the `billing` example above. Run them in a private directory and preserve UTF-8 bytes. Treat the archive as sensitive. It includes private prompts, tool arguments and results, tasks and retained document revisions. It carries no proof of origin. Only import archives from a trusted source.

```sh
printf '%s\n' '{"op":"export"}' |
  bin/hashish vroom chord-store read billing product --root "$dir" > "$dir/session.json"
bin/hashish vroom chord-store import resumed product --root "$dir" < "$dir/session.json"
bin/hashish vroom chord-store write resumed product --root "$dir" <<'EOF'
{"op":"status"}
{"op":"mintId"}
{"op":"commit","expectedSequence":2,"batches":[[{"type":"entry","value":{"id":2,"conversationId":1,"kind":"pi.user","model":[{"role":"user","content":"Review the release","timestamp":1}]}}]]}
{"op":"outbox","after":2,"limit":10}
EOF
```

Here the archive ends at sequence 2 with `nextId` 2. Only the new commit at sequence 3 appears in the restored outbox. For other sessions use the actual `lastSequence` from the receipt and IDs returned by `mintId`. After a lost reply, open the destination in `read` mode and check `status` before attempting another restore.

The CLI reads the complete `{"result":[…]}` export line through EOF. Use one LF or CRLF terminator. Truncated input and trailing commands fail before publication. The native V API takes the array of parts directly.

```v
parts := source.export_archive()!.as_array()
resumed := hashish.import_vroom_chord(root, 'resumed', 'product', parts)!
defer { resumed.close() }
assert resumed.export_archive()!.as_array().len == parts.len
```

The importer checks the owner, schema, ID claims, projections, indexes, document lifetimes, retained content and trailer. It publishes the entire snapshot in one conditional Chord commit. An existing source or replica cannot be replaced. Validation treats application data such as model messages as records. It never executes imported calls, grants capabilities or authenticates the producer.

The original entry IDs, commit sequences, fork cutoffs, head markers and retained document revisions remain queryable. The source archive contains the latest rows and retained revisions. It omits earlier outbox commits and discarded content. `status.outboxFloor` on a restored store is the original `lastSeq`. A cursor below that floor is refused. To copy a full outbox use replica replay from zero on the original source.

## Limits

Regular requests accept one JSON line up to 65,536 bytes. Use smaller pages or the native API for larger transfers. A one-shot import accepts up to 1 MiB on stdin and 65,536 JSON values. The canonical single-owner archive must match the pinned table order, definitions and indexes. Each atomic Chord publication must fit in 1 MiB including metadata. This adapter keeps the complete bounded outbox in memory. It allows up to 65,536 sequences and 16 MiB of encoded commits, subject to the shared Durable record, depth and edit limits. A reopen validates every committed group. Trimming, unrelated Chord plugins, multi-owner sequences, host archives and larger-than-memory histories remain open.

## Check interchange

Use a trusted checkout of [the pinned Pi revision](upstream.json), Node 24 and the native CLI. The reference code uses synthetic data and opens Pi databases in memory.

```sh
.tools/v/v -cc gcc -o bin/hashish cmd/hashish
.tools/v/v -cc gcc hashish/internal/durable/chord_import_test.v
HASHISH_STORE_CLI="$PWD/bin/hashish" node --disable-warning=ExperimentalWarning scripts/vroom-store-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/internal/durable/chord_store_test.v
node --test --test-isolation=none test/integration/chord-store.mjs
bash scripts/verify.sh --sequences
```

The comparison runs Pi's `StoreStorage`, applies the V outbox to a fresh Pi store, imports the V archive separately, then checks a V replica of the Pi outbox. It also restores Pi's rich transcript in V, appends a turn, compares the new outbox and reopens the V export in Pi. See [quality](quality.md#durable-on-chord) for the timed workload and [platforms](../platforms.md) for the limits of the proofs.
