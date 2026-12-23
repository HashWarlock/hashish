# Use a complete, versioned inventory for the delivery handoff

## Decision

System Inventory accepts one complete service manifest, sorts normalized identifiers and publishes [[api:exposes:Inventory v1]]. The consumer validates the report again. The producer retains submitted measurements even when they indicate a release problem.

## Why this boundary matters

Inventory and release readiness answer different questions. If inventory dropped a service because it had a failing test, a portfolio report might count every remaining service as ready. A failed test is useful evidence. By contrast, two entries with the same normalized ID leave ownership of the measurements ambiguous, so the entire manifest must be corrected.

## Consequences

A producer and consumer can run separately with the same document. A reviewer can compare service digests between runs. A malformed record delays the full batch until its owner supplies a valid declaration. A future incompatible schema needs a new version and an explicit consumer migration.
