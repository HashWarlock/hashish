# Route typed messages between approved workflow nodes

Status is implemented and awaiting maintainer review.

## Context

The master in [[adr:0005-authenticated-workflows]] runs every worker in a reviewed graph. A team may need different outcome rules for urgent and standard cases. A security rejection must always stop execution, even when a default route exists.

## Decision

Keep dependency order in `needs` and add optional, ordered edges to the reviewed workflow. Only the orchestrator constructs a message. After the source passes its rules, the first matching case selects one destination. The message contains a snapshot of just the declared fields. The broker checks the destination grant and the receiving skill's input schema before the worker receives those arguments.

Each candidate has a ruleset under [[adr:0006-bind-controls-to-node-outcomes]]. Only the selected worker runs. The output joins the selected result with every mandatory result. The master verifies delivery, completion, the exit criteria and the exit rules before release.

## Consequences

Changing a case, its order or a binding requires fresh approval. The existing workflow format keeps its all-worker execution semantics. Messages live in one invocation and disappear when it ends. There is no transport service, persisted queue or replay. Activity can identify the selected route without storing its payload. See [[document:docs/workflows.md]] for the supported topology and [[document:docs/platforms.md]] for verification coverage.
