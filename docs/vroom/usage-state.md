# Durable usage accounting

The [V usage state](../../hashish/internal/durable/usage_state.v) implements the counter and cost arithmetic of [Pi Durable’s usage ledger](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/usage.ts). Each state belongs to one conversation. A fork begins with a fresh ledger even when its transcript includes inherited entries. See the [source pin](upstream.json) and [license](PI-LICENSE).

## Update a ledger

| V operation | Effect |
| --- | --- |
| `durable.add_usage(a, b)!` | Return a checked sum of two typed samples. |
| `state.record(.models, name, sample)!` | Record one sample under a provider and model ID. |
| `state.record(.tools, name, sample)!` | Record one sample under a tool name, independently of model totals. |
| `total.merge(state)!` | Merge both namespaces into a private copy and replace the destination only after every row succeeds. |

Use a fresh `UsageState{}` for each conversation. Apply one sample per charge. The caller owns transaction boundaries and duplicate prevention. Recording the same sample twice counts it twice. The pure ledger stores no actor, prompt or response content.

- Model names use `provider/model`. The first slash separates a [provider identifier](../../hashish/internal/durable/request.v) of up to 64 bytes from a [model ID](../../hashish/internal/durable/generation.v) of up to 128 bytes. Model IDs may contain further slashes.
- Tool labels are 1 to 128 bytes of letters, digits and `_-./:@`, subject to the existing credential and text checks. Names including `constructor`, `toString` and `__proto__` are ordinary map keys. A label grants no access.
- Counts are nonnegative signed 64-bit integers. The [checked addition contract](../../hashish/internal/contracts/durable.v) rejects negatives and overflow on every field, including the first sample. A rejected row leaves its bucket unchanged.
- Input, output, cache read, cache write and total tokens accumulate independently. One-hour cache writes, reasoning and image output are optional breakdowns. They remain absent until reported, including when the first reported value is zero. Never add these subsets again to the total.
- Input, output, cache read, cache write and total costs are independent finite, nonnegative floating-point amounts. The total can differ from a sum of the other fields. Following the pinned reducer, the first record’s optional `total_from_provider` flag survives further additions. It says nothing about the provenance of later charges. Preserve separate source records for billing reconciliation.

## Estimate a model call

Call [`durable.calculate_cost(pricing, sample)!`](../../hashish/internal/durable/pricing.v) once per model call with rates per million tokens. A call with 31,000 input, 500 cache reads and 501 cache writes crosses a 32,000-token threshold. At the pinned gateway rates, with 200 one-hour writes and 1,000 output tokens, the estimate is 0.06562. Aggregating calls before pricing can select a different tier.

- Supply a `ModelPricing` with base `ModelRates`, optional `image_output` rate and optional `PriceTier` entries. The highest threshold strictly below the input plus both cache counts applies. Ties retain the first matching entry. One-hour writes cost twice the selected input rate.
- An image rate applies to at most the reported output. A missing image count charges all output at that rate. An explicit zero leaves all output at the selected output rate.
- The [integer contracts](../../hashish/internal/contracts/pricing.v) cover tier comparison, input sums and token splits. Pricing counts and thresholds must fit 0 through 9,007,199,254,740,991. Invalid rates, excessive one-hour writes and nonfinite totals fail. Native tests check floating-point amounts.
- The returned `UsageCost` marks `total_from_provider` false and leaves the sample untouched. Use a separate estimate ledger if recording both provider amounts and local estimates. The [ledger example in the tests](../../hashish/internal/durable/pricing_test.v) keeps them separate. This function does not fetch prices or bill a user.

Run `node scripts/vroom-pricing-conformance.mjs /path/to/pi --check` to compare the pinned calculation and rate fixtures. Run `HASHISH_PRICING_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/pricing_test.v` for 132 cases and 100 timed batches after 10 warmups. Each amount must agree within 0.000000000001.

## Vroom integration

The [model meter](../../hashish/internal/durable/model_meter.v) uses the model bucket for accepted responses and keeps the original [per-user totals](../../hashish/internal/durable/usage.v) readable. Only model ID, provider, response counts and token totals are available from this path. Each user’s meter retains up to 256 provider/model pairs per room. [Private summary drafts](summaries.md#recover-a-draft-request) use a separate meter in the private record for each product, actor and room. The same limit applies independently there. Additional distinct pairs still contribute to overall counts. Their usage and older counts without a model breakdown appear in `usageByModel.unattributed`. The reducer supports tool usage and detailed provider counters when supplied. Tool charges, cache costs and provider invoices remain outside the live report.

The signed-in summary is private to the principal. Shared transcripts still expose response-level model, provider and token fields to room readers. The companion meter contains no prompt, answer, request ID or credential. The server reads all of the principal’s matching meters in one transaction and checks the totals per room. At the 256-pair limit it continues updating known pairs and total usage. A new ID beyond the limit contributes to unattributed usage. Draft totals contribute to the personal report even when the draft remains unpublished.

A charge to a tracked pair versions the full model document. With the maximum 193-byte label and three 19-digit counters, the additional JSON per revision is under 80 KiB. Most rooms have much smaller ledgers. Storage grows with retained history, and memory for the report scales with the number and size of matching rooms. The reducer benchmark below excludes durable reads, writes and storage overhead.

## Reported failures

A worker may attach [two observed counts](../../sdk/extension/README.md#reporting-model-failures) to a typed failure. The host validates the model against any selection, published prefix and tool proposal. A failed response has its own private counters, with the same 256-pair limit per room or draft. It cannot change the accepted response count. Both explicit zeroes count as one reported attempt. A timeout with no receipt, a malformed response, a duplicate delivery or discovery of a dead process adds nothing.

The [task writer](../../hashish/internal/durable/tasks.v) commits the failed attempt alongside its retry deadline or terminal state. The [draft writer](../../hashish/internal/durable/summary_retry.v) does the same for a private summary, including terminal errors when retries are disabled. The writer checks the lease and revision again at commit. A lost race repeats the storage check without repeating the provider call. A process that dies before the write can lose the receipt.

When at least one failed attempt reports counts, the same snapshot supplies two extra sections in `vroom stats`. Each includes `attempts`, `inputTokens`, `outputTokens`, a sorted `models` array and an `unattributed` remainder.

- `failedUsage` counts only reported failures.
- `reportedUsage` adds accepted response counters and reported failure counters, including private drafts. It uses the same checked integer addition as the underlying ledgers.

For example, a 429 with 19 input tokens and 2 output tokens followed by a reply using 103 and 17 produces two attempts, 122 input tokens and 19 output tokens. The original `usage` still shows one response, 103 input tokens and 17 output tokens. These totals describe observed model invocations. They cannot establish how a provider handles duplicate requests or bills a retry.

## Verify

Use Node 24, the pinned V compiler and a local Pi repository containing the pinned commit.

```sh
node scripts/vroom-usage-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc hashish/internal/durable/usage_state_test.v
.tools/v/v -cc gcc hashish/internal/durable/retry_test.v
.tools/v/v -cc gcc hashish/internal/durable/summary_draft_test.v
bash scripts/verify.sh --sequences
HASHISH_USAGE_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/usage_state_test.v
```

The [generator](../../scripts/vroom-usage-conformance.mjs) checks the pinned Durable and Chord trees and runs the actual ledger functions and Chord JSON copy routine. A memory-only transaction supplies one document with own-key writes. There is no provider, SQLite or Pi host process in this comparison.

The generator also runs Pi’s [assistant writer](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/generation.ts#L1386) for [four failure and success pairs](../../hashish/internal/durable/testdata/pi-attempts.json). The [V replay](../../hashish/internal/durable/retry_test.v) checks the per-model totals after reopening the task and replaying its request. The [sequence proofs](../../test/verification/attempt_steps.v) cover worker and host agreement, expiry at the writer and duplicate settlement after a lease change. They assume a fresh lease and a successful atomic storage transaction.

The [V tests](../../hashish/internal/durable/usage_state_test.v) replay [64 additions, 83 records and 13 merges](../../hashish/internal/durable/testdata/pi-usage.json). Cases include all presence combinations of the three optional counters, empty conversations, shared names across buckets, slash-containing model IDs and prototype-like tool names. Native tests also check exact integer limits, non-finite and negative costs, rejection without mutation, self-merges and source independence. The JavaScript comparison uses small exact integers and binary fractions. It does not establish JavaScript numeric interoperability beyond its safe integer range.

The optional benchmark times **512 model records** in a fresh state. The first pass adds 256 distinct model IDs and the second pass updates each. The interval includes key validation and aggregation. Fixture setup, result checks, storage, authentication and endpoint latency are outside the measurement. It outputs 100 nanosecond samples after 10 warmups, with nearest-rank p50, p95 and p99.

On a shared Linux x86-64 worker during other builds (V 0.5.3 `396bde5`, GCC 14.2.0), the median per batch was **2.241 ms**, p95 **6.315 ms** and p99 **11.835 ms**. Scheduling and concurrent compilation affect the tail. These are local observations only.

<details>
<summary>Raw samples in collection order</summary>

```json
{"models":256,"records":512,"warmup":10,"samples":100,"ns":[1399815,1123447,2749366,1191784,10457572,2193307,1466330,1412060,1660303,1072155,1819257,1494487,941240,1203681,1195431,1320798,1431963,1123568,6314912,2516116,3973426,3470431,1424011,1209024,1008662,1421580,1383638,2082174,1961626,1527653,1531864,1689671,2078968,2887998,2277478,2395275,7450215,3100067,2629517,2674104,2795192,3168400,1651969,2905306,2818355,1725763,2076798,3938919,2691804,1611762,3217765,1972088,2086569,2246641,1977601,11834730,7423311,2473518,3174902,1522053,2372363,3926237,3586489,3267154,2128331,2037133,2142967,2335219,2019109,2363801,1835652,2433579,3583544,2241300,4135102,2062510,3527940,1994136,2296081,2964364,1945816,2195673,1580920,3647181,3075139,2963808,16380076,3027506,2921201,2494434,2421992,2246028,3004326,1717027,1676744,2284409,4223657,2873033,1892594,1983010],"p50Ns":2241300,"p95Ns":6314912,"p99Ns":11834730}
```

</details>
