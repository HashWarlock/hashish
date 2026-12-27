# Telemetry links

A V host can send page spans or worker spans and metrics over a dedicated Chord 5 text link. Use this for reviewed, content-free measurements. The host owns authentication, transport, scheduling, clock and storage after collection. No network listener starts automatically.

## Try a lost receipt

```sh
.tools/v/v -cc gcc run examples/vroom/telemetry-link
```

```text
Offline  |  1 queued
Sender  |  1 confirmed  |  1 unconfirmed
Collector  |  2 spans
```

The [example](../../examples/vroom/telemetry-link/main.v) uses two private endpoints and synthetic observations. The collector accepts the first span before its reply is lost. The sender has no way to tell if that write succeeded. It drops the in-flight copy, reconnects and sends the second span. Retrying the first could count it twice.

## Bind a host

Create a `hashish.VroomTelemetryBinding` independently on each side. In production, bind the role, principal digest, product, host-issued client UUID and any worker label to the authenticated connection. Use a private transport with peer authentication. The hello and contract fingerprints establish compatibility only.

Give each endpoint a policy callback that checks its own session and current product grant on every operation. Use exact action names. Do not call back into the same endpoint while its mutex is held. Close and replace both endpoints on a change of owner, label or product.

| Action suffix for `telemetry.page.` or `telemetry.worker.` | Check |
| --- | --- |
| `bind` | May this session use this exact role and link? |
| `send` | May this producer queue or send observations? |
| `collect` | May this collector accept this producer's data? |
| `read` | May this consumer drain the collector? |

1. Create a [sender](../../hashish/internal/roomtelemetry/sender.v) and [collector](../../hashish/internal/roomtelemetry/collector.v). Keep the collector across reconnects for this identity and incarnation so the page budget survives. Retain the sender to keep unsent observations.
2. Call `connect()` on each endpoint and send the greeting bytes. Keep each returned epoch locally. Pass that exact epoch to `receive` and `disconnect` for the lifetime of the connection. Never substitute the epoch of a newer connection for a delayed callback.
3. Route nonempty replies over the same ordered link. The sender requests one object, checks the binding and acknowledges it. The collector checks the held object, version, role, method and consecutive call ID. The worker tick is unavailable to a page.
4. Call `record` with a [validated batch](ingest-batch.md), then `schedule` and `dispatch`. Pass trusted UTC milliseconds. Send only a `deliver` result on its originating connection. A scheduled send before binding returns `requeued`. Schedule again after binding. While one request is in flight, later requests wait.
5. On link loss, timeout or a write error call `disconnect` at both ends. A refused request or invalid receipt releases capacity once. A receipt must account for every submitted span. Metrics have no individual receipt. A successful reply may report dropped spans.
6. Drain with `take(now_ms, partial)`. Use `partial` only when the current metric interval should be included. On shutdown send the release from `close()` when present, then close the collector. Closing discards retained data.

Each recorder has a configurable capacity of 1 to 4,096 with a default of 1,024. A sender queues up to 1,024 send requests. Each page batch carries up to 100 spans with a limit of 1,200 eligible spans per minute per incarnation. Each worker batch carries up to 1,000 spans and 1,000 metric rows. The [text codec](../../hashish/internal/chord/link_text.v) also limits the entire frame to 4 MiB and 65,536 JSON values. Validate and bound observations before recording them.

The collector stamps accepted page spans with the authenticated principal and strips incoming `chord.*` attributes. It replaces the worker host with the authorized label. Both endpoints reject known credential markers. Arbitrary text can still contain personal data. Restrict producers to an approved set of labels and fields. Collection creates no additional telemetry about the ingest call. The queue is in memory. A durable external exporter, automatic browser instrumentation and general Chord multiplexing are outside this API.

## Trace a revision request

A signed-in [map relay](remote.md) accepts only a four-field revision request. The relay creates a parent span when it forwards the call. The supervised product process checks the carrier against its own connection UUID and the current call ID, then performs the usual brokered read. A client cannot select a trace or gain access with a carrier. Queued calls cancelled before forwarding have no spans. A valid result received after cancellation still records completion in the product process. The relay discards that result.

Run `hashish activity --limit 100` on the product. Copy a trace beginning with `watch:` and filter the activity with `hashish activity --trace '<trace-id>'`. Read the events in ascending sequence order. A completed request has a `chord.call` start, a `chord.method` start and finish, and a `chord.call` finish. The child shares the trace and names its parent's `spanId` in `parentId`. Abrupt process termination may leave a start without a finish. Activity stays in the product's [private audit history](../observability.md). Room IDs, titles, messages, link keys and request arguments are excluded.

## Verify

```sh
.tools/v/v -cc gcc hashish/internal/roomtelemetry/link_test.v
.tools/v/v -cc gcc hashish/internal/engine/room_link_test.v
bash scripts/verify.sh --recovery
.tools/v/v -cc gcc -o bin/telemetry-peer test/integration/pi_telemetry
node --disable-warning=ExperimentalWarning scripts/vroom-telemetry-link-conformance.mjs /path/to/pi --check bin/telemetry-peer
```

The [comparison](../../scripts/vroom-telemetry-link-conformance.mjs) runs the [pinned Pi](upstream.json) server, client, both telemetry senders, collector facet and trace adapters. It records two disconnect histories and substitutes stable test UUIDs. The [V tests](../../hashish/internal/roomtelemetry/link_test.v) replay both histories with a one-call window. The optional peer executable exchanges a page and worker batch in each direction with the actual Pi host. The [signed-in test](../../test/integration/vroom-remote.mjs) checks the two processes, trace visibility, cancellation, forged carriers and policy revocation.

[Contracts](../../hashish/internal/contracts/telemetry_link.v) and [sequence tests](../../test/verification/telemetry_steps.v) cover admission, message order, epoch checks, request and receipt bounds, dispatch and carrier acceptance. They assume accurate inputs from the codec and host. They do not prove the network, callbacks, process scheduler or SQLite.

Set `HASHISH_TELEMETRY_LINK_BENCH=1` for the link test to time an in-process worker exchange. Each sample measures two greetings, hold, binding, acknowledgement, one call, receipt, release and drain. It includes one span and one metric and excludes endpoint construction, process and network time. CI recomputes the median, p95 and p99 from 100 samples after 10 warmups.
