# Stream live tool output in Vroom

A trusted job can show a bounded view of tool output while it runs. The [build example](../../examples/vroom/tool-output/main.v) runs a local check and shows the last two lines. It includes bytes that the producer omitted before sending its final chunk.

```sh
.tools/v/v -cc gcc run examples/vroom/tool-output
```

```text
Build passed
Ready
Omitted  |  517 lines  |  6742 bytes
```

To run this example alongside the seven other storage and job examples, use `node scripts/check-vroom-examples.mjs` from the repository root. It compiles two examples at a time, prints their output and checks each line.

## Connect a tool

Authorize the job, the exact tool and its audience before invoking it. The host supplies the implementation and observer in V. The stream never dispatches a name or loads code from the room. Use a fresh invocation for each running [job](jobs.md). A cancelled, released or finishing ticket cannot open a stream.

```v
limits := hashish.VroomToolLimits{tail: true, max_bytes: 4096, max_lines: 20}
result := work.stream(limits, inspect, show)!
```

- `inspect(out hashish.VroomToolStream) !` can call `out.text(text, none)` or `out.bytes(data, none)`. Bytes may split UTF-8 characters across deliveries. The stream replaces malformed sequences. Text must be valid UTF-8. `out.retained()` reads the current view without flushing an incomplete final character.
- `show(frame hashish.VroomToolFrame) !` observes progress and the final result. An observer may run on another thread. It receives sanitized text, byte and line drop counts, a terminal flag and a truncation warning on the terminal frame if bytes were dropped. Deliveries are serialized. An observer must return before the next delivery can start. Avoid waiting inside the observer for the tool to finish.
- `result` is the same frame sent on successful completion. The stream drains an in-flight observer, flushes incomplete UTF-8 and delivers one final frame even if no progress timer fired. A failed or cancelled attempt can end without a final frame. The host receives a generic error. The caller decides what to persist, publish and return. Retaining a stream handle after the tool returns gives no further access to its output.

The default is the beginning of the output, up to 50 KiB and 2,000 lines. Both limits can range from 0 to 1,048,576. Limits apply to decoded, unsanitized UTF-8. The screen text strips control sequences. Truncation counts measure data omitted by the window. A producer using `tail: true` may supply `hashish.VroomOutputSkip{bytes: n, newlines: lines, ends_with_newline: ended}` with its next chunk. Send enough subsequent output to fill the retained window. A skipped region discards the preceding tail. Only the producer knows the accuracy of these counts.

Progress uses the [Chord scheduler](../../hashish/internal/chord/progress.v) with a 100 ms minimum by default. Configure `interval_ms` from 0 to 3,600,000. It coalesces changes and charges the changed suffix at 100 KiB/s. The terminal delivery bypasses the delay. The caller may observe fewer intermediate frames than pushes.

## Trust and lifecycle

Only stream content already approved for the observer. Control filtering does not redact secrets. Avoid passing raw worker diagnostics and credentials. Keep credentials in the system keystore. This API adds no agent, CLI or network entry point. It does not save output to a room automatically. A trusted observer can project allowed fields into the job's declared state. Job recovery may run a callback again. Protect external effects with idempotency keys.

A cancellation prevents subsequent admissions. Code already executing must cooperate and finish. Callbacks and delivery are local. Nested tools, parking, hook rewrites, structured or image results, deferred publication into Pi's live document, terminal emulation and streaming provider responses remain separate work.

See [measurements](quality.md#live-tool-output), [the pinned comparison](../../scripts/vroom-tool-output-conformance.mjs), [native tests](../../hashish/internal/durable/tool_output_test.v) and [verification boundaries](../platforms.md).
