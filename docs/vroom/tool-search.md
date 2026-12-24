# Find approved tools in a Vroom

Use this feature to ask which approved read skill fits a task, what it accepts or how to prepare a request. Finding a tool does not run it. The local model receives descriptions only when you select **Include selected tools for this prompt**.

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

## Access and recovery

- The host requires Vroom read, write, context and generation access. Dashboard users also need the context feature enabled. The broker filters the agent's approved native single-step read skills before ranking. It omits write skills, model workers, connectors, compound steps, workflows, denied operations and declarations that fail credential screening.
- The supported steps are `context.query`, `context.get`, `context.build`, `map.view`, `catalog.compare`, `case.get`, `vroom.read`, `vroom.context`, `vroom.stats` and `vroom.handoff`. Results use the skill alias. Actual invocations still require separate authorization and validation.
- A query accepts up to 500 UTF-8 bytes on one line. The default limit is eight. A branch can hold up to 32 distinct selections per person and agent. A request that would exceed 32 fails without appending a partial selection.
- Chord commits the private list and shared activity entry together. To recover a lost reply, resend exactly the original request. A changed result, caller or request cannot reuse the receipt. After a conflict, inspect the current selection before submitting a new request.
- A fork copies only the person and agent creating the fork, at the specified source revision. Reset and compaction retain the list. Unavailable names stay dormant until reauthorized or cleared. A model task reads its selection at the original input revision. Approval and context checks still apply on resume.
- Declarations count toward the same escaped byte budget and digest as files and other untrusted evidence. The host fails if the complete requested metadata cannot fit. The [telemetry counters](../observability.md) use fixed names for search, setting reads and clear operations.

## Comparison with Pi

The [pinned comparison](comparisons.md) covers BM25 ranking over deferred names, descriptions and reachable schema text, local schema references, result shape and ordered tool visibility. The [V implementation](../../hashish/internal/toolsearch) uses bounded traversal and never retrieves a remote schema. Ranking is deterministic on the tested catalogs. Dictionary segmentation for unspaced scripts, locale-specific case folding and complete Unicode normalization can differ from JavaScript's ICU implementation.

Pi's model can issue a search and call a discovered tool on a later turn. Vroom currently exposes search to the signed-in user and passes selected metadata to a text worker by explicit request. Autonomous calls and dynamic external MCP catalogs remain open. See [quality checks](quality.md#deferred-tool-search) and the [parity ledger](parity.md).
