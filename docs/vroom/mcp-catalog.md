# External tools in a private Vroom

A private V host can discover tools on several MCP servers, search the approved tools and call one by its published name. Each call checks that the tool still has the same meaning and that its grant is current. A retired name cannot silently select a different server.

## Try a Billing review

Run the [offline example](../../examples/vroom/mcp-catalog/main.v) from the repository root with `v -cc gcc run examples/vroom/mcp-catalog`. Its synthetic server replaces the review tool after the first call. The second call using the original listing is refused. A fresh listing exposes the release tool.

```text
Billing  |  Review complete
Billing  |  Previous tool withdrawn
Billing  |  Release approved
```

The [two-server example](../../test/integration/mcp_catalog/main.v) also shows how to connect a replay-safe read to [private V turns](turns.md). Its [test host](../../test/integration/mcp-catalog.mjs) opens two temporary loopback listeners. Use the [test commands](quality.md#external-mcp-catalog) to run it.

## Bind the host

1. Authenticate the user. Create one catalog per product, principal and access scope. Pass the principal digest and reviewed `hashish.VroomMcpServer` entries to `hashish.open_vroom_mcp`. Give each connection an immutable ID, a name, an optional alias and an `exchange` callback.
2. Resolve permissions in the host's `authorize(principal, id, raw)` callback. An empty `raw` asks whether the principal may use this server. Any other value asks about that exact tool on that server. Check the current role or owner grant on each request. Keep the allowlist in trusted host code. The example uses synthetic grants.
3. Call `refresh()` before preparing an offer. It returns an opaque `revision` and an array of `tools`. Each entry carries a public name, namespace, description, input parameters and structured output schema. Treat peer descriptions and instructions as untrusted data. Review what can be shared with a model.
4. Call `search(revision, query, limit)` to rank candidates. Select an exact name from the current offer. Call `call(revision, name, arguments)` with a JSON object encoded as a string. The reply carries `output`, `isError` and `structuredOutput`. Inspect `isError` before using the answer.
5. Route a peer's `notifications/tools/list_changed` message to `notify(id, wire)`. A refresh, search or call holds one exclusive slot. A concurrent request fails immediately. A change notification or `close()` can interrupt that slot. Closing one handle retires every copy. The host closes the connections and creates a new catalog after reconnecting.

A catalog revision is local to an open handle. Reordering an identical list keeps the revision. Changes to public definitions or private routing replace it. Search and execution both relist all eligible servers to catch missed notifications. A failed listing clears the offer, including partially read pages. After a refusal, obtain a new listing and review the new offer before issuing a fresh request. A lost reply can follow an actual effect on the server. Reconcile the outcome before any retry. Only bind replay-safe operations to durable steps.

## Transport and limits

The host pins the authenticated transport, validates the server, enforces deadlines and bounds response bytes. Keep credentials in the system keystore. Endpoints, executables, headers and credentials stay outside tool arguments and model messages. Each exchange sends one JSON-RPC 2.0 message and returns its matching response, or an empty string for the initialized notification. The V client handles initialization, pagination and dispatch. It accepts protocol versions 2025-11-25, 2025-06-18, 2025-03-26 and 2024-11-05.

| Limit | Value |
| --- | --- |
| Registered servers | 16 |
| Pages per server | 16 |
| Listed tools including filtered entries | 256 total |
| Reply or argument bytes | 256 KiB |
| Cumulative listing replies | 1 MiB |
| Published declaration bytes | 4 MiB |
| Public name | 64 ASCII characters |

The last authorized registration with a shared label gets the unsuffixed namespace. Earlier ones add a stable suffix derived from the server ID. If two raw names normalize to one public name, both receive suffixes. A residual collision refuses the listing.

The client preserves nested schema references for discovery. Calls require object arguments, supported object schemas, text blocks and optional structured objects. The [schema checks](../../hashish/internal/durable/document_definition.v) support typed object properties, required fields, arrays, string enums and bounded values. Unsupported constraints, including references, stop execution before dispatch. The client strips peer metadata and checks for credential markers. The native host remains responsible for data classification and redaction.

This interface is for trusted native V callers. Automatic server startup, browser configuration, reconnect subscriptions, multimedia blocks and arbitrary code execution remain outside it. The existing inbound Hashish MCP service has its own broker grants.
