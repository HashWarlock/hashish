# Keep a local Vroom journal open

Use a journal for a private record of decisions that you can update, read at a point in time and recover after restarting. It uses Pi Durable format 1 JSONL. The product map and signed-in rooms continue to use SQLite.

**Use a trusted, private directory on a local disk.** Anyone with filesystem access may be able to read or change the content. Keep credentials in the system keystore. Back up imported data and stop other tools that can edit these files. This API uses OS permissions. It does not check product roles, run agents or expose a network endpoint.

## Try the V example

From the Hashish checkout, run `.tools/v/v -cc gcc run examples/vroom/journal`. The [example](../../examples/vroom/journal/main.v) creates a disposable journal for a Billing release, opens a reader, updates the decision, then closes both handles and reads the history from disk.

```text
Confirmed change 1
Confirmed change 2
Writer sees Hold
Reader before refresh sees Review
Reader after refresh sees Hold
Reopened history at change 1 shows Review
Reopened current decision is Hold
```

For a persistent journal, call `hashish.open_vroom_journal(root, name, mode)!` with an existing root and a single child name. Use `defer { store.close() }` after opening. Copies of the handle share a session. Closing one closes them all.

| Mode | Behavior |
| --- | --- |
| `create` | Creates a new private directory exclusively, then opens a writer. An existing name fails. |
| `write` | Opens an existing journal, verifies its history, repairs recoverable tails in place and holds the writer lock until close. |
| `read` | Opens an existing snapshot without repair. Call `refresh()!` between pages or transactions to see newer commits. A failed refresh preserves the old view. |

Use `query(request)!` for a decoded [read request](jsonl-queries.md). Use `commit(text, receive)!` for JSON containing `expectedSequence` and `batches`. Each callback receives the zero-based batch index and the confirmed sequence as `(int, i64)`. It can read or write through the same handle. Other commits may have advanced the head by the time a callback runs. Check the returned `refused` and `receipts` fields even on success. `mint_id()!` reserves an ID for the current writer session. Only committed records survive a restart.

## Use the CLI

Run `bin/hashish vroom live-store create billing --root PRIVATE_DIRECTORY` with an existing private root. On Windows use `bin\hashish.exe`. Send one UTF-8 JSON object per line and read each reply before sending the next line. The V method `exchange(text)!` accepts the same objects and returns the result directly.

```jsonl
{"op":"status"}
{"op":"commit","expectedSequence":0,"batches":[[{"type":"conversation","value":{"id":1}}],[{"type":"entry","value":{"id":2,"conversationId":1,"kind":"note","data":"Hold for review"}}]]}
{"op":"entry","id":2}
{"op":"close"}
```

Expected replies

```jsonl
{"result":{"readOnly":false,"lastSequence":0,"maintenancePending":false}}
{"result":{"kind":"stored","stored":2,"receipts":[[0,1],[1,2]]}}
{"result":{"entry":{"id":2,"conversationId":1,"kind":"note","data":"Hold for review"},"commitSeq":2}}
{"result":null}
```

Reopen with `read billing` or `write billing` under the same root. Readers can send `{"op":"refresh"}` to get the committed sequence. Writers can send `{"op":"mintId"}`. Either can request `status`, any of the 13 reads or `close`. EOF at a frame boundary closes the session. An invalid request returns `{"error":"Request rejected"}`. Oversized or unterminated frames stop the process.

## Understand a failed write

- A stale sequence fails before append. A batch refusal can still leave a **confirmed prefix**. Inspect the receipt pairs and resubmit only changes you still need.
- An append, sync or reply failure can leave a committed change without a delivered receipt. Reopen, check the sequence and read the affected records before deciding to retry. A complete marker can survive a failed final flush. Recovery refuses missing required data and hides unconfirmed records.
- Cleanup happens after confirmation. If replacement or removal fails, `maintenancePending` on the writer signals deferred work. A later write or writable reopen retries it. Obsolete task files and superseded latest-only history can be removed. Rewindable history stays available.
- A second writer is refused. Reader capture and publication use a separate short lock. Contention is retried at most four times. A busy reader can retry a refresh later. These locks coordinate Hashish clients. Keep Pi writers, sync tools and direct file editors stopped.

## Storage boundaries

The writer checks the existing bytes, plans the accepted prefix and verifies that the result can reopen. It groups changes by file, appends and flushes task and document data first, then appends and flushes the confirming records in `main.jsonl` before returning receipts. On Linux and macOS it syncs the directory and requires a private writer directory and private files for appends. On Windows it uses write-through file creation and replacement with explicit file flushes. Windows has no equivalent unprivileged directory flush. Use a private ACL on an imported store.

The [recovery bounds](jsonl-recovery.md#scope-and-limits) apply. Live writes also leave room inside the 256-file and 16 MiB limits for one interrupted replacement as large as the largest affected sidecar. Back up and use [offline recovery to a fresh copy](jsonl-recovery.md) if there is insufficient room for repair. Large journals are reread and validated during publication. See [measurements](quality.md#live-journal) and [formal verification](../platforms.md#formal-verification) for the test scope and remaining OS assumptions.
