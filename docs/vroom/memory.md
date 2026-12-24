# Work with a Durable store in memory

Use `memory-store` to explore records and try changes. Use `stage-store` to save a reviewed session to a new private directory. Both commands open a stopped Pi Durable format 1 store once. Omit the source to start empty. These are offline tools. Live product Vrooms continue to use SQLite and their normal sign-in and product grants.

**Use trusted input and a private terminal.** Reading or copying a log can expose private records, credentials, tool arguments and prompts. Only open files you have permission to read. Back up the source and keep writers stopped. The commands use local file permissions, never contact providers and never execute stored tasks.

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
- The [V contracts](../../hashish/internal/contracts/memory.v) cover ID exhaustion, sequence checks, eligibility to apply a prepared batch and the publication decision. They do not prove the I/O, decoder, state merge or complete transaction. See [performance and methodology](quality.md#memory-storage).
