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
