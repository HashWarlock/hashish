# Work with a Durable store in memory

Use [a local journal](live-store.md) for ongoing writes to a private directory. Use `memory-store` to explore records and try changes. Use `stage-store` to save a reviewed session to a new private directory. Both commands open a stopped Pi Durable format 1 store once. Omit the source to start empty. These are offline tools. Live product Vrooms continue to use SQLite and their normal sign-in and product grants.

**Use trusted input and a private terminal.** Reading or copying a log can expose private records, credentials, tool arguments and prompts. Only open files you have permission to read. Back up the source and keep writers stopped. The commands use local file permissions, never contact providers and never execute stored tasks.

For opt-in browser storage, see [the IndexedDB adapter and local journal](indexeddb.md).

## Try it

[Build the CLI](../../README.md#inspect-a-workflow-offline) and run from the Hashish directory. Choose a fresh name for `reviewed`. See the [example inputs and Windows instructions](../../examples/vroom/memory).

```sh
bin/hashish vroom memory-store < examples/vroom/memory/plan.jsonl
bin/hashish vroom memory-store examples/vroom/recovery < examples/vroom/memory/copy.jsonl
bin/hashish vroom stage-store examples/vroom/recovery reviewed < examples/vroom/memory/publish.jsonl
bin/hashish vroom inspect-store reviewed
```

| Example | What to check |
| --- | --- |
| Prepare an entry | The entry is missing before `apply`. Both calls to `apply` return 7. Only one entry is stored. |
| Copy a document | The source starts with count 3. The session changes the count to 8. The independent copy still has count 3. Exiting discards the edits. |
| Publish a review | The new directory contains the prepared draft at sequence 7 and the later approval at 8. The input remains at sequence 4. |

The last publication receipt is `{"result":{"copied":true,"previousSequence":4,"lastSequence":8,"stored":2}}`. Sequence numbers may have gaps. The number stored counts batches actually applied.

## Share a store between V callers

Run the [example](../../examples/vroom/memory/shared/main.v) from the repository root.

```sh
.tools/v/v -cc gcc run examples/vroom/memory/shared
```

Two threads apply the same prepared conversation. Both receive sequence 1. A second plan prepared from the old revision is rejected. One conversation is visible.

```text
Receipts 1 and 1
Stale preparation rejected
Conversations {"items":[{"id":1}]}
```

Import `hashish` and call `hashish.new_vroom_memory()` for an empty store or `hashish.open_vroom_memory(files)!` with a private map of format 1 filenames to contents. Only pass records and handles to authorized code. The library keeps the recovered state in this process. It never publishes files or opens a live room.

- Copies of a `hashish.VroomMemory` handle share one store, one ID allocator and one lock. Each call to `query`, `mint_id`, `prepare_commit`, `apply`, `commit` or `close` observes the result of the preceding operation under that lock. A series of calls can span several revisions.
- `plan := store.prepare_commit(writes, none)!` captures an independent batch. Supply an explicit increasing `i64` sequence in place of `none` to preserve gaps. `plan.preview` holds a detached copy. Keep inputs unchanged during a call. Drop unused plans when finished.
- `plan.apply()!` installs once. Copies of that plan return the same receipt on retry, even after a later commit. A different plan based on an older revision must be prepared again. ID allocation alone leaves plans valid.
- `store.commit(batches, receive)!` makes the accepted prefix visible together. Inspect `refused` and `receipts` on the result. The callback receives the zero-based index and sequence of each accepted batch in order after the lock is released. It can call the store again and may see a newer revision.
- `store.close()` closes all handles, including pending plans and receipt retries. Check with `is_closed()`. Opening the input files again creates a separate store.

The [pinned Pi comparison](../../scripts/vroom-memory-conformance.mjs) checks shared retries, reads and ID reservations. Hashish adds two safety checks for concurrent callers. It rejects stale plans and rejects retries after close. The command-line sessions below retain one pending slot each.

## Send requests

Start a process without input redirection. Send one UTF-8 JSON object per line and read one reply before sending the next command. Each process owns one ordered session. It accepts LF and CRLF and flushes each reply. For example, send these lines to a fresh `memory-store`.

```jsonl
{"op":"commit","batches":[[{"type":"conversation","value":{"id":1}}]]}
{"op":"mintId"}
{"op":"prepareCommit","writes":[{"type":"entry","value":{"id":2,"conversationId":1,"kind":"note","data":"Review ready"}}]}
{"op":"entry","id":2}
{"op":"apply"}
{"op":"entry","id":2}
{"op":"close"}
```

The replies are

```jsonl
{"result":{"kind":"stored","stored":1,"receipts":[[0,1]]}}
{"result":2}
{"result":{"seq":2,"writes":[{"type":"entry","value":{"id":2,"conversationId":1,"kind":"note","data":"Review ready"}}]}}
{"result":null}
{"result":2}
{"result":{"entry":{"id":2,"conversationId":1,"kind":"note","data":"Review ready"},"commitSeq":2}}
{"result":null}
```

All [13 lookups and scans](jsonl-queries.md#query-a-snapshot) use the same request fields as `query-store`. Reads reflect only applied writes. They return detached values, including nested arrays and objects. Use the cursor with the same filters and snapshot throughout a traversal.

| Operation | Other fields | Behavior |
| --- | --- | --- |
| `mintId` | None | Issues the next safe integer. ID 1 is reserved for the root. An empty store starts at 2. Writes can advance the next ID. Retiring a document does not free its ID. |
| `commit` | `batches` | Accepts up to 64 ordered batches of [Pi storage writes](jsonl-queries.md#commit-to-a-new-copy). An empty list stores nothing. An empty batch advances the sequence. |
| `prepareCommit` | `writes`, optional `seq` | Validates one batch and returns a preview with resolved document copies. The sequence defaults to the current value plus one. An explicit sequence must increase. |
| `apply` | None | Installs the prepared batch once. Repeating it returns the original sequence. A new successful preparation replaces the previous one. |
| `discard` | None | Forgets a pending preparation and its repeat receipt. Already committed data stays in the session. |
| `publish` | `expectedSequence` | Only in `stage-store`. Requires an exact match and no pending preparation. Writes a new directory, returns the receipt and exits. |
| `close` | None | Ends the session and discards all unpublished changes. |

A failed replacement in `memory-store` leaves the previous preparation available. A successful intervening batch invalidates a pending preparation. Issuing an ID does not change the sequence. Format 1 stores accepted writes, so an ID minted without a corresponding write can be issued again after reopening.

## Handle rejection and interruption

**Temporary mode.** `hashish vroom memory-store [SOURCE]` ends at a clean EOF or `close`. An invalid request returns `{"error":"Request rejected"}` and the session can continue. When batch validation fails, the preceding batches remain visible. For instance, `{"result":{"kind":"refused","stored":1,"receipts":[[0,1]]}}` means that only batch zero was stored at sequence 1. The rejected batch changes no records or indexes. Later batches are skipped.

**Staged mode.** `hashish vroom stage-store [SOURCE] NEW_NAME` requires a terminal `publish` or `close`. Any rejected request or refused batch ends the session with exit code 1. An unexpected EOF discards staged changes. Earlier replies describe temporary state. Only the final `copied` receipt confirms publication. Do not send more requests after `publish` or `close`.

Publication replays the encoded batches, reclaims unused records and verifies that reopening reproduces the same files and committed state. It rechecks the selected source before an exclusive directory rename. Concurrent publishers cannot replace a winner. A changed source or an existing destination prevents publication. A concurrent writer could resume after the final source check. Keep the source stopped. If a sync or receipt write fails **after** publication, inspect the destination before retrying. Protect incomplete private staging directories as described under [recovery and permissions](jsonl-recovery.md).

## Limits and verification

- Select a trusted parent with `--root`. Use a relative source and a fresh single-component destination. Omit `--policy`. A recoverable source contributes its confirmed prefix. Neither mode edits the original.
- Each line allows 65,536 bytes excluding the line ending. An oversized or unterminated line ends either session. Use a binary pipe for byte-exact framing. On Windows, direct console or redirected file input may use the C runtime's text translation.
- The [recovery limits](jsonl-recovery.md) constrain JSON values, bytes and edit work. Sessions admit up to 65,536 write operations less the number of IDs in a seed. Ordinary queries preserve the selector and page bounds of `query-store`. Checkpoints must also fit format 1 before reclamation. Storage validation cannot establish the business validity of a record.
- The [reference runner](../../scripts/vroom-memory-conformance.mjs) executes Pi's 32 storage conformance cases plus six additional scenarios. The [V backend](../../hashish/internal/durable/memory.v) replays all 536 calls, including the six after close. The [pipe tests](../../test/integration/memory-store.mjs) cover all 530 reachable exchanges. The [publication tests](../../test/integration/stage-store.mjs) compare receipts and bytes across the 34 pinned commit scenarios.
- The [V contracts](../../hashish/internal/contracts/memory.v) cover ID exhaustion, sequence checks, eligibility to install a prepared batch or return a receipt and the publication decision. [Two sequence proofs](../../test/verification/memory_race.v) check competing plans in either order and replay after a later commit. The proofs assume serialized calls. [Threaded tests](../../hashish/internal/durable/shared_memory_test.v) exercise the lock and callbacks. They do not prove the I/O, decoder, state merge or complete transaction. See [performance and methodology](quality.md#memory-storage).
