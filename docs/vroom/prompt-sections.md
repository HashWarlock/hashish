# Render and plan system prompts in V

The [V prompt module](../../sdk/extension/prompt/sections.v) renders ordered sections and computes changes. The [Durable planner](../../hashish/internal/durable/prompt_sections.v) replays trusted system messages and prepares a proposal for the next turn. This port follows [Pi Durable prompt.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/harness/prompt.ts) and [Pi AI transcript.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/ai/src/utils/transcript.ts) under the [upstream license](PI-LICENSE).

## Local model requests

The approved [local model worker](../../examples/extensions/local-model/main.v) calls `prompt.render` for ordinary plain or streaming chat requests. Five compiled sections define the task, trust boundary, response to missing evidence, tool restrictions and model mode. The worker joins their text with spaces to produce one system message with the original wording. Changing these instructions requires rebuilding the worker and approving its new digest.

The renderer takes no request fields in this path. Product evidence and reviewed summaries stay in the user message under `untrustedContext`. Each history item carries only its validated user or assistant role and an `untrustedMessage` envelope. The final question stays in a user message. The worker sends no tool declarations. It rebuilds the full instruction text on retries and after compaction, without storing system entries.

For a [private summary draft](compaction.md#summary-prompts), the worker verifies the compiled summary template and sends one system message and one user message. The former adds local safety and model-mode instructions. The latter holds the selected transcript, fixed summary instructions and optional focus. The worker offers no tools or live room history in this path.

## Inputs and results

1. Take an authorized, bounded [context range](context-range.md) and call `view()!`. Only the host may mark content as a system entry. Keep user posts, reviewed summaries and model output out of the system prompt.
2. Call `prompt_state(messages)!`. Only system messages contribute section patches and tool changes. An update preserves a section's position. A null value deletes it and re-adding appends it. Each system message removes tools before adding declarations.
3. Invoke approved renderers in registration order. Pass their final outcomes to `prompt.render(state.sections, results)!` from `sdk.extension.prompt`. The default tag wraps text with the section key and newlines. For untagged text use `tag: false`. Omission drops a value. A failed renderer preserves the shown value, if present, and returns the failed key. Cancellation fails the proposal.
4. Call `prompt_draft(view, sections.desired, authorized_tools, timestamp)!`. JSON null means there is no change. Otherwise the draft supplies a system message, with edits when a new baseline supersedes earlier entries. The caller must recheck grants, broker approval and the revision before committing any draft.

A new head with no later system entry requires a complete baseline in requested order, even for an empty prompt. Other turns carry only changed and new sections, removals and tool changes. A changed declaration removes the old name and adds the new declaration. Reordering alone leaves the current order intact.

## Scope

The planner handles plain JSON with unique, valid names, approved schemas and bounded message arrays. The host supplies trusted rendering outcomes, including cancellation. The projection allows only name, description, parameters and optional constrained sampling at the top level of a tool declaration. The embedded schema and sampling object must already be safe to disclose. They preserve input order. JavaScript numeric property enumeration and number spelling may differ from V. The planner does not invoke callbacks, store a draft, change policy or grant tools. Its stateful proposals and tool changes remain separate from local model requests.

## Checks

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-prompt-sections-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/internal/durable/prompt_sections_test.v
.tools/v/v -cc gcc examples/extensions/local-model/main_test.v
HASHISH_PROMPT_SECTIONS_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/prompt_sections_test.v
```

The generator executes the pinned TypeScript functions on synthetic messages with a local entry-kind predicate. V replays 36 section cases, 540 plans, 535 changed drafts and 300 baselines. Tests also exercise abort, malformed declarations, metadata exclusion, reordering, removal, Unicode text, detached schema fields and the V context reducer.

The worker tests check both response modes against the original prompt bytes, including hostile metadata. The [signed-in integration test](../../test/integration/generation.mjs) inspects actual loopback HTTP requests, including retries and the first request after a reviewed summary.

The optional timing run plans one turn after 64 system messages with 64 tools. It changes 16 sections and replaces eight declarations. The timer covers planning and declaration copies, excluding input preparation, host rendering, storage, transport and assertions. One Linux x64 GCC run with V 0.5.3 (`396bde5`) measured 1.971 ms p50, 3.879 ms p95 and 4.957 ms p99 over 100 samples after ten warmups.
