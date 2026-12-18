# ADR 0001 · SQLite for local product memory

Status: Implemented in Hashstack 0.1

## Context

A product needs a reviewable catalog in Git, ranked text search, stable references, content lookups and traversal between decisions, contracts and product facts. A developer should be able to rebuild the entire index offline. The expected workload is one product with one writer and several local readers.

## Options examined

| Option | Fit for this workload |
| --- | --- |
| JSON files alone | Already required for source control. Ranked prefix search and reverse links would require custom indexing or repeated scans. |
| SQLite with FTS5 | One local file. Indexed nodes and directed edges, prefix queries, BM25 ranking, snippets and transactions. The tested Node 24 build includes both SQLite and FTS5. |
| DuckDB with FTS | Strong fit for analytics. Its full-text search uses an extension that autoloads from an extension repository by default. The documented FTS index requires refreshing when its input changes. Adds packaging work for offline initialization. |

## Decision

Use Node's built-in `node:sqlite`. Put one product in each database. Keep the data model explicit with a node table, a directed edge table indexed in both directions, a full-text table and snapshot metadata. Use exact indexed IDs and hash prefixes for retrieval, then quoted prefix terms with BM25 for lexical searches. The three read-only MCP tools never execute caller-provided SQL, resolve arbitrary file paths or fetch remote documents.

A SHA-256 node hash covers the ID, kind, title, source and data serialized as JSON with sorted object keys. Arrays retain their order. The snapshot digest covers sorted nodes and edges, standards and the decision location. Generation time is excluded. Hashes support equality and change detection. They convey neither semantic similarity nor authenticity.

Sync builds a replacement file in a transaction and renames it into place. Reopening checks the current source against the saved digest. Files remain authoritative and can rebuild an absent index. Treat the cache as private, trusted local data. It contains the full searchable text and has no per-user access control.

## Consequences

Each open reads the relevant sources to reject stale results. Reuse a verified handle for repeated in-process queries. A large corpus would warrant incremental indexing and measurement of open time. Reconsider the storage design for multi-host writers, large cross-product traversals or semantic retrieval. No embedding model, vector database or background server is needed for this scope.

## Sources

- [Node.js SQLite API](https://nodejs.org/api/sqlite.html) documents synchronous database access and read-only mode.
- [SQLite FTS5](https://www.sqlite.org/fts5.html) documents prefix queries, ranking and snippets.
- [Appropriate uses for SQLite](https://www.sqlite.org/whentouse.html) describes the local application case and concurrent writer constraints.
- [DuckDB full-text search](https://duckdb.org/docs/stable/core_extensions/full_text_search.html) describes extension loading and index refresh behavior.
