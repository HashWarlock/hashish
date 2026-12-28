# Local Vroom model worker

`ext.model-local` connects one stage of an approved Vroom generation to a local OpenAI-compatible chat server. The worker makes one HTTP POST to `http://127.0.0.1:11434/v1/chat/completions` using `qwen3:0.6b` and a 256-token completion budget. It sends no credentials and uses no proxy, redirect or automatic retries. The default build requests a single JSON completion without tool definitions.

The operator must run a trusted local server with that model available. Review its network access and logging policy before handling private product data. Loopback restricts where the worker connects. Any process able to own that port can receive shared room history, selected product evidence and the question. The worker neither installs a model nor starts the server.

For a [private summary draft](../../../docs/vroom/summaries.md#request-a-private-draft), the worker checks the fixed system template and sends the reviewed transcript, instructions and optional focus in one user message. It omits tools even in a build that supports catalog reads. Rebuild and approve the updated executable before enabling this feature. Review the model server’s retention policy. The result remains private in Vroom until the reviewer saves a shared note.

[Draft retries](../../../docs/vroom/summaries.md#retry-a-private-draft) require a reviewed retry policy and explicit consent. Each attempt starts a worker with the same provider idempotency key. Check how your model server handles repeated keys before enabling retries. A manifest that authorizes tool calls must omit the retry policy.

## Build and test

Run from the Hashish repository root with the [pinned V toolchain](../../../docs/platforms.md). The unit tests use synthetic responses and require no listener.

```sh
.tools/v/v -cc gcc test examples/extensions/local-model
export HASHISH_EXTENSIONS_DIR="$(mktemp -d)"
.tools/v/v -cc gcc -o "$HASHISH_EXTENSIONS_DIR/ext.model-local" examples/extensions/local-model
chmod 700 "$HASHISH_EXTENSIONS_DIR/ext.model-local"
shasum -a 256 "$HASHISH_EXTENSIONS_DIR/ext.model-local"
```

Use `-cc clang` on macOS. On Linux, `sha256sum` also prints the digest. On Windows, run PowerShell in a directory with private access controls.

```powershell
.tools\v\v.exe -cc gcc test examples/extensions/local-model
$dir = New-Item -ItemType Directory -Path (Join-Path $env:TEMP ([guid]::NewGuid()))
$env:HASHISH_EXTENSIONS_DIR = $dir.FullName
$worker = Join-Path $dir.FullName 'ext.model-local.exe'
.tools\v\v.exe -cc gcc -o $worker examples/extensions/local-model
(Get-FileHash $worker -Algorithm SHA256).Hash.ToLowerInvariant()
```

These commands stage a temporary build. Install production workers in a persistent, operator-controlled directory. Set `HASHISH_EXTENSIONS_DIR` in the trusted launcher to that absolute path. Follow the [extension installation checks](../../../docs/extensions.md#installation-and-trust).

### Allow bounded catalog reads

Build the nonstreaming worker with `-d local_model_tools` and register its new digest. Set `maxToolCalls` to 1 for a single read or 2 through 4 for sequential reads. Use a local model that understands OpenAI function calls. Omit the `retry`, `maxPolls` and `cancelDeferred` fields entirely, including a disabled retry policy. This flag works with the model selection and thinking flags. For private argument checkpoints, also enable [streaming](#enable-streaming).

```sh
.tools/v/v -cc gcc -d local_model_tools test examples/extensions/local-model sdk/extension
.tools/v/v -cc gcc -d local_model_tools -o "$HASHISH_EXTENSIONS_DIR/ext.model-local" examples/extensions/local-model
```

Follow the [per-prompt authorization steps](../../../docs/vroom/tool-search.md#allow-one-catalog-read). The host issues a separate request ID for each provider invocation. Two completed reads followed by an answer take three invocations.

Only an explicit `context.toolMode` of `read` enables the offer. Without it, `context.modelTools` remains untrusted context. The worker accepts 1 to 32 unique declarations with an object input schema and a name matching `^[a-z][a-z0-9_-]{0,63}$`. It advertises these functions with parallel calls disabled. The model can answer directly or propose one call without accompanying text.

The worker returns at most one protocol 1 `toolCall` proposal per request. The host authorizes and executes each read, then repeats the declarations on the next request. Each result contains a unique `id` of up to 128 ASCII letters, digits, underscores or hyphens, the offered `name`, an `arguments` string encoding one JSON object within 4,096 UTF-8 bytes and up to 16,384 bytes of `output`.

| Approved reads | First request | Later requests |
| --- | --- | --- |
| One | Omit `toolCallLimit` and both result fields | Supply one `toolResult` and omit `toolCallLimit` |
| Two through four | Set `toolCallLimit` to the approved integer and omit both result fields | Repeat the limit and send every completed result in order in a nonempty `toolResults` array |

The worker replays each completed read as an assistant call followed by a tool message. It treats the output as untrusted evidence. The model may answer early. At the limit the worker sends no functions and requires a text completion. It rejects repeated IDs, mixed result formats and histories beyond the limit.

The entire encoded read context must fit in 32,768 bytes, including all results. The worker removes `toolMode`, `modelTools`, `toolCallLimit`, `toolResult`, `toolResults`, `toolSearchDigest` and `initialToolCount` from the untrusted context message.

### Discover tools for one prompt

To let the model search for tools, approve `allowToolSearch: true` in the worker manifest with `maxToolCalls` from 2 to 4. Use the same catalog worker. Review the eligible names in `hashish vroom tools <id>` before authorizing discovery. The review covers up to 31 catalog skills and is independent of the branch’s saved tools.

For a generation request, set `includeTools`, `allowToolCalls` and `allowToolSearch` to `true`. Copy the current `toolSearch.digest` into `toolSearchDigest` and set `toolCallLimit` from 2 through the approved maximum. A two-call budget allows one search and one read. The model can also answer early.

The default discovery request offers only `tool_search` at first. Its query must be nonblank, single-line text up to 500 UTF-8 bytes. An optional integer `limit` selects one to eight matches and defaults to eight. Vroom returns plain text and appends the matched declarations to the next offer. A miss still consumes a call. The provider receives no review digest, candidate list or search control object.

To [use saved tools with search](../../../docs/vroom/tool-search.md#use-saved-tools-with-search), review `toolSearch.withSaved.names` and add `"includeSavedTools": true`. Set `toolSearchDigest` to `toolSearch.withSaved.digest`. The provider can call those aliases from the first request. Each call shares the same limit with discovery. Subsequent searches skip aliases that are already available.

Discovery leaves the saved branch selection unchanged by default. With [explicit approval](../../../docs/vroom/tool-search.md#save-matches-for-later), the host saves new matches privately. The host keeps both approval flags out of the worker and provider requests.

### Offer two models on one worker

Use the [model selection policy](../../vroom/model-choices.json) with a local Ollama server that has both models and supports `reasoning_effort` on `/v1/chat/completions`. Run the tests and build the worker in the private extension directory from the setup above.

```sh
.tools/v/v -cc gcc -d local_model_choices -d local_model_thinking -d local_model_finish test examples/extensions/local-model
.tools/v/v -cc gcc -d local_model_choices -d local_model_thinking -d local_model_finish -o "$HASHISH_EXTENSIONS_DIR/ext.model-choice" examples/extensions/local-model
chmod 700 "$HASHISH_EXTENSIONS_DIR/ext.model-choice"
shasum -a 256 "$HASHISH_EXTENSIONS_DIR/ext.model-choice"
```

Use Clang on macOS. On Windows, set `$worker = Join-Path $dir.FullName 'ext.model-choice.exe'` and add the same three defines to the PowerShell build. Replace the placeholder digest in the policy, review it and follow [Choose a model on one worker](../../vroom/README.md#choose-a-model-on-one-worker). Add `-d local_model_stream` for the streaming variant and update the digest.

The `local_model_choices` flag enables the required `modelId` field. Adding `local_model_thinking` requires an effective `thinkingLevel` on every start. The policy lists the supported levels for each model in increasing order. If you restrict the registry to one model, keep only that ID in both `modelIds` and `thinkingLevels`.

| Model ID | Effective level | Ollama `reasoning_effort` |
| --- | --- | --- |
| `qwen3:0.6b` | `off` | `none` |
| `qwen3:1.7b` | `off` | `none` |
| `qwen3:1.7b` | `high` | `high` |

Vroom checks the requested `thinkingLevel` and effective `runThinkingLevel` together. For example, a request for `medium` on `qwen3:1.7b` uses `high`. The worker receives only `thinkingLevel: "high"`. Direct callers must provide an exact supported level. The worker keeps the system prompt’s `/no_think` suffix for `off` and omits it for `high`. The endpoint and 256-token cap stay fixed.

Use a server that separates private reasoning from public answer text. The worker discards `reasoning`, `reasoning_content` and `thinking` fields. It rejects inline thinking tags in assistant text and mismatched model names. Only public answer text can enter previews and conversation history. Verify the server’s own logging policy before handling private data.

With `local_model_stream`, `local_model_choices` and `local_model_thinking` enabled together, the worker can send a [thinking status](../../../sdk/extension/README.md#signal-thinking-activity) for the high setting. Only the first separate reasoning event before public text can trigger it. Streaming summaries and disabled thinking do not send the signal. Rebuild and approve the worker digest after upgrading the host.

An existing four-field worker can continue using `local_model_choices` without `local_model_thinking`. Its policy must omit `thinkingLevels` and `input.thinkingLevel`. That build leaves `reasoning_effort` out of the HTTP request.

### Enable streaming

For a provider with Chat Completions streaming and usage reporting, add `-d local_model_stream` to the worker build command. Compute the new executable digest and review the updated registry before using it. The operator chooses this mode at build time.

```sh
.tools/v/v -cc gcc -d local_model_stream test examples/extensions/local-model
.tools/v/v -cc gcc -d local_model_stream -o "$HASHISH_EXTENSIONS_DIR/ext.model-local" examples/extensions/local-model
```

For [catalog reads](../../../docs/vroom/tool-search.md#recover-a-streamed-read), compile with both `-d local_model_tools -d local_model_stream`. Register the new digest and set `streamToolCalls: true` alongside `maxToolCalls`. Require one function at index zero. The first tool fragment must include its ID, function type, offered name and argument string. Further fragments may omit the identity. End that call with `finish_reason` set to `tool_calls`, usage and `[DONE]`. A read turn buffers answer text until the host accepts it. Mixing text and a function fails the turn.

This build requests `stream: true` and `stream_options.include_usage: true`. The server must return HTTP 200 with uncompressed UTF-8 `text/event-stream`. Each event uses one `data:` line followed by a blank line. Use LF or CRLF. The first delta must identify the assistant. Each choice must use index zero and set `finish_reason` to null until `stop` for a text answer. Supply usage with the stop event or in a subsequent event with empty `choices`, then send `[DONE]`. Every JSON event must identify the configured model.

The worker forwards up to 300 nonempty text fragments to the host for provisional display. A later failure can interrupt a preview. A validated usage event followed by clean HTTP completion without `[DONE]` reports an interrupted attempt with counts. Earlier interruptions have no counts. The same text and wire limits apply across the entire stream. Missing usage, missing completion markers, duplicate JSON fields or unsupported deltas fail the request. There is no automatic fallback to a second inference.

The first public text frame includes [adapter timing](../../../sdk/extension/README.md#streaming-text) in milliseconds. Both the fixed model and model selection builds use this measurement in streaming mode. Upgrade Hashish before replacing the worker. See [provider streams](../../../docs/vroom/durable-telemetry.md#provider-streams) for the three clocks and their coverage.

## Retain length-limited answers

Use `-d local_model_finish` to accept both `stop` and `length` as the final reason in either mode. The worker returns a fifth field named `stopReason`. The default build rejects length stops. See [completion signals](../../../docs/vroom/completions.md) before enabling this option. All hosts and workers sharing the store must support empty assistant turns. Update the approved output schema and executable digest together. For the short-answer indicator, declare `"maxOutputTokens": 256` on the extension to match this worker’s fixed request limit. Omit it if you change to a variable limit.

## Register and use

1. Merge the [provider example](../../vroom/model.json) into the product's existing registry. Set the worker digest to `sha256:` followed by the 64 lowercase hex digits of the installed executable. Preserve existing tools, skills, principal restrictions and other workers.
2. Grant `vroom_generate` and `local_reply` only to the intended direct agent. The agent also needs the [Vroom prerequisites](../../../docs/vroom/README.md#cli-and-broker) for running tasks and building context. Review the resulting grants, including permission to invoke the provider skill directly.
3. Run `hashish review` and configure the launcher with the new approval digest. Sign in and open the product as the approved agent. Changing the model, endpoint or binary requires a new build, digest and review.
4. Run `hashish vroom list` to find a room ID and revision. Save a request like this in `generate.json`, using actual room values and a fresh lowercase UUID for the request.

```json
{
  "id": "6df2add0-28e8-46c0-8c99-91c617fc9268",
  "revision": 1,
  "requestId": "d7f72a44-a6f0-4c0b-a7e8-ac25c182d0c6",
  "provider": "local_reply",
  "prompt": "Which handoff risks does the pinned evidence support?"
}
```

Submit the prompt and execute its task as the same signed-in user and agent. The task ID equals the request ID. The following commands use the sample IDs.

```sh
hashish vroom generate generate.json
hashish vroom run 6df2add0-28e8-46c0-8c99-91c617fc9268 d7f72a44-a6f0-4c0b-a7e8-ac25c182d0c6
hashish vroom show 6df2add0-28e8-46c0-8c99-91c617fc9268
```

## Worker contract

For the default worker the broker supplies a protocol 1 tool frame with exactly `requestId`, `prompt` and `context` in its input. The model selection builds add the fields described above. The [SDK](../../../sdk/extension/README.md) bounds each frame at 65,536 bytes. The UUID travels in the `Idempotency-Key` header. A local server may ignore that key, so a resumed task can repeat inference.

The worker encodes the context without `entries` as a JSON object under `untrustedContext`. Each historical message uses `untrustedMessage` and its original `user` or `assistant` role. A missing role defaults to `user`. Other roles fail validation. The last user turn contains the original prompt. Treat model output as untrusted text and verify it against product records.

The request body is limited to 128 KiB. The connection uses a one-second write timeout and a 55-second read timeout. The broker caps generation at 60 seconds. For tests, build with `-d local_model_port=12345` using the port assigned to a disposable loopback fixture. This setting cannot change the host and is unavailable to runtime callers.

The default build requires HTTP 200 with JSON, the configured model, one completed assistant text and nonnegative integer token counts. Responses exceeding 80 KiB on the wire or 64 KiB decoded fail. Tool calls, refusals and incomplete wire data also fail. Both default modes return the same final SDK output.

```json
{"text":"The handoff lacks an owner.","model":"qwen3:0.6b","inputTokens":113,"outputTokens":7}
```

Prompt, history message and reply text each have a 4,096 UTF-8 byte limit. Token counts have a maximum of 10,000,000 each. A failure exits without printing the prompt, raw response or other diagnostics.

## Provider errors

Both builds validate the HTTP status and headers before processing the body. A verified HTTP 400 through 599 can produce an [SDK failure frame](../../../sdk/extension/README.md#reporting-model-failures). For HTTP 400, 413, 429, 500, 502, 503, 504, 520, 524 and 525 the worker checks a complete, uncompressed UTF-8 error body for [provider limits](../../../docs/durable.md#model-retry-policy). Supported media types are `application/json`, `application/problem+json` and `text/plain`. Nonempty JSON diagnostics must parse and contain no duplicate members. Headers, reason phrases and error text stay in the worker. Error responses never produce a preview.

For these ten candidate statuses, a complete JSON failure can report usage. The body must have exactly `error`, `model` and `usage`. The error requires a message and permits an optional code and type. The model must match the request. Counts are unsigned integers up to 10,000,000 each. An optional `total_tokens` must equal their sum. A malformed receipt fails locally. The worker sends only the typed failure and [bounded counters](../../../docs/vroom/usage-state.md#reported-failures) to the host.

```json
{"error":{"message":"Too many requests"},"model":"qwen3:0.6b","usage":{"prompt_tokens":19,"completion_tokens":2,"total_tokens":21}}
```

For eligible failures both builds support [provider retry delays](../../../docs/durable.md#provider-retry-delays). The worker checks a unique `Retry-After-Ms` first. If absent or malformed, it tries `Retry-After` as seconds or an IMF-fixdate such as `Mon, 02 Mar 2026 10:00:05 GMT`. Unsigned decimals round up to the next whole millisecond when needed. A zero, past date or unusable pair leaves the approved backoff in force. Duplicate headers invalidate the response. A delay above 60 seconds becomes a provider veto. The adapter reads only headers on a failed HTTP request. Neither body text nor an HTTP 200 error event supplies a delay.

An explicit context limit adds `contextOverflow: true` to the status. Vroom requires positive evidence even on HTTP 413 because a proxy may enforce an unrelated size limit. A missing body, unsupported media type or unrecognized diagnostic leaves the status unchanged. Billing, quota and subscription limits take priority over context limits. They add `providerLimit: true` only on otherwise retryable statuses. Neither signal permits a normal retry, and neither can authorize sharing history.

When inspecting an error body, the worker waits for HTTP framing to finish, including the last chunk of a chunked response. A truncated, oversized or invalidly framed error fails without a final frame. Text in an HTTP failure body can only suppress the normal status-based retry.

In an HTTP 200 stream, the provider can end a turn with a single error event. A preceding `event: error` line and a following `[DONE]` event are optional. The sole top-level key is `error`. It must contain a nonempty string `message` and may include a string `type` or a string or integer `code`. For example, this event indicates a transient disconnect.

```text
event: error
data: {"error":{"message":"Connection reset by peer"}}

```

The [stream classifier](../../../sdk/extension/stream_errors.v) recognizes the pinned provider patterns. A transient error can emit only `{"interrupted":true}` inside the worker failure frame. Quotas, context limits and unknown diagnostics fail locally. A completed answer, duplicate fields, a second error or a malformed envelope preclude recovery through this path. Rebuild and approve the worker digest to use the updated adapter.

Connection refusal, recognized socket errors, timeouts and early termination of a declared success response length report an interruption. A stream that ends cleanly between validated events after text has arrived also reports an interruption if it lacks the final marker. Earlier previews remain provisional. A malformed event, unsupported success media type, redirect or invalid completion fails without a final frame.
