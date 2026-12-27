# Resume a private task group

Use a task group when one decision depends on several independent replies. The V host selects the tools, validates each message and controls when to resume. A private Chord store keeps the task inputs, pending messages and completed results across restarts.

## Run the Billing example

```sh
.tools/v/v -cc gcc run examples/vroom/task-session
```

The [public V example](../../examples/vroom/task-session/main.v) registers a review tool, accepts one boolean decision, closes the session and opens it again. A duplicate delivery leaves the original decision in place. A declined host timer falls back to a native wake. The example prints **Billing approved** and removes its private test directory.

## Try a two-part review

Run these commands in a shell with Hashish on the path. Keep the directory private. Use a new name for a new session. The first call declares two children and saves the gateway reply.

```sh
root=$(mktemp -d)
hashish vroom task-store create checks demo --root "$root" <<'JSON'
{"op":"start","requestId":"release","policy":"any","calls":[{"key":"api","tool":"research","match":"api-1","input":{"topic":"API"}},{"key":"gateway","tool":"research","match":"gateway-1","input":{"topic":"Gateway"}}]}
{"op":"event","match":"gateway-1","payload":{"text":"ready"}}
JSON
```

Restart in write mode. Retrying the same event returns `duplicate`. The first step reports `ended` with child 4 and leaves child 3 waiting. The second step completes the group. Read mode returns the same results in a new process.

```sh
hashish vroom task-store write checks demo --root "$root" <<'JSON'
{"op":"event","match":"gateway-1","payload":{"text":"ready"}}
{"op":"step","requestId":"release"}
{"op":"event","match":"api-1","payload":{"text":"approved"}}
{"op":"step","requestId":"release"}
JSON
hashish vroom task-store read checks demo --root "$root" <<'JSON'
{"op":"get","requestId":"release"}
{"op":"graph"}
JSON
```

```jsonl
{"result":{"id":2,"children":{"api":3,"gateway":4},"done":[4,3],"status":"terminal","results":{"api":"API: approved","gateway":"Gateway: ready"}}}
{"result":{"sequence":6,"tasks":[]}}
```

## Host contract

| Operation | Behavior |
| --- | --- |
| `start` | Reserve a parent and one to eight keyed children. The same request ID and plan return the current state. Changed plans, duplicate keys and reused matches fail. |
| `event` | Route one payload by its unique match. A known pending tool returns `invalid`, `delivered` or `duplicate`. An unknown route returns `not_found`. A terminal route returns `closed`. Malformed envelopes fail before delivery. |
| `step` | Run ready children of the selected group in declaration order. Commit the children and any parent checkpoint together. An idle step returns `null`. |
| `get` | Read the waiting set or the final results by key. The `done` array tracks completion as observed by the parent. |
| `graph` | Read the current sequence and active tasks. The graph omits inputs, routes, payloads and results. |

With `any`, the parent wakes with the completed subset and waits again for the remaining children. With `allSettled`, it waits until every child ends. A partial step can finish a child with `wake` set to `null`. A failed continuation leaves its whole step unpublished. A lost receipt can be resolved by reopening and calling `get` or retrying the event and step.

The CLI installs two [example tools](../../hashish/internal/durable/task_tools.v). `research` accepts `{"topic":"API"}` and waits for `{"text":"approved"}`. `build` accepts `{"ref":"main"}` and waits for `{"status":"passed","logUrl":"build-17"}`. A `failed` status returns a completed result with `isError` set. The examples handle data only. They never initiate builds or fetch URLs.

Register trusted, versioned `hashish.VroomTaskTool` values through `hashish.open_vroom_tasks`. Keep validation and completion deterministic and safe to repeat. A crash before commit can cause a callback to run again. Store external side effects separately with their own idempotency checks. Reopen with the same tool names, versions and signal definitions. Inconsistent records and missing tools fail closed.

Use `session.watch` on the writer to obtain a token and a snapshot. The callback sees committed graph changes, including child removal. A delivery alone advances storage without triggering a graph update. Call `session.detach(token)` or `session.close()` to stop. Callbacks run synchronously and should return errors on failure. Queue further work until the current call returns. Read handles keep their opening snapshot.

`hashish.vroom_host_timers` accepts a registration callback and an error reporter. Return a disarm function to accept a timer or an empty registration to decline. A failed or declined foreground timer falls back to the native timer and reports the first such failure per host. Background work may be declined. Calling `cancel()` wins only while the timer is pending. Timer handles are process-local. After restart the host reopens saved work and schedules its next step.

## Access and limits

* Treat the private root as the access boundary. The owner label identifies a store and supplies no authentication. Use a dedicated store for each owner. One writer holds a lease. Close it before reopening for writes.
* Authenticate the sender, check current authorization and bind the sender to its intended route in the host before calling `session.ingest` with only `match` and `payload`. Never give an external caller the administrative `exchange` interface. The module opens no network listener and grants no signed-in room access.
* A store holds at most 256 tasks including parents and completed children. The host may register up to 64 tools. Identifiers are 1–128 ASCII letters, digits or `._:-`. Individual JSON inputs, deliveries and results are bounded to 2,048 encoded bytes and 256 values. The example text fields allow up to 768 encoded bytes.
* This API supports a single parent level and writer-local observation. Signed-in rooms retain their [existing queue](signals.md). See [comparison coverage](comparisons.md) and [checks](quality.md#private-task-sessions).
