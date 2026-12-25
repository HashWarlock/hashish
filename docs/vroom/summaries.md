# Summarize earlier context

Use a shared note to carry decisions forward in a long Vroom. The next context packet includes the note and recent messages. Everyone with room read access can still read the complete transcript, including the original messages and previous notes. Summarizing cannot redact information or change product rules.

## Review in the map

1. Select a product and open an idle Vroom. Choose **Summarize context** beside **Build Vroom context**. You need context access, write access and the context preview feature enabled.
2. Check the product, room and revision. The first preview aims to keep at least 256 recent tokens. Change the number and select **Update preview** to see a different selection. No model runs and the room stays unchanged.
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

When another attempt is available, the response preserves the selection, request ID and provider. It contains `status` set to `retry`, the one-based `attempt`, `maxRetries` and a `retry` object. The reason is `transient` or `interrupted`. Both `retry.from` and `retry.at` are Unix timestamps in milliseconds.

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

Vroom stores a private record scoped to the product, actor and room in the same local `.hashstack/vroom.sqlite` database. Closing the browser does not erase that record. A successful draft and its personal usage update commit together once. A completed replay adds no usage. Protect the database, backups and local request files.

## Data and access

- The [V planner](../../hashish/internal/durable/summary_plan.v) reads a fixed revision in pages of 100 messages. It uses [context ranges](context-range.md) and [compaction](compaction.md) to choose a contiguous prefix. The plan covers at most 100 new messages and fits 64 KiB of encoded JSON. The host adds any `draftProviders` after hashing the plan. Those offers are outside the plan size limit and digest. It scans the whole unsummarized suffix to estimate tokens, so time grows with that suffix. The estimate uses UTF-16 units divided by 3.5, rounded up per message. It is independent of provider billing. The target is 1 to 20,000 tokens.
- Saving requires both `vroom.context` and `vroom.write`. The server reconstructs the plan, verifies its hash, checks that the prefix advances and leaves recent text, rechecks authorization and commits against the reviewed revision. The hash identifies an exact selection. It grants no permission. The note must be nonblank and fit 1,024 UTF-8 bytes.
- Chord commits the note, boundary, integrity digest, receipt and history event together. A fork receives the note at the selected parent revision. Reset clears the active note while preserving historical views. An inconsistent marker or a boundary pointing into covered history fails the read.
- Approved model turns use the packet from the recorded input revision. The note remains untrusted. It cannot authorize tools, substitute for evidence or modify the original entries. Automatic summary scheduling, background compaction and overflow recovery remain open.

See the [signed-in review](../../test/integration/vroom-summary.mjs), [provider checks](../../test/integration/model-tools.mjs), [generation test](../../test/integration/generation.mjs) and [measurement procedure](quality.md#context-review).
