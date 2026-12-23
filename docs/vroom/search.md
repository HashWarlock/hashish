# Search Vroom transcripts

In [Vroom](README.md#launch-from-a-product), select **Search messages** or press **Ctrl + K** (**Command + K** on Mac). Enter terms such as `dispatch approval`. Use the product selector to narrow the results. Press **↓** or **↑** to navigate and **Enter** to open the matching transcript entry. Opening search stops dashboard listening. Let pending tile edits finish saving before opening a result.

The map searches each readable product independently. It interleaves results by position within each product, then by time, and displays up to 36 matches. A failed product has a retry control. A fresh grant check can remove its results entirely. Users with `vroom.handoff` can copy an exact entry reference to [a handoff](handoffs.md). A reference identifies a source and grants no permission to read it.

## Two ways to query

These commands use the signed-in launcher's primary product. Replace `ROOM_ID` with an ID from `hashish vroom list`.

```sh
hashish vroom search 'dispatch approval'
hashish vroom history ROOM_ID '"weekend handoff"'
hashish vroom history ROOM_ID 'dispatch appro*' 42
```

The first example requires both terms. The second searches one room for a phrase. The third finds a term and a prefix in local entries **before** revision 42. This bound filters by entry number. Results are ranked by relevance, so the last hit is not a pagination cursor.

| `vroom.read` arguments | Query semantics | Limits |
| --- | --- | --- |
| `query`, optional `limit` | Each space-separated term is quoted and joined with AND. Operators and wildcard syntax have no special meaning. | Up to 200 UTF-16 units. Default 36 hits, range 1–100. |
| `id`, `query`, optional `before` and `limit` | One room. Double quotes group terms and an unquoted trailing * requests a prefix. | 1–500 UTF-16 units. Default 20 hits, range 1–20. Optional positive exclusive revision bound. |

SQLite FTS5 applies its Unicode tokenizer. An empty match expression returns no hits. A search cannot include a watch cursor. The reply contains `product`, `hits` and `more`. Room history also returns `indexedThrough`, including revisions without a message. Each hit contains `id`, `title`, `archived`, `role`, `revision`, `at` and a plain-text `snippet` limited to 300 Unicode code points. The source entry supplies the full message.

## Scope and recovery

- The V host requires approved `map.view` and `vroom.read` access and rechecks the account, product, policy and grants before releasing results. A history query uses the same product access as a transcript read. Roam's worker-only history RPC and plugin admission lifecycle remain separate work.
- The search covers committed user messages, model prompts and accepted assistant responses, including archived and pre-reset history. A fork's inherited entries stay under their original room. Titles, task metadata, credentials, pins and the contents of external chats are outside the message index.
- SQLite must include FTS5. Each product has a local, derived `.hashstack/roomsearch-<product digest>.sqlite` file. It contains message text in plaintext. Protect it and its SQLite sidecars like the transcript. Search terms go to the local host and are excluded from the index and telemetry. The recorded action is `vroom.search` or `vroom.history`. Shell history can retain CLI arguments.
- The first search synchronizes **all** rooms in the product because FTS5 computes relevance over the whole indexed corpus. Later searches read changed revisions in bounded pages. One [Chord snapshot](../chord.md) spans the room list, cursor validation, replay and hit verification. One index transaction covers text, metadata and cursors. An interrupted transaction rolls back. An older or divergent source invalidates the affected cursor. A mismatched hit fails the request and invalidates its room for the next search.
- Back up the authoritative `.hashstack/vroom.sqlite` store. Stop all clients before replacing files. To rebuild the derived index, move just its file and any sidecars out of the product directory together while clients are stopped, protect the moved copies and search again. Unsupported schemas fail closed. Search runs in the foreground, so the initial query can take longer on large products.

## Reference checks and timings

The [conformance driver](../../scripts/vroom-search-conformance.mjs) reads the pinned Git objects in [the inventory](upstream.json). It executes Roam's query builders, search database and the Durable and Chord truncation helpers. The database adapter substitutes a local error factory for the Roam host. Its 31 valid query pages check hit order, roles, snippets, identifiers, limits and history cutoffs. Separate V tests cover malformed arguments, access loss, concurrent readers, tampering and recovery. The query fixtures compare 97 examples and character classification across all 1,112,064 Unicode scalar values. Truncation fixtures exercise 19 head and prefix pairs and 12 size values.

Tests run offline with the checked-in fixtures. Regenerating or comparing the fixtures requires a trusted local clone containing the pin and Node 24 with Unicode 17. The optional benchmark uses the repository's V compiler.

```sh
.tools/v/v -cc gcc test hashish/internal/roomsearch hashish/internal/chord hashish/internal/durable
node scripts/vroom-search-conformance.mjs /path/to/pi --check
HASHISH_SEARCH_BENCH=1 node scripts/vroom-search-conformance.mjs /path/to/pi --check
```

One Linux x86-64 run used 16 rooms and 1,024 synthetic messages, five warmups and 50 measured calls per query. Both implementations returned identical ordered entry IDs, revisions, roles and snippets on the measured queries. [Raw samples and versions](search-measurements.json) include the SQLite versions, which differ between the two builds.

| Warm query | Pi p50 / p95 / p99, ms | Vroom p50 / p95 / p99, ms |
| --- | ---: | ---: |
| Product, 36 hits | 2.639 / 6.423 / 7.496 | 5.475 / 9.181 / 23.703 |
| Room history, 12 hits | 2.239 / 3.240 / 3.637 | 2.063 / 3.893 / 12.558 |
| Product, no hits | 0.270 / 0.801 / 0.904 | 1.305 / 3.322 / 8.846 |

Pi times the open search database. Vroom also opens local storage, reconciles cursors and checks hits against the transcript. Both exclude authentication, transport, rendering and initial transcript creation. Vroom's first search took 58.61 ms including index construction. Pi's batch indexing took 174.11 ms. These cold timings cover different operations. The resulting index files occupied 528,384 bytes for Vroom and 585,728 bytes for Pi. These results describe one machine and workload. They establish no cross-platform performance guarantee.
