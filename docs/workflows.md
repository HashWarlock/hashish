# Master orchestration graphs

A workflow defines which evidence the master may collect, which agents may handle it, and what must be true before a caller receives a result. Both [Hashish](../harness.json) and [Dispatch](../examples/harness/dispatch.json) ship an example named `inspect`. It selects one matching record, checks the evidence, then reads that exact version by hash. The result includes the source, the first page of the record and the trace ID.

```mermaid
flowchart LR
    I["Input<br/>query"] --> C["Context<br/>build bounded brief"]
    C --> S{"Security agent<br/>sufficient evidence<br/>and clean controls?"}
    S -->|Yes| A["Worker<br/>fetch by hash"]
    A --> O["Output<br/>select and type fields"]
    O --> E{"Exit criteria<br/>all pass?"}
    E -->|Yes| R["Return output<br/>and trace ID"]
    S -->|No| F["Stop and log"]
    E -->|No| F
```

The diagram shows the dependency order. The security agent also checks the outcome of **every node**, including the input and output nodes. A failed rule stops the graph before any dependent node can consume the result.

[Dispatch triage](../examples/extensions/README.md) demonstrates two independently built worker nodes in sequence. Review checks each binding against the known top-level types of workflow inputs and extension outputs. A source connector exposes the host-generated review fields. Dynamic nested selections are checked during execution.

## Inspect the generated rules

From the repository root, an operator can inspect the release checks before signing in.

```sh
./bin/hashish rules inspect result
```

The arguments are the workflow name and the node ID. Here the node ID is `result`, its kind is `output` and its declared outcome is `released-record`. Review the [security packs and control mappings](security.md) along with the output fields. The working directory selects the product by default. Use `--root` and `--policy` to review another product.

## Run a graph

1. [Sign in](authentication.md) and have the operator assign the verified user identifier to the master agent. In the repository root, the master is `coordinator`. In Dispatch it is `orchestrator`.
2. The operator runs `hashish review` against the updated policy and configures `HASHSTACK_POLICY_SHA256` and `HASHSTACK_AGENT` in the launcher. An invalid graph fails review. Every policy change, including changing user assignments, changes the approval digest.
3. Use `hashish skills` to see the permitted names and input schemas. Only the master can invoke workflows. Run `hashish run request.json` with a request such as the following.

```json
{
  "workflow": "inspect",
  "args": { "query": "product:hashish" }
}
```

For MCP, call `workflow.inspect` and pass only the `args` object as the arguments. For Dispatch, use the [sample CLI request](../examples/harness/inspect.json) and [setup commands](harness.md). Examine `traceId` from a successful run or the trace ID on an execution error with `hashish activity --trace <uuid>`. [Activity reports](observability.md) identify the acting user, delegated agents, each step's duration and where the run stopped.

### Grant access to workflows only

For a user who should not have direct access to underlying skills, use a principal entry like this one in the root policy. Substitute the user ID returned by the identity provider flow.

```json
{
  "principals": {
    "sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef": {
      "agents": ["coordinator"],
      "workflowOnly": true,
      "audit": false
    }
  }
}
```

This grant enables all approved workflows for the master. Raw skill calls fail on both transports, even if the user knows the skill name. Omit `workflowOnly` or set it to false only when the user may also call the agent's individual skills. The master normally has all registered skills subject to directives. The user does not receive an independent grant to impersonate the workers.

## Define the nodes

Each key under `workflows` names one graph with a `description` and a `nodes` array. Every node has an `id`, a `kind`, a declared `outcome` and a `needs` array of predecessor IDs. Choose an outcome that describes the result this node must produce. The security agent selects checks from `securityPacks` using the node kind and outcome. Declare 6–32 nodes. The planner sorts by dependencies and uses node IDs to break ties. It rejects cycles, missing dependencies, disconnected workers, unreachable gates, extra properties and unavailable agent grants.

| Kind | Example outcome in `inspect` | Required configuration | Enforcement |
| --- | --- | --- | --- |
| `input` | `validated-query` | `fields` maps required names to types. `needs` is empty. | Reject missing, extra or mistyped arguments. |
| `context` | `sourced-context` | `agent`, `skill`, `args` | Use an approved worker's `context.build` skill. Check its declared inputs and byte budget. |
| `security` | `access-decision` | `agent`, `minEvidence`, `requireClean` | The dedicated security agent evaluates the context before workers execute. |
| `agent` | `verified-record` | `agent`, `skill`, `args` | Execute a registered worker's read-only skill. Every worker must depend on the security check. Multiple workers can branch and join. |
| `output` | `released-record` | `fields` maps each result name to a `path` and `type`. | Wait for all workers. Select only declared values and check their types. |
| `exit` | `completed-run` | Nonempty `criteria` array | Require every condition to pass before releasing the projected output. |

Use each kind once except `agent`, which must occur at least once. Names of graphs and nodes start with a lowercase ASCII letter, followed by lowercase letters, digits, underscores or hyphens, up to 48 characters. Field names are case sensitive. Supported types are `string`, `integer`, `boolean`, `array` and `object`. Object and array checks validate the outer type. Each delegated skill also validates its own arguments.

Bindings read only ancestor results. In the example, `briefing.evidence.0.hash` selects the first evidence hash from the context builder. Missing items, selector errors or a changed record cause the workflow to fail. A hash identifies the exact record. A lookup by ID can return a later version. Exit conditions have a `field` from the output and one of these operations.

- `nonempty` requires a nonblank string, a nonempty array or a nonempty object.
- `equals` compares the result with a typed `value`.
- `atLeast` compares an integer result with a minimum integer `value`.

Direct integer comparisons with `equals` or `atLeast` require both operands to be in the exact JSON integer range from −9,007,199,254,740,991 through 9,007,199,254,740,991. Review rejects unsafe thresholds. Execution rejects unsafe results before comparison. This prevents distinct large integers from satisfying a criterion through floating-point rounding.

At runtime, a node can use only completed dependencies. Every node must pass its reviewed rules before the orchestrator records its result. The final exit has its own rules, which can withhold output even after all criteria pass. See the [proof coverage and assumptions](platforms.md#formal-verification).

## Security and execution limits

Select 1–16 packs for a policy with workflows. Omit packs when no workflows are defined. The `securityPacks` list can include `builtin:nist`, `builtin:nsa`, `builtin:cisa`, `builtin:dod`, `builtin:ietf` and organization mappings selected as `local:<id>`. Review these [mappings](security.md) before granting access. A user with separate direct skill grants can call those skills outside the graph. Set `workflowOnly` when all work must go through node checks.

The named `securityAgent` must be a registered agent with no skill grants or direct user assignments. It implements deterministic checks in V. `minEvidence` counts returned evidence entries from 0 to 50. `requireClean` checks the full catalog's missing requirements and every directive's required fields, including rules omitted from a brief. A denial from the capability broker always applies. These checks do not establish the truth of retrieved text.

Worker availability means a registered local agent with the necessary grant and a permitted tool sequence. The master checks availability before starting and reauthorizes each worker call. Execution is sequential in dependency order. Context and worker data stay within that run. The graph permits read-only skills so a failed final condition cannot leave a case write or publication behind. Approved direct skills remain the path for mutations. External reads can still make network requests. Review the actual bindings, destinations and declared outputs before approving a graph.
