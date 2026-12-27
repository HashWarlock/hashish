# Local spans and trace carriers

The map relay uses this carrier for [private revision calls across processes](telemetry-link.md#trace-a-revision-request).

The [V span adapter](../../hashish/internal/telemetry/ingest_span.v) records local work in the [bounded recorder](ingest-recorder.md). A host supplies clock samples and controls the lifetime of each span. The adapter has no callbacks into user code, file access or network transport.

## Start and finish a span

```v
mut recorder := telemetry.ingest_recorder(100)!
mut clock := telemetry.ingest_clock(1000000)!
mut parent := recorder.start_span('worker:local', 'plan', clock.now(1000010, 10)!, 10)!
mut child := parent.child('review', clock.now(1000011, 11)!, 11)!
child.add_event(11.5, 'ready', {})!
child.finish(12, none)!
parent.finish(13, none)!
batch := recorder.take(1000013, true)!
recorder.release()
```

- Supply a unique scope for each recorder. The first active span fixes its scope. The recorder allocates IDs of the form `scope:1`, `scope:2` and so on. Parent and child share a trace ID. Only settled spans reach the queue, in completion order. The example queues the child before the parent.
- Use one `IngestClock` with a shared monotonic time origin. `now` combines wall time in Unix milliseconds and monotonic time in milliseconds. A discrepancy greater than 10 ms reanchors future starts to the wall clock. Event offsets and end times use elapsed monotonic time. Stored values round to a microsecond.
- `set_attributes` merges copied values. `add_link` snapshots a known context and its link attributes. `add_event` records a relative time. Once a span settles, these operations and further calls to `finish` are inert. Starting a child through a settled parent or a stopped recorder yields an inert handle. An already-open child can outlive its parent.
- The owner calls `finish` on each success and failure path. Pass `none` on success, an empty map for a failure without details, or approved, redacted `name` and `message` strings. An explicit `set_status` wins over a failure passed to `finish`. Application exceptions, prompts, tokens and private diagnostics should never enter telemetry. The return value reports whether this call queued a span.
- V uses explicit settlement in place of JavaScript promise handling. Local output goes through the worker batch validator. Local attributes and events follow the same payload bounds, with a cumulative field budget during construction. The V API rejects invalid clocks, out-of-range identifiers and invalid attributes. The caller serializes access and bounds the number and lifetime of open handles.

## Propagate a trace

`span.context.inject()` returns the carrier fields `pi-sqlite-span` and `pi-sqlite-trace`. Pass the result to `telemetry.ingest_extract` and use the resulting context as a parent or link, including in another recorder. Extraction reads only these two string fields. Missing or non-string identities yield a root context. Injecting a root or inert context returns JSON null. A settled span still has an identity.

A carrier conveys correlation only. Authenticate the peer independently, check access, and apply the [page or worker admission rules](ingest-recorder.md#admission-and-attribution) before accepting a batch. Only pass trusted identities to local instrumentation. A host can drop an untrusted carrier and start a fresh trace.

## Pinned comparison

The [comparison generator](../../scripts/vroom-ingest-span-conformance.mjs) reads Git objects at the [pinned revision](upstream.json) and verifies the Chord tree. It runs the original [TelemetryRecorder](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/telemetry-ingest/recorder.ts), [anchored clock](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/telemetry/src/memory.ts) and [inert adapter](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/telemetry/src/noop.ts) with synthetic time readings and controlled promise completions. See the [license](PI-LICENSE).

The [V tests](../../hashish/internal/telemetry/ingest_span_test.v) replay [48 steps](../../hashish/internal/telemetry/testdata/pi-ingest-span.json), including ten starts and six drains across two recorders. Each step checks carrier or batch output and both recorders' queue lengths, drop counts and stop states. Coverage includes overlapping spans, links across recorders, malformed carriers, retained identity, copied arrays, relative events, explicit and implicit errors, stopped spans, in-flight capacity and clock changes at and beyond the 10 ms tolerance. The comparison covers observable decisions under explicit inputs. It does not implement a JavaScript callback runtime.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-ingest-span-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc hashish/internal/telemetry/ingest_span_test.v
HASHISH_INGEST_SPAN_BENCH=1 .tools/v/v -cc gcc hashish/internal/telemetry/ingest_span_test.v
```

## Measurement

Each sample starts and finishes 50 parent-child pairs, adds an event to each child, takes all 100 settled spans and releases the batch. It excludes recorder setup, clock acquisition, result checks, persistence and transport. Each iteration checks parent IDs, child events and zero dropped spans. On shared Linux x86-64 with an Intel Xeon Platinum 8573C, a four-CPU quota, V 0.5.3 `396bde5` and GCC 14.2.0, 100 samples after ten warmups measured **1.966 ms p50, 4.084 ms p95 and 7.887 ms p99** by nearest rank.

<details>
<summary>Raw nanoseconds in run order</summary>

```text
1148854 1917307 1712371 1489225 2192925 1324420 1966286 1423816 1811235 2340637
1689555 3759048 2323453 1869498 1938023 1309437 2160254 1522732 1815799 1905263
1330378 2181714 1180081 1411827 2614313 1367792 2805289 2579697 2436408 2151629
1780958 2049625 2143558 2209105 7887420 4051847 6361951 2996800 1284366 2360709
1257922 2581895 1215116 1027234 1998754 1100413 1803132 1333276 1388334 3804287
992788 1742215 1590396 1541338 1832224 1168931 3025326 2002671 1882687 2172190
1345673 2263354 1073676 1079667 2014017 1201597 2030778 1296738 1324694 1972422
1442098 3172795 4060182 2942675 10370012 4820692 5488574 2529846 2376015 3785224
2540383 4083695 1544409 1625556 3832847 2482368 2724807 1711489 2430049 3755100
1285989 2663902 1475228 2598669 3091863 1668120 2386138 1816815 1512310 2616986
```

</details>
