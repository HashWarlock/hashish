# Keep catalog hashes stable

Status is implemented on the migration branch and awaiting maintainer review.

## User need

A saved hash in an MCP client should still resolve after the user replaces the Node command with the V executable. An edit to the referenced document should invalidate that hash.

## Contract

Keep the original ID, kind, title, source and data. Sort JSON object keys by UTF-16 code unit, preserve array order and hash compact UTF-8 JSON with SHA-256. Keep the `sha256:` prefix. The snapshot digest covers the sorted nodes and edges, standards and decision directory. It excludes wall-clock time.

Preserve source order separately when flattening fields for search snippets. A changed source makes a cached lookup fail until the next sync. Each query in the upstream Hashstack memory server verifies the snapshot before reading it.

## Acceptance

The Dispatch fixture at commit `e79528f` contains 33 nodes and 49 edges. Its snapshot digest must remain `sha256:8f5ba88a474dbc5bbf483a825cb6f31e7253dab860b05d1ebfbf52a6c3367161`. Look up the retention ADR by ID, full hash and prefix, and follow its references after each runtime rebuilds the index.
