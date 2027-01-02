# Vroom plugin settings

See [Plugin registries](plugin-registries.md) to publish a native command, inspect its owner and withdraw it on reload. Use [Testing plugins](plugin-testing.md) to exercise compiled callbacks in a disposable Vroom.

## Render a reviewed prompt

A V host can turn an approved Markdown template into the next message in a Vroom. With the body `Review $2 for $1` and arguments `Billing "weekend dispatch"`, the result is `Review weekend dispatch for Billing`. The [runnable test](../../hashish/prompt_files_test.v) follows a reference through the render, commits the text to Durable and finishes the turn after reopening the room.

1. Pass only authorized entries to `vroom_prompt_list`, with project entries first when they take priority. The first enabled entry with a given name wins. The result lists both offered and shadowed paths. Check command names with `vroom_prompt_conflict`. Whitespace and empty names are invalid, and `compact` is reserved.
2. Read the restricted front matter with `vroom_prompt_document`. The fallback summary uses the first nonempty line and up to 60 UTF-16 code units, preserving whole characters.
3. Call `render_vroom_prompt(markdown, args, chips, agent)`. Set `agent` from the authenticated caller. A template marked `disable-model-invocation: true` rejects agent rendering. Argument substitutions run once. Unused arguments follow the body.
4. Recheck access before dispatch. Rendering grants no permission to read files, follow references, invoke tools or contact a model.

A host supplies the content. These APIs do not open paths or add a browser picker. The renderer accepts up to 65,536 UTF-8 bytes each for the document and argument string, 1,024 arguments and 256 reference ranges. Supply sorted, nonoverlapping half-open UTF-16 ranges on character boundaries. Returned offsets identify each reference’s first position in the output. Expansion stops with an error above 262,144 UTF-16 units.

## Read product guides, patches and nonsecret settings

Use [the V host example](../../hashish/source_views_test.v) with content the caller may already read.

- For a guide, obtain top-level headings from the same Markdown parser as the page. Pass the original UTF-16 line offsets, sequential keys, title and level to `vroom_guide_index`. The outline retains both each heading's own length and its section length. Select by key or unique title. In section-only mode a document-wide first heading returns its introduction. `vroom_guide_parts` splits at line breaks within 30,000 UTF-16 units or at a character boundary on long lines. This API leaves Markdown tokenization, search, page sizing and access control to the host. See the [reader tests](../../hashish/internal/roomplugins/doc_reader_test.v).
- For an authorized one-file Git patch, use `patch.review()!` and `vroom_review_threads`. Pass comments for the selected file only, oldest first. A thread follows its side's final line or matching quote. A row of `-1` means outdated. Patches marked cut are rejected. The parser does not persist or publish comments. See the [moved-line tests](../../hashish/internal/roomgit/patch_review_test.v).
- For a POSIX startup plan, pass reviewed inputs to `vroom_shell_plan`. Treat the paths from this function and `vroom_shell_sources` as candidates. Revalidate root access, symlinks and file types before watching anything. For Windows, use `vroom_shell_values` with synthetic or approved nonsecret registry output, an explicit name allowlist and only approved fallback values. Mark a source known only on success or confirmed absence. Failed reads reject the projection. Registry expansion is one level and only uses allowed names. Credentials stay in the system keystore. These functions never launch a shell, run a startup file, read the registry or watch paths. See the [settings tests](../../hashish/internal/roomenv/shell_settings_test.v).

### Give an agent access to product documentation

A V host can expose the documentation already approved for a product and room. Start with the [worker test](../../hashish/docs_tools_test.v) and the [comparison results](quality.md#documentation-tools-and-worker-recovery).

1. Bind `vroom_tool_family` with kind `vroom_docs_tools` and the signed-in user. An editor can seed the thing with `make([], VroomToolChange{})`. The host selects the nearest visible thing on each check and supplies the role, approval and loading state. The catalog key includes product, room, kind and thing.
2. Use `vroom_docs_settings` for existing switches and `vroom_docs_form` for an override. List, Read and Manage are independent. A pending switch keeps its saved value while another can finish. A form copies the inherited choices and writes them together on submission.
3. Bind the worker's own family. Call `offer()!` and supply a `VroomGuideSource` with the authorized registry, metadata lookup and content reader. The source must match the scope, restrict IDs to approved rows and advance its revision when access, content or visibility changes. Return top-level Markdown headings with their UTF-16 offsets. For a read, the worker resolves only the requested ID. File paths and the code root require Work on this device. List metadata and summaries must be safe to show without Work.
4. Pass `bind_vroom_docs_tools(offer, source, active)!` into `open_vroom_code`. The activity callback returns false on cancellation. Rebind after a permission or content change. Durable code sessions check the offer, worker identity, product, room, source revision and Work grant before reusing results. The separate `docs_config`, `docs_override` and `docs_switch` calls retain the management checks. Agent writes require Admin.
5. Use `vroom_docs_search` to search just these live documentation tools and `vroom_docs_identity` for the English identity section. A cold worker can keep a previous section within the same grant and revision. A missing Work grant removes the source location. Drop the section when the plugin is disabled.

| Script tool | Accepted arguments |
| --- | --- |
| `pi__docs__tools__list` | Optional plugin name prefix. Product guides remain in their original order. Plugin names and topics are sorted, with the README first. |
| `pi__docs__tools__read` | A document ID and optional heading key or exact title, plus an optional one-based part. For headings set `outline` to true and optionally supply the one-based page. A section-only guide refuses a whole read. |

An outline never returns a path. Parts preserve line endings and Unicode characters. For a large result, request one page or part at a time. The source adapter owns file access and path validation. No caller-provided path is opened by the worker.

### Combine tool settings for a signed-in person

Bind one to eight existing families with `vroom_tool_settings_page(families, read_only, current)!`. The host can select Docs, Models, Subagents, Places and Things, Review, Plugin Controls, Terminals and Agent to Agent. For localized switch groups use `reader.tool_settings(families, read_only, current)!` on a Vroom plugin reader. Models and Subagents retain their own panels. Pass each kind once, in display order. Every family must belong to the same person, product, room and storage root. The callback returns a positive session generation. Never reuse it after sign-out or an account change.

1. Keep the page on the server for one visit. Render `page.html()!` inside the host's authenticated POST form with CSRF protection. Each fieldset has a name. Repeated labels such as “Agents pick their own tools” submit a distinct value in each group.
2. Require exactly one `setting` field. Pass that value to `page.start(value)!`. A button requests an explicit state. A repeated request for the current state fails. Only the host selects a page or resolves the current role.
3. Call `edit.apply()!` once or cancel the edit. Render the current view after success or refusal. Close the visit with `page.close()` when the person leaves. Reopen on a new generation.

The [V tests](../../hashish/internal/roomplugins/tool_page_test.v) exercise the host. The [browser test](../../test/integration/tool-page.mjs) submits real forms to a private V test process. See [results and limits](quality.md#combined-tool-settings).

### Create a tool override

Use `vroom_tool_family` to bind each end of an override. The six grouped kinds are `vroom_places_tools`, `vroom_review_tools`, `vroom_plugin_tools`, `vroom_terminal_tool_family`, `vroom_docs_tools` and `vroom_mail_tools`.

1. Resolve the nearest parent and the empty destination from trusted host state. Call `reader.tool_override(target, parent, prefill, current)!` once per visit. Both ends use the same person, root, product, room and kind. A prefill lists disabled keys. Pass `none` to inherit.
2. A draft keeps the first readable choices. An absent or unreadable parent starts at the kind's defaults. For a loading parent, the host can supply a wait callback. If reading still fails, retry opening the form after the parent becomes available. A cancelled visit cannot authorize a write.
3. Render `panel.html()!` inside a separate CSRF-protected POST form. Require one `action=make` and pass every repeated `enabled` value to `panel.submit_checked(checked)!`. An empty list turns everything off. Unknown and duplicate values fail. Keep the values in order until validation. Call `edit.apply()!` once on the returned edit. Re-render on refusal, then close the panel on success or cancellation. Only the host chooses the destination.
4. For agent operations, check the offer at invocation and release. Use `group_config`, `group_switch` and `group_override` on the four new groups or Docs. Agent writes require Admin and an enabled management switch. Plugin operations require a separate live Work grant. Mail uses its own main-conversation checks. Supply the operation through a trusted handler.

See the [V host](../../hashish/agent_tool_pages_test.v) and [results](quality.md#tool-settings-and-overrides).

### Recover a settings read

Use `vroom_login_read` only in an authorized host. Pass an explicit list of permitted nonsecret settings and up to two `VroomLoginAttempt` observations. Each observation has a process completion flag, a separate completion marker, candidate zsh file paths in the source trace and the approved records. Supply the interactive attempt first. A complete first attempt wins. When it fails, a complete login retry can replace it. The reader discards the partial values and paths, strips one record terminator and keeps embedded newlines. Nushell returns a skipped result. Revalidate the resulting paths before use.

For Windows, pass separate user and system `VroomRegistryRead` observations to `vroom_registry_read`. Set `missing` only after confirming that the key is absent. An incomplete read or an unrecognized failure from either source rejects the whole result. The existing allowlist applies to requested names and expansions. Keep all values and traces out of logs, page data and durable events. Credentials belong in the system keystore. See [startup recovery checks](quality.md#startup-recovery).

### Follow live settings

Use `machine.watch_settings(reader)` for an approved source on the selected machine. [Dispatch](../../examples/vroom/settings/main.v) follows a synthetic display preference and demonstrates revocation. The monitor has a single owner. Serialize its calls and close it when leaving the room.

1. Supply a trusted `fn ([]string) !VroomLoginRead` that checks its own read permissions and returns a complete snapshot for exactly the requested names. Keep credentials in the system keystore. Use `kind: 'shell'` for file observations. Return slash-separated relative paths below the selected root. Map authorized profile paths to that root explicitly. The monitor never launches a shell.
2. Call `register(id, names)` and keep the serial for `follow` or `remove`. Grant `settings` for each plugin and name. Allow `watch` for each selected file, parent and folder, including `.` for the root where needed. Approve `read` for file contents and `list` for folder entries. A final file link needs `resolve` and separate approval for its in-root target. Intermediate links are rejected.
3. Drive `wait(ms)` from the host loop. Each call makes at most one read. Use zero for a nonblocking event check or up to 1,000 ms for the native wait. Callback time is outside that limit. A new file prompts a verification read on the next call. A burst of file changes settles after 500 ms of quiet. The monitor accepts up to 256 requested names, 256 files, 256 folders and 64 simultaneous notifications. macOS uses a notification per regular file as well as per folder.
4. Send each notice only to its named follower. Check `status_current` for a status notice and call `resolve` immediately before using a changed value. Discard rejected or stale notices. Removing the last subscriber for a name releases the old sources and rebuilds the smaller watch. After two setup failures, restore access and call `reload`. Register revoked subscribers again.

Use `machine.watch_fish_settings(reader)` for Fish. Return the selected `conf.d` directories in `folders`. Each immediate approved `.fish` file is tracked individually, including edits that keep the same filename. Nested files and other extensions are ignored.

On Windows, `machine.watch_registry_settings(reader)` requires independent `watch_registry` grants for paths `user` and `system` before either notification opens. The reader supplies `kind: 'registry'` and approved values with no file paths. The native adapter receives signals only. Its two environment keys are fixed. See [checks and limits](quality.md#native-settings-notifications).

#### Drive the watcher from a custom host

A trusted host calls `machine.settings()` once per selected room and serializes calls on that owner. Its operation authorizer receives the current identity, product, room, machine and folder, with action `settings`, the plugin ID in `target` and one requested name in `args`. Allow only approved nonsecret names for that plugin. Keep the owner and its read tokens together. Never pass a token between owners.

1. Call `register(id, names)`. Keep its serial for `follow` and `remove`. Deliver returned notices to the named plugin only. Check `status_current` for coverage and `resolve` for a current value just before delivery. A present empty value differs from an absent setting.
2. A nonzero `request().watch` identifies the current watcher. Replace or close the host watcher when that ID changes. Read only the requested names when the returned token is nonzero. Call `complete`, `complete_files` or `failed` with the same token. Treat rejected observations as failures unless the host can correct them. Recheck after a grant change. Register again after revocation.
3. On a file event, use `file_event` and schedule one `settle` after 500 ms of quiet. Supply authorized observations of paths and stamps. The plan grants no filesystem rights. For an authorized path under the selected root, call `machine.settings_stamp(path)`. The host must permit `watch` and either `read` for a file or `list` for a folder. Resolve and approve link targets separately. Keep snapshots in memory. Feed registry output to `vroom_registry_signals`, notify `changed` for complete lines and `broken` on an unexpected helper exit or readiness timeout. After two setup failures use `reload` for an explicit restart. Call `close` when leaving the room.

To read a program result, use `machine.run_program` with a `VroomEnvironmentCommand` and `VroomProgramOptions`. Approve the exact program and arguments under the separate `exec` action. Shells need a shell grant. Set the deadline on the command and the independent byte limit on each output with `max_bytes` (default 1 MiB, maximum 16 MiB). A completed program has an empty reason. Check its exit code, including −1 for a signal on POSIX. Failure reasons are `start`, `long`, `much` and `stopped`. Supply fixed messages, keep raw output private and never pass secrets to the settings registry. See [live settings checks](quality.md#live-settings).

## Inspect a board and its widget messages

Use the [native board API](board.md) for the saved product diagram, local motion relay and agent image. The [Linux replay](quality.md#board-page) covers 100 pinned callbacks in all sixteen canvas test files. The [local host](board.md#host-a-shared-board) adds current roles, incremental reads, viewer presence, shared text and a guarded selection for a private V turn session. The [worker](board.md#run-a-board-worker) supplies six tools and bounded references. The [typed send](board.md#preserve-the-typed-entry) keeps the selection and sender through recovery. The [board page](board.md#mount-a-board-page) supplies a V controller and local browser assets. Pi runs under local session, model and page adapters. Integration with the organization map and remote relay remains open.

Call `vroom_board_fit` with the visible region and viewport size. Keep the returned camera per viewer and board. Use `point`, `pan` and `zoom_at` for gestures. Zoom stays between 10% and 800%. Use `vroom_board_bounds`, `meets` and `touches` only on authorized items. Shape angles are radians about the center. Line and pencil paths are pairs of box-relative coordinates. See the [native example](../../hashish/board_test.v) and [selection tests](../../hashish/internal/dashboard/board_view_test.v).

Bind the current frame ID, grant and pending request ID in the host. Pass the actual sender from the transport to `vroom_widget_message`. Never accept either identity from a widget. The decoder checks the channel, type, source and size. Match a reply against a live request and consume it atomically before dispatch. Validate nested JSON and state changes separately in their stores. These functions parse envelopes and do not execute scripts.

Use `vroom_debug_route` to resolve session sections. Check access to that conversation before projecting an authorized JSON record with `vroom_debug_record`. The result replaces image bytes with Pi's size estimate and retains all other text, which may be sensitive. Keep it out of telemetry. The [comparison](../../scripts/vroom-widget-debug-conformance.mjs) uses synthetic inputs. V accepts JSON up to 8 MiB and 64 levels deep with unique keys. Runtime objects and cycles are outside the JSON API. The graphical canvas and iframe lifecycle are separate from these native functions.

## Inspect an authorized conversation

Open [Session Info](../../examples/vroom/session-info/main.v) with `hashish.vroom_session_info(session, conversation_id)`. The conversation host must authorize the session and grant both Read and Configure on the conversation and each ancestor. A fork respects its inherited cutoff. A reader expires when the session closes. On an access error remove the displayed data and open a new reader only after fresh authorization.

- `steps(before, limit)` returns up to 200 summaries, oldest first. Pass zero to start at the newest page. Each subsequent boundary is exclusive.
- `timeline()` creates a view with `refresh()`, `earlier()` and `close()`. A refresh reads through the last known ID and replaces the overlap. The view holds at most 4,096 summaries. Use individual pages to move through longer histories. Close the view when navigating away.
- `conversation()` replays the resolved prompt, sections and tools, with sizes for the messages that reached model context. Failed responses and orphaned tool results can appear in the trace without reaching that context.
- `overview()`, `tasks()` and `inspect()` are scoped to the conversation. The host can notify a `VroomInfoRefresh` of task changes in monotonic milliseconds. Check `due(now, manual)` for a manual refresh or 600 ms of quiet after a burst.
- `panel()` separates selecting a summary from requesting its entry. Show checks the live grants again. Hide, a new selection or a closed session invalidates a pending reply. The raw JSON can contain sensitive text even after image bytes have been removed. Keep records and HTML out of telemetry, caches and logs.

### Mount the Session Info pane

Create one `reader.pane()` for one viewer and one conversation. Serve `pane.stylesheet()` locally and mount the HTML returned by `pane.render('')`. Post the selected button's `info` value to `pane.render(value)`. Replace the entire fragment after each action and clear it on failure. The pane accepts only controls issued on its latest page. Refresh and navigation hide a previously opened record. Call `pane.close()` on logout, revocation, session change or unmount.

The embedding host owns authentication, CSRF protection, request serialization and private responses with `Cache-Control: no-store`. A control value cannot grant access. The [isolated browser test](../../test/integration/session-info.mjs) uses a local V process with synthetic data. Production dashboard registration, live task following and worker process metrics remain open.

## Open Home and resume an owner tour

Use `hashish.vroom_home(items)!` with the host's ordered catalog. Mark only approved contributions as admitted. Mark provider-managed or unresolved MCP sources as managed. The empty cell ID is the provider slot. If a short first row also needs session defaults, V places them immediately before that slot. The pinned source overwrites the slot and returns an undefined item in 15 of the 257 layouts tested. The [fixture](../../scripts/vroom-home-conformance.mjs) retains those differences.

Use `vroom_tour_route` to parse path segments and `vroom_tour_steps` for the coding track. The host supplies live provider, model, session and agent facts. A pending fact holds the gate until it resolves. Redirect only to a populated `blocked_by`. Progress records navigation and confers no permission.

Bind `vroom_owner_tour(root, principal, host, op, step)!` to one private product root and a verified owner identity. Call `read`, `reach`, `open` or `finish`. Only `reach` takes a nonempty step. Each owner has a private progress row. The session is created on first open and replaced after confirmed archive or removal. Return `live`, `archived` or `removed` only for a workspace that belongs to this owner and product. An uncertain result stops the open.

The host rechecks approval for every operation. Its create callback must enforce current access and deduplicate by the supplied key even after a lost response. Keep these callbacks short and use a separate session store. The progress transaction is held across creation. See the [public API example](../../hashish/home_test.v) and [recovery tests](../../hashish/internal/dashboard/home_test.v). The V API provides layout and state for a host. The browser tour, animation and visual stand-ins remain separate.

## Message another session

Bind `hashish.vroom_agent_mail(root, sender, network, host)!` from the trusted session host. Each session has a unique ID within the server root. The authorization callback must resolve both sessions, the caller's current network, the tool switch, the target's privacy and the caller's effective role there. Treat every delivered message as an agent request. It carries no owner authority.

1. Call `send(target, call, text, steer)!` with a stable tool call ID. A normal send requires the same active network and an open target inbox. Admin authority at the target can cross networks and a closed inbox if a target network exists. Self, gone, inactive and unapproved calls fail.
2. A placed message grants its recipient one reply. A reply uses the oldest available grant only when a normal send is unavailable. It grants nothing back. Neither `answer` nor `stop` can spend a reply grant. The [two-session example](../../hashish/agent_mail_test.v) demonstrates a private Billing agent asking for review.
3. The delivery adapter receives the request ID, author, target and message with `followUp` or `steer`. Return `placed` after acknowledgment and `refused` only if no action took place. A refusal restores a reserved grant. An error or any other value leaves the outcome `unknown`. Reusing the same call returns its recorded outcome without redelivery. Changed content or a different target for that ID is rejected.
4. Use `set_inbox` with admin approval. A setting applies while the current privacy mode matches the one at the time of the change. Private sessions default to replies only. Call `forget_vroom_agent_mail` after permanent session removal, never on archive.

The [store](../../hashish/internal/roomplugins/agent_mail_store.v) reserves sends in private SQLite before invoking host code. It stores request identifiers and content digests without message text. A pending outcome requires reconciliation with the delivery host. Pending starts also fail closed in V, including after process interruption. The [pinned comparison](../../scripts/vroom-agent-mail-conformance.mjs) runs Pi's rules, broker and store with synthetic controls. V's [tests](../../hashish/internal/roomplugins/agent_mail_test.v) use real SQLite. V accepts task IDs with letters, digits, hyphens, dots, underscores and colons, up to 150 bytes within the 200-byte request ID. A message may contain one million UTF-16 units. Answer history is bounded to 1–100 entries.

### Discover sessions and manage inboxes

Give `VroomMailHost.candidates` a trusted directory reader. For `network`, return the sessions below the network’s place including the caller. For `admin`, return the caller’s Admin sessions excluding the caller. Read at most the supplied limit in increasing ID order, strictly after the supplied ID. These are candidates. The `authorize` callback must still check each ID and return the current `target_name`, network, privacy and role. The caller’s own `list` and `send` checks describe its tool switches. Deny approval for targets the caller cannot inspect.

Call `mail.list('')!` and then pass each nonempty `next` to the same broker. A page spends up to 50 candidates across the directory passes and the SQLite reply grants. An empty page can have a continuation. A listed session has `may` set to `start` or `reply`. Only starts have a `by` value, either `network` or `admin`. V protects a cursor with a per-broker in-memory key because the last candidate may be hidden. After a broker restart, start a new listing. Pi’s JSON cursors and V’s opaque cursors are not interchangeable.

Use `hashish.vroom_mail_settings(root, session, mode, authorize)!` with an empty mode to inspect the current inbox. A present person at Editor or Admin can change it. A worker needs Admin. The server can initialize a live session using a nonempty mode. Read the principal, role and workspace type from authenticated state on every callback, including the precommit check. Keep this callback read-only and independent of the mailbox writer.

Use `hashish.vroom_mail_tools` with `vroom_tool_family` for persisted switches. Only Admin can change this family. Set `VroomToolAccess.main` from the trusted conversation for workers. Recheck each offered tool with `offer.check(name)!` when invoked. Use `offer.mail_switch` to change a switch as an authorized agent. Keep workspace creation, removal and configuration behind the host’s role checks. An agent’s `manage` switch controls the availability of its inbox and configuration tools independently of messaging. Durable also excludes this family from children when a host omits its main-only flag. Previously persisted child manifests that incorrectly declared a messaging tool transferable fail the binding check on reopen. Review and recreate those bindings before resuming a child.

Use `vroom_mail_receiver` with the main conversation and callable tools. For an authorized transcript, `vroom_mail_card` returns plain text. Only request a first-line preview when the reader can see the original message. Do not log the resulting description.

Use `VroomMailFollower.observe` with admitted rows in outermost-to-nearest order. Pass the visibility projected by the directory, including superseded ancestors. The callback returns the release function for each held subscription. Serialize changes, ignore stale handles, report a list failure with `healthy=false` and call `close()` on detach. Supply current settings to the watch before naming the network. The network note disappears when send, answer and stop are all off.

The [panel](../../hashish/internal/roomplugins/agent_mail_panel.v) renders settings and Share fragments. Bind the outer form to an authenticated host with CSRF protection. Recheck access on every POST and reread the stored state. The [browser fixture](../../test/integration/agent_mail/panel.html) shows the layout in an isolated test. It has no public endpoint. See the [coverage and timing notes](quality.md#agent-network-and-inbox).

## Receive an OAuth callback

Use `hashish.vroom_oauth_returns()` once per trusted sign-in host. Call `begin(redirect, signal)!` before presenting a provider's authorization URL, and include the returned attempt's random `state`. Supply a cancellation channel such as a V context's `done()`. The configured redirect requires HTTPS or an explicit loopback HTTP port. Use exact canonical spelling with a path and no query or fragment.

Pass the HTTP method, trusted transport origin, raw pathname and unmodified query without the question mark to `receive`. Never derive the origin from an untrusted forwarded header or from the query. A malformed return, mismatched state or HEAD request leaves the pending attempt available. A matching denial or code consumes it. The browser should see only a static response with caching and referrers disabled.

Read `attempt.response()` once from the controlling task. It waits until completion or cancellation. A refusal or cancellation has no code. Close an abandoned attempt with `attempt.close()` and call `close()` on the receiver at shutdown. A receiver admits up to 256 pending attempts and queries of up to 8 KiB with 64 unique parameters. Codes stay in process. Never write them to logs or telemetry.

The [replay](../../hashish/internal/auth/oauth_returns_test.v) covers the pinned callback receiver, including cancellation and concurrent delivery. For an embedded callback route, a Radius exchange and OS credential storage, see [provider sign-in](#adopt-a-provider-sign-in). The existing device login flow remains available.

## Adopt a provider sign-in

Create one `hashish.vroom_sign_ins(product, principal, policy)!` host per product and authenticated principal. Use the product's stable ID and the principal digest from the verified session. Bind policy to that product and person. Ignore identity, roles, state and destination supplied by a browser. Reuse the same host across reconnects.

The policy callback receives operation, flow, method, product item and target. It returns zero to refuse, or a positive grant generation. A replacement grant needs a new generation. Keep this lookup short and never call the host from the lookup. The host checks `start` or `hold` throughout the attempt and checks `save` before claiming it and again around the native write. The `read` and `erase` lookups receive an empty method.

1. Call `host.start(flow, method, item, target)!`. A new interactive start retires its predecessor. Supply the provider's fresh unpredictable state to `host.redirect` with a trusted page origin and cancellation channel. An exact provider URL or incompatible page leaves the redirect to the provider. A waiting form can use `hashish.vroom_sign_in_need` to choose a direct question, a paste fallback or another method.
2. On a dedicated connection with a read deadline, pass the configured origin and buffered HTTP/1.1 reader to `returns.callback_http`. Write the response once and close the connection. Keep request lines and bodies out of access logs. An existing router can instead pass the literal method and target to `returns.callback` after checking the listener, Host and request framing.
3. The trusted provider consumes the private address once. Verify issuer, state and proof of possession, exchange the code and pass validated JSON bytes to `host.finish`. Clear the caller's bytes. To stage a server credential before an item exists, use `host.hold(flow, bytes)!`.
4. Use `hashish.save_vroom_sign_in(host, destination, prepare)!` with the exact person, attempt, flow, item and target. Use binding `thing` for an existing item or `unbound` for an explicitly unbound attempt. Preparation returns owned JSON bytes and separately reviewed public metadata. Matching consumes the attempt even when preparation fails. A mismatch preserves the rightful owner's attempt.
5. Save the opaque token alongside the authorized item. Never store provider credentials in a Vroom, trace or log. Use `host.with_credential` inside approved server code and `host.forget` on removal or a failed item commit. The callback borrows the bytes for that call only. A lost keyring or token requires sign-in again.

Call `host.sweep()` on a timer and on access changes. Operations also check expiry. The pending deadline is ten minutes and a finished grant lasts fifteen minutes. A host accepts at most 32 entries. Cancel abandoned attempts and close both the host and receiver on shutdown. Pending grants are process-local. Saved credentials survive a host restart on the same OS account.

### Radius browser login

For a loopback Vroom page, call `host.radius(returns, page, item, gateway, authority)!`. Configure both gateway and authorization origin as trusted, exact HTTPS origins. Limit policy to `hashish.vroom_radius_flow`, the intended item and the approved gateway. Only the authenticated person's page should receive `login.url`. Run `login.complete()!` on a worker while the listener handles the callback. Vroom checks the discovered endpoint, uses S256 PKCE and sends the code only to the configured gateway. Save the result with `login.attempt`, method `oauth` in policy, binding `thing` and the gateway as target.

The [public API test](../../hashish/sign_in_test.v) shows a provider rejection and one-time adoption. The [comparison results](quality.md#provider-sign-in) describe the local Radius issuer, remaining browser work and platform limits.

### Test Radius switches and recovery

Enable `radius: true` in a new `testing.PeopleConfig` and register the `pi.radius` and `pi.mcp` fixtures on the local server. The account is fixed at the root. It owns two independent switches, `tools` for the Radius MCP server and `models` for the model provider.

```v
store := server.things_store(ctx)!
store.radius_access('https://radius.example', ctx)!
tools := store.radius_status('tools', ctx)!
store.set_radius(owner_header, 'models', false, ctx)!
store.radius_access('', ctx)!
```

The gateway is a trusted test input. Use only synthetic origins. It stays in memory, and no network calls are made. An empty gateway signs out. Signing out or closing a gate stops access immediately. Moved items retain their IDs. Deleting an item by hand turns off its switch. A lock requiring the item makes it return under the same ID after trusted subtree cleanup.

- Use `set_radius` for a signed owner edit. An administrator without ownership cannot change the switches.
- Use `write_radius_switch` for a trusted settings push. It commits the switch first. The worker processes the item separately and records a public refusal code in `failure`.
- Use `hold_radius: true` to pause automatic scans for recovery tests. Call `follow_radius(ctx)!` to run a pass. New bindings always require a fresh access observation.
- See the [evidence and limits](quality.md#radius-switches-and-recovery) for the comparison with Pi.

### Serve a provider form

The [public API example](../../hashish/provider_page_test.v) creates a V form. For each authenticated product session, call `hashish.vroom_provider_page(host, config, handler)!`. Configure the exact origin, product item, target, approved HTTPS provider origins and offered methods on the server. Choose `button`, `card`, `row` or `choices`. Set `started_here` for a form that requires fresh consent.

1. Keep the returned page with its session. After authenticating each connection, check request framing and route `hashish.vroom_provider_page_path` to `page.respond(request)`. Limit bodies to 32 KiB before reading. Preserve the host, origin and response security headers. Never log URLs, request bodies, form keys or response markup. A page disallows stale or unapproved actions. A changed grant requires a new page.
2. The trusted V handler receives the method, selected alternative and any answer. Return a `VroomProviderStep` for a browser link, device code or question. A secret input is masked. Supply only public labels and notices. Treat `action.value` as borrowed bytes and stop background work when `action.stopped` closes. Never include a credential in a notice or link. After validating the response, call `action.finish(bytes)!` and clear your copy.
3. For the built-in loopback Radius flow, use `host.radius_page(returns, origin, item, gateway, authority)!` with the callback route above. Keep the receiver and authenticated form bound to the same host.
4. Read `page.completed()` on the server. The browser's `vroom-sign-in` event carries only an opaque attempt ID. Recheck the exact destination when calling `hashish.save_vroom_sign_in`. Only this save step writes the credential to the system keystore. Close the page on departure and keep running the host sweep.

[V code](../../hashish/internal/auth/sign_in_page.v) chooses the controls, validates events and renders escaped markup. The [browser bridge](../../hashish/internal/auth/provider_page.js) handles focus, tabs, input, clipboard, polling and page exit. See the [comparison results](quality.md#provider-forms-and-messages) for scope and limits.

### Observe status in another form

When a trusted provider also publishes status, retain only the opaque `action.signal()` for routing those notifications. Use `other_page.observes(signal)` before showing a non-sensitive status in another matching form. The source and receiver must share an authenticated host, grant generation, flow, offered method, item and target. A form requiring fresh consent or awaiting its own sign-in does not subscribe. The signal expires after ten minutes.

A late status may inform another view after cancellation. Never pass it to credential storage. Only `page.completed()` and a successful one-time save confirm adoption. Use `VroomProviderStep.failure` for a terminal failure. A public notice is optional. A reviewed operation and an HTTP error code may be shown. See the [card and form tests](quality.md#sign-in-card-and-form-interactions).

## Route an approved host

Bind `hashish.vroom_addresses(root, other, authorize)!` from a trusted host. Each private server root owns a single address list. The callback resolves an authenticated principal's current role, liveness and approval. A viewer or higher can read the list. Only a live, approved admin can edit it. The server rechecks before returning a snapshot or committing a change. Never take a role from the request body.

- `view()!` returns the ordered names, the first name as an HTTPS origin and other contributions in sorted order, excluding names already in the list.
- `change(delta)!` removes names before appending unique additions. Use canonical lowercase ASCII Host values, including an optional port. Supply the browser spelling for international names. A pasted URL, implicit HTTPS port written as 443, port with leading zeroes, numeric alias, malformed entry or more than 32 names rejects the transaction. SQLite serializes concurrent edits and stores the list under `.hashstack/public-address.sqlite`.
- `admits(host)` reports exact membership for server routing. Always check the caller's access independently. It does not publish a route, bind a public interface or configure a proxy.

### Edit the address list

Use `config()!` and `configure(delta)!` for agent calls through a grant bound to the agent. The host owns the address list and resolves the grant for each call. The agent supplies only names to add or remove. Validation covers the entire change before any write. `hashish.vroom_address_host(text)!` extracts the host from a web URL, drops default ports, normalizes case and converts supported international labels to ASCII. Credentials, IPv6 literals, ambiguous numeric aliases, percent-encoded authorities and unsupported schemes fail closed. The parser intentionally accepts a subset of browser URL syntax.

Keep one `mut page := service.settings(page_host, inherited)!` per signed-in editor on the server. The host supplies both arguments. Serialize events and discard the editor on sign-out. Use `page.html(hashish.vroom_address_english)!` or supply a translation callback taking a key and value. Text is escaped. `service.offer(ready, inside, translate)` draws the settings link for an approved administrator once loading ends and outside that settings page.

1. Send `input` with the current field value. Send `change` or `remove` with an existing name to open a confirmation. Send `cancel` to dismiss it.
2. Send `submit` with the original name or the empty string for an addition. `page.handle(action, value)!` returns a snapshot. A positive `pending` identifies one prepared change. Dispatch it once per editor even when the next draft arrives.
3. Only the trusted host calls `page.resolve(id, accepted)!` on the same editor. Keep this operation off the client event channel. It checks current access, the expected source and the proposed destination before committing. Render the returned state. Refusals preserve the draft while the target and permissions remain valid.

The device button invokes `page.request_device_link(request)!`. The signed-in host owns the origin, authorization and single-use link service. Never log field values, page markup or link material. The [comparison](quality.md#public-address-settings) uses a synthetic link and temporary stores.

The [pinned comparison](../../scripts/vroom-public-address-conformance.mjs) runs Pi’s store and server projections on an in-memory document. The [V tests](../../hashish/internal/roomplugins/public_address_test.v) reopen SQLite after each edit, test simultaneous authors and refuse damaged storage. The [loopback test](plugin-testing.md#test-a-client-over-loopback) exercises HTTP and existing WebSockets. Pi's browser settings and free-text address conversion remain separate.

## Coding and model tool switches

A trusted V host can call [`vroom_tool_family`](../../hashish/api.v#L635) with the authenticated principal, product, room, kind, thing and actor type. The host resolves current access on each request. Supply an explicit approval, live state and role. For agents, supply the nearest effective thing. A loading reference may wait once through the host's cancellation-aware `settle` callback. The authorization callback runs during writes and must never reenter the store.

| Kind | Switches in display order | Effect |
| --- | --- | --- |
| `pi.tools.coding` | read, write, edit, bash, manage | Each action has its own switch. The host receives current output limits with the call. Defaults are 2,000 lines and 51,200 bytes. |
| `pi.model-tools.tools` | classifiers, images, manage | Either content switch gives model listing. Each one separately controls classification or image generation. |

Use `make` once to seed the thing with an empty disabled list. The store supports `read`, `set`, `switch_tool`, coding `configure` and repeatable `remove`. People need Editor for changes. Agents need Admin and management enabled. The host can deny any action independently. Read access starts at Viewer. A disabled-field lock rejects a different set at commit while allowing an unchanged set. Limits range from 100 through 100,000 lines and 4,096 through 10,485,760 bytes.

Agent hosts call `offer` and [bind a replay-safe handler](../../hashish/tool_switches_test.v) for each selected tool. Durable filters unavailable names before generation and checks again at dispatch. A saved private manifest binds the principal, scope and incarnation. Removing and remaking a thing invalidates old bindings. A new offer is needed to expand a previously selected set. An already admitted effect can finish. Handlers must enforce output limits and remain safe under replay.

SQLite serializes writers in `.hashstack/agent-tools.sqlite`. A failed guard, lock or cancellation rolls back the entire change. Reads omit retired switch names. Invalid new names, malformed rows and unrelated schemas fail closed. The [comparison](../../hashish/internal/roomplugins/tool_switches_test.v) covers the pinned stores, role thresholds and worker guards. Provider execution, shell commands, page controls and policy file ingestion are outside this comparison.

## Run model tools

The [Billing example](../../examples/vroom/model-tools/main.v) uses a local classifier and an isolated store. It saves a review before dispatch, reopens it and checks that withdrawing the classifier switch hides the cached answer.

```sh
.tools/v/v -cc gcc run examples/vroom/model-tools
```

Call [`vroom_model_worker`](../../hashish/api.v#L1351) with an authenticated agent's offer and a host for that account and room. Supply a catalog of public descriptors, a revision per authorized provider and a callback that checks that revision at dispatch. Return an empty revision to hide a provider. Change the revision after a new grant. Keep provider credentials in the system keystore. Pass only the provider ID, model ID and permitted context to the provider implementation.

| Tool | Behavior | After a restart with an unresolved intent |
| --- | --- | --- |
| `models` | Lists classifier or image descriptors. Each query word matches a provider or model prefix. | Repeat after checking access |
| `classify` | Accepts state, questions and up to 16 images for compatible models. Supports choice, score and boolean answers. | Repeat with the same operation ID |
| `generate_images` | Takes 1–32 text or image blocks, optional size, aspect ratio and a filename stem. | Interrupt and reconcile with the provider |
| `config` | Reads the effective thing's disabled switches. | Repeat after checking access |
| `switch` | Changes one switch under the current thing and an Admin grant. | Interrupt |
| `make` | Uses the optional host callback. The host must authorize the destination and inherit its switches when the request omits them. | Interrupt |

Use `bind_vroom_model_tools` for [durable code sessions](codemode.md). Each binding checks the actor, product, room, tool incarnation and catalog revision. The program can select named JSON fields and show saved image references. The host's `execute` reply includes original blocks in `value`, a redacted `shown` view and file metadata in `subject`. Durable scripts use the redacted view and retain their 2 KiB record limit. To retain usage, provide a meter callback that deduplicates the operation ID.

For image generation, supply the absolute path of a private uploads directory on the session's machine. The worker uses a session subdirectory, a random prefix and exclusive file creation. Failed or aborted responses create no files. The worker checks the grant again before publication. A failure during a later batch of file writes can leave earlier files from that batch. Reconcile these using the private store before issuing another generation.

The [worker tests](quality.md#typed-model-worker) use a synthetic provider. External model accounts, the interactive room and arbitrary cross-workspace editing require host integration.

## Edit model tool settings

The [V host API](../../hashish/api.v#L1390) exposes `vroom_model_tool_spec()` for discovery. The host checks the current user on every read and write. A user needs Viewer to inspect settings and Editor to change them. Only the agent worker uses the agent grant.

- Open `vroom_model_settings(family, read_only)!` once per visit. Render `panel.view()!` or `panel.html()!` through the host. The markup contains accessible native controls. Connect each change event to `panel.start(name, on)!`. Apply the returned edit once with `edit.apply()!`. Cancel an abandoned request with `edit.cancel()`.
- Each pending switch stays at its committed value and disables only that row. A refusal appears beneath the affected switch. Starting a retry clears that message. SQLite merges independent changes at commit, even when replies arrive in reverse order.
- For a new override, open `vroom_model_form(target, source, prefill)!`. The host resolves the ancestor and destination. The form starts with an explicit prefill, otherwise the first readable inherited choices, otherwise all on. Use `pick(name, on)!` to change the draft. Submit with `panel.submit()!` and apply its edit. Choices stay fixed while the write is pending.
- Close a panel on navigation or sign-out. Closing invalidates copies and queued edits. A deleted and remade record requires reopening the panel. A close after commit cannot undo the committed edit.

For the authorized transcript entry, `worker.card` returns running and completed labels. A saved image list takes precedence over the text response, including an empty selection. The [chip renderer](../../hashish/internal/roommodels/cards.v) accepts only generated filenames under this room's uploads folder. Authorize opening the file separately.

The [comparison](quality.md#model-tool-settings) exercises a native host and isolated browser. The controls are available to a V host. The signed-in dashboard still needs to mount them and route browser events.

## Choose map shortcuts

On **My Map**, open a product and expand **Map shortcuts** at the bottom of its overview. Turn off a shortcut to remove it from this product's card. Turn it back on from the same menu. Your changes leave other cards and teammates' views alone.

| Shortcut | Opens | Required access |
| --- | --- | --- |
| Coding | Components and APIs in the product overview | Map access and a visible component or API |
| Vrooms | The room directory filtered to this product | Map access and permission to read Vrooms |

To start a conversation, choose the Vrooms icon on the card and select **New Vroom**. Creating a room also requires write permission. If a shortcut is hidden, you can still open the product itself.

Shortcut choices are local to this browser, origin, signed-in user and product. A new host or port starts a separate set of choices. If browser storage refuses a write, the choice lasts for the current page. The [approved actions](themes.md#approved-browser-scripts) store a Boolean with a version and last-use time under opaque user and product keys. They store no room content or credentials. Access is checked on every new map snapshot.

## Change your settings

Sign in, open a product on **My Map** and choose **Plugins**. You can also open the settings from the Vroom directory or a room. Choose a switch, check any related changes, then select **Apply changes** or **Cancel**. Your selection follows your account across Vrooms in this product on this installation. Other users and products keep their own choices.

| Switch | Effect in the signed-in app | Required grant |
| --- | --- | --- |
| Search messages | Include this product in conversation search and allow transcript queries. Browsing rooms by title and opening saved links remain available. | `vroom.read` |
| Context preview | Show **Build Vroom context** and allow [saved file attachments](files.md#attach-files-to-a-prompt) for approved model turns. This option depends on Search messages. | `vroom.context` |
| Markdown reviews | Comment on a saved passage or replace selected text. Reading existing reviews and ordinary lifecycle file editing have their own checks. | `vroom.write` |

Turning off Context preview blocks interactive file previews, submissions and starts. It does not revoke permissions, cancel a queued task or stop a separately authorized CLI or background worker. Use **Abort generation** or **Withdraw follow-up** on the task to stop local processing. A provider may already have received its input.

All three preferences default to on. The broker checks access independently. A saved preference cannot authorize a tool or a product. A user with direct map and Vroom read access may record a preference for a feature they cannot currently use. The settings dialog flags missing access. These choices apply to the interactive app. CLI, MCP, background work and handoffs continue to use their existing broker policies.

Turning off **Search messages** also turns off **Context preview**. Turning context previews back on requires search. The app lists both changes for confirmation. If another tab saves first, refresh the settings and review the proposal again.

### Data and recovery

The V server stores each user's switches for one product in `.hashstack/plugin-preferences.sqlite` under that product’s root. The key is a digest of the product ID and signed-in principal. The row contains a revision and boolean overrides. This store holds no credentials, room content or executable paths. Protect it with the product's file permissions and use a SQLite backup to preserve the settings. Access to the files on disk can expose preferences.

The server validates the current revision inside the write transaction. An incomplete group produces a new proposal without saving. A stale revision cannot overwrite a later change. If the save response is lost, refresh settings to read the committed state. If the store is unreadable, these three features stay unavailable while the rest of the map can still load.

### App requests

The authenticated canvas sends `plugins.read` with empty arguments or `plugins.preview` and `plugins.save` with the current revision, plugin names and desired boolean. The launcher selects the root and verifies the account on every request. For example, turning off search with the default preferences begins with this request.

```json
{
  "tool": "plugins.preview",
  "product": "dispatch",
  "args": { "revision": 0, "plugins": ["pi.search"], "on": false }
}
```

The response has `status` set to `needsCompanions`, `also` containing `pi.context` and `applied` set to false. After confirmation the app sends `plugins.save` with both names at the same revision. A successful response has status `saved`, the new revision and the updated switches. The UI refreshes on later changes. An explicit switch equal to the default still counts as a saved preference.

The [pinned decision tests](../../hashish/internal/roomplugins/preference_conformance_test.v) check 336 requests across the 21 consistent starting states, including repeated names and 45 requests needing confirmation. The reference comparison uses in-memory storage and ends before host rollout. Separate [persistence tests](../../hashish/internal/roomplugins/preferences_store_test.v) and [signed-in checks](../../test/integration/plugin-preferences.mjs) exercise the V app. See [preference timings](quality.md#private-plugin-preferences).

## Configure plugin switches

Use two optional, absolute paths selected by the trusted launcher. Keep both files in directories controlled by their owners, outside product workspaces. Use the same environment for `config`, `start`, `apply` and `restart`. Omit a variable to omit that layer. To clear an existing layer, write `{}` to its file. Explicitly named files must remain readable and unlinked. Each accepts up to 64 KiB of UTF-8 JSON with comments and trailing commas. Use at most 128 names per list.

**Device policy** uses `HASHISH_VROOM_DEVICE_POLICY`. The example requires Search messages and disables Markdown reviews across the launcher's portfolio.

```json
{"plugins":{"required":["pi.search"],"deny":["pi.markdown-documents"]}}
```

The server fixes these values at startup. A missing requirement, a conflict with a required dependency, a denial of a base or backup plugin or an unsupported key blocks startup. Changes are compared with the active policy on [apply](workers.md#background-service). Review `policy.fields` and restart explicitly to adopt a valid change.

**User switches** use `HASHISH_VROOM_CONFIG`. This example disables Context preview while leaving Search messages available.

```json
{"plugins":{"off":["pi.context"],"on":["pi.search"]}}
```

Run `hashish vroom config` to inspect the proposed selection and source for all 44 pinned manifests. The `interactive` field marks the three switches implemented in the signed-in dashboard. The rest describe selection only. The file cannot install code, grant access, configure network listeners or enforce policy on independent CLI tools and background workers. Manage tool access through broker grants.

1. Required plugins and their dependencies take precedence, followed by device denials and the backup lock.
2. An entry in just one user list locks a switch. A name in both lists has no effect. The report lists rejected pointers and keeps unknown valid plugin names under `waiting`. Only the device layer can set restrictions.
3. Remaining switches use the signed-in user's saved product preferences, then manifest defaults. A context preview still requires search and the applicable grant.

Use `hashish vroom apply` to refresh the switch file on a running background service. Refresh the tab to see the controls. The foreground map reads the same files at launch. Neither mode watches files automatically. Policy changes leave private preferences intact. Removing a lock reveals the saved preference again.

## Apply folder dependency changes

Use the [V example](../../examples/vroom/folder-installs/main.v) to try a package upgrade in an isolated Billing folder.

```sh
.tools/v/v -cc gcc run examples/vroom/folder-installs
```

```text
Billing  |  Release checks use 1.0.0.
Billing  |  Waiting for a matching lockfile.
Billing  |  Release checks use 1.3.0.
```

The folder owner runs their own installer. The native host reads the resulting metadata. It never runs npm, package scripts or JavaScript entry points. The example simulates the installer with local files. The dashboard switches and offline discovery commands remain separate.

Call `hashish.stage_vroom_folder_installs` with a protected root, an exact scope, an approval callback and a native preparation callback. The returned handle and report describe the initial load. Keep one handle for the lifetime of the host's loaded bindings. Replacing it on every request would forget the first versions.

- The operator selects the trusted root and its relative folder layer. Bind authorization to that selection, principal, product, room, approved plugin names and required startup bases. Recheck current membership, active status, broker approval, generation and expiration. An observed withdrawal permanently closes the handle.
- The preparation callback receives the plugin name, facet names, package digest, installed version strings and unresolved names. Treat them as untrusted input. Select a preapproved native binding by ID or digest and return an error if a needed import is unavailable. Preparation must be reversible or side-effect-free. Keep route publication and worker execution behind their separate grants.
- `inspect()` records first observations and shows pending changes. `set_enabled(name, on)` and `recheck(name)` never accept an install. A switch that would affect other plugins is refused. Changing plugin identities, manifest bytes, maker declarations or facet lists requires a new catalog review and staging.
- `apply()` reads the folder again without waiting for a watcher. A changed package requests a rebuild of all its sharers. Every group must prepare successfully before any of its new references appear. An independent group can still succeed. The host reads the metadata and checks access again before publishing. A concurrent edit or a stale grant discards the whole draft.
- `close()` retires the handle. Start a fresh host and stage again only after actually replacing the loaded bindings. Save desired switch settings separately. Folder evidence comes from disk and accepted versions are process-local.

| Result | What to do |
|---|---|
| `ready` | Use the reference only while this plugin is enabled and the binding remains authorized. |
| `deps_changed` with `apply` | Finish the install, correct any preparation errors and run Apply again. The previous binding stays available if one exists. |
| `deps_changed` with `restart` | An external package differs from the first observation for that package directory. Restart the host or restore the loaded version. |
| `workers.unreported` | Inspect missing dependencies or a failed worker preparation, even without a connected worker. Adapter error text is withheld. |

The lock check covers the root and all sharing workspace members, including disabled plugins. It compares the names and ranges in `dependencies`, `devDependencies`, `optionalDependencies` and `peerDependencies`. A missing lock or a legacy lock without a packages table permits an explicit Apply. A partial or malformed lock keeps the change pending. The current `chord.external` list controls the restart decision. The host remembers absence as well as versions. Removing an external name or adding it for the first time does not itself require a restart.

**Local limits.** Version lookup checks the nearest `node_modules` directory and stops at the approved layer. A malformed nearest version is unavailable. The reader rejects unsafe names and links. Limits are 128 plugins, 256 dependency names per member, 4,096 metadata paths, 16 MiB of install evidence per pass, 4 MiB per lockfile and 64 KiB per installed package manifest. Discovery retains its smaller limits. A bound or access violation fails the operation. A lockfile alone cannot authenticate package bytes. See the [source comparisons and timings](quality.md#folder-dependency-updates).

## Resolve a remote source

Call `hashish.resolve_vroom_source(scope, authorize, tools)!` before preparing an install. Supply the signed-in principal, product, room, request and canonical host version in `VroomRemoteScope`. The trusted host must check the normalized request in that scope and return a fresh `VroomRemoteGrant` for each call. Both checks require active membership, approval and a matching source allow list. Expiry, a generation change or revocation during lookup prevents release of the result.

- `npm:billing@^1.0.0` chooses the latest matching version whose declared Pi Roam peer range accepts the host. Distribution tags and scoped package names are supported.
- `git:https://forge.example/team/app@tags/stable` chooses the commit behind the tag. Use `heads/` or `tags/` when names overlap. With no ref the resolver reads HEAD.
- An exact npm version or a full 40-character Git commit requires approval but skips the network lookup. The pin alone does not establish availability.

Set `VroomSourceTools.git`, `node` and `npm_cli` to trusted absolute paths for Git, Node and npm-cli.js. Tools run with separate temporary state and bounded output. The defaults use the public npm registry and HTTPS Git with redirects disabled for Git. Use the loopback npm port and optional Git CA file only in trusted host fixtures. The reader rejects credentials in Git URLs and returns a fixed message for inaccessible sources. The limits are 30 seconds, 16 MiB of output and 1 MiB of discarded diagnostics per lookup.

Use `candidate.declaration()` as an entry for the [installed planner](#select-installed-sources). A successful metadata lookup does not download or execute plugin code. The installer still needs its own approval. See the [integration driver](../../test/integration/remote_source/main.v) and [timings](quality.md#remote-source-selection).

## Select installed sources

Use `vroom plugin-sources` to choose among **already installed** Git HTTPS or npm copies. A trusted operator supplies the resolved declarations for each installation. The administrator's entry takes precedence over the file entry, which takes precedence over the app's approval. Vroom checks the strongest entry first. Denying it cannot activate a weaker one.

The command runs offline. It never installs dependencies, loads a plugin, starts a worker or edits a Pi installation. A saved selection identifies eligible metadata. Running a native worker still requires [an origin-bound grant](#update-a-native-plugin) for the principal, product, room and executable digest.

### Try recovery

From the repository root, copy the [example](../../examples/vroom/installed) into a private scratch directory. The commands below use a POSIX shell. The V CLI accepts the same arguments on Windows.

```sh
root="$(mktemp -d)"
cp -R examples/vroom/installed "$root/release"
bin/hashish vroom plugin-sources release --root "$root"
```

The preview shows `file` above `app`, with `release-two` selected at version 2.0.0. Check the source, layer, artifact, copy and plugin names. To save the reviewed selection, substitute the complete `review` value, including its `sha256:` prefix.

```sh
bin/hashish vroom plugin-sources release follow '<review-digest>' --root "$root"
```

Remove the `file` property from **the scratch copy** of `sources.json` and run the preview again. The app wants 1.0.0. The 2.0.0 override no longer qualifies. Use the new review digest to follow the change. A fresh preview should now report `current` with `release-one`. If the original copy is absent, the result requests `stop` and retains the exact approval for recovery. Restore the approved copy and review again to recover.

### Prepare an installation

- Choose a trusted, operator-controlled directory under `--root`. Use a relative path with forward slashes. Do not point the command at an untrusted checkout, an active Pi directory or a shared writable parent. Keep credentials in the system keystore.
- `sources.json` accepts `admin`, `file` and `app` lists of resolved `request` and `artifact` pairs. These are the installer’s resolved inputs. The command does not interpret arbitrary configuration, fetch a branch or choose a package version from a registry. Each layer may list a source key once. Omit the layer when it stops listing a key. Use an explicit empty object to retire all sources. A missing or unreadable declarations file rejects the operation.
- Optional `allow` patterns use the [worker origin rules](#update-a-native-plugin) for Git and npm. An empty list blocks all non-admin sources. Without a list, valid installed origins pass this filter. Wildcards cannot span a path separator. Use the [example allowlist](../../examples/vroom/installed/sources.json) as a starting point.
- For npm, the artifact holds `kind`, `name` and `version`. For Git, supply `kind`, a credential-free HTTPS `url`, lowercase hexadecimal `commit` and `ref` with kind `head`, `commit`, `branch` or `tag`. Branches and tags require a name. For example, the request `git:https://forge.test/team/release@heads/main` matches a branch named `main`. The canonical key is `git:forge.test/team/release`. A different commit, transport, ref kind or ref name cannot satisfy the approval.
- Put each copy in `plugin-copies/<id>/`. Use a portable directory name, the marker `.pi-roam-copy`, [copy.json](../../examples/vroom/installed/plugin-copies/release-one/copy.json) and an ordinary `package/` directory. The copy record names the source, original request and exact artifact. Only copies with `deps` set to `installed`, `provisional` false and `loadFailed` false qualify. A replacement must be unique. The current matching copy wins over redundant copies.
- The [folder scanner](#discover-plugins-and-preview-dependencies) checks manifests, package ownership, named facets, maker declarations and conflicting names. Entry points are observed without executing them. Treat the installer’s provenance as a trust boundary. The review covers selection metadata and excludes executable bytes. The worker host independently checks executable digests.
- Limits are 64 KiB of declarations, 64 declarations and 64 allow patterns, 128 copy directories, 16 KiB per copy record and 32 plugin folders per selected repository. Ambiguous names, unsafe paths and unreadable state cannot become approvals.

### Understand the result

| Field | Meaning |
|---|---|
| `layer` and `shadows` | Winning declaration and lower-priority layers for the same source key |
| `case` and `wanted` | Pi’s record comparison and any exact recovery target. Before the first publication, an app approval with no record can be reported as `unshadowed` even when an override is selected. |
| `running` | Previously published artifact still eligible for this view, or `null`. There is no process liveness claim. |
| `action` and `selected` | Proposed change and exact result of following it. `adopt` reuses a matching installed copy. `stop` withdraws the mapping and preserves the target. `drop` retires a key no layer lists. |
| `pending` and `failure` | Interrupted install or removal, and the current reason a copy cannot qualify |
| `review` | Digest bound to this directory, declarations, prior revision and projection. It carries no access grant. |

The preview is read-only. A follow records intent, checks the projection again and publishes the mapping in `.hashstack/plugin-sources.sqlite`. This avoids symlink privileges on Windows. Both commits compare the prior snapshot. Repeating an unchanged review leaves the revision alone. A competing writer, edited declaration or changed manifest invalidates the old review. After interruption, review the pending state before following again. A former file copy cannot become the app’s fallback.

Exit code 0 indicates a ready result. Exit code 2 indicates at least one refused selection. Following a reviewed refusal can still remove an unsafe mapping and save valid entries. Check `applied` and each source’s `action`. Exit code 1 indicates an invalid invocation, unavailable store or stale review. Reopen after any interrupted call. See [source comparisons and timings](quality.md#installed-plugin-sources).

## Discover plugins and preview dependencies

Use `hashish vroom plugin-plan` to inspect the 44 bundled Roam manifests at [the reference revision](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins). This offline V command reports the effect of a proposed switch before anyone installs or approves code. It reads only the embedded inventory and an optional local plan. It cannot install plugins, change any setting, read a Vroom, run a worker or grant a capability.

### Try a change

From the repository root, run the inventory, then ask what it takes to enable context when both context and search are off.

```sh
bin/hashish vroom plugin-plan
bin/hashish vroom plugin-plan examples/vroom/plugin-plan.json
```

The [example plan](../../examples/vroom/plugin-plan.json) contains the following request.

```json
{
  "plugins": ["pi.context"],
  "on": true,
  "switches": { "pi.context": false, "pi.search": false }
}
```

The result includes `"status": "needsCompanions"` and `"also": ["pi.search"]`. The command exits with code 2. Add `pi.search` to `plugins` to check the combined request. If the plan sets `"deny": ["pi.search"]` instead, the first request is refused. The reported dependency chain starts at `pi.context` and goes through `pi.search`.

### Read the result

`states` lists each plugin’s **current** switch, source, direct requirements, server, worker and web entry points, and upstream test file count. A required dependency includes its immediate parent and the original seed. When mandatory discovery fails the state list is empty. The bundled planner reports `"mode": "referencePreview"`. All previews report `"applied": false`. Runtime capabilities still require [broker approval](../extensions.md).

| Status | Meaning | Exit |
| --- | --- | ---: |
| `inventory` | Display the current selection with no proposed switch. | 0 |
| `consistent` | The proposed group needs no further switches. | 0 |
| `namedOnly` | Only the names in the request were checked. The dependency walk was explicitly omitted. | 0 |
| `needsCompanions` | Include the additional names in `also` to check the complete change. | 2 |
| `refused` | Inspect `problems` for a missing, unknown, denied, locked or required plugin. | 2 |

Malformed input exits with code 1. Use a root-relative file of at most 64 KiB, with forward slashes and no symlinks. Each list or switch map accepts up to 128 entries. A plan may contain the following fields.

| Field | Meaning |
| --- | --- |
| `required` | Require these names and their dependencies alongside the six mandatory base plugins. |
| `deny` | Block these names. Denying a required plugin refuses discovery. |
| `fileOn` and `fileOff` | Lock listed names on or off. A name on both lists falls through to the next source. |
| `switches` | Set the starting application preferences by name and boolean value. |
| `plugins` and `on` | Propose enabling or disabling a nonempty list. Supply both fields together. |
| `others` | The default `ask` walks dependencies when enabling and dependents when disabling. Use `leave` for a named-only check. |

Required plugins take precedence after discovery succeeds. For the remaining plugins, the order is denial, the base backup lock, file switches, application preferences and manifest defaults. The graph walk visits each name once and follows dependencies through unchanged switches. It reports blockers before proposing any extra names. Unknown policy keys, duplicate keys, malformed names and attempts to replace the base list are rejected.

## Scan a product

Run the [local example](../../examples/vroom/discovery) from the repository root. It contains one release review plugin with an inert web entry point. Its package listing excludes a drafts folder. The review package belongs to the workspace at the root of the example.

```sh
bin/hashish vroom plugin-scan examples/vroom/discovery/own
bin/hashish vroom plugin-scan examples/vroom/discovery/own examples/vroom/discovery/plan.json
bin/hashish vroom plugin-watch examples/vroom/discovery/own examples/vroom/discovery/plan.json
```

The first command lists 45 states. The second proposes enabling `sample.review` and exits with code 2. The result includes `"also": ["pi.context", "pi.markdown-documents"]`. The watcher prints one compact JSON snapshot immediately, polls every second and prints another line only when the report changes. Stop it with Ctrl+C.

Both commands take a product-relative plugin root, an optional plan and an optional shared plugin root, in that order. Set the product directory with `--root`. Use an empty JSON object as the plan to inspect two roots without requesting a change. Keep the roots separate. A root cannot contain the other root.

### Track workspace changes

The [example](../../examples/vroom/discovery/own) includes a `package` object under the review folder. Its `dir` is `plugins/review` and its `top` is `.`. Paths are relative to the scanned layer. The scanner starts at the folder containing the selected entry point, including `src` for a source layout. It finds the closest `package.json` inside the repository, then checks its parent directories for the nearest matching workspace. An independent repository stops at its own root. Single-file plugins and folders with no package omit this object.

The `digest` covers the exact package bytes. If a different workspace owns the package, the digest combines both manifests using Chord’s `packageHash`. Editing an override in that workspace changes the watcher output even if the plugin files stay the same. `dependencyCount` counts direct dependencies and `externalCount` counts entries in `chord.external`. Names, versions, registry configuration and scripts stay out of the report. A malformed external list stops the scan. Discovery does not install dependencies or run scripts.

The two pattern lists have different jobs.

- `chord.plugins` selects folders. An exclusion takes precedence over every inclusion.
- `workspaces` or `workspaces.packages` selects workspace members. An odd number of leading `!` characters excludes a pattern. For example, after `!plugins/review`, `plugins/*` leaves that folder excluded while `plugins/review` restores it. Patterns use portable forward slashes. Ignored non-string workspace entries still count toward the list limit.

### Interpret a local preview

- `mode` is `localPreview`. Each state identifies its origin as `shipped`, `own` or `shared`.
- `folders` records each folder’s layer, relative name, claimed plugin, entry points, verdict and reason. When available it includes the manifest digest, the status of the name in `plugin.ts`, documentation flags and warning codes. A declined declaration means the tokenizer could not confirm a literal. No plugin code runs.
- An own folder takes precedence at the same relative path. The scanner then compares names across folders. An own claim shadows a shared claim. Duplicate claims in the same layer are refused. The `pi` and `earendil` namespaces are reserved. Local folders cannot fulfill administrator requirements.
- One refused folder makes the entire scan `refused` even when its name is absent from the plan. Other rows remain available for diagnosis. Malformed inputs and unsafe roots fail with code 1. Treat every report as diagnostic data. A chosen folder has no runtime permission.
- While watching, an unreadable scan after startup emits `unavailable` with empty lists. During an incomplete edit, the watcher keeps the last accepted name for that folder to prevent a different folder from taking it. Removing the folder in a successful scan releases the name. Restarting the process clears this history. A change to entry point contents alone will not trigger an event.

### Folder layout and limits

Ordinary plugin roots accept direct children and one `@scope/name` level. A folder uses `plugin.json` and at least one `server`, `worker` or `web` file with a `.ts`, `.tsx`, `.js` or `.mjs` extension. Ordinary folders support the `src/` fallback. Standalone entry points are grouped and reported as refused. A root or repository can use `package.json` with `chord.plugins` to list folders explicitly. Listed folders require their entry points at the top level.

The [sample listing](../../examples/vroom/discovery/own/package.json) uses a wildcard and a leading `!` exclusion. Exclusions apply to the full set. Empty, malformed, overlapping or unsafe listings stop the scan. Use the exact lowercase filenames `package.json`, `plugin.json` and `plugin.ts` on every operating system. Wildcards descend up to six levels. Patterns use printable ASCII and forward slashes. Use literal names for specific folders and include `*` or `?` to start wildcard expansion.

| Per input | Limit |
| --- | --- |
| Manifest, declaration or package | 16 KiB each, valid UTF-8. JSON nesting up to 64 levels |
| Glob | 256 bytes, 64 alternatives, 4,096 expanded bytes |
| Package | 64 folder listing entries and 64 workspace entries |
| Workspace matching per layer | 256 patterns across distinct ordered lists, 512 alternatives, 16,384 match checks and 16,777,216 token-by-byte comparisons. The folder listing has its own budget. |
| Layer | 128 listing entries, 256 alternatives, 16,384 match checks, 1,024 positive matches before exclusions. The product of pattern length in tokens and path length in bytes is limited to 16,777,216 in total |
| Directory walk per layer | 1,024 directories, 1,024 entries per directory, 16,384 total entries, 128 candidates |

Choose a trusted product directory with stable ancestors. Reads check path components and reject links for selection files. Directory changes are checked on a best-effort basis. Each directory listing is allocated before its entry count is checked. A scan provides no atomic filesystem snapshot. Reports include relative names and digests, so review them before sharing.

## Verify the port

The [comparison script](../../scripts/vroom-plugin-conformance.mjs) reads Git objects from a trusted local Pi clone at the [recorded revision](upstream.json). It runs the upstream required-plugin and switch decisions with the bundled folders already chosen. To regenerate expected results in memory and compare them with the committed catalog and fixtures, use Node 24 and the pinned V compiler.

```sh
node scripts/vroom-plugin-conformance.mjs ../pi --check
node scripts/vroom-discovery-conformance.mjs ../pi --check
node scripts/vroom-workspace-conformance.mjs ../pi --check
node --test test/integration/plugin-scan.test.mjs
.tools/v/v -cc gcc test hashish/internal/roomplugins
```

The [catalog](../../hashish/internal/roomplugins/catalog.json) covers 53 dependency links across 44 plugins. The [108 comparisons](../../hashish/internal/roomplugins/testdata/pi-plugins.json) include the defaults, both switch directions for every plugin and 19 policy variations. The V tests compare state order, switch source, dependency ancestry, companion names and normalized refusal paths. Additional cases exercise missing entry points, duplicate requests, missing dependencies and a 2,048-node cycle.

The [discovery comparisons](../../scripts/vroom-discovery-conformance.mjs) cover 139 manifests, 108 declaration samples and 74 folder verdicts in 50 groups. The [glob cases](../../hashish/internal/roomplugins/testdata/pi-globs.json) compare 600 path matches and 600 decisions about descending into a directory. The [CLI tests](../../test/integration/plugin-scan.test.mjs) use the built binary to exercise exclusions, precedence, refusal, recovery and non-execution. See the [timing results](quality.md#plugin-discovery).

The [workspace cases](../../hashish/internal/roomplugins/testdata/pi-workspaces.json) compare 282 decisions against the pinned reference. They cover 240 membership checks, 14 install roots, eight package digests and 20 nearest-package lookups. The [generator](../../scripts/vroom-workspace-conformance.mjs) checks both supported workspace formats. Native CLI tests cover ancestor overrides, recovery after a malformed edit and redaction of package contents.

The app uses native Vroom features for the three switches above. The offline tools cover metadata and switch decisions. A native embedding application can also run a preinstalled worker as described below. The [local install host](#apply-folder-dependency-changes) accepts dependency changes in an approved folder. Remote resolution, managed downloads and general server and browser execution remain open. Test counts describe the upstream inventory. Each plugin’s behavior needs separate verification.

## Handle overlapping preference choices in V

Keep one `hashish.new_vroom_preference_choice(options, current)!` per person and setting. Options can be strings or safe integers of one type. Use `json2.null` for an empty selection. An empty string can be a real option.

```v
row := hashish.new_vroom_preference_choice([json2.Any('system'), json2.Any('dark'), json2.Any('light')], 'system')!
dark := row.pick('dark') or { return error('No change') }
light := row.pick('light') or { return error('No change') }
row.settle(light, '')
row.settle(dark, 'Earlier change refused')
row.observe(true, 'light')!
assert row.view().refusal == ''
```

- Send each returned `pick.value` through the authorized save path. Up to 256 requests can be pending. A repeated pick of the current target produces no request. Picking the displayed value while a different save is pending sends a new request.
- On completion, call `row.settle(pick, public_message)` with an empty string for success. Only the newest pick can change the visible refusal. A saved value changes on an authoritative `observe` call. Completing requests does not write preferences.
- During a disconnect use `row.observe(false, json2.null)!`. The row keeps its last displayed value and accepts no new picks. Rehydrate from the server after reconnecting. Create a new row when the user or preference changes.

The [tests](../../hashish/preference_choice_test.v) compare the V API with Pi's four original choice callbacks, a numeric menu and an empty language option. [Sharing and restart](plugin-testing.md#share-a-preference-between-test-clients) use live V clients. The existing map controls still serialize browser saves and reconcile a lost reply by reading current state.

## Keep a setting visible during reconnect

Create one `hashish.new_vroom_preference_panel()` per visible setting. Supply the signed-in principal from the host, the setting key and the provider's current value to `panel.show(principal, key, current)!`. The supported keys are `pi.chrome.theme`, `pi.chrome.language` and `pi.transcript.detail`.

- Pass `none` during a temporary disconnect. The panel displays the last observed value for the same person and key, otherwise the declared default. A live language value of JSON `null` means follow the browser.
- Call `panel.prepare(principal, key, next)!` to validate an edit and get the version and value for the authenticated provider. It rejects disconnected writes. The display changes only on a new observation. Server authorization and storage checks still apply.
- Call `panel.forget()` on sign-out or loss of access. This clears the value and setter across copies of the panel. A change of principal also clears the prior observation.

The [reconnect test](../../hashish/testing/personal_test.v) changes a setting from a second client while the first is disconnected. Rebinding shows the saved value without replaying an offline edit. [Native registries](plugin-registries.md) determine which component owns a setting, section or profile row.

## Message search

The [search command](search.md#use-the-message-command) belongs to `pi.search`. Bind the transcript entry provider per signed-in client. A worker receives a history handle scoped to its session and conversation. The host can opt into [delayed recovery](search.md#retry-a-failed-write) before attaching workers. See [replay instructions](plugin-testing.md#test-search-recovery-and-commands) and the [measured results](quality.md#search-delivery-and-commands).

## Conversation context tools

A host can give a product agent access to earlier messages in its own conversation. The [Billing example](../../examples/vroom/context-tools/main.v) closes a session, reopens it, searches invoices, reads the approved entry and withdraws read access while the agent is active.

1. From the authenticated product session, create a tool family with `hashish.vroom_context_family`. Use the product, session, nearest settings ID and identity resolved by the host. A person with Edit can create the settings. The default search returns ten hits. A saved count or an explicit request may use any integer from 1 through 20.
2. Attach `open_vroom_search` to the same open conversation with the worker identity. Call `hashish.vroom_context_tools(offer, session, room, worker)!` with a live agent offer. Passing `none` lets the agent read originals without a search provider. For a worker that is still starting, use the [bounded lookup](#wait-for-a-search-worker).
3. Give scripts only `pi__context__tools__search` and `pi__context__tools__read` when enabled. Use `vroom_history_section` with the final callable list after policy filtering. The history hint requires Code Mode and both tools.
4. Register `vroom_context_handoff` as a direct tool only. Its host callback must check a current, explicit request from the person. The host controls when consent expires. The tool returns a control for the Durable turn runner. A card describes the attempt without exposing the note. Only the committed reset confirms a successful handoff.

| Intent | Arguments | Result |
| --- | --- | --- |
| Search | `{"query":"invoice","limit":1}` | Matching messages owned by this conversation, with sender and coverage notes. An explicit `before` replaces the default exclusive context boundary. |
| Quote originals | `{"mode":"items","entries":[9],"around":1}` | Ascending deduplicated entries with up to five neighbors per side. Missing IDs are reported without exposing another conversation. |
| Continue reading | `{"mode":"range","from":8,"to":15,"limit":2}` | An inclusive page. Pass the returned `next` as `cursor`. It starts at the first omitted entry and carries the upper bound. |
| Read before a reset | `{"mode":"tail","count":5}` | Entries before the active head, even if the marker was appended later. |

Read pages charge up to 50,000 UTF-16 units for quoted lines. The V renderer keeps complete Unicode characters at the cut. A fork can read permitted history through its fork point. Indexed search covers its own messages. Loss of an ancestor grant denies the read. Bind new handles after reopening a session.

### Context settings

Use `hashish.vroom_context_form(target, overrides)!` to start a local override. Choose a count with `count` and stage switches with `pick`. Only `submit` writes the new settings. The source must be readable in the same product, session, identity and store. Closing the draft or replacing its source invalidates the submission.

For live controls, `vroom_context_choice` offers 5, 10 and 20 plus the current count. Keep the saved count visible while a write is pending. Send only the limit to `context_limit` and finish the matching ticket after the reply. Use `replace` on external changes and loss of Edit. A late reply cannot overwrite the replacement. A shell can consume `restore_focus` once. `switch_tool` takes the short name `search`, `read`, `handoff` or `manage`. It leaves the saved count intact.

See [comparison results and limits](quality.md#conversation-context-tools) and the [replay instructions](plugin-testing.md#test-conversation-context-tools).

### Wait for a search worker

When search can come online during a request, bind the [context tools](../../examples/vroom/context-tools/main.v) with `hashish.vroom_context_tools_waiting(offer, session, room, lookup, cancelled)!`. Provide a nonblocking `lookup() ?hashish.VroomHistoryWorker` and a nonblocking `cancelled() bool` from the host. Keep the worker alive and revoke its grants when it is replaced. Model input cannot select an index or a deadline.

Each search captures the conversation bounds and starts a fresh five-second budget. The lookup checks the registry at intervals of up to 25 ms. A late worker or reply produces the existing unavailable response. The person can still read messages. Cancellation, withdrawn authority or a foreign worker stop the request. The host rejects a late result from a native database call, which may finish after the deadline. The host lets SQLite finish any call already in progress.

For an index that is already running, pass its worker directly to `hashish.vroom_context_tools`. Passing `none` explicitly declares search unavailable and returns read guidance immediately. See the [test map](context-replays.md) and [deadline checks](quality.md#conversation-context-tools).

## Session Info replay

The [reader and pane checks](quality.md#session-info) compare the pinned debug plugin with native V values and controls. The [inventory](bundled-replay.md) counts distinct source citations separately from behavioral results.

## Show components on a product

Open a product on the map and select **Overview**. Above the room links, Vroom shows the active room count, message total and pin total. Archived rooms do not contribute. The card appears only for a signed-in viewer who can read the product’s Vrooms, use context and has the context plugin enabled. An empty catalog has no summary. Disabling context hides the summary on refresh and leaves the rooms unchanged.

The [built-in summary](../../hashish/internal/roomplugins/page_parts.v) uses the counts in the existing map read. It never opens messages or pin bodies. The interactive map owns these components. CLI and MCP snapshots omit the private presentation data.

### Register a compiled V component

The [working example](../../examples/vroom/product-pages/main.v) runs a private deployment, updates the component and withdraws access. Run `.tools/v/v -cc gcc run examples/vroom/product-pages` from the repository root.

```text
Checkout API · Under review
Checkout API · Approved
Access revoked
```

To attach the component to a real product, use the [deployment](#apply-plugins-across-running-hosts) for that product directory. Set `principal` to the authenticated person’s principal digest. The map launcher checks it against the signed-in user for that root.

```v
base.start_web()!
page := hashish.mount_vroom_page(base, product, principal, viewer, grant, load)!
defer { page.close() }
hashish.serve_vroom_pages(root, policy_path, [page])!
```

- Supply a read-only `viewer() i64` for the current user and `grant(plugin, digest) i64` for each exact script. Return zero to deny access. Use fresh positive generations when grants change. The host still needs its own current owner grant.
- Resolve `load(plugin, digest) !hashish.VroomPageComponent` from reviewed code. Its `view` returns a `VroomPageContent` title and lines. Its `close` releases the instance. Omit credentials, private diagnostics and sensitive text. The browser displays plain text and cannot supply code, digests or paths.
- Pass one mount per product. Use the existing portfolio environment variable for additional approved roots. Each launch shares its mounts across the signed-in session’s paired tabs. The launcher closes its pages on shutdown. The embedding host closes the deployments.
- Keep both the previous and replacement digests authorized for the same grant generation if a failed setup should preserve the old component. An owner can inspect the normalized failure in the control panel. A reader cannot submit owner reports.
- A refresh checks the product, identity, permissions, deployment journal and active grants before exposing text. The browser withdraws changed content on the next successful map refresh, including during a dialog. Failed map reads clear the view. Revoking a viewer, replacing the host or losing a grant during the final check can close a mount. Use a new mount for a new session.

The custom projection accepts up to 32 parts and 65,536 UTF-8 bytes in their combined names, titles and lines. The built-in `pi.context` card is separate. The launcher reserves that name. Reviewed native code supplies the display data. This surface does not execute downloaded web modules or accept HTML. See the [browser and recovery checks](plugin-testing.md#test-a-product-page).

### Collect a private review

The [example](../../examples/vroom/product-pages/main.v) adds a decision to a release card. The host registers the editor on the product’s approved V component. Select **Review release**, choose a decision and use **Save review**. The result is a personal review. It cannot approve a deployment, update a case or change the catalog.

1. Supply `VroomPageControls` on the component. Its `render(state)` builds a `VroomPageForm` from the saved state or the initial value. Choose text, select and checkbox fields. Put any instructions in the field labels.
2. Return a positive, non-recycled generation from `authorize(action)` for each approved button. Return zero to hide the action. The map requires `map.view`, `vroom.read` and `vroom.write`. A reader without write access sees only the component’s public title and lines.
3. Implement `transition(state, action, fields)` as a pure function returning the proposed state. It runs before the final authorization and conflict checks. Keep side effects out of this function. The host validates the proposed projection before committing the state. Grant checks are read-only and must never reenter the host.
4. Submit the exact listed fields. Checkbox values are `true` and `false` strings. A required checkbox must be checked. Select values must be listed options. A form allows eight fields, four buttons, 16 options per select and 256 Unicode code points per input. The host caps state at 4,096 bytes, one form at 8,192 bytes and the complete interactive projection at 65,536 bytes. Never put credentials in a form.

The private deployment journal stores one revision per product, principal, plugin and release digest. Upgrading the journal to version four preserves existing worker checkpoints and session records. The journal holds up to 4,096 review records. A new release starts with its own initial state. A failed replacement can keep the previous text visible with its editor disabled.

Identical polls preserve the active editor. A successful save consumes its handle even for an unchanged answer. A competing save or changed grant invalidates the old editor. On conflict, reopen the current form and review the saved answer before submitting again. The host never resends stale input automatically. See the [recovery and permission checks](quality.md#interactive-product-pages).

## Apply plugins across running hosts

Use `hashish.open_vroom_plugin_deployment(root, product, principal, owner, mount, inventory)` on the trusted server. Open one base per private product directory. A new base for the same product takes over the journal and invalidates the previous server’s handles. Opening a base for a different product in the same directory fails. Use a new base when the server restarts. Keep it when reloading the control plugin.

The [native integration](../../test/integration/rollout_host/deployment.v) connects the owner panel to a group of two running Vroom workers. If the reviewed binary is missing, the old workers stay in service. The owner can inspect the failure, install the reviewed version and issue a new apply.

### Supply a reviewed inventory

The server supplies the authenticated owner’s principal digest, an absolute product path and a read-only `owner` callback. Return the current positive owner grant generation, or zero to deny. Change the generation whenever the grant changes. The server also supplies a complete inventory as JSON. Only a trusted scanner can declare a folder approved. Never copy approval from the plugin, an agent or an owner request.

| Input | Contents |
| --- | --- |
| `plugins` | Up to 256 unique folder entries. Each has exactly the seven fields below. |
| `problems` | Up to 256 public discovery paths. Remove private location details before display. |
| `plugin` and `root` | One folder name and its public inventory root identifier. The root identifier is an opaque key. |
| `base` and `single` | A required built-in or a single-file entry. Single files appear as refused. Only the scanner can identify a built-in. |
| `approved` | The effective broker and catalog decision for this installation. A denied item has no loadable facets. |
| `manifest` | The text of the reviewed `plugin.json`. V validates the manifest, name and identity. |
| `facets` | A map of `server`, `worker` and `web` to approved SHA-256 digests. Use a lowercase `sha256:` prefix followed by 64 lowercase hexadecimal digits. |

The reader resolves document paths only under `builtin/<plugin>` or `plugins/<plugin>` in the product directory. The base hands reviewed digests to the runtime. It does not download, import or execute code from the inventory. Keep reviewed bytes available for workers that join between stages.

### Deliver an update

1. Call `base.inspect(inventory)!` to replace the preview. The result is the current revision. An edit after a rollout starts stays in the next preview.
2. Call `base.owner_panel()!` and hold a person’s view using the signed-in principal. Watch `plugins` and `failing`. Poll for changes. Use `view.call('apply', '{}')!` for a full apply. For a repaired folder use `view.call('recheck', '{"plugin":"review","root":"catalog"}')!` after a fresh inspection. It must be an approved repair of a previously refused, non-base folder in the same root. Other pending edits and removals wait.
3. A runtime coordinating its own barriers can instead use `base.begin(revision, '', '')!` followed by `base.step(ticket, stage)!` once for each of `server`, `workers` and `web` in order. All three must finish. A ticket belongs to the current server. A second apply cannot take over an active one.
4. On a session start, retain the notice returned by `base.start_worker(session)!` and call `notice.publish()!` when the worker is ready. Deliver the notice from `base.stop_worker(session, notice.incarnation)!` on exit. A delayed notice cannot displace a newer worker. Start the page with `base.start_web()!`.
5. Issue `base.page_reporter('person', principal)!` only to a signed-in owner. Its `failed` method takes the same public failure envelope as the mount reply and returns the number of new issues. Refresh this handle after an apply. It has no catalog or deployment authority.

The synchronous `mount` callback receives one JSON request per changed host. It carries the server `term`, sequence `seq`, grant, host kind, session, incarnation, `load` entries and `remove` names. Each load identifies the plugin folder, manifest name and digest, public root, relative directory and artifact digest. Verify the grant, server term, source approval, dependencies and actual bytes again before activation. Reject an old term at the delivery boundary. Keep the previous copy after a failed replacement only while that copy remains approved. Neither callback may call back into the base.

Return `{"failed":[]}` after success. For an individual setup failure return a public report such as `{"failed":[{"plugin":"review","lines":["Approved binary not installed"]}]}`. Report only failed loads in the request. The base rejects duplicates and unknown names. If a removal cannot be confirmed, a previous copy is no longer permitted or the result is uncertain, stop that runtime operation and return an error. The server must reconcile the running processes before it opens another base.

### Recover a rollout

The base reserves the next sequence in private SQLite storage before dispatch. The live panel keeps the last completed apply visible until all three stages finish. A successor finds a reserved, unconfirmed change marked interrupted. It does not replay the old request. New live health comes from the current hosts. The journal retains the most recent rollout record only.

Back up `.hashstack/plugin-deployment.sqlite` and `.hashstack/plugin-deployment.initialized` together with the product. A missing half or damaged database blocks reopening. Loss of both files removes all local evidence of prior rollouts. Restore a consistent backup before restarting. See [replay steps](plugin-testing.md#replay-plugin-rollouts) and [measured results](quality.md#plugin-rollout-recovery).

## Resume session workers

The [checkout example](../../examples/vroom/session-recovery/main.v) saves two
unfinished reviews, reopens a private product and resumes the one still in
scope. It uses a synthetic owner and an empty plugin inventory.

~~~sh
.tools/v/v -cc gcc run examples/vroom/session-recovery
~~~

On the trusted host, open a deployment for one product as described
[above](#apply-plugins-across-running-hosts). Each worker gets its own
server-held `DeploymentNotice`. Keep the deployment, notice, eligibility
lookup and owner grant off the wire.

1. Call `notice.report(hashish.VroomWorkReport{whole: true, seq: 1, active: true})!` to record runnable work. A whole report replaces the busy count, run state, task flag and wake. It defaults to idle. The newest message and answer times can only advance. All times are UTC milliseconds.
2. Send changes with the next sequence number. An omitted field keeps its previous value. Set `wake_at` to zero to clear a wake. A positive `busy`, `active: true` or any positive wake keeps the session pending. Run labels are `idle`, `busy`, `failed` and `stopped`.
3. On startup or after a runner change, call `base.resume_workers(eligible)!`. The synchronous lookup must verify current product membership, worker permission and archive state. It cannot reenter the deployment. The host validates every checkpoint before the first mount. It skips active workers and mounts the rest serially in session ID order. Inspect `notice.session_id()`, connect the approved runtime and call `notice.publish()!` when each is ready. Check authority and the current deployment term again inside the mount adapter.
4. Inspect `base.session_work(id)!` on the server. Closing a worker preserves its checkpoint. After permanent removal, stop and drain the worker, complete the cleanup hooks and call `base.forget_session(id, removed)!`. The trusted directory must still confirm deletion before commit. A missing or archived session alone is insufficient evidence.

| Report result | Host action |
| --- | --- |
| `applied` | Keep the accepted sequence for the next change. |
| `behind` | The result includes the stored sequence. Send a current snapshot above it. |
| `sendWhole` | Send a complete snapshot. A delta cannot start a new worker or bridge a gap. |
| `stale` | Discard the replaced or stopped worker’s message. Obtain a new handle from its successor. |

A superseded deployment or a lost owner grant returns an error. The
[product journal](../../hashish/internal/roomplugins/deployment_work.v)
stores up to 4,096 sessions in the existing private deployment database.
A deployment can hold 256 worker slots. A stopped worker holds its slot
until the exit notice is published. If capacity runs out, the call still
returns the workers it started. Call `resume_workers` again as slots open
to pick up the remaining checkpoints.
Each checkpoint binds a session to the product scope and a worker to the
deployment term. No prompts, model choices, access credentials or transcript
bodies are stored in this table. Before upgrading, back up the private
database and marker. The SQLite writer migrates exact version-one and
version-two schemas to version three when it claims the new term. A wrong
index or an unknown table blocks the upgrade. Older binaries reject the new schema. The [test host](plugin-testing.md#recover-session-workers)
also exercises removal, concurrent starts and recovery with private Chord rows.

### Save a session profile

The [checkout example](../../examples/vroom/session-recovery/main.v) uses
a profile for its quality review and a simple work checkpoint for an archived
review. The server binds each edit to a product, session, agent and signed-in
person. The person argument is empty for a system action. Never take these
identifiers or a worker handle from a client-supplied edit.

~~~v
host.edit_session('quality', 'reviewer', 'insert',
    '{"model":null,"location":null,"standIn":""}', '', 1)!
host.edit_session('quality', 'reviewer', 'moveLocation',
    '{"location":{"machine":"build","folder":"/checkout"}}', 'alex', 2)!
host.edit_session('quality', 'reviewer', 'addAgent',
    '{"conversation":"2","name":"auditor","tools":["read"]}', '', 3)!
~~~

The time argument is UTC milliseconds. These small values are synthetic.
Model, tool, compaction and folder choices describe intent. Check current
permissions with the broker before running any tool or accessing a folder.

| Host operation | Behavior |
| --- | --- |
| `insert`, `setMain`, `named` | Create a profile, move the main conversation or clear its temporary display name. |
| `addAgent`, `archive` | Register a named conversation or change its visibility. Restoring an archived agent cannot displace an active name. |
| `setModel`, `moveLocation`, `setTools`, `setCompaction` | Update the selected settings. A session default and a conversation override are separate choices. The last two operations require a conversation. |
| `remember`, `recent_folders(person, machine)` | Record a folder at creation time or retrieve the five most recent folders for this person on this machine. A system move leaves personal history alone. |
| `session_details(id)` | Read one snapshot of the profile, settings, visible conversations, archived keys, subagents and work summary. A missing profile yields JSON null. |
| `session_references(method, names)` | Find references by machine or provider with `agentChoices.byMachine`, `agentChoices.byProvider`, `settingChoices.byMachine` or `settingChoices.byProvider`. Use `agentChoices.ofWorkspaces` or `settingChoices.ofAgentThings` for specific IDs. |

These are trusted server calls. Authorize and filter every result for the
recipient. Folder paths are personal data and the private journal stores
them as text. Keep credentials in the system keystore.

For a registered profile, use `worker.report_session(input)!`. Send a
complete observation at the start of each worker incarnation.

~~~json
{"kind":"whole","seq":1,"run":{"kind":"idle"},"busy":0,"conversations":[],"lastMessageAt":0,"answeredAt":0,"wakeAt":null,"active":true}
~~~

A change such as `{"kind":"changes","seq":2,"active":false}` preserves
omitted fields. To end a temporary conversation, supply its ID in `ended`.
The main conversation and registered agents keep their choices. A worker
cannot edit owner defaults or grants. A report for a missing profile returns
`gone`. A host with an external worker registry can use `report_session_if`
with a read-only, non-reentrant current-worker check. The host checks again
before commit. Losing that check rolls back the observations, references
and checkpoint together. Use the simpler `report` method only on sessions
without a profile.

Stop and drain the worker before calling `forget_session`. Successful
retirement removes its profile, references and work together. It preserves
the person's recent folders.

## Give agents plugin controls

The [Checkout example](../../examples/vroom/plugin-sources/main.v) gives a worker permission to list the product catalog. Its switch request is denied, and reopening the product shows the same settings. An agent never receives a person’s owner view.

### Bind the session

Call `hashish.open_vroom_agent_control(root, worker, runtime)` on the trusted server. Use a private absolute product root. Bind the worker to a product ID, stable session ID, authenticated principal digest, positive worker lease and server start time in Unix milliseconds. Change the lease when the worker is replaced. Keep the same start time when only a plugin reloads.

Call `agent.call(conversation, request, tool, text)` with the durable conversation and call IDs from the host. IDs are at most 128 ASCII letters, digits, dots, underscores or hyphens. Use a unique call ID per session and reuse it on recovery. The model supplies only a registered tool name and its JSON arguments. Keep the host bindings out of the prompt.

The runtime supplies the following callbacks and settings.

| Field | Responsibility |
| --- | --- |
| `authorize` | Resolve the authenticated worker and conversation. Check the product, session, principal and lease, device Work role, broker approval and effective tool switch. Return the current positive grant generation. Change it when access changes. Only a primary conversation can restart a server. |
| `clock` | Return the current Unix time in milliseconds. A regressing clock cannot confirm a restart. |
| `base` | Handle only the operations below. Recheck the lease, grant, operation, product and any expected revision at the point of mutation. Return bounded public projections. Bind acknowledgements to the receipt in the invocation. |
| `review` | Resolve a source to an independently approved manifest and artifact using the [publication rules](#publish-reviewed-plugins). Deny when no review exists. An agent creating a folder does not authorize its installation. |
| `workspace` and `protected` | Use host-selected roots for new plugins. Leave the workspace empty to disable authoring. |
| `catalog_only` | Use the saved catalog for listing and switching. Skip runtime rollout. Apply, restart and page errors are unavailable in this mode. Saved changes may still await activation. |

These callbacks are synchronous. Grant lookup can run while a database writer holds a lock. Avoid reentering the service from a callback.

### Connect the runtime

Use the names from `hashish.vroom_control_tool_names()`. The prefix is `pi__control__plugins__`. All 13 tools require Work on the device. The [V adapter](../../hashish/internal/roomplugins/agent_bridge_test.v) illustrates the test exchange. It is restricted to local fixtures.

| Tools | Runtime behavior |
| --- | --- |
| `list`, `switch` | Read a [snapshot](#provide-a-live-plugin-base). Apply the switch atomically against its revision. The worker checks locks, required dependencies and the returned states. It reports a saved, undelivered change as `owed`. |
| `apply` | Read the current snapshot, then call `apply` with its revision. Return `record` and `steps` with reloaded hosts and their added, changed and removed plugins. The next snapshot must show the same record with a higher sequence. Return only `{"kind":"released"}` when the serving object was replaced. An unknown transport error cannot substitute for release. |
| `errors` | Supply `pageErrors.errors` in arrival order and `pageErrors.dropped` on the authorized snapshot. The tool returns the newest 20 per plugin, optionally filtered by declared name. Page text is untrusted user content. |
| `config` | Return a file display with `checked`, `files`, layers, leaves and entry statuses. The worker projects a leaf to its path and presence. Only a boolean lock at `/kinds/<name>/lock` in pi.json can expose its value. MCP reports omit server values, headers, URLs and entry text. Keep actual secrets in the system keystore. |
| `sources`, `install`, `remove`, `retry`, `update`, `check_updates` | Use the reviewed product catalog. For an installed source or a change, a live host also receives `rollout`. Return `kind` equal to `applied`, the matching `receipt` and the public apply record or null. Unconfirmed rollout remains pending. |
| `new` | Publish a [V counter starter](../../hashish/internal/roomplugins/agent_starter.v) into a new private directory. The 14 files include a manifest, worker, text view, tests and build notes. Installation is reviewed separately. The folder survives a refusal. |
| `restart` | Return `{"kind":"ready","supervised":true}` from `startCheck` only when safe. For policy and build refusals supply `kind`, `supervised` and public `problems`. A restart is submitted once. The supervisor must retain the receipt and the originating process time. |

### Recover a call

A result has `status`, a structured JSON `body` and display `lines`. Render an individual apply or restart with `hashish.render_vroom_control_activity(key, tool, result)`. Use a distinct plan ID as the DOM key. Bind `data-open-plugins` to the authorized Plugins route.

- For `ok` and `error`, store the actual result in the session transcript. A failed build still returns its record. A replaced apply says `replaced` and directs the reader to the owner’s record.
- For `interrupted`, inspect the current state. The call may have committed. Never assign a fresh ID automatically.
- For a `waiting` restart, resume with the same call ID, arguments, principal and grant. The same server can only wait or time out. A new worker on a later server asks `howStarted` for the matching `receipt`, `from`, `started`, `failedStarts` and public `log`. The new server must have started within two minutes of the request. A late poll can still confirm a timely start. A confirmed replay cannot trigger another restart.

Keep `.hashstack/plugin-agent.sqlite` and `.hashstack/plugin-agent.initialized` together in a consistent backup. The database records digests, phase and timestamps. It stores no arguments or transcript bodies. A missing, empty or damaged database with a marker blocks changes. Restore the pair before resuming. Losing both files removes local replay protection, so reconcile outstanding calls before recreating a product root. See [the recovery checks](plugin-testing.md#replay-agent-controls).

## Manage plugins as an owner

The [Checkout example](../../examples/vroom/plugin-sources/main.v) opens `host.owner_panel()` on a reviewed product catalog. A worker cannot hold the panel. Turning off Base would affect Review, so the panel asks the owner to include Review. Selecting both saves the new settings in one transaction. Another owner sees both after reopening the product.

The catalog adapter records switch intent. It returns `owed` until a runtime can confirm delivery. It supplies no process supervisor, file grants or executable plugin commands. For a running host, open `hashish.open_vroom_plugin_panel(root, principal, owner, base)` with a trusted documentation root, the authenticated owner's principal digest, a current grant callback and a [runtime adapter](#provide-a-live-plugin-base). Create a separate panel for each product and authenticated owner. Use a new grant generation on reauthorization. A grant change invalidates every old holder.

1. Bind `panel.hold(kind, principal)` to the authenticated caller. The panel accepts only a person with the bound owner's digest. Keep this binding on the server. Call `release()` on disconnect and `panel.close()` at sign-out.
2. Use `watch(name, true)` for `plugins`, `problems`, `failing` or `pageErrors`. Watchers share the live view. `panel.interests()` gives the base subscription counts and excludes the independent source service. Set the watch to `false` to detach it. The last release resets the shared window and drops cached state.
3. `poll()` returns complete values for changed members. An unchanged poll returns `{}`. Lists start at 200 plugin folders. Use `more()` to extend the shared window. The status and the pending change count cover all discovered folders. Reacquire after a lost delivery.
4. Send `call("plugin-list", "{}")` or `call("changes", "{}")` to inspect the current selection. `details`, `file` and `topics` use the exact `plugin` and `root` from a listed row. Only the host may set its relative `location`. Omit that field to withhold access to files. Supported files are `readme`, `changelog` and a listed `topic`. Topics are sorted and returned 500 at a time. Set `after` to `null` or the previous page's final topic.
5. Use `switch` for structured outcomes, or `plugin-switch` for command output. A request such as `{"plugins":["team.base","team.review"],"on":false}` acts on the group. For an optional dependency suggestion, `"others":"leave"` selects only the named plugins. It cannot override locks or mandatory dependencies. Inspect `bindings()` for the current command names and missing registry diagnostics. Dispatch still requires approval through the capability broker.
6. Use `apply` with `{}` to apply changes. The reply sequence must match the new `lastApply`. After an uncertain mutation reopen the panel and inspect the record before making another change. Never automatically replay the request.
7. A supervised restart has two steps. The transport calls `prepare_restart()` and retains its ticket privately. Send `{}` to the owner, then call `finish_restart(ticket, sent)` on the same holder. Set `sent` to false if the reply was lost. A failed preflight, revoked grant, released holder or reused receipt prevents the restart.

Use `hashish.vroom_control_card(tool, status, args, count, place)` for transcript descriptions. Supply an authorized projection of the arguments, the installed tool name, a positive count and `first` or `later`. It returns message keys, parameters, a grouping flag and a summary. The formatter omits private paths and malformed sources. It cannot run the tool.

### Provide a live plugin base

The callback receives an operation, JSON object and issuing grant. It runs synchronously under the panel lock. Never call the same panel from a callback. Keep filesystem paths, credentials, service controls and identity resolution behind the trusted adapter. The [V bridge](../../hashish/internal/roomplugins/owner_bridge_test.v) demonstrates the exchange with test data.

| Operation | Adapter responsibility |
| --- | --- |
| `recordBases` | Start observing the baseline on first hold. Return `{}`. |
| `snapshot` | Return a consistent, authorized JSON object with a nondecreasing integer `revision`, `supervised` and `discovery.plugins`. Include marks, failures, applied identities, switch projection, policy, page errors, owed changes and the last apply record when available. Each row needs an opaque plugin and root, a verdict, a manifest or null and the effective switch. Only supply a prior claim for a uniquely identified refused folder. |
| `switch` | Recheck grant, expected revision and policy at commit. Apply the entire selection atomically. Return a refusal or an outcome with `switched` and `record`. The next snapshot must show the committed selection. |
| `apply` | Recheck grant and revision. Return `{"seq":1}` with the actual new sequence, visible immediately in `lastApply`. |
| `startCheck` | Return `{"kind":"ready"}` or a `policy` or `unbuilt` result with public `problems`. |
| `restart` | Recheck authority and current start safety at execution. Request one supervised restart. No command or executable comes from the caller. |

Snapshots are bounded to 1 MiB and 1,024 folders. The active holder limit is 256. The [test guide](plugin-testing.md#replay-owner-controls) describes the boundaries of the pinned reproduction.

## Publish reviewed plugins

The [Checkout example](../../examples/vroom/plugin-sources/main.v) installs a plugin and enables its approved dependency in a single transaction. A second product owner reopens the catalog and sees the result.

Open `hashish.open_vroom_source_host(root, product, principal, started, owner, clock, review)` for an authorized owner. Use an existing absolute private directory, product ID, authenticated principal digest and the same grant and time callbacks as the [source controller](#manage-plugin-sources). Close the host on sign-out. All three callbacks run synchronously and must never reenter the host.

The host calls `review(request, target)` with a normalized source and an optional exact artifact as canonical JSON. Return `hashish.VroomSourceReview` from an independent approval record. Use a directory relative to the private root and the approved `sha256:` digest of the exact `plugin.json` bytes. Leave `artifact` empty for directories. For a locally prepared Git or npm copy, supply the approved artifact JSON. Set `required` for a mandatory plugin. Restrict the resolver to the product and principal. Do not accept digests, approval fields or executable code from the command. Keep credentials in the system keystore and supply only public manifest metadata.

- Send `plugin-look-up` with `{"source":"./review"}` to `call`. With the returned ticket, use `plugin-install` and `{"kind":"ticket","ticket":"…","turnOn":["team.base"]}`. Only offered dependencies can be selected. Changed dependencies or source bytes can invalidate the preview.
- Use `plugin-sources`, `plugin-check-updates`, `plugin-update`, `plugin-retry`, `plugin-cancel` and `plugin-remove` for source operations. Use `switch` with `{"plugins":["team.review"],"on":false}` to change an optional plugin. Mandatory plugins and their required dependencies must stay enabled.
- Read `status()` after a change. A lost response can mean the transaction already committed. Reopen with a fresh grant and inspect the product before attempting another action.
- To create a V starter, pass trusted workspace and protected paths to `create_plugin(workspace, protected, text)`. The workspace must be inside the private root or equal to it. Pass absolute protected paths for every additional owner and source root, including inactive ones. A request such as `{"name":"team.polls","folder":"~/polls","description":"Review a poll"}` resolves `~/` against that workspace. Creation requires a private existing parent and a new destination. Vroom writes `plugin.json` and `server.v` and tries installation once. Review the files if installation is refused or its reply is lost. An interrupted filesystem operation can leave private staging data for inspection.

The product inventory in `.hashstack/source-publications.sqlite` is shared across authorized owners. Check results in `.hashstack/source-checks.sqlite` remain personal. The publication host accepts one manifest per approved directory. It records catalog changes only. Fetching remote sources, reviewing executable bytes, loading workers and coordinating a service rollout are separate host operations. See the [replay and failure checks](plugin-testing.md#replay-plugin-publication).

## Manage plugin sources

A [V example](../../examples/vroom/source-control/main.v) checks a package, reopens a private controller and refuses to replace a newer revision. It uses a synthetic owner and a local test inventory.

Call `hashish.open_vroom_source_control(root, product, principal, started, owner, clock)` from a trusted host. Use a private state directory, the product ID and the authenticated principal digest. Supply the server start time in epoch milliseconds. The synchronous `owner` callback returns the current positive grant generation or zero on revocation. A new grant must have a new generation. The clock returns nondecreasing epoch milliseconds. Neither callback may call back into the controller.

1. Send each complete, authorized inventory to `observe`. During startup use `{"kind":"starting"}`. A ready snapshot contains `sources`, `plugins` and an optional policy override for automatic checks. Supply only public metadata and sanitized diagnostics. Keep credentials in the system keystore.
2. Route authorized commands through `call`. It accepts `list`, `lookUp`, `cancel`, `install`, `add`, `removeSource`, `update`, `retrySource`, `checkUpdates` and `setAutomatic`. Pass a JSON object and keep the returned task ID private to the caller. Run `tick` when the inventory becomes ready and on the host timer. A server restart can trigger a check. A plugin reload keeps the server start time.
3. The trusted adapter calls `pull` immediately before dispatch. Give the base each `request`, `stage`, `check`, `submit` or `switch`. Return a JSON object once with `settle` using the work ID and the same controller, or use `failed` for a lost callback. Only the base resolves paths and executes a publication. It must check authorization, source identity, policy and revision atomically when committing. Never retry an uncertain submission blindly.
4. Handle `discard` locally. The base owns cleanup after it receives a submission. Deliver only the matching `answer` or `invalid` to the caller. On disconnection use `abandon(task)`. On shutdown call `close()`, drain disposal work and route late staging results back for disposal. Expired or replaced lookup tickets cannot be reused.
5. Read `status()` for the current view. Use `hashish.vroom_control_answer(kind, text, restart, labels)` to format already authorized JSON. Use `list` for a status object, `apply` for an apply record, `change` for a source result or `restart` for a failure history. The answer contains lines and a failure flag.

The controller stores the automatic setting and completed checks in `.hashstack/source-checks.sqlite`, scoped by product and principal. A competing write or a damaged store fails the operation. Reopen against a fresh authorized inventory before continuing. Previews, copied packages and in-flight operations remain outside the store. See [how to replay the checks](plugin-testing.md#replay-plugin-source-changes).

## Rotate product credentials

Create a server-only `vroom_secrets(root, product, principal, policy)!` host for a trusted, absolute product root and the authenticated principal digest. The platform keychain must be available. The host accepts a synchronous policy lookup of the operation and item ID. Return zero to deny and a fresh positive generation for each new grant. The lookup can run under a storage lock. It must never call back into the vault.

| Access | Operations | Scope |
| --- | --- | --- |
| Provisioning | `initialize` | Explicit setup, including recovery of a first provisioning attempt |
| Authorized service | `put`, `get`, `replace`, `remove`, `keepOnly` | Exact product item, token and signed-in principal |
| Owner settings | `position`, `inventory`, `change` | Product and principal. An inventory grant gives no permission to read a value. |
| Trusted recovery | `seal`, `unseal` | A sealed value for the same host scope |
| Internal rotation controls | `prepare`, `switch`, `cancel`, `finish` | Privileged host maintenance only |

Pass the token returned by `put` to `with_secret(thing, token, use)!`. The callback borrows the bytes and the host clears them on return or error. Clear caller-owned input buffers after use. Never put credentials in product data, model prompts or tracing. Keep this host out of pages and worker interfaces. `keep_only(thing, tokens)!` removes superseded values. An empty list removes all values of that item.

For owner changes, present the current position for confirmation. Pass that exact position back with the confirmed action. The example assumes the owner has already confirmed rotation of the displayed primary.

```v
confirmed := vault.position()!
if confirmed.kind == 'idle' {
    vault.change(confirmed, 'start')!
}
```

An interrupted action leaves the position at `preparing` or `transferring`. Read it again after reconnecting. Offer `resume` at either stage and `cancel` only during preparation. On `pi.secrets.vault-changed`, refresh the view and obtain a new decision. Prevent duplicate submissions while waiting. Use `saved_things()!` to show one identifier per item without fetching secrets. See [verification and scope](quality.md#secrets-and-vault-rotation).

## Track bundled behavior

[Commands](quality.md#command-preferences-and-recovery) supports personal keys, shared file layers, owner diagnostics and argument-aware dispatch. See the [registry API](plugin-registries.md#store-and-dispatch-keys) and [dashboard editor](dashboard.md#personal-dashboard-shortcuts). The [replay inventory](bundled-replay.md) tracks individual source files separately from full plugin acceptance.

The [provider, transcript and Coding replays](quality.md#provider-transcript-and-coding-replays) compare refresh authorization, card notifications and resolved message links with Pi. Each observer belongs to one authorized session. Destroy it when access changes. The cache worker uses only caller-supplied timers and snapshots. It makes no provider requests on its own.

Use a signed-in `VroomFileHold` for [file suggestions](quality.md#file-suggestions). Machine Use must be current for the hold, the lookup and any link target. A read-only file grant still permits an authorized read. The [workspace example](../../examples/vroom/workspace/main.v) limits discovery to the review folder.

```v
current := hold.suggest_files('./rel', folder: '/review')!
related := hold.suggest_files('release', folder: '/review', other: true, hint: 'Billing')!
```

Use each workspace's own hold. Combine rows by `key` and preserve `score`. A nonempty `continuation` replaces the current query when a folder is selected. Otherwise use `subject` and `label` for the mention. Keep `partial` visible when a listing hits a bound. Opening the result or sending it to a model needs a fresh authorization check.

The [file navigation comparison](quality.md#file-navigation) checks file and folder destinations, workspace search scopes and POSIX and Windows completion. The [Files server comparison](quality.md#files-server) exercises short-lived links, mounted folders, role changes, attachment slots and byte responses. The [transfer comparison](quality.md#file-transfers) adds staged writes, cancellation, ordered replacements, change notification and share links. [Lifecycle uploads](quality.md#lifecycle-uploads) run in the signed-in browser with revision checks and a durable manifest. The native Files host supports lazy drag downloads. Live machine-file transfers from the browser, remote deployments and other plugin workflows keep 06.13 open.

The [control comparison](quality.md#page-plugins-and-failure-recovery) adds the 13 tool names and the page error summaries. Use `hashish.vroom_control_tool_names()` for discovery. Format an already authorized selection with `hashish.vroom_page_error_lines(rows, dropped)` or `hashish.vroom_applied_errors_line(rows)`. Empty results produce a short empty-state message for the list and no line for an apply. These [formatters](../../hashish/page_errors_test.v) take public fields only. The caller still needs to enforce access to the data and approval for each operation. The [test host](plugin-testing.md#mount-a-reviewed-page-plugin) exercises owner and reader behavior over local Chord.

The [Things list and menu comparison](quality.md#workspace-item-lists-and-the-new-menu) covers all 68 workspace list callbacks, 11 override cases, 16 New menu cases and four origin labels. The [case inventory](item-coverage.md) includes invitation cleanup, live party labels and group membership. The comparison uses a component stand-in for labels. Browser behavior remains separate.

The [Harness creation comparison](quality.md#creation-policies-and-agent-tools) covers eight callbacks for creating items and workspaces and locating visible defaults. Agents inherit access through the parent. A private workspace requires Admin there. The [inventory](creation-coverage.md) tracks the separate core tests for declarations, policies, writes and interrupted work.

The [request comparisons](request-coverage.md) cover all 119 callbacks in the eleven core Things request test files. V checks resolution, signed questions, trusted raises, replies, recovery, schema registration, upgrades, inbox privacy, worker requests, session delivery, [temporary access approvals](quality.md#elevation-requests) and [Make requests](quality.md#make-requests). The browser interface and production plugin integrations need independent checks.

The [workspace comparison](quality.md#workspace-rights-and-navigation) covers the core Things rules used by permission and navigation controls. The test host checks protected items, changes to a person's role, and the path to a workspace shared with a group or agent. These are tests of the shared service. Each bundled plugin still needs its own integration and recovery checks. The [archive and creation checks](quality.md#workspace-archive-and-creation) also cover a delayed completion hook, a stale removal request and menu updates when a kind appears or disappears. [Child subscriptions](quality.md#workspace-observers) cover live facts, collection and attachment lifetimes. These service checks leave browser rendering and per-plugin recovery open.

The [workspace settings replay](quality.md#workspace-defaults-marks-and-facts) exercises the core Things store behind home and workspace selection, personal marks and summary changes. It covers 48 pinned callbacks, including all 21 row fact cases. A [separate V test](../../hashish/testing/fact_views_test.v) exercises the publisher, live views, access changes and creation hooks. The bundled plugin inventory tracks plugin-specific checks separately.

The [session grant replay](quality.md#session-grants-and-recovery) covers both core Things elevation suites. It checks signed-in views, changes to group access, workspace moves and cleanup on restart. These callbacks exercise the test host. Production session pages, approval requests and the other bundled actions still require separate checks.

The [Things Share replay](quality.md#people-and-workspace-access) runs the four original role table tests. The V directory checks access changes across group membership, owner changes, private workspaces, expiry and restart. The [group and roster checks](quality.md#group-management-and-roster-recovery) cover all 23 Pi Group callbacks on a test host, including worker actions, access changes and member row reuse. Separate tests cover recovery after a provider disconnect. [Workspace invitation tests](quality.md#workspace-invitations-and-source-cleanup) cover revocation and provider removal. [Item roles and recovery](quality.md#item-roles-and-recovery) cover targeted invitations, child permissions, session-worker revocation, directory reload and subtree recovery. The full browser page, delegated identities, and plugin-specific actions still need integration checks.

The [model worker](quality.md#typed-model-worker) and [settings](quality.md#model-tool-settings) comparisons run the 16 original tests across all four model-tools test files. The V checks also cover an interrupted generation, a provider grant changed during dispatch and a panel closed before commit. Local adapters stand in for Pi services. Live account and dashboard integration remain open.

The [Git replay](quality.md#git-review) runs all 18 tests from the four pinned files. Seven use disposable repositories on both backends. The remaining tests cover parsing, messages and folder grouping. It checks selection by depth, edits under candidate folders, single-child chains and names that share a prefix. Native integration tests also exercise changed permissions and a branch moving during review.

The [backup transfer replay](quality.md#worker-backup-streams) runs all five Pi worker and streaming tests, then compares the upload server on 19 cases. A [V example](../../examples/vroom/backup-stream/main.v) exercises the signed-in test host with a temporary encrypted folder. Scheduled uploads, worker status reports, target maintenance, live Radius recovery and full account restore still need coverage.

The [built-in provider replay](quality.md#model-provider-deployments) compares three Pi profiles over signed-in Chord. It covers worker authorization, reader visibility, maker controls and outsider refusal with a synthetic account. The [picker](quality.md#model-picker) checks provider grouping, row reuse and model ranking. The [render replay](quality.md#page-rendering) compares the visible model keys as a fourth provider joins. The [model list test](quality.md#ordered-model-recovery) also verifies the first successful value after a failure. See the [deployment guide](plugin-testing.md#deploy-a-provider-for-a-test) for the host callbacks.

The [bundled plugin index](bundled-replay.md) lists direct comparisons and upstream test counts for each plugin. Before counting a plugin as verified, replay the actual operation, refusal and recovery against the pinned implementation. A settings transition alone cannot establish the behavior of an enabled plugin.

The [vault replay](quality.md#native-vault-custody) covers the pinned Keychain callbacks and a real Linux Secret Service round trip including competing provisions and fresh process reads.

The [runner worker replay](quality.md#worker-idle-time) exercises both original cases in `runner/test/worker.test.ts`. V keeps the worker alive while a real tool call is in progress or an object lingers. The [local runner](../../scripts/vroom-runner-conformance.mjs) also covers crash, retry, rollout and stop sequences. The [storage replay](quality.md#worker-storage-cancellation) checks five original process suite callbacks plus cancellation after the removal begins. The [process replay](quality.md#worker-process-recovery) adds 101 outcomes from Pi’s process owner. Six [held-session tests](quality.md#held-session-recovery) from the third runner test file exercise route suspension, repeated loss and recovery across a rollout. More process, plugin update and end-to-end scenarios remain.

The [personal preferences replay](quality.md#personal-preference-synchronization) connects the [server and storage cases](../../hashish/internal/roomplugins/personal_conformance_test.v) to [native choice handling](../../hashish/preference_choice_test.v) and [authorized socket traffic](../../hashish/testing/personal_test.v). Both original test files run against adapters. V also replays the three page registries and the preference hook. The [WebAssembly fixture](plugin-testing.md#compile-a-web-fixture) replays both viewport types in Chromium.

| Pinned preference suite | Action | Refusal | Recovery |
| --- | --- | --- | --- |
| [Service](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/preferences/test/preferences.test.ts) | Read defaults and share validated writes across sign-ins for one person | Reject invalid declarations, values and stale writers | Reopen SQLite, reinstate a withdrawn declaration and read a migrated value |
| [Choice row](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/preferences/test/choice.test.tsx) | Pick again while a save is pending, including a return to the displayed option | Ignore an older refusal after a newer result and show only the latest failure | Clear the refusal on the next pick and reject a late completion in a fresh page |

The [V browser test](../../test/integration/browser_sessions/choices.v) drives a synthetic row with controlled replies. It checks each result against the pinned trace. The [service test](../../hashish/internal/roomplugins/personal_conformance_test.v) uses the V store. Running the complete production plugin host with all page integrations remains separate.

## Update a native plugin

Use this option when several Vrooms need the same version of one approved plugin. The embedding V application controls updates. The product settings switches above do not install or start executables.

For example, the release and security review rooms can share a Billing plugin. The host supplies the signed-in principal, product root, room UUIDs, two reviewed [worker specifications](workers.md#run-an-approved-v-plugin) and a permission lookup. The [executable example](../../test/integration/rollout_host/main.v) uses synthetic grants.

```v
base := hashish.vroom_server_base()
origin := hashish.VroomPluginOrigin{
    source: 'git:git.example.test/org/release'
    allow:  ['git:git.example.test/org/*']
}
rooms := [release_room, security_room]
host := hashish.open_vroom_plugin_host(root, scratch, principal, 'billing',
    rooms, origin, current, expiry)!
defer { host.close() }
reviewed := host.revision()
report := host.call(release_room, 'check', 'billing')!
// After the operator installs and approves the replacement
change := base.apply(host, reviewed, replacement)!
```

Capture `base` once when the server starts. The result gives the active `revision`, whether workers `reloaded` and whether the native server image has changed (`restart_needed`). An image change leaves the server running. Code upgrades require the approved native host API. The CLI reloads dashboard switches only.

### Trust and permissions

A trusted installer supplies the origin and executable digest. Use one canonical key per installation. An origin is an assertion by the installer. It cannot establish who published a binary. The host never downloads, resolves or runs a source key. Protect the [installation and staging directories](workers.md#keep-one-build-until-restart) and use only reviewed programs. These processes have the operating system permissions of the running account.

| Key | Matching rule |
| --- | --- |
| `npm:@org/release` | An unscoped pattern matches only unscoped packages. Use `npm:@org/*` for a specific scope. |
| `git:git.example.test:8443/org/release` | Match the complete host, each case-sensitive path segment and any specified port. An omitted port in a pattern allows any port. |
| `dir:` and an absolute local folder | Match that existing directory or a descendant on a component boundary. Use canonical local paths without symlinks. |

Use an explicit allowlist in production. An empty list rejects all origins. Without a list, valid Git and npm keys pass this filter and `own_folders` controls directory keys. A malformed rule rejects the whole list. Keys are limited to 1,024 bytes and lists to 64 rules. An asterisk matches within a single package or path segment. The host accepts a restricted ASCII syntax for package and Git keys. It rejects credentials, URLs, versions and traversal segments.

Approve `hashish.vroom_plugin_host_binding(origin, principal, product, room, spec)!` for each room and specification. The binding includes the origin, identity, address, plugin name, digest, ordered methods and timeout. A direct worker grant or a grant for another origin cannot substitute. The server callback receives principal, product, room, plugin name, binding and method. Return an exclusive Unix deadline in seconds, or zero to deny. The empty method checks the plugin itself. Each call checks the requested method too. Keep the lookup bounded, thread-safe and safe to repeat. To withdraw access, revoke the grants. To change the origin policy, close the host and open one with the revised policy.

### Update and recovery

- Open one to eight distinct rooms for one principal, product and plugin. The host checks the entire group before taking any room lock. Revision 1 means the initial workers passed their startup checks.
- Calls in separate rooms can overlap. A second call in a busy room, a stale revision, a call during an update or an update during a call fails immediately. There is no implicit queue or replay.
- The host stages the new image and checks the method list and readiness of each worker. It checks grants again and uses the earliest deadline across existing and renewed grants. Only then can all rooms move to a single new revision. The old processes exit before the update returns.
- A failed replacement leaves the revision and previous routes intact. Correct the installation or grants and retry explicitly. An identical healthy version rechecks access and keeps its processes. After a worker exits, reapplying the approved version rebuilds the group from the installed bytes. A failed call may have had effects. Check the record before resubmitting.
- Closing suppresses pending replies and prevents further updates. The last operation releases the addresses after child cleanup. A failed update never restores revoked access. Failures return `Private Vroom plugin unavailable`.

The revision is local to the host lifetime. Choose an approved version again after restart. During staging, old and new processes coexist briefly. Keep startup free of external side effects. Discarding staged workers cannot undo such effects. This API coordinates a single worker plugin in one host. It does not coordinate separate hosts or load web or server plugins.

See [reproduction commands and timings](quality.md#multi-room-plugin-updates).
