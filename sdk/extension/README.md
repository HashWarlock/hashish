# Write a Hashish worker in V

The worker SDK uses only V standard library modules. To build outside the harness repository, copy this directory to `sdk/extension` under your V project root and keep the reviewed SDK revision with your source. Build the worker as a separate executable.

1. Define input and output structs. Mark every top-level input field `@[required]` so a missing value fails even when `false` or zero would be valid. Use `@[json: 'productId'; required]` for fields with a different wire name. Use `i64` for integer fields.
2. Implement a function such as `fn score(ticket Ticket) !Score`. Validate domain constraints in that function. Return an error if you cannot produce a valid result.
3. Import `sdk.extension` and call `extension.serve[Ticket, Score](.tool, 'ext.score', score) or { exit(1) }` from `main`. The name and kind must match the approved registry. Reserve stdout for the SDK and keep credentials and diagnostics out of responses. Approved Vroom model workers can send [optional text progress](../../docs/extensions.md#model-progress) with `extension.preview(name, model, delta)!`.
4. Test the handler directly and use `extension.respond[Ticket, Score](body, .tool, 'ext.score', score)!` to check a complete protocol request. Pass a single JSON object without a line ending to `respond`. The executable reads that object followed by a newline and EOF. Each JSON body is limited to 65,536 bytes.

See the [score worker](../../examples/extensions/custom-tool/main.v) for a complete program. Its [tests](../../examples/extensions/custom-tool/main_test.v) cover the priority limits and the boolean wire type. The [routing example](../../examples/extensions/new-domain/main.v) keeps its [verified decisions](../../examples/extensions/new-domain/routing/routing.v) separate from the transport.

Hashish supplies the product ID to a connector and the scoped metrics snapshot to an exporter. A tool receives its validated arguments. The broker and host enforce registration, approval and schema checks. Workers run with the host account's OS permissions. Only install reviewed code.
