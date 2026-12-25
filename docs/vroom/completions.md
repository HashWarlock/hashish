# Model completion signals

A Vroom can retain a useful answer when the model reaches its output limit. The dashboard labels it as potentially incomplete. If the provider returns no text, the room still records the attempt and its usage.

## Enable the worker

1. Upgrade every process reading the shared store first. Older search readers expect a message on every `respond` entry.
2. Follow the [local worker setup](../../examples/extensions/local-model/README.md). Add `-d local_model_finish` to the worker build. Add `-d local_model_stream` as well for a streaming server. Review the resulting executable and update its digest.
3. In the [model fragment](../../examples/vroom/model.json), add `"stopReason": "string"` to `extensions.ext.model-local.output`. Keep the four existing fields. Optionally set `contextWindow` on that extension to the **deployed model's actual window** in tokens. Review and approve the updated policy before starting a new turn.

For example, the following two fields belong directly under `ext.model-local`. Keep the other manifest fields.

```json
{
  "contextWindow": 32768,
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

## Read a result

Inspect `task.result` or the corresponding `respond` entry. Only the host can add `contextOverflow: true`. An omitted window disables that advisory. An approved window is an integer from 1 through 10,000,000. Each token count must be an unsigned integer from 0 through 10,000,000.

| Provider outcome | Saved text | When the host sets the advisory |
|---|---|---|
| `stop` or legacy success | Valid nonblank text | Reported prompt tokens exceed the window |
| `length` with text | Valid nonblank text, marked as limited | Zero output tokens and at least 99% of the window used by the prompt |
| `length` without text | A receipt only, requiring zero output tokens and no saved preview | At least 99% of the window used by the prompt |

For a 1,000-token window, a normal stop at 1,000 receives no warning. A normal stop at 1,001 does. An empty length stop at 990 warns, while 989 does not. Chat Completions includes cached reads in `prompt_tokens`. The worker counts them once. Output tokens never increase the reported prompt size.

Vroom commits each valid result and the submitting user's usage together. Replay does not charge again. The advisory never starts a retry, summary or another inference. It cannot detect an underreported prompt. A malformed response, a retracted preview or a revoked grant cannot publish an answer.

An empty receipt has no message ordinal, copyable message reference, search text or unread answer. It leaves the last answer revision unchanged. The host withdraws follow-ups that needed that answer, including their descendants. A limited reply with text remains untrusted and can enter subsequent context. Review it before relying on it.

## Reference and checks

The [source comparison](../../scripts/vroom-completion-conformance.mjs) exercises the pinned Durable answer path with a synthetic transaction, no selected hooks and an empty inbox. Pi settles both successful stop reasons. Its AI helper separately reports possible overflow. Pi contributes an empty assistant entry to its conversation. Vroom keeps that outcome in the task log and omits it from text history. A successful usage warning cannot activate [recovery for rejected prompts](summaries.md#recover-a-rejected-prompt). Unattended recovery and additional formats remain [open](parity.md).

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-completion-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/internal/durable/completion_test.v
.tools/v/v -cc gcc -d local_model_finish -d local_model_stream test examples/extensions/local-model
node test/integration/provider-completions.mjs
```

See [measurements](quality.md#successful-model-completions) for the denominators and [V contracts](../../hashish/internal/contracts/completion.v) for the text and window decisions.
