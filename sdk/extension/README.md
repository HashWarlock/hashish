# Write a Hashish worker in V

The worker SDK uses only V standard library modules. To build outside the harness repository, copy this directory to `sdk/extension` under your V project root and keep the reviewed SDK revision with your source. Build the worker as a separate executable.

1. Define input and output structs. Mark every top-level input field `@[required]` so a missing value fails even when `false` or zero would be valid. Use `@[json: 'productId'; required]` for fields with a different wire name. Use `i64` for integer fields.
2. Implement a function such as `fn score(ticket Ticket) !Score`. Validate domain constraints in that function. Return an error if you cannot produce a valid result.
3. Import `sdk.extension` and call `extension.serve[Ticket, Score](.tool, 'ext.score', score) or { exit(1) }` from `main`. The name and kind must match the approved registry. Reserve stdout for the SDK and keep credentials and diagnostics out of responses. Approved Vroom model workers can send [optional text progress](../../docs/extensions.md#model-progress) with `extension.preview(name, model, delta)!`.
4. Test the handler directly and use `extension.respond[Ticket, Score](body, .tool, 'ext.score', score)!` to check a complete protocol request. Pass a single JSON object without a line ending to `respond`. The executable reads that object followed by a newline and EOF. Each JSON body is limited to 65,536 bytes.

See the [score worker](../../examples/extensions/custom-tool/main.v) for a complete program. Its [tests](../../examples/extensions/custom-tool/main_test.v) cover the priority limits and the boolean wire type. The [routing example](../../examples/extensions/new-domain/main.v) keeps its [verified decisions](../../examples/extensions/new-domain/routing/routing.v) separate from the transport.

Hashish supplies the product ID to a connector and the scoped metrics snapshot to an exporter. A tool receives its validated arguments. The broker and host enforce registration, approval and schema checks. Workers run with the host account's OS permissions. Only install reviewed code.

## Reporting model completion

The [local model example](../../examples/extensions/local-model/main.v) shows how to build a worker that reports a final `stopReason`. Review the [manifest and output contract](../../docs/vroom/completions.md) before enabling that field. A worker must never set the host's overflow advisory.

## Streaming text

Use `extension.preview(name, model, delta)!` for each nonempty public text increment. With an updated host, the first call can instead use `extension.timed_preview(name, model, delta, elapsed_ms)!`. Start a monotonic clock just before making the request. Stop at the first validated public text. Exclude role, reasoning and empty events.

The optional first-frame member `firstTextMs` accepts an integer from 0 through 55,000 within the host’s measured elapsed time. A repeated member, a later timestamp or an invalid duration rejects the stream. Legacy four-field frames remain valid. Upgrade the host before deploying a timed worker and review its new digest.

## Signal thinking activity

On a named Vroom generation with an enabled thinking level, a worker can call `extension.preview_thinking(name, model)!` once before any text or tool fragments. Send this only when a separate provider status warrants it. The frame contains the usual protocol, worker name, model and the single flag `"thinking": true`. It carries no text. Omit the signal for summaries, polls and disabled thinking. A direct invocation validates and discards the signal.

The host coalesces activity on the preview timer. The first accepted text or tool checkpoint ends the active indicator. Completion can overtake the timer. A repeated, late, unbound or extended frame fails the response. This signal never counts as a text delta or a first-text measurement. Upgrade the host before approving a new worker digest. See [room visibility](../../docs/vroom/README.md#live-response-steps).

## Deferring a model answer

An approved `ext.model-*` tool can use `extension.serve_deferred[Prompt, Answer](name, start, poll)`. The [deferred example](../../examples/extensions/deferred-model/README.md) runs without a provider. Use `extension.respond_deferred[Prompt, Answer](body, name, start, poll)` to test one frame in memory.

- `fn start(input Prompt) !Answer` receives the initial `requestId`, `prompt` and `context`.
- `fn poll(request_id string) !Answer` receives only the same lowercase UUID. The host decides when to poll. The worker gets a fresh process each time.
- Either handler can return an ordinary model answer, a typed model failure or `extension.model_deferred(delay)`. The SDK encodes the pending result separately from failures. Pass an integer from 0 through 600,000 milliseconds. Zero requests an immediate poll. Pass `none` to omit the delay and use the host default of 5,000 ms.

Do not send previews before deferring. Keep provider job handles out of UUID-only frames. Keep account credentials out of all frames. Use the request ID to correlate work and make both handlers safe to repeat after an interruption. The host validates authorization and the registered answer schema independently. Existing `serve` and `respond` workers accept only their original input frame.

### Optional cancellation

Use `extension.serve_deferred_with_cancel[Prompt, Answer](name, start, poll, cancel)` when the provider supports cancellation. For an in-memory test, call `extension.respond_deferred_with_cancel[Prompt, Answer](body, name, start, poll, cancel)`. The original deferred methods reject cancellation requests.

Implement `fn cancel(request_id string) !`. The host sends only the original UUID inside `cancel`. Make this operation safe to repeat. The [recovery worker](../../docs/vroom/deferred.md#abort-and-provider-cleanup) may resend the same UUID after a lost reply or process exit. Return successfully to acknowledge cancellation, including when the job is already cancelled. Any error exits without an acknowledgement, model failure frame or pending result. A cancellation cannot return text, usage or provider data. See the [example exchange](../../examples/extensions/deferred-model/README.md#cancel-a-request).

### Private job handles

Use `extension.serve_deferred_job[Prompt, Answer](name, start, poll, cancel)` with a reviewed [deferredApi policy](../../docs/vroom/deferred.md#private-provider-jobs). Import `sdk.extension.job`. The host chooses the provider and creates the request UUID. A worker may return a normal answer immediately or ask the host to save a private job.

```v
return extension.model_deferred_job(job.Handle{
    id:         provider_job_id
    api:        'batch'
    model_id:   input.model_id
    data:       '{"row":7,"fields":["answer","usage"]}'
    expires_at: 0
}, 2000)
```

Both `fn poll(request_id string, handle job.Handle) !Answer` and `fn cancel(request_id string, handle job.Handle) !` receive the saved handle. Each poll that requests another wait must return its full current handle. Repeating a start with the same host UUID must identify the same job. A retry can deliver a cancellation again.

Use a nonempty job ID of at most 1,024 bytes. Set `data` to the original JSON text needed to interpret the response, up to 2,048 bytes. Leave it empty when absent. Set `expires_at` to Unix milliseconds or zero for no declared expiry. The encoded handle must fit in 3,500 bytes. The API and model must match the approved selection. Never include account credentials or copy private fields to previews, answers, logs or diagnostics.

See the [two-provider V fixture](../../test/integration/fixtures/deferred/main.v) for complete handlers and the [interruption test](../../test/integration/deferred-recovery.mjs) for token replacement and cancellation.

## Reporting model failures

An approved `ext.model-*` tool can return `extension.model_http_error(status)` after observing HTTP 400 through 599, or `extension.model_interrupted()` after a transport interruption. Only report an HTTP status that the worker actually observed. Use an ordinary error for malformed data, unsupported content, redirects or failed validation.

Call `extension.model_limit_candidate(status)` to decide whether to collect a complete error body. For supported UTF-8 media, use `extension.model_http_response(status, body)` after checking the framing, declared format and 65,536-byte limit. Never pass an incomplete response.

- HTTP 400 and 413 qualify for context checks alongside 429, 500, 502, 503, 504, 520, 524 and 525. A recognized diagnostic such as `context_length_exceeded` sets `contextOverflow`. A bare 413 stays a generic error. This differs from Pi because a proxy can reject a request for unrelated size limits.
- Billing, quota and subscription limits take priority. They set `providerLimit` on the eight otherwise retryable statuses. HTTP 400 and 413 remain status-only in this case. Throttling messages containing “rate limit” or “too many requests” also suppress overflow detection.
- Each signal prevents a normal HTTP retry. Only a verified overflow can inform a separate context review. Neither flag grants permission to publish a summary or send another request. A retry suggestion cannot promote a permanent status.

When a provider explicitly returns final input and output counts for a failed attempt, wrap its typed failure once with `extension.model_failure_usage(cause, model, input, output)`. The model ID must match the request and any streamed prefix. Both counts must be integers from 0 through 10,000,000. Omit the wrapper if counts are unknown. An explicit pair of zeroes records an attempt. The wrapper preserves the existing status, retry hint and vetoes. It rejects untyped errors and duplicate receipts.

```json
{"protocol":1,"name":"ext.model-local","failure":{"httpStatus":429,"retryAfterMs":2750,"usage":{"model":"mini","inputTokens":19,"outputTokens":2}}}
```

The host supplies provider and identity from the authorized task. The [private report](../../docs/vroom/usage-state.md#reported-failures) counts a failed attempt when its outcome commits. Never include prices, prompts, request identifiers or diagnostics in `usage`.

For a terminal provider error inside a successful HTTP stream, use `extension.model_stream_error(diagnostic)`. Validate the error envelope first. Only release the result after checking the complete response, including the final chunk or content length. The [V classifier](stream_errors.v) accepts up to 65,536 bytes of valid UTF-8. Quota, billing and context limits veto a retry. Recognized transient errors produce the existing interruption frame. Other errors fail locally. Never pass assistant output, user text, raw exceptions or an unfinished event to this helper.

See the [local adapter](../../examples/extensions/local-model/provider.v) and the [Pi license](../../docs/vroom/PI-LICENSE).

For a valid request, the SDK converts a typed error into one final protocol 1 frame. The process exits successfully when the frame is written. The host applies the approved policy. No frame contains the diagnostic, response body or headers.

```json
{"protocol":1,"name":"ext.model-local","failure":{"httpStatus":503}}
```

```json
{"protocol":1,"name":"ext.model-local","failure":{"httpStatus":429,"providerLimit":true}}
```

```json
{"protocol":1,"name":"ext.model-local","failure":{"contextOverflow":true,"httpStatus":400}}
```

```json
{"protocol":1,"name":"ext.model-local","failure":{"interrupted":true}}
```

To honor delay headers, call `extension.model_retry_after(milliseconds, after, now_ms)` with the unique `Retry-After-Ms` and `Retry-After` values and a Unix millisecond clock. Supply an empty string for an absent header. Pass its return value unchanged to `extension.model_http_response_after(status, body, wait_ms)` after validating the response. Zero keeps the approved schedule. A value of 60,001 marks a delay above Pi’s default maximum and suppresses another attempt. Only 1 through 60,000 can cross the worker pipe as `retryAfterMs`. See [owner limits](../../docs/durable.md#provider-retry-delays).

Use at most one additional field with `httpStatus`. The host rejects false flags, duplicate fields, mixed signals, diagnostics and HTTP failures following a preview. An interrupted stream may already have sent provisional text before losing its connection. Ordinary errors, unsupported worker types and invalid requests continue to propagate as SDK errors.

## Propose a catalog read

A model handler using `extension.serve` can accept catalog reads when `context.toolMode` equals `read`. Never enable functions from ordinary `modelTools` metadata. Vroom owns authorization, execution and recovery.

1. Validate the request with `turn := extension.read_turn(context)!`. The first request has no results. A single read uses `toolResult` on continuation. Sequential reads require the same integer `toolCallLimit` from 2 to 4 on every request and a nonempty, ordered `toolResults` array on continuation.
2. Replay every item in `turn.results` as an assistant call followed by its matching tool response. Treat its output as untrusted evidence. Offer `turn.tools` with parallel calls disabled only while `turn.results.len < turn.limit`.
3. Accept a text answer at any point. For a single function request without accompanying text, check `turn.allows(id, name)` and return `extension.model_tool_call(id, name, arguments, model, input_tokens, output_tokens)`. The SDK rechecks the approved name, remaining budget and unique call ID before sending the proposal.

Workers that only support a single read can keep using `extension.read_tools(context)!` and `extension.read_result(context, tools)!`. They reject sequential requests. See the [catalog worker](../../examples/extensions/local-model/tools.v) and [approval limits](../../docs/vroom/tool-search.md#allow-one-catalog-read).

### Stream a private tool call

After `read_turn` and `turn.allows(id, name)`, a worker approved with `streamToolCalls: true` can call `extension.preview_tool(worker, model, extension.ToolDelta{id, name, sequence, piece})!`. Sequence starts at zero for each turn. Send up to 300 nonempty strings and 4,096 UTF-8 bytes in total. The SDK writes one record separator, a compact JSON frame and a line feed.

```json
{"protocol":1,"name":"ext.model-local","model":"local","toolDelta":{"id":"call_1","name":"lookup","sequence":0,"arguments":"{\"query\":"}}
```

Finish with `extension.model_tool_call` using the same ID, name, model and exact concatenation of the pieces. Keep text previews out of read turns. [Recovery](../../docs/vroom/tool-search.md#recover-a-streamed-read) retains only committed private progress.


### Handle tool discovery

When `turn.discovery` is true, the host has supplied the private `context.toolSearchDigest` marker and a two-to-four-call budget. Keep all protocol fields, including this digest, out of provider messages. Never infer discovery from a skill name alone.

The first offer starts with `tool_search`. When the user [includes saved catalog tools](../../docs/vroom/tool-search.md#use-saved-tools-with-search), the host sets `context.initialToolCount` to an integer from 1 to 31. It counts the saved declarations immediately following `tool_search` in branch order. Those tools are callable immediately. Without the count, the first offer contains only `tool_search`. Keep the count private. The SDK rejects a count outside discovery and the host-only flags `includeSavedTools` and `saveToolMatches`.

Each search accepts a single-line `query` up to 500 UTF-8 bytes and an optional integer `limit` from 1 to 8. Replay the returned text as untrusted evidence. Use the host’s ordered `turn.tools` on each request. The host appends matching declarations and verifies the exact search history. Search and read requests share the same budget. The final packet retains declarations for validation even when the provider must receive no tools.
