# Summaries for private turns

A private [turn session](turns.md) can condense earlier messages while the model continues working. Recent messages stay in the prompt. The original history remains readable to the store owner. Compaction does not erase data.

Try the [Billing example](../../examples/vroom/summary/main.v) with a temporary product directory and local callbacks.

```sh
v -cc gcc run examples/vroom/summary
```

```text
Billing summary saved once. No provider usage.
```

## Choose when to summarize

Set `VroomTurnHost.compaction` to a `VroomCompaction`. Give it a version, an approved provider and model, a trusted `invoke` function and optional ordered hooks. Reopen with the same settings and callback versions. Bind the host to one authorized product and principal. In addition to the normal grants, check `summary` for `provider/model_id` and `beforeCompact` for every registered hook name. Losing a grant blocks access to previous context.

| Trigger | Behavior |
| --- | --- |
| Manual | Call `request_summary(uuid, focus)` with a fresh UUID and an optional focus. Reusing the same ID and focus returns the saved decision. A changed focus is rejected. |
| Background | Set a positive `context_window`. Above `context_window - reserve - background`, a foreground `step()` schedules a conversation task and can still run the model. |
| Blocking | Above `context_window - reserve`, the generation waits for its own summary. A failed or cancelled child leaves the generation's inputs unanswered. |

A zero window disables automatic scheduling. The host needs a valid cut that keeps recent context and preserves tool call groups. Each session allows one outstanding summary and up to 64 decisions. The task pins the selected entries, first retained entry and tail before any hook runs.

## Advance the work

Call `step_summary()` from a separate worker while driving `step()` for the foreground. The host controls worker scheduling and deadlines. Each call advances at most one checkpoint. Use `view().summary` for the task ID, phase, range, ownership and next poll time. An early poll or an idle worker returns JSON null. `summaryUsage` holds accepted model counts for this private conversation.

1. In `select`, each hook receives a fresh copy of the selected entries and messages. Return JSON null to pass, `{"kind":"decline"}` to finish or `{"kind":"summary","summary":"Billing approved"}` to supply text. A failing or malformed hook reports only its registered name to the optional `report` callback. The first valid decision wins. Both decisions skip model invocation and usage.
2. In `summarize`, the adapter receives an SDK request with a stable request ID, model, instructions and bounded transcript. Use an idempotent provider. An interruption before commit can repeat a request.
3. In `poll`, wait for `pollAt` in Unix milliseconds. The host restores a committed pending job by polling its original request ID. Set `max_polls` from 1 to 256 for deferred replies and `deferred_api` for private job handles. A missing, expired or mismatched handle blocks the poll. Only the system keystore holds private provider handles. The journal stores a random slot ID. Cleanup after commit is best effort.
4. A conversation-owned result goes through write admission. When busy, it stays `queued` until the next boundary, ahead of queued user input. A reset or handoff past the cut makes it `stale`. A blocking child writes directly. A completed provider result incurs usage once even if its marker later becomes stale.

Use `abort_turn(run_id)` to stop the current generation or `abort_summary(request_id)` to stop an outstanding selection, request or poll. A conversation-owned summary survives a foreground stop. Local abort fences publication and does not send a remote cancellation. A queued write has already completed its task. Use `reset_context(text)` only while idle. Drain callers with `close()` before reopening.

## Scope

Hooks and providers are trusted native code. Keep credentials out of callback text, focus and transcripts. Product storage includes the private conversation and decisions in readable form. The [signed-in room workflow](summaries.md) has separate permissions and delivery rules.

[Verification](quality.md#conversation-owned-summaries) covers the pinned Pi hook and placement behavior and V's deferred extension. Pi removes the deferred option on summary requests at the pinned revision.
