# Durable context compaction

The [V planner](../../hashish/internal/durable/compaction.v) implements the deterministic part of Pi Durable compaction at the [pinned revision](upstream.json). It works on authorized, resolved messages in memory. Provider calls, scheduling, checkpoints, hooks and recovery remain separate responsibilities.

The [Vroom review](summaries.md) uses the cut selection and estimates below. A reviewer can write a note or ask an approved model for a private draft and save the edited text separately. For a blocked prompt, the user can also [authorize one automatic summary](#automatic-placement) before generation.

## Building a plan

1. Resolve `compaction_policy(harness, conversation, provider, model_id)`. Defaults enable compaction, reserve 16,384 tokens, retain 20,000 recent tokens and start background work 32,768 tokens before the blocking threshold. For each field the highest priority goes to the conversation's exact `provider/model_id` override, then the harness model override, conversation defaults and harness defaults. An explicitly disabled conversation stays disabled unless its own model override enables it. Zero and absent values are distinct.
2. Pass resolved `CompactionEntry` values to `compaction_view(entries, head)`. Use positive, increasing entry IDs and empty message lists for entries without contributions. Set `head` if the first entry is the prior summary marker. Its ID can be newer than the retained entries. Mark the original leading system entry with `baseline`. The view snapshots the JSON and skips aborted, errored and deferred assistant answers.
3. For automatic runs, call `compaction_threshold(view, planned, context_window, policy)`. Planned inputs count toward usage but stay outside the summary. A strict crossing of the window minus the reserve returns `blocking`. Crossing the earlier background threshold returns `background` when that margin is positive. An empty string means no work, including when disabled or no cut is available.
4. Call `compaction_plan(view, policy, model_limit)` for manual or automatic planning. A cut of `-1` means no work. Otherwise the result identifies the first kept ID, largest entry ID and a request budget of 80% of the reserve rounded down, capped by a positive model limit. Use the same revision for extraction and check that the tail still matches before applying a summary.

[Cut selection](../../hashish/internal/durable/compaction_context.v) walks contributions backward to the recent-token budget, then looks forward for a user or assistant boundary with prior content to summarize. Steering messages before a matching tool result cannot split the exchange. If the final tool result exhausts the budget, the last eligible boundary remains available. `compaction_select_cut` returns the zero-based first kept entry or `none`.

`compaction_summarized_messages(view, cut)` returns an independent copy of the prefix, including any previous marker. Results appear in call order after their assistant. For each call the first matching result before the next assistant wins. Missing results become synthetic errors. Orphans and extra results drop out.

## Checking before generation

[Configure a budget](summaries.md#configure-a-context-budget) on a model worker to enable Vroom checks. The [profile resolver](../../hashish/internal/model/compaction_policy.v) applies reviewed [room and model overrides](summaries.md#choose-a-room-budget) at the requested revision. The policy comes from the approved registry. Without this optional field, the host skips the scan and preserves existing provider behavior. Conversational tokens include the entire active text history at the input revision and the planned prompt. The reserve must account for instructions, evidence, tool definitions, attachments and output. This estimate cannot predict the provider's exact usage.

The [V implementation](../../hashish/internal/durable/pressure.v) shares its cut with the [review planner](../../hashish/internal/durable/summary_plan.v). Both traverse frozen parent revisions and honor resets and previous summaries. The estimate includes Pi's wrapper around the earlier summary. The manual selection digest still covers its original text. Only committed messages may be selected. The prompt can change the warning without changing the cut.

The [verified decision](../../hashish/internal/contracts/summary_pressure.v) requires a cut that advances the marker and retains recent context. With no such cut the result is `ready`, even for an oversize prompt. Otherwise a strict crossing of `contextWindow - reserveTokens` blocks the turn. Crossing the earlier threshold warns when the background allowance is positive. A preview returns counts without saving anything. The host [enforces the same decision](../../hashish/internal/engine/generation.v) before enqueueing a turn, even without a preview. A queued follow-up is checked again when the preceding answer advances its input revision. If blocked, the child is declined before its prompt is published or a model attempt begins.

The [pinned comparison](../../scripts/vroom-pressure-conformance.mjs) exercises Pi's real generation preparation with a simulated runtime. The [V test](../../hashish/internal/durable/pressure_conformance_test.v) matches 25 decisions, token counts and boundaries, including five previous summaries. It repeats every decision after a later append. The same comparison also checks how Pi suppresses duplicate background work and resumes after a blocking child. The Vroom blocking path has its own comparison below. Background compaction remains open.

## Provider overflow

A budget estimate can miss a provider's token limit. When a worker reports [a verified pre-stream overflow](../extensions.md#model-failures), the host records `context_overflow` and suppresses transient backoff. By default the task stays failed until the author [approves a specific selection](summaries.md#recover-a-rejected-prompt). Closing the review leaves the failure unchanged.

The [recovery handler](../../hashish/internal/durable/overflow_recovery.v) checks the stored task, current permissions, provider policy, original packet digest and immutable task history. The original submission, activation, claims and retry events may intervene. For [retained catalog reads](tool-search.md#keep-catalog-results-for-recovery), the host accepts only matching intent and result events in order under the original task and actor. A replacement claim can occur between those events. A scheduled submission needs an immutable time-based activation at or after its recorded start. An early claim, a release signal or an expiry cannot qualify. It takes the cut from the frozen pre-prompt revision. The head plan retains the original question in addition to the provider's recent-token target, up to 20,000 tokens. The cut must match the original eligible prefix.

The [file resolver](../../hashish/internal/durable/files.v) checks each original path, revision and digest. The summary receives only the selected history. The host checks current read, context and generation access when rebuilding the original and resumed packets. An intervening room edit invalidates the review. After publication, the worker compares the ordered references against the failed task and reads from the original file revision, even if the files have since changed. Removing a file does not revoke access to its historical versions.

For retained reads, the [engine](../../hashish/internal/engine/retained_reads.v) rebuilds the original continuation from the stored outputs, checks each packet digest and projects the pairs again over the proposed summary. The [durable checkpoint](../../hashish/internal/durable/retained_reads.v) saves new digests and a fresh key for the changed request. The original permission, model call IDs and remaining budget survive publication. A missing result or a revoked offer stops recovery.

A successful confirmation writes a shared untrusted summary and a `resume` event in one Chord transaction. A new request key distinguishes the changed input at the provider. The room keeps one task ID, a single question and the original attempt number. The worker rebuilds context from the saved summary and retained pre-prompt history. Stale approvals, interrupted previews and another overflow cannot reopen that task. An exact replay returns its receipt without issuing a new summary call. A provider may charge twice if the process dies before saving a completed response and the lease expires.

The author can also [approve one selection in advance](summaries.md#approve-one-recovery-before-sending). The [host](../../hashish/internal/durable/approved_overflow.v) rebuilds the approved selection at the original revision and compares the previous summary, both boundaries and the selected entries with the recovery plan. The retained suffix includes the submitted prompt. A changed selection or an input that still exceeds the budget stops publication. A successful reply with a usage warning, a quota rejection or a bare HTTP 413 cannot request recovery. See the [behavior comparison and measurements](quality.md#overflow-recovery).

## Automatic placement

[Summarize and send](summaries.md#summarize-and-send) is a single-use authorization to publish an unedited note and submit the reviewed prompt. It applies to one blocking, immediate text turn in an idle room. It requires the provider registry setting `allowAutoCompact`, the matching plan hash and explicit `share: true`. The broker rechecks current sign-in, product, role grants, model choice and policy. The map also requires the context feature to remain enabled. A private draft never becomes a shared note through this route.

1. [The V handler](../../hashish/internal/durable/auto_summary.v) reconstructs the authorized cut. The proposed prompt, recent messages, attachments, tools and product evidence stay out of the child request. If the smallest possible note would not fit, the provider receives nothing.
2. A synchronous request uses the selected model and effective thinking level. The private result and usage commit together. Invalid output stops the turn. A valid result that still exceeds the input budget stays private and contributes to personal usage.
3. Vroom stages a shared untrusted note and reconstructs the answer packet at that revision. It checks the policy, grants, original packet and new packet before committing. [Chord](../../hashish/internal/chord/store.v) writes two independently addressable revisions in one SQLite transaction. A concurrent edit or a failed check leaves the shared room unchanged by this turn.
4. The ordinary task runner answers the prompt from the summary revision. If answer generation fails later, the note and submitted prompt remain in the transcript. Repeating the exact original request can recover its receipt. A recovered private result can also finish publication after a process interruption. External providers can still bill for repeated attempts after a lost lease.

The [pinned comparison](../../scripts/vroom-auto-summary-conformance.mjs) exercises Pi's blocking selection, summary, placement and preparation after the child finishes. The [V suite](../../hashish/internal/durable/auto_summary_conformance_test.v) compares eight successful placements and six stopped requests, including a previous note and blank responses. Two hook cases run only in Pi. The [placement tests](../../hashish/internal/durable/auto_summary_test.v) cover lost responses, a changed catalog and concurrent edits. [Storage tests](../../hashish/internal/chord/pair_test.v) check rollback of both revisions and exact replay.

Vroom enforces the available input budget again after summarizing. Pi can proceed after a single completed child even if the threshold is still exceeded. Long histories may need multiple manual reviews in Vroom. Custom hooks, deferred summaries, automatic overflow retries and background placement remain open.

## Summary prompts

[`summary_source(plan, focus)`](../../hashish/internal/durable/summary_prompt.v) accepts a reviewed, nonempty prefix and returns three strings named `system`, `transcript` and `instructions`. It wraps an earlier summary as the first user message, then serializes only the selected user and assistant text. It preserves whitespace and literal tags. An optional focus follows the fixed instructions. Keep these strings separate until rendering. Parsing the transcript for closing tags would let a message alter the prompt boundary.

The [local worker](../../examples/extensions/local-model/main.v) reconstructs Pi’s user message and adds a compiled safety instruction and any model mode suffix to the system message. The provider request omits tools, attachments and the retained tail. The review estimate counts the earlier summary text before wrapping and excludes the instructions. Use the provider's reported usage for [personal metrics](usage-state.md#vroom-integration).

For [opted-in drafts](summaries.md#retry-a-private-draft), Vroom stores the next eligible time privately. The open panel or caller replays the same request when due. A [lost lease](summaries.md#recover-a-draft-request) counts toward the approved budget. The reviewer still decides whether to publish the result. Automatic background compaction, provider-specific retry hints and external cancellation delivery remain open.

## Accounting and disclosure

[Message estimates](../../hashish/internal/durable/compaction_messages.v) use UTF-16 units divided by 3.5, rounded up. Each image costs 4,800 units. The newest measured assistant after the summary marker replaces earlier estimates. Usage comes from total tokens or the sum of input, output, cache read and cache write counts. Retained pre-marker usage cannot replace the summary estimate.

`compaction_serialize_conversation` omits system, thinking and image blocks. Visible text, tool arguments and results remain sensitive, untrusted input. Apply reference permissions before creating the view and keep transcripts out of telemetry. `compaction_summary_text` accepts only a completed assistant response with nonempty trimmed text, a stop reason of `stop` and no tool calls.

The V boundary accepts well-formed JSON with valid UTF-8. A batch allows up to 65,536 entries and messages, 8 MiB of strings and keys, 524,288 JSON values and depth 32. IDs and integer counts stay within the JavaScript safe range. Tool output truncation keeps whole Unicode scalars within 2,000 UTF-16 units and counts the actual omitted units when a surrogate would split. Compact V JSON can differ from JavaScript for numeric property order, floating-point formatting and escaping. These differences can affect rendered arguments and token estimates.

## Reproducing the comparison

Run these commands at the repository root with a local Pi clone containing the pin and Node.js supporting `stripTypeScriptTypes`.

```sh
node scripts/vroom-compaction-conformance.mjs /path/to/pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-pressure-conformance.mjs /path/to/pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-auto-summary-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc hashish/internal/durable/auto_summary_conformance_test.v
HASHISH_AUTO_SUMMARY_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/auto_summary_test.v
.tools/v/v -cc gcc hashish/internal/durable/pressure_conformance_test.v
HASHISH_PRESSURE_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/summary_plan_test.v
node scripts/vroom-summary-prompt-conformance.mjs /path/to/pi --check
node scripts/vroom-summary-retry-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc hashish/internal/durable/compaction_test.v
.tools/v/v -cc gcc hashish/internal/durable/summary_prompt_test.v
.tools/v/v -cc gcc hashish/internal/durable/summary_retry_oracle_test.v
```

The [comparison script](../../scripts/vroom-compaction-conformance.mjs) reads the pinned Git blobs for Durable agent, compaction, context and generation plus AI text and token estimation. It evaluates the original decision functions and compares their outputs with the [fixture](../../hashish/internal/durable/testdata/pi-compaction.json). The V tests replay 56 policy cases, 26 views, 260 cuts, 546 thresholds, 16 serializations, 10 summary outcomes and 40 request limits. Native tests also cover rejected inputs, Unicode boundaries and independent snapshots.

The [prompt comparison](../../scripts/vroom-summary-prompt-conformance.mjs) runs the pinned summary placement and formatting functions with an in-memory append. The [V tests](../../hashish/internal/durable/summary_prompt_test.v) match [eight prompts](../../hashish/internal/durable/testdata/pi-summary-prompt.json) byte for byte, including four updates to earlier summaries and five focused requests. The comparison covers the Pi templates before the local worker adds its safety instruction. It requires no model endpoint.

The [retry comparison](../../scripts/vroom-summary-retry-conformance.mjs) drives Pi’s compaction task with a synthetic model and clock. The [V tests](../../hashish/internal/durable/summary_retry_oracle_test.v) check [the same cases](../../hashish/internal/durable/testdata/pi-summary-retry.json) across HTTP statuses 400–599, 44 policy and timing cases, three cancellation points and five outcomes after a retry. Vroom receives numeric statuses and a provider limit flag. The comparison excludes real provider diagnostics and billing.
