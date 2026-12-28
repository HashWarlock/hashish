# Hashish · Technical architecture

## Build and operator checks

The mise manifest pins [[technology:vlang]]. A C compiler links the executable against the host's SQLite library with FTS5. The build embeds schemas, built-in security packs and the optional database adapter. See [platform setup](platforms.md) and [[rule:native-toolchain]] for toolchain requirements.

The CLI in `cmd/hashish` supports offline catalog checks, policy review and ruleset inspection. Operators run `hashish check` to detect catalog drift and `hashish review` to inspect the registry before pinning the approved digest. For example, `hashish rules inspect result` shows the checks for the output node of the bundled workflow.

## Verification boundary

The CLI, harness and native adapters call the same [pure V decisions](../hashish/internal/contracts) that run under `v verify`. Each caller extracts facts from its inputs and performs the permitted action. For example, a prepared write supplies the number of bound values and SQLite's transaction state before executing. It then checks the step and reset results, affected rows and commit status before reporting success.

Only [SQLite](../hashish/internal/sqlite), [ICU word segmentation](../hashish/internal/nativeicu), [file operations](../hashish/internal/nativefs), [Windows worker launch](../hashish/internal/nativeprocess), [system credential stores](../hashish/internal/keystore) and [legacy Windows DPAPI](../hashish/internal/dpapi) use direct C bindings. Their handles, buffers and platform calls stay inside those modules. JSON traversal, process management, TLS and driver execution remain integration boundaries. The [coverage table](platforms.md#formal-verification) lists the assumptions for each set of decisions.

## Policy and execution

[The domain guide](../hashish/README.md) maps the public V API to the modules and tests that implement it.

1. `validation.v` checks the catalog schemas. `graph.v` resolves local documents, decisions, pins, interface links and explicit references. The graph retains the deterministic identifiers described in [[ddr:0003-keep-catalog-hashes-stable]].
2. `broker.v` validates the registry, compiles directives and enforces agent grants. `skills.v` generates contracts for registered operations. `workflow_plan.v` checks the graph, dependencies and skill bindings. The security agent uses the selected packs and each node's declared outcome to generate [rules](security.md).
3. The CLI and stdio MCP server share the dispatcher. `oauth.v` uses device authorization and live UserInfo verification over HTTPS. `access.v` checks the user's agent grants and scopes activity reports. The MCP server binds its initial subject and rechecks identity and policy on subsequent tool calls.
4. `workflow.v` delegates read-only operations in dependency order. Each node must satisfy its generated rules before its result is available. The dedicated security gate checks context and directive requirements independently of the prompt budget. Output types and exit conditions also constrain release. See [[adr:0005-authenticated-workflows]].
5. `telemetry.v` records structured events in a separate SQLite log with a trace ID for each request. The engine propagates that trace through broker admission, workflow nodes, tool steps and connector calls. Scoped reports and Prometheus snapshots read the same history. Activity reports exclude request and response bodies. See [[document:docs/observability.md]] for investigation and log retention.

### Product maps

The [canvas server](../hashish/internal/canvas) serves embedded assets on loopback. The [V browser engine](../cmd/vroom_canvas) drives map gestures and layout, dashboard commands and read positions via [WebAssembly](vroom/dashboard.md#browser-code-in-v). The [private mark store](../hashish/internal/readmarks) advances a viewer’s position separately from the shared room. The engine rechecks each selected product through the authenticated dispatcher. The [discussion store](../hashish/internal/discussion) projects current, independently reviewed comments into context. The [product map](../hashish/internal/productmap) supplies authorized case records to the [knowledge index](../hashish/internal/knowledge). Prefix and facet filters run before the result limit. See [[adr:0009-review-product-discussion]].

The [layout store](../hashish/internal/layout) saves product positions and undirected connections in a separate SQLite database at the primary root. The engine derives the board key from the sorted, authorized product IDs. Each move or link edit changes one row. The board has no effect on evidence selection, workflow routes or decision digests.

### Workflow messages

The [routing module](../hashish/internal/routing) groups edges by source and keeps selected, inactive, delivered and completed nodes separate. [Messaging](../hashish/internal/messaging) creates an immutable JSON snapshot after source approval. The engine holds it in a per-run inbox, checks the receiving agent and skill, and removes it on delivery. The output can join alternatives only when one selected worker has succeeded in each group. See [[adr:0008-route-typed-workflow-messages]] and [[document:docs/workflows.md]].

### Extension execution

The broker compiles reviewed manifests into skill contracts. The engine checks identity and injects only the product ID for a connector or the caller’s aggregate metrics for an exporter. The extension module verifies executable identity, bounds worker I/O and validates replies. The process adapter owns pipes, OS handles and cleanup. A connector must pass normal catalog reconciliation. Workflow checks apply before downstream nodes receive any result. See [[adr:0007-broker-extension-workers]] and [[document:docs/extensions.md]].

## Storage and integrations

The [OAuth client](../hashish/internal/auth) verifies each session with the provider. Its only persistence adapter, `keystore.SessionStore`, uses Secret Service on Linux, Keychain on macOS and Credential Manager on Windows. Each user has one fixed session account. [Legacy session migration](authentication.md#upgrading-from-a-session-file) requires an empty native account, live identity verification and a successful read after writing the new credential. A store failure blocks access.

Windows limits a generic credential to 2,560 bytes. The adapter seals each replacement with AES-256-GCM using a fresh key and nonce. For larger sessions it stages the authenticated ciphertext in a second set of Credential Manager entries before replacing the primary entry containing the key, nonce and length. An interruption before replacement preserves the previous session. Logout deletes the primary entry first, then clears both sets of staged entries. All parts remain in Credential Manager.

`catalog.v` builds a temporary SQLite index and replaces the old snapshot after the transaction commits. It writes changed catalog metadata through a separate rename. A failure between renames requires another sync. Use one catalog writer per product. See [[adr:0001-local-memory]] for the original storage decision.

`harness.v` assembles a request-specific graph from verified files, active controls, permitted history and source evidence. `context.v` ranks evidence and pages large values by hash. `cases.v` serializes transitions in a separate SQLite log. These updates leave the catalog digest intact. See [[adr:0004-broker-harness-skills]].

`reconcile.v` compares catalog fields and emits stable work item IDs. Only authorized remote skills use `connectors.v` and the embedded Node.js driver program. Publication of the full catalog and stakeholder updates requires separate operator approval. See [[document:docs/connectors.md]] for the database schema and recovery steps.
