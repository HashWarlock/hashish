# Start a coding project in Vroom

A native V host can create a project in an authorized product room. Each session keeps the approved machine, folder, model and sharing choice from the time it started. Editing the project's defaults affects future sessions. The [offline example](../../examples/vroom/coding/main.v) opens a release review, restarts with an upload pending and checks a file in the selected folder.

```sh
.tools/v/v -cc gcc run examples/vroom/coding
```

```text
Billing  |  Review opened in inventory.
Review   |  Plan attached after restart.
Review   |  Inventory is ready for version 2.4.0.
```

## Configure the host

1. Resolve the signed-in principal, product and room in the trusted host. Bind them to a `VroomMachineSelection` with an approved machine ID and one absolute machine root. The root must exclude the private store's `.hashstack` directory. Give it a dedicated OS account or directory with only the files needed for the project. Keep credentials in the system keystore.
2. Supply a `VroomCodingHost` with the selection, version, nearest session defaults, an ordered list of offered model IDs, and callbacks for authorization, machine access and model generation. Use a stable local ID for each reviewed provider and model configuration. Increment the version for incompatible changes. The host routes each call to the exact model in the address.
3. Create the project with `hashish.create_vroom_project(root, id, host, options)`. Use a private storage root with owner-only permissions on Unix. The project name and its one set of defaults commit together. Specify an existing folder relative to the machine root or an absolute folder inside it. The model defaults to the inherited model. A session without a model uses the first offered one. If no model is available, the caller retains the draft and can retry the same request after sign-in.
4. Call `project()` for the current settings and revision. Pass the project ID and that revision to `start(request, input)`. The request ID is also the new session ID. To handle navigation, use `launch(request, input, visible, show)`. A closed screen still leaves the handoff in the session. Only a newly created session on a visible screen triggers `show`. The host can use `VroomCodingReadiness.state()` to distinguish a pending lookup, a denied role, an error and a ready screen.
5. Use `edit(request, expected_revision, settings)` to change the defaults. A session can override its own folder and model. It cannot force sharing on. Private projects and restricted requests always produce private sessions. Sharing is eligibility metadata for the host. This API does not publish a transcript or grant access to another person.

## Send and recover

The [private journal](../../hashish/internal/roomcoding/store.v) binds one project to its product, room, principal, machine and host version. It contains plaintext prompts, uploads and results. Protect the store and its backups. Call `close()` to drain work, or `request_close()` inside a callback. Resume with `hashish.open_vroom_project(root, id, host)`. A single local writer holds the lease.

| Operation | What happens |
| --- | --- |
| `start` | Commit the session and first input together. With attachments, save the draft and the file declarations first. |
| `upload` | Match a file by name, byte count and SHA-256 digest. The last successful upload admits the prompt if no retry is required. |
| `upload_failed` | Keep the draft in the same session. Use a new request ID to retry the matching upload. |
| `resume` | Confirm a draft after an upload failure or a withheld Send grant. All files must be ready. Restoring access alone never sends it. |
| `send` | Queue later inputs behind the first message. Each queued input starts at a subsequent turn boundary. |
| `step` | Run one model or read-only tool round. Use `view(id).phase` to distinguish uploading, draft, model, tools and idle. |
| `answer` and `file` | Read the final answer for a specific request or recover an authorized attachment from this session. |

Declare files with `hashish.vroom_coding_attachment(name, bytes)`. The caller retains unuploaded bytes. Once the session exists, supply those bytes directly through `upload`. Attachments stay in the session journal, outside the checked-out source tree. The model receives file names and sizes with its messages. It can request an approved relative source path with `read` or a declared attachment name with `read_upload`. Both use a single `path` argument. Each returns bounded, nonempty UTF-8 text. There is no shell or write tool.

Choose a unique request ID for each operation within the project. Retry with the identical input after a lost receipt. A retry returns the current state without repeating the operation. Reopening validates the original declaration, contiguous revisions, individual receipts and each state transition. It does not invoke the provider. A provider call interrupted before its reply commits can run again. Hosts must tolerate replay.

## Session layouts

A native host can save the transcript, splits, active tabs and zoom separately for each session and conversation. Use the empty string for the main conversation and a canonical positive decimal ID for a branch. The selected address and browser history belong to the caller.

```v
page := workspace.area('session', '')!
change := json2.decode[json2.Any]('{"kind":"navigate","focused":"transcript","narrow":true,"action":{"kind":"open","focus":true,"view":{"kind":"part","part":"files","piece":[]}}}')!
saved := workspace.edit_area('session', '', page.revision, change)!
```

Render `saved.layout` at `saved.revision`. Apply `saved.focus` and the route segments in `saved.route` only when the edit succeeds. An empty `history` leaves the address alone. On a narrow screen, opening the first side panel from chat uses `push`. Switching side panels uses `replace` so Back returns to chat. Closing the active file restores the previous selection when available. Reload on a conflict or uncertain write.

The host grants `area` and `edit_area` against the conversation ID. Editing also requires the edit role. Check `area_view` against the canonical JSON pair of conversation and complete view, including each path segment. For example, the files panel above requests `{"conversation":"","view":{"kind":"part","part":"files","piece":[],"tabs":"one"}}`. Reads hide denied views. A partial layout cannot overwrite the original. The writer checks both sets of views again under the commit lock and before returning the result.

The private Chord store keys each layout by the bound workspace, session and conversation. It checks the saved revision and content receipt on load. A layout is limited to 48 panes, 95 tree nodes, depth 24 and 64 KiB. Changes leave the session's model turn and event budget alone. Keep the store private because view addresses can contain filenames.

The [grid replay](../../scripts/vroom-coding-area-conformance.mjs) covers 33 pinned tests with 114 recorded steps and nine additional boundary steps. The [React replay](../../scripts/vroom-coding-moves-conformance.mjs) runs five pinned tests in Chromium and records 11 committed actions with a local route and viewport. The [V suite](../../hashish/internal/dashboard/session_area_test.v) checks the results. The [workspace suite](../../hashish/internal/roomcoding/workspace_test.v) checks recovery, stale revisions, access changes and receipt mismatches. On Linux x64, six layout and 18 workspace tests passed. Loading, focusing and encoding a 16-tab layout took 0.84 ms at the median and 4.24 ms at p95 over 101 warm samples on a shared host. These timings exclude disk and browser work.

The [decision functions](../../hashish/internal/contracts/coding_area.v) and [sequences](../../test/verification/coding_area_steps.v) passed 222 uncached proof obligations across 21 functions. These proofs cover bounded decisions such as placement, history and commit eligibility. The browser dashboard still needs to connect to the native host. The narrow-screen replay uses a synthetic viewport.

```sh
npm ci --prefix test/integration --ignore-scripts
node scripts/vroom-coding-area-conformance.mjs ../pi --check
CHROMIUM_PATH="$(command -v chromium)" node scripts/vroom-coding-moves-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/internal/dashboard/session_area_test.v
```

## Access checks

The authorization callback must be thread safe and fast. It can run under the journal writer lock and must never reenter the project. Resolve membership, a live reference, approval for the exact operation, a positive grant generation and an expiry in Unix milliseconds. A changed generation, expired grant or clock rollback invalidates the handle. The current and original expiry both apply. The machine callback independently checks Work, the selected folder and the exact file. A new machine generation or replaced folder invalidates the saved placement, including after a restart.

| Actions | Required decisions |
| --- | --- |
| `open`, `project` | Permit this principal to use this private project and read its defaults. |
| `create`, `edit` | Require Edit. A private project also requires Admin at creation. Enabling sharing on edit requires Share. |
| `start`, `view`, `send` | Require Make for a new session. Check View before returning any session state. Check Send before admitting the first prompt and each later message. |
| `upload`, `failure`, `resume` | Approve attachment and retry operations in this session. |
| `model`, `tool`, `step` | Grant the selected model and the read-only tools offered to it. The host schedules each step. |
| `read`, `read_upload`, `answer` | Recheck file access throughout the session, including historical dependencies before later model calls and answer delivery. |

## Limits and verification

The host supports up to 64 sessions per project and 4,096 journal revisions. Each session supports 64 inputs with up to eight waiting, eight files of up to 64 KiB each, and 64 distinct source paths. The encoded prompt limit is 1,024 bytes. Each tool result allows up to 2,000 encoded text bytes. File paths cannot cross the selected root or follow links.

The [comparison](../../scripts/vroom-coding-conformance.mjs) runs the pinned Roam project maker, readiness function and first-send closure with local dependencies. The [V tests](../../hashish/internal/roomcoding/workspace_test.v) use actual temporary folders and Chord stores. The [restart tests](../../test/integration/turn-restart.mjs) terminate native processes. See [timings](quality.md#coding-projects) and the [formal models](../../test/verification/coding_steps.v).

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-coding-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/internal/roomcoding/workspace_test.v
.tools/v/v -cc gcc -o bin/turn-restart test/integration/turn_restart
node --test test/integration/turn-restart.mjs
bash scripts/verify.sh --recovery
```

Signed-in browser project controls, shared project navigation, scratch spaces, remote machine setup and the upstream desktop and phone browser scenarios remain open. The host supplies inherited defaults and model routing. It does not create real provider accounts.
