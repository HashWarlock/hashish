# Deferred review worker

The `ext.model-wait` example requests a poll after two seconds. A separate invocation can then poll for a fixed answer with synthetic usage or acknowledge a cancellation. Each invocation reads one frame and exits. The example makes no network calls, stores no data and requires no credentials. Any valid poll returns the same answer, so this worker cannot prove that a request was started.

## Run locally

From the repository root, use the V compiler and a new output location for the worker. These commands use a POSIX shell and GCC. On macOS use `-cc clang`. On Windows give the executable a `.exe` suffix.

```sh
.tools/v/v -cc gcc test examples/extensions/deferred-model
.tools/v/v -cc gcc -o ext.model-wait examples/extensions/deferred-model
```

Send a start frame followed by a newline and EOF.

```sh
printf '%s\n' '{"protocol":1,"kind":"tool","name":"ext.model-wait","input":{"requestId":"d7f72a44-a6f0-4c0b-a7e8-ac25c182d0c6","prompt":"Review the plan.","context":{}}}' | ./ext.model-wait
```

The worker requests a delay in milliseconds.

```json
{"protocol":1,"name":"ext.model-wait","deferred":{"pollAfterMs":2000}}
```

A host schedules a separate poll. To exercise the worker directly, send the same request ID by itself in `poll`.

```sh
printf '%s\n' '{"protocol":1,"kind":"tool","name":"ext.model-wait","poll":{"requestId":"d7f72a44-a6f0-4c0b-a7e8-ac25c182d0c6"}}' | ./ext.model-wait
```

The worker returns an ordinary model answer.

```json
{"protocol":1,"name":"ext.model-wait","output":{"text":"Deferred review complete.","model":"demo.wait","inputTokens":10,"outputTokens":3}}
```

## Cancel a request

While a request is pending, the host can send a cancellation in place of the next poll. Only the original request ID is required.

```sh
printf '%s\n' '{"protocol":1,"kind":"tool","name":"ext.model-wait","cancel":{"requestId":"d7f72a44-a6f0-4c0b-a7e8-ac25c182d0c6"}}' | ./ext.model-wait
```

The example has no external job to interrupt. Repeated cancellations produce the same acknowledgement and leave the example's fixed poll response unchanged.

```json
{"protocol":1,"name":"ext.model-wait","cancelled":true}
```

Invalid packets exit with a nonzero status and no reply. Poll and cancel packets cannot contain a prompt, context, provider handle or command. See the [worker SDK](../../../sdk/extension/README.md#deferring-a-model-answer) for the supported handler signatures and delay bounds.

## Check the process boundary

From the repository root, run `node test/integration/deferred-worker.mjs` with Node 24. To test an existing executable, append its path as the only argument. The check verifies repeated cancellation, rejects malformed envelopes and measures 32 pairs of fresh start and poll processes. The timings include worker startup and pipe I/O. Host scheduling and the two-second delay are outside this measurement.
