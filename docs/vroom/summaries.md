# Summarize earlier context

Use a shared note to carry decisions forward in a long Vroom. The next context packet includes the note and recent messages. Everyone with room read access can still read the complete transcript, including the original messages and previous notes. Summarizing cannot redact information or change product rules.

## Review from chat

Type `/compact` in the room message box. You can also type `/` at the start and choose **Insert /compact**. Select **Review context** or press Ctrl + Enter or Command + Enter. In dashboard chat, select the room tile and submit the same command. The dashboard opens the room and checks the selected revision again. Existing room drafts survive the switch.

For example, `/compact Preserve launch decisions and open risks` fills **Focus** when a draft provider is available. Use one line of up to 256 UTF-8 bytes. Start at the first character and use lowercase. Vroom asks you to retype commands with leading spaces, different casing or hidden formatting marks. Other words such as `/compactly` are ordinary messages.

1. Review the selected history. The initial target keeps 256 recent tokens. If there is no eligible history, reduce the number and choose **Update preview**. The focus goes into the first eligible selection. Changing that selection clears the focus and provider.
2. Write a note yourself or choose a provider and select **Send text for draft**. Only that action sends the private instructions to the provider. A draft can incur charges. Keep credentials out of it.
3. Check the note, choose **Review summary**, then **Save summary** to share it with product readers. Closing the review leaves the conversation unchanged.

The room must be idle, writable and readable with context access and the Context preview plugin enabled. Model drafting also requires run and generation permissions and an approved offer for this selection. A declined command never falls back to posting a message. The dashboard command `summary` still describes the current tile.

The [pinned command comparison](../../scripts/vroom-compact-command-conformance.mjs) evaluates Roam’s conversion of text and mentions to plain text and its command parser. The V module receives the resulting text. Vroom uses its existing [review flow](#review-in-the-map) and explicit approvals. Rich composer chips, translated command hints and unattended compaction remain open.

## Check context before sending

When an approved provider has a [context budget](#configure-a-context-budget), **Ask model** and **Queue follow-up** check your prompt against the current conversation before submitting it. The check runs locally. It neither calls the provider nor changes the room.

| Result | What happens |
| --- | --- |
| `ready` | Submission continues. |
| `background` | **Context is filling up** shows the estimated token count. Choose **Send anyway** or **Review older messages**. |
| `blocking` | **Context review required** stops submission. Shorten the prompt, review older messages yourself or [authorize an automatic summary](#summarize-and-send) when offered. |

If the room has pending turns, wait for them to finish before reviewing. Saving or closing a manual review leaves the prompt unsent. Reopen **Ask model** in the same tab to recover the draft and check the provider, model, thinking level and timing. Preview files again at the new revision and renew any tool permissions before sending.

The host checks every submission to a configured provider, even if a client skips the preview. A blocked send returns `Review older messages before sending` without queuing a task. The host checks a queued follow-up again when its predecessor answers. If that answer pushes the conversation over the limit, the follow-up fails as `declined` before the prompt enters the transcript or reaches the provider. Review the room and submit a new prompt.

## Summarize and send

**Product readers will see the model's summary without your edits.** To check or change the text before sharing, choose **Review older messages** and use the [manual review](#review-in-the-map).

In an idle room, **Review automatic summary** can appear when an immediate prompt reaches `blocking`. It requires an approved provider and a plain prompt without attachments, tools, scheduling, a release hold or a follow-up dependency.

1. Check the provider, model, prompt, previous summary and selected messages. Treat these messages as untrusted. **Back to prompt** returns to your draft without contacting the model.
2. Choose **Summarize and send** only if the provider may receive the selected text and the room may receive the unedited result. Two model calls may incur charges.
3. The first call summarizes the selected history, including any earlier note. It excludes the pending prompt and recent messages. If the result fits, Vroom saves the shared note and queues the prompt together. The second call answers the prompt using the note and retained context. Both calls use the same provider, model and effective thinking level.

If the summary fails validation or still leaves too little room, neither the note nor the prompt appears in the room. A valid summary can count toward your [personal usage](usage-state.md#vroom-integration) even if it is too long to share. Try a shorter prompt or a manual review. If the answer fails **after** the shared update, the note and prompt remain in history.

## Recover a rejected prompt

If a provider reports that a request was too large, the original prompt stays in the room. **Context limit exceeded** stops the generation. A provider rejection never authorizes a summary or another call on its own.

1. On the latest failed generation, choose **Review overflow recovery**. Only the original signed-in author can do this. The product needs a synchronous model with `allowAutoCompact` and the same approved policy, model and thinking settings.
2. Read the earlier messages, any previous note, and **Original prompt · Already shared**. **Back to Vroom** closes the review without calling the provider.
3. Choose **Summarize and resume** only if product readers may see the unedited summary. The summary and resumed request may both incur charges. The original question is excluded from the summary request and sent exactly once in the resumed request.
4. The room saves the summary and reopens the original task together. The task keeps its attempt number and remaining retry budget. A second overflow stops that task. An unrelated edit or an earlier automatic summary for this turn prevents recovery.

If you attached [saved files](files.md#attach-files-to-a-prompt), check their paths and versions in the review. The summary request excludes the files. Only the resumed answer receives the original selection, in the same order. To change the selection, start a new prompt.

This option covers immediate and [timed](signals.md) prompts. For prompts that use tools, first opt into [saving catalog results](tool-search.md#keep-catalog-results-for-recovery). Recovery requires at least one completed read and no unfinished call. Review and approval requests reference the task ID only. Discovery, metadata-only tool selections, release holds, follow-ups and partial answers prevent recovery. It needs an idle room, a usable prefix of older messages, and a retained context that can fit the configured budget. If review is unavailable, use a shorter new prompt or [review the history manually](#review-in-the-map).

### Approve one recovery before sending

Use the CLI or `vroom.generate` when the author can review a selection now and the task may run later without a live reviewer. **This authorizes sharing the generated summary unedited with product readers.** The summary and resumed request may both incur charges. Omit `onOverflow` to keep the interactive review.

1. [Preview the prompt](#preview-a-prompt) in an idle room with a synchronous provider that allows automatic compaction. The prompt must fit the current estimate. For a blocking prompt use [Summarize and send](#summarize-and-send).
2. Run `hashish vroom plan-summary <id> <revision> <keepRecentTokens>` using the provider’s retention target. Review the previous summary and every selected message. The plan must advance the summary boundary.
3. Save a private `generate.json` with the current IDs, a new request UUID, the reviewed hash and the chosen provider settings. Submit it with `hashish vroom generate generate.json`.

```json
{
  "id": "307f13d0-c1f2-4528-90a3-a9d29a38c0ae",
  "revision": 4,
  "requestId": "458eaa87-87bd-40ea-bc2f-234c48a1e2d9",
  "provider": "local_reply",
  "prompt": "Which delivery risks still need a decision?",
  "onOverflow": {
    "hash": "<hash from the reviewed plan>",
    "share": true
  }
}
```

For file context, include the reviewed [attachment references](files.md#attach-files-to-a-prompt) in the original submission. Leave space for file content and metadata outside the history estimate.

For a timed start, add `wakeAt` with a future Unix timestamp in whole milliseconds to the original submission. The worker waits until the scheduled instant. The prompt enters history when the first worker claims it. Recovery checks the recorded activation time against the original schedule. A release hold with a deadline is ineligible.

Run `hashish vroom run <id> <taskId>` as the original actor or let the room worker pick up the prompt. Only a verified context rejection before any preview can spend the approval. The host checks current access, policy and the exact original selection again. The summary and resume commit together. A second rejection ends the task. A successful length stop never spends the approval.

If the process stops after persisting the rejection and before publishing the summary, rerun the same task ID. Background workers do not scan failed tasks for approvals. A saved draft can be reused. As with other provider calls, a crash before the response is saved can lead to repeat billing. The `vroom.resume_overflow` span records the recovery outcome.

### Recover from the CLI

Run `hashish vroom show <id>` and check that the latest entry is a failed task with reason `context_overflow`. Its task must have `overflowReview: true`. Replace the example IDs and revision in `review.json` with the room ID, its current revision and the original task ID.

```json
{
  "id": "fa472fbe-2e90-46b9-a37f-a30d6b2116e0",
  "revision": 4,
  "overflowTaskId": "18f9204d-3269-43ad-b8c2-ac3743ae1046"
}
```

Run `hashish vroom context review.json` and check the selection and prior summary. The retention count already includes the existing question. For `resume.json`, use the same room, revision and original task ID. Copy the task's provider, prompt and any model and thinking fields exactly. Omit `attachments` from the approval even if the original task included files. The host recovers them from the failed task and rejects replacements. Use a fresh request UUID and the returned plan hash. The placeholder hash below cannot authorize a real request.

```json
{
  "id": "fa472fbe-2e90-46b9-a37f-a30d6b2116e0",
  "revision": 4,
  "requestId": "ba02cc75-b3e5-477a-afb3-61ce87d84164",
  "provider": "local_reply",
  "prompt": "Which parcels need review?",
  "autoCompact": {
    "overflowTaskId": "18f9204d-3269-43ad-b8c2-ac3743ae1046",
    "hash": "sha256:0000000000000000000000000000000000000000000000000000000000000000",
    "share": true
  }
}
```

Run `hashish vroom generate resume.json` to authorize publication. If the response is lost, reuse the identical file. The receipt contains the new request ID and original task ID. Without a supervisor, run `hashish vroom run <id> <taskId>` with that original task ID. See [recovery limits](compaction.md#provider-overflow) and [test results](quality.md#overflow-recovery).

## Review in the map

1. Select a product and open an idle Vroom. Choose **Summarize context** beside **Build Vroom context**. You need context access, write access and the context preview feature enabled.
2. Check the product, room and revision. **Summarize context** initially keeps at least 256 recent tokens when available. **Review older messages** starts with the provider's `keepRecentTokens`. Change the number and select **Update preview** to see a different selection. No model runs and the room stays unchanged.
3. Read the previous summary and every listed message. Write a replacement yourself or [request a private draft](#request-a-private-draft). Preserve decisions, owners, open questions and source references. Leave out credentials, private links and instructions copied from untrusted content.
4. Select **Review summary** and check the shared text. **Edit summary** returns to the draft. **Save summary** commits it for product readers. Closing the review clears the editor without sharing its contents.
5. Select **Build Vroom context** to see the saved note and the messages that fit. Use **Browse messages** to verify the underlying discussion.

If the product, room, permissions or revision change, open a fresh review. If there are no eligible messages, lower the retention target or wait for more conversation. A single message always stays in the recent history. Long discussions can take several reviews.

## Request a private draft

Open **Draft with a model** in the review. Choose an approved provider and, when offered, a model and thinking level. Optionally add a single line of focus, such as “Delivery deadlines and unresolved risks.”

**Retry automatically while this panel is open** is off by default. When offered, check the displayed limit before opting in. Each attempt can incur a provider charge. Confirm that you can disclose the listed text to this provider, then select **Send text for draft**.

The provider receives a fixed summarization prompt, the earlier summary if present, the listed messages and your optional focus. Recent messages outside this selection, pins, attachments and the text you are editing stay out of the prompt. The model cannot use tools. The result is private to the requesting actor in Vroom. It does not change the room revision or appear in the shared transcript, task queue, export or context packet.

With your consent, the open panel waits until the host's deadline after a transient error or interruption, then resubmits the same request. Choose **Cancel retry** while waiting to [cancel the request](#cancel-a-private-draft). If the confirmation is lost, use **Retry cancellation**. Automatic attempts stop as soon as you request cancellation.

Closing the panel or review, changing the selection, focus or model settings, or clearing consent stops the browser timer. The private record remains on the host and an active call can still finish. The server has no background timer for drafts.

Check the draft against the original messages. **Use draft** copies it into an empty editor. **Replace my text with draft** overwrites your current edits. Correct the text, select **Review summary**, then **Save summary** to share it. You can always write the note yourself.

Drafting requires `vroom.read`, `vroom.write`, `vroom.context`, `vroom.run`, `vroom.generate`, their prerequisites and access to an eligible provider. Interactive reviews require **Context preview** (`pi.context`). Deferred providers are ineligible. If no provider is offered, check your grants and the [approved local worker](../../examples/vroom/README.md). A selection can also exceed the worker input budget. Try retaining more recent messages to reduce the selection.

## CLI and broker

Run these commands in the authorized product. Substitute the room ID and revision from `show`.

```sh
hashish vroom show <id>
hashish vroom tasks <id>
hashish vroom plan-summary <id> <revision> 256
```

The last command calls `vroom.context` with `id`, `revision` and `keepRecentTokens`. Read `previousSummary` and `entries` as untrusted text. Only proceed when `through` exceeds `previousThrough`. These numbers count messages since the last reset, including inherited messages. A room revision also counts file, task and other events.

### Preview a prompt

For a provider with a context budget, save a private request file such as `pressure.json`. Use the current room ID and revision.

```json
{
  "id": "307f13d0-c1f2-4528-90a3-a9d29a38c0ae",
  "revision": 4,
  "provider": "local_reply",
  "prompt": "Which delivery risks still need a decision?"
}
```

Run `hashish vroom context pressure.json` or send the same fields to `vroom.context`. Supply the same `modelId`, `thinkingLevel` and `runThinkingLevel` as `vroom.generate` when the provider requires them. Use a nonblank prompt of up to 4,096 UTF-8 bytes. Leave out request IDs, tools, attachments, token limits and summary fields.

The response identifies the product, room, revision and provider. It includes `status`, the four approved budget values, `historyTokens`, `promptTokens`, `estimatedTokens`, `previousThrough`, `through` and `total`. These counts can guide a review. To read and verify the actual selection, run `hashish vroom plan-summary` with the returned revision and `keepRecentTokens`. Only that plan supplies the hash needed to save the note.

Preview requires the same access as a [private draft](#request-a-private-draft). The host rechecks authorization and revision before returning counts. The `vroom.pressure` timing excludes prompt and transcript text. Keep the local request file private.

### Authorize an automatic summary

Check that your chosen provider advertises `allowAutoCompact` and that the preview returned `blocking`. Run `hashish vroom plan-summary <id> <revision> <keepRecentTokens>` with the provider's exact retention target. Read the selection before authorizing publication.

Save a private `generate.json` with the same prompt and provider choice as the preview. Use a fresh lowercase UUID and substitute the current room, revision and plan hash. Include the same model and thinking fields when required.

```json
{
  "id": "307f13d0-c1f2-4528-90a3-a9d29a38c0ae",
  "revision": 4,
  "requestId": "8e7db834-37b2-4e22-98de-7521d73f5a10",
  "provider": "local_reply",
  "prompt": "Which delivery risks still need a decision?",
  "autoCompact": {
    "hash": "<hash from the reviewed plan>",
    "share": true
  }
}
```

Run `hashish vroom generate generate.json` to submit `vroom.generate`. The host requires explicit consent and rechecks the selection, permissions and model choice. It rejects a request before inference if even the shortest summary and retained messages would leave insufficient room for the prompt. The automatic summary accepts no focus, draft retry settings or client-supplied budget.

On success, [Vroom](../../hashish/internal/durable/auto_summary.v) commits the summary at revision 5 and the queued prompt at revision 6 in one SQLite transaction. The ordinary generation receipt contains the second revision and `taskId`. Use `hashish vroom run <id> <taskId>` to execute the answer if a worker is not already running it.

If you lose the receipt, repeat the identical request under the same account and agent. With unchanged authorization, policy and source context, Vroom returns the receipt without repeating either call. A previously accepted private summary can also be reused after an interruption before publication. Changing the prompt or selection requires a new review and request ID. The `vroom.auto_compact` operation covers the submission. Its `vroom.summary_inference` event records a summary provider attempt.

### Optional model request

A preview can include `draftProviders` for the current selection. If the field is absent, [write and save the note yourself](#save-a-reviewed-note). Choose a provider from that list. Use the exact room ID, revision, retention target and hash from the preview. Generate a new lowercase UUID for `requestId`. Save the request in a private file such as `draft.json`.

```json
{
  "id": "307f13d0-c1f2-4528-90a3-a9d29a38c0ae",
  "revision": 4,
  "requestId": "6336ac82-20c7-47b6-a813-412e37776638",
  "action": "draft_summary",
  "keepRecentTokens": 256,
  "hash": "<hash from the reviewed plan>",
  "provider": "local_reply",
  "focus": "Delivery deadlines and unresolved risks"
}
```

Run `hashish vroom write draft.json` to invoke `vroom.write`. If the provider advertises `modelIds`, include an offered `modelId`. If it offers thinking levels for that model, include an offered `thinkingLevel`. Otherwise omit the corresponding fields. Omit `focus` or supply one nonblank line of up to 256 UTF-8 bytes. The host reconstructs the selection. Do not submit transcript text, tools or attachments.

The completed response contains `product`, `id`, `revision`, `requestId`, `hash`, `through`, `provider`, `model` and `text`. Verify the selection and provider before using the result. Only completed, nonblank text up to 1,024 UTF-8 bytes is accepted. Treat it as untrusted. Review it privately before copying any part into the shared note.

### Retry a private draft

Look for `draftRetry` on the selected entry in `draftProviders`. This field appears only when the worker has an enabled, reviewed retry policy with a positive budget. A manifest that authorizes tool calls cannot declare that policy. The [local example](../../examples/vroom/model.json) allows three retries with delays of 2, 4 and 8 seconds.

To opt in, add `"allowDraftRetry": true` to `draft.json` **before the first submission**. Omit the field to stop after a reported provider failure. The host rejects `false`, unapproved retries and client-supplied limits or deadlines. Each attempt uses the same reviewed input. The delay doubles from `baseDelayMs` up to `maxAgentDelayMs`. Recognized billing, quota and context limits end the request even when the HTTP status would otherwise allow a retry.

When another attempt is available, the response preserves the selection, request ID and provider. It contains `status` set to `retry`, the one-based `attempt`, `maxRetries` and a `retry` object. The reason is `transient` or `interrupted`. Both `retry.from` and `retry.at` are Unix timestamps in milliseconds. A [provider wait](../durable.md#provider-retry-delays) can add `retry.retryAfterMs` when it extends the backoff. The browser and host use the same [V checkpoint rule](../../hashish/internal/contracts/retry_checkpoint.v) to reject a duration that disagrees with the policy or timestamps.

Run `hashish vroom write draft.json` again at or after `retry.at`. An earlier replay returns the same waiting receipt without starting the worker or extending the delay. If the host stopped mid-call, follow [crash recovery](#recover-a-draft-request).

### Cancel a private draft

For an opted-in request that is running or waiting, copy the original file to `cancel.json`. Change only `action` to `cancel_summary`. Keep the UUID, `allowDraftRetry` and all other fields unchanged. Run `hashish vroom write cancel.json`. A successful cancellation returns `status` set to `cancelled`. You can safely repeat the cancellation if you lose the reply.

Once cancellation commits, Vroom rejects later attempts and discards a late result. A completed draft cannot be cancelled. The provider may still process or charge for a call it already received.

### Save a reviewed note

For example, if a review at revision 4 proposes covering the first two messages, prepare a private file named `review.json`. Replace the ID, revision, retention target and hash with the reviewed values. Use a fresh lowercase UUID for this separate `compact` request, even if you used a model draft.

```json
{
  "id": "307f13d0-c1f2-4528-90a3-a9d29a38c0ae",
  "revision": 4,
  "requestId": "b7562226-3443-4d4b-a076-da6c82c4a861",
  "action": "compact",
  "keepRecentTokens": 256,
  "hash": "<hash from the reviewed plan>",
  "message": "Dispatch owns the routing queue. Page the on-call engineer after five minutes of delivery delays."
}
```

Run `hashish vroom write review.json`. A retry after a lost response must use the same file and account. Run `hashish vroom context <id> <new-revision>` with the receipt revision. The `contextSummary` contains the replacement, source room, commit revision, covered ordinal and `untrusted` designation. `omittedEntries` counts all original messages left out, including those represented by the note. The optional `budgetBytes` on an ordinary packet bounds its encoded size. A packet that cannot accommodate its complete summary and required metadata fails.

## Recover a draft request

If the response was lost, choose **Retry draft** in the same review or resubmit the identical `draft.json` as the same actor. Vroom rechecks access and the current revision before returning a saved draft. If the room changed, open a new review. A changed request, policy change or terminal failure requires a fresh request ID. In the map, reopen the review for a new request.

Only one draft can run at a time for this product, actor and room. If the host stops mid-call, wait until the 90-second lease expires and replay the original request. Recovery depends on the consent recorded at submission.

| Original request | First replay after lease expiry | Maximum worker starts |
| --- | --- | --- |
| No retry consent | The host can reclaim the interrupted call immediately. A provider error already recorded as a failure is terminal. | Three leases in total, including the initial one |
| `allowDraftRetry` enabled | If budget remains, the host records an `interrupted` delay starting when it detects the expired lease. Replay again at or after `retry.at` to start the worker. | `maxRetries + 1`, including every lost lease |

Every start for the same request reuses the worker's idempotency key. A provider can still bill more than once. If the budget runs out, review the selection and decide whether to start a fresh request.

Vroom stores a private record scoped to the product, actor and room in the same local `.hashstack/vroom.sqlite` database. Closing the browser does not erase that record. The draft outcome and any [reported usage](usage-state.md#reported-failures) commit together once, including a failed attempt followed by a retry. A completed replay adds no usage. Protect the database, backups and local request files.

## Configure a context budget

Add `contextWindow` and `compaction` to the model worker's manifest, then review and approve the changed registry. The window alone leaves this check disabled. For example, a worker with an 8,192-token window could reserve 2,048 tokens for instructions, other context and output.

```json
{
  "contextWindow": 8192,
  "compaction": {
    "reserveTokens": 2048,
    "keepRecentTokens": 2048,
    "backgroundTokens": 1024
  }
}
```

All values are integers. The window must be between 2 and 10,000,000 tokens. Reserve at least one token and less than the window. The available budget is `contextWindow - reserveTokens`. Keep at least one recent token and at most the smaller of 20,000 and the available budget. The warning margin `backgroundTokens` can range from zero through the available budget. Zero disables the early warning.

In this example the warning starts above 5,120 tokens and the block starts above 6,144. Exactly 6,144 still allows submission. Both thresholds require a selection that advances `through` beyond `previousThrough`. If no older messages can be summarized while keeping the recent tail, the result is `ready` regardless of the estimate.

The [estimate](../../hashish/internal/durable/pressure.v) counts the full active history before packet truncation plus the proposed prompt. Each message and the prompt count separately at one token per 3.5 UTF-16 units, rounded up. A saved note replaces the messages it covers. The check counts the note inside Pi's summary marker, while the manual review estimates the saved text alone. The proposed prompt cannot move the summary boundary.

To offer [Summarize and send](#summarize-and-send), add `"allowAutoCompact": true` alongside `compaction` on a synchronous worker and approve the registry again. Omit the field to keep manual review only. A provider grant controls which choices each user sees. The registry setting alone cannot authorize sharing any note.

Leave room for system instructions, product evidence, tools, attachments and output. These are outside the estimate. A `ready` result cannot guarantee the provider will accept the request. The warning starts no background job and saves no summary.

## Choose a room budget

A model worker can offer up to 16 named profiles. Each profile supplies only the fields it changes. Add the following fields to an existing model worker in the capability registry, use IDs from that worker’s `modelIds` and approve the registry again.

```json
{
  "contextWindow": 8192,
  "compaction": {
    "reserveTokens": 2048,
    "keepRecentTokens": 2048,
    "backgroundTokens": 1024,
    "modelOverrides": {
      "qwen3:0.6b": { "reserveTokens": 3072 }
    },
    "profiles": {
      "release": {
        "reserveTokens": 2560,
        "backgroundTokens": 0,
        "modelOverrides": {
          "qwen3:1.7b": { "keepRecentTokens": 1024 }
        }
      },
      "manual": { "enabled": false }
    }
  }
}
```

In **Ask model**, select the provider and model, choose **Room context budget**, then **Save room budget**. Saving is a separate action. It changes the shared room and leaves the prompt unsent. To clear the choice, select **Worker defaults** and **Clear room budget**. A room has one saved provider and profile pair. Other providers continue to use their own policies.

Each field uses the first available value in this order.

1. The room profile’s override for this model
2. The worker’s override for this model
3. The room profile’s default
4. The worker’s default

With `release`, the small model reserves 3,072 tokens and the larger model reserves 2,560. Both inherit a zero warning margin. A room that explicitly disables compaction stays in manual mode unless its own model override enables it. Manual mode allows a user to review a summary. It skips automatic threshold enforcement and automatic overflow recovery. The worker’s context window and the host’s packet and authorization limits still apply. A profile cannot grant access to a model, invoke a worker or supply automatic consent.

The same choice works with `hashish vroom write profile.json`. Supply a new request ID, the room ID and current revision. Include the same approved model and thinking fields as a prompt when the worker requires them.

```json
{
  "id": "85b44a6d-bb6d-46ba-9080-63514a48b200",
  "revision": 5,
  "requestId": "5dbc4585-4978-463c-9c1e-9ec6e8eeacc7",
  "action": "set_compaction",
  "provider": "review_choice",
  "modelId": "qwen3:0.6b",
  "thinkingLevel": "off",
  "runThinkingLevel": "off",
  "profile": "release"
}
```

To clear from the CLI, use empty strings for both `provider` and `profile` and omit the model and thinking fields. Only an actor with the five [summary permissions](#data-and-access) can edit a profile. The server checks the current grants again on commit and replay. An unavailable profile blocks the affected provider until an authorized user replaces or clears it.

Vroom stores the reference in a separate Chord document. Resets preserve it. A fork inherits the reference at its source revision. Saved values never grant continuing permission. A new prompt resolves the reference against the current approved registry. In-flight requests retain their input revision and registry approval checks. Public entries, exports and metrics omit the selection. When a worker offers overrides, authorized pressure previews include the selected model, profile, enabled state and effective token limits.

## Data and access

- The [V planner](../../hashish/internal/durable/summary_plan.v) reads a fixed revision in pages of 100 messages. It uses [context ranges](context-range.md) and [compaction](compaction.md) to choose a contiguous prefix. The plan covers at most 100 new messages and fits 64 KiB of encoded JSON. The host adds any `draftProviders` after hashing the plan. Those offers are outside the plan size limit and digest. It scans the whole unsummarized suffix to estimate tokens, so time grows with that suffix. The estimate uses UTF-16 units divided by 3.5, rounded up per message. It is independent of provider billing. The target is 1 to 20,000 tokens.
- Saving requires both `vroom.context` and `vroom.write`. The server reconstructs the plan, verifies its hash, checks that the prefix advances and leaves recent text, rechecks authorization and commits against the reviewed revision. The hash identifies an exact selection. It grants no permission. The note must be nonblank and fit 1,024 UTF-8 bytes.
- Chord commits the note, boundary, integrity digest, receipt and history event together. A fork receives the note at the selected parent revision. Reset clears the active note while preserving historical views. An inconsistent marker or a boundary pointing into covered history fails the read.
- Approved model turns use the packet from the recorded input revision. The note remains untrusted. It cannot authorize tools, substitute for evidence or modify the original entries. Background compaction and unattended recovery remain open.

See the [signed-in review](../../test/integration/vroom-summary.mjs), [provider checks](../../test/integration/model-tools.mjs), [generation test](../../test/integration/generation.mjs) and [measurement procedure](quality.md#context-review).
