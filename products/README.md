# Two service pipeline products

[System Inventory](system-inventory/docs/SAD.md) turns service descriptions into a canonical inventory. [Delivery Pipeline](delivery-pipeline/docs/SAD.md) verifies that inventory and produces API operations, gateway routes, backend bindings, quality and security results, and a release decision for each service.

Both products use the [same V binary](../README.md#inspect-a-workflow-offline). Each has a separate product catalog, architecture records, standards, integration link and Vroom policy. The policies start with no assigned users. Configure each product separately before [adding them to an authenticated map](../docs/map.md#add-products-to-the-canvas).

## Compare two saved runs

Build Hashish, then run these commands from the repository root. `--root` selects the local history. The manifest path is relative to the working directory.

```sh
root=products/delivery-pipeline
status=0
bin/hashish pipeline run products/fixtures/portfolio.json --root "$root" > initial.json || status=$?
test "$status" -eq 2
bin/hashish pipeline export initial-board.html --root "$root"
bin/hashish pipeline run products/fixtures/ready.json --root "$root" > corrected.json
bin/hashish pipeline latest --root "$root"
bin/hashish pipeline history --root "$root"
bin/hashish pipeline export corrected-board.html --root "$root"
```

Use `bin/hashish pipeline show <sha256:digest> --root products/delivery-pipeline` to recover the exact content of an earlier run. The hash comes from `history`. The command returns the original snapshot even if the rules later change. Export writes a new self-contained HTML file for the latest run and refuses to replace an existing file. The JSON and exported board contain the supplied service data. Protect those files like the source manifest.

| Synthetic input | Services | Operations | Ready | Blocked | Findings |
| --- | ---: | ---: | ---: | ---: | ---: |
| [Initial](fixtures/portfolio.json) | 10 | 23 | 7 | 3 | 7 |
| [After fixes](fixtures/ready.json) | 10 | 23 | 10 | 0 | 0 |

Billing reports a critical finding. Fulfillment reports two failed tests, 72% coverage and 650 ms latency. Returns has a public interface without a gateway, TLS or authentication. The second fixture changes these facts to demonstrate what resolves the blocks. No external system is modified.

`run` and `delivery` exit with 0 for ready, 2 for a completed assessment with blocked services, and 1 on invalid data or an execution error. A blocked run is saved for follow-up. Rejecting the input leaves the previous run intact.

## Connect the products independently

```sh
bin/hashish pipeline inventory products/fixtures/ready.json > inventory.json
bin/hashish pipeline delivery inventory.json > delivery.json
```

These two commands emit independent JSON reports and keep no local history. Use `run` to store both together. The native [inventory](../hashish/internal/inventory) and [delivery](../hashish/internal/delivery) modules use strict versioned data. Changing a derived field, reference or hash breaks the handoff. Hashes verify consistency. Review the source of the measurements before making a release decision.

- [Input manifest](system-inventory/docs/input.md) and [normalized inventory](system-inventory/docs/inventory.md) describe the required fields. Supply a logical contract path and operation descriptions. The CLI does not open those paths, discover services, ingest provider credentials or execute input strings.
- [Delivery input](delivery-pipeline/docs/input.md) and [delivery output](delivery-pipeline/docs/delivery.md) describe the dependency graph, thresholds and diagnostics. Each service records the relevant standards selected for each stage. Security and quality gates use the declared evidence. A ready result gives no approval to deploy.
- The same API forms work across different technology stacks. The [matrix test](../test/integration/pipeline-board.test.mjs) checks OpenAPI, REST, GraphQL, gRPC, AsyncAPI, events, SOAP and WebSockets on ten stacks, using five gateway families. An unfamiliar stack receives generic integration guidance. No external stack, gateway or cloud service is provisioned by these tests.

## Board storage and access

The [native store](../hashish/internal/pipelines) uses a private SQLite database at `<root>/.hashstack/pipelines.sqlite`. It appends each changed snapshot in a transaction, coalesces consecutive identical submissions and lists the most recent 100 runs. Reopening a run validates the inventory, the report digest, their linkage and the enclosing digest. Back up this file using a consistent SQLite backup. The local CLI uses operating-system file permissions. It does not read anyone's OAuth sessions, Vroom messages or private connector data.

The private test board is a separate copy of the two synthetic runs. Choose **Initial run** or **After fixes**, filter by status or API and select a service to inspect its six stages. On the shared board a viewer can drag a row, use **Up** and **Down**, or toggle **Reviewed by team**. **Refresh** loads another viewer's changes. Row order and review marks persist separately for each report digest. If two viewers edit the same version, the second sees the latest revision and can retry. Review marks never override a gate.

Choose **Vroom dashboard** in the shared board or open the hosted `/dashboard` route. Try `add Billing`, `size wide` and `theme midnight` in [dashboard chat](../docs/vroom/dashboard.md). The worker stores the current theme, tile order, sizes and revision separately for each signed-in viewer in `dashboard_state`. Switching between sample runs refreshes the values in the same personal layout. The command log is temporary.

The [board adapter](board/worker.mjs) requires a trusted, private Sites sign-in boundary. The platform supplies the authenticated user header. Never expose this adapter directly to arbitrary clients that can set identity headers. Only the configured audience can see the page. No personal addresses, access policy, project identifiers, hosted data or credentials are part of this repository. Local CLI submissions are never uploaded automatically.

To reproduce the demo Worker from the two sample inputs, build Hashish first, then use `node products/board/build.mjs /path/to/new-worker.mjs`. The output embeds the two V-generated reports. The host needs a D1 binding named `DB` and three migrations in order. Apply [board](board/0000_board.sql), [dashboard](board/0001_dashboard.sql), then [system theme](board/0002_system_theme.sql). Existing deployments that have applied the first two need only the third before updating the Worker. It preserves the saved theme, layout and revision. Keep the deployment private. A local export can be opened without a server and has no live collaboration.

## Verify

```sh
.tools/v/v -cc gcc test hashish/internal/inventory hashish/internal/delivery hashish/internal/pipelines
bash scripts/verify.sh
node --experimental-sqlite --test test/integration/pipeline-board.test.mjs
# Optional, with Playwright and Chromium installed
CHROMIUM_PATH=/usr/bin/chromium node --experimental-sqlite --test test/integration/pipeline-ui.mjs test/integration/dashboard-ui.mjs
HASHISH_DELIVERY_BENCH=1 .tools/v/v -cc gcc hashish/internal/delivery/bench_test.v
```

The Node test runs two simulated viewers against the same SQLite storage, recreates the handler between requests and checks access, concurrent updates and isolation between runs. The benchmark times V report generation from the normalized inventory, excluding network, external service tests and deployment.

On one Linux x64 development machine with V 0.5.3 and GCC, the initial ten-service fixture took 32.2 ms at the median and 49.6 ms at the 95th percentile over 40 runs after five warm-ups. Each run verified the same output digest. The measurements exclude SQLite writes and browser rendering. Rerun the benchmark on your target hardware for a useful comparison.
