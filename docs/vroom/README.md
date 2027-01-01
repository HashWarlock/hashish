# Vroom

[Acceptance matrix](acceptance.md) · [Source comparisons](comparisons.md) · [Bundled plugins](bundled-replay.md) · [Measurements](quality.md) · [Local execution](environments.md) · [Subagents](subagents.md) · [Coding projects](coding.md) · [Plugin registries](plugin-registries.md) · [Testing plugins](plugin-testing.md)

Vroom is a shared workspace inside one Hashish product. Start it from My Map, discuss a business outcome, pin specific catalog revisions and build a bounded context packet for the next decision. Everyone with room read access on that product can see the transcript. Treat room content as shared business data.

The V executable owns authorization, persistence, replay, context selection, task execution and metrics. It serves an embedded HTML, CSS and JavaScript interface over loopback. It runs without a Pi checkout, Node server or model key. This is an initial port. [Compare the implemented behavior with Roam, Durable and Chord](parity.md).

To open the same workspace in another browser on this computer, use [Preferences → Pair browser](../authentication.md#pair-another-browser). Keep the one-time link private.

For a Workers integration, [build and test Durable Object storage locally](cloudflare.md). The adapter runs independently of the local dashboard.

For a custom desktop application, [connect a native host](bridge.md) to restore a product view after a browser crash and relay an authorized session. Remote access starts off.

To keep the local map open after closing your shell, run `hashish vroom start`. See [background service commands](workers.md#background-service) for status, restart and shutdown. Use `hashish vroom config` to inspect [plugin switches](plugins.md#configure-plugin-switches) and `hashish vroom apply` to reload them on the running server.

Open [Lifecycle files](files.md) in any Vroom to store product work from planning through retirement. Share individual versions by reference or [review selected Markdown passages](files.md#review-a-markdown-file) in the conversation.

In an idle room or on its dashboard tile, type [`/compact`](summaries.md#review-from-chat) to review older messages. You can add a focus for a private draft. Only an explicit approval sends text to a provider.

Use the [personal dashboard](dashboard.md) to pin products, rooms and metrics. Navigate or rearrange tiles with arrow keys, typed commands and optional voice input. In a Vroom with model access, type `/tools` to [find approved tools and review your selection](tool-search.md).

For providers with a reviewed context budget, **Ask model** [checks the room and proposed prompt](summaries.md#check-context-before-sending) before sending. A warning lets you review older messages or continue. Above the blocking threshold, shorten the prompt or save a reviewed summary first. With an approved provider you can also [summarize and send](summaries.md#summarize-and-send). This option shares the unedited model summary and can incur two model charges.

If the provider still rejects a prompt for exceeding its context limit, [review a one-time recovery](summaries.md#recover-a-rejected-prompt). An eligible task can resume without posting your question twice. The summary is visible to product readers.

[Run an approved V plugin](workers.md#run-an-approved-v-plugin) in a private child process. The [Notes example](../../examples/vroom/plugin) reads the release status and reason under separate permissions.

[Connect external MCP tools](mcp-catalog.md) in a private V host over approved HTTP or stdio connections. Review each tool's schema, search the current list and withdraw access between turns.

Use [private turn telemetry](durable-telemetry.md#private-turns) to follow a generation through recovery. Use [telemetry links](telemetry-link.md) for private V host integration and [revision traces](telemetry-link.md#trace-a-revision-request) to inspect a call across product processes.

Open **Metrics** in a Vroom to review your model usage, task outcomes and latency. Use `hashish vroom telemetry` for a [private Chord batch](durable-telemetry.md#personal-phase-telemetry) of recent phase durations.

Press **Ctrl + K** or **Command + K** to [search messages](search.md) across readable products, jump to an exact entry or copy a reference.

In **Browse messages**, choose **Export transcript** to [save a fixed revision as a Pi Durable JSONL file](portable.md). Anyone who can open the downloaded file can read the messages.

[Try a live handoff](registries.md) between the Billing and Platform teams. Watch the release decision change when both checks pass.

[Resume a Billing check](jobs.md) after a restart. A second host reads the saved result and runs only the final handler.

For live text from a job, [attach a tool output observer](tool-output.md).

For applications exchanging SQLite files with Pi Chord, use the [schema 4 document adapter](persistence.md). It keeps the original record IDs, revisions and outbox.

[Run a two-record release review](documents.md) to see what stays visible during an edit, after cancellation and after reopening.

[Replay a Durable session with Chord](chord-store.md) to check that an empty replica recovers the same decisions, indexes and retired documents as the source. To continue from the retained history, [restore the archive](chord-store.md#restore-a-session) under a new name.

[Open a private Pi SQLite database](sqlite.md) to read, migrate or append changes with V. For an existing Pi Durable journal, [inspect or recover its JSONL files](jsonl-recovery.md) offline. [Query a record, page through results or commit changes to a new copy](jsonl-queries.md). [Work interactively in memory](memory.md) to preview changes and optionally publish the reviewed result. The original stays unchanged. To append records, refresh readers and recover in place, [open a private local journal](live-store.md).

## Launch from a product

1. [Build the CLI](../../README.md#inspect-a-workflow-offline) and [configure sign-in](../authentication.md). Run `hashish login`. The bundled registries grant access to no principals by default.
2. Bind the verified principal to an approved direct agent such as `mapper` in the product policy. Review the grants and run `hashish review` for that product. Configure the trusted launcher with `HASHSTACK_AGENT` and the reviewed `HASHSTACK_POLICY_SHA256`. Changing grants requires a new review and digest. The [Dispatch registry](../../examples/harness/dispatch.json) demonstrates the skills.
3. Run `hashish vroom` in the product directory. The existing `hashish map` command opens the same app. Open the private loopback URL printed by the launcher on that computer. Keep the fragment private. Each collaborator signs in separately. Use a shared, SQLite-compatible product directory for a shared transcript. To resume eligible queued tasks when you open a room, [enable the browser supervisor](workers.md#run-work-from-the-browser) with `HASHISH_VROOM_WORKERS=1` before launch.
4. Select a product on **My Map**, choose **New Vroom**, enter a title and select **Create Vroom**. To include more products, [configure the organization map](../map.md#add-products-to-the-canvas). Each product uses its own registry, approval and database.
5. Post a question or decision proposal. Select a catalog record and choose **Pin record**. A pinned chat or design space includes the catalog metadata. Vroom does not fetch private messages or remote design contents.
6. Choose **Build Vroom context** for the current product, fresh pins, related reviewed discussion, active rules and recent conversation. Check the stale and omission counts. Refresh changed pins explicitly. **Run context check** queues and executes the approved context skill against the selected record. **Metrics** shows operation timings and storage.
7. Return through **Vrooms** to reopen work. Use **Manage** to rename, fork, reset or archive. A reset starts a new working context and keeps the immutable transcript. Record formal outcomes as cases on the product. Messages alone cannot change policy or approve evidence.
8. In **Vrooms**, switch to **Room map** or paste a copied Vroom link in search. Open the destination room and select **Build handoff** to [attach exact references, select stage guidance and export a recipe](handoffs.md).

## Read and post

In the conversation, **Enter** inserts a newline. **Ctrl + Enter** or **⌘ + Enter** posts a shared message once. Completing a character with an input method, holding the shortcut and using other modifier combinations cannot trigger a post. **Ask model** is a separate action.

New replies follow the end of the conversation until you scroll up. A new answer can arrive while you read an earlier page or a search result. Select **Scroll to the end** to return to the latest entries and resume following. Use **Load earlier entries** and **Load later entries** for adjacent history. These controls keep the first visible message in place when the page grows. Reading positions within a page last for the current view. The separate unread indicator persists between sessions.

## Follow a conversation

With a non-archived room open, select **Follow room** to check for a teammate’s updates more frequently. Select it again to stop. The setting lasts only for this conversation in this tab. Two people can sign in separately on the same trusted product host. Each person needs their own approved access and private launcher link.

Vroom checks immediately and again two seconds after each completed check. A single authorized read asks for at most one entry after the displayed revision. A change prompts a fresh map and transcript read. This lets you catch up on multiple messages together and keeps your unsent message and selection in place. If you are looking at older messages, use **Scroll to the end** to return to the latest entry.

Checks pause while the tab is hidden, a dialog is open or a foreground operation is busy. Closing the room, opening its files, archiving it or losing access ends following. A failed check stops the faster updates and refreshes permissions. Normal map refreshes continue. Refresh and review any newer messages before resending a rejected draft.

Following uses the current host's product store. It cannot synchronize copies on other computers. From a terminal, [follow a room by revision](link.md) with automatic reconnect and a summary for each page.

For a separate local client, [connect to the signed-in map through its read-only relay](remote.md). Each client can follow one authorized room and check its current revision. The launcher keeps this endpoint off by default.

## Start a new context

In an idle Vroom, open **Manage** and choose **Reset context**. Write an optional **Continuation note** with the next decision, owner or open question. Choose **Reset context** to confirm. The note becomes the first user message and is shared with product readers. Leave it empty to start fresh. No model runs.

Both choices clear pinned records and the saved summary from the active context. Earlier messages remain in the transcript and search. Keep secrets out of the note. See [command examples and limits](../durable.md#reset-with-a-continuation-note).

## Room status

The room list, product map and dashboard show **Failed**, **Working** or **Unread**, in that order of priority. A new viewer starts without a badge. Once you have seen a final answer, another answer in the same room shows as unread until you view it. The read position advances to the newest answer you actually see. Reading an older page leaves newer answers unread. The tab must be visible and focused. Search results, background tabs, partial output and the message browser leave your position unchanged.

Read positions are personal. The canvas sends `vroom.seen` with the product, room ID and displayed answer revision. The host checks your signed-in identity, direct map and room grants and the committed response. It saves the highest valid position under `.hashstack/readmarks.sqlite`, separately from the shared history. The key combines a digest of the user and product with the room ID. Protect this file with the same OS permissions as other product data. It contains positions, without message bodies or credentials.

An inherited answer occupies local revision 1 in a fork. Your marks never transfer to a fork. Reset hides earlier answers and prevents acknowledging them from an old tab. A failure to save a mark leaves the conversation available. Refresh the room to retry. If your connection drops, Vroom remembers the highest answer shown in the current room and can save it when the connection returns. An unreadable private store displays “Read status unavailable.” The conversation stays open. The offline sample has no signed-in readers.

When you lose read access, Vroom removes the transcript and drafts. While you remain on the same page with access to the product, the tab keeps the signed-in viewer, product and room identifiers in memory. If access returns, the next background refresh can open a fresh transcript. Navigating away, using the page or changing accounts cancels this recovery. See the [reader checks](quality.md#transcript-reading).

Choose **[Queue follow-up](inbox.md#queue-a-follow-up)** on an active generation to ask another question using the preceding answer. The question waits through retries. Stopping a task withdraws the questions that depend on it.

Use [Summarize context](summaries.md) to replace earlier messages in future context packets with a shared note. Review the selected messages, write a note or [request a private model draft](summaries.md#request-a-private-draft), then edit and save the text you want to share. Recent messages stay in context and the original discussion remains searchable. [Inspect the task graph](task-graph.md#inspect-a-vroom-queue) to see work that must settle before a review.

Automatic draft retries require your consent for each request. Keep the panel open for another attempt or choose **Cancel retry** while waiting. If the connection drops, [recover the original request](summaries.md#recover-a-draft-request) to avoid starting a second draft.

## Terminal access

A native application can mount [live views](surfaces.md) for an authorized room. Run `.tools/v/v run examples/vroom/surfaces` to try a language change and a temporary product theme.

Try the [native terminal example](terminal.md#native-terminal-attachments) to query a sample Billing pipeline through a scoped Vroom attachment.

Run `hashish vroom tui` to [browse rooms with the keyboard](terminal.md#browse-interactively). Press **Enter** to open a message, **←** or **→** for earlier or later pages, and **R** to return to the latest messages. The reader follows new messages while you are at the end.

Run `hashish vroom terminal` to list recent rooms or `hashish vroom terminal <id>` to show the latest 20 messages as plain text. This [read-only view](terminal.md) works without a browser and leaves personal reading positions unchanged.

## CLI and broker

All entry points recheck identity, product, policy digest and grants. Use `--root` and `--policy` when working outside a product directory. These commands use the launcher's primary product.

```sh
hashish vroom create "Weekend handoffs"
hashish vroom list
hashish vroom show <id>
hashish vroom tasks <id>
hashish vroom plan-summary <id> <current-revision> <recent-tokens>
hashish vroom files <id> [revision]
hashish vroom file <id> plan/outcome.md [revision]
hashish vroom checkout <id> [revision]
hashish vroom search "dispatch approval"
hashish vroom tools <id>
hashish vroom history <id> "dispatch appro*" 42
hashish vroom write request.json
hashish vroom watch <id> <after-revision>
hashish vroom follow <id> <after-revision> [once]
hashish vroom link <id> <text|binary>[+deflate]
hashish vroom context <id> <current-revision>
hashish vroom context preview.json
hashish vroom handoff vroom-handoff.json
hashish vroom generate request.json
hashish vroom run <id> <task-id>
hashish vroom drain
hashish vroom worker
hashish vroom worker <id> [idle-seconds]
hashish vroom supervise [idle-seconds [recover]]
hashish vroom stats
```

Choose **Browse messages** in the room sidebar to read the current conversation in pages of 20. Earlier and Later stay at the revision you opened, so new replies cannot move your place. Close and reopen to see them. Select a message to return to its exact entry. The timeline also contains task events and prior history. See [message pages and the CLI](../durable.md#browse-messages).

See [request examples, retry semantics and task recovery](../durable.md). For live updates, use the [follow example and local link protocol](link.md). The link streams base64 frames. [A worker started with a room ID](workers.md) uses a local control pipe and reports state changes as JSON lines. [The supervisor](workers.md#supervise-several-rooms) can launch and manage several room workers on demand. The product-wide worker continues in the foreground. Other commands print JSON. In the bundled registries the native steps map to the following skills. Custom registries may use different skill names. Each must be a single approved native step. A direct `map.view` grant is required throughout.

| Skill | Required steps beyond its own | Behavior |
| --- | --- | --- |
| `vroom_read` | None | List summaries, inspect active tasks, read a transcript, list or read files, search messages and history or watch up to 100 local revisions after a cursor |
| `vroom_stats` | `vroom.read` | Show product storage, your action timings and [accepted responses and tokens by model](quality.md#personal-model-usage) |
| `vroom_write` | `vroom.read` | Edit room content or change files at a known revision. Checks require execution access. Saving a summary requires context access. A [private draft](summaries.md#optional-model-request) also requires run, generate and provider access |
| `vroom_context` | `vroom.read`, `context.build` | Resolve an exact room revision against the current authorized product view, plan a summary or preview pressure for an authorized model turn |
| `vroom_handoff` | `vroom.read`, `vroom.context`, `context.build` | Render selected references for one destination. Records and fields require `context.get` at the source |
| `vroom_run` | `vroom.read`, `vroom.write`, `vroom.context`, `context.build` | Claim or resume the requesting actor's check or authorized generation |
| `vroom_generate` (optional) | `vroom.run` and its prerequisites, plus a direct model provider grant | Record a prompt and queue one response. [Automatic summary placement](summaries.md#authorize-an-automatic-summary) requires a separate provider setting, reviewed selection and explicit consent |

Register the dotted tool names in `tools` and both `vroom.write` and `vroom.run` in `productManagement` when enabling writes and execution. Workflow-only principals cannot open the app. The broker disallows Vroom operations as workflow steps. A map-only reader receives no room summaries.

## Live response steps

Open a running generation on desktop or mobile. With a compatible worker, the person who submitted it can see **Thinking…** before the first public fragment. This indicator contains no reasoning text. A catalog request can show **Preparing tool** and the approved tool name while the worker supplies arguments. It has no controls and grants no permission to execute the tool.

The room shows ordinary preview text as untrusted output. The indicator and pending tool details remain private to the signed-in submitter and the active attempt. Each read rechecks the model, product policy, context and lease. Refresh the Vroom or [follow the conversation](#follow-a-conversation) to see new checkpoints. A fast response can arrive before the first preview.

A committed response replaces the preview once, even when a late task update still says it is running. A fork’s inherited response cannot hide a new task with the same ID. Cancellation and retry clear private activity. Previously released text can remain as an interrupted response.

For private integrations, see [provider transcript steps](provider-stream.md#present-the-live-answer). The [comparison and test instructions](quality.md#live-transcript-steps) cover both paths.

## Model replies

A native V host can [browse approved folders and send current file, image and Markdown references](files.md#native-workspace-files) through a scoped model callback. It can also [edit Markdown collaboratively and send private reviews to a session agent](files.md#live-markdown-reviews). The signed-in canvas continues to use reviewed lifecycle attachments.

Type `@` in **Ask model** or **Queue follow-up** to [find and attach up to four saved files](files.md#attach-files-to-a-prompt). Try `@plan/out`, select a result and choose **Preview files**. Vroom checks the selected revision and digest, then shows the untrusted text each file contributes. To inspect a saved version later, choose its path in **Vroom tasks**. Searches stay within the selected room.

Choose **Edit inline** to put saved file mentions between words. On desktop, **Enter** submits this form and **Shift + Enter** adds a line. On a phone, **Enter** adds a line and the submit button sends. On a selected follow-up, **Alt + Enter** queues it. To share a local text file, [drop it into the prompt](files.md#upload-a-lifecycle-file) and confirm its new lifecycle path. Saving makes it visible to product readers. Sending to the model still requires a preview.

[Create and fork private conversations](conversations.md) with saved agent settings and ordered hooks. [Search committed conversation history](search.md#private-session-search) as its worker or open an exact result as an authorized reader. [Read a private provider stream](provider-stream.md) and pass a completed answer to a turn. [Run a private model turn](turns.md) with parallel tools, handoffs, steering and a recoverable review hook. [Keep a summary](turn-summaries.md) when the conversation grows.

[Run dependent tasks](task-session.md) in a private V application. Park a release review, resume it from an approved event and inspect the result after a restart.

Choose **Now**, **Schedule** or **Hold** when you [submit a model prompt](signals.md). A scheduled prompt starts on the next authorized run after its due time. A held prompt needs your explicit release. Its optional deadline closes the hold without inference if it passes first.

Follow the [local model example](../../examples/vroom/README.md) to enable **Ask model**. Generation is disabled in the bundled policies. The example adds [scheduled recovery](../durable.md#model-retry-policy) for transient failures and interrupted streams. The provider is an approved V extension with a fixed local endpoint. The host supplies the authorized context and prompt. The worker receives no OAuth credential. Hashish checks the assembled context and model inputs for known credential fields, authorization headers, connection strings with user information and recognizable GitHub tokens. These checks are a safeguard. Keep credentials out of product documents and room text. All participants with read access can see accepted answers and any [streamed or interrupted previews](../durable.md#streaming-text). Generated text has no authority to call tools or change product facts.

To [choose a shared default provider](dashboard.md#choose-a-vroom-provider), select a Vroom panel on a signed-in dashboard and type `/model`. For a model with thinking options, try `model 2 medium`. Review the product, room, provider, model ID and effective level before typing `model confirm`. The [setting](../durable.md#shared-model-provider) is versioned with the room. You can still choose a different approved model for a new prompt. See the [two-model example](../../examples/vroom/README.md#choose-a-model-on-one-worker).

## Data boundaries

Product owners can manage [Radius group roles](../role-access.md#share-a-role-with-a-radius-group) for approved teammates. The map and Vroom recheck effective permissions on each protected request. The directory remains private to the owner.

- Product owners can [back up and restore shared Vrooms](portable.md#back-up-and-restore-a-workspace) using an encrypted folder archive or a Radius server. Restore requires a fresh store.
- [Chord](../chord.md) stores documents, history and retry receipts in the product's private `.hashstack/vroom.sqlite`. Use SQLite backups, protect file access and back up the lifecycle, discussion and audit stores with it. Room content is readable to anyone with direct database access.
- The [context builder](../../hashish/internal/vroom/context.v) defaults to 32,768 encoded JSON bytes. The broker accepts `budgetBytes` from 2,048 to 65,536. It reserves space for explicitly selected files and the reviewed summary, prioritizes rules and evidence, keeps a contiguous suffix of messages and reports omitted items. Room messages and reviewed comments retain their untrusted designation. A stale pin cannot silently select replacement evidence.
- The packet digest covers canonical content before adding `bytes` and `digest`. Rebuilding at the same room revision may produce a different digest after the catalog or approved discussion changes.
- A task stores the result digest and counts. Its lease stays internal. Reopen a room and resume an interrupted check as the same user and agent. For unattended recovery while signed in, run the foreground worker as that user and agent. It exits if a scan loses authorization.
- [Plugin settings](plugins.md) save private choices for search, context previews and Markdown reviews. The [offline tools](plugins.md#discover-plugins-and-preview-dependencies) inspect local and shared folders or the 44 bundled manifests without applying changes.
- [Quality and performance](quality.md) explains timing scope, regression checks and how to reproduce the measurements.
