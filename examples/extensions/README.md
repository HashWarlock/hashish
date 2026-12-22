# Run the Dispatch extensions

This example builds four independent V executables and assembles a separate Dispatch product. The [interface guide](../../docs/extensions.md) describes the registry and wire format. The [SDK](../../sdk/extension/README.md) also works in a separate V project.

| Example | What to change |
| --- | --- |
| [Custom agent](custom-agent/agents.json) | Grant the dispatcher scoring and routing skills. Give the observer feed and summary access. |
| [Custom skill](custom-skill/registry.json) | Declare typed manifests and compose the feed with catalog review. |
| [Custom tool](custom-tool/main.v) | Turn priorities from 1 to 5 into a boolean urgency decision. |
| [New domain](new-domain/routing/routing.v) | Choose a queue in a separate V module with a proved postcondition. |
| [Custom connector](custom-connector/main.v) | Return a stale directory record for the current product. The host generates the stakeholder update. |
| [Telemetry exporter](custom-telemetry-exporter/main.v) | Render aggregate completions and denials as text. |
| [Workflow nodes](custom-workflow-node/triage.json) and [conditional edges](custom-workflow-node/dispatch.json) | Pass the urgency score to a queue worker or choose between two nodes that use the same worker. |
| [Triage policy](custom-security-standard/triage.json) and [Dispatch policy](custom-security-standard/dispatch.json) | Block ordinary work in triage. In Dispatch, check each branch’s queue before release. |

## Build and inspect offline

From the repository root, [build the CLI](../../docs/platforms.md) and install Node.js 24 for the two setup scripts. Neither setup script requires npm packages. Pick a fresh directory for each run. These commands leave other products and installed workers alone.

```sh
demo=$(mktemp -d)
export HASHISH_EXTENSIONS_DIR="$demo/workers"
product="$demo/dispatch"
node examples/extensions/build.mjs
node examples/extensions/prepare.mjs "$product"
./bin/hashish review --root "$product"
./bin/hashish rules triage score --root "$product"
./bin/hashish rules dispatch score --root "$product"
./bin/hashish rules dispatch standard --root "$product"
```

On Windows use PowerShell after setting up the compiler and runtime DLLs.

```powershell
$demo = New-Item -ItemType Directory -Path (Join-Path $env:TEMP ([guid]::NewGuid()))
$env:HASHISH_EXTENSIONS_DIR = Join-Path $demo.FullName 'workers'
$product = Join-Path $demo.FullName 'dispatch'
node examples/extensions/build.mjs
node examples/extensions/prepare.mjs $product
.\bin\hashish.exe review --root $product
.\bin\hashish.exe rules triage score --root $product
.\bin\hashish.exe rules dispatch score --root $product
.\bin\hashish.exe rules dispatch standard --root $product
```

The generated `harness.json` contains the local binary digests and an empty principal map. The setup explicitly permits local feed review. It grants no remote driver, backend or publication. Compare `triage.urgent-only` with `dispatch.score-fields`. Each workflow uses a distinct score outcome so operators can approve different behavior for the same worker. No sign-in is needed for review.

## Run the approved workflows

After [configuring OAuth](../../docs/authentication.md), use `./bin/hashish login --root "$product"` and `./bin/hashish whoami --root "$product"`. The operator should assign the returned user digest in the generated product's `harness.json`.

```json
{
  "principals": {
    "sha256:<user digest>": { "agents": ["orchestrator"], "workflowOnly": true, "audit": false }
  }
}
```

Review the policy again with `./bin/hashish review --root "$product"`. Check the binaries, grants and rules and configure the trusted launcher with the resulting approval digest. In PowerShell use `$env:HASHSTACK_AGENT` and `$env:HASHSTACK_POLICY_SHA256` for the two environment assignments below.

```sh
export HASHSTACK_AGENT=orchestrator
export HASHSTACK_POLICY_SHA256='<reviewed approvalDigest>'
./bin/hashish run examples/extensions/custom-workflow-node/run.json --root "$product"
./bin/hashish run examples/extensions/custom-workflow-node/expedite.json --root "$product"
./bin/hashish run examples/extensions/custom-workflow-node/standard.json --root "$product"
./bin/hashish run examples/extensions/custom-workflow-node/denied.json --root "$product"
```

| Request | Workflow | Priority | Expected output or denial |
| --- | --- | --- | --- |
| `run.json` | `triage` | 5 | `{"queue":"expedite","approved":true}` |
| `expedite.json` | `dispatch` | 5 | `{"queue":"expedite","approved":true}` |
| `standard.json` | `dispatch` | 2 | `{"queue":"standard","approved":true}` |
| `denied.json` | `triage` | 2 | `triage.urgent-only` denies the score before routing. |

Dispatch sends only `score.urgent` to the selected node. A true value selects `urgent-route` and a false value takes the default `standard-route`. The security agent checks the returned queue against the selected branch. Any denial ends the run. The output reads the selected queue through `paths`, and exit requires a nonempty queue and approval.

Use the trace ID from a result or error to inspect that run.

```sh
./bin/hashish activity --trace '<trace-id>' --root "$product"
./bin/hashish telemetry --trace '<trace-id>' --root "$product"
```

In a successful Dispatch trace, look for `edge.delivered` with the selected edge ID in `node`. Only the selected queue node should have a `skill.route` success. The telemetry report groups message events under `edge` without exposing the payload.

## Try direct skills separately

Direct grants intentionally allow skipping the triage graph. For a separate test principal, assign `{"agents":["dispatcher","observer"],"audit":false}`, review again and supply the new approval digest. Sign in as that user. Choose the assigned agent for each request.

```sh
export HASHSTACK_AGENT=dispatcher
./bin/hashish run examples/extensions/custom-skill/score.json --root "$product"
./bin/hashish run examples/extensions/custom-skill/route.json --root "$product"
export HASHSTACK_AGENT=observer
./bin/hashish run examples/extensions/custom-skill/feed.json --root "$product"
./bin/hashish run examples/extensions/custom-skill/summary.json --root "$product"
```

Expect an urgent classification, a standard queue for the separate nonurgent fixture, a review of one stale record and a report of the signed-in user's own totals. The observer cannot call `score`. Discovery through `hashish skills` and MCP follows the same grants.

## Test without a company account

```sh
.tools/v/v -cc gcc test sdk/extension examples/extensions
bash scripts/verify.sh
node --test test/integration/oauth.test.mjs
```

Use `clang` on macOS. The last command uses the compiled CLI and a Linux-only loopback OAuth provider. It builds temporary worker binaries, exercises both Dispatch branches and the triage denial, checks CLI and MCP grants and confirms that a modified binary stops working in an active session.
