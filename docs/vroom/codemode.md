# Approve and resume tool calls

A private V host can let a model request a Billing review while reserving publication for an owner. The [example](../../examples/vroom/codemode/main.v) installs two synthetic tools. It closes the writer at the approval step and reopens it before answering. No service receives a request.

```sh
.tools/v/v -cc gcc run examples/vroom/codemode
```

```text
Billing  |  Direct call blocked
Billing  |  Waiting for review
Billing  |  Approved
```

## Set the permissions

Call `hashish.open_vroom_code(root, name, mode, owner, host, tools)` with a private directory and a unique store name per run. Create with `create` and reopen with `write`. The host supplies a signed-in principal digest, product, room UUID and current access checks. Resolve these from the authenticated session. Use a dedicated server-side approval route. Keep the session handle, worker callbacks, store and raw Chord access private.

| Host check | Decision |
|---|---|
| `session`, `codemode` | This principal can use this product, room and store. |
| `model`, tool name | Allow a direct call only to a tool registered with `model`. |
| `model`, `codemode` | Allow submission of a script. |
| `script`, installed tool name | Every tool in the script must have this grant and the `script` flag. |
| `answer`, installed tool name | The authenticated reviewer may approve or decline this pending call. |
| `abort`, entry point | The host may end this request at the next boundary. |

Use `submit(request, name, arguments)` as the only model entry point. For a script, pass `codemode` and an object with only the `code` string. A direct call requires the installed name. Script names match exactly first, then by a unique case-insensitive match with punctuation removed. An authorized caller receives a script hint for a script-only tool. A missing grant hides the hint.

Install 1 to 32 distinct `VroomCodeTool` definitions in a stable order. Increment the positive tool version when its behavior or schema changes. A new version requires a new run. `accept` is a pure argument check and can run more than once. `execute` receives the same opaque idempotency key on each retry and detached arguments. Keep credentials in the system keystore. Input, source, approved arguments and returned values are product data. They must contain no credentials. A digest binds records to the run but cannot protect a private store from a malicious writer.

## Write a sequential script

```js
// @options: {"timeout_ms": 3600000}
const report = await tools.scan({service: "Billing"});
return await tools.publish({report: report});
```

The [V parser](../../hashish/internal/durable/code_source.v) reads the entire request and resolves every tool before recording an intent. It supports sequential `const` bindings, JSON values, arrays, objects with identifier or quoted keys, earlier results and one return. A single outer `try` may catch a tool error with `catch (error) { return "rejected: " + error.message; }`. Use double quotes for strings. The interpreter has no shell, compiler, dynamic import or ambient filesystem access. Only the installed host functions perform work.

A local result can expose named JSON fields, as in `return review.answers.hold.probability;`. The interpreter limits each path to 12 names and rejects computed properties and prototype access. A tool with a live binding and `image_output` can expose saved session images through the following display operation. The host receives file references in `images` on completion. Display performs no filesystem read. Other loops and arbitrary bodies are rejected.

```js
const made = await tools.pi__model_tools__tools__generate_images({
  provider: "studio", model: "illustration", input: [{type: "text", text: "Billing overview"}]
});
for (const block of made.output) if (block.type === "image") image(block);
return { images: made.images, stopReason: made.stopReason };
```

See [model tool permissions and restart behavior](plugins.md#run-model-tools) before enabling this tool.

Source is limited to 16 KiB, 16 calls, 512 expression nodes and 12 levels of nesting. Each call accepts an object. Each argument object and each result must fit the native task value limits of 2 KiB encoded and 256 values. Expanding earlier results can hit these limits at run time. A first-line timeout must be a positive integer up to 2,147,483,647 milliseconds. Omission leaves the run without a deadline.

## Resume a run

1. Open the private session. Opening validates the manifest and replays the journal without calling a tool. The writer lease excludes another code session. Submitting the same request and input again returns the current state. A changed request or input fails.
2. Call `run()` to reach a wait or terminal result, or `step()` for one transition. `status()` observes a detached view. A waiting view includes the request, key, tool and arguments. Resolve the room and run from the authenticated route before showing them.
3. Call `answer(request, key, approved)` from the reviewer route. The request and current key must match. A duplicate, stale, unauthorized or expired answer fails. Drive the session again for the next call. `abort(request)` ends an active run without dispatching further tools.
4. Call `close()` even after an error. A copied handle shares the same lease. Close suppresses an outstanding response and releases the lease when the operation returns. On restart, reinstall the same definitions and check current permissions again.

The store records an intent **before** executing a tool. A completed value and the next position share one commit. If the process dies after an intent but before that commit, replay requires both the saved and current `replay_safe` flags. The default is false. An interrupted unsafe call may have had an external effect, even if no result was saved. Reconcile it separately. Use replay only with operations that are safe to repeat or that deduplicate the supplied key. A journal alone cannot guarantee exactly one external effect.

The host drives progress. Deadlines survive a restart and are checked on advancement and after callbacks. A timeout cannot interrupt a blocking native callback. A revocation or close cannot undo work already dispatched. Keep access checks and tools bounded and enforce service timeouts separately.

## Scope

[Acceptance checks 10.13 and 10.14](acceptance.md) use [Pi at 24110871](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/test) and the [upstream license](PI-LICENSE). See the [process tests and timing method](quality.md#code-mode-recovery). The private V API supports the two sequential recovery scripts. General JavaScript, parallel calls, mutable globals, automatic wakeups, import of Pi script journals and integration into the interactive room remain open.
