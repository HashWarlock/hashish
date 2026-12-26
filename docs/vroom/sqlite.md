# Open a Pi Durable SQLite session

Use `sqlite-store` to read a small local Pi Durable database, append a batch and reopen it with Pi. Use a trusted private directory and a SQLite backup of the original before migrating. The product map, signed-in rooms and catalog keep their existing databases. This command has no network listener or product role checks. Access is controlled by the host filesystem. Keep credentials in the system keystore.

## Try it

Run `.tools/v/v -cc gcc run examples/vroom/sqlite` from the Hashish checkout. The [V example](../../examples/vroom/sqlite/main.v) creates a temporary product database, changes the status of a review task and checks a second reader.

```text
Committed change 1
Committed change 2
Stale retry rejected
Reader before refresh sees pending
Reader after refresh sees running
Next ID after reopening is 3
```

For a persistent session, use `hashish.open_vroom_sqlite(root, name, mode, prefix)!` and `defer { store.close() }`. Copies share the same session. Closing any copy closes them all. A separate open gets its own snapshot.

To try the CLI on Linux or macOS with a new directory, run the following from the checkout.

```sh
dir=$(mktemp -d)
bin/hashish vroom sqlite-store create products.sqlite billing_ --root "$dir" <<'EOF'
{"op":"commit","expectedSequence":0,"batches":[[{"type":"conversation","value":{"id":1}}]]}
{"op":"status"}
EOF
bin/hashish vroom sqlite-store read products.sqlite billing_ --root "$dir" <<'EOF'
{"op":"conversation","id":1}
EOF
```

The first request receives `[[0,1]]` in its receipts. The new reader returns `{"result":{"id":1}}`. On Windows, use `bin\hashish.exe` and a private folder in your user profile. Send one UTF-8 JSON object per line, ending each with a newline. Keep stdout private.

## Choose a session

| Mode | Behavior |
| --- | --- |
| `create` | Exclusively creates a new file, initializes schema 3 and opens a writer. Existing files and sidecars block creation. |
| `read` | Requires an existing schema 3 file. Opens a read-only SQLite connection without running migrations. |
| `write` | Opens an existing file. Validates the pinned table and index definitions, applies pending migrations and checks the resulting records in one transaction. |

Use a local disk with working SQLite locks and a current SQLite build supporting STRICT tables, JSON functions and `trusted_schema=OFF` with JSON checks. The root must exist and be private to the current account. On Unix use mode 0700. The filename must be a single portable component ending in `.sqlite`. The command rejects links and checks SQLite sidecar paths. The host selects the mode and table prefix at startup. Omit the prefix for Pi defaults, or pass an empty string in V. Otherwise use up to 64 ASCII letters, digits and underscores, starting with a letter or underscore. SQLite reserves `sqlite_`. Prefixes separate tables within a file. Anyone who can read the file can read every prefix.

The version table at 0 is a bootstrap state. Version 1 introduced the record tables. Version 2 adds sleeping tasks. Version 3 converts indexed strings to plain text. A malformed record, a conflicting index, an unsafe legacy string or a newer version aborts the open. No upgrade is committed until the complete resulting snapshot passes validation. Stop other tools that can change the schema or replace the file while it is open.

## Read and commit

- `status` reports the snapshot's `lastSequence`, `schemaVersion` and `readOnly`. The [13 record and scan requests](jsonl-queries.md#query-a-snapshot) operate on this snapshot. Use `refresh` between scans to see later commits. A reader keeps its prior snapshot if validation fails.
- `mintId` allocates a writer-local ID. A successful commit persists the next ID. A reservation by itself is local to the handle. Coordinate independent writers with `expectedSequence` and retry against a refreshed snapshot.
- `commit` accepts `expectedSequence` and up to 64 batches. The writer checks the database sequence again under a SQLite write lock. A stale request fails without writing. An invalid batch ends the accepted prefix. Inspect both `kind` and `stored`. A database error rolls back the whole transaction. A lost reply needs a fresh read before retrying.
- A receipt is a pair of zero-based batch index and committed sequence. In V call `store.commit(text, receive)!` with the same request minus `op`. Callbacks run after durable commit and after the session lock is released.
- `close` releases the connection. Sessions reject new requests after closing.

Sessions rebuild an in-memory projection when opening, refreshing and validating a commit. The adapter admits up to 65,536 records and retained revisions in total, 16 MiB of projected cell data plus the identity table, 4 MiB per JSON record and 64 KiB per request. JSON depth, aggregate values, copy and edit budgets also apply. Larger databases need a different read strategy. The Vroom app does not automatically import files or grant collaborators access.

## Check compatibility

With Node 24, a local Git checkout containing the [pinned Pi revision](upstream.json) and a built CLI, run the following on a Unix host.

```sh
HASHISH_SQLITE_CLI="$PWD/bin/hashish" node --disable-warning=ExperimentalWarning scripts/vroom-sqlite-conformance.mjs /path/to/pi --check
node --test --test-isolation=none test/integration/sqlite-store.mjs
bash scripts/verify.sh --sequences
```

The first command runs Pi against temporary databases. It checks both the default tables and a prefixed database with a neighbor. Pi writes three batches, V appends one, Pi reads the history and writes another, and V checks sequence 5. CI recreates the pinned migration statements and expected rows in an isolated comparison job. Its native jobs test those fixtures with V. See [quality](quality.md#pi-sqlite) and the [verification boundary](../platforms.md) for coverage and limits. The solver checks the decisions in V. SQLite, filesystem behavior and physical power loss remain outside the proof.
