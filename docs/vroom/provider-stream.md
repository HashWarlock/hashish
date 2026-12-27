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

## Limits and evidence

One response allows up to 4,096 frames, 32 blocks, eight tool proposals, 16 KiB per text or summary block, 4 KiB per tool argument object and 32 KiB across block payloads. A frame is limited to 64 KiB and 4,096 decoded values. The host must bound the input before JSON decoding.

See the [native tests](../../hashish/internal/durable/provider_stream_test.v) and [timings](quality.md#private-provider-blocks). These cover the normalized event protocol. Individual provider transports, billing and signed-in multi-block presentation have separate coverage.
