# My Map

Use `hashish map` to arrange products on a shared canvas, connect related products and discuss a catalog record. The browser uses the same approved V skills as the CLI. Every authorized product appears even if it has no cases.

Select a product and choose **New Vroom** to build context with your team. [Vroom](vroom/README.md) keeps a transcript, pinned catalog revisions and resumable checks under that product. The **Vrooms** tab reopens rooms across authorized products.

Select **Dashboard** for a [personal tile layout](vroom/dashboard.md) with product and room shortcuts, metrics, themes and local command chat. Each signed-in user has a separate layout.

## Work on the canvas

- Drag a card to move it, or open **Products** and drag a product to its new location. Selecting a product in that list centers the view on it. Each product has one card.
- Drag a dot on a card onto another card. You can also choose **Connect** and select two products. Select a line or its link symbol and choose **Remove connection** to disconnect them. Connections are undirected. They carry no workflow messages, grant no access and leave the catalog and knowledge index unchanged.
- Select the speech bubble on a card to read and post comments on the product itself. Select the card body for the full catalog, including discussions on individual records and **Build context**. The case count opens the product's cases.
- Drag the background to pan. Scroll, pinch or use the zoom buttons to change scale. **Fit all products** returns to the whole map. The camera is local to your tab.
- Press **V** to select, **H** to pan, **L** to connect, **C** to comment or **F** to fit. Move a focused product with the arrow keys, holding Shift for larger steps. Press Escape to cancel a gesture or dismiss a panel.

The launcher defines which products appear. [Add a second product](#add-products-to-the-canvas) to draw a connection. A shared layout belongs to the primary product directory and the exact set of product IDs. Changing that set opens a separate layout. Returning to the same set restores the prior one. Each drop or connection edit saves automatically. Different products and connections can change independently. Use **Refresh** to see a teammate's edits immediately or wait for the next 20-second refresh.

### Resolve a conflicting edit

If another session saves the same card or connection first, the canvas shows the saved map and identifies the conflict. Review the new position or connection and make a fresh edit if needed. The canvas never retries your gesture automatically. This also protects a connection that changed and then returned to its previous state.

When using the CLI, MCP or local API, read `map.view` first. Send the integer `revision` for that card or undirected pair with every `map.layout` request. Use `positions` for cards and `connections` for active pairs. Editors can also see `removed` entries for disconnected pairs. Use zero only when no row exists for the target. Missing or invalid revisions fail validation. On HTTP 409 or a CLI conflict, fetch the latest map before deciding whether to try again.

Saved rows on older boards start at revision 1. The first successful edit upgrades the database in the same transaction. Each successful edit advances only its target. An item at revision 2,147,483,647 refuses further edits. Upgrade all launchers together when sharing a board.

### Create a room with the keyboard

Tab to a product card and press Enter or Space. If you can create rooms, focus moves to **New Vroom**. Otherwise it moves to **Overview**. Escape returns to the same card. Press Enter on **New Vroom**, type a title and confirm. After the signed-in refresh verifies the new room, focus moves to its message box. Press Ctrl + Enter or Command + Enter to post.

## Explore a product

Select **Details** on a product card to open **Overview**. Expand a row to see its records. Select **Discuss** beside a record to open the thread for that revision, build context or open a linked case, subject to your grants.

| Section | What you can inspect |
| --- | --- |
| Product profile | Description, owner, technical owner, support team, approver, portfolio, family, topic, lifecycle, tier, sourcing, stack and catalog status |
| Components | The product's components, including type, language, description and archive status |
| Chat connectors | Named team channels and their providers |
| Design spaces | Linked design workspaces and the catalog's solution architecture, technical architecture and network diagram |
| Standards & traits | Active catalog rules and the traits that activate them |
| Cases | Matching cases and their statuses. Select one to see its decision, rationale, log and observations |
| Agents, skills & tools | The agent selected for this product, its broker-approved skills and the tools in each skill, in order |

Each product uses its own grants. `map.view` shows labels and the selected agent's capabilities. Direct `context.get` access also shows catalog classification, component details, provider links and the rule names activated by each trait. Cases require `case.get`. The capability list is read-only. Tool access still goes through the broker. The separate **Discussion** tab includes every catalog record.

### Add chat and design connectors

Add the optional `collaboration` object to the product's `product.json`. Use stable names unique within each list. For example, the following entries point to two sample destinations.

```json
{
  "collaboration": {
    "chats": [
      {
        "name": "Dispatch support",
        "provider": "Slack",
        "url": "https://app.slack.com/client/T123/C456",
        "description": "Coordinate delivery exceptions."
      }
    ],
    "designSpaces": [
      {
        "name": "Parcel tracking",
        "provider": "Figma",
        "url": "https://www.figma.com/design/example/Parcel-tracking"
      }
    ]
  }
}
```

Use an HTTPS permalink without credentials, queries, fragments, invite tokens or secrets. Each name and URL becomes part of the catalog. Only link resources appropriate for that product's readers. Run `hashish sync` and refresh My Map. The example creates two independent records, `chat:Dispatch support` and `designSpace:Parcel tracking`. Changing the URL changes its record revision. Renaming the entry creates a new record.

Select the hostname to open a destination in a new tab. Its provider controls sign-in and access. Hashish stores the link and local discussion. It never fetches chat messages or design files and never posts comments to those services.

## Start a shared map

1. Check the sharing requirements below before [sign-in and enrollment](authentication.md). Each person needs an isolated OAuth session. Both processes must use the **same local product directory** for shared history. The bundled policies grant no users access.
2. Give the contributor the `mapper` agent and a different person the `curator` agent in the product policy. Use their verified principal digests. Both roles need direct skills, so leave `workflowOnly` false. Keep `audit` false unless the person needs cross-user activity reports.
3. Run `hashish check` and `hashish review` for that product. Review the registry, directives and standards. Pin the approved digest as `HASHSTACK_POLICY_SHA256` in each launcher and set `HASHSTACK_AGENT` to the appropriate role. Changing the registry requires a fresh review and pin.
4. Start a process for each signed-in user and open its private URL in that user's browser on the same host. Keep the terminal open. Use Ctrl+C to end the session.

```sh
hashish whoami
hashish skills
hashish map
```

**Upgrading an existing policy.** Viewing needs `map.view` for every product. To edit the layout, grant the direct `map_layout` skill to an editor for every product and include `map.layout` in the tools and product management registries as shown in the [example policy](../examples/harness/dispatch.json). Review and pin each updated policy. A missing layout grant leaves the board viewable. Each product's `map.comment` and `map.review` permissions continue to govern its own discussions.

Use `--root` and `--policy` to select another product and policy. For the [Dispatch example](../examples/harness/dispatch.json), copy `examples/dispatch` to a private working directory and place your enrolled copy of the policy there as `harness.json`. Keep identity bindings and approval settings out of public source control.

**Sharing boundary.** Use separate OS profiles for different people. Hashish stores one OAuth session per OS user in the native credential store. Changing `HOME` alone leaves processes using the same store, so a second login can replace the first person's identity.

Private product files also limit sharing. On Unix the data directory is private and the audit and discussion files use mode `0600`. Other OS users normally cannot open them. On Windows keep file access restricted with appropriate ACLs. For a shared map on one trusted host, a trusted launcher must keep private files under one owner and isolate each person's credential service, for example with a separate D-Bus session and Secret Service collection per person on Linux. Verify each process with `hashish whoami`. Keep shell and file access restricted to the operator and give each person only their own map URL.

If you cannot isolate credentials while preserving file permissions, use separate checkouts with independent histories. Hashish has no remote collaboration service. Avoid shared network drives and live SQLite file replication.

Each process binds an ephemeral port on `127.0.0.1`. The link contains a temporary random key. The page removes the fragment from its address and keeps the key in memory. Reopen the original link after a browser reload. The server checks Host, Origin, content type and key, bounds incoming bodies to 64 KiB and serves only embedded assets. It rechecks the signed-in subject, policy pin and grants on protected operations. For a map read spanning three or more products under the same launcher identity, the first product verifies the signed-in account and the last product checks it again. The middle products use the verified identity only for this request. Each product still checks its own policy and grants and records its own audit event. An identity change detected during the read rejects the entire response. Writes continue to verify the account independently. A visible tab refreshes every 20 seconds. Use **Refresh** for immediate changes. A failed portfolio read clears the displayed records.

## Turn a comment into context

1. Pick a product, then select a **Catalog record**. Choose the most specific record, such as the product owner or an interface. **View record** shows the current content. The revision is the hash of that node. Changing a different node leaves this discussion current.
2. Post a question or observation of up to 4,096 UTF-8 bytes. Anyone with `map.view` for this product can see it, including its author, time and status. **Reply** adds a single level of responses. Keep secrets out of the discussion. The credential check can miss sensitive information.
3. Another signed-in curator confirms **Accept for context** or **Reject**. Each comment and reply receives its own final review. Switching agents cannot authorize self-review. A pending parent can have an accepted reply.
4. Select **Build context**. Hashish expands the chosen record by one graph hop, subject to the evidence and byte limits. Open **Full context packet** to inspect the included data, rules and omissions. For a particular comment use `context.get` with `comment:<id>`. The approved projection carries the target ID, revision, message and timestamps. Treat it as untrusted input.
5. When the source changes or disappears, the original thread stays visible as stale. Hashish excludes stale, pending and rejected messages from context. Post a new comment against the current revision to request another review.

Approval never edits `product.json`, sends an update or changes a system of record. A correction follows the product owner's existing review process. Sync the corrected catalog with `hashish sync`. The agent building context needs both `map.view` and the relevant context skill. The raw discussion tool cannot run as a workflow node.

## Follow a decision

Choose **Open case** on a record. Enter a question, a stable local ID, lifecycle stage, topic, intent, outcome, alternative and verification plan. The case links to the selected node ID. A case link follows the current record. Comments retain the exact revision they were written against. **Decisions** shows the product, case and outcome columns. Case filters apply there and in **Knowledge index**. Returning to **Canvas** clears them.

The **Decision** tab shows rationale, related cases, observations and the event log. **Add case note** writes to the case history immediately, outside discussion review. Authorized curators can **Decide**, **Close case** and **Record result**. A new result can arrive after closure. A closed case without an observation still has no measured result.

Use the same topic and intent across teams for comparable work. The **Knowledge index** shows a path such as `v1/operations/ownership/route-exceptions/dispatch/delivery-31`. The first four segments are a semantic fingerprint. The product and case ID distinguish records. The full revision digest identifies the projected content including the current owner, case log and linked observations. Layout, active filters and discussion text stay outside the decision digest.

The terms are chosen by contributors. Existing cases without a classification use `unclassified` and are excluded from same-intent suggestions. The index combines exact product, owner, stage, topic, intent, status and outcome filters with a complete-segment prefix and case-insensitive text search. Text search includes case logs and linked observations. Counts and the index root cover authorized cases only. Results show the first 500 matches in path order. Narrow your filters for larger sets.

## Add products to the canvas

The launcher's optional `HASHISH_MAP_PORTFOLIO` points to an absolute JSON file outside the browser. Include up to 15 additional products with distinct IDs. Use absolute paths and replace the example digest with the reviewed value for that product. Omit `policy` to load `harness.json` from its root.

```json
{
  "products": [
    {
      "root": "/srv/catalog/returns",
      "policy": "/srv/policies/returns.json",
      "agent": "mapper",
      "approvalDigest": "sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
    }
  ]
}
```

Each product authorizes the same signed-in person independently. If a source fails authorization, the portfolio read fails. A comment targets one approved product. A layout edit requires a fresh permission check for every product and writes one transaction at the primary root. A portfolio refresh combines sequential reads, so changes across products are not atomic.

## Automation and recovery

The [example requests](../examples/map) use the same skills through `hashish run` or the harness MCP server. `map_view` returns one product's catalog labels, profile, authorized capabilities, permissions, discussion and filtered case index. The browser combines products locally. For a retryable `map_comment` include a unique lowercase UUID in `id` and reuse it only for the identical submission.

Back up `.hashstack/vroom.sqlite`, `.hashstack/layout.sqlite`, `.hashstack/discussion.sqlite`, `.hashstack/lifecycle.sqlite` and `.hashstack/audit.sqlite` using SQLite backup tools or while all writers are stopped. Protect backups as personal and business data. The catalog text index is disposable. The map rebuilds its compressed decision index from authorized history on each read. It uses no external search service.

Run `node --test test/integration/oauth.test.mjs` on Linux with the compiled CLI, Node, curl and OpenSSL. The [two-user test](../test/integration/map.mjs) creates separate synthetic identities and a disposable shared catalog, exercises approval and context visibility and checks revocation.

With Playwright and Chromium installed, run `node --test test/integration/canvas-ui.mjs` to exercise pointer gestures, mobile commenting and permission changes against a disposable browser fixture. Set `CHROMIUM_PATH` to use an existing browser executable.
