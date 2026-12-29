# Share one Vroom or prepare a handoff

Open **Vrooms → Room map** to see the products you can read. The map groups rooms by product and connects forks to their visible parent rooms. Search by product, room name or ID. Use **Copy Vroom link** inside a room. A colleague can paste `vroom://dispatch/a7accbea-b029-4701-a1cb-bb1e335c67b4` in **Search Vrooms** on their signed-in map and press Enter. The address identifies a room within a configured portfolio. It carries no session fragment and grants no access. It does not register an OS URL handler. Keep the private loopback URL printed by `hashish vroom` to yourself.

## Send a focused request

1. Open the **destination** Vroom. Choose **Build handoff**, the lifecycle stage and a template. Write an objective of up to 512 UTF-8 bytes.
2. Choose a source room, select one reference and choose **Add reference**. Repeat for other sources, or paste exact addresses. The picker only lists products available in the signed-in session. A source still has to authorize each selection at render time.
3. Use **Preview handoff** to inspect the task, required output, guardrails and resolved evidence. The preview makes no model request and writes no room content. The audit trail records actions and outcomes.
4. **Download recipe** saves the objective, destination ID and revision, template, stage and addresses. **Copy prompt** includes the actual selected text. Treat both as sensitive. A copied prompt cannot be revoked. Prefer sharing a recipe that the recipient rerenders under their own permissions.

In a terminal, run `hashish vroom handoff vroom-handoff.json` from the destination product. The [example](../../examples/vroom/handoff.json) uses illustrative IDs. Replace them with addresses in your own map. The CLI and the canvas can use the [launcher portfolio](../map.md#add-products-to-the-canvas). Direct CLI skill calls and harness MCP calls to `vroom_handoff` use only their own product.

## Reference forms

Append a selector to a room link. Each selector gives one projection.

| Selector | Content released |
| --- | --- |
| `/summary/1` | The room title at revision 1 |
| `/entry/2` | The message or model turn text written at local revision 2. An inherited entry refers to the original room and revision |
| `/file/4/plan/outcome.md` | The [saved file](files.md) at this path at room revision 4. A later move or removal preserves this revision |
| `/record/<hash>` | One current catalog record's data, pinned to that digest in the source room. The product itself is an implicit anchor unless an explicit pin is stale |
| `/context/<hash>/description` | Only the named scalar field from the current authorized context graph, such as a case description. Always requires an explicit grant |

For a context field, use the SHA-256 of a record returned by the approved `context.get` skill. Omit the `sha256:` prefix. Append a path inside its JSON data, such as `/messages/0/message`. Each of the one to eight segments must contain 1–64 ASCII letters, digits, underscores or hyphens. Array indexes are zero-based decimal integers. Field selectors cannot expand a whole object, follow a link or walk the file system. Source room pins still apply to catalog data. The graph view determines which cases, lifecycle records, rules and independently reviewed comments are available. A missing field or changed record hash invalidates the recipe.

## Authorize a transfer

A reference never supplies a host, credentials, policy path or agent. The launcher selects the signed-in product portfolio. Both sides require the same authenticated principal, a reviewed policy and direct grants for `map.view`, `vroom.read`, `vroom.context`, `context.build` and `vroom.handoff`. A record or context field also requires `context.get` at the source. A case requires visibility into cases. The bundled mapper and curator include the handoff skill. An existing custom policy must register the tool, single-step skill and direct agent assignment.

In the **source product** registry, add `referenceGrants` to the specific principal's binding under `principals`. Keep the principal's existing agent list and audit settings. This example permits just one message from Returns to one Dispatch Vroom.

```json
{
  "agents": ["mapper"],
  "audit": false,
  "referenceGrants": [
    {
      "reference": "vroom://returns/441df185-a4b1-4034-a9ed-640e1c23dd84/entry/2",
      "to": "vroom://dispatch/a7accbea-b029-4701-a1cb-bb1e335c67b4"
    }
  ]
}
```

An absent list permits same-product messages, titles and eligible catalog records only. An explicit list replaces those defaults, including within the source product. An empty list denies all handoff projections from that source. Grant each desired address and destination exactly. The broker rejects duplicate grants and foreign source namespaces. These restrictions govern handoff rendering. They do not change a user's independent permissions to read the room itself.

After changing grants or installing a new catalog, run `hashish review` for each affected product. Inspect the review and update the launcher's `HASHSTACK_POLICY_SHA256` and portfolio digests. Restart the affected session. A stale approval, identity change, missing grant, stale destination revision or unavailable reference fails the entire request. Sources are rechecked before release. Separate product databases do not share a transaction.

## Deterministic graph contract

The V renderer accepts 1–12 unique addresses, sorts them bytewise, resolves at most 4,096 bytes per address, and rejects unsafe credential markers or a prompt above 65,536 bytes. It generates `hashish.vroom.handoff/v1` as canonical JSON. The prompt excludes session credentials, storage paths, unrelated entries and task metadata. Only share data you have reviewed. The credential scanner cannot recognize every secret.

The graph has six nodes. Input binds the destination revision, objective and stage. Context carries the untrusted projections. Security adds [stage considerations](../standards-guidance.md). Agent supplies the compiled task and an empty tool list. Output names the required JSON fields. Exit requires evidence citations, unknowns and escalation for unmet guardrails. Each node digest covers its data and its input digests. The final `digest` is SHA-256 over the UTF-8 `prompt`. A recipient can verify `bytes`, hash the exact prompt and compare its parsed structure to `graph`.

| Template | Required response fields in addition to citations and unknowns |
| --- | --- |
| `brief` | Summary, gaps and next steps |
| `decision` | Options, decision, rationale, risks and owner |
| `review` | Findings, disposition and blockers |

The template describes the expected reply. A preview never executes a downstream tool, certifies an answer or approves a workflow exit. Actual execution remains subject to the broker and executable rules.

## Check capability access

The [capability matrix](../../hashish/internal/engine/capability_matrix_test.v) builds a private product from the broker's complete built-in list, including the two-step publication skill, and adds one model extension. The principal uses the registered master on one MCP connection. An empty role starts with no skills. The test grants the skills from a separate owner, simulates expiry at the exact OAuth deadline, renews the identity and withdraws grants in the real local store.

All 23 native tools and the model extension passed each of the four admission checks. An approved call deliberately stops at input validation. A refused call must stop before validation. No external publication or model billing is performed. The [composition proofs](../../test/verification/capability_steps.v) cover 20 conditions over the session, skill, reference, model and scope decisions. They assume truthful identity and grant inputs from the host.

The test also creates a Vroom, writes two messages and resolves only the selected one. An expired or withdrawn grant releases neither. Only the three approved catalog reads enter the model input. Removing just the query grant invalidates its previous offer, preserves both other reads and allows the authorized room reference. The complete 396-event audit report contains none of the private message, argument or description markers.

Extra adapters have their own grant and output tests. See [remote metadata](../../hashish/internal/roomplugins/remote_sources_test.v), [port previews](../../hashish/internal/roomports/forwards_test.v), [SSH](../../hashish/internal/roomssh/connection_test.v), [provider replies](../../hashish/internal/durable/pi_events_test.v), [history projections](../../hashish/history_quotes_test.v) and [terminal rendering](../../hashish/terminal_isolation_test.v). The browser test driver uses disposable test sessions. Future external extensions still need their own worker and transport checks.

```sh
.tools/v/v -cc gcc hashish/internal/engine/capability_matrix_test.v
bash scripts/verify.sh --sequences
```
