# Read a private provider stream

Use a [VroomProviderStream](../../hashish/api.v) inside an authorized V model callback to assemble one response. It accepts normalized assistant events from an adapter. A private preview can show approved status summaries alongside text and proposed tool arguments. Only completed ordinary text can pass through `answer()`.

```sh
v -cc gcc run examples/vroom/provider-stream
```

The [example](../../examples/vroom/provider-stream/main.v) uses synthetic data and prints two lines.

```text
Review in progress
Billing review complete.
```

## Receive Pi SDK events

Use `hashish.start_vroom_pi_call(binding, authorize)!` for a single SDK request. Supply the exact provider, API and model ID in `VroomPiBinding`. The [binding table](../../hashish/internal/durable/pi_provider_routes.v) follows the built-in chat and classifier imports at the pinned revision. The table identifies protocols. It cannot authorize a model or attest that a vendor offers it.

The trusted host checks `api` on `provider/api`, `usage` on `provider/model` and the grants below. Pass a fresh authorization callback that checks the signed-in principal, room, model policy and active generation. Supply only provider-approved summaries, sanitized tool arguments and public answer text. Keep credentials and opaque model internals out of events. Bound JSON before decoding. The caller owns network connections, vendor authentication and cancellation.

1. Create a new handle per attempt and `defer` its `close()`.
2. Call `push(sequence, packet)!` for each SDK assistant event starting at zero. The partial, final or error message must name the same provider, API and model. A classifier supplies one result at zero. This adapter accepts boolean probability answers.
3. Use `snapshot()!` for authorized private chat progress. A tool suggestion remains a proposal. `answer()!` releases only a stopped text answer or the accepted classifier probabilities. Terminal errors expose a reason and any reported usage through `receipt()!`. They do not expose diagnostics or partial content.
4. Read `receipt()!` after completion. The handle records the model usage once, preserving separate input, output, cache, optional breakdowns and provider totals. A classifier without usage reports `reported == false`. A duplicate final event cannot change the record. A host persisting the receipt should deduplicate by its attempt ID. This per-call record does not write to the shared room.

See the [public API test](../../hashish/pi_call_test.v) and [SDK comparisons](quality.md#provider-sdk-replay). The lower-level stream below accepts already normalized frames.

## Bind one request

Open the stream with `hashish.open_vroom_provider_stream(provider, model_id, authorize)`. Use a new stream for each attempt. Supply a short, non-reentrant permission check. The reader rechecks access when processing frames and returning data. All copies share one state. Call `close()` on completion, cancellation or disconnect.

| Required action | Target |
| --- | --- |
| `model` and `progress` | Provider and model ID joined by a slash |
| `thinking` | Same pair when the stream includes a provider-approved summary |
| `tool` | Each proposed tool name |

The adapter must strip credentials, opaque signatures, private model internals and unrestricted error bodies before calling the reader. Use only status summaries explicitly released by the provider for this recipient. Redacted blocks carry an empty string. Keep snapshots out of shared rooms, logs and telemetry. The reader holds progress in memory. Closing discards its references. Progress does not resume after a process exits.

## Normalize events

Send a decoded JSON object to `push(frame)` for each event. Every frame has a zero-based consecutive integer `sequence` and a string `type`. The adapter binds the stream to one response and preserves event order. A malformed frame, a gap or a lost permission invalidates the partial response.

| Type | Additional fields and rules |
| --- | --- |
| `start` | `provider` and `model` match the host selection. |
| `text_start`, `thinking_start` | Supply the next `contentIndex`, starting at zero. A thinking block may have `redacted` set to true. |
| `text_delta`, `thinking_delta` | Append string `delta` to the open block at `contentIndex`. Redacted blocks reject deltas. |
| `text_end`, `thinking_end` | Supply the final string `content` for that index. This replaces the partial string even if both have the same length. |
| `toolcall_start` | Supply the next `contentIndex`, unique `id` and authorized `name`. |
| `toolcall_delta` | Supply `contentIndex` and a string `delta` with the next part of the argument object. |
| `toolcall_end` | Supply `contentIndex` and the completed `toolCall` object. Its type, ID, name and arguments must agree with the tracked block. A complete object can also arrive without deltas. |
| `done` | Supply `reason` and a normalized `message` containing only `role`, `provider`, `model`, `stopReason` and `content`. All blocks must have ended. Require an exact match in start order. |
| `error` | Supply only `reason` of `error` or `aborted`. A setup failure can occur before start. |

Blocks can overlap and close in any order. `snapshot()` returns a detached copy of the private response in start order. At a terminal event, further frames are refused and the terminal snapshot stays stable. A `toolUse` stop requires at least one proposed tool. No event executes a tool. Submit any proposal to the capability broker through the normal host path.

A successful `stop` with ordinary text can return an answer for [a private turn](turns.md). The reader excludes summary blocks and applies the turn's text limits. Empty, truncated, deferred, aborted, failed and tool responses cannot supply an answer. A separate provider adapter handles accounting, error classification and recovery.

## Present the live answer

Call `stream.transcript(at, committed_at)!` on the private stream handle. Supply the response’s timestamp as a nonnegative, JavaScript-safe `i64` and the committed timestamps as `[]i64`. The first read binds the handle to `at`. Use one handle per response and a fresh timestamp for a retry. Reading before the first event returns an empty display.

Render `before`, `text` and `after` in that order. A summary becomes one `thought` indicator with ID `t:<timestamp>`. It stays active while the last part is thinking. Tool steps keep their IDs and source order. They start before the answer and move after it once a nonblank text part arrives. The projection contains no summary text or tool arguments. A provider error clears the display. Once `committed_at` includes `at`, even an older set of timestamps cannot show this preview again.

An authorized private host can use `stream.live_tool(at, id)!` to inspect a detached copy of an individual partial call after binding the view. This checks current permissions, the original timestamp and call ID. Do not send the result to the room, pass it to a tool or treat it as final input. A closed or revoked handle cannot return a selection.

The signed-in room path uses the same V ordering decisions on lease-bound checkpoints. Within a task, `streamSteps` uses the attempt number and a local catalog round identifier. It omits provider call IDs and raw arguments. Ordinary room text remains in `preview.text`. The catalog worker sends one approved read at a time, then the final answer. A private provider stream can interleave multiple blocks.

## Limits and evidence

One response allows up to 4,096 frames, 32 blocks, eight tool proposals, 16 KiB per text or summary block, 4 KiB per tool argument object and 32 KiB across block payloads. A frame is limited to 64 KiB and 4,096 decoded values. The host must bound the input before JSON decoding.

See the [native tests](../../hashish/internal/durable/provider_stream_test.v) and [timings](quality.md#private-provider-blocks). These cover the normalized event protocol. Individual provider transports, billing and signed-in multi-block presentation have separate coverage.
