# Run reviewed domain extensions as independent workers

Status is implemented and awaiting maintainer review.

## Context

A team needs to deploy a new deterministic operation independently of the harness release. The master still needs to enforce the grants in [[adr:0004-broker-harness-skills]] and the node checks in [[adr:0006-bind-controls-to-node-outcomes]].

## Decision

Use a versioned, single-request JSON protocol with closed input and output declarations. The reviewed registry associates a capability with a binary digest. The trusted launcher controls the installation directory. The host validates identity, grants and arguments before launching the program, verifies the installed bytes on every use and validates its result. The security agent and the orchestrator retain control of the graph and release. See [[document:docs/extensions.md]].

## Consequences

A team can test and distribute its V program separately. Every artifact change requires review, including builds for another platform. A launch incurs a digest check and process startup. Operators must trust or isolate the code, secure the installation and temporary directories, and supply the operating system restrictions needed by their deployment.
