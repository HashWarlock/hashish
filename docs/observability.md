# Investigate harness activity and telemetry

Use `hashish activity` from the product directory after [signing in](authentication.md) and selecting an approved agent. Each protected request receives a trace ID. Follow that ID across the request, skills and workflow nodes to find which step took time or rejected the work.

## Inspect a Vroom

For a private V host, [trace a model turn through recovery](vroom/durable-telemetry.md#private-turns). The host decides which authorized collector receives the in-memory batches. The CLI reads the independent product audit history.

Run `hashish vroom stats` with the product's approved statistics skill. It reports storage for that product and timings for your own room operations. The `map.vroom.seen` action records timing and outcome for a personal read-position update. Telemetry excludes room IDs, revision numbers and text from that operation. Use **Metrics** in a room to see the same data. [Personal model usage](vroom/quality.md#personal-model-usage) separates accepted replies by provider and model. The `vroom.first_preview` timing includes only attempts that published a preview. The [measurement guide](vroom/quality.md) explains which events contribute to each percentile. Use the outer request trace to investigate admission failures or sign-in latency.

The [summary review](vroom/summaries.md) records `vroom.plan_summary` for selection, `vroom.draft_summary` for private draft requests and `vroom.compact` for publication. Queue inspection records `vroom.tasks`. These metrics omit transcript text, focus, summaries, plan hashes, task details and lease values.

Use `vroom.summary_inference` to count provider attempts. Each newly recorded [retry delay](vroom/summaries.md#retry-a-private-draft) adds one `vroom.summary_retry` success. An early replay returns the waiting receipt without adding a delay or provider attempt. The `vroom.cancel_summary` operation tracks cancellation requests. A completed replay adds no inference or usage. Only an accepted draft adds to personal token totals. These totals cannot establish how much a provider charged for interrupted calls.

For [deferred replies](vroom/deferred.md#abort-and-provider-cleanup), `vroom.poll` tracks a check of a pending job. Each attempted provider cancellation uses `vroom.cancel_deferred`. A worker retry uses `vroom.reconcile` through the local receipt check. One abort may cause several delivery attempts. A retry adds no model usage.

The operation `vroom.tool_discovery` tracks a model-requested tool search. The operation `vroom.tool_call` tracks an approved catalog read. Both include the local result checkpoint. The user's manual search has its own operation, `vroom.tool_search`.

For a [prompt with saved tools and search](vroom/tool-search.md#use-saved-tools-with-search), offering saved aliases produces no load event. A saved read followed by a search and a read of a new match contributes two `vroom.tool_call` operations and one `vroom.tool_discovery` operation. Together they use three calls from the same prompt limit.

When a user opts to [save matches](vroom/tool-search.md#save-matches-for-later), `vroom.tool_load` records one success per commit that adds names to their private selection. A batch of eight new names counts once. Misses, duplicates, completed replays and saves skipped after a manual edit add no load event. Discovery timing includes the save attempt, so avoid adding the two durations. These aggregate counters have no query, match or result labels.

## Read telemetry

```sh
hashish telemetry
hashish telemetry --trace 8b47b223-b39c-44be-ab5d-6675167fe82e
hashish telemetry --format prometheus
```

Use the trace ID from a workflow result or from `hashish activity`. The default JSON snapshot has a `summary` and a `categories` array. Each entry includes event, trace and outcome counts, `completed`, `meanDurationMs`, `maxDurationMs`, `durationSumMs` and `durationBucketsMs`. For example, the `50` bucket counts terminal actions that took at most 50 milliseconds. The final `+Inf` bucket equals `completed`. Started events never add a duration sample.

Both commands authenticate the current user and recheck the approved policy. They accept the same `--root`, `--policy`, `--trace` and `--user` filters. A trace ID alone grants no additional access. Telemetry covers all matching activity, including records from earlier versions, and has no detail limit. An unfiltered snapshot includes its own broker admission and start. Polling adds events even on an otherwise idle system. For a stable comparison use a completed trace.

| Category | What contributes to the counters |
| --- | --- |
| `auth`, `broker` | Authentication commands and admission decisions for signed-in requests |
| `cli`, `mcp` | Protected CLI operations and authenticated MCP connections, listings and calls |
| `map` | One trace per product connection, read, write or context request from [My Map](map.md). A layout edit checks each secondary product with `map.layout.check` before the primary runs `tool.map.layout` under `map.write`. Automatic refresh adds reads every 20 seconds while the tab is visible. Nested skills use the `tool` category. |
| `workflow`, `node`, `skill` | Workflow execution, structural nodes and skill calls including delegated workers |
| `edge` | Message creation, validation, authorization, routing and delivery, including failures and denials |
| `tool`, `connector` | Authorized tool steps, denied publications and nested driver pulls or publications |
| `extension` | Independent tool and exporter workers. A worker pull is counted under `connector`. The enclosing tool has its own event. |
| `policy`, `rule` | The policy applied to a workflow and the security agent's individual checks |
| `other` | [Revision spans](vroom/telemetry-link.md#trace-a-revision-request) from the map relay and product process, plus historical or unrecognized action prefixes |

Each event belongs to one category. Several categories can share a trace, so use the summary for distinct trace counts. A failed driver call can also fail its containing tool, skill and request. These counters measure operations at each layer. Use the activity log for the exact sequence and individual names. Offline catalog checks and policy inspection remain independent of sign-in and the activity database.

## Export a Prometheus snapshot

`hashish telemetry --format prometheus` writes Prometheus text to standard output. It opens no port and sends no data to an external service. A trusted operator can feed a successful snapshot to a collector. Keep each series tied to the same product and user scope. Rotate the snapshot only after a successful command so a provider outage cannot replace a valid report with an empty file.

| Metric | Meaning |
| --- | --- |
| `hashish_events_total`, `hashish_traces_total` | Recorded events and distinct traces for this scope |
| `hashish_action_starts_total` | Start events by category |
| `hashish_actions_total` | Terminal events by category and outcome |
| `hashish_action_duration_seconds` | Cumulative histogram with `_bucket`, `_sum` and `_count` series per category, in seconds |

Labels use the fixed category, outcome and histogram bounds. Metrics exclude principal IDs, agent and policy names, trace IDs, node names, inputs, returned records and credential values. Aggregates can still reveal usage patterns. Protect exported snapshots and account for counter resets when the activity database rotates.

## Read a trace

```sh
hashish activity --limit 20
hashish activity --trace 8b47b223-b39c-44be-ab5d-6675167fe82e --limit 100
```

Replace the example ID with an event’s `trace` value. Use `--root` and `--policy` for a different product or policy. The default limit is 50. The allowed range is 1 to 500.

By default, an assigned user sees only their own activity. A principal with `audit` set to `true` can inspect all activity under this product root. That includes denied requests and authentication failures. An auditor can add `--user` with the pseudonymous ID returned by `hashish whoami`, or use `--user anonymous` for events without a verified identity. Both filters can be used together. When a sign-in starts with an unknown identity and ends with a verified one, an auditor can use just the trace filter to see both events.

When a trace stops at a security check, identify the workflow and node, then inspect the [generated rules](security.md) using the same reviewed policy and pack versions. For example, `hashish rules inspect result` shows the checks for the `result` node. A node’s declared `outcome` identifies its intended result. An audit event’s `outcome` records whether execution started, succeeded, failed or was denied.

For a [routed workflow](workflows.md#route-a-message-to-one-worker), look for `edge.created`, `edge.validated`, `edge.authorized`, `edge.routed` and `edge.delivered` in sequence. One delivered message contributes five successful stage events. Count `edge.delivered` in activity to measure deliveries. Use the destination skill and rule events to check whether that worker succeeded.

The event's `node` field identifies the approved edge. If selection fails before an edge is chosen, `edge.failed` carries the source node ID. An invalid envelope or argument also produces `edge.failed`. A rejected delivery produces `edge.denied`. A broker or source rule denial can stop the run before any message exists. Branch names can reveal the decision, so give them non-sensitive IDs.

## Interpret the report

| JSON field | Meaning |
| --- | --- |
| `summary` | Event count, distinct traces, outcome counts and latency for the complete matching history |
| `actions` | The same statistics grouped by action |
| `events` | The newest matching events, ordered by descending sequence number |
| `truncated` | More records matched than the detail limit allowed |

Each event contains a sequence number, UTC timestamp, trace ID, user ID, agent, action, optional node name, outcome and elapsed milliseconds. The latest entry may be the start of the activity query itself. Its completion arrives after the read snapshot.

A `started` event records an attempt. A terminal event has outcome `success`, `failure` or `denied`. A denied operation can stop before its start event. An unmatched start can indicate work still in progress, an interruption or a failure to record completion. Check the actual case or destination before repeating a change.

Use `traces` to count distinct requests. One failed request may produce multiple failure events across its nodes and enclosing operation. `meanDurationMs` and `maxDurationMs` use only terminal events and report zero when none match. Compare per-action latencies for similar work. Parent and child timings overlap, so adding them would overcount elapsed time.

## Protect the log

The local SQLite log at `.hashstack/audit.sqlite` survives catalog sync and stays outside agent context. Users are identified by a SHA-256 digest of the authenticated issuer and subject. These stable identifiers still allow correlation and should be treated as personal data. The event schema excludes credentials, request arguments, retrieved documents, results and raw diagnostic messages. Keep policy names free of personal or secret data.

Use one trusted product directory per deployment. Restrict the directory and backups to the service account and authorized operators. On Unix, the writer uses mode `0600` on the database and rejects a group- or world-writable `.hashstack` directory. On Windows, configure directory ACLs before deployment. Filesystem access can bypass application permissions and change or delete logs.

Back up the log using SQLite's backup API or while all writers are stopped. Apply your organization's retention and access policies to exports and backups. Hashish stores events locally until an operator rotates the database. For centralized or tamper-resistant retention, forward approved events through a separately managed collector. The local sequence number can serve as a checkpoint within one database. Reset the checkpoint when rotating it.
