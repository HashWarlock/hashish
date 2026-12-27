# Extend Hashish with a V worker

Teams can ship a tool, a source connector or a telemetry formatter as an independent executable. The [V SDK](../sdk/extension) uses the V standard library. Hashish can run new workers without a rebuild. Agent assignments, skills, workflow nodes and security controls remain reviewed policy. Start with the [runnable Dispatch example](../examples/extensions/README.md).

## Choose the boundary

| Change | Implementation | Authority |
| --- | --- | --- |
| Tool | A typed V handler receives exactly the skill arguments. | One step named `ext.<id>`. |
| Source connector | A worker receives `{"productId":"dispatch"}` and returns an object containing a `records` array in the [source record format](connectors.md). | Two steps, the worker followed by `catalog.review`. Both tools must be permitted. The engine validates and reconciles up to 100 records and returns its own review with the worker name as backend. No publication or database credentials. |
| Telemetry exporter | A worker receives `{"metrics": ...}` with the signed-in user's [aggregate snapshot](observability.md), even for an auditor. It returns a typed report. | A single approved skill with empty arguments. No choice of user, raw events or collector address. |
| Agent and skill | Add an agent with its skill grants and register the skill's fixed steps. | A user needs an agent assignment. The master may invoke any registered skill subject to directives and workflow-only access. |
| Workflow step | Bind a worker skill to an `agent` node, select upstream fields, define its outcome and add matching controls. | The orchestrator enforces the context and security gates, typed outputs, outcome rules and exit criteria. Workers cannot define a new gate or change the graph. |
| Domain | Keep domain decisions in a V module and call them from a thin worker. | The module runs inside the reviewed executable. The [routing decision](../examples/extensions/new-domain/routing/routing.v) has its own V proof. |

## Write the implementation

Use the [score tool](../examples/extensions/custom-tool/main.v) as a minimal starting point. In a separate V project, copy the SDK under `sdk/extension`, keep its revision under review and define required input fields, the result type and a handler. Validate business constraints inside the handler. The SDK checks the request envelope and calls the handler once.

```v
module main

import sdk.extension

struct Ticket {
    priority i64 @[required]
}

struct Score {
    urgent bool
}

fn score(ticket Ticket) !Score {
    if ticket.priority < 1 || ticket.priority > 5 {
        return error('Expected priority from 1 to 5')
    }
    return Score{ urgent: ticket.priority >= 4 }
}

fn main() {
    extension.serve[Ticket, Score](.tool, 'ext.score', score) or { exit(1) }
}
```

Build for the target OS and CPU, test the standalone executable and review its dependencies. Install it under its exact registry name in a trusted directory outside the product. On Windows append `.exe` to the filename only. Compute the SHA-256 digest of the installed bytes with `sha256sum`, `shasum -a 256` or PowerShell `Get-FileHash`.

## Register and approve

Merge these entries into a [registry](../schemas/harness.schema.json), preserving existing grants and controls. Replace the digest placeholder with `sha256:` and the 64 lowercase hex digits. The [example registry fragment](../examples/extensions/custom-skill/registry.json) shows all three kinds.

```json
{
  "extensions": {
    "ext.score": {
      "protocol": 1,
      "kind": "tool",
      "digest": "sha256:<reviewed binary digest>",
      "input": { "priority": "integer" },
      "output": { "urgent": "boolean" }
    }
  },
  "tools": ["ext.score"],
  "toolchains": ["v-native", "extension-v1"],
  "skills": {
    "score": { "description": "Classify a delivery exception.", "steps": ["ext.score"] }
  },
  "agents": { "dispatcher": ["score"] }
}
```

- Register at most 64 workers. Each name starts with `ext.` followed by a lowercase letter and up to 47 lowercase letters, digits, underscores or hyphens. A manifest accepts no path, executable arguments, environment overrides or backend.
- Declare up to 32 required inputs and 1–32 required outputs. Names start with an ASCII letter and may contain letters, numbers, underscores and hyphens up to 64 characters. The types are `string`, `boolean`, `integer`, `array` and `object`. Integers must be within ±9,007,199,254,740,991. Additional top-level fields fail validation. Validate nested content in the handler and apply workflow checks to sensitive results.
- A connector must declare `"input": {}` and `"output": {"records":"array"}`. An exporter also declares empty input. Their runtime inputs come from the engine. No worker can be composed with a write, a backend override or a second worker in one skill. Use separate nodes in a workflow to chain operations.
- Apply directives to names such as `ext.score`. A directive denial overrides every grant. Assign `workflowOnly: true` to users who must traverse the security and exit checks. Direct skill grants allow calling the worker outside the graph.
- Set `HASHISH_EXTENSIONS_DIR` to the absolute installation directory in the trusted launcher. Inspect `hashish review` and `hashish rules <workflow> <node>`. Review is offline and never executes a worker or verifies installed bytes. Verify the artifact against your independent build or release record before setting `HASHSTACK_POLICY_SHA256` to the reviewed approval digest.
- Every protected call checks identity and policy. Immediately before launch the host checks the worker file and its digest. A replacement binary requires a new manifest digest and approval. A changed policy invalidates old launcher pins, including live MCP sessions. Remove revoked files from service and restart affected launchers.

## Protocol 1

One process handles one request. Hashish supplies a compact UTF-8 JSON object, LF and EOF on standard input. The worker returns one final UTF-8 JSON object on standard output and exits with status zero. Only model workers may emit the progress records described below. Use unique keys. This pair illustrates a call and its response.

```json
{"protocol":1,"kind":"tool","name":"ext.score","input":{"priority":5}}
```

```json
{"protocol":1,"name":"ext.score","output":{"urgent":true}}
```

Each request body, stdout and stderr is independently limited to 65,536 bytes. The launch and exchange budget is five seconds for direct calls. An approved [Vroom generation](../examples/vroom/README.md) with an active task lease has a 60-second budget for its model worker. The frame limits still apply. Hashish rejects mismatched names, versions, fields or types, nonzero exits and oversized responses. Diagnostics stay out of public errors. Agent results are subject to [node rules](security.md) before they can feed downstream steps. Check `hashish activity --trace <id>` for the delegated actor and step. Metrics use fixed categories such as `extension` and `connector`.

### Model completion

The `ext.model-*` prefix requires a model tool with the closed request and reply shapes. An operator can approve an additional `stopReason` output, an optional `contextWindow` token count and a fixed `maxOutputTokens` declaration for workers reporting the stop reason. Each changes the registry fingerprint. See [completion signals](vroom/completions.md) for the upgrade order, limits and zero-output receipts.

### Model selection

The default request has exactly `requestId`, `prompt` and `context`. To let a single worker serve several models, register `modelIds` on the model extension and add the required string field `modelId` to its input. See the [two-model policy](../examples/vroom/model-choices.json). Register 1–32 distinct, case-sensitive ASCII labels of 1–128 bytes. The first character must be alphanumeric. The remaining characters may also include `_`, `-`, `.`, `/`, `:` and `@`. Granting the skill allows all listed IDs. Use separate skills and workers for different access policies. Model labels are shared metadata. Never use credentials as IDs.

A direct tool call and a Vroom generation must name exactly one listed ID. The broker publishes this list as the direct tool’s `modelId` enum. A legacy tool still rejects extra input. The reviewed binary should independently restrict IDs to its installed models. Keep endpoints, executables, budgets and credentials under operator control.

For models with reasoning controls, add `thinkingLevels` alongside `modelIds`. Map every listed ID to a nonempty ordered subset of `off`, `minimal`, `low`, `medium`, `high`, `xhigh`, `max`. Each value appears at most once. Declare one extra string field, `thinkingLevel`, in the worker input. A model that only runs with thinking off uses `["off"]`. A worker without the registry entry receives no level.

[Room settings and generation](durable.md#shared-model-provider) carry the requested and effective levels. The broker checks both against the current offer. A direct worker call must supply a single supported effective `thinkingLevel`. An inference worker receives only the effective value. Provider-specific response fields must stay outside public text, stored previews and telemetry. Only use providers that separate private fields from their final answer. The local example checks known tags but cannot detect arbitrary prose that a provider sends as public text.

Every preview and the final reply must echo the requested ID in `model`. A deferred worker must associate that ID with the host’s request UUID when starting work. The SDK accepts a four-field start with a required `modelId` string or a five-field start that also includes the effective `thinkingLevel`. Poll and cancel frames retain the single UUID field. The host verifies the expected model again before releasing text or recording usage.

### Deferred model replies

A reviewed `maxPolls` limit from 1 through 256 enables [deferred replies](vroom/deferred.md). Include a retry policy even when retries are disabled. The host restricts this interface to leased Vroom generations. Initial requests include a host-issued request UUID. By default later polls carry only this UUID. An approved [private provider job](vroom/deferred.md#private-provider-jobs) also receives the job handle over a pipe. Set `cancelDeferred` to `true` to approve a separate five-second cancellation exchange after local settlement. See the [V example](../examples/extensions/deferred-model/README.md).

### Model progress

An approved `ext.model-*` tool with the exact Vroom model interface can use [`extension.preview`](../sdk/extension/preview.v) before returning its usual reply. Each record starts with byte `0x1e`, followed by one compact JSON object and LF. For example, the object for a single increment could be

```json
{"protocol":1,"name":"ext.model-local","model":"qwen3:0.6b","delta":"Parcel Support"}
```

Send each new piece once. The launcher accepts up to 300 nonempty UTF-8 increments, a combined 4,096 text bytes and one stable model name. All increments and the final reply together must fit the original 65,536-byte stdout limit. The final text must start with all the increments in order. Only a leased [Vroom turn](durable.md#streaming-text) can publish a prefix. Direct calls validate the same frames and return only the final result. Existing single-response workers need no changes.

## Model failures

An operator can add `"retry":{"enabled":true,"maxRetries":3,"baseDelayMs":2000,"maxAgentDelayMs":60000}` to the registered model extension. All four fields are required together. The retry count must be 0–8. Both delays must be whole milliseconds from 1 to 600,000. Each consecutive delay doubles up to `maxAgentDelayMs`. The manifest requires the exact model tool interface. Policy review covers changes to this budget and rejects duplicate keys anywhere in the registry. Users cannot override it in a prompt or task submission.

[Private summary drafts](vroom/summaries.md#retry-a-private-draft) use this budget only when the caller opts in. The review exposes the approved limits in `draftRetry`. The host stores the deadline and waits for the same request to return. It starts no background worker for drafts.

A worker that cannot return a reply can end its output with one of these protocol records. Send one record, with no other fields or diagnostic text.

```json
{"protocol":1,"name":"ext.model-local","failure":{"httpStatus":503}}
```

```json
{"protocol":1,"name":"ext.model-local","failure":{"httpStatus":429,"providerLimit":true}}
```

```json
{"protocol":1,"name":"ext.model-local","failure":{"interrupted":true}}
```

```json
{"protocol":1,"name":"ext.model-local","failure":{"httpStatus":400,"contextOverflow":true}}
```

A complete diagnostic identifying an oversized context can set `contextOverflow: true` on 400, 413 or an otherwise retryable status. The worker must omit `providerLimit` in this frame. Billing and quota signals take precedence. Without positive evidence, even a 413 is insufficient. The host suppresses status-based retries and can offer [a separate review](vroom/summaries.md#recover-a-rejected-prompt). The typed signal cannot grant access or trigger a model call.

Report a status from 400 through 599 only before sending any increments. Use `providerLimit` only with a status eligible for retry, and only with the boolean value `true`. The flag suppresses a retry for a quota, billing or context limit. It cannot enable one. The host rejects extra fields, duplicate keys and any combination of an interruption with a status or a limit. Existing workers can still send just a status.

A worker can add one positive integer `retryAfterMs` from 1 to 60,000 to an otherwise retryable HTTP status. It cannot mix that field with any flag or an interruption. Duplicate, extra, fractional and out-of-range values are rejected. The [host policy](durable.md#provider-retry-delays) remains authoritative.

```json
{"protocol":1,"name":"ext.model-local","failure":{"httpStatus":429,"retryAfterMs":2750}}
```

Upgrade the host before the worker. Rebuild and approve the new worker digest. Earlier hosts reject the new two-field failure record. The flag crosses the worker pipe and stays out of task history and telemetry.

An interrupted stream can follow increments. The [V SDK](../sdk/extension/README.md) constructs these records. The [host](durable.md#model-retry-policy) classifies failures, schedules eligible attempts and records a bounded reason and the effective wait. Provider bodies, raw headers and credentials stay outside the protocol.

## Installation and trust

**Install trusted code only.** A worker has the launcher's OS privileges. The broker restricts dispatch and data supplied by the harness. It cannot prevent native code from reading accessible files, writing to services or using the network. Review workers for read-only behavior, use a dedicated low-privilege account, restrict filesystem and network access, and do not launch descendants. Use a separate sandbox when stronger isolation is required.

Keep the installation, its ancestors, libraries and temporary directory under operator control. The digest covers only the worker file. Keep deployments stable between checking and launching it. Use regular, single-link executables up to 64 MiB. Symlinks for the worker or its directory are refused. On Unix the directory and file must belong to root or the effective user with no group or world write access. Privileged executable bits are forbidden. On Windows restrict access with ACLs.

The host uses the worker directory as its working directory, supplies no command arguments and passes a minimal environment without OAuth tokens, policy pins or connection strings. Private job polls and cancellations receive stdin through an anonymous pipe. For other calls, the host stages stdin in an exclusively created temporary file and removes it after the call. Protect the OS temporary directory and account for leftover files after a crash. Never put credentials in skill arguments or worker results.
