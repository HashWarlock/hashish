# Deferred model replies

A model worker can ask Vroom to check an existing job later. Vroom saves the deadline, releases the lease and lets the worker exit. The next authorized runner can resume the job after a restart. Only an accepted final answer contributes model usage.

The [V example](../../examples/extensions/deferred-model/README.md) uses synthetic data. It requests a two-second delay, returns a fixed answer on every valid poll and acknowledges cancellation without contacting a provider. It starts no background service and needs no model credentials.

## Enable one product

**Upgrade every reader and runner of the shared store first.** Older builds can expose private job IDs and misinterpret a pending generation without a retry deadline. To roll back, stop new submissions and have each owner finish or abort all poll-enabled jobs with the current build. Allow any pending cancellation to finish with the original approved worker. Confirm outstanding jobs with the provider before removing the settings or changing the policy.

Build from the repository root with the [pinned V toolchain](../platforms.md). This Linux example stages a private test installation.

```sh
HASHISH_EXTENSIONS_DIR="$(mktemp -d)" || exit 1
export HASHISH_EXTENSIONS_DIR
.tools/v/v -cc gcc -o "$HASHISH_EXTENSIONS_DIR/ext.model-wait" examples/extensions/deferred-model
chmod 700 "$HASHISH_EXTENSIONS_DIR/ext.model-wait"
sha256sum "$HASHISH_EXTENSIONS_DIR/ext.model-wait"
```

On macOS use `-cc clang` and `shasum -a 256`. On Windows use `.tools\v\v.exe`, GCC, a private directory, the filename `ext.model-wait.exe` and `Get-FileHash -Algorithm SHA256`. For continued use, configure the trusted launcher with a persistent absolute installation directory. Follow the [worker installation checks](../extensions.md#installation-and-trust).

1. Merge the [registry fragment](../../examples/vroom/deferred-model.json) into the product policy. Preserve existing grants and principal restrictions. Set `digest` to `sha256:` followed by the 64 lowercase hex digits of the reviewed executable's digest.
2. Grant `local_wait` and `vroom_generate` to the intended direct agent, together with the [room and context prerequisites](README.md#cli-and-broker). The host restricts this worker to leased Vroom generations. Direct tool calls are rejected.
3. Run `hashish review` in the product, check the grants and configure `HASHSTACK_AGENT` and `HASHSTACK_POLICY_SHA256` in the launcher. [Sign in](README.md#launch-from-a-product) as the approved principal. Changes to the executable, permissions or limits require a new review.

### Policy limits

Set these fields on `extensions.ext.model-wait` in the reviewed policy. Generation requests cannot override them.

| Field | Meaning |
|---|---|
| `maxPolls` | Opts into polling. Choose an integer from 1 through 256. The example allows four poll claims across all attempts. The initial start consumes no poll. |
| `retry` | Required with `maxPolls`, even when `enabled` is false. The [retry policy](../extensions.md#model-failures) allows 0–8 retries. The example allows two, with delays of 2 and 4 seconds. |
| `deferredApi` | Optional API name for [private provider jobs](#private-provider-jobs). Requires `maxPolls` and explicit `modelIds`. Use 1–48 lowercase letters, digits, underscores or hyphens, starting with a letter. |
| `cancelDeferred` | Optional boolean requiring `maxPolls`. The example enables cancellation with `true`. Omitting the field or using `false` keeps cancellation local. |

## Run a turn

From the enrolled product, run `hashish vroom create "Asynchronous review"`. Save `generate.json` with the returned room ID, its current revision and a fresh lowercase UUID. Room readers can see the prompt and accepted text.

```json
{
  "id": "918608ee-9c48-48ab-87f9-57ad5c661228",
  "revision": 1,
  "requestId": "db6b8f80-6796-4186-9567-83d7d5433bcc",
  "provider": "local_wait",
  "prompt": "Review the shipping plan."
}
```

Submit once, then run the task as the same signed-in user and agent. Replace the sample IDs with the room ID and returned `taskId`.

```sh
hashish vroom generate generate.json
hashish vroom run 918608ee-9c48-48ab-87f9-57ad5c661228 db6b8f80-6796-4186-9567-83d7d5433bcc
hashish vroom tasks 918608ee-9c48-48ab-87f9-57ad5c661228
```

The first run records a `deferred` entry. The [task graph](task-graph.md) shows `sleeping` with `pollAt` in Unix milliseconds. The room task is `pending` with `attempt` 1 and `deferred.count` 0. At or after `pollAt`, run the same task again.

```sh
hashish vroom run 918608ee-9c48-48ab-87f9-57ad5c661228 db6b8f80-6796-4186-9567-83d7d5433bcc
hashish vroom show 918608ee-9c48-48ab-87f9-57ad5c661228
hashish vroom stats
```

The example commits `Deferred review complete.` on attempt 1, with 10 input tokens and 3 output tokens. The finished task leaves the graph. Reopening it returns the saved result. A [follow-up](inbox.md#queue-a-follow-up) waits for a committed answer with text.

For a queue, `hashish vroom drain` checks up to eight eligible tasks once and reports `deferred` when a run saves another wait. Early scans skip sleeping work. Use `hashish vroom worker` in the foreground or [enable the dashboard supervisor](workers.md#run-work-from-the-browser) to keep scanning. A deadline makes a task eligible. It cannot start a process by itself.

## Polling, retries and identity

Each poll gets a fresh 90-second lease and spends one poll claim, even if interrupted. An ordinary poll keeps the current attempt number. If an eligible failure schedules a [retry](../durable.md#model-retry-policy), the graph shows `retryAt` in place of `pollAt`. The next retry claim increments the attempt and polls the same job. Another deferral after the last allowed poll ends the task with `poll_limit`. A final answer on the last poll can still succeed.

The client's `requestId` becomes the room task ID. At first claim the host creates a separate random `providerRequestId` for the worker. Starts, retries, polls and cancellation for this job reuse that UUID. Before a deferral is recorded, retrying a start can resend the original prompt and context. Make starts idempotent.

Keep the provider UUID private. It identifies work and grants no authority. The host omits it from ordinary room reads and task graphs and removes it from current task state on settlement. Trusted database history and backups can retain earlier versions. Protect those stores and keep provider credentials in the system keystore.

Pi’s [DeferredHandle](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/ai/src/types.ts#L571) can carry provider tokens and conversion data. By default the adapter maintains the mapping from host UUID to provider job. To keep that mapping in the host OS keystore, enable the following option.

## Private provider jobs

Set `deferredApi` on a reviewed model worker with a named model. Build the worker with [serve_deferred_job](../../sdk/extension/README.md#private-job-handles). Review the updated digest and policy. Run every poll or cancellation under the submitting OS account with its original unlocked keystore. On Linux this requires Secret Service and a libc supporting spawn-time directory and descriptor isolation.

The worker returns a job token, API, model ID, expiry and the exact conversion data needed to interpret the response. Each wait gets a fresh slot in Secret Service, Keychain or Windows Credential Manager. Only the slot ID and scheduling information enter the private task checkpoint. The host binds the slot to the product, room, actor, policy digest, provider, model, task and host request ID. Room reads, task graphs and transcript exports omit the slot and its contents.

The host checks the original authorization and the keystore before claiming a poll. A missing item, a different OS login or an expired token blocks release. The poll count stays unchanged when admission fails. After a claim the host repeats the check before dispatch. A private poll or cancel uses an anonymous pipe with a 4,096-byte limit including the newline. Provider secrets never enter worker arguments, the environment or a staged input file. Never use a job token as a substitute for authentication.

A replacement retires the old slot only after a successful commit. A cancelled task keeps its handle until a current delivery receives a valid acknowledgement. A late reply or stale acknowledgement cannot erase it. Local-only aborts and settled tasks without outstanding cleanup release their slots. The keystore and SQLite have separate transactions. A crash between writes or a locked vault during cleanup can leave an unused item with an account name starting with `deferred-v1-` followed by a digest. Keep the original store available for recovery. The host has no plaintext fallback. Expired jobs and lost keystores require checking provider status directly before starting another job.

The host rechecks the submitting identity, current grants, approved provider, policy and context before polling and before publishing. A changed policy or evidence digest can prevent the job from continuing. The worker receives no new conversation content on a poll.

**Provider selection survives restart.** A signed-in queue scan matches the saved provider, model, thinking settings and policy digest. The host revalidates the choice and context before it spends a poll or retry. Another provider offering the same model cannot take the job. Pi ends a poll with `no_model` when its model is missing. Vroom leaves the request in place while approval is missing. Restore the original reviewed configuration and access to resume, or abort locally and check the provider directly.

## Abort and provider cleanup

While a job is pending or running, select **Abort** or use `hashish vroom write abort.json`. Use the latest room revision, the existing task ID and a fresh request UUID for the abort itself.

```json
{
  "action": "abort",
  "id": "918608ee-9c48-48ab-87f9-57ad5c661228",
  "revision": 4,
  "requestId": "b0432d03-acf6-47a1-bcf4-3fb11cb72ba3",
  "taskId": "db6b8f80-6796-4186-9567-83d7d5433bcc"
}
```

**An abort is final in the room.** A late answer cannot publish or add usage. If a saved job has `cancelDeferred` enabled under its original approved policy, the same transaction records a private cancellation request. This also applies to terminal failures with reason `interrupted` or `poll_limit`. The request points to the saved revision. It contains no prompt, token or copy of the provider UUID.

The writer attempts delivery after commit. A crash before that attempt leaves the request immediately available. A lost acknowledgement or a failed attempt leaves a 30-second reservation. Further attempts reserve the job for five minutes each. Only a valid reply for the current reservation can retire it. Replaying an abort receipt never invokes the worker.

**To resume cleanup**, sign in as the original user and agent under the same approved policy. Run `hashish vroom drain` when due or keep a [worker](workers.md) active. One of the eight slots per pass can retry a cancellation. The host checks the terminal record, identity, grants, context and worker approval before each five-second exchange. A successful retry adds `cancelled` to the drain report. It leaves room history and token counts unchanged.

Delivery can repeat with the original UUID. Make cancellation idempotent and acknowledge a job already stopped. A provider may continue work or charges until it processes the request. Cleanup can stall indefinitely if workers stop, access is revoked or the adapter is unavailable. If the original approval is gone, verify the job directly with the provider.

## Worker protocol

Use the [V SDK](../../sdk/extension/README.md#deferring-a-model-answer) from the reviewed source revision. The example uses V 0.5.3 at `396bde5`. All three SDK interfaces use the `extension-v1` toolchain and protocol 1.

| SDK entry point | Accepted requests |
|---|---|
| `serve` | Ordinary input only |
| `serve_deferred` | Start and poll |
| `serve_deferred_with_cancel` | Start, poll and cancel by UUID |
| `serve_deferred_job` | Start, poll and cancel with a private handle |

Each invocation reads one newline-terminated JSON object followed by EOF. Each body is bounded to 65,536 bytes. Start `input` contains `requestId`, `prompt` and `context`. The host sends a separate frame to poll an existing request.

```json
{"protocol":1,"kind":"tool","name":"ext.model-wait","poll":{"requestId":"d7f72a44-a6f0-4c0b-a7e8-ac25c182d0c6"}}
```

A cancellation uses `cancel` in place of `poll`. The default controls accept only the host-issued UUID. A worker with `deferredApi` also requires a matching `handle` in both controls. Duplicate keys, mixed request types and extra control data fail validation.

Start or poll can return a [model answer](completions.md), a [typed failure](../extensions.md#model-failures) or a pending result. Return `extension.model_deferred(2000)` to emit this frame.

```json
{"protocol":1,"name":"ext.model-wait","deferred":{"pollAfterMs":2000}}
```

Use `extension.model_deferred(none)` to emit an empty `deferred` object and request the 5,000 ms default. Explicit delays range from 0 to 600,000 whole milliseconds. For consecutive deferrals, the new deadline is at least one millisecond after the previous deadline, even if the clock moves backward. A worker cannot defer after sending a preview. When `fn cancel(request_id string) !` succeeds, the SDK sends only `protocol`, `name` and `cancelled` set to `true`. See the [complete frame examples](../../examples/extensions/deferred-model/README.md).

## Observe and verify

Open **Metrics** or run `hashish vroom stats` to compare `vroom.inference`, `vroom.poll` and `vroom.cancel_deferred` counts and durations. The `vroom.reconcile` operation measures a worker retry through acknowledgement. [Phase telemetry](durable-telemetry.md#personal-phase-telemetry) records `sleeping` for scheduled waits. The usage meter counts accepted answers once. A successful poll can request another wait.

The [pinned Pi comparison](../../scripts/vroom-deferred-conformance.mjs) covers 56 poll schedules, 28 interruptions, six cancellation cases and four provider restarts with a simulated provider. Run these checks from the repository root with Node 24, the pinned V compiler and a local Pi checkout containing the [reference revision](upstream.json).

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-deferred-conformance.mjs ../pi --check
.tools/v/v -cc gcc test sdk/extension examples/extensions/deferred-model
.tools/v/v -cc gcc hashish/internal/durable/deferred_test.v
HASHISH_DELIVERY_BENCH=1 .tools/v/v -cc gcc hashish/internal/chord/delivery_test.v
bash scripts/verify.sh --recovery
bash scripts/verify.sh --sequences
node test/integration/deferred-worker.mjs
```

To benchmark private control messages, run `HASHISH_JOB_PIPE_BENCH=1 .tools/v/v -cc gcc hashish/internal/extensions/deferred_test.v` with the compiler for your platform. After 10 warmups, 100 samples include executable digest checks, a fresh worker, the pipe and response validation. Keystore, storage and remote provider time are excluded.

The [signed-in Linux test](../../test/integration/deferred-recovery.mjs) interrupts two provider polls and a cancellation in separate processes. It waits for real lease expiry, tests a different identity and a withdrawn model, then checks the recovered answers, cancellation and usage. Both workers compare job IDs and conversion data with their original values. The test rotates a token, attempts to poll from another keystore and verifies cleanup, transcript privacy and database contents. The [sequence proofs](../../test/verification/cancel_steps.v) cover the V decisions. The storage and provider exchanges run in tests.

The [process check](../../test/integration/deferred-worker.mjs) measures 32 start/poll pairs, verifies three cancellation acknowledgements and rejects 90 malformed inputs. Its p50, p95 and p99 include process startup and pipe I/O. The requested delay, host authorization and any remote service latency are outside the timing window.
