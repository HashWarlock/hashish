# Review catalog discussion before using it as context

Status is implemented and awaiting maintainer review.

## Context

A product team needs to discuss evidence before deciding what to do. An observation may apply to only one revision of an interface or owner record. A conversation can include disputed statements. Publishing every message as durable evidence could spread an obsolete claim across future decisions.

## Decision

Keep product discussion in a separate SQLite event store under the same local trust boundary as [[adr:0001-local-memory]]. The map exposes the current catalog labels, the discussion and any cases the reader can access. A comment names one catalog node and its full revision digest. Only a different signed-in principal with a review grant can accept a comment for context. The projection retains its untrusted status and checks freshness against the current graph on every read.

Rebuild an in-memory decision index from authorized case histories and linked observations. Group matching intent by versioned stage, topic and intent segments. Append the product and case identifiers for stable lookup within a classification. Hash the canonical case projection and compressed path nodes separately from the existing catalog digest. Use exact facet postings to narrow a prefix interval before searching text.

## Consequences

Readers can recover the reason for a decision and compare related work without exposing draft discussion to ordinary context queries. Each product keeps its own approval and telemetry. Read cost includes projecting the authorized histories on every refresh. A map root describes those case revisions only. An independently trusted root is required for integrity comparisons. The application has no distributed synchronization or consensus service. See [[document:docs/map.md]] for role setup, limits and recovery.
