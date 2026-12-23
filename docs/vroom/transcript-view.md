# Assemble a conversation transcript

The [V reducer](../../hashish/internal/durable/transcript_view.v) implements the client decisions in Pi [ConversationTranscript](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/transcript.ts). It combines watch windows and separately fetched pages into one ordered history. See the [upstream license](PI-LICENSE).

## Host responsibilities

Create one `transcript_view(conversation_id, page_size: 50)!` per authorized conversation and reader. The default page size is 50. Serialize mutations to the reducer. A host can fetch different pages concurrently and deliver their results in any order.

The caller supplies validated records, enforces access on every read and verifies ancestor visibility at fork boundaries. Do not mix rooms or identities. Discard the view when access ends. Call `reset()` when an authorized room starts a new history with reused IDs. Reset drops all state except the monotonic counters that invalidate outstanding reads and old render versions. An ordinary network interruption preserves the view.

1. Call `merge(window)!` for every watch update. Each `TranscriptViewWindow` carries the conversation ID, supplemental conversation fields and documents, an ascending list of `TailEntry` records and an optional preceding entry ID. Zero means no preceding entry. A record may retain an ancestor's conversation ID. Repeated IDs keep the original record.
2. Use `snapshot()!` to obtain detached conversation fields, documents and display items. An `earlier` marker precedes the oldest entry if the start is unknown. Each `gap` describes missing records strictly between `after` and `up_to`. Entry IDs can have holes. Use the marker for navigation and avoid treating its width as a count.
3. Compare `item_version()` to the last snapshot's `items_revision` to detect visible row changes. Documents can change independently. Detached copies preserve old snapshots across edits to the input, later reads and reset. V uses this version in place of Pi's object identity.
4. After a drop, `newest()` reports the latest entry ID reached, including an empty window's later `before`. `resume()` returns none before the first merge, zero for a watch without a start and otherwise the inclusive `from` ID for the next watch.

## Load a page

Use [`load_earlier()!` or `fill_gap(after, up_to)!`](../../hashish/internal/durable/transcript_view_reads.v). A stale descriptor follows any remaining overlap. A narrowed gap can look unchanged while its query excludes IDs a later watch proved empty.

| Read result | Host action |
| --- | --- |
| `token == 0` | Keep the current display. No request is needed. |
| `start == false` and a nonzero token | Join the existing request for the same start. |
| `start == true` | Fetch one page with the returned limit and inclusive bounds. |

An earlier read uses descending order and `max_entry_id`. A gap read uses ascending order with both bounds. Return records in the requested order. Call `accept_page(ticket, entries, more)!` once with the result, where `more` reflects cursor presence. An empty page ends the range even if a cursor was supplied. Call `fail_page(ticket)!` on failure or cancellation to permit retry. Keep the original starting ticket in memory for that callback. A numeric token alone cannot complete a request. Tickets from another reader's view or a joined request are rejected before consuming a pending read. Stale, duplicate and post-reset completions are rejected. Invalid pages release their ticket and leave visible data unchanged.

This reducer holds all loaded records. Memory grows with actual entries, gaps and in-flight reads. It has no built-in storage, authorization or network transport. The host should bound the amount of history retained for a reader. Positive page sizes and conversation IDs must be safe integers. Entry IDs stop at 9,007,199,254,740,990 so the next watch position stays safe.

## Native terminal

The [interactive reader](terminal.md) uses a [V adapter](../../hashish/internal/roomterminal/history.v) for one signed-in reader, product, room and revision. A local conversation slot holds reset-relative ordinals. The [engine](../../hashish/internal/engine/terminal.v) checks the original user, product and current grants through the host on each page read, including a return to an adjacent page. [Vroom message pages](../durable.md#browse-messages) resolve inherited records at each fork's frozen revision. Only the ordinal, role and sanitized text enter the reducer.

- The latest 20 records seed the window. At its oldest edge the reader requests a ticket, fetches through its inclusive upper bound and reverses the chronological response before accepting it. Forward navigation and polls merge chronological windows.
- The reader checks the requested page against the merged snapshot, including repeated records. A missing ordinal, changed display field at the same revision, inconsistent continuation or failed read clears both pages and closes the reader. Pinned polls preserve the selected ordinal and the expanded text position.
- The terminal keeps one neighboring page for overlap checks. Moving beyond it rebuilds from the current page before extending, limiting history to 40 entries. Switching rooms, changing revision or jumping to a distant live page discards the earlier window. A reset can reuse ordinal 1 safely. The native client polls synchronously. Streaming watches, asynchronous cancellation and browser integration remain separate work.

## Evidence

Run from the repository root using Node 24, Git, V and GCC. The generator uses Git objects at the [pinned revision](upstream.json), verifies the Durable tree ID and runs the upstream TypeScript against synthetic windows and deferred loaders.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-transcript-view-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/internal/durable/transcript_view_test.v
.tools/v/v -cc gcc hashish/internal/roomterminal/browser_test.v
.tools/v/v -cc gcc hashish/internal/roomterminal/history_test.v
HASHISH_TRANSCRIPT_VIEW_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/transcript_view_test.v
```

The [fixture](../../hashish/internal/durable/testdata/pi-transcript-view.json) covers 14 traces with 137 steps, 36 loads and nine joins. It includes failed reads, stale gap descriptors, out-of-order completion, changing bounds, empty pages, sparse identifiers and metadata-only changes. A separate comparison enumerates all triples of 15 contiguous windows over four sparse IDs with two loading priorities. Per-initial-window digests compare the read bounds, visible item versions, resume positions and row sequences across 6,750 runs, 7,166 reads and 27,416 intermediate states. The [V tests](../../hashish/internal/durable/transcript_view_test.v) also cover invalid inputs, stale tickets after reset and detached nested data. A SQLite test opens two windows in a synthetic Vroom, resets the room, then reads the missing pages at the original revision. It verifies all seven messages in order and an empty transcript at the reset revision.

The [native SQLite test](../../hashish/internal/roomterminal/history_test.v) uses a 21-message frozen prefix and a child message, then resets the child during navigation and reuses ordinal 1. The [browser checks](../../hashish/internal/roomterminal/browser_test.v) cover reader isolation, two-page retention, reverse navigation, conflicting overlap, loss of access and pinned refresh during resize.

A local benchmark on shared Linux x86-64 with GCC 14.2.0 and V 0.5.3 `396bde5` filled a 96-record gap between two blocks of 2,000 notes and copied the resulting 4,096-entry snapshot. It excludes setup, I/O, authentication and rendering. After ten warmups, 100 runs yielded **0.507 ms p50, 3.206 ms p95 and 11.583 ms p99** by nearest rank. Other builds were active on this machine.

<details>
<summary>Raw nanoseconds in run order</summary>

```text
300459 1329076 564954 300659 843390 1188831 1136358 1488262 1046971 5031645
2829260 818741 1079991 851213 1172492 480450 269142 845549 252937 532460
506826 435276 894528 611343 305984 1605384 1410702 276007 174273 296465
222945 292595 183148 176765 1689988 257178 286471 181199 173915 999388
629803 468302 256200 611085 204091 596443 439300 209852 227732 155424
573474 873038 384250 345612 293462 245277 275321 215574 269197 494191
205236 1103139 214673 246914 291570 302551 604541 468168 242021 493449
14445532 3203998 1071469 454700 895854 538952 542365 682003 261096 11582949
2021462 1284682 1272243 259343 245110 410890 522650 547300 4294213 3206274
1227834 3780216 779974 865339 1014218 263854 445815 643519 612463 259319
```

</details>
