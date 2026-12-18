# Investigate harness activity

Use `hashish activity` from the product directory after [signing in](authentication.md) and selecting an approved agent. Each protected request receives a trace ID. Follow that ID across the request, skills and workflow nodes to find which step took time or rejected the work.

## Read a trace

```sh
hashish activity --limit 20
hashish activity --trace 8b47b223-b39c-44be-ab5d-6675167fe82e --limit 100
```

Replace the example ID with an event’s `trace` value. Use `--root` and `--policy` for a different product or policy. The default limit is 50. The allowed range is 1 to 500.

By default, an assigned user sees only their own activity. A principal with `audit` set to `true` can inspect all activity under this product root. That includes denied requests and authentication failures. An auditor can add `--user` with the pseudonymous ID returned by `hashish whoami`, or use `--user anonymous` for events without a verified identity. Both filters can be used together. When a sign-in starts with an unknown identity and ends with a verified one, an auditor can use just the trace filter to see both events.

When a trace stops at a security check, identify the workflow and node, then inspect the [generated rules](security.md) using the same reviewed policy and pack versions. For example, `hashish rules inspect result` shows the checks for the `result` node. A node’s declared `outcome` identifies its intended result. An audit event’s `outcome` records whether execution started, succeeded, failed or was denied.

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
