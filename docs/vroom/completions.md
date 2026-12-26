# Model completion signals

A Vroom can retain a useful answer when the model reaches its output limit. The dashboard labels it as potentially incomplete. If the provider returns no text, the room still records the attempt and its usage.

## Enable the worker

1. Upgrade every process reading the shared store first. Older search readers expect a message on every `respond` entry.
2. Follow the [local worker setup](../../examples/extensions/local-model/README.md). Add `-d local_model_finish` to the worker build. Add `-d local_model_stream` as well for a streaming server. Review the resulting executable and update its digest.
3. In the [model fragment](../../examples/vroom/model.json), add `"stopReason": "string"` to `extensions.ext.model-local.output`. Keep the four existing fields. Set `contextWindow` to the deployed model’s context window if known. For a worker with a fixed request limit, set `maxOutputTokens` to the original output limit before any provider adjustment. Both settings are optional. Review and approve the updated policy before starting a new turn.

For example, the following three fields belong directly under `ext.model-local`. Keep the other manifest fields.

```json
{
  "contextWindow": 32768,
  "maxOutputTokens": 256,
  "output": {
    "text": "string",
    "model": "string",
    "inputTokens": "integer",
    "outputTokens": "integer",
    "stopReason": "string"
  }
}
```

The default build and registry fragment retain the four-field reply and accept normal stops only. The enhanced build returns all five fields on every success. The broker rejects mismatched signatures. The `ext.model-*` prefix is reserved for these model interfaces. Rename generic tools using that prefix and review their grants before upgrading.

`maxOutputTokens` describes the worker’s request. It does not change the request. The example worker sends `max_tokens: 256`. The host accepts integers from 1 through 10,000,000 and requires the five-field reply. Omit this setting if the original limit varies or is unknown.

## Read a result

Inspect `task.result` or the corresponding `respond` entry. Only the host can add `contextOverflow: true`. An omitted window disables that advisory. An approved window is an integer from 1 through 10,000,000. Each token count must be an unsigned integer from 0 through 10,000,000.

| Provider outcome | Saved text | When the host sets the advisory |
|---|---|---|
| `stop` or legacy success | Valid nonblank text | Reported prompt tokens exceed the window |
| `length` with text | Valid nonblank text, marked as limited | Zero output tokens and at least 99% of the window used by the prompt |
| `length` without text | A receipt only, requiring zero output tokens and no saved preview | At least 99% of the window used by the prompt |

For a 1,000-token window, a normal stop at 1,000 receives no warning. A normal stop at 1,001 does. An empty length stop at 990 warns, while 989 does not. Chat Completions includes cached reads in `prompt_tokens`. The worker counts them once. Output tokens never increase the reported prompt size.

The host sets `recoverableLength: true` when the reason is `length` and the reported output count falls below the reviewed `maxOutputTokens`. For a limit of 256, a length stop at 255 qualifies. At 256 or 257 it does not. The signal can appear without a context window or alongside `contextOverflow`. A provider might have underreported the prompt or reduced the output budget. Neither signal establishes the cause.

Vroom commits each valid result and the submitting user's usage together. Replay does not charge again. Neither signal starts a retry, summary or another inference. A malformed response, a retracted preview or a revoked grant cannot publish an answer.

An empty receipt has no message ordinal, copyable message reference, search text or unread answer. It leaves the last answer revision unchanged. The host withdraws follow-ups that needed that answer, including their descendants. A limited reply with text remains untrusted and can enter subsequent context. Review it before relying on it.

## Preserve conversation order

For a valid zero-output length stop, the next [context window](../../hashish/internal/durable/window.v) preserves an empty assistant turn between the surrounding messages. The [worker](../../examples/extensions/local-model/main.v) accepts the `emptyTurn` marker only on an untrusted, empty assistant message. The provider receives the role and empty content. The receipt, usage and marker stay local.

The [index](../../hashish/internal/durable/empty_turns.v) follows earlier receipts at the selected revision. Forks read the frozen parent. A reset and the summarized prefix bound the history. Older stores use paged reads for gaps in the text index. Upgrade the host and worker together before resuming work. If a pending request’s frozen context no longer matches, review the current context and submit a new request.

## Reference and checks

The [source comparison](../../scripts/vroom-completion-conformance.mjs) exercises the pinned Durable answer path with a synthetic transaction, no selected hooks and an empty inbox. Pi settles both successful stop reasons. Its AI helper separately reports possible overflow. The fixture also captures the original-limit decision and the next conversation after an empty reply. Only a verified rejection can activate [approved overflow recovery](summaries.md#approve-one-recovery-before-sending).

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-completion-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/internal/durable/completion_test.v
.tools/v/v -cc gcc -d local_model_finish -d local_model_stream test examples/extensions/local-model
node test/integration/provider-completions.mjs
```

See [measurements](quality.md#successful-model-completions) for the denominators and [V contracts](../../hashish/internal/contracts/completion.v) for the text and window decisions.
