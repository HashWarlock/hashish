# Conversation tails

[ConversationTails](../../hashish/internal/durable/conversation_tails.v) ports Pi's [session cache](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/session/conversation-tails.ts) to V. It tracks the newest visible entry and the newest entry carrying a context head. A marker's own ID determines whether it can answer a historical query. Its head identifies the start of the selected context.

## Read committed conversation context

Use `contextBounds` to find the latest visible entry and the summary or reset that controls the active range. Use `readContext` to reconstruct that range. Both operations run in the selected [memory](memory.md), [live JSONL](live-store.md), [SQLite](sqlite.md) or [Chord](chord-store.md) session. Native callers can also use `SharedMemory.query`.

The following example creates a temporary conversation, appends two messages and resets it. The last request reads the original messages at entry 4.

```sh
bin/hashish vroom memory-store <<'EOF'
{"op":"commit","batches":[[{"type":"conversation","value":{"id":2}},{"type":"entry","value":{"id":3,"conversationId":2,"kind":"pi.user","model":[{"role":"user","content":"Review Billing"}]}},{"type":"entry","value":{"id":4,"conversationId":2,"kind":"pi.user","model":[{"role":"user","content":"Confirm release"}]}}]]}
{"op":"contextBounds","conversationId":2}
{"op":"commit","batches":[[{"type":"entry","value":{"id":5,"conversationId":2,"kind":"pi.reset","head":5}}]]}
{"op":"readContext","conversationId":2}
{"op":"readContext","conversationId":2,"at":4}
EOF
```

The first bounds result has `tail: 4` and `head: null`. The current range after the reset has no messages. A historical read uses the newest marker at or before the requested entry. A fork sees its parent's entries only through the fork point. Supply a positive integer conversation ID and omit `at` for the current view. An explicit `at` must identify a visible entry. The session refuses a gap, future ID, unrelated entry or invalid lineage. An empty conversation has null bounds and an empty view.

The [range reducer](context-range.md) returns the head record, active entries, their contributions and ordered messages. These are **private storage reads**. Records and markers can contain original content and edit history. Limit access to the selected store, then apply the product's reference permissions before sharing context. The commands do not run a model, read another product or grant a role.

### Cache lifetime and recovery

The [session](../../hashish/internal/durable/session_tails.v) holds the owner lock during a read. The first lookup resolves the lineage. For a known conversation, a committed entry above every prior ID and inherited cutoff can advance the latest entry and marker in memory. An older lookup cannot displace a newer marker. Uncommitted drafts never change the cached result. Replaying an accepted batch has no additional effect.

Sparse imports can place an entry inside an existing fork's inherited history. Such a write invalidates both indexes. The next read checks storage again. A new projection starts cold, including after a journal or SQLite reload. Read-only handles and Chord replicas bypass the tail cache. A reader keeps a stable snapshot until an explicit `refresh`. Reopening a store starts with its committed data.

`readContext` still scans the selected range. The cache accelerates bounds lookup. A range has the existing 65,536-record limit and [compaction](compaction.md) value and size checks.

### Verify session behavior

The [source comparison](../../scripts/vroom-conversation-tails-conformance.mjs) captures ten actual Pi session commits, 29 pairs of cached and read-only responses, and one refused cutoff. [V tests](../../hashish/internal/durable/session_tails_test.v) replay them through all five handles and cover publication errors, a rolled-back SQLite transaction, a stale Chord writer, discarded drafts, partial acceptance and sparse imports. [CLI tests](../../test/integration/session-tails.mjs) reopen historical views on the three disk stores.

```sh
.tools/v/v -cc gcc hashish/internal/durable/session_tails_test.v
node --test --test-isolation=none test/integration/session-tails.mjs
bash scripts/verify.sh --sequences
```

The [contracts](../../hashish/internal/contracts/session_tails.v) cover the append decision, marker reuse, retention and refusal of invisible cutoffs. [Sequence checks](../../test/verification/tail_steps.v) cover discarded drafts and historical lookups. Tests exercise the underlying locks, storage and publication order.

The optional timing command below also measures warm and uncached bounds reads against the same in-memory snapshot. For each of 10 warmups and 100 measured rounds, it appends one entry, times the next bounds lookup and then times a full range read including the index rebuild. The writer starts with 128 entries. The active range grows from 33 to 142 records. These measurements exclude CLI parsing and disk publication.

## Cache API

The standalone component requires one serialized session that owns its writes. Publish every durable commit in order, wait for pending appends before reading, and supply authorized storage callbacks. Never share a cache across products or sessions.

| Method | Contract |
| --- | --- |
| `apply` | Accept a committed batch of conversation and entry records. A new root starts empty. A fork stays unknown until storage resolves its inherited history or it appends its own entry. Task, submission and document writes can be projected to `TailUnrelated`. |
| `peek` | Inspect the latest ID without a read or change in recency. V uses `none` for unknown, zero for known empty and a positive ID for an entry. |
| `latest` | Return the latest ID. Run the fallible callback only on a miss. An empty answer is cacheable. |
| `marker` | Return a full marker or `TailEntry{}` for no marker. Use `none` for no cutoff. A cached absence answers every cutoff. A known marker answers cutoffs at or after its ID. Read older history without replacing a newer marker. |
| `size`, `markers` | Count retained conversations in the two independent least-recently-used indexes, including cached empty answers. |

A read with a cutoff can populate the marker cache only when the latest visible entry is known to be at or before that cutoff. An inherited marker can retain the parent's conversation ID. Failed reads propagate without caching their results. A batch with invalid IDs fails before either index changes.

The [indexes](../../hashish/internal/durable/conversation_tails_lru.v) use links keyed by positive conversation IDs. They hold up to **4,096 latest IDs** and **256 complete markers**. These are count limits. Memory for marker bodies depends on their size. Store validated JSON trees in `TailEntry.fields` for optional model messages, data, edits and task attribution. The V implementation copies nested arrays and objects on retention and cache hits so mutation by a caller cannot alter retained state. Pi freezes objects in place. The V callbacks run synchronously on the owning session.

## Verify

Use Node 24, the pinned compiler and a Pi checkout containing the revision recorded in [upstream.json](upstream.json).

```sh
node scripts/vroom-conversation-tails-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc hashish/internal/durable/conversation_tails_test.v
HASHISH_TAILS_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/conversation_tails_test.v
```

The [generator](../../scripts/vroom-conversation-tails-conformance.mjs) verifies the Durable tree and runs Pi's class from the pinned Git blob. The [native tests](../../hashish/internal/durable/conversation_tails_test.v) replay [six traces](../../hashish/internal/durable/testdata/pi-conversation-tails.json) with 90 steps, 9,108 commit batches and 26 storage callbacks, including failed reads. Each step checks results, callback counts, errors and index sizes. Extra native tests exercise invalid batches and nested snapshot isolation. An array-based reference checks the LRU links across 16,384 deterministic operations at capacities 1, 2, 7 and 31.

## Timing

The optional benchmark preloads both indexes to capacity, then times 256 latest-ID hits and 256 marker hits in each batch. Markers contain an ID, conversation ID, kind and head with no optional payload. Timing includes recency updates. It excludes filling, validation of the results, storage, and the cost of copying larger marker bodies. After 10 warmups it reports 100 samples and nearest-rank percentiles.

On a shared Linux x86-64 worker with V 0.5.3 `396bde5` and GCC 14.2.0, a batch of 512 hits took **0.172 ms** at p50, **0.336 ms** at p95 and **0.593 ms** at p99. These figures describe one local run during other builds. Scheduling and concurrent compilation can affect the tail.

<details>
<summary>Raw samples in collection order</summary>

```json
{"latestHits":256,"markerHits":256,"warmup":10,"samples":100,"ns":[205769,272860,159190,347056,248089,226428,156860,156724,183623,153447,153453,171935,233828,161927,174436,175872,246370,325556,207234,170129,167410,183890,157452,157685,189834,163982,176060,469671,275827,182505,162009,162246,335885,270333,154346,154274,593059,156283,155953,181923,154064,211247,166696,155960,156023,156065,164130,184983,154043,153319,153114,157945,172466,173258,153859,153526,153547,153861,221862,267906,283239,154936,154067,228142,179257,214572,146291,146624,146517,244910,192708,196271,146878,219510,149397,263331,272870,156050,205663,362616,157199,212248,154834,154035,187723,155750,155711,206275,153852,153693,172495,202495,154217,208946,256588,181591,159213,3703950,178350,150194],"p50Ns":171935,"p95Ns":335885,"p99Ns":593059}
```

</details>
