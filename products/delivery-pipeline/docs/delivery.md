# Delivery report v1 output contract

`hashish pipeline delivery` writes a `hashish.delivery-pipeline/v1` JSON document. The root contains `schema`, `inventoryDigest`, `catalogDigest`, `policy`, `summary`, `services`, `ready` and `digest`. The inventory digest identifies the source report. The catalog digest identifies the security standards used for stage guidance. The summary counts services, ready services, blocked services, operations and issues.

Each service carries its `id`, `stack`, source `serviceDigest`, six `stages`, `ready`, an `issues` array and its own `digest`. A report or service digest covers that object with only its own digest removed. Each issue identifies a stage, a stable code and a corrective action.

## Stage artifacts

Each stage includes `id`, `needs`, `inputDigest`, `result`, `outputDigest` and `guidance`. Result schemas follow `hashish.delivery-<id>/v1`. The [technical design](TAD.md) explains the dependency digests.

| Stage ID | Result |
| --- | --- |
| `api` | Declared type, protocol, contract, request and response guidance, and operations with a zero-based index, method, target and selector. |
| `gateway` | Gateway type and family, exposure, TLS, protocol, transport, route kind, service, configuration guidance and routes grouped by method. |
| `backend` | Type, store, stack, adapter, integration and storage guidance with bindings grouped by handler. |
| `security` | Authentication mode, critical finding count, named checks and readiness. |
| `quality` | Coverage, tests, failures, latency, checks and readiness. The `validation` list suggests tests for the stack, protocol and authentication mode. |
| `exit` | Named exit criteria and the final readiness decision. |

Route and binding groups refer to the same API operation indexes. For example, `GET /parcels/{id}` becomes a path selector with method `GET`. A bare HTTP operation ID uses `from-contract` until the reviewer resolves its binding. Resolve actual request and response schemas from the authoritative API specification.

## Release checks

The exit stage requires complete mappings and passing security and quality checks.

| Issue code | Requirement |
| --- | --- |
| `mapping-incomplete` | Every operation has exactly one route and one handler binding. Investigate an internal mapping failure if this appears. |
| `gateway-required` | A public service declares a gateway. |
| `tls-required` | Public services and services using mutual TLS enable TLS. |
| `auth-required` | Authentication uses OAuth 2, OIDC, mutual TLS or an API key. |
| `critical-findings` | The critical finding count is zero. |
| `tests-required` | At least one test ran. |
| `tests-failed` | No test failed. |
| `coverage-low` | Coverage is at least 80 percent. |
| `latency-high` | Reported latency is at most 500 milliseconds. |

Exit status 0 indicates a ready delivery result. Status 2 from `delivery` or `run` indicates a completed evaluation with a blocked result. Preserve the JSON, assign each action to the appropriate service owner, then evaluate fresh evidence. Treat a command error as a failed evaluation and correct its cause before making a release decision.
