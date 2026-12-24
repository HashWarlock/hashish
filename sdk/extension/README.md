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

## Reporting model failures

An approved `ext.model-*` tool can return `extension.model_http_error(status)` after observing HTTP 400 through 599, or `extension.model_interrupted()` after a transport interruption. Never infer either result from provider text. Use an ordinary error for malformed data, unsupported content, redirects or failed validation.

Call `extension.model_limit_candidate(status)` to decide whether to collect a complete error body. For supported UTF-8 media, use `extension.model_http_response(status, body)` after checking the framing and the 65,536-byte limit. Never pass an incomplete response. The SDK recognizes quota, billing, subscription and context limits. It adds `providerLimit` only when a limit suppresses an otherwise eligible retry. A retry suggestion cannot promote a permanent status. See the [local adapter](../../examples/extensions/local-model/provider.v) and the [Pi license](../../docs/vroom/PI-LICENSE).

For a valid request, the SDK converts a typed error into one final protocol 1 frame. The process exits successfully when the frame is written. The host applies the approved policy. No frame contains the diagnostic, response body or headers.

```json
{"protocol":1,"name":"ext.model-local","failure":{"httpStatus":503}}
```

```json
{"protocol":1,"name":"ext.model-local","failure":{"httpStatus":429,"providerLimit":true}}
```

```json
{"protocol":1,"name":"ext.model-local","failure":{"interrupted":true}}
```

Send no previews for error responses. An interrupted stream may already have sent provisional text before losing its connection. Ordinary errors, unsupported worker types and invalid requests continue to propagate as SDK errors.
