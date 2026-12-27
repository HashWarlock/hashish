# Queue submissions in V

The [inbox](../../hashish/internal/durable/inbox.v), [boundary](../../hashish/internal/durable/inbox_boundary.v) and [admission](../../hashish/internal/durable/inbox_admission.v) modules plan changes for a single authorized conversation. They implement the queue decisions from [Pi Durable inbox.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/inbox.ts) and [admitSubmission](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/submissions.ts#L221). See the [MIT notice](PI-LICENSE).

The [Vroom adapter](../../hashish/internal/durable/follow_up.v) uses the planner for dependent model turns. The planner itself has no broker, storage driver or scheduler. A plan authorizes no action.

Use [private turn sessions](turns.md) to steer a running tool round or group several follow-ups into the next model request from V. The room controls below still use a single dependent follow-up.

## Queue a follow-up

Choose **Queue follow-up** on one of your active model tasks. Enter a question and submit it. The provider, model ID and both thinking levels stay fixed. You can add another question to the end of the chain or use **Withdraw follow-up** while a question is waiting. Withdrawing a question also withdraws its successors. An unsent draft stays with its original task.

For the CLI, submit a JSON file with `hashish vroom generate turn.json`. Use the current room revision, the preceding generation’s task ID and a fresh request UUID. Here is a synthetic example.

```json
{
  "id": "85b44a6d-bb6d-46ba-9080-63514a48b200",
  "revision": 2,
  "requestId": "3593cb80-b8e5-4761-90a3-9f1d2056fdcc",
  "afterTaskId": "ecf0fea9-5b23-49c2-9704-4df3583bea57",
  "provider": "local_reply",
  "prompt": "Which team must confirm the cutoff?"
}
```

The receipt includes `taskId` and `afterTaskId`. Retry a lost receipt with the same request. Use [the task graph](task-graph.md) to inspect dependencies. A foreground worker will discover newly ready work on its next poll. With manual processing, run `hashish vroom drain` once per step. Each drain selects work once.

### What the room records

* The broker requires generation access, an approved provider and, for workers with a model list, an approved `modelId`. Both tasks must belong to the same room, actor and signed-in user, with matching approval and retry policies. Each active generation accepts one direct successor. The room limit is 32 active tasks, including waiting work.
* Admission writes a task and a `queue` event. **Room readers can see the task and its prompt.** The event has no message and consumes no message ordinal. Queued text stays out of history searches, summaries and model inputs. Each dependency uses a single-item inbox scoped to that room. Its submission ID is the admission revision.
* A retry leaves the chain waiting. A final failure or abort withdraws descendants in the same transaction. A committed answer or a queued reset sets only the direct successor’s `readyRevision`. A preview can never release a question.
* Before placement, the worker checks the original context and approved policy, reconstructs context exactly through the answer and verifies current identity and access. The complete answer must fit in the packet unless a queued reset starts a fresh range. A later edit cannot enter the frozen conversation. Changed approval or invalid context can decline the task before it spends a provider attempt.
* Placement appends one user message with the original task ID and a separate event ID. Chord commits the task and message together. A restart before placement can find the ready task. A restart after placement finds ordinary pending work. Claims still use leases and provider request IDs. Provider-side deduplication depends on the provider.

See [transaction tests](../../hashish/internal/durable/follow_up_test.v) and [the signed-in loopback test](../../test/integration/generation.mjs). The live adapter supports text follow-ups after an answer or a queued reset. Steering during tools, custom entries, notifications, arbitrary join policies and batch placement remain outside this path.

## Queue a reset during generation

To start a fresh conversation range after a running turn, use `hashish vroom write reset.json`. Supply the current room revision, your running generation’s task ID and a new request ID. Omit `message` for an empty range.

```json
{
  "id": "85b44a6d-bb6d-46ba-9080-63514a48b200",
  "revision": 5,
  "action": "reset",
  "taskId": "ecf0fea9-5b23-49c2-9704-4df3583bea57",
  "requestId": "5dbc4585-4978-463c-9c1e-9ec6e8eeacc7",
  "message": "Confirm the revised delivery window."
}
```

The receipt says `queue_reset`. An identical retry returns that receipt even after the reset takes effect. The admission revision records the task ID. The handoff text remains private until settlement. A queued note has the same length and credential checks as an idle note.

* **During an answer** the worker finishes the answer before the reset. The answer remains available at its original revision.
* **During a catalog read** the worker finishes the read, ends the original task as `aborted` with reason `reset` and skips the next model call. This represents Pi’s unanswered input. The approved read stays metered.
* **After the reset** the next follow-up sees either an empty conversation or just the handoff, even when it was queued first. The worker rechecks the original approval and the new context before submitting it. Current product access rules still apply.

The [storage adapter](../../hashish/internal/durable/queued_reset.v) commits the settling event and reset as two consecutive revisions in one SQLite transaction. The reset clears active pins and the prior summary. A lost lease or failed guard leaves both revisions unpublished. Previews and scheduled retries keep the request queued. An explicit abort or terminal failure withdraws it along with dependent work.

One queued reset can target the signed-in actor’s single running chain. A second reset, an unrelated active task or an independent submission while the reset waits is rejected. Use `afterTaskId` for a follow-up. An ordinary reset without a task ID still requires an idle room.

## Work with a snapshot

1. Check product and conversation access. Read the queue, newest active head, busy state, settings, prior failure and any matching request record from one revision before performing a table write. Build `inbox_snapshot(conversation_id, items)!` with submission IDs in strictly increasing order. `items()` returns an independent copy. An empty inbox is eligible for a checkpoint. The Pi document is conversation-scoped, latest-only and starts empty on a fork.
2. Specify a boundary with `at` set to `final` for admission or `postTools` after the tool phase. Set `head` to zero when absent. Supply increasing, available entry IDs and a nonnegative millisecond timestamp. IDs can have gaps. The first actual placement consumes the first ID. Stale writes consume none.
3. Call `admit_submission(draft, state)!` with the next submission ID, or `apply_boundary(boundary)!` to place an existing queue. Recheck permissions, entry references, model content, notification recipients, execution grants and the revision. Commit the whole plan atomically. A changed revision requires fresh inputs.
4. For a new admission, persist `created` and the returned entries. For direct placement the initial record already contains its final entry ID. For a queued admission the same transaction can place it. Follow `plan.actions` in order. A positive `entry_id` places the submission. Zero means settle as `unanswered` with the indicated reason. Replace the stored queue with `plan.remaining`. Nonempty `run_inputs` propose a new run. `run_first` identifies its history start, with zero for absent.

A host must look up request IDs within the correct product, account and conversation before supplying `prior`. A matching submission type replays the stored ID and status, with `unanswered` reported as `done`. A different type fails. The host must enforce any stronger request fingerprint requirements. The current Vroom write path keeps its existing retry checks.

## Selection and withdrawal

- An idle input starts work unless `whenIdle` requests rejection. A busy conversation queues a steer or follow-up unless `whenBusy` requests rejection. A continue requires an idle conversation. It places eligible queued items first, adds its own submission ID to the run and reuses an earlier failed run's start when available.
- A display-only write can land immediately unless a reset is waiting. An empty list for `model` or `edits` still counts as present. Custom inputs retain only `kind` and optional `data` alongside the generated user message.
- At a boundary, writes precede user inputs. A head pointing before the current range becomes stale, including when a write earlier in the same plan advanced that range. A reset promotes `postTools` to `final`. Follow-ups wait for a final boundary. Steering and follow-up modes each select `one-at-a-time` or `all`. Selected inputs retain their combined submission order.
- `withdraw_aborted_inputs()` preserves writes and inputs marked `onAbort: "keep"`. `withdraw_queued_inputs(reason)` preserves writes alone. Both return settlements in reverse removal order and detached withdrawals in submission order. `remove(id)` handles an explicit withdrawal, with settlement left to the caller.

## Reset an idle conversation

Use the `reset` action without `message` to start with an empty context. Include a nonblank `message` to carry one instruction into the new context. A reset and its optional first user message share a single revision. For example, a reset with `"message": "Review the release checklist"` at revision 4 makes that text the first message in revision 5. Earlier revisions still show the original conversation. A later reset starts a new message sequence.

The [reference runner](../../scripts/vroom-idle-reset-reference.mjs) exercises Pi’s `ConversationImpl.reset` and `context` through `Submissions`, `SessionImpl` and `MemoryStorage`. It loads the conversation class and live document definition from pinned source excerpts. The clock is controlled, the scheduler resume callback is counted and an attempt to start generation fails the comparison. The [fixture](../../hashish/internal/durable/testdata/pi-idle-reset.json) contains three independent conversations with five plain resets, four handoffs and five ordinary messages.

The [V replay](../../hashish/internal/durable/idle_reset_test.v) checks the active context and ascending transcript after each write. It then reopens all 14 revisions and checks them again. Pi allocates record IDs across several tables, so the comparison maps each entry to its Vroom revision. It checks the reset boundary, originating action, user role, message order and text, including multiline Unicode. IDs and wall-clock times are local to each runtime. The cases cover idle conversations with no pending work. For an active generation, use the explicit task ID described below.

## Verification and scope

Use Node 24 and the local Pi repository containing the pin. Run from the Hashish repository root.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-inbox-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/internal/durable/inbox_test.v
.tools/v/v -cc gcc hashish/internal/durable/idle_reset_test.v
HASHISH_INBOX_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/inbox_test.v
```

The [comparison](../../scripts/vroom-inbox-conformance.mjs) loads the pinned Durable and Chord Git objects. It uses the original queue functions, entry tokens, document definitions, JSON copier and admission function. A synthetic transaction allocates entry IDs, resolves self heads, records placements and settlements, and captures run arguments. The [V tests](../../hashish/internal/durable/inbox_test.v) compare 44 traces with 96 changes, 253 placements, 53 settlements and 15 withdrawals. They cover 32 entry predicates, four input projections and 78 admission cases including 11 rejections. An additional V test restores a serialized queue, applies a reset and checks [context reconstruction](context-range.md) across a continuation.

V limits the queue to 4,096 items and positive safe integer IDs. It bounds each snapshot and submission to 8 MiB of UTF-8 keys and strings, 524,288 JSON values and depth 32. Unknown queue fields and malformed policies fail before placement. Numeric heads must point to an older entry. Use `"self"` to start a range at the new entry. Model block contents, task ownership and attribution, entry visibility and cross-record references require the host. The synthetic queue comparison excludes session I/O. Neither comparison covers notification delivery, telemetry propagation, waiters, provider execution or recovery from a live process crash.

The optional benchmark projects a final boundary over 256 prepared items with both queue modes set to `all`. It places 192 user inputs and 32 writes, and settles 32 stale writes. Each of 100 samples after ten warmups times selection, projection and copying. Setup, authorization, persistence and scheduler work are outside the timer.

On a shared Linux x64 host with V 0.5.3 at `396bde5` and GCC 14.2.0, this run measured **1.180 ms p50, 6.355 ms p95 and 16.299 ms p99** using nearest ranks. Shared-host timings vary with concurrent work.

<details>
<summary>100 samples in nanoseconds, in run order</summary>

```text
2435943 16298585 888759 1016562 897234 857561 1058217 1722973 1107650 1518890
914022 2022982 3262718 2719476 1035006 5041406 1643870 1439862 1493861 1367307
7367385 1179563 723691 795431 533130 639087 704891 583158 696879 598958
1096869 624938 644373 780062 609829 859524 689273 1225984 1498659 1535714
2870732 2270126 3015136 2033337 1840889 2131974 3205036 21145632 2249229 3136248
5047816 3358987 3786221 1725961 1030825 839084 1069671 773631 622528 1310408
1358780 1179643 1063223 1105814 1018592 1147286 980649 1110441 791788 751991
691702 604624 672934 752809 792644 1020368 1317490 1106284 1266571 1226879
1624797 1575767 1478487 12738999 4674890 647798 2626156 3824300 594924 631715
5453176 6354967 830290 1614786 3122379 5756893 1994876 735894 606976 6651981
```

</details>

Before accepting custom input, the authorized host must reserve entry kinds in the `pi.*` namespace for trusted internal producers. A caller-supplied `pi.system` kind could suppress an intended prompt baseline, even with ordinary user text. The pinned input projection preserves the kind it receives.
