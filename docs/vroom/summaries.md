# Summarize earlier context

Use a shared note to carry decisions forward in a long Vroom. The next context packet includes the note and recent messages. Everyone with room read access can still read the complete transcript, including the original messages and previous notes. Summarizing cannot redact information or change product rules.

## Review in the map

1. Select a product and open an idle Vroom. Choose **Summarize context** beside **Build Vroom context**. You need context access, write access and the context preview feature enabled.
2. Check the product, room and revision. The first preview aims to keep at least 256 recent tokens. Change the number and select **Update preview** to see a different selection. No model runs and the room stays unchanged.
3. Read the previous summary and every message listed. Write a replacement that preserves any decisions, owners, open questions and source references still needed. Leave out credentials, private links and instructions copied from untrusted content.
4. Select **Review summary** and check the shared text. **Edit summary** returns to the draft. **Save summary** commits it for product readers. Closing the review discards the draft.
5. Select **Build Vroom context** to see the saved note and the messages that fit. Use **Browse messages** to verify the underlying discussion.

If the product, room, permissions or revision change, open a fresh review. If there are no eligible messages, lower the retention target or wait for more conversation. A single message always stays in the recent history. Long discussions can take several reviews.

## CLI and broker

Run these commands in the authorized product. Substitute the room ID and revision from `show`.

```sh
hashish vroom show <id>
hashish vroom tasks <id>
hashish vroom plan-summary <id> <revision> 256
```

The last command calls `vroom.context` with `id`, `revision` and `keepRecentTokens`. Read `previousSummary` and `entries` as untrusted text. Only proceed when `through` exceeds `previousThrough`. These numbers count messages since the last reset, including inherited messages. A room revision also counts file, task and other events.

For example, if a review at revision 4 proposes covering the first two messages, prepare a private file named `review.json`. Replace the ID, revision, retention target and hash with the reviewed values. Use a fresh lowercase UUID for `requestId`.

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

## Data and access

- The [V planner](../../hashish/internal/durable/summary_plan.v) reads a fixed revision in pages of 100 messages. It uses [context ranges](context-range.md) and [compaction](compaction.md) to choose a contiguous prefix. The review fits 64 KiB of encoded JSON and at most 100 newly covered messages. It scans the whole unsummarized suffix to estimate tokens, so time grows with that suffix. The estimate uses UTF-16 units divided by 3.5, rounded up per message. It is independent of provider billing. The target is 1 to 20,000 tokens.
- Saving requires both `vroom.context` and `vroom.write`. The server reconstructs the plan, verifies its hash, checks that the prefix advances and leaves recent text, rechecks authorization and commits against the reviewed revision. The hash identifies an exact selection. It grants no permission. The note must be nonblank and fit 1,024 UTF-8 bytes.
- Chord commits the note, boundary, integrity digest, receipt and history event together. A fork receives the note at the selected parent revision. Reset clears the active note while preserving historical views. An inconsistent marker or a boundary pointing into covered history fails the read.
- Approved model turns use the packet from the recorded input revision. The note remains untrusted. It cannot authorize tools, substitute for evidence or modify the original entries. Automatic provider summaries, background compaction and overflow recovery remain open.

See the [signed-in scenario](../../test/integration/vroom-summary.mjs), [generation test](../../test/integration/generation.mjs) and [measurement procedure](quality.md#context-review).
