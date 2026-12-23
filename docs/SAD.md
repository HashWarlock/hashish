# Hashish · Solution architecture

[[product:hashish]] lets an operator decide which skills a signed-in person can use and which results the master orchestrator can release. A product team can trace a decision to evidence, assign a case and verify the outcome against its systems of record.

The standalone harness includes the V catalog and graph runtime from [HashWarlock/hashstack](https://github.com/HashWarlock/hashstack). A deployment needs a product directory, the harness executable and a trusted launcher. It can run independently of the upstream checkout. The early architecture decisions in this repository describe the origin of the shared catalog format.

## From policy to a verified result

1. A product owner maintains [[data:Catalog]] and its standards in Git. A security owner selects [[data:Security packs]] and defines outcomes for the workflow nodes. An operator reviews the generated checks and configures a policy digest in the launcher.
2. A user signs in through the [[external:identity-provider]]. The capability broker combines that user's grants with the selected agent's approved operations. A trusted host can run [[mcp:exposes:hashish]] for one signed-in user and one product.
3. The master validates the input, builds a bounded brief and requires the security agent to check the evidence before delegating work. The security agent applies the [generated rules](security.md) to each node's actual result. A failed rule stops the workflow before a downstream node can use the result.
4. An approved [switch](workflows.md#route-a-message-to-one-worker) can send a typed message to one of several workers. The master records which route ran and checks that the selected worker completed.
5. Only the projected fields can reach the caller, and only after the exit criteria pass. [[data:Audit events]] connect the request to the initiating user, delegated agents and timing. Operators need a separate auditor grant to inspect other users' activity.

## Product lifecycle and integrations

The [Dispatch walkthrough](harness.md) illustrates a stale owner in a service directory. The master can inspect a record through an approved workflow. Separate direct skills let an authorized user record a case, its decision and the follow-up observation. A product operator can enable a review against [[external:mongodb]] or [[external:neo4j]] and authorize publication of a stakeholder queue. Source owners remain responsible for corrections.

[My Map](map.md) lets signed-in teammates arrange products on a shared canvas, connect them and review discussions attached to catalog revisions. Each product controls who can inspect cases, comment, review or record decisions. Editing the shared layout requires a grant from every product on the board.

## Boundaries and recovery

Give agents only the brokered interface. Operating system access to the launcher, files or databases can bypass application permissions. Each OS user has one [[data:User session]] in the [system credential store](authentication.md#session-lifecycle-and-boundaries), shared across products. Use a separate OS profile per person and sign in again on a new host. Keep credentials out of product backups. An inaccessible credential store, provider outage or unavailable audit writer blocks protected operations. Local checks and policy review remain available.

Git preserves the product record, standards and architecture decisions. Rebuild the [[data:Memory index]] with `hashish sync`. Back up [[data:Lifecycle history]] and the [activity database](observability.md) separately. Losing either durable database removes information that a catalog sync cannot restore.
