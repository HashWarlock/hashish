# Ask a model in a product Vroom

The [model registry fragment](model.json) adds one provider to a product with the same Vroom grants as [Dispatch](../harness/dispatch.json). It has a placeholder digest and grants no user access by itself. The bundled product policies leave generation disabled.

1. Follow the [local worker setup](../extensions/local-model/README.md) to install the V executable and configure a trusted local model server.
2. Merge the fragment by adding each entry to the corresponding collection in the existing policy. Replace the digest with the hash of the reviewed executable. Keep all principal restrictions in place. A direct grant also lets the agent invoke this tool independently of the Vroom UI.
3. Review the policy and update the launcher's approval digest. Run `hashish vroom`, open a product, create a Vroom and pin a current product record. Choose **Ask model**, select **local_reply**, enter a question and choose **Generate response**. Every room reader can see the prompt and accepted answer.
4. Check **Metrics** for request outcomes and your accepted model usage. To resume after closing a client, run `hashish vroom drain` as the original principal and agent. The command processes up to eight eligible tasks once. Use `hashish vroom worker` to keep polling in the foreground.

The CLI supports the same operation. Create a room or read the current revision with `hashish vroom show <id>`. Put these fields in a private request file, substituting the actual room ID, current revision and a fresh request UUID.

```json
{
  "id": "918608ee-9c48-48ab-87f9-57ad5c661228",
  "revision": 1,
  "requestId": "db6b8f80-6796-4186-9567-83d7d5433bcc",
  "provider": "local_reply",
  "prompt": "Which team owns weekend handoffs, and which evidence supports that?"
}
```

```sh
hashish vroom generate request.json
hashish vroom drain
hashish vroom stats
```

The model fragment enables [scheduled retries](../../docs/durable.md#model-retry-policy). The host waits at least 2, 4 and 8 seconds after consecutive transient failures. The next scan by an active worker can resume the turn. Without a worker, select **Resume generation** when it becomes available. **Abort** cancels a pending retry. Review the provider's own billing and idempotency behavior before enabling this policy.

With the updated [local worker](../extensions/local-model/README.md#provider-errors), a quota, billing or context limit can end a turn on the first call. For an oversized prompt, shorten the question or review the room summary before submitting a new turn. For an account limit, check the provider plan. Choose **Manage → Reset context** only when you want to keep the transcript and start a new context without the previous messages, pins or summary.

Submission records the prompt and a task. Its ID is the request UUID. To run just that task, use `hashish vroom run <id> <task-id>`. A retry of the same submission must use the same request and unchanged evidence and policy. Do not include credentials in requests. Treat replies as untrusted suggestions and record approved decisions through cases.

For a synthetic worker that finishes on a later invocation, try the [deferred model example](../../docs/vroom/deferred.md) and its [registry fragment](deferred-model.json).

For answers cut short by a model limit, enable [completion signals](../../docs/vroom/completions.md). The dashboard identifies limited replies and warns when reported prompt usage suggests missing context.

For progress during generation, [build the streaming worker](../extensions/local-model/README.md#enable-streaming), approve its digest and [enable browser workers](../../docs/vroom/workers.md). Review [what room readers can see and what interruptions retain](../../docs/durable.md#streaming-text) first.

For a reproducible check without model weights, the [integration test](../../test/integration/generation.mjs) runs the compiled worker against a disposable loopback server with fixed answers and usage. See [quality checks](../../docs/vroom/quality.md).

## Run an offline signal example

The [carrier example](signals/main.v) demonstrates the early-delivery behavior of [Pi example 38](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/test/examples/38-signals.ts). It defines a pickup confirmation that requires one boolean field. The example uses synthetic tasks in memory, needs no sign-in and sends no requests. Run it from the repository root.

```sh
.tools/v/v -cc gcc run examples/vroom/signals
```

Use Clang on macOS. Expected output follows.

```json
{"missing":"not_found","invalid":"invalid","early":"delivered","wake":"signal","confirmed":true,"duplicate":"duplicate","late":"closed","state":"expired"}
```

The first task receives its confirmation before sleeping. Reading the value after wake returns `true`. Sending it again leaves the original value intact. The second task receives its first confirmation exactly at the deadline, so its key expires. See [Schedule or hold a prompt](../../docs/vroom/signals.md) for signed-in room behavior.
