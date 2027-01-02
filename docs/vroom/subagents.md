# Delegate work in a Vroom

A trusted native V application can ask a child conversation to inspect a product, collect its answer and pass that answer back to a specific parent turn. The child sees its own task, model and selected tools. The parent keeps control of spawning, changing and stopping children.

## Try a release review

Run the [offline example](../../examples/vroom/subagents/main.v) from the repository root.

```sh
.tools/v/v -cc gcc run examples/vroom/subagents
```

```text
Billing  |  Reviewer can inspect. Release stays with the owner.
Review   |  No critical findings. Ready for owner review.
Billing  |  One report received after restart.
```

The parent registers inspection and release tools. The release tool is restricted to the parent. The example restarts the session after the model requests an inspection. It uses synthetic data and makes no external calls.

## Set the permissions

Use `hashish.open_vroom_subagents(root, name, mode, owner, host, tools)`. Supply a private product root, dedicated store name, `create` or `write`, a stable store owner, a `VroomSubagentHost` and reviewed V tool definitions. Protect the Chord database and its backups. They contain plaintext requests and results. Keep credentials in the system keystore.

- Bind a verified principal, product and room to the host. Route each request to the exact model in the child address. Increment the host version when its behavior changes. Changed identity, owner, model list, tool declarations, ordering or versions prevent reopening.
- Set `current_model` to read the main conversation's active model. A spawn with no model or an update that clears it captures the answer once. The choice must appear in the stable model list. A failed lookup refuses the request. Replays and retries reuse the recorded choice. Without this callback the first registered model is the default, including for older journals.
- Resolve `authorize` from current trusted policy. Check the caller, child, action and target. Only approve a child tool the parent also holds. The host checks membership, a live effective reference, explicit approval, generation and both original and current expiry on each use. Generation is common to this session. Increment it to invalidate the open handle. Use Unix milliseconds for expiry.
- Authorize `session` for the store. Check `spawn`, `send`, `answer`, `list`, `update` and `stop` against the current Use grant and switch. Switching off the controls prevents new calls. Previously admitted work can still run under fresh `step`, `model` and `tool` grants. Revoke those grants or membership to prevent further dispatch. Optional `wait_change` blocks outside the session lock when a child control is reloading. Return false to cancel the wait.
- Check `archive` and `person` separately for archival changes and user stops. Grant only the required result and delivery operations. These include `result`, `reports`, `report`, `receive`, `relay` and `ack`. A child that consumed a sibling's data continues to require access to the source. Changing a child's tools does not remove the checks on prior context.
- Authorization must be fast, thread safe and free of session calls. Tool callbacks must tolerate replay. The operation key incorporates the store binding, child, assistant entry and tool call. Persist that key with any external effect. A process can exit after performing an operation and before saving the tool response.

## Manage delegation

Use `vroom_subagent_tool_spec()` to discover the version 1 settings. Resolve the principal, role, effective settings record and device lock in the trusted host on every check. Create a family with `vroom_tool_family` and kind `vroom_subagent_tools`. Use the same private root, room, product and thing ID for its human and worker handles. Keep the same broker and identity authority across handles. An agent cannot assign its own role or choose its place in the product tree.

| Action | Required access |
| --- | --- |
| Inspect settings | Viewer with Read |
| Edit or create an override | Editor for people, Admin for agents. A device lock withholds Edit. |
| Start, update or stop a child | Main conversation with Use and delegation on |
| Send, read answers or list | Main or child with Use and delegation on |
| Offer settings tools | Management on, plus the main conversation or an independently granted settings namespace |
| Stop work from the user interface | Live Stop approval and the separate person grant. An archive also requires archive access. |

Seed a new settings record once with `make_subagents` and empty input. Both switches start on. `subagent_stored()` distinguishes a seed from a saved choice. `set_subagents(false)` stops offering new delegation work. `switch_tool('manage', false)` prevents agents from managing settings. Each changes just its own field. An authorized person can turn management back on. Removing and recreating a record invalidates its old offers.

Use `vroom_subagent_settings` to open a signed-in visit. Render `html()` in the host's authenticated form. Pass a switch name and its requested value to `start`, then `apply` or `cancel` the returned edit. A pending row keeps its last confirmed value while the other row stays available. Call `close()` on navigation. Use `vroom_subagent_form` for a local override. Its draft starts from the readable ancestor, or from both switches on when unavailable. Use `pick` to edit the draft. Only `submit().apply()` creates the record.

Pass the worker's current offer to `open_vroom_delegation` to intersect these checks with the durable host's grants. Refresh the offer and reopen after a change in the effective record or when adding tools. A removed tool fails on invocation even if it was previously offered. Previously accepted inputs can finish with live execution and delivery grants. The lower-level `open_vroom_subagents` leaves the switch checks to the host.

Use `subagent_config`, `subagent_switch` and `subagent_override` on the offer for agent settings calls. For child management, install only broker-backed callbacks in the `pi__subagents__tools` namespace, grant that namespace to the child and set `subagent_namespace` from its current trusted authorization. A member name alone confers no access. A child cannot register a replacement spawn, update or stop operation. Display `vroom_subagent_card` labels only to authorized transcript readers, with the optional name as plain text.

## Choose a child

Use `spawn_child(request, options)` with a unique request ID, name and task. This commits the child and its first input together. Choose a model from the host's list. An unknown model fails. `main` is reserved. An archived name can be reused. The numeric conversation ID continues to identify the original child.

Omitting `tools` inherits eligible registered tools. An explicit empty list keeps code mode with `send`, `answer` and `list`, subject to the live grant. Direct tools are selected by exact name. Select script tools by whole namespace. Unknown selectors and parent-only tools give no access. Each model request lists direct `tools` and permitted script members under `callable`. A child can submit a single call or [send several updates](#send-several-updates) in one script.

```js
return await tools.pi__subagents__tools__send({to:"main", message:"Ready for review"});
```

For shared context, `spawn_fork(request, options, parent)` takes visible messages before the active parent turn. The parent must grant `fork` for `subagent`. The child needs a fresh `fork` grant for the snapshot digest on every use. A missing active boundary gives an empty history. Notes, queued input and the active request stay out. A prior tool result requires the corresponding direct tool. The parent must use the same product root with the room UUID as its turn store name and product ID as its owner.

## Run and recover

| Operation | Behavior |
| --- | --- |
| `step(id)` | Advance one model or tool round. Independent children can run concurrently. |
| `run(request, steps)` | Drive up to the step budget. A working result remains resumable. |
| `send(request, id, text, wait)` | Queue input at the next turn boundary. A parent may restore an archived child when its name is available. |
| `answer(id)` and `result(request)` | Read the latest run state or the specific input's result. |
| `update` | Replace the model and tool selection of an idle child. |
| `stop` and `user_stop` | Withdraw the run and queued inputs. A parent stop is quiet. A user stop reports once per sender. |
| `pending()` | List authorized reports awaiting delivery. Use `deliver(key, parent)` for the main conversation or `relay(key)` for a sibling. |
| `acknowledge(key)` | Confirm that a custom receiver has durably accepted a main report. Deduplicate by store and report key. |

With `wait` the caller collects the result directly through `run` or `result`. With `once` the child also archives when settled. Other successful runs send one report per sender. Multiple messages answered by the same turn share its outcome. A failed run reports each failed input with a bounded reason. Provider exception text stays out of the saved report. A sibling cannot restore another child.

Call `close()` to drain callbacks and release the worker lock. Use `request_close()` inside callbacks. Reopen the same store in `write` mode with identical bindings. Recovery validates the sequence and receipts and rebuilds child turns without executing callbacks. A retry with changed input under the original request ID fails. After a crash between parent admission and acknowledgment, redelivery reuses the same receiver key.

## Send several updates

The V interpreter accepts a fixed list of up to 16 messages. Each update has its own delivery key. The final answer stays separate, even when it repeats the last update.

```js
for (const message of ['Schema checked.', 'Release blocked.']) await tools.pi__subagents__tools__send({ to: 'main', message });
return 'Review sent';
```

For a sequence of different calls, use the bounded code mode syntax. Arguments must be known before dispatch. Return values can combine completed outputs.

```js
const review = await tools.catalog_check({});
const note = await tools.pi__subagents__tools__send({to:"main", message:"Review complete."});
return {review, delivered:note.sent};
```

Use only granted namespace members. Vroom checks the complete script before dispatch and rechecks permissions at each call. An interruption can leave an earlier update committed. Reopening the session reuses the same operation IDs. Each external tool must deduplicate its own effects with those IDs. The script reader rejects dynamic loops, nested calls in arguments, timeout directives, image display and exception handlers. The 2,048-byte task limit applies to the request and each result. See [recovery evidence](quality.md#child-script-messages).

## Request a structured answer

Set `schema` when spawning a child with `wait` or `once`. The host must grant the child the `reply` tool. For example, a release review can return a decision that the next workflow node can read without parsing prose.

```v
session.spawn_child('review-1', hashish.VroomSubagentOptions{
	name: 'reviewer'
	task: 'Review the release and return a decision.'
	once: true
	schema: '{"type":"object","required":["decision"],"properties":{"decision":{"type":"string","enum":["hold","release"]}},"additionalProperties":false}'
})!
outcome := session.run('review-1', 8)!
if outcome.state != 'working' {
	value := outcome.waited()!
	// A successful value has the form {"result":{"decision":"hold"}}.
	// Handle {"error":...} before passing a result to the next node.
}
```

The model receives the schema in `replySchema`. Bind it to the parameters of `reply`. A well-formed call with invalid arguments returns a tool error so the model can correct it. The first valid reply wins after the other calls in its round finish. If the child answers in plain text, Vroom asks once for the structured result. A second plain answer returns an error to the waiting caller. The latest text is still available from `answer(id)`. A one-shot child archives on settlement and sends no duplicate report.

For a working result, continue with the same request ID. After recovery, `result(request)` returns the outcome for that request. `structured()` returns a fresh copy of the checked object when present. The original schema remains attached to the child across configuration changes. A later `send` can return text and does not start another reminder. A changed schema under a previously committed request ID is rejected.

Use a JSON object schema of at most 8 KiB and at most 30 direct application tools. Arguments use the existing 2,048-byte task limit. Supported rules include typed properties, required keys, extra-property policies, nested objects, arrays with typed items, string enums, integer bounds and size constraints. Finite numbers include fractions. Vroom rejects unsupported validation keywords at admission. See the [comparison and recovery results](quality.md#structured-subagent-replies).

## Browse a session

Use `hashish.open_vroom_subagent_list` with an existing plugin deployment, a trusted product, principal, session and agent binding, a current permission check and an approved model label lookup. Keep one handle per view. The generation identifies a sign-in and session incarnation. Change it on replacement. Keep the callbacks read-only and avoid calling the deployment from them.

1. Pass host time in milliseconds to `view`. Mount the returned summary and command in that session. Refresh on worker reports, grant changes and after a positive `after_ms` delay. The summary holds the last running count for 1.5 seconds across follow-ups.
2. Set `list` to show the grouped rows and `expanded` to include archived conversations. Set `menu` for the focused view’s command picker. Supply the query in either mode. Send the selected key to `open` and use the returned session and conversation for navigation. Check transcript access separately.
3. Start one row with `begin(key, archive)` or all finished rows with `begin_all()`. Render the pending frame. Inspect `request()`, call `apply()` once and continue with the returned successor until none remains. Use `cancel()` on abandonment. Refresh on success or failure. Each completed write survives restart. The uncommitted queue is discarded.
4. Call `close()` on dismissal of the host view or sign-out. The [example host](../../test/integration/subagent_list/main.v) runs on synthetic identities and local worker reports.

The list reads the deployment session profile. A host must register children and deliver worker observations to that profile. A list edit changes visibility. An explicit Stop request still controls the worker. The host owns navigation and transcript delivery.

## Open a conversation from a report

Store each `VroomSubagentReference` on the signed-in host. Bind its lookup index to the current view. Clear the table when that view closes. In a transcript without side tabs, render the report with `area` set to false and omit the lookup entry.

| Source | Host operation | Destination |
| --- | --- | --- |
| Visible list or command choice | `list.row_link(key)!` | The selected conversation after the host verifies the displayed row |
| Report sender | `list.sender(key, name)!` | The original conversation, even when archived |
| Completed spawn | `list.spawn_link(tool, args, details)!` | The ID saved in the result. Malformed or mismatched IDs fail. |
| Settled script without details | `list.spawn_link(tool, args, none)!` | The single active child with that name |

Use the saved link's `report(text, area, index)!` for a report or `card(index)!` for a spawn. On selection call `link.pane(read)!`. The reader receives the bound scope and resolved conversation ID and returns `hashish.VroomSubagentMessages`. Enforce message permissions there. A revoked visit or a changed destination during the read suppresses the response. Mount `pane.markup` beside the transcript and append `pane.path` to the session URL in one history entry. Back should restore focus to the opener. The [local example](../../test/integration/subagent_list/main.v) uses synthetic messages. Its composer shows the archive state and leaves message delivery to the embedding application.

## Scope and verification

The host drives steps and delivery. It supports 64 child records including archives, 4,096 total revisions per store, 31 registered tools, 32 models and 32 configuration changes per child. A fork accepts at most 64 visible messages and 24 KiB of encoded history. [Turn limits](turns.md) apply. Delivery to another turn requires the encoded input to fit its 1,024-byte prompt budget. Use an authorized custom receiver for larger main reports.

The settings panel and conversation pane are available to an embedding host. Signed-in navigation in the main app, the per-child machine picker, automatic scheduling, dynamic child call arguments and the wider Pi schema vocabulary remain open. This host supplies no remote shell or network endpoint.

Run the [fixture generator](../../scripts/vroom-subagents-conformance.mjs) with Node 24 and the [pinned checkout](upstream.json). The comparison evaluates the original selection, reference, ordering and outcome functions. The V tests exercise the local host separately. See [measurements](quality.md#delegated-conversations) and [recovery models](../../test/verification/subagent_steps.v).

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-subagents-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-subagent-replies-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-subagent-scripts-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-subagent-switches-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-subagent-list-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/internal/roomplugins/subagent_list_test.v
.tools/v/v verify --resource-limit 2000000 hashish/internal/contracts/subagent_pane.v
.tools/v/v -cc gcc hashish/internal/roomplugins/subagent_switches_test.v
.tools/v/v -cc gcc hashish/internal/durable/subagent_session_test.v
.tools/v/v -cc gcc -o bin/turn-restart test/integration/turn_restart
node --test test/integration/turn-restart.mjs
bash scripts/verify.sh --recovery
```
