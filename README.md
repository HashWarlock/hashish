# hashish

A native V harness for running approved agent workflows against Hashstack product catalogs. A master orchestrator delegates read-only skills. A dedicated security agent checks each node’s result before the next node can consume it. A signed-in user can trace a decision back to the evidence, rule and policy version involved.

## Inspect a workflow offline

Hashish uses a [pinned V revision](mise.toml) with support for contracts and `v verify`. Install the [bootstrap compiler, Git, a C compiler and SQLite with FTS5](docs/platforms.md). On Linux, install libsecret and GLib as well, then run the following commands from the repository root. The first step builds V in `.tools/v` and reuses it on subsequent runs.

```sh
bash scripts/bootstrap-v.sh
.tools/v/v -cc gcc -o bin/hashish cmd/hashish
./bin/hashish check
./bin/hashish standards AC-2
./bin/hashish rules inspect result --stage release
./bin/hashish review
```

The [sample policy](harness.json) defines an `inspect` workflow. The `result` node releases a record only when its fields are permitted, the identity matches approved evidence, its page matches a completed read, the access decision is positive, and encoding and credential checks pass. The report shows the exact checks, source citations and digests. No identity provider, database server or model is needed for policy review.

Use [stage guidance](docs/standards-guidance.md) to review the evidence needed at each step. The [weekly publication check](docs/standards-sources.md) proposes updates to a searchable catalog of more than 1,000 active controls, enhancements and citations. Review any new catalog digest before updating the trusted launcher.

## Build a Vroom dashboard

[Launch Vroom](docs/vroom/README.md#launch-from-a-product) and open **Dashboard**. Split the focused pane with **H** or **V** and move a divider with **Ctrl + Alt + arrow**. Use the [center chat bar](docs/vroom/dashboard.md) for typed commands and optional voice input. Open a room’s [Lifecycle files](docs/vroom/files.md) to save plans, evidence and decisions or share a specific revision.

## Run the two pipeline products

[System Inventory and Delivery Pipeline](products/README.md) transform a service manifest into API, gateway and backend mappings. Security and quality gates evaluate each service. Run the corrected example below from the repository root. Reopen the saved result with `pipeline latest`.

```sh
./bin/hashish pipeline run products/fixtures/ready.json --root products/delivery-pipeline
./bin/hashish pipeline export delivery.html --root products/delivery-pipeline
```

## Run a workflow

1. [Register an OAuth device client](docs/authentication.md) with a compatible OpenID Connect provider and sign in using `hashish login`. The example registries initially grant access to nobody.
2. Have an operator bind the verified user to `coordinator` with `workflowOnly` set to true. Review the policy and configure the trusted launcher with the approved digest. Give the agent only the brokered connection.
3. Run `hashish run examples/harness/hashish.json`. Use the returned trace ID with `hashish activity --trace '<trace-id>'`. For MCP, start `hashish harness-mcp` and call `workflow.inspect`.

For [role-based tool access](docs/role-access.md), assign approved skill aliases to product roles. A signed-in owner can grant or revoke one additional skill for a teammate. Use `hashish access show` to check the current assignment.

The [Dispatch routing example](examples/extensions/README.md) shows how to send a typed message from one workflow node to another. The master selects an expedited or standard queue and verifies that the selected worker returned the expected result. See [edge declarations and output joins](docs/workflows.md#route-a-message-to-one-worker).

For an external product, [try Dispatch](docs/harness.md). Authorized direct skills can also manage cases, record lifecycle observations and [reconcile source records](docs/connectors.md) with MongoDB or Neo4j. Direct skills have separate grants and do not run through the workflow graph.

## Start a Vroom

Run `hashish vroom` with an approved, signed-in mapper. Select a product in **My Map** and choose **New Vroom**. The [Vrooms shortcut](docs/vroom/plugins.md#choose-map-shortcuts) on a product card also opens its room directory. Post messages, pin catalog records, run a context check and build a packet of current evidence. Open **Vrooms → Room map** to find rooms by product or paste a shared link. Choose **Build handoff** to [render a deterministic prompt from permitted references](docs/vroom/handoffs.md). For model replies, [install and approve the local V worker](examples/vroom/README.md).

Choose **Summarize context** to review earlier messages. Write the note yourself or [request a private model draft](docs/vroom/summaries.md#request-a-private-draft) from an approved provider. You can [opt into retries](docs/vroom/summaries.md#retry-a-private-draft) for eligible providers. Each attempt may incur a charge. Only **Save summary** shares the reviewed note with room readers.

[Get started with Vroom](docs/vroom/README.md) · [Summarize context](docs/vroom/summaries.md) · [Browse in a terminal](docs/vroom/terminal.md) · [Search transcripts](docs/vroom/search.md) · [Export a transcript](docs/vroom/portable.md) · [Recover a stopped store](docs/vroom/jsonl-recovery.md) · [Query and update a copy](docs/vroom/jsonl-queries.md) · [Work in memory](docs/vroom/memory.md) · [Keep a journal open](docs/vroom/live-store.md) · [Durable transcripts](docs/durable.md) · [Follow a room](docs/vroom/link.md) · [Chord storage](docs/chord.md) · [Port coverage](docs/vroom/parity.md) · [Quality measurements](docs/vroom/quality.md)

## Collaborate on a product map

Run `hashish map` with a signed-in, approved `mapper` or `curator` agent. On the [shared canvas](docs/map.md), drag products into place, pull a connector between them and open a discussion from any product. Use **Decisions** to follow cases to business outcomes and **Knowledge index** to compare decisions by stage, topic and intent. The [Dispatch walkthrough](examples/map) covers layout and comment review from the CLI.

## Extend a domain

[Build and run the Dispatch extensions](examples/extensions/README.md) to see a custom agent call two independent V workers. The security agent stops ordinary requests before routing. The same example includes a read-only catalog connector and a telemetry exporter.

The [extension interface](docs/extensions.md) covers typed inputs and outputs, deployment and approval. Use the [standalone V SDK](sdk/extension) to ship a worker without rebuilding Hashish. Install only trusted programs. Workers have the OS privileges of the launcher.

## Change the security profile

The [security guide](docs/security.md) describes how to add organization-specific JSON packs without rebuilding. The five [built-in mappings](security/packs) cover selected NIST, NSA, CISA, DoD and IETF guidance. Thresholds, field names and enforcement decisions are local policy. Passing the checks does not certify compliance.

## Repository boundaries

This independent repository includes the native catalog, graph and SQLite code it needs from [Hashstack](https://github.com/HashWarlock/hashstack). It requires no sibling checkout. The source extraction started from local commit `551cdc3` on the upstream harness development branch. Historical design records are retained for provenance. Use Hashstack for product scaffolding and catalog administration. The hashish CLI exposes only operator checks, sync and pin operations, [system credential management](docs/authentication.md#integration-credentials), sign-in, activity, telemetry, Vroom, My Map and the governed agent interfaces.

Existing integrations retain their `HASHSTACK_*` settings, `hashstack.harness` transport grant and `.hashstack/` data directory. Existing workflow policies need an outcome on every node and an explicit pack selection. Review and pin the new digest before execution. Keep the original product ID when migrating a product with lifecycle history.

OAuth sessions now live in Linux Secret Service, macOS Keychain or Windows Credential Manager. Unlock the user's store and run `hashish whoami` to [migrate a valid legacy session](docs/authentication.md#upgrading-from-a-session-file) from `.hashstack-auth/session`. Use `hashish login` for a new session or `hashish logout` to remove both copies. Hashish never writes a fallback credential file.

## Telemetry

After signing in, run `hashish telemetry` for outcome counts and latency histograms. Add `--trace <trace-id>` to inspect a single request or `--format prometheus` for a text snapshot. [Telemetry and activity](docs/observability.md) share access checks and the local audit history.

[Trace a private model turn across a restart](docs/vroom/durable-telemetry.md#private-turns). Run `v -cc gcc run examples/vroom/turn-telemetry` to send the two linked spans and task counts to a local collector.

Trace a revision call between the map and a product process, or [send page and worker telemetry in V](docs/vroom/telemetry-link.md). The example shows how to recover from a lost receipt.

## External tools in Vroom

[Run a persistent V plugin](docs/vroom/workers.md#run-an-approved-v-plugin) with separate grants for its approved methods. A native host can [keep the same build across launches](docs/vroom/workers.md#keep-one-build-until-restart). The [Notes example](examples/vroom/plugin) checks the Billing release and rejects an unapproved action.

Run `v -cc gcc run examples/vroom/mcp-catalog` for a private Billing review. The [MCP host guide](docs/vroom/mcp-catalog.md) covers native HTTP and stdio connections, system credential storage and tool revocation.

## Test and verify

Use the [domain guide](hashish/README.md) to locate code and tests for a change.

```sh
.tools/v/v -cc gcc test hashish cmd/hashish sdk/extension examples/extensions
bash scripts/verify.sh
node --test test/integration/oauth.test.mjs
```

With [Z3 installed](docs/platforms.md#formal-verification), run `mise run verify` or the script above to prove the [decision functions](hashish/internal/contracts) used by the broker, security agent, orchestrator and their adapters. The proofs cover access, context budgets, case transitions, persistence, JSON validation, connector approval and transport routing. The [coverage table](docs/platforms.md#formal-verification) describes which facts the callers supply and which operations need integration tests.

The optional Linux integration test uses Node.js 24, curl, OpenSSL, `dbus-daemon` and GNOME Keyring. It starts a disposable keyring and loopback HTTPS provider to exercise the built binary, the example workers including a simulated local model, both transports, audit events, live binary replacement and active session revocation. The [CI matrix](.github/workflows/native.yml) covers native builds and V tests on Linux, macOS and Windows.

See the [solution architecture](docs/SAD.md), [technical architecture](docs/TAD.md), [workflow authoring guide](docs/workflows.md) and [activity analysis guide](docs/observability.md).
