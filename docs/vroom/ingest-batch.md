# Validate Chord telemetry batches in V

The [V validator](../../hashish/internal/telemetry/ingest_batch.v) checks decoded `json2.Any` values against the [Chord batch declarations](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/telemetry-ingest/batch.ts#L16-L114) at Pi `24110871`. See the [upstream license](PI-LICENSE).

| Function | Required object | Limits |
|---|---|---|
| `validate_page_batch(raw)!` | `{"spans":[]}` | Up to 100 spans. Pages cannot supply metrics. |
| `validate_worker_batch(raw)!` | `{"spans":[],"metrics":[]}` | Up to 1,000 spans and 1,000 metric rows independently. |
| `validate_ingest_receipt(raw)!` | `{"written":0,"dropped":0}` | Two signed integers. Pi specifies no minimum. |

Each function accepts a valid value without changing it or returns a fixed error without echoing input. All objects reject undeclared fields. Optional fields may be absent. Explicit nulls are invalid.

## Trust boundary

A successful check establishes shape only. Callers choose the validator from the authorized source, bound the input before decoding, reject duplicate keys and separately check ownership, rate limits and any arithmetic bounds. In particular, the page schema accepts printable IDs without checking a browser incarnation. Span times can be out of order and metric totals can be inconsistent. Policy and recorder checks remain separate.

Valid attributes and error messages can include private content. Build local aggregate exports from approved counters and labels. Keep credentials, raw prompts, responses, provider diagnostics and identity claims out of those exports. The validator has no networking, storage, publication or permission side effects. For the narrower Durable vocabulary, see [typed telemetry](durable-telemetry.md).

## Field limits

Text lengths count Unicode code points. IDs contain printable ASCII from `!` through `~` with no spaces. Names, attribute keys, error fields and units exclude C0 controls, DEL and C1 controls.

| Span field | Page | Worker |
|---|---|---|
| `id`, `traceId`, optional `parentId` and link IDs | 1–128 | 1–256 |
| Span and event names | 1–128 | 1–1,024 |
| Attributes per span, event or link | 32 | 256 |
| Attribute value | Boolean, finite number or control-free string up to 256 | Boolean, finite number, string up to 65,536 or an array of strings and finite numbers |
| Events per span | 16 | 1,024 |
| Links per span | 8 | 256 |

Each span requires `id`, `traceId`, `name`, `startedMs`, `endedMs`, `attributes`, `events`, `links` and `status`. Events require `name`, `timeMs` and `attributes`. Links require `traceId` and `spanId` and may include `attributes`. Times are finite nonnegative numbers. The status object contains `status` set to `ok` or `error`. Only an error status may carry an `error` object with a name up to 64 characters and a message up to 500.

Worker metric rows require nonnegative integer `intervalMs` and `count`, a name of 1–256 characters, a `kind` of `counter`, `upDownCounter` or `histogram`, an attributes object and finite `sum`, `min` and `max`. An optional `unit` may contain up to 64 characters. Metric attributes permit up to 64 booleans, finite numbers or strings up to 4,096 characters. Every attribute key has 1–64 characters.

Worker attribute strings may contain controls. Individual strings within a worker span attribute array have no Pi length limit. Integer checks follow the [pinned number checks](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/schema/src/checks.ts#L10-L11). A large integer can pass shape validation even if conversion to a JavaScript number or an accumulator would lose precision.

## V processing limits

The validator accepts well-formed UTF-8 and rejects native non-JSON values. It checks these additional resource limits on the decoded batch, counting a shared object each time it appears.

- Up to 4 MiB of UTF-8 bytes across object keys and string values, excluding JSON punctuation and escape expansion.
- Up to 250,000 values, including containers and the root object. Keys count toward bytes only.
- Up to 65,536 items in a worker attribute array.

The deepest allowed leaf is seven steps below the root, at an item in an event or link attribute array. No valid object has more than 256 keys. These structural checks bound traversal even on malformed input.

## Evidence

The [generator](../../scripts/vroom-ingest-batch-conformance.mjs) loads the pinned TypeScript schema declarations and compiles them using the original Chord builders and Pi validator. It omits remote object registration. The [V tests](../../hashish/internal/telemetry/ingest_batch_test.v) independently expand synthetic lengths and special numeric cases from the [fixture](../../hashish/internal/telemetry/testdata/pi-ingest-batch.json).

| Input | Cases | Pi accepted | V accepted |
|---|---:|---:|---:|
| Page | 1,008 | 427 | 427 |
| Worker | 1,244 | 541 | 538 |
| Receipt | 51 | 11 | 11 |
| Total | 2,303 | 979 | 976 |

The decisions agree on 2,300 cases. The other three are explicit V rejections for the resource limits above. Tests include missing and extra fields, swapped names, invalid types, control characters, supplementary Unicode, nonfinite numbers, nested status objects and simultaneous maximum row counts. V also checks malformed UTF-8, native time values and the exact cumulative limits.

From the Hashish repository root, use Node 24 with a trusted Pi checkout containing the pinned commit, then V with GCC.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-ingest-batch-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/internal/telemetry/ingest_batch_test.v
HASHISH_INGEST_BATCH_BENCH=1 .tools/v/v -cc gcc hashish/internal/telemetry/ingest_batch_test.v
```

On Linux x86-64 with V 0.5.3 (`396bde5`) and GCC 14.2.0, the following measurements cover validation of prebuilt worker batches. Each workload reuses synthetic rows, with one event and one link per span. The timer excludes decoding, construction and I/O. The optional command prints 100 samples in nanoseconds after 10 warmups per workload. These figures describe one run and depend on host load.

| Worker batch | p50 | p95 | p99 |
|---|---:|---:|---:|
| 1,000 metrics | 1.776 ms | 2.928 ms | 6.303 ms |
| 1,000 metrics and 1,000 spans | 4.308 ms | 6.105 ms | 8.688 ms |
