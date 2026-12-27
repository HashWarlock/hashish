# Chord telemetry sender

The [telemetry link](telemetry-link.md) connects this sender to a remote Chord collector. See the [public example](../../examples/vroom/telemetry-link/main.v) for disconnects and late replies.

The [V sender](../../hashish/internal/telemetry/ingest_sender.v) turns queued [recorder](ingest-recorder.md) samples into validated [page or worker batches](ingest-batch.md). It has no network or filesystem access. A host supplies time, checks the current grant and handles delivery. The personal [Vroom phase export](durable-telemetry.md#personal-phase-telemetry) continues to work without a sender.

## Use a local receiver

The following example runs entirely in memory with an approved test worker and synthetic data. The last argument of `dispatch` indicates whether an authorized binding is currently live.

```v
mut source := telemetry.ingest_recorder(100)!
mut target := telemetry.ingest_recorder(100)!
mut sender := source.sender(.worker)!
source.measure(10000, 'counter', 'checks', 1, {}, none)!
if sender.send(false)! {
    effect := sender.dispatch(20000, true)!
    if effect.kind == .deliver {
        target.ingest_worker('worker:local', effect.batch) or {
            sender.settle(effect.ticket, false)!
            return err
        }
        sender.settle(effect.ticket, true)!
    }
}
sender.stop()
```

Use one sender and one serialized owner per source recorder. That owner may continue recording during an outstanding call. Give the sender exclusive ownership of `take` and `release`. Keep the destination and access scope fixed for the recorder's lifetime. A host must check the binding and grant before dispatch and again before sending if authorization can change in between. Treat a revoked call as a refusal and dispose of queued data when its access scope ends. Never rely on user input, trace IDs or a batch to authorize delivery. Record only metadata approved for the receiver.

## Dispatch and completion

- `send(partial)` queues one request. Up to 1,024 requests may wait in addition to an active delivery. A full queue returns an error. Calls after stop return false.
- `dispatch(now_ms, live_authorized)` consumes at most one queued request. The host passes UTC Unix milliseconds from 0 through 9,007,199,254,740,991. A negative or out-of-range timestamp leaves the waiting request intact. A worker needs both a live object and its ingest method.
- `partial=false` takes closed 10-second intervals. `partial=true` takes every interval, including the current one. A page only takes data when it has a span. A worker can send metrics alone.
- `settle(ticket, delivered)` completes one matching call. Report true for a resolved call even if the receiver dropped individual rows. Report false for rejection, loss or timeout. Either frees the entire taken batch. An old, duplicate or zero ticket cannot release a later call.
- `stop()` returns a `release` effect on each call. The host releases its held object. Earlier queued requests still run in order against the current binding. An active call still needs completion. Stopping the recorder itself is a separate operation.

| Dispatch result | Host action |
|---|---|
| `idle` | Wait for another send request. |
| `busy` | Wait for the active ticket to settle. |
| `empty` | No eligible data. Continue to the next queued request. |
| `requeued` | No binding or grant. The full take moved behind the queue, subject to the recorder's capacity and stop state. A later send can try again. |
| `rejected` | The outgoing payload failed local validation. Capacity is free. No payload leaves the sender. |
| `deliver` | Consume the validated batch once and settle the ticket. Continue processing after settlement. |

Pages send up to 100 spans and no metrics. Workers send up to 1,000 spans and 1,000 eligible metric rows per call. Additional spans wait for the next send. The reference drops excess eligible metric rows on a bound call. Page metrics taken with a bound batch are also omitted. All taken rows count against recorder capacity until settlement. Unbound takes retain even the metric rows that would exceed a single wire batch. Refusal after a call starts never triggers a retry.

`stats()` reports pending requests, activity, stop state, successful and refused calls, unbound requeues, locally rejected batches and omitted metric rows. These counts are separate from the recorder's capacity drops and receiver's receipts.

## Pinned comparison

The [comparison](../../scripts/vroom-ingest-sender-conformance.mjs) runs the pinned [page](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/telemetry-ingest/sender.ts#L19), [worker](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/telemetry-ingest/sender.ts#L40) and [serialized send loop](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/telemetry-ingest/sender.ts#L64) with Pi's recorder. It injects a virtual clock and a held object whose availability and delivery promises the test controls. See the [source manifest](upstream.json) and [MIT notice](PI-LICENSE).

The [V tests](../../hashish/internal/telemetry/ingest_sender_test.v) replay [11 traces, 105 steps and 17 delivery calls](../../hashish/internal/telemetry/testdata/pi-ingest-sender.json), expanding compact runs of consecutive IDs to check each row and its order. Cases include offline rotation, lost and refused calls, missing worker grants, capacity pressure, excess metrics, partial intervals, clock rollback and stop before queued work settles. Additional tests check both V admission handlers, stale tickets, queue wraparound, invalid clocks and refusal of worker-only data on the page route.

V applies explicit request and clock bounds and validates payloads before issuing a delivery effect. The host replaces Pi's promise scheduling, object binding and transport. These tests exclude network behavior, automatic timer scheduling, durable spooling and live remote grants.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-ingest-sender-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc hashish/internal/telemetry/ingest_sender_test.v
HASHISH_INGEST_SENDER_BENCH=1 .tools/v/v -cc gcc hashish/internal/telemetry/ingest_sender_test.v
```

## Measurement

Each sample queues and dispatches a worker send with no binding, requeues the full batch, sends it again through a live binding, validates it and settles the ticket. The batch contains 1,000 spans and 1,000 metric rows. Input construction and recording occur before the timer. Transport and receiver processing are excluded.

Shared Linux x64 with V 0.5.3 at `396bde5` and GCC 14.2.0 measured 18.059 ms p50, 28.401 ms p95 and 33.814 ms p99 over 100 samples after 10 warmups.

<details>
<summary>Raw times in nanoseconds, in measurement order</summary>

```text
16071264 16531465 18277061 19106254 16229918 16895714 18233046 17601707 27182396 16159123
18838578 18058687 24110757 15648019 19816331 19439326 18097708 17007361 15357005 18438763
29868161 33813791 26030834 15982543 16720709 15134435 13989551 13781462 16259451 14231132
17985335 16002468 17573538 18516019 19562604 19406935 15581596 14811275 15620813 15584749
17596909 14850618 14303735 15420560 15809263 15676482 16244438 15532266 16732363 17032847
17545503 15401886 14550759 17026826 14090384 14307039 17084129 15506578 13729224 22178093
14462010 15801382 16885140 21869838 18507439 21330031 14380755 14323323 21444547 31601700
29358961 22864202 16997899 20094723 20752628 25912220 23097717 24840473 21953236 28400773
68330768 26761744 23962758 23401099 24514620 25635893 23446177 21876708 25484113 23630190
24767687 28336350 28341455 25077605 22708315 27378941 23921091 17699742 23962988 22105093
```

</details>
