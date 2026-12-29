# Durable Vroom conversations

A Vroom is a conversation shared by authorized readers of one catalog product. The V implementation in [internal/durable](../hashish/internal/durable) stores a revisioned transcript, pinned catalog records and resumable context checks and model turns in [Chord](chord.md). The store lives in `.hashstack/vroom.sqlite` beside the product. Keep this file in private storage and include it in SQLite backups. Rebuilding the catalog leaves conversations intact.

A native host can [start a coding session](vroom/coding.md) with an approved folder, a selected model and file uploads that survive a restart.

A parent turn can [delegate work to a private child conversation](vroom/subagents.md) with an explicit tool allowlist and durable result delivery.

A native V host can [select a machine, run an approved command and watch files](vroom/environments.md) under the current room and product grants.

For a Worker, [open Pi-compatible SQLite storage in a Durable Object](vroom/cloudflare.md). The adapter shares verified V decisions with browser storage and supports migration, recovery and exchange with Pi.

A native V host can [create conversations with saved agent settings and fork them at a message](vroom/conversations.md). An approved native provider can [stream private response blocks](vroom/provider-stream.md). The host can [run a private model turn](vroom/turns.md) with concurrent tools, queued steers and recoverable review tasks. It can [summarize earlier context](vroom/turn-summaries.md) in the background.

Use [private task sessions](vroom/task-session.md) for a bounded group of signal-driven tools. A V host can observe committed task changes and resume a join after restart.

[Summarize earlier context](vroom/summaries.md) to carry decisions into subsequent model turns or [inspect active tasks](vroom/task-graph.md#inspect-a-vroom-queue) to check what is queued at a specific room revision.

For an offline transfer, [open a private Chord store](vroom/chord-store.md), replay its outbox or [restore a snapshot and continue the session](vroom/chord-store.md#restore-a-session).

## Commit and retry

Use `hashish vroom create "Missed pickups"` from the enrolled product to create a conversation. The receipt includes a generated room ID and revision 1. The map and the CLI use the same broker-authorized operations. Use `hashish vroom show <id>` to read the current revision before editing. For example, save a request like this in a file with your actual room ID, the revision you read and a fresh lowercase UUID for `requestId`.

```json
{
  "id": "307f13d0-c1f2-4528-90a3-a9d29a38c0ae",
  "requestId": "da00ae0d-9168-42c3-83cf-083390ec9fea",
  "revision": 1,
  "action": "message",
  "message": "Does a second failed pickup go to the same support team?"
}
```

The convenience command `vroom create` generates fresh IDs each time. If you lose the response, check `vroom list` first. For automated creation use `vroom write` with a saved request containing a new room ID, request ID, revision zero, action `create` and a title.

Run `hashish vroom write request.json`. Reuse the identical file if the reply gets lost. For shared room writes, the same actor and request resolve to the original receipt even after further edits. Reusing a shared write ID for a different payload or actor fails. A [private summary draft](vroom/summaries.md#recover-a-draft-request) can be replayed only while the reviewed revision and access remain current. Every retry still requires current authorization and applicable catalog checks. If another edit won the race, read the room again, reconcile the change and use a new request ID.

For a shared room write, the host uses one SQLite transaction. It checks the expected revision, stores one immutable entry and updates the summary and any changed documents. A write is visible after commit. Creating a room or fork requires revision zero and an unused ID. Subsequent writes use the last committed revision. The host supplies the product, actor and timestamp. Unknown fields are rejected.

| Action | Additional fields | Effect |
| --- | --- | --- |
| `create`, `rename` | `title` | Set a nonblank, single-line title of up to 160 UTF-8 bytes. |
| `message` | `message` | Append up to 4,096 UTF-8 bytes. The credential screen is best effort. Keep secrets out of rooms. |
| `draft_summary` | `keepRecentTokens`, `hash`, `provider`, optional `modelId`, `thinkingLevel`, `focus` and `allowDraftRetry` | [Request a private draft](vroom/summaries.md#optional-model-request) for a reviewed prefix. The room stays at its current revision. |
| `cancel_summary` | Original draft fields, including the same request ID and `allowDraftRetry` set to `true` | [Cancel a running or waiting draft](vroom/summaries.md#cancel-a-private-draft). Repeating the cancellation returns the same receipt. |
| `compact` | `keepRecentTokens`, `hash`, `message` | Save a reviewed shared note at the proposed boundary. The original messages remain available. |
| `pin` | `target`, `hash` | Remember a current catalog revision. Pin again to replace a binding. Up to 64 distinct targets. |
| `unpin` | `target` | Remove the binding even if the record has changed or disappeared. |
| `reset` | Optional `message` and `taskId` | [Queue a reset](vroom/inbox.md#queue-a-reset-during-generation) for your running generation by supplying its task ID. Omit the ID for an idle room. Clear pins and the saved summary. Start empty or use the note as the first user message. History remains readable. |
| `archive`, `restore` | None | Freeze or reopen a room. An archived room accepts only restore. |
| `fork` | `sourceId`, `sourceRevision`, `title` | Branch from an exact committed revision in the same product. Use a new room ID. |
| `submit` | `target`, `hash` | Admit a read-only context check. The host resolves the authorized skill. The receipt's `taskId` equals the request ID. |
| `abort` | `taskId` | Cancel a pending or running task owned by the same signed-in actor. |

## Reset with a continuation note

Use an idle, unarchived room where you have write access. Use the room ID and current revision from your own room and a new request ID. For example, save this request as `continue.json` and run `hashish vroom write continue.json`.

```json
{
  "id": "307f13d0-c1f2-4528-90a3-a9d29a38c0ae",
  "requestId": "767fcf4c-06ea-42d9-9273-dba6955e6b67",
  "revision": 12,
  "action": "reset",
  "message": "Support owns failed pickups. Confirm the retry window with Operations."
}
```

At revision 13 the active transcript contains one user message. The reset and note share one entry, revision and receipt. Reusing the identical request returns the original receipt. A different note with the same request ID fails. No model is invoked. Context treats the note as untrusted user text. It can appear in subsequent prompts and authorized exports.

Omit `message` to start with zero messages. A supplied value must be a nonblank string up to 4,096 UTF-8 bytes and pass the usual credential checks. A reset preserves earlier history and authorized searches. A fork from revision 12 retains its previous context. A fork from revision 13 starts with this note. For a summary that also keeps recent messages, see [summarizing context](vroom/summaries.md).

## Reading, watching and branching

`hashish vroom list` reads summaries, newest updates first. `entryCount` counts local commits, including checkpoints. `messageCount` counts messages in the active context, including inherited messages. `resetRevision` marks the latest local reset. The context builder treats messages as untrusted. Refreshing a catalog cannot silently update a pin to a different record revision.

`hashish vroom watch <id> <revision>` reads a bounded page of committed local entries after a revision. Continue at the last returned revision until a page is empty. The default page limit is 100. Hydrate a new client with `show` first. The watch feed excludes unchanged inherited history and never exposes worker lease tokens.

A fork inherits active pins and the source transcript from after its latest reset through the chosen revision. The source history remains immutable. A fork references its source and records its own changes independently. Inherited entries carry `inherited: true`, `sourceId` and their original revision. Local numbering starts at 1. Edits on either branch leave the other unchanged. Forks do not transfer ownership of tasks. The maximum ancestry depth is 16.

## Compact context for long conversations

`hashish vroom context <id> <revision>` builds a context packet with a 32 KiB limit from the requested current revision. The `vroom.context` tool accepts a `budgetBytes` value of 2,048 to 65,536 bytes. This operation never rewrites history. Each message commit adds one small index record mapping its position in the active conversation to the immutable entry revision. A reset starts numbering over while Chord preserves the earlier mappings for forks.

`durable.read_context` reads the summary and pins once, then walks the index newest first in pages of up to 32 messages at the chosen revision. It visits a frozen parent only when reaching inherited messages. A conservative lower bound of 64 framing bytes plus the UTF-8 message length limits how many messages it retrieves. The packet builder applies the exact encoded byte limit after resolving current evidence. It returns the retained messages in chronological order and reports the total number of older active messages excluded in `omittedEntries`. If the newest message alone exceeds the available space, the packet omits the entire active transcript. Use `show` to inspect the full history.

[Review a summary plan](vroom/summaries.md) to carry earlier decisions forward. Vroom uses [Pi Durable compaction decisions](vroom/compaction.md) to select the older messages. An authorized actor can request a private model draft or write the replacement directly. Sharing requires either a separate `compact` write or explicit approval for a [summary attached to one generation](vroom/summaries.md#summarize-and-send). The saved summary is untrusted and cannot serve as evidence. Background placement remains open.

## Recovery and limits

Discovery, direct claims, the room graph and publication use the same [lease checks](../hashish/internal/durable/lease.v). A running task needs a valid lease UUID, a started attempt and a positive integer deadline within the JSON safe range. Other tasks carry no lease and a zero deadline. At the deadline the old worker loses publication rights. A scheduled generation records its interrupted attempt before any replacement worker can run. An invalid lease stops recovery without advancing the room revision.

The writer rechecks the deadline inside the transaction immediately before commit. If the lease expires while the worker waits for storage, the task update, transcript entry and usage charge roll back together. A tool result that extends a lease must still meet the original deadline.

A retry after an interrupted poll uses the saved retry deadline. The old poll already fired, even if the wall clock later moved backward. A reviewed overflow continuation keeps the original attempt and cannot also be a retry or a poll. Run `bash scripts/verify.sh --recovery` to check the [decision contracts](platforms.md#formal-verification).

A context check is committed as `pending` before work starts. Run `hashish vroom run <id> <taskId>` as the submitting actor, or use the map. A claim records the running attempt and a 30-second lease. The host rechecks the grant, skill and catalog revision before invoking the deterministic read. A completion stores a digest, encoded byte count, evidence count and omission count. Raw context stays out of the task result.

Reopen the product and run the task again to recover pending work or an expired claim. A stale worker cannot publish after a replacement claim or an abort. The third interrupted or retryable attempt exhausts the context check budget. A permanent denial fails immediately. Repeating a terminal task returns its stored status. Running work is limited to 32 unfinished tasks per room. Settle or abort unfinished tasks before resetting or archiving. Revoking the submitter's access leaves their pending tasks in place. A separately authorized reader with write access can fork at a known revision to keep working. Only the original actor can settle the pending task after an operator restores the required grants. Use the app, CLI or foreground worker for recovery. An external read can repeat after a crash. The transaction guarantees one accepted result.

## Compatibility and verification

See [Vroom model turns](#model-turns) for the local generation protocol. This is a native V implementation of selected [Pi Durable concepts](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable) for Hashish. The schemas and storage format are specific to Vroom. A missing message index stops context construction. Full transcript reads remain available. For experimental rooms created before indexing, start a new room or reset the active context to begin indexing new messages. This implementation does not load Pi extensions, schedule arbitrary child tasks, stream model output or import Pi storage files.

Run `.tools/v/v -cc gcc test hashish/internal/durable` for replay, validation, bounded context reads, forks, fencing, crash recovery and retry limits. `bash scripts/verify.sh` checks the contracts for allowed room transitions, claim decisions, settlement authority and retry bounds. The host, SQLite implementation and execution of external work remain outside those proofs.

## Recovery and transcript measurements

Run the [opt-in benchmark](../hashish/internal/durable/bench_test.v) from the repository root.

```sh
HASHISH_DURABLE_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/bench_test.v
```

One local run on shared Debian 13 x86-64 used V 0.5.3 at `396bde5`, GCC 14.2, system SQLite and a four-core CPU quota. This is a single-client baseline on a temporary, fully synchronous database. Other jobs were active. Each row contains 100 samples. Timings include the V runtime logic and opening and closing SQLite connections. They exclude request construction, transport, authorization and the work performed by a skill.

| Operation | p50 ms | p95 ms | p99 ms | Max ms | Ops/s |
| --- | ---: | ---: | ---: | ---: | ---: |
| Append messages 25–124 | 16.362 | 48.719 | 72.507 | 95.152 | 46.1 |
| Append messages 925–1,024 | 17.745 | 56.204 | 118.532 | 131.124 | 42.5 |
| Replay the same late write | 1.967 | 19.466 | 32.604 | 39.089 | 232.0 |
| Watch the last 100 entries | 18.036 | 58.484 | 175.975 | 192.233 | 38.2 |
| Read all 1,025 entries | 168.253 | 347.676 | 470.298 | 565.304 | 5.7 |
| Read the 32 KiB context input | 6.962 | 28.293 | 43.616 | 43.685 | 100.9 |
| Reclaim an expired attempt | 14.389 | 103.267 | 188.441 | 309.328 | 31.0 |
| Commit a result summary | 17.153 | 75.838 | 168.178 | 221.136 | 34.1 |

The benchmark appends 1,024 messages of 1,024 UTF-8 bytes to one room. It retries the final 100 writes and checks each receipt. It measures a full read, a watch page and the bounded context input at the same final revision. The 32 KiB input retains 30 messages and skips 994 before evidence selection and final packet encoding. For recovery it submits 110 tasks, discarding the first ten timings. It simulates an interrupted first worker by committing a claim with an expired lease using a test clock. The measured interval begins when the replacement worker starts its claim. Real recovery also depends on the 30-second lease and when the next worker runs. The benchmark checks that each new worker claims attempt two and completes successfully. It does not simulate a power loss.

The single room ended with 1,465 committed revisions, 4,395 stored versions and 2,351,633 logical bytes including history. The script emits JSON in microseconds, using nearest-rank percentiles and dividing each operation count by its summed elapsed time for throughput. The full read cost grows with the transcript. Clients that already have a snapshot should use the watch cursor. A comparable Pi run would be required to claim a speed difference.

## Browse messages

Use **Browse messages** in a room, call `vroom.read` with `id` and `entries`, or save this request as `entries.json` and run `hashish vroom entries entries.json`. Replace the ID with one from `hashish vroom list`.

```json
{
  "id": "ab429e3c-2236-4084-bca5-ae44215a9702",
  "entries": { "limit": 20 }
}
```

A page includes the room `id`, `product`, selected `revision`, total active message count `total`, `items` and a `more` flag. Each item contains a one-based `id` within this conversation, the original `sourceId` and `revision`, `role` and `message`. An inherited message points to the exact ancestor entry. Use the original room and revision to reference a message. Ordinals can repeat after a reset. Text is untrusted, including assistant replies.

| Field inside `entries` | Behavior |
| --- | --- |
| `limit` | Required, from 1 to 100 messages |
| `atRevision` | Fix the local transcript at an existing revision. Defaults to the latest revision. |
| `minEntry` and `maxEntry` | Optional inclusive positive ordinal bounds |
| `order` | `descending` selects the newest matching page. `ascending` selects the oldest. Both display messages in chronological order. |

For an earlier page, reuse the returned `revision` as `atRevision` and set `maxEntry` to the first item's `id` minus one. For a later page, set `order` to `ascending` and `minEntry` to the last item's `id` plus one. Stop at the bounds. The `more` flag describes additional messages only in the requested direction and range.

Each read checks current access. A historical revision grants no additional permissions. Pages contain user prompts, messages and accepted replies since the last reset. The reader follows the frozen source revision on a fork, excludes unfinished text and skips unrelated commits. Use `vroom watch` for local event history.

## Provider replay

The [private Pi SDK adapter](vroom/provider-stream.md#receive-pi-sdk-events) checks provider, API and model identity on every event. The host can read reported usage after a successful or rejected call. The [replay matrix](vroom/provider-replay.json) covers 44 pinned provider names with synthetic inputs. It does not exercise vendor accounts.

## Shared model provider

A [room context budget](vroom/summaries.md#choose-a-room-budget) can be set independently of the default model. The host applies model-specific thresholds to the approved provider when previewing a prompt, admitting work, preparing a queued follow-up and recovering an overflow. Selecting a different provider leaves the reference intact.

The [dashboard model menu](vroom/dashboard.md#choose-a-vroom-provider) and broker share one setting per Vroom. A caller needs current room read, write, generate and run permissions. Generating requires an available approved model worker. To set a default, use the provider alias offered to your agent. If the worker declares `modelIds`, include the exact `modelId` as well. If it declares `thinkingLevels`, include `thinkingLevel` (requested) and `runThinkingLevel` (effective). All fields change in one revision. The broker checks grants and the approved product policy again before committing or returning a duplicate receipt.

Use `vroom.read` with `{"id":"a7accbea-b029-4701-a1cb-bb1e335c67b4","providerSetting":true}` to fetch only the room ID, product, revision, archive flag and optional setting. This request cannot be combined with another read mode. An ordinary authorized room read also includes the setting. An explicit choice appears as `defaultProvider` and `defaultModelId`. A legacy provider returns `defaultProvider` alone. If either part of the choice is unavailable to the current generating agent, the response contains `providerUnavailable: true` and omits both. A reader without model access receives none of these fields in an ordinary read.

Submit the following shape to `vroom.write`, or save it as a file and use `hashish vroom write request.json`. Substitute your own room ID, current revision, fresh request UUID and approved worker name.

```json
{
  "action": "set_provider",
  "id": "a7accbea-b029-4701-a1cb-bb1e335c67b4",
  "revision": 7,
  "provider": "local_reply",
  "requestId": "bdce6cbc-ce9e-4ec5-b23a-808d88cbb50a"
}
```

For the [two-model example](../examples/vroom/model-choices.json), replace the provider line with these four fields.

```text
  "provider": "review_choice",
  "modelId": "qwen3:1.7b",
  "thinkingLevel": "medium",
  "runThinkingLevel": "high",
```

The broker recomputes the [effective level](vroom/dashboard.md#choose-a-vroom-provider) from the approved model’s current offer. If either level is missing, invalid or inconsistent with the offer, the broker denies the request. The settings view returns `defaultThinkingLevel` and `defaultRunThinkingLevel` together with the provider and ID. If a registry change would yield a different result, the old choice becomes unavailable until reviewed. Upgrade all readers before enabling thinking levels. Earlier readers cannot open settings containing these fields.

An empty `provider` string with no model ID or thinking fields clears the whole preference. Missing, null, malformed or unapproved values are rejected. A clear still requires current generation access but does not require permission to use the previous worker. Archived rooms reject changes. Retry a missing response with the exact original request. Changing the alias, model ID or either level requires a new request ID.

The commit advances the room revision, records the actor and stores the choice in a separate versioned document. It adds no message, triggers no generation and does not modify active or queued work. Reset preserves the choice. Fork copies the setting at the specified source revision and then evolves independently. The settings event, receipt, room directory, text export and context packet omit the preference fields. Submitting a prompt shares the generation task’s provider, requested model ID and both levels with room readers, including during a hold. A completed reply carries the model that produced it. Use only public labels in the registry.

The CLI and broker require an explicit provider for every `vroom.generate` request. Include `modelId` exactly when the selected worker declares `modelIds`, even if its list has just one item. Include both level fields exactly when the worker declares `thinkingLevels`. Follow-ups must match all of the parent’s choices. A changed room default cannot retarget a pending task. Preview and completion model labels must match the selected ID, including replies to a deferred poll. By default, poll and cancellation frames carry only the original request ID. A worker approved for [private provider jobs](vroom/deferred.md#private-provider-jobs) also receives the bound job handle over an anonymous pipe.

## Private tool selection

[Tool search](vroom/tool-search.md) ranks the current agent’s eligible read skills. The signed-in principal can select them on a room branch with `vroom.write` and inspect them with `hashish vroom tools <id>`. Each person and agent has a separate selection. A fork copies the creator's selection at the chosen source revision. Compaction and reset preserve it. Use `clear_tools` to empty it.

With `includeTools: true` on `vroom.context` or `vroom.generate`, the host includes approved declarations in the untrusted packet. A queued follow-up retains the original selection and file revision while the conversation advances to its predecessor's answer. Upgrade all workers and readers before submitting these turns. Replies are shared with product readers.

[Model catalog reads](vroom/tool-search.md#allow-sequential-catalog-reads) require `includeTools: true`, `allowToolCalls: true` and an approved worker with `maxToolCalls` from 1 to 4. Each prompt defaults to one read when authorized. Set `toolCallLimit` to 2, 3 or 4 within the approved ceiling for a sequence. The host validates each alias and input, saves a private intent, executes a catalog read and commits the continuation digest. A replacement lease can resume from the stored sequence. Each accepted proposal and final answer contributes usage once. [Private argument checkpoints](vroom/tool-search.md#recover-a-streamed-read) record the last saved fragment on interruption without creating a tool intent.

[Prompt tool search](vroom/tool-search.md#let-the-model-find-a-tool) uses the same checkpoints. By default the model must search before calling a catalog tool. With [`includeSavedTools: true`](vroom/tool-search.md#use-saved-tools-with-search), the host offers eligible saved aliases immediately and searches only the remaining catalog. Supply `toolSearch.withSaved.digest` as `toolSearchDigest` to bind the saved order and approved catalog. All searches and reads share `toolCallLimit`.

On recovery, the host rebuilds the initial offer at the original input revision, verifies the reviewed digest against current permissions and replays each search and read in order. A later match cannot authorize an earlier call. The host checks each continuation before resuming. Sharing saved aliases leaves the branch selection unchanged unless the user separately approves saving.

With [`saveToolMatches: true`](vroom/tool-search.md#save-matches-for-later), the host commits new aliases to the private selection after recording `tool_result` and before the next model request. Forking at `tool_result` preserves the earlier selection. Forking at the separate `tool_load` revision includes the new names. A replacement lease can finish an interrupted save without duplicating a load. A later manual search or clear blocks further saves from the earlier prompt. Saving is off by default and grants no permission to share or run a tool in a future prompt.

## Model turns

[Enable an approved model](../examples/vroom/README.md) and submit a prompt with `vroom generate`. The host binds the authorized provider, input revision, request UUID, policy digest and context digest to the turn. An immediate prompt and its pending task commit together. A [scheduled or held prompt](vroom/signals.md) is visible in its task. The first authorized claim publishes it to the transcript. Rebuilding the exact historical conversation prevents later messages from entering an already submitted prompt. The host rechecks live product evidence and grants before inference and before sharing the reply. A changed digest or revoked permission withholds the reply.

[Saved file selections](vroom/files.md#attach-files-to-a-prompt) bind the ordered paths, room revision and full content digests to the request receipt. Only references persist on the task. The worker receives the verified excerpts in untrusted context. Retrying the same request ID with different selections fails. Later moves, edits and removals do not replace the selected text. A follow-up advances its conversation to the parent answer while keeping its own file snapshot from the revision just before queueing. Ordinary prompts never inherit the attachments.

A generation claim lasts 90 seconds. The model worker uses the task ID as an idempotency key unless it supports polling. Polling workers use a separate host-issued UUID across attempts. The launcher checks its 60-second budget when it polls the worker. A slow identity check can extend the elapsed time before the next poll. Provider calls can repeat if a process crashes or a server ignores that key. Aborting during inference fences publication. It cannot retract an already sent request. A stale, duplicate or unauthorized worker cannot append a second answer. A successful settlement atomically records bounded usage, the submitting user's product meter and any untrusted reply text. [Length stops](vroom/completions.md) may settle without text. The next model input preserves the empty assistant turn in order. Its receipt does not release follow-ups or mark a new answer. An immediate or scheduled text submission may [preapprove one recovery](vroom/summaries.md#approve-one-recovery-before-sending) for a verified rejection. A successful length stop cannot use that approval. Forking a transcript does not duplicate charges in that meter. Workers can report [failed attempt usage](vroom/usage-state.md#reported-failures) separately. Provider billing remains outside the report.

To send the next question after a specific answer, include `afterTaskId` in a generation request. [Follow-ups](vroom/inbox.md#queue-a-follow-up) persist through retries, depend on a committed answer and receive a fresh authorization check before placement. The [prompt renderer](vroom/prompt-sections.md) keeps trusted instructions separate from room history.

Run `vroom drain` to discover up to eight of the signed-in actor's oldest eligible tasks and attempt each once. The queue skips revoked providers, withdrawn model IDs and stale thinking levels before applying the limit. Withdrawing one ID leaves the other approved models on that worker eligible. `vroom worker` repeats the same operation in the foreground with an idle delay capped at 30 seconds. It neither signs in automatically nor installs a service. A worker can resume only its own actor's tasks. Recheck failed work and policy changes before resubmitting.

For one room, use [`vroom worker <id> [idle-seconds]`](vroom/workers.md) with redirected pipes. This process checks only that room, stops on a shutdown message or input closure and exits after five idle minutes by default. A caller can launch another process after the first exits. The existing task leases and attempt limits still apply.

#### Deferred replies

An approved [polling worker](vroom/deferred.md) may return a delay and exit. The next claim checks the existing request by a host-issued ID. An ordinary poll keeps the same attempt number. The task graph reports `sleeping` with `pollAt` until a worker claims it. A drain that leaves deferred work adds a `deferred` count. Poll delays have no usage. A terminal worker reply can report counts for success or failure.

#### Model retry policy

The following policy governs queued model turns. [Private drafts](vroom/summaries.md#retry-a-private-draft) require separate consent to use the provider's retry budget. Drafts stay outside the room queue. The open review panel or a caller must resubmit the original request when due.

The [local model example](../examples/vroom/model.json) opts into three retries after the initial call. A transient failure on attempts one, two and three makes the next attempt eligible after 2, 4 and 8 seconds respectively. A fourth failure ends the turn. An operator can [approve a different budget](extensions.md#model-failures) per worker. A policy with `enabled` set to false or `maxRetries` set to zero permits one attempt. Calls to poll an existing job have a separate budget. Existing workers without this policy retain the original three-attempt limit and immediate recovery for retryable failures.

HTTP 429, 500, 502, 503, 504, 520, 524 and 525 are eligible for another attempt. The [local worker](../examples/extensions/local-model/README.md#provider-errors) checks for an exhausted budget, subscription limit or oversized prompt before the host schedules a retry. Under a retry policy, billing and quota limits end the turn with `model_error`. A verified context rejection ends it with `context_overflow`. An eligible author can [review one recovery](vroom/summaries.md#recover-a-rejected-prompt) to resume the task with a smaller packet. Reopening the failed task alone never starts a summary. For [file attachments](vroom/files.md#attach-files-to-a-prompt), the conversation advances to the summary while the files stay at the original input revision. A recovery approval cannot change the selection.

An ordinary throttle with no delay header follows the approved backoff. For example, “too many requests” can qualify for another attempt even when the error mentions tokens. A billing or quota error takes precedence over that wording. The check uses diagnostic text from the response body, so it can miss unusual provider formats and can flag unrelated mentions of billing. [Coverage and examples](vroom/quality.md#scheduled-model-retries) describe the tested cases.

A provider can interrupt a successful HTTP stream with a [terminal error event](../examples/extensions/local-model/README.md#provider-errors). A recognized transient diagnostic emits the same interruption signal as a lost connection. Only the approved retry budget and schedule can authorize another attempt. The diagnostic stays inside the worker. Quota, billing and context limits override transient wording. This path cannot start a summary.

The host also retries interrupted model transports and expired generation leases. It uses the time an expired lease is discovered as the start of the delay. Other status codes and malformed worker replies end the turn under the new policy. Authorization, digest and content checks still apply. The broker checks the approved policy and the saved budget before another call. Policy changes require a fresh submission.

The failure event and task record share a `retry` object with `from` and `at` in Unix milliseconds and a `reason` of `transient` or `interrupted`. A new claim clears that object from the task. The event remains in history. When a provider extends a wait, the object also carries `retryAfterMs` as described below. Queue discovery skips delayed tasks before applying its limit. A direct claim checks the same deadline inside the transaction. These deadlines depend on the host clock.

#### Provider retry delays

A [local model worker](../examples/extensions/local-model/README.md#provider-errors) can request a minimum wait for an eligible HTTP failure. The host first checks the approved retry policy, status, vetoes and remaining attempts. A missing policy cannot schedule a provider wait. A provider can only extend the approved backoff. If its wait exceeds either 60 seconds or `maxAgentDelayMs`, the host ends the attempt without issuing another request. An owner’s own schedule can exceed 60 seconds when the owner approved a larger cap.

For a two-second first backoff and a five-second owner cap, the host applies these decisions.

| Response on an eligible attempt | Result |
| --- | --- |
| No delay header or `Retry-After: 1` | Wait 2 seconds |
| `Retry-After-Ms: 2750` and `Retry-After: 4` | Wait 2.75 seconds |
| `Retry-After: 5` | Wait 5 seconds |
| `Retry-After: 6` | Stop |
| Billing, quota or context rejection | No ordinary retry |

Only a longer effective wait adds `retryAfterMs` to the transient retry record. A restart rechecks the approved policy, attempt, reason, duration and exact deadline. It cannot reschedule from the current time. A new claim clears the delay and the next attempt uses the normal schedule unless its own response also extends it. Recovery after an interrupted lease cannot inherit a stale provider wait.

The [source comparison](vroom/quality.md#provider-retry-delays) separates Pi’s provider header parser from its agent backoff. Vroom persists one deadline and one attempt count. It starts no second retry loop inside the worker.

Use **Abort** to cancel while waiting. In manual mode, **Resume generation** becomes available at the deadline. A running worker picks up eligible work on its next scan. A one-shot drain or a room worker that reaches its idle timeout can exit before that time. Run another drain or reopen the supervised room to continue. The browser timer only refreshes the controls.

## Streaming text

Build the [local example](../examples/extensions/local-model/README.md) with `-d local_model_stream` and approve that executable's digest. Start the dashboard with `HASHISH_VROOM_WORKERS=1` to see progress while it works. A synchronous `vroom run` waits for the final result. A second authorized reader can use `vroom show <id>` while the worker runs.

After a 100 ms window the host saves the latest nonblank prefix if the worker is still streaming. It checks the signed-in identity, provider grant, policy, context and lease before publishing. The text must pass the same bounds and credential checks as a final response. Identity checks during a stream can increase traffic to the issuer. A completed answer must extend or equal the received text and keep the same model. Fast replies may finish without a preview. Browser refresh happens independently, so a reader may skip intermediate versions.

Each saved prefix advances the room revision. A `preview` event identifies the attempt, and `tasks[].preview` holds the current text and model. Use the latest revision when editing. An abort can cross intervening previews of that same task. Other changes require a refresh. A cancelled provider may keep sending bytes until it finishes or reaches its limit. The launcher discards further output so the room worker can process the next task. Cancellation, retryable interruption and lease takeover preserve the last published prefix once as `interrupted` on the corresponding event. A new attempt starts from the original input. Successful settlement replaces the live preview with one answer. A policy denial or rejected settlement removes the live preview. Prior versions remain in SQLite and readers may have seen them already.

The transcript labels incomplete text as untrusted. It has no message ordinal, search hit, handoff reference, model context entry or usage charge. A worker may report final counts independently of that text. Provider fees for interrupted requests may still apply. If a provider might emit secrets, leave previews disabled. A credential split across chunks may be recognizable only after its first characters have been shared.

Keep secrets out of room messages. Prompt and reply validation rejects recognized credential patterns, but arbitrary private business text can still be shared with readers and the selected provider.
