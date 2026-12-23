# Delivery Pipeline solution architecture

A release reviewer needs to know which services are ready, which need attention and what evidence would change the decision. Delivery Pipeline converts the [System Inventory report](../../system-inventory/docs/inventory.md) into a reviewable plan for every declared service. Each service retains its own API, gateway technology, backend and operational measurements.

## How a service moves through review

1. **Plan the interface.** Turn the declared contract and operations into an indexed table. List what the team must verify about requests and responses.
2. **Plan routing and handling.** Group those operation indexes into gateway routes and backend handlers. A reviewer can trace each operation through both plans.
3. **Evaluate the evidence.** Inspect authentication, gateway exposure, transport and critical findings. Evaluate test counts, failures, coverage and latency independently so the service owner can see every blocking issue in one report.
4. **Decide readiness.** A service must satisfy mapping, security and quality criteria. The portfolio is ready only when every service is ready and there are no outstanding issues.

## Worked review

The [portfolio fixture](../../fixtures/portfolio.json) has ten services. Seven pass and three need attention.

| Service | Evidence | Follow-up |
| --- | --- | --- |
| `billing` | One critical finding | Resolve the finding and repeat the security assessment. |
| `fulfillment` | Two failed tests, 72% coverage and 650 ms latency | Repair the failures, extend coverage and rerun the workload. |
| `returns` | Public endpoint with no gateway, TLS or authentication | Configure and test each protection or reconsider the exposure. |

The [ready fixture](../../fixtures/ready.json) shows updated evidence for the same services. Compare inventory digests to identify changes. In production, require independent proof of remediation before accepting a replacement report.

## Scope of the decision

The output is a set of JSON artifacts for review. The CLI never pushes a gateway configuration, executes generated handlers, runs a security scan or deploys a service. Readiness reflects supplied evidence and the [documented checks](delivery.md). A release owner must separately verify its origin, check any organizational requirements and authorize deployment.

The owner, approver and support identities in this catalog illustrate responsibilities. The Vroom policy initially grants access to nobody. Once local access has been reviewed, a mapper can discuss a blocking issue and a curator can connect the resulting decision to the product record. Reference the run digest and service ID so another reviewer can reproduce the decision.

Graph records include [[product:delivery-pipeline]], [[external:system-inventory]], [[component:Delivery decision]] and [[data:Delivery report]].
