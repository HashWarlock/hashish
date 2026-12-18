# Run Hashstack in native V

Status is implemented on the migration branch and awaiting maintainer review.

## Context

The command, catalog checks and MCP tools previously depended on Node.js 24, Ajv and a TOML package. A developer working on a V product should be able to build and run these operations with the V toolchain and system SQLite.

## Decision

Use the existing `v-cli` bootstrap and [[technology:vlang]] for the toolkit itself. Use V's JSON and TOML modules, the subset of JSON Schema used by the embedded schemas and SQLite's C API. Keep the native CLI, MCP and graph in one executable. Keep the original Node library available for existing consumers and migration comparisons through an optional mise profile.

A V wrapper around Node would still require a JavaScript runtime. Bundling another SQLite copy would add a separate dependency to maintain. The host library must provide FTS5. GitHub import additionally requires curl or an authenticated GitHub CLI.

## Verification and consequences

Preserve the schema, graph IDs, hashes, queries and SQLite layout described by [[adr:0001-local-memory]]. Compare a real catalog across both runtimes and check stale reads and pin drift. Extend the V validator and tests together if new schema keywords are introduced. No existing product needs to change its selected starter to use this release.
