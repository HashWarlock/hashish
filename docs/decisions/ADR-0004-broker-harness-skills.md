# Broker agent skills and separate durable decisions from working context

Status is implemented and awaiting maintainer review.

## Context

The Git catalog and disposable FTS index work for developers who can read an entire product. Agent sessions need narrower grants, evidence with provenance and durable decisions. A stale system of record can affect a business outcome even when the catalog meets every local standard.

## Decision

Build a separate, opt-in harness in [[technology:vlang]]. Bind a product, master agent, named skills, tools, runtime and structured security directives to a reviewed policy fingerprint. Recheck each skill and its dependencies on every invocation. The launcher supplies identity and approvals. Keep the read-only developer interface from [[adr:0002-run-hashstack-in-native-v]] separate.

Store [[data:Lifecycle history]] as events in a dedicated SQLite database. Compose those events with the verified catalog, active controls and selected source records for a single request. The V tools perform comparisons, traversal and routing deterministically. An external agent chooses a skill and can ask for more evidence. Publish a reviewed stakeholder queue through optional official database drivers. Source owners remain responsible for corrections.

## Consequences

A sync can still replace the index safely. Operators now need a backup policy for history, a trusted launcher for agent processes and separate database credentials for the optional connectors. A local filesystem user can bypass the broker. External consumers must handle the queue idempotently. See [[document:docs/harness.md]] for the operational contract.
