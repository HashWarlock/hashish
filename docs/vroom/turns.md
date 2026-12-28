# Run a private model turn in V

A product host can queue a correction while tools run, collect follow-ups for the next answer and resume a review after restart. Try the [offline release example](../../examples/vroom/turns/main.v).

```sh
v -cc gcc run examples/vroom/turns
```

```text
Billing passed review. Start a staged rollout.
```

The model requests a Billing review. The example queues a rollout instruction and closes the session. After reopening, the tool hands off the result. The next model request contains the handoff followed by the rollout instruction. The example uses synthetic data, a temporary private directory and local functions.

A trusted host can [delegate part of a turn to a subagent](subagents.md). Each child has its own model context, tools and delivery receipts.

## Bind a product

Call `hashish.open_vroom_turns(root, name, mode, owner, host, tools)` from trusted V code. Supply a private product directory, a dedicated store name, `create` for a new session or `write` to resume, and a stable owner. Bind one authenticated principal to the host. Verify product and store access before opening. The owner identifies the Chord namespace. It does not authenticate anyone.

* Supply `VroomTurnHost.authorize` for the model, each tool and the optional `hook` named `afterTools`. Use the current product grants. The check must be fast, thread safe and free of session calls. Losing any grant blocks the session because prior results can still be in context.
* Register trusted `VroomTurnTool` definitions. Check the whole argument object in `accept`. The host tests every proposal before saving it and before dispatch. Grant `handoff` or `terminate` only where required. A single sequential tool makes its entire round sequential.
* Treat every callback as replayable. Use read-only or idempotent work. A stop before a commit can repeat a call, including successful siblings of a failed call. Tool call IDs are unique within a round. Bind versions to the implementation and its validation policy. Recovery rejects changed versions, names, order, controls, hook presence and queue modes.
* Keep all credentials in the system keystore. Store only approved context. The private transcript and event history retain prompts, arguments, results and hook inputs. Anyone with raw file access can read them. Do not expose the store as a generic writer or accept paths and callback definitions from remote requests.

## Drive one step at a time

`submit(request_id, content, mode)` returns the current submission record. An identical retry returns that record without writing. A changed request under the same ID fails. Idle input starts a run. When busy, `reject` refuses the submission, `steer` joins the next eligible boundary and `followUp` waits for the final boundary. The default takes one item of each eligible kind. Set `steering` or `follow_up` to `all` independently. Selected prompts enter in submission order.

Use `write_note(request_id, text, caller)` to save a private display note during or between turns. Read it with `note(request_id)`. Grant `authorize('note','write')` and `authorize('note','read')` separately. The note lives in the product journal. Model and summary callbacks receive none of its text.

Use `continue_turn(request_id, caller)` to start a generation from an existing idle transcript. A continuation adds no user message. The immutable request key space is shared by notes, continuations and inputs. Pass an empty string for `caller` or supply a trusted [turn trace root](durable-telemetry.md#private-turns).

Call `step()` to advance once. Concurrent submissions can enter while the callback is active. A second step cannot enter until the first returns. The following phases appear in `view()`.

| Phase | Next action |
| --- | --- |
| `model` | Pass the current run ID, messages and registered tool names to `generate`. Return either `{"answer":"Ready"}` or `{"calls":[{"id":"check","name":"review","arguments":{}}]}`. |
| `tools` | Run validated calls. Each returns text and optional controls, for example `{"text":"Passed","handoff":"Billing passed review"}`. Keep the last handoff in declaration order. |
| `afterTools` | The optional `after_tools` callback receives the assistant entry ID and result slots in call order. Return a JSON object to persist one task, or JSON null to skip it. |
| `hook` | Pass the saved task ID and input to `finish_hook`. A true result ends the run. Otherwise every tool must request termination to end it here. |
| `idle` | There is no active run. A step returns JSON null. |

A handoff replaces the model context before new input enters. A plain answer or termination settles all active inputs and starts one successor for selected queued messages. `view()` exposes metadata. Use `answer(request_id)` to read the completed assistant entry. On tool termination that entry contains the calls.

## Summarize earlier context

Set the optional [compaction policy](turn-summaries.md) to run summary hooks or a provider in a separate worker. Each call to `step_summary()` advances at most one checkpoint. A blocking summary pauses foreground model dispatch until the decision is committed. Stopping a foreground run leaves a conversation-owned summary active.

## Recover and close

Keep the same registry when reopening. The host checks the manifest, replays the event history without invoking the model, tools or hook, and compares each derived write with the stored batch. The next step resumes from the last commit. Before a hook task is recorded the deciding hook can run again. Once recorded, recovery goes directly to the task.

Call `request_close()` inside a callback to stop admissions and discard a late result. Call `close()` from outside callbacks to wait for in-flight work and release storage. A callback that never returns can delay close. Apply deadlines at the host. A persistence failure fences the session until reopening.

The [native host](../../hashish/internal/durable/turn_session.v) supports one private conversation, 32 registered tools, eight calls per round, eight queued inputs and 64 submissions per store. Identifiers are 1–128 ASCII letters, digits or `._:-`. Encoded prompt strings are limited to 1,024 bytes. Individual arguments, results, hook inputs and answers are bounded to 2,048 bytes and 256 values. The Chord and Durable storage budgets also apply. This API does not expose a network endpoint. Signed-in rooms keep their [existing model and follow-up permissions](inbox.md).

See [comparison coverage](comparisons.md), [verification](quality.md#private-turn-sessions) and [open parity work](parity.md).
