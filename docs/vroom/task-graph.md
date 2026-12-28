# Durable task graph

For sequential tool calls that wait for approval, see [code mode recovery](codemode.md#resume-a-run). That private session keeps its own journal and does not emit task graph changes.

A [private task session](task-session.md) exposes a live, writer-local watch with a sequence and the active task IDs, kinds, ownership and waits. Delivery alone leaves that graph unchanged.

The V model in `hashish/internal/durable/task_graph*.v` projects one authorized session into a live graph. It ports the decisions in Pi `packages/durable/src/harness/task-graph.ts` and selected traversal and blocking logic in `scheduler.ts` at [24110871](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness). See the [upstream license](PI-LICENSE).

## Inspect a Vroom queue

Run `hashish vroom tasks <id>` with room read access, or send `{"id":"<id>","taskGraph":true}` to `vroom.read`. The [V adapter](../../hashish/internal/durable/room_graph.v) reads a single Chord snapshot and reuses the graph projection. It returns the product, room, revision, nodes and edges. A read never claims work. Reissue the command after a new revision.

Each of up to 32 active nodes has a task ID, kind (`check` or `generation`), attempt number and recorded status. A scheduled retry shows `sleeping` with its `retryAt` deadline in Unix milliseconds until a claim changes that state. A [deferred reply](deferred.md) instead shows `pollAt`. While an interrupted poll waits for backoff, `retryAt` takes precedence. Other statuses are `pending`, `running` and `waiting`. Finished and cancelled work leaves the graph. Prompts, results, actor IDs, leases, provider settings and previews stay out of the response. A [queued follow-up](inbox.md#queue-a-follow-up) creates a directed edge with `from` set to the preceding task UUID and `to` set to the waiting task UUID. The edge disappears when the predecessor leaves the active set. A ready successor shows `pending` and requires authorization before placement. General joins and graph subscriptions remain open.

[Scheduled and held prompts](signals.md) show `sleeping` at attempt zero. `wakeAt` is a start time unless `waitForRelease` is true, in which case it is the last boundary for delivery. A hold with no `wakeAt` waits indefinitely. An accepted signal adds `released: true`. Reaching a deadline never changes the graph by itself. The next worker commits activation or expiry. Internal signal values and keys stay out of the graph.

## Host contract

A single owner serializes attachment, durable commits, registry refreshes and close. The host must check session access and provide a consistent snapshot covering every page of live tasks and their owned conversations. Supply positive safe integer IDs. An owner of zero means conversation ownership for a task or no owner for a conversation. A restart means an abort was requested with reason `restart`.

* `TaskGraphView.attach` sorts the initial tasks and owned conversation IDs. Further observers share the current revision. The attachment carries a snapshot and a unique release token. The last release drops the mount, so a new observer needs a fresh snapshot.
* `commit` applies changes to tasks in order, then groups and sorts conversations by owner. Terminal tasks leave the graph. Memory publications and equivalent projections produce no frames. Invalid ownership cycles, conflicting identities and duplicate owned conversations fail the whole commit.
* `refresh_blocked` rechecks installed versions and migration availability. A registry snapshot must include failed migrations for the current definitions only. A hidden version change still affects later refreshes. An unavailable registry suppresses the blocked reason, as in Pi. This field only describes scheduling readiness and never grants permission to run.
* `descendants` follows direct task children and tasks in owned conversations. Its flag allows traversal across background tasks. `wait_cycle` returns a join path to the waiter or an empty list. Both iterate over the live projection. The scheduler must also consider settled records, pending writes and unresolved ownership outside this projection.
* `detach` is idempotent. `abort_watch` affects watches only. Normal close delivers `ended` to a watch and `failed` to an ordinary observer, matching Pi. Failed close delivers `failed` to both. If a listener returns an error, the view records it, ends that listener and continues. The `errors()` count includes errors returned by end handlers.

Only pass the checkpoint phase, signal names and keys, deadlines, wait targets, policy and outcome status alongside task metadata. Task inputs, checkpoint contents, signal values and outcome payloads stay outside the graph. The host must protect graph metadata too.

The V API models synchronous delivery with up to 256 observers per view and rejects recursive publication. Callbacks must return errors instead of panicking. Asynchronous session updates, cancellation during asynchronous I/O, watch buffering, context propagation and registry subscriptions remain host integration work. No worker is started by these methods.

## Evidence

Run from the repository root with Node 24, a local Pi checkout containing the pin, V and GCC.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-task-graph-conformance.mjs ../pi --check
v -cc gcc hashish/internal/durable/task_graph_test.v
HASHISH_TASK_GRAPH_BENCH=1 v -cc gcc hashish/internal/durable/task_graph_test.v
```

The comparator verifies both upstream tree hashes and loads the pinned task graph, Chord watch and immutable delta modules. It extracts the upstream observer guards, scanner and scheduler decisions and supplies synthetic paged storage, an in-memory registry, ownership links and a serialized session. The V side receives the assembled seed. Use `--write` to regenerate the fixture when reviewing intentional changes.

Replay covers four mounts, 35 updates, 29 frames, 40 ordered operations, 16 descendant lists, 80 wait checks and two close scenarios. A separate pagination case uses 513 tasks and 257 conversations. V tests also retain old snapshots, reject malformed commits atomically and traverse 4,096 tasks without recursion.

On shared Linux x86-64 with V 0.5.3 `396bde5` and GCC 14.2.0, traversing a chain of 4,096 tasks took **5.58 ms p50, 11.16 ms p95 and 13.27 ms p99**. The stopwatch covers `descendants(1, false)` including rebuilding the ownership index and validating cycles. It excludes mounting, delivery and storage. These nearest-rank measurements cover one run after ten warmups.

<details>
<summary>100 samples in nanoseconds, in run order</summary>

```text
5799420 12401476 5959305 4768700 6381724 6015372 11026096 6717562 5043191 5538607
6399108 4237224 6380751 5109065 4907289 4353969 5271468 5137834 11156816 5577194
8041953 4625558 10822489 6446137 7789114 5419407 4566847 4254257 5843902 5845670
5974808 7637407 7626791 10797910 4991059 5936123 5093395 5294466 5824840 11710454
6310078 5791484 4578158 5290084 4489055 4620596 4509713 4791523 5703946 4818632
8231839 4780246 5183204 6459581 5338890 5660834 11984752 10208998 4419506 4400168
5094646 4930086 4899324 5606189 4391710 6598823 7179702 5641209 4775156 4406563
4329441 4631781 9854165 7409518 9252974 6313495 4697041 7297943 7623709 7091684
8337897 13265465 5585667 5805772 5992304 4454969 4351526 4406188 5318187 14533592
5241643 4901964 4634396 4752959 4287755 5379626 4601182 6522175 9004264 5363149
```

</details>
