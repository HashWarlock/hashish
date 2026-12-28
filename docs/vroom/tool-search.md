# Find approved tools in a Vroom

A private V host can reserve a tool for [calls inside a script](codemode.md). Discovery alone grants no call rights. For a child conversation, [delegate specific tools and code mode namespaces](subagents.md).

Use this feature to ask which approved read skill fits a task, what it accepts or how to prepare a request. Finding a tool does not run it. Select **Include selected tools for this prompt** to share your existing selection. To find tools on demand, use [prompt tool search](#let-the-model-find-a-tool). You can also [offer saved catalog tools alongside search](#use-saved-tools-with-search).

For tools on external servers, use the [private V catalog](mcp-catalog.md). The host filters server and tool grants before ranking. A search result names a candidate. Each call checks the listing and the current grant again.

## From chat

1. Select the room in **Dashboard**. On a phone, swipe to the room or type `panels` and then its number with a slash.
2. Type `/tools find timings`. Check the product, Vroom and revision. Type `tools confirm` to select matches or `tools cancel` to stop. Closing chat, changing panels or starting another command cancels a proposal.
3. Type `/tools` to see the selected names. Each search considers remaining candidates only. To remove the selection, type `tools clear` and confirm.
4. Type `open` on mobile. Choose **Ask model**, select **Include selected tools for this prompt** and check the names. For example, ask “Which input fields would I use to review operation timings?” Close the dialog to leave without running a model.

The checkbox starts off on every prompt, including reopened drafts. Product readers can see your prompt and the model's answer, including any tool names or details it quotes. A search adds an activity entry with your identity, time and revision. The query and matches stay out of the shared entry, search index, export and audit log.

## From the CLI

Sign in to a product with [approved model access](../../examples/vroom/README.md). Run commands from that product root. Start with `hashish vroom tools <id>` to get your current selection and room revision. Use the actual room UUID and revision below, and supply a new request UUID for each distinct write.

Save this example as `find.json` and run `hashish vroom write find.json`.

```json
{
  "action": "tool_search",
  "id": "fcb402ca-1f4c-42ef-95a7-db449c6befb2",
  "requestId": "9fcd587a-7796-4c9a-aba8-08bdd5bdb621",
  "revision": 1,
  "query": "timings",
  "limit": 1
}
```

In the Dispatch example with model access, a new selection returns `result.details.loaded` containing `vroom_stats`. The receipt includes the new revision. A miss also advances the revision and returns an empty list without a control change. The `result.control.addTools` field describes the already recorded selection. It cannot be sent back as a command.

Use the returned revision in a local `preview.json` and run `hashish vroom context preview.json`.

```json
{
  "id": "fcb402ca-1f4c-42ef-95a7-db449c6befb2",
  "revision": 2,
  "includeTools": true
}
```

Inspect `modelTools` for each name, description and input schema. To use those declarations, add `"includeTools": true` to a [generation request](../durable.md#model-turns). Omit the field for a plain turn. A clear request uses `action` of `clear_tools` with just `id`, `requestId` and `revision`.

The corresponding broker operations are `vroom.read` with `{id,toolSetting:true}`, `vroom.write`, `vroom.context` and `vroom.generate`. MCP clients use the approved skill aliases from their existing `tools/list` result.

## Allow one catalog read

With the [read-enabled worker](../../examples/extensions/local-model/README.md), a model can answer directly or request one approved catalog lookup. In the Dispatch example, enter `/tools find literal` in dashboard chat and confirm the selection. Open the room, choose **Ask model**, and enter your question. Check **Include selected tools for this prompt**, then **Allow one catalog read for this prompt**. If the provider supports several reads, select **Allow catalog reads for this prompt** and keep **Maximum catalog reads** at **1 read**. Review the eligible names before sending. Changing the prompt, model, selection or attachments clears this permission.

For the CLI, check `catalogReads` in `hashish vroom tools <id>`. Use a provider registered with `maxToolCalls` set to 1 through 4 and a fresh request UUID. Omitting `toolCallLimit` always permits at most one read. Submit this file with `hashish vroom generate question.json` and run the returned task with `hashish vroom run <id> <taskId>` or the supervisor.

```json
{
  "id": "00000000-0000-4000-8000-000000000001",
  "revision": 2,
  "requestId": "00000000-0000-4000-8000-000000000003",
  "provider": "local_reply",
  "prompt": "Which directory service supports tracking?",
  "includeTools": true,
  "allowToolCalls": true
}
```

Only selected aliases of native, single-step `context.query`, `context.get` and `context.build` qualify. The model can choose a query or record anywhere in the current product catalog, including records outside the room's pins. The read excludes private memory, cases and discussion. The ordinary prompt still contains authorized room context. The signed-in user and agent need the corresponding grants. A request with no eligible alias fails before queueing.

## Recover a streamed read

Enable this only for a [streaming worker](../../examples/extensions/local-model/README.md#enable-streaming) approved with `streamToolCalls: true` and `maxToolCalls` from 1 to 4. The prompt still requires `includeTools: true` and `allowToolCalls: true`. Leave the streaming option out for a worker that sends only complete proposals. Retry and polling policies cannot accompany catalog reads.

Each turn can propose one offered function. The host checks the model, alias, unused call ID, zero-based sequence and remaining budget. It accepts up to 300 nonempty fragments totaling 4,096 UTF-8 bytes. The final proposal must match the combined bytes exactly and pass the normal schema, permission and credential checks. An argument fragment never runs a tool.

Vroom coalesces saves over 100 ms. An abort, failure or replacement lease preserves the last committed block and its parsed arguments once in private history. Bytes received since the last save may be lost. An unfinished number waits for its delimiter. A partial string includes complete escapes only. Neither the prefix nor the private block enters public messages, exports or the next model prompt. A replacement starts the unfinished request again. Previously completed reads follow the normal recovery rules.

## Allow sequential catalog reads

To let a model look up a record and then inspect a related record, set **Maximum catalog reads** to **2 reads**. The choice applies to one prompt. A new prompt starts with no permission to run tools. For the CLI or MCP, use both consent fields from the example above and add `"toolCallLimit": 2` to the generation request. Keep the limit out of context previews. Use a fresh request ID if you change it.

- The operator approves a worker ceiling of one to four reads. A request for two to four reads must fit that ceiling. Increasing the ceiling requires a new registry approval. Workers with retry or polling policies cannot request catalog reads.
- The model may answer immediately or after any read. With saved tools, each additional request receives the same eligible declarations and the ordered assistant and tool messages so far. After the last allowed read, the model receives the results with no tool declarations. Four reads can therefore use five model responses.
- The initial packet reserves half the 32,768-byte budget for continuations. Each result must fit 16,384 bytes. All results, arguments and framing together with the initial context must fit the original budget. Vroom stops if a complete result will not fit. It preserves earlier results in full.
- The host scans full source records behind snippets and pages, returned bytes and each assembled packet for credential markers. A repeated call ID, parallel calls, excess reads, a stream, invalid arguments, a model change, revoked access or a changed catalog stops the turn.

## Let the model find a tool

Use this option when you know the business question but need help choosing a catalog tool. The operator must approve a [catalog worker](../../examples/extensions/local-model/README.md#allow-bounded-catalog-reads) with `allowToolSearch` set to `true` and `maxToolCalls` from 2 through 4. Changing either requires fresh policy approval.

1. Open **Ask model** in a Vroom. On the phone dashboard, type `open` to enter the room.
2. Choose a provider, enter the question and leave **Include selected tools for this prompt** unchecked. Select **Review available tools**. The list can include eligible catalog tools outside your saved selection.
3. Read the names. Check **Allow tool search for this prompt** and choose **Maximum tool calls**. Two calls allow one search and one read. A search with no matches still counts. A larger budget can allow another search or read.
4. To let the model use eligible saved tools immediately, review the names under **Include saved catalog tools** and check the box. This option appears only when your selection contains eligible catalog tools.
5. To keep new matches for later prompts, check **Save matches to my tools**. You can choose either option, both or neither. Changing the call limit clears both choices.
6. Submit. Editing the question, changing providers or reopening a draft clears approval. A queued follow-up requires its own approval.

For CLI or MCP, get the current `toolSearch.names` and `toolSearch.digest` from `hashish vroom tools <id>` or `vroom.read` with `toolSetting` set to `true`. Review the aliases. Use this object's fields alongside the room, revision, fresh request ID, provider and prompt in the [generation example](#allow-one-catalog-read). Replace the placeholder with the exact digest.

```json
{
  "includeTools": true,
  "allowToolCalls": true,
  "allowToolSearch": true,
  "toolCallLimit": 2,
  "toolSearchDigest": "<copy toolSearch.digest>"
}
```

This request starts with `tool_search` alone. The host ranks eligible aliases that the model has yet to receive in this prompt and returns up to eight matches. A later call can invoke a returned alias. The model can answer at any time. Discovery covers only the native catalog reads `context.query`, `context.get` and `context.build`. By default, matches stay in this prompt.

The digest binds the product, approved policy, agent and eligible declarations. The broker checks the signed-in principal and current grants again on release and recovery. A changed list invalidates the request. If the list changes before a scheduled prompt runs, the authorized worker retires the prompt without sending it or adding it to the conversation. Model tool descriptions must be nonblank UTF-8 text up to 4,096 bytes. The only supported ASCII control characters are tabs and line breaks. Discovery requires 1 to 31 authorized aliases and reserves the name `tool_search` for this mode. The host declines larger lists in full. Choose individual tools through chat if discovery is unavailable.

## Use saved tools with search

Choose **Include saved catalog tools** to let the model use the listed aliases on the first call. Vroom offers `tool_search` first, followed by eligible saved aliases in branch order. Search skips those aliases and adds new matches at the end. For example, with three calls the model could use a saved `find` tool, search for a way to build a brief, then call the newly discovered `brief` tool. It can also answer early.

For CLI or MCP, review `toolSearch.names` and `toolSearch.withSaved.names` from the same room revision. The second list contains the saved aliases available immediately. If `withSaved` is absent, use [search alone](#let-the-model-find-a-tool). For a worker approved for at least three calls, add these fields to the [generation request](#allow-one-catalog-read).

```json
{
  "includeTools": true,
  "allowToolCalls": true,
  "allowToolSearch": true,
  "includeSavedTools": true,
  "toolSearchDigest": "<copy toolSearch.withSaved.digest>",
  "toolCallLimit": 3
}
```

The combined digest also binds the ordered saved names. Vroom rejects the ordinary `toolSearch.digest` with `includeSavedTools` and rejects the combined digest without it. Only the boolean `true` opts in. Omit the field for ordinary discovery. Submit a fresh request ID if you change the choice. The host derives the declarations from the branch. Never submit tool names, `withSaved` or `initialToolCount` as request fields.

This example leaves the branch unchanged. To keep new matches, add `"saveToolMatches": true` separately.

## Save matches for later

With **Save matches to my tools** enabled, Vroom adds new names in discovery order to your private selection for this branch and agent. It preserves the order of existing names. Type `/tools` to review the available tools. On your next prompt, check **Include selected tools for this prompt** to share their descriptions and schemas. Authorize catalog reads separately if needed. To discover other tools in the same prompt, follow [Use saved tools with search](#use-saved-tools-with-search).

For the CLI or MCP, add `"saveToolMatches": true` to either discovery request above. Omit the field to leave your selection unchanged. Only the boolean `true` is valid, and it requires all five discovery fields. Keep it out of context previews. Changing the choice requires a fresh request ID. The host keeps this choice private and sends it to neither the worker nor the model.

The branch has 32 slots, including temporarily unavailable names. Before contacting the provider, Vroom checks that every possible addition fits. It counts at most eight new aliases per allowed call, up to the number of eligible aliases missing from your selection. If space runs out, lower the call limit, clear your selection or leave saving off.

Each search saves new names before the next provider call. A later failure or cancellation leaves earlier saves in place. A manual search or clear committed after you submitted the prompt takes precedence over any remaining saves from that prompt. This includes clearing an empty list.

## Access and recovery

- The host requires Vroom read, write, context and generation access. Dashboard users also need the context feature enabled. The broker filters the agent's approved native single-step read skills before ranking. It omits write skills, model workers, connectors, compound steps, workflows, denied operations and declarations that fail credential screening.
- The supported steps are `context.query`, `context.get`, `context.build`, `map.view`, `catalog.compare`, `case.get`, `vroom.read`, `vroom.context`, `vroom.stats` and `vroom.handoff`. Results use the skill alias. Actual invocations still require separate authorization and validation.
- A query accepts up to 500 UTF-8 bytes on one line. The default limit is eight. A branch can hold up to 32 distinct selections per person and agent. A request that would exceed 32 fails without appending a partial selection.
- Chord commits the private list and shared activity entry together. To recover a lost reply, resend exactly the original request. A changed result, caller or request cannot reuse the receipt. After a conflict, inspect the current selection before submitting a new request.
- A fork copies only the person and agent creating the fork, at the specified source revision. Reset and compaction retain the list. Unavailable names stay dormant until reauthorized or cleared. A model task reads its selection at the original input revision. Approval and context checks still apply on resume.
- Declarations count toward the same escaped byte budget and digest as files and other untrusted evidence. The host fails if the complete requested metadata cannot fit. The [telemetry counters](../observability.md) use fixed names for search, saving matches, setting reads and clear operations.

### Recovery during a model read

The host saves the approved request under the task lease before executing it. Its private version history can include the call ID, name, arguments and host request IDs. By default, the next checkpoint stores a digest of the continuation. After an interruption Vroom recomputes each of these reads in order, verifies the digest of each committed continuation and reuses the request ID for the unfinished step. Each read and provider request requires the original account, policy and context, a current lease and current permissions for the provider and selected tools. A change of role or grant scope during a running attempt stops release. There are at most three lease attempts. A provider that ignores idempotency keys can repeat inference.

#### Keep catalog results for recovery

For a specific prompt, choose **Include selected tools for this prompt**, allow catalog reads, then select **Keep results in private room history for recovery**. The last option starts off. Changing the prompt or provider clears that permission. A worker must have both `maxToolCalls` and `allowAutoCompact` with a valid compaction budget. Choose individual catalog tools first. Discovery, saving new matches, follow-ups and release holds cannot use this option.

To use the CLI or MCP, add these fields to the original generation request. This example permits two reads.

```json
{
  "includeTools": true,
  "allowToolCalls": true,
  "toolCallLimit": 2,
  "retainToolResults": true
}
```

**Storage and access** — Each result can contain up to 16,384 bytes. The model packet, including all results, must fit in 32,768 bytes. Vroom checks the full source records for credentials. It saves the output and continuation digest together under the active lease. The raw output stays in the private version history of the local store even after the task ends. Protect the store and its backups accordingly. Omit `retainToolResults` when that retention is unsuitable.

After a verified rejection for excess context, [review the summary](summaries.md#recover-a-rejected-prompt) or use a previously approved selection. Saving results alone never authorizes sharing a summary. The summary request excludes the pending question, calls and results. Vroom validates each original catalog offer and the account's current access. The smaller request includes each saved call immediately followed by its output, in order. It uses a fresh provider request key and keeps the original read budget. A committed result never triggers another execution during recovery. An intent without a committed result can still execute after a crash. A distinct provider call ID can request another authorized read if the original budget allows.

#### Discovery checkpoints

When saving matches, Vroom records `tool_result` first. A separate `tool_load` commit adds new aliases and the shared **Loaded matching tools** activity together. A fork at the result keeps the previous selection. A fork at the load includes the additions for that person and agent. The host verifies the recorded result and rechecks access and lease expiry after acquiring the write lock. Recovery can finish an interrupted save. Misses, duplicates and retries of a completed save add no load entry.

Each accepted provider response contributes usage once. Cancellation after a proposal preserves that charge. Only the final reply is a transcript message. Readers see the activity labels, prompt and answer, which may quote the result. The host excludes the private request fields and raw tool result from shared activity, search, export and telemetry. The fixed telemetry names `vroom.tool_discovery` and `vroom.tool_call` measure model searches and catalog reads respectively, including each result checkpoint. `vroom.tool_load` counts successful changes to the selection from model searches.

## Unicode word matching

Tool search uses whole words. A description containing `北京` matches `北京`. Searching for the single character `北` alone does not match that description. A search for `ภาษา` can match `ภาษาไทย` because the dictionary identifies two words. Composed and decomposed forms of `café` match the same term.

Only currently eligible tools enter the ranking. A search cannot add a tool with a revoked grant. The engine normalizes text to NFC, separates identifier parts, lowercases it and replaces punctuation with spaces. The [system ICU adapter](../../hashish/internal/nativeicu) segments non-ASCII text. English stop words and simple plural endings follow the pinned Pi rules. The separate exact-name check compares identifiers in UTF-16 units. The limit of 256 distinct terms applies after segmentation.

The native adapter uses the English US word iterator to match the reference environment and the root locale for lowercase conversion. ICU versions can differ in their dictionaries and Unicode data. See [platform requirements](../platforms.md) and [test cases and timings](quality.md#unicode-tool-search). If the library is missing or returns an invalid boundary, Vroom rejects the search without offering partial results.

## Comparison with Pi

The [pinned comparison](comparisons.md) covers BM25 ranking over deferred names, descriptions and reachable schema text, local schema references, result shape and ordered tool visibility. The [V implementation](../../hashish/internal/toolsearch) uses bounded traversal and never retrieves a remote schema. The [word comparison](../../scripts/vroom-segmentation-conformance.mjs) checks tokens, exact-name normalization and ordered matches against Pi using the same input catalogs.

Pi's model can issue a search and call a discovered tool on a later turn. Vroom supports up to four sequential calls and can offer approved saved catalog aliases alongside search. Its [discovery comparison](../../scripts/vroom-tool-discovery-conformance.mjs) covers offers after a hit, miss, repeated search or explicit invocation. The [branch comparison](../../scripts/vroom-tool-branches-conformance.mjs) checks load order and tool visibility across prompts, forks and resets. Vroom requires explicit approval to save matches and to share them later.

The [tool loop comparison](../../scripts/vroom-tool-loop-conformance.mjs) records where the behaviors differ. Pi can stop without an answer when it reaches its turn limit. Vroom leaves one text response available after reaching its read limit. Parallel calls, general tool execution and dynamic external MCP catalogs remain open. See [quality checks](quality.md#model-tool-discovery) and the [parity ledger](parity.md).
