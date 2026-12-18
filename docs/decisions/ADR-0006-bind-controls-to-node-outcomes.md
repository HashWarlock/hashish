# Bind reviewed controls to each declared node outcome

Status is implemented and awaiting maintainer review.

## Context

The workflow in [[adr:0005-authenticated-workflows]] controls execution order and result types. A string can still contain the wrong record or a credential. Different organizations need different release checks, and an operator needs to explain a decision after the run.

## Decision

Maintain hashish separately from the upstream catalog CLI and retain the product format. Load embedded or product-local data packs. Each control names its source and the organization’s chosen predicate. Compile the union of exact kind and outcome matches, require coverage and pin the complete packs with the registry. Only the security agent can evaluate these rules. See [[document:docs/security.md]].

## Consequences

Operator review is reproducible offline. Changing a mapping requires reapproval. Old workflows need explicit outcomes. Arbitrary organizational prose needs human interpretation and testing before it can become executable policy. Direct skill grants, source access and log retention remain separate responsibilities.
