# Durable telemetry

## Private turns

The [offline V example](../../examples/vroom/turn-telemetry/main.v) admits one Billing question, closes its writer, reopens the private journal and finishes the generation. A Chord worker sends both batches to a local collector.

```sh
v -cc gcc run examples/vroom/turn-telemetry
```

```text
Billing  |  resumed  |  done
Collector  |  2 spans  |  0 active tasks
```

Set `telemetry: true` on the trusted [turn host](turns.md) for each lease. Grant `authorize('telemetry','read')` only to a principal allowed to inspect that product. Both `session.telemetry_stats()!` and `session.take_telemetry(partial)!` recheck the current grant and the model, tool and hook permissions. Recording defaults to off. It opens no network connection and updates no shared dashboard.

Each take removes up to 16 settled spans and the eligible metric rows. Pass `false` to collect closed ten-second intervals. On shutdown call `close()`, then take with `true` until both arrays are empty. The [worker sender](telemetry-link.md) can accept each batch through `record`. Keep failed deliveries separate from model retries. The host can monitor `queuedSpans`, `queuedMetrics`, `droppedSpans`, `droppedMetrics` and `rejected`. The recorder holds up to 128 spans and 128 metric series across intervals. Overflow drops new data. Loss never reverses a committed turn.

| Signal | What the private host records |
| --- | --- |
| `pi.durable.submit` | One span through admission and commit. Inputs and continuations begin traces. A note is a child of its supplied caller. An identical retry returns its receipt directly. |
| `pi.durable.phase` | One dispatched generation or compaction step, including the decision commit. Only the first dispatch of each restored task carries `resumed: true`. A committed abort and a late interrupted callback have status `ok` and outcome `aborted`. A fault has status `error`. |
| `pi.durable.entry` and `pi.durable.submission` | Committed entry numbers and kinds, plus terminal submission status and an answer number when available. Journal control rows and provisional writes are excluded. |
| `pi.durable.checkpoint` and `pi.durable.replay` | A changed running phase, or one registered tool name per saved result consumed by a resumed `afterTools` callback. Reopening or viewing a session alone emits neither event. |
| `pi.durable.report` and `pi.durable.reports` | Fixed report types and optional task numbers on spans. The type counter also covers storage failures outside a span. |
| `pi.durable.phase.duration` and `pi.durable.tasks.active` | Monotonic elapsed milliseconds for each invocation, plus task starts and retirements per lease. Labels exclude record IDs. |

Pass a previously recorded turn root as the optional link via `submit_linked(request_id, content, mode, caller)`. Use a trusted root ID or an empty string for `caller`. Follow-ups grouped in a new generation share its first admission as parent. Steering links to the active generation and keeps the original parent. The private journal retains the opaque admission span ID so reopened phases can preserve their parent. It carries no permission. Older journals resume without a parent when none was saved.

The [recorder](../../hashish/internal/durable/turn_telemetry.v) validates observations against the schema below. Review tool registrations as public metadata. Conversation text, notes, requests, arguments, results and diagnostics stay out of the batch. Protect the underlying journal, which contains those records. Process loss can discard buffered observations, including a final retirement. An interrupted tool **before** its commit may execute again. The [checks](quality.md#private-turn-telemetry) cover the private V host. Browser collection, Pi's nested sandbox and arbitrary scheduler extensions remain separate work.

## Personal phase telemetry

Open **Metrics** in a Vroom or run `hashish vroom stats`. The [V host](../../hashish/internal/engine/room_phase.v) measures each newly claimed context check and model request from receipt of its lease through settlement. The signed-in principal sees counts and nearest-rank p50, p95 and p99 durations in milliseconds for each combination of task, phase and outcome in the product's private audit history.

| Task | Phase | Example outcomes |
|---|---|---|
| `pi.generation` | `request` | `done`, `sleeping`, `next=request`, `faulted`, `aborted` |
| `vroom.context` | `check` | `done`, `next=check`, `faulted`, `aborted` |

A retry with a wake time and a [deferred model reply](deferred.md) both report `sleeping`. Look for `vroom.poll` and `vroom.cancel_deferred` in the operation counts to distinguish remote job checks and cleanup from initial inference. A worker retry of a [pending cancellation](deferred.md#abort-and-provider-cleanup) also records `vroom.reconcile` through the local acknowledgement. A retry eligible immediately reports `next=` and its phase. A separate worker attempt gets a new measurement. The [decision contract](../../hashish/internal/contracts/phase.v) excludes unknown states. Running workers count cancellation only when they observe their own attempt was aborted. Replaying a settled task, polling before a retry or cancelling queued work adds no elapsed time.

The [phase writer](../../hashish/internal/telemetry/phases.v) validates each histogram sample before writing a fixed audit action. Audit and room commits use separate databases. A crash between them can leave a committed result without a measurement. A missing sample does not justify rerunning a model. Counts cover recorded attempts only. They exclude queue wait and have no historical backfill.

### Provider streams

Open **Metrics** to compare your attempts by approved provider and outcome. The table shows median durations in milliseconds. A dash indicates no sample. A zero is a measured duration under one millisecond. In `hashish vroom stats`, each row of `streams` includes `attempts`, `withText` and `deltas`. Each available clock has its own `count`, `totalMs`, `p50Ms`, `p95Ms` and `p99Ms`.

| Clock | Starts | Ends |
|---|---|---|
| Provider text (`firstText`) | The streaming worker prepares to dispatch the HTTP request | The adapter validates its first nonempty public text delta |
| Worker text (`firstDelta`) | The host invokes the worker | The host accepts the first text frame |
| Saved preview (`firstPreview`) | The host invokes the worker | A preview passes permission checks and commits to local storage |

The provider measurement includes network time. It approximates time to first visible token. Only the server knows when it generated an individual token. One delta can contain several tokens. Roles, heartbeats, empty strings and private reasoning contribute no text samples. Older workers can omit the [optional timer](../../sdk/extension/README.md#streaming-text). Fast replies can finish before the preview timer fires. A nonstreaming reply records zero deltas.

A completed reply, transport interruption, other failure or observed cancellation records `completed`, `interrupted`, `failed` or `aborted`. A retry gets its own observation. A pending poll, private summary, catalog tool round or rejected launch supplies no terminal sample. The [host](../../hashish/internal/engine/room_phase.v) waits for a matching settlement before recording. Crashes can leave gaps. Each observation in the product’s private audit database contains the principal, provider, outcome, delta count and three durations. It excludes text, model IDs, room IDs and diagnostics. These observations stay separate from exported phase batches.

### Read a closed window

```sh
hashish vroom telemetry
hashish vroom telemetry 1700000000000
```

This reads the same personal data under `vroom.stats`. The equivalent tool input is `{"telemetry":true}` with optional `beforeMs`. The default cutoff is the start of the current 10-second UTC interval. A supplied cutoff must be a positive multiple of 10,000 Unix milliseconds no later than now. The window includes the 90 preceding intervals and excludes the cutoff. Subtract 900,000 from a fixed cutoff to read the preceding window. Overlapping reads include the same samples.

The result is a [Chord worker batch](ingest-batch.md) with empty `spans` and up to 810 metrics, ordered by interval and action. Each `pi.durable.phase.duration` histogram row gives count, sum, min and max for one interval, labeled only by task, phase and outcome. No user, room or request identifiers, prompts, replies, model names or diagnostics enter these rows. Empty intervals produce no rows. The command neither uploads nor consumes data. Control access to any local files you save.

[Native tests](../../hashish/internal/telemetry/phases_test.v) compare the exported rows with the [in-memory recorder](ingest-recorder.md) using UTC boundaries and multiple principals. The [signed-in test](../../test/integration/generation.mjs) exercises the CLI and map with a reviewed worker, retries, cancellation and policy changes.

## Validate a signal

[The V validator](../../hashish/internal/telemetry/durable_schema.v) checks the [pinned Durable schema, version 1](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/telemetry.ts). It checks a single observation in memory. A successful check does not store it or send it to a collector.

Build a `DurableRegistry` from approved host registrations. Pass the typed observation and the registry to `telemetry.validate_durable` before recording anything. A failure always returns `Invalid durable telemetry` and omits the rejected fields and values.

```v
registry := telemetry.DurableRegistry{
    tasks: ['pi.generation']
    phases: ['prepare', 'request']
}
telemetry.validate_durable(telemetry.DurableSignal{
    kind: .histogram
    name: 'pi.durable.phase.duration'
    unit: 'ms'
    value: 8.25
    attrs: {
        'task': json2.Any('pi.generation')
        'phase': 'prepare'
        'outcome': 'next=request'
    }
}, registry)!
```

## Span and event fields

Send start attributes once. Each end update can contain any subset of its end attributes, including an empty set. The validator rejects a start field sent as an end field. Span parents can be any context in Pi. The V `parent` field identifies an event’s owning span and stays empty on every other signal.

| Span | Required at start | Optional at start | End updates |
| --- | --- | --- | --- |
| `pi.durable.submit` | `submission.type`, `conversation.id` | None | `submission.id`, `result` |
| `pi.durable.phase` | `task.id`, `task.name`, `phase`, `kind`, `resumed` | `attempt` | `outcome`, `tool.name`, `tool.call_id` |

| Event | Owning span | Required | Optional |
| --- | --- | --- | --- |
| `pi.durable.entry` | Either | `entry.id`, `entry.kind` | None |
| `pi.durable.submission` | Either | `submission.id`, `status` | `answer.entry_id` |
| `pi.durable.report` | Either | `type` | `reason`, `extension`, `task.id` |
| `pi.durable.checkpoint` | Phase | `phase` | None |
| `pi.durable.replay` | Phase | `tool.name` | None |

The optional end status is `ok` or `error`. An error on a phase may carry `task_faulted`, `task_failed` or `task_orphaned` in `error_code`. Do not attach diagnostics. A submission event’s `status` attribute concerns settlement and is separate from the span’s status.

## Measurements

| Instrument | Measurement | Exact dimensions |
| --- | --- | --- |
| `pi.durable.reports` | Counter increment of 1 | `type` |
| `pi.durable.phase.duration` | Finite, nonnegative histogram sample in `ms` | `task`, `phase`, `outcome` |
| `pi.durable.tasks.active` | Up/down counter delta of 1 or −1 | `task` |

These checks mirror individual [scheduler updates](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/scheduler.ts) and [report increments](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/harness.ts). The validator excludes record IDs from all three metric label sets.

## Trust boundary

- Keep the registry independent of the observation. Use only approved task names, phases, extensions, tools and entry kinds. Only register opaque tool call IDs issued or verified by the host. Never register a submitted string to make validation pass.
- Registered values must be 1–128 ASCII bytes, begin with a letter or digit and contain only letters, digits, dots, hyphens and underscores. A matching format alone is insufficient. Each field must use its own registry list. These are Vroom restrictions on Pi’s open string fields.
- Allowed phase outcomes are `waiting`, `sleeping`, `done`, `faulted`, `aborted` and `next=` followed by a registered phase. Numeric IDs and attempt counts must be integers in the range 1 through 9,007,199,254,740,991. The validator checks their form. The caller remains responsible for record ownership, ID provenance, authorization and isolation of each registry.
- Unknown attributes, unrecognized names, extra dimensions and wrong scalar types fail the check. Keep user messages, tool arguments, tool results, provider data and raw errors in the appropriate authorized stores. Validate the same immutable values that will be recorded. This function does not authenticate callers, enforce a sequence of spans or reconcile metric totals.

## Reproduce the comparison

```sh
node scripts/vroom-durable-telemetry-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc hashish/internal/telemetry/durable_schema_test.v
```

The [comparison script](../../scripts/vroom-durable-telemetry-conformance.mjs) reads the Durable definition and four Pi telemetry modules from the [pinned Git tree](upstream.json). It executes the typed span starter, metric factories and in-memory recorder with synthetic observations. The [fixture](../../hashish/internal/telemetry/testdata/pi-durable-telemetry.json) contains 386 probes across 15 combinations of signal name, kind and event owner. It covers every field subset, every declared enum value and examples with undeclared fields and incorrect types.

The reference recorded 84 valid observations. The other 302 cases are exclusions derived from the schema and its exact-field TypeScript rules. Pi relies on its caller’s types and does no runtime schema validation. [V tests](../../hashish/internal/telemetry/durable_schema_test.v) replay both groups, then check registration, content boundaries, missing samples, numeric limits, status codes and event owners separately. This comparison covers the declared vocabulary and selected recorder behavior. Collector delivery and end-to-end instrumentation require separate verification.
