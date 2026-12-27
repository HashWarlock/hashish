# Rebuild a Durable context range in V

The [range reducer](../../hashish/internal/durable/context_range.v) works on a single, already authorized sequence of records. Supply all entries visible in a conversation in ascending ID order, including inherited entries up to the authorized fork boundary. The caller must establish snapshot isolation and access before calling the reducer. This module has no identity check, storage reader, task launcher or model client.

For a committed view from an open store, use [readContext](conversation-tails.md#read-committed-conversation-context). The session captures the head and tail under the same lock used by its writer.

## Select the history

1. Use `context_range(records, current)!` with the latest authorized snapshot, or pass `false` to pin a historical view. Empty history is valid.
2. `range.entry(id)` finds a raw record by binary search within the retained bounds. An omitted contribution can still have a raw entry. Raw records can contain private text. Do not send this object directly to an agent.
3. `range.advance(appended)!` returns a new range after one contiguous commit to the same conversation. Historical ranges ignore later commits. A marker moving the retained start backward requires a fresh read from storage. The V function returns an error on that operation, while Pi discards the cached range.
4. `range.view()!` returns the active records, per-record contributions, ordered provider messages and the newest head or JSON null. Use only the authorized `messages` projection as candidate input. The caller must still apply the destination's content and tool policy.
5. `range.compaction()` feeds the same contributions to the [compaction functions](compaction.md). `compaction_select_cut` chooses a retention point. `compaction_summarized_messages` orders the prefix. It neither creates nor publishes a summary.

## Replay rules

- The newest visible marker defines the retained interval. Its entry comes first. Older markers inside the interval still contribute edits.
- The last edit of each target wins. Omission and replacement affect only the model contribution. Aborted, deferred and error responses contribute no messages.
- An eligible original system message leads the request. An edited-in replacement with identical text has a different identity. The first system message can also lead a sequence of only user inputs.
- Tool results appear in call order after their assistant. The first matching result before the next assistant wins. An unmatched result is dropped. A missing result produces the upstream error marker, without invoking any tool.

The reducer validates increasing positive safe IDs, edit shape, message projections and the compaction input budget. A new current range rebuilds its retained entries. Pi also has an incremental fast path for appends without edits. Its storage scans, cache invalidation and provider invocation are outside this port. [Vroom summary reviews](summaries.md) use the reducer on a bounded set of committed text messages and any previous summary. Ordinary generation receives the saved summary through the context packet. Pi's complete edit and provider lifecycle remains separate.

## Reproduce

Run the [source comparison](../../scripts/vroom-context-range-conformance.mjs) with Node 24 and an existing local Pi repository. It loads [context.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/context.ts) from the pinned Durable tree. It supplies the system entry kind from that revision and executes the real range reducer on synthetic entries. The [V replay](../../hashish/internal/durable/context_range_test.v) compares all returned fields by canonical JSON digest. It also covers malformed edits and the summary retention boundary.

```sh
node scripts/vroom-context-range-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc hashish/internal/durable/context_range_test.v
HASHISH_CONTEXT_RANGE_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/context_range_test.v
```

Local checks passed 24 traces with 59 states and 251 lookups. The optional benchmark appends a single omission to 128 preloaded user inputs and materializes the revised view. Timings include validation, replay and output copying. They exclude storage, authentication and network requests. On a shared Linux x64 host using GCC, nearest-rank median was 0.995 ms, p95 was 2.584 ms and p99 was 3.324 ms. These measurements provide a local reference only.

```json
{"initialEntries":128,"warmup":10,"samples":100,"p50Ns":995121,"p95Ns":2584163,"p99Ns":3324263,"ns":[693281,2577877,1512105,1411483,1732930,1709560,2015024,2775405,2584163,1137836,1242979,784995,961134,922213,1060229,911339,1057894,3052429,1035572,911291,904888,891475,1722564,1310480,1300998,1501812,2873353,1366077,1113904,1294434,844092,879171,988857,937312,930996,1949894,1059960,856095,739804,966453,1048933,780103,875519,797235,2153255,788673,884878,931188,791528,870018,979563,907431,987278,2021348,892519,822181,922835,879361,729902,1192180,742373,786223,2247880,1033368,1018164,1195562,1023204,823310,1175398,938676,1021886,2054843,686802,1482234,752941,1142940,1053360,1049940,1457938,783598,2105918,832044,814743,824498,1154126,888324,995121,969438,1733288,4168381,698554,740766,1090141,965095,1155602,800364,1103325,1699010,3324263,741904]}
```
