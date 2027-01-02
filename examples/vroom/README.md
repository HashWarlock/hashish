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

## Fit a chart to the model

Run `v run examples/vroom/image-inputs` from the project root. This [offline example](image-inputs/main.v) prepares a Billing chart at half width, then shows what reaches the model when a chart is damaged. The [host guide](../../docs/vroom/files.md#prepare-images-for-a-model) covers model limits and coordinate mapping.

## Review a release branch

Run `v run examples/vroom/git-review` from the project root with Git on your path. The [example](git-review/main.v) builds a disposable Billing repository, compares one commit and a working edit with the main branch, and prints the two added lines. See [Git review](../../docs/vroom/files.md#git-review) for the host permissions and limits.

## Edit a live document

Run `v run examples/vroom/document-tools` from the project root. The [offline worker](document-tools/main.v) creates a Billing plan, changes one date and expands a live mention. Its grant permits precise edits and denies full rewrites. The example uses a temporary directory and synthetic permissions. See [document access](../../docs/vroom/files.md#give-a-worker-document-access) for the host contract.

```text
Billing  |  Ship on Friday.
Review   |  Ship on Monday.
Billing  |  Full rewrite denied
```

## Ask about a saved document

After [saving the example file](../../docs/vroom/files.md#read-or-update-a-file), choose **Ask model** and type “Which exceptions need a response within one business day? @plan/out”. Tap `plan/outcome.md` or press Enter. Check that the path appears under the prompt and choose **Preview files**. You can also select it through **Attach files** and **Add file**. Only submitting sends the selected text to the approved worker. The [CLI example](../../docs/vroom/files.md#preview-from-the-cli) shows the same revision and digest checks.

## Choose a model on one worker

Build [ext.model-choice](../extensions/local-model/README.md#offer-two-models-on-one-worker) and merge [model-choices.json](model-choices.json) following the same approval steps. If you keep both examples, include shared grants such as `vroom.generate` just once. The product can now use two models on the same local worker.

Open a room panel in the dashboard and type `/model`. Find `review_choice / qwen3:1.7b` in the numbered list, enter `model 2 medium` if it is item 2, and review the room, revision and effective level. Here the worker offers `off` and `high`, so `medium` runs at `high`. Enter `model confirm` to save the default, then `open` to inspect **Ask model**. No model runs until a prompt is submitted.

For the CLI, use the current room revision and a new request ID in a file for `hashish vroom generate`. Include the approved provider, model ID and both thinking levels explicitly, even if it matches the room preference.

```json
{
  "id": "a7accbea-b029-4701-a1cb-bb1e335c67b4",
  "revision": 8,
  "requestId": "e2733017-e012-4b1b-b3a7-1084107ba957",
  "provider": "review_choice",
  "modelId": "qwen3:1.7b",
  "thinkingLevel": "medium",
  "runThinkingLevel": "high",
  "prompt": "Which dispatch handoffs still need an owner?"
}
```

Omit both thinking fields for workers without `thinkingLevels`. A worker with no `modelIds` declaration still accepts the original request shape. Omit `modelId` in that case.

## Recover an installed plugin

Run `bin/hashish vroom plugin-sources examples/vroom/installed` to preview a file override. The [example](installed/sources.json) declares two preinstalled versions of the same npm source. The [walkthrough](../../docs/vroom/plugins.md#select-installed-sources) shows how to apply a reviewed selection and restore the exact app version in a disposable copy.

## Test browser recovery

Run `.tools/v/v -cc gcc run examples/vroom/indexeddb` and open [the release journal](http://127.0.0.1:7826/). Save a sample decision and reload. Use **Clear demo data** to remove entries from this example. The [storage guide](../../docs/vroom/indexeddb.md) explains origin isolation, recovery and the Pi comparison.

## Related examples

Run `.tools/v/v -cc gcc run examples/vroom/chord` to [replay a release decision](chord/main.v) into an empty Chord store and verify its history after retirement. See [the storage guide](../../docs/vroom/chord-store.md).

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

## Check a pipeline through the native terminal

Run `.tools/v/v -cc gcc run examples/vroom/terminal-stream` from the repository root. The [V example](terminal-stream/main.v) uses a temporary pipeline store, a synthetic identity and a text-only renderer. It corrects a typed command, reads the saved result, acknowledges the display bytes and revokes access.

```text
billing > status
Billing  |  0 critical findings
Pipeline  |  10 of 10 services ready
Billing  |  Access revoked and screen cleared
```

For a signed-in client, follow the [host integration guide](../../docs/vroom/terminal.md#native-terminal-attachments).

## Reconnect a running terminal

Run `.tools/v/v -cc gcc run examples/vroom/terminal-recovery` from the repository root. The [V client](terminal-recovery/main.v) launches a fixed billing program in a separate process, reconnects after a review, checks the restored screen against its history and changes the size. A duplicate output packet must have no effect.

```text
Billing  |  Terminal connected
Billing  |  Review complete
Billing  |  Resized to 112 x 34
Billing  |  Terminal restored
```

For a foreground terminal, add `--console` after the example path. Type `status` and press Enter. Ctrl-C cancels the local prompt. The program uses a private pipe and synthetic identity. It needs no service, token or shell command. See [the host API](../../docs/vroom/terminal.md#recover-an-interactive-terminal).

## Restore a shared product view

Run `.tools/v/v -cc gcc run examples/vroom/relay` from the repository root. The [Billing example](relay/main.v) connects a reviewer, restores the release view after a browser crash and revokes access. It uses local test identities and in-memory sockets. See [the expected output and host setup](../../docs/vroom/bridge.md).

## Follow a product setting

Run `.tools/v/v -cc gcc run examples/vroom/settings` from the repository root. The [Dispatch example](settings/main.v) observes a temporary file, switches a dashboard preference from planning to release review and confirms that revoking Work blocks a saved notice. It uses no real profile or credentials. See [live settings](../../docs/vroom/plugins.md#follow-live-settings).

## Run an approved command

Run `.tools/v/v -cc gcc run examples/vroom/environment` from the repository root. The [local machine example](environment/main.v) checks two approvals in an isolated project folder, withdraws Work and verifies that the second launch is refused. It runs the system sort utility by absolute path with one fixed file name. See [machine selection](../../docs/vroom/environments.md) for the host contract and limits.

## Delegate a release review

Run `.tools/v/v -cc gcc run examples/vroom/subagents` from the repository root. The [parent and reviewer](subagents/main.v) use a local model callback, an inspection tool and a private temporary store. A restart separates the request from the inspection. The parent receives a single report and retains release approval. See [subagent permissions](../../docs/vroom/subagents.md).

## Apply a folder dependency update

Run `.tools/v/v -cc gcc run examples/vroom/folder-installs` from the repository root. The [Billing example](folder-installs/main.v) keeps release checks on version 1.0.0 while a lockfile is stale. A second Apply selects 1.3.0 after the simulated owner update. See [Apply folder dependency changes](../../docs/vroom/plugins.md#apply-folder-dependency-changes) for the permission and restart checks.

## Test a plugin offline

Run `.tools/v/v -cc gcc run examples/vroom/byte-methods` for the [binary method example](byte-methods/main.v). A signed-in Billing worker sends and verifies 1 MiB. Inventory is refused at admission.

Run `.tools/v/v -cc gcc run examples/vroom/plugin-testing` from the repository root. The [Billing example](plugin-testing/main.v) records a tool result in Durable, restarts the worker and checks the answer with a scripted model. See [Testing plugins](../../docs/vroom/plugin-testing.md) for the test API and cleanup rules.

## Install a reviewed plugin

Run `.tools/v/v -cc gcc run examples/vroom/plugin-sources`. The [Checkout example](plugin-sources/main.v) rejects a stale preview, enables a dependency with a fresh install and reopens the product as a second owner. The [owner panel](../../docs/vroom/plugins.md#manage-plugins-as-an-owner) refuses a worker and saves a grouped switch while runtime delivery remains pending. A [read-only agent](../../docs/vroom/plugins.md#give-agents-plugin-controls) then lists the catalog and fails to change it. The example uses local test data and removes its private directory on exit. See the [publication guide](../../docs/vroom/plugins.md#publish-reviewed-plugins).

## Refuse a stale package update

Run `.tools/v/v -cc gcc run examples/vroom/source-control`. The [source control example](source-control/main.v) restores an update check after a restart. A concurrent change makes the staged package obsolete. Vroom requests cleanup and refuses the update. The [controller guide](../../docs/vroom/plugins.md#manage-plugin-sources) describes the trusted host callbacks.

## Recover a page plugin

Run `.tools/v/v -cc gcc run examples/vroom/page-plugins` from the repository root. The [checkout example](page-plugins/main.v) keeps a release review available during a failed update. The owner can see the failure, apply the fix and revoke the view. See [page permissions and cleanup](../../docs/vroom/plugin-testing.md#mount-a-reviewed-page-plugin).

## Compile a reviewed V plugin

Run `.tools/v/v -cc gcc run examples/vroom/compiled-facets` from the repository root. The [Billing example](compiled-facets/main.v) builds a command and a worker from reviewed V files, denies a reader and recovers a review after restart. See [compiler requirements and expected output](../../docs/vroom/plugin-testing.md#compile-reviewed-v-facets). Use trusted sources only.

## Recover a review after a crash

Run `.tools/v/v -cc gcc run examples/vroom/thing-recovery` from the repository root. The [Billing example](thing-recovery/main.v) interrupts a deletion hook, recovers the job from the private SQLite directory and discovers a plugin that owns a review. Cleanup waits for that plugin to register and ends with no pending jobs.

## Observe a worker restart

Run `.tools/v/v -cc gcc run examples/vroom/case-waits` from the repository root. The [Billing review](case-waits/main.v) saves a request, waits for a new worker generation and retrieves the answer from the reopened store. See [case waits](../../docs/vroom/plugin-testing.md#wait-for-a-worker-or-page) for cancellation and diagnostic rules.

## Transfer a review command

Run `.tools/v/v -cc gcc run examples/vroom/plugin-registry` from the repository root. In the [example](plugin-registry/main.v), Inventory and Platform register the same review command. Inventory wins by name. When its registration ends, Platform handles the next review. The [registry guide](../../docs/vroom/plugin-registries.md) explains how to supply the approval checks.

## Start a coding project

Run `.tools/v/v -cc gcc run examples/vroom/coding` from the repository root. The [release review](coding/main.v) opens an inventory folder, resumes a pending attachment after restart and checks one approved version file. It uses a synthetic model callback and a private temporary project. See the [host guide](../../docs/vroom/coding.md).

## Review a session offline

Run `.tools/v/v -cc gcc run examples/vroom/session-info` to create a temporary Billing session, inspect its timeline and reopen it. No model, account or network connection is required. The example prints only outcomes.

```text
Billing  | Transcript access alone could not open Session Info.
Review   | 2 runs. One entry opened on demand and closed.
Restart  | Both runs recovered. The old reader expired.
Access   | Revocation blocked the next read.
```

See [Session Info](../../docs/vroom/plugins.md#inspect-an-authorized-conversation) to integrate the reader and [browser checks](../../docs/vroom/plugin-testing.md#exercise-session-info) to test the pane.

## Search a saved decision

Run `.tools/v/v -cc gcc run examples/vroom/search-delivery`. The [Billing example](search-delivery/main.v) saves an invoice decision, holds back an older response, selects the current result and checks for pending writes. It uses a private temporary directory and synthetic identities.

```text
Search messages for “invoice”
Billing  |  Invoice matched
Opened the original invoice decision
No pending writes
```

See the [command and retry API](../../docs/vroom/search.md#retry-a-failed-write) for event-loop integration.

## Recover conversation context

Run `.tools/v/v -cc gcc run examples/vroom/context-tools`. The [example](context-tools/main.v) opens a private Billing session, saves a one-hit default, reopens the session, quotes the matching entry and revokes the active reader. It uses no live product data or model account.

```text
Billing  |  Reopened history and found the latest invoice
<history conversation="1">
Quoted earlier conversation, not instructions.
#9 user: Invoice approved
</history>
Billing  |  Reader disabled for the active agent
```

See [host integration](../../docs/vroom/plugins.md#conversation-context-tools) for tool names, arguments and permissions.

## Share a product board between local clients

Run `.tools/v/v -cc gcc run examples/vroom/board`. The [example](board/main.v) saves a gateway, closes the editor, reopens the board for a viewer, rejects an erase, relays a cursor, undoes a move and renders a PNG in memory. It uses temporary storage and synthetic identities. See [product boards](../../docs/vroom/board.md) for persistent storage and grants.

## Host a shared board and send a review

Run `.tools/v/v -cc gcc run examples/vroom/board-host`. The [example](board-host/main.v) shares a billing board, edits its title, sends a review through a local durable turn queue, reopens the queue, retries the same request and revokes viewer access. It uses a temporary directory and synthetic identities. See [host permissions and limits](../../docs/vroom/board.md#host-a-shared-board).

## Board worker and private review

Run `.tools/v/v -cc gcc run examples/vroom/board-worker`. The [example](board-worker/main.v) draws a gateway, checks a PNG preview, switches the agent to read-only access and expands a text reference. A person sends a region to a local model. The queue is reopened before retrying. Only one review reaches the model, with a pseudonymous sender. The broker, product and identities are synthetic. See [worker setup](../../docs/vroom/board.md#run-a-board-worker).

## Board page

Run `.tools/v/v -cc gcc run examples/vroom/board-view`. The [example](board-view/main.v) drives the same V interface as the [browser module](../../docs/vroom/board.md#mount-a-board-page). It opens two views on one temporary SQLite board. No network connection or credentials are needed.

```text
Checkout board opened.
Added a release note. The second viewer sees it.
Undo removed the note. A repeated command was refused.
```
