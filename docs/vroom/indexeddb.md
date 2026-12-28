# Store a Vroom session in the browser

Use this adapter for a browser-owned Durable session. It uses the version 1 schema from [Pi](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/indexeddb.ts). The map and signed-in Vrooms continue to use their existing storage. Opening the adapter leaves them untouched.

## Try a release decision

From the repository root, run the [V example](../../examples/vroom/indexeddb/main.v).

```sh
.tools/v/v -cc gcc run examples/vroom/indexeddb
```

1. Open [the local journal](http://127.0.0.1:7826/) in a Chromium profile with IndexedDB enabled.
2. Enter a sample decision such as “Enable the release for reviewers” and select **Save decision**. The first note is committed at sequence 2 after the root conversation.
3. Select **Reload**, or close the tab and reopen the same URL. The journal shows the latest 20 decisions.
4. **Clear demo data** asks for confirmation before deleting the example database and creating a fresh journal. Stop the server with Ctrl+C.

The V host serves four embedded files on loopback. The journal sends no notes to the host. Its database is named `hashish.example.release-journal.v1`. Other code on the same origin can read that database. Use synthetic data, a dedicated origin and an isolated browser profile. Keep credentials in the system keystore. Database names alone do not enforce roles or separate users. Clearing site data, private browsing, storage pressure or profile loss can remove the journal.

## Use the adapter

Serve [indexeddb.js](../../hashish/internal/canvas/indexeddb.js) from a trusted origin with `script-src 'self' 'wasm-unsafe-eval'`. Loading the script installs `VroomIndexedDb`. The application chooses when to open a database. Start with a fresh name. Keep unrelated databases and live data separate.

```js
const db = await VroomIndexedDb.open('sample-release-v1');
try {
  if (!await db.conversation(1)) {
    await db.commit([[{type:'conversation', value:{id:1}}]], () => {});
    if (!await db.conversation(1)) throw Error('Missing root conversation');
  }
  const id = await db.mintId();
  const value = {id, conversationId:1, kind:'note', data:{text:'Review complete'}};
  const result = await db.commit([[{type:'entry', value}]], (index, seq) => console.log(index, seq));
  if (result.kind === 'refused') throw result.refused;
  console.log((await db.scanEntries({conversationId:1}, 10)).items);
} finally {
  await db.close();
}
```

The adapter exposes conversation, entry, task, submission and document reads, including request lookup, head markers, filtered pages and historical document points. See [the API](../../cmd/vroom_indexeddb/loader.js) and [an exchange with Pi](../../test/integration/indexeddb-reference.mjs). Use JSON records, decoded Chord operations and a synchronous receipt callback that does not throw. A callback runs after the transaction has completed. A callback error cannot undo a commit.

Each call detaches its inputs before yielding. The browser serializes overlapping transactions. A logical refusal stops at the failing batch and commits preceding batches. A storage failure aborts the whole transaction, including its counters, and emits no receipts. Check `stored` before retrying a rejected suffix. Reopen and read committed state after an interruption. A missing callback alone cannot tell you whether a commit completed.

Fork reads honor the limit on every parent edge. Rewindable documents replay a base and its delta stream. Current-only documents drop superseded content. Reserved path segments and malformed operation shapes are refused before publication. Paths that depend on actual array lengths or object fields are checked when replayed. The adapter checks the stores, index keys and counters on open. It cannot repair a corrupt database. Await `close()` to drain pending transactions. Use `VroomIndexedDb.delete(name)` only when the caller owns the database and intends to remove it.

## Verification

Use Node 24, Chromium and a trusted local Pi checkout at the pinned revision. Run the reference comparison in an isolated environment with no credentials. It executes selected pinned Pi sources using Chromium's real IndexedDB implementation. Without `HASHISH_INDEXEDDB_BROWSER=1` the generator checks the schema only.

```sh
npm ci --prefix test/integration --ignore-scripts --no-audit --no-fund
export CHROMIUM_PATH="$(command -v google-chrome)"
HASHISH_INDEXEDDB_BROWSER=1 node --disable-warning=ExperimentalWarning scripts/vroom-indexeddb-conformance.mjs "$PI_REPO" --check
node --test test/integration/pane-indexeddb.test.mjs
HASHISH_INDEXEDDB_BENCH=1 node --test test/integration/indexeddb.mjs
.tools/v/v -cc gcc run scripts/build-vroom-canvas.v --check
bash scripts/verify.sh
```

The [V functions](../../cmd/vroom_indexeddb/indexeddb.v) control record ownership, document policy, filtering, ancestry and publication. They share native counter, history and cursor contracts. [Sequence models](../../test/verification/indexeddb_steps.v) cover combined decisions. The [build](../../scripts/build-vroom-canvas.v) omits specifications for the Wasm compiler and uses the same function bodies. Edit the sources in `cmd/vroom_indexeddb`, then regenerate with `--write`. The [schema](../../cmd/vroom_indexeddb/schema.json) comes from the pinned comparison's `--write` mode.

The V proofs apply to decision functions and their stated inputs. Chromium tests cover JavaScript bindings, transactions, cursor events, replay and integration. The journal test relaunches Chromium with the same temporary profile and appends another decision. The [host tests](../../examples/vroom/indexeddb/main_test.v) check the static resource list and request restrictions. See [measurements and remaining limits](quality.md#browser-storage).
