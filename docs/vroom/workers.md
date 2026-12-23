# Run a worker for one Vroom

Use a room worker when a local application needs to process queued work for one room and stop it without abandoning an active turn. The room worker runs in the foreground under the signed-in user's broker grants. A parent process owns its standard input and reads the status stream.

| Command | Scope | Lifetime |
| --- | --- | --- |
| `hashish vroom drain` | Current product and actor | Attempt up to eight eligible tasks once, print the counts and exit |
| `hashish vroom worker` | Current product and actor | Continue scanning with backoff up to 30 seconds |
| `hashish vroom worker <id> [idle-seconds]` | One room, product, agent and signed-in principal | Stop after 300 idle seconds by default, shutdown or input closure |

`<id>` is the lowercase UUID from `hashish vroom list`. The optional idle interval accepts 1 through 86,400 whole seconds. Select the product with `--root` and its reviewed policy with `--policy` as needed. Keep the existing OAuth session in the OS credential store. The caller needs the [grants for Vroom execution](README.md#cli-and-broker). Provider-specific grants also apply to generation.

## Launch from a local application

This example uses Node as the parent of the V executable. Pass an ID as the first argument, use your approved working directory, and keep the pipe open while the worker should run. On Windows, use redirected pipes for this mode.

```js
import { spawn } from 'node:child_process';
import { createInterface } from 'node:readline';
import { once } from 'node:events';

const child = spawn('hashish', ['vroom', 'worker', process.argv[2], '60'], {
  stdio: ['pipe', 'pipe', 'inherit'],
});
const closed = once(child, 'close');
const lines = createInterface({ input: child.stdout, crlfDelay: Infinity });
for await (const line of lines) {
  const message = JSON.parse(line)['chord.workers'];
  console.log(message.kind, message.idle ?? '');
}
const [code, signal] = await closed;
if (code !== 0) throw Error('Worker ended with ' + (signal ?? code));
```

To request an earlier stop, have the parent write the following line with a trailing newline, or close stdin at a line boundary.

```json
{"chord.workers":{"kind":"shutdown"}}
```

The launcher sets the address locally. No credentials, policy, room paths or scripts are accepted over stdin. The worker emits one JSON envelope per line. Read stdout continuously so a pipe filled with unread status messages cannot stall the worker.

| Report | Meaning |
| --- | --- |
| `started` | The signed-in queue scan succeeded and the address lock is held. |
| `ready` | `idle` describes the first batch. `runs` is empty and `report` has no loaded plugins. |
| `idle` | The worker switched between idle and busy. Read durable task status to distinguish completion from an unsuccessful attempt. |
| `reload_failed` | An empty `reload` with `scripts: []` was requested. The native task worker has no loaded plugin runtime. |
| `fatal` | A fixed public failure. Review access, duplicate ownership and the caller’s messages. The process exits unsuccessfully. |

Input lines are limited to 1,024 bytes before the newline. A partial line has five seconds to finish. At most eight consecutive empty reloads are allowed. A truncated frame, an unexpected command, a duplicate member, extra fields and nonempty script arrays fail closed. This is a local JSON control binding. Pi uses a V8 IPC channel with a separate link for host traffic.

## Data, recovery and telemetry

- Discovery checks a single summary and its active task IDs. Another room's queue cannot displace a task. A fresh broker call rechecks the product, principal, agent, policy and grants on each scan and each execution. The worker polls after one second, then backs off to five seconds. It checks the queue again before an idle exit.
- A private SQLite transaction on a dedicated file in `.hashstack` holds one lock per product, room, agent and user within the product root. The name is a digest of the address. A second room worker for the same address fails immediately. The file remains in place when the owner exits. The OS releases the lock even after a crash. Use local storage with reliable SQLite file locking.
- Stop is cooperative. A synchronous turn already in progress can finish. The worker checks the pipe before claiming the next turn, including within a batch. To cancel the turn itself use the [durable abort operation](../durable.md). After an abrupt exit, a replacement must respect outstanding task leases and retry limits. Product-wide scans and explicit `run` calls continue to use durable fencing.
- `hashish vroom stats` reports the signed-in user's terminal `vroom.worker` and `vroom.scan` events and duration percentiles. Worker duration covers the managed process loop. Generation and task results have separate events. A process killed externally can leave a start record without a terminal event. The control stream contains no task text, lease or identity.

## Reference coverage

The [pinned inventory](worker-api.json) covers both [Chord worker entry points](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/node/workers). The [V slot](../../hashish/internal/chord/worker_slot.v) takes serialized events for one address. It distinguishes a 60-second connection deadline from readiness, tracks idle time, applies a five-second stop grace, and separates process exit from publication after outstanding commits settle. Stale incarnation numbers are rejected. One running-link loss can recover per minute. A crash or repeated loss leaves the address failed until retry or rollout.

The room CLI uses the start, ready, idle, stop and settlement decisions with synchronous local operations. A parent launching the CLI owns process termination and restart. The other supervisor decisions have [deterministic event tests](../../hashish/internal/chord/worker_slot_test.v). Automatic route holds, build memoization, process tree supervision, cross-process watches, reading lock state without taking it, executable plugin hosting and hot reload remain open.

The comparison reads Git objects from the pinned commit. It runs reviewed definitions for build set comparisons, error handling and message conversion. It never imports a plugin or launches a Pi worker.

```sh
node scripts/vroom-worker-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc test hashish/internal/chord/worker_*_test.v hashish/internal/engine/room_worker_test.v
```

[Fixture tests](../../hashish/internal/chord/worker_conformance_test.v) compare 26 starting sets against 26 targets in three modes, giving 2,028 decisions. They also cover 279 error cases, 19 reload reports, 10 envelopes and 16 extraction probes. The [process tests](../../hashish/internal/chord/worker_lock_test.v) kill a disposable child and reacquire its address. The [Linux sign-in suite](../../test/integration/vroom-worker.mjs) exercises two users, two rooms, a local model, permission changes, shutdown during an active turn and resumption. See [worker measurements](quality.md#worker-lifecycle).
