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

- The V host requires approved `map.view` and `vroom.read` access and rechecks the account, product, policy and grants before releasing results. A history query uses the same product access as a transcript read. The [private session API](#private-session-search) checks worker ownership separately.
- The search covers committed user messages, model prompts and accepted assistant responses, including archived and pre-reset history. A fork's inherited entries stay under their original room. Titles, task metadata, credentials, pins and the contents of external chats are outside the message index.
- SQLite must include FTS5. Each product has a local, derived `.hashstack/roomsearch-<product digest>.sqlite` file. It contains message text in plaintext. Protect it and its SQLite sidecars like the transcript. Search terms go to the local host and are excluded from the index and telemetry. The recorded action is `vroom.search` or `vroom.history`. Shell history can retain CLI arguments.
- The first search synchronizes **all** rooms in the product because FTS5 computes relevance over the whole indexed corpus. Later searches read changed revisions in bounded pages. One [Chord snapshot](../chord.md) spans the room list, cursor validation, replay and hit verification. One index transaction covers text, metadata and cursors. An interrupted transaction rolls back. An older or divergent source invalidates the affected cursor. A mismatched hit fails the request and invalidates its room for the next search.
- Back up the authoritative `.hashstack/vroom.sqlite` store. Stop all clients before replacing files. To rebuild the derived index, move just its file and any sidecars out of the product directory together while clients are stopped, protect the moved copies and search again. Unsupported schemas fail closed. Search runs in the foreground, so the initial query can take longer on large products.

## Private session search

Run the [Billing example](../../examples/vroom/search/main.v) from the repository root. It creates a disposable private session, indexes an invoice decision, closes the writer and opens the saved result as a reader.

```sh
.tools/v/v -cc gcc run examples/vroom/search
```

```text
Billing  |  Invoice review approved
Billing  |  Opened the original entry
```

The public V API serves [Durable conversations](../../hashish/internal/durable/conversation_store.v) on a single trusted host event loop. The map and CLI use their existing product search path. These two paths use separate files and permissions.

1. Open `hashish.open_vroom_search(root, product, 'startup', access)` with a private Durable root. Supply the caller's principal digest, kind and worker session from the authenticated host. Never accept these fields from a query. Give the caller only its own handle.
2. Use `host.attach(identity, source, conversation)` for each eligible open conversation. The session UUID must match the source under this root. The worker's `search(query, before, limit)` scopes history to that conversation. Zero omits the exclusive entry bound. The response reports `indexed_through` even for an empty page. The host decides which subagents have a name or are archived.
3. Use `host.person(identity)` for a reader. Register an exact transcript entry provider with `client.register`. Offer `pi.search.messages` only while listed by `client.commands()`. Pass `hit.id` from the most recent `client.search(query, limit)` to `client.open`. The provider receives the exact session, conversation and entry. It must enforce its own transcript read permission. A new search or changing the provider invalidates old result handles. Reading indexed messages never starts a worker.
4. Forward permanent removal to `host.removed(principal, session)`. This purges the session from search and records a tombstone against late commits. The authoritative lifecycle service owns source deletion. Archiving only updates the live metadata. Call `close()` on retired handles and hosts.

The access callback receives `(principal, product, session, conversation, action)` and returns `VroomSearchAccess`. Return an empty value to deny. Treat access checks as synchronous reads and avoid reentering the host.

| Action | Scope | Decision |
| --- | --- | --- |
| `history` | Exact worker, product, session and conversation | Allow indexing and history for this binding. Ownerless conversations qualify. For owned conversations supply `main`, `named` or `conversation_archived`. |
| `search` | Person and product, empty session and zero conversation | Allow the registered search command. |
| `read` | Person and session, zero conversation | Allow all indexed conversations in this session. Supply the current title, authorized path and archive flag. |
| `remove` | Lifecycle principal and session, zero conversation | Authorize an irreversible removal from this product's search index. |

The server checks session access before ranking, refreshes the places selected for display and ranks again when permissions change. Opening a result checks current access and the original indexed entry. A worker cannot redirect a query to a different source. Search failures return a generic error without SQL, terms or message text.

### Writes and recovery

[Local commit notifications](../../hashish/internal/durable/conversation_feed.v) run after a successful Durable receipt and outside the writer mutex. Catch-up starts from the committed cursor, in pages of 32 entries with a 256 KiB text target. One oversized message stays intact. Only local user and assistant speech is indexed. Fork ancestry, images, tool output, injected chat summaries and expanded mentions are excluded. Every scanned entry advances the cursor. The host hashes the source prefix at attachment and extends it at append. Each successful advance saves a digest of the previous boundary. After a restore, the worker retains a shorter prefix only when its last ID and digest match an earlier committed boundary. It invalidates tickets for the lost tail, changes the writer generation and rejects old writes. A replaced prefix or a missing commitment triggers a full rescan of that conversation.

Protect `.hashstack/history-<product digest>.sqlite` and sidecars as private transcript data. SQLite needs FTS5 and JSON functions. History uses plaintext storage. Only startup can create an empty index. A running reload uses `'running'` and requires a compatible file for the same product. By default an index failure retires the affected host and detaches its workers. Authoritative writes remain committed. Reopen the host, reauthorize the clients and attach the open sources again. Other hosts keep their own lifetimes.

Startup can rebuild a database with a lost schema stamp (version zero) only when the application ID, product identity and all schema objects match a known Vroom layout. It drops the derived rows and cursors inside one transaction, rotates the instance and retains deletion records. Running hosts refuse a missing or unstamped file. Unknown schemas and newer versions require operator review. Before a manual rebuild, stop clients, safeguard the old file and its sidecars and reconcile removals with the authoritative catalog.

The [pinned driver](../../scripts/vroom-search-host-conformance.mjs) runs Pi's worker admission, message selection, range handling, SQLite and person ranking with local adapters for transcripts and permissions. [V replay](../../hashish/internal/roomsearch/session_parity_test.v) checks nine records, six history pages and three authorization traces. [Native integration tests](../../hashish/internal/roomsearch/session_host_test.v) cover two clients, open and closed workers, restored stores, denied access, exact navigation, removal and interrupted writes. See the [worker and command tests](plugin-testing.md#test-search-recovery-and-commands) for the extended comparison.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-search-host-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc hashish/internal/roomsearch/session_parity_test.v
HASHISH_SESSION_SEARCH_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomsearch/session_host_test.v
```

### Retry a failed write

For a host with a timer queue, install `host.schedule_recovery(after)!` once before attaching workers. The `after` function enqueues a single callback on the same owner event loop after the specified delay. Keep callbacks serialized with worker and client calls. See the [V example](../../examples/vroom/search-delivery/main.v).

An interrupted publish checks the current grant, worker binding, writer generation and saved bookmark before scheduling a retry after one second. The callback fetches a new page from that bookmark. A failed attempt stays dormant until another real commit. A commit can wake a pending conversation while another advances. Closing the worker or host makes its outstanding timer inert. Loss of authority or an unreadable index still stops delivery. The aggregate `host.recovery()` snapshot exposes outstanding work, scheduling, active scanning, pages, attempts, failures and retries without transcript content.

### Use the message command

Call `client.message_action(text)` to get a menu choice. It checks the link provider and performs no search. On selection, create one `mut panel := client.messages()` for the client. Supply the choice's query, then send each edit through `panel.input(text)!`. A request with zero delay needs no work. Otherwise schedule `panel.run(request)` after 200 ms and deliver the result to `panel.settle(reply)`. A second edit, a different page or a provider change invalidates older work.

Read `panel.view()` before rendering. The page distinguishes hidden, idle, too long, loading, failed, empty and ready states. Queries use a 200 UTF-16 unit limit after trimming. Results are capped at 36. Draw `hit.label()` and render each `hit.excerpt(query, clipped)!` part as plain text with optional emphasis. The host measures space and chooses whether to shorten the lead-in. Never interpret a transcript as HTML. Use `panel.retry()!` after failure, `panel.open(hit.id)!` for an exact entry or `panel.close()` on dismissal. A view refresh rechecks permissions, names and stored tickets. The map and CLI continue to use their separate product search interface.

## Quote committed conversation history

The [V host API](../../hashish/api.v) exposes `quote_vroom_history(scope, authorize, load)!` for an embedding application that already reads Pi conversation records. The host supplies a trusted `VroomHistoryScope` with a signed-in principal, product, room and numeric conversation ID. The loader must select committed records only from that room and conversation, in increasing entry order. A page is limited to 220 entries, the largest selection of 20 items and five neighbors per side. The existing compaction input bounds apply.

The host returns a fresh `VroomHistoryGrant` for this scope before loading and before release. Require current membership, activity, permission to read the selected conversation, a positive authorization generation and expiration in Unix milliseconds. A withdrawn grant, expired session, changed generation, mixed conversation, repeated entry or store failure releases no quote. The public failure omits storage details.

Each returned entry contains its ID, displayed role, optional author and quoted text. The [projection](../../hashish/internal/durable/history_excerpts.v) removes sender and chat headers, mention expansions, tool arguments and results. Internal reasoning becomes a fixed placeholder. Context changes become markers. Treat the result as untrusted quoted history. It is never automatically inserted in a model prompt.

The page budget of 50,000 UTF-16 units includes prefixes and newlines. A first entry can be clipped. A later entry that does not fit is omitted and its ID is returned for resumption. V keeps Unicode characters intact when clipping. The [pinned comparison](../../scripts/vroom-history-quotes-conformance.mjs) covers 25 records across 11 pages. [V replay](../../hashish/internal/durable/history_excerpts_test.v) checks exact projections and malformed input. [Authorization tests](../../hashish/history_quotes_test.v) cover denial, expiry, withdrawal, recovery and conversation isolation. V and Z3 verified 71 conditions for [entry order, content selection and the output budget](../../hashish/internal/contracts/history_quotes.v).

This API projects the supplied page. Pi's complete agent history tools, configuration switches, selection cursors and handoff execution remain part of the [plugin backlog](bundled-replay.md).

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
