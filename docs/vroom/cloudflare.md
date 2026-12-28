# Vroom storage in a Durable Object

Use this adapter inside an authorized, SQLite-backed Cloudflare Durable Object. It stores Pi schema 3 conversations, entries, tasks, submissions, document revisions, ID claims and counters. Pi and Vroom can each reopen databases written by the other.

The V build generates an ES module and a separate WebAssembly module. The [Worker decisions](../../cmd/vroom_cloudflare/worker_storage.v), [migration steps](../../hashish/internal/contracts/pi_sqlite.v) and [shared storage decisions](../../cmd/vroom_indexeddb/indexeddb.v) run as compiled V. The [host binding](../../cmd/vroom_cloudflare/loader.mjs) connects the shared operations to Workers SQL, cursors, transactions and promises. This is an opt-in storage library. Building or importing it leaves the local product database in place.

## Build and open a store

From the repository root, run the following with the project V compiler.

```sh
.tools/v/v run scripts/build-vroom-canvas.v --cloudflare /tmp/vroom-worker
```

Keep `storage.mjs` beside `storage.wasm`. Configure your Worker bundler to import the latter as a compiled Wasm module. Within your object, select a stable prefix from trusted configuration after authenticating the caller and checking product and room access. A prefix is a table namespace. It provides no authorization.

```js
import {openDurableObjectSqliteStorage} from './storage.mjs';

async function readRoot(storage) {
  const db=await openDurableObjectSqliteStorage(storage,{prefix:'release_'});
  try {
    return await db.conversation(1);
  } finally {
    await db.close();
  }
}
```

Pass `this.ctx.storage` to `readRoot`. Omit `prefix` to use the default namespace. Explicit prefixes must match `[A-Za-z_][A-Za-z0-9_]*` and cannot start with `sqlite_` in any case. SQLite identifiers are case-insensitive. Keep each tenant in a separate object and enforce access on every request. Keep the raw `DurableObjectSqliteDatabase` executor private to trusted code. Never pass client SQL into it.

## Commit and recovery

- `commit(batches, receive)` validates each batch before writing it. A logical refusal preserves the accepted prefix. A failed statement or rejected transaction rolls back all batches in that call. The callback gets one index and sequence per stored batch only after the host confirms the transaction.
- The adapter serializes calls sharing the same storage binding. A scoped SQL handle expires when its callback settles. Closing a store drains admitted operations. Avoid calling the outer database from inside its own transaction. Use the scoped handle there.
- Vroom persists each minted ID before returning it, including IDs that have yet to be committed. Pi keeps pending reservations in memory until commit. This difference can leave gaps. Close the current engine before changing engines, and use a single writer when mixing implementations.
- Opening a store applies pending [Pi migrations](../../hashish/internal/durable/pi_sqlite.sql) atomically. Unknown versions, a missing version row, invalid counters and an index that cannot preserve a legacy string stop the open. Keep a recovery copy before migrating real data. Inspect the original value before correcting it.
- Direct calls to the host SQL binding bypass the shared queue. The runtime owns disk persistence. This module defines no public route, copies no workspace and needs no Cloudflare credentials for local tests.

## Verification

Use Node 24, a trusted checkout containing [Pi 2411087](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708), and the `workerd 2026-12-08` binary. On Linux x86-64 the [CI job](../../.github/workflows/native.yml) verifies the npm archive against the [pinned SHA-512](../../cmd/vroom_cloudflare/pi.json) before extraction.

```sh
export HASHISH_WORKER_DIR=/tmp/vroom-worker
export HASHISH_WORKERD=/absolute/path/to/workerd
node --disable-warning=ExperimentalWarning scripts/vroom-cloudflare-conformance.mjs "$PI_REPO" --check
bash scripts/verify.sh --recovery
bash scripts/verify.sh --sequences
```

With both Worker variables unset the comparison checks the pinned manifest only. With both set the [runner](../../scripts/vroom-cloudflare-conformance.mjs) builds the original test modules from Git blobs, supplies the assertion and object bindings, and launches two local processes against disposable disk storage. The [tests](../../test/integration/cloudflare.test.mjs) include both starting engines, rollback after a late write and before commit, migration failure and repair, and reads across a process restart. See the [measurements](quality.md#durable-object-storage).

Proofs cover V decisions and their [compositions](../../test/verification/cloudflare_steps.v). Runtime tests cover the JavaScript binding, generated SQL, WebAssembly boundary and local Workers behavior. Production replication, hardware loss, network latency and account quotas remain unmeasured.
