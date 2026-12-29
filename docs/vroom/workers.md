# Run Vroom workers

Use a room worker when a local application needs to process queued work for one room and stop it without abandoning an active turn. The room worker runs in the foreground under the signed-in user's broker grants. A parent process owns its standard input and reads the status stream.

Native applications can also [run approved commands in a selected machine folder](environments.md). A room worker does not grant machine access on its own.

| Command | Scope | Lifetime |
| --- | --- | --- |
| `hashish vroom drain` | Current product and actor | Attempt up to eight eligible tasks once, print the counts and exit |
| `hashish vroom worker` | Current product and actor | Continue scanning with backoff up to 30 seconds |
| `hashish vroom worker <id> [idle-seconds]` | One room, product, agent and signed-in principal | Stop after 300 idle seconds by default, shutdown or input closure |
| `hashish vroom supervise [idle-seconds [recover]]` | Held rooms in the product | Launch on the first hold, retire idle rooms after release, and stop all workers on shutdown or input closure |

A [scheduled or held prompt](signals.md) becomes eligible at the selected time or after its owner releases it. An expired hold is eligible for cleanup only. A room worker can stop while work sleeps. Restart the worker or run `vroom drain` when due. A released prompt remains eligible after its former deadline.

A [deferred reply](deferred.md) releases the lease until its deadline. `vroom drain` includes a `deferred` count when a worker schedules another poll. One of the eight slots can retry an outstanding [provider cancellation](deferred.md#abort-and-provider-cleanup). A successful acknowledgement contributes to `cancelled`. A failed retry contributes to `failed` and remains eligible after its reservation expires. Each drain makes a single pass. Keep a foreground worker active or run another drain when the job is due.

`<id>` is the lowercase UUID from `hashish vroom list`. The optional idle interval accepts 1 through 86,400 whole seconds. Select the product with `--root` and its reviewed policy with `--policy` as needed. Keep the existing OAuth session in the OS credential store. The caller needs the [grants for Vroom execution](README.md#cli-and-broker). Provider-specific grants also apply to generation.

## Background service

Run these commands in a reviewed product after [sign-in and policy approval](README.md). Use the same `--root` each time. The original `hashish vroom` and `hashish map` commands still run in the foreground.

```sh
hashish vroom start
hashish vroom status
hashish vroom config
hashish vroom apply
hashish vroom restart
hashish vroom stop
```

| Command | Result |
| --- | --- |
| `start` | Opens one local map per product root and OS profile. Copy the private `url` from the JSON reply into a browser. You can close the launching shell. A second start under the same approved session returns the existing link. |
| `status` | Returns the current state. A running listener also reports `host`, `port`, `pid` and `startedAt` in Unix milliseconds. The exit code is 0 for running and 1 otherwise. Status never returns the URL or browser key. |
| `config` | Previews the [switch files](plugins.md#configure-plugin-switches) and saved preferences for the signed-in product. It shows what the next start would select. |
| `apply` | Reloads plugin switches on the matching listener. Check `policy`, `reloaded`, `rejected` and `restartNeeded` in the receipt. The command never restarts the service. |
| `restart` | Checks the new session before stopping the previous one. Starts a fresh process with a new key and opens the existing product stores. Reopen the new URL in your browser. If stopped, this command starts the service. |
| `stop` | Withdraws the active launch, waits for requests, the listener and worker owners to finish and returns `stopped`. Repeating this command is safe. |

Run `apply` with the same profile, approved portfolio and settings paths used at launch. Each request uses a fresh probe bound to that instance. The server checks the signed-in portfolio again before loading the files. When automatic workers are enabled, a clean apply also lets failed rooms retry before their backoff expires. This applies even when the switch values are unchanged. The service checks the ticket again on the view owner. A pending restart, rejected switch or failed comparison prevents early recovery. Existing workers keep running. A suspended room stays stopped until retry or its last release. Only a held room with fresh admission can launch a replacement. The browser has no apply endpoint. Refresh an existing tab to see updated switches. The server enforces the change on subsequent requests even from an older tab.

A changed executable, including a missing or unreadable image, adds `hashish` to `restartNeeded`. The comparison uses the bytes of the native image at the launch path, including the embedded app, up to 64 MiB. Restoring those bytes clears the warning. A changed device policy adds `devicePolicy`. An invalid device policy reports `policy.kind` as `invalid` and blocks restart. A bad switch file returns exit 1 with `stopped` set to `settings` and keeps the previous selection. Repair the file and repeat `apply`.

### Identity and access

Keep the URL private. Its fragment grants browser access under the launching identity. Do not record the output of `start` or `restart` in build logs or shared transcripts. The listener binds only to `127.0.0.1` on a system-assigned port. There is no web endpoint for administration. Remote access remains off.

The launcher and child independently authorize the same product portfolio, actor, identity and policy approvals. A different session or configuration cannot reuse an existing link via `start`. Use `restart` to apply a new approved configuration. The service accepts the same optional `HASHISH_MAP_PORTFOLIO`, `HASHISH_VROOM_WORKERS` and `HASHISH_VROOM_LINKS` settings as the foreground map. It rechecks the signed-in identity and permissions on each map operation.

Only the OS credential store holds the saved browser key. The service attempts to erase its entry on a clean shutdown. A crash or unavailable vault can leave a stale entry. A replacement overwrites that slot and issues a new key. Access to data still requires the product's OAuth session and broker grants. The local OS account may inspect service status and shut it down even when signed out.

### Recovery

Use a trusted local OS profile. Its private `.hashish-vroom-<digest>` directory contains two locks and short control records. Do not copy it with a product. The lifetime lock belongs to the active server. Every status request needs an answer to a fresh challenge from its actual listener. A saved process ID cannot authorize a shutdown or identify a replacement.

- `stopped` means no process holds the lifetime lock. After a crash, run `start` again. Product data remains in its original stores.
- `notAnswering` means the owner missed the 1.5 second probe deadline. `unproven` means its reply did not establish current ownership. Neither result authorizes a new launch, a key disclosure or a signal. Check the local process and try again once it responds.
- Startup waits up to 30 seconds for a reply after launch. Shutdown waits up to 10 seconds for release. If shutdown takes longer, check status again before retrying. A timed-out restart cannot launch another listener over the old one.

This is a user-launched process. It has no boot registration, automatic respawn or forced shutdown. OS session managers can end background processes at logout. See [service measurements](quality.md#background-service) and [comparison scope](comparisons.md#background-service).

## Run work from the browser

To let a visible Vroom process your queued checks and approved model prompts, set `HASHISH_VROOM_WORKERS=1` when starting `hashish vroom` or `hashish map`. The setting is off by default. Use it only if you want opening a room to resume eligible pending work, including tasks submitted earlier. The offline demo has no worker.

On Linux or macOS, run the following in the signed-in, approved product directory.

```sh
HASHISH_VROOM_WORKERS=1 hashish vroom
```

In a new Windows PowerShell session, use the following commands.

```powershell
$env:HASHISH_VROOM_WORKERS = '1'
hashish vroom
```

Open the private link, select **Vrooms**, then open an active room. The room heading shows **Worker starting** and then **Worker running**. If the control pipe closes while the child is still alive, the heading changes to **Worker reconnecting**. The tab checks again every two seconds using the same view. Use **Run context check** or **Ask model** if the product allows it. The browser submits the task once and refreshes the transcript while work is pending. Closing a view releases its reference. To cancel work, use the task’s abort action.

- **Retry worker** requests recovery after a failed start or stop. Check for another supervisor running the same user, agent and room, then check the product policy. **Reconnect worker** rechecks the map after a lost request. Switching back to the regular launcher leaves existing tasks available for manual recovery.
- Opening the same room in two tabs of one map session shares the worker. Each visible tab renews a separate reference every 10 seconds. Switching away, hiding the tab or closing the page requests release. A lost reference expires after 35 seconds without renewal. After the final release the supervisor waits for five idle seconds and rechecks the queue before stopping.
- Admission requires a fresh matching principal, the reviewed product, an unarchived room and the direct grants for `vroom.run`, including `vroom.read`. Each renewal and retry checks admission again. Losing admission removes that view's hold. The child separately verifies the session, checks grants on scans and claims, and runs only the submitting user and agent’s eligible tasks. The OS keystore remains the credential source.
- One map session supports 256 browser views, eight reserved or live workers and 64 retained addresses across all configured products. Automatic recovery retains the failed address until retry, a clean apply or the backoff timer. Unheld addresses stay idle after recovery and expire after a minute. Browser controls cannot choose a process, script, policy, principal or agent, or stop another tab’s worker.
- On Linux, this mode requires `posix_spawn_file_actions_addclosefrom_np`, available in glibc 2.34 and newer. On older systems use the standalone CLI. The browser host must close inherited sockets atomically when starting a process.
- Before exiting the map, close the views and allow active tasks to finish. Terminating the map process can bypass cleanup. On Unix a running task can outlive its map host until the next control check. Windows closes the process job with the host. A temporary input directory can remain after abrupt termination. Reopen the app to inspect the durable task status and outstanding leases.

The internal `vroom.worker` endpoint is available only through the authenticated loopback map API when this setting is enabled. It accepts a configured product and exactly three arguments, `id`, `view` and `action`. Each view uses a fresh UUID. `attach` is idempotent on a matching address. `renew` and `retry` never create a missing view. `release` can discard a matching reference even after revocation. Reusing a live view ID at a different room or product is denied. A view ID grants no access. The host returns state metadata only. Admission appears as `vroom.view` in `hashish vroom stats`.

## Supervise several rooms

A local application can use one supervisor to keep its open rooms available for queued checks and model turns. Start `hashish vroom supervise 60 --root <product>` with redirected input and output pipes. Use the same launcher, reviewed policy and signed-in user as for the map. Wait for `{"kind":"ready"}`, then send one JSON object per line. Read stdout continuously.

Replace the ID with a room from `hashish vroom list` and send a hold when the room opens.

```json
{"kind":"hold","id":"948727f0-d8f1-4dcd-85a7-64251d7824b1"}
```

A successful first hold reports `starting`, followed by `running` once the child is ready. A typical idle worker with one open view reports this state.

```json
{"kind":"state","id":"948727f0-d8f1-4dcd-85a7-64251d7824b1","holds":1,"status":"running","idle":true,"generation":1}
```

`idle` describes queue activity. A held room stays available even when idle. `generation` counts starts during the lifetime of this local address. It has no value as an access token. State changes can interleave across rooms, so match messages by `id`.

| Request kind | Effect |
| --- | --- |
| `hold` | Add a reference for an open view. A second view shares the process. Holding a failed or suspended address preserves its state. |
| `release` | Remove one reference. The last release clears suspension. Once unheld and idle, the worker can stop after the specified interval. At that deadline the supervisor rechecks the room queue. Eligible work extends the interval until the worker can claim it. |
| `status` | Read a known address after rechecking access. |
| `stop` | Ask the room to exit. A held address remains suspended until retry or the last release. |
| `retry` | Clear suspension or failure. A new process starts only if the room is held and passes admission. |
| `shutdown` | Omit the ID. Stop all workers and exit. Closing the controller input at a line boundary has the same effect. |

Each command except `shutdown` takes exactly one `id` alongside `kind`. Rejected holds, invalid releases and unknown rooms return `{"kind":"denied","id":"…"}`. Malformed messages close the supervisor. Input lines have a limit of 512 bytes before the newline. The controller accepts up to 256 references per room, eight held or live addresses and 64 retained addresses. A clean, stopped, unheld record expires after one minute. In manual mode, a failed address stays failed until retry. To retire an unheld failure, retry with zero holds.

The map uses timed recovery. To opt a pipe into the same behavior, run `hashish vroom supervise 60 recover --root <product>`. The first failed worker waits one second. Failures less than an hour apart double the delay up to ten minutes. An hour between failures resets the delay. An explicit `retry` clears the failure history and lifts a stop. A timer leaves a stop in effect. A held room needs fresh broker approval before every replacement. Unheld rooms stay idle. Shutdown suppresses all launches.

The [pinned runner replay](../../scripts/vroom-runner-conformance.mjs) drives Pi's local runner with a virtual clock and synthetic children through 126 transitions. The [route tests](../../hashish/internal/chord/runner_recovery_test.v) exercise those decisions in V. The [signed-in test](../../test/integration/vroom-supervisor.mjs) checks real contention on a room lock in both modes. Timers are local to the supervisor. Task claims, retry limits and committed answers remain in the durable store.

The parent binds the product, user, agent, policy digest and room at launch. The child independently verifies the OS session and the binding. It rechecks access on each scan and claim. Control messages cannot select an executable, environment, provider or credential. `vroom stats` reports `vroom.supervise` lifetime separately from `vroom.worker`. A fatal error or crash follows the selected retry mode. An unexpected clean exit from a running worker permits one immediate recovery per minute while held. A second lost link within that minute follows the failure policy.

The room must report `ready` within a minute of launch. The initial `started` message alone does not cancel that deadline. If the child closes its output pipe while it is still running, the parent gives it five seconds to exit. A subsequent stop keeps the original deadline. On shutdown the parent closes child input. A running claim has five seconds of grace before forced termination. A requested stop counts as clean when the child returns zero or the OS confirms termination by signal or by the supervisor’s job termination. A nonzero cleanup result counts as a failure even after a stop. Normal lease and retry rules apply to interrupted work. The supervisor cleans up the room’s private temporary model input after it reaps the worker. A crash of the supervisor itself can still leave a staging directory in the OS temporary folder. The controller checks deadlines between synchronous operations, so a slow credential check can delay a timer. Windows uses a job object. Linux and macOS use dedicated process groups. On Linux the standalone CLI uses atomic descriptor closure when available. Its older libc fallback requires readable `/proc/self/fd`. On Unix, cleanup covers descendants that stay in the group. Install only trusted extensions.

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

- Room discovery checks a single summary, its active task IDs and any due cancellation scoped to that room. Another room's queue cannot displace a task. A fresh broker call rechecks the product, principal, agent, policy and grants on each scan and each execution. The worker polls after one second, then backs off to five seconds. It checks the queue again before an idle exit.
- A private SQLite transaction on a dedicated file in `.hashstack` holds one lock per product, room, agent and user within the product root. The name is a digest of the address. A second room worker for the same address fails immediately. The file remains in place when the owner exits. The OS releases the lock even after a crash. Use local storage with reliable SQLite file locking.
- Stop is cooperative. A synchronous turn already in progress can finish. The worker checks the pipe before claiming the next turn, including within a batch. To cancel the turn itself use the [durable abort operation](../durable.md). After an abrupt exit, a replacement must respect outstanding task leases and retry limits. Product-wide scans and explicit `run` calls continue to use durable fencing.
- `hashish vroom stats` reports the signed-in user's terminal `vroom.worker` and `vroom.scan` events and duration percentiles. Worker duration covers the managed process loop. Generation and task results have separate events. A process killed externally can leave a start record without a terminal event. The control stream contains no task text, lease or identity.

## Run an approved V plugin

A trusted native application can keep one compiled plugin open for several calls. The [Notes worker](../../examples/vroom/plugin/notes/main.v) exposes two read methods. Its [host](../../examples/vroom/plugin/main.v) asks why Billing is on hold, tries an unregistered approval and closes the child. The example uses a synthetic account and a temporary product root.

Build the sample in a new private directory. These steps hash the executable you just compiled for this demonstration. In production, pin the hash in reviewed policy before deployment. Never approve an unknown binary by computing its digest at launch.

On Linux or macOS, run from the Hashish checkout. On macOS use `clang` in place of `gcc`.

```sh
export HASHISH_EXTENSIONS_DIR="$(mktemp -d)"
.tools/v/v -cc gcc -o "$HASHISH_EXTENSIONS_DIR/ext.notes" examples/vroom/plugin/notes
pin="$(shasum -a 256 "$HASHISH_EXTENSIONS_DIR/ext.notes" | cut -d' ' -f1)"
.tools/v/v -cc gcc run examples/vroom/plugin "sha256:$pin"
```

In Windows PowerShell, use a private directory controlled by the current account.

```powershell
$env:HASHISH_EXTENSIONS_DIR = New-Item -ItemType Directory -Path (Join-Path $env:TEMP ([guid]::NewGuid().ToString())) | Select-Object -ExpandProperty FullName
$image = Join-Path $env:HASHISH_EXTENSIONS_DIR "ext.notes.exe"
.tools/v/v.exe -cc gcc -o $image examples/vroom/plugin/notes
$pin = (Get-FileHash -Algorithm SHA256 -LiteralPath $image).Hash.ToLowerInvariant()
.tools/v/v.exe -cc gcc run examples/vroom/plugin "sha256:$pin"
```

The host prints the following lines.

```text
Billing  |  Hold
Waiting for a clean security scan.
Approval denied
```

### Integrate a worker

1. Implement a fixed plugin with [sdk.worker](../../sdk/worker/worker.v). Register a name, an ordered list of methods and an invoke handler. A start handler and shutdown callbacks are optional. Keep stdout for protocol frames. The SDK reports a generic failure and runs closers in reverse order on an orderly stop.
2. Install a single executable as `ext.<id>` or `ext.<id>.exe`. Protect the directory, parent directories and file from replacement. The host checks the [same installation restrictions](../extensions.md) as other V extensions. A child runs with the current OS account's permissions. Deploy only trusted code. The private pipe limits what the host passes to the child. It does not isolate filesystem or network access.
3. Use `hashish.vroom_plugin_binding` to bind the method list, image digest, timeout, principal digest, product and room UUID. Pass the absolute product root, the same identity and a trusted grant lookup to `hashish.start_vroom_plugin`. The callback receives principal, product, room, plugin name, binding digest and method. Validate the entire tuple against current policy. Return zero for denial or the exclusive expiry in Unix seconds. An empty method checks permission to use the worker. Recheck product and room access as well as the worker and method grants. The example grants are local to the demo.
4. Call `worker.call(method, value)` and always defer `worker.close()`. A copy shares the same lease. A second host cannot acquire the same plugin address under the same product root until the owner closes. A different room or principal has its own address.

### Transport and failure behavior

- The host uses Chord's worker control envelope and slot transitions over private pipes. It checks `started` and `ready`, then requires a busy event, result and idle event for each call. Each frame must carry the current random request ID. A model cannot provide a path, shell command, script, capability or worker credential.
- One child handles one approved plugin with up to 32 named methods. Request and result text are limited to 2,048 UTF-8 bytes each. The encoded pipe frame must fit in 4,096 bytes. The exchange deadline defaults to five seconds and accepts 1 through 30,000 milliseconds. Diagnostics are counted separately and capped at 65,536 bytes. Keep host grant lookups bounded because synchronous callbacks cannot be interrupted.
- Calls are serialized by refusing overlaps. The host checks the grants before sending and before publishing. Expiry of the original grant, clock rollback or closing the handle can suppress a late reply. A close during a call retires the handle immediately and lets the caller release the process. An orderly shutdown allows three seconds for cleanup before forced termination.
- After lost, invalid or expired replies the host retires the process. It never repeats the request. Reconcile any remote effect before starting another worker. Reopen with fresh authorization. A worker can have performed its action even if the caller received no result.
- This API is for native hosts. The browser cannot install code or launch arbitrary processes. Use the [native plugin host](plugins.md#update-a-native-plugin) for explicit updates across rooms. The host runs prebuilt native workers only.

See [native worker checks](quality.md#native-plugin-workers) for the V tests and pinned Chord replay.

## Keep one build until restart

This section describes a fixed worker base. A [host with explicit updates](plugins.md#update-a-native-plugin) owns a separate base per version and keeps the room addresses across changes.

For a long-running native host, take one snapshot of an approved V executable when the host starts. Reuse the handle across Vrooms. Each launch still checks the user, product, room, approved digest and permissions. An installation update cannot change an existing snapshot. Revoke the old permission and close existing workers if the old version must stop.

```v
base := hashish.build_vroom_plugin_base(scratch, spec)!
defer { base.close() or { eprintln('Worker cleanup needs review') } }
inputs := base.inputs()
worker := base.start(root, principal, product, room, grant)!
defer { worker.close() }
status := worker.call('version', 'billing')!
```

Use an existing private, absolute scratch directory outside the product tree. On Unix it must belong to the current account and be inaccessible to other accounts. On Windows restrict its ACL to the running account. Keep the installation, scratch directory and ancestors under operator control. The filesystem must allow execution. Use a standalone, trusted program that works in its own empty directory. It still has the permissions of the account running the host.

- The host checks the same executable it reads, up to 64 MiB, and retains its bytes and method list in memory. `inputs()` returns a copy of the build manifest with one filename and its SHA-256 digest. It never contains a private path or executable data. A bad digest fails the build.
- The first authorized start writes the captured bytes to a new private directory. Later starts recheck the file and its digest before launch. If a cleaner removes the image, the next launch with no active children restores the original bytes in a fresh directory. A changed file, link or unexpected directory identity blocks launch. No case falls back to a newly installed binary.
- Keep one base for the life of the host. Closing it blocks new starts through every copy. Close all workers to retire their permissions and release the staged file. If a worker is still running when its base closes, cleanup waits for the final child to exit. Call `base.close()!` again after the last worker to check for cleanup errors. Investigate unexpected files. Cleanup never recursively removes a directory.
- To deploy a new version, install its reviewed executable, approve the new digest and restart the host with the new configuration. Restarting with an outdated digest fails. The host chooses when to construct a new base. The direct `start_vroom_plugin` API continues to check the current installation on each launch.

The [executable test host](../../test/integration/base_host/main.v) shows the grant lookup and the [version test](../../test/integration/plugin-base.mjs) compares the two host processes with the [recorded Chord results](../../hashish/internal/chord/testdata/worker-base.json). This V implementation starts from a precompiled native program. Source bundling, lazy JavaScript imports and source maps remain outside this check.

## Reference coverage

The [pinned inventory](worker-api.json) covers both [Chord worker entry points](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/node/workers). The [V slot](../../hashish/internal/chord/worker_slot.v) takes serialized events for one address. It distinguishes a 60-second connection deadline from readiness, tracks idle time, applies a five-second stop grace, and separates process exit from publication after outstanding commits settle. Stale incarnation numbers are rejected. One running-link loss can recover per minute. A crash or repeated loss leaves the address failed until retry or rollout.

The [held address](../../hashish/internal/chord/worker_route.v) and [foreground supervisor](../../hashish/internal/engine/supervisor.v) use the same slot with [Roam’s separate readiness and disconnect rules](../../hashish/internal/chord/runner_process.v). The [exit replay](quality.md#worker-process-recovery) includes late stops and the delay between process exit and store settlement. [Native tests](../../hashish/internal/engine/supervisor_host_test.v) exercise process exit and replacement. [Signed-in tests](../../test/integration/vroom-supervisor.mjs) cover two queues, competing supervisors, release, retry and revocation. The [browser workflow](../../test/integration/vroom-views.mjs) covers shared tabs, a single model invocation per prompt, room and user isolation, release and access loss. Build memoization, general host routes, cross-process watches, reading lock state without taking it, shipped script loading and hot reload remain open.

The comparison reads Git objects from the pinned commit. It runs reviewed definitions for build set comparisons, error handling and message conversion. It never imports a plugin or launches a Pi worker.

```sh
node scripts/vroom-runner-conformance.mjs /path/to/pi --check
node scripts/vroom-worker-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc test hashish/internal/chord/{runner,worker}_*_test.v hashish/internal/engine/{room_worker,supervisor_host}_test.v
```

[Fixture tests](../../hashish/internal/chord/worker_conformance_test.v) compare 26 starting sets against 26 targets in three modes, giving 2,028 decisions. They also cover 279 error cases, 19 reload reports, 10 envelopes and 16 extraction probes. The [process tests](../../hashish/internal/chord/worker_lock_test.v) kill a disposable child and reacquire its address. The [Linux sign-in suite](../../test/integration/vroom-worker.mjs) exercises two users, two rooms, a local model, permission changes, shutdown during an active turn and resumption. See [worker measurements](quality.md#worker-lifecycle).
