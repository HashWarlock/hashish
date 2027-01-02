# Working on Hashish

[api.v](api.v) is the public V entry point. Import `hashish` from applications. Implementation code lives in [internal](internal) with its tests. Each directory is a V module. Keep exported names inside those modules limited to what other domains need.

## Find the owning module

| Change | Start here |
| --- | --- |
| Authentication, OAuth device flow and legacy session migration | [auth](internal/auth) |
| Per-user OAuth and integration credentials in Secret Service, Keychain or Credential Manager | [keystore](internal/keystore) |
| Capability grants, skill definitions and directive compilation | [broker](internal/broker) |
| Deferred tool search, schema indexing, multilingual ranking and offer order | [toolsearch](internal/toolsearch), [system ICU adapter](internal/nativeicu) |
| Embedded browser canvas and loopback HTTP admission | [canvas](internal/canvas) |
| Shared product positions and undirected connections | [layout](internal/layout) |
| Revision-bound comments, replies, reviews and context projection | [discussion](internal/discussion) |
| Semantic paths, compressed tree, revision digests and facet filters | [knowledge](internal/knowledge) |
| Product map snapshots and portfolio assembly | [productmap](internal/productmap) |
| Product files, graph construction, scaffolding and toolchain pins | [catalog](internal/catalog) |
| MongoDB and Neo4j driver requests, reconciliation and stakeholder routing | [connectors](internal/connectors) |
| Context queries, paging, evidence selection and packet budgets | [context](internal/context) |
| Sign-in, role invitations, request handling, tool dispatch, workflow execution and approval | [engine](internal/engine) |
| Worker declarations, request and reply validation, digest checks and execution limits | [extensions](internal/extensions) |
| GitHub API, CLI credentials and repository seeding | [github](internal/github) |
| Inbound JSON-RPC, protocol negotiation and stdio framing | [mcp](internal/mcp) |
| Approved persistent plugin processes, address ownership and call authorization | [pluginworker](internal/pluginworker) and [V worker SDK](../sdk/worker) |
| Private outbound MCP connections, product grants and session handling | [mcpclient](internal/mcpclient) |
| Model image preparation, orientation, sizing, conversion and tool output | [roomimages](internal/roomimages) |
| Authorized workspace files and read-only Git reviews | [roomfiles](internal/roomfiles), [roomgit](internal/roomgit) |
| Composer permissions, mention expansion, durable message delivery and retries | [roommentions](internal/roommentions) and [file example](../examples/vroom/workspace) |
| Vroom conversation storage, shared memory handles, live JSONL journals, offline recovery and checkpoints | [durable](internal/durable) |
| Case history, messages, decisions and observations | [memory](internal/memory) |
| Typed workflow messages, immutable payloads and envelope validation | [messaging](internal/messaging) |
| Ordered edge selection, delivery tracking and branch completion | [routing](internal/routing) |
| Graph types, canonical JSON, identifiers and digest helpers | [model](internal/model) |
| Schema validation and required field evaluation | [schema](internal/schema) |
| Security packs, outcome checks and node rulesets | [security](internal/security) |
| Local paths, file publication, owner grants and invitations, index rebuilds and full-text search | [storage](internal/storage) |
| Audit events, request traces, metrics and Prometheus rendering | [telemetry](internal/telemetry) |
| Workflow planning, value selection and exit criteria | [workflow](internal/workflow) |
| Pure decisions proved with V and Z3, grouped by domain | [contracts](internal/contracts) |
| Native adapters for [worker processes](internal/nativeprocess), SQLite, files and legacy Windows session decryption | [sqlite](internal/sqlite), [nativefs](internal/nativefs), [dpapi](internal/dpapi) |

For a new operation that can run as an independent executable, start with the [worker SDK](../sdk/extension) and [extension examples](../examples/extensions). Keep application-specific business logic in the worker. Use the internal modules for changes to Hashish itself.

## Make a change

1. Start at the public function in [api.v](api.v) or the argument parser in [cmd/hashish](../cmd/hashish). The [engine](internal/engine) coordinates requests that touch multiple domains. For example, `engine/access.v` authenticates and scopes a telemetry request before `telemetry/metrics.v` reads a snapshot.
2. Keep domain logic in its owning module. Put verifiable decisions in the matching [contracts](internal/contracts) file and exercise them from production. Keep raw I/O and interpretation of external data at the boundary. A new dependency between domains requires an explicit entry in [the import check](../scripts/check-boundaries.awk).
3. Put focused `*_test.v` files beside the implementation. Use engine tests for multi-domain behavior and [the loopback test](../test/integration/oauth.test.mjs) for the signed-in CLI and MCP server.
4. Run the relevant checks from the repository root after [compiler setup](../docs/platforms.md). For a telemetry change, start with the first command.

```sh
.tools/v/v -cc gcc test hashish/internal/telemetry
.tools/v/v -cc gcc test hashish cmd/hashish sdk/extension examples/extensions
bash scripts/verify.sh
```

Use the compiler for your [platform](../docs/platforms.md). The verification script checks source boundaries and runs the entire proof module. After editing indexed documentation, rebuild the catalog with `bin/hashish sync` and check the resulting diff.
