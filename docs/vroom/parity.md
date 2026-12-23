# Vroom parity ledger

Reference [earendil-works/pi at 2411087](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708) contains version 1.11.0 of all three projects. The [MIT notice](PI-LICENSE) accompanies this port. Hashish uses native V modules and its existing authenticated browser host. Pi clients, plugins and storage files are not interchangeable with Vroom.

The [machine-readable inventory](upstream.json) records immutable Git tree IDs, package exports, source entries, plugin directories and digests of test path lists. To verify, run `node scripts/vroom-inventory.mjs /path/to/pi --check` against a local Git repository containing the pinned commit. For a deliberate upgrade, update the pin and regenerate with `--write`, review the diff and reconcile this ledger.

| Reference tree | TS and TSX files | Test files | Export keys |
| --- | ---: | ---: | ---: |
| [Roam](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam) | 4,338 | 1,486 | 14 |
| [Durable](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable) | 326 | 121 | 23 |
| [Chord](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord) | 1,112 | 342 | 28 |

Test counts include paths ending in `.test.ts(x)` or `.spec.ts(x)`. These counts describe source scope. They do not measure functional coverage. The V tests exercise local equivalents. The upstream suites have not been run against V. All unlisted behaviors remain open.

## Coverage by behavior

A partial row has working V behavior and outstanding differences. Open rows require a port. A Hashish addition is a product-specific feature with its own acceptance tests.

| Area | State | Implemented and tested | Remaining work |
| --- | --- | --- | --- |
| Roam command and server | Partial | Foreground loopback app, private session link, [CLI](../../hashish/internal/engine/vroom.v) with [a foreground supervisor](workers.md#supervise-several-rooms) and [opt-in worker attachment from visible rooms](workers.md#run-work-from-the-browser) | Background service, service status, restart, apply, configuration layers and migration |
| Roam sign-in and access | Partial | OAuth device sign-in, native OS credential storage, fresh grants per request, principal isolation and live revocation in [integration](../../test/integration/map.mjs) | Radius, remote access, device pairing, delegated sharing and remote host bridge |
| Sessions, transcript and workspace | Partial | Shared rooms, pins, task controls, branches, archive/restore, scoped directory search, approved provider selection, [personal dashboard layouts and themes](dashboard.md), filters and mobile UI in [browser tests](../../test/integration/canvas-ui.mjs) | Rich prompt editing, attachments, model settings, streaming, broader preferences, translations and TUI |
| Roam search plugin | Partial | [Message queries, room history, ranked pages and source comparisons](search.md), exact-entry navigation and recovery | Worker admission, live background indexing, host integration, missing-session and failure behavior across all clients |
| Roam Markdown documents | Partial | [Exact ordered replacements, saved Markdown selections, server-derived quotes and transcript reviews](files.md#review-a-markdown-file), [pinned decision and XML comparisons](quality.md#markdown-documents) and read-only original versions | Rendered Markdown selections, live collaborative text and cursors, moving and deleted anchors, persistent local drafts, larger documents, mentions and automatic agent follow-ups |
| Plugin lifecycle and toolkit | Partial | [Saved product preferences for three native features](plugins.md), 336 switch comparisons, scanning, [package ownership and workspace change detection](plugins.md#track-workspace-changes), name ownership across edits, 44 bundled manifests | Device and file policy layers for live settings, remote and installed sources, trust, installation, external code activation, reload, rollback, registries, UI contributions, test APIs and individual plugin behavior |
| Roam work tools | Partial | [Versioned lifecycle files, scoped references and local snapshot export](files.md), [opt-in Rex terminal status](dashboard.md#rex-and-mobile) | General workspace files, SSH, terminals, Git, browser, ports, coding, environments, MCP client, subagents and backup |
| Durable sessions | Partial | [SQLite transcript](../../hashish/internal/durable), exact-revision forks, reset, history, retry receipts and task records | Settings, intermediate streaming checkpoints, handoff, model summaries, hook lifecycle and portable transcripts |
| Durable execution | Partial | Bounded claims, cancellation, fencing, retry after interruption and terminal replay for approved reads and [local model turns](../../test/integration/generation.mjs), foreground polling, [room queue isolation and graceful shutdown](../../test/integration/vroom-worker.mjs) and historical context | Background services, additional providers, streaming, tool loops, child jobs, steering, queued follow-ups, timers, signals and recovery across providers |
| Durable environments and storage | Partial | Product-local SQLite schema and [verified head truncation and size labels](../../hashish/internal/durable/truncate_test.v) | Pi storage adapters and migrations, IndexedDB, JSONL, memory and Cloudflare stores, images, codemode, tool search and environments |
| Chord state and documents | Partial | [Versioned documents](../../hashish/internal/chord), atomic multi-document writes, conditional revisions, selected reads, history, cursor replay, [consistent multi-page reads](../../hashish/internal/chord/checkpoints_test.v), stream dictionaries and [delta conformance](../../hashish/internal/chord/testdata/pi-delta.json) | Document contracts, registries, jobs, reactive state and upstream persistence adapters |
| Chord output | Partial | [Bounded streams, byte decoding, display sanitization, progress scheduling and measurements](quality.md#chord-output-streams) | Wiring into live terminal and provider streams, additional runtime and process-level coverage |
| Chord links and workers | Partial | [Protocol 5 codecs and local Vroom subscription](link.md), [memory, close notification, IPC and WebSocket adapters](transports.md), 89 transport replays, [worker controls, locks and rollout decisions](workers.md), [native on-demand process supervision](../../test/integration/vroom-supervisor.mjs), [scoped live browser views with renewal, expiry and explicit retry](../../test/integration/vroom-views.mjs) | Production network sessions, general host routing, remote watches, RPC, worker base builds and executable plugin workers |
| Chord application surfaces | Open | Embedded Hashish canvas | Chord web, React, TUI, launcher, link APIs and surface lifecycle |
| Observability | Partial | [Local telemetry](../../hashish/internal/telemetry/vroom.v), browser worker admission, supervisor and worker lifetimes, queue scans, outcomes, operation percentiles, logical storage and per-user accepted token counts | Chord ingestion compatibility, distributed traces, failed-attempt usage, pricing, time to first token and stream quality |
| Organization map and catalog | Hashish addition | [Portfolio isolation](../../hashish/internal/engine/map_test.v), [product room map, namespaced addresses, scoped field grants, pinned evidence and deterministic handoff templates](handoffs.md) | Expand performance and accessibility coverage across large portfolios |
| Context and security | Hashish addition | [Byte budget and trust tests](../../hashish/internal/vroom/context_test.v), [stage guidance](../standards-guidance.md), approved task execution and [decision contracts](../../hashish/internal/contracts/vroom.v) | Extend verification as new capabilities arrive |

## Acceptance for the port

1. Map each reference behavior and plugin to a runnable test. Compare normalized outputs, ordering, denial and error semantics against the pin. Record intentional product-specific differences separately.
2. Exercise interruption before and after every external effect, multiple clients, cancellation, duplicate delivery and credential revocation. Reject unapproved execution even on replay.
3. Run equivalent [quality workloads](quality.md) on the same hardware and data sizes for Pi and Vroom. Publish raw distributions, environment, failures and resource consumption with each comparison.
4. Pass the supported operating system matrix, browser and accessibility tests, integration tests and contract checks before closing the relevant row. No upstream row is marked complete yet.
