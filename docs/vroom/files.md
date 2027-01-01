# Product lifecycle files

Every Vroom has a versioned filesystem in the product's `.hashstack/vroom.sqlite`. The same stage directories appear in new and existing rooms, including at revisions with no saved files. Open a room, select **Lifecycle files**, choose a stage and select **New file**. Enter a filename, write the content and select **Save file**. Product readers can open the saved version. Drafts stay in the editor.

| Directory | Example | Purpose |
| --- | --- | --- |
| `plan` | `outcome.md` | Business outcome, owner and measures |
| `design` | `boundaries.md` | Data flows and trust boundaries |
| `build` | `manifest.json` | Inputs and build record |
| `verify` | `review.md` | Assessment evidence |
| `release` | `rollback.md` | Release and rollback decisions |
| `operate` | `runbook.md` | Monitoring and ownership |
| `respond` | `incident.txt` | Containment and recovery |
| `retire` | `retention.md` | Retention and sanitization decisions |

## Upload from the map

Open **Lifecycle files** in an authorized Vroom and select a stage. Choose **Upload files** or drop files on the panel or a stage in the tree. Each card shows the destination. Edit the lowercase filename before publishing. A file must contain 1 to 4,096 bytes of UTF-8 Markdown, text or JSON. The list accepts up to 16 files and the room holds up to 64.

Select **Upload** on each card to share the content with product readers. **Replace** publishes a new version of an existing file. Finish or cancel an earlier selection for the same path first. Save or discard any draft or review for that path before replacing it. **Cancel** is available until the writer submits the change. Closing the panel discards selections that have not been submitted.

If the connection drops, the editor compares your request, actor, revision, path, byte count and digest with the refreshed history and manifest. Retry an unconfirmed write on the unchanged revision with its original request ID. If the room advanced, review the current file before acting again. The composer continues to use its separate create-only attachment flow.

## Read or update a file

Run these commands in the product directory after [sign-in](README.md#launch-from-a-product). Replace the example ID and revision with the values returned by your product.

```sh
hashish vroom list
hashish vroom files a7accbea-b029-4701-a1cb-bb1e335c67b4
```

Save this example as `request.json`. Use the **room** revision from the listing. Generate a new UUID for each new operation and keep the same request unchanged when retrying.

```json
{
  "id": "a7accbea-b029-4701-a1cb-bb1e335c67b4",
  "revision": 3,
  "requestId": "06ee98f8-f32b-43b2-b90e-4c02cae45977",
  "action": "put_file",
  "path": "plan/outcome.md",
  "content": "Review courier exceptions within one business day."
}
```

```sh
hashish vroom write request.json
hashish vroom file a7accbea-b029-4701-a1cb-bb1e335c67b4 plan/outcome.md 4
hashish vroom checkout a7accbea-b029-4701-a1cb-bb1e335c67b4 4
```

Use `move_file` with `path` and `destination` to rename a file or change its stage. Use `remove_file` with just `path` alongside the operation metadata. A concurrent update invalidates stale writes. Review the new revision before resubmitting. A reset preserves files. A fork copies the selected revision. Archived rooms are read-only.

Use `vroom.read` with `id` and `files: true` to get the manifest, or `id` and `path` to get one body. Both reads and all three CLI read commands accept an optional revision and default to the current revision. The manifest lists paths, byte counts, last change revisions and digests. Saving a file does not publish its contents in the transcript or message search. Sending comments explicitly shares the selected passages. Telemetry records the action name, timing and outcome.

## Git review

Use the [V example](../../examples/vroom/git-review/main.v) to compare a Billing commit and an uncommitted edit to the main branch. It prepares a temporary repository, prints the changed lines and removes the repository. Run it from the project root with Git on your path.

```sh
v run examples/vroom/git-review
```

```text
Billing  |  billing compared with main
Billing  |  Clear the billing check
Billing  |  release.md  +2  -1
Billing  |  +Ready for review
Billing  |  +Ship on Friday
Billing  |  Draft restored on line 2
```

### Authorize a repository

A signed-in native host sets `VroomWorkspaceScope.git` to the absolute path of a trusted Git installation. The default is disabled. Require an active member, an unexpired grant, `read`, `git_review` and an approved folder covering the repository root. The callback receives `git_stack`, `git_files` or `git_patch` for that root. Machine access alone is insufficient. A review grant covers the **whole repository and its history**, including commit subjects, authors and old paths. Grant it only to people cleared for that scope.

Use a stable, trusted local checkout with a real `.git` directory. Vroom rejects ancestor discovery, linked worktrees, alternate object stores, config includes and partial clones. Git runs with fixed arguments, private pipes and an isolated environment. The runner disables optional index writes, external diffs, filters, text converters, hooks, filesystem monitors and lazy fetching. This assumes the host controls Git, repository metadata and the mount. Use a separate protected checkout when other processes can replace those files.

### Select changes

1. Call `client.git_stack('build', '/project')`. The first row is `working` when edits exist. Up to 200 commits follow in Git log order. The base uses the remote default branch first, then the usual remote and local main or master branches.
2. Build a `hashish.VroomGitRange` using the returned `review` and full revision IDs. Choose the oldest included row as `from` and the newest as `to`. Repeat an ID for a single commit or use `working` twice to inspect only local edits.
3. Call `client.git_files('build', '/project', span, '')`. Pass a repository-relative folder to expand a group. New folders with at least 100 added files can fold. Each response shows up to 3,000 files and 3,000 groups. Counts for untracked files are limited to the first 200 visible regular files up to 1 MiB each. Zero can mean an unavailable count.
4. Call `client.git_patch('build', '/project', span, file.path, false)`. The last argument enables full context when true. Check `cut` before relying on completeness. Patches end on a complete line within 1 MiB. The host limits each Git process to 15 seconds and rejects oversized metadata.

The host rechecks the grant before each command and before returning results. Refresh the stack after an access, branch or status change. **Working edits are live.** File bytes can change without changing Git status. Use commit IDs for a repeatable comparison.

Workspace path rules apply to both sides of detected renames. Credential checks can reject a patch or commit title, but cannot identify every secret or infer provenance when Git reports unrelated additions and deletions. This API reads changes locally. It does not send patches to a model or implement the browser review pane. See [quality checks](quality.md#git-review) for the verification scope.

### Review files in a Changes pane

Pass the conversation segment to `hashish.vroom_changes_route`. Empty segments select the open conversation. An explicit key must contain one to 20 decimal digits and start above zero. Use `route.inner` for the remaining segments and `route.segments()!` for the return link. Opening a link still requires access to the workspace.

Build the file list from the approved `git_files` response. The [example](../../examples/vroom/git-review/main.v) uses one queue per pane.

```v
tree := changes.tree('')!
if tree.len == 0 || tree[0].kind != 'file' { return error('Choose a file') }
slots := hashish.vroom_patch_slots(2)!
request := slots.request()
patch := client.queued_git_patch(request, 'build', '/project', span, tree[0].path, false)!
marks := patch.review()!.word_changes()
```

Choose a file row before asking for a patch. Folder rows precede files. A chain with only one folder at each level uses one name and retains its full repository path. A `new` folder shows its file count. Expand it by passing its path to both `git_files` and `tree`. Vroom rejects a result outside that folder.

Use one request per patch. Submit loads from the host’s background tasks. Up to 64 slots and 3,000 waiting requests are supported. Call `request.cancel('Pane closed')` from the owner when the file is dismissed. A canceled waiter never starts. A running Git operation retains its slot until it finishes and its response is discarded. The grant is checked on submission, at dispatch and before delivery.

`word_changes` maps patch row indexes to half-open UTF-16 ranges. The pane pairs adjacent removed and added runs. Pairs over 400 tokens per line or sharing less than a third of the longer line stay unmarked. A retained word separates two highlights. Whitespace alone joins them.

`hashish.vroom_review_prompt` formats the selected review comments, including side, line range, optional quotes and reply status. It escapes markup in both attributes and text. It does not grant access, persist comments or deliver a message. Keep those actions with the signed-in session host. See [Changes pane checks](quality.md#changes-pane).


### Discuss a Git change

The signed-in host supplies `git_author` (`person` or `agent`) and `git_name` on the `git_comments` grant. Use an empty name for an agent. Bind the agent's authenticated principal to its home session. Each call checks membership, read and review privileges, expiry, the folder, tool set and generation. A separate `git_send` grant must also allow work, context and model use. An agent cannot send a person's drafts. Reopen the handle after a grant change.

```v
discussion := client.git_comments('build', '/project')!
id := discussion.comment(hashish.VroomGitAnchor{
    path: 'a.txt'
    side: 'new'
    line: 2
    end_line: 3
}, 'Does the new limit apply to retries?')!
discussion.edit(id, 'Does the retry limit include the first attempt?')!
notes := discussion.list()!
```

Use `git_repository` to distinguish an approved folder without Git metadata from a refused read. To target a specific comparison, supply `review`, `from` and `to` from the current stack. Omitting all three selects the full stack. Supply the displayed lines in `quote` for a historical selection. Without a quote, Vroom reads the working file under the mount, up to 2 MiB. It keeps up to 50 lines of 4,000 UTF-16 units each. Pass `comment.marker()` to the thread mapper only after filtering by path and range.

Comments are shared within the authorized product, session, machine and repository. A person's draft is visible in that review, including to agents. Only its author can edit or send it. Replies share the start's anchor. `resolve(id, true)` affects all non-drafts in the thread. `remove(id)` removes a reply or, for a start, the entire thread. A pending delivery protects the rows it needs.

Keep the session root private. On Unix it must grant no access to other users. The store under `.hashstack` accepts up to 3,000 comments within a 7 MiB budget, with 8,000 UTF-16 units per body. For delivery call `discussion.send(request_id, turns)!` with the matching durable turn session. At most 500 of the caller's drafts can fit in one batch and the encoded turn input must fit in 1,024 bytes. Shorten an oversized batch before trying again. Reuse the same request ID on recovery. The returned count covers only the acknowledged batch. See [session Git checks](quality.md#session-git-comments).

### Run the interactive Changes pane

Create one `hashish.vroom_git_pane()` per authorized repository view. [The Billing example](../../examples/vroom/git-review/main.v) takes a draft from the displayed working patch through a fresh read from SQLite. [The controller](../../hashish/internal/roomgitpane/pane.v) and [renderer](../../hashish/internal/roomgitpane/render.v) run in V. An embedding application supplies browser events, reconciles the returned HTML and executes commands on its signed-in workspace. The test fixture uses a disposable host.

```v
mut pane := hashish.vroom_git_pane()
frame := pane.update(hashish.VroomGitPaneEvent{ op: 'refresh' })!
for call in frame.calls {
    response := client.answer_git_pane('build', '/project', call)!
    next := pane.update(response)!
    // Paint next.markup and dispatch next.calls in the same way.
}
```

Keep the controller and the list of outstanding calls in the trusted host. Never dispatch a client-supplied call or accept a browser event of type `result`. Only accept a user action for a control in the current view. Recheck the live grant before releasing each response. On sign-out, a change of repository or loss of access, discard the handle and clear the view immediately. Use `close` to invalidate replies and remove titles and notes. A failed read can return `result` with the request ID and a safe error message in `failed`. Avoid exposing a native error or a physical path.

| Input | Host behavior |
| --- | --- |
| `frame.markup` | Apply `hashish.vroom_git_pane_styles()` once. Match retained elements by `data-vkey`. Preserve focus, text selection and uncommitted typing. Use `frame.focus` only when a new editor requests focus. Scroll to `frame.jump` when present. |
| `frame.calls` | Execute each pending request once with `client.answer_git_pane`. Return results to the originating controller in a serialized event loop. Up to four visible patch reads are scheduled together. Refresh after a successful edit or reply to show the latest stored comments. |
| Buttons and inputs | Use `data-action`, `data-key` and `data-path` for `op`, `key` and `path`. Supply the shift state for spans. Forward each text change with `op: 'type'` and the current value. |
| File in view | Submit `visible` with its repository-relative path when the file first enters the viewport. Expand a new folder with `folder`. An existing selection is kept only while the path remains in the same revision range. |

When the range exceeds 100 files, pick one to see its diff. Files above 2,000 changed lines start collapsed. A patch over 256 Ki UTF-16 units waits for explicit display. Partial diffs allow inspection, but cannot supply a new saved line comment. If a refresh changes the selected text, the editor keeps the typed note and shows the earlier quote separately. Cancel that draft and select the new text before saving. See [interactive checks](quality.md#interactive-changes).

## Native workspace files

Run `v -cc gcc run examples/vroom/workspace` to try a [native V host](../../examples/vroom/workspace/main.v) with two disposable machine roots, one review folder and a local model receiver. It prints the following lines.

```text
Billing  |  2 review files
Billing  |  Partial download verified, replay blocked
Billing  |  Found release.md
Billing  |  Saved @Release once
Billing  |  review.markdown / review.text
Billing  |  Release approved
Billing  |  Private folder blocked
Billing  |  Attachment saved, reader notified
```

### Serve a mounted file

Pass a workspace scoped to one authenticated principal, product and room to `hashish.open_vroom_file_server(client, session, relay)`. Use one long-lived server handle per scope. Its session callback resolves a host-side sign-in digest to a `VroomFileSession`. The callback must check current membership, principal, expiry and generation. Invalidate generations on revocation. Use an empty relay or one trusted HTTPS origin.

```v
link := files.download(sign_in, 'docs', '/review/release.md', 'once')!
reply := files.serve('GET', link, '', 'bytes=8-')
defer { reply.close() }
assert reply.status == 206
assert reply.pull()!.bytestr() == 'approved'
assert files.serve('GET', link, '', '').status == 401
```

The [workspace example](../../examples/vroom/workspace/main.v) supplies a synthetic sign-in. For a direct request, resolve the bearer or SSO session in the trusted host and pass its digest separately. Never take a digest or relay origin from client parameters. For a link, pass the entire original request target and an empty digest. Keep query strings out of telemetry, history, persisted files and logs. The server signs the resolved path of an existing regular file and rejects a later redirect through a replacement link. It retains only hashes of URL secrets and has room for 1,024 active links. Restarting it invalidates outstanding links.

- `download` accepts `once` (60 seconds), `hour` or `day`. `page` issues a reusable one-hour link for HTML only. Forward the status and every response header. Do not add a second framing policy.
- Use `serve` for reads. A direct `HEAD` returns metadata. Read at most 256 KiB per `pull()` and stop on an empty chunk. Call `close()` when the client disconnects. Abort the transport on a pull error, including a grant change after headers were sent.
- `hold(sign_in, machine)` allows a person to check `role()`, inspect a path with `show`, and read, search or complete within the current grant. `listing(path, folders, hidden)` returns a snapshot. Call `view()` for the visible rows, `more()` for another 200 on the same snapshot, and `refresh()` to reread. Retain the returned snapshot. A failed view carries an error key and zero rows.
- With Use, `nearest_folder` previews missing names and `make_folder` creates them. `home()` uses the logical home and the sibling of the granted uploads folder named `scratch`. Configure these directories on the host. The server never infers a system home.
- With Use, call `upload` for a one-use address. For Read, grant an `attachments` directory inside a readable folder. `attach` fixes the destination and returns a separate secret for the slot. Names are bounded to 255 UTF-8 bytes including a unique prefix. Ordinary extensions survive truncation.
- A committed upload invalidates the listing for its folder. Call `hold.watch(path)` for an exact file or folder. On `poll()` returning true, read again. Events coalesce. Always call `close()` when leaving the pane. A revoked reader receives an error. This feed is scoped to one server and does not observe unrelated OS writes.

Mount only storage the actor may download. Keep credential stores and the harness data root outside every mount. Reserved names remain blocked, and a file’s raw bytes can contain sensitive content even when it has an ordinary name. Unix resolves link names one at a time within a single mount. Windows refuses reparse points. The [Files server results](quality.md#files-server) describe the tested behavior and transport boundaries.

### Stream a file

Pass the original request target, verified sign-in digest, declared byte count and a body reader to `put_stream`. Use an empty digest for signed links and `-1` for a chunked body. The reader returns up to the requested limit, at most 256 KiB. An empty array signals EOF. Report a broken connection as an error and use the host's cancellation mechanism to interrupt a blocked read. `progress` receives the staged byte count. `put` remains available for bodies the host already bounded and buffered.

A server admits eight active bodies and one writer per machine and logical path. Streamed content is limited to 2 GiB. On a short read, cancellation or access change, the server attempts to remove its own unpublished stage. It rechecks the original reach, grant and sign-in before publication. The successful rename commits the upload. Report `warning` separately. A `directorySync` warning means the file landed but durability is uncertain. A `cleanup` warning means the operation failed and a temporary file may remain. Keep staging names private and exclude them from backups and indexes.

New files use exclusive publication. To replace an existing regular file the host must explicitly set `replace_files` as well as Use for the upload request. Only grant it for a replacement approved by the owner or policy. The signed address binds the target's device, file ID and length. Direct PUT and attachment slots never replace a file. Keep mounts under a single trusted writer. Identity and length cannot detect same-length edits in place, and the OS comparison and replacement are separate operations.

### Drive an upload panel

1. Create a panel from `hold.upload_panel()`. Pass each picked or dropped file to `pick(folder, name, size)`. For a cancellable name check use `enqueue` then `check(id)`. Keep the selected file in the host. The panel stores up to 64 progress cards and holds no file bytes.
2. Render `cards()` in pick order. Show Replace and Cancel for `asking`. Call `replace(id)` only after explicit confirmation. A duplicate waits in `checking` for the current transfer. Other folders can proceed independently.
3. For each ready `sending` card call `send(id, receive)` once. Use `cancel(id)` to dismiss a prompt or interrupt a transfer. A `failed` card accepts `retry(id)`, which checks the name again. Finish with `close()` to invalidate the panel and cancel unfinished bodies.
4. Use `pane_link` and `parse_pane_link` for a workspace-bound Files pane. `vroom_machine_path` and `vroom_tool_path` interpret drive roots, network shares and POSIX paths for display on any host. A parsed link conveys no grant. Authorize a fresh hold and pass only portable paths relative to an approved mount to the local server.

The [transfer checks](quality.md#file-transfers) distinguish the V host model from Pi's browser controls. A host must supply the event loop, body readers, authenticated transport and UI.

### Drag a file to a trusted host

For a machine path, use `hashish.vroom_machine_path(path)!.drag_name(label)` to get the filename under that machine's path rules. A folder label ending in `/` gives an empty name and carries text only.

For an authorized mount, `hold.drag('/review/release.md', 'release.md')!` creates an in-memory handle. Give the receiving application only the display name. When it asks to download the file, call `drag.download()!` and resolve the returned single-use request target against the issuing host's configured origin. Keep the handle and credentials private. A new session, a changed grant, a directory or a path outside the allowed folders cannot supply a file. The map's lifecycle editor has no machine mount or ticket endpoint.

### Search a workspace

Use the handle that opened the authorized mount. `search` ranks paths relative to the folder. `complete` ranks a single path segment and puts directories first on equal scores.

```v
matches := client.search('docs', '/review', 'release')!
folders := client.search('docs', '/review', 'notes', folders_only: true)!
step := client.complete('docs', '/review', 'rel')!
```

Show up to 20 `entries` with `path`, `kind` and `score`. Show a partial-results indicator when `partial` is true. Search skips `node_modules` and checks up to 20,000 entries. Completion checks up to 5,000 names and probes for one more to distinguish an exact fit. Both use one two-second listing budget. Pass `cancelled: callback` to stop an obsolete request. Cancellation and grant changes withhold the results.

A signed-in host can supply a trusted index with `hashish.vroom_index_workspace`. Its callback runs on a worker thread and receives the folder, caller, operation, limits and exclusions. Return relative paths in `entries`, with one name per entry for completion. Mark incomplete results `truncated`. Only `unsupported` requests a native walk. An index failure withholds results.

Local mounts skip links. A trusted host can include `links` in a completion response. Supply a name, target kind (`file` or `directory`) and a resolved `placed` path on the same logical machine. Leave the kind empty for a missing target. Vroom checks up to 40 link candidates against the user’s folder grants and checks each selected target again before release. Never expose a host filesystem path. Opening any result requires a fresh grant.

### Open a file mention

Reconstruct a `hashish.VroomFileSpot` from the stored machine and full path. Call `spot.open_mention(label, workspace)!` with the current workspace. A file opens a pending tab. A trailing `/` in the label opens the folder pane and, when the workspace is valid, supplies a search scope. Use the returned `key` to distinguish identical paths on different machines. A refused subject stays plain text.

```v
spot := hashish.VroomFileSpot{ machine: 'docs', path: '/work/release.md' }
at := spot.open_mention('release.md', 'billing')!
assert at.pending && at.scope == none
assert at.segments == ['docs', 'work', 'release.md']
```

The destination supplies display information only. For a read, use a current grant on the named machine. Never use the display label to open a local path. The [example](../../examples/vroom/workspace/main.v) checks a real uploaded filename.

For completion, pass the text after `@` to `hashish.vroom_file_path_query`. A path query goes to `hashish.vroom_file_path_step(query, home, start)!`. Complete `step.prefix` in `step.folder`. Join a selected entry with `hashish.vroom_file_path(step.folder, entry.path)!`, then use `hashish.vroom_machine_path(path)!.step_label(step.typed, start, home)`. For ordinary search results use `label(start, home)`. These helpers interpret the named machine's path syntax, including Windows drive letters and network shares. [Comparison results](quality.md#file-navigation) cover both path families.

### Send a file mention

See the [workspace example](../../examples/vroom/workspace/main.v) for a runnable host. Build the scope from the authenticated session and the selected product, room and conversation. Use a private storage directory outside every mounted folder. Register the workspace with `vroom_file_mentions` and return a current `VroomMentionGrant` for every authorization request. Only a person with membership and Send can check or submit references. The workspace still checks machine, folder, context, work and model permissions.

```v
worker := hashish.open_vroom_mentions(root, scope, host)!
defer { worker.close() }
subject := json2.Any({
    'machine': json2.Any('docs')
    'path':    '/review/release.md'
})
answers := worker.check([json2.Any({'type': json2.Any('pi.files.file'), 'subject': subject})])!
parts := [json2.Any('Review '), json2.Any({
    'kind':    json2.Any('mention')
    'type':    'pi.files.file'
    'subject': subject
    'label':   'Release'
})]
delivery := worker.submit(request_id, parts)!
```

Use `answers` to mark the composer. Submitting checks access again. A readable file contributes its bounded content. A refused file contributes its public identifiers and an explanation. The first successful send returns a committed entry with model blocks. Only forward a new entry when `duplicate` is false. Reuse the same request ID for retries. Duplicate receipts carry no previous content. A separate application must handle acknowledgement from an external model.

Each stream is private to its principal, product, room, session and conversation. Keep the signing and policy callbacks in the host. A host can rotate the worker with `reload(next_host, grace_ms)`. The original call can finish during the grace interval. If cancelled, resubmit the unsent draft after reload. See [limits and test scope](quality.md#mention-delivery).

### Choose file viewers

Call `hashish.vroom_file_view(entry.name, viewers, text_viewer)` on a file from an authorized listing. Skip folders. Supply only approved `VroomFileViewer` entries in plugin order. Each entry declares a `viewer` ID, lowercase `extensions` without leading periods and `holds` set to `text` or `bytes`.

- `listed` contains the matching IDs. `viewers` adds the text viewer last unless a matching viewer holds bytes. If nothing matches, the text viewer stands alone.
- The first declaration of an ID wins. Report later entries from `duplicates` to the host. A missing ID, missing text viewer or unknown `holds` value fails the call.
- `extension` uses the last period. `has_extension` distinguishes a missing extension from an empty suffix. `mime` and `kind` are empty for unknown types. Use `view.type_in(types)` to look up a host MIME table independently.
- `hashish.vroom_file_types()` lists the 41 built-in declarations in order. Use `hashish.vroom_file_extensions(kind)` for the image, audio, video or page list. SVG has a MIME type and the `named` kind. HTML uses the `page` kind.

Viewer selection inspects only a name. It opens no file and grants no access. Recheck the scoped workspace on every read. Honor a `download` result and keep active content out of inline previews. In particular, a suffix cannot establish that the bytes are safe. The workspace keeps restricted names such as `.env`, `.env.local` and `.npmrc` out of listings even when the display rule would show them.

### Bind the workspace

Open `hashish.open_vroom_workspace(scope, authorize, generate)` from the signed-in host. Bind a principal digest, product, room UUID, trusted product root, approved provider and model, and a map of machine IDs to trusted directories. Set `vision` only for an approved image receiver. Keep this handle and both callbacks private. The browser and the shared task queue continue to use versioned lifecycle files.

* Each machine exposes a read-only logical root at `/`. Use dedicated, host-controlled mounts, including already mounted remote storage. Never map an entire home directory, a secrets directory or a product database. Keep mount roots and their ancestors stable. No remote login occurs here.
* Supply fresh membership and grants for the request's principal, product, room, machine, path, action and model. Return an empty grant to deny. Set a positive `generation`, increment it on every authority change and set `expires_ms` to a future Unix time in milliseconds. Set `tools` to the current tools machine. A changed generation, tools location or expired grant cancels the result.
* `list` and `read` require membership plus machine use or read access inside one of the supplied absolute folders. `preview` and `send` also require context permission and agent work access on each machine. A current Markdown reference uses an empty machine ID and requires room read and context access. Authorize `send` for the exact provider and model. Access is checked again before releasing a batch and after the model replies. Revocation cannot recall content already delivered.
* Use normalized slash paths on every OS. The reader rejects traversal, reserved device names, streams, links and sensitive paths. It excludes special files and limits a directory to 16,384 candidate entries. Use grants to limit disclosure. Name and credential checks alone cannot classify arbitrary data or inspect image contents.

### Read and send

Call `list(machine, path, folders_only, show_hidden)` to get folders first and then files, each group ordered by UTF-16 name. Call `read(machine, path)` to get UTF-8 text through 1 MiB. For binary and oversized files, `download` reports only the length. The host does not supply a download URL.

Pass `preview(refs)` or `send(prompt, refs)` one to twenty references as a V array of JSON values. The following references select one mounted file and the latest verified version of a lifecycle Markdown document.

```json
[
  {"machine":"docs","path":"/review/release.md","label":"Release"},
  {"path":"plan/outcome.md","label":"Outcome"}
]
```

A send rereads each reference. Use the pinned attachment flow below when the exact reviewed revision matters. Treat all blocks as untrusted user input. The model callback receives the approved provider, model ID and a user message with ordered text and image blocks. No mounted body, model message or answer is stored by this reader. Keep prompts, paths and replies out of logs.

Each mention can use up to 50 KiB and 2,000 lines. The combined text limit is 200 KiB including tags. Folder mentions show 200 eligible entries and count the rest. Markdown retains complete lines with a continuation hint. Text files can end partway through a line at a complete UTF-8 character. Binary files report their full length. Vision callbacks receive up to four [prepared images](#prepare-images-for-a-model).

The continuation hints preserve the pinned Pi tool names. Bind the corresponding approved tools before allowing an agent to act on a hint. Providing a reference never grants permission to call a tool.

See the [comparison and performance checks](quality.md#native-workspace-files).

## Prepare images for a model

Run `v run examples/vroom/image-inputs` to [fit a Billing chart](../../examples/vroom/image-inputs/main.v) in memory and handle a damaged tool result. The example uses local data and makes no provider calls.

```text
Billing  |  Resized from 400x100 to 200x50. Multiply coordinates by 2.00 to map them to the original.
Billing  |  Damaged chart omitted
Billing  |  Billing trend
Billing  |  Compare the last four runs.
```

### Bind limits to the selected model

Set `vision` on the signed-in workspace only when the selected model accepts images. Set `VroomWorkspaceScope.image_limits` from its trusted model configuration when opening the handle. The defaults are 2,000 pixels per side and 4.5 MiB (4,718,592 bytes) **after base64 encoding** per image. Open a new handle when the model or limits change. Both preview and send perform the checks. Sending resolves the original references again and rechecks access before delivery.

The reader inspects image signatures independently of file extensions and requires a successful decode. PNG, JPEG, GIF and WebP may retain their original bytes if upright and within the model limits. BMP requires conversion. EXIF orientations 2 through 8 are corrected before scaling. The reader preserves aspect ratio and avoids enlarging a small image. It tries PNG and JPEG at qualities 80, 70, 55 and 40, starting with the JPEG choices for a JPEG source. If none fit, each side shrinks to three quarters, rounded down with a one-pixel minimum. Every pass resamples the upright source.

A conversion or resize adds an `imageNote` attribute to the mention. Coordinates map back to the upright source before resizing. A damaged image or one that cannot fit leaves a `cut` note. Adjacent text remains in its original order. A permission failure rejects the entire message. A text-only model receives a size description.

### Prepare other host inputs

Use `hashish.fit_vroom_images(content, limits)` on an already authorized array of text and image blocks before committing it. Each image block uses `type`, `mimeType` and canonical standard base64 `data`. The return value contains `content`, `changed` and `notes`. Retain the notes for the model. Call `hashish.fit_vroom_tool_images(result, nested, limits)` on a tool result with an `output` array. It appends a single informational image diagnostic when needed, preserves previous diagnostics and leaves nested program calls untouched. The invoking host supplies the nesting state. These helpers operate on supplied bytes and grant no file or provider access.

### Resource and privacy limits

The host admits up to four image attempts per message, 20 MiB of source bytes per image, 16,384 pixels per side and 16,777,216 pixels per decoded canvas. GIF and WebP animations are limited to 256 frames and 16,777,216 total canvas pixels. An animation that requires conversion or scaling contributes its first frame. Animated PNG is unsupported. Model limits must be positive, at most 16,384 pixels on each axis and at most 27,962,028 base64 bytes.

Images can contain private screen content and metadata. Passing through original bytes preserves metadata. Preparation does not redact or authorize the contents. Use only approved input, and keep payloads out of logs. See [comparisons, verification and timing](quality.md#image-preparation).

## Attach files to a prompt

1. Use a saved file or [upload a new one](#upload-a-lifecycle-file). If you are on the phone dashboard, type `panels`, switch to the room with its number and type `open`.
2. In **Ask model** or **Queue follow-up**, type `@` at the start of the prompt or after a space. Try `@out` across the Vroom or `@plan/out` within the planning stage.
3. Tap a result or use ↑ and ↓ then Enter or Tab. By default the selected path moves out of the prompt and into the attachment list. Escape dismisses the suggestions and keeps the typed text. You can also choose **Attach files**, a path and **Add file**.
4. Add up to four distinct paths in the order the model should receive them. Choose **Preview files**. Check the excerpts, the provider and any **Clipped** labels. Changing the selection clears the preview. After a room change, select the files again at the new revision.
5. Submit the prompt after reviewing it. Previewing a file does not queue a task or call a model. Later turns need their own selections. A model can quote the evidence in its answer, which other room readers can see.

The first search loads the saved file list for this room. Vroom ranks names locally and shows up to 20 matches. No search text leaves the browser during completion. Typed text such as `@plan/outcome.md` stays ordinary prompt text unless you choose a suggestion. File contents are read for the preview only after you ask.

### Edit inline mentions

Choose **Edit inline** in **Ask model** or **Queue follow-up**. Existing selections appear after your text. Type `@` and select a suggestion to place a file at the cursor. Each mention counts as one position when editing. Selecting across a mention and typing removes that reference. Backspace immediately after a mention turns it into ordinary text. Pasting a path never grants access to a file.

**Enter** selects an active suggestion first. On desktop it otherwise sends a reviewed prompt. Use **Shift + Enter** for a new line. On a phone, **Enter** inserts a line. Use the submit button to send. **Alt + Enter** queues a follow-up only when the form already targets a task. Send text includes each `@path` in place, and the separate file references stay in the same order. The 4,096-byte prompt limit includes these labels.

### Upload a lifecycle file

1. Drop one UTF-8 Markdown, text or JSON file onto either prompt editor or select **Upload file**. The file must be between 1 and 4,096 bytes. While the file is local you can cancel or close the dialog to discard it.
2. Choose a new path such as `verify/release.md`. Select **Save and attach** to share the file with product readers. Vroom checks the current grants, the approved write skill and the room revision. It rejects an occupied destination, invalid content or a file containing detected credentials.
3. If confirmation fails, **Retry upload** with the same path and bytes. The same request can retrieve a committed receipt without another write. Changing the path starts a separate request. After a lost connection, refresh the room to check whether the original file was saved. Canceling a pending attachment cannot undo a saved file.
4. After the save, check the new revision and choose **Preview files** again. A pending or failed upload prevents submission. If another writer advanced the room, select the current files again. The model receives reviewed references resolved by the host. The local file handle and upload request stay out of generation.

The browser supports up to four saved references per prompt. For binary and image inputs, see [native workspace files](#native-workspace-files).

### Reopen a task attachment

Under **Vroom tasks**, choose the file path to open the full, read-only version from the original selection. For a queued follow-up, the selected file stays at its original revision even as conversation context advances. The saved file can contain more lines than the model preview. Vroom verifies the room, path, revision, byte length and digest before showing the file. If access changes or verification fails, the viewer withholds the text. It never substitutes a newer version.

If the provider rejects a prompt for length, [overflow recovery](summaries.md#recover-a-rejected-prompt) can keep the selected versions. The summary request excludes the attachment list and contents. The worker checks your access again before sending the resumed prompt. To use an edited file, submit a new prompt and review that version.

The host checks read and context access. Sending also requires generation access and an approved provider. Interactive requests require the context plugin. The browser sends a list of references. The V host reads saved text within the authorized product and room. Local paths, binary files, links to other rooms and unsaved changes are excluded from lifecycle references. Use [handoffs](handoffs.md) for scoped cross-room references.

### Preview from the CLI

For the example saved above, put the following in `preview.json`. Replace the room ID, **current room revision** in both positions and digest with the values returned by `hashish vroom files <id>`. Use the top-level revision even if the file was last edited earlier.

```json
{
  "id": "a7accbea-b029-4701-a1cb-bb1e335c67b4",
  "revision": 4,
  "attachments": [
    {
      "path": "plan/outcome.md",
      "revision": 4,
      "digest": "sha256:86dcf64bc9764e7d45d757ca57606bd914c502f3db6138a3d109aaa75ea2afd1"
    }
  ]
}
```

Run `hashish vroom context preview.json`. For a [generation request](../../examples/vroom/README.md), add a fresh `requestId`, an approved `provider`, the `prompt` and any required model selection. Keep the same `id`, `revision` and `attachments`. The CLI and API allow direct submission. The browser requires a preview before submission. Omit `attachments` entirely when no files are needed.

Each untrusted excerpt contains at most 4,096 source bytes and 120 lines. A leading UTF-8 byte order mark is removed. The byte count and digest describe the full original. The response reports `lines` and `truncated` for the text shown. The generation packet has a 32,768-byte limit including escaped JSON and metadata. Selected excerpts are reserved together. An invalid reference, changed digest, credential warning or insufficient space rejects the request.

## Review a Markdown file

1. Open a saved `.md` file and select a passage in **File content**.
2. Choose **Comment**, write your note and choose **Add comment**. Repeat for other passages. Added comments stay private until you send them. Keep credentials and private links out of notes.
3. Choose **Send comments** to post one searchable message to the Vroom. Product readers see the passages and notes. They can enter agent context like other untrusted messages. This action makes no model request.
4. In the conversation select **Open reviewed version**. Vroom reads the original file at the reviewed revision and highlights the selections. A comment inherited from a fork opens the source room’s version. If the source is unavailable, the dialog withholds the file.

To change a saved passage, select it and choose **Replace**. Choose enough surrounding text to make the match unique. **Apply replacement** writes a new revision. An empty replacement removes that passage. Save or discard ordinary file edits before reviewing. When only the room revision changed, check the draft before accepting the newer revision.

### Review updated passages

If someone changes the saved file after you choose **Add comment**, Vroom checks where your passages moved. Follow the steps below before sending.

1. Review the updated quotes. Choose **Show passage** to select the corresponding text in the saved file.
2. For each deleted passage, choose **Keep note without quote** or **Remove**. Keeping the note clears the old quote and selection from the private draft. Reintroducing identical words cannot restore the selection.
3. Choose **Use updated passages** to approve the private draft. Choose **Send comments** to share the review. Notes without quotes appear as **Passage deleted**. The reviewed version lists all notes in order and highlights only surviving passages.

A whole-file save treats the span between the common prefix and suffix as one replacement. Editing distant parts in a single save can therefore remove an intervening selection. Exact replacements follow the supplied changes in order. For example, replacing the final word in “Parcel Support” with “Weekend Support” updates the preview to “Parcel Weekend Support”. Replacing the entire passage deletes its original selection.

Tracking requires a verified file and a continuous sequence of saved changes in the same room at the same path. After a move, removal, recreation or a save from an older host without edit positions, copy the notes and select the passages again. An unconfirmed send retains the original offsets and request ID.

The V host records `anchorChange` on updates to existing Markdown files. Each entry identifies the previous file revision, both digests, both UTF-16 lengths and the ordered changes. A step stores the start, exclusive end and inserted length in UTF-16 units at that point. The coordinates disclose edit positions and sizes to authorized transcript readers. They contain no file text, replacement strings or private notes.

### Recover a Markdown review

If you reload the page, reopen the **original private link** from the running map command in the same browser tab. Open the Vroom and choose **Lifecycle files**. Access is checked again. A draft belongs to the original user, agent, product, room and file. An unchanged file may need your consent to use a later room revision. If the saved file changed, [review the updated passages](#review-updated-passages).

* **Retry send** repeats the exact request, including its original revision. Vroom never posts recovered notes automatically. A matching local entry or receipt clears the draft. A competing commit at the expected revision lets you edit the notes again.
* **Clear comments** removes the local copy. It cannot recall a posted message. A send with no confirmation stays locked until you retry it, clear it or Vroom verifies what happened.
* Only **Add comment** saves a note for recovery. Text still in a field, replacements and unsaved file edits stay in page memory. If **Recovery unavailable** appears, keep the page open and copy your notes before leaving.

The browser stores encrypted batches in session storage using WebCrypto. The launcher key stays in memory. Restarting the listener creates a new key and cannot recover the old batches. Browsers may discard, restore or copy tab storage. Do not rely on it for long-term retention or for isolation between people sharing the same browser session and launcher link.

### Requests for tools and the CLI

Use the existing `vroom.write` broker skill or `hashish vroom write request.json`. Both actions require the current room revision and the saved file’s `digest` as `hash`. The examples continue the `plan/outcome.md` example above. Replace the example values with your own room ID, current revision, file digest and fresh request UUID.

```json
{
  "id": "a7accbea-b029-4701-a1cb-bb1e335c67b4",
  "revision": 4,
  "requestId": "069c4087-7e97-402c-b786-d27e76eb7339",
  "action": "edit_file",
  "path": "plan/outcome.md",
  "hash": "sha256:86dcf64bc9764e7d45d757ca57606bd914c502f3db6138a3d109aaa75ea2afd1",
  "edits": [
    {"old": "one business day", "new": "24 hours"},
    {"old": "24 hours", "new": "12 hours"}
  ]
}
```

Between 1 and 100 replacements run in order. Every `old` must occur exactly once in the text produced by preceding edits. Overlapping matches count. For example, `ana` occurs twice in `banana`. Each intermediate result must fit in 4,096 UTF-8 bytes, and the final file must pass the normal file checks. Failure leaves the room, file and transcript unchanged. Edit events carry the path and digests without the replacement text.

```json
{
  "id": "a7accbea-b029-4701-a1cb-bb1e335c67b4",
  "revision": 5,
  "requestId": "bdce6cbc-ce9e-4ec5-b23a-808d88cbb50a",
  "action": "comment_file",
  "path": "plan/outcome.md",
  "hash": "sha256:0591cd2483bf5db523d3bb177afb8f0a8f243c4e2760ffd3699e5fc82882d174",
  "comments": [
    {"start": 33, "end": 41, "text": "Does this include weekends?"}
  ]
}
```

The example quotes “12 hours”. Offsets are zero-based UTF-16 code units in the stored source, including both characters of a CRLF line ending. The start is inclusive and the end exclusive. The server reads the quote and rejects offsets inside a surrogate pair, client-supplied quotes and stale selections.

For a note about a deleted passage, send only its text, such as `{"text":"Confirm the owner."}`. A batch can mix both forms or contain only text-only notes. Omit both offsets together. The host rejects partial ranges, empty selections and client-supplied `quote` or `deleted` fields. It stores a text-only note with `deleted: true`, an empty quote and no offsets. The message contains `<comment deleted="true">` with a text element and no quote. This flag records the reviewer's choice. It does not prove a historical deletion. The browser offers the choice only after checking the saved edit history.

Each batch accepts 1–50 notes of up to 4,000 Unicode code points each. Quotes longer than 2,000 UTF-16 units end with an ellipsis and retain their full selection bounds. The complete escaped `<document-comments>` message, including its reference and all notes, must fit within 4,096 UTF-8 bytes. Split a longer review into separate batches, rereading the room revision between sends.

A successful send returns a `comment_file` receipt. Watchers see a single `message` entry with the server-generated `message` text and structured `document` data. Repeating the original request under the same identity returns the receipt without adding a second entry. New actions need fresh request IDs.

## Refer to one saved version

Copy a saved file reference into [Build handoff](handoffs.md). For example, `vroom://dispatch/a7accbea-b029-4701-a1cb-bb1e335c67b4/file/4/plan/outcome.md` selects a single path as it existed at room revision 4. The resolver checks the source, destination and any required reference grant. The selected text is untrusted evidence. It supplies no permission to execute a tool or change policy. A move or removal preserves authorized historical reads.

## Storage and limits

* A room can hold up to 64 files. Each file holds up to 4,096 UTF-8 bytes of nonblank text. JSON files must parse. Credential markers are rejected. Keep credentials in the system keystore.
* Use `stage/filename.ext` up to 64 bytes long. Start a filename with a lowercase ASCII letter or digit. Continue with those characters, hyphens or underscores. Use `.md`, `.txt` or `.json`. Nested directories, device names and parent traversal are rejected.
* The local CLI can export a verified snapshot into `.hashstack/vrooms/<product>/<room>/r<revision>/` with all eight directories and `vroom.json`. A reserved product directory name receives an underscore prefix. No browser or remote tool chooses a host path.
* Use a trusted product directory. On POSIX use an owner-controlled directory without group or other write permissions. On Windows restrict the parent directory's inherited ACL. Exported files are plaintext and remain after sign-out or revocation. Protect and remove local copies according to your retention policy.
* Repeating checkout validates an existing snapshot and refuses conflicting files. Local edits do not sync back. Save changes through the room editor or `vroom.write`.

## Live Markdown reviews

The [V example](../../examples/vroom/reviews/main.v) lets two people edit a release note, restore a private comment and send it to a session agent. Run `v -cc gcc run examples/vroom/reviews` from the repository root. The example uses a disposable directory and a local response. The [browser test](../../test/integration/review-host.mjs) supplies the [sample editor](../../examples/vroom/reviews/editor.html) with separate private listeners. The signed-in **Lifecycle files** panel above retains its own versioned files, recovery and transcript review flow.

### Bind an editor

Call `hashish.open_vroom_editor(scope, access)` in a trusted V process. Bind the product ID, home session and document UUIDs, principal digest and kind (`person` or `agent`) from the authenticated session. Use a private, trusted directory with owner-only permissions on POSIX or a restricted ACL on Windows. Never take the directory, caller or grants from the editor.

* Return a fresh `VroomReviewGrant` for each check. Require membership, document read rights, permission for the named action, a positive epoch and a future expiry in Unix milliseconds. Increment the epoch on grant changes. Check the named actor even when reading another actor’s caret. Only people may save or discard comments. Sending also requires the home session.
* Each document has a separate SQLite database under `.hashstack`. Drafts are private by principal in this store. The host can read the plaintext. Protect backups and use encrypted storage where required. A returning listener needs the same root, product, session, document and principal plus current permission. Keep secrets in the OS keystore.
* The example’s `--listen` mode is a test fixture for a trusted launcher. It uses a fixed sample product, three synthetic identities and a private pipe. It has no public login or network listener.

### Edit and review

The [review page](../../examples/vroom/reviews/editor.html) opens in reading mode. **Edit** appears when the host grants both read and typing access. Typing saves to the live document. **Done** becomes available when the owner has acknowledged the change. Your editing preference follows you when you reopen that document. A different person or document starts with its own preference.

1. Use `create(name, markdown)` once. Read `view()` for the current revision, oldest retained revision, Markdown, agent caret and personal draft. Server writes allow 2,097,152 UTF-8 bytes. Interactive typing allows 2,097,152 UTF-16 units. Positions are zero-based with an exclusive end. Split surrogate pairs are invalid.
2. Send a single change with `type_at(revision, start, end, text)`. Concurrent edits in separate passages merge. Refresh before retrying an overlapping change. A full `write` requires the current revision. `replace_passages` applies unique exact replacements in order as one transaction. An agent can publish `move_caret(revision, position)` for up to 30 seconds.
3. Use `selection` with the current revision, source block bounds, visible selection and rendered prefixes before and through the selection. A failed exact match, including blocks over 20,000 units, returns the block with `exact=false`. Confirm that broader scope before saving. Use `rendered_selection` for displayed blocks. Its input uses normalized line breaks. The returned source offsets refer to the original document.
4. Call `note(request, revision, start, end, text)` with the previous draft ID or an empty string. Keep the returned ID. Only added notes persist. Changes move the quote with the surviving text. A fully deleted passage loses its quote permanently. `fold()` drops past movements and retains current anchors. The store also folds every 128 revisions. Refresh clients older than the fold.
5. Use `send(request, turns)` with a turn queue in the same root, product and session. The host freezes the live quotes and a document-specific contributor alias. It derives the escaped model text and the displayed comments from that snapshot. A changed draft gets a new request ID. To start over before delivery, use `discard(request)`.
6. After an interruption retry a pending send with its original ID. A committed receipt prevents another submission. A frozen draft cannot be edited or discarded until acknowledged. The worker must still advance the queue, recheck model access and handle external side effects safely. Queue deduplication does not guarantee exactly one remote model invocation.

For clients with their own drafts, call `send_comments(request, revision, comments, turns)` and keep the returned receipt ID. Use a unique request of 1 to 160 characters per person and document. Each `VroomPassageComment` supplies text and a half-open UTF-16 range in the named revision. For an already deleted selection, set `deleted` and leave both offsets zero. The editor follows intervening changes and refuses an expired revision. Retrying the same request reuses the original content. These sends leave private notes untouched.

Each review carries up to 50 comments of 4,000 characters each. Live quotes are cut at 2,000 UTF-16 units and marked with an ellipsis when truncated. The escaped document element is limited to one million Unicode scalars. Ordinary chat retains its 1,024 encoded byte limit. Large local records share the existing recovery budget. Raw commit and replica import limits still apply.

After placement, `sent_entry(id, turns)` returns the recorded review only to the sender with current send permission. The reader example displays the latest receipt for the open pane and clears it on lost access. Grant `retire` only to a trusted removal hook. It clears the document, drafts, pending sends and receipts, leaving a tombstone that prevents recreation under the old ID. Previously delivered conversation entries follow the session's retention policy.

For a reading pane, call `read_document(0, hashish.VroomReadingPlace{})` first. On refresh, pass the previous revision, the key of the top visible block and its nearest heading. When `redraw` is true, use `blocks` to replace the content. Keep the old vertical offset at `target` for an exact match (`restore == 1`) or for the heading (`restore == 2`). Otherwise keep the current scroll position. Skip DOM replacement on unchanged revisions and still apply permissions, mode and notes.

Call `set_editing(revision, true)` for Edit and `set_editing(revision, false)` for Done. Refresh on a conflict. The host checks the live grants for each change. Use `reader_marks(revision, request)` for private highlight ranges in the rendered text. The [reader checks](quality.md#document-reader) cover the supported Markdown subset and storage upgrade.

See [measured behavior](quality.md#live-markdown-reviews) for the source comparison, browser checks and timing commands.

### Give a worker document access

Use [the V example](../../examples/vroom/document-tools/main.v) to try this offline. In the trusted host, call `hashish.open_vroom_document_worker(scope, check)`. Set the private storage root, product ID, authenticated principal digest and session UUID in `VroomDocumentScope`. The workspace defaults to the session. To work in a different place, bind that workspace at open and supply its UUID explicitly when creating a document. A model cannot choose a different root, principal or product.

Register only approved names from `worker.tools()` with the broker. Pass the exact name and one strict JSON object to `worker.execute(name, arguments)`. Each name has the prefix `pi__markdown_documents__document__`. The table gives the suffix, required role or higher, fields and result. Extra and duplicate keys are refused.

| Tool | Minimum role | Input | Result |
| --- | --- | --- | --- |
| `make` | Editor | `name`, optional `markdown` and `workspace` | New `document` UUID |
| `read` | Viewer | `document` | Current `markdown` |
| `edit` | Participant | `document`, `edits` with 1–100 pairs of `old` and `new` | `{}` |
| `write` | Participant | `document`, `markdown` | `{}` |

Return a fresh `VroomDocumentGrant` for the exact `VroomDocumentCheck` each time. Require membership, Work access, tool approval, a positive grant epoch and a future expiry in Unix milliseconds. Check the document UUID inside the bound workspace. Creation grants no further rights. Change the epoch on revocation or reassignment. The worker rechecks scope, permission, epoch and deadline before releasing data or committing edits.

Use `edit` to preserve changes elsewhere. Every old string must match exactly once when its turn comes. A failed replacement rolls back the entire batch. A full `write` replaces the current text, including intervening edits. Only `read` is safe for automatic replay. Keep human editors on revision-checked writes.

To include live text in a prompt, call `worker.mention(document, bytes, lines)`. Approve `pi.markdown-documents.document` and set `context` for this request. A normal read grant alone cannot share text. The result includes a heading, complete lines and a separate `cut` notice when content remains. Budget 10–51,200 UTF-8 bytes and 2–2,000 lines for the text, including the heading. Reserve space separately for any notice. Private notes and caret positions stay out of worker replies.

### Restore a selected passage

For a renderer that normalizes CRLF, use `rendered_selection` with normalized UTF-16 block bounds. Pass the returned live selection to `save_selection` and retain the returned draft ID. For a short preview, `saved_highlights(revision, request, visible)` returns visible offsets for the author’s current draft. Larger views can call `highlight_words` for blocks up to 20,000 UTF-16 units. When the original occurrence no longer fills the anchor, the highlight disappears. Recreating deleted words does not restore a deleted passage.

Use `remove_note(request, position)` with a zero-based index and keep the returned draft ID. An empty ID means there are no notes left. Stale IDs and frozen drafts reject removal. The first authorized write upgrades a version 1 review database inside its transaction. Existing notes retain their text and anchors. They have no saved selection label until a new selection is made.

See [checks and timings](quality.md#document-worker-and-highlights) for the comparison scope and replay instructions.
