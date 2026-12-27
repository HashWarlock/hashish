# Chord in V

Hashish uses [Chord](../hashish/internal/chord) to keep each Vroom's transcript, pins, task checkpoints and room summary consistent across process exits. Each write changes one object. The engine authenticates the caller and selects the product directory and scope before using the store. Never accept those values from a browser or agent.

This port follows the [document](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/documents) and [store](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/store) designs in Pi. See the [upstream license](vroom/PI-LICENSE). The V store has its own SQLite format, per-object revisions and pull-based change feed. It retains all document versions for fork history. The [Vroom link](vroom/link.md) subscribes to one authorized transcript by polling the change feed. Pi's host and plugin runtime, generic table/query engine, subscription routing between hosts, outbox trimming and cross-host synchronization remain outside this implementation.

The [Vroom document API](vroom/documents.md) adds versioned declarations, pinned handles, eviction and cancellable transactions for local V applications. It uses a private scope in this store.

The [live state API](vroom/registries.md) combines contributions, publishes changes to observers and drops obsolete results on withdrawal. Its values live in the process. Save decisions that must survive restart in Vroom documents.

[Resume a Billing check](vroom/jobs.md) after a restart. A second host reads the saved result and runs only the final handler.

For applications exchanging SQLite files with Pi Chord, use the [schema 4 document adapter](vroom/persistence.md). It keeps the original record IDs, revisions and outbox.

## Storage behavior

| Call | Result |
| --- | --- |
| `read` | All current documents and the object revision, or an empty object at revision zero |
| `select_docs` | Named documents at one consistent current revision |
| `at` and `select_at` | All or selected documents at an exact committed revision. Revision zero returns the initial empty state. Future revisions fail. |
| `list` | Objects with one requested live document, ordered by object ID. The revision covers the whole object. |
| `commit` | Atomically replace or retire named documents if the current revision matches. Return the committed revision and whether this was a duplicate. |
| `lookup` | Check a request ID and fingerprint after a lost response. A missing receipt has revision zero. |
| `watch` | Whole commits in revision order after an exclusive cursor |
| `watch_delta` | Whole revisions projected onto one named document, with independently replayable Pi wire batches |
| `apply_delta` | Apply one Pi delta batch to a JSON value without changing the input |
| `metrics` | Aggregate logical counts for one authorized product, with no document names or content |

A Vroom is an object. Its product ID, room ID and document name form the complete address of a value. The store treats a retired document as absent and a JSON null as present. Identifiers are nonblank UTF-8 strings of up to 256 bytes with no control characters. The durable layer also validates application-specific IDs, authors and payloads.

Each commit carries an expected revision, request ID and fingerprint of the authenticated request. The durable layer computes that fingerprint over the actor, product and original arguments. A retry with the same fingerprint returns the original revision even after subsequent writes. A different fingerprint with the same ID fails. A different ID at an obsolete revision fails with `Revision conflict`. Read the latest state before proposing another edit.

The connection takes a SQLite `BEGIN IMMEDIATE` lock and repeats the request and revision checks. It writes a receipt, all new immutable versions and their current pointers in one transaction with `synchronous=FULL`. The caller receives success only after commit. An error closes the transaction without publication. Readers use one SQLite snapshot and never create a missing database. The store refuses unknown schema versions.

For a [deferred job cancellation](vroom/deferred.md#abort-and-provider-cleanup), `commit_checked` also saves a local delivery request in the same transaction. The first such commit creates `chord_deliveries`. Each row records the product, room, task, actor, policy digest, revision and next eligible time. The provider UUID remains in the original private checkpoint. A worker reserves the request before contacting the provider and releases the database lock during the call. Only a matching, unexpired reservation can acknowledge it. Claims and acknowledgements leave document history, watch pages and replicas unchanged. Restoring an older backup can replay a request, so adapters must handle duplicate UUIDs.

A `read_view` keeps a read transaction open while a consumer lists objects, reads bounded watch pages and checks the resulting documents. Close it promptly to release the snapshot. [Vroom search](vroom/search.md) uses a per-commit generation marker to recognize a restored branch even when its last document is identical. The first successful append to a legacy v1 store adds a `generation` column in that transaction. Reads and duplicate retries leave the schema unchanged. Legacy writers remain compatible with its empty default. Consumers rebuild from zero at unmarked revisions. Generation markers are local to the database and grant no access.

If a writer exits before commit, its rollback journal can contain the only copy of the last committed pages. The next lookup uses the [private SQLite reader](../hashish/internal/storage/store_sqlite.v). It validates the database and sidecars, opens the existing file with `SQLITE_OPEN_READWRITE` and sets `PRAGMA query_only=ON` for application statements. This lets SQLite perform recovery before returning a receipt. The database directory must permit recovery. Leave the journal in place if recovery fails and restore the original file permissions before retrying.

- One commit carries 1 to 256 distinct document edits totaling at most 1 MiB of UTF-8 names and encoded bodies. An object revision ranges from zero through 2,147,483,647.
- A watch page returns up to the requested 1 to 100 commits, limited to 4 MiB of logical data. Store the last successfully applied revision and query again until the page is empty. A short page may still have a successor.
- The watch includes writes and retirements in the same commit. New clients can hydrate with `read` and then watch from the returned revision. The durable layer projects only public entries, excluding internal task leases.
- Back up `.hashstack/vroom.sqlite` with SQLite's online backup API or with all writers stopped. Protect the database and sidecars as private product data. History remains available after a reset or retirement.

## Incremental replicas

The [delta port](../hashish/internal/chord/delta.v) uses the [Pi tuple grammar](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/delta). To follow one document from revision zero, start with an empty JSON object and process a page as shown below. Persist the cursor together with the replica. The next page resumes from that cursor.

```v
mut replica := json2.Any(map[string]json2.Any{})
mut cursor := 0
for change in chord.watch_delta(root, product, room, 'summary', cursor, 50)! {
    replica = chord.apply_delta(replica, change.ops)!
    cursor = change.revision
}
```

A live document appears as `{"value": ...}`. Its retirement leaves `{}`. Even an unchanged document advances the cursor with an empty batch. This feed is internal to authorized V code. It reads a bounded watch page and the selected document at the starting revision. The delta saves replay payload when only a small part changes. SQLite still stores each committed document in full.

The producer emits inline paths, sets, deletes, text appends, front truncations and array splices. It can send a replacement when cheaper or when a path is reserved. The consumer also handles root array edits, permutations, short tuples and path definitions referenced within the same batch. It rejects unknown verbs, sparse writes, prototype paths, invalid permutations, unresolved references and UTF-16 offsets that split a surrogate pair. It limits each batch to 512 tuples, 65 path segments, signed 32-bit nonnegative indices and bounded JSON and copy work. A fresh batch has no dictionary state. A Pi sender that retains path IDs across batches must provide the definitions again. The V port does not implement JavaScript draft proxies, the Pi diff optimizer or the network transport.

### Compress an ordered stream

By default each change from `watch_delta` can be applied independently. For repeated paths, keep a `DeltaEncoder` per subscriber and document. Pass the explicit change operations to `sender.batch(change.ops)!`. On the receiving side keep one `DeltaDecoder` for that stream and use `receiver.apply(replica, wire)!`. Send batches in revision order. Discard the old stream state after a gap and resume from a full replacement or a newly hydrated replica with fresh codecs.

The first use of a path carries its segments. The second nonconsecutive use defines a numeric ID. Consecutive uses can omit the path only within one batch. A replacement clears both dictionaries, and an invalid batch leaves the receiving dictionary and replica unchanged. Dictionaries are bounded at 4,096 paths with a 2 MiB budget. Restart with a replacement before exceeding these limits. The encoder accepts canonical operations emitted by the V producer. The decoder validates received paths, tuple shapes and edits.

## Checks and measurements

Run these commands from the repository root with the pinned compiler and Z3 available.

```sh
.tools/v/v -cc gcc test hashish/internal/chord
.tools/v/v verify hashish/internal/contracts/chord.v
HASHISH_CHORD_BENCH=1 .tools/v/v -cc gcc hashish/internal/chord/bench_test.v
```

The [recovery test](../hashish/internal/chord/recovery_test.v) exits a child process after SQLite spills uncommitted pages. It checks that a read-only handle cannot read the hot journal, that the first receipt lookup recovers the committed state and that a retry returns the same revision. Other tests exercise concurrent writers, identifier collisions, exact-revision forks, explicit nulls, retirements, scope isolation, rollback after an injected failed write, malformed inputs, schema rejection, truncated history and page boundaries. The four [pure contracts](../hashish/internal/contracts/chord.v) cover commit admission, watch cursor bounds, page sizes and counter invariants. The pinned verifier proved 28 obligations with no skips. The SQLite adapter and operating system remain outside these proofs.

The benchmark uses a new temporary database and one serial caller. It warms up for 16 iterations and records 256 iterations. Each writes a summary and a new 1,024-byte text entry, looks up the receipt, selects the summary, reads the latest commit and reads all current documents. The workload ends with 272 commits, 544 document versions, 285,218 logical stored bytes and 281,424 live bytes. Each timed call includes opening and closing its connection. The script reports nearest-rank percentiles in microseconds and operation counts divided by the measured time for each operation.

One run on a shared Debian 13 x86-64 machine used a four-core CPU quota, overlay filesystem, V 0.5.3 at `396bde5`, GCC 14.2 and SQLite 3.46.1. Durations below are in milliseconds.

| Operation | p50 | p95 | p99 | Maximum | Operations/s |
| --- | ---: | ---: | ---: | ---: | ---: |
| Commit two documents | 2.934 | 6.575 | 12.117 | 19.048 | 285 |
| Lookup receipt | 0.248 | 0.611 | 1.434 | 5.012 | 3,014 |
| Select summary | 0.239 | 0.696 | 1.836 | 6.180 | 2,961 |
| Watch one commit | 0.219 | 0.788 | 1.658 | 1.813 | 3,173 |
| Read all documents | 4.116 | 8.731 | 11.288 | 20.924 | 228 |

The full read took 17.24 times the median duration of selecting one summary in this growing transcript. Vroom's append path uses the selective read. This comparison covers the two V APIs on that workload. Filesystem durability, contention, hardware and document sizes affect results. Measuring performance relative to Pi requires running the same workload against its own store.
