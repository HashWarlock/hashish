# Keep a release decision and its findings together

The [native V example](../../examples/vroom/documents/main.v) records a finding for Billing and puts the release on hold. It drafts a clean check and a Ship decision, cancels the review and starts a new attempt. Only the second review saves the update. The example uses a temporary private directory and removes it on exit.

```sh
.tools/v/v -cc gcc run examples/vroom/documents
```

```text
Saved  |  1 open  |  Hold
During edit  |  1 open  |  Hold
After cancellation  |  1 open  |  Hold
Reopened  |  0 open  |  Ship
```

## Use the library

For applications exchanging SQLite files with Pi Chord, use the [schema 4 document adapter](persistence.md). It keeps the original record IDs, revisions and outbox.

1. The host authenticates the user, checks product and tool access, then selects a private directory and an object ID. Call `hashish.open_vroom_documents(root, object_id, declarations)`. Use one live object per owner. Close it when finished. The API grants local read and write access, so keep the host and all three inputs under application control.
2. Call `docs.attempt()` for each independently cancellable review. Call `attempt.open(name, key)` for every document it will need before beginning a transaction. Use an empty key for a singleton. Each open takes one pin. Copies of a handle share its pin. Calling `release()` twice releases it once.
3. Use `handle.get()` to read one committed value or `docs.snapshot([a, b])` to read related values together. The result is detached JSON. A missing keyed document reads as null. A singleton without a stored value reads its declared initial value.
4. Call `tx := attempt.begin()!` and `defer { tx.discard() }`. The transaction holds the object's FIFO turn. Avoid initiating another transaction or cold load on the same thread while holding that turn. `tx.draft(handle)` reads the pending value or the initial object. `tx.put(handle, json_text)` stages a replacement. `tx.retire(handle)` stages removal. A failed write validation discards the group.
5. `tx.commit()` returns the object's persistent revision. An unchanged group or a memory-only commit leaves that number unchanged. `attempt.seal()` cancels only that attempt. `docs.seal()` stops new work for the entire object. Existing pins remain readable until release or `docs.close()`.
6. Use `docs.metrics()` for the revision, resident and pin counts, commits, changed documents, discards and cumulative commit time in nanoseconds. No document names, keys, or values enter these counters.

## Define documents

Supply a JSON array with one declaration per name. Declare persistence explicitly. By default a document is an in-memory singleton. The first persistent change stores a manifest of all persisted declarations with that change. Reopening checks each version, key mode and schema, including persisted declarations whose values have been retired. A version mismatch requires an explicit migration outside this API.

```json
[{
  "name": "checks",
  "version": 1,
  "keyed": true,
  "persist": true,
  "initial": {"open": 0},
  "schema": {
    "type": "object",
    "properties": {"open": {"type": "integer", "minimum": 0}},
    "required": ["open"],
    "additionalProperties": false
  }
}]
```

The supported JSON Schema subset includes typed objects, homogeneous arrays, strings, integers, numbers, booleans and null. Object properties may be required, additional properties may be refused or typed, and counts may be bounded. String enums, integer bounds and string length limits are supported. Unsupported keywords fail at declaration. Annotations on schema nodes have no effect on identity. The local manifest binds a canonical SHA-256 digest alongside the Pi fingerprint. The pinned comparison checks both example fingerprints and a title-only change.

## Recovery and limits

- The [document host](../../hashish/internal/durable/document_host.v) serializes cold loads, sweeps and transactions. A sealed caller queued for a turn fails before loading or starting a transaction. A cold load that finishes after cancellation cannot install its result. Unpinned persisted keys expire after ten minutes. The timer runs only while idle keys need tracking.
- The [transaction](../../hashish/internal/durable/document_transaction.v) submits all persistent writes through one guarded [Chord commit](../chord.md). The final guard runs under the SQLite writer lock. Cancellation before that point releases the caller and the object turn immediately. The old writer cannot pass the guard or release a successor. A seal after admission allows the write to finish. Close waits for outstanding storage work. A failed commit publishes no drafts to the object.
- A second process can read a stable older revision. A competing commit at that revision fails. Reopen to get the new revision. In-memory values last for the lifetime of one object. Mixed updates become visible together in that object after persistent storage succeeds.
- Each object accepts up to 256 definitions. Chord permits up to 256 stored changes and 1 MiB per revision including metadata. The manifest takes one slot on the first persistent commit. A declaration or replacement is also bounded to 1 MiB, 64 levels and 65,536 values. This API uses Hashish's local SQLite format in the `vroom:documents:v1` scope.
- The [proofs](../../hashish/internal/contracts/document_fences.v) cover decision functions. [Native tests](../../hashish/internal/durable/document_host_test.v) cover locking, storage, validation, rollback, memory and restart. [Comparison and timing instructions](quality.md#document-transactions) describe the measurements. Address-keyed definitions, migration callbacks, reactive subscriptions and Pi's full schema vocabulary remain open. This local API adds no browser, RPC or agent access.
