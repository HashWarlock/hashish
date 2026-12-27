# Schedule or hold a Vroom prompt

Open a Vroom in an authorized product and choose **Ask model**. Select an [approved model](../../examples/vroom/README.md), enter your prompt and choose **When to start**. The existing default is **Now**.

| Choice | When work becomes eligible | What to do in a manual room |
| --- | --- | --- |
| Now | On submission | Select **Generate response**. |
| Schedule | At the selected local date and time | Select **Schedule prompt**, then **Start generation** in Vroom tasks when due. |
| Hold | When you explicitly release the prompt | Select **Hold prompt**, review the task, confirm **Release prompt**, then select **Start generation**. |

A hold can include a **release deadline**. Release before that instant. A release accepted in time is valid even when a worker starts later. If the hold expires first, select **Close expired hold**. The task closes without starting a model or recording usage. Leave the deadline blank for an indefinite hold. You can abort either type of wait.

A [supervised room](workers.md) can pick up eligible work automatically. A due time is the earliest permitted start. The browser does not run a model on a clock tick. When all workers stop, the queue remains on disk. Reopen the room or run a worker as the submitting user and agent. A delayed start and a provider's [deferred reply](deferred.md) are separate stages.

## Who can see or release the prompt

**Room readers can see the prompt on its task as soon as you submit it.** Holding controls execution. Use an authorized product and keep credentials out of prompts. An unreleased prompt stays out of the message transcript, its search index and the context assembled for other turns. Aborted and expired tasks remain visible in room history.

Only the submitting user and agent can release or run the task. Both steps require current read, write, context, run, generation and provider permissions. A release uses the same user identity as the submission. It is not an independent review by a second approver. The broker accepts no client-provided signal name, value, lease or timestamp of delivery.

The conversation input stays at the revision you submitted. Later conversation edits are excluded. The host checks current product evidence, the approved worker and its policy. A refusal to authenticate or authorize leaves the wait intact. When the owner still has access but the original input or approval has changed, a due task can retire as `declined` without sending the prompt. Review current evidence and submit a fresh turn. A release can be retried with its original request ID and body after a lost receipt.

Upgrade all readers and runners before using start conditions. Older software does not understand sleeping tasks. Finish or abort them before rolling back. An open wait counts toward the room limit of 32 active tasks and blocks resets and archives. [Follow-ups](inbox.md) require a separate submission after the prompt has started.

## Run from the CLI

From a signed-in product with an approved `local_reply` provider, create a room or inspect its current revision. Use actual lowercase UUIDs in place of the sample IDs.

```sh
hashish vroom create "Dispatch review"
```

Save the following as `hold.json`. Use the returned room ID and revision, then choose a new request UUID.

```json
{
  "id": "918608ee-9c48-48ab-87f9-57ad5c661228",
  "revision": 1,
  "requestId": "db6b8f80-6796-4186-9567-83d7d5433bcc",
  "provider": "local_reply",
  "prompt": "Summarize shipping risks for the operations review.",
  "waitForRelease": true
}
```

```sh
hashish vroom generate hold.json
hashish vroom tasks 918608ee-9c48-48ab-87f9-57ad5c661228
```

For a scheduled start, replace `"waitForRelease": true` with `"wakeAt": 1893456000000` and choose a future Unix timestamp in whole milliseconds. The sample instant is 1 January 2030 at 00:00 UTC. Use both properties to set a release deadline. Omit both for immediate generation. A wait cannot be combined with `afterTaskId`.

A timed prompt with or without [saved files](files.md#attach-files-to-a-prompt) can [authorize one overflow recovery](summaries.md#approve-one-recovery-before-sending) before submission. Only `wakeAt` without `waitForRelease` qualifies. The host rechecks that the first activation occurred at or after the scheduled instant. The resumed request keeps its task and attempt, with no new timer. An edit between admission and rejection prevents recovery.

To release your hold, copy the current room revision and the task ID from the queue. Save `release.json` with a new request UUID.

```json
{
  "id": "918608ee-9c48-48ab-87f9-57ad5c661228",
  "revision": 2,
  "action": "release",
  "taskId": "db6b8f80-6796-4186-9567-83d7d5433bcc",
  "requestId": "b8c267cc-54ba-4e58-9432-e659384dc5e5"
}
```

```sh
hashish vroom write release.json
hashish vroom run 918608ee-9c48-48ab-87f9-57ad5c661228 db6b8f80-6796-4186-9567-83d7d5433bcc
hashish vroom show 918608ee-9c48-48ab-87f9-57ad5c661228
hashish vroom stats
```

A scheduled start needs only the run step once due. The [task graph](task-graph.md) reports a committed wait as `sleeping` at attempt zero. An accepted release adds `released: true`. The first successful claim publishes the user message and the lease together with `wake` set to `signal` or `time`. Subsequent claims never publish a second copy. A timed-out hold records `release_expired` without a lease. The next drain counts it as a failed task if that drain closes the hold.

Personal metrics count calls to `vroom.schedule` and `vroom.release`, including request replays. The model usage meter counts committed responses. Repeated receipts cannot create another charge.

## Signal API in V

[Task sessions](task-session.md) connect these primitives to private Chord records and replay-safe V continuations. An authorized host can deliver a typed event to one child and step its parent after reopening.

The [typed signal module](../../hashish/internal/durable/signals.v) follows [Pi signals at 2411087](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/signals.ts). Use a unique name without a slash, a positive integer version and a trusted V validator. The host validates JSON size, shape and depth. Optional migration callbacks must return a value accepted by the current version.

| Operation | Behavior |
| --- | --- |
| `define_signal` and `token.key` | Bind a value validator to a version and a nonempty key. |
| `deliver_signal` | Return `not_found`, `closed`, `invalid`, `duplicate` or `delivered`. When changed, the result contains the full replacement memo map. A late delivery to a listed key can record its expiry. |
| `read_signal` | Return an absent, expired or validated value. Older versions require successful migration. Consumed values remain readable. |
| `check_sleep` and `sleep_due` | Require a deadline or listed signal keys. A consumed or expired key cannot serve another wait. |
| `sleep_wake` | Choose the first unused value in declaration order, then the deadline. Merge the returned memo changes in the waking transaction. |
| `submission_settled` | Validate the six done and unanswered variants for input, write and continue submissions. |

The live [Vroom adapter](../../hashish/internal/durable/wake.v) uses one versioned `vroom.release` key per held task. It retires this key when the task wakes or closes. The trusted store and backups may retain earlier versions. Room and graph projections omit raw memos. General signal ingestion, external webhooks, arbitrary schema compilation and automatic delivery from arbitrary submitted tasks remain outside this adapter.

## Reproduce the checks

Use the [pinned source checkout](parity.md) and the repository's V compiler. Replace GCC with Clang on macOS.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-signals-conformance.mjs ../pi --check
.tools/v/v -cc gcc test hashish/internal/durable/signals_test.v hashish/internal/durable/signal_conformance_test.v
HASHISH_WAKE_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/wake_test.v
```

The [comparison](comparisons.md) covers 14 definitions, 90 deliveries, 35 versioned reads, 99 sleep decisions and 101 built-in submission cases. See [release and claim measurements](quality.md#scheduled-and-held-prompts) for the timing boundaries.
