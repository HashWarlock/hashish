# Recover a Vroom job

Run a Billing check, stop the host after it saves the result and open a second host. Only the final handler runs on the second host.

```sh
.tools/v/v -cc gcc run examples/vroom/jobs
```

```text
Queued  |  1 run
Checked  |  Billing
Reopened  |  1 check  |  passed
Complete  |  0 active
```

The [V example](../../examples/vroom/jobs/main.v) uses a temporary private folder and removes it on exit. Keep the same private folder, object identifier and job name between processes in an application.

## Host responsibilities

Authorize the product, object and operation first. Call `hashish.open_vroom_job(root, object_id, declaration)` in trusted code. Use a stable, tenant-qualified object identifier. The API provides local execution after authorization. It grants no product access. Bind reviewed V callbacks with `job.bind(run, finish)`. A declaration describes data and never names executable code.

1. Call `job.start(json, key)`. Arguments must pass validation even when the key already exists. Reusing an unsettled key returns its run. Use `none` for an independent run.
2. Call `worker.step()` to advance one ready phase. A false return means nothing is ready now. The host controls the schedule. Check `job.metrics()` for active and blocked counts. An idle worker may still have a delayed retry.
3. In the body, read the detached arguments and state, check `aborted()` and save progress with `progress(json)`. Return a JSON string or raise an error. The host stores a generic failure without exception details.
4. A subsequent step passes the saved outcome to the final handler. Successful retirement removes the current record, state and key in one commit. Only then can `run.outcome(timeout_ms)` deliver its result. Zero polls once. A timeout leaves other waiters alone.
5. Call `job.close()` on every exit. After reopening, call `job.find(id)` for a fresh handle to an unsettled run. An old completed handle keeps its answer. An old unsettled handle reports closure.

For manual dispatch, `claim()` returns zero or one invocation. End a running invocation with `succeed(json)` or `fail()`. End a finishing invocation with `finish()` or `retry_finish()`. A storage error leaves the last committed state intact. Retry the same manual operation where appropriate, or close and reopen the host after an error from `step()`. Give external systems a stable idempotency key based on the run ID and phase. A crash between an external effect and a local commit can repeat that effect.

## Recovery

| Last saved state | Next action |
| --- | --- |
| Pending or cleanly stopped | Resume under the declaration's policy without counting a crash. |
| Running | Count one interruption. A change to saved progress resets the count. At five consecutive interruptions, deliver a failure to the final handler. |
| Marked for cancellation | Skip a pending body. A live body can observe the mark and stop cooperatively. A returned result still wins. |
| Finishing | Deliver the saved outcome. The body stays complete. |
| Failed final handler | Retry after 1, 2, 4 and 8 seconds on one host. Failure counts persist across hosts. The fifth failure blocks the run. Review it before calling `retry(id)`. |
| Incompatible declaration | Hide the arguments, key and state. Reopen with matching code or explicitly drop the blocked run. |

Set `persist.resume` to `rerun` to repeat unfinished bodies or `abandon` to deliver an aborted outcome on restart. Omit `persist` for process-local jobs. `abort(id)` marks an active run, drops a blocked run or reports `terminal` for a missing run. It returns after recording the decision. The caller owns worker shutdown. A closed host rejects writes from earlier invocations.

## Limits and data handling

Use a private local directory, mode 0700 on Unix and a restricted ACL on Windows. One owner holds a SQLite lease for the object and job. Other jobs can use the same root. Chord history retains prior revisions after retirement. Keep secrets in the system keystore and pass scoped references as needed. Drain up to 256 in-memory diagnostic events with `reports()`. Check `dropped_reports` for overflow.

Use the [document schema subset](documents.md) with closed object arguments, a positive version and an optional singleton progress document. Persistent jobs require persistent progress. The result declaration participates in compatibility checks. Handlers must enforce the business shape of their JSON results. Limits per host include 64 retained runs, concurrency of 1 to 64, keys up to 256 bytes, 8 KiB of arguments, 64 KiB of state, 128 KiB of encoded outcome and 256 simultaneous waits per run.

The [comparison](../../scripts/vroom-jobs-conformance.mjs) exercises pinned Pi records with SQLite. The [V tests](../../hashish/internal/durable/job_host_test.v) exercise the local host. [Verified decisions](../../hashish/internal/contracts/job.v) and [sequence models](../../test/verification/job_steps.v) cover admission, recovery, dispatch, stale invocations and retries. Callback effects, thread scheduling and SQLite durability require separate tests.

Remaining differences include automatic host scheduling, joined aborts, live version adapters, shared transactions with application documents, chained starts during finalization and propagated trace carriers. The on-disk format is local to Vroom.
