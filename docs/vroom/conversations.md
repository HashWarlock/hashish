# Create and fork a private conversation

A Billing reviewer wants to revisit an invoice decision after the team switches its focus to refunds. The [V example](../../examples/vroom/conversations/main.v) saves the invoice instructions, appends a message, changes the instructions and closes the store. It reopens the store and forks at the invoice message. The original continues with refunds. The fork starts with invoices.

```sh
v -cc gcc run examples/vroom/conversations
```

Expected output

```text
Billing fork restored the saved agent.
```

## Use the private host

Call [open_vroom_conversations](../../hashish/api.v) with a private directory, a stream name, a mode, an owner label and a VroomConversationHost. Use `create` once, then `write` to reopen the same stream. Keep one writer per stream. Use a separate stream for each authorization boundary. Close the handle when done. Copies share the same lease. The caller authenticates the user and binds the directory, owner and grants before opening. Keep credentials in the system keystore.

| Operation | Result |
| --- | --- |
| `root(options)` | Return the reserved root ID. Once the root exists, another call reads it without repeating the hooks or applying new settings. |
| `create(options)` | Start a new conversation. A valid `owner_task` copies the current agent of its task's conversation. The task must already exist in the same Durable stream. |
| `append(id, text)` | Commit one user message. Save the returned entry ID for future branches. |
| `fork(id, entry, options)` | Start with the agent and metadata of the original writer at the visible entry's commit. This also applies to inherited entries and takes precedence over task ownership. |
| `configure(id, change)` | Apply an atomic change and return the resolved agent. Equal values leave the sequence unchanged. |
| `add_tools(id, names)` | Update the saved tool filters in load order. Missing registrations stay dormant. |
| `snapshot(id)` | Read a detached copy of the conversation record, stream sequence, documents and currently resolved agent. |
| `context(id)` | Read the inherited message range. Every conversation in the ancestry requires read permission. |

The [store](../../hashish/internal/durable/conversation_store.v) uses a local [Chord stream](chord-store.md). It rejects overlapping operations, including calls back into the session from a hook. Closing during a hook fences publication and holds the lease until the callback returns. On a persistence error, reopen and inspect the committed state before retrying.

## Set the agent

The rewindable `pi.agent` document stores nine optional fields. Omitting a field keeps it. JSON null clears it. A supplied value replaces the entire field, including nested settings. An invalid field rejects the whole change. The [validator](../../hashish/internal/durable/agent_settings.v) bounds each document to 16 KiB and 2,048 values and rejects credential markers.

| Field | Meaning |
| --- | --- |
| `model` | Approved `provider` and `modelId` pair. |
| `thinkingLevel` | off, minimal, low, medium, high, xhigh or max. Resolves to off when absent. |
| `extensions` | Ordered names, or `add` and `remove` lists applied to the host defaults. |
| `tools` | Ordered names, or a `remove` list applied to registered tools. |
| `modelTools` | Ordered model offers, or `add` and `remove` lists. Loaded deferred tools follow ordinary offers. |
| `instructions` | Plain text up to 4,096 bytes, appended as the instructions section. |
| `cwd` | Working directory label up to 1,024 bytes. It grants no filesystem access. |
| `maxTurns` | Integer from 1 through 9,007,199,254,740,991. |
| `compaction` | Optional `enabled`, `reserveTokens`, `keepRecentTokens`, `backgroundTokens` and per-model `modelOverrides`. Counts are nonnegative safe integers. |

The [registry](../../hashish/internal/durable/agent_registry.v) resolves names on each read. A later extension can replace an earlier tool without moving its slot. The result lists selected extensions, section keys, model offers, tool-callable names and remaining deferred tools. Reopening with a different registry changes availability without rewriting history. The API returns data for a native host. It does not execute tools, render arbitrary extension code or launch a [model turn](turns.md). Signed-in rooms retain their existing broker and sharing rules.

## Control access

Supply a short, non-reentrant `authorize(action, target)` callback. Deny unknown actions. The host consults it at open, read and publication boundaries.

| Action | Target |
| --- | --- |
| `session` | Stream name |
| `create`, `read`, `append`, `configure`, `fork` | Decimal conversation ID. Fork checks the parent, and creation checks the new ID. |
| `owner` | Decimal task ID |
| `hook` | Registered callback name or the reserved name `init` |
| `model` | Provider and model ID joined by a slash |
| `extension`, `tool` | Registered name |

A stored choice never authorizes execution. Recheck grants at the point of use. Reading a snapshot can disclose the names of unavailable tools in the stored preferences. Share only the authorized projection a recipient needs.

## Order creation hooks

[Creation](../../hashish/internal/durable/conversation_create.v) prepares empty live state, inbox and usage, a fresh provider session ID and the initial or inherited agent. Each registered hook receives a detached object with `conversation` and `documents`. A hook returns JSON null for no change, or a patch containing `metadata`, `agent` or both. Metadata replaces the rewindable `vroom.metadata` object. Agent patches require the configure grant.

Hooks run in registration order. The host then applies the requested agent change and calls the optional initializer. Each callback sees the preceding changes. One commit publishes the conversation and all six documents together. A failure before publication leaves the draft invisible. A retry can run the hooks again, so keep external effects outside these callbacks.

See [recovery tests and measurements](quality.md#agent-settings-and-creation) and the [pinned comparison](../../scripts/vroom-agents-conformance.mjs).
