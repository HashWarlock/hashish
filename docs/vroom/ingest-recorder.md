# Chord telemetry recorder

Use [telemetry links](telemetry-link.md) to connect the bounded queue to a host-authorized Chord sender or collector.

The [V recorder](../../hashish/internal/telemetry/ingest_recorder.v) keeps settled spans and aggregate metrics in memory. One host serializes calls and supplies UTC wall times in milliseconds. Use a separate recorder for every destination and access scope. The queue has no file, socket, credentials or persistence callback.

## Record and drain

```v
mut recorder := telemetry.ingest_recorder(1000)!
recorder.measure(20001, 'histogram', 'stage.duration', 1.25, {}, 'ms')!
assert !recorder.pending(29999, false)
assert recorder.pending(30000, false)
batch := recorder.take(30000, false, limit: 100)!
recorder.release()
```

- Capacity applies independently to spans and metric rows. A taken batch occupies both budgets until released. A zero capacity counts every rejected row. `stats()` reports queued rows, the last in-flight batch, both drop counters and the stopped flag.
- `measure` records counter, up/down counter or histogram samples in 10-second intervals. `ingest` accepts an authorized worker-shaped batch and returns the number of spans queued. Imported aggregates keep their original interval. A row matching a pending interval, name, kind, optional unit and attribute set can still merge at capacity. A rejected aggregate counts as one dropped row, regardless of its sample count.
- `pending` and `take` include open or future intervals only with `partial` set. The optional limit selects the oldest spans. It leaves the number of eligible metric rows unrestricted. Metric rows keep first-insertion order. An owner finishes or abandons the current batch before taking another. Like Pi, a second take replaces the in-flight counts.
- `release()` frees the counts after consumption or abandonment. To put an unsent, valid worker batch at the back, release then ingest it again. Validate the result against the intended channel's row and payload bounds before use. `stop(false)` prevents new recording while allowing a drain. `stop(true)` also clears queued rows.
- The V implementation copies incoming data, validates full batches before ingestion, and uses exact integer counts through 9,007,199,254,740,991. It counts oversized intervals, unsafe counts and sums that would become infinite as dropped measurements. Those arithmetic guards extend the pinned behavior. Internal grouping normalizes numeric attribute values as binary64 and treats both signs of zero alike. Keys are private and need no wire representation.

## Admission and attribution

The [facet decisions](../../hashish/internal/telemetry/ingest_recorder_facet.v) require an already authenticated host. Use the [batch validators](../../hashish/internal/telemetry/ingest_batch.v) and supply server-resolved facts separately from the submitted data. A schema check cannot establish identity or grant access. Keep credentials, prompts and user content out of telemetry.

- `ingest_page` receives one `IngestPageBudgets` per admitted principal, a trusted time, page incarnation, admission decision and principal attributes. It checks span, trace and optional parent IDs against the page prefix, and rejects spans that end before they start. It removes the page's top-level `chord.*` attributes, stamps `chord.host` as `browser`, then applies the trusted attributes. A minute starts at the page's first request. Its first 1,200 eligible spans consume the budget, including any later dropped at capacity. The oldest budget is evicted at 1,000 tracked pages.
- `ingest_worker` requires a trusted worker address obtained from a grant. It replaces the span's `chord.host` and merges metric rows. Each receipt counts written and dropped spans. Metrics have their own drop counter.
- No network endpoint, remote grants, retries or durable exporter run here. [Local span recording and carriers](ingest-span.md) use the same queue. The host remains responsible for authorization and redaction.

## Pinned comparison

The [generator](../../scripts/vroom-ingest-recorder-conformance.mjs) checks the [pinned Chord tree](upstream.json) and executes Pi's [recorder](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/telemetry-ingest/recorder.ts) and [facet](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/telemetry-ingest/facet.ts) with a controlled clock and synthetic registration and grant hooks. See the [license](PI-LICENSE).

The [V tests](../../hashish/internal/telemetry/ingest_recorder_test.v) replay [12 traces](../../hashish/internal/telemetry/testdata/pi-ingest-recorder.json) with 90 steps, 24 batch takes and 1,033 admitted page-handler calls. They check full batch contents and order, receipts, both drop counters, pending flags and shutdown. The traces include rollback, partial drains, requeue, capped series merging, principal isolation, denied workers, reserved fields, minute rollover and eviction. Further V tests cover malformed input, arithmetic bounds and copy isolation.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-ingest-recorder-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc hashish/internal/telemetry/ingest_recorder_test.v
HASHISH_INGEST_RECORDER_BENCH=1 .tools/v/v -cc gcc hashish/internal/telemetry/ingest_recorder_test.v
```

## Worker batch measurement

A single worker batch contains 1,000 synthetic copies of a small span and 1,000 counter rows across 100 series. Each timed call validates and stamps the batch, queues the spans, aggregates the counters, takes the closed interval and releases it. It excludes input creation, network, storage, authorization, verification and recorder setup. Each sample checks that 1,000 spans survived and each of 100 output rows has count ten.

With ten warmups and 100 samples, nearest-rank latency was **28.411 ms p50, 37.869 ms p95 and 47.212 ms p99** on shared Linux x86-64, Intel Xeon Platinum 8573C, four-CPU quota, V 0.5.3 `396bde5` and GCC 14.2.0.

<details>
<summary>Raw nanoseconds in run order</summary>

```text
32416843 25236744 32704281 27059867 25362184 30874520 25664446 31992919 24287827 37868853
26993436 22045007 30634550 25023748 30997530 38448227 33422008 25611613 23840648 30115471
23994103 32951379 26778663 37219717 31260596 24199953 33878460 25568403 36316804 27943872
47212479 26949081 28357768 32210635 22793199 32065040 28193537 35139319 28411401 26750159
32537939 22430653 29918823 24800060 30138068 25858456 26944938 33108606 24535178 37545309
25531120 30953833 26490694 25269897 41486247 27368869 38174561 27152363 33446423 31754571
29868686 33188663 27889758 32638178 27777816 36560158 31493560 25344304 29798809 24231425
32678022 24323689 32107847 26916398 27159455 27514870 25816790 30393234 25439577 32806465
26675543 27417065 28126913 36769046 54213692 27278716 33368090 30878756 26366140 33919888
24069330 34243877 27561726 35486095 29555696 26109363 34177095 27094495 34109801 31812575
```

</details>
