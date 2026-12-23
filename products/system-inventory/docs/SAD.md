# System Inventory solution architecture

A service owner needs to know which interfaces a change touches before planning delivery. One team reports a REST API behind Kong, another reports a gRPC service in a mesh. System Inventory converts both declarations into one ordered portfolio while retaining the distinctions that affect routing and review.

## What a reviewer receives

- Each service has one normalized identifier. Reviewers can compare that service across exports using its content digest.
- Each API retains the declared type, contract and operations alongside a derived protocol. Each gateway retains its implementation and a comparable family.
- The inventory carries the submitted security and quality measurements, including failed tests and critical findings. [Delivery Pipeline](../../delivery-pipeline/docs/SAD.md) evaluates those measurements against release criteria.

For example, changing one service's test count changes its digest and the inventory digest. Reordering the services leaves both unchanged. This lets the delivery reviewer distinguish changed evidence from changes in export order.

## Boundaries and accountability

The service team supplies a [versioned manifest](input.md) and verifies the measurements against its source records. The CLI reads this file locally. It never follows the contract paths, calls an API or probes a gateway. The [result](inventory.md) describes declared state. Before using it for a release, confirm where the manifest came from and when the measurements were collected.

If one declaration is malformed, correct the export and submit the complete set again. Returning a partial set could make a missing service disappear from a release review. A valid service with poor measurements remains visible for remediation.

## Review workflow

The catalog's owner, approver and support identities are illustrative roles. Each deployment must assign its own owners. The bundled policy starts with no signed-in principals. After approval, a mapper can discuss the relevant record in a product Vroom. A curator can document a classification decision and link it to the [technical design](TAD.md). Keep sensitive exports out of public catalog files.

Graph records include [[product:system-inventory]], [[data:Inventory report]] and [[external:delivery-pipeline]].
