# Read and update a stopped Durable store

Use these commands with an offline Pi Durable format 1 JSONL directory that you are authorized to read. Stop all writers, back up the store and keep the source, requests, results and copies private. **A query prints record content**, which can contain personal data, prompts or credentials. These local operations use filesystem access. They do not check product grants, run tasks or modify live SQLite rooms.

For several reads or changes in one process, [work in memory and optionally publish a checkpoint](memory.md).

## Try the sample

[Build Hashish](../../README.md#inspect-a-workflow-offline) and run the following from the repository root. Choose new directory names for both outputs. On Windows use `bin\hashish.exe`.

```sh
bin/hashish vroom query-store examples/vroom/recovery examples/vroom/queries/document.json
bin/hashish vroom recover-store examples/vroom/recovery restored
bin/hashish vroom commit-store restored examples/vroom/queries/commit.json updated
bin/hashish vroom query-store updated examples/vroom/queries/document.json
bin/hashish vroom query-store restored examples/vroom/queries/document.json
```

The first read sees count 3. Recovery leaves out an unfinished update. The [change](../../examples/vroom/queries/commit.json) applies one Chord edit to the clean copy at sequence 4. The receipt `[0,5]` assigns batch zero to sequence 5. The last two reads show count 4 in `updated` and count 3 in `restored`. Running the same request against `updated` fails because sequence 4 is stale.

Use `--root` to select a private parent directory. Store and request paths must be relative to it. Omit `--policy`. Supply one UTF-8 JSON object in a `.json` file up to 65,536 bytes. Duplicate keys are refused, including escaped spellings. Use decimal integer tokens for IDs and sequence numbers within the safe integer range (absolute value at most 9,007,199,254,740,991). Sequence numbers start at zero for an empty store. See [storage limits and file permissions](jsonl-recovery.md) and [example requests](../../examples/vroom/queries).

## Query a snapshot

`hashish vroom query-store STORE REQUEST.json` reads the committed prefix even when [inspection](jsonl-recovery.md) reports removable material. It returns `{"result":...}` on success. An absent record returns `{"result":null}`. A rejected request, unsupported history or corrupt store exits with 1. Queries allow at most 32 object members and 40 values including the root.

| Request `op` | Other fields | Result |
| --- | --- | --- |
| `conversation`, `task`, `submission` | `id` | Current record |
| `submissionByRequest` | `conversationId`, string `requestId` | Submission indexed under that request |
| `entry` | `id`, optional `conversationId` | `entry` and `commitSeq`. The conversation restricts visibility to that fork. |
| `findLatestHeadMarker` | `conversationId`, optional `atOrBeforeEntryId` | Last visible head marker within the inclusive bound |
| `document` | `id`, `at` | Record, value, version and delta count since the last base |
| `findDocument` | `address`, `at` | Metadata for the document using that address at that point |

An `address` contains string `kind`, optional string `key` and `scope`. A scope is `{"kind":"session"}`, `{"kind":"conversation","conversationId":1}` or `{"kind":"task","taskId":7}`. An omitted key and an empty key are distinct. Use `"current"` or a nonnegative commit sequence for `at`. The creation commit is inclusive and retirement is exclusive. An address may later belong to a different document.

Only rewindable conversation documents retain historical values. Reading any numeric point by ID for a known current-only document fails, including points before creation. Historical metadata is still available through `findDocument` and `scanDocuments`. Metadata can include a later retirement sequence.

## Page through a collection

```json
{"op":"scanEntries","query":{"conversationId":1,"order":"ascending"},"limit":20}
```

All scans take `query`, `limit` from 1 through 256 and an optional `cursor`. Use `{}` when there are no required filters. Copy `result.next` to `cursor` on the next request, keep the same filters and snapshot, and stop when `next` is absent. `result.items` contains the page. The cursor excludes its `after` ID. A stored direction carries forward and a conflicting direction fails. An older cursor with just `after` uses the collection default.

| Operation | Required in `query` | Optional filters |
| --- | --- | --- |
| `scanConversations` | None | `ownerTaskId`, `ownerConversationId`, `order` |
| `scanEntries` | `conversationId` | Inclusive `minEntryId`, `maxEntryId`, `order` |
| `scanTasks` | None | `conversationId`, `kind`, `status`, boolean `abortRequested` and `background`, `order` |
| `scanSubmissions` | None | `conversationId`, `status`, `order` |
| `scanDocuments` | `scope`, `at` | `kind` |

Entry scans default to `descending`. Other scans default to `ascending`. Documents return metadata in ascending ID order and read only `after` from the cursor. Task statuses are `pending`, `running`, `waiting`, `sleeping`, `completing` and `terminal`. Submission statuses are `queued`, `placed`, `done` and `unanswered`.

A fork inherits parent entries through its cut point, including the cut itself. Each earlier cut can shorten that history. Scoped reads reject missing or cyclic ancestry. V also refuses interleaved visible ID ranges across fork segments, which could skip entries on the next page.

## Commit to a new copy

`hashish vroom commit-store STORE CHANGES.json NEW_NAME` requires a clean source. [Recover it first](jsonl-recovery.md) if necessary. Use a fresh direct child of the root as the destination. A request contains `expectedSequence` and `batches`, an ordered array of 1 to 64 arrays of Pi storage writes. An empty inner array still advances the sequence. A single batch may combine writes.

| Write `type` | Fields |
| --- | --- |
| `conversation`, `entry`, `task`, `submission` | `value` containing a Pi record with its own `id` |
| `document.create` | `record` and base `content` with `kind`, `version` and object `value` |
| `document.change` | `id` and `content` containing a new base or a `delta` with `version` and Chord `ops` |
| `document.retire` | `id` |
| `document.copy` | New conversation `record` and `source` containing `id` and `at` |

A document record has an ID and address fields. Conversation records for documents also require `history` (`latest` or `rewindable`) and `fork` (`current`, `initial` or, for rewindable documents, `asOf`). A copy preserves kind, key, history, fork mode and the materialized source version. The source must be a conversation document and cannot change in the same batch. A request can expand up to 64 copies with a shared 16 MiB encoding budget, 1,048,576 JSON values and a bounded edit budget. Store limits apply before reclamation. Application values may contain decimals.

The [V planner](../../hashish/internal/durable/jsonl_commit.v) stops at the first rejected batch, as Pi does. The CLI publishes **only complete requests**. It recovers the projected files, verifies a stable reopen and rechecks the original snapshot before exclusive publication. Receipt pairs contain the zero-based batch index and sequence. Rejected or stale requests exit with 1. If a directory sync fails after publication, verify the new directory separately. Keep writers stopped throughout. The final recheck cannot exclude a concurrent write.

Validation covers the storage format and replay. It cannot establish application-level consistency, provenance, authorization or task safety. For example, an imported conversation can reference an absent parent. A successful reopen does not validate all such references. For in-place updates, [open a local journal](live-store.md).

## Evidence

The [pinned comparisons](comparisons.md) cover 175 requests on three stores before and after reopening, including 28 misses and 15 expected errors. Across 34 write scenarios Pi accepted 39 of 58 proposed batches. Seventeen requests failed, two after an accepted prefix. V checks exact receipts and bytes both before and after reclamation, which changed seven results. The [query](../../test/integration/jsonl-query.mjs) and [commit](../../test/integration/jsonl-commit.mjs) tests exercise real CLI requests and directories. See [measurements](quality.md#durable-store-queries).

The [cursor](../../hashish/internal/contracts/jsonl_scan.v), [lifetime](../../hashish/internal/contracts/jsonl_history.v) and [publication](../../hashish/internal/contracts/jsonl_commit.v) contracts cover direction, bounds, document visibility, sequence admission and the complete-request condition. The proofs exclude JSON decoding, the index implementation, edit replay and filesystem behavior.
