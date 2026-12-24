# Vroom source comparisons

These 44 comparisons use Pi [`24110871cb139a4a4cfb77fcec32cc6ceb147708`](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708). The [source manifest](upstream.json) records the project trees. See [parity](parity.md) for outstanding work and [quality](quality.md) for measurements.

Each row links a generator to the relevant Pi declarations, V implementation and tests. The [inventory check](../../scripts/vroom-inventory.mjs) requires a row for each generator and checks local implementation and test paths, the Pi revision and source line locations. The last column describes the behavior covered by that comparison. Passing a row establishes agreement on its examples. Live authorization, persistence, recovery and operating system behavior need separate evidence.

To reproduce one row, run its generator with Node 24 and a trusted Pi checkout containing the pinned commit. `--check` rebuilds the expected results from Git objects and compares them with the saved fixtures. Then run the linked tests against those fixtures. This example checks the context range from the Hashish repository root.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-context-range-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/internal/durable/context_range_test.v
```

The scroll row uses the V canvas compiled for the browser. Its Node test loads [the compiled module](../../hashish/internal/canvas/tiling.js). The [search database helper](../../scripts/vroom-search-database.mjs) exercises SQLite. The [link](transport-api.json) and [worker](worker-api.json) inventories also track exported symbols.

## Rooms, documents and search

| Generator | Pinned Pi source | V implementation | Tests | Coverage and limits |
|---|---|---|---|---|
| [document](../../scripts/vroom-document-conformance.mjs) | [replacementsAsMutations][pi-replacementsAsMutations], [anchorOf][pi-anchorOf], [commentsText][pi-commentsText] | [documents](../../hashish/internal/roomfs/documents.v) | [document conformance](../../hashish/internal/roomfs/document_conformance_test.v) | Exact replacements, quoted ranges, UTF-16 boundaries and comment batches on one snapshot. Concurrent editing and moving anchors remain outside the comparison. |
| [marks](../../scripts/vroom-marks-conformance.mjs) | [factsOf][pi-factsOf], [markOf][pi-markOf], [finalAnswer][pi-finalAnswer] | [attention](../../hashish/internal/durable/attention.v), [readmarks](../../hashish/internal/contracts/readmarks.v) | [attention](../../hashish/internal/durable/attention_test.v) | Status priority, missing marks, unread state and final text detection. Vroom uses committed answer revisions. Multipart replies and tool calls are excluded. |
| [page](../../scripts/vroom-page-conformance.mjs) | [EntriesQuery][pi-EntriesQuery], [entriesOf][pi-entriesOf] | [page](../../hashish/internal/durable/page.v) | [page](../../hashish/internal/durable/page_test.v) | Query validation, entry ordering, direction and page boundaries. The Pi memory store contains committed user text only. |
| [scroll](../../scripts/vroom-scroll-conformance.mjs) | [fromEnd][pi-fromEnd], [PlainList][pi-PlainList] | [scroll](../../cmd/vroom_canvas/scroll.v) | [Node replay](../../test/integration/pane-scroll.test.mjs) | Follow, hold and pin decisions for scroll, upward intent and release in ordinary and reversed lists. The test runs compiled V in Node with synthetic coordinates. It skips gesture recognition and layout. |
| [search](../../scripts/vroom-search-conformance.mjs) | [messageMatch][pi-messageMatch], [historyMatch][pi-historyMatch], [SearchDatabase][pi-SearchDatabase], [truncateHead][pi-truncateHead] | [query](../../hashish/internal/roomsearch/query.v), [index](../../hashish/internal/roomsearch/index.v), [truncate](../../hashish/internal/durable/truncate.v) | [query](../../hashish/internal/roomsearch/query_test.v), [parity](../../hashish/internal/roomsearch/parity_test.v), [truncate](../../hashish/internal/durable/truncate_test.v) | Unicode tokenization, history queries, SQLite ranking, snippets and bounded prefixes. The database comparison uses two local sessions and valid text, with a substitute error factory. |

## Plugin discovery and selection

| Generator | Pinned Pi source | V implementation | Tests | Coverage and limits |
|---|---|---|---|---|
| [discovery](../../scripts/vroom-discovery-conformance.mjs) | [readManifest][pi-readManifest], [judgeFolders][pi-judgeFolders], [matchesGlob][pi-matchesGlob] | [manifest](../../hashish/internal/roomplugins/manifest.v), [maker](../../hashish/internal/roomplugins/maker.v), [discovery](../../hashish/internal/roomplugins/discovery.v), [glob](../../hashish/internal/roomplugins/glob.v) | [discovery](../../hashish/internal/roomplugins/discovery_test.v), [folders](../../hashish/internal/roomplugins/folders_test.v), [glob conformance](../../hashish/internal/roomplugins/glob_conformance_test.v) | Manifest parsing, maker names, folder conflicts, glob matches and pruning. Plugin files are data. Error categories and warning order are compared without host-specific wording. |
| [plugin](../../scripts/vroom-plugin-conformance.mjs) | [requiredVerdict][pi-requiredVerdict], [proposalFor][pi-proposalFor], [#switch][pi-switch], [switched][pi-switched] | [catalog](../../hashish/internal/roomplugins/catalog.v), [selection](../../hashish/internal/roomplugins/selection.v), [preferences](../../hashish/internal/roomplugins/preferences.v) | [catalog](../../hashish/internal/roomplugins/catalog_test.v), [preference conformance](../../hashish/internal/roomplugins/preference_conformance_test.v) | Bundled defaults, requirements, refusals, dependent switches and preference changes. The comparison stops before rollout or plugin execution. |
| [workspace](../../scripts/vroom-workspace-conformance.mjs) | [workspaceMember][pi-workspaceMember], [installTop][pi-installTop], [contentHash][pi-contentHash] | [workspaces](../../hashish/internal/roomplugins/workspaces.v), [packages](../../hashish/internal/roomplugins/packages.v) | [workspace conformance](../../hashish/internal/roomplugins/workspace_conformance_test.v) | Ordered workspace globs, install roots, package selection and manifest hashes. The reference uses synthetic POSIX paths and package files. It never installs dependencies. |

## Durable context, queues and generation

| Generator | Pinned Pi source | V implementation | Tests | Coverage and limits |
|---|---|---|---|---|
| [conversation-tails](../../scripts/vroom-conversation-tails-conformance.mjs) | [ConversationTails][pi-ConversationTails] | [conversation tails](../../hashish/internal/durable/conversation_tails.v), [conversation tails lru](../../hashish/internal/durable/conversation_tails_lru.v) | [conversation tails](../../hashish/internal/durable/conversation_tails_test.v) | Latest entries, historical markers, fork reads, failed loads and eviction order. Serial callbacks stand in for storage. |
| [transcript-view](../../scripts/vroom-transcript-view-conformance.mjs) | [ConversationTranscript][pi-ConversationTranscript], [gapOf][pi-gapOf] | [transcript view](../../hashish/internal/durable/transcript_view.v), [transcript view reads](../../hashish/internal/durable/transcript_view_reads.v) | [transcript view](../../hashish/internal/durable/transcript_view_test.v) | Sparse window merges, gap detection, older pages and late completions. Watch windows and loader completion order are synthetic. |
| [context-range](../../scripts/vroom-context-range-conformance.mjs) | [deriveRange][pi-deriveRange], [advanceRange][pi-advanceRange], [rangeEntry][pi-rangeEntry] | [context range](../../hashish/internal/durable/context_range.v) | [context range](../../hashish/internal/durable/context_range_test.v) | Head and baseline selection, edits, model messages, tool results and ID lookups. The reducer begins with visible records and a supplied system-entry predicate. |
| [compaction](../../scripts/vroom-compaction-conformance.mjs) | [selectCut][pi-selectCut], [serializeConversation][pi-serializeConversation], [thresholdCompaction][pi-thresholdCompaction], [estimateMessageTokens][pi-estimateMessageTokens] | [compaction](../../hashish/internal/durable/compaction.v), [compaction context](../../hashish/internal/durable/compaction_context.v), [compaction messages](../../hashish/internal/durable/compaction_messages.v) | [compaction](../../hashish/internal/durable/compaction_test.v) | Policy defaults, token estimates, retained boundaries, thresholds and summary formatting. The fixtures skip provider calls, hooks and storage. |
| [prompt-sections](../../scripts/vroom-prompt-sections-conformance.mjs) | [replaySections][pi-replaySections], [renderSections][pi-renderSections], [planSystemEntry][pi-planSystemEntry], [getCurrentTools][pi-getCurrentTools] | [sections](../../sdk/extension/prompt/sections.v), [prompt sections](../../hashish/internal/durable/prompt_sections.v) | [prompt sections](../../hashish/internal/durable/prompt_sections_test.v) | Ordered section replay, omitted and failed renders, cancellation, baselines and tool declarations. Synthetic outcomes exercise proposals only. The worker uses fixed sections and grants no tools. |
| [inbox](../../scripts/vroom-inbox-conformance.mjs) | [admitSubmission][pi-admitSubmission], [applyBoundary][pi-applyBoundary], [withdrawAbortedInputs][pi-withdrawAbortedInputs] | [inbox admission](../../hashish/internal/durable/inbox_admission.v), [inbox](../../hashish/internal/durable/inbox.v), [inbox boundary](../../hashish/internal/durable/inbox_boundary.v) | [inbox](../../hashish/internal/durable/inbox_test.v) | Admission and duplicate requests, steering, follow-ups, stale writes, resets and withdrawal order. A synthetic transaction records run requests without starting a scheduler. |
| [task-graph](../../scripts/vroom-task-graph-conformance.mjs) | [TaskGraphView][pi-TaskGraphView], [blockedSubject][pi-blockedSubject] | [task graph](../../hashish/internal/durable/task_graph.v), [task graph tree](../../hashish/internal/durable/task_graph_tree.v), [task graph view](../../hashish/internal/durable/task_graph_view.v) | [task graph](../../hashish/internal/durable/task_graph_test.v) | Graph snapshots, updates, ownership walks, wait cycles, blocking, subscriptions and close events. A serialized session supplies data and registry changes. |
| [partial](../../scripts/vroom-partial-conformance.mjs) | [streamResponse][pi-streamResponse], [convertPartial][pi-convertPartial], [PartialChanges][pi-PartialChanges] | [generation](../../hashish/internal/durable/generation.v), [tasks](../../hashish/internal/durable/tasks.v) | [preview replay](../../hashish/internal/durable/durable_test.v#L755) | Text previews, interruption, final settlement and retained context. The provider, timer and transactions are simulated. Tool-call streams are excluded. |
| [retry](../../scripts/vroom-retry-conformance.mjs) | [classify][pi-classify], [interrupted][pi-interrupted], [cutOffTooOften][pi-cutOffTooOften], [retryDelayMs][pi-retryDelayMs] | [retry](../../hashish/internal/durable/retry.v), [retry](../../hashish/internal/contracts/retry.v), [tasks](../../hashish/internal/durable/tasks.v) | [retry](../../hashish/internal/durable/retry_test.v) | HTTP status decisions, interruption, backoff, wake times and retry exhaustion. Synthetic transactions and a controlled clock exclude real network timing. |
| [usage](../../scripts/vroom-usage-conformance.mjs) | [recordUsage][pi-recordUsage], [addUsage][pi-addUsage], [addUsageState][pi-addUsageState] | [usage state](../../hashish/internal/durable/usage_state.v) | [usage state](../../hashish/internal/durable/usage_state_test.v) | Independent counters, costs, optional zeroes and model and tool totals across conversation ledgers. The fixture uses in-memory documents and supplied usage. |
| [durable-telemetry](../../scripts/vroom-durable-telemetry-conformance.mjs) | [DURABLE_TELEMETRY_SCHEMA][pi-DURABLETELEMETRYSCHEMA], [createTypedMetrics][pi-createTypedMetrics] | [durable schema](../../hashish/internal/telemetry/durable_schema.v) | [durable schema](../../hashish/internal/telemetry/durable_schema_test.v) | Event, span and metric attributes against typed definitions and accepted in-memory observations. Invalid cases check the V validator. Trace IDs, timestamps and network export are excluded. |

## Durable JSONL storage

| Generator | Pinned Pi source | V implementation | Tests | Coverage and limits |
|---|---|---|---|---|
| [jsonl-codec](../../scripts/vroom-jsonl-codec-conformance.mjs) | [jsonLine][pi-jsonl-jsonLine], [parseJson][pi-jsonl-parseJson], [validateMainOperation][pi-jsonl-validateMainOperation], [parseMainMarker][pi-jsonl-parseMainMarker], [validateDocumentContent][pi-jsonl-validateDocumentContent], [parseSidecarRecord][pi-jsonl-parseSidecarRecord] | [codec](../../hashish/internal/durable/jsonl_codec.v) | [codec](../../hashish/internal/durable/jsonl_codec_test.v) | [688 probes](jsonl-codec.md#bounds-and-evidence) covering complete records and 14 additional V rejections. |
| [portable](../../scripts/vroom-portable-conformance.mjs) | [open][pi-jsonl-open], [commit][pi-jsonl-commit], [encodeCommit][pi-jsonl-encodeCommit], [recover][pi-jsonl-recover], [readLines][pi-jsonl-readLines], [scanEntries][pi-jsonl-scanEntries] | [transcript](../../hashish/internal/durable/portable.v) | [format](../../hashish/internal/durable/portable_test.v), [forks](../../hashish/internal/durable/page_test.v) | [Fixed-revision exports](portable.md) compared with Pi writes and 17 read-only scans using an in-memory filesystem. Limited to text entries in a standalone root. |
| [jsonl-recovery](../../scripts/vroom-jsonl-recovery-conformance.mjs) | [recover][pi-jsonl-recover], [readLines][pi-jsonl-readLines], [isSidecarFileName][pi-store-isSidecarFileName], [isReclaimFileName][pi-store-isReclaimFileName], [isCurrentOnly][pi-store-isCurrentOnly], [sidecarKey][pi-store-sidecarKey], [reclaimSidecars][pi-store-reclaimSidecars], [replaceSidecar][pi-store-replaceSidecar], [confirmRecord][pi-store-confirmRecord], [prepareCommit][pi-store-prepareCommit], [applyPreparedCommit][pi-store-applyPreparedCommit], [materializeDocument][pi-store-materializeDocument], [checkGlobalIds][pi-store-checkGlobalIds], [prepareDocumentActions][pi-store-prepareDocumentActions], [checkDocumentActions][pi-store-checkDocumentActions], [applyDocumentActions][pi-store-applyDocumentActions] | [recovery](../../hashish/internal/durable/jsonl_recovery.v), [state](../../hashish/internal/durable/jsonl_state.v), [names](../../hashish/internal/model/jsonl.v), [input](../../hashish/internal/storage/jsonl_store.v), [copy](../../hashish/internal/storage/jsonl_copy.v) | [recovery](../../hashish/internal/durable/jsonl_recovery_test.v), [state](../../hashish/internal/durable/jsonl_state_test.v), [interruptions](../../hashish/internal/durable/jsonl_interrupt_test.v), [files](../../hashish/internal/storage/jsonl_store_test.v), [CLI](../../test/integration/jsonl-store.mjs) | [46 stopped stores](jsonl-recovery.md) with tasks, documents, deltas, missing, duplicate and interrupted records. Compare Pi read-only and writable outcomes, current state and recovered bytes. The V CLI publishes a new copy. |
| [jsonl-query](../../scripts/vroom-jsonl-query-conformance.mjs) | [conversation][pi-store-conversation], [scanConversations][pi-store-scanConversations], [entry][pi-store-entry], [findLatestHeadMarker][pi-store-findLatestHeadMarker], [scanEntries][pi-store-scanEntries], [task][pi-store-task], [scanTasks][pi-store-scanTasks], [submission][pi-store-submission], [scanSubmissions][pi-store-scanSubmissions], [submissionByRequest][pi-store-submissionByRequest], [findDocument][pi-store-findDocument], [document][pi-store-document], [scanDocuments][pi-store-scanDocuments], [cursorId][pi-store-cursorId], [scopeKey][pi-store-scopeKey], [addressKey][pi-store-addressKey], [isAliveAt][pi-store-isAliveAt], [page][pi-store-page], [visibleEntries][pi-store-visibleEntries], [visibleEntriesAscending][pi-store-visibleEntriesAscending], [materializeDocument][pi-store-materializeDocument], [scanStart][pi-store-scanStart], [nextCursor][pi-store-nextCursor] | [query](../../hashish/internal/durable/jsonl_query.v), [request](../../hashish/internal/durable/jsonl_request.v), [history](../../hashish/internal/durable/jsonl_history.v) | [query](../../hashish/internal/durable/jsonl_query_test.v), [history](../../hashish/internal/durable/jsonl_history_test.v) | [175 reads](jsonl-queries.md) across all 13 operations before and after reopening, including fork visibility, paging, misses and history refusals. |
| [jsonl-commit](../../scripts/vroom-jsonl-commit-conformance.mjs) | [commit][pi-jsonl-commit], [encodeCommit][pi-jsonl-encodeCommit], [append][pi-store-append], [planReclamations][pi-store-planReclamations], [adoptSidecarState][pi-store-adoptSidecarState], [prepareCommit][pi-store-prepareCommit], [resolveDocumentCopies][pi-store-resolveDocumentCopies] | [commit](../../hashish/internal/durable/jsonl_commit.v), [copy](../../hashish/internal/durable/jsonl_copy.v), [publication](../../hashish/internal/storage/jsonl_copy.v) | [commit](../../hashish/internal/durable/jsonl_commit_test.v), [copy](../../hashish/internal/durable/jsonl_copy_test.v) | [34 write scenarios](jsonl-queries.md#commit-to-a-new-copy) covering receipts, accepted prefixes and exact bytes before and after reclamation. Offline publication requires the complete request. |

[pi-store-conversation]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/memory.ts#L464
[pi-store-scanConversations]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/memory.ts#L470
[pi-store-entry]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/memory.ts#L502
[pi-store-findLatestHeadMarker]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/memory.ts#L522
[pi-store-scanEntries]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/memory.ts#L547
[pi-store-task]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/memory.ts#L572
[pi-store-scanTasks]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/memory.ts#L578
[pi-store-submission]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/memory.ts#L600
[pi-store-scanSubmissions]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/memory.ts#L606
[pi-store-submissionByRequest]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/memory.ts#L626
[pi-store-findDocument]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/memory.ts#L637
[pi-store-document]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/memory.ts#L654
[pi-store-scanDocuments]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/memory.ts#L667
[pi-store-cursorId]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/memory.ts#L124
[pi-store-scopeKey]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/memory.ts#L173
[pi-store-addressKey]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/memory.ts#L184
[pi-store-isAliveAt]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/memory.ts#L194
[pi-store-page]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/memory.ts#L204
[pi-store-visibleEntries]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/memory.ts#L709
[pi-store-visibleEntriesAscending]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/memory.ts#L735
[pi-store-scanStart]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/scan.ts#L15
[pi-store-nextCursor]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/scan.ts#L38
[pi-store-append]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/jsonl/storage.ts#L394
[pi-store-planReclamations]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/jsonl/storage.ts#L570
[pi-store-adoptSidecarState]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/jsonl/storage.ts#L615
[pi-store-resolveDocumentCopies]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/memory.ts#L322
[pi-store-isSidecarFileName]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/jsonl/storage.ts#L123
[pi-store-isReclaimFileName]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/jsonl/storage.ts#L125
[pi-store-isCurrentOnly]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/jsonl/storage.ts#L127
[pi-store-sidecarKey]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/jsonl/storage.ts#L130
[pi-store-reclaimSidecars]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/jsonl/storage.ts#L627
[pi-store-replaceSidecar]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/jsonl/storage.ts#L636
[pi-store-confirmRecord]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/jsonl/storage.ts#L903
[pi-store-prepareCommit]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/memory.ts#L299
[pi-store-applyPreparedCommit]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/memory.ts#L361
[pi-store-materializeDocument]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/memory.ts#L690
[pi-store-checkGlobalIds]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/memory.ts#L764
[pi-store-prepareDocumentActions]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/memory.ts#L786
[pi-store-checkDocumentActions]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/memory.ts#L819
[pi-store-applyDocumentActions]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/memory.ts#L848
[pi-jsonl-jsonLine]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/jsonl/storage.ts#L132
[pi-jsonl-parseJson]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/jsonl/storage.ts#L137
[pi-jsonl-validateMainOperation]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/jsonl/storage.ts#L145
[pi-jsonl-parseMainMarker]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/jsonl/storage.ts#L195
[pi-jsonl-validateDocumentContent]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/jsonl/storage.ts#L216
[pi-jsonl-parseSidecarRecord]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/jsonl/storage.ts#L225
[pi-jsonl-open]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/jsonl/storage.ts#L296
[pi-jsonl-commit]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/jsonl/storage.ts#L341
[pi-jsonl-encodeCommit]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/jsonl/storage.ts#L503
[pi-jsonl-recover]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/jsonl/storage.ts#L661
[pi-jsonl-readLines]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/jsonl/storage.ts#L923
[pi-jsonl-scanEntries]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/jsonl/storage.ts#L461

## Chord links, workers and output

| Generator | Pinned Pi source | V implementation | Tests | Coverage and limits |
|---|---|---|---|---|
| [link](../../scripts/vroom-link-conformance.mjs) | [textCodec][pi-textCodec], [binaryCodec][pi-binaryCodec], [Channel][pi-Channel] | [link text](../../hashish/internal/chord/link_text.v), [link binary](../../hashish/internal/chord/link_binary.v), [link channel](../../hashish/internal/chord/link_channel.v) | [link conformance](../../hashish/internal/chord/link_conformance_test.v) | Text and binary bytes, segment boundaries, malformed inputs and channel transitions. Decoding a compressed part at its destination and running a transport are separate checks. |
| [transport](../../scripts/vroom-transport-conformance.mjs) | [memoryLinkPair][pi-memoryLinkPair], [TellingLink][pi-TellingLink], [ipcLink][pi-ipcLink], [webSocketLink][pi-webSocketLink] | [link memory](../../hashish/internal/chord/link_memory.v), [link telling](../../hashish/internal/chord/link_telling.v), [link ipc](../../hashish/internal/chord/link_ipc.v), [link socket](../../hashish/internal/chord/link_socket.v) | [link transport](../../hashish/internal/chord/link_transport_test.v) | Send order, buffering, callback removal, close and failure events across four endpoint types. The test supplies local ports and queues. The export inventory checks names separately. |
| [connection](../../scripts/vroom-connection-conformance.mjs) | [keepConnected][pi-keepConnected] | [connection](../../hashish/internal/chord/connection.v) | [connection](../../hashish/internal/chord/connection_test.v) | Connection timeout, stable and stale periods, backoff, wakeups and cancellation races. A simulated clock and sockets replace network I/O. |
| [worker](../../scripts/vroom-worker-conformance.mjs) | [startSetOf][pi-startSetOf], [controlOf][pi-controlOf], [crossedReport][pi-crossedReport] | [worker runs](../../hashish/internal/chord/worker_runs.v), [worker control](../../hashish/internal/chord/worker_control.v) | [worker conformance](../../hashish/internal/chord/worker_conformance_test.v) | Worker start sets, run matching, control messages, errors and reports. Public export checks are structural. The comparison launches no child process. |
| [output](../../scripts/vroom-output-conformance.mjs) | [boundOutput][pi-boundOutput], [sanitizeOutput][pi-sanitizeOutput], [OutputBuffer][pi-OutputBuffer] | [output](../../hashish/internal/chord/output.v), [output buffer](../../hashish/internal/chord/output_buffer.v) | [output parity](../../hashish/internal/chord/output_parity_test.v) | Head and tail windows, byte and line limits, control stripping, fragmented UTF-8, skips and dropped counts. Inputs are byte and string samples independent of a shell. |

## Chord telemetry

| Generator | Pinned Pi source | V implementation | Tests | Coverage and limits |
|---|---|---|---|---|
| [ingest batch](../../scripts/vroom-ingest-batch-conformance.mjs) | [PageBatch][pi-ingest-PageBatch], [WorkerBatch][pi-ingest-WorkerBatch], [RECEIPT][pi-ingest-RECEIPT] | [batch](../../hashish/internal/telemetry/ingest_batch.v) | [batch](../../hashish/internal/telemetry/ingest_batch_test.v) | Page and worker envelopes, metric and span fields, receipts and [three extra V resource bounds](ingest-batch.md). |
| [ingest recorder](../../scripts/vroom-ingest-recorder-conformance.mjs) | [TelemetryRecorder][pi-ingest-TelemetryRecorder], [seriesKey][pi-ingest-seriesKey], [telemetryIngestFacet][pi-ingest-telemetryIngestFacet] | [recorder](../../hashish/internal/telemetry/ingest_recorder.v), [facet](../../hashish/internal/telemetry/ingest_recorder_facet.v) | [recorder](../../hashish/internal/telemetry/ingest_recorder_test.v) | [Queue, series, drop counters, page limits and worker grants](ingest-recorder.md#pinned-comparison) with a controlled clock and synthetic grants. |
| [ingest span](../../scripts/vroom-ingest-span-conformance.mjs) | [startSpan][pi-ingest-startSpan], [inject][pi-ingest-inject], [extract][pi-ingest-extract] | [span](../../hashish/internal/telemetry/ingest_span.v) | [span](../../hashish/internal/telemetry/ingest_span_test.v) | [Local span lifetimes and carriers](ingest-span.md#pinned-comparison) with host-supplied clocks, explicit completion and separate recorders. |
| [ingest-sender](../../scripts/vroom-ingest-sender-conformance.mjs) | [sendPageTelemetry][pi-ingest-sendPageTelemetry], [sendWorkerTelemetry][pi-ingest-sendWorkerTelemetry], [sender][pi-ingest-sender], [once][pi-ingest-once] | [sender](../../hashish/internal/telemetry/ingest_sender.v) | [sender](../../hashish/internal/telemetry/ingest_sender_test.v) | [11 delivery traces](ingest-sender.md#pinned-comparison) covering queued requests, rebinding, refusal, loss and shutdown with a controlled host. |

[pi-ingest-sendPageTelemetry]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/telemetry-ingest/sender.ts#L19
[pi-ingest-sendWorkerTelemetry]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/telemetry-ingest/sender.ts#L40
[pi-ingest-sender]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/telemetry-ingest/sender.ts#L64
[pi-ingest-once]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/telemetry-ingest/sender.ts#L73
[pi-ingest-PageBatch]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/telemetry-ingest/batch.ts#L108
[pi-ingest-WorkerBatch]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/telemetry-ingest/batch.ts#L111
[pi-ingest-RECEIPT]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/telemetry-ingest/batch.ts#L105
[pi-ingest-TelemetryRecorder]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/telemetry-ingest/recorder.ts#L47
[pi-ingest-seriesKey]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/telemetry-ingest/recorder.ts#L307
[pi-ingest-telemetryIngestFacet]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/telemetry-ingest/facet.ts#L42
[pi-ingest-startSpan]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/telemetry-ingest/recorder.ts#L76
[pi-ingest-inject]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/telemetry-ingest/recorder.ts#L80
[pi-ingest-extract]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/telemetry-ingest/recorder.ts#L85

## Languages, catalogs and themes

| Generator | Pinned Pi source | V implementation | Tests | Coverage and limits |
|---|---|---|---|---|
| [catalog-freshness](../../scripts/vroom-catalog-freshness-conformance.mjs) | [untranslated][pi-untranslated], [changed][pi-changed], [shown][pi-shown] | [catalog freshness](../../hashish/internal/chord/catalog_freshness.v) | [catalog freshness](../../hashish/internal/chord/catalog_freshness_test.v) | Catalog shape, missing-key order, stale change evidence and source display. The script supplies Git history scenarios and leaves message formatters inactive. |
| [locale](../../scripts/vroom-locale-conformance.mjs) | [canonicalLocale][pi-canonicalLocale], [resolveLocale][pi-resolveLocale], [directionOf][pi-directionOf] | [locale](../../hashish/internal/chord/locale.v), [locale script](../../hashish/internal/chord/locale_script.v) | [locale](../../hashish/internal/chord/locale_test.v) | Language tags, matching, formatting fallbacks, scripts and direction. Node’s ICU version determines the reference results for the tested language tags. |
| [translations](../../scripts/vroom-translations-conformance.mjs) | [composeTranslations][pi-composeTranslations], [createLanguage][pi-createLanguage], [renderMessage][pi-renderMessage] | [translations](../../hashish/internal/chord/translations.v), [translation language](../../hashish/internal/chord/translation_language.v) | [translations](../../hashish/internal/chord/translations_test.v) | Namespace ownership, language choice, fallback and rendering on synthetic string catalogs. The comparison excludes plugin execution and dynamic formatters. |
| [themes](../../scripts/vroom-themes-conformance.mjs) | [activeTheme][pi-activeTheme], [themeVariables][pi-themeVariables], [terminalColor][pi-terminalColor] | [themes](../../hashish/internal/chord/themes.v) | [themes](../../hashish/internal/chord/themes_test.v) | Theme selection, CSS variable maps and terminal palette quantization. Synthetic palettes exercise role mapping independently of browser styling. |
| [terminal-theme](../../scripts/vroom-terminal-theme-conformance.mjs) | [TerminalTheme][pi-TerminalTheme], [followActiveTheme][pi-followActiveTheme], [themeChoiceFacet][pi-themeChoiceFacet], [MAX_PICKS][pi-MAXPICKS] | [terminal theme](../../hashish/internal/chord/terminal_theme.v), [terminal theme choice](../../hashish/internal/chord/terminal_theme_choice.v) | [terminal theme](../../hashish/internal/chord/terminal_theme_test.v) | Style output, listener delivery, first selection, preference changes and retention limits. Registry signals and the preference document run in memory. |

## Terminal events and framing

| Generator | Pinned Pi source | V implementation | Tests | Coverage and limits |
|---|---|---|---|---|
| [navigation](../../scripts/vroom-navigation-conformance.mjs) | [tmuxKey][pi-tmuxKey], [pressedOf][pi-pressedOf], [SelectList][pi-SelectList] | [navigation](../../hashish/internal/roomterminal/navigation.v) | [navigation](../../hashish/internal/roomterminal/navigation_test.v) | Browser key aliases, terminal escape sequences, list selection and viewport changes. Keyboard events are synthetic. Rendering and terminal drivers are excluded. |
| [tui-filter](../../scripts/vroom-tui-filter-conformance.mjs) | [filterOutput][pi-filterOutput] | [tui filter](../../hashish/internal/chord/tui_filter.v) | [tui filter](../../hashish/internal/chord/tui_filter_test.v) | Allowed drawing sequences, dropped controls, incomplete escapes and frame size limits. The script filters in memory and never displays received controls. |
| [frames](../../scripts/vroom-frames-conformance.mjs) | [splitFrames][pi-splitFrames], [filterOutput][pi-filterOutput] | [tui frames](../../hashish/internal/chord/tui_frames.v), [tui filter](../../hashish/internal/chord/tui_filter.v) | [tui frames](../../hashish/internal/chord/tui_frames_test.v) | Frame boundaries, escape sequences and filtered output. Comparisons distinguish direct matches from UTF-8 adaptations to Pi’s UTF-16 splitting. |
| [pipe](../../scripts/vroom-pipe-conformance.mjs) | [launcherFrame][pi-launcherFrame], [startFrame][pi-startFrame], [FrameReader][pi-FrameReader] | [tui pipe](../../hashish/internal/chord/tui_pipe.v), [tui pipe reader](../../hashish/internal/chord/tui_pipe_reader.v) | [tui pipe](../../hashish/internal/chord/tui_pipe_test.v) | Outgoing wire bytes, fragmented input, invalid headers and frame limits. The codec runs without a launcher process, transport or action handler. |
| [tui-channel](../../scripts/vroom-tui-channel-conformance.mjs) | [SandboxChannel][pi-SandboxChannel], [BridgeTerminal][pi-BridgeTerminal], [FrameReader][pi-FrameReader] | [tui channel](../../hashish/internal/chord/tui_channel.v), [tui channel frame](../../hashish/internal/chord/tui_channel_frame.v), [tui bridge terminal](../../hashish/internal/chord/tui_bridge_terminal.v) | [tui channel](../../hashish/internal/chord/tui_channel_test.v) | Channel requests, terminal input, resizing, writes and packet bytes. A simulated launcher handles the wire frames without opening sockets or running scripts. |
| [tui-prompt](../../scripts/vroom-tui-prompt-conformance.mjs) | [promptLines][pi-promptLines], [Launcher][pi-Launcher] | [tui prompt](../../hashish/internal/chord/tui_prompt.v), [tui prompt text](../../hashish/internal/chord/tui_prompt_text.v) | [tui prompt](../../hashish/internal/chord/tui_prompt_test.v) | Confirmation text, wrapping, path checks, held output and interrupt timing. Clipboard, file access and operating system openers remain inactive. |

[pi-replacementsAsMutations]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/src/things/thing-text.ts#L754
[pi-anchorOf]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/src/things/text-anchor.ts#L37
[pi-commentsText]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/markdown-documents/sends.ts#L192
[pi-factsOf]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/facts.ts#L58
[pi-markOf]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/status.ts#L22
[pi-finalAnswer]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/reporter.ts#L580
[pi-EntriesQuery]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/contract.ts#L542
[pi-entriesOf]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/agent-conversation.ts#L260
[pi-fromEnd]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/transcript/list/edges.ts#L22
[pi-PlainList]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/transcript/list/plain-list.tsx#L132
[pi-messageMatch]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/search/message-query.ts#L9
[pi-historyMatch]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/search/history-query.ts#L4
[pi-SearchDatabase]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/search/database.ts#L18
[pi-truncateHead]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/truncate.ts#L82
[pi-readManifest]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/src/plugin-manifest.ts#L25
[pi-judgeFolders]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/src/plugin-selection.ts#L266
[pi-matchesGlob]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/node/plugins/discover.ts#L1028
[pi-requiredVerdict]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/src/required-plugins.ts#L104
[pi-proposalFor]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/src/plugin-switches.ts#L145
[pi-switch]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/src/plugin-changes.ts#L253
[pi-switched]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/src/selection-hook.ts#L116
[pi-workspaceMember]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/node/plugins/discover.ts#L1250
[pi-installTop]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/node/plugins/discover.ts#L1229
[pi-contentHash]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/node/plugins/base-inputs.ts#L13
[pi-ConversationTails]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/session/conversation-tails.ts#L22
[pi-ConversationTranscript]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/transcript.ts#L61
[pi-gapOf]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/transcript.ts#L310
[pi-deriveRange]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/context.ts#L199
[pi-advanceRange]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/context.ts#L184
[pi-rangeEntry]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/context.ts#L165
[pi-selectCut]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/compaction.ts#L307
[pi-serializeConversation]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/compaction.ts#L408
[pi-thresholdCompaction]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/generation.ts#L535
[pi-estimateMessageTokens]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/ai/src/utils/estimate.ts#L46
[pi-replaySections]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/prompt.ts#L14
[pi-renderSections]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/prompt.ts#L30
[pi-planSystemEntry]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/prompt.ts#L70
[pi-getCurrentTools]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/ai/src/utils/transcript.ts#L58
[pi-admitSubmission]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/submissions.ts#L221
[pi-applyBoundary]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/inbox.ts#L95
[pi-withdrawAbortedInputs]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/inbox.ts#L190
[pi-TaskGraphView]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/task-graph.ts#L100
[pi-blockedSubject]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/scheduler.ts#L90
[pi-streamResponse]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/generation.ts#L772
[pi-convertPartial]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/generation.ts#L743
[pi-PartialChanges]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/partial-changes.ts#L42
[pi-classify]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/generation.ts#L840
[pi-interrupted]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/generation.ts#L582
[pi-cutOffTooOften]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/live.ts#L286
[pi-retryDelayMs]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/ai/src/utils/retry.ts#L209
[pi-recordUsage]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/usage.ts#L32
[pi-addUsage]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/usage.ts#L49
[pi-addUsageState]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/usage.ts#L66
[pi-DURABLETELEMETRYSCHEMA]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/telemetry.ts#L50
[pi-createTypedMetrics]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/telemetry/src/metrics.ts#L129
[pi-textCodec]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/link/text.ts#L30
[pi-binaryCodec]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/link/binary.ts#L87
[pi-Channel]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/link/channel.ts#L67
[pi-memoryLinkPair]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/link/link.ts#L19
[pi-TellingLink]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/link/telling.ts#L21
[pi-ipcLink]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/link/ipc.ts#L26
[pi-webSocketLink]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/link/websocket.ts#L30
[pi-keepConnected]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/surfaces/connection.ts#L69
[pi-startSetOf]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/node/workers/runs.ts#L21
[pi-controlOf]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/node/workers/control.ts#L65
[pi-crossedReport]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/node/workers/control.ts#L107
[pi-boundOutput]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/output.ts#L52
[pi-sanitizeOutput]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/output.ts#L43
[pi-OutputBuffer]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/output.ts#L130
[pi-untranslated]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/translations/sources.ts#L113
[pi-changed]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/translations/stale.ts#L41
[pi-shown]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/translations/english.ts#L40
[pi-canonicalLocale]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/surfaces/translations.ts#L116
[pi-resolveLocale]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/surfaces/language.ts#L87
[pi-directionOf]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/surfaces/language.ts#L150
[pi-composeTranslations]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/surfaces/translations.ts#L68
[pi-createLanguage]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/surfaces/language.ts#L55
[pi-renderMessage]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/surfaces/messages.ts#L127
[pi-activeTheme]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/surfaces/themes.ts#L75
[pi-themeVariables]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/surfaces/themes.ts#L82
[pi-terminalColor]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/surfaces/themes.ts#L98
[pi-TerminalTheme]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/tui/theme.ts#L8
[pi-followActiveTheme]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/surfaces/active-theme.ts#L24
[pi-themeChoiceFacet]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/surfaces/theme-choice.ts#L24
[pi-MAXPICKS]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/surfaces/preference.ts#L30
[pi-tmuxKey]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/terminals/keys.ts#L52
[pi-pressedOf]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/src/api/v1/web/key-events.ts#L61
[pi-SelectList]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/tui/src/components/select-list.ts#L40
[pi-filterOutput]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/node/tui/filter.ts#L16
[pi-splitFrames]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/tui/frames.ts#L9
[pi-launcherFrame]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/node/tui/pipe.ts#L16
[pi-startFrame]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/node/tui/pipe.ts#L25
[pi-FrameReader]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/node/tui/pipe.ts#L43
[pi-SandboxChannel]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/tui/channel.ts#L12
[pi-BridgeTerminal]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/tui/terminal.ts#L8
[pi-promptLines]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/node/tui/actions.ts#L32
[pi-Launcher]: https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/node/tui/launcher.ts#L119
