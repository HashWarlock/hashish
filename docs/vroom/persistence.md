# Exchange Pi Chord documents

Use this V library to exchange ordinary Chord documents in a dedicated schema 4 SQLite file with another trusted application. Use [Vroom documents](documents.md) for the existing local board, pinned handles and cancellable reviews. The two APIs have separate file formats and never convert one another's data automatically.

## Run the example

```sh
.tools/v/v -cc gcc run examples/vroom/persistence
```

```text
Billing API  |  revision 1  |  1 open
Reopened  |  revision 2  |  0 open
```

The [example](../../examples/vroom/persistence/main.v) opens a private temporary file, records a finding, reopens it to resolve the finding, then reads the result through a separate read-only connection. It deletes its own directory on exit.

## Choose the file and owner

Authorize the user, product and requested operation before opening a store. The trusted application supplies `root`, the SQLite file name, access mode, object type, declarations and checkpoint interval. Keep the root private, mode 0700 on Unix and a restricted ACL on Windows. Use a separate file per security boundary. A sequence number applies to the whole file.

```v
store := hashish.open_vroom_pi_documents(root, 'release.sqlite', 'write', 'billing',
    declarations, 2)!
defer { store.close() }
```

- `create` exclusively creates a new store with an enabled outbox. `write` opens an existing file, preserving its outbox setting. `read` opens an existing file read-only.
- Declare one or more persistent [document contracts](documents.md#define-documents). The owner and namespace are fixed for the handle. Each operation addresses a declared name and key in the `chord` namespace. A singleton uses the empty key. Handle copies share a mutex, a connection and the same close operation.
- Close a Pi store before passing the file to V, and vice versa. Each Pi host tracks allocation and sequence state in memory. Exchange only a complete, consistent SQLite snapshot. Copying just the main file of a running WAL database can omit committed changes.
- Windows file names, links, hard links, sidecars and Unix root permissions use the same checks as [Durable SQLite](sqlite.md). Protect the root against replacement by other processes. Keep credentials in the system keystore. The outbox may retain document content after retirement.

## Read and commit

Call `sequence()` **before** reading a group you intend to change. `get(name, key)` returns JSON null for an absent document. A present document returns its value and stored metadata. `keys(name, after, limit)` returns up to 256 keys in Unicode code point order. Start with `none` and pass the last returned key for the next page. Each operation uses its own SQLite snapshot. For consistent multi-call reads, recheck the sequence at the end and repeat if it changed.

Pass the expected sequence and a JSON array to `commit(expected, changes)`. Each entry must include the name, key, record ID and revision. The following entry creates a new record.

```json
[{"name":"release.check","key":"api","id":0,"revision":0,"value":{"open":1}}]
```

For updates use the current `stored.id` and `stored.revision`. Use `"retire":true` alone to remove the record or include a new value to replace it. A replacement receives a new ID and revision 1. A request that only retires absent records leaves the sequence unchanged. After a conflict, reread and reconsider the change. A stale value submitted with a newer sequence can overwrite another user's work.

Each commit accepts 1 to 128 distinct addresses in at most 1 MiB of JSON. Under the writer lock, V checks the store sequence, each ID and revision, and the shape of each value. It retires old records, allocates new IDs in input order and updates live records. The documents, ID watermark, sequence and optional replication log commit atomically. Any error before publication rolls back the group. The file is checked against the [pinned DDL](../../hashish/internal/durable/pi_documents.sql) inside each transaction.

## Checkpoints and limits

A creation stores a full base. Set the interval from 0 through 64. At 2, two deltas follow the base, then a new base replaces that history. Zero uses a base for every change. The writer may checkpoint early to keep future reads within their bounds. A read accepts a base and up to 64 literal Chord delta batches in 4 MiB of stored rows. The whole write batch shares a 16 MiB historical input limit and a bounded replay cost. Unknown operation formats, missing bases, incompatible fingerprints, version changes and host-keyed records fail closed.

The adapter handles schema 4 UTF-8 databases, ordinary documents with history `none`, string keys and singletons. It uses the existing V validation subset. Version migration, address-keyed records, rewindable history, arbitrary application tables and live Cloudflare deployment remain outside this API. It adds no public network or agent endpoint.

## Verify the exchange

Use Node 24, the pinned V compiler and a trusted Pi checkout containing revision `24110871cb139a4a4cfb77fcec32cc6ceb147708`. From the Hashish repository root on Linux or macOS, run the following commands.

```sh
lab=$(mktemp -d)
.tools/v/v -cc gcc -o "$lab/exchange" test/integration/pi_documents
node --disable-warning=ExperimentalWarning scripts/vroom-persistence-conformance.mjs "$PI_REPO" --check "$lab/exchange"
.tools/v/v -cc gcc hashish/internal/durable/pi_documents_test.v
```

The [comparison](../../scripts/vroom-persistence-conformance.mjs) loads pinned Node and Durable Object adapters. It supplies the latter with a local SQLite implementation of its SQL cursor and transaction interface. Both hosts must agree on the schema, record IDs, values, revisions, key order, checkpoints, retirements and outbox writes. The final argument enables the [V exchange driver](../../test/integration/pi_documents/main.v). Each adapter starts one file and resumes a V-created file. Pi and V alternate commits, then independently read each state. This covers the file and adapter contracts. Cloudflare hosting, service bindings and network behavior require separate testing.

See the [decision functions](../../hashish/internal/contracts/document_store.v), [sequence models](../../test/verification/persistence_steps.v), [native tests](../../hashish/internal/durable/pi_documents_test.v) and [benchmark](quality.md#pi-document-storage).
