# Authenticate harness users and validate master workflows

Status is implemented and awaiting maintainer review.

## Context

An agent name alone cannot identify who initiated a product decision. The master also needs a way to delegate bounded work, check security controls and verify completion before releasing an answer.

## Decision

Extend [[adr:0004-broker-harness-skills]] with an OAuth device login and live OpenID Connect UserInfo validation. Bind the digest of issuer and subject to agent grants in the reviewed registry. Keep the launch environment under operator control. The developer catalog interface remains a separate OS trust boundary.

Define workflows as reviewed acyclic graphs. Validate typed inputs, context, the security gate and delegated skills before projecting typed outputs. Release results only after the exit conditions pass. Keep graph workers read-only and support workflow-only user grants.

Write pseudonymous activity and timing events to [[data:Audit events]]. Correlate delegated work with the initiating principal and a trace ID. Keep audit data outside the searchable context graph.

## Consequences

Protected calls require the identity provider and a writable audit store. A broken audit store prevents new work. If an operation commits before the completion log fails, inspect state before retrying. Protect the local credential, logs and backups with OS access controls. See [[document:docs/authentication.md]], [[document:docs/workflows.md]] and [[document:docs/observability.md]] for setup and recovery.
