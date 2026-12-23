# Vroom quality checks

## Reproduce from the repository root

Build the [pinned compiler](../../README.md#inspect-a-workflow-offline) first. These examples use Linux, GCC, SQLite with FTS5, Z3, curl, OpenSSL, Node, libsecret, dbus-daemon and GNOME Keyring. Chromium checks also need Playwright with its Chromium build or a `CHROMIUM_PATH` executable. All test identities, messages and products are disposable. No production tenant or model key is required.

```sh
.tools/v/v -cc gcc -o bin/hashish cmd/hashish
.tools/v/v -cc gcc test hashish cmd/hashish sdk/extension examples/extensions
bash scripts/verify.sh
bin/hashish check
bin/hashish review
node --test test/integration/oauth.test.mjs
node --test test/integration/canvas-ui.mjs
HASHISH_VROOM_BROWSER=1 HASHISH_VROOM_BENCH=1 node --test test/integration/oauth.test.mjs
HASHISH_DURABLE_TURN_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/bench_test.v
HASHISH_DURABLE_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/bench_test.v
HASHISH_CHORD_BENCH=1 .tools/v/v -cc gcc hashish/internal/chord/bench_test.v
```

The browser suite tests the embedded assets with isolated responses, including narrow screens, keyboard and touch interaction, denied access, draft preservation, room management and directory filtering. The additional browser flag runs Chromium against the real V binary and disposable HTTPS issuer. Set `HASHISH_VROOM_SCREENSHOTS` to an existing private directory to capture the create dialog, workspace, context, synthetic model response and metrics views. The launcher URL contains a secret. Never publish it.

## What the checks establish

- The [integration scenario](../../test/integration/vroom.mjs) goes through two signed-in users, separate browser hosts and CLI processes. It checks request replay, stale evidence, ownership, task recovery, forks, revocation, metrics isolation and absence of message text from the audit database.
- The [Chord](../chord.md) and [Durable](../durable.md) tests cover transaction conflicts, concurrent updates, typed JSON, historical revisions, reset boundaries, interrupted claims, stale worker completions and retry exhaustion. The [delta vectors](../../hashish/internal/chord/testdata/pi-delta.json) cover 16 accepted inputs and 8 expected rejections at the reference revision. The upstream decoder was also checked against 16 V-generated batches.
- Formal checks prove postconditions for selected pure functions including [storage](../../hashish/internal/contracts/chord.v), [room transitions](../../hashish/internal/contracts/durable.v), [Vroom authorization and context](../../hashish/internal/contracts/vroom.v) and [map routing](../../hashish/internal/contracts/productmap.v). SQLite, network behavior, native bindings, rendering and the entire executable remain outside those proofs.
- `hashish vroom stats` measures product-specific logical storage and the signed-in user's terminal Vroom operations. It groups by action and reports counts, outcomes, elapsed sum, min, max and nearest-rank p50, p95 and p99 in whole milliseconds. It excludes the stats call itself. These internal action spans start after authentication, broker admission and argument validation. Earlier denials appear in the host or broker audit trail. Trace the complete request with [activity and telemetry](../observability.md).

## Local turn measurements

The [provider integration](../../test/integration/generation.mjs) checks a real compiled worker against a deterministic HTTP fixture, including an interrupted request, a retry, revocation during inference, rejection of a credential-shaped response and per-user token totals. The authentication test uses isolated Secret Service buses and synthetic credentials. It checks login, migration, unavailable storage and verified logout.

The [turn benchmark](../../hashish/internal/durable/bench_test.v) used 100 samples per operation after 10 warmups on Linux x86-64. [Raw distributions](measurements.json) are under `generation`. The timings cover V and SQLite work only. They exclude sign-in, broker checks, packet serialization, model compute, network time and any wait for lease expiry.

| Operation | p50 ms | p95 ms |
| --- | ---: | ---: |
| Submit, claim, read history and commit reply | 23.91 | 36.90 |
| Resume an expired claim and complete | 18.64 | 28.16 |
| Discover eligible work across 16 rooms | 7.17 | 12.09 |
| Read a historical 32 KiB input | 9.82 | 16.80 |

The benchmark verified usage after 220 accepted replies. The turn room reached 835 commits, 3,165 versions and 1,634,041 logical bytes.

## Signed-in browser and system keystore

The Linux test ran the browser scenario and 250 measured API requests with a separate Secret Service keyring per test identity. The response came from a local fixture. The numbers below include revalidation with the test issuer, broker checks, SQLite and JSON. They exclude model generation. For each operation, five warmups preceded 50 measured calls. The 99th percentile is the maximum at this sample size.

| Operation | p50 ms | p95 ms | p99 ms | Mean ms | Ops/s |
| --- | ---: | ---: | ---: | ---: | ---: |
| append | 105.53 | 179.85 | 239.13 | 119.03 | 8.40 |
| retry | 99.67 | 221.59 | 262.98 | 120.63 | 8.29 |
| watchOne | 103.70 | 192.03 | 283.92 | 118.39 | 8.45 |
| read | 102.44 | 168.46 | 316.06 | 111.30 | 8.98 |
| context | 104.48 | 251.97 | 290.68 | 122.03 | 8.20 |

The foreground server reached 20,496 KiB peak RSS. It used 9.13 CPU seconds during the measured rounds. The room and audit databases grew by 106,496 and 577,536 bytes. See `secretServiceBrowserAndApi` in [the recorded results](measurements.json). Run-to-run differences on the shared host prevent attributing a speed change to keystore work alone.

## Signed-in performance baseline

The following baseline predates native credential storage and model turns.

The [loopback workload](../../test/integration/vroom-quality.mjs) uses one client and a new Dispatch room on shared Debian 13 x86-64 with a four-core quota, V 0.5.3 at `396bde5`, GCC 14.2, SQLite 3.46.1 and Node 24.22.3. It performs five warmup rounds followed by 50 measured rounds. Each round appends one short message, retries it, watches the last revision, reads the growing transcript and builds a 32 KiB context packet. Each result is checked. Duplicate receipts, skipped entries, a wrong latest message or a budget overrun fail the run.

Timing includes the loopback HTTP request, live identity revalidation against a local HTTPS issuer, broker and policy checks, persistence, telemetry, serialization and client parsing. This is elapsed time for one serial client. Rates are reciprocals of mean latency. JSON sizes are averages after compact re-encoding. At 50 samples the nearest-rank p99 equals the slowest request.

[Recorded measurements](measurements.json) include an API run following the live browser scenario and a separate run without a browser. The fixture sizes and load varied. The two runs illustrate variability on a shared runner.

| Run | Operation | p50 ms | p95 ms | p99 ms | Mean ms | Ops/s | Mean JSON bytes |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| API | append | 124.89 | 207.96 | 338.54 | 135.69 | 7.37 | 149.94 |
| API | retry | 125.13 | 202.94 | 254.75 | 134.96 | 7.41 | 149.94 |
| API | watchOne | 114.47 | 195.28 | 214.33 | 125.27 | 7.98 | 332.76 |
| API | read | 113.61 | 189.15 | 240.96 | 125.4 | 7.97 | 8156.06 |
| API | context | 130.25 | 229.71 | 323.24 | 140.48 | 7.12 | 11135.42 |
| After browser | append | 163.51 | 453.58 | 2059.2 | 238.53 | 4.19 | 149.94 |
| After browser | retry | 186.75 | 435.43 | 1106.92 | 222.94 | 4.49 | 149.94 |
| After browser | watchOne | 188.33 | 319.4 | 726.24 | 202.22 | 4.95 | 332.76 |
| After browser | read | 176.74 | 463.15 | 647.88 | 201.3 | 4.97 | 8156.06 |
| After browser | context | 189.78 | 450.33 | 524.19 | 219.64 | 4.55 | 11135.42 |

The API run completed 250 measured requests. The V server reached a process high-water mark of 18,016 KiB RSS including startup. During the measured rounds it consumed 10.58 CPU seconds across its threads at 100 ticks per second. The main Vroom database grew by 106,496 bytes and the audit database by 577,536 bytes. These are changes in file sizes, excluding temporary files and journals. Linux process I/O counters in the JSON include write activity beyond net file growth. Child process CPU is excluded. The browser run omits CPU data because its initial counter covered only one thread.

[Storage measurements](../chord.md) isolate document writes, receipt lookup, projections and change replay. [Session measurements](../durable.md) exercise 1,024 messages and 110 recovery tasks, including a bounded context read at the same revision as a full transcript. These three experiments have different timing boundaries and contention.

The numbers are single-run baselines for regression investigation. Repeat under equivalent load before drawing performance conclusions. Comparative Pi results, simultaneous client capacity, sustained load, fault injection at the OS boundary, wide-area latency, model cost and first-token timing remain unmeasured.
