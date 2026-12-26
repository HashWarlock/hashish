# Hashish

A product owner wants delivery exceptions to reach the right team. A directory still lists a retired owner. Hashish can detect the mismatch, show the underlying evidence, record a decision, and prepare an update for the responsible person. The agent only needs to choose a skill and supply its inputs. The V runtime determines which tools can run.

## Try the Dispatch workflow

[Build the CLI for your OS](platforms.md). The example uses local product data. No model, Node.js or database server is required for this example.

From the repository root, inspect the [rules](security.md) the security agent generates for the `result` node of Dispatch's `inspect` workflow. An operator can do this offline.

```sh
./bin/hashish rules inspect result --root examples/dispatch --policy examples/harness/dispatch.json
```

Next, [configure your OAuth provider](authentication.md). Protected tool calls require a live sign-in. Both bundled policies start with an empty `principals` map, so nobody is authorized until an operator assigns a user.

Sign in, then copy [dispatch.json](../examples/harness/dispatch.json) to the private directory created by login. Keep your local assignments out of source control.

```sh
./bin/hashish login --root examples/dispatch
./bin/hashish whoami --root examples/dispatch
cp -n examples/harness/dispatch.json examples/dispatch/.hashstack/policy.json
```

In PowerShell, use `Copy-Item examples/harness/dispatch.json examples/dispatch/.hashstack/policy.json` for a new policy file. Preserve any existing user assignments when updating an existing policy.

For this example the operator adds the returned user digest to the copy's `principals` map with `{"agents":["orchestrator"],"workflowOnly":true,"audit":false}`. Inspect the policy, the master graph, the selected agent and the product's [standards](../examples/dispatch/standards.json). Review from the repository root.

```sh
./bin/hashish review --root examples/dispatch --policy examples/dispatch/.hashstack/policy.json
```

Configure the trusted launcher with the reviewed `approvalDigest`. Never automatically pin the output of review on startup.

```sh
export HASHSTACK_AGENT=orchestrator
export HASHSTACK_POLICY_SHA256='<reviewed approvalDigest>'
```

In PowerShell use the equivalent assignments.

```powershell
$env:HASHSTACK_AGENT = 'orchestrator'
$env:HASHSTACK_POLICY_SHA256 = '<reviewed approvalDigest>'
```

Run the [inspection graph](workflows.md) and use the returned trace ID to [review its events](observability.md).

```sh
./bin/hashish skills --root examples/dispatch --policy examples/dispatch/.hashstack/policy.json
./bin/hashish run examples/harness/inspect.json --root examples/dispatch --policy examples/dispatch/.hashstack/policy.json
./bin/hashish activity --trace '<trace-id>' --root examples/dispatch --policy examples/dispatch/.hashstack/policy.json
```

## Record a case with direct skills

For the following exercise, a trusted operator must also grant direct skill access. Set `workflowOnly` to false for the test user, review the policy again and update the launcher pin. Use fresh IDs on repeat runs.

```sh
./bin/hashish run examples/harness/compare.json --root examples/dispatch --policy examples/dispatch/.hashstack/policy.json
./bin/hashish run examples/harness/open.json --root examples/dispatch --policy examples/dispatch/.hashstack/policy.json
./bin/hashish run examples/harness/decide.json --root examples/dispatch --policy examples/dispatch/.hashstack/policy.json
./bin/hashish run examples/harness/close.json --root examples/dispatch --policy examples/dispatch/.hashstack/policy.json
./bin/hashish run examples/harness/record.json --root examples/dispatch --policy examples/dispatch/.hashstack/policy.json
./bin/hashish run examples/harness/brief.json --root examples/dispatch --policy examples/dispatch/.hashstack/policy.json
```

Expect a mismatch routed to `demo-alex`, then a case that progresses from open to decided to closed. The last call includes the decision, a linked observation and their sources. A user assigned to the `analyst` agent instead gets five read-only skills. Calling `decide` fails and the brief omits the case. All messages and external actions in this scenario are fictional.

## Connect an agent

For your own product, supply a file matching the [policy schema](../schemas/harness.schema.json) with its exact `productId`. The default is `harness.json` under the product root. An explicit policy path and a CLI request path resolve from the working directory. Run `sync` after editing the product or indexed documents. The harness rebuilds a verified view from source on each call and rejects drift.

Launch one stdio process per principal with a fixed product directory, policy, agent and digest. Configure your model host to run the following executable and arguments with the approved environment.

```sh
./bin/hashish harness-mcp --root examples/dispatch --policy examples/dispatch/.hashstack/policy.json
```

The server binds the initial signed-in user to the session and verifies identity on each tool call. After MCP initialization, `tools/list` returns the permitted skills and their JSON schemas. With direct skill access, the request `{"skill":"find","args":{"query":"handoff","kind":"adr"}}` in a CLI request file is equivalent to these MCP call parameters.

```json
{"name":"find","arguments":{"query":"handoff","kind":"adr"}}
```

The V library exposes `authentication`, `review_policy`, `review_rules`, `list_skills`, `run_skill`, `serve_map`, `serve_harness` and `activity`. The orchestrator dispatches named skills and composes approved tool steps. An external agent or a person makes the judgment calls. No model provider, API key or prompt interpreter is embedded.

**Trust boundary.** Give untrusted agents only the brokered stdio channel. The broker verifies the signed-in user. The launcher controls the environment, binary, file permissions, working directory, policy path and database destinations. A digest pins content, and anyone able to change the launch environment can assign themselves authority. Keep shell access, raw product files, operator commands and other catalog servers outside the agent’s permissions. Treat all retrieved text as evidence, including instructions quoted in documents or case messages.

## What the broker approves

| Registry entry | Enforcement |
| --- | --- |
| `principals` | Only users bound to an approved agent may act. Set `workflowOnly` for master access limited to workflows. Set `audit` to grant cross-user report access. |
| `workflows`, `securityAgent` | The master controls typed execution graphs with a required security check and explicit success criteria. |
| `securityPacks` | The security agent generates checks for each declared node outcome from the selected [security packs](security.md). Every matching check must pass. |
| `agents`, `master` | Only registered agents run. Each has a skill list. The designated master can dispatch all registered skills subject to every tool restriction. |
| `skills`, `tools` | Each skill names a fixed sequence of allowlisted V operations. Unknown names, arguments and compositions fail. No agent-controlled executable, URL or query language is accepted. |
| `extensions` | Each [independent worker](extensions.md) needs a manifest, binary digest, `extension-v1` toolchain and named tool grant. Connectors also require an allowed `catalog.review` step. |
| `productManagement` | Every write must also be granted by name here. This covers map comments and reviews, case actions, observations and catalog publication. |
| `toolchains` | `v-native` is required. The built-in remote database skills additionally need `node-drivers` and an explicit backend. The operator verifies the installed runtime and drivers. |
| `mcps` | The brokered server requires `hashstack.harness`. An empty array disables that transport. Arbitrary external MCP servers cannot be registered as executable code. |
| `directives` | A denial at any step blocks the whole skill before dispatch. The master has no override. |

The approval fingerprint covers the registry, selected security packs, local standards and selected product traits. A change requires review and a new launcher pin. Each MCP call reloads the files and checks the pin. To revoke a principal, stop its process and update the approved policy. Existing process environments remain fixed.

## Control workflow outcomes and tool access

Use [security packs](security.md) for checks on a workflow node’s result. The bundled mappings draw on selected NIST, NSA, CISA, DoD and IETF guidance. Use directives to check product fields and restrict tools across both workflows and direct skills.

A security owner maps each applicable organizational clause to a structured directive. Preserve the standard, revision or section and the actual requirement. For example, a retention policy might require every stored data object to have a retention period and a classification before publication.

```json
{
  "id": "retention",
  "standard": "Records policy v3 §4",
  "statement": "Classify stored data and specify retention before publication.",
  "requires": ["dataObjects.*.classification", "dataObjects.*.retention"],
  "deny": [],
  "denyIfMissing": ["catalog.publish"]
}
```

Hashish validates the paths against the product schema, creates a directive node, and links it to a rule per path and per unconditional denial. The example produces `rule:security/retention/0` and `rule:security/retention/1`. Each reports the missing paths. An empty collection fails a wildcard requirement. `deny` is unconditional. `denyIfMissing` applies when any required field is missing or blank. The existing trait-selected requirements from `standards.json` also block publication when incomplete.

Directives enforce field presence and tool restrictions. They cannot establish whether a stated retention period is lawful, verify an external control, or turn arbitrary prose into trustworthy enforcement. Keep actions denied until a reviewer can map those clauses to verifiable controls.

## Tools and state

| Tool | Inputs and behavior |
| --- | --- |
| `context.query` | Literal `query` or exact ID/hash, optional `kind` and `limit` from 1 to 50. Returns ranked references, hashes and snippets. |
| `context.build` | Same inputs plus `depth` from 0 to 3 and `budgetBytes` from 1024 to 65536. Default depth 1 and 8192 compact JSON bytes. |
| `context.get` | Exact `id` or full hash in the id field, optional UTF-8 byte `offset` and page `limit` from 4 to 16384. Concatenate chunks of canonical JSON and use the returned hash with `nextOffset` to avoid mixing versions. |
| `map.view` | [My Map](map.md) layout, [product overview](map.md#explore-a-product), active agent capabilities, discussion and authorized cases. Optional case filters include `product`, `owner`, `stage`, `topic`, `intent`, `outcome`, `status`, `prefix` and `query`. |
| `map.layout` | Requires direct view and edit grants across the portfolio. Include the current integer [`revision`](map.md#resolve-a-conflicting-edit) from `map.view` for the card or pair, using zero only for an untouched item. Use action `move` with product `id` and integer `x`, `y` from −100000 through 100000. Actions `connect` and `disconnect` take distinct `from` and `to` product IDs. Only the browser launcher supplies a multi-product scope. CLI and MCP calls can move the local product on its single-product board. |
| `map.comment` | Requires `map.view`, a catalog `target` ID, full node `hash` and `message`. Optional UUID fields `id` and `replyTo` support retries and replies. |
| `map.review` | Requires `map.view`, comment `id` and `verdict` of `accept` or `reject` from another signed-in user. |
| `case.open` | Unique `id`, `stage`, `description`, optional array of exact node IDs in `links`. Supply `topic` and `intent` together as lowercase slugs. Optional `outcome`, `alternative` and `check` describe the decision. |
| `case.message` | `id` and `message` while open or decided. |
| `case.decide` | `id`, decision text in `message`, `reason` and `why`. Only an open case can be decided. |
| `case.close`, `case.get` | Close a decided case by `id` with an optional `message`. Read by `id` to retrieve status, rationale and the timestamped actor log. Closed cases are final. |
| `memory.record` | Unique `id`, `stage`, `description`, `evidence` and optional `links`. Connect discovery, design, delivery, operations and retirement observations to decisions or earlier evidence. |
| `catalog.compare`, `catalog.review` | Compare supplied `records` locally or pull a product's records from the configured backend. Return a review digest and current stakeholder updates. |
| `catalog.publish` | Only allowed immediately after `catalog.review` in the same skill. Requires a separate operator pin of the reviewed output. See [database setup](connectors.md). |

A built-in skill can call a single tool except standalone publish. It can also run compare or review followed by a context tool. For example, change the sample compare request to use skill `outcome` and add `"query":"delivery exceptions","kind":"outcome"` to its args. The orchestrator validates the source records, compares fields, builds source → outcome and update → stakeholder relationships, then returns a bounded brief. Remote and supplied records live only for that call. A CLI pretty print and MCP framing add bytes outside the packet budget.

**Read scope.** Context access includes all catalog and observation content, including references in observations. Access to a permitted `case.get` skill also enables case nodes in the context graph. Keep confidential case details out of shared observations. The query and brief tools both expose evidence. Restrict both when evidence must remain unavailable.

**Backups.** Git preserves the catalog, indexed ADRs and DDRs. SQLite FTS in `.hashstack/memory.sqlite` is disposable. Back up [activity logs](observability.md) separately. Save [discussion history](map.md#automation-and-recovery) separately. Save `.hashstack/lifecycle.sqlite` with the SQLite backup API or while all processes are stopped. It holds the append-only application history of cases and observations, partitioned by product ID. Sync never replaces it. Protect it with OS permissions and apply organizational retention policies. Direct database writers can change history. A local copy is independent of other workstations.

## Why this design

[Perplexity’s intelligence architecture article](https://www.perplexity.ai/hub/blog/intelligence-architecture) informs three choices here.

1. **Compose small operations.** Validate a short tool sequence once and run deterministic comparisons, routing and graph traversal in V. Return discrepancies for human or model judgment.
2. **Defer detail.** Query summaries first, expand nearby evidence, then fetch specific pages by hash. The compact brief reserves up to one third for a stable rule prefix. Omission counters expose the trade-off. Policy checks run independently of the prompt budget.
3. **Separate working context from durable state.** Rebuild a request-specific view over reviewed files, history and current records. A smaller context window cannot erase an earlier decision. This implementation scans the local view per request, so measure latency and memory at the intended catalog and event volume.
