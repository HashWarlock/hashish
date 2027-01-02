# Vroom quality checks

For transcript search, see the [pinned comparisons and benchmark](search.md#reference-checks-and-timings) and [raw samples](search-measurements.json).

## Pinned comparison job

The [Linux comparison job](../../.github/workflows/native.yml) has a 45-minute limit. Two previous runs exhausted 25 minutes at different stages. [Job 164932924154](https://github.com/HashWarlock/hashish/actions/runs/53258830532/job/164932924154) stopped in the 274th comparison. [Job 164898428046](https://github.com/HashWarlock/hashish/actions/runs/53247986904/job/164898428046) finished 299 comparisons before the telemetry exchange was cancelled. A separate [300-comparison run](https://github.com/HashWarlock/hashish/actions/runs/53254741124/job/164919903468) completed in about 16 minutes. The change affects the job deadline alone. All comparisons, individual test limits, permissions, exchanges and failure conditions remain in place.

## Native build scheduling

Each PR has one running native workflow and up to one pending revision. A newer push replaces an older pending build while the active build finishes. This preserves platform results on slower runners. Always match the workflow to the revision under review.

The [25-minute comparison job](https://github.com/HashWarlock/hashish/actions/runs/53282031377/job/165006794765) on `41cc20b` reported all 19 steps successful but ended with a cancelled job after about 25 minutes. Its [Linux ARM job](https://github.com/HashWarlock/hashish/actions/runs/53282031377/job/165006795142) passed. The cancellation still counts as an incomplete check.

## Entry navigation

When someone opens a product page, Back and Forward return to the place they left after a fresh authorized map read. The product inspector stores only an opaque handle in history. The position record stays in memory for the current product and account. A different product, a different user or loss of room access discards the owner. A missing component shows the existing fallback.

The [V rules](../../cmd/vroom_entries/choices.v) decide when to capture a position, transfer an arrival, wait for layout, yield to a control or retire an observer. [Nine sequences](../../test/verification/entry_navigation_steps.v) check consecutive decisions. The [browser adapter](../../cmd/vroom_entries/loader.js) reads geometry, compares decoded URLs, listens for history and focus events, and owns observer cleanup. Reuse it from the generated `viewport.js` asset.

For app-owned handles, create one `VroomEntries.EntryView(element,{allowed,focus:false})` per authorized surface. Have `allowed()` return a boolean for the live account, product and grant. Call `draw({id})` once for the initial page. Call `leave()` before replacing content, `draw({id,shows:'loading'})` while the next page is pending, then `draw({id})` after the authorized response renders. Give whole-page content `shows:'page'`. Call `close()` on scope changes and before detaching the surface.

For native Navigation API history, `listen(render)` observes the entry change and `popstate`. Draw the current entry with its opaque `id`, `url` and stable `screen` identity. Distinct visits use different screens. A modal-only change keeps the screen. Supply tab storage and a namespace only when the pane paths and anchor keys are safe to keep across reloads. Product inspectors omit storage.

| Check | Local result |
| --- | --- |
| [Pi browser replay](../../scripts/vroom-entry-navigation-conformance.mjs) | 68 callbacks in 12 suites. Includes delayed content, replacement, modal routes, focus, garbage collection and frame changes. |
| [Product inspector](../../test/integration/canvas-ui.mjs) | Five checks per browser in Chromium, Firefox and WebKit. Back and Forward restore independent offsets of 835 and 357 pixels after authorized reads. |
| [Other viewport cases](../../scripts/vroom-viewport-conformance.mjs) | 35 original callbacks plus eight local Node tests across both modules. |
| V verification | 190 obligations across 11 decisions and nine sequences. Zero unknown, skipped, disproved or cached. Browser events and DOM bindings are outside the proofs. |
| Module size | 4,742 bytes of Wasm under a 5,120 byte limit. |
| In-memory round trip | 38,458 ns median and 74,051 ns p95. Three warmup batches and 31 measured batches of 10,000 round trips each. |

The [offline host](../../test/integration/entry-navigation-fixture.mjs) uses Chromium layout, document-start scripts, input, storage and history. It supplies synthetic views, a transport gate and two specific fixture edits for remounting the frame and changing the pane generation. It does not build arbitrary Pi plugins or use real accounts. In the product suite two startup attempts timed out under load, one on initial navigation in Firefox and one on the first click in WebKit. Both passed on repeat with the five-second limit unchanged.

Measurements used Node 24 on a shared Linux x64 runner while other checks were active. Each timed round trip saves two entries and restores their positions through the Wasm-backed adapter, excluding network, layout and disk. Windows x64, macOS x64 and ARM64, and Linux ARM64 passed type checks. Device and native platform evidence remains open.

```sh
npm ci --prefix test/integration --ignore-scripts
export CHROMIUM_PATH="$(command -v chromium)"
node --disable-warning=ExperimentalWarning scripts/vroom-entry-navigation-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-viewport-conformance.mjs ../pi --check
HASHISH_ENTRY_BENCH=1 node test/integration/pane-entries.test.mjs
node test/integration/pane-viewport.test.mjs
node --test --test-name-pattern='product page history' test/integration/canvas-ui.mjs
```

Use `HASHISH_PAGE_FIREFOX=1` or `HASHISH_ROOM_WEBKIT=1` with the last command for each additional installed engine.

## Model picks and compact commands

A composer can show a new model immediately while its write is in flight. The [V reader](../../cmd/vroom_reader/model_choice.v) distinguishes a loading choice, an inherited default and an explicit provider, model and thinking level. It checks the host grants before a pick. When the saved value changes outside the pending choices the reader shows that saved value immediately. A late refusal can report its own error without undoing the newer choice.

Create `new VroomReader.ModelChoice(read, notify)` for one conversation. Load `VroomSession` first for the shared thinking vocabulary. Have `read()` return the current `scope` object, boolean `read` and `configure` grants, `saved`, `set(choice)` and `refusal(choice, levelOnly)`. Keep the same scope object for the authorized reader's lifetime and replace it when identity, conversation or grant life changes. Read `state` on each grant and settings update and on notifications. Call `state.choose(choice)` to submit and `close()` on detach. A stale handle cannot issue a write after losing access.

The server must still authorize the operation. Return a promise from `set` that resolves on acceptance, rejects or resolves to `false` on refusal. Supply an approved, localized refusal label from the latest catalog and render `state.notice.text` as text. Raw exception text never enters the notice. An old notice's close callback cannot dismiss its replacement. Model settings and message sends remain separate operations.

For `/compact`, `VroomSession.compactAsked(parts)` returns `undefined` for an ordinary message, an empty object for a bare command and otherwise the trimmed instructions. A mention contributes its public label only. Run `compactFocus` on the proposed instructions before sending to enforce the existing one-line, 256-byte limit.

| Check | Result |
| --- | --- |
| Pi comparison | Three command callbacks, three model choice callbacks and one overlapping-pick callback in each of Chromium, Firefox and WebKit. The [model replay](../../scripts/vroom-transcript-picks-conformance.mjs) also compared 27,000 combinations of saved and pending choices and 812 level comparisons. |
| Grant and error behavior | [Seven tests](../../test/integration/pane-model-choice.test.mjs) covered revoked access, two outstanding writes, edits from another viewer, repeated choices, exception redaction, invalid choices and label-only instructions. The hook used local test providers. |
| Reader regressions | [Reader tests](../../test/integration/pane-reader.test.mjs) checked 230,528 read cursor, dispatch, receipt and route cases. The build reproduced the 8,143-byte reader under its 8,192-byte limit. The native queue and row reuse decisions stay outside the browser. |
| V verification | All 375 obligations passed in 28 functions. These include 114 for five new picker decisions and five [sequences](../../test/verification/model_pick_steps.v), 118 for the existing read controls and 143 for the native transcript and frame rules. The changed read controls replace their previous 52 obligations. |

```sh
.tools/v/v -cc gcc run scripts/build-vroom-canvas.v --check
node --disable-warning=ExperimentalWarning scripts/vroom-compact-command-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-transcript-picks-conformance.mjs ../pi --check
node --test test/integration/pane-model-choice.test.mjs test/integration/pane-reader.test.mjs test/integration/pane-compact-command.test.mjs
```

## Transcript figures

The [native reader](../../hashish/internal/durable/transcript_figures.v) computes context size, last request usage and total spend for a single authorized transcript. It returns numbers only. The [controls](../../hashish/internal/roomtranscript/figures.v) use the transcript language catalog. The [page replay](../../test/integration/transcript-figures-fixture.mjs) uses a synthetic provider and a local V process. A live account, product deployment and physical phones are outside this test.

| Check | Recorded result |
| --- | --- |
| Context and request history | All 18 Pi calculation callbacks passed. The reader uses the newest contributing measurement and estimates later messages. A page break before a measurement or head leaves size unknown. Retained entries use estimates. The last reported prompt can predate compaction. |
| Usage and privacy | The native replay checked the cache ratio, zero prompt, and combined model and tool costs. The result excludes message text, model identifiers and ledger keys. Only the feed reader uses the held size of an emptied mention. The four existing Durable compaction tests passed. |
| Controls | Four original Pi callbacks passed in each of Chromium, Firefox and WebKit on Linux. At 390 pixels, the context meter remains visible and its detail includes cache usage. At 1,280 pixels, all three controls appear. Each opens by name and closes on Escape. |
| Streaming and access | The six streams each contained 200 pieces. Pi's React hook measured one update per stream, at commit. Every page removed the figures on revocation and ignored a later commit. A failed render clears the previous text and allows retry. |
| Formal verification | 153 obligations passed across eight [decision functions](../../hashish/internal/contracts/transcript_figures.v) and six [sequences](../../test/verification/figure_steps.v) with zero skipped, cached, unknown or disproved. These proofs cover numeric limits, contribution, retention, pressure thresholds, revision order and revocation. Parsing and DOM behavior have runtime tests. |
| Timing | On Linux x64 with V 0.5.3 `396bde5` and GCC, 101 timed passes over 64 committed entries had a median of 97.661 µs and p95 of 1.977 ms after one warmup. Other builds shared the host. This measures the V scan in memory and excludes decoding, transport and rendering. |

### Bind the controls

1. Use one `hashish.VroomFigureWatch{}` per authorized conversation view. Call `update(granted, ready, revision, render)` on the reader's event loop. Increase the revision for a committed entry, a loaded page, a ledger, window or locale change. Use the same revision for streamed previews. A lost grant permanently retires the watch.
2. In `render`, use `hashish.vroom_transcript_figures(items, ledger)!` for that authorized snapshot. Pass `json2.null` for a missing ledger. Obtain `pi.transcript` from `hashish.vroom_message_catalogs()!`, select the language and call `hashish.vroom_figure_bar` with the aggregate and `hashish.VroomFigureOptions`. A missing capacity means no selected window. Use `window_pending` while the window loads and `loading` for an empty skeleton.
3. Load `hashish.vroom_figure_styles()` in the host stylesheet. Mount the trusted V output in a stable `[data-composer-figures]` element within an inline size container. Call `VroomReader.bindFigures(element)` once. Apply every changed patch, including empty patches on loading, failure and revocation. Call the returned cleanup function on unmount. Never pass a plugin's own markup as a figure patch.

Reproduce the checks with the same browser setup as the [sender tests](#transcript-senders-and-chat). Set `HASHISH_READER_ENGINE` to `chromium`, `firefox` or `webkit`.

```sh
.tools/v/v -cc gcc hashish/internal/durable/transcript_figures_test.v
.tools/v/v -cc gcc hashish/internal/durable/compaction_test.v
.tools/v/v -cc gcc hashish/internal/roomtranscript/figures_test.v
.tools/v/v -cc gcc hashish/transcript_text_test.v
node --disable-warning=ExperimentalWarning scripts/vroom-transcript-figures-conformance.mjs ../pi --check
```

## Session composer

The [session replay](../../scripts/vroom-transcript-composer-conformance.mjs) compares the V browser module with Pi's field and panel handlers and its declared command bindings. The [page fixture](../../test/integration/transcript-composer-fixture.mjs) runs eight original callbacks on synthetic session pages in each of Chromium, Firefox and WebKit. These tests exercise the session host API. The product board keeps its deliberate Ctrl or Command with Enter shortcut.

| Check | Result |
| --- | --- |
| Keyboard | 16,384 combinations matched the pinned handlers. Personal Send and Queue matches take precedence over Send other. An input method, a key code of 229 and an open suggestion list retain control of the event. Touch Enter passes to the editor. |
| Send | 512 combinations checked the destination, queue choice, current grant, pending access, failed files and empty content. Unknown modes and alternate sends without a shared session were rejected. All eight callbacks passed in each engine, including Stop while a send is outstanding. |
| Notices | The header stayed before the notice. Identical words skipped the redraw while keeping the newest dismiss action. Detaching released the callbacks. |
| V proofs | 527 obligations passed across 20 functions. 175 belong to six new functions, 228 to the five optimized prompt functions and 124 to existing chat decisions. The 228 replace 109 earlier obligations for the same functions in the index. No skips, cached results, unknowns or counterexamples remained. |
| Size | The compiler produced 7,938 bytes of Wasm under the 8,192-byte limit. The same module still checks UTF-16 boundaries, duplicate chips, prompt length and upload readiness. The repository build reproduced the embedded bytes. |

Bind the [browser API](../../cmd/vroom_prompt/loader.js) with `VroomPrompt.session(read)`. Each press reads current session state. Supply `mode` as `solo`, `direct` or `chat`, a fresh boolean `grant`, explicit `pending`, and the content and upload flags. Register the latest Send, Stop and notice callbacks using `update`. Use the return value to decide whether to redraw the notice. Use `sessionKey` with the event, approved key matches and the editor state. Only consume a key if the result differs from `pass`. Dispatch `send`, `queue` or `other` through the session handle. Keep the draft when the handle returns null. Each accepted submission returns its own promise. Recheck permissions on the server and `detach` the handle when the view closes.

Reproduce with the same pinned checkout and browser setup as the sender tests.

```sh
.tools/v/v -cc gcc run scripts/build-vroom-canvas.v --check
node test/integration/pane-prompt.test.mjs
node --disable-warning=ExperimentalWarning scripts/vroom-transcript-composer-conformance.mjs ../pi --check
```

The fixture uses browser keyboard events, synthetic permission snapshots and deferred send functions. It exercises the host callbacks independently of real identity providers and network delivery. Native phone keyboard and screen-reader behavior still requires device tests.

## Transcript senders and chat

The [sender replay](../../scripts/vroom-transcript-senders-conformance.mjs) runs **15 original callbacks across six pinned Pi files**. Four sender cases produced [11 display decisions and 13 comparisons](../../hashish/internal/roomtranscript/testdata/pi-senders.json), including three extra plugin identity pairs and one plugin display case. Chromium, Firefox and WebKit each ran the other 11 callbacks through a [page fixture](../../test/integration/transcript-senders-fixture.mjs) and the compiled [V host](../../test/integration/transcript_senders/main.v).

| Check | Observed behavior |
| --- | --- |
| Identity | A directory rename updated the displayed name. The stored name remained the fallback. A missing reader, matching display name or absent grant never enabled withdrawal. Only an authorized conversation received an open button. The failed reviewer's outcome remained in its accessible name. |
| Queue | Removing row 19 updated row 18's note and removed 19. The other 18 DOM nodes stayed mounted. System replies and writes stayed out of the visible list. Cancel and Edit restored words and mention handles ahead of the current draft once. A drawn input could only be cancelled. Its private prompt never entered the cache or the restored draft. |
| Chat mode | The initial choice waited for the reader to appear in presence. Joins and departures preserved it. While a saved chat awaited access the field stayed editable, three Enter combinations sent nothing and a replacement composer could not force an early send. A fresh Enter routed to people or the agent after resolution. |
| Roles | The native role resolver applied inherited grants, item overrides, group membership and direct denials. The member lookup returned only Send and group size. Five, zero and two members required eight live questions. Shrinking the first group to one released four questions. |
| Proof scope | V proved 157 obligations across 17 functions with no skipped, cached, unknown or disproved obligations. These include 19 existing live decisions and 138 new obligations for selection, routing, disclosure and composed sequences. Runtime tests cover the V host, HTML, event order and the role resolver. |

In 101 Linux x64 samples, computing the changes for the 20-row withdrawal took **27.8 µs median and 844.6 µs p95**. These are local measurements under concurrent compilation. They exclude transport and browser layout. The [native suite](../../hashish/internal/roomtranscript/senders_test.v) checks the two affected identities on every sample. The V host and suite also passed type checks for Linux ARM64, Windows x64, macOS x64 and macOS ARM64.

### Host integration

Use the [public V API](../../hashish/api.v) once per authorized reader, session and conversation. Give `VroomQueuedRows.project` only approved words, mention handles and safe body text. Apply the returned order, removals and replacements. Run `take_back` before the feed operation. Revalidate the signed sender and live grant at the feed, return the ticket to `finish` and replace the current draft only when `focus` is true. Drop this state when changing conversations.

Keep `VroomChatScope` and its role snapshot on the server. Resolve each question from the caller's current share row and each person's effective Send permission. Refresh the answer set after grant or membership changes. Release retired holds. Keep `VroomChatSlot` in the reader's local page storage and pass the current authorization to `submit` on every attempt. A display name, saved preference or stale hold grants no permission.

Reproduce with the checkout recorded in [upstream.json](upstream.json), the repository compiler, Node 24, the test dependencies and a local Chrome binary in `CHROMIUM_PATH`.

```sh
.tools/v/v -cc gcc hashish/internal/roomtranscript/senders_test.v
.tools/v/v -cc gcc hashish/transcript_text_test.v
node --disable-warning=ExperimentalWarning scripts/vroom-transcript-senders-conformance.mjs ../pi --check
```

Set `HASHISH_READER_ENGINE` to `firefox` or `webkit` for the other Playwright engines. The test adapter mounts synthetic pages and uses a local role snapshot. These runs do not exercise a deployed identity provider, production plugin composition, mobile assistive technology or remote transport. [06.12, 06.13 and 16.02](acceptance.md) remain open.

## Transcript reading

[Reading replay](../../scripts/vroom-transcript-reading-conformance.mjs) and [shared views](../../scripts/vroom-transcript-views-conformance.mjs) use the pinned Pi revision. Together with the [lifetime replay](../../scripts/vroom-transcript-lifetime-conformance.mjs) and the [paging regression](../../test/integration/canvas-ui.mjs) they cover nine Transcript test files. They exercise read and presentation state. Full Transcript component and plugin parity remains open under [06.13](acceptance.md).

| Check | Evidence and limits |
| --- | --- |
| Private read position | Two original mark callbacks use a single authorized session adapter. Each write or query reopens the [V SQLite store](../../test/integration/read_marks/main.v) in a separate process. A lower mark preserves the newer one. A different reader sees no mark. A missing room is forbidden. The page keeps an observed answer across a disconnect within the same scope. |
| Browser | Chromium, Firefox and WebKit each ran five upstream page cases with a test host. The original listener and two row callbacks also ran against Vroom. The two React hold outcomes were compared with the Vroom observer, its native write and a generic local warning. This avoids disclosing server diagnostics. These are desktop browser engines. Physical VoiceOver and TalkBack still need their own checks. |
| Earlier pages | The Chromium case adapts the upstream 128-answer scenario to Vroom's bounded local pages. It delays a room refresh, withdraws Read, then delivers the old page. The content stays gone. A renewed grant can reopen a fresh transcript for the same viewer and reach the first answer without Retry. A viewer switch or navigation cancels the route. |
| Row identity | Six original reveal callbacks and two original shared-row callbacks produce the [reference trace](../../hashish/internal/roomtranscript/testdata/pi-views.json). The V tests replay the opening texts, handle identity, listener transitions and 11 build requests. The upstream hot-swap case checks garbage collection of the original card set. V retains numeric generations and input IDs. Its cache holds no plugin closure. |
| Component lifetime | Chromium runs two original callbacks with a test mount and the shipped scroll controller. Synthetic scroll and trusted browser scroll both left zero frames queued by the list. The mounted tool card stayed reachable. All four generation tokens disappeared after unmount across three repetitions. This checks retention in a local page with an in-memory plugin host. |
| Proof scope | [Visibility and dispatch](../../cmd/vroom_reader/transcript_progress.v), [row reuse](../../hashish/internal/contracts/transcript_views.v), [receipt merging](../../cmd/vroom_canvas/reading.v), [storage](../../hashish/internal/contracts/readmarks.v) and the [read](../../test/verification/transcript_progress_steps.v) and [view](../../test/verification/transcript_view_steps.v) sequences together with the existing gesture and live frame functions passed 305 obligations in 31 functions. This includes 134 new obligations and 171 rechecks. No skips, unknowns or cached results. The verifier covers the decision functions. Browser layout, networking, native SQLite and rendering use runtime tests. |
| Size and cost | The embedded reader was 6,915 of 8,192 bytes. The pane engine stayed at 65,437 of 65,536 bytes. On Linux x64 with other builds running, 51 timed batches of 1,000 one-row cache hits had median 61.9 µs and p95 2.56 ms per batch. This measures the native cache with test assertions and excludes rendering. |

Run from the repository root with Node 24, the pinned V compiler and the browser dependencies installed under `test/integration`. Select a browser with `HASHISH_READER_ENGINE=chromium`, `firefox` or `webkit`.

```sh
node scripts/vroom-transcript-reading-conformance.mjs /path/to/pi --check
node scripts/vroom-transcript-views-conformance.mjs /path/to/pi --check
node scripts/vroom-transcript-lifetime-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc -stats hashish/internal/roomtranscript/views_test.v
node --experimental-sqlite --test --test-name-pattern='read cursor|reader progress|session marks' test/integration/canvas-ui.mjs
bash scripts/verify.sh --sequences
```

### Use the native transcript views

Create a `VroomSharedRows` per authorized conversation. Call `build` with an immutable item generation, card generation, session, detail level and optional revealed entry. Supply row keys and dependency IDs through the builder. Use a new generation whenever the input changes, including card removal. Drop the view or call `clear` on access loss.

Create `vroom_reveals` with the opening rows and optional streaming timestamp. Feed committed snapshots in order. Use `handle` for streaming text and `kept` for a committed answer. Display a missing handle in full. The host renders text, sends `writing` transitions and dispatches the returned listener IDs. Drop this state on unmount or revocation. See the [V API test](../../hashish/transcript_text_test.v).

## Native settings notifications

The [V monitor](plugins.md#follow-live-settings) follows approved file sources and drives the existing follower and recovery decisions. The host supplies an authorized settings reader. The [Dispatch example](../../examples/vroom/settings/main.v) uses a temporary display preference.

| Check | Evidence |
| --- | --- |
| [Pinned comparison](../../scripts/vroom-settings-native-conformance.mjs) | Ten additional watcher callbacks and one Fish snippet test from Pi. Linux directory changes use private temporary files. Darwin events, watcher failures and the Fish shell use test doubles. Combined with [the earlier comparisons](#live-settings), the replay covers all 40 callbacks in Pi's environment watcher test file. |
| [Linux monitor](../../hashish/internal/roomenv/settings_native_test.v) | Twelve native tests passed with V 0.5.3 and GCC, included in 24 passing settings tests. Two edits triggered one fresh read after 501 ms in the measured run. An idle wait and an unrelated sibling write made no host reads. Replacement, missing parents, final links, edits to Fish snippets, read failures, changes in subscription scope and lost permissions were checked separately. |
| [Platform adapters](../../hashish/internal/nativefs/notify.v) | Linux inotify handles passed live checks, including closure and refusal of intermediate links. V source checks passed for the monitor, event replay and adapter tests with Windows and macOS targets on Linux. Native kqueue, Windows folder notifications and registry signals still need execution on their target systems. |
| [Authorization and time](../../hashish/internal/contracts/settings_native.v) | V and Z3 proved 261 obligations across 28 functions in the combined run, including 114 obligations in six native notification decisions. Zero disproved, unknown, skipped or cached. The proofs cover wait bounds, ownership, event classification, paired registry grants and their [composition](../../test/verification/source_views_steps.v). They exclude kernel behavior, host callbacks and elapsed wall time. |

The [Intel](https://github.com/HashWarlock/hashish/actions/runs/53222770758/job/164817161961) and [Apple Silicon](https://github.com/HashWarlock/hashish/actions/runs/53225481535/job/164825973237) jobs reported three reads where four were expected. Both logs stopped at the shared wait assertion. The old monitor could retain an open file in a renamed folder even when the replacement folder had its own watch. [File watch reuse](../../hashish/internal/roomenv/settings_sources.v) now requires live watch and read grants and a matching device and inode. The identity probe reads zero bytes and rejects links. The regression retains the old directory, checks the new target and edits the replacement in place. Tests also cover a different file of equal size, changes in length on the same file and revoked grants. Both macOS targets still need a native run of the fix.

The file monitor uses no ambient profile. Its Linux adapter requires access to `/proc/self/fd`. The Windows registry adapter uses thread-independent notifications on Windows 8 or later. No live registry values, shell credentials or real user profiles were needed. Plugin reload in a deployed host and full platform execution remain open.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-settings-native-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/internal/nativefs/notify_test.v
.tools/v/v -cc gcc hashish/internal/roomenv/settings_native_test.v
.tools/v/v -cc gcc hashish/internal/roomenv/settings_platform_test.v
.tools/v/v -cc gcc run examples/vroom/settings
```

## Live settings

The [host API](plugins.md#follow-live-settings) scopes subscriptions to one machine, principal, product and room. A queued notice carries identifiers. The recipient must still hold a live grant when resolving it. Both replay scripts read Pi at the revision in [upstream.json](upstream.json).

| Check | Result |
| --- | --- |
| [Server and watcher](../../scripts/vroom-settings-watch-conformance.mjs) | Ran 46 original Pi callbacks with stand-in dependencies. Nine server cases supplied 30 actions. Twenty-six watcher cases supplied 24 histories with 332 actions, five stamp comparisons and a source check for periodic timers. Seven registry cases included six helper histories and source checks of the Windows command. Four more callbacks supplied six snapshot expectations. The source checks run only against Pi. |
| [Subscriptions](../../hashish/internal/roomenv/settings_followers_test.v) | Replacement, removal, cross-owner delivery, edits, revoked Work access and a new grant generation invalidate queued work. A failed read withdraws known values. Recovery restores the latest snapshot before reporting coverage. A second setup failure stops the helper until an explicit reload. |
| [File and registry events](../../hashish/internal/roomenv/settings_events_test.v) | V replayed name filtering, link targets, nearest parents, repeated self-writes, file replacement, late notifications, revocation during a scan, 500 ms of quiet, split registry lines and a 60 s readiness deadline. |
| [Linux filesystem](../../hashish/internal/roomenv/settings_snapshot_test.v) | Compared all six observations, including a FIFO, replacement with a FIFO after inspection, a folder with changed descendants and a 3,145,733-byte file. The V reader takes one bounded snapshot up to 16 MiB and feeds SHA-256 in blocks up to 64 KiB. Separate tests cover lost read access during hashing, denied listing, UTF-16 ordering, same-size edits, and a synthetic change event through delivery. |
| [Program supervision](../../hashish/internal/roomenv/settings_program_test.v) | [Seven original tests](../../scripts/vroom-settings-program-conformance.mjs) ran with simulated processes. Fixed POSIX programs in a private directory matched 11 decisions, exit codes and caller texts. The tests also checked closed input, binary data, independent output budgets, cancellation before and after launch, revoked access, and an out-of-group writer observing pipe closure. No program output was returned on failure. |
| [Decision proofs](../../hashish/internal/contracts/settings_watch.v) | V and Z3 proved 144 obligations across 19 functions in the focused run, including 60 obligations in the six new production contracts. Zero disproved, unknown, skipped or cached. [Composed checks](../../test/verification/source_views_steps.v) cover authorization at delivery, bounded retries and both output streams. Native I/O, plugin callbacks, the clock and process termination are tested separately. |

**Platform checks.** The four new V suites passed on Linux x64 with GCC. The same suites passed V source checks with `-os windows -check` and `-os macos -check` on Linux. These checks do not build or execute the platform binaries.

**Measurements on Linux x64.** With V 0.5.3 and GCC during concurrent builds, 1,000 in-memory dispatches after 100 warmups took 4.03 µs at the median, 6.56 µs at p95 and 959 µs at p99. Each measured operation requested a read, applied one new value, resolved two subscribers and signalled a change. This excludes filesystem work and the production broker. In a separate GCC run, the 200 ms and 1,000 ms deadlines returned after 201 ms and 1,005 ms. Cancellation after a child wrote a readiness marker returned 6 ms after launch. These single-run observations are not service guarantees.

**Scope.** The host supplies the OS event stream, paths and approved read results. No shell profile, credential or real registry was read. The [native monitor](#native-settings-notifications) adds event subscriptions. Live plugin reload, native Windows and macOS execution and the rest of the bundled plugin replay remain open. The POSIX-specific program replay skips Windows as in Pi.

```sh
node scripts/vroom-settings-watch-conformance.mjs ../pi --check
node scripts/vroom-settings-program-conformance.mjs ../pi --check
for suite in followers events snapshot program; do
  .tools/v/v -cc gcc "hashish/internal/roomenv/settings_${suite}_test.v"
done
.tools/v/v -cc gcc hashish/internal/nativefs/bounded_test.v
.tools/v/v hashish/source_views_test.v
.tools/v/v verify --resource-limit 2000000 hashish/internal/contracts/source_views.v \
  hashish/internal/contracts/settings_watch.v hashish/internal/contracts/settings_native.v \
  test/verification/source_views_steps.v
```

## Startup recovery

[Login settings](plugins.md#recover-a-settings-read) support two attempts on POSIX systems and separate user and system observations on Windows. The [generator](../../scripts/vroom-login-read-conformance.mjs) runs 14 original callbacks from four Pi suites with stand-in programs and in-memory files. The test adapter checks Pi's record layout without executing the commands. The checked-in data uses display settings in place of the original synthetic variable names.

| Check | Evidence |
| --- | --- |
| Native playback | [Four V tests](../../hashish/internal/roomenv/login_read_test.v) passed under GCC and TinyCC on Linux x64. All eight startup reads, four registry reads and eight direct projections matched. These cover zsh, bash, fish, Nushell, case-insensitive registry lookup, empty values and one-level expansion. |
| Recovery | A missing marker discards the whole first attempt. Only the successful read contributes file paths and values. The tests preserve internal newlines, exclude unrequested records, reject malformed names and reject either unreadable registry source. The original 36 settings examples also passed. |
| Proofs | [Decision contracts](../../hashish/internal/contracts/source_views.v) proved 73 obligations across seven functions, including 20 for attempt selection and 16 for registry status. Zero skipped, unknown or disproved. The parser, host observations and file paths have execution tests. |
| Timing | GCC on Linux x64, one run during concurrent builds. After 100 warmups, 1,000 in-memory zsh retry projections took 9.78 µs at the median, 48.14 µs at p95 and 1.78 ms at p99. This excludes I/O and process startup. |

A trusted host supplies the observations. No startup file or registry was opened. For process supervision and event replays see [live settings](#live-settings). Platform events and live plugin reload remain open.

```sh
node scripts/vroom-login-read-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/internal/roomenv/login_read_test.v
.tools/v/v -cc gcc hashish/internal/roomenv/shell_settings_test.v
.tools/v/v -cc gcc hashish/source_views_test.v
.tools/v/v verify --resource-limit 2000000 hashish/internal/contracts/source_views.v
```

## Localized plugin messages

The [Pi comparison](../../scripts/vroom-localized-messages-conformance.mjs) replays 16 tests from the pinned Translations catalog suite. The [native V reader](translations.md) resolves English, German, Spanish, French, Japanese, Korean, Simplified Chinese and Traditional Chinese. The generator reads the reviewed Pi sources at build time. Rendering uses V and the selected local data files.

| Check | Evidence |
| --- | --- |
| Coverage | [V playback](../../hashish/internal/roomlocale/localized_test.v) compared 3,420 keys in 41 namespaces per language. It checked 21,568 literal entries and 5,792 functions using 328 namespace digests, plus all 352 plugin title and description pairs using eight metadata digests. |
| Rendering | Four argument sets per function gave 23,168 calls. Another 523 examples include the 35 rendered assertions from Pi and boundary cases for quantities, costs, dates, durations and lists. |
| Input checks | Tests cover independent reader state, rejected types and counts, oversized lists and invalid names. [V contracts](../../hashish/internal/contracts/catalog_messages.v) and [composition checks](../../test/verification/catalog_message_steps.v) added 38 obligations for argument bounds and duration units. The focused run proved all 224 obligations across 20 functions with zero skipped, unknown or disproved. JSON decoding, generated prose and locale formatting have execution tests. |
| Timing | Linux x64, GCC, one run. English loaded in 33 ms. Loading a second language with the English fallback took 74–190 ms. After 100 warmups, 1,000 price renders took 2.78 µs at the median, 17.11 µs at p95 and 26.97 µs at p99. The render timings exclude loading and browser work. |

These comparisons cover the pinned forms and the specified argument sets. Timestamps use UTC. The browser shell has a separate 880-label comparison. Interactive behavior and other device locales require separate checks.

```sh
npm ci --prefix test/integration --ignore-scripts --no-audit --no-fund
node scripts/vroom-localized-messages-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/internal/roomlocale/localized_test.v
.tools/v/v -cc gcc hashish/transcript_text_test.v
```

## Bundled plugin messages

The [comparison](../../scripts/vroom-bundled-messages-conformance.mjs) runs **23 original tests in 18 files** at the pinned Pi revision. It checks the generated English literals and the compiled [V message functions](../../hashish/internal/roomlocale/phrases.v) for drift. Acorn parses the reviewed expressions during generation. The V process loads no JavaScript.

| Check | Evidence |
| --- | --- |
| Message text | [Native playback](../../hashish/internal/roomlocale/bundled_test.v) compared 1,358 typed examples across all 330 functions. The 1,281 literal entries were checked against the generated catalog. |
| Reader figures | All 22 original cost and file-count calls matched. Cases include prices below one cent, rounding at $99.995, the 999,500-line change from K to M, a missing context window and English and German numbers. A zero-share case caught a decimal shift that produced three zeroes. |
| Access and input bounds | Lists are local only, with at most 128 plain strings and 4,096 bytes per list. The transport rejects lists. Tests include nested lists, wrong arities, unsupported keys, nonfinite numbers, bad timestamps and cross-plugin figure requests. |
| Proofs | [List, scale, price and rounding decisions](../../hashish/internal/contracts/catalog_messages.v) and [composition](../../test/verification/catalog_message_steps.v) added 92 obligations. The focused run proved 186 including 94 shared checks, with zero skipped, unknown or disproved. Decimal conversion, the parser, callbacks and text layout have execution tests. |
| Timing | Linux x64, GCC, one local run after 100 warmups. For 1,000 context labels the median was 2.67 µs, p95 was 7.16 µs and p99 was 28.57 µs. This measures a prepared language view, excluding catalog loading and browser work. |

Scope is the English source, lookup through a [replacement catalog](plugin-testing.md#check-a-message-catalog), UTC timestamps and the reader figures exercised by the original tests. See [localized plugin messages](#localized-plugin-messages) for the language packs. Interactive plugin behavior requires separate checks.

```sh
npm ci --prefix test/integration --ignore-scripts --no-audit --no-fund
node scripts/vroom-bundled-messages-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/internal/roomlocale/bundled_test.v
.tools/v/v -cc gcc hashish/testing/catalog_test.v
```


## Public address settings

The [pinned replay](../../scripts/vroom-address-settings-conformance.mjs) exercises **26 callbacks across all six Public Address test files** and three shared host-name tests. The [fixture](../../hashish/internal/roomplugins/testdata/pi-address-settings.json) records the normalized results, catalog keys, HTTP statuses and agent operations. All 17 parser examples and 28 message keys were checked.

| Surface | Result |
| --- | --- |
| Server and agent | Seven server cases and three worker scripts passed. A loopback HTTP listener consulted V for each Host and returned 403, 200 and 403 before addition, after addition and after removal. The eight agent operations included two refusals. Pi supplied the reference worker and in-memory store. V used SQLite and returned a generic refusal. |
| Page | Two offer cases, eleven editor cases and two end-to-end settings journeys passed in Chromium. The desktop and phone viewports were 1280 × 900 and 390 × 844. The host supplied a test identity, session, dispatch, navigation and synthetic device-link callback. V supplied the controls, decisions and writes. |
| Storage and authorization | The [native tests](../../hashish/internal/roomplugins/address_settings_test.v) exercise stale replies, read-only inheritance, grant loss, retry, escaped text, competing writers and a replacement at the 32-name limit. The existing tests separately reopened 37 snapshots and matched 23 refusals. |
| Verification | The [editor contracts](../../hashish/internal/contracts/address_settings.v), [store contracts](../../hashish/internal/contracts/public_address.v) and two sets of sequence checks proved 115 obligations in 14 functions. This includes 78 new obligations. Proofs cover decisions given their inputs. Parser, browser, device service, SQLite and OS behavior require execution tests. |

On Linux x64 with V 0.5.3 at `396bde5` and GCC, a local driver made 100 measurements per operation after ten warmups, with 32 active names. A view including rendered markup took 2.93 ms median and 8.30 ms at p95. A complete confirmed replacement took 16.81 ms median and 32.06 ms at p95. Each replacement used four serialized requests for opening, editing, submitting and confirming. These timings include JSON and local pipe round trips with SQLite on a memory-backed filesystem. Disk, remote identity, DNS and proxy latency are outside this measurement.

The editor test also passed compiler checks for Windows x64, Linux Arm64 and macOS x64 and Arm64. Native execution and browser interaction here were on Linux x64. Physical VoiceOver and TalkBack testing remains open.

## Provider, transcript and Coding replays

The three [comparison rows](comparisons.md#durable-context-queues-and-generation) run 71 original tests from the pinned Pi commit. Node supplies the test adapters. The shipped decisions and event handling are V.

| Area | Reference and V result | Boundary |
| --- | --- | --- |
| [Provider worker](../../hashish/internal/roomwarming/worker_test.v) | 56 tests, 117 clock advances, 81 dispatch checks and 262 matching observations of activity, preparations, sends, cancellations and usage. | Mock time, a synthetic provider and Pi’s held-provider gate. No paid traffic. The [embedding host](dashboard.md#schedule-a-cache-refresh) owns timers, grants, I/O and the durable usage write. |
| [Transcript notifications](../../hashish/internal/roomtranscript/arrivals_test.v) | Seven tests plus a suffix replay. Ten observers received 47 events and delivered 11 calls. Empty batches matched too. | The host supplies ordered entries, resolved slots and a list of approved tool cards. A reload suppresses finished calls. A script can supply the result of a call that finished between frames. Malformed listed arguments fall back to an empty object. |
| [Coding destinations](../../hashish/internal/roomcoding/routes_test.v) | Eight tests plus address boundaries. 61 parses, 12 reveal checks and three asynchronous dialog updates matched. Accepted routes round-trip through the app prefix and hosted piece. | The generator uses the pinned string constraints and identity brands. The V integration also resolves local page links. A parsed address grants no access. |

V additionally refuses changed bindings, missing approval, context edits, non-replayable reasoning and backwards clocks. A copied attempt cannot dispatch or record spend twice. Model rates use fixed-point arithmetic. Out-of-range prices or token counts fail closed. A valid calculation needs expected savings of at least $0.05. The worker checks a maximum of 100 million prompt tokens and $1,000 per million tokens for each rate.

The [provider](../../test/verification/cache_warming_steps.v), [arrival](../../test/verification/arrival_steps.v) and [routing](../../test/verification/coding_route_steps.v) groups proved 165, 25 and 12 obligations respectively across 23 functions with V 0.5.3 and Z3. No unknown, disproved, skipped or cached results. These proofs cover the pure decisions and selected transitions. Session scheduling, the event adapters and native code require the runtime tests.

The full ARM run on `d17bdc1` exhausted the solver budget on one price-selection postcondition. The revised contract checks the input-price fallback separately from a paid write and passes only a bounded premium to the token calculation. It preserves the original postconditions. The focused group passed at both the CI budget of 2,000,000 resource units per query and 1,000,000 units. The runtime test compares 15,552 price, count and phase combinations with a separate calculation using full hit and miss costs.

### Local timing results

Linux x64, GCC and V 0.5.3 `396bde5`. Values are elapsed nanoseconds, with nearest-rank percentiles across 1,000 samples per operation after 100 warm-up cycles. These measurements use synthetic messages and a shared build host. They exclude external I/O, provider time and browser painting. Keep the high outliers in view when comparing runs.

| Local operation | p50 | p95 | p99 | Maximum |
| --- | ---: | ---: | ---: | ---: |
| Create worker and arm timer | 1,290 | 4,144 | 24,711 | 6,998,731 |
| Prepare and authorize | 1,778 | 4,441 | 31,250 | 4,823,985 |
| Settle and schedule next timer | 169 | 210 | 531 | 502,088 |
| Observe call and deliver committed result | 3,874 | 6,709 | 138,111 | 7,688,188 |
| Resolve local page and check message | 4,446 | 9,006 | 42,117 | 6,108,576 |

### Reproduce the three comparisons

Use a local Pi checkout containing the [pinned commit](upstream.json), Node 24 and the project V compiler. Each optional timing switch prints one line per sample in nanoseconds. The warm-up excludes the first 100 cycles.

```sh
for suite in cache-warming transcript-arrivals coding-route; do
  node --disable-warning=ExperimentalWarning "scripts/vroom-$suite-conformance.mjs" ../pi --check
done
HASHISH_WARMING_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomwarming/worker_test.v
HASHISH_ARRIVALS_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomtranscript/arrivals_test.v
HASHISH_CODING_ROUTES_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomcoding/routes_test.v
```

## Product page checks

The [map test](plugin-testing.md#test-a-product-page) uses a temporary catalog and a local user. The viewer created a Vroom and added a message. The product card showed one active Vroom, one message and zero pins. Disabling context removed only the count. A release that failed setup left the prior version visible. The owner received the error. A repaired release appeared on the next read. Revoking its grant removed the card while a new-room draft stayed open.

| Check | Evidence |
| --- | --- |
| [Product permissions](../../hashish/internal/engine/product_pages_test.v) | A signed-in viewer saw the correct product’s component. A map-only role lost the component while another readable product remained available. Duplicate and foreign mounts were refused. |
| [Lifecycle](../../hashish/internal/roomplugins/product_page_test.v) | An intervening paint, deployment, grant change or shutdown invalidated prior output. A close from a callback released the component once. An update in progress withheld output until the publication settled. |
| [Projection](../../hashish/internal/roomplugins/page_parts_test.v) | Tests check disabled and unavailable settings, archived rooms, malformed counts, invalid text and total output limits. The map carries text, without HTML execution, message bodies or owner diagnostics. |
| [Browser](../../test/integration/product-pages.mjs) | Four end-to-end scenarios passed on Linux x64 Chromium, plus 12 existing canvas cases covering settings, access, keyboard focus and drafts. The test uses local identity and release callbacks. |
| [Pinned Pi replay](../../scripts/vroom-page-plugins-conformance.mjs) | The separate fixture matched seven tests, 31 host states and four mounts or reloads against the pinned Pi source. These repeat existing comparisons. |
| [Rules](../../hashish/internal/contracts/product_page.v) and [scenarios](../../test/verification/product_page_steps.v) | All 82 proof conditions passed for eight decision functions and 42 scenarios, with zero skips. The proof applies to the pure decisions. Runtime tests cover the browser and database. |

### Interactive product pages

The [release editor](plugins.md#collect-a-private-review) extends the product map with a private decision, note and confirmation. The V component supplies the controls and the proposed next state. The deployment host checks write permission, action grants, publication and stored revision before committing. An editor can save a personal answer. The example grants no permission to deploy a release.

| Check | Local result on Linux x64 |
| --- | --- |
| [Form and recovery tests](../../hashish/internal/roomplugins/page_forms_test.v) | 24 tests across seven suites passed. A saved answer survived restart. Repeated and conflicting writes, stale grants, invalid fields, a close inside the reducer and a late denial left the accepted revision intact. Upgrades from journal versions 1, 2 and 3 retained checkpoints. A damaged answer failed closed. |
| [Broker and browser](../../test/integration/product-pages.mjs) | A read-only role could see the title and could neither view the private answer nor reuse the writer’s handle. Chromium passed 12 checks covering the editor, component lifecycle and dashboard. A quiet poll preserved focus and text. Another save closed the stale editor. An unrelated Vroom draft survived revocation. |
| [Signed-in fixtures](../../hashish/testing/page_actions_test.v) | Eight tests across three suites passed with synthetic clients. The host denied an issued token in both input and projection. An identical replacement during the reducer invalidated the event. |
| [Pinned driver callbacks](../../scripts/vroom-browser-probes-conformance.mjs) | Six of six callbacks in the browser driver group passed in three consecutive runs on Chromium 156.0.8078.79. Both viewport sizes scrolled at all four corners. History, input, error capture and screenshot assertions passed. Each run released seven contexts and issued zero external requests. |
| [Form decisions](../../hashish/internal/contracts/page_forms.v) and [browser decisions](../../hashish/internal/contracts/browser_controls.v) | V verified 262 conditions over 102 functions in the combined page, form, browser and scenario files. Zero unknown, disproved or skipped. The solver covers pure decisions. The runtime tests exercise callback ordering, SQLite transactions, the local broker and Chromium. |

The [browser control suite](../../hashish/testing/browser_controls_test.v) passed all 12 tests, including a lost wheel acknowledgement and out-of-range history. The [form suite](../../hashish/internal/roomplugins/page_forms_test.v) also passed V type checks for Windows x64, Linux ARM64, macOS x64 and macOS ARM64. Native execution for those targets is tracked separately.

These measurements use synthetic identities and an isolated loopback service. The browser comparison runs Pi’s driver assertions with a local probe fixture. It excludes the separate process-supervision group. Emulating a phone viewport leaves physical VoiceOver and TalkBack testing open.

### Local page timings

Each row uses 100 measured calls after five warmups with V 0.5.3 `396bde5` on Linux x64 and GCC. [Raw samples](product-page-measurements.json) include scheduling delays during parallel verification. Use `HASHISH_PRODUCT_PAGE_BENCH=1` with each of the two roomplugins test files linked above to repeat the measurements. Neither timing includes the rest of the map request, the network or browser paint.

| Operation | Median | p95 | p99 | Maximum |
| --- | ---: | ---: | ---: | ---: |
| Summarize 100 active Vrooms | 0.057 ms | 0.325 ms | 1.982 ms | 12.263 ms |
| Render one mounted component and recheck it for delivery, including three SQLite journal checks | 1.841 ms | 6.891 ms | 10.860 ms | 15.026 ms |

Four suites passed 16 cross-target type checks for Windows x64, Linux ARM64 and both macOS architectures. Native execution of this change on those targets remains separate. The [acceptance matrix](acceptance.md) keeps interactive page parity, full plugin replay and physical mobile accessibility open.

## Provider sign-in

[The V sign-in host](plugins.md#adopt-a-provider-sign-in) covers six core test files, [four for forms and messages](#provider-forms-and-messages) and [two for component interactions](#sign-in-card-and-form-interactions). The [callback receiver](../../scripts/vroom-oauth-returns-conformance.mjs) matches 59 operations from ten tests. The [sign-in replay](../../scripts/vroom-sign-in-conformance.mjs) runs another 26 cases over 86 V actions. All 36 tests passed on Linux x64 with V 0.5.3 (396bde5) and GCC.

| Pinned Pi suite | Cases | What ran |
| --- | ---: | --- |
| OAuth returns | 10 | Match state, origin and path once. Reject malformed returns, duplicates and cancelled attempts. |
| Attempt needs | 7 | Compare the original prompt decisions with V, including unreachable return hosts and fallback methods. |
| Redirect catcher | 7 | Compare the provider's accepted redirects, issuer and code encoding, denial, flow abort and attempt cancellation. |
| Callback route | 8 | Run the original assertions with a V loopback HTTP listener. Check HEAD, replay, the static receipt and the hash of its stylesheet. |
| Credential adoption | 3 | Run the original assertions against one-time V adoption and a disposable in-memory store. Test wrong person, flow, item and binding, exact UTF-8 bytes, metadata, oversize refusal and replay. |
| Radius browser redirect | 1 | Use Pi's local HTTP stand-in for discovery, redirect and token issuance. Verify the access token against the issuer's own set. Independently compare the V verifier with the S256 challenge. |

The [V replay driver](../../hashish/internal/auth/sign_in_replay_test.v) keeps synthetic test values on a private pipe. The adapter supplies the page and server context, normalizes the product name in the two receipt sentences and forwards V's provider requests only to the temporary Pi gateway. The HTTPS page in the redirect selection tests is a configured origin. No live issuer or remote TLS session was used. Three more runs with the prebuilt driver produced identical case logs in 1,502, 1,856 and 1,855 ms on shared Linux x64. Each measurement includes Node startup, reading the pin, local HTTP and shutdown.

Separate [request tests](../../hashish/internal/auth/oauth_redirect_test.v) reject normalized or duplicate input, a different issuer and invalid provider responses. [Host tests](../../hashish/internal/auth/sign_ins_test.v) exercise cancellation, replacement, deadlines, duplicate adoption during preparation, failed native writes and a grant revoked during a write or read. The [isolated Linux Secret Service test](../../test/integration/sign-in-keyring.mjs) stored an 8 KiB synthetic value, reopened the host, rejected other principals, products, flows, items and targets, then erased it. All seven internal authentication suites passed compiler checks for Windows x64, Linux ARM64 and macOS x64 and ARM64. Native credential tests run in the platform jobs.

The [sign-in decisions](../../hashish/internal/contracts/sign_in.v), OAuth return contracts and their [sequence checks](../../test/verification/sign_in_steps.v) passed 145 proof conditions across 34 functions. There were no counterexamples, unknowns, skips or cached results. This proof scope excludes HTTP, credential storage, random generation, PKCE primitives and provider behavior.

Run both comparisons with Node 24 and a local Pi checkout at the [pinned revision](comparisons.md).

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-oauth-returns-conformance.mjs "$PI" --check
node --disable-warning=ExperimentalWarning scripts/vroom-sign-in-conformance.mjs "$PI" --check
```

## Provider forms and messages

The [sign-in page](plugins.md#serve-a-provider-form) adds **11 Pi browser cases** and **257 Pi text cases** to the 36 sign-in cases above. Together these compare 304 cases across ten of the twelve pinned Pi Auth test files. The [two stand-in suites](#sign-in-card-and-form-interactions) cover the remaining cases. Production issuer integration, refresh and fallback listeners also need separate evidence. The [bundled plugin check](acceptance.md#06-plugin-lifecycle-and-toolkit) remains open.

| Check | Result on Linux x64 |
| --- | --- |
| [Provider tabs](../../scripts/vroom-sign-in-pages-conformance.mjs) | Four original cases passed. A browser click opened the approved address. A device code closed the empty tab, a non-browser method opened none and a blocked popup left a working link. |
| Help and recovery | Four cases passed. A pasted return finished at 390 and 1,280 pixels. The device alternative worked. Opening help on the phone viewport kept the same history entry. |
| Offered methods | Three cases passed. The page used its own callback origin at both widths and replaced an attempt from an unavailable method. |
| Vroom regressions | A paused status poll could swallow a press. The browser now prioritizes the press and ignores the late response. A separate phone-width case checked method focus, password visibility and Escape. |
| [Provider text](../../scripts/vroom-provider-text-conformance.mjs) | V matched all 394 operations in 257 cases. Seven more Pi checks inspect sources only. The suite checks 135 sites and uses in-memory replies for the Copilot example. |
| [Private data](../../hashish/internal/auth/provider_words_test.v) | The page uses a reviewed label for a provider failure. Tests include a token, an internal URL, a JSON response, invalid identifiers and oversized input. Trusted prompt and notice strings are a separate public channel. |
| [Controller](../../hashish/internal/auth/sign_in_page_test.v) | Tests cover a replaced grant, late answers, duplicate submits, foreign form keys, unapproved URLs, matched retry behavior and the Radius exchange with a test transport. An unrelated full callback URL is refused. |
| [Proofs](../../hashish/internal/contracts/sign_in_page.v) | The combined sign-in, return and [page sequences](../../test/verification/sign_in_page_steps.v) proved 219 conditions across 49 functions from scratch. Zero counterexamples, unknowns and skipped checks. The 145 conditions above are included. The proofs cover decisions and state transitions. Browser behavior, text parsing, provider traffic and storage are tested separately. |

Three runs of the 11 original cases and two Vroom regressions produced identical logs in 32.848, 60.763 and 41.679 seconds on the shared Linux host with Chromium 156.0.8078.79. The times include Node startup, pinned source reads, browser launch, local V servers and shutdown with a prebuilt V driver. They measure the complete test suite. The browser used a synthetic account with intercepted provider requests. No remote issuer, physical phone or screen reader was involved.

All ten V authentication suites passed together on Linux x64. The isolated Linux Secret Service test passed again. Windows x64, Linux ARM64 and both macOS architectures passed compiler checks. They still need native CI results for this revision.

Run with the pinned checkout, Node 24, Chromium and the locked integration dependencies.

```sh
npm ci --prefix test/integration --ignore-scripts --no-audit --no-fund
CHROMIUM_PATH="$(command -v chromium)" node --disable-warning=ExperimentalWarning scripts/vroom-sign-in-pages-conformance.mjs "$PI" --check
node --disable-warning=ExperimentalWarning scripts/vroom-provider-text-conformance.mjs "$PI" --check
.tools/v/v -cc gcc hashish/internal/auth/provider_words_test.v
.tools/v/v -cc gcc hashish/internal/auth/sign_in_page_test.v
```

## Sign-in card and form interactions

**All 12 pinned Pi Auth test files now have direct comparisons.** The 36 host and callback cases, 11 browser cases, 257 provider text cases and 33 stand-in cases total 337 comparisons. Seven upstream checks that inspect source files and two Vroom browser regressions are tracked separately. This closes the citation gap for Auth. Live identity providers, refresh, platform integrations and the wider [bundled-plugin requirement](acceptance.md#06-plugin-lifecycle-and-toolkit) remain open.

The [comparison](../../scripts/vroom-sign-in-standins-conformance.mjs) executes all the original TSX test callbacks and their service doubles. It supplies a [small page host](../../test/integration/provider-standins.js) in Chromium with network requests blocked. The host translates component props and provider messages, uses DOM queries and dispatches synthetic user events. A [private test pipe](../../hashish/internal/auth/provider_standins_test.v) sends those events to the V controller and returns its markup to the shipped browser bridge. Pi's React components and a remote provider are outside this test. HTTP and real browser navigation are covered separately above.

| Suite | Passed | Evidence |
| --- | ---: | --- |
| Card | 8 of 8 | Cancel returns to rest. A blocked tab leaves an address. The card signals a visible step as soon as a link, code or question appears. The first method takes focus. Escape folds it. |
| Form | 25 of 25 | Tested four ways to paste a return, answer refusal and correction, input preservation during a notice, double-submit prevention, key visibility, method selection, automatic start, target matching and a failed hold. |
| Replacement within the form cases | 3 of 3 | A pending replacement supersedes the old consent. A failed replacement leaves no active previous attempt. A cancellation while the replacement starts also withdraws its late result. |

Vroom retires a superseded local attempt immediately. A different matching form can receive a public status signal from a trusted provider. A signal cannot grant consent, populate `completed()` or write a credential. [V tests](../../hashish/internal/auth/sign_in_page_test.v) cover cross-session refusal, a different product item, a changed target or grant, a fresh-consent view, a closed form and a second active sign-in. A failed step can show the public notice and a fixed operation name with an HTTP error status between 400 and 599. Raw provider failures, URLs in diagnostics and response bodies are excluded.

The [sign-in proofs](../../test/verification/sign_in_page_steps.v) now cover **222 conditions across 51 functions**, including the observer policy. The run had zero skips, counterexamples, unknowns and cached results. This total includes the earlier 219 conditions. Eleven V authentication suites ran together on Linux x64. The disposable keyring check passed. Windows x64, Linux ARM64 and macOS x64 and ARM64 passed type checks. Native OS jobs are tracked separately.

On shared Linux x64 with a prebuilt V driver, three complete runs of the 33 stand-in tests produced identical results in 16.733, 15.068 and 22.125 seconds. Times include Node startup, reading the pin, compiling the TSX tests, Chromium, test transport and shutdown.

```sh
CHROMIUM_PATH="$(command -v chromium)" node --disable-warning=ExperimentalWarning scripts/vroom-sign-in-standins-conformance.mjs "$PI" --check
```

## Plugin rollout recovery

The [owner panel](plugins.md#apply-plugins-across-running-hosts) kept both rooms running when a reviewed release was missing. After repair, both rooms switched to the new release. Applying it again kept both worker IDs. A new [native host](../../test/integration/rollout_host/deployment.v) read the last rollout from the product directory.

| Check | Result |
| --- | --- |
| [Pinned rollout cases](../../hashish/internal/roomplugins/testdata/pi-deployment.json) and [V bridge](../../hashish/internal/roomplugins/deployment_bridge_test.v) | All 21 cases passed. The replay recorded 29 results, 23 worker starts, nine explicit exits, two V server replacements and one panel reconnect. Three cases changed worker membership between stages. |
| [Control test map](control-replays.md) | All nine linked comparisons passed. The map identifies a distinct fixture entry for each of 134 direct test declarations across 14 pinned files. |
| [Access](../../hashish/internal/roomplugins/deployment_access_test.v) and [page reports](../../hashish/internal/roomplugins/deployment_page_test.v) | The host rejected unreviewed changes, stale authority and page reports for an earlier publication. A lost reply left an interruption visible. |
| [Lifecycle](../../hashish/internal/roomplugins/deployment_lifecycle_test.v) and [worker changes](../../hashish/internal/roomplugins/deployment_workers_test.v) | Four hosts published one result. Concurrent edits stayed in the preview. Old notices could not revive a worker. |
| [Recovery](../../hashish/internal/roomplugins/deployment_recovery_test.v) | One of eight competing claims succeeded. The tests interrupted the rollout at each stage, rejected fractional and oversized server generations and refused further changes from the replaced server. |
| [Decision contracts](../../hashish/internal/contracts/plugin_deployment.v) and [scenarios](../../test/verification/plugin_deployment_steps.v) | Ten rules and 44 scenarios passed 117 proof conditions. The proof covers the decisions. Tests exercise SQLite and process behavior. |

The [replay](plugin-testing.md#replay-plugin-rollouts) uses local adapters and fixed probes for setup failures. It does not load arbitrary plugin code or start the full Pi application. All eight separate two-room integration tests passed on Linux x64. Seven suites passed 28 type checks across Windows x64, Linux ARM64, macOS Intel and macOS Apple silicon. Native results on those four targets remain unverified.

### Agent control regressions

The [replay adapter](../../scripts/lib-pinned-agent-session.mjs) creates the plugin parent with owner-only permissions. With a default file creation mask of `0022`, the previous adapter left a readable directory and the V publisher refused it. After the change the 14 agent callbacks and two Chromium cases passed under that mask. The [kit tests](../../hashish/internal/roomplugins/agent_kit_test.v) check that the publisher still rejects a readable parent on Unix.

The [receipt store](../../hashish/internal/roomplugins/agent_receipts.v) now calls `storage.write_new` by its full name. When the larger test host included both storage and native filesystem functions, V generated a multiple-value initializer for a call that returns no value. The generated Windows x64 code for the browser controls now uses the correct result type. This check covers code generation only.

### Rollout timings

Each local run measured 100 pairs after five warmups. Apply sends a new digest to a local callback for the server, two workers and web, then saves the result with full SQLite synchronization. Poll measures an unchanged view after the first read. The busier run overlapped sequence verification and compilation of the host and replay bridge. The other run started after those jobs and the comparisons finished.

The two-room integration measured ten replacements with worker startup and 100 repeated requests after ten warmups. Repeating a release checks grants and keeps the workers. The [raw samples](deployment-measurements.json) are from a shared Linux x64 runner. Times are milliseconds using nearest rank. For ten replacements both upper percentiles equal the maximum.

| Workload | Operation | Median | p95 | p99 | Maximum |
| --- | --- | ---: | ---: | ---: | ---: |
| After builds | Apply | 12.735 | 30.080 | 49.256 | 52.917 |
| After builds | Poll | 1.057 | 2.626 | 4.457 | 4.942 |
| Concurrent builds | Apply | 10.831 | 34.929 | 42.337 | 49.745 |
| Concurrent builds | Poll | 0.896 | 1.605 | 6.593 | 9.993 |
| Two rooms | Replace both workers | 164.092 | 297.177 | 297.177 | 297.177 |
| Two rooms | Reapply active release | 0.195 | 1.426 | 2.531 | 2.555 |

## Agent plugin controls

The [Checkout example](../../examples/vroom/plugin-sources/main.v) gives a session worker read access to two plugins. It lists them, tries to change a switch and is refused. The owner reopens the catalog with both settings unchanged. See [how to bind the session](plugins.md#give-agents-plugin-controls) and [replay the tests](plugin-testing.md#replay-agent-controls).

| Check | Result |
| --- | --- |
| [Pinned cases](../../hashish/internal/roomplugins/testdata/pi-agent-control.json) and [V bridge](../../hashish/internal/roomplugins/agent_bridge_test.v) | Fourteen Pi callbacks made 36 tool calls. One worker was stopped after a switch changed. Its replacement reported an interrupted call. Two concurrent workers also tried to apply the same change and the runtime recorded one dispatch. |
| [Browser activity](../../hashish/internal/roomplugins/agent_activity_test.v) | Two more Pi callbacks exercised apply and restart in Chromium. After the V worker changed, each transcript showed one call. The restart needed a matching receipt from the replacement server. |
| [Access](../../hashish/internal/roomplugins/agent_access_test.v) and [recovery](../../hashish/internal/roomplugins/agent_recovery_test.v) | The tests checked permissions for all 13 tools, revoked grants, stale leases, mismatched receipts, the two-minute deadline and a damaged, missing or empty database. Restore the initialization marker with the database. Losing both removes the evidence of prior calls. |
| [Starter](../../hashish/internal/roomplugins/agent_kit_test.v) | The 14 generated files include two V tests. Both passed separately. The compiled worker returned counts of 0, 1, 2 and 2 and rejected a malformed payload. |
| [Decision contracts](../../hashish/internal/contracts/plugin_agent.v) and [scenarios](../../test/verification/plugin_agent_steps.v) | Nine rules and 42 scenarios passed 196 proof conditions across 51 functions. The proofs cover decision logic. Tests exercise the database, adapters and browser. |

All five suites and both publication regressions passed on Linux x64. The five suites passed 20 type checks targeting Windows x64, Linux ARM64 and macOS on Intel and Apple silicon. Native execution on those targets still needs separate evidence. The browser checks use synthetic sessions, a local supervisor and V activity markup. Production sign-in, process restarts and the full plugin host still need integration tests.

### Agent restart timings

The [raw results](agent-control-measurements.json) include two runs of 100 pairs on the same Linux x64 runner. Each run followed five warmup pairs. The first operation checks a local supervisor, records a new claim and saves the pending state to private SQLite storage with full synchronization. The second polls that state on the same server. Both exclude network traffic, process launch and actual service restart time.

The verifier ran throughout. The busier sample also ran alongside builds and browser tests. These observations show the spread on a shared machine. Values are milliseconds using nearest rank.

| Workload | Operation | Median | p95 | p99 | Maximum |
| --- | --- | ---: | ---: | ---: | ---: |
| After builds | Record restart request | 3.831 | 7.802 | 9.580 | 10.415 |
| After builds | Poll pending request | 0.323 | 0.552 | 0.932 | 1.077 |
| Concurrent builds | Record restart request | 17.225 | 115.277 | 211.674 | 760.366 |
| Concurrent builds | Poll pending request | 0.447 | 4.517 | 19.401 | 26.568 |

## Owner plugin controls

The [Checkout example](../../examples/vroom/plugin-sources/main.v) shows how an authenticated owner can disable a plugin and its dependent together. The [catalog](plugins.md#manage-plugins-as-an-owner) saves the selection for the next owner. It leaves runtime confirmation pending. A production supervisor must confirm activation separately.

| Check | Result |
| --- | --- |
| [Owner panel and switches](../../hashish/internal/roomplugins/testdata/pi-owner-panel.json) | The [replay](plugin-testing.md#replay-owner-controls) ran ten Pi owner callbacks and nine switch callbacks with a compiled V bridge. They exercise live subscriptions, a shared list window, a 501-topic directory, changes after apply, restart delivery, command availability and registry diagnostics. |
| [Control tool cards](../../hashish/internal/roomplugins/testdata/pi-control-cards.json) | Two original Pi callbacks yielded 14 observations. A further 65 combinations cover 13 tools and five states. V matched the label, arguments, grouping and summary. |
| [Lifecycle](../../hashish/internal/roomplugins/owner_lifecycle_test.v) | A second holder could not use a restart ticket. Losing a reply cancelled delivery. Reusing a ticket did not repeat the restart. The tests also exercised grant changes, stale snapshots and uncertain mutations. |
| [Catalog](../../hashish/internal/roomplugins/owner_catalog_test.v) and [documents](../../hashish/internal/roomplugins/owner_documents_test.v) | The catalog rejected stale edits and protected dependencies. Document checks covered a listed Markdown topic, the 1 MiB boundary and one byte beyond, invalid UTF-8 and a symlink on Linux. |
| [Decision contracts](../../hashish/internal/contracts/plugin_owner.v) and [scenarios](../../test/verification/plugin_owner_steps.v) | Ten rules and 36 scenarios added 106 proof conditions. The focused run passed 107 conditions across 47 functions, including the shared grant check. The proofs cover the decision rules. The tests exercise the adapters and storage. |

All five new suites and the publication security regression passed on Linux x64. All 20 type checks passed for the five suites targeting Windows x64, Linux ARM64 and macOS on Intel and Apple silicon. The replay uses a local transport, a recording supervisor and fixture declarations. Production process restarts, browser rendering, mobile devices and native execution on the other targets require separate checks.

### Owner panel timings

The [100 recorded pairs](owner-panel-measurements.json) followed five warmup pairs in one Linux x64 process. Each pair measured the first poll after opening and watching a 201-folder catalog, then another poll with identical data. The in-memory adapter excludes network time, storage and initial setup. Values are microseconds, using nearest rank.

| Operation | Median | p95 | p99 | Maximum |
| --- | ---: | ---: | ---: | ---: |
| First 200 rows | 10,721.277 | 24,631.739 | 39,080.811 | 95,135.593 |
| Unchanged snapshot | 3.365 | 6.994 | 87.155 | 126.631 |

## Plugin publication

The [Checkout example](../../examples/vroom/plugin-sources/main.v) rejects a stale preview, installs a reviewed plugin with its dependency and reads both from a second owner's session. The [publication host](plugins.md#publish-reviewed-plugins) records one approved manifest per directory. The [comparison](plugin-testing.md#replay-plugin-publication) adds nine callbacks from two pinned control test files.

| Check | Result |
| --- | --- |
| [Sources](../../hashish/internal/roomplugins/testdata/pi-source-publication.json) | Five Pi callbacks ran with local Pi and V adapters. The recorded fields for 17 operations and five final inventories matched. These cover enabling a dependency, refusing a stale offer or duplicate name, removing a relative folder and transferring a name in one update batch. |
| [Creation](../../hashish/internal/roomplugins/testdata/pi-plugin-creation.json) | Three callbacks yielded five installation outcomes. V matched each request, response, message and failure flag, including a lost reply without retry. A fourth callback exercised three protected paths and a folder kept after installation was refused. |
| [Generated worker](../../hashish/internal/roomplugins/publication_create_test.v) | A second author could not overwrite the first author's files. The generated V starter compiled separately. Its local worker completed startup, status and shutdown. Invalid identity, method and payload each returned a fatal response. |
| [Recovery and permissions](../../hashish/internal/roomplugins/publication_security_test.v) | Rejected changed bytes, revoked grants, unknown fields, replacement of required names, broken dependencies, conflicting writes and a damaged store. The Linux run checked private permissions and symlink refusal. |
| [Decision contracts](../../hashish/internal/contracts/source_publication.v) and [scenarios](../../test/verification/source_publication_steps.v) | Eight rules and 22 scenarios added 56 proof conditions. The focused run passed all 57 conditions including one shared grant check. The combined run counts the shared check once. |

Five suites ran on Linux x64. These suites passed all 20 type checks for Windows x64, Linux ARM64, macOS x64 and macOS ARM64. The adapter used synthetic identities, private SQLite storage, local Git history and prepared copies. The production plugin loader, multi-plugin packages, rollout to running services, remote fetches and native execution on the other targets still need separate evidence.

### Publication timings

The [100 recorded pairs](source-publication-measurements.json) followed five warmup pairs in one Linux x64 process. Each sample read status for 12 approved plugins, toggled one setting and committed it to a private SQLite database. Values are milliseconds, using nearest rank. The run excludes network access and plugin activation.

| Operation | Median | p95 | p99 | Maximum |
| --- | ---: | ---: | ---: | ---: |
| Read status | 3.954 | 5.418 | 7.350 | 7.957 |
| Change and save one switch | 7.918 | 12.841 | 15.484 | 15.584 |

## Plugin source control

Vroom restored a saved update check after restart. When another writer changed the base revision, the [Checkout example](../../examples/vroom/source-control/main.v) requested disposal of the staged copy and refused publication. The [controller](plugins.md#manage-plugin-sources) and [answer formatter](../../hashish/internal/roomplugins/control_answers.v) cover 42 callbacks from two more pinned Pi control test files.

| Check | Result |
| --- | --- |
| [Source actions](../../hashish/internal/roomplugins/testdata/pi-source-control.json) | The same 30 callbacks ran against Pi and V. Both produced 44 calls, 22 stages, 17 submissions, nine discards, six checks and one switch. The comparison checks the contents of the operations, including the selected versions. |
| [Operator messages](../../hashish/internal/roomplugins/testdata/pi-control-answers.json) | Twelve callbacks produced 30 observations. V matched the displayed lines and failure flags for host changes, restarts, dependency warnings and source listings. |
| [Recovery](../../hashish/internal/roomplugins/source_recovery_test.v) | A one-hour preview expired once. Revoking or replacing a grant prevented further work. Late copies were discarded. SQLite preserved owner isolation and rejected conflicting writes and a damaged store. |
| [Queue](../../hashish/internal/roomplugins/source_control.v) | Four checks could run at once. After 300 other callers cancelled, the original caller still received its result. All 256 queued updates were refused when the revision changed before staging. |
| [Decision contracts](../../hashish/internal/contracts/source_control.v) and [scenarios](../../test/verification/source_control_steps.v) | All 95 conditions passed across 14 rules and 35 scenarios. The combined sequence run includes these conditions. The proofs cover decisions. Tests exercise dispatch, storage and formatting. |

Five suites ran natively on Linux x64. Those same suites passed 20 type checks for Windows x64, Linux ARM64 and macOS x64 and ARM64. The [replay](plugin-testing.md#replay-plugin-source-changes) uses a scripted package service. The two command cases share Pi's command and status adapters. Production package publication, native runs on the other platforms and the full control plugin remain separate checks. See the [bundled inventory](bundled-replay.md) for the scope of 06.13.

### Source check timings

V 0.5.3 and GCC 14.2 on Linux x64 produced [100 paired samples](source-control-measurements.json) after five warmup pairs. Each status read includes JSON encoding. The second operation issues 24 synthetic checks, receives current results, saves the run to private SQLite storage and returns the listing. The measurements include no network or package downloads. These are local observations from a shared runner.

| Operation | Median | p95 | p99 |
| --- | ---: | ---: | ---: |
| Read status for 24 packages | 2.513 ms | 6.827 ms | 8.126 ms |
| Check and save 24 packages | 27.986 ms | 42.361 ms | 58.456 ms |

## Page plugins and failure recovery

The [loopback reader](../../hashish/testing/loopback.v) polls an established connection for 200 ms between complete messages. The deadline applies to readiness. Clearing it before receiving avoids losing bytes if the pinned V socket library checks the clock after a successful read. Initial, partial and fragmented messages keep a two-second read limit. An actual read error closes the session. The [page test](../../hashish/testing/page_plugins_test.v) lets the reader sleep beyond a polling interval with a reply ready and checks the exact bytes. The [polling decision](../../hashish/internal/contracts/fixture_transport.v) and [release check](../../test/verification/fixture_transport_steps.v) cover when to poll and whether the host can still release a reply. The proof excludes OS timing and socket I/O.

The [V page host](plugin-testing.md#mount-a-reviewed-page-plugin) and the two [source comparisons](comparisons.md) cover **32 pinned Pi callbacks** across six files. Two of the six belong to the bundled control plugin. With the [rollout checks](#plugin-rollout-recovery), all fourteen control test files now have [case-level links](control-replays.md). This is partial evidence for acceptance checks 06.12 and 06.13.

| Check | Observed behavior |
| --- | --- |
| [Host reports](../../hashish/internal/roomplugins/testdata/pi-plugin-failures.json) | Eighteen callbacks generated 79 host states and four worker decisions. V matched the order and identity of updated hosts, suppressed load failures during a failed build and ignored obsolete worker updates. |
| [Diagnostics](../../hashish/internal/roomplugins/plugin_failures_test.v) | Seven callbacks covered 14 normalized exceptions, 13 control tool names and five display results. Foreign exception extraction stays at the adapter. |
| [Page lifecycle](../../hashish/testing/testdata/pi-page-plugins.json) | Four server and three browser cases matched across 31 states and four mounts or reloads. The comparison covers owner admission, deduplication, startup retry, repairs and removal. The driver uses an isolated server, local service adapters and Chromium. |
| [Authorization](../../hashish/testing/page_plugins_test.v) and [cleanup](../../hashish/testing/page_mount_test.v) | V refused forged identity fields, obsolete owner handles and a client from a different host. A reader could view approved output without reporting. Closing a page in a callback, replacing the catalog during a render, signing out or shutting down the host discarded the stale view and released the component once. |
| [Decision proofs](../../hashish/internal/contracts/plugin_failures.v) and [scenarios](../../test/verification/plugin_failure_steps.v) | 147 conditions proved across nine decisions and 29 scenarios. No unknown, disproved, skipped or cached results. Contracts cover owner admission, script selection, retries, report retention, generations and bounds. They exclude JavaScript, native bindings, lock scheduling and transport. |

The Linux x64 run includes six V suites and the [checkout example](../../examples/vroom/page-plugins/main.v). Five suites covering the host, mounting, publication, failure handling and plugin status also passed 20 V type checks targeting Windows x64, Linux ARM64 and both macOS architectures. Native execution on those targets remains separate.

### Page component timings

The [benchmark](../../hashish/internal/roomplugins/page_surface_test.v) mounts 24 approved components and refreshes them once before collecting [100 sample pairs](page-plugin-measurements.json). Each pair refreshes the current view, then publishes one replacement and refreshes the whole view again. Both intervals include V text encoding. The timer excludes digest preparation, transport, the browser and compilation. Measurements used a shared Linux x64 runner with V 0.5.3 and GCC 14.2. Percentiles use nearest rank.

| Operation | Median | p95 | p99 |
| --- | ---: | ---: | ---: |
| Retain and refresh 24 | 0.050 ms | 0.225 ms | 0.448 ms |
| Publish one replacement and refresh 24 | 0.124 ms | 0.434 ms | 0.558 ms |

## Board page

All **100 callbacks in 16 pinned Pi canvas test files** ran locally. The [page comparison](plugin-testing.md#replay-the-board-page) adds ten control callbacks and three Chromium cases to the previous 87. This covers the bundled tests with local Pi services and a [V board controller](board.md#mount-a-board-page). Production map routing, live remote sessions, durable camera slots and physical screen reader checks remain open.

| Check | Result |
| --- | --- |
| [Page controls](../../hashish/internal/roomboard/testdata/pi-board-page.json) | All ten callbacks passed on both implementations. The stored action order matched for drawing, erasing, restoring, typing and clearing. Other assertions check participant tracking, editor placement and viewer restrictions. |
| Desktop Chromium, 1280 × 900 | Light and dark passed. The camera stayed fixed during drawing, no participant chip disappeared, text kept focus, and Undo returned to the six seeded items. Ctrl and wheel changed board zoom while page scale stayed at 1. |
| Phone Chromium, 390 × 844 | The Pi light case checks six items, layout and presence. Additional V tests in dark mode checked eight distinct swatches, pinch, touch drawing, shortcut keys, literal markup, view-only pan and clearing the display after revocation on refresh. |
| [Native V](../../hashish/internal/roomboard/screen_test.v) | Stale and foreign tickets, unexpected fields, permission changes and stale confirmation cannot write. Disjoint text edits merge. Erasing and restoring a label invalidates the old editor. A 2,001-point stroke is one undo. |
| [Decision contracts](../../hashish/internal/contracts/board_page.v) and [scenarios](../../test/verification/board_page_steps.v) | 103 conditions proved across nine decisions and 22 scenarios. No skipped, unknown, disproved or cached results. The checks cover permissions, command order, Clear, gesture choices, segmentation, fitting, following and editor validity. They exclude SQLite, DOM behavior and transport. |

All nine board suites and the [two-person example](../../examples/vroom/board-view/main.v) passed natively on Linux x64. The nine suites passed 36 V type checks targeting Windows x64, macOS x64 and ARM64, and Linux ARM64. Native runtime results for those targets require separate runs.

### Board page timing

On a shared Linux x64 host, an authorized pan of a 100-rectangle board through JSON serialization took **4.09 ms median, 9.54 ms p95 and 12.31 ms p99**. The final response was 26,234 bytes. The [100 samples](board-page-measurements.json) follow ten warm-ups at 960 × 640 and use nearest-rank percentiles. The timer includes access checks, the board read, presence, SVG and the full projection. It excludes network and browser work. Reproduce with `HASHISH_BOARD_SCREEN_BENCH=1 .tools/v/v -cc gcc -cflags -pipe hashish/internal/roomboard/screen_test.v`.

## Board worker and session

The [worker and session comparison](plugin-testing.md#replay-the-board-worker-and-session) adds **16 original callbacks across two Pi canvas files**. Together with the earlier twelve files they account for 87 of the 100 callbacks. The [page checks](#board-page) cover the other thirteen. Pi runs with local adapters for device links, the model and session services. Native V tests use private SQLite stores and a local model.

| Check | Result |
| --- | --- |
| [Worker](../../hashish/internal/roomboard/worker_test.v) | Ten callbacks, six tool descriptions, 34 scripted calls and five added probes. All ordered item IDs matched. The 500-item case paged through 208, 207 and 85 items. Small pages compare full rows. Large pages compare the first and last row in addition to order. |
| Images, mentions and movement | Four decoded PNG comparisons, three reference expansions and six motion events with a viewer. No motion without a viewer. Additional V tests cover cancellation, failed previews, grant loss, hidden references and malformed input. |
| [Typed session](../../hashish/internal/durable/turn_drawn_test.v) | Six callbacks. Seven authorized submissions produced six entries. One retry reused its placement. Both refusal reasons matched. The comparison includes the escaped selection, typed entry data and both model blocks. |
| [Recovery](board.md#preserve-the-typed-entry) | V rejected a changed payload, a forged model block, a foreign target and a grant change under the turn lock. A queued selection with 4,000 Unicode characters survived abort, restart and continuation while ordinary queued text was withdrawn. A second restart check placed two retained selections with fractional coordinates ahead of a fresh submission and returned one shared answer. |
| [Worker contracts](../../hashish/internal/contracts/board_worker.v) and [scenarios](../../test/verification/board_worker_steps.v) | 202 conditions proved across nine decision functions and nineteen scenarios. No skipped, unknown, disproved or cached results. This covers admission, paging, budgets and cursor decisions. Storage, adapter I/O and rendering have runtime checks. |

The eight board suites, typed session suite and five existing Durable regression suites ran natively on Linux x64. The eight board suites and typed session suite passed 36 type checks across Windows x64, Linux ARM64, macOS x64 and macOS ARM64. These checks do not demonstrate native execution on those targets. Production routing, remote collaboration and mobile screen readers still need separate evidence.

### Board worker timings

The [samples](board-worker-measurements.json) measure two calls on one private 500-rectangle board. Each call obtains a fresh authorized hold. Each series includes 100 observations after ten warm-ups. Values are nearest-rank milliseconds on a shared Linux x64 host running other checks. They describe this run and include no network or provider latency.

| Call | Median | p95 | p99 |
| --- | ---: | ---: | ---: |
| First compact page, 50 KiB budget | 143.31 | 283.53 | 385.35 |
| Reference, 4 KiB and zero images | 99.57 | 230.79 | 286.77 |

## Board host and presence

The [local host](board.md#host-a-shared-board) adds **34 original Pi callbacks in three canvas files**. The [earlier board checks](#product-boards) ran again. This brings the total to **71 callbacks in twelve files**. The [kind adapter](plugin-testing.md#replay-the-board-host) runs Pi Things and Chord with local setup. V comparisons use selected observations from a fresh Pi instance. Executing a Pi callback alone does not establish V equivalence.

| Check | Result |
| --- | --- |
| [Role and item replay](../../hashish/internal/roomboard/host_test.v) | Ten role projections and four pages matched. Both holders saw the changed position. Pi recorded zero additional list queries. V read the revision and updated the validated cache without another item scan. A caller changing a returned row or author left the other view intact. |
| Presence and messages | Seven viewer lists matched, including two users with the same tab name and a reconnect. V checked 99 and 100 milliseconds, workspace isolation, grant changes and reload. All 69 keys matched across two default values and a replacement catalog. |
| [Shared text](../../hashish/internal/roomboard/text_test.v) | Three text snapshots matched. V additionally checked Unicode offsets, independent changes, overlapping edits, duplicate sequences, undo, redo, restart and invalidation of a handle on erase and restore. |
| Session handoff | Two typed inputs captured at Pi SessionControl matched with and without a note. The [V example](../../examples/vroom/board-host/main.v) submitted one review, reopened the private turn queue and retried. The model callback received one copy. Lost permissions and oversized submissions were refused. |
| [Contracts](../../hashish/internal/contracts/board_host.v) and [sequences](../../test/verification/board_host_steps.v) | 238 conditions proved across eight decisions and fourteen scenarios. No skipped, unknown, disproved or cached results. These conditions are included in the combined run. SQLite, the cache, renderer and live session host use runtime tests. |

Seven V suites and the example ran on Linux x64. The same seven suites passed 28 type checks across Windows x64, Linux ARM64, macOS x64 and macOS ARM64. Native execution on those four targets requires separate evidence. These tests use the text-only queue. The [worker and session replay](#board-worker-and-session) adds tool calls and typed transcript persistence. The Pi shared text protocol, remote viewer delivery and page controls remain open.

### Board host timings

The [raw samples](board-host-measurements.json) cover 100 rectangles and two holds. Each iteration edits one position, reads both full views and separately lists a viewer. All 110 edits, including ten warm-ups, used one initial item scan. The cache invalidates just the changed projections on contiguous commits. V copies the validated maps and arrays before handing them to each reader.

| Operation, 100 samples | Median | p95 | p99 |
| --- | ---: | ---: | ---: |
| Edit and read both views | 25.836 ms | 66.861 ms | 99.017 ms |
| List one viewer | 0.473 ms | 5.688 ms | 6.678 ms |

The earlier run decoded unchanged rows on every read and took 83.982 ms at the median for the edit and both reads. Both samples came from the same shared Linux x64 host during compilation and proof runs. Load varied. The samples establish local observations only.

## Product boards

The [native board API](board.md) includes editable SQLite boards, per-handle undo, an in-process motion relay and a V renderer for agent views. The [replay](plugin-testing.md#test-product-boards) executes **37 Pi callbacks in nine canvas files**. The adapters provide identities, clocks and board setup. The board editor page, remote delivery and complete worker integration remain open.

| Check | Observed result |
| --- | --- |
| [Storage](../../hashish/internal/roomboard/store_test.v) | 16 Pi callbacks, 94 operations including six refusals and two indexed read plans. Reopens check stored state. |
| [Drawing](../../hashish/internal/roomboard/drawing_test.v) and [motion](../../hashish/internal/roomboard/motion_test.v) | 13 callbacks plus boundary inputs. Compared 12 drawn items and compact views, 98 glyphs, seven tool hints, five live changes, ten edge checks and 66 motion attempts. |
| [Images](../../hashish/internal/roomboard/picture_test.v) | Eight callbacks plus a mixed board. Nine raw RGB digests matched across 5,752,540 pixels. PNG signature, header, chunk checksums and inflated rows passed. |
| [Collaboration](../../hashish/internal/roomboard/collaboration_test.v) | Independent editors, a read-only viewer, agent restrictions, revision conflicts, grant rotation, interrupted writes, controlled undo and board retirement. |
| [Decision proofs](../../hashish/internal/contracts/board.v) | 232 conditions in ten functions and [13 sequence checks](../../test/verification/board_steps.v). These cover access, generations, revisions, stacking, limits, apply decisions, eviction and gesture inversion. SQLite, rendering, delivery and callback correctness are outside the proof. |

Five V suites and the [Billing example](../../examples/vroom/board/main.v) ran natively on Linux x64. All 20 type checks for Windows x64, Linux ARM64, macOS x64 and macOS ARM64 passed. Native results for those targets depend on CI.

The [samples](board-measurements.json) cover 500 saved rectangles on a shared Linux x64 host. After ten warm-ups, each of 100 iterations edited one position, read a page of 20 items from a second handle and undid the change. These times include opening SQLite connections. They exclude network and page rendering.

| Operation | p50 | p95 | p99 |
| --- | ---: | ---: | ---: |
| Edit one position | 11.406 ms | 26.779 ms | 41.024 ms |
| Read 20 items after stacking position 467 | 2.156 ms | 9.553 ms | 26.035 ms |
| Undo the edit | 13.866 ms | 29.189 ms | 47.106 ms |

## Search delivery and commands

The [replay](plugin-testing.md#test-search-recovery-and-commands) executes **32 original Pi search callbacks in nine files**. The native V tests exercise the matching decision points and selected recorded observations. These cover bounded cases on local adapters. Full plugin and device acceptance stays open.

| Check | Observed result | Scope |
| --- | --- | --- |
| [Storage](../../hashish/internal/roomsearch/search_storage_test.v) | 18 pinned callbacks, 131 operations and six query translations | SQLite transactions, overlapping reads, rollback, removal, restart, worker refusal and fresh metadata. The V rebuild requires a known schema and preserves tombstones. |
| [Worker](../../hashish/internal/roomsearch/delivery_test.v) | Eight pinned callbacks, including 36 oversized messages in two buffered pages and a lost reply during a 201-entry scan | Native V reopens after a lost receipt, rechecks a restored prefix, lets a sibling advance and limits retries. The large-message check starts at the buffered page boundary. |
| [Command](../../hashish/internal/roomsearch/message_panel_test.v) | Six pinned Chromium callbacks and 49 captured observations | V compares selected labels, snippets, links and decisions. It adds provider replacement, stale copies, revocation and a UTF-16 boundary. |
| [Decision proofs](../../hashish/internal/contracts/search_delivery.v) | 114 new conditions across eight functions and [13 scenarios](../../test/verification/search_delivery_steps.v) | With the shared history contracts the focused run passed 141 conditions across 29 functions. No disproved, unknown, skipped or cached results. The proofs cover pure decisions. Host scheduling, SQLite and rendering use tests. |

The [raw samples](search-delivery-measurements.json) cover one Billing conversation on a shared Linux x64 machine during other checks. Ten warm-ups preceded 100 timed pairs. Each iteration interrupts a cursor write, removes the fault, fires the pending callback, checks the saved position and runs a command against the growing transcript. Percentiles use nearest rank. Times exclude the one-second wait, 200 ms debounce, fault setup and visual rendering.

| Operation | p50 | p95 | p99 |
| --- | ---: | ---: | ---: |
| Retry from the saved bookmark | 10.958 ms | 25.671 ms | 58.789 ms |
| Query, accept and revalidate up to 36 hits | 14.264 ms | 34.020 ms | 70.042 ms |

These are the final build’s measurements. The earlier run before the copied-page fix is also in the raw data. It measured 4.603 ms and 7.120 ms at the median. Different concurrent workloads prevent isolating the effect of that change.

The three new V suites ran natively on Linux x64. They also passed 12 type checks across Windows x64, Linux ARM64, macOS x64 and macOS ARM64. The command suite passed a second check on each target after the copied-page change. Native execution on those targets requires the corresponding CI runners.

## Conversation context tools

The [context reader](../../hashish/internal/roomcontext/tools.v) combines committed conversation history, a product-scoped index and live tool grants. The [Billing example](../../examples/vroom/context-tools/main.v) verifies recovery and revocation through the public V API. See [replay instructions](plugin-testing.md#test-conversation-context-tools).

| Check | Observed result | Scope |
| --- | --- | --- |
| [Pinned behavior](../../scripts/vroom-context-tools-conformance.mjs) | 20 original callbacks across six files | Pi’s context tools, Durable transactions and local SQLite search run with a synthetic model, host, grants and scripted turns. |
| [Native replies](../../hashish/internal/roomcontext/context_test.v) | 20 full replies matched after reopen, together with four excerpt pages, eight guidance states, six card states, eight handoff decisions and 13 saved changes | The index lag case injects the empty worker result. Other indexed replies use the native provider. |
| [Settings page](../../scripts/vroom-context-panel-conformance.mjs) | Seven original callbacks in two files and [47 V control observations](../../hashish/internal/roomcontext/panel_test.v) | Pinned React components in Chromium with a simulated dropdown primitive, grants and phone shell. The V store checks overrides and reload. |
| [Search wait](../../hashish/internal/roomcontext/search_wait.v) | Five [pinned results](../../hashish/internal/roomcontext/testdata/pi-context-wait.json) for replies at 25 and 4,999 ms, timeout at 5,000 ms, simultaneous caller cancellation and access denial | Controlled clocks and synthetic hosts exercise the pinned function and the V worker. The V tests also cover a final one-millisecond pause, late worker, wrong room, revocation and clock rollback. The [verified timer rule](../../hashish/internal/contracts/service.v) bounds acceptance. Native database work may finish later. |
| [Native recovery](../../hashish/internal/roomcontext/recovery_test.v) | Passed fork cutoffs, missing provider, wrong worker, invalid selectors and cursors, ancestor and tool revocation, reopen and retired handles | Local host with synthetic data. Handoff notes are bounded and stay out of cards and scripts. |
| [Decision proofs](../../hashish/internal/contracts/context_tools.v) | 120 conditions across eight decisions and [ten scenarios](../../test/verification/context_tool_steps.v) | No unknown, skipped, disproved or cached results. The proof covers pure V decisions. Native integration checks cover SQLite, JSON, turn callbacks and storage. |

The [60 raw timings](context-tools-measurements.json) were collected on shared Linux x64 during other builds. After five warm-up pairs, 30 authorized reads of three saved entries took **0.614 ms p50** and **9.937 ms p95**. The matching searches returning one hit took **4.598 ms p50** and **10.299 ms p95**. These are nearest-rank measurements of a small reopened conversation. They exclude startup and index attachment.

A [Durable turn](../../hashish/internal/roomcontext/context_test.v) was interrupted before dispatch and after the handoff. Withdrawal of the person’s request and switching off the tool each stopped dispatch without advancing the saved state. With both restored, only the handoff note reached the next model call. A further step after completion produced no additional work.

All three native suites ran on Linux x64 and type-checked for Windows x64, Linux ARM64, macOS x64 and macOS ARM64. Those cross-target checks cover compilation types only.

The [context test map](context-replays.md) links all 27 callbacks from the eight pinned files to the two comparisons. Shared card and guidance checks appear separately from per-callback inputs. The adapters supply parts of the test host, including the model schedule and browser shell. The [pending provider](plugins.md#wait-for-a-search-worker) waits up to five seconds. An explicitly absent provider returns immediately. The native reader requires a canonical unpadded cursor and avoids splitting a surrogate pair when clipping. Live cross-process scheduling, complete bundled action recovery and physical VoiceOver and TalkBack assessment remain open.

## Session Info

The [V reader](../../hashish/internal/roomdebug/session.v) pairs an authorized conversation with an open Durable session. A reader cannot be reused after a restart. See [the example](../../examples/vroom/session-info/main.v) and [host requirements](plugins.md#mount-the-session-info-pane).

| Check | Observed result | Scope |
| --- | --- | --- |
| [Upstream tests](../../scripts/vroom-session-info-conformance.mjs) | 15 Pi callbacks across four files, including two React cases in Chromium | Synthetic entries, reviewed stand-ins and pinned source. The [previous adapter](../../scripts/vroom-widget-debug-conformance.mjs) reran the other six callbacks for routes and raw JSON. |
| [V projections](../../hashish/internal/roomdebug/session_info_test.v) | 20 step summaries, five traces and three prompt histories matched | Includes nested calls, errors, boundaries, costs, Unicode, omitted images and prompt changes. |
| Worker reads | Nine calls for steps, entry lookup, conversation details, inspection and overview | The worker fixture compares full pages and entry results, including refusals. Inspection uses a synthetic record. Overview checks selected fields. The V scope is one authorized conversation. |
| [Resolved context](../../hashish/internal/roomdebug/detail.v) | Six committed entries produced three active messages | The pinned Durable reducer excludes the error and orphaned tool results. The V test compares all projected context fields after normalizing IDs reserved by the local store. |
| [History and recovery](../../hashish/internal/roomdebug/recovery_test.v) | Four queries over 450 committed entries and five timeline states matched all IDs and page flags | First load, previous pages, refresh and a new entry. A fork stopped at its cutoff. Permission loss, closure and Hide during authorization or lookup blocked delivery. |
| [V pane](../../test/integration/session-info.mjs) | 18 views per browser size with keyboard at 1200 × 780 and emulated touch at 390 × 844 | Six sections. An expired control and a forged command failed. Only Show fetched the record. Markup stayed text. The host withdrew Configure before the final Show. All requests were intercepted locally. |

### Session Info proofs and timings

The [seven decision functions](../../hashish/internal/contracts/session_info.v) and [eight scenarios](../../test/verification/session_info_steps.v) passed 84 conditions in the focused run with V 0.5.3 `396bde5` and Z3 4.8.12. These cover access, page bounds, continuation, disclosure, refresh, trace boundaries and safe timestamps. The [sequence job](../../scripts/verify.sh) includes the same conditions. The solver covers decisions. Storage, JSON projection, concurrency and browser rendering rely on executable tests.

The [raw samples](session-info-measurements.json) show reader latency on a shared Linux x64 host with other builds running. Each row uses the nearest ranks over 30 observations after five warm-ups. Trace includes the page read. The timings exclude network, rendering and process startup.

| Entries | Read and summarize p50 | Read and summarize p95 | Trace p50 | Trace p95 |
| ---: | ---: | ---: | ---: | ---: |
| 20 | 332 µs | 1,413 µs | 501 µs | 2,206 µs |
| 200 | 2,572 µs | 30,541 µs | 3,979 µs | 23,341 µs |

The two native test files ran on Linux x64. Both also passed V type checks targeting Windows x64, Linux arm64 and macOS on x64 and arm64. The browser test used a V fixture over standard input. Production dashboard registration, automatic task following, worker process and storage details, and real mobile screen readers remain open. Comparisons apply to supported JSON inputs and whole millisecond clocks. They do not cover arbitrary JavaScript objects, invalid surrogate pairs or every possible transcript.

## Workspace item lists and the New menu

The [four-file inventory](item-coverage.md) tracks **99 of 99 cases**. The list suite includes 22 item cases and 46 [sharing and invitation cases](#sharing-and-invitations). The [signed test API](plugin-testing.md#watch-workspace-items-and-find-shared-items) checks state after each commit. This pass covers the test host and presentation decisions. Native page hosts, browser rendering and assistive technology need separate checks.

| Pinned behavior | Cases matched | Evidence |
|---|---:|---|
| Workspace lists, management, location, access and invitations | 68 of 68 | [388 item steps](../../hashish/testing/item_lists_test.v) and [625 sharing steps](../../hashish/testing/sharing_test.v), with eight expected refusals in total |
| Effective defaults, overrides, hidden rows and fallback | 11 of 11 | [V tests](../../hashish/testing/creation_page_test.v) |
| New menu, recommendations, configuration groups and word search | 16 of 16 | [42 decisions across both menu suites](../../hashish/testing/testdata/creation_page.json) |
| Origin labels on component stand-ins | 4 of 4 | [V labels](../../hashish/testing/item_lists.v) |

The [list generator](../../scripts/vroom-item-lists-conformance.mjs) executes the original assertions and pinned list, permission, location, ordering and label functions. It supplies local tables, subscriptions, commit routing, component hooks and elements. The [menu generator](../../scripts/vroom-creation-page-conformance.mjs) records the original pure functions. V replays the same inputs with its own signed readers and durable Chord writes. The tests also check these outcomes.

- A person with Move could manage an agents-only tool without gaining Run. A kind with no usable tick was absent for both audiences. Sharing required Admin on the item and Share in the workspace.
- A grant on one item returned an inert path at its home. Neither its parent nor a child disclosed the item through that grant. The grant survived a restart. Revocation removed the row and path. Expiry during a cached read prevented the result from being returned.
- A rename reevaluated one of 32 list rows and one of 24 individual locations. An unrelated insert left the list cached. Each retained benchmark list recorded one full build and 35 single-row patches. Counts describe row evaluations. The reader still checks access and orders the returned rows.
- Hidden and management-only settings never supplied the initial value of a new form. A local override removed the corresponding creation option. The held menu rejected a subsequent read after role withdrawal.

The [list decisions](../../hashish/internal/contracts/item_lists.v) and [transitions](../../test/verification/item_list_steps.v) passed 123 proof conditions across 15 functions. They are included in the [combined sequence run](#workspace-rights-and-navigation). Five [menu decisions](../../hashish/internal/contracts/creation_page.v) separately passed 65 conditions. Both focused runs used V 0.5.3 and Z3 4.8.12 with no skips, unknowns, counterexamples or cached proofs.

The [raw samples](item-list-measurements.json) are Linux x64 microseconds. Each row uses 30 measurements after five warm-ups and nearest-rank percentiles. Opening includes attachment, first read and release. Cached reads recheck access. A patch read follows one rename and excludes the write. Other builds and verification shared the host, so these numbers describe this run only.

| Boards | Open p50 | Open p95 | Cached p50 | Cached p95 | Patch p50 | Patch p95 |
|---:|---:|---:|---:|---:|---:|---:|
| 16 | 278 | 980 | 45 | 530 | 93 | 269 |
| 32 | 2,234 | 8,247 | 315 | 2,423 | 388 | 2,986 |

## Sharing and invitations

Run [the inventory regression test](../../test/integration/vroom-item-coverage.mjs) with `node test/integration/vroom-item-coverage.mjs ../pi`. It checks duplicate and missing traces, stale titles, lines and labels, and reports an additional upstream callback as open. It changes only in-memory copies.

The [Pi adapter](../../scripts/vroom-sharing-conformance.mjs) executes the other 46 original list callbacks, including their assertions. The [shared test host](../../scripts/vroom-list-world.mjs) uses pinned role, group, list, preview and ordering functions with local tables and synchronous change delivery. The [invitation fixture](../../scripts/vroom-invite-links-conformance.mjs) substitutes a token provider. Traces store synthetic IDs only.

The [V suite](../../hashish/testing/sharing_test.v) compares 625 steps. In 42 callbacks the V host uses Chord, trusted setup writes and signed reads. Four raw cache probes supply another 31 steps within the total. Those probes reproduce missing person records, owner flag changes, a cut session and a session moved between parents. They run outside the authenticated store. The inventory checks the pinned source line and title for each callback. Coverage measures the behavior under these fixtures, including the tabular snapshots and the name order used by the pinned list tests. [Dialog ordering](../../hashish/testing/thing_order.v) separately accounts for presence, ownership and rank. Browser delivery and operating system integration remain separate.

- A person's direct None removes the row. A visible group can provide a route to a member without adding a second list row. The assigned rank and the effective item rank remain distinct under a cap.
- A setter rename updates the affected rows. An unseen session's name stays blank. Archiving a session removes its label and returning it restores the label only for a reader present there.
- The private preview accounts for group access and the administrative pass. The inherited preview removes only the party's row on the selected target.
- The link sheet includes people who joined only a group. Revocation and its preview agree when another role is archived. Only an owner can enumerate one person's assignments.

The [sharing decisions](../../hashish/internal/contracts/sharing.v), [detail decisions](../../hashish/internal/contracts/share_details.v) and their [sharing](../../test/verification/sharing_steps.v) and [detail](../../test/verification/share_detail_steps.v) scenarios passed 104 conditions across 28 functions in a focused run. The proof scope covers pure decisions about admission, redaction, displayed rank, route selection, retention and refresh. The V replay checks storage, session handling and host behavior separately. Both the sharing and owner suites ran on Linux x64. V also type-checked both suites for Windows x64, Linux ARM64, macOS x64 and macOS ARM64.

The [owner adapter](../../scripts/vroom-owner-scope-conformance.mjs) covers another five callbacks in 62 steps, separate from the list inventory. The [V tests](../../hashish/testing/owner_scope_test.v) exercise live owner access and the roster of people with an assignment in a branch. They check immediate withdrawal on a held handle, membership changes, archived subtrees, restoration and sibling isolation. The V host restricts this roster to a signed owner. A separate crash test recovered identical Share rows and branch membership for an owner who signed in again. Handles from before the crash failed. A former owner remained unable to open either list after signing in again.

[Share measurements](sharing-measurements.json) use a signed owner and 15 or 31 viewers on Linux x64. Each held list recorded one complete build and 35 single-row refreshes. The numbers below are microseconds at nearest-rank p50 and p95 over 30 samples after five warm-ups. Opening includes attach, read and close. A patch follows a single rename and excludes the write. Compilation and other checks shared the machine, so these samples describe this run only.

| People | Open p50 | Open p95 | Cached p50 | Cached p95 | Patch p50 | Patch p95 |
|---:|---:|---:|---:|---:|---:|---:|
| 16 | 837 | 1,597 | 97 | 320 | 251 | 523 |
| 32 | 2,308 | 8,494 | 287 | 831 | 524 | 3,361 |

## Signed creation and atomic workspace parts

The [creation inventory](creation-coverage.md) now covers **109 of 109 core callbacks** and eight separate Harness callbacks. The last 22 came from [make.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts). The other six tests in that file belong to the [server comparison](../../scripts/vroom-server-make-conformance.mjs).

The [Pi generator](../../scripts/vroom-composite-conformance.mjs) runs those 22 original callbacks and their assertions against pinned creation, permission, tree and role code. It provides local tables, schemas, registry replacement, watches and a job queue. The [native replay](../../hashish/testing/composite_test.v) checks **166 observations** against signed test identities, a Chord store on disk and the delivery worker. V stores the link in the item's workspace field. Each case checks its final row and link counts.

- A Viewer could see the workspace. A request to create a seed failed before writing a journal. After promotion to Editor, the same caller could create it. Demotion during preparation blocked the write and triggered cleanup with the original ID.
- Reloading a workspace or item registration invalidated its preparation, even with identical code. Replacing another registration left the operation valid. If the registry changed after journaling but before setup, neither the old setup nor the replacement cleanup ran.
- The private room, its fixed item, their grants and the notification became visible in a single commit. A second Editor saw only the shared room and could neither hold the private room nor use the item. A starter badge could move twice and be removed.
- A staged cut left a child row on disk with no authority. V refuses earlier than Pi in this case, before starting an item hook. The comparison covers the refusal and retained rows. The replay also requires an unchanged revision, followed by a successful sweep. Retirement observations compare the requested cleanup by kind. V additionally checks the identities of the hooks it invokes.

The [contracts](../../hashish/internal/contracts/composite.v) and [sequence tests](../../test/verification/composite_steps.v) cover seven decisions and nine sequences for registration, authorization, phase selection, publication and cleanup. The focused solver run proved 116 conditions across 16 functions. The native test exercises the storage, thread and callback boundaries. This work covers the [test host](plugin-testing.md#register-a-workspace-with-parts). Production plugin hosts remain in [acceptance item 06.12](acceptance.md#06-plugin-lifecycle-and-toolkit).

The suite ran on Linux x64 and type-checked for Windows x64, Linux ARM64 and both macOS architectures. Each of [two Linux runs](composite-measurements.json) recorded 30 pairs after five warm-ups. Both matched the same 166 observations. A signed Editor created one new room with a fixed item each time. The same store grew to 35 rooms. Delivery includes dispatch, durable acknowledgement and a one-millisecond polling interval. Other jobs shared the host. The table uses nearest ranks.

| Run | Operation | Median µs | P95 µs | Maximum µs |
| --- | --- | ---: | ---: | ---: |
| First | Create workspace and item | 44,671 | 178,394 | 701,486 |
| First | Deliver and acknowledge | 33,160 | 65,094 | 123,475 |
| Repeat | Create workspace and item | 56,838 | 131,484 | 194,643 |
| Repeat | Deliver and acknowledge | 30,189 | 145,818 | 683,464 |

The largest delay occurred during creation on the first run and during acknowledgement on the second. These short runs establish a local baseline. They do not establish a latency guarantee.

## Creation permissions and visibility

The [Pi comparison](../../scripts/vroom-making-rules-conformance.mjs) and [V replay](../../hashish/testing/making_rules_test.v) matched **25 permission callbacks in 306 steps**. These include 25 menu checks, 26 item lists and 22 expected refusals. The two tests at line 263 cover fixed and starter items separately.

- The [signed test host](plugin-testing.md#check-creation-permissions) checked creation by people and agents at different roles. A private workspace became visible to its creator in one commit and stayed hidden from another Editor.
- Fixed items stayed in place. A leaf workspace rejected children and items that apply only to future children. A workspace group could keep a grant only within its subtree. A session with an outside grant stayed private, including after an archive and restore.
- The replay checked exact refusal codes and unchanged revisions. For composite workspace failures it compared the entire document set instead, since preparing and retiring a journal can advance the revision. No partial workspace, item or notification remained.
- Five additional probes exercised the [Pi preparation loop](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/src/things/make.ts#L410) and [V workspace setup](../../hashish/testing/creation_parts.v). When a second part was missing, duplicated, malformed or restricted to workspaces with children, no item hook started. V also checked that the workspace cleanup ran once and left no records behind. A valid pair prepared both items in order. The inventory counts the original callbacks separately from these probes.
- Separate native tests restarted a host without its plugin bindings, checked three independent override kinds and read 24 guides in root-to-child order. The held menu recomputed when a kind became occupied. The reads left the revision unchanged.

The Pi adapter runs the pinned callbacks and permission, tree, archive and listing logic against local tables with synthetic identities, a limited registry and in-memory reloads. V uses signed test identities and Chord on disk. The listing checks cover the fixture kinds. Production plugin pages and arbitrary plugin code remain outside this comparison.

The [decision contracts](../../hashish/internal/contracts/making_rules.v) and [sequence checks](../../test/verification/making_rules_steps.v) add 116 proof conditions for six decisions and eleven sequences. The focused run, including dependencies, passed 371 conditions across 39 functions. The proofs cover refusal reasons, placement, fixed origins, inheritance, privacy and child eligibility. Runtime tests exercise the host and persistence. The suite ran on Linux x64 and passed V type checks for Windows x64, Linux ARM64, macOS x64 and macOS ARM64.

The [30 measured pairs](making-rules-measurements.json) followed five warm-ups with other jobs sharing the Linux x64 host. Each pair read the held menu and listed eight guides from each of three levels. The table uses nearest ranks.

| Signed owner read | Median µs | P95 µs | Maximum µs |
| --- | ---: | ---: | ---: |
| Cached creation menu | 111 | 205 | 522 |
| List 24 guides | 1,709 | 10,232 | 18,182 |

## Interrupted creation and delivery

The [Pi comparison](../../scripts/vroom-pending-makes-conformance.mjs) and [V replay](../../hashish/testing/pending_makes_test.v) matched **all 28 pending creation callbacks in 163 observations**. These include 11 restarts, 34 deliveries, 13 failed attempts and 13 retry delays.

- The [test host](plugin-testing.md#recover-pending-creation) retires abandoned preparations on restart. A committed row and its pending job survive together. The replay covers a workspace with a fixed item, a move before retry, missing handlers, incompatible input after reload and an interruption during delivery.
- A successful callback can acknowledge only its own current job. Cancellation, removal, restore and a stale host can invalidate that acknowledgement. Removal cancels affected calls. If deletion races with a callback, cleanup runs again after it settles. Only a fixed public diagnostic can be stored for a failed attempt.
- Separate V tests exercised nine retries with a 60 second cap, duplicate and manual delivery guards, restore exclusion, fixed placement and rollback when a part is unavailable. Starting the worker twice delivered 35 distinct items, with one notification per item and no pending acknowledgements at the end. After an interruption a hook can run again. It must tolerate repeated delivery.
- The Pi adapter runs the original callbacks and pinned worker and retry logic with a local registry, controlled time, in-memory snapshots and simulated tree operations. The V replay uses Chord on disk and controls the scheduling of individual turns. The V worker test uses actual scheduling. V consumes preparation records in the commit. These checks compare observable behavior and leave Pi storage internals, external side effects and production plugin hosting outside their scope.

The [V contracts](../../hashish/internal/contracts/pending_make.v) and [sequence tests](../../test/verification/pending_make_steps.v) passed 87 proof conditions across 20 functions. They cover retirement, dispatch, interruption counts, backoff, acknowledgement, record shape and removal decisions. Concurrency, storage and plugin code are exercised by tests. The suite ran on Linux x64 and passed V type checks for Windows x64, Linux ARM64, macOS x64 and macOS ARM64.

The [30 measured pairs](pending-creation-measurements.json) followed five warm-ups with other jobs sharing the Linux x64 host. Both times start at the creation call. Settlement includes polling once per millisecond. The table uses nearest ranks.

| Observed event | Median µs | P95 µs | Maximum µs |
| --- | ---: | ---: | ---: |
| Hook notification | 14,390 | 37,584 | 39,404 |
| Worker idle | 32,295 | 71,745 | 74,736 |

## Stable IDs and device policy

The [Pi comparison](../../scripts/vroom-server-make-conformance.mjs) and [V replay](../../hashish/testing/server_make_test.v) agreed on **21 additional callbacks in 263 steps**, including 12 expected refusals. This covers all 11 keyed creation cases, all four device policy cases and six of 28 general creation cases.

- All 32 UUIDv5 vectors matched, including empty keys and distinct Unicode sequences. A live retry returned the existing ID without another hook or write. The archive case repeated 40 removal cycles. V also checked ordered UUIDv7 allocation after UUIDv5 records.
- A parent disappeared and a plugin reloaded while work was in progress. Both writes failed, and both preparations were retired. Each race for an exclusive slot committed one item. A losing writer that prepared nothing ran no cleanup.
- All 1,536 URL comparisons agreed, with 154 matches. Pi and V also agreed on 80 decisions over five policy states. The V test reloaded the prior policy and judged URL after restart and rejected 13 malformed updates. A policy change during preparation stopped the commit.
- Additional V tests cancelled a middle waiter and made progress on a different key. A failed cleanup blocked reuse through restart. A crash during preparation released a waiting caller. After recovery, the old writer could not modify the recreated row. A live retry completed during notification. Reuse after deletion waited for both notification and retirement.
- Pi ran the original callbacks and pinned functions over memory tables, an in-memory policy folder and local scheduling. The [V server fixture](plugin-testing.md#create-a-server-item-with-a-stable-id) used Chord on disk. This covers a restricted HTTP and HTTPS matcher. Production plugin hosting, filesystem watches and general URL parsing remain outside this comparison.

The [contracts](../../hashish/internal/contracts/keyed_make.v) and [sequences](../../test/verification/keyed_make_steps.v) passed 101 conditions across 22 functions. The proofs check choices about queue ownership, commit, cleanup, identity, prepared values and policy. Native tests cover the parser, UUID generation, concurrency, hooks and storage. The suite ran on Linux x64 and passed V type checks for Windows x64, Linux ARM64 and both macOS architectures.

The [30 measured pairs](server-creation-measurements.json) followed five warm-up pairs on Linux x64 with other jobs sharing the host. Every new item had a preparation journal and a final write. Each immediate retry returned the same ID without changing the Chord revision. Times include the local server call. They exclude the external snapshot checks. The table uses nearest ranks.

| Local call | Median µs | P95 µs | Maximum µs |
| --- | ---: | ---: | ---: |
| Create a new item | 40,502 | 61,339 | 66,081 |
| Retry a live key | 3,073 | 11,653 | 13,290 |

## Installed policy and lock recovery

The [reference runner](../../scripts/vroom-policy-locks-conformance.mjs) executes nine callbacks from Pi's [lock tests](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/policy-locks.test.ts). It uses the pinned policy merge, lock state machine, lookup and role table. The boolean schema check, message constructor and clock are test doubles. Run `node scripts/vroom-policy-locks-conformance.mjs /path/to/pi --check` to compare the saved trace.

The [V replay](../../hashish/testing/policy_snapshots_test.v) matched 27 transitions across Pi, administrator and organization layers using a real Chord directory. It checked the gate or lock, field values, accepted reads, affected rows and access changes. The [signed kind test](../../hashish/testing/kind_server_test.v) checks a held reference, a second item, a method denied on the seed, a different registration after reload, and reinstatement on release. The [decision functions](../../hashish/internal/contracts/policy_locks.v) proved 57 conditions over settlement, timeouts and affected rows with V and Z3. Store writes and callbacks were tested separately.

The [registry](plugin-testing.md#observe-a-policy-lock) covers compiled creation, URL restrictions and seeded locks on the private test server. The test adapter supplies the conversion and read result. Automatic device file watching, trusted value pushers, keeper declarations and installation across the full plugin catalog still need integration. Check 06.12 stays open.

## Protection across workspace changes

The [Pi comparison](../../scripts/vroom-policy-keeps-conformance.mjs) runs both original protection tests, compares 40 combinations of lock state and field value and exercises the original store closure over synthetic paths. A new set of protected IDs invalidates the captured paths. Run `node scripts/vroom-policy-keeps-conformance.mjs /path/to/pi --check`.

The [V tests](../../hashish/testing/policy_keeps_test.v) check both refusal keys and the policy layer. The signed workspace editor recomputes the path at commit under the directory lock. The tests use Chord to check a new rule after staging, an archived descendant, a move to a sibling, trusted removal, recreation with the same ID, a crash during a lock and a fresh binding to false. V and Z3 proved 32 [conditions](../../hashish/internal/contracts/policy_keeps.v) on field protection and refusal selection. These checks use a local fixture with synthetic keys.

## Radius switches and recovery

The [reference runner](../../scripts/vroom-radius-sync-conformance.mjs) runs four original field lock tests and six MCP tests. It loads Pi’s lock checks, account lock, effects gate, MCP service, protected item declarations, UUID derivation and `keepOne` from the pinned revision. An isolated host supplies sign-in state, paths, rows, transaction drafts and messages. Run `node scripts/vroom-radius-sync-conformance.mjs /path/to/pi --check`.

The [V replay](../../hashish/testing/radius_sync_test.v) compares 27 steps per switch on Chord. For each step it checks the logical switch, placement, row presence, gate, source availability, MCP URL and error. Related tests cover a false read confirmation, cancellation, owner revocation, restricted creation, a crash between a write and its pass, and automatic retry after an archive or policy change. The [four decisions](../../hashish/internal/contracts/radius_sync.v) proved 66 conditions with V and Z3.

A local Linux x64 run with V 0.5.3 and GCC passed 49 tests from nine suites in one compilation. To repeat the measurement, run `HASHISH_RADIUS_BENCH=1 .tools/v/v -cc gcc hashish/testing/radius_sync_test.v`. The fixture holds background scans, alternates signed disable and enable operations and checks the same ID after each read. The table shows 50 samples per operation after four warmups, in milliseconds. These timings describe this host.

| Operation | Median | p95 | Maximum |
| --- | ---: | ---: | ---: |
| Owner switch and follow | 4.929 | 54.082 | 93.891 |
| Status read | 1.463 | 6.328 | 16.558 |

This local fixture builds the two plugin-owned rows and atomically records their placement. It uses synthetic access observations. Live gateway authorization, external tool calls and model inference need separate checks. The comparison does not certify all Radius tests or all bundled plugins.

## Creation policies and agent tools

The [creation inventory](creation-coverage.md) tracks 109 core callbacks in eight files and eight callbacks from the Harness plugin. The two offer and agent comparisons matched **21 callbacks in 139 steps**. They include 13 core cases and all eight Harness cases.

- [Offers](../../scripts/vroom-creation-offers-conformance.mjs) matched all ten original callbacks in 47 steps across 15 catalogs. [V](../../hashish/internal/roomroles/creation_test.v) also matched 32 policy combinations and nine catalog changes. Among 51,200 synthetic choices, 1,020 were allowed. All 50,180 refusals matched the first applicable reason. These counts describe the input grid.
- [Agent creation](../../scripts/vroom-agent-creation-conformance.mjs) matched eight Harness callbacks, one held creation and two Place tool callbacks in 92 steps with 13 expected refusals. The [V tests](../../hashish/testing/agent_creation_test.v) check signed identities, inherited visibility and private workspaces. A person receives a maker grant. Agents use the role at their workspace.
- The [test host](plugin-testing.md#create-through-a-signed-session) refreshes held menus on policy changes. A restriction added during Make preparation prevented commit and retired the preparation. Removing the restriction allowed a fresh answer. A temporary Admin grant that expired at the Chord write prevented private creation.
- The Place tool ran through a Durable worker. A separate host interruption after commit returned the original workspace on replay without another revision. Changed arguments and a demoted agent were refused. Pi ran pinned functions over memory tables, test identities, fixture registries, simulated visibility and literal tool arguments. V used synthetic credentials and Chord on disk. This comparison excludes live models, device policy loading and production plugin hosts.
- Five [decisions](../../hashish/internal/contracts/creation_rules.v) and nine [sequences](../../test/verification/creation_rules_steps.v) passed 140 proof conditions. Native I/O, scheduling and authentication remain outside these proofs.

On Linux x64 the full 51,200-decision batch took **1,878 µs median**, **3,187 µs p95** and **4,759 µs maximum**. [Raw samples](creation-measurements.json) record 30 measured batches after five warm-up runs with nearest-rank percentiles. Each batch decodes inputs and compares the results. Storage, hooks and transport are excluded. Other jobs ran on the host. V 0.5.3 `396bde5` and GCC 14.2 ran natively. V type-checked both the catalog and agent replays for Windows x64, Linux ARM64 and both macOS architectures.

```sh
node scripts/vroom-inventory.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-creation-offers-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-agent-creation-conformance.mjs ../pi --check
v -cc gcc -cflags -pipe hashish/internal/roomroles/creation_test.v
v -cc gcc -cflags -pipe hashish/testing/agent_creation_test.v
v -cc gcc -cflags -pipe hashish/testing/request_thing_test.v
bash scripts/verify.sh --sequences
```

## Make requests

The [request inventory](request-coverage.md) now covers **119 of 119 callbacks** in all eleven Things request files. The [Pi comparison](../../scripts/vroom-request-thing-conformance.mjs) and [V replay](../../hashish/testing/request_thing_test.v) matched all 14 [Make callbacks](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-thing.test.ts) in 279 steps. These include 20 expected refusals and 11 preparations with their outcomes.

- The [test host](plugin-testing.md#test-make-requests) binds requests to a concrete kind or interface. Only original recipients who can still make the selected kind may create the item. Across [512 registry changes](../../hashish/testing/testdata/make_targets.txt), 76 matched the target and 38 also passed authorization.
- When two people prepared answers, one item and one response committed. The losing preparation was retired. A failed hook, failed final write, expired deadline, lost permission, changed registration or completed restore prevented a stale answer from committing.
- V restarted with a hook blocked, refused the old worker and recovered the cleanup by ID. Separate restarts recovered a failed cleanup and a failed notification. The stored answer excludes the submitted creation input. Removing the respondent redacted attribution and kept the created item. A guarded board retained its placement rule when uninstalled.
- The [reference adapter](../../scripts/vroom-make-adapter.mjs) executes the pinned request, Make and tree writers with a controlled clock, in-memory transactions, synthetic identities and hook jobs. V uses signed test identities and Chord on disk. Production plugin loading, live device policy, background execution and full page hosts need separate checks.
- The [seven decisions](../../hashish/internal/contracts/request_thing.v) and [twelve sequences](../../test/verification/request_thing_steps.v) passed 56 proof conditions. External hooks, the scheduler, authentication and native storage are outside the proofs. See [acceptance](acceptance.md) for the remaining work.

The [raw samples](make-request-measurements.json) measure a growing store on Linux x64 with V 0.5.3 `396bde5` and GCC 14.2. Each iteration adds one request and one item. The answer includes journal and notification writes with no-op hooks. The exact retry leaves the Chord revision unchanged. Five warm-ups precede 30 samples. Times are microseconds using nearest ranks. Other checks shared the host.

| Operation | Median | p95 | Maximum |
| --- | ---: | ---: | ---: |
| Raise a new request | 54,025 | 98,426 | 204,132 |
| Create and acknowledge the item | 129,982 | 320,285 | 403,373 |
| Retry the settled invocation | 36,845 | 69,533 | 73,796 |

Linux x64 ran the replay natively. V type-checked Windows x64, Linux ARM64 and macOS x64 and ARM64. Repeat with the [pinned Pi checkout](comparisons.md).

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-request-thing-conformance.mjs ../pi --check
v -cc gcc -cflags -pipe hashish/testing/request_thing_test.v
node scripts/vroom-inventory.mjs ../pi --check
bash scripts/verify.sh --sequences
```

## Elevation requests

The [Pi comparison](../../scripts/vroom-request-elevation-conformance.mjs) and [native V replay](../../hashish/testing/request_elevation_test.v) matched all 33 [elevation callbacks](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts). The 407 steps include 18 expected refusals, 13 attempts to deliver end notices and four reopens.

- An authenticated worker asks for Admin at its session or a live ancestor. A new invocation joins the open request at that workspace. A retry of the same invocation returns its original receipt. Each conversation keeps independent delivery acknowledgments.
- The [test host](plugin-testing.md#test-elevation-requests) freezes recipients, checks Share again on the pre-write tree at commit, and writes the approval, grant and private session state together. Moving the session, losing access or crossing the deadline can prevent approval. A renewal hides the earlier grant location from a reader who loses Share there.
- V raced two requests and two approvers. The store retained one grant, two conversations and four placement jobs after a restart. A separate test refused a malformed lookup, failed delivery after saving the main conversation, reopened the store and delivered to that conversation without another lookup.
- The [reference adapter](../../scripts/vroom-elevation-end-adapter.mjs) uses Pi's grant and end writers with in-memory tables, a controlled clock, simulated lifecycle cuts and a synthetic bridge. The comparison feeds the pinned access observer changes to elevation and workspace rows. The V host uses signed test principals and Chord on disk. V removes a branch atomically. These tests do not reproduce Pi's full background removal job or exercise a live transport.
- The [nine decisions](../../hashish/internal/contracts/request_elevation.v) and [ten sequences](../../test/verification/request_elevation_steps.v) passed 107 proof conditions. The proofs exclude the scheduler, external callbacks, authentication and disk I/O. Plugin and device acceptance are tracked [separately](acceptance.md).

The [raw samples](elevation-request-measurements.json) measure a growing store on Linux x64, V 0.5.3 `396bde5` and GCC 14.2. Each iteration adds an ask and approves it on a held handle. An exact retry must leave the Chord revision unchanged. Five warm-ups precede 30 measured iterations. Times are microseconds using nearest ranks. Other checks shared the host.

| Operation | Median | p95 | Maximum |
| --- | ---: | ---: | ---: |
| Raise a new request | 11,673 | 39,239 | 195,634 |
| Approve temporary access | 8,994 | 20,906 | 36,852 |
| Retry the approved invocation | 6,020 | 19,564 | 42,104 |

Linux x64 ran the replay natively. V also type-checked it for Windows x64, Linux ARM64 and both macOS architectures. Repeat with the [pinned Pi checkout](comparisons.md).

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-request-elevation-conformance.mjs ../pi --check
v -cc gcc -cflags -pipe hashish/testing/request_elevation_test.v
bash scripts/verify.sh --sequences
```

## Worker session requests

The [reference run](../../scripts/vroom-session-requests-conformance.mjs) and [native V replay](../../hashish/testing/session_requests_test.v) matched all 16 [session callbacks](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-session.test.ts) across **279 steps**, including 29 expected refusals and 21 bridge attempts. See [Make requests](#make-requests) for current coverage.

The [reference adapter](../../scripts/vroom-session-delivery-adapter.mjs) runs Pi's admission, role checks, request store, user projection and delivery callback with synthetic principals, in-memory tables, controlled time and an explicit scheduler. Each bridge attempt is compared when it returns or fails. A removed request can leave a sleeping job in Pi. The queue comparison counts only references that can still route. The [V test host](plugin-testing.md#test-worker-session-requests) uses signed identities and Chord storage on disk.

- A session can raise a declared worker request only while it holds the required role at its own session and its target. An exact retry returns the original receipt. Reading status or paging history never returns answer text.
- The request row holds the origin and both delivery states. A reply can commit before the first card. A parked task receives its own wake. Only a still-pending reference can load the saved result. Failure records use constant text.
- Additional native tests race an answer against withdrawal, keep a card blocked during an automatic retry, reopen a failed delivery after a crash, reject an old worker token and suppress a removed destination, invalidate a callback across restore and cancel a blocked route on shutdown. The bridge limits concurrent jobs to eight and uses the [verified retry delays](../../hashish/internal/contracts/thing_recovery.v) from one to sixty seconds. External destinations must handle retries idempotently.
- These checks cover the test host. Full plugin integration, repeated process crash limits for this bridge and actual device behavior remain separate. The [eight decisions](../../hashish/internal/contracts/request_delivery.v) and [eight sequences](../../test/verification/request_delivery_steps.v) passed 67 proof conditions. The runtime, concurrent scheduling, callbacks, disk writes and transport lie outside those proofs.

One open Question and one participant on Linux x64, V 0.5.3 `396bde5` and GCC 14.2. [Raw measurements](session-request-measurements.json) use five warm-ups and 30 samples. Times are microseconds using nearest ranks. Other checks shared the host. All retries, reads and scans left the Chord revision unchanged.

| Operation | Median | p95 | Maximum |
| --- | ---: | ---: | ---: |
| Retry the same invocation | 1,028 | 1,775 | 1,878 |
| Read the worker status | 320 | 827 | 839 |
| List the pending reference | 271 | 904 | 955 |

The worker suite ran natively on Linux x64. V also type-checked it for Windows x64, Linux ARM64 and both macOS architectures. Use a local Pi checkout at the [comparison pin](comparisons.md) to repeat the checks.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-session-requests-conformance.mjs ../pi --check
v -cc gcc -cflags -pipe hashish/testing/session_requests_test.v
bash scripts/verify.sh --sequences
```

## Request forms and inbox

The [pinned comparison](../../scripts/vroom-request-inbox-conformance.mjs) and [V replay](../../hashish/testing/request_inbox_test.v) cover all 17 callbacks in three more Things request files. Together with [the earlier five files](#signed-requests-and-recovery) this brings the total to 56 original callbacks across eight of the eleven request files. See [worker session requests](#worker-session-requests) for current coverage.

| Pi suite | Callbacks | Steps | Expected refusals | Incompatible installations |
|---|---:|---:|---:|---:|
| Type declarations | 5 | 27 | 9 | 0 |
| Server registration | 3 | 8 | 0 | 2 |
| Inbox | 9 | 176 | 3 | 2 |
| **Total** | **17** | **211** | **12** | **4** |

The [reference adapter](../../scripts/vroom-request-definitions.mjs) runs Pi's schema builders, Chord normal forms and fingerprints, type definitions and registry update loop at the pinned revision. The inbox comparison runs the original request store and transcript projection. It substitutes in-memory tables, fixture identities, primitive value checks, a clock, a transcript permission lookup and revision signals. The V replay uses the signed Things test host with Chord on disk. It translates Pi's single-digit seed keys into ordered UUIDv7s, compares full returned views and checks whether revision tokens change. For the transcript case a protected board item in the session represents the transcript. This exercises per-item access separately from production session delivery.

- First registration writes an accepted form. Reinstalling the same version and schema does not advance the Chord revision. A schema change at that version or a downgrade disables the binding. A rejected migration saw zero values in both the reference and V.
- A read can translate an input, a majority field and individual votes without rewriting the decision. A closed custom result survives resolver removal. An unresolved request with a missing resolver leaves the actionable list. The native reload test settles an old Yes and a new Approve together.
- Ordinary voters retain their own reply under a sealed tally. An observer receives only the public outcome. Losing transcript read hides the session name and link. Demotion in the asking workspace separately removes response rights.
- The page cursor skips unreadable, answered, ineligible and expired rows. A first pass builds an in-memory membership index per Chord revision. The measured count path looks up the caller's open memberships and checks saved replies when an older form needs migration. It does not run the custom resolver.

The [six decisions](../../hashish/internal/contracts/request_privacy.v) and [five sequences](../../test/verification/request_privacy_steps.v) passed **47 proof conditions**. They cover version order, migration admission, frozen rules, tally visibility, deadlines and transcript access. These checks model decisions. Native tests cover callbacks, indexing, serialization, credential checks and storage.

### Inbox count measurements

On Linux x64, two participants received one majority ballot. One person answered. The other checked their actionable count before and after registration of version two. Each version had five warm-ups and 30 measured calls. The [raw results](inbox-measurements.json) use nearest-rank microseconds. Other verification jobs shared the machine. Logical row counts exclude index construction, revision reads and physical I/O.

| Stored reply | Logical rows | p50 µs | p95 µs | Maximum µs |
|---|---:|---:|---:|---:|
| Current | 1 | 2,274 | 5,018 | 5,907 |
| Requires migration | 2 | 2,293 | 6,931 | 7,070 |

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-request-inbox-conformance.mjs ../pi --check
v -cc gcc -cflags -pipe hashish/testing/request_inbox_test.v
bash scripts/verify.sh --sequences
```

## Signed requests and recovery

The [V test host](plugin-testing.md#test-delegated-requests) matched **39 original callbacks across five Things files**. The [rules comparison](../../scripts/vroom-request-rules-conformance.mjs) includes four callbacks, 11 examples and 56,172 additional decisions. Each voter can be silent, decline or submit one of six typed values. The grid varies the number of voters from zero to four and the removal count from zero to two. V compares the ordered output checksum with Pi. A removed voter still counts toward a majority. A decline counts toward everyone and does not count toward quorum.

The [request comparison](../../scripts/vroom-requests-conformance.mjs) checks the other 35 callbacks. Each refusal leaves the Chord revision unchanged.

| Pi suite | Callbacks | Steps | Expected refusals |
|---|---:|---:|---:|
| Workspace raises | 5 | 56 | 6 |
| Server raises | 12 | 142 | 6 |
| Replies | 5 | 75 | 5 |
| Lifecycle | 13 | 216 | 8 |
| **Total** | **35** | **489** | **25** |

The [reference adapter](../../scripts/vroom-request-adapter.mjs) executes the pinned RequestStore, Question validation, declaration interpreter and role walk. It substitutes test tables, schema primitives, a clock, identities, change signals and serialized host calls. V compares generated IDs by order, reads and writes via Chord, and restarts the test host at the two recorded deadlines. A comparison caught an ancestor name displayed to someone with only a navigation path. Every label in the corrected breadcrumb now requires a role there.

The [native tests](../../hashish/testing/requests_test.v) add concurrent retries and answers, expiry between admission and publication, an outside role change, a corrupted electorate, cursor paging, replacement votes and crash recovery. Only one answer committed. The next host kept the decision and rejected previous sessions. Validation runs again on a changed Chord revision. A cached read reuses validated rows only when the revision and machine identity still match. The request restore gate exercises the write pause in isolation. The [inbox replay](#request-forms-and-inbox) adds private tallies and migration. Production restore, live transport subscriptions, elevation, Make and worker delivery remain separate work.

The [contracts](../../hashish/internal/contracts/request_rules.v) and [sequences](../../test/verification/request_rule_steps.v) passed 225 conditions across eight functions. They cover vote thresholds, audience classification, authority, concurrent settlement guards and commit deadlines. JSON decoding, storage, host functions, timing and scheduling rely on executable tests. The combined run below includes these conditions.

### Request measurements

With two participants on Linux x64, each cycle raised one question, read the signed open page and recorded one answer. The store retained every closed request. The [raw samples](request-measurements.json) include two runs on shared hardware with other checks active. Each run discarded five warm-ups and recorded 30 cycles. Times are nearest-rank microseconds. Write medians increased slightly in the second sample. These observations cannot establish a stable performance gain.

| Operation | Before reuse p50 | Before reuse p95 | Revision checked p50 | Revision checked p95 |
|---|---:|---:|---:|---:|
| Raise | 17,542 | 148,851 | 20,148 | 33,622 |
| Open inbox | 6,438 | 20,197 | 1,019 | 4,305 |
| Answer | 21,800 | 127,412 | 23,075 | 37,610 |

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-request-rules-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-requests-conformance.mjs ../pi --check
v -cc gcc -cflags -pipe hashish/testing/request_rules_test.v
v -cc gcc -cflags -pipe hashish/testing/requests_test.v
v -cc gcc run examples/vroom/requests
bash scripts/verify.sh --sequences
```

## Workspace archive and creation

The V test host covers **59 of 59** original [workspace object callbacks](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/workspace-object.test.ts). Across five source comparisons the suite matched **906 steps**, including **52 expected refusals**. The six settings cases also appear in the separate 48-case row settings run. The totals here count those six once.

| Source comparison | Original callbacks | Steps | Expected refusals |
|---|---:|---:|---:|
| [Access, edits and navigation](#workspace-rights-and-navigation) | 38 | 606 | 34 |
| [Settings and activity](#workspace-defaults-marks-and-facts) | 6 | 60 | 4 |
| [Archive, restore and removal](../../scripts/vroom-workspace-archive-conformance.mjs) | 8 | 140 | 14 |
| [Creation menus](../../scripts/vroom-workspace-creation-conformance.mjs) | 3 | 40 | 0 |
| [Workspace observers](#workspace-observers) | 4 | 60 | 0 |
| **Total** | **59** | **906** | **52** |

The [archive adapter](../../scripts/vroom-workspace-archive-adapter.mjs) runs Pi’s original archive and restore transactions, pending creation checks, removal methods and seed hooks against in-memory tables with a fixed clock. It serializes concurrent requests in a repeatable order. [Native V tests](../../hashish/testing/workspace_archive_test.v) compare the results, archive stamps, pending items, surviving rows and retained handles. They also race two native writers for eight separate branches.

- An archive can complete during setup. The late setup cannot commit an item into that archive. Once the item has committed, its unfinished hook protects both the original and current home. Deletion rejects a late acknowledgement.
- Each archive has a durable timestamp. Repeating the same request leaves the revision unchanged. A new archive on the stopped test clock advances the stamp even after restart. Restoring a nested workspace preserves separate archives.
- Removal binds both ends of the edge. Moving the child or demoting the caller invalidates the staged removal. A failed completion remains retryable with a redacted error. A restarted host can finish it. External side effects need an idempotent handler.

The [creation comparison](../../hashish/testing/workspace_creation_test.v) checks sorted names and computation counts against Pi’s catalog, memo and registration-change logic. The adapter supplies a single subscribed view, role rows and an open policy. The V fixture refreshes on read. Replacing only a hook leaves the menu unchanged but invalidates the pending write. An agent cannot use the people-only login option. Additional V tests reject a duplicate default, a forged creator, malformed input and a demotion during setup.

The [archive contracts](../../hashish/internal/contracts/workspace_archive.v) and [composed checks](../../test/verification/workspace_archive_steps.v) passed 149 proof conditions across 19 functions including three dependencies. The [creation contracts](../../hashish/internal/contracts/workspace_creation.v) and [composed checks](../../test/verification/workspace_creation_steps.v) passed 21 across six functions. These proofs cover pure decisions. Separate tests exercise storage, hook delivery and concurrency.

Both suites ran natively on Linux x64 and passed V type checks for Linux ARM64, Windows x64 and macOS x64 and ARM64. The [raw samples](workspace-archive-measurements.json) measure one signed owner archiving and restoring a branch and one worker rereading its menu. Each operation used five warm-ups and 30 timed samples on a shared Linux host. The table uses nearest-rank percentiles. It excludes network and UI time.

| Fixture | Operation | p50 µs | p95 µs |
|---|---|---:|---:|
| 8 workspaces | Archive | 3761 | 16419 |
| 8 workspaces | Restore | 3834 | 7125 |
| 8 boards | Creation menu | 40 | 83 |

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-workspace-archive-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-workspace-creation-conformance.mjs ../pi --check
v -cc gcc -cflags -pipe hashish/testing/workspace_archive_test.v
v -cc gcc -cflags -pipe hashish/testing/workspace_creation_test.v
bash scripts/verify.sh --sequences
```

## Workspace observers

The [pinned observer runner](../../scripts/vroom-workspace-observers-conformance.mjs) executes four original callbacks covering 60 steps. Across all five runners the [inventory check](../../scripts/vroom-workspace-authority-conformance.mjs) requires every workspace callback to appear once at its pinned line. The V replay compares generated IDs, child facts, attachment counts and path builds.

- A workspace handle attaches no child list until watched. A committed fact changed the visible child’s activity to `working` at time 1234. Stopping the watch dropped the view count to zero.
- The original test released a JavaScript weak reference. In V, a test thread released the subscription and exited. The Boehm collector cleared the weak handle. Other collectors can check deterministic cleanup without a weak-reference measurement.
- All eight detach functions worked outside the receiver. The V test calls each twice and checks the remaining count after every release.
- A viewer with a grant three levels down saw an inert child. Adding someone else’s role and renaming the workspace left the path-build count at one. Changing the viewer’s own role advanced it to two.

The native tests also verify that marks stay private to their viewer, multiple writes coalesce, an inert child discloses no activity, and changing a workspace’s parent can revoke or restore a route. Reloading the directory or returning an error from the scoped callback releases its subscriptions. A role withdrawal inside a summary migration blocked the pending result and the next read.

The adapter runs Pi’s path builder, change routing, line attachments, child projection and detach methods. It supplies test tables, empty lists for the attachment test and synchronous subscription scheduling. The [V fixture](../../hashish/testing/workspace_observers.v) uses a bounded registry, one shared path set per viewer and coalesced signals. Coverage here concerns these callbacks. It does not establish browser delivery, all list contents, or the behavior of all bundled plugins.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-workspace-observers-conformance.mjs ../pi --check
v -cc gcc -cflags -pipe hashish/testing/workspace_observers_test.v
```

## Workspace rights and navigation

The [signed V editor](plugin-testing.md#test-workspace-permissions-and-navigation) and [navigation API](../../hashish/testing/workspace_navigation.v) now cover 38 more cases from Pi’s [workspace object suite](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/workspace-object.test.ts). The [combined coverage](#workspace-archive-and-creation) also includes settings, archive and creation callbacks.

| New comparison | Original callbacks | Steps | Expected refusals |
|---|---:|---:|---:|
| Admission, role requirements and sharing | 20 | 279 | 14 |
| Moving, removing, hiding and renaming items | 6 | 112 | 12 |
| Child lists and paths through ancestors | 12 | 215 | 8 |
| Total | 38 | 606 | 34 |

The [reference runner](../../scripts/vroom-workspace-authority-conformance.mjs) executes Pi's original callbacks with the [pinned permission checks](../../scripts/vroom-workspace-rules.mjs) and [path builder, child projection and access counters](../../scripts/vroom-workspace-navigation.mjs). It supplies in-memory tables, membership and picker inputs, synchronous delivery, fixture declarations and test invitation fragments. The [native tests](../../hashish/testing/workspace_authority_test.v) replay the [trace](../../hashish/testing/testdata/workspace_authority.json) against the V host with signed credentials and Chord persistence. They compare canonical results after rebinding generated IDs. Each refusal and read must leave the directory revision unchanged. Signed edit refusals check the reason where the editor returns one. Server and invitation errors are deliberately generic.

- A protected board still required Admin after its plugin was removed and the host restarted. Hiding one inherited default hid the others unless individually shown. A second local default failed.
- A temporary Admin role expired between staging and writing. The attempted permanent Admin grant failed. An existing handle followed an authorized reload and lost all rights after its role was withdrawn.
- A person, group member or agent could follow a route through an ancestor without seeing unrelated children, management controls or the ancestor's access summary. A child list reflects role, group, archive and catalog changes on the next read.
- An item-only grant exposed the route to its home while withholding the parent editor and sibling list entries. Removing the grant closed the route. Unloading the extra workspace kind blocked creation and movement into its existing workspaces.

See the [observer cases](#workspace-observers) for subscription lifetimes. A separate [invitation comparison](#workspace-invitations-and-source-cleanup) tests real link handling in V.

The [permission contracts](../../hashish/internal/contracts/workspace_authority.v) and [sequence checks](../../test/verification/workspace_authority_steps.v) passed 127 proof conditions across 14 functions. The combined sequence run includes these checks and the archive, creation, request, inbox, session delivery, elevation, Make, agent authorization, stable creation, pending delivery, creation permission, composite workspace, item list, sharing, invitation, Session Info, context tool, search delivery, product board, board host, board worker, board page, plugin failure, source control, plugin publication, owner panel, agent control, deployment and product page decisions. It passed 16,284 conditions across 2,426 functions. The focused and combined runs reported zero skipped, unknown, disproved or cached results. The proofs cover the pure decisions. The native tests exercise the host, storage and binding code. The workspace suite ran on Linux x64 and type-checked for Windows x64, macOS x64 and ARM64, and Linux ARM64.

| Boards | Operation | p50 µs | p95 µs |
|---:|---|---:|---:|
| 16 | Read signed permissions | 13 | 38 |
| 16 | List managed boards | 160 | 504 |
| 32 | Read signed permissions | 19 | 33 |
| 32 | List managed boards | 408 | 2846 |

[Raw samples](workspace-authority-measurements.json) measure a signed owner's warm fixture on shared Linux x64. Each size used five warm-ups and 30 timed pairs with nearest-rank percentiles. These samples exclude UI and network latency.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-workspace-authority-conformance.mjs ../pi --check
v -cc gcc -cflags -pipe hashish/testing/workspace_authority_test.v
bash scripts/verify.sh --sequences
```

## Workspace defaults, marks and facts

The [V test server](plugin-testing.md#test-workspace-defaults-and-personal-marks) dispatches all 32 selected `TestThings` methods. The [reference runner](../../scripts/vroom-row-settings-conformance.mjs) executes original Pi callbacks. The [V replay](../../hashish/testing/row_settings_test.v) matched 590 steps from 48 callbacks, including 54 expected refusals. Each refusal left the directory revision unchanged. This run adds the last eight row fact cases and four workspace cases.

| Pi suite | Cases | Steps | Expected refusals |
|---|---:|---:|---:|
| Default application, full file | 8 | 81 | 15 |
| Workspace opening, defaults, archives and activity | 6 of 59 | 60 | 4 |
| Personal marks, full file | 13 | 165 | 23 |
| Row facts and summary changes, full file | 21 | 284 | 12 |

The [Pi adapter](../../scripts/vroom-fact-view-adapter.mjs) uses pinned Chord JSON checks, Pi workspace projections, keyed archive reads, line observers, selection resolution and ordering. It supplies test roles, transactions, flat schemas and synchronous scheduling. The trace represents a getter and an oversized integer as rejected property descriptors. The V host checks these without invoking a getter. The adapter runs the pinned area and session creation hooks. The two sides compare visible results. For example, after a cut, Pi can retain lines pending a sweep. V erases the branch at the cut. Both omit descendants from archive results.

The V host supports one numeric sort key, direct children and declarations with scalar or strict JSON fields. Arbitrary schemas and filters, browser delivery, full plugin startup and error text are outside this comparison. The [workspace rights and navigation replay](#workspace-rights-and-navigation) covers another 38 workspace cases.

The Linux x64 tests also confirmed the following behavior.

- Dropping owner rights blocks a write from an existing handle. Only a current editor or administrator can change a workspace's opening target.
- Eight simultaneous rising mark commits retained the highest value. A second person saw their own fallback. Losing a role blocked their pending write.
- After a crash, a new sign-in recovered the default app and workspace target. Rebinding the same declarations exposed persisted values without advancing the stored revision. Old handles and pending writes failed.
- A changed summary registration blocked an outdated write. A registration for another kind left the pending write valid. Failed migrations affected only the relevant rows and left the stored versions intact.
- A plugin committed its own data before a crash interrupted summary publication. Startup republished the missing value in one Chord revision. Repeating the repair made no change. A rejected upgrade left the previous registration usable.
- The [native activity tests](../../hashish/testing/fact_views_test.v) revoked a reader’s role inside a migration. The held read returned no value. A previous owner with a new Viewer grant could no longer use a held item selection. Numeric selections kept missing values last in both directions.
- Creation hooks ran outside the directory lock. A hook could register a declaration. A duplicate request during the hook failed. A matching retry after restart returned the original item ID.

The [fact delivery contracts](../../hashish/internal/contracts/fact_views.v) and [composed checks](../../test/verification/fact_view_steps.v) passed 68 proof conditions across 17 functions. The checks cover the permission cursor, signed delivery, sorting, duplicate seeds and repair decisions. The [original settings decisions](../../hashish/internal/contracts/row_settings.v) remain in the sequence run. The larger run passed 12,864 conditions across 1,709 functions. The counts overlap. Both runs had zero counterexamples, unknowns, skips or cached results. The proofs cover decisions. Native tests exercise callbacks, storage and concurrency. Both suites passed V type checking on Windows x64, Linux ARM64, macOS x64 and macOS ARM64 targets. Native execution here used Linux x64.

### Workspace fact timings

The [samples](row-setting-measurements.json) use a shared Linux host with concurrent builds and proofs. Each operation ran five warm-ups and 30 measured iterations. Times are elapsed milliseconds at the nearest rank. The commit measurement excludes row creation. Each batch read returns the same 30 summaries in order. The two listener measurements use a separate store with one target and 64 unrelated subscribers. The store visited one listener per write across all 35 writes, with no passes over permission observers. Each signed poll still checked access before and after resolving the facts. The two write workloads have different data sets and cannot establish the cost of adding listeners.

| Operation | p50 | p95 | Maximum |
|---|---:|---:|---:|
| Commit a single summary | 5.030 | 19.653 | 27.022 |
| Read 30 cached facts | 0.907 | 1.700 | 2.166 |
| Publish with 65 activity listeners | 2.745 | 4.844 | 10.794 |
| Read the changed activity as a signed-in owner | 0.156 | 1.484 | 1.630 |

~~~sh
node --disable-warning=ExperimentalWarning scripts/vroom-row-settings-conformance.mjs "$PI" --check
HASHISH_ROW_BENCH=1 v -cc gcc -cflags -pipe hashish/testing/row_settings_test.v
v -cc gcc -cflags -pipe hashish/testing/fact_views_test.v
bash scripts/verify.sh --sequences
~~~

## Session profiles and choices

The [session store comparison](../../scripts/vroom-session-store-conformance.mjs)
runs all 43 callbacks from Pi’s pinned store suite. It uses Pi’s store
implementation, a local SQLite table adapter, a synthetic worker registry and
a controlled clock. The [V replay](../../hashish/internal/roomplugins/session_catalog_test.v)
uses a fresh private deployment journal for every case. It compares the
return decision, applicable sequence and projected state after each mutation,
plus the ordered folder and reference queries. It maps worker labels to the
host-issued term and incarnation. The 289 steps include 53 worker reports,
nine expected refusals and eight direct fence checks.

The projection covers defaults, per-conversation choices, observations,
registered and archived agents, pending work, run kind, counts and clocks.
Pi’s SQL observer sees real SQLite updates in the reference adapter. V stores
the owner profile separately from worker observations. The worker update
can change the roster and digest, and cannot set owner defaults. The
[integrity tests](../../hashish/internal/roomplugins/session_integrity_test.v)
exercise the actual V transaction. Revocation after writes, a failed removal
confirmation, forged fields, malformed data and a replacement index all
leave the expected state intact. Temporary choices disappear with their
conversation. Main and registered choices survive a whole report.

V and Z3 proved **136 conditions across 37 functions** in the three session
modules and their composed checks, with zero counterexamples, unknowns,
skips or cache hits. This includes the original 70 conditions for worker
recovery, 59 for owner choices and seven for runner composition. The proof
covers decisions on validated inputs. Native tests cover SQLite, the
filesystem, host callbacks and JSON parsing.

### Session store measurements

Six Linux x64 runs with V 0.5.3 (396bde5) and GCC each used a fresh private
SQLite journal, full synchronization, one profile and one observed
conversation. Each process timed batches of 100 commits, 100 full reads
and 100 lookups. Values below are milliseconds per operation averaged within
each batch. The three columns summarize the six batch means. Compilers and
verification ran concurrently on the same host.

| Operation | Fastest | Median | Slowest |
| --- | ---: | ---: | ---: |
| Commit an observed change | 6.709 | 13.850 | 39.464 |
| Read the complete profile | 1.533 | 3.004 | 7.908 |
| Look up one machine reference | 0.713 | 1.263 | 9.439 |

The [measurements](session-store-measurements.json) include the six raw
batch totals and separate Chord observations. Treat these as local
measurements under load. They provide no general throughput guarantee.
The 20 product tests and 23 host tests passed on each of the six runs.
V compiler checks covered Windows x64, Linux ARM64, macOS x64 and macOS
ARM64. Only Linux x64 executed the new tests locally.

~~~sh
node scripts/vroom-session-store-conformance.mjs ../pi --check
.tools/v/v -cc gcc -cflags -pipe test hashish/internal/roomplugins/session_catalog_test.v
.tools/v/v -cc gcc -cflags -pipe test hashish/internal/roomplugins/session_integrity_test.v
.tools/v/v verify --resource-limit 2000000 hashish/internal/contracts/session_{recovery,choices,composition}.v test/verification/session_{recovery,choice,composition}_steps.v
~~~

## Session worker recovery

The [recovery comparison](../../scripts/vroom-session-recovery-conformance.mjs)
and [session store comparison](../../scripts/vroom-session-store-conformance.mjs)
together run [58 of 58 callbacks](session-recovery-coverage.md) across four
pinned Pi suites. Eleven store callbacks run in both. The
[V host tests](../../hashish/testing/session_recovery_test.v) use signed
worker handles, local Chord storage, real directories and synthetic hooks.
The Pi adapter uses its start pass, sweeper, runner composition and retry
code with local registries and a controlled scheduler. It supplies a worker
principal for the shared-server case and a local object hold for route
resolution. Full plugin packaging, production identity services and remote
stores remain separate checks.

| Pi suite | Callbacks | What V checks |
| --- | ---: | --- |
| `store.test.ts` | 43 | The product replay covers all 43. The separate Chord replay checks 34 reports in eight histories, including replacement during commit and duplicate or skipped updates. |
| `session-removed.test.ts` | 1 | Five removal observations across the store and cleanup suites. A failed stop or cleanup retains the retry record until the next host finishes. |
| `sweep.test.ts` | 2 | Three sweeps exercise a failed listing, an isolated deletion failure and a retry. |
| `start-pass.test.ts` | 12 | Five passes check pending work and the four-start limit. Three handoffs exercise an absent, failed or replaced runner. Four more cases check a worker-scoped report, multiple stores, a wrapper change and a start retried during the replacement scan. |

The comparison checks 152 sequence decisions, including eight from the
original examples and 144 combinations of worker identity, ordering, snapshot
kind and current status. The V [storage tests](../../hashish/testing/worker_files_test.v)
also interrupt removal after rename. A retry can finish deleting the same
directory. A replacement or a conflicting directory blocks removal.

The [product tests](../../hashish/internal/roomplugins/deployment_work_test.v)
reopen a scoped SQLite journal and run the approved worker mount callback.
They cover upgrade from version one, duplicate and stale reports, an owner
losing access, a replacement deployment, a damaged final row and reuse of
the last slot after an exit is published. A corrupt row prevents the first
mount. The [product example](../../examples/vroom/session-recovery/main.v)
uses a synthetic owner to resume a quality review and leave an archived one
closed. The product host mounts serially. The test server also checks Pi's
four-start concurrency limit.

The [ten decisions](../../hashish/internal/contracts/session_recovery.v)
and [six composed checks](../../test/verification/session_recovery_steps.v)
proved **70 conditions**. The earlier recovery and transport run, before adding profiles and runner composition, proved **16,787 conditions across 2,466 functions**. Both runs had no counterexamples, unknowns, skips or cache hits.
Native tests exercise the filesystem, Chord, SQLite and callbacks outside
the proof. The two recovery suites passed V compiler checks for Windows
x64, Linux ARM64 and both macOS architectures. Local native runs used Linux x64.

### Worker report timings

The [samples](session-recovery-measurements.json) come from six fresh local
stores. After each restart a signed test worker sent 100 sequential changes
and immediately repeated each one. Each duration measures the synchronous
report call, excluding startup. The host was shared with other verification work. The
table pools the six runs and uses nearest-rank percentiles in milliseconds.
These measurements describe the local Chord test server.

| Operation | Calls | p50 | p95 | Maximum |
| --- | ---: | ---: | ---: | ---: |
| Save change | 600 | 12.267 | 27.463 | 160.939 |
| Reject duplicate | 600 | 0.870 | 4.289 | 16.036 |

Use a Pi checkout at the [pinned revision](upstream.json).

~~~sh
node scripts/vroom-session-recovery-conformance.mjs ../pi --check
.tools/v/v -cc gcc -cflags -pipe hashish/testing/session_recovery_test.v
.tools/v/v -cc gcc -cflags -pipe hashish/testing/worker_files_test.v
.tools/v/v -cc gcc -cflags -pipe hashish/internal/roomplugins/deployment_work_test.v
.tools/v/v -cc gcc -cflags -pipe run examples/vroom/session-recovery
bash scripts/verify.sh --sequences
~~~

## Session worker routes

Run the [pinned comparison](../../scripts/vroom-session-route-conformance.mjs)
and the two V suites with a checkout of Pi at the [reference revision](upstream.json).

```sh
node scripts/vroom-session-route-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/testing/session_route_test.v
.tools/v/v -cc gcc hashish/testing/session_process_test.v
bash scripts/verify.sh --sequences
```

| Check | Evidence |
| --- | --- |
| Pi route and access callbacks | All three callbacks in `sessions/test/route.test.ts` and six in `sessions/test/session-access.test.ts` produce 115 actions. They include denial before startup, worker isolation, archive, a group role change, a final creation slot and sharing a session lookup. |
| Principal and object permissions | 50 combinations compare route decisions, who may ask and ordered tick intersections. Ten more compare people and agents across all five role levels. |
| Linked page | A synthetic conversation changes from “0 sends” to “1 sends”. An unnamed hold is denied both with and without a different worker registered. Two sign-ins share a caller key and retain independent lifetimes. |
| Durable directory | Closing the final hold releases the reader. An unrelated edit preserves a grant. Revoking and restoring access between reads retires the old hold. A restart preserves the fixed agent, rejects old credentials and starts a new 100-call timing sample. |
| Compiled worker | A reviewed V child process receives a scoped caller key and one authorized tick. The test checks its process ID, rejected admission, parameter validation, expiry at reply and closure. |
| Formal checks | [Eight decisions](../../hashish/internal/contracts/session_route.v) and [five sequences](../../test/verification/session_route_steps.v) cover admission, query scope, method slots, revoked replies and pushes. The focused verification also includes the existing hold and stream dependencies. |

The [fixture generator](../../scripts/vroom-session-route-conformance.mjs)
executes the pinned callbacks, role rules, tick declarations, creation checks
and admissions. It supplies in-memory rows, a keyed query adapter, workspace
actions and a simulated worker launch. The single-slot kind maps to
`test.defaults`. The [V replay](../../hashish/testing/session_route_test.v)
uses signed calls, committed Chord data and real loopback sockets. It checks
reader release by counting active entries. The JavaScript reference uses a
weak reference. The [native worker test](../../hashish/testing/session_process_test.v)
uses a synthetic tool and the private test SDK. The page scenarios are V
behavioral checks, independent of the original React renderer.

The Linux x64 sequence run proved **16,717 conditions across 2,450 functions**
with no counterexamples, unknowns, skips or cache hits. The session route
contributed 38 conditions for decisions and seven for sequences. The focused
run proved 97 conditions including shared dependencies. The counts overlap.
The [V process fixture](../../test/integration/session_fixture/worker.v)
and socket tests check execution outside the proofs.

### Local session measurements

Eight fresh Linux x64 runs with V 0.5.3 `396bde5` and GCC each made 100
sequential, authorized WebSocket calls after a server restart. Each sample
starts immediately before the call and ends after decoding its reply. It
excludes startup, reconnection and initial admission. The median of the eight
per-run medians was **1.119 ms**. The per-run 95th percentiles ranged from
**4.805 to 30.312 ms**. Compilation and proof checks shared the machine.
These timings describe the local directory and callback path. They exclude
the compiled child and network latency between machines.

## Session grants and recovery

The [V test server](plugin-testing.md#test-temporary-session-access) matched 586 steps from all 35 original callbacks in [elevations](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/elevations.test.ts) and [session elevations](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/session-elevations.test.ts). The ten expected refusals left the Chord revision unchanged.

| Area | Cases | Steps | Expected refusals |
|---|---:|---:|---:|
| World role changes and picker | 4 | 32 | 0 |
| Store writes, moves, recovery and expiry | 16 | 162 | 8 |
| Session dock | 8 | 283 | 2 |
| Child list | 1 | 15 | 0 |
| Share and Locate | 6 | 94 | 0 |

The [pinned runner](../../scripts/vroom-session-grants-conformance.mjs) executes the original tests and selected Pi functions for role resolution, writes, expiry, move losses, list selection and row rendering. It supplies in-memory tables, a synthetic clock, a limited workspace host and synchronous observers. The World probe compares observed roles and enforces the upstream walk budget on V. The dock cost tests use Pi’s list selection with adapter-provided change sets. Locate uses the visible group and path in the tested fixtures. Pi’s offline test changes a SQLite deadline. V advances the test clock across a restart. The V host uses signed-in owners for person and group removal, generated IDs and real Chord commits.

The [native replay](../../hashish/testing/session_grants_test.v) checked four lookups among six listeners on both grant and withdrawal. With 25 docks attached, renewing one grant recomputed one list. An unrelated switch, membership and role change each recomputed zero. A separate wall-clock test observed the durable records directly. The earlier deadline removed its grant, while a renewed grant survived its old deadline. A crash between a cut and a sweep left no effective grant. Reopening removed the redacted reference. A stale holder could read none of the three workspace views.

The [session decisions](../../hashish/internal/contracts/session_grants.v) and [composed transitions](../../test/verification/session_grant_steps.v) passed 121 proof conditions across 21 functions with the shared workspace module. The sequence run at the session grant checkpoint passed 12,714 conditions across 1,674 functions. Both had zero counterexamples, unknowns, skips and cache hits. The counts overlap. The proofs apply to the V decisions. The native tests exercise the timer, transaction and observation code.

### Grant timings

The [raw samples](session-grant-measurements.json) cover 30 renewals and reads after five warm-ups with 25 held sessions on a shared Linux x64 host. Each renewal changed the deadline and recomputed exactly one list. The read rechecks the sign-in and stored directory. Values are milliseconds using nearest-rank percentiles.

| Operation | p50 | p95 | Maximum |
|---|---:|---:|---:|
| Renew one grant and refresh its dock | 8.052 | 12.915 | 13.460 |
| Read the updated dock | 1.376 | 3.450 | 4.298 |

Windows x64, Linux ARM64 and macOS on Intel and Apple silicon passed V type checking. The measurements and local native execution are Linux x64 only. These fixtures cover the two grant suites. Live page subscriptions, other workspace kinds, plugin-specific loss reports and approval requests have separate behavior to verify.

~~~sh
node scripts/vroom-session-grants-conformance.mjs "$PI" --check
HASHISH_SESSION_BENCH=1 v -cc gcc -cflags -pipe hashish/testing/session_grants_test.v
bash scripts/verify.sh --sequences
~~~

## Workspace invitations and source cleanup

The [invitation comparison](../../scripts/vroom-invite-links-conformance.mjs) runs 43 original Pi callbacks. The [V replay](../../hashish/testing/invite_links_test.v) matched 419 steps, 286 final records and all 13 expected account sign-outs. It checks that refused writes, invalid secrets and name prompts leave the revision unchanged. The Group replay below separately covers withdrawal of a provider and deletion of a group with a live invitation.

| Pinned file | Cases replayed | Steps | Final records |
| --- | ---: | ---: | ---: |
| [Invitations](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/invites.test.ts) | 34 of 34 | 363 | 243 |
| [Legacy link](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/invites-no-secret.test.ts) | 1 of 1 | 6 | 6 |
| [Source cleanup](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/cleanup.test.ts) | 8 of 8 runtime tests | 50 | 37 |

The Pi adapter uses pinned invitation, role and cleanup code with a small workspace tree, in-memory tables, a synthetic signer and synchronous sign-out delivery. It applies the original SQL edits for damaged groups and the legacy link to an in-memory SQLite mirror. V writes private Chord revisions and uses separate IDs and sign-ins. The replay maps IDs between the two hosts. The saved fixture contains no usable credentials. It exercises the pinned share, role, eligibility, archive preconditions, enrollment and cleanup rules. The adapter substitutes tree updates and a reload event. V closes and rebinds its directory and checks that the old raw store fails. The ninth cleanup test uses TypeScript compilation to reject three types of source. V separately rejects the person, agent and manual inputs at runtime without a revision change. It does not reproduce the TypeScript compiler check.

An independent V race produced one successful spend, seven losing completions and one new revision. A separate test advanced the clock from 199 to 200 milliseconds at the writer lock. The link expired at 200 and the role remained unchanged. A restart preserved the pending newcomer's ID. The [Linux keyring integration](../../test/integration/vault_host/invite.v) checked that a new owner sign-in could copy a link after restart, the old sign-in failed and revocation prevented another copy. Tests used an isolated temporary keyring. See [key custody and the example](plugin-testing.md#keep-invitation-secrets-outside-chord).

V and Z3 4.8.12 proved 86 conditions for ten [invitation decisions](../../hashish/internal/contracts/invite_links.v). With the [sequence checks](../../test/verification/invite_link_steps.v), Chord, identity and directory dependencies the focused run proved 353 conditions across 37 functions. Neither run had a skip, unknown, counterexample or cached answer. The totals overlap. The proofs cover decisions and modeled transitions. Native tests exercise SQLite, key custody, concurrent completions and recovery.

## Item roles and recovery

The [reference generator](../../scripts/vroom-thing-rung-conformance.mjs) runs all 24 original Pi cases. The [V resolver](../../hashish/internal/roomroles/item.v) and [replay](../../hashish/internal/roomroles/item_test.v) match the effective role, deciding party, deciding place and ordered plugin roles. Another 3,456 combinations cover three rows, each absent or assigned one of five ranks, two possible parties at the item, two opening paths and four privacy settings.

The [native tests](../../hashish/testing/item_access_test.v) exercise the [board fixture](plugin-testing.md#test-board-access-and-recovery). A child Admin received Participant on an inherited board and could not re-share it. An invitation granted access only to the board and opened the correct home path. Visibility changes, placement changes, an invalid move and a loss of authority were rechecked. A nested restore reopened the path while a separately archived sibling stayed closed. A second restart confirmed that removal persisted.

A regression test caught a V 0.5.3 conversion of a narrowed JSON boolean when assigned to a struct field. [The revoke path](../../hashish/testing/invite_cleanup.v) explicitly decodes the flag once for both authorization and deletion. A session worker can end a link during sign-in but cannot remove its pending person. The denial preserves both the revision and the sign-in. Archiving the worker’s session suspends authority in another workspace. Removing the session clears the outside grant. The owner-only removal test covers two enrollment scopes and retains the other person's rows.

The [item rules](../../hashish/internal/contracts/item_access.v), [party actions](../../hashish/internal/contracts/party_actions.v) and their [item](../../test/verification/item_access_steps.v) and [party](../../test/verification/party_action_steps.v) sequences passed 482 conditions across 53 functions with shared dependencies. V and Z3 reported zero counterexamples, unknowns, skips or cached results. The broader recovery and transport run of `scripts/verify.sh --sequences` proved 12,714 conditions in 1,674 functions with no counterexamples, unknowns, skips or cached results. These totals overlap. The proofs cover the decision functions. Replay and restart tests cover their integration with Chord, JSON and test sessions.

### Invitation timings

The shared Linux x64 runner used V 0.5.3 `396bde5` and GCC 14.2 with concurrent proof and compilation work. Five warm-ups preceded 30 samples per operation. The link pair and the board pair ran separately. Each iteration starts with 51 people. The benchmark uses a synthetic key callback and excludes native keyring latency. Percentiles use nearest rank.

| Operation | Median | p95 |
| --- | ---: | ---: |
| Check a valid link for an unnamed newcomer | 5.467 ms | 30.966 ms |
| Issue, redeem, spend and revoke a one-use link including person cleanup | 59.001 ms | 137.447 ms |
| Resolve a signed-in item role through a descendant | 8.194 ms | 18.131 ms |
| Archive and restore a branch containing the board | 36.599 ms | 80.873 ms |

[Raw timings](item-access-measurements.json) include the role read and the two archive writes. These are measurements on this test host.

From the repository root set `PI` to the pinned checkout and run the following checks.

```sh
node scripts/vroom-thing-rung-conformance.mjs "$PI" --check
node scripts/vroom-invite-links-conformance.mjs "$PI" --check
node scripts/vroom-group-views-conformance.mjs "$PI" --check
v -cc gcc hashish/internal/roomroles/item_test.v
HASHISH_LINK_BENCH=1 v -cc gcc hashish/testing/item_access_test.v
HASHISH_LINK_BENCH=1 v -cc gcc hashish/testing/invite_links_test.v
v -cc gcc run examples/vroom/item-access
v -cc gcc run examples/vroom/invitations
bash scripts/verify.sh --sequences
```

## Group management and roster recovery

The [native V replay](../../hashish/testing/group_actions_test.v) matched 508 steps from all 23 [original Group tests](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/group-object.test.ts), including 15 expected refusals. Ten English member sheets matched the grouping, labels and action flags before browser rendering. The [reference runner](../../scripts/vroom-group-views-conformance.mjs) executes the original callbacks and Pi’s admission, role and attachment code against substitute tables, identity, list and watch services. V uses authenticated test callers, a seeded workspace tree, synchronous polling and real Chord commits.

The [caller comparison](../../scripts/vroom-thing-callers-conformance.mjs) records all 11 calls in Pi’s two original tests and 48 additional calls, including eight expected refusals across the full set. The [V tests](../../hashish/testing/thing_callers_test.v) also check that stored caller keys cannot authenticate, sign-ins stay out of history and unknown source shapes are rejected.

The [access watch](../../hashish/testing/group_watch.v) followed a removed placement from See to None, then to Change after a new Admin grant. A private boundary blocked inherited access, reopening restored it, and closing it removed access again. A worker acting as its own session added and removed a manual entry without dropping the provider or Thing entry. In the large group, adding member 121 preserved all 120 existing row pointers. Pi’s weak reference test checks collection in the JavaScript adapter. V checks zero remaining subscriptions and refusal of the released handle. V garbage collection timing, browser delivery and the production Pi scheduler remain outside this comparison.

| Role evaluation | Workspaces in fixture | Distinct workspaces consulted in V | Pi test limit |
| --- | ---: | ---: | ---: |
| Another person gets access to a leaf | 46 | 0 | 2 |
| Attach to a group in one team | 46 | 3 | 4 |
| Caller joins another group | 46 | 3 | 4 |
| Target group has no placement | 11 | 0 | 0 |

Both test hosts count the distinct workspace IDs visited while resolving roles, including ancestors. V skips reevaluation when a write affects unrelated parties. These bounds exclude grant scans, Chord snapshot validation, storage I/O and list rendering. They do not measure Pi’s production cache. The [watch decisions](../../hashish/internal/contracts/group_watch.v) and [transition checks](../../test/verification/group_watch_steps.v), with group actions and workspace roles, produced 137 proved conditions in 23 functions. Every condition was resolved without a skip or cached answer. These 137 checks overlap the full recovery and transport run. The native watch tests cover independent cursors, expiry, cancellation, failed writes, restart, withdrawal of worker Admin and overflow after 128 unread changes.

The [roster comparison](../../scripts/vroom-roster-sync-conformance.mjs) runs three original tests with a substitute host. V exercises the restart scenario directly and compares four picker states, six grant decisions and three encoded source keys. The restart test preserves local membership and the group grant, suspends external membership, denies old handles and recovers access through a fresh provider snapshot. Other tests cover source replacement, withdrawal, identity reuse across scopes, rejection of stale writes and atomic group deletion. No live directory is contacted.

The [group actions](../../hashish/internal/contracts/group_actions.v) and [roster decisions](../../hashish/internal/contracts/plugin_rosters.v) are checked alongside [group transitions](../../test/verification/group_action_steps.v) and [roster transitions](../../test/verification/plugin_roster_steps.v). With the people, workspace, test identity and Chord dependencies, V and Z3 4.8.12 proved 392 conditions across 57 functions. There were no skips, unknown results, counterexamples or cached answers. These proofs cover decisions and modeled transitions. Native tests cover persistence, identity handling and presentation.

On this shared Linux x64 runner, V 0.5.3 `396bde5` and GCC 14.2 ran five warm-ups and 30 paired samples for an unchanged group of 100 members. Proofs ran concurrently. The [paired timings](group-access-measurements.json) use nearest-rank percentiles. These are shared-runner measurements. The row reuse checks do not establish a latency improvement.

| Operation | Median | p95 |
| --- | ---: | ---: |
| Poll the group, including the store read, permission check and row lookup | 9.150 ms | 15.972 ms |
| Build sorted member rows from that result | 0.767 ms | 3.996 ms |

Run from the repository root with `PI` set to the pinned local Pi checkout. The [roster example](../../examples/vroom/roster/main.v) demonstrates recovery in a separate test server.

```sh
node scripts/vroom-thing-callers-conformance.mjs "$PI" --check
v -cc gcc hashish/testing/thing_callers_test.v
node scripts/vroom-group-views-conformance.mjs "$PI" --check
node scripts/vroom-roster-sync-conformance.mjs "$PI" --check
HASHISH_GROUP_BENCH=1 v -cc gcc hashish/testing/group_actions_test.v
v -cc gcc run examples/vroom/roster
bash scripts/verify.sh --sequences
```

## People and workspace access

The [V directory](plugin-testing.md#test-people-and-workspace-access) uses a private Chord store per test server. On Linux x64 the [people replay](../../hashish/testing/people_test.v) matched all 46 steps and 67 ordered reads in [seven pinned scenarios](../../scripts/vroom-people-conformance.mjs). Five come from the Pi people suite. Two exercise setup and ownership. Pi uses an in-memory transaction and substitute IDs. V allocates UUIDv7 identities and writes to SQLite.

The [workspace replay](../../scripts/vroom-workspace-roles-conformance.mjs) runs 41 original pure tests. The [V resolver](../../hashish/internal/roomroles/resolve_test.v) matched 44 answers, including the deciding row and plugin roles. It also matched 11,664 generated walks across two levels, six choices for each of four role slots, three private boundary positions and three elevation choices. A separate comparison matched 96 group access decisions with supplied meeting facts. The V store computes its own shared-workspace visibility. The comparison excludes Pi’s live World suite.

The [Share tests](../../hashish/testing/things_test.v) compare all four tests from the pinned Things role table. Three additional orderings cover accents, compatibility forms, punctuation, supplementary characters, overlapping group and person IDs and names that fold to the same value. Six lists and five role writes matched. Presence changes the order only.

The signed-in store tests check owner promotion and removal, restart with a new sign-in, stale writes, membership withdrawal, protected provider groups, private boundaries and expiry under the writer lock. One scenario starts a rename at millisecond 199 of the test clock. The elevation ends at 200. Publication at 200 fails and both the prior name and the revision remain unchanged. Another stores a real deadline above 32 bits and checks that withdrawal restores the earlier Viewer role.

The [people](../../hashish/internal/contracts/people.v) and [workspace](../../hashish/internal/contracts/workspace_roles.v) decisions proved 78 and 48 conditions respectively. A focused run combining those contracts with Chord, test identities and the [people](../../test/verification/people_steps.v) and [workspace](../../test/verification/workspace_role_steps.v) sequences proved 319 conditions across 36 functions, with zero skips, unknowns, counterexamples or cached results. The totals overlap. The proofs cover decisions and modeled transitions. Native tests exercise the clock, JSON, database and locking code.

On the shared Linux x64 runner with V 0.5.3 `396bde5` and GCC 14.2, five warm-ups preceded 30 samples of each operation. The table uses nearest-rank percentiles. Compilation and other proofs were active during the run. These measurements describe this test host.

| Operation on 102 people | Median | p95 |
| --- | ---: | ---: |
| Read the complete directory in two pages | 11.106 ms | 35.700 ms |
| Rename a person and commit | 12.356 ms | 28.160 ms |

Reproduce the measurements with `HASHISH_PEOPLE_BENCH=1 v -cc gcc hashish/testing/people_test.v`. Run `v -cc gcc hashish/internal/roomroles/resolve_test.v`, `v -cc gcc hashish/testing/things_test.v` and `bash scripts/verify.sh --sequences` for the resolver, Share and composed verification. The fixture changes also passed V type checks for Windows x64, Linux ARM64 and both macOS architectures. Native results on those systems are tracked separately in CI.

## Live session providers

The [source comparison](../../scripts/vroom-session-providers-conformance.mjs) runs the pinned provider holding, definition check and admission function with local watchables. All four Pi references were released. The [V test](../../hashish/testing/session_providers_test.v) checks 27 catalog snapshots through the trusted test host, a signed-in reader and the session’s worker. It compares completion, ordering, names, model rows and chat offers. It also compares all 32 combinations of caller, agent scope, session visibility and workspace presence at the decision boundary. The authenticated V read endpoint here serves the session’s own agents only.

The [V catalog](../../hashish/testing/session_providers.v) reads live Chord values on demand. Tests blocked dispatch after account failure, empty rows and a withdrawn grant, even with a second account offering the same model. A changed grant after a tool ran prevented its result from entering the journal. Restart repeated the replay-safe call with the same ID. Two parallel calls then completed. The test uses scripted chat and local accounts without credentials.

On Linux x64, one run of the 27 changes with three reads each took 15,371 microseconds, including publication and assertions. This is a functional test timing. It excludes compilation and remote networks. [Provider decisions](../../hashish/internal/contracts/session_providers.v) and [four sequences](../../test/verification/session_provider_steps.v) added 33 conditions. The combined focused V and Z3 run proved 280 conditions across 47 functions with no skips, counterexamples, unknowns or cached results. The total includes the earlier model and session checks.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-session-providers-conformance.mjs "$PI_REPO" --check
.tools/v/v -cc gcc hashish/testing/session_providers_test.v
```

## Session starts

The [pinned decision runner](../../scripts/vroom-session-start-conformance.mjs) executes Pi’s session startup and machine permission functions using local Things and connector responses. In the [V harness](../../hashish/testing/session_start_test.v), all 129 matching cases checked the connector call list and actual session outcome. The comparison checks success or refusal and preserves private V errors. It does not assert identical diagnostic strings.

| Source outcome | Cases |
| --- | ---: |
| Existing folder | 24 |
| Session scratch folder | 52 |
| No location | 16 |
| Access denied | 16 |
| Missing connector on explicit choice | 6 |
| Connector failure | 15 |

On Linux x64 the 129 starts including isolated host setup and cleanup took 1,817 ms in one run. Separate native tests used a host-owned mount, replaced a directory during startup, withdrew permission, changed both grant and mount generations and retried creation without losing the original file. The [decision contracts](../../hashish/internal/contracts/session_start.v) and [three sequences](../../test/verification/session_start_steps.v) added 28 proved conditions. The combined focused run including model tools and code mode proved 247 conditions across 39 functions, with zero skips, counterexamples, unknowns or cached results. These proofs cover access, fallback and publication decisions. Filesystem operations and host callbacks are exercised by tests.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-session-start-conformance.mjs "$PI_REPO" --check
.tools/v/v -cc gcc hashish/testing/session_start_test.v
```

## Typed model worker

The [source runner](../../scripts/vroom-model-calls.mjs) extracts the five tests from Pi's [model worker suite](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/model-tools/test/worker.test.ts#L113). It executes the original worker guards, typed provider lookup, calls and file naming with local code, ownership, environment and storage adapters. The [native tests](../../hashish/internal/roommodels/model_calls_test.v) compare all 29 observations, including public results, redacted lines, saved-image metadata, denial messages and replay policy. Only the private machine folder and random prefixes vary. All three PNGs match byte for byte.

The V code interpreter runs the ten programs captured from these tests. Six complete, two fail on type mismatch and two lose their tool before submission. The successful image call exposes one reference. Reopening it produces no additional file. Restart after an unresolved intent interrupts generation and repeats an authorized classification once. Other cases cover actor, product and room changes, deleted and recreated tools, mismatched MIME types, credentials or paths in arguments, a changed provider grant, switch revocation and a meter withdrawing access.

V and Z3 proved 16 conditions for [four model decisions](../../hashish/internal/contracts/model_calls.v) and four for [three sequences](../../test/verification/model_call_steps.v). The focused run including the existing tool switches and code mode checked 26 functions and proved 157 conditions with zero skips, counterexamples or unknowns. These decision proofs exclude native file operations and callback implementations.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-tool-switches-conformance.mjs "$PI_REPO" --check
HASHISH_MODEL_CALLS_BENCH=1 .tools/v/v -cc gcc hashish/internal/roommodels/model_calls_test.v
.tools/v/v -cc gcc run examples/vroom/model-tools
```

The benchmark measures direct worker execution on Linux x64, including current SQLite permission checks. It excludes compilation, network traffic and the code session journal. The synthetic catalog has one provider and four models. Each path has one warmup and 30 timed calls. The image path saves a single pixel in an existing private directory and flushes the result. The [raw nanosecond samples](model-call-measurements.json) include both runs. CI repeats all three measurements on the native matrix.

| Linux x64 run | Operation | Median | p95 | Maximum |
| --- | --- | ---: | ---: | ---: |
| Concurrent build | Search | 0.600 ms | 2.871 ms | 2.893 ms |
| Concurrent build | Classify | 1.131 ms | 2.717 ms | 2.732 ms |
| Concurrent build | Save PNG | 6.992 ms | 59.771 ms | 60.117 ms |
| No concurrent build | Search | 1.297 ms | 3.926 ms | 4.035 ms |
| No concurrent build | Classify | 2.269 ms | 4.072 ms | 4.530 ms |
| No concurrent build | Save PNG | 10.488 ms | 28.711 ms | 42.444 ms |

## Model tool settings

Pi's model-tools plugin has four pinned test files. All 16 original tests execute with isolated adapters. The [contract runner](../../scripts/vroom-model-contract.mjs) exercises the declared members, roles and make policy through Pi's kind and rung functions. Its local remote-contract and identity adapters supply the empty interface and test actors. The four server tests exercise the original transactions on a serial in-memory table. The [V tests](../../hashish/internal/roomplugins/model_panel_test.v) compare the three declaration tests and 15 store observations with native authorization and SQLite.

The [page runner](../../scripts/vroom-model-panel-conformance.mjs) bundles the pinned React components, action hook, messages and four original page tests. The [local adapter](../../test/integration/model-panel-frame.tsx) supplies the host, basic row widgets, frame gate and test assertions. React, React DOM, scheduler and esbuild match Pi's lockfile integrity values. The page runs in Chromium with network requests blocked.

The [markup check](../../test/integration/model-panel.mjs) renders the 17 V frames at widths of 390 and 1,280 pixels with page scripts disabled. Across the two widths, 102 native controls matched the recorded order, accessible names, checked states, disabled states and refusal placement. Tab and Space operated enabled rows. This check does not cover mobile screen readers.

The [five worker tests](#typed-model-worker) also exercise the ten submitted programs. Beyond the original assertions, the V [card tests](../../hashish/internal/roommodels/model_calls_test.v) compare 20 labels and seven image list selections. Additional checks reject another session's path and a disabled tool.

V and Z3 proved 58 conditions in [three panel decisions](../../hashish/internal/contracts/model_panel.v) and four in [four sequences](../../test/verification/model_panel_steps.v). Including the earlier model worker, tool switch and code mode checks, this focused run proved 219 conditions across 33 functions, without skips, counterexamples, unknowns or cached queries.

```sh
npm ci --prefix test/integration --ignore-scripts --no-audit --no-fund
export CHROMIUM_PATH="$(command -v chromium || command -v google-chrome)"
node --disable-warning=ExperimentalWarning scripts/vroom-model-panel-conformance.mjs "$PI_REPO" --check
node --disable-warning=ExperimentalWarning scripts/vroom-tool-switches-conformance.mjs "$PI_REPO" --check
HASHISH_MODEL_PANEL_FRAMES=1 .tools/v/v -cc gcc hashish/internal/roomplugins/model_panel_test.v > "${TMPDIR:-/tmp}/model-panel.json"
node test/integration/model-panel.mjs "${TMPDIR:-/tmp}/model-panel.json"
```

## Durable Thing records

The [pinned runner](../../scripts/vroom-thing-records-conformance.mjs) executes four Pi cases using the original record methods and pending make logic. It supplies a SQLite transaction adapter, test identities and local callbacks. The [V replay](../../hashish/testing/thing_records_test.v) matched 40 operations with four additional server interruptions. Further checks cover a make that ends and starts again, a stale promotion after reload, an owner added during deletion and the same owner appearing in two rows. After five interrupted deletions only the affected owner or kind can release the waiting job.

V and Z3 proved 75 conditions for [four record decisions](../../hashish/internal/contracts/thing_records.v) and six for [four sequence models](../../test/verification/thing_record_steps.v). The [retirement proof](#things-retirement-recovery) also passed again with the owner limit raised to the server's 64-plugin capacity. The [runnable example](../../examples/vroom/thing-recovery/main.v) checks the association before and after recovery and validates that cleanup leaves no pending job.

## Overlapping calls during Things cleanup

The [pinned runner](../../scripts/vroom-thing-calls-conformance.mjs) executes 17 Pi tests for counters, watches and cleanup. It supplies cancellation and telemetry locally. The [V tests](../../hashish/testing/thing_calls_test.v) match ten call marks, five quiet checks, six tracker sizes and three cleanup rounds including two repeats. Separate checks cover two writers on one ID, cancellation, shutdown, a new process identity and a retirement that can proceed while another waits. The tracker released every ID after 10,000 calls over 1,000 targets. With 512 targets still busy, 500 additional calls left only the busy targets and their one workspace.

V and Z3 proved 47 conditions for [four decisions](../../hashish/internal/contracts/thing_calls.v) and 13 for [four sequences](../../test/verification/thing_call_steps.v). The proofs cover counts, the last writer, an intervening call, stale observations and cancellation. Thread scheduling and the shared wakeup channel are exercised in native tests.

## Secrets and vault rotation

The [server API](plugins.md#rotate-product-credentials) scopes each vault to a canonical root, product and authenticated principal. Key material and wrapped credentials stay in the OS keystore. A private SQLite file under `.hashstack` holds registration fingerprints, item IDs, handles, pending cleanup and the migration cursor. An owner can inspect the saved item list without reading value bytes. A separate live grant controls each operation.

| Evidence | What passed |
| --- | --- |
| [Pinned comparison](../../scripts/vroom-secrets-conformance.mjs) | Ten original Pi callbacks using Node crypto and framework stand-ins. Six deterministic test vectors match V in both directions, including empty and binary values. Pi also supplies 32 selection transitions, 12 vault roles, 16 owner actions, a 70-binding inventory, a 19-row migration and ten put and recovery scenarios. |
| [V replay](../../hashish/internal/roomsecrets/selection_test.v) and [lifecycle tests](../../hashish/internal/roomsecrets/vault_test.v) | Five selection and interoperability tests and twelve lifecycle tests passed on Linux x64. The two owner requests for one snapshot produced one rotation and one stale refusal. The sweep authenticated 17 committed values, moved nine, and reclaimed the abandoned source slot. A missing registration with existing items refuses initialization. |
| [Public API](../../hashish/secrets_test.v) | A denied policy leaves the host directory empty. The existing public provider sign-in regression passed separately. |
| [Native test](../../test/integration/vault-host.test.mjs) | One process stored 64 KiB and switched vaults. A new process read the source, finished the move, compared the entire result, replaced and removed the value. Observed times for the two processes together ranged from 8.76 s to 32.97 s across Linux x64 TCC development runs against an isolated Secret Service. The slowest run included competing builds. Six custody cases and competing provisioners also passed. |
| [Linked records](../../hashish/testing/thing_secrets_test.v) and [native fixture](../../test/integration/vault_host/things.v) | Two adapter tests and four existing record tests passed. The native test retained a value created during setup, removed a detached row across a Chord restart, and waited for a cleanup hook after plugin reload. In the synthetic fault suite, only the successful write, retried collision and lost reply after commit retained values. Missing, stale, uncommitted and removed bindings could not publish a usable credential. |
| [Local benchmark](../../hashish/internal/roomsecrets/vault_test.v) | With simulated native accounts, a temporary SQLite database in memory-backed storage and 70 one-byte puts, the nearest-rank p50 was 4.326 ms and p95 was 9.120 ms. This is a development measurement. Production keyring latency, slow storage and release binaries need separate measurements. |
| [Selection](../../hashish/internal/contracts/vault_selection.v), [records](../../hashish/internal/contracts/vault_records.v), [bindings](../../hashish/internal/contracts/vault_bindings.v) and [sequences](../../test/verification/vault_rotation_steps.v) | V and Z3 proved 143 obligations across 20 functions in the combined run. Individual runs covered 87 selection, 28 record and 19 binding obligations. These overlap with the combined result. No skips, counterexamples, unknowns or cached results. The proof covers decisions given the supplied facts. Runtime tests exercise storage, crypto, callback behavior and process recovery. |

Before writing the first native part the host durably records a cleanup intent. The transaction publishing an item also clears that intent and queues any previous handle. Recovery verifies the slot is unreferenced before deleting it. An interrupted cleanup can report failure after publication. Reopen and reconcile the committed binding before issuing a new put. A lost rotation reply is recoverable from the current position.

The host serializes writers with the cutover and releases the guard between pages of up to 16 values. Source and destination values are both authenticated. Replacements use the new primary, and a stale slot cannot overwrite them. Cancellation is available only before cutover. Old wrapping keys remain in native custody for previously sealed values. Copying SQLite alone cannot recover credentials on a new machine.

Both V suites and the native fixture passed Windows and macOS target checks. Native execution on those systems remains open. This comparison does not include Pi's file key export, cross-machine recovery, external vault providers, automated cleanup for every custom creation hook or the interactive settings screen. The [linked adapter](plugin-testing.md#bind-secrets-to-product-items) exercises the isolated test server. Production catalog and identity wiring remain separate. The system-keystore requirement excludes plaintext key files and automatic file fallback.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-secrets-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/internal/roomsecrets/selection_test.v
.tools/v/v -cc gcc hashish/internal/roomsecrets/vault_test.v
.tools/v/v -cc gcc hashish/secrets_test.v
.tools/v/v -cc gcc hashish/testing/thing_secrets_test.v
.tools/v/v -cc gcc hashish/testing/thing_records_test.v
bash scripts/verify.sh --sequences
```

Run the native keyring test using the isolated fixture in the [native workflow](../../.github/workflows/native.yml). Use a dedicated test account on Windows and a disposable test keychain on macOS.

## Signed page diagnostics

The [collector comparison](../../scripts/vroom-page-error-collector-conformance.mjs) and [server comparison](../../scripts/vroom-page-errors-conformance.mjs) run 17 original Pi callbacks at `24110871cb139a4a4cfb77fcec32cc6ceb147708`. The reference uses synthetic time, transport, identity records and script positions. The [V tests](../../hashish/testing/page_diagnostics_test.v) use the fixture directory, signed loopback Chord WebSocket and a synthetic browser driver. See [reporting from a page](plugin-testing.md#report-an-error-from-a-page).

| Check | Linux x86-64 result |
| --- | --- |
| Capture and batching | The [V collector](../../hashish/internal/roomplugins/page_collector.v) matched ten timed reports from seven cases. New keys wait one second. A count-only batch waits ten seconds from the previous send. The page admits 20 new keys per minute and remembers 100 sent keys. |
| Attribution | Across 98 steps, seven [store cases](../../hashish/internal/roomplugins/page_incidents.v) matched on final views, log lines and each revision. Combined scripts and single-plugin scripts grouped by mapped throw site. Raw count aliases found the same row. A plugin retained its newest 20 entries. Each row counted at most 100 distinct pages. |
| Identity and access | Three upstream facet cases covered two signed people, promotion and worker refusal. V also rechecked demotion, removal, unknown identities and the observer permission. Two connections for one person shared a 60-report window. A second person retained their allowance. The endpoint refused issued fixture tokens, bearer text and private mapping output. |
| Publication | Failed builds kept the approved digest. Only a changed plugin lost its old entries. A reentrant web change during symbol lookup invalidated the pending report. The host did not retain a raw URL query in the displayed stack. |
| Browser lifetime | The collector held an early report, grouped repeated validated exceptions, reset keys on script replacement and discarded pending work at browser close. An idle reporter stopped after sign-out without a subsequent error. The retired page refused a new identity. |
| Decisions | V and Z3 proved 65 [server checks](../../hashish/internal/contracts/page_incidents.v), 13 [sequence checks](../../test/verification/page_incident_steps.v) and 53 [collector checks](../../hashish/internal/contracts/page_collector.v). No skips, unknowns or counterexamples remained. These proofs cover decision functions. The parser, WebSocket, timers and filesystem use executable tests. |

**Local timing.** The signed report benchmark used a warm connection, one mapped frame, three warmups and 50 measured calls. Linux x86-64, V 0.5.3 `396bde5`, TCC, concurrent builds. Median 3.66 ms, 95th percentile 6.19 ms, maximum 7.60 ms. This is a development measurement with synthetic inputs. The new store, collector and signed test host passed Windows and macOS compiler checks. CI tracks native results separately.

**Limits.** The store is process-local, like Pi. Product records and durable work are separate. This fixture uses a trusted symbol lookup with the approved digest. Its browser driver supplies object handles, display text and component frames. It has no production source map loader or complete live React page integration. A case journal truncates lines to 200 UTF-16 units. The trusted snapshot retains the first message and stack. Use synthetic, pre-sanitized text. Only the local host sees the full view.

For bounded memory, the V collector keeps the last 512 object handles, caps unsent new keys at 20 across minute boundaries, and the store retains 100 raw aliases per row. It avoids splitting Unicode scalars and saturates counters at the JSON safe-integer limit. Each page needs a fresh binding after disconnect. The [collector tests](../../hashish/internal/roomplugins/page_collector_test.v) and [server boundary tests](../../hashish/internal/roomplugins/page_incidents_test.v) cover these limits and the control plugin projection.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-page-error-collector-conformance.mjs /path/to/pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-page-errors-conformance.mjs /path/to/pi --check
v -stats hashish/internal/roomplugins/page_collector_test.v
v -stats hashish/internal/roomplugins/page_incidents_test.v
HASHISH_PAGE_ERRORS_BENCH=1 v -stats hashish/testing/page_diagnostics_test.v
proof_dir=$(mktemp -d)
cp hashish/internal/contracts/page_incidents.v test/verification/page_incident_steps.v "$proof_dir/"
v verify --resource-limit 2000000 "$proof_dir"/*.v
v verify --resource-limit 2000000 hashish/internal/contracts/page_collector.v
```

## Workspace removal and recovery

The [comparison](../../scripts/vroom-workspace-removal-conformance.mjs) runs all six callbacks from Pi's `test/things/removal.test.ts` at revision `24110871cb139a4a4cfb77fcec32cc6ceb147708`. It executes Pi's cut, clear, item removal, child lookup, jobs, retry loop, watch and crash gate against in-memory tables, a synthetic access view and a controlled plugin registry. The [V tests](../../hashish/testing/workspace_removal_test.v) open a private Chord directory, use signed holders and compare the [recorded results](../../hashish/testing/testdata/pi-workspace-removal.json). Independent notification keys may finish in different orders. The comparison checks per-key counts and the sequence within a broadcast.

| Check | Linux x86-64 result |
| --- | --- |
| Revocation | A single commit removed access on held workspace and board handles. Pi refused removal. A five-workspace sweep cleared both branches before their parent and the cut root last. |
| Retry and reload | The worker retried the failed leaf after 1,000 ms, kept prior progress and sent one archive notice. Replaced hooks ran current code. An uninstalled kind received no missed notification on return. An absent maker delayed only its own deletion. |
| Crash gates | Five host interruptions during a sweep required a fresh process. Five during a notification waited for changed declarations. Rebinding the same values kept the gate closed. A reload inside a callback could not acknowledge the replacement's work. |
| Overlap | A blocked callback allowed a second workspace to finish. Holding a call across cleanup produced two notification passes and two workspace deletion passes. The moved board survived. The call table ended empty. |
| Guardrails | Revoked approval and cancellation left the job pending. Six invalid job shapes failed before dispatch, including a cycle and a reference to a live workspace. |
| Regression tests | 11 removal, 5 archive, 32 pending creation, 24 composite creation and 7 session grant tests passed. V reported zero errors, warnings or notices in these runs. |

V and Z3 proved 323 obligations in 29 functions in the focused run. The [four removal decisions](../../hashish/internal/contracts/workspace_removal.v) contributed 41 and [five sequences](../../test/verification/workspace_removal_steps.v) contributed 35. The remaining 247 cover shared archive, call tracking, interruption and retry decisions. None were skipped, disproved, cached or unknown. These proofs cover pure decisions. The tests exercise storage and plugin execution, including simulated process loss through the test host's crash and restart API.

The local benchmark used V 0.5.3 (`396bde5`), TCC, Chord and a temporary Linux filesystem during a concurrent build. Each run removed a three-level branch and delivered two no-op notification hooks per workspace. Timings exclude creation. After three warmups the 30 samples measured the following wall times.

| Phase | Median | p95 | Maximum |
| --- | ---: | ---: | ---: |
| Cut and revoke | 5.85 ms | 11.53 ms | 12.35 ms |
| Drain all jobs by stepping | 59.97 ms | 99.48 ms | 102.02 ms |

The fixture supports 128 workspaces and up to 256 edits per Chord commit. It revokes grants and removes item records at the cut, then clears retained workspace lines one per commit. Pi also defers physical removal of items and grants. The fixture stores a bounded set of outstanding parent edges and reconstructs the child index for each step. The [host guide](plugin-testing.md#recover-workspace-removal) covers automatic and held delivery. The local Windows and macOS checks compile the new suite through the V checker only. Native execution remains a CI check. This evidence covers part of 06.12.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-workspace-removal-conformance.mjs ../pi --check
HASHISH_SWEEP_BENCH=1 .tools/v/v -stats hashish/testing/workspace_removal_test.v
bash scripts/verify.sh --recovery
bash scripts/verify.sh --sequences
```

## Removed people and plugin cleanup

The [pinned comparison](../../scripts/vroom-removed-persons-conformance.mjs) runs Pi's four original removed-person tests, its job, retry loop, crash gate and registration logic with synthetic time, membership and storage. The [V tests](../../hashish/testing/removed_persons_test.v) use the private Chord directory. See [how to drive the test host](plugin-testing.md#recover-cleanup-for-removed-people).

| Check | Observed on Linux x86-64 |
| --- | --- |
| Contributions | All four cases matched. A late hook drained waiting work, each plugin ran, a replacement took effect between calls and a failed hook retried. |
| Atomic removal | A single revision removed one to three accounts and added one job. Prior sign-ins failed immediately. A cancelled removal left the account active and scheduled no work. The [invitation replay](../../hashish/testing/invite_links_test.v) matched the exact IDs as well as 419 steps and 286 final records in 43 Pi scenarios. |
| Recovery | After five simulated host crashes the same code remained paused, including through a store reload. A new contribution or a fresh process resumed the same two IDs. Late returns could not acknowledge a new reservation. Six directory reloads during delivery preserved the original batch without incrementing the crash count. |
| Failure and denial | The first nine delays matched Pi at 1, 2, 4, 8, 16, 32, 60, 60 and 60 seconds on the manual clock. A second batch completed independently. Revoked hooks and cancelled contexts could not finish a job. Active or duplicate IDs, invalid counters and malformed pause records failed before delivery. |
| Proofs | V verified 27 obligations in [two new decisions](../../hashish/internal/contracts/removed_persons.v) and 105 across [seven recovery functions](../../hashish/internal/contracts/thing_recovery.v). Formal scope includes dispatch, acknowledgement and backoff. Chord persistence and plugin callbacks are covered by runtime tests. |
| Delivery time | V 0.5.3 with TCC, three warmups and 50 samples. Reserving, calling two no-op steps and acknowledging one batch took 7.90 ms at p50, 19.83 ms at p95 and 30.95 ms maximum during concurrent builds. Account creation, removal and retries are outside the timer. |

This replay covers test-host callbacks and restart of the local directory. It uses no production identity service. Windows and macOS target checks are separate from native execution.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-removed-persons-conformance.mjs .reference/pi --check
HASHISH_SIGNOUT_BENCH=1 .tools/v/v -cc gcc hashish/testing/removed_persons_test.v
.tools/v/v verify --resource-limit 2000000 hashish/internal/contracts/removed_persons.v
.tools/v/v verify --resource-limit 2000000 hashish/internal/contracts/thing_recovery.v
```

## Things retirement recovery

[Pi's lifecycle and crash-test helper](../../scripts/vroom-thing-recovery-conformance.mjs) run against Chord's SQLite job records. The adapter controls the clock, registry changes and crash schedule. The [V replay](../../hashish/testing/thing_jobs_test.v) matched five interrupted reservations, five gate observations, 36 calls in order, nine retry delays and the attempt numbers that the hooks received. It also checks rejected and stale updates, revocation inside a call and unrelated work while one target waits. The [writer test](../../hashish/internal/durable/job_host_test.v) exits five processes during execution and one on each side of the replacement commit. The final process finds one fresh run with the original target and key.

V and Z3 proved 105 conditions for [seven decisions](../../hashish/internal/contracts/thing_recovery.v) and 33 for [six sequences](../../test/verification/thing_recovery_steps.v). The focused run included 143 existing job conditions, for 281 proved with zero disproved, unknown, skipped or cached. These cover the decision model. SQLite, process loss and callback behavior are tested separately.

Each [Linux x86-64 run](thing-recovery-measurements.json) measured 30 complete retirements with a no-op deletion hook in a running server. The final implementation includes durable commits and automatic owner lookup. Percentiles use nearest ranks.

| Local load | Median | p95 | Maximum |
| --- | ---: | ---: | ---: |
| During builds | 49.23 ms | 115.00 ms | 138.39 ms |
| After builds | 42.64 ms | 151.86 ms | 184.64 ms |

The earlier explicit-owner run at `f5c5669` measured 13.43 ms at the median and 32.84 ms at p95. The machine load and code changed, so these results cannot isolate the cost of owner discovery. Reproduce with `HASHISH_TEST_THINGS_BENCH=1 v -cc gcc hashish/testing/thing_jobs_test.v`. The [native workflow](../../.github/workflows/native.yml) records samples per runner.

## Nested V worker inputs

The [fixture tests](../../hashish/testing/facet_loader_test.v) track a nested plugin edit, changes in a shared module, additions and deletions, manifest and source changes during a build, restoration, links and per-file bounds. The [loader](../../hashish/testing/facet_loader.v) resolves reviewed implementations. The host can also bind assets and dependency directories under the trusted root. The [compiler tests](#native-module-discovery) build and apply reviewed edits. The host can [authorize local imports](plugin-testing.md#review-imported-modules) and inspect the selected modules before approval.

The [sample data](nested-worker-measurements.json) includes 30 observations per operation on Linux x64 with V 0.5.3 at `396bde5` and GCC 14.2.0. Percentiles use the nearest rank. Both tests ran on a shared development machine. These are observations for the stated inputs.

| Operation | p50 | p95 | p99 |
| --- | ---: | ---: | ---: |
| Revalidate two cached workers with eight shared nested V files | 8.559 ms | 13.041 ms | 13.170 ms |
| Apply a linked worker revision and reload its test harness | 21.468 µs | 32.537 µs | 56.152 µs |

The first measurement times `worker_scripts` after three warmups. It includes checking the filesystem and the cached registrations. Only two factories ran across all 33 calls. The [second test](../../hashish/testing/worker_edits_test.v) measures `apply_workers` and `reload_workers` on 30 consecutive revisions in one live harness, without checkout discovery. Run the two test files separately with `v -cc gcc`.

### Worker batch checks

With binary inputs and dependency tracking enabled, we timed the same two-worker case with eight shared V files before and after removing redundant scans on cache hits. Both versions check the initial inventory and rescan before returning the batch. A newly built worker still requires its own scan before publication. A test changes the first worker’s asset inside the second factory and checks that the batch fails.

| Cache hit policy | p50 | p95 | p99 |
| --- | ---: | ---: | ---: |
| Recheck every cached worker separately | 12.852 ms | 17.601 ms | 18.910 ms |
| Recheck the entire batch before release | 4.230 ms | 7.923 ms | 19.893 ms |

Each row contains 30 observations after three warmups. The [raw samples](nested-worker-measurements.json) come from separate runs on a shared Linux host. System load varied, so the two samples describe these runs only.

### Imported worker inputs

Two workers share a checkout. One imports a three-module graph with a shared dependency, a cycle and a binary asset. The other has no local imports. Each observation covers two full inventories and a cached lookup of both workers. After three warmups, each run produced 30 [samples](nested-worker-measurements.json) without rebuilding either worker.

| Run | p50 | p95 | p99 |
| --- | ---: | ---: | ---: |
| 1 | 1.907 ms | 6.856 ms | 7.979 ms |
| 2 | 13.040 ms | 79.992 ms | 100.040 ms |

Both runs used the shared Linux host during other builds. The second included simultaneous compiler, scanner and cross-target checks. Load varied substantially. These timings describe the observed runs and establish no latency guarantee. Run `.tools/v/v -cc gcc hashish/testing/facet_loader_test.v` and read `import_revalidation_ns` to repeat the measurement.

## Command shortcuts

The [pinned comparison](../../scripts/vroom-shortcut-conformance.mjs) runs 19 Pi tests from the key name, event and recording suites. The [V tests](../../hashish/internal/roomregistry/shortcuts_test.v) replay 66 names with device labels, 156 presses and 14 layered binding tables. The [host test](../../hashish/shortcut_test.v) runs a two-step command, then withdraws it. The [recording and matching decisions](../../hashish/internal/contracts/shortcut.v) and [sequences](../../test/verification/shortcut_steps.v) add 42 and two proved conditions. They cover ignored input, reserved presses and the one-second window. Parsing, focus and live callbacks rely on testing.

On Linux x64 with V 0.5.3 at `396bde5` and GCC, 14 table builds and comparisons per batch took a median 1.793 ms, p95 11.789 ms and p99 17.174 ms across [100 batches](shortcut-measurements.json) after ten warm-ups. Concurrent compilation and integration tests contributed to load. These measurements exclude authorization and input dispatch. Run `HASHISH_SHORTCUT_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomregistry/shortcuts_test.v` to repeat.

## Plugin helper and kind tests

On Linux x86-64, [five helper tests](../../hashish/testing/fixture_helpers_test.v) and [five kind tests](../../hashish/testing/kind_server_test.v) passed with V 0.5.3 (`396bde5`). The [pinned generator](../../scripts/vroom-test-helpers-conformance.mjs) executes selected functions and four ID test callbacks from Pi `24110871cb139a4a4cfb77fcec32cc6ceb147708`. Its stand-ins supply a root, a declared config registry and test values. The native server runs against a private Things directory with real roles, live Chord state and a worker factory.

| Check | Observed result |
| --- | --- |
| Identity and navigation | 16 literal helpers, 25 folder paths and 108 page addresses matched. The compiler rejected a group or raw string used as a session and a note used as a meter. |
| Configuration and calls | Five browser option combinations, nine refusal outcomes, four tool output cases, absent config and duplicate config file ownership matched. |
| References | Five Pi subscription and release traces matched. Denial of a later caller left no earlier sign-in or held object. Two callers saw the same write. A downgrade prevented a stale write and revocation during a callback withheld its result. |
| Worker and recovery | Local and inherited depths were 0 and 1. A missing ID or denied item never reached the callback. A retained read tool lost access. A factory failure preserved other workers. The failed reload preserved revision 1, the retry installed revision 2 and old references stopped. |
| Proof boundary | [Three decision functions](../../hashish/internal/contracts/fixture_helpers.v) produced 19 proved obligations with zero unknown, disproved or skipped. These cover the admission predicates, typed refusal and direct tool execution gates. Callbacks, scheduling, I/O and the browser are covered by tests. |

The [path](../../hashish/internal/roomfiles/paths_test.v), [page](../../hashish/internal/roomregistry/page_routes_test.v), [loader](../../hashish/testing/facet_loader_test.v), [command](../../hashish/testing/command_keys_test.v), [loopback](../../hashish/testing/loopback_test.v) and [fixture](../../hashish/testing/fixture_test.v) suites passed. Windows and macOS target checks covered the helper, kind and folder test sources. Native execution on those systems is tracked separately. The current synthetic [phone fixture](dashboard.md#replay-the-failure-on-a-phone) also passed the creation, five refusals, retry and focus checks in Chromium 156 and WebKit 26.5 on Linux. The physical reader checks remain open.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-test-helpers-conformance.mjs .reference/pi --check
bash scripts/check-vroom-ids.sh
.tools/v/v verify --resource-limit 2000000 hashish/internal/contracts/fixture_helpers.v
.tools/v/v -cc gcc hashish/testing/fixture_helpers_test.v
.tools/v/v -cc gcc hashish/testing/kind_server_test.v
```

## Command preferences and recovery

[Commands](../../scripts/vroom-command-keys-conformance.mjs) ran 25 callbacks from four pinned Pi suites against V on Linux x64. Six cover preference edits, five check file entries, nine use signed-in Chord objects and five check the generated key labels in Chromium. Eight additional edit sequences compare the V value with Pi after each operation. Run `node --disable-warning=ExperimentalWarning scripts/vroom-command-keys-conformance.mjs "$PI_REPO" --check` with the integration dependencies and Chromium available.

The [registry tests](../../hashish/internal/roomregistry/key_entries_test.v) exercise malformed settings, unreadable files, deletion, replacement of a trusted directory, revoked access and private arguments. [SQLite checks](../../hashish/internal/roomplugins/dashboard_keys_test.v) preserve argument objects, empty lists and hidden defaults across dashboard edits. The [map suite](../../hashish/internal/engine/map_test.v) checks the authorized projection. The [signed-in browser suite](../../test/integration/dashboard-tabs.mjs) covers focus, persistence, a concurrent save and removal.

V 0.5.3 at `396bde5` and Z3 proved 236 conditions across 17 functions in [shortcut decisions](../../hashish/internal/contracts/shortcut.v), [preference decisions](../../hashish/internal/contracts/shortcut_entries.v) and [registry policy](../../hashish/internal/contracts/plugin_registries.v), plus 415 conditions across five [tab functions](../../cmd/vroom_tabs/tabs.v). Both runs reported zero unknown, disproved, skipped or cached results. File handling, SQLite, the network and browser event delivery have runtime tests. The regenerated tabs module used 7,707 of 8,192 bytes.

| Read of three settings files | Median | p95 | p99 |
| --- | ---: | ---: | ---: |
| Unchanged | 0.037 ms | 0.254 ms | 1.006 ms |
| Changed | 0.129 ms | 1.486 ms | 2.312 ms |
| Malformed, previous keys retained | 0.127 ms | 1.055 ms | 1.918 ms |

Each Linux x64 TCC series used 10 warmups and 100 timed reads on a shared host. Timing includes two authorization checks, file probes and the second snapshot for changes. It excludes the preceding write, assertions and network transport. Changes alternate trailing whitespace so the file bytes change on each sample. Repeat with `HASHISH_KEYS_BENCH=1 .tools/v/v -cc tcc hashish/internal/roomregistry/key_entries_test.v`.

## Markdown prompts

The [source comparison](../../scripts/vroom-prompt-files-conformance.mjs) runs 54 Pi tests from five prompt modules. The [V replay](../../hashish/internal/roomplugins/prompt_files_test.v) checks 23 documents, four source lists, 56 template renders and ten command names. The [native handoff](../../hashish/prompt_files_test.v) covers a denied invocation and a user-approved turn across restart. The [contracts](../../hashish/internal/contracts/prompt_files.v) and [sequence checks](../../test/verification/prompt_file_steps.v) prove 42 and six conditions for reference boundaries, output size, slice bounds and source priority. These proofs exclude the Markdown parser and storage engine.

On Linux x64 with V 0.5.3 at `396bde5` and GCC, a batch of 56 renders and result checks took a median 0.389 ms, p95 0.839 ms and p99 1.525 ms. The [100 samples](prompt-files-measurements.json) follow ten warm-up batches. An uncached proof run was active. Run `HASHISH_PROMPT_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomplugins/prompt_files_test.v` to repeat the measurement.

## Grouped dashboard panes

The [comparison](../../scripts/vroom-pane-tree-conformance.mjs) exercises Pi’s pinned [layout tree](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/layout/tree.ts). V matched 190 transitions including one permission filter, 2,232 directional neighbour lookups, 15 parse cases and 35 pair resizing cases. The [store tests](../../hashish/internal/dashboard/pane_store_test.v) cover reopening, grant loss and recovery, hidden previews, malformed requests and damaged snapshots. The [map session test](../../hashish/internal/engine/map_test.v) checks two products, stale saves, a restricted viewer and isolation between principals.

The generator also executes all 43 original tree tests with a repeatable group ID source. It records 548 direct calls, including their inputs, expected trees and focus. The [native V replay](../../hashish/internal/dashboard/pane_cases_test.v) checks each call. A 56-way split and a close of 1,999 out of 2,000 tabs exercise pure algorithms in memory. The storage and transport limit remains 48 tabs.

The [control comparison](../../scripts/lib-pinned-pane-controls.mjs) extracts two test trees and uses Pi’s actual command registrations and callbacks with stand-ins for hooks, icons and the command registry. The [browser module tests](../../test/integration/pane-tabs.test.mjs) check 24 key bindings, 552 callback outcomes in 24 scenarios, 121 pointer locations and 35 divider examples. The interface rounds positions to basis points. The [locale comparison](../../scripts/vroom-application-translations-conformance.mjs) also runs the pinned layout catalog replacement case. The 26 message keys yield 27 text entries per language because the close label has two spacing forms.

The [signed-in browser](../../test/integration/dashboard-tabs.mjs) uses a temporary V product, an authenticated local identity, SQLite and Chromium. It checks keyboard and pointer actions, continuous attachment of product views, disposal of metric headers, chat drafts, a late read after policy withdrawal, a stale close and the loss of a committed reply. It restores the latest revision without retrying an ambiguous save. A separate [native test](../../hashish/internal/engine/product_pages_test.v) withdraws the Layout plugin on just the second product. [Tab storage tests](../../hashish/internal/dashboard/tab_store_test.v) exercise private tabs, zoom transitions, stale revisions and reopening.

The browser checks selected behavior from the TSX suites using the V host. They do not run those suites in full. Nested scopes, replacement components and browser history still need parity checks. The [phone layout](dashboard.md#grouped-tabs) uses chat, shortcuts and swipes in place of the reference chip strip. Chromium viewport checks leave physical screen-reader testing open.

The uncached recovery and transport sequence run proved 16,672 conditions across 2,437 functions, with no failures, unknown results, skips or cache hits. The run includes 366 for [tab controls](../../cmd/vroom_tabs/tabs.v), 29 for [pane access](../../hashish/internal/contracts/pane_access.v) and 13 for [tab sequences](../../test/verification/tab_steps.v). These counts overlap the focused runs. The [6,213-byte tab module](../../hashish/internal/canvas/tabs.js) compiles the same decision bodies. Floating-point divider arithmetic, tree transformations, DOM effects and persistence are tested separately.

On Linux x64, 101 browser module tests and 33 selected map and dashboard browser tests passed. The separate signed-in run checked revocation and recovery with the embedded assets. Five V suites type-checked for Windows x64, Linux Arm64 and macOS on Intel and Apple silicon. These 20 checks cover compilation types only. Native execution on those targets is tracked in CI.

On Linux x64 with V 0.5.3 at `396bde5` and GCC, [189 in-memory edits](pane-tree-measurements.json) took a median 6.064 µs, p95 29.254 µs and maximum 268.991 µs. This was one ordered replay during an uncached proof run. Timings exclude the permission filter, decoding, assertions and persistence.

```sh
node scripts/vroom-pane-tree-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc hashish/internal/dashboard/pane_tree_test.v
.tools/v/v -cc gcc hashish/internal/dashboard/pane_store_test.v
.tools/v/v -cc gcc hashish/internal/dashboard/pane_cases_test.v
.tools/v/v -cc gcc hashish/internal/dashboard/tab_store_test.v
.tools/v/v -cc gcc hashish/internal/engine/map_test.v
.tools/v/v -cc gcc run scripts/build-vroom-canvas.v --check
node --test test/integration/pane-tabs.test.mjs
npm --prefix test/integration run test:product-pages
bash scripts/verify.sh --sequences
```

## Terminal plugin isolation

The four [upstream sandbox tests](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/test/node/tui/sandbox.test.ts) passed under Node 26.5.1 on a Linux pseudo-terminal. They exercise a linked temporary root, the process permission layer, application and plugin isolation, and downloaded code. The [comparison](../../scripts/vroom-terminal-sandbox-conformance.mjs) checks the exact child bridge and flags and records ten runtime decisions. V and Z3 verified 26 [decision conditions](../../hashish/internal/contracts/tui_isolation.v) and five [sequences](../../test/verification/isolation_steps.v).

The separate [V host test](../../hashish/terminal_isolation_test.v) verifies five successful renders, denial of ten built-ins, an empty environment, invalid messages, rejection of host requests, revocation and cleanup. Each successful render launches new processes to check the version and run the plugin. With 0, 385, 4,096, 65,536 and 262,144 padding bytes, single Linux measurements were 806,860, 296,958, 227,981, 377,170 and 205,741 µs respectively. The host was running concurrent proofs. These samples include process startup and scheduling and set no latency threshold.

Run the host test with a trusted runtime installed.

```sh
HASHISH_SANDBOX_NODE="$(command -v node)" .tools/v/v -cc gcc hashish/terminal_isolation_test.v
```

## Provider SDK replay

The [generator](../../scripts/vroom-pi-providers-conformance.mjs) reads every known provider and its imported chat and classifier APIs from the pinned Pi commit. It runs Pi's synthetic chat provider and streaming JSON parser for each of 56 chat bindings under 43 names. Each binding replays a stopped answer, a tool proposal and a rejection. The [V tests](../../hashish/internal/durable/pi_events_test.v) compare every partial and completed block in order, including explicitly released status summaries and growing arguments.

The remaining provider, TypeSafe, supplies classifiers only. Eleven classifier bindings across the catalog each replay a synthetic boolean response and a rejection. In total 190 requests under 44 names check 2,486 SDK events or results. The tests validate identity, usage, stale replies, malformed counters, permissions and repeated terminal events. V and Z3 proved 39 conditions for four [decisions](../../hashish/internal/contracts/pi_events.v) and six for six [sequences](../../test/verification/pi_event_steps.v).

[One Linux run](provider-replay.json) spent 339.02 ms across the 67 replay batches with checks enabled. These measurements include the native assertions and exclude fixture generation, JSON template expansion, network calls and billing. Use `HASHISH_PI_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/pi_events_test.v`. The per-binding observations are synthetic workloads, unsuitable for ranking providers.

## SSH host authentication

The [pinned comparison](../../scripts/vroom-ssh-hosts-conformance.mjs) checks nine public key fingerprints. The [V tests](../../hashish/internal/roomssh/connection_test.v) reject malformed destinations, stale membership, different host and client keys, changed grant generations, expiry, unexpected peer output and failures. V and Z3 proved ten obligations across three [decisions](../../hashish/internal/contracts/ssh_access.v) and six more across five [sequences](../../test/verification/ssh_steps.v). OpenSSH implements the authentication protocol.

One [Linux loopback run](../../test/integration/ssh-host.mjs) took 153.866 ms for the first login, 148.800 ms after restarting the same host and 53.563 ms to refuse a new server key. The server recorded three connections and two authenticated sessions. Times include process startup and the readiness command where applicable. They exclude setup and server restarts. A single local run cannot predict remote latency.

```sh
.tools/v/v -cc gcc -o bin/ssh-host test/integration/ssh_host
node test/integration/ssh-host.mjs
```

## Workspace page tests

The [pinned runner](../../scripts/vroom-page-stand-ins-conformance.mjs) executes Pi’s `pageWorld` and `storeWrites` with a synthetic Things adapter. The [native V suite](../../hashish/testing/page_world_test.v) matches [six sign-ins and three rejected guest outcomes](../../hashish/testing/testdata/pi-page-world.json), 38 store calls and 12 paths. It checks the difference between an explicit denial and removal of a role override. Additional checks cover an owner ID returned for a new person, setup errors, a changed workspace result, cancellation, unsafe routes, private frame data and teardown. The [reference browser](../../test/integration/world-reference.mjs) runs the original Pi attribute test and adds a detached subtree and a new document.

The [V browser case](../../test/integration/browser_sessions/world.v) runs a desktop editor, touch editor, desktop guest and touch guest in separate sessions. For each session V verifies the current principal, the browser's pointer type from a trusted event, two workspace routes, nine Chord frames, seven holds and three attribute snapshots. After revocation each client must refuse frame reads, attribute reads and navigation before dispatch to the driver.

| Engine on Linux x64 | Sessions | Navigations | Frames | Holds | Attribute snapshots | Refusals |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Chromium 156.0.8078.79 | 4 | 8 | 36 | 28 | 12 | 12 |
| WebKit 26.5 | 4 | 8 | 36 | 28 | 12 | 12 |
| Firefox 153.0 | 4 | 8 | 36 | 28 | 12 | 12 |

All twelve contexts closed with no external requests. The [adapter](../../test/integration/browser-sessions.mjs) uses portable Playwright events and WebSocket interception for the workspace tests. Firefox uses a 390 × 844 touch viewport without mobile layout emulation. The other engines use mobile emulation for touch. Identity, sockets and the Things store are local test fixtures. Production identity and physical accessibility tests remain open.

V and Z3 proved 51 [decision conditions](../../hashish/internal/contracts/page_world.v) and six [sequence conditions](../../test/verification/page_world_steps.v), with zero skipped, unknown or cached. These cover sign-in, role selection, navigation limits and attribute bounds. Browser and native tests check the actual interfaces. Thirty batches of 100 UTF-8 probe paths took a median 334.08 µs and nearest-rank p95 of 3342.66 µs per batch on shared Linux x86-64. Times include path assertions and exclude navigation.

```sh
CHROMIUM_PATH=/usr/bin/chromium node --disable-warning=ExperimentalWarning scripts/vroom-page-stand-ins-conformance.mjs "$PI_REPO" --check
.tools/v/v -cc gcc hashish/testing/page_world_test.v
.tools/v/v -cc gcc -o bin/browser-sessions test/integration/browser_sessions
CHROMIUM_PATH=/usr/bin/chromium node test/integration/browser-sessions.mjs bin/browser-sessions --world
node test/integration/browser-sessions.mjs bin/browser-sessions --world webkit
node test/integration/browser-sessions.mjs bin/browser-sessions --world firefox
```

## Page window events

The [comparison](../../scripts/vroom-page-window-conformance.mjs) runs all 11 callbacks in Pi's `stand-in-window.test.tsx` against the pinned window, history and collection helpers with jsdom 31.0.1. The isolated host provides a two-event click and a synthetic origin. The original checks include weak reference collection, duplicate signal bridges, window listeners, capture and navigation. The [V replay](../../hashish/testing/page_window_test.v) compares 12 pointer sequences, five signal lifetimes and four element sizes. It tests listener replacement during nested dispatch, shared cancellation, failed callbacks and close during dispatch. The [history suite](../../hashish/testing/page_stand_ins_test.v) covers 50 events across 28 navigation steps.

Linux ran eight window tests and three existing stand-in tests. V and Z3 proved 28 conditions across two [decision functions](../../hashish/internal/contracts/page_window.v). Verification covers admission and capture changes. The [V fixture](plugin-testing.md#test-pointer-capture-and-cancellation) checks explicit reference removal. Only Pi's tests observe garbage collection. The V host receives selector matches, represents an element, document and window path, and propagates callback errors to its caller. Full browser layout, arbitrary ancestor chains and live component loading remain separate under 06.12.

```sh
npm ci --prefix test/integration --ignore-scripts --no-audit --no-fund
node --disable-warning=ExperimentalWarning scripts/vroom-page-window-conformance.mjs "$PI_REPO" --check
v hashish/testing/page_window_test.v
v hashish/testing/page_stand_ins_test.v
v verify --resource-limit 2000000 hashish/internal/contracts/page_window.v
```

## Caret editing

The [source runner](../../scripts/vroom-page-stand-ins-conformance.mjs) executes Pi’s `insertText`, all four original tests and the mentions typing helper in a [blank Chromium document](../../test/integration/insert-text-reference.mjs). The browser permits no network requests. The [V editor tests](../../hashish/testing/page_edit_test.v) match [17 attempts](../../hashish/testing/testdata/pi-insert-text.json), with 14 successful edits, one prevented edit and two missing or misplaced caret refusals. They compare 29 input events, child contents, boundaries and the final caret. Additional cases check Japanese, a combining mark, emoji, newlines and replacing a selection across a chip. The mentions helper covers focusing and typing. Suggestion lists and recipient permissions require separate tests.

V and Z3 proved 56 [edit conditions](../../hashish/internal/contracts/page_edit.v) and 24 [sequence conditions](../../test/verification/page_edit_steps.v) without skips, unknowns or cached results. The proofs cover bounds and dispatch decisions. Chromium and native V tests check UTF-16 conversion and selection changes.

Thirty batches after warmup on shared Linux x86-64 took a median 171.66 µs and nearest-rank p95 of 1317.44 µs per 17-edit V replay, including document creation and checks. The timing excludes browser startup and reference generation.

With Playwright installed under `test/integration`, use the following command to rerun the DOM comparison. Without a browser path or the CI browser flag, `--check` validates the edit source pin and fixture count only. Generating the trace always requires a browser.

```sh
CHROMIUM_PATH=/usr/bin/chromium node --disable-warning=ExperimentalWarning scripts/vroom-page-stand-ins-conformance.mjs "$PI_REPO" --check
```

## Responsive page queries

The [pinned runner](../../scripts/vroom-page-stand-ins-conformance.mjs) uses Pi's media lists and runs its narrow viewport hook with a local subscription adapter. The [native tests](../../hashish/testing/page_media_test.v) compare 420 answers across ten views, 25 subscription steps, 15 listener events and three notifications on a shared query. Crossing 48rem changes the layout at exactly 768 pixels. Separate hosts keep their own viewport. Tests also remove listeners from inside callbacks, release the backing arrays at teardown and register a fresh listener on an existing list.

V and Z3 proved 65 conditions in [three decisions](../../hashish/internal/contracts/page_media.v) and six more across [three sequences](../../test/verification/page_media_steps.v), with no skips or cached results. The proofs cover comparison outcomes, subscription bounds and notification selection. The V parser, callback execution and list cleanup use runtime tests.

[Thirty rounds](page-media-measurements.json) on Linux x86-64 with GCC 14.2 and V 0.5.3 (396bde5) measured a median of 4.747 ms and a nearest-rank p95 of 11.295 ms per 420 answers under concurrent compiler and proof load. Each round updated ten viewports and evaluated the same 42 query handles. The handles were created before timing. Reproduce with `v -cc gcc hashish/testing/page_media_test.v`.

## Signed-in browser sessions

[Pi comparisons](../../scripts/vroom-browser-sessions-conformance.mjs) cover two viewport and input sequences and 12 histories of warnings, errors and exceptions. The [V tests](../../hashish/testing/browser_test.v) check command identity, stale replies, cancellation during a call, rejected input, interrupted startup and cleanup retry. V and Z3 proved 13 conditions across four [decisions](../../hashish/internal/contracts/browser_session.v) and five more across five [sequences](../../test/verification/browser_steps.v). Context creation, isolation and browser behavior use runtime tests.

The [live adapter](../../test/integration/browser-sessions.mjs) refused an unauthenticated request and ran three signed-in contexts in Chromium 156.0.8078.79 on Linux x86-64. It checked desktop and touch viewport dimensions, light and dark themes, trusted input, navigation, history, reload, errors, screenshots and independent drafts. It verified disposal of all three contexts. A phone viewport emulates touch in Chromium.

The expanded [controls suite](../../hashish/testing/browser_controls_test.v) compares eight gestures, 16 layout states, four resizes, four histories and pagehide warnings with Pi. Four plugin test files supply 31 key pairs and four targets for tap, press and hover. The tests also cover malformed replies, failed release, bounded input, expired handles and focus. A focused uncached run proved 89 conditions in [control decisions](../../hashish/internal/contracts/browser_controls.v), 22 in [control sequences](../../test/verification/browser_control_steps.v) and 13 in the existing session decisions. Browser I/O, DOM behavior and the Playwright adapter use runtime assertions.

[Ten consecutive runs](browser-control-measurements.json) passed on Linux x86-64 with V 0.5.3 (396bde5) and Chromium 156.0.8078.79. Each run exercised 130 adapter calls and checked four screenshots and disposal of three signed-in contexts. Across 1,300 calls, there were zero off-origin requests. Median total adapter time was 11.52 s per run. The nearest-rank p95 was 15.68 s, the maximum at ten runs. The [earlier 43-call run](browser-measurements.json) covered a smaller workload.

| Adapter action | Samples | Median (ms) | p95 (ms) |
| --- | ---: | ---: | ---: |
| Read element | 30 | 9.13 | 50.09 |
| Inspect accessibility tree | 20 | 19.91 | 36.02 |
| Move mouse | 100 | 15.50 | 51.96 |
| Move touch point | 200 | 19.99 | 48.52 |
| Read history | 30 | 3.54 | 22.20 |
| Capture screenshot | 40 | 94.51 | 400.20 |

Measurements include context creation, browser work and concurrent compiler load. They exclude Chromium launch, V work and communication between the driver and adapter. The touch and accessibility checks use Chromium emulation and tree inspection. [Real phone checks](dashboard.md#mobile-screen-reader) remain open. Repeat with the integration dependencies and a local Chrome or Chromium binary.

```sh
.tools/v/v -cc gcc -o bin/browser-sessions test/integration/browser_sessions
CHROMIUM_PATH=/usr/bin/chromium node test/integration/browser-sessions.mjs
```

## Page isolation and disposal

On Linux x86-64 with Chromium 156.0.8078.79 the [driver replay](../../scripts/vroom-browser-probes-conformance.mjs) ran all six original browser callbacks and three context callbacks from Pi. All nine passed. The run disposed of 12 contexts, saved one screenshot and made no external requests.

- Two simultaneous pages at the same loopback origin kept local storage, session storage and cookies separate.
- The input kept focus and the page stayed visible with another tab of its context in front.
- Chromium refused to create a target in a disposed context while a fresh page continued to work.

The [V manager](../../hashish/testing/browser_pages.v) routes independent live pages over a serial driver stream. The [tests](../../hashish/testing/browser_test.v) exercise stale handles, failed starts, error isolation, the 32-page and 4,096-handle limits, cleanup retries and shutdown through a copied handle during a pending read. All 21 tests passed across the browser, controls and pixel suites on Linux. V and Z3 proved 14 conditions across the two [page handle decisions](../../hashish/internal/contracts/browser_pages.v). These tests use the Playwright process launcher. Chromium process death, startup cancellation and profile cleanup are separate from disposing of a page.

## Browser process recovery

The [pinned process tests](../../scripts/lib-pinned-browser-process.mjs) add eight cases to the nine page and driver callbacks above. The [V controller](../../hashish/testing/browser_process.v) decides when to reuse, replace, stop and clean up a browser generation. A [local adapter](../../test/integration/browser-lifetime.mjs) owns the OS child and private temporary directory. Only lifecycle observations and instructions cross its pipe to V. No credentials or browsing history are involved.

All eight original process assertions passed on Linux x86-64 with Chromium 156.0.8078.79, Node 24.22.3 and V 0.5.3 (396bde5). Each row records one development run including the child test process, launch, teardown and intentional grace periods. These times are unsuitable for estimating page load latency.

| Case | Elapsed (ms) |
| --- | ---: |
| Reuse a process for three pages, kill it, reject the interrupted call and restart | 18,350 |
| Wait for a matching profile user and leave both bystanders alive | 12,562 |
| Close a standalone browser with its last page, twice | 11,971 |
| Cancel startup at test end and refuse a later start | 2,112 |
| Notice an early exit before a browser answers | 1,939 |
| Stop a stalled launch and let the script exit naturally | 1,753 |
| Confirm the configured executable stops answering after termination | 2,199 |
| Recover from a frozen browser and remove its profile | 19,079 |

The comparison runs the upstream callbacks and child scripts with V policy and local I/O. An isolated Node process substitutes for the two silent executables. The host keeps the Chromium sandbox enabled and limits process signals to its own children. On Unix, profile discovery only informs the wait. On Windows, the upstream bystander check is skipped. A browser gets five seconds to close gracefully, followed by five seconds after termination before forced shutdown. A canceled start skips the first interval.

The [V tests](../../hashish/testing/browser_process_test.v) also cover stale events following a restart, failed cleanup, profile substitution, clock regression and the signal deadlines. V and Z3 proved 65 conditions across four [lifecycle decisions](../../hashish/internal/contracts/browser_process.v). Runtime tests cover the host, process signals, directory removal and the browser connection. Run the [signed-in browser comparison](plugin-testing.md#drive-signed-in-browser-sessions) to include all three groups.

## Browser pixel comparisons

The [signed-in V test](../../test/integration/browser_sessions/visual.v) inspected four PNGs across three isolated contexts on Linux x86-64 with Chromium 156.0.8078.79. Each context closed and no requests left the loopback service.

| Observation | Region | Changed pixels | Largest channel difference |
| --- | ---: | ---: | ---: |
| Desktop tile before and during a drag | 112 × 16 | 1,792 | 226 |
| Margin beside the tile during the drag | 40 × 16 | 0 | 0 |
| Dark tile on a phone viewport and after resizing a desktop viewport | 112 × 16 | 0 | 0 |

Four V 0.5.3 (396bde5, TCC) development runs took 2,733.052, 997.668, 961.692 and 1,574.231 ms to read, decode and compare the four images, excluding Chromium capture. The fixture checks solid fills at device scale one. It excludes text rasterization, other engines and physical phone rendering.

The [V tests](../../hashish/testing/browser_pixels_test.v) exercise all 65,536 byte pairs, alpha, region edges, explicit tolerance, changed-pixel limits, malformed images and private file reads. V and Z3 proved all 57 conditions for the three [region, channel and budget decisions](../../hashish/internal/contracts/browser_pixels.v). The decoder, file operations and actual rendered colors use runtime checks.

Run the signed-in browser commands above for the live test. See [compare rendered pixels](plugin-testing.md#compare-rendered-pixels) for the host API.

## Private port previews

The [comparison](../../scripts/vroom-private-ports-conformance.mjs) uses the pinned owner rule, schema bounds and test carrier for 30 steps across five routes. It normalizes carrier-specific addresses and preserves route identity across edits. [Native tests](../../hashish/internal/roomports/forwards_test.v) check real loopback I/O, closed and stale links, revocation during reads, invalid headers and shutdown. The public API has a [separate embedding test](../../hashish/ports_test.v).

V and Z3 proved 22 obligations for four [production decisions](../../hashish/internal/contracts/private_ports.v) and seven for six [sequence models](../../test/verification/port_steps.v). They cover owner admission, replacement, response limits and delivery after permission changes. The host supplies authenticated identities and a current grant. Socket, mutex and parser behavior require runtime tests.

On Linux x86-64, one open, list, in-memory read and close took 6.72 µs at p50, 14.08 µs at p95 and 99.03 µs at maximum. The [30 samples](port-measurements.json) follow three warmups under build load and exclude the live network path. Run `HASHISH_PORT_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomports/forwards_test.v`.

## Remote source selection

The [pinned runner](../../scripts/vroom-remote-sources-conformance.mjs) checks 51 requests including 28 accepted candidates. [Native tests](../../hashish/internal/roomplugins/remote_sources_test.v) replay the metadata and check the selected pin in the installed planner. [Nine loopback cases](../../test/integration/remote-sources.mjs) run real Git and npm clients against temporary fixtures. The tests include missing permissions before dispatch, two inaccessible sources, a branch and a peeled tag.

V and Z3 proved 86 conditions across five [decisions](../../hashish/internal/contracts/source_resolution.v) and seven across six [sequence models](../../test/verification/resolution_steps.v). The proofs cover admission, output limits, selection and release. Tests cover parsing, process handling and the external clients.

On Linux x86-64 with V 0.5.3 at 396bde5 and GCC 14.2.0, selection from 64 in-memory offers took 1.073 ms at p50, 3.485 ms at p95 and 4.181 ms at maximum. The [30 observations](remote-source-measurements.json) follow three warmups under concurrent build load. These include both permission checks and exclude external process and network time. Run `HASHISH_REMOTE_SOURCE_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomplugins/remote_sources_test.v` to repeat.

## Case waits

The [pinned runner](../../scripts/vroom-case-waits-conformance.mjs) executes Pi's case hooks with explicit test contexts, Chord parent signals, page error reporters, warning recorder and asynchronous wait functions. The [native tests](../../hashish/testing/waits_test.v) compare eight case lifecycles, twelve page scenarios, sixteen warning inputs and five probe histories against [41 saved outcomes](../../hashish/testing/testdata/pi-case-waits.json). The page callbacks are synthetic. The comparison covers string diagnostics and cancellation, without a DOM or browser driver.

The same runner executes Pi’s `callSite`, `sourceLine` and `nameWaits` with a fixed file table, controlled call stacks and synthetic polling. The [V replay](../../hashish/testing/wait_sites_test.v) checks [fourteen locations and six hook outcomes](../../hashish/testing/testdata/pi-wait-sites.json) including cancellation at ordinary teardown, timeout, failure before and during a wait, settlement and late registration. It compares the public message, ordered report, start, stop and source lookup. The [native hooks](../../test/integration/case_hooks/hooks_test.v) run in V’s own test framework. The [browser test](../../hashish/testing/browser_controls_test.v) ends a case inside the predicate and checks that the obsolete snapshot cannot succeed or leak private text.

The [caller and hook rules](../../hashish/internal/contracts/case_sites.v) and [sequence checks](../../test/verification/case_site_steps.v) proved 32 conditions in 11 functions. They cover frame admission, caller depth, the three-location limit, excerpt bounds, hook reuse and exclusion during cleanup.

The [compiler integration](../../test/integration/case_trace/wait_trace_test.v) checks locations from nested package calls against [Pi’s formatter](../../hashish/testing/testdata/pi-wait-trace.json). It compares the three locations in order on the calling thread and two workers, including their exact line numbers. It also checks cooperative cancellation, a browser predicate interrupted by teardown and explicit overrides. Automatic capture uses V's `-d callstack` flag. [Caller labels](plugin-testing.md#use-v-test-hooks-and-caller-locations) remain available in a standard build through explicit locations. The timing below covers formatting with explicit frames.

On a shared Linux x86-64 host with V 0.5.3 and GCC, a batch of the fourteen caller descriptions took 100.46 µs at the median and 696.21 µs at p95. These are nearest-rank values over 30 rounds after three warmups. Each batch includes public source callbacks and assertions. It excludes file access, browser traffic and timer delays.

Additional V tests race page failure, settlement and case end for the same ticket. They exercise same-name concurrent cases, cleanup failure, parent context values, late registration, malformed input, public error labels and capacity. The [worker test](../../hashish/testing/fixture_test.v) uses the same case timer while two requests join one restart. It checks one recorded result and a replay with the same call ID.

V and Z3 proved 93 obligations in eight [decision functions](../../hashish/internal/contracts/case_waits.v) and 19 in eight [sequence models](../../test/verification/wait_steps.v). The models cover late admission, duplicate settlement, reporting, cancellation, sibling ownership, page registration, crash handling and warnings. Mutex scheduling, context propagation, timing and callback behavior require native tests.

[Linux x86-64 samples](case-wait-measurements.json) use V 0.5.3 at 396bde5 and GCC 14.2.0. Each sample registers 32 page waits, settles or cancels them and drains one case. The timeout path exercises cancellation directly without sleeping. Two runs each use three warmups and 30 measured rounds per path. Other verification jobs ran concurrently. The slowest batch was 12.65 ms. Browser latency requires separate measurements.

| Path | First p50 µs | First p95 µs | Repeat p50 µs | Repeat p95 µs |
|---|---:|---:|---:|---:|
| Settle each wait | 175.897 | 729.977 | 188.341 | 327.606 |
| Cancel at timeout | 211.383 | 650.529 | 189.442 | 967.983 |
| Cancel on page crash | 148.933 | 263.046 | 202.953 | 688.525 |

Reproduce the comparison and nearest-rank measurements from the repository root.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-case-waits-conformance.mjs ../pi --check
HASHISH_TEST_WAITS_BENCH=1 .tools/v/v -cc gcc hashish/testing/waits_test.v
HASHISH_TEST_SITES_BENCH=1 .tools/v/v -cc gcc hashish/testing/wait_sites_test.v
.tools/v/v -cc gcc hashish/testing/wait_trace_test.v
.tools/v/v -d callstack -cc gcc test/integration/case_trace/wait_trace_test.v
.tools/v/v -cc gcc test/integration/case_hooks/hooks_test.v
```

## Chord test server streams

The [socket tests](../../hashish/testing/loopback_streams_test.v) match 18 steps and six server pushes from [Pi's pinned Hold and event queue](../../scripts/vroom-link-conformance.mjs). The live tests also read an unsolicited state change on an idle WebSocket and check that one event reaches two bindings on one connection with a single acknowledgement. Of 35 events offered without acknowledgements on one connection, 32 reached the wire queue and three were counted as dropped. Releasing one state credit delivered the latest value after 52 stalled writes.

The [Linux x86-64 samples](chord-stream-measurements.json) measure a local write or emit through the end of the authenticated client's `updates()` call, including a ping and acknowledgement traffic. Each path had one warmup and 30 observations on the same connection. Native compilation and verification ran concurrently. These are local timings and exclude network latency outside this machine.

| Delivery | First p50 µs | First p95 µs | Repeat p50 µs | Repeat p95 µs |
|---|---:|---:|---:|---:|
| Followed value | 142.530 | 402.969 | 246.670 | 4515.683 |
| Event | 129.385 | 839.944 | 233.003 | 4334.278 |

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-link-conformance.mjs ../pi --check
HASHISH_TEST_STREAMS_BENCH=1 .tools/v/v -cc gcc hashish/testing/loopback_streams_test.v
```

## Live plugin replacement

The [pinned comparison](../../scripts/vroom-hot-swap-conformance.mjs) runs Pi's probe with synthetic directories, host results, page and collector readings. It matched 19 control cases, 28 completed updates and 10 stops. All nine expected observations of deliberately retained versions were present. The [native V tests](../../hashish/testing/hot_swap_test.v) use Boehm weak references. The probe requires the current instance to be alive and checks that older instances disappear after the handover interval. It detects a missing live version even if the driver reports success.

The [linked runner](../../hashish/testing/hot_swap_linked.v) kept a signed Chord client, a Durable worker and a mounted page open through four updates. The table shows what the command, worker prompt and rendered page returned. Each update offered the same new version on all three hosts.

| Event | Server | Worker | Page |
| --- | --- | --- | --- |
| Initial load | 0 | 0 | 0 |
| Server rejected version 1 | 0 | 1 | 1 |
| Worker rejected version 2 | 2 | 1 | 2 |
| Page rejected version 3 | 3 | 3 | 2 |
| All accepted version 4 | 4 | 4 | 4 |

The same runner tested the [44 bundled manifest layouts](../../hashish/internal/roomplugins/catalog.json) with a linked command for each of 39 server facets, a prompt section for each of 29 worker facets and a rendered component for each of 41 web facets. These controls test replacement, grants and object lifetimes. A separate replay is needed to verify each plugin's business actions. The single-plugin updates share a signed session and exercise every plugin twice. Pi's own standalone cases start a fresh session per plugin.

| Mode | Updates | Visits | Unexpected setup failures | Retained past handover |
| --- | ---: | ---: | ---: | ---: |
| Together | 3 | 4 | 0 | 0 |
| Idle | 3 | 1 | 0 | 0 |
| One plugin at a time | 88 | 89 | 0 | 0 |

In the last mode each visit checks the complete page and worker sections. A new model turn is needed only at startup and after worker updates. Server commands run at startup and on each change to that command. Together these use 59 model turns and 208 signed requests including principal lookups, within the fixture limits of 64 and 256.

[Linux job 164890437974](https://github.com/HashWarlock/hashish/actions/runs/53245500502/job/164890437974) reported that the first context server survived retirement. [Job 164919903392](https://github.com/HashWarlock/hashish/actions/runs/53254741124/job/164919903392) reported the same for the context and files servers. The [command slot](../../hashish/testing/server_edits.v) now takes the handler under its lock and detaches both callbacks from the retired edition after its last call drains. The final disposer runs cleanup outside the lock. Failed cleanup cannot invoke that callback again. The [regression](../../hashish/testing/hot_swap_test.v) keeps the retired record reachable to check callback removal, including during failed cleanup and across restart.

Three local GCC baseline runs passed. With callback cleanup alone, the harness server's first generation survived retirement in one of five TinyCC runs. The [linked probe](../../hashish/testing/hot_swap_linked.v) now runs each signed command on a [separate stack](../../hashish/testing/loopback_calls.v) and joins it before continuing. This isolates temporary references from long-lived socket threads during conservative garbage collection. The client, actor, server, active instances and five-second retirement rule are unchanged. Other test clients retain ordinary command dispatch.

With command isolation alone, two of ten TinyCC runs retained the initial page group in the idle lane. The [page root](../../hashish/internal/roomplugins/page_surface.v) now preallocates the working set, clears retired slots before reusing storage and drops temporary references once publication finishes. All 12 subsequent TinyCC runs passed in pairs on Linux x64. Each run exercised 109 facets, 94 updates, 19 Pi cases and all nine deliberate retentions. The [page tests](../../hashish/internal/roomplugins/page_surface_test.v) and [form regressions](../../hashish/internal/roomplugins/page_forms_test.v) passed eight tests. In 100 samples of a 24-component page during other builds, the median and p95 were 0.124 ms and 3.531 ms for a stable refresh and 0.290 ms and 5.405 ms when changing one component. These are local development measurements. Native CI confirmation remains open.

[Windows job 164875301001](https://github.com/HashWarlock/hashish/actions/runs/53240781998/job/164875301001) reported one failure in 618 V test files. The compiled replacement used `Mutex.try_lock`, which always returns false on this V compiler's default Windows target. The [server update](../../hashish/testing/server_edits.v) now locks the loader before the server, matching worker updates. It rechecks closure, approval expiry and revision before publication. The regression requires revision two on the restored grant. All three compiler tests and nine replacement tests passed on Linux. Both Windows and macOS target checks passed. The native Windows rerun is tracked separately in CI.

The [Billing test](../../hashish/testing/facet_compiler_test.v) compiles and runs separate V server and worker processes. The server continued to return `Hold for review` after the worker changed and after the host revoked approval during server startup. A reviewed replacement returned `Cleared for release`. Restart preserved revision 2 and the new result. The old token failed and a fresh sign-in succeeded.

V and Z3 proved 43 conditions across [six replacement functions](../../hashish/internal/contracts/hot_swap.v) and 44 across [four compiler functions](../../hashish/internal/contracts/facet_compiler.v), with no skipped functions or unknown results. The [native adapter](../../hashish/internal/nativeprocess/lifetime.c.v) owns weak handle creation. Collection, thread scheduling and external callbacks are runtime checks. The measurements cover Linux with a native V page root. They do not include browser heap paths, third-party deployments or physical phone observations.

~~~sh
node --disable-warning=ExperimentalWarning scripts/vroom-plugin-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-hot-swap-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/testing/hot_swap_test.v
.tools/v/v -cc gcc hashish/testing/facet_compiler_test.v
.tools/v/v verify --resource-limit 2000000 hashish/internal/contracts/hot_swap.v
.tools/v/v verify --resource-limit 2000000 hashish/internal/contracts/facet_compiler.v
~~~

## Live page sources

The [Pi comparison](../../scripts/vroom-page-sources-conformance.mjs) and [native tests](../../hashish/testing/page_sources_test.v) matched 15 changes across three observer traces. The checks include an equal value with reordered fields, a listener detaching another during delivery, a new listener after unobserved changes, exact replacement and splice operations, and sorting by hidden state, name and ID.

The same run matched 36 ordered windows across a whole list and page sizes 1, 2 and 4. The V host used a signed loopback connection. It rejected a different person, a worker, extra parameters, invalid rows, a closed source and a stale grant. A fresh subscription saw the current rows. V and Z3 proved 20 conditions across the [grant and page size functions](../../hashish/internal/contracts/page_sources.v) with no skips, unknown results or cache hits.

Pi used synthetic contract registration, observers and full snapshot reads of its ordered window. These checks do not cover arbitrary component mounting, network pagination or production identity federation. [06.12](acceptance.md#06-plugin-lifecycle-and-toolkit) remains open.

~~~sh
node --disable-warning=ExperimentalWarning scripts/vroom-page-sources-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/testing/page_sources_test.v
.tools/v/v verify --resource-limit 2000000 hashish/internal/contracts/page_sources.v
~~~

## Page frame recording

The [reference runner](../../scripts/vroom-page-frames-conformance.mjs) executes the pinned page stand-in and the browser recorder with an in-memory WebSocket substitute. The [V tests](../../hashish/testing/frames_test.v) match all 58 snapshots across six traces, including zero, negative, oversized and partial releases. They check the exact forwarded bytes, queue order and visible holds at each step. No browser or network connection is required.

Of 85 [Chord fixtures](../../hashish/internal/chord/testdata/pi-link.json), 84 yield the same summary. In fixture 57 (zero-based), the first field of a traced hold is a trace length. Pi's page helper reads it as the hold ID, then includes telemetry and binary data in the contract name. The [V recorder](../../hashish/testing/frames.v) reports `other` for that envelope. The full Chord decoder independently identifies `app.notes`. This difference affects only test observations. Forwarding preserves the original packet.

Native cases also check truncated fields, the maximum safe integer, queue quotas, caller buffer reuse, delivery through a Chord memory link and a failure after one successful send. V and Z3 proved 72 conditions for the [four decisions](../../hashish/internal/contracts/frame_gate.v) and ten more for [six sequences](../../test/verification/frame_steps.v). These cover admission, ordering, prefix length, failed delivery, retry and disclosure. The byte parser and the underlying send callback are tested separately.

[Linux x86-64 samples](frame-gate-measurements.json) time 64 hold messages and an in-memory receiver. Each run uses three warmups and 30 measured batches per path. Partial delivery releases 16 messages, then 48. Other verification jobs ran concurrently. The slowest batch took 14.82 ms.

| Path | First p50 µs | First p95 µs | Repeat p50 µs | Repeat p95 µs |
|---|---:|---:|---:|---:|
| Send directly | 43.984 | 65.966 | 43.476 | 62.957 |
| Hold and release all | 117.754 | 915.749 | 81.690 | 169.436 |
| Release in two groups | 125.315 | 697.189 | 86.214 | 257.650 |

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-page-frames-conformance.mjs ../pi --check
HASHISH_TEST_FRAMES_BENCH=1 .tools/v/v -cc gcc hashish/testing/frames_test.v
```

## Folder dependency updates

The [reference runner](../../scripts/vroom-folder-installs-conformance.mjs) executes the pinned Roam acceptance code and Chord grouping on synthetic files. The [V tests](../../hashish/internal/roomplugins/folder_installs_test.v) replay the same 57 cases through the native folder host and compare the next action and the resolved version, including absence. All matched, including eight restart decisions. Eleven separate scenarios cover the [upstream suite](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/plugin-sources/accepted-installs.test.ts). The reference runner isolates the decision functions. It does not run a Pi server or npm.

Additional native cases exercise withdrawal during preparation, concurrent edits, partial preparation, independent install roots, a broken link on POSIX, duplicate keys, size limits and containment. [The embedding guide](plugins.md#apply-folder-dependency-changes) explains the local adapter and its scope.

V and Z3 proved 80 obligations in eight [decision functions](../../hashish/internal/contracts/folder_installs.v) and twelve in nine [composition models](../../test/verification/install_steps.v). These proofs cover lock evidence, external changes, targeted operations, restart decisions, worker failure classification, complete preparation and final publication. Filesystem behavior, JSON parsing, host callback behavior and the authenticity of executable code remain outside the solver model.

[Raw Linux x86-64 measurements](folder-install-measurements.json) use V 0.5.3 at 396bde5 and GCC 14.2.0. Two local plugins share a package with one dependency. Each run has three warmup rounds and 30 measured rounds. Each timer covers one full Apply, including authorization, both scans and any native binding selection. Setup, installer writes and result assertions are outside the timer. Other builds and verification jobs shared this host. The spread at p95 warrants an isolated run before setting a latency budget.

| Apply outcome | Run 1 p50 | Run 1 p95 | Run 2 p50 | Run 2 p95 |
|---|---:|---:|---:|---:|
| Unchanged | 1.80 ms | 3.81 ms | 2.01 ms | 9.45 ms |
| Stale lock | 2.13 ms | 18.46 ms | 2.75 ms | 12.17 ms |
| Accepted and rebuilt | 2.15 ms | 3.61 ms | 2.55 ms | 15.81 ms |

Reproduce the fixture and nearest-rank measurements from the repository root.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-folder-installs-conformance.mjs ../pi --check
HASHISH_FOLDER_INSTALL_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomplugins/folder_installs_test.v
```

## Plugin interface tests

The [reference runner](../../scripts/vroom-interface-kits-conformance.mjs) executes the pinned Pi cases with synthetic connectors, model providers and vaults. The [V tests](../../hashish/testing/kits_test.v) compare each passed, failed or skipped case by name. All 368 outcomes matched across 50 adapters. Eight working adapters passed. The 42 faulty adapters failed the expected cases. One provider-wide credential skipped the model-specific revision check. These comparisons cover the test APIs. They do not certify a deployed plugin.

Separately, the [native machine test](../../hashish/testing/local_connector_test.v) exercises private directories, a shell command, Unicode I/O and revoked connections through the local environment. Additional checks cover redaction of setup errors, release after failed observations, clearing returned buffers and failure of cleanup during a skipped case. The [guide](plugin-testing.md#check-a-plugin-interface) describes the adapters and the public example.

V and Z3 proved 60 obligations in eleven [decision functions](../../hashish/internal/contracts/interface_kits.v) and 16 in eleven [sequence models](../../test/verification/kit_steps.v). They cover case results, platform and command rules, key length and reported identity, typed failures, thinking levels, management permissions, refresh, cache updates and revision decisions. The adapters, strings, hashing, native I/O and memory clearing require runtime tests.

The [Linux measurements](interface-kit-measurements.json) use GCC and V 0.5.3 at 396bde5. Each sample runs one entire passing suite on in-memory adapters, including fresh setup and cleanup for every case. The provider has a live catalog and a model-specific revision. No sample includes a network call, system keystore or process launch. Both runs shared the machine with builds and proofs. After three warmups, each run recorded 30 rounds. The table uses nearest-rank percentiles in microseconds.

| Suite | Cases | First p50 µs | First p95 µs | Repeat p50 µs | Repeat p95 µs |
| --- | ---: | ---: | ---: | ---: | ---: |
| Machine | 5 | 13.830 | 56.964 | 23.916 | 260.421 |
| Vault | 6 | 31.667 | 197.140 | 51.800 | 406.025 |
| Model provider | 9 | 51.812 | 367.521 | 86.690 | 488.476 |

## Worker backup streams

The [comparison](../../scripts/vroom-backup-stream-conformance.mjs) runs both original Pi chunking cases and all three streaming cases. It then drives the source upload server against synthetic targets. The [V replay](../../hashish/internal/roombackup/stream_test.v) matches 19 replies, five publications, five cancellations, one attributed copy and the published chunk lengths and small payloads. The V tests also exercise expiry without worker activity, interrupted reads and two sessions sharing one server while a finish is blocked.

The [signed-in test](../../hashish/testing/backup_stream_test.v) checks worker identity, grant removal, a forged session, device injection, stale handles and the distinction between JSON and binary calls. A worker sent 2,097,157 bytes in chunks of 1,048,576, 1,048,576 and 5. The [Linux measurements](backup-stream-measurements.json) include principal lookup, handle acquisition, delivery, finish and release on a local WebSocket. After three warmups, 30 calls took 111.09 ms at the median and 267.65 ms at p95. The target checks boundary bytes in memory. This measures transfer time without disk I/O or a remote network.

The [folder tests](../../hashish/internal/roombackup/batch_folder_test.v) reopen an encrypted history, verify byte equality and copy metadata, and reject a changed key, replaced folder, damaged part, different owner, late denial and competing writer. [Folder storage](../../hashish/internal/roombackup/batch_folder.v) authenticates the position of every chunk with AES-GCM, buffers at most 16 MiB of body data in up to 256 encrypted parts per batch and reserves at most 64 MiB of body data per folder instance. It publishes the directory by exclusive rename after flushing files and rechecking access. A crash or a failed final check can leave an unpublished encrypted staging directory. Reads ignore these directories. The local format is specific to Vroom. A copy description is immutable after publication.

The [test host](plugin-testing.md#test-a-worker-backup) holds an ephemeral key across a simulated restart. A new process needs a host key provider and a fresh authorized session. The real owner export and restore commands retain their existing system keystore checks. Continuous scheduling, status reports, cleanup of old encrypted stages, live Radius synchronization, account restore and native mobile checks remain outside this test.

[V and Z3](../../hashish/internal/contracts/backup_stream.v) proved 112 conditions over nine decisions and [nine sequences](../../test/verification/backup_stream_steps.v). A combined run with the byte transport proved 199 conditions over 33 functions with zero unknown, disproved, skipped or cached. These proofs cover the decision code. Thread scheduling, encryption and OS operations are tested separately.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-backup-stream-conformance.mjs "$PI" --check
v -cc gcc hashish/internal/roombackup/stream_test.v
v -cc gcc hashish/internal/roombackup/batch_folder_test.v
HASHISH_BACKUP_BENCH=1 v -cc gcc hashish/testing/backup_stream_test.v
v -cc gcc run examples/vroom/backup-stream
```

## Method byte segments

The [pinned runner](../../scripts/vroom-payload-conformance.mjs) runs all ten Chord value tests and records additional payloads. The [endpoint tests](../../hashish/internal/chord/link_payload_test.v) checked 15 round trips for both calls and results through both codecs, including empty buffers and nested values. All ten malformed references were rejected. Ordinary JSON retained the literal `$bytes` key. Repeated references used the same segment storage.

The [signed-in tests](../../hashish/testing/loopback_payload_test.v) cover per-method input and result schemas, exact byte echoes from zero through 1 MiB, grant removal in a callback and while flushing state, an oversized response, malformed references, stale calls and a single release. The [standalone V example](../../examples/vroom/byte-methods/main.v) denied Inventory and verified 1,048,576 bytes for Billing. [V and Z3](../../hashish/internal/contracts/link_payload.v) proved 87 conditions in 15 functions including [eight sequences](../../test/verification/link_payload_steps.v). No result was unknown, skipped or cached.

The [Linux measurements](method-payload-measurements.json) cover a 1 MiB request and a 1 MiB response on one signed-in loopback WebSocket. An extended listener with a 64 KiB read buffer took 52.35 ms at the median and 119.66 ms at p95. Each run checked byte equality after the timer stopped. A prior run used the standard 4 KiB read buffer. Concurrent builds and scheduling differed between runs. These samples cannot establish a speedup or predict off-device performance.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-payload-conformance.mjs "$PI" --check
v -cc gcc hashish/internal/chord/link_payload_test.v
v -cc gcc hashish/testing/loopback_test.v
HASHISH_PAYLOAD_BENCH=1 v -cc gcc hashish/testing/loopback_payload_test.v
v -cc gcc run examples/vroom/byte-methods
```

## Page rendering

The [pinned comparison](../../scripts/vroom-page-renders-conformance.mjs) runs Pi’s component hook and its read-and-clear method on synthetic commit trees. The [V browser tests](../../hashish/testing/page_renders_test.v) matched all 107 reads in 51 phases. They check mount and update behavior, nested memo keys, reused child lists, display names and the difference between an empty key and no key. A separate signed-in test isolates two pages belonging to the same user. It rejects an issued token as a key and refuses pending reads after sign-out. Additional checks reject stale replies, invalid batches, a canceled case and a closed page.

The replay uses the pinned provider test’s account and model factories. It runs Pi’s listing function with unchanged records retaining their identity and runs [V search](../../hashish/internal/roomsearch/picker.v) with updated catalogs. The two adapters supply component commits for comparison. They do not launch React or measure browser layout or painting.

| Provider change | Visible rows | Rows drawn |
| --- | ---: | ---: |
| List three providers | 30 | 30 |
| Add one model | 31 | 1 |
| Wait for a fourth provider | 31 | 0 |
| Receive the fourth provider’s models | 41 | 10 |

The [render decisions](../../hashish/internal/contracts/page_renders.v) and [sequence checks](../../test/verification/page_render_steps.v) passed 35 proof obligations in 12 functions. Together with the provider, ordering and picker checks below, an uncached run proved **369 conditions in 43 functions** with zero disproved, unknown or skipped. These proofs cover decision logic. Tests cover dispatch, strings, tree traversal and release.

The [Linux x86-64 measurements](page-render-measurements.json) use a prebuilt tree with 1,000 keyed rows and ten changes. Traversal, event validation, queue insertion and reading the ten keys took 0.14 ms at the median and 1.35 ms at p95, using nearest ranks over 30 samples after three warmups during other builds. [Native CI](../../.github/workflows/native.yml) reports the samples for this check, ordered Chord changes and model queries.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-page-renders-conformance.mjs "$PI" --check
HASHISH_RENDER_BENCH=1 v -cc gcc hashish/testing/page_renders_test.v
v -cc gcc hashish/testing/open_page_test.v
v -cc gcc hashish/testing/browser_controls_test.v
```

## Model picker

The [source runner](../../scripts/vroom-picker-conformance.mjs) executes Pi’s 16 picker tests and two prefix search tests with synthetic identities. The [V comparison](../../hashish/internal/roomsearch/picker_test.v) matched nine listings, seven group orders, 46 rankings and 19 filters, including extra queries on three accounts. It checks reuse of unchanged rows, separation of accounts offering the same model, renamed accounts, Unicode folding, version shorthand and stable ties.

[Ranking](../../hashish/internal/roomsearch/ranking.v) scores each term in one field. A provider match and a name match can cover different terms. A single term cannot span the two fields. [Prefix filtering](../../hashish/internal/roomsearch/picker.v) preserves source order. The native adapter uses the system ICU library for compatibility decomposition, categories, lowercasing and English collation. Rare characters may sort differently across ICU versions. Binary sort keys stay in memory. A grant change hides stale matches immediately. Refresh the listing to use the new grant.

The signed-in [dashboard search](dashboard.md#choose-a-vroom-provider) uses the approved worker alias and any declared model IDs. The server checks the caller and policy again after ranking. The room’s saved provider breaks ties before other accounts. The menu has no persisted recency history. [Browser tests](../../test/integration/canvas-ui.mjs) exercise mobile confirmation, exact IDs, empty results, duplicates and unknown IDs. [V and Z3](../../hashish/internal/contracts/picker.v) proved 67 conditions over five decisions and [five sequences](../../test/verification/picker_steps.v) with no unknown, skipped or cached results. String operations, ICU and floating-point scores are tested by replay.

In a separate Linux x86-64 run with the compiled V application, a disposable local OAuth issuer signed in two test identities. The API returned the approved model and rejected an unauthorized reader, a blank search and mixed settings. Chromium at 390 × 844 searched for `review/1.7b` and selected `model 1 medium`. The stored revision stayed at 1 until confirmation. A fresh CLI process read revision 2, `review_choice`, `qwen3:1.7b` and the requested medium and effective high levels. This run used synthetic data and a browser viewport. VoiceOver and TalkBack still need checks on physical phones.

In the [Linux x86-64 benchmark](model-picker-measurements.json), one 500-model listing took 3.13 ms to index. The query `bllng/rvw42` took 0.44 ms at the median and 1.74 ms at p95 across 30 runs on that index after three warmups, using nearest ranks. The dashboard builds its index per request. The benchmark excludes authentication, HTTP and rendering.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-picker-conformance.mjs "$PI" --check
v -cc gcc hashish/internal/nativeicu/picker_test.v
HASHISH_PICKER_BENCH=1 v -cc gcc hashish/internal/roomsearch/picker_test.v
v -cc gcc hashish/internal/engine/model_defaults_test.v
node --test --test-name-pattern='Vroom provider menu' test/integration/canvas-ui.mjs
```

### Combined verification

A single uncached run of `v verify --resource-limit 2000000` on the provider member, ordered row and picker contracts and their corresponding `test/verification` sequence files proved 334 conditions across 31 functions. No conditions were disproved, unknown, skipped or cached. The provider and vault step for [4a0b01e](https://github.com/HashWarlock/hashish/actions/runs/52537343792) passed on Linux x86-64, Linux ARM64 and Windows x64. The same step also passed on [Intel macOS at 6c44f83](https://github.com/HashWarlock/hashish/actions/runs/52539391255/job/162552942234). The [native Windows check](https://github.com/HashWarlock/hashish/actions/runs/52539391255/job/162552942194) for drag inspection and release passed with default V flags on 6c44f83.

## Ordered model recovery

The [source comparison](../../scripts/vroom-ordered-conformance.mjs) runs seven Chord merge tests and the provider's recovery test directly from the pinned source. It supplies the schema snapshots, a test host and a controlled watch, and uses Pi's trusted delta reader for Pi's own operations. The [V replay](../../hashish/internal/chord/ordered_test.v) compared all 913 root splices and applied them to reconstruct all 212 expected lists, including 200 seeded changes. The merge accepts nondecreasing inputs as in Pi, including 54 targets with repeated keys. Publication separately rejects duplicate keys. Tests also cover composite keys, direction, UTF-16 ordering, type changes and the 512-operation wire limit.

The [model tests](../../hashish/testing/provider_rows_test.v) matched 14 observations across two watches. Reordering without a value change sends nothing. Failure removes the old value and the next success sends the complete list even when unchanged. The adapter compares the original failure case plus additional local inputs against the pinned implementation. In a separate signed-in WebSocket test a reader and worker recovered, including a subscription that began during failure. The reader disconnected, reconnected to updated data and then lost access. All three references were released. The live connection may combine multiple outstanding updates to a member.

V and Z3 proved 112 conditions across [three decisions](../../hashish/internal/contracts/ordered_rows.v) and [six sequences](../../test/verification/ordered_row_steps.v) with zero unknown, skipped or cached. They cover merge actions, cursor progress and bounds, and recovery decisions. Native tests compare actual sorting, edit positions, decoding and the reconstructed state.

[Linux x86-64 measurements](ordered-measurements.json) used 1,000 already sorted rows with ten separated changes. Validation, merge and update selection took 6.84 ms at the median and 10.21 ms at p95 over 30 samples after three warmups, using nearest ranks during other builds. Serialization and transport were outside the timer. The edit list occupied 417 bytes of compact JSON against 25,889 bytes for a replacement, a 98.4% reduction for this input. These are JSON sizes before binary framing.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-ordered-conformance.mjs "$PI" --check
HASHISH_TEST_ORDERED_BENCH=1 v -cc gcc hashish/internal/chord/ordered_test.v
v -cc gcc hashish/testing/provider_rows_test.v
```

## Model provider deployments

The [pinned adapter](../../scripts/vroom-provider-reference.mjs) runs the original three provider registrations, the nine test callbacks and the built-in member handlers. The account store, catalog, sign-in, roles and watches use local fixtures. [V](../../test/integration/provider_host/main.v) opens a fresh server per case, authenticates test clients over binary Chord and uses a disposable system vault. Only credential presence crosses the connection. Neither side contacts a vendor.

| Pi registration | Passed | Skipped | Credential lookups | Refreshes | Handles released |
|---|---:|---:|---:|---:|---:|
| Anthropic with a refreshable catalog | 8 | 1 | 1 | 1 | 19 |
| OpenAI with a static catalog | 8 | 1 | 1 | 0 | 19 |
| Anthropic with one configured model | 9 | 0 | 2 | 0 | 20 |

The [native test](../../test/integration/provider-host.test.mjs) checks the exact case IDs, skips, credential resolutions and successful refreshes against [Pi](../../hashish/testing/testdata/pi-provider-server.json). The two skips are Pi's revision case for provider-wide credentials. The configured profile exercises the missing, stale and current revisions. A separate [signed-in replay](../../hashish/testing/provider_server_test.v) matched all 14 Pi outcomes and resolution counts, plus six V cases covering reconfiguration, route changes, regrants, access loss, failed lookup and empty credentials. All 36 partial cache changes matched.

An early Linux run failed at the first catalog case. In a separate startup probe, Secret Service had yet to claim its bus name in 15 of 30 keyring launches. After [waiting for that name](../../test/integration/keyring.mjs), zero of 30 launches had this issue. Ten fresh [Linux x86-64 runs](provider-deployment-measurements.json) then passed without retries. All 270 deployments retired their keys and all 580 handles were released. A run of all three profiles took 3.36 s at the median and 6.32 s at p95. Separately, 30 batches of 36 cache changes after three warmups took 122 µs at the median and 1.40 ms at p95 per batch, including patch construction, decoding and assertions. These are nearest ranks on a shared machine during other builds.

The [role, request and cache rules](../../hashish/internal/contracts/provider_members.v) and [seven sequences](../../test/verification/provider_member_steps.v) passed 155 proof obligations across 12 functions with zero unknown, skipped or cached results. The solver checks decisions. Native tests cover the OS service, callbacks and WebSocket transport.

Run the following in a disposable Linux test account with Secret Service, D-Bus, GLib tools and a pinned Pi checkout. The native workflow isolates the keychain separately on macOS.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-interface-kits-conformance.mjs "$PI" --check
HASHISH_TEST_PROVIDER_BENCH=1 v -cc gcc hashish/testing/provider_server_test.v
mkdir -p bin
v -cc gcc -o bin/provider-host test/integration/provider_host
HASHISH_TEST_KEYSTORE=1 node --test --test-reporter=spec test/integration/provider-host.test.mjs
```

## Native vault custody

The [Pi adapter](../../scripts/vroom-vault-reference.mjs) runs seven original macOS vault callbacks against a simulated `security` command. The [V tests](../../hashish/internal/keystore/vault_test.v) replay [eleven record outcomes](../../hashish/internal/keystore/testdata/pi-vault.json) including corrupt and mismatched records. The [host](../../hashish/internal/keystore/vault.v) scopes each key to the canonical product directory, approved scope and identifier. The host must authorize that scope on each request. It returns the fingerprint after provisioning. Callers that load bytes must clear their buffer after use.

The [native test](../../test/integration/vault-host.test.mjs) ran on Linux x86-64 with a private D-Bus session and disposable Secret Service keyring. All six vault interface cases and eleven record cases passed. Six competing V processes returned one fingerprint. A fresh process loaded the key, an unrelated scope could not, and a wrong fingerprint could neither load nor retire the key. An unavailable service failed closed. Retirement left no key or files in the product directory.

On the final run with V 0.5.3 and GCC the six cases took 435.21 ms including launch and cleanup. The six competing provisions took 382.58 ms including launch. These are single observations on a shared host. The native workflow also targets an isolated macOS test keychain and Windows Credential Manager. Target type checks and a simulated Keychain command cannot establish native results on either OS.

V and Z3 proved 50 conditions in the [vault decisions](../../hashish/internal/contracts/vault_keys.v) and five in [sequence tests](../../test/verification/vault_key_steps.v). These cover identity, record handling, matching, return and retirement decisions. Locks, native storage, random generation, hashing and buffer clearing depend on runtime behavior.

Run from the repository root with a pinned Pi checkout, the project V compiler, a `bin` directory and the Linux keyring test dependencies.

```sh
node scripts/vroom-interface-kits-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc -o bin/vault-host test/integration/vault_host
HASHISH_TEST_KEYSTORE=1 HASHISH_VAULT_TEST_CC=gcc node --test test/integration/vault-host.test.mjs
```

## Things and test workspace fixtures

The [pinned comparison](../../scripts/vroom-thing-testing-conformance.mjs) exercises Pi’s TestThings facade, party and source keys, Share actions, and the test workspace contract and worker. The [V replay](../../hashish/testing/things_test.v) matched 32 server calls, 28 queries across 16 methods and 50 page requests, 30 sharing choices and three workspace creations. It uses local store adapters, including a first read that fails before binding. The workspace tool runs through a V Durable worker that restarts after each creation. The [fixture guide](plugin-testing.md#test-things-and-sharing) describes which parts of the store a linked implementation must supply.

Native tests reject an unauthorized actor, an expired sign-in, changed receipt arguments, a withdrawn edit grant, malformed replies, repeated cursors and incomplete reads. A cancelled second page returns no rows. The [four decisions](../../hashish/internal/contracts/thing_testing.v) and [five sequences](../../test/verification/thing_testing_steps.v) account for 101 and five proved conditions respectively. They cover binding, page limits, share routing, workspace creation and receipt reuse. The proof assumes the callback reports the correct role and access state. It does not cover the linked adapter or a deployed service.

A Linux x64 run with V 0.5.3 at `396bde5` and GCC measured [30 two-page reads](thing-testing-measurements.json) after two warm-ups. Median time was 24.648 µs, p95 was 33.125 µs and the maximum was 34.962 µs. Each read returned three synthetic records from a bound fixture while local tests and uncached proofs ran. The samples exclude network and disk access.

```sh
node scripts/vroom-thing-testing-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc test hashish/testing
HASHISH_TEST_THINGS_BENCH=1 .tools/v/v -cc gcc hashish/testing/things_test.v
bash scripts/verify.sh --sequences
```

## Testing plugins

The [pinned comparison](../../scripts/vroom-plugin-testing-conformance.mjs) exercises Pi's test hosts and model helpers with isolated dependencies. The [V tests](../../hashish/testing/fixture_test.v) check two facet kinds, ten sign-in headers, eight server events, ten worker selections, fifteen script choices, four classifications, eight holder lookups and nine worker events. Additional tests cover concurrent restart, stale handles, a replaced directory and failed client cleanup. The [testing guide](plugin-testing.md#coverage-against-pi) lists scope and gaps.

V and Z3 proved 147 obligations across eleven [test-host decisions](../../hashish/internal/contracts/plugin_testing.v) and 13 more across ten [sequence models](../../test/verification/fixture_steps.v). These cover directory handover, approval, identity lookup, step bounds and response consumption. Native callbacks, directory identity, SQLite and lock scheduling are tested separately.

The [measurements](plugin-testing-measurements.json) use a server and worker created from scratch in each round on Linux x86-64 with V 0.5.3 at 396bde5 and GCC. One tool call saves its result before restart. The replacement worker reads the pending conversation and settles the answer. Both runs shared the host with verification. The first also overlapped builds. Each run used three warmups, 30 measured rounds and nearest-rank percentiles. All callbacks ran locally.

| Operation | Builds p50 ms | Builds p95 ms | Proofs p50 ms | Proofs p95 ms |
| --- | ---: | ---: | ---: | ---: |
| Create server and worker | 25.2345 | 47.5409 | 13.4244 | 20.9532 |
| Submit and commit the scripted call and tool result | 23.0194 | 54.2268 | 18.0841 | 34.1060 |
| Restart the worker on the same store | 7.4088 | 24.1917 | 6.0020 | 15.5775 |
| Settle the answer and read results | 8.1674 | 24.6111 | 5.1594 | 15.0305 |
| Close and remove the private directories | 0.5263 | 3.7424 | 0.4574 | 0.9858 |

### Typed test models

The [comparison](../../scripts/vroom-plugin-testing-conformance.mjs) executes the pinned provider's catalog, image and classifier functions with a fixed clock. The [V tests](../../hashish/testing/faux_models_test.v) compare all four catalog entries, the entire one-pixel PNG response and three classifier batches. V checks the timestamp against the call interval before substituting the reference clock. The cases cover a pending conversation, rejection after a generation change, invalid IDs and batch limits. A tool requests an image while its turn is running. The test restarts the worker after commit and verifies one call and a restored receipt.

V and Z3 proved 25 conditions across the two [fixture decisions](../../hashish/internal/contracts/fixture_models.v) and three more in the [composed checks](../../test/verification/fixture_model_steps.v). They constrain the active provider, model IDs, limits and worker generation. The response shape and image bytes are compared at runtime.

### Test process exit

The [pinned listener](../../scripts/vroom-facet-exit-conformance.mjs) runs in separate Node processes with a synthetic memo, including the original Roam child fixture and its assertion. The [V test](../../hashish/testing/facet_exit_test.v) starts 13 processes. Ten match the reference exit codes and file lists. Five fail on a changed or deleted input, a pair of changes or edits during teardown and after early closure. Five succeed with clean, restored, installed, failed-build or unused inputs. V also checks a failed body, a failed body with a changed file and refusal of nested guards.

The [three decisions](../../hashish/internal/contracts/facet_exit.v) add 31 proved conditions and [two sequences](../../test/verification/facet_exit_steps.v) add seven. The focused proof includes 47 existing loader conditions. Its 85 conditions passed without skips, unknowns or cache hits. The [runner](plugin-testing.md#check-inputs-at-test-exit) checks normal returns and propagated errors. Forced termination remains outside its scope.

### Native module discovery

The [pinned comparison](../../scripts/vroom-facet-loading-conformance.mjs) exercises five Chord repository listings and 16 Roam facet lookups. V matched ten builds, including separate server, worker and web entries, concurrent requests, repeated lookups, a missing plugin and retry after failures. The [native tests](../../hashish/testing/facet_loader_test.v) also exercised an edited shared file, an edit during setup, refusal of a stale or unauthorized registration, a reviewed update in a running worker and restart. Eleven additional checks execute Chord’s `BuildMemo` with synthetic files, then replay edits, deletions and restorations with real files in V. The exit check covers shared inputs of kept builds and skips installed packages and failed builds. Tests also cover binary changes after a null byte, an unrelated plugin retaining its cache, and a second callback editing an earlier member of a batch.

The [four decisions](../../hashish/internal/contracts/facet_loading.v) have 47 proved conditions and the [six composed models](../../test/verification/facet_loading_steps.v) have 20 more. The proofs cover admission, release, input limits and reporting. The cache tests use real filesystem reads and linked V callbacks.

The [import scanner test](../../hashish/internal/roomplugins/native_import_source_test.v) compares 13 inputs with V’s lexer, including nested comments, interpolation, aliases, conditional imports and the Billing sources. Nine changes replay the pinned Chord `recordedSources` loader and worker memo with an independently specified set of files. V discovers those inputs from local source. Seven further states compare [changed folders](../../hashish/testing/facet_imports.v) with Chord’s watcher decisions, including Roam’s original copied contract test. The upstream run uses synthetic discovery and build records. V stages real files and checks that a provider gets the authorized contract without the owner's private server. This compares changes on demand. It does not test background file notifications.

The [import decisions](../../hashish/internal/contracts/facet_imports.v) add 54 proved conditions. The [composed checks](../../test/verification/facet_import_steps.v) add 22 covering repeated edges, imported contracts, absent inputs, launch and publication. The focused run included 47 existing loader conditions, yielding 123 proved with no unknowns, skips or cache hits. Parsing, file I/O and compiler behavior have executable tests.

The [built-in loader](../../hashish/testing/builtin_selection.v) replays ten pinned selections and omissions. The comparison supplies Pi with directory and discovery adapters. V creates the plugin tree on disk, discovers it again on each use and removes a folder between starts. It checks unknown exclusions, duplicate entries, selection without building and replacement ownership. The reviewed opening snapshot is the reference inventory for a native checkout.

The [compiler tests](../../hashish/testing/facet_compiler_test.v) also replay all three pinned Roam `workerScripts` cases. A missing import fails one worker while its sibling compiles. A missing manifest or missing root fails discovery. The Pi comparison supplies filesystem and compiler substitutes. V builds actual server and worker executables and exercises the child protocol. The tests deny an unauthorized reader, withhold a reply after revocation, reject a stale dependency, restore a pending Durable turn against the original worker and load the reviewed asset for the next turn and after restart. Old sign-ins fail on the replacement server.

The two-level import test built both Billing entries in 34.323 seconds on shared Linux x86-64. An earlier cold build of both Billing entries took 40.273 seconds on shared Linux x86-64 with GCC 14.2 and V 0.5.3 at `396bde5`, during other builds and verification. These are single observations of distinct inputs, including capture and cleanup. The [three build decisions](../../hashish/internal/contracts/facet_compiler.v) add 35 proved conditions and [composed checks](../../test/verification/facet_compiler_steps.v) add eight. They cover method combinations, time, output size, approval and publication. Compilation, filesystem isolation and process behavior are tested separately.

### Generated plugin inputs

The [pinned comparison](../../scripts/vroom-facet-loading-conformance.mjs) runs Chord’s `moduleLocations`, `readRecorded` and `BuildMemo` against three synthetic worker sources. Each file is read once. Two are rewritten and the recorder keeps all three original hashes. The [V tests](../../hashish/testing/facet_generated_test.v) use those inputs with a V generator and match all nine changes, including a failed sibling, removal and restoration. They check the input audit independently of the language-specific rewrite.

The [V generator](../../hashish/internal/roomplugins/native_generated.v) also checks access to declared sources, imports introduced by the transformation, output drift, reauthorization, early shutdown and edits during callbacks. The [preference driver](../../test/integration/browser_sessions/choices.v) changes only a postcondition omitted from the generated WebAssembly source. It checks that delivery fails, restores the input, compares the image and runs the signed-in desktop and touch cases. The browser is Chromium with touch emulation on Linux x86-64.

V 0.5.3 (`396bde5`) and Z3 4.8.12 proved 37 [decision conditions](../../hashish/internal/contracts/facet_generated.v) and 23 [sequence conditions](../../test/verification/facet_generated_steps.v). Including 101 existing conditions, all 161 passed without skips, unknowns or cached results. This covers limits, file admission, approved replacement and retry. Callback determinism and file I/O are tested at runtime. Thirty cached worker lookups with generated inputs took a median 3.524 ms and nearest-rank p95 of 5.840 ms during concurrent builds on shared Linux x86-64.

### Compiled web fixtures

The [V loader](../../hashish/testing/facet_web.v) compiles reviewed web entries in a private checkout. The [native tests](../../hashish/testing/facet_web_test.v) exercise revoked compile, publication and delivery grants, malformed images, extra exports, source edits during delivery and later recovery. V and Z3 proved 20 conditions across [four decisions](../../hashish/internal/contracts/facet_web.v) and 13 more in [three composed checks](../../test/verification/facet_web_steps.v). The uncached focused run also rechecked 82 existing build and loader conditions. These proofs cover admission, bounded reads, section selection and release. The compiler, module parser and browser execution rely on runtime checks.

The [preference driver](../../test/integration/browser_sessions/choices.v) builds the production choice functions as a 2,524-byte WebAssembly module. A [Chromium adapter](../../test/integration/choice-fixture.mjs) validates the digest, imports and exports. It sends only initial values, options and actions into the page. V checks the results against the [pinned traces](../../hashish/internal/roomplugins/testdata/pi-preference-choice.json). Each run covers six traces and 25 steps in each of two signed-in contexts, with one additional stale completion and a new pick after reload per context.

[Five runs](web-facet-measurements.json) after a warmup passed on Linux x86-64 with V 0.5.3 (396bde5) and Chromium 156.0.8078.79. They exercised 250 trace steps, ten reloads and 1,885 adapter calls. All ten contexts closed. No request left loopback. The phone viewport uses touch emulation.

| Time per run | Minimum | Median | Maximum |
| --- | ---: | ---: | ---: |
| Build from a fresh checkout with compiler tools available | 2.47 s | 3.19 s | 3.48 s |
| Recheck the same build in the loader | 0.348 ms | 0.566 ms | 0.856 ms |
| Sum of 377 browser adapter calls | 17.03 s | 21.56 s | 31.72 s |

The measurements include concurrent compiler and solver work. The adapter timer excludes process launch, compilation, IPC and V assertions. A first installation can also need to build V's optional compiler backend. [Reproduce both runs](plugin-testing.md#compile-a-web-fixture) using synthetic inputs.

### Worker idle time

The [runner comparison](../../scripts/vroom-runner-conformance.mjs) executes the pinned worker facet and both upstream worker test callbacks. A controlled clock, two watch streams and a minimal plugin host stand in for the runtime. Two more cases cover a job overlapping a busy contribution, an explicit end and unloading an armed timer. Both watchers are stopped at cleanup. The [V replay](../../hashish/testing/worker_idle_test.v) checks activity and stop counts after each of [28 steps](../../hashish/testing/testdata/pi-runner-idle.json) and blocks a real V tool call on a channel across three idle intervals.

The [timer decisions](../../hashish/internal/contracts/runner_idle.v) add 61 proved conditions. The [four sequences](../../test/verification/runner_idle_steps.v) add 19 covering simultaneous activity, one-shot delivery, lingering and reacquisition. The focused V and Z3 run rechecked 15 existing worker conditions. All 95 passed without cache hits, skips or unknowns. The [test host](../../hashish/testing/worker_idle.v) drives a virtual clock. Production worker process tests are separate.

A warmup and 30 timed batches completed 3,100 cycles on shared Linux x86-64. A batch of 100 took a median 56.65 µs and nearest-rank p95 of 406.44 µs. Each cycle holds and releases one reference, observes expiration, delivers one stop and rejects a duplicate tick. The [test](../../hashish/testing/worker_idle_test.v) also checks reentrant shutdown, rejected calls, abandoned handles, full capacity and the largest signed timestamp.

### Worker storage cancellation

The [runner comparison](../../scripts/vroom-runner-conformance.mjs) executes five original Pi tests with the pinned `LocalRunner` and Chord cancellation functions. The adapter uses in-memory directory entries, a synthetic process and a delayed read in place of a saturated thread pool. Two additional cases cancel after removal begins and check both the successful and failed outcome.

The [V tests](../../hashish/testing/worker_files_test.v) compare the [seven results](../../hashish/testing/testdata/pi-runner-files.json) against the exact remaining directories and file contents in a private test server. They use real filesystem operations and controlled stop callbacks. Other checks cover an invalid ID before any stop, access revocation, directory replacement, stale handles, queue order and independent sessions. The Linux run includes a symlink refusal.

The [storage decisions](../../hashish/internal/contracts/runner_files.v) add 23 proved conditions and the [four sequences](../../test/verification/runner_file_steps.v) add nine. The proofs cover admission, cancellation and selection of the irreversible step. Directory identity checks, exclusive rename, OS cleanup and thread scheduling rely on executable tests.

The shared Linux x86-64 run warmed up with 31 session directories, then listed and removed one at a time from 30 down to one. The median and nearest-rank p95 were 1.945 ms and 13.337 ms for a listing and 6.744 ms and 20.683 ms for removal. Each directory included a nested file. Stop and drain callbacks returned immediately. Compilation and cross-target checks ran concurrently.

### Worker process recovery

The [comparison](../../scripts/vroom-runner-process-reference.mjs) runs Pi’s pinned `WorkerProcess` and Chord `TellingLink` with virtual IPC, a synthetic process group and a store held open after exit. V replays [101 outcomes](../../hashish/internal/chord/testdata/pi-runner-exits.json) across lock wait, startup and readiness. The results include 51 clean stops, seven recoverable link losses and 43 failures. The 29 deadlines include six stops between grace expiry and process exit. Every case checks that the route cannot launch or recover before settlement.

The [V contracts](../../hashish/internal/contracts/runner_process.v) and [four sequences](../../test/verification/runner_process_steps.v) proved 97 and 12 conditions respectively with V and Z3, without cache hits, skips or unknowns. They cover readiness, the original grace deadline, loss ownership, exit classification and inactive timers. [Native tests](../../hashish/internal/engine/supervisor_host_test.v) separately exercise real children with a controlled supervisor clock. Linux x86-64 passed all four cases covering a stalled startup after lock, an early pipe close, ignored shutdown and failed cleanup.

The [V replay](../../hashish/internal/chord/runner_process_test.v) timed 30 batches after one warmup on a shared Linux x86-64 host with V 0.5.3 and GCC. The nearest-rank median for 101 decisions and their lifecycle assertions was 480.13 µs. The p95 was 2.810 ms. The timing excludes JSON decoding, OS process launch, I/O and actual waiting.

### Held session recovery

The [reference adapter](../../scripts/vroom-runner-held-reference.mjs) runs six original callbacks from [Pi’s runner tests](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/runner/test/runner-e2e.test.ts#L371) with the pinned local runner, worker process, telling link, Chord route and path. The registry, store, probe client and IPC are controlled fixtures. The callbacks check explicit retry, two lost links in sequence, crash backoff, an earlier recovery after apply, a stop preserved through apply and retry while a stop waits for startup.

The [V replay](../../hashish/internal/chord/runner_held_test.v) matches all [83 steps](../../hashish/internal/chord/testdata/pi-runner-held.json) including 28 observations of the held reference and its attached generation. It checks that a revoked grant or stale generation cannot bind. After one warmup, 30 batches of all six cases had a nearest-rank median of 40.04 µs and p95 of 172.28 µs on shared Linux x86-64 with V 0.5.3 and GCC. These times include assertions and exclude decoding, process launch and actual waiting.

The [binding and apply rules](../../hashish/internal/contracts/runner_held.v) contributed 34 solver checks and the [five sequences](../../test/verification/runner_held_steps.v) contributed nine. V and Z3 also rechecked the 19 hold, capacity and launch conditions. All 62 passed with zero cached, skipped or unknown results. The [map tests](../../hashish/internal/engine/map_workers_test.v) exercise a failed worker, denied readmission and persistent suspension. Six [Chromium tests](../../test/integration/canvas-ui.mjs) exercised supervised rooms including a dropped link and a new generation on the same view.

The [signed-in Linux service test](../../test/integration/vroom-service.mjs) holds the room lock in another V process until the third failure, then releases it and runs `vroom apply`. The original view reached the next generation in 1,699 ms on one shared Linux x86-64 run, including the CLI, local issuer and keyring checks. The pending backoff was four seconds. A second apply kept the running generation. This exercise uses synthetic credentials in a disposable Secret Service session.

### Worker edits

The [reload tests](../../hashish/testing/worker_edits_test.v) compare nine operations against the pinned Chord runtime and facet loader. They check per-plugin versions, failed setup and retry, prompt sections and nine Durable tool results. Eleven acquired objects were released. Additional cases exercise a superseded edit, a prompt key collision, an interrupted tool, setup failure, server handover and a failed cleanup. The tests use compiled factories and a scripted model.

V and Z3 proved 51 conditions on four [worker decisions](../../hashish/internal/contracts/worker_edits.v) and 17 more on three [sequences](../../test/verification/worker_edit_steps.v). The focused run included 147 existing plugin conditions, for 215 total across 18 functions. All were proved with no skips or cache hits.

[Thirty samples](worker-edit-measurements.json) on Linux x86-64 measured an edit on the test server and an idle worker reload while V type checks and proof checks ran. One of two plugins changed. The median was 21.854 µs, p95 was 157.718 µs and the maximum was 1.395362 ms. These times exclude compilation, session startup and model calls. The native workflow reports each platform separately.

## Plugin registries

The [pinned comparison](../../scripts/vroom-facet-registries-conformance.mjs) and [V tests](../../hashish/internal/roomregistry/registry_test.v) agree on 245 views across 29 registries, 36 shortcut declarations and six link hook events. The tests include a role revoked mid-call, a plugin reloaded while its command runs, an expired grant, repeated cleanup, stale tickets and worker count overflow. The [host guide](plugin-registries.md) lists each registry's behavior.

V and Z3 proved 114 obligations across eight [production decisions](../../hashish/internal/contracts/plugin_registries.v) and 18 more across eight [sequences](../../test/verification/registries_steps.v). These proofs apply to the decisions about approval, publication, duplicate handling, counts, invocation and disposal. Ordering, string parsing, callback behavior and native execution are covered by runtime tests.

Each [timed round](plugin-registry-measurements.json) opens a new in-memory command registry. Each of 24 owners contributes one shared key and one unique key. The first read returns 25 commands and 23 conflicts. Removing the winning owner promotes the next plugin. Times include local authorization checks. Each run has three warmups and 30 measured rounds on Linux x86-64 with V 0.5.3 at 396bde5 and GCC. Both runs shared the machine with the proof solver. The first also overlapped other builds. Percentiles use nearest rank.

| Operation | Builds p50 ms | Builds p95 ms | Proofs p50 ms | Proofs p95 ms |
| --- | ---: | ---: | ---: | ---: |
| Open and register 24 owners | 0.2004 | 0.3867 | 0.2016 | 0.6984 |
| Read the 25 winning commands | 0.3301 | 0.8970 | 0.4521 | 0.9488 |
| Remove the first owner and read again | 0.3048 | 0.8365 | 0.3720 | 1.4459 |
| Close the registry | 0.0008 | 0.0014 | 0.0011 | 0.0036 |

## Coding projects

The [source comparison](../../scripts/vroom-coding-conformance.mjs) evaluates 576 combinations of workspace access, defaults and model availability, 16 project configurations and 16 first sends. The [V tests](../../hashish/internal/roomcoding/workspace_test.v) check the same decisions and exercise file reads, expired grants, wrong folders, failed uploads and concurrent shutdown. The [restart suite](../../test/integration/turn-restart.mjs) kills the native process at 11 stages of project creation, handoff, retry, generation and delivery. It reopens the store twice after each interruption.

The [raw timings](coding-measurements.json) cover two Linux x86-64 runs of 30 rounds after three warmups per run, with V 0.5.3 at 396bde5 and GCC. Each round creates a private Chord store, sends a first prompt with a ten-byte attachment, checks one local file and reads the answer after restart. The local callbacks use no network. The concurrent run shared the machine with compiler and solver jobs. The second run started after those jobs finished. Percentiles use nearest rank.

| Operation | After builds p50 ms | After builds p95 ms | Concurrent p50 ms | Concurrent p95 ms |
| --- | ---: | ---: | ---: | ---: |
| Create the project and defaults | 6.048 | 16.850 | 15.017 | 59.394 |
| Start the session and upload the file | 10.237 | 26.146 | 21.384 | 54.866 |
| Run two model callbacks and one local read | 15.510 | 35.986 | 51.098 | 70.721 |
| Reopen, replay and read the answer | 2.053 | 6.216 | 2.914 | 19.276 |

The 12 [coding decisions](../../hashish/internal/contracts/coding.v) have 126 production obligations. Nine [sequence models](../../test/verification/coding_steps.v) add 12. V and Z3 proved all 138. The proofs cover the decision rules. Filesystem operations, SQLite, permission callbacks and model execution are tested separately. See the [host guide](coding.md) for API limits.

## Delegated conversations

The [Pi comparison](../../scripts/vroom-subagents-conformance.mjs) produces 65 tool selections, 24 call-time permission cases, eight name lookups with archived children, three outcomes and a five-row activity ordering. The [V tests](../../hashish/internal/durable/subagent_session_test.v) compare those fixtures and exercise denied tools, lease expiry, mid-call revocation, stale responses, sibling reports, context isolation, changed registrations and interrupted delivery.

The [process-loss test](../../test/integration/turn-restart.mjs) stops the V executable after registration, during the first model call, during the tool call, during answer generation, before acknowledgment and immediately after acknowledgment. Each case starts two new processes to check recovery and replay. The tool records its operation key before interruption and checks that a retry reuses it.

On shared Linux x86-64, the [30 rounds](subagent-measurements.json) used V 0.5.3 at 396bde5 and GCC after three warmups. Each round used a fresh local Chord store and in-memory policy, model and inspection callbacks. Timings include the associated storage commits. They exclude initial store creation, setup and network calls. Percentiles use nearest rank.

| Operation | p50 ms | p95 ms |
| --- | ---: | ---: |
| Register a child and its first request | 3.883 | 6.443 |
| Run two model calls and one tool | 12.239 | 20.921 |
| Reopen and replay the session | 1.643 | 3.118 |
| Read and acknowledge the report | 3.840 | 14.943 |

## Structured subagent replies

The [Pi comparison](../../scripts/vroom-subagent-replies-conformance.mjs) executes the pinned schema compiler, reply extension, round termination hook, outcome reader and waiting task phases with an in-memory conversation adapter. The [native V tests](../../hashish/internal/durable/subagent_session_test.v) replay 12 admission decisions and 11 conversations with 20 model responses, reopening Chord after every committed step. They check tool errors, a mixed reply and list call, the first valid reply, one reminder, the last answer, silent archival and the value seen by the caller.

| Linux x64 check | Result |
| --- | --- |
| V regression tests | 49 passed across the turn, recovery, review, compaction, drawn input, telemetry and subagent suites. These include 20 subagent tests. The separate schema suite passed nine tests. |
| [Process loss](../../test/integration/turn-restart.mjs) | All 36 cases passed. Six stop a structured request during the first model call, after reminder admission, during the second call, after the tool proposal, inside a sibling tool and after archival. Each case reopens twice, checks the stored result, and checks one applied side effect under a stable operation key. |
| [Decisions](../../hashish/internal/contracts/subagent_replies.v) and [sequences](../../test/verification/subagent_steps.v) | V 0.5.3 at `396bde5` and Z3 proved 247 conditions across 39 subagent functions, including 32 in the three new reply decisions. The separate [schema contract](../../hashish/internal/contracts/validation.v) proved 91 conditions in nine functions. No unknown, skipped, cached or disproved conditions. The proofs cover pure decisions. The process and host tests cover I/O. |

The native test used a local scripted model, temporary storage and TCC. Each sample started with an empty session. After three warmups, 30 samples gave these nearest-rank times. They exclude network and external provider latency.

| Operation | p50 ms | p95 ms |
| --- | ---: | ---: |
| Spawn, admit a reminder, validate the second answer, archive and read the result | 11.526 | 17.570 |
| Reopen the session and read the structured result | 4.790 | 26.287 |

The [supported schema subset](subagents.md#request-a-structured-answer) is narrower than Pi's full validator. Cross-platform runs and the rest of the bundled plugin workflows remain tracked in [acceptance](acceptance.md).

## Child script messages

The [pinned comparison](../../scripts/vroom-subagent-scripts-conformance.mjs) executes Pi's original messenger loop with its send, message draft and report functions. A local conversation adapter records the two submissions. The [V interpreter](../../hashish/internal/durable/subagent_scripts.v) reads the same loop with a bounded parser. The [V tests](../../hashish/internal/durable/subagent_session_test.v) check recovery from the first committed send, equal text in the last update and final answer, separate acknowledgments, 13 rejected programs, revocation between calls, result projection and the original single-call key format.

V and Z3 proved 268 conditions in 42 subagent functions including [script bounds](../../hashish/internal/contracts/subagent_scripts.v) and [distinct ordered retry slots](../../test/verification/subagent_steps.v), with zero unknown, skipped, cached or disproved conditions. The proofs cover slot selection and admission. The external callbacks and durable writes require runtime checks.

The Linux x64 run passed 61 V tests, including 24 subagent tests and eight code mode tests. The [process-loss suite](../../test/integration/turn-restart.mjs) passed 42 cases. Six stop the messenger during planning, inside a replay-safe tool between sends, during final generation and after each of the three acknowledgments. The tool checks the operation ID on retry and applies its effect once. Two fresh processes check delivery order and an empty outbox after acknowledgment.

## Subagent settings and model recovery

The [comparison](../../scripts/vroom-subagent-switches-conformance.mjs) ran 34 original callbacks from seven Pi suites. The [test host](../../test/integration/subagents/main.v) uses the Vroom API, SQLite, Chord and generated HTML. The directory, people, policy file notifications, main transcript and model answers are synthetic. Pi supplies the reference declaration, diagnostic wording, reference watches and test assertions. Browser event dispatch is a test adapter.

| Check | Result on Linux x86-64 |
| --- | --- |
| Declaration and server | Three declaration and six server callbacks passed. The public V declaration, default values, independent switches, explicit writes, edit rights, lock and deletion matched. |
| Worker | Five management and five call-time callbacks passed. Four model cases covered explicit choice, refusal, and two restarts with explicit or inherited models. |
| Transcript | One nested-call callback passed. All 34 full and truncated label comparisons matched Pi. |
| Browser | Eight desktop and two phone-sized Chromium callbacks passed at 1280 × 900 and 390 × 844. They cover pending changes, refusal, retry, read-only visits and inherited drafts. |
| V tests | Fifteen [durable](../../hashish/internal/durable/subagent_session_test.v), five [delegation](../../hashish/internal/roomplugins/subagent_switches_test.v), four [shared panel](../../hashish/internal/roomplugins/model_panel_test.v), three [tool family](../../hashish/internal/roomplugins/tool_switches_test.v) and two [public API](../../hashish/tool_switches_test.v) tests passed. |
| Restart | Three worker processes shared one private root. A disabled delegation switch rejected a new send, both accepted inputs completed, and acknowledged reports stayed cleared after reopening. The [process-loss suite](../../test/integration/turn-restart.mjs) passed 30 cases, including six delegated checkpoints. |
| Proofs | V 0.5.3 at `396bde5` with Z3 and a resource limit of 2,000,000 proved 151 obligations in 17 [decision functions](../../hashish/internal/contracts/subagents.v) and 21 in 12 [sequence models](../../test/verification/subagent_steps.v). None were disproved, unknown, skipped or cached. I/O, the host callbacks and the browser require runtime tests. |

One TCC run on the shared Linux host measured 100 sequential checks of a held list tool after ten warmups. Median latency was 0.335 ms and p95 was 8.105 ms by nearest rank. This includes opening the local SQLite reader in temporary memory-backed storage and rechecking the grant. It excludes model, network and browser time. Use the comparison command in the [host guide](subagents.md#scope-and-verification) to measure again.

The test panel runs in a local browser fixture. Integration with signed-in navigation, live provider and policy services, real mobile assistive technology and native platform results still need separate checks. See [host responsibilities and limits](subagents.md).

## Subagent list and commands

The [pinned replay](../../scripts/vroom-subagent-list-conformance.mjs) ran 29 original callbacks in Chromium. Four list, three row and two command cases cover pending edits, ordering, failed rows, filter visibility, keyboard scope, DOM updates and the running indicator. Eight selected cases cover light and dark layouts, dismissal, scrolling, the 40-row list and a child awaiting its first report. The [adapter](../../test/integration/subagent_list/bridge.mjs) supplies the host, keyed DOM updates, focus and navigation. The [V process](../../test/integration/subagent_list/main.v) owns selection, ordering, rendering and SQLite writes. The page uses synthetic identities and worker observations.

Twelve of those cases run every callback in the two pinned page stand-in files. Six ran at 1,280 × 900 and six at 390 × 844. They cover report senders, tab names, one-step navigation and Back, archived conversations, two children with the same name, a script without a saved ID, closing the last active row, restoring it and moving the main conversation. The [V pane](../../hashish/internal/roomplugins/subagent_pane.v) takes its instructions and answer from a scoped host reader. The comparison supplies the pinned messages in memory. It checks the report text and escaped markup. It does not exercise full Markdown rendering or a live message send.

Ten queries matched both Pi orderings. Two process restarts preserved the committed prefix of a bulk edit and the subsequent restore. A read-only visit could inspect rows and could not archive. Six [native cases](../../hashish/internal/roomplugins/subagent_list_test.v) exercise sign-out, late revocation, duplicate requests, a reused name, an intervening run, escaping and summary timing. Two of those cases also check malformed result IDs, changes during the reader callback and a denied link after sign-out. V 0.5.3 at `396bde5` and Z3 proved 200 obligations in 34 subagent decision and composition functions with no skips or unknowns. The [link and release decisions](../../hashish/internal/contracts/subagent_pane.v) add 13 proved conditions in two functions with no unknowns or skips. The proof excludes SQLite, callbacks and DOM code.

On Linux x86-64 with TCC, 100 sequential reads after ten warmups took 11.18 ms median and 19.15 ms p95 by nearest rank. Each read checked the current deployment, loaded the 40-child profile and rendered the grouped HTML. This excludes IPC and browser layout. These are component results. Signed-in transcript navigation, mobile screen readers and complete plugin replay remain open.

## Local execution environments

The [local V host](environments.md) passed 24 pinned Linux environment cases and five optional listing cases. Pi's Node adapter passed the same 24 standard cases. The [machine tests](../../hashish/internal/roomenv/machine_test.v) exercise the working directory, reload, revoked access and cancellation. Additional checks cover a 2.5 MiB range read, external directory changes, watch limits and symlinks outside the selected tree.

The [file benchmark](../../hashish/internal/roomenv/files_test.v) creates 128 files of 1,280 bytes each. Each round checks a 639-byte selection, a complete listing and an empty change report. On shared Linux x86-64 with V 0.5.3 at 396bde5 and GCC, three warmups preceded [30 measured rounds](environment-measurements.json). Percentiles use nearest rank. Timings include the in-memory grant callback. They exclude setup, process startup and network calls.

| Operation | p50 ms | p95 ms |
| --- | ---: | ---: |
| Open, scan lines 32 through 95 and close | 0.063 | 0.187 |
| List 128 files | 0.864 | 11.806 |
| Poll an unchanged tree and hash 128 files | 16.021 | 40.629 |

Fourteen [V decision functions](../../hashish/internal/contracts/environment.v) have 191 proof obligations. Seven [sequence models](../../test/verification/environment_steps.v) add nine. The proof boundary excludes native filesystem calls, the process launcher, operating system scheduling and the host's access callback.

## Durable Object storage

The [local Worker suite](cloudflare.md#verification) ran on Linux x86-64 with workerd 2026-12-08 and a 15,543-byte V WebAssembly module. Pi and Vroom each passed 32 live cases, 32 reopen cases, 32 alternating cases, two Worker-specific cases and nine Chord driver cases. The alternating runs switched engines 324 times in total. A second process reopened the accepted prefix from each engine, checked that the refused suffix was absent and appended sequence 3.

Each timed object call opened a database, ran five cycles and finished with a storage sync. Each cycle committed a 256-character entry, checked the latest ten entries, closed the store, reopened it and read the new record. After two warmup calls per engine, 30 calls per engine alternated starting order. Each store grew from 10 to 160 entries. The [raw samples](cloudflare-measurements.json) include RPC overhead and use the local millisecond clock. Percentiles use nearest rank.

| Engine | Median per call | p95 | Maximum | SQL statements per call |
|---|---:|---:|---:|---:|
| Pi | 3 ms | 6 ms | 6 ms | 64 |
| Vroom | 4 ms | 6 ms | 7 ms | 64 |

The measurements reflect this local workload. They exclude network latency and production replication. The storage tests do not simulate hardware loss.

## Browser storage

The [IndexedDB comparison](../../scripts/vroom-indexeddb-conformance.mjs) checks eight stores and 16 indexes. On both Pi and Vroom the [browser runner](../../test/integration/indexeddb-reference.mjs) runs 32 storage cases live, 32 with reopening and nine IndexedDB cases. It repeats the 32 cases with each engine opening the other’s database after every commit attempt. The two starting orders produced 324 engine switches. Two further exchanges verify mixed records, submissions, document edits, copies and receipts. The [browser tests](../../test/integration/indexeddb.mjs) cover tab races, reload, a clean restart in a new Chromium process with the same disposable profile, abort after an actual write, malformed paths, cycles, invalid counters and clearing only the example database.

The [100 measured iterations](indexeddb-measurements.json) ran in an isolated Linux x86-64 Chromium 156.0.8078.79 context after ten warmups. Each iteration adds one entry containing 256 ASCII characters, scans the latest ten, closes the connection, reopens and reads the new entry. The database grows from 10 to 110 entries. Times use the browser clock and nearest-rank percentiles.

| Operation | Median | p95 | Maximum |
|---|---:|---:|---:|
| Commit one entry | 2.2 ms | 5.4 ms | 74.2 ms |
| Read the latest ten | 2.8 ms | 7.4 ms | 31.3 ms |
| Reopen and read | 2.4 ms | 6.7 ms | 17.9 ms |

These figures describe one local run. Browser transaction completion and reopening are distinct from surviving power loss, quota eviction or a device restart. Firefox, WebKit and mobile runtimes remain unmeasured. See [the storage guide](indexeddb.md) to repeat the run.

## Model selection and prompt cache

The [Pi comparison](../../scripts/vroom-model-policy-conformance.mjs) produces 135 model choices from five catalogs and 27 default settings, plus 24 prompt-cache snapshots. The snapshots cover unknown definitions, read failures, changed lifetimes and an older lookup completing after its replacement. The generator supplies fixture provider keys, model definitions and callbacks. Vroom reads the latest approved snapshot on each review. See [model defaults](dashboard.md#model-defaults-and-prompt-cache) for the worker contract.

The [decision functions](../../hashish/internal/contracts/model_policy.v) and [six sequence models](../../test/verification/model_policy_steps.v) cover access changes, unavailable providers, exact selection, lifetime bounds, summary requests and polling. The [signed-in test](../../test/integration/model-policy.mjs) uses a disposable Linux keyring, test issuer and a compiled V worker. It checks for stale grants and policy digests, invalid defaults, cache overrides, worker output and redaction. The [browser cases](../../test/integration/canvas-ui.mjs) check both desktop and mobile with synthetic responses.

Run these checks with Node 24, the pinned Pi checkout, the Linux test prerequisites and a current `bin/hashish`.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-model-policy-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/internal/engine/model_defaults_test.v
.tools/v/v -cc gcc hashish/internal/extensions/model_cache_test.v
.tools/v/v -cc gcc sdk/extension/deferred_test.v
bash scripts/verify.sh --recovery
HASHISH_MODEL_POLICY_BENCH=1 node --test test/integration/oauth.test.mjs
```

Each timed `vroom show` starts a new process and reads one room with two available models. The interval includes sign-in checks, storage, policy resolution and JSON output. Three warmups precede 30 recorded reads. On Linux x64 with V 0.5.3 and GCC, one run during other verification measured 502.2 ms median and 934.4 ms p95. A second run after verification measured 385.9 ms median and 573.9 ms p95. Both used the model case in isolation on a shared machine. Neither measured provider response time, cache hits or cost savings.

## Encrypted workspace recovery

On Linux x86-64 with V 0.5.3 (396bde5) and GCC, 30 measured local folder runs followed three warmups. The sample contained two rooms, five revisions, one upload, a fork and a removal. Each encrypted archive was 5,978 bytes. Nearest-rank p50 and p95 were 206.21 ms and 304.84 ms for backup, 117.10 ms and 166.18 ms for restore. Both operations ran on a shared development machine during other checks. These timings include storage, validation and encryption. They exclude OAuth, keystore and network time.

```sh
VROOM_BACKUP_BENCH=1 v -nocache -cc gcc -cflags '-pipe' hashish/internal/roombackup/archive_test.v
```

The [Linux integration test](../../test/integration/workspace-backup.mjs) uses disposable OS keyrings and a local HTTPS endpoint. It kills a restore while its rollback journal exists, races two retries and checks recovery of the original records and uploads. It also checks a duplicate upload, redirects, damaged batches, missing slots and audit redaction. The [formal decisions](../../hashish/internal/contracts/backup.v) and [sequence models](../../test/verification/backup_steps.v) cover authorization, history completeness, size limits and transport results. SQLite, TLS, cryptographic libraries and OS calls are outside these proofs.

## Installation migration

The [pinned migration comparison](../../scripts/vroom-migration-conformance.mjs) runs Pi's three migration suites against synthetic data. V checks 25 generated values and compares 13 successful store conversions and five refusals. Both implementations run eight directory cases. Additional comparisons exercise a catalog with all 80 pre-reset tables, a Chord delta and a rewindable Durable document. The [native tests](../../hashish/internal/roommigration/directory_test.v) cover an incompatible worker, a committed write in a WAL, an existing backup, unsafe inputs, tampering and both interrupted directory renames.

Run the following from the repository root with Node 24, the pinned Pi checkout and a current CLI. Omit the benchmark variable to run only the comparisons.

```sh
HASHISH_STORE_CLI=bin/hashish HASHISH_MIGRATION_BENCH=1 node --disable-warning=ExperimentalWarning scripts/vroom-migration-conformance.mjs ../pi --check
```

Each timed sample starts a new CLI process on a fresh stopped installation with one server, two workers and 48 older documents. Three warmups precede 30 preview and 30 apply timings in milliseconds. Timing includes process startup and parsing the report. It excludes building the fixture.

## Inline prompts and uploads

The [Pi fixture](../../scripts/vroom-prompt-conformance.mjs) runs six named mention replacements, the transcript key handler with 18 input combinations and a pending upload through mention replacement. The comparison uses the pinned transcript declarations, default Send and Queue bindings and adapters for file handles and editor chip identity. The [V editor](../../cmd/vroom_prompt/parts.v) makes each reference one UTF-16 position. The browser supplies text units, selection, composition and clipboard events. An edit can retain the original reference object or remove it. Ordinary text cannot become a reference by imitating a label.

[Node checks](../../test/integration/pane-prompt.test.mjs) cover 264 replacements across all scalar boundaries of a two-mention example. They reject a cut through a surrogate pair, invalid offsets, duplicate references and more than four chips. A local Linux x64 run with Node 24.22.3 and V 0.5.3 at `396bde5` measured a 4,096-unit edit replacing two of four mentions with one supplementary character. The 6,629-byte WebAssembly module plus its numeric bridge took 0.839 ms median, 1.502 ms p95 and 3.977 ms p99 over 200 samples after 20 warmups. This times conversion and editing in Node. It excludes rendering, storage and network time.

[Chromium](../../test/integration/canvas-ui.mjs) checks desktop and touch layouts, editing across a chip, caret placement, Backspace, paste, restored drafts, keyboard submission, model budget checks, local file staging, a lost response and grant revocation. [The signed-in integration](../../test/integration/generation.mjs) runs the V map host and model worker with two isolated identities. It checks altered retries, access denial, stale revisions, filename collisions, validation and the exact attachment text delivered to a queued task after the files have changed.

The verification script proves postconditions for [numeric editor decisions](../../cmd/vroom_prompt/choices.v), [request and receipt decisions](../../hashish/internal/contracts/prompt_upload.v) and [replay and preview conditions](../../test/verification/prompt_steps.v). The browser, byte decoding, WebAssembly bridge, V iteration, authorization providers and database transactions still depend on runtime checks. For scope and file limits see [upload a lifecycle file](files.md#upload-a-lifecycle-file).

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-prompt-conformance.mjs ../pi --check
v run scripts/build-vroom-canvas.v --check
node test/integration/pane-prompt.test.mjs
v -cc gcc hashish/internal/durable/files_test.v
v -cc gcc hashish/internal/canvas/server_test.v
bash scripts/verify.sh
npm ci --prefix test/integration --ignore-scripts --no-audit --no-fund
CHROMIUM_PATH="$(command -v chromium)" node --test --test-name-pattern='inline prompt|composer upload' test/integration/canvas-ui.mjs
```

## Document reader

The [source comparison](../../scripts/vroom-document-reader-conformance.mjs) ran 20 callbacks, all 11 in three Markdown Documents files and nine selected draft cases from a fourth file at the [pinned revision](upstream.json). Two local V processes use a temporary product and document in each case. The browser receives access to one identity. The other process supplies independent owner reads and edits. The comparison remaps the CodeMirror content selector and CSS highlight name. The page and draft cases replace JSX mounts with a new iframe, dispatch input events to the actual textarea and read the owner's saved text before evaluating assertions.

| Check | Local result on Linux x64 |
| --- | --- |
| Document view | Four cases passed. Heading, table, full-width editing, autosave and Done worked at 1280 × 900 and 390 × 844. In separate cases the top paragraph and fallback heading remained within one pixel after earlier edits. |
| Comments | Two cases passed. A selection across bold text produced one visible private highlight. The panel fit both widths. A send outside a session was refused and retained the note. |
| Page lifecycle | Five cases passed. HTML stayed literal, the empty state appeared, a peer update arrived, a reader had no Edit control, and a writer resumed editing after a remount. |
| Draft interactions | Nine selected callbacks from `comments.stand-ins.test.tsx` passed. Clearing the selection removed Comment. The cases cover bold text, whole-block confirmation across links, a deleted passage, deletion across two folds, CRLF, overlapping matches, Remove, Clear all and a remount. The adapter observes the V draft immediately before a successful send and maps its UTF-16 offsets to the stand-in’s initial character IDs. The cases have no concurrent writes during the send. Other comment callbacks remain open. |
| [Native reader](../../hashish/internal/roomreviews/reader_test.v) | Six tests passed with timing enabled. Includes all 32 grant and mode combinations, two authors, two documents, stale revisions, revoked access, mixed grant epochs, a rolled-back schema upgrade, repeated blocks, link policy, long input, CRLF and UTF-16 offsets after an emoji. |
| [Live review](../../test/integration/review-host.mjs) | Two Chromium clients merged edits and recovered after a listener restart. A refused poll cleared the document, notes, controls and highlights. A successful reload recovered the authorized writer's draft. |
| [V contracts](../../hashish/internal/contracts/document_reader.v) | 526 obligations proved across 37 functions in the focused review module, including [sequence checks](../../test/verification/review_steps.v). Zero skipped, unknown, disproved or cached. Proofs cover mode, revision gates, fallback priority and layout bounds. SQLite, rendering, permissions supplied by the host and browser behavior are exercised by tests. |
| Portability | Windows and macOS type checks passed for the V test and listener. Native execution on those systems and physical phone input remain separate checks. |

In the [Linux x64 job](https://github.com/HashWarlock/hashish/actions/runs/53197427683/job/164736554247), all 19 proof invocations at `9dfbca8` reported 46,314 proved obligations in total, including repeated checks of shared dependencies. Each invocation reported zero unknown, disproved, skipped and cached results. The job failed during cleanup because `entry_choices.v` remained. A local regression run exercised the full script with the solver calls replaced by source-presence checks. It reproduced the leftover file, then confirmed both an empty temporary directory on success and preservation of an injected exit status of 37 after the cleanup change.

The [V renderer](../../hashish/internal/roomreviews/render.v) supports headings, paragraphs, quotes, lists, fenced code, simple pipe tables, strong text, strikethrough, inline code and selected links. It emits text and fixed element types. It never inserts document HTML or loads remote images. Inputs above 1 MiB, 16,384 lines or a layout budget of 32,768 elements and runs fall back to literal text. The sample uses a textarea. Full Markdown and CodeMirror equivalence, production plugin reload and cross-device delivery are outside these cases.

The [reader](../../hashish/internal/roomreviews/reader.v) stores only a personal edit flag in each private document database. Versions 1 and 2 remain readable. An authorized write migrates the file to version 3 in the same transaction. A newer document revision, revoked read grant or changed grant epoch can prevent the update. A remembered flag cannot authorize a write.

The timing run used the pinned V compiler with TCC on shared Linux x64 during verification. Ten warmups preceded 100 measured pairs. Each call opened the private database, checked the grants and returned a snapshot of a heading and 500 identical paragraphs. The full read also rebuilt 501 blocks and recovered occurrence 400. The unchanged read returned the source without rebuilding blocks. Times exclude serialization, transport and browser work.

| V operation | p50 | p95 | p99 |
| --- | ---: | ---: | ---: |
| Full read and render | 22.42 ms | 48.37 ms | 162.70 ms |
| Unchanged read | 5.13 ms | 14.63 ms | 18.24 ms |

```sh
npm ci --prefix test/integration --ignore-scripts
export CHROMIUM_PATH="$(command -v chromium)"
export REVIEW_LISTENER="$PWD/bin/review-listener"
mkdir -p bin
.tools/v/v -cc gcc -o "$REVIEW_LISTENER" examples/vroom/reviews
node --disable-warning=ExperimentalWarning scripts/vroom-document-reader-conformance.mjs ../pi --check
node --test test/integration/review-host.mjs
HASHISH_DOCUMENT_READER_BENCH=1 .tools/v/v -cc tcc hashish/internal/roomreviews/reader_test.v
.tools/v/v verify --resource-limit 2000000 hashish/internal/contracts/{review_host,documents,workspace,document_worker,document_reader}.v test/verification/review_steps.v
```

## Document worker and highlights

The [comparison](../../scripts/vroom-document-worker-conformance.mjs) uses Pi revision `24110871cb139a4a4cfb77fcec32cc6ceb147708`. It runs the eight worker callbacks (25 operations) and twelve source range callbacks (26 operations) from Markdown Documents. Pi supplies the worker tool definitions, role handling, mutation planning, mention text and range logic. The generator substitutes a memory store and a small script runner for the Pi host. Four line-ending projections check both directions between rendered and live positions. Nine highlight comparisons run Pi’s range resolver against two text nodes, including an overlapping match, a missing occurrence, partial deletion and a selection cut before a surrogate pair.

The [two-client browser test](../../test/integration/review-host.mjs) uses the plan and second paragraph from Pi’s browser test with Vroom’s own editor. It checks a private note on the second occurrence of a word, an earlier insertion of that same word, a delayed refresh during a click, selection movement, removal, a forced listener restart, a history fold and one submission after retry. The original Pi browser suite and its full editor are outside this comparison.

Linux x64 passed 27 V tests in [worker](../../hashish/internal/roomreviews/worker_test.v), [highlights](../../hashish/internal/roomreviews/highlights_test.v), [review](../../hashish/internal/roomreviews/review_test.v), [workspace](../../hashish/internal/roomfiles/workspace_test.v) and [public API](../../hashish/document_tools_test.v), plus the Chromium test at desktop and phone widths. The [example](../../examples/vroom/document-tools/main.v) produced the same output on three runs. The worker, highlights and public API tests and both examples passed V type checking for Windows and macOS. Native execution on those systems remains open.

V 0.5.3 (`396bde5`) and Z3 4.8.12 proved **479 obligations across 31 functions** in the focused run below, with zero disproved, unknown, skipped or cached. The [four worker decisions](../../hashish/internal/contracts/document_worker.v) contributed 45 postconditions. The [step checks](../../test/verification/review_steps.v) compose role limits, epoch rechecks and edit batch rules. Parsing, SQLite, broker callbacks, text matching and browser behavior are tested outside the proof.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-document-worker-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-document-conformance.mjs ../pi --check
v verify --resource-limit 2000000 hashish/internal/contracts/{review_host,documents,workspace,document_worker}.v test/verification/review_steps.v
HASHISH_DOCUMENT_WORKER_BENCH=1 v -cc gcc -stats hashish/internal/roomreviews/worker_test.v
v -cc gcc -stats hashish/internal/roomreviews/highlights_test.v
v -cc gcc -stats hashish/internal/roomfiles/workspace_test.v
v -cc gcc -stats hashish/document_tools_test.v
```

The [live review instructions](#live-markdown-reviews) cover the remaining V test file and browser run. This Linux sample used GCC, SQLite in a temporary memory-backed filesystem and a 4,101-byte document. After ten warm-ups, each of 100 rounds changed one word, read the whole text and requested a mention capped at 1,024 bytes and 12 lines. Other builds were active. These local observations exclude network and physical disk latency.

| Operation | p50 | p95 | p99 |
| --- | ---: | ---: | ---: |
| Edit a passage | 2.539 ms | 7.951 ms | 9.490 ms |
| Read the current document | 0.948 ms | 4.543 ms | 20.000 ms |
| Expand a mention | 0.752 ms | 3.297 ms | 5.563 ms |

## Live Markdown reviews

The [source comparison](../../scripts/vroom-review-host-conformance.mjs) runs the pinned selection, document limits, anchor and session send functions. The [V tests](../../hashish/internal/roomreviews/review_test.v) replay 20 ranges, 15 input sizes under both limit rules, six anchor movements and an escaped comment. They cover draft isolation, grant changes, queue recovery, retry after document changes and atomic rejection. The [browser test](../../test/integration/review-host.mjs) runs the [sample editor](files.md#live-markdown-reviews) in two Chromium processes on Linux. It synchronizes edits from the same revision, checks a visible caret and private quote, kills the listener, restores the draft in a new browser context and tests repeated delivery. The phone check uses a 390 px emulated viewport.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-review-host-conformance.mjs ../pi --check
HASHISH_REVIEW_HOST_BENCH=1 v -cc gcc hashish/internal/roomreviews/review_test.v
bash scripts/verify.sh --recovery
npm ci --prefix test/integration --ignore-scripts --no-audit --no-fund
mkdir -p bin
v -cc gcc -o bin/review-listener examples/vroom/reviews
CHROMIUM_PATH="$(command -v chromium)" node --test test/integration/review-host.mjs
```

One local Linux x64 run used a short release note and one anchored comment. Each iteration committed a prefix and a concurrent suffix from that same revision, then read the updated view. The test crossed one history fold. Timings include SQLite and permission checks. The benchmark excludes browser rendering, network time and model work. Native CI checks all 100 raw samples after ten warmups and recomputes the nearest-rank percentiles.

| Operation | p50 | p95 | p99 |
| --- | ---: | ---: | ---: |
| Commit a prefix | 3.434 ms | 10.604 ms | 19.381 ms |
| Merge a concurrent suffix | 3.872 ms | 11.671 ms | 15.563 ms |
| Read the updated review | 0.441 ms | 0.899 ms | 2.084 ms |

The [V contracts](../../hashish/internal/contracts/review_host.v) and [transition checks](../../test/verification/review_steps.v) cover authorization, epoch changes, input limits, edit coordinates, permanent deletion, revision floors and delivery choices. Authentication, SQLite, DOM ranges, text conversion and external callbacks remain runtime boundaries.

## Agent network and inbox

The [network comparison](../../scripts/vroom-agent-network-conformance.mjs) runs 69 original Pi test callbacks against V and browser adapters. The [message comparison](../../scripts/vroom-agent-mail-conformance.mjs) runs 18 rules cases and six store cases. Their results are inputs for the [broker tests](../../hashish/internal/roomplugins/agent_mail_test.v) and [network tests](../../hashish/internal/roomplugins/agent_mail_network_test.v). See [host integration](plugins.md#discover-sessions-and-manage-inboxes).

| Area | Evidence on Linux x64 |
| --- | --- |
| Network and server | 23 server cases, five network settings cases and two follower cases. Includes parent overrides, disabling, role loss, moving, archive, restore, permanent removal, list failures, handle replacement, retry and release. |
| Settings and broker | Two server initialization cases, five session inbox cases and eight broker cases. A synthetic delivery can issue a second V command before acknowledging the first. Tests check duplicated requests, a lost outcome, refusal, retirement during delivery and reply order. |
| Worker | Nine worker cases and three receiver cases. The test adapter translates single literal calls to V methods. A real Durable child is given the broker tools without a main-only flag. The broker names and namespace are still absent from its catalog. |
| Browser | Two original settings-to-Share cases on Chromium at 1280 × 900 and 390 × 844. The browser posts a choice, reloads the SQLite result, and opens Share. Extra checks cover Enter, Escape and revocation. Ten additional component cases exercise V fragments and transcript wording through a DOM adapter. |
| Storage | Six Pi store callbacks give 47 operations. V reopens private SQLite between steps, including pending and refused replies, oldest-first spending, repeated removal and an exclusive lower bound on senders. Native EXPLAIN confirms use of `mail_pair` without a temporary sort for the two grant reads. The Pi-specific query-plan callback is not run. |
| V tests | 12 network, five broker, three shared tool switch, one public mail, two public tool and 12 Durable subagent tests passed. |
| Proofs | [Mail](../../hashish/internal/contracts/agent_mail.v) plus [sequences](../../test/verification/agent_mail_steps.v) proved 204 obligations in 19 functions. [Subagents](../../hashish/internal/contracts/subagents.v) plus [sequences](../../test/verification/subagent_steps.v) proved 134 in 23 functions. Both isolated runs had zero disproved, unknown, skipped or cached obligations at a resource limit of 2,000,000. Proofs cover the V decisions and compositions. Host I/O, SQLite, time, random generation and browser behavior are tested separately. |

The [V fixture](../../test/integration/agent_mail/main.v) uses the workspace role resolver, switches, private mail store and Durable child selection. It supplies a synthetic directory and delivery transport. Chord holds, model turns, errors, active subscriptions and event timing are adapted. The reload case clears the fixture’s broker cache. It does not exercise a running plugin process restart. The component adapter substitutes V fragments for JSX mounts and reads test controls from the DOM. It does not reproduce Pi’s reference leak detector. The [form page](../../test/integration/agent_mail/panel.html) uses an isolated browser origin. No live account, native phone, production delivery service or shared map is involved.

### Discovery timings

Run `MAIL_BENCH=1 node --disable-warning=ExperimentalWarning scripts/vroom-agent-network-conformance.mjs ../pi --check` with the pinned checkout, compiler and browser dependencies. The benchmark times two complete list requests over local pipes for 51 peers and the caller in a dedicated network. Every iteration checks the IDs in order and the end of pagination. It includes V directory traversal, live permission checks, SQLite reads, cursor protection and response parsing. Setup and validation are outside the timer. The fixture reopens tool settings on each permission check.

V 0.5.3 `396bde5`, TCC and Node 24.22.3 on a shared Linux x64 host with temporary storage in memory gave a median of **221.386 ms** and a nearest-rank p95 of **405.298 ms** across 31 samples after three warmups. The maximum was **416.208 ms**. This is a baseline for this fixture. A deployed directory, remote database or mobile device needs its own measurement.

Raw microseconds in execution order

```json
[182031,188581,152349,153413,416208,405298,220841,218445,244894,236097,220249,246821,376363,276014,217459,227608,217963,215213,221386,215673,331134,253440,222943,219910,219547,210778,207682,268375,232723,318236,371201]
```

## Document delivery

The [comparison](../../scripts/vroom-document-delivery-conformance.mjs) runs all 32 callbacks in the pinned Markdown send, server and sent-row suites. Eleven exercise delivery to a simulated local model, 19 exercise the server and two exercise the receipt in Chromium. The [V fixture](../../test/integration/document_session/main.v) checks signed test identities and current item roles, binds creation and deletion hooks and reads real turn submissions, model blocks, answers and author-scoped receipts. It reopens the directory while a document is held and rejects reads through a released handle.

The fixture maps Pi's anchor tuples to a revision and UTF-16 offsets. It maps single changes back to insertion rows. A folded or multi-step change gives native clients a new snapshot. The reference collection check covers JavaScript wrappers and explicit release of the corresponding V handle. The test uses a shared V role declaration for discovery. People create through the registry and agents use the separately authorized document tool. Large seeds use a bounded editor write after empty creation because the test directory limits RPCs to 1 MiB. The sender is a document-specific alias. These runs leave wire interoperability, live providers and native device behavior to separate checks.

The [passage tests](../../hashish/internal/roomreviews/passages_test.v) cover revision changes, deletion, retry after restart, private drafts, retirement, and interrupted legacy XML sends. The [recovery tests](../../hashish/internal/durable/turn_review_test.v) verify that a denied final permission check rolls back the entire publication. A replay rejects missing or reordered fragments, inconsistent digests and foreign senders. The local store retains individual Chord receipts and publishes all pieces in one SQLite transaction. Replica import still has its own size cap.

One Linux x64 sample with V 0.5.3 and TCC used 50 comments of 4,000 emoji each and 2,000 double quotes per selection. The frozen data took 1,001,229 bytes. Publishing the full turn in seven physical records took 4,502 ms. Reopening took 3,251 ms. This single stress sample includes local storage and validation. It excludes network and model latency. The focused V and Z3 run proved 607 obligations across 50 functions with zero skipped, unknown or disproved. The solver covers the [decisions](../../hashish/internal/contracts/review_host.v) and [transition checks](../../test/verification/review_steps.v). SQLite transactions, encoding, callbacks and rendering use runtime tests.

```sh
v -cc gcc hashish/internal/roomreviews/passages_test.v
v -cc gcc hashish/internal/durable/turn_review_test.v
CHROMIUM_PATH="$(command -v chromium)" node --disable-warning=ExperimentalWarning scripts/vroom-document-delivery-conformance.mjs ../pi --check
bash scripts/verify.sh --recovery
```

## Test session defaults

The [reference run](../../scripts/vroom-plugin-testing-conformance.mjs) reads Pi's placed path pattern and the Durable root conversation number from the pinned checkout. It calls the original conversation key, test harness, workspace creation helper and session model writer. A synthetic store checks which session and agent receive the model. No machine, provider account or private directory is needed.

The [V replay](../../hashish/testing/session_defaults_test.v) matches 29 path spellings, 10 initial states including an unset location and three model writes. Reopening each fixture preserves its defaults. Local negative cases include foreign owners, stale versions, unapproved providers, a blocked request, an ended worker and a staged restoration. These results cover one test host over worker restarts. They exclude restoring live model credentials and resolving real directories. The [contracts](../../hashish/internal/contracts/fixture_agent.v) and [sequence checks](../../test/verification/fixture_agent_steps.v) prove edit authorization and stale replay denial assuming correct version and lifecycle inputs.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-plugin-testing-conformance.mjs ../pi --check
v -cc gcc hashish/testing/session_defaults_test.v
v -cc gcc hashish/testing/agent_test.v
```

## Image preparation

The [image comparison](../../scripts/vroom-images-conformance.mjs) runs Pi's pinned Durable image code and Photon 0.3.3 on 28 inputs. The script checks the package against Pi's lockfile and verifies the JavaScript and WebAssembly digests before loading them. Photon is a test dependency only. The native Vroom path uses V's standard library decoders, a separable Lanczos3 resize in V and the standard library's in-memory PNG and JPEG writers.

The [direct processor test](../../hashish/internal/roomimages/processor_test.v) matches 35 calls against Pi and Photon. Both prepared 32 images and omitted three. It checks media type, optional conversion and resize metadata, passthrough and decoded dimensions. The [host comparison](../../scripts/vroom-plugin-testing-conformance.mjs) uses a stand-in processor to isolate registration in Pi. The [V worker tests](../../hashish/testing/worker_images_test.v) run the actual processor on isolated and restarted hosts. They also check that a failed replacement loses access while the old plugin keeps its handle. The [worker contracts](../../hashish/internal/contracts/fixture_models.v) and [lifecycle proofs](../../test/verification/fixture_model_steps.v) check generation selection with the image budget contracts. The focused run proved 260 conditions in 29 functions, including existing checks. It assumes the runtime reports the worker state accurately.

The [V tests](../../hashish/internal/roomimages/fit_test.v) match 38 mixed-content cases and 76 outer and nested tool calls. They compare media types, unchanged payloads, dimensions, mapped colors after all eight EXIF orientations, output budgets, omission and coordinate notes, diagnostics and text order. Re-encoded images are decoded and checked by outcome because the encoders produce different byte streams. Vroom accepts canonical standard base64 and replaces unsafe media labels and decoder errors with fixed messages. See [resource and privacy limits](files.md#resource-and-privacy-limits).

The [workspace tests](../../hashish/internal/roomfiles/workspace_test.v) also exercise the actual preview and send path. They withdraw nine kinds of access at three points during one image request. All 27 cases withhold the model call. A separate suite checks malformed containers, truncated files, missing pixels, base64 boundaries, retry order and termination. The [decision contracts](../../hashish/internal/contracts/image_fit.v) and [combined checks](../../test/verification/image_steps.v) cover pixel and wire budgets, index bounds, reflection, resize bounds, format choice and nested tool isolation. These proofs assume accurate decoder observations. They exclude the codecs, floating-point sampling and provider acceptance.

Reproduce from the repository root with V, GCC, Z3, Node 24 and a trusted Pi checkout. Install the test dependencies in a clean checkout when using `npm ci`. The V tests also work offline against the saved comparison results.

```sh
npm ci --prefix test/integration --ignore-scripts --no-audit --no-fund
node --disable-warning=ExperimentalWarning scripts/vroom-images-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-plugin-testing-conformance.mjs ../pi --check
v -cc gcc hashish/internal/roomimages/processor_test.v
v -cc gcc hashish/testing/worker_images_test.v
node --disable-warning=ExperimentalWarning scripts/vroom-workspace-files-conformance.mjs ../pi --check
v -cc gcc hashish/internal/roomfiles/workspace_test.v
VROOM_IMAGE_BENCH=1 VROOM_IMAGE_LARGE=1 v -prod -cc gcc hashish/internal/roomimages/fit_test.v
v -cc gcc run examples/vroom/image-inputs
bash scripts/verify.sh
```

[Raw measurements](image-measurements.json) cover Linux x86-64 with V 0.5.3 `396bde5` and GCC. These are in-memory timings in an optimized build, with ten warmups and 100 samples per operation. Percentiles use the nearest rank. Other compiler and verification jobs were active, so these figures include contention.

| Operation | Median | p95 | p99 |
|---|---:|---:|---:|
| Resize 400×100 PNG to 200×50 | 9.506 ms | 58.778 ms | 106.699 ms |
| Rotate 40×30 JPEG | 0.124 ms | 0.626 ms | 0.927 ms |
| Fit a noisy 64×64 PNG to 8,000 bytes | 1.338 ms | 2.550 ms | 5.039 ms |
| Reject a truncated PNG | 101 ns | 149 ns | 758 ns |

In one additional trial, the optimized build prepared a 1920×1080 BMP chart at 960×540 in 353 ms. It produced 83,448 base64 bytes. A 25,165,878-byte source was omitted before decoding. The sample size for the large chart is one per build.

## Git review

The [Git suite runner](../../scripts/vroom-git-suites.mjs) executes the original tests in all four pinned files together with the [folder runner](../../scripts/vroom-git-conformance.mjs). Seven backend tests run twice on real disposable repositories, first with Pi and then with the V review host. On V the adapter supplies the approved root, refreshes the selection handle and checks native refusals before mapping them to the source test’s missing-root or invalid-range result. V does not disclose the underlying Git error. The seven tests made 16 successful stack reads, seven file reads, three patch reads and three refused requests.

The four original parser tests emit [five observations](../../hashish/internal/roomgit/testdata/pi-git-suites.json). The [V replay](../../hashish/internal/roomgit/pi_suites_test.v) checks the parsed log rows, rename paths, text and binary counts and a sorted display with missing counts. Pi’s printed example has placeholder IDs. The native live timeline retains its full-ID and prefix checks, NUL record boundaries and exact pairing of both rename paths. The [catalog test](../../hashish/internal/roomlocale/page_test.v) checks both English keys and substitution with a second catalog. The eight language packs include the two Git messages as plain text templates. Raw command failures remain private.

The [Git contracts](../../hashish/internal/contracts/git_review.v) and [sequence checks](../../test/verification/git_steps.v) cover revision prefixes and paired counts. The focused V and Z3 run included existing Git checks, tool switches, code mode, model tools, session locations and session providers. It proved 458 conditions in 72 functions with zero counterexamples, skips, cached results or unknowns. This total includes the 280 model and session conditions reported above.

The [native review host](files.md#git-review) matched the [pinned Pi backend](../../scripts/vroom-git-conformance.mjs) on 13 revision stacks, 13 change lists and 10 complete patches. Both runners build the same disposable repositories with fixed author and commit dates. The comparison substitutes a logical root and a fixed time for the working row. Vroom's extra selection digest is tested separately.

The [integration tests](../../test/integration/git-review.test.mjs) cover unborn and detached branches, local and remote bases, staged and working edits, selected commits, binary changes, renames, missing final newlines and new folder grouping. They also exercise access withdrawal, status and branch changes, protected paths, credential checks, filter suppression, index preservation, literal names and a multibyte patch above 1 MiB. The [unit tests](../../hashish/internal/roomgit/review_test.v) check malformed records, ordering, truncation and limits.

The [folder replay](../../hashish/internal/roomgit/groups_test.v) compares nine observations from all six original Pi folder tests. They check counts from the selected folder, mixed additions and edits, the first 100 additions, a chain of single children and exact path boundaries. V also checks an empty first level, ordering and the 64-component workspace limit, including the file. The [level contract](../../hashish/internal/contracts/git_review.v) and [selection proofs](../../test/verification/git_steps.v) cover the relative index and refusal to fold an existing folder, a changed folder or one already grouped. They assume correct counts and Git tree answers.

To reproduce on Linux, set `../pi` to a trusted checkout containing the pinned objects. On Windows use the corresponding `.exe` paths. The comparison uses `VROOM_REVIEWER` when set. Otherwise it builds an isolated reviewer with `VEXE` or the repository’s `.tools/v/v` compiler. Omit `VROOM_GIT_BENCH=1` to run only the integration suite.

```sh
mkdir -p bin
v -cc gcc -o bin/git-review test/integration/git_review
VROOM_REVIEWER=bin/git-review node --disable-warning=ExperimentalWarning scripts/vroom-git-conformance.mjs ../pi --check
v -cc gcc hashish/internal/roomgit/pi_suites_test.v
v -cc gcc hashish/internal/roomlocale/page_test.v
v -cc gcc hashish/internal/roomgit/review_test.v
VROOM_GIT_BENCH=1 v -cc gcc hashish/internal/roomgit/groups_test.v
VROOM_GIT_BENCH=1 node --test --test-concurrency=1 test/integration/git-review.test.mjs
bash scripts/verify.sh
```

The [timing samples](git-measurements.json) use Linux x86-64, V 0.5.3 `396bde5`, Git 2.56.1 and Node 24.22.3. Each operation starts a native host and includes permission checks, local Git processes and parsing the result. The Billing repository has one branch commit, a working edit and an untracked file. Two warmups precede 20 measured trials per operation. The p95 column uses the nearest rank. Compilation and proof jobs ran concurrently. Use these numbers as a small local workload baseline.

| Operation | Median | p95 | Maximum |
|---|---:|---:|---:|
| Open branch history | 60.7 ms | 83.6 ms | 98.6 ms |
| List changed files | 118.9 ms | 157.5 ms | 183.6 ms |
| Read a patch | 125.1 ms | 159.5 ms | 177.9 ms |

The [folder measurements](git-folders-measurements.json) cover 2,000 additions in 20 separate folders and 20 modified notes under Billing. Across 100 in-memory samples after ten warmups, the median was 6.89 ms and p95 was 14.00 ms. Every iteration produced 20 folder entries and kept all 20 notes visible. This measures candidate selection, chain collapse, sorting and file filtering. It excludes setup, process startup and Git I/O.

The same run repeated the small Billing repository benchmark above. Median and p95 were 106.3 and 167.9 ms for branch history, 215.2 and 374.0 ms for changed files, and 237.4 and 428.5 ms for a patch. These times were higher while the verifier, compiler and signed-in integration tests ran concurrently. The workloads do not isolate the cause of the difference.

The verifier discharged 146 obligations across ten [production decisions](../../hashish/internal/contracts/git_review.v) and 24 across eleven [sequence models](../../test/verification/git_steps.v). These cover authorization, range selection, parent choice, process limits, exit codes, protected renames, grouping, untracked counts and result sizes. The proofs assume accurate host observations. The integration suite exercises Git, native process handling, the filesystem and parsers.

### Changes pane

The [pinned runner](../../scripts/vroom-changes-pane-conformance.mjs) executed 14 original tests in five VCS files. It supplied the actual Pi conversation key validator and recorded operation order for each queue. The [V replay](../../hashish/internal/roomgit/changes_pane_test.v) uses those results, including exact markup and UTF-16 character positions.

| Behavior | Scope |
| --- | --- |
| Routes and file trees | 14 paths and five trees, including invalid keys, a folded chain, a newly added folder, a restricted subtree and non-ASCII sorting. Extra negative cases reject duplicate leaves, a file with children, out-of-scope paths and count overflow. |
| Word highlights | 13 line pairs and five patches, including emoji, combining marks, the 400-token limit and the threshold for rewritten lines. Two escaped review prompts matched byte for byte. |
| Loads | The three original queue traces cover capacity, failed load recovery and an aborted waiter. Native tests also stop at the instant a permit transfers, cancel twice, reject reuse and discard an in-flight response. |
| Verification | The [eight production decisions](../../hashish/internal/contracts/git_pane.v) and [two sequence checks](../../test/verification/git_pane_steps.v) proved 76 obligations with no unknowns, skips or counterexamples. These are decisions about routes, size bounds, ranges and permits. Checks of thread scheduling, Git execution and text rendering use tests. |
| Latency | On Linux x64 with GCC and concurrent builds, 1,000 short line comparisons after 100 warmups took 17.45 µs at p50, 82.58 µs at p95 and 2.89 ms at p99. These timings cover word comparison only. |

The [Git integration tests](../../test/integration/git-review.test.mjs) compare direct and queued results, cancel a dismissed request, rotate a grant and remove access between admission and dispatch. The [native example](../../examples/vroom/git-review/main.v) exercises the public API on a disposable local repository. Set `VROOM_GIT_BENCH=1` for 20 timing samples per operation after two warmups. The benchmark compares each queued patch with the direct response.

See also [session Git comments](#session-git-comments) and [interactive Changes](#interactive-changes) for the session service and browser replays.

```sh
node scripts/vroom-changes-pane-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/internal/roomgit/changes_pane_test.v
.tools/v/v -cc gcc -o bin/git-review test/integration/git_review
node --test --test-concurrency=1 test/integration/git-review.test.mjs
```


### Session Git comments

The [session runner](../../scripts/vroom-git-comments-conformance.mjs) runs all nine original callbacks from the pinned `vcs-object.test.ts`. It uses the upstream repository setup and swaps the test server for a [native V process](../../test/integration/git_review/main.v) per call. The fixture maps physical folders to logical roots, translates refusals, and supplies the current V review token for an explicit range. The host uses synthetic principals. These tests do not contact a production identity provider.

The [native tests](../../hashish/internal/roomgitcomments/comments_test.v) stop after queue admission and before acknowledgement. They reopen both stores, check that the model sees one copy and that later and other users' drafts remain unsent. Additional checks cover revocation at commit, independent product and session scopes, removal of an entire thread, and clipping a quote before a supplementary character. The [integration suite](../../test/integration/git-review.test.mjs) uses a temporary Git repository to exercise real path checks, grant rotation and delivery.

The [decision contracts](../../hashish/internal/contracts/git_comments.v) and [sequence proofs](../../test/verification/git_comments_steps.v) discharged 67 obligations in eight functions with no counterexamples, unknowns, skips or cache hits. They cover author selection, draft preservation, mutation of a frozen batch, delivery after access loss and ordering through clock rollback. The Git process, SQLite driver and durable queue are outside this proof boundary.

With 21 comments in a private SQLite store on Linux x64, 20 samples measured 5.45 ms at p50 and 13.44 ms at p95 to reopen and list. Editing one comment took 3.93 ms at p50 and 8.58 ms at p95. The test used V 0.5.3 `396bde5` with GCC and concurrent compilation and proof jobs. The nearest-rank timings exclude Git discovery and queue delivery.

```sh
mkdir -p bin
.tools/v/v -cc gcc -o bin/git-review test/integration/git_review
VROOM_REVIEWER=bin/git-review node --disable-warning=ExperimentalWarning scripts/vroom-git-comments-conformance.mjs ../pi --check
VROOM_COMMENT_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomgitcomments/comments_test.v
node --test --test-concurrency=1 test/integration/git-review.test.mjs
```

### Interactive Changes

The [comparison](../../scripts/vroom-git-pane-conformance.mjs) runs all 29 original Changes pane callbacks from `changes-pane.stand-ins.test.tsx` in an isolated browser. The page fixture replaces the Pi mount, RPC transport, identity, translation environment and test helpers. The [V controller](../../hashish/internal/roomgitpane/pane.v) selects ranges, schedules reads, processes replies, retains draft state and returns escaped HTML. The [test-only browser adapter](../../test/integration/git-pane-fixture.mjs) applies keyed updates, dispatches input and simulates the upstream delayed file, patch and save responses. Assertions run in the browser against its actual DOM. A separate [workspace check](../../test/integration/git_pane/local.v) uses Git and SQLite to select a changed line, reopen a saved draft, attach a reply and refuse access after revocation.

The range suite has six cases. The ten editor cases include stale reads, retained keyboard focus, detached lines and late saves. Three cases cover full context, and ten cover file selection, lazy loading, refresh failures and count display. Long code lines scroll horizontally. This addressed a WebKit timeout on a single unbroken line in the large patch case.

| Linux x64 engine | Original cases passed | V frames | Median | p95 | Large patch case |
| --- | ---: | ---: | ---: | ---: | ---: |
| Chromium | 29 | 280 | 4.00 ms | 14.81 ms | 1.66 s |
| Firefox | 29 | 280 | 2.98 ms | 15.91 ms | 0.84 s |
| WebKit | 29 | 280 | 5.73 ms | 26.56 ms | 2.27 s |

The frame measurements use nearest ranks for a local JSON request, V update and response, excluding Git calls and browser paint. The large patch measurement includes browser interactions, fixture delays and rendering. These runs used V 0.5.3 `396bde5` and GCC with concurrent builds. Browser runs use synthetic page services and do not establish production login, native phone accessibility or visual equivalence.

Five [native tests](../../hashish/internal/roomgitpane/pane_test.v) cover shifted ranges, close and revocation, stale or duplicate frames, a four-read bound, partial patches, escaping and save retries. The [five new decisions](../../hashish/internal/contracts/git_reader.v) and [five sequence checks](../../test/verification/git_reader_steps.v) add 60 proof obligations. The uncached joint run covered Git history, pane behavior, comments and workspace access. All 436 obligations across 61 functions passed, including 376 previously checked obligations. The sequence checks include revoking a grant between selection and commit, retaining a draft through refresh and refusing a frozen delivery after a permission change.

All ten VCS test files now have direct [source references](bundled-replay.md). The remaining bundle still requires behavioral replay. Run the following from the repository root with Node 24, the [browser dependencies](../../test/integration/package.json), the chosen Playwright engines and the pinned Pi checkout.

```sh
mkdir -p bin
.tools/v/v -cc gcc -o bin/git-pane test/integration/git_pane
.tools/v/v -cc gcc hashish/internal/roomgitpane/pane_test.v
for browser in chromium firefox webkit; do
  VROOM_PANE_BROWSER="$browser" VROOM_GIT_PANE=bin/git-pane node --disable-warning=ExperimentalWarning scripts/vroom-git-pane-conformance.mjs ../pi --check
done
```

## Mention delivery

The [comparison](../../scripts/lib-pinned-mention-worker.mjs) runs 28 callbacks from the pinned Mentions worker suite. The upstream code builds the message, applies slash rewrites, expands references, answers composer checks and formats the harness draft. A local registry, synthetic identities and model sink replace the surrounding service. The replay uses the real ten-second deadline. The [V tests](../../hashish/internal/roommentions/worker_test.v) compare all 22 inputs, including the sender, rewritten text, UTF-16 offsets, subject data, block counts, content, images and outcomes. They compare the stored entries again after reopening SQLite.

| Boundary | Observed behavior |
| --- | --- |
| Access | Composer checks require a person with Send. Withdrawing access after a check prevents reading the content. An unavailable reference keeps its public identifiers. An unknown type stores a null subject. |
| Read limits | One shared deadline covers the reads. Up to 20 references expand and the rest retain their IDs. More than 100 refuse the send. Each read gets up to 50 KiB, 2,000 lines and one image. The input allows 200 KiB of mention text, including tags, and four images. |
| Failure and reload | An expired read retains the timeout reason even if its reader later throws. A stalled read cannot drop a faster neighbor. A reload either finishes one input during the grace period or cancels the send without publishing a record. |
| Persistence | The [typed input transaction](../../hashish/internal/durable/input_commit.v) writes the entry and scoped receipt together. The first transaction also installs the prompt. The 200 KiB case survives reload. A raw command larger than 64 KiB is refused. Native records keep the four MiB record ceiling. |
| Retries | An observed request returns an empty duplicate receipt. A second handle winning a concurrent commit also suppresses delivery from the losing worker. Distinct principal, product, room, session and conversation streams are isolated. |

The [public example](../../examples/vroom/workspace/main.v) uses the [workspace file binding](../../hashish/internal/roomfiles/mentions.v). It checks and submits an authorized search result, retries with the same request ID and denies a private path. The worker admits one call at a time per handle. Host policy and location lookups must be local and bounded. Reader and rewrite callbacks must observe cancellation. An unresponsive callback keeps its slot until it returns. The worker caps these slots at 20. The local receipt covers storage. External model acknowledgement, the full browser composer and a production remote machine still need integration coverage. The worker comparison does not close acceptance check 06.13.

### Proof scope

The [decision contracts](../../hashish/internal/contracts/mention.v) and [composition checks](../../test/verification/mention_steps.v) passed 65 proof conditions across 12 functions. A joint run with workspace grants and file lookup passed 211 conditions across 35 functions. Both runs recorded zero disproved, unknown, skipped or cached checks. They cover admission, generation changes, cancellation, byte and image limits, sequencing and transaction bounds. The scheduler, host implementations, encoders and SQLite are exercised separately.

The full uncached verification of [477eed3](https://github.com/HashWarlock/hashish/commit/477eed35d555e9250236769682e260d39876d9a1) completed 16 passes in 4,804 seconds. Counting each source file and function once gives 23,379 conditions across 3,299 functions. The 516 proof source files still match by SHA-256. The joint run checks the four added files and repeats 60 existing conditions. Combined evidence covers **23,530 conditions across 3,322 functions in 520 V files**. These totals combine the baseline and the focused run. A fresh full run on this revision is separate.

```sh
node scripts/vroom-mention-conformance.mjs "$PI" --check
HASHISH_MENTIONS_BENCH=1 v -cc gcc hashish/internal/roommentions/worker_test.v
v -cc gcc run examples/vroom/workspace
bash scripts/verify.sh
```

The final native run on Linux x64 passed six V test functions. Compiler checks passed for Windows x64 and ARM64, macOS x64 and ARM64, and Linux ARM64. Native execution on those targets remains a separate check.

[Measured samples](mention-delivery-measurements.json) use V 0.5.3 (`396bde5`), GCC 14.2 and a private SQLite stream on temporary memory-backed storage. After ten warm-ups, the benchmark alternates 100 new inputs and 100 retries on the same handle. Each input contains one synthetic text reference. These timings include authorization and local storage. Other builds ran concurrently. Production disk latency, network calls and model generation are outside the measurement.

| Operation | Median | p95 | p99 |
| --- | ---: | ---: | ---: |
| Submit and commit | 176.326 ms | 252.347 ms | 264.273 ms |
| Retry an observed request | 0.260 ms | 5.157 ms | 6.203 ms |

## Workspace search and completion

The [Pi comparison](../../scripts/lib-pinned-lookup.mjs) runs the original eight ranking, eleven search and nine single-directory completion callbacks. Pi’s `NodeDirReader` reads a synthetic POSIX volume. The replay runs the actual deadline, cancellation, ranking, schema and link checks. It uses in-memory directory entries, metadata and targets in place of a live daemon.

The [native tests](../../hashish/internal/roomfiles/lookup_test.v) compare 83 scores, two group orderings, 18 ordered responses and nine boundary reports. The tests compare dotted names before applying the [workspace access rules](files.md#search-a-workspace), then check that protected names stay out of public results. Mounted folders on Linux also exercise directory traversal, FIFO and symlink omission, early termination before name filtering, authorization changes and native fallback.

A trusted index can return partial listings or pre-resolved link targets. Tests inject delayed calls, reclaim all eight worker slots after cancellation and discard results received after the two-second deadline. A 1,003-file mount checks a full 1,000-entry batch followed by a short final batch. The stalled-reader test keeps the completed batch at the deadline and withholds it when the user cancels. These tests do not establish live remote daemon or browser editor parity.

The [lookup rules](../../hashish/internal/contracts/file_lookup.v) and [composed checks](../../test/verification/file_lookup_steps.v) proved 77 and nine conditions respectively. Including the existing workspace grant rules, `v verify` proved 146 conditions across 23 functions with zero skipped, unknown, disproved or cached. The proof covers the decision functions for limits, index validation, target eligibility, score ordering, cancellation and release. Native calls, scheduling and trusted host responses use runtime tests.

```sh
node scripts/vroom-mention-conformance.mjs "$PI" --check
v -cc gcc hashish/internal/roomfiles/lookup_test.v
HASHISH_WORKSPACE_LOOKUP_BENCH=1 v -cc gcc hashish/internal/roomfiles/lookup_test.v
bash scripts/verify.sh --recovery
bash scripts/verify.sh --sequences
```

The [local measurements](workspace-lookup-measurements.json) use a shared Linux x64 builder, V 0.5.3 (`396bde5`), GCC 14.2, ten warm-up iterations and 100 measured calls per operation. Authorization and the worker are included. Concurrent builds and verification were active. These are local observations without a network, browser or model call.

| Operation | Median | p95 | p99 |
| --- | ---: | ---: | ---: |
| Search 200 files in ten subfolders | 83.97 ms | 266.94 ms | 375.95 ms |
| Complete one name in a folder of 20 files | 16.22 ms | 56.30 ms | 98.52 ms |

## Native workspace files

The [viewer replay](../../hashish/internal/roomfiles/viewers_test.v) checks 15 original Pi callbacks from the hidden name, file type and viewer selection suites. The generator runs the pinned assertions with local test functions and records the returned values. V compares 23 visibility decisions, 73 names, all 41 MIME declarations, the ordered image, audio, video and HTML lists, host overrides and eight viewer selections. The [workspace example](../../examples/vroom/workspace/main.v) selects the Markdown and text tabs for a review file through the public API.

The tests also check duplicate IDs, invalid registrations and restricted files when listing with hidden entries enabled. The [selection API](files.md#choose-file-viewers) returns names only. These tests do not mount browser viewers, run plugins, execute HTML or inspect media bytes.

The [source comparison](../../scripts/vroom-workspace-files-conformance.mjs) runs pinned Roam file expansion, folder reads, path checks, Markdown and message placement with synthetic machine and document adapters. The [V replay](../../hashish/internal/roomfiles/workspace_test.v) uses two directory roots and a saved Vroom. It compares 24 listings, 34 reads and 40 complete messages, including two different model IDs at the native callback. Separate tests cover the text-only receiver, links, credential markers, expiry, changed grants, revocation while waiting for a reply and failure without partial delivery. External provider processing, resizing and remote machine login remain separate checks.

```sh
node scripts/vroom-workspace-files-conformance.mjs ../pi --check
v -cc gcc hashish/internal/roomfiles/viewers_test.v
HASHISH_WORKSPACE_FILES_BENCH=1 v -cc gcc hashish/internal/roomfiles/workspace_test.v
v -cc gcc run examples/vroom/workspace
bash scripts/verify.sh --recovery
```

The native jobs report raw nanoseconds and p50, p95 and p99 after ten warmups and 100 measured runs per operation. Each iteration lists 205 entries, reads a text file on the second mount, then delivers a PNG, the second mount's text and the latest Markdown to a local receiver. The send includes reauthorization and serialization. It excludes network and inference time.

The [contracts](../../hashish/internal/contracts/workspace.v) and [sequence proofs](../../test/verification/workspace_steps.v) cover admission, expiry, downgrade, lease replacement, image eligibility, file size, folder counts and line budgets. Filesystem handles, actual time, path validation, decoders, grant callbacks and provider I/O are tested outside the proof.

## Private session search

The [session benchmark](../../hashish/internal/roomsearch/session_host_test.v) records 10 warmups and 100 measured iterations for one private Billing conversation. Each iteration appends the same synthetic invoice message, verifies the worker's newest match and opens the reader's exact result. Both queries request five hits. The CI job validates the raw nanosecond samples and recalculates p50, p95 and p99 independently for append including indexing, worker search and person search including provider selection. The corpus grows from one to 110 entries. Timings exclude startup, initial attachment, browser rendering and network transport.

Run the [example and tests](search.md#private-session-search) with a local SQLite build that supports FTS5 and JSON. The [contracts](../../hashish/internal/contracts/session_search.v) and [sequence checks](../../test/verification/search_steps.v) cover admission, cursor progress, replay, trim, revocation, removal and reloading. The proof boundary excludes SQLite, I/O, callbacks, authorization data and the text parser. Those paths are tested separately.

## Concurrent map edits

The [two-launcher test](../../test/integration/map-conflicts.mjs) saves different cards concurrently and submits five stale edits. The browser checks the warning and explicitly repeats a move, a connection and a removal from refreshed state. Both launchers restart. Each then refuses a stale edit, saves a fresh one and reads the same final map. The test uses a synthetic portfolio on one machine.

The [native store tests](../../hashish/internal/layout/layout_test.v) cover simultaneous writes, migrations and rollback. Run `bash scripts/verify.sh --recovery` for the [revision rules](../../hashish/internal/contracts/layout.v) and [competing edits, independent keys and reconnect sequences](../../test/verification/layout_steps.v). The proofs assume atomic commits and correct key selection. Native and browser tests exercise those assumptions.

## Product roles and owner grants

Run `HASHISH_GRANT_BENCH=1 .tools/v/v -cc gcc hashish/internal/storage/owner_grants_test.v` to measure a fresh lookup at the maximum of 128 direct grants with 64-byte aliases. Each timed call opens and closes the product store, validates the path and schema, and loads the latest revision. CI checks every returned list, then recomputes p50, p95 and p99 from 100 samples after ten warmups. Sign-in, policy compilation, owner edits and rendering are outside this timer.

The [signed-in test](../../test/integration/role-access.mjs) exercises permission changes on an open map. [Native tests](../../hashish/internal/engine/harness_test.v) exercise workflow discovery, delegation and revocation over a live MCP session. [Store tests](../../hashish/internal/storage/owner_grants_test.v) cover concurrency, interrupted writes, restart, unsafe paths and isolation across products and approvals.

### Radius roster refresh

The [signed-in Linux test](../../test/integration/radius-roster.mjs) uses a disposable OAuth issuer and two separate OS keyrings. It synchronizes the directory twice, exercises Vroom and tool discovery, and checks that a delayed response cannot reconnect a disconnected organization. An open map loses room data after group removal or expiry and regains it on a verified refresh. The [source comparison](../../scripts/vroom-roster-conformance.mjs) runs Pi's roster parser, schema checks and refresh loop through 19 synthetic passes. The [V test](../../hashish/internal/roomroster/directory_test.v) checks the resulting people, groups, retry intervals and sustained failure reports.

For a local sample with 1,001 people, 1,001 membership links and one role grant, the database refresh took 21.21 ms at p50 and 31.93 ms at p95. The indexed lookup took 0.635 ms at p50 and 1.416 ms at p95. These are nearest ranks over 30 runs after three warmups on Linux x86-64 with V 0.5.3 (396bde5) and GCC during other checks. The refresh includes both SQLite transactions and a new connection for each. Lookup includes opening and checking the store. The sample excludes network, OAuth, response parsing and the final broker decision.

```sh
VROOM_ROSTER_BENCH=1 v -nocache -cc gcc -cflags '-pipe' hashish/internal/storage/roster_test.v
```

### Browser pairing

The [reference comparison](../../scripts/vroom-device-link-conformance.mjs) exercises Pi’s one-time sign-in service with synthetic identities and a controlled clock. The [native tests](../../hashish/internal/canvas/device_pair_test.v) replay 32 decisions at issuance and around the ten-minute deadline and compare four origin choices. They also race eight attempts against one link, switch accounts, deny mixed credentials, check the tab limit and revoke active and pending access.

The [browser check](../../test/integration/browser-pairing.mjs) runs in the signed-in map suite when `HASHISH_VROOM_BROWSER=1`. It uses isolated Chromium profiles, a test OAuth issuer and a temporary system keyring. It checks the full principal, replay denial, revocation, URL cleanup, browser storage and the audit trail. This covers a second browser on one computer. Cross-host enrollment remains open.

To repeat the local benchmark, run `VROOM_PAIR_BENCH=1 .tools/v/v -nocache -cc gcc -cflags '-pipe' hashish/internal/canvas/device_pair_test.v`. Each sample includes in-memory HTTP parsing, the listener lock, credential checks, an identity stub and response construction. The paired call uses an echo handler. The timings exclude sockets, browser rendering, the OAuth service, keyring and audit writes. These are 100 rounds after ten warmups with V 0.5.3 on a shared Linux x86-64 runner during compilation and verification.

| Operation | Median | p95 |
|---|---:|---:|
| Issue link | 328.9 µs | 1,968.3 µs |
| Redeem link | 77.0 µs | 962.5 µs |
| Check paired API call | 60.5 µs | 994.0 µs |
| Disconnect | 54.0 µs | 1,015.2 µs |

### Signed-in invitations

The [Pi comparison](../../scripts/vroom-invitations-conformance.mjs) runs the pinned redemption, role assignment, withdrawal and eligibility code with synthetic people, one workspace and a controlled clock. Its 20 viewer and editor traces cover first use, the last valid millisecond, the deadline, expiry, replay, loss of authority, removal of the recipient and withdrawal before and after acceptance. The V [storage tests](../../hashish/internal/storage/invitations_test.v) compare the decisions, race two writers and check rollback after uncommitted changes. The [live test](../../test/integration/role-access.mjs) uses separate OAuth sessions, isolated system keyrings and an open product map.

The [production contracts](../../hashish/internal/contracts/invitation.v) cover 34 obligations across nine functions. The [seven sequence models](../../test/verification/invitation_steps.v) add 15 checks. The proofs assume truthful identity, clock, policy and transaction inputs. SQLite, OAuth, filesystem permissions and the V runtime are tested separately.

Run `VROOM_INVITE_BENCH=1 .tools/v/v -nocache -cc gcc -cflags '-pipe' hashish/internal/storage/invitations_test.v`. This Linux x86-64 run with V 0.5.3 recorded 100 rounds after ten warmups on a shared runner during verification. Each operation reopens the private store. The timed writes include synchronous commits. Timings exclude sign-in, CLI startup and policy checks. They describe this run only.

| Storage operation | Median | p95 | Maximum |
|---|---:|---:|---:|
| Issue | 5.092 ms | 25.663 ms | 114.184 ms |
| Accept | 5.049 ms | 19.112 ms | 135.445 ms |
| Read active invitation | 0.479 ms | 1.973 ms | 10.904 ms |
| Withdraw | 6.441 ms | 22.072 ms | 57.548 ms |

## Model tool discovery

The [pinned discovery comparison](../../scripts/vroom-tool-discovery-conformance.mjs) exercises five synthetic catalogs over 17 traces. It checks 45 searches, 11 misses, 104 loaded names, 71 model offers and nine explicit follow-up reads. Search alone never runs a matched tool. The [V replay](../../hashish/internal/toolsearch/tool_discovery_conformance_test.v) checks the order of declarations and removal of already loaded candidates.

Run `HASHISH_MODEL_DISCOVERY_BENCH=1 .tools/v/v -cc gcc hashish/internal/engine/model_discovery_test.v` to measure a search with 31 eligible aliases and eight matches. The timer covers the in-memory broker checks, candidate digest, ranking, expansion, credential scan and sealing the continuation. It excludes sign-in, reopening the product, durable checkpoints and provider latency. The test checks identical output on each iteration. CI recalculates p50, p95 and p99 from 100 samples after ten warmups on each native target.

The [integration fixture](../../test/integration/model-tools.mjs) checks consent, replay, usage, a second search after a miss, rejected guesses and unchanged selections when saving is off. It also starts in a fresh room with no saved tools and checks a released prompt after an owner withdraws a grant. The worker must decline it without publishing the prompt, opening a model request or recording usage. [Recovery tests](../../hashish/internal/durable/tool_round_test.v) replace leases after a search proposal and after the read result.

### Saved tools and search in one prompt

The [signed-in fixture](../../test/integration/model-tools.mjs) forks a branch containing a saved catalog read and a statistics tool. Only the catalog read accompanies search. The fixture checks a saved read followed by a search and a newly discovered read under one limit. It also checks swapped digests, independent saving, replay, provider and transcript privacy, and a held prompt after grant revocation. [Browser checks](../../test/integration/canvas-ui.mjs) cover the optional selection and its reset when the approval changes.

Run `HASHISH_COMBINED_BENCH=1 .tools/v/v -cc gcc hashish/internal/engine/model_discovery_test.v` to measure a saved read followed by a search. The catalog has 31 eligible aliases. Eight are available immediately and the search adds eight more. Each sample times both steps together, including sealing both continuations. The benchmark runs ten warmups and 100 measured samples. It excludes sign-in, durable writes and provider latency.

### Saving matches across prompts

The [pinned branch comparison](../../scripts/vroom-tool-branches-conformance.mjs) runs six Pi sessions in memory. It covers 32 prompts, 26 searches, seven misses, 20 loaded names, 58 offers, 11 historical forks and four resets. The [V replay](../../hashish/internal/toolsearch/tool_branches_conformance_test.v) supplies branch history and checks search results, load order and visibility. In two offers, Pi appends a restored declaration to the transcript while resolving tools in their original order.

[SQLite tests](../../hashish/internal/durable/tool_matches_test.v) check forks before and after a save, recovery at both checkpoints, manual clears, stale leases, denied access, isolation between users and the 32-name limit. [Signed-in checks](../../test/integration/model-tools.mjs) read the selection from a new process before the next model request and check fresh permission for later reads. [Browser checks](../../test/integration/canvas-ui.mjs) exercise the opt-in and its reset on desktop and mobile.

Run `HASHISH_MATCH_SAVE_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/tool_matches_test.v` to time a private save that adds eight aliases to 24 existing names. The timer covers reading the snapshot, checking the lease and result, merging names and committing the selection and activity in SQLite. The test uses a stub for live authorization. Setup, discovery, provider calls and checks of the saved order and duplicate replay are outside the timer. The [native workflow](../../.github/workflows/native.yml) checks 100 samples after ten warmups and recomputes nearest-rank p50, p95 and p99 in nanoseconds.

## Model catalog reads

The [pinned tool call comparison](../../scripts/vroom-tool-call-conformance.mjs) exercises 85 admissions and 360 recovery decisions, including 12 safe reruns. Nine additional examples document coercions in Pi that Vroom rejects. The reference harness simulates the execution boundary. [Native tests](../../hashish/internal/durable/tool_round_test.v) exercise real commits, two interrupted leases, cancellation, stale writes, private state and usage. [Engine tests](../../hashish/internal/engine/tool_round_test.v) cover all three reads, changed digests, revoked grants and credential-bearing sources. The [signed-in test](../../test/integration/model-tools.mjs) runs a synthetic loopback provider and the compiled V worker. It checks a three-read conversation, independent approval limits, rejected repeated IDs, usage, private state and replay. A second authenticated account grants the lookup skill and revokes it while the model prepares a follow-up. The test requires the worker to stop before another catalog read.

The [pinned loop comparison](../../scripts/vroom-tool-loop-conformance.mjs) exercises 28 traces with 60 reads, including ten interrupted requests. [V tests](../../hashish/internal/durable/tool_loop_conformance_test.v) replay the ordered results, lease changes and metered usage. In four cases Pi reaches its turn limit after the last read. The comparison checks the shared prefix and separately tests Vroom's final answer.

Run `HASHISH_TOOL_ROUND_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/tool_round_test.v` to time two sequences in fresh rooms. The first measures a single intent and result. The second measures four consecutive reads with eight commits, including metering and validation of earlier requests. Each sequence has ten warmups and 100 measured samples. CI recomputes the median, p95 and p99 from the recorded nanoseconds on each native target. Model latency, catalog execution, room creation, claiming and final response settlement are outside the timer.

The same command measures 278 one-byte argument frames from the [pinned fixture](../../hashish/internal/durable/testdata/pi-partial-tools.json). Each sample builds 18 snapshots, one every 16 frames and one at the end. The timer covers assembly and parsing in memory. It excludes provider and database latency. CI checks all 100 samples after ten warmups and verifies the median, p95 and p99 against the sorted nanoseconds.

The [argument tests](../../hashish/internal/durable/tool_round_test.v) compare 361 prefixes across three inputs, 54 chunk schedules and six interruption points against the [pinned parser](../../scripts/vroom-partial-conformance.mjs). Each interruption is exercised on abort, lease expiry and failure. The [signed-in test](../../test/integration/argument-recovery.mjs) kills a worker after a save and checks recovery under a new lease, one read, one answer and no public argument disclosure.

## Deferred tool search

The [Pi comparison](../../scripts/vroom-tool-search-conformance.mjs) executes tool discovery on 14 synthetic catalogs. V replays 137 calls, including 14 misses and five invalid requests. Another 48 loads and 72 visibility snapshots cover ordering, explicit lists, removals, duplicate names and tools that disappear and return. The [scope and limits](tool-search.md#comparison-with-pi) explain where tokenization can differ.

[Broker tests](../../hashish/internal/engine/tool_search_test.v) check grants and exclusions before ranking. [Storage tests](../../hashish/internal/durable/tool_selection_test.v) cover principal separation, exact retries, conflicts, compaction, reset and historical forks. [Signed-in tests](../../test/integration/tool-search.mjs) run the local worker and inspect what a queued follow-up receives after selection changes. [Browser tests](../../test/integration/canvas-ui.mjs) check mobile and desktop confirmations and opt-in. The [signed-in mobile check](../../test/integration/vroom-quality.mjs) takes the same chat commands through the compiled host.

Run `HASHISH_TOOL_SEARCH_BENCH=1 .tools/v/v -cc gcc hashish/internal/toolsearch/bench_test.v` from the repository root. The [benchmark](../../hashish/internal/toolsearch/bench_test.v) measures indexing, ranking and response construction over 256 tools. Each schema has a referenced definition. All candidates match one term, 16 match the full query, and each iteration must return the same eight names in order. The native workflow checks the 100 samples after 10 warmups, independently recomputes nearest-rank p50, p95 and p99 in nanoseconds, and logs the raw batch for each platform. Timing excludes registry loading, authorization, persistence and rendering.

## Unicode tool search

The [reference runner](../../scripts/vroom-segmentation-conformance.mjs) loads the pinned ranking module directly from Git. The [V replay](../../hashish/internal/toolsearch/segmentation_test.v) compares all 227 token sequences and normalized names, plus ordered matches for 75 queries across eight catalogs. Ten return no tools. The tests include Chinese, Japanese, Thai, Korean, mixed-case identifiers, supplementary characters, accents in both normalization forms, Turkish dotted I and Greek final sigma.

[Native tests](../../hashish/internal/nativeicu/words_test.v) cover embedded zeroes, non-BMP case conversion, malformed surrogate pairs, size limits and four concurrent iterators. The [engine test](../../hashish/internal/engine/tool_search_test.v) checks that denied descriptions cannot change the selected tool or appear in its result. Revocation removes a previously selected tool from the next offer.

The [five contracts](../../hashish/internal/contracts/segmentation.v) prove 62 obligations on capacity, status codes, output lengths, character categories, word boundaries and distinct query limits. The [five sequence models](../../test/verification/segment_steps.v) prove 18 more on conversion, progress, end-of-input, duplicate terms and overflow. The proofs assume ICU supplies accurate text and boundary observations. They do not verify ICU dictionaries or the floating-point ranking calculation.

Run these commands with Node 24, a trusted checkout of Pi, V, GCC, Z3 and [system ICU](../platforms.md).

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-segmentation-conformance.mjs "$PI_REPO" --check
.tools/v/v -cc gcc test hashish/internal/nativeicu hashish/internal/toolsearch
.tools/v/v -cc gcc hashish/internal/engine/tool_search_test.v
HASHISH_TOOL_SEARCH_BENCH=1 .tools/v/v -nocache -cc gcc -cflags "-pipe" hashish/internal/toolsearch/bench_test.v
bash scripts/verify.sh
```

The [measurements](segmentation-measurements.json) are one Linux x86-64 run with V 0.5.3 at `396bde5`, GCC and ICU 76.1. The reference ran on Node 24.22.3 with ICU 78.3. Both workloads index the same 256 names and schema. The English query has two terms. The mixed query uses English, Chinese, an accented Latin term and Thai. Both validate the first eight names in order on every call. Nearest-rank times below are milliseconds over 100 samples after ten warmups. Verification jobs were running concurrently.

| Query | Median | p95 | p99 | Maximum |
|---|---:|---:|---:|---:|
| English | 5.568 | 9.896 | 12.071 | 12.712 |
| Multilingual | 13.287 | 32.906 | 73.058 | 89.319 |

[Word matching](tool-search.md#unicode-word-matching) describes the ICU dependency and the behavior on a missing or invalid response.

## Mobile chat and panels

The [mobile engine tests](../../test/integration/pane-mobile.test.mjs) run the generated V WebAssembly code for saved layouts up to 48 panels. They check swipe thresholds and direction, wraparound, numbered commands, modifiers and text composition. The [browser tests](../../test/integration/dashboard-ui.mjs) cover a custom order, reduced height simulating a software keyboard, draft selection, rotation, vertical scrolling, and inline consent using a simulated speech recognizer. The [signed-in flow](../../test/integration/vroom-quality.mjs) checks direct jumps, the retained draft and unchanged desktop dividers. These Chromium checks leave physical keyboards, mobile operating systems, browser speech providers and assistive devices to device testing.

## Saved file context

The [file mention comparison](../../scripts/vroom-mention-conformance.mjs) runs Roam's ranking, file search and directory completion against synthetic listings. [V WebAssembly](../../cmd/vroom_mentions) matches 29,468 scores and 501 ordered lists across all eight stages. The [replay](../../test/integration/pane-mention-conformance.test.mjs) repeats each list in reverse input order. This covers ASCII lifecycle paths, exact stage selection and a 20-result limit. Roam's machine and directory access remain outside this check.

The [ordering and navigation contracts](../../cmd/vroom_mentions/choices.v) prove how rank ties and duplicate paths are handled at each comparison and how focus moves within a list of 1–20 results. Invalid positions, counts and directions return no selection. The verifier checks the same function bodies that compile to WebAssembly. Trigger recognition, scoring, full-list insertion, browser events and the host access checks need their own tests.

Run `node test/integration/pane-mentions.test.mjs` with Node 24 to test trigger boundaries and measure completion on 64 paths. The benchmark reports median, 95th percentile and maximum elapsed time across 100 calls after 20 warmups per query. It measures in-process matching and the browser bridge. It excludes the manifest request, DOM layout and display latency.

The [browser tests](../../test/integration/canvas-ui.mjs) exercise touch, keyboard, text composition, literal text and preview invalidation. A task viewer must reject mismatched identities or digests, leave HTML inert and discard a late response after access changes. The [signed-in check](../../test/integration/vroom-quality.mjs) queues a selected file, waits for both turns, reopens the original version and uses a phone viewport to preview another selection without submitting.

The [pinned expansion check](../../scripts/vroom-file-expansion-conformance.mjs) compares UTF-8 decoding and line cuts to Pi across 7,885 inputs. It includes 6,043 binary refusals, 1,365 clipped results and 477 complete results. The [V text reader](../../hashish/internal/roomfs/file_expansion.v) additionally refuses malformed text and NUL bytes anywhere in a supplied source. These comparisons cover decoding and clipping. File selection and authorization are Vroom behavior.

The [Durable tests](../../hashish/internal/durable/files_test.v) cover malformed references, moves, removal, path reuse and recovery. The [follow-up tests](../../hashish/internal/durable/follow_up_test.v) advance the transcript while preserving the file snapshot. The [signed-in generation test](../../test/integration/generation.mjs) compares the preview with the local worker request, disables the context plugin before a claim and checks that omitted text and later edits stay out of the prompt. The [packet tests](../../hashish/internal/vroom/context_test.v) cover escaped byte budgets, credentials and order-sensitive digests. The [V contracts](../../hashish/internal/contracts/vroom.v) cover reference slots and permission combinations. The database, file reader, browser and worker require separate runtime tests.

On one shared Linux x64 host, V 0.5.3 at `396bde5` with GCC and `-prod` read the historical conversation, resolved files and built a 32,768-byte-budget packet. Each variant used 12 warmups and 120 measured calls. The room had two messages, one product and one rule. The query pinned revision 11 after the files changed. Timings exclude identity, policy, transport, model generation and rendering.

| Selected files | Packet bytes | Median | p95 | p99 |
| --- | ---: | ---: | ---: | ---: |
| None | 878 | 1.389 ms | 3.157 ms | 7.859 ms |
| One 4,096-byte file | 5,187 | 1.953 ms | 5.433 ms | 7.658 ms |
| Four 4,096-byte files | 18,074 | 2.677 ms | 6.365 ms | 20.598 ms |
| Four 4,096-byte logs cut at 120 lines each | 6,002 | 2.758 ms | 11.090 ms | 20.216 ms |

A separate Linux rollback-journal probe interrupted writers before commit and after commit but before receipt delivery in 20 temporary rooms. All 40 interruptions recovered with no duplicate prompts or replies. It also verified historical forks and ran 80 SQLite integrity checks. This simulates process interruption. It does not cover power loss or media damage.

## Portable transcripts

[Pi JSONL comparisons](portable.md#verification-and-timing) check byte-for-byte output, read-only scans after interrupted downloads and the cost of a 100-message export and inspection. The [record codec](jsonl-codec.md#local-measurement) measures a 128-entry commit and a 64 KiB sidecar separately. The [two-product test](../../test/integration/portfolio-probe.mjs) compares the browser download with CLI output, reads the same revision after a restart, checks the offline exit codes and verifies denial after revocation.

## Durable store recovery

The [recovery example](jsonl-recovery.md) demonstrates a four-commit store. The benchmark uses a larger store with **256 committed batches** and 257 document records in 64,224 bytes. The last replacement base has no complete commit marker. Both readers keep commits through 256, remove the earlier 128 superseded document records, drop the unconfirmed base and discard 12 torn marker bytes. Both give a current count of 256 after applying 127 deltas to the last confirmed base.

| In-memory operation | p50 | p95 | p99 |
| --- | ---: | ---: | ---: |
| V with GCC | 13.179 ms | 19.405 ms | 29.943 ms |
| V with GCC and `-prod` | 3.063 ms | 4.391 ms | 4.814 ms |
| Pinned Pi with Node | 2.772 ms | 6.209 ms | 10.024 ms |

[Raw nanoseconds and byte digests](jsonl-recovery-ns.json) cover 10 warmups followed by 100 measured iterations per variant, with nearest-rank percentiles on shared Linux x64. Versions were V 0.5.3 at `396bde5`, GCC 14.2, Node 24.22.3 and [Pi at 2411087](upstream.json). Input and repaired output hashes match across the three runs. The hash covers the main file followed by the document file.

V validates the bounded store, materializes current state and returns the repaired files and report. Pi opens its writable store over a memory-backed filesystem and reads the current document. Each run checks the result outside the timed region. These measurements exclude disk access, publication and process startup. They characterize this workload and the different validation costs. Native CI repeats the first row on every host.

```sh
HASHISH_JSONL_RECOVERY_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/jsonl_recovery_test.v
HASHISH_JSONL_RECOVERY_BENCH=1 .tools/v/v -prod -cc gcc hashish/internal/durable/jsonl_recovery_test.v
HASHISH_PI_JSONL_RECOVERY_BENCH=1 node --disable-warning=ExperimentalWarning scripts/vroom-jsonl-recovery-conformance.mjs ../pi --check
```

## Durable store queries

The [query and commit examples](jsonl-queries.md) exercise stopped stores. Each timed sample below runs the **same 175 requests** across three preloaded stores, including 28 expected misses and 15 expected errors. A sample includes the full mix of point lookups, paging, fork traversal, historical reads and invalid requests. It excludes process startup, disk I/O, parsing, index construction, printing and the comparison of results. Pi awaits each call. V uses synchronous calls and detaches results. These times describe one shared Linux x64 host.

| Batch of 175 requests | p50 | p95 | p99 |
| --- | ---: | ---: | ---: |
| V with GCC | 1.351 ms | 4.845 ms | 5.700 ms |
| V with GCC and `-prod` | 0.781 ms | 3.633 ms | 3.957 ms |
| Pinned Pi with Node | 0.578 ms | 1.694 ms | 1.957 ms |

[Raw nanoseconds](jsonl-query-ns.json) include 100 measured batches after 10 warmups per variant, using nearest-rank percentiles and the tool versions listed under recovery. The pinned implementation was faster on this workload at all three percentiles. The native CI job repeats the unoptimized V measurement on each host. The separate [write comparison](../../scripts/vroom-jsonl-commit-conformance.mjs) checks receipt order, refusal boundaries and file contents across 34 cases.

```sh
HASHISH_JSONL_QUERY_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/jsonl_query_test.v
HASHISH_JSONL_QUERY_BENCH=1 .tools/v/v -prod -cc gcc hashish/internal/durable/jsonl_query_test.v
HASHISH_PI_JSONL_QUERY_BENCH=1 node --disable-warning=ExperimentalWarning scripts/vroom-jsonl-query-conformance.mjs ../pi --check
```

## Memory storage

The [memory commands](memory.md) share the V implementation measured here. Each sample creates an empty store, submits 16 batches in one commit, reads 256 notes in 16 ascending pages of 16 and closes the store. The 257 writes include the root conversation. Timing includes receipts, index construction and query results. It excludes preparing inputs and cursors, checking results, launching a process and disk I/O. V calls the store directly. Pi awaits its promises.

| One complete session | p50 | p95 | p99 |
| --- | ---: | ---: | ---: |
| V with GCC | 1.851 ms | 4.718 ms | 7.134 ms |
| V with GCC and `-prod` | 1.364 ms | 5.116 ms | 6.697 ms |
| Pi with Node | 0.719 ms | 3.495 ms | 5.046 ms |

Pi was faster at all three percentiles on this workload. These [raw nanoseconds](memory-ns.json) come from a shared Linux x64 host with V 0.5.3 at `396bde5`, GCC 14.2 and Node 24.22.3. Each run used 10 warmups and 100 measured samples. Percentiles use nearest rank. Use the [pinned Pi checkout](parity.md) for comparison.

```sh
HASHISH_MEMORY_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/memory_test.v
HASHISH_MEMORY_BENCH=1 .tools/v/v -prod -cc gcc hashish/internal/durable/memory_test.v
HASHISH_PI_MEMORY_BENCH=1 node --disable-warning=ExperimentalWarning scripts/vroom-memory-conformance.mjs ../pi --check
```

### Concurrent memory calls

Run `HASHISH_MEMORY_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/shared_memory_test.v`. The [test](../../hashish/internal/durable/shared_memory_test.v) releases five waiting threads together. Two apply the same plan, two scan the notes and one reserves an ID. Every result must fit one of [120 Pi orders](../../hashish/internal/durable/testdata/pi-memory-race.json) consistent with the measured call intervals. Each page must be empty or contain both exact records. A separate check rejects impossible orders and partial pages.

Native CI measures 100 groups after 10 warmups. The timer covers release through joining all five workers, including page checks. Setup, thread creation, matching the history and final state checks are outside the timer. `overlapping` counts measured groups where a read and an apply overlapped in time. Scheduling varies by machine. These measurements describe a whole group on one process. They do not measure disk writes, CLI startup or network latency.

## Registry contributions and reactive batches

The [pinned comparison](../../scripts/vroom-registries-conformance.mjs) runs Pi's registry, source, batch and derive implementations. The [V tests](../../hashish/internal/chord/live_registry_test.v) compare seven snapshots, event order, fallback availability, adapter calls and computation counts. They also check conflicts, obsolete handles, three levels of dependent registries, failure recovery, invalid batches, reentrant writes, concurrent dispatch and disposal.

Run `HASHISH_MEMORY_BENCH=1 .tools/v/v -cc gcc hashish/internal/chord/live_registry_test.v`. The timer covers a two-source commit, one owner withdrawal, two observed derived values, detachment and an unobserved write. It excludes setup and the final on-demand read. Native CI checks delivery counts and recomputes nearest-rank p50, p95 and p99 from 100 nanosecond samples after ten warmups. These are in-process costs. See the [handoff example](registries.md).

## Registered job recovery

[Apple Silicon job 164875301615](https://github.com/HashWarlock/hashish/actions/runs/53240781998/job/164875301615) exited with code 3 before the reservation. The earlier test mapped every open error to that code. The [recovery test](../../hashish/internal/durable/job_host_test.v) now uses the physical temporary directory and distinguishes lock, root, restore, claim, progress and replacement failures. Only the child opening the fixture after its predecessor exits retries an unavailable worker lock, for up to 1.5 seconds. Normal job owners still reject a second owner immediately. All 12 tests passed on Linux, including seven child exits. A native macOS run is needed to identify or clear the original failure.

The [pinned comparison](../../scripts/vroom-jobs-conformance.mjs) records Pi job phases and outcomes using its transaction and SQLite implementations. The [V tests](../../hashish/internal/durable/job_host_test.v) also check two competing claimants, interrupted commits, stale handlers, independent waits and deterministic backoff.

Run `HASHISH_MEMORY_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/job_host_test.v`. Each [job](jobs.md) uses a fresh object. Timing starts after opening the first host. It includes start, reservation, one progress update, saved result, close, reopen, final retirement, result lookup and close. Native CI checks five commits and reports 100 raw nanosecond samples after ten warmups with nearest-rank p50, p95 and p99. The handler makes no network calls.

## Pi document storage

The [pinned comparison](../../scripts/vroom-persistence-conformance.mjs) runs Chord's Node and Durable Object adapters over local on-disk SQLite. It checks schema DDL, nine snapshots, Unicode key pages, record metadata, checkpoint boundaries, retirement order and eight outbox commits. The [exchange driver](../../test/integration/pi_documents/main.v) alternates Pi and V writes with both possible starting hosts. Both implementations then read every committed state. See the [reproduction steps](persistence.md#verify-the-exchange).

Run `HASHISH_MEMORY_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/pi_documents_test.v`. The timer starts on an open file. A base and two deltas are committed, the file closes and reopens for replay, a checkpoint replaces the history, then a second reopen reads the final value. Timing ends after close. Each native runner checks four commits, two deltas and two reopens, and reports nearest-rank percentiles and 100 individual samples after ten warmups.

## Document transactions

The [pinned comparison](../../scripts/vroom-documents-conformance.mjs) runs Pi’s actual document slots, transaction queue, admission fence and SQLite engine. It checks versioned definitions, the old and new values around cancellation, and eviction at the ten-minute boundary. The [V tests](../../hashish/internal/durable/document_host_test.v) also exercise failed validation, blocked SQLite writers, a failed final guard, stale versions, a concurrent cold load, retirement and mixed storage. The [decision models](../../test/verification/document_steps.v) cover two-document publication and stale cleanup.

Run `HASHISH_MEMORY_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/document_host_test.v`. Each sample uses a new object. Timed work begins with the first write and includes two commits, one cancelled draft, a cached read, close, reopen, a two-document snapshot and close. Ten warmups precede 100 samples. Native CI retains each duration and checks nearest-rank p50, p95 and p99. See the [reproduction guide](documents.md).

## Durable on Chord

The [source comparison](../../scripts/vroom-store-conformance.mjs) covers two owners in independent stores. Its first two cases compare 17 commits and 77 archive parts, including a copy from a past revision, a replacement at the same address, a refused suffix and a document created and retired in one commit. The [CLI tests](../../test/integration/chord-store.mjs) check restart, the effects of 18 malformed suffixes, access modes, invalid numeric selectors and an on-disk edit. See [the interchange instructions](chord-store.md#check-interchange).

The [session round trip](../../scripts/vroom-archive-reference.mjs) uses Pi's entry kinds, SQLite-backed store and importer. Eight original entries include two calls with results in reverse order, task links, a compaction marker and a reset. The comparison checks 27 reads on the parent, fork and document history, two new IDs above a reserved gap, two commit receipts and the complete resumed archive. Pi reads the V export again. No live model or tool runs.

Run `HASHISH_MEMORY_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/chord_import_test.v` for import, close, reopen, allocate two IDs, append two batches, reopen and export. CI checks the workload and records 100 samples after 10 warmups on each native target. The [proofs](../../hashish/internal/contracts/archive.v) cover admission, history limits, retention and cursor arithmetic. [Recovery models](../../test/verification/archive_steps.v) compose those decisions with commit and successor checks. Parsing, native I/O and the correctness of caller-supplied records remain outside the proofs.

Run `HASHISH_MEMORY_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/chord_store_test.v`. The timer starts on a new replica handle and includes decoding and publishing nine commits, closing the handle, opening an independent reader, exporting 37 archive parts and closing the reader. The test compares the full archive after each measurement. CI checks 100 samples after ten warmups and recomputes nearest-rank p50, p95 and p99. This workload uses one small local session with an untrimmed outbox.

## Pi SQLite

Run `HASHISH_MEMORY_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/pi_sqlite_test.v`. Each sample commits one four-write batch, reads current and historical document content, closes the writer, reopens a reader, checks the current value and closes it. Setup and the first three commits are outside the timer. CI checks all 100 observations after ten warmups and recomputes nearest-rank p50, p95 and p99. The small prefixed database measures a complete local update and reopen. Larger histories require more work to validate.

The [reference runner](../../scripts/vroom-sqlite-conformance.mjs) uses Pi to generate the schema and expected rows. The [CLI tests](../../test/integration/sqlite-store.mjs) check 34 commit cases, upgrades, rollback, competing writers, refresh, exhaustion and refusal of damaged or unsafe inputs. [Run the direct handoff](sqlite.md#check-compatibility) to check Pi and V against the same file.

## Live journal

Run `HASHISH_MEMORY_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/live_store_test.v`. After ten warmups, each of 100 samples commits two batches across three sidecars, reads the current and historical versions, closes the writer, reopens a reader, checks the current value and closes it. Seeding and opening the writer are outside the timer. CI checks all samples and nearest-rank p50, p95 and p99 on each native runner. Disk and cache behavior vary by host.

The [native tests](../../hashish/internal/durable/live_store_test.v) compare 34 Pi commits and 46 recovery cases, force a reader to retry under the writer lock, interrupt nine publication and four cleanup steps, and check reentrant receipts and preserved history. The [CLI tests](../../test/integration/live-store.mjs) repeat all 175 reference queries in both modes, stop a writer after a receipt and check rejection of damaged logs and unsafe paths. The [journal guide](live-store.md) explains the limits of these checks.

## Personal phase telemetry

The [window benchmark](../../hashish/internal/telemetry/phases_test.v) creates 100,000 earlier measurements for the same principal and 810 measurements in the requested window. It times opening the private audit snapshot, selecting the 90 closed intervals, grouping all nine outcome series, producing the Chord batch and validating it in V. Each call checks that all 810 rows survive. Authentication, process startup, rendering and JSON serialization are outside this measurement.

After 10 warmups, [100 samples](phase-window-ns.json) on shared Linux x64 with GCC 14.2 and V 0.5.3 at `396bde5` measured 17.267 ms p50, 45.561 ms p95 and 48.123 ms p99. Use `HASHISH_PHASE_BENCH=1 .tools/v/v -cc gcc hashish/internal/telemetry/phases_test.v` to repeat. These figures describe the fixture on this machine. They do not set latency guarantees.

[Native CI](../../.github/workflows/native.yml) also measures [batch validation](ingest-batch.md), [recorder ingestion and draining](ingest-recorder.md), [local spans](ingest-span.md), [sender dispatch](ingest-sender.md#measurement), [a complete worker telemetry exchange](telemetry-link.md#verify), the four JSONL benchmarks and the memory storage workload on each platform. It checks the sample counts and recalculates all three percentiles from the raw times.

## Dependent model turns

The [queue benchmark](follow-up-bench.md) measures the cost of placing a follow-up at a historical answer and cancelling a full chain. Both operations include durable writes. Each result is checked by reopening the SQLite room. The [inbox comparison](inbox.md#verification-and-scope) tests the in-memory decisions independently. The [signed-in provider fixture](../../test/integration/generation.mjs) checks exact role and revision boundaries through two CLI drains with a later room edit in between.

See the [system prompt planner](prompt-sections.md#checks) for section costs and the [terminal measurements](terminal.md) for cross-page navigation. These workloads do not include remote model inference.

## Continuation notes

The [queued reset comparison](../../scripts/vroom-queued-reset-reference.mjs) runs twelve combinations of answer or tool settlement, optional continuation and follow-up ordering. The [signed-in test](../../test/integration/queued-resets.mjs) pauses a stream after its first durable preview and checks the next provider request. Historical text, tool details and later edits must stay out of that request.

The same reset benchmark reports `afterAnswer` and `afterTools` separately. Each starts with a running task, waiting question and queued handoff. Timing includes publishing the answer or tool result with the reset and reconstructing its 32 KiB active context. Setup and successor validation are outside the timer. Each target reports 100 measured samples after ten warmups.

The [reset comparison](../../hashish/internal/durable/idle_reset_test.v) checks 14 live and 14 historical views from Pi. Its separate benchmark times a SQLite reset with a new note and a read of the resulting active context in the same Vroom. Each sample commits one request and reads a 32 KiB context window. It excludes room creation, request preparation, result checks and a retry of the same request. The checks require one visible note at the expected revision and an unchanged receipt on retry. No model runs.

[Native CI](../../.github/workflows/native.yml) includes the raw times under `reset` in the summary measurements. It checks 100 samples after 10 warmups, the final revision of 111 and nearest-rank p50, p95 and p99. Run the benchmark from the repository root.

```sh
HASHISH_RESET_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/idle_reset_test.v
```

## Context review

Run `HASHISH_AUTO_SUMMARY_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/auto_summary_test.v` to measure [automatic placement](compaction.md#automatic-placement) and exact replay. Each iteration starts from a fresh four-message room. The first sample includes the threshold check, a private result from a fixed synthetic provider, metering, context projection and the two shared revisions. The second sample replays the identical request and checks the receipt. The benchmark excludes room setup, sign-in, network time and generation of the answer. Each native CI job verifies 100 samples after ten warmups and publishes raw nanoseconds and nearest-rank p50, p95 and p99 for both series under `Vroom automatic summary batch`.

Run `HASHISH_PRESSURE_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/summary_plan_test.v` to measure the [pre-send decision](compaction.md#checking-before-generation). Each sample reads two pages at the same committed SQLite revision and evaluates a three-token prompt against 128 messages. The test expects 1,539 estimated tokens, one above the available budget, and a review cut through message 100. It excludes sign-in, the web interface, prompt rendering and model time. Each native CI job publishes all 100 timings after ten warmups in `Vroom context pressure batch` and verifies p50, p95 and p99 from the sorted nanoseconds.

The [signed-in scenario](../../test/integration/generation.mjs) checks both sides of the warning and blocking thresholds, attempts to bypass review, live revocation, unchanged storage and usage on denial, explicit summary placement and an exact replay after generation. It also tests a queued follow-up whose budget changes after the preceding answer. On the browser runner a signed-in phone session checks the authorized worker and thinking choices before any model call.

Run `HASHISH_SUMMARY_DRAFT_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/summary_draft_test.v` to measure a private draft and an exact replay against the same four-message SQLite room. The first call rebuilds the selection, renders the three covered messages, acquires a lease, validates a fixed synthetic reply and commits the private receipt and usage together. The second call rebuilds the selection and reads that receipt. The test fails if a replay invokes the provider or adds a charge. Sign-in, policy loading, UI rendering and actual provider latency are outside these timings.

The same benchmark starts a separate opted-in request per iteration. The `backoff` series measures saving a typed HTTP 429 failure and releasing its private lease. The `wake` series measures revalidating the checkpoint and acquiring the next lease at the supplied deadline. The test verifies that the attempt advances once and that the worker key stays the same. Neither series includes provider time or the two-second wait.

After ten warmups, each native job records 100 samples per series in nanoseconds under `Vroom summary draft batch`. It checks the median, p95 and p99 separately for all four series.

The [review benchmark](../../hashish/internal/durable/summary_plan_test.v) opens a committed SQLite room with 128 messages of 42 ASCII bytes each. Each timed plan reads two pages at revision 129, reconstructs the active range, selects 100 messages and retains 28 messages worth 336 estimated tokens. The timer includes snapshot reads, validation, plan encoding and the digest. Room creation, authorization, model drafting, transport and committing the replacement are outside the timer.

Run `HASHISH_SUMMARY_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/summary_plan_test.v` from the repository root. Native CI records 100 samples in nanoseconds after ten warmups and checks nearest-rank p50, p95 and p99 on each runner. It also measures [one context edit](context-range.md), [conversation cache hits](conversation-tails.md) and [task graph traversal](task-graph.md). These workloads have different units and should be compared separately.

[Signed-in checks](../../test/integration/vroom-summary.mjs) exercise denied access, stale plans, retries, historical forks, reset and aggregate metrics. The [generation test](../../test/integration/generation.mjs) inspects a real request to a local test provider. [Native tests](../../hashish/internal/durable/summary_test.v) cover a conflicting append at the authorization boundary, a missing or changed marker and replay under a different actor. [Graph tests](../../hashish/internal/durable/room_graph_test.v) cover snapshot isolation during a claim, the queue bound and malformed records.

The [pinned prompt comparison](compaction.md#reproducing-the-comparison) covers eight exact user prompts, the base system text, earlier-summary markers, Unicode, whitespace and literal tags. The [provider scenario](../../test/integration/model-tools.mjs) checks the two-message request against a local test endpoint, access revocation, stale drafts, replay, private usage and explicit publication. The [map tests](../../test/integration/canvas-ui.mjs) cover draft review and replacement on desktop and mobile. These checks do not measure production model quality or latency.

## Worker lifecycle

The [worker benchmark](../../hashish/internal/chord/worker_bench_test.v) measures 128 lifecycles per batch. Each lifecycle handles ten events, including an unchanged rollout before readiness, a directory change after readiness, an idle timeout and exit settlement. The benchmark verifies every action after timing. It excludes process startup, locks, storage, authorization and provider execution.

| Linux x64 batch | Median ms | p95 ms | p99 ms |
| --- | ---: | ---: | ---: |
| 1,280 worker events | 0.534 | 1.483 | 2.186 |

[Raw nanosecond samples](worker-measurements.json) cover 100 batches after 10 warmups with GCC 14.2 and V 0.5.3 at 396bde5. Native CI checks batch sizes and nearest-rank percentiles separately on each runner. See the [worker guide](workers.md#reference-coverage) for the pinned comparisons, real crash test and authenticated turn recovery.

```sh
HASHISH_WORKER_BENCH=1 .tools/v/v -cc gcc hashish/internal/chord/worker_bench_test.v
```

## In-memory link transport

The [transport benchmark](../../hashish/internal/chord/link_transport_bench_test.v) sends one batch over a native V memory pair. Each request triggers one echo. Two pump calls drain the requests and replies. The timer covers both byte copies, queue operations and callbacks. Payload generation and byte-by-byte reply verification are outside the timed interval, as are codecs, authentication, storage, pipes and network activity.

| Linux x64 per batch | Total bytes in both directions | Median µs | p95 µs | p99 µs |
| --- | ---: | ---: | ---: | ---: |
| 256 requests of 64 B and replies | 32,768 | 86.069 | 670.451 | 842.402 |
| 8 requests of 64 KiB and replies | 1,048,576 | 306.095 | 697.277 | 1,119.302 |

[Raw timing batches](transport-measurements.json) use GCC 14.2 and V 0.5.3 at 396bde5. Each workload starts with 10 warmups and measures 100 batches. Native CI records each runner separately and verifies counts, bytes and nearest-rank percentiles. These measurements describe one machine and workload. See the [transport guide](transports.md) for ordering, failure and real child and socket checks.

```sh
HASHISH_TRANSPORT_BENCH=1 .tools/v/v -cc gcc hashish/internal/chord/link_transport_bench_test.v
```

## Native follow snapshots

The [V client benchmark](../../hashish/internal/engine/follow_test.v) feeds a fresh binding in 4,096-byte chunks. Each entry carries 4,096 ASCII message bytes. Timing starts before the first chunk and ends after canonical base64 decoding, Chord validation, the room and revision checks and a summary write to an in-memory log. It excludes process startup, authentication, I/O, storage and the reconnect delay.

| Entries | Encoded bytes including LF | Median ms | p95 ms | p99 ms |
| ---: | ---: | ---: | ---: | ---: |
| 0 | 173 | 0.025 | 0.050 | 1.243 |
| 1 | 5,669 | 0.272 | 2.732 | 4.892 |
| 16 | 88,165 | 8.851 | 29.698 | 58.784 |

The [raw samples](follow-measurements.json) come from one shared Linux x64 host with a four-core quota, V 0.5.3 at 396bde5 and GCC. Other tests were running concurrently. Each row uses 10 warmups and 100 timed samples with nearest-rank percentiles. These measurements describe local processing. See the [live tests](link.md#verify-the-port) for process and access checks.

```sh
HASHISH_FOLLOW_BENCH=1 .tools/v/v -cc gcc hashish/internal/engine/follow_test.v
```

## Chord link codecs

The [protocol comparison](link.md#verify-the-port) checks 20 message kinds against the pinned Chord source. The [benchmark](../../hashish/internal/chord/link_bench_test.v) decodes and re-encodes the same 85 frames and verifies every output byte after each timed batch. It runs 10 warmups followed by 100 measured batches per codec. The additional four length boundary cases run in conformance tests only.

| Linux x64 per 85 frames | Wire bytes | Median ms | p95 ms | p99 ms |
| --- | ---: | ---: | ---: | ---: |
| Text | 5,225 | 6.471 | 13.860 | 17.824 |
| Binary | 3,315 | 2.850 | 6.330 | 7.760 |

[Raw samples](link-measurements.json) use V 0.5.3 at 396bde5 and GCC. Timings cover codec validation and conversion. They exclude pipe framing, live compression and inflation, storage, authentication, network and display. The six precompressed parts remain opaque during this measurement. Each native CI job records a separate sample set and verifies the nearest-rank percentiles.

```sh
HASHISH_LINK_BENCH=1 .tools/v/v -cc gcc hashish/internal/chord/link_bench_test.v
```

The signed-in test checks the [Vroom subscription](link.md) with a second writer and a revoked permission. To inspect live page reads, use `hashish vroom stats`. The `vroom.link` row counts completed read requests, including empty polls at the live edge. It groups durations by signed-in user and omits entries and room IDs.

## Private plugin preferences

The [storage benchmark](../../hashish/internal/roomplugins/preference_bench_test.v) runs 10 warmup cycles and 100 measured cycles with a synthetic principal and one private SQLite database. Each cycle reads the three settings, proposes turning search off or context previews on, saves both switches in one transaction and checks whether context preview is enabled. Each operation opens, validates and closes its own connection. Saves include the commit with SQLite synchronous mode set to FULL.

| Linux x64, milliseconds | Median | p95 | p99 |
| --- | ---: | ---: | ---: |
| Read settings | 0.185 | 0.788 | 1.798 |
| Preview a change | 0.584 | 2.082 | 3.372 |
| Save two switches | 3.961 | 14.307 | 30.172 |
| Check an enabled feature | 0.283 | 0.923 | 1.573 |

[Raw timings](preference-measurements.json) use V 0.5.3 at 396bde5 and GCC. These figures exclude OAuth, HTTP, policy loading, audit records and browser rendering. For another run against disposable data, use the pinned compiler.

```sh
HASHISH_PREFERENCES_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomplugins/preference_bench_test.v
```

The [signed-in scenario](../../test/integration/plugin-preferences.mjs) checks the compiled app across two accounts and a second process. The [browser scenario](../../test/integration/vroom-quality.mjs) confirms both directions of a dependent change and reads back the saved result from V. The native workflow records timing batches separately on each target.

## Plugin discovery

The [pinned comparison](../../scripts/vroom-discovery-conformance.mjs) checks the [folder decisions and package patterns](plugins.md#verify-the-port) before timing one in-memory batch. Each batch parses 44 shipped manifests, reads 43 maker declarations and evaluates name ownership in source order. The translation plugin has no declaration. The two implementations receive the same 14,556 bytes. The script verifies all names outside the timed section.

| Linux x64, milliseconds per batch | Median | p95 | p99 |
| --- | ---: | ---: | ---: |
| Pi, Node 24.22.3 | 0.474 | 2.473 | 3.357 |
| Vroom, V 0.5.3 (396bde5), GCC | 2.544 | 5.554 | 7.560 |

The V median was about 5.4 times the Pi median on this shared machine. The [raw measurements](discovery-measurements.json) contain 100 samples per implementation after 10 warmups. They exclude process startup, filesystem access, policy planning and plugin execution. Use a trusted clone containing the pinned Git objects to reproduce this run.

```sh
HASHISH_DISCOVERY_BENCH=1 node scripts/vroom-discovery-conformance.mjs ../pi --check
```

The [native workflow](../../.github/workflows/native.yml) logs the same V workload, percentiles and raw samples on each runner. The hosted jobs use committed fixtures and need no Pi checkout. Runner hardware and background load vary. Compare repeated runs on the same target before interpreting performance changes.

## Lifecycle files and desktop panes

The signed-in Linux test creates a file in a real Vroom, replays the same request, reads it as a second user, checks out a revision, moves the file and resolves the earlier path in a retirement handoff. It also verifies that a transcript read and the audit database omit the test file’s contents. [Filesystem tests](../../hashish/internal/durable/files_test.v) exercise revision, fork, reset and archive behavior. [Checkout tests](../../hashish/internal/roomcheckout/checkout_test.v) cover local export and conflicting paths.

The [dashboard browser checks](../../test/integration/dashboard-ui.mjs) measure the chat bar against the rendered row boundaries, exercise eight phone, tablet and laptop widths from 320 to 1,200 pixels, drag dividers, and reload personal layouts. The signed-in browser scenario also saves a split and verifies its ratios after reopening the dashboard. Speech tests substitute a recognizer. The Rex checks cover status formatting and Linux terminal behavior. Physical microphones, a paired mobile client and a remote Rex server are outside this test run.

For a repeatable selection benchmark, run the following from the repository root after building the CLI and installing Playwright with Chromium.

```sh
HASHISH_DASHBOARD_BENCH=1 node --experimental-sqlite --test --test-reporter=tap --test-name-pattern='keyboard pane selection timing' test/integration/dashboard-ui.mjs
```

On Linux x86-64 with headless Chromium 156 at 1,470 × 940, moving focus between the two top windows of the six-pane demo with the V WebAssembly engine took 1.7 ms at the median, 2.6 ms at p95 and 3.6 ms at p99. The [250 samples](dashboard-measurements.json) follow 10 warmups and are rounded to hundredths of a millisecond. Each sample dispatches a synthetic arrow key, locates the new selection and forces layout by reading its bounds. The interval excludes input delivery, painting, persistence and network time.

The [checkout measurements](checkout-measurements.json) compare reading and verifying 64 files individually with reading and verifying them in one Chord selection. Each file was 4,096 bytes. The test requested revision 65 with the head at 66, checked every result and alternated the order across 5 warmup pairs and 50 measured pairs. On Linux x86-64 with V 0.5.3 (396bde5) and GCC, the median dropped from 309.55 ms to 51.48 ms, a 6.01× speedup. The p95 dropped from 578.29 ms to 131.59 ms and p99 from 650.33 ms to 155.11 ms. These timings exclude authorization, manifest listing and filesystem export.

## Reading and application surfaces

The [scroll comparison](../../scripts/vroom-scroll-conformance.mjs) executes the pinned Roam list handlers with synthetic geometry and gesture state. The [V WebAssembly replay](../../test/integration/pane-scroll.test.mjs) checks 48 transitions across conventional and reversed coordinates. Nineteen keep the reader in place, 24 follow the end and five restore a pinned position. Browser checks separately cover partial replies, search, paging and mobile anchoring. The [composer tests](../../test/integration/pane-composer.test.mjs) exercise 768 combinations of keys and input states. The browser tests use synthetic composition events. Physical input methods, Safari inertia, animated return to the end and automatic list virtualization remain outside this comparison.

The [Chord connection comparison](connection.md) replays timeouts, delayed authorization decisions, network wakes and stale callbacks against the native V state machine. It uses a simulated clock and in-memory connections. The [theme tests](themes.md) share selection cases with the browser engine. [Frame tests](frames.md) check boundaries, Unicode preservation and allocation timing separately from terminal filtering.

To reproduce the four source comparisons, use Node 24 and the local [pinned Pi checkout](upstream.json).

```sh
for target in scroll themes connection frames; do
  node "scripts/vroom-$target-conformance.mjs" /path/to/pi --check || exit 1
done
```

## Room provider settings

The [comparison script](../../scripts/vroom-provider-settings-conformance.mjs) runs the pinned Pi agent document in a real in-memory Durable session. It compares resolved provider and model choices with [Vroom’s saved preference](../durable.md#shared-model-provider). The 100 views across 22 rooms cover 33 setting writes including six clears, 19 historical forks and four resets. The fixture includes alias-only workers, switching models on one worker and 28 views with thinking levels. In 13 views, the requested and effective levels differ. Pi stores the requested value. The comparison applies Roam’s actual picker to resolve the effective level. The [V replay](../../hashish/internal/durable/provider_conformance_test.v) checks revision-specific inheritance and child independence. The comparison separately checks all seven requests against each of the 127 nonempty subsets of supported levels, for 889 decisions in V WebAssembly. Subagents and other provider-specific options remain outside this comparison.

[Signed-in tests](../../test/integration/generation.mjs) check missing grants, withdrawn model IDs on a still-authorized worker, altered replays, archived rooms, hidden settings, repeated receipts, frozen task selections and rejection of a different response model. They also check stale level offers, the effective effort on the local HTTP request, exclusion of a synthetic private field and separate metering for two models on one worker. The [phone test](../../test/integration/vroom-quality.mjs) chooses the second model of a multi-model worker from chat and checks its selection in **Ask model** against the compiled host. It verifies that the setting advances the revision without adding a message or task. The [Chromium suite](../../test/integration/canvas-ui.mjs) exercises registry reordering, canceled changes, access loss, a conflicting edit, a revoked default and preserving drafts.

The [V session module](../../cmd/vroom_session/choices.v) takes numeric indices, command tokens, Unicode values, room watch flags and retry checkpoint fields. It has no imports. [Browser tests](../../test/integration/pane-session.test.mjs) verify the embedded digest, a 10 KiB ceiling and selection decisions. The build also checks the original 9 KiB limit without the retry functions. The two builds measure 10,128 and 9,069 bytes respectively. The [command tests](../../test/integration/pane-compact-command.test.mjs) replay 73 Roam examples and check all 65,536 UTF-16 units at the command boundary. The local validation tests cover one to four bytes per Unicode scalar, malformed input and the 256-byte focus limit. V and Z3 proved 183 obligations for seven session functions. The room watch checks require a visible authorized room, an idle reader and a valid cursor. A single entry at the next revision requests a refresh. A malformed page stops the watch. The [rank decision](../../hashish/internal/contracts/thinking.v) adds 126 obligations. The build uses the native function body for WebAssembly, omitting its postconditions because the Wasm backend cannot parse them. The [native predicates](../../hashish/internal/contracts/vroom.v) check provider access and model ID admission. A legacy worker requires an absent selector. One to 32 registered IDs require an explicit exact match. These proofs cover the decisions on supplied inputs. They do not establish the freshness of an external policy, storage isolation, UI state or the correctness of the model worker.

### Model and room budgets

The [profile comparison](../../scripts/vroom-profile-reference.mjs) uses Pi’s in-memory agent document and actual compaction policy with two models. Five historical forks start from messages with different settings. The [V test](../../hashish/internal/engine/generation_test.v) checks both models at each of 44 steps, then reopens all 44 revisions after the edits. The comparison translates Pi’s provider-qualified IDs to exact model IDs inside a reviewed worker. The live registry accepts only bounded, named [room profiles](summaries.md#choose-a-room-budget).

[Signed-in tests](../../test/integration/budget-profiles.mjs) check different decisions for the same history, replay at the old revision after a profile change, disabled automatic recovery, role checks, withdrawn profiles, read projection and telemetry. The [browser test](../../test/integration/canvas-ui.mjs) requires a separate save, rejects previews for another model and checks the clear action.

The command below also reports `profileWrite` and `profileHistory`. A second room cycles through two profiles and a clear. Each historical read opens the prior revision after the write. Measurements cover the SQLite operation with a no-op grant check and exclude provider calls, login and parsing the registry. Each series contains 100 samples after ten warmups. Native CI recomputes the median, p95 and p99 from the raw samples.

### Provider timing

The [local samples](provider-settings-measurements.json) ran on a shared Linux x86-64 host with V 0.5.3 (396bde5) and GCC 14.2. This benchmark covers provider and model ID pairs without optional thinking fields. Each iteration alternates `operations-fast` and `operations-deep` on `worker.operations` in a temporary SQLite room, looks up the setting, then reads the full room. Ten warmups and 100 timed iterations reach revision 111. Each phase has a separate timer. Percentiles use nearest rank. The guard always allows this synthetic workload, so the numbers exclude the live broker, network, UI and model. The full read includes a growing event history. The measurements do not compare throughput with Pi.

| Operation | Median (ms) | p95 (ms) | p99 (ms) |
| --- | ---: | ---: | ---: |
| Save setting | 3.585 | 7.836 | 11.915 |
| Read setting only | 0.460 | 0.896 | 1.553 |
| Read room and setting | 1.253 | 2.558 | 5.367 |

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-provider-settings-conformance.mjs ../pi --check
HASHISH_PROVIDER_SETTINGS_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/provider_conformance_test.v
node test/integration/pane-session.test.mjs
```

## Markdown documents

The [reference comparison](../../scripts/vroom-document-conformance.mjs) loads the Markdown and text functions directly from the [pinned Pi revision](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam). It supplies a single writer, a fixed string, numeric positions and a mutation replay adapter. The [V test](../../hashish/internal/roomfs/document_conformance_test.v) checks the saved results for 53 ordered edits (31 accepted, 22 rejected), 273 nonempty UTF-16 ranges (214 accepted, 59 splitting surrogate pairs) and 12 batches containing 119 comments. The 87 selected passages and 32 notes without quotes cover eight fully quoted batches, two mixed batches and two where every passage was deleted. The [browser budget test](../../test/integration/pane-review-drafts.test.mjs) checks all 119 quote digests and the exact UTF-8 bytes of each escaped message against those same fixtures. The [durable host tests](../../hashish/internal/durable/files_test.v) accept a 4,096-byte escaped review and reject 4,097 bytes. This covers unique matches, overlapping occurrences, Unicode ranges, quote truncation and escaped messages. Concurrent document merging and live anchor tracking remain open.

The [review draft comparison](../../scripts/vroom-review-drafts-conformance.mjs) exercises 29 transitions in the pinned Markdown plugin using batches of 1, 2 and 50 notes. The [V WebAssembly tests](../../test/integration/pane-review-drafts.test.mjs) compare batch decisions and independently exercise file revision consent, matching receipts and conflicting local commits. The comparison uses fixed anchors and a controlled page slot, request ID source and transport.

[Chromium tests](../../test/integration/canvas-ui.mjs) exercise mobile re-entry, changed access, ciphertext tampering, quota failure, slow encryption, incomplete replies and conflicting edits. The [signed-in check](../../test/integration/vroom-quality.mjs) reopens the private link against the compiled V host, recovers three notes after a second client changes the file twice, and checks the updated quotes. The reviewer keeps the third note without its obsolete quote and approves all three notes. The test checks that the text-only submission contains neither offsets nor a quote and the message displays the deletion. The test repeats the exact request and reopens the reviewed version with both highlights. The repeat must return the same receipt without adding another message. Recovery depends on the running listener and the browser's session storage.

Run `node test/integration/pane-review-drafts.test.mjs` to measure a batch of 20 notes on one file. The [Linux x86-64 samples](review-measurements.json) used Node 24.22.3, WebCrypto and an in-memory session storage adapter on a shared host. After 10 warmups, 100 saves measured 0.343 ms at the median, 2.922 ms at p95 and 4.038 ms at p99. Restoring with a fresh key derivation took 1.328 ms, 5.627 ms and 9.626 ms respectively. The test checks fresh nonces and identical recovered data outside the timer. Browser storage latency, rendering and network access are excluded.

The [passage comparison](../../scripts/vroom-anchors-conformance.mjs) loads the pinned Pi text and anchor functions with single-writer character IDs and a change adapter. It checks 15 whole-file saves, seven ordered replacement batches and 23 steps in ten sequences. The [WebAssembly tests](../../test/integration/pane-anchors.test.mjs) compare 22,572 combinations of nonempty selections, replacement ranges, insert lengths of 0, 1 or 3 and both right-edge states on documents of one to eight UTF-16 units. Of these, 4,752 delete the entire passage and 10,296 leave it attached with its last original character removed. Later text inserted at that edge belongs to the surviving passage.

Tracking requires a continuous history of saved edits to the same file and a verified current digest. Missing change records, including older host writes, require a fresh selection. A deleted passage stays detached even if identical text appears. In Chromium each deleted note needs an individual decision. Tests cover mobile recovery, all-deleted batches, invalid edits after the last selection disappears, revoked access and exact retries after a lost reply. A pending send keeps its original revision. This comparison does not exercise concurrent writers or live cursors.

Run `node test/integration/pane-anchors.test.mjs` to measure 50 notes on 4,001 UTF-16 units through one batch of 100 edits. The [Linux x86-64 samples](anchor-measurements.json) used Node 24.22.3 on a shared host with other tests running. After 10 warmups, 100 projections took 9.649 ms at the median, 29.623 ms at p95 and 36.288 ms at p99. The timer includes history checks, the V WebAssembly calls, quote extraction and private text checks. Digest computation, storage, network, rendering and assertions are outside the timer.

The [review decisions](../../cmd/vroom_canvas/reviews.v) share the exact function bodies between verification and the browser. The pinned WebAssembly compiler rejects contract syntax. [The verification script](../../scripts/verify.sh) enables the marked contracts in a temporary copy. V with Z3 proved 398 obligations across seven functions, including 264 for passage movement, deletion, right-edge state and packed offset bounds and 13 for the distinction between a quoted passage and a note without a quote. The right-edge postcondition checks both states explicitly. When an edit starts at the end of a passage, a surviving right anchor keeps its position and a removed anchor moves past the inserted text. This avoids seven multiplication checks in the proof and preserves the same position rule. This proof covers the decision functions given the supplied evidence. The browser adapter, WebCrypto and the host's receipt are outside that proof.

The [timing samples](document-measurements.json) cover 11 replacements or 11 comments on a 2,916-byte document with CRLF line endings and emoji. Each implementation ran 10 warmups and 100 measured iterations on Linux x86-64 using Node 24.22.3 or V 0.5.3 (396bde5) with GCC. Output digests were compared outside the timer. All figures below are in microseconds.

| Work | Implementation | Median | p95 | p99 |
| --- | --- | ---: | ---: | ---: |
| Ordered edits | Pi | 43.168 | 315.933 | 836.367 |
| Ordered edits | V | 37.716 | 401.928 | 821.891 |
| Quotes and comment text | Pi | 19.942 | 148.377 | 439.614 |
| Quotes and comment text | V | 38.508 | 443.378 | 891.829 |

The V review path took about twice as long at the median. Tail timings varied widely on the shared host. These are in-memory operations. Storage, permissions, network transfer and browser rendering are measured separately or excluded. The signed-in scenario checks [saved selections](files.md#review-a-markdown-file), message replay and opening the exact reviewed file through the authenticated API.

To reproduce, use Node 24 and a trusted local clone containing the pinned Pi revision. The ordinary V tests use committed fixtures and work offline.

```sh
node scripts/vroom-inventory.mjs ../pi --check
HASHISH_DOCUMENT_BENCH=1 node scripts/vroom-document-conformance.mjs ../pi --check
HASHISH_DOCUMENT_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomfs/document_conformance_test.v
HASHISH_CHECKOUT_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/checkout_test.v
```

## Live tool output

The [job host](tool-output.md) runs a local tool and delivers bounded progress followed by a terminal frame. The [comparison](../../scripts/vroom-tool-output-conformance.mjs) exercises the pinned Durable attempt, Chord progress publisher and Durable final result with a synthetic clock and an in-memory slot. It covers 14 invocations, 35 intermediate views, nine overlap costs, skipped bytes and the final warning. The [V tests](../../hashish/internal/durable/tool_output_test.v) also cover late writes, observer failure, cancellation, counter bounds and an observer held open while the tool returns. Live scheduling can coalesce intermediate progress. A successful attempt always delivers a terminal frame.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-tool-output-conformance.mjs "$PI_REPO" --check
HASHISH_MEMORY_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/tool_output_test.v
.tools/v/v -cc gcc run examples/vroom/tool-output
```

The benchmark starts with a claimed job. One local tool emits 229,376 bytes of repeated lines, reports a gap of 65,536 bytes, then writes an 18-byte summary. The 24-byte, two-line tail must contain the complete summary. The timer includes delivery to a local channel and joining the observer. After 10 warmups, the harness reports 100 samples and nearest-rank percentiles in nanoseconds. The test excludes external tools, database writes, network latency and terminal rendering.

## Chord output streams

The [V buffer](../../hashish/internal/chord/output_buffer.v) retains the first or last lines of tool output within byte and line limits. It decodes split UTF-8 sequences, accounts for omitted chunks, and strips terminal control sequences from the displayed snapshot. The [progress scheduler](../../hashish/internal/chord/progress.v) coalesces pending changes, paces callbacks at 100 KiB/s with a configurable minimum interval, and lets a final writer settle pending waiters on stop. These primitives run in the Chord library. The existing model protocol still commits a complete reply.

The [pinned comparison](../../scripts/vroom-output-conformance.mjs) checks 5,642 byte and line windows and 17 streams against Chord. [Offline tests](../../hashish/internal/chord/output_parity_test.v) also compare retained bytes before and after each snapshot, dropped lines and final decoder flush. Separate [scheduler tests](../../hashish/internal/chord/progress_test.v) cover early timer wakeups, commit overlap, error handling and shutdown. A wait requested after stop fails immediately.

[Command tests](../../hashish/internal/chord/output_command_test.v) launch a synthetic child that exits with code 23. Seven payloads run once on stdout and once on stderr. The [process adapter](../../hashish/internal/nativeprocess/output.c.v) preserves raw bytes across Windows pipe reads so a partial UTF-8 character cannot trigger a per-chunk ANSI conversion. Each run compares the final diagnostic with the pinned command wrapper, including the exact 65,536-byte limit, one byte over, multi-megabyte output, lines, split UTF-8 and terminal controls. The tests compare the retained text digest and length, the discarded bytes and lines and the final marker. The [retention decision](../../hashish/internal/contracts/transport.v) reserves the preceding byte or newline without incrementing a maximum integer. An unlimited line count previously reduced a multi-chunk diagnostic to its last chunk.

These checks cover one pipe at a time. They do not establish ordering between concurrent writers or cancellation of a process tree. The [worker protocol](../extensions.md) continues to withhold private diagnostics from model responses.

```sh
.tools/v/v -cc gcc test hashish/internal/chord
node scripts/vroom-output-conformance.mjs /path/to/pi --check
HASHISH_CHORD_OUTPUT_BENCH=1 node scripts/vroom-output-conformance.mjs /path/to/pi --check
```

The optional benchmark uses the same trusted checkout and Node 24 setup as [transcript search](search.md#reference-checks-and-timings). Both versions processed 512 chunks totaling 143,360 bytes with snapshots every 16 chunks and a final flush. Limits were 8,192 bytes and 100 lines. Output hashes, peak buffered text, and omitted counts matched. [Raw results](output-measurements.json) include 50 timed samples after five warmups per mode on Linux x86-64 with GCC and V 0.5.3. Peak buffered text counts the decoded chunks before compaction. It excludes allocator and runtime memory.

| Retained output | Peak buffered bytes | Chord p50 / p95 / p99, ms | V p50 / p95 / p99, ms |
| --- | ---: | ---: | ---: |
| Start | 3,640 | 2.509 / 6.226 / 7.219 | 1.039 / 2.009 / 2.173 |
| End | 6,861 | 3.157 / 5.949 / 6.320 | 4.349 / 9.499 / 12.810 |

The V buffer can reuse a full head snapshot. Keeping the end requires reprocessing the changing suffix, which was slower in V on this workload.

## Reproduce from the repository root

Build the [pinned compiler](../../README.md#inspect-a-workflow-offline) first. These examples use Linux, GCC, SQLite with FTS5, Z3, curl, OpenSSL, Node, libsecret, dbus-daemon and GNOME Keyring. Ubuntu x64 CI uses the test-only Playwright dependency with the runner’s Chrome installation. For local browser checks, set `CHROMIUM_PATH` to the installed Chrome or Chromium executable. All test identities, messages and products are disposable. No production tenant or model key is required.

```sh
.tools/v/v -cc gcc -o bin/hashish cmd/hashish
.tools/v/v -cc gcc test hashish cmd/hashish sdk/extension examples/extensions
bash scripts/verify.sh
bin/hashish check
bin/hashish review
node --test test/integration/oauth.test.mjs
npm ci --prefix test/integration --ignore-scripts --no-audit --no-fund
export CHROMIUM_PATH=/path/to/chromium
npm test --prefix test/integration
node --test test/integration/standards.test.mjs
HASHISH_VROOM_BROWSER=1 HASHISH_VROOM_BENCH=1 node --test test/integration/oauth.test.mjs
HASHISH_DURABLE_TURN_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/bench_test.v
HASHISH_DURABLE_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/bench_test.v
HASHISH_CHORD_BENCH=1 .tools/v/v -cc gcc hashish/internal/chord/bench_test.v
```

The browser suite tests the embedded assets with isolated responses, including narrow screens, keyboard and touch interaction, denied access, draft preservation, room management and directory filtering. The additional browser flag runs Chromium against the real V binary and disposable HTTPS issuer. Set `HASHISH_VROOM_SCREENSHOTS` to an existing private directory to capture the room map, create dialog, workspace, Markdown review, reviewed passages, context, reference picker, handoff, synthetic model response, search results, targeted entry and metrics views. The launcher URL contains a secret. Never publish it.

## What the checks establish

- The [integration scenario](../../test/integration/vroom.mjs) goes through two signed-in users, separate browser hosts and CLI processes. It checks repeatable handoffs across CLI and browser API, request replay, stale evidence, ownership, task recovery, forks, revocation, metrics isolation and absence of message text from the audit database.
- The [Chord](../chord.md) and [Durable](../durable.md) tests cover transaction conflicts, concurrent updates, typed JSON, historical revisions, reset boundaries, interrupted claims, stale worker completions and retry exhaustion. The [delta vectors](../../hashish/internal/chord/testdata/pi-delta.json) cover 16 accepted inputs and 8 expected rejections at the reference revision. The upstream decoder was also checked against 16 V-generated batches.
- Formal checks prove postconditions for selected pure functions including [storage](../../hashish/internal/contracts/chord.v), [room transitions](../../hashish/internal/contracts/durable.v), [Vroom authorization and context](../../hashish/internal/contracts/vroom.v), [reference authorization](../../hashish/internal/contracts/references.v), [guidance bounds](../../hashish/internal/contracts/guidance.v) and [map routing](../../hashish/internal/contracts/productmap.v). SQLite, network behavior, native bindings, rendering and the entire executable remain outside those proofs.
- `hashish vroom stats` measures product-specific logical storage and the signed-in user's terminal Vroom operations. It groups by action and reports counts, outcomes, elapsed sum, min, max and nearest-rank p50, p95 and p99 in whole milliseconds. It excludes the stats call itself. These internal action spans start after authentication, broker admission and argument validation. Earlier denials appear in the host or broker audit trail. Trace the complete request with [activity and telemetry](../observability.md).

## Personal model usage

Run `hashish vroom stats` from the product root, or open **Metrics** in a room. Both require the approved statistics skill and read access. The server checks the identity and grant again before releasing the report.

- `usage` counts accepted responses across your rooms in the product, including [private summary drafts](summaries.md#request-a-private-draft) even when you never publish them.
- `usageByModel.models` separates providers even when they report the same model ID. Each row has `provider`, `model`, `responses`, `inputTokens`, `outputTokens` and their token sum in `totalTokens`. A worker reports the model ID. The host takes the provider name from the authorized task or draft request.
- `usageByModel.unattributed` accounts for older clients and new model IDs beyond the per-room limit. [The meter](usage-state.md#vroom-integration) updates both documents atomically with the response. Stats read both from one Chord snapshot. Invalid or inconsistent counts fail the request. Use a 64-bit integer parser for large CLI counters. The map sends numbers above 2⁵³ − 1 as decimal strings to preserve every digit in the browser.
- [Reported failures](usage-state.md#reported-failures) appear in `failedUsage` when workers supply counts. `reportedUsage` combines those counts with accepted responses. Both include totals and per-model rows.
- [Personal phase telemetry](durable-telemetry.md#personal-phase-telemetry) covers leased checks and requests, including retries and observed cancellations. `vroom.first_delta` measures time to first validated streaming text even when the reply finishes before a preview is saved.
- [Provider streams](durable-telemetry.md#provider-streams) compare public delta counts, outcomes and three distinct timing distributions. The [signed-in comparison](../../test/integration/generation.mjs) replays [pinned events](../../test/integration/pi-streams.json) through both streaming worker builds using local HTTP fixtures. It delays public text by 180 ms, holds the stream open for 550 ms, and checks the first committed preview follows the first worker text. It also checks a clean early EOF, a refusal before any text, replay and a separate account.
- `vroom.first_preview` measures elapsed time from invoking the worker through the first saved preview of an attempt. It includes buffering, authorization and local storage. Each attempt that publishes a preview contributes one sample even if the stream later fails or is cancelled. Fast replies without previews have no sample. `vroom.preview` measures each publication separately. Neither event contains provider or model names.

A fork starts a fresh meter. Reset preserves the room's prior charges. Replaying a settled task, retrying a storage conflict or recovering an expired lease adds no usage. A provider may bill an attempt even if it returns no counts. The [Pi signal checks](durable-telemetry.md) validate data in memory and do not export these measurements.

The native jobs also record two independent in-memory benchmarks with ten warmups and 100 samples per system. They time [512 accounting records](usage-state.md) and [one catalog review over 3,420 keys](catalog-freshness.md), excluding network and storage.

## Map shortcut visibility and recovery

The [comparison](../../scripts/vroom-page-slots-conformance.mjs) runs the pinned Roam page slot class with a simulated identity signal, deterministic clock and in-memory Storage. The [browser module test](../../test/integration/pane-slots.test.mjs) replays 38 scenarios, comparing 128 observed values and the remaining records. These include delayed sign-in, writes before subscriber callbacks, parser side effects, rollback to a previous version, eviction of unread values, protected drafts, and restoration after a write cannot fit.

The [V WebAssembly decisions](../../cmd/vroom_slots/page_slots.v) have 131 proof obligations. [Two server gates](../../hashish/internal/contracts/slot_access.v) add six. [Seven sequence models](../../test/verification/page_slot_steps.v) check nine obligations, including a directory shortcut after access changes and unread records under quota pressure. The browser module measured 4,398 bytes against a 4,608-byte limit and has no imports. The proofs assume accurate identity, access, storage and attachment facts. JavaScript delivers browser events and stores values. The tests exercise those bindings separately.

The [six Chromium cases](../../test/integration/page-slots.mjs) cover phone and desktop controls, independent products, retained controls after withdrawal, owner changes, invalid data, wrong actions and unavailable storage. The [two-product test](../../test/integration/portfolio-probe.mjs) creates a Vroom from the filtered directory, restarts the host and checks that a different product cannot read the room. The tested scope is two approved actions with per-origin visibility. React bindings, third-party code and cross-device shortcut sync are outside this scope.

On Linux x64 with Node 24 the median for 32 writes and 32 restores across 16 products was 225 µs, p95 was 651 µs and p99 was 1,233 µs over 100 samples after ten warmups. This measures the generated module and adapter with in-memory Storage, excluding browser rendering, physical storage and transport.

Use Node 24 with the pinned Pi checkout. The portfolio test also needs a current Linux CLI, Chromium and the integration environment.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-page-slots-conformance.mjs ../pi --check
node --test test/integration/pane-slots.test.mjs
node --test --test-name-pattern="page slot" test/integration/canvas-ui.mjs
node --test test/integration/portfolio-probe.mjs
```

## Registered browser scripts

The [source comparison](../../scripts/vroom-registered-conformance.mjs) executes Chord's registered script wrapper, browser loader, module wrapper and evaluator at the [pinned revision](upstream.json). The reference uses an in-memory script element and a single host package. The [V replay](../../hashish/internal/chord/registered_test.v) checks every wrapper, URL and integrity value. The [Chromium suite](../../test/integration/registered-facets.mjs) matches all 16 outcomes, including four successful mounts and 12 refusals. The refused cases cover wrong names and digests, absent registration, transport failure, unsupported imports, invalid exports and exceptions.

Nine more browser cases check duplicate or invalid callbacks, multiple or unknown actions, integrity failure before execution, product scope, a late response after withdrawal, retry and ignored product URLs. The [compiled host scenario](../../test/integration/application-translations.mjs) checks the exact bytes received at phone and desktop sizes, one request per approved script per browser across language changes, and absence of the private map header on those requests.

The [server decisions](../../hashish/internal/contracts/facet.v) have 12 proof obligations, the [browser decisions](../../cmd/vroom_facets/choices.v) have nine, and [five models](../../test/verification/facet_steps.v) cover changed bytes, foreign hosts, reused approvals, publication and access loss. They assume the supplied comparison and authorization facts. Hash calculation, browser integrity enforcement, script evaluation, DOM behavior and transport are exercised separately. The [WebAssembly test](../../test/integration/pane-facets.test.mjs) checks all 72 Boolean input combinations and a 2,560-byte budget. The generated module measured 2,485 bytes and had no imports.

The V test measured 100 samples after ten warmups on Linux x64 with V 0.5.3 at `396bde5` and GCC. Publication checks one pin, constructs the registered script and serializes its manifest. Lookup reads an already published in-memory path. The timings exclude network, browser and setup code. Other checks shared the host.

| Operation | Median µs | p95 µs | p99 µs |
| --- | ---: | ---: | ---: |
| Publish one script | 27.949 | 99.596 | 190.532 |
| Fetch one path 1,000 times | 59.028 | 232.108 | 514.378 |

Use Node 24 and the pinned Pi checkout. The signed-in test uses the Linux integration environment and a current CLI.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-registered-conformance.mjs ../pi --check
.tools/v/v -cc gcc run scripts/build-vroom-canvas.v --check
.tools/v/v -cc gcc hashish/internal/chord/registered_test.v
.tools/v/v -cc gcc hashish/internal/canvas/server_test.v
.tools/v/v -cc gcc hashish/internal/engine/map_test.v
node --test test/integration/pane-facets.test.mjs
node --test --test-name-pattern='registered facet' test/integration/canvas-ui.mjs
HASHISH_VROOM_BROWSER=1 node --test test/integration/oauth.test.mjs
bash scripts/verify.sh
```

## Browser language and appearance

The [pinned comparison](../../scripts/vroom-application-translations-conformance.mjs) reads Roam's language list, runs its language option formatter and evaluates selected catalog strings and message calls. It uses a stub for the choice validator after checking the eight fixed tags. The [V replay](../../hashish/internal/roomlocale/page_test.v) checks 21 language selections and 880 labels across ten namespaces. Of these, 600 come from Pi and 280 are Vroom terms. For each non-English language the test removes each namespace in turn. All 70 cases check English fallback and continued translation of the other namespaces.

The [signed-in browser test](../../test/integration/application-translations.mjs) uses a phone viewport and a desktop on an English device to check the same person's choices, all eight languages, theme changes, reset, an independent reader and unchanged product data. [Browser fixtures](../../test/integration/canvas-ui.mjs) also simulate conflicting writes, missing responses and unavailable choices. [Six V decisions](../../hashish/internal/contracts/web_language.v) add 55 proof obligations for device input bounds, language priority, saved selection state, theme and access. [Six sequence checks](../../test/verification/web_language_steps.v) use the same decisions. The proofs assume parsed inputs. Catalog text, SQLite, browser rendering and sign-in are tested separately.

The [German page comparison](../../scripts/vroom-translation-pages-conformance.mjs) extracts assertions from two pinned browser tests. The [adapter](../../test/integration/translated-pages.mjs) runs them against the signed-in V service in Chromium at desktop and phone widths. It selects German, opens a fresh English browser context and checks the translated Coding action. The session checks cover canceling sign-out, clearing the current tab and keeping the other account independent. These runs use emulated viewports.

A Linux x64 sample of 100 localized responses with 880 labels had a median of 5.024 ms, p95 of 13.425 ms and p99 of 16.252 ms. Encoded sizes ranged from 4,613 to 5,412 bytes.

One Linux x64 run with V 0.5.3 at `396bde5` and GCC measured 100 localized response objects after ten warmups. With 832 labels the median was 3.967 ms, p95 was 8.804 ms and p99 was 14.770 ms after the other suites finished. Encoded sizes ranged from 4,328 to 5,024 bytes. A separate run during compilation and browser tests had a 17.536 ms median and a 47.764 ms p95. The earlier 616-label sample had a 2.197 ms median. These shared-host samples do not isolate the cost of the additional strings. The timer includes the embedded catalog reads, composition, rendering and JSON encoding. It excludes storage, network and browser work.

Use Node 24, the pinned Pi checkout and the Linux integration environment for the signed-in test.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-application-translations-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-translations-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/internal/roomlocale/page_test.v
.tools/v/v -cc gcc hashish/internal/engine/map_test.v
node --test --test-name-pattern='account language keeps drafts' test/integration/canvas-ui.mjs
HASHISH_VROOM_BROWSER=1 node --test test/integration/oauth.test.mjs
bash scripts/verify.sh --recovery
bash scripts/verify.sh --sequences
```

## Personal preference synchronization

The [source comparison](../../scripts/vroom-personal-preferences-conformance.mjs) runs Pi's validators and preference callbacks from pinned Git blobs. The reference uses an in-memory table and test host. V replays all 93 cases with its own declarations and SQLite store, including 28 rejected writes. A version-two reader migrates a version-one value for display. Reading again with version one recovers the original. A committed version-two write blocks older writers.

The generator also executes all four original preference service tests with an in-memory host. Its four controls change the admitted account, remove schema validation, suppress migration or allow an older client to overwrite a newer row. Each change must cause the expected assertion to fail. V replays [36 operations](../../hashish/internal/roomplugins/personal_conformance_test.v) with private SQLite stores. Each request reopens the database. A separate test restarts the server.

The [browser replay](#compiled-web-fixtures) covers the four original choice cases, a numeric menu and an empty option with a placeholder. After an interrupted page, a repeated completion cannot add a refusal to the new row.

The [registry tests](../../hashish/internal/roomregistry/registry_test.v) match 21 snapshots of preference views, sections and profile rows, including duplicate owners and handover. The [panel tests](../../hashish/preference_panel_test.v) replay 17 renders of Pi’s `usePreference` with simulated hooks. [Panel decisions](../../hashish/internal/contracts/personal_panel.v) and [three compositions](../../test/verification/personal_panel_steps.v) add 24 proved conditions for fallback, offline reads, reconnects, sign-out and submission. The [socket test](../../hashish/testing/personal_test.v) exercises a disconnect while another sign-in updates the same setting.

The [language replay](../../hashish/testing/page_language_test.v) compares Pi's server callbacks for the fallback and shipped chrome against 12 local WebSocket observations with three refusals. A second sign-in changes the preference through the settings object. The page sees the same stored value. The test also restores separate accounts after restart, invalidates old handles and refuses a caller-supplied identity. Without storage the page opens with no language selected.

For [preference choices](plugins.md#handle-overlapping-preference-choices-in-v), the generator extracts the component's pick logic and runs the four original test callbacks using controlled promises, hooks and a simulated menu. The [V tests](../../hashish/preference_choice_test.v) replay 25 steps across six rows. The [live server suite](../../hashish/testing/personal_test.v) compares eight more reference steps with the Vroom test server. It checks separate sign-ins for the same person, a different person, worker denial, invalid versions, private storage and restart. The [choice decisions](../../hashish/internal/contracts/preference_choice.v) and [three sequences](../../test/verification/preference_choice_steps.v) have 28 proved conditions. These comparisons cover ordering and values. They do not exercise React layout or an external browser provider.

The [signed-in test](../../test/integration/personal-preferences.mjs) uses separate keyrings, processes and sign-ins on the same primary root. It checks a stale save, another person's defaults, restart, unchanged product data and audit exclusions. The [browser tests](../../test/integration/canvas-ui.mjs) cover desktop and mobile, lost acknowledgements and unsent drafts. The [contracts](../../hashish/internal/contracts/personal_preferences.v) and [six sequences](../../test/verification/personal_steps.v) prove the scalar decisions. SQLite, the issuer and browser rendering are exercised by tests.

Run from the repository root. The OAuth suite needs the Linux integration environment and a current CLI.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-personal-preferences-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/preference_choice_test.v
.tools/v/v -cc gcc hashish/preference_panel_test.v
.tools/v/v -cc gcc hashish/internal/roomregistry/registry_test.v
.tools/v/v -cc gcc hashish/testing/personal_test.v
.tools/v/v -cc gcc hashish/testing/page_language_test.v
.tools/v/v -cc gcc hashish/internal/roomplugins/personal_conformance_test.v
.tools/v/v -cc gcc hashish/internal/roomplugins/personal_store_test.v
.tools/v/v -cc gcc hashish/internal/canvas/server_test.v
.tools/v/v -cc gcc hashish/internal/engine/map_test.v
node --test --test-name-pattern='personal transcript detail' test/integration/canvas-ui.mjs
node --test test/integration/oauth.test.mjs
bash scripts/verify.sh --recovery
```

On Linux x64 with V 0.5.3 and GCC, the storage test opened a fresh connection for each operation. It discarded the initial pair and checked every read against its preceding committed write. These times exclude sign-in, HTTP and rendering.

| Operation | Samples | Median ms | p95 ms | p99 ms |
| --- | ---: | ---: | ---: | ---: |
| Read | 100 | 0.436 | 1.571 | 2.843 |
| Save with full synchronization | 100 | 4.210 | 8.192 | 9.552 |

## Live transcript steps

The [comparison](../../scripts/vroom-live-steps-conformance.mjs) runs the pinned Pi transcript functions against the [provider block fixtures](../../hashish/internal/durable/testdata/pi-provider-blocks.json). The [V tests](../../hashish/internal/durable/live_steps_test.v) compare 165 frames across 18 traces, 19 selected tool parts and 126 unchanged step lists. Each trace checks an empty read before start and a stale read after commitment. Extra tests cover blank text, two calls, repeated summaries, lost permissions and the timestamp boundary.

The [lease tests](../../hashish/internal/durable/live_room_test.v) cover late writers, retry, cancellation and private argument isolation. The [signed-in test](../../test/integration/model-policy.mjs) pauses a V worker until independent readers have checked the status and text. Enable `HASHISH_LIVE_PROVIDER_TEST` to repeat that exchange with the [bundled streaming adapter](../../examples/extensions/local-model/stream.v) and a [loopback server](../../test/integration/model-live-local.mjs). The [desktop and mobile tests](../../test/integration/canvas-ui.mjs) use synthetic snapshots including a matching inherited task ID. See [live response steps](README.md#live-response-steps) for what each reader sees.

Run the checks from the repository root with a current CLI and the Linux OAuth test prerequisites.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-live-steps-conformance.mjs ../pi --check
HASHISH_LIVE_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/live_steps_test.v
.tools/v/v -cc gcc hashish/internal/durable/live_room_test.v
.tools/v/v -cc gcc hashish/internal/extensions/live_steps_test.v
.tools/v/v -cc gcc sdk/extension/preview_status_test.v
.tools/v/v -cc gcc -d local_model_choices -d local_model_thinking -d local_model_finish -d local_model_stream examples/extensions/local-model/stream_test.v
HASHISH_LIVE_PROVIDER_TEST=1 node --test test/integration/oauth.test.mjs
node --test --test-name-pattern='live response steps|live generation checkpoints|mobile interrupted generation' test/integration/canvas-ui.mjs
bash scripts/verify.sh --recovery
```

A timed cycle opens one private stream, accepts 15 events, builds a view after every event, suppresses the committed answer and closes the handle. The trace includes a summary, ordinary text and one tool proposal. In one shared Linux x64 run with V 0.5.3 and GCC, 100 samples after ten warmups took 1.184 ms median, 4.949 ms p95 and 7.226 ms p99 per cycle. Other verification ran concurrently. The measurement excludes provider latency, storage and browser rendering.

## Streaming checkpoints

The [source comparison](../../scripts/vroom-partial-conformance.mjs) runs the pinned Durable progress, interruption, retry and context logic against Chord's change tracker. Provider events, the timer and storage are simulated. [Seven traces](../../hashish/internal/durable/testdata/pi-partial.json) cover 13 intermediate text states, completion with and without an unsaved suffix, abort and lease recovery. The [V tests](../../hashish/internal/durable/durable_test.v) check the same saved text, final context and absence of duplicate usage against SQLite. Pi's deferred flush policy, exact retry timing, thinking blocks, tools and provider billing remain outside this comparison.

The signed-in [generation](../../test/integration/generation.mjs) and [browser](../../test/integration/vroom-views.mjs) fixtures compile the streaming example and use a loopback SSE server. The server waits for an independent CLI read before cancellation and for Chromium to render a prefix before sending the final response. A separate revocation occurs before the first progress write. These tests use synthetic responses without a model download. In `vroom stats`, `vroom.preview` covers each attempted publication, including reauthorization and persistence. A denied identity or policy check counts as denied. Invalid text, lost leases and storage errors count as failures. The metrics exclude prompt and response text and remain scoped to the signed-in subject.

The [persistence benchmark](../../hashish/internal/durable/bench_test.v) alternates two rooms for 55 turns each, dropping the first five timings per room. Both store the same 256-byte prompts and 1,024-byte answers. The streaming room saves four prefixes per answer at 256-byte intervals. Timings exclude provider latency, throttling, identity and policy checks, and display. The native jobs compile the streaming worker and print `Vroom preview batch` for each platform.

| Linux x64 with V 0.5.3 and GCC | Samples | Median ms | p95 ms | p99 ms |
| --- | ---: | ---: | ---: | ---: |
| Save one prefix | 200 | 4.42 | 8.82 | 11.33 |
| Submit, claim and settle | 50 | 14.10 | 28.86 | 73.92 |
| Same turn with four saved prefixes | 50 | 35.38 | 49.39 | 51.10 |

In this [local run](preview-measurements.json) the room with no previews used 372,121 logical bytes across 166 commits. Saving four prefixes used 896,027 bytes across 386 commits. Both rooms retained 110 messages and charged 55 responses. The counts include warmup. Actual SQLite files include additional data and page overhead.

```sh
node scripts/vroom-partial-conformance.mjs /path/to/pi --check
HASHISH_PREVIEW_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/bench_test.v
```

## V browser decisions

The [generated canvas module](../../hashish/internal/canvas/tiling.js) is built from [V sources](../../cmd/vroom_canvas). The [layout tests](../../test/integration/pane-layout.test.mjs) compare 384 grid conversions and pruned layouts across 1–48 tiles with an ordered fingerprint produced by the renderer at `a2f798d`. They also check malformed inputs, 12-deep trees, limits, moves, stale read receipts and the module import list. Separate suites cover [commands](../../test/integration/pane-commands.test.mjs), [geometry and keyboard navigation](../../test/integration/pane-geometry.test.mjs) and [map gestures](../../test/integration/pane-map.test.mjs). See the [build commands](dashboard.md#verification). Native contracts cover the host's permission and layout decisions. Browser WebAssembly is tested separately and is outside those proofs.

## Room status

Run `node scripts/vroom-marks-conformance.mjs /path/to/pi --check` using Node 24 and the pinned Git checkout. The [comparison](../../scripts/vroom-marks-conformance.mjs) runs the session plugin's `factsOf`, `markOf`, `reasonOf` and `finalAnswer` against 32 states and 10 text inputs. The [V tests](../../hashish/internal/durable/attention_test.v) compare precedence, missing marks and answers, final text and whitespace, then exercise live tasks, forks, resets and rooms created before this index. The [private store tests](../../hashish/internal/readmarks/store_test.v) cover concurrent updates, rollback, corruption and replay.

Vroom uses ordered local answer revisions in place of Roam's millisecond timestamps. This preserves order when answers share a timestamp. Vroom treats queued work and delayed retries as active until settlement. A terminal failure persists through other edits until a new task transition or reset. The [signed-in integration](../../test/integration/generation.mjs) checks independent viewers, invalid proposals and the absence of personal read positions in the CLI transcript. Tool calls, multipart answers, synced device identities and remote Roam storage remain outside the comparison.

## Message pages

Run `node scripts/vroom-page-conformance.mjs /path/to/pi --check` with Node 24. The [pinned comparison](../../scripts/vroom-page-conformance.mjs) uses Roam’s entries query validator and message projection with Durable’s in-memory storage. It covers 39 pages of text entries, empty and forked conversations, both directions, inclusive bounds and 15 invalid queries. It normalizes sparse upstream IDs to visible ordinal positions. The [V tests](../../hashish/internal/durable/page_test.v) account for the separate creation event in Vroom, verify the original source of each message, and check resets, nested forks and snapshot reads against SQLite. This comparison excludes attachments and tool-call payloads.

The [map checks](../../hashish/internal/engine/map_test.v) exercise cross-product denial, mixed requests, missing read access and changes in the signed-in principal. The [browser checks](../../test/integration/canvas-ui.mjs) exercise the dialog, keyboard navigation and recovery. Only the operation label `vroom.entries` and timing and outcome metrics enter the telemetry summary.

The [two-product browser scenario](../../test/integration/portfolio-probe.mjs) creates a room from each product on a signed-in map, posts a message and pins the product revision. It starts a fresh Vroom process, compares both context packets, checks cross-product read denials and confirms that a context check in one product leaves the other's phase history empty. It revokes access to the secondary product while the map is open and checks room, stats and telemetry denials. Run `node --test test/integration/portfolio-probe.mjs` from the repository root on Linux with the Chromium and Secret Service dependencies used by the OAuth suite.

## Successful model completions

The [pinned comparison](../../scripts/vroom-completion-conformance.mjs) exercises 77 normal stops and 159 length stops across 18 window settings, including an absent window. All 236 settle. The separate AI overflow check flags 16 normal and 59 length stops. The [V tests](../../hashish/internal/durable/completion_test.v) check each decision, including the 81 cases without text. A further 99 original-limit probes produce 27 short stops, including 24 without a context warning. The [next conversation](completions.md#preserve-conversation-order) retains the empty assistant slot between two user messages.

The [loopback check](../../test/integration/provider-completions.mjs) starts one worker per synthetic Chat Completions request. It times process creation through exit, including HTTP and decoding. Each mode adds four untimed valid controls, one next-turn history check and 24 refusals, including fractional and underflow counts. Across both modes this covers 530 launches. Compilation, assertions, real model inference and host persistence are outside the measured interval.

| Linux x64 worker | Timed requests | p50 ms | p95 ms | p99 ms |
|---|---:|---:|---:|---:|
| Single response | 236 | 17.029 | 29.284 | 54.019 |
| Streaming | 236 | 20.668 | 32.418 | 58.998 |

[Raw samples](completion-ns.json) are in fixture order. Percentiles use nearest rank. These sequential runs shared the host with compiler work, so relative times reflect different workloads. Each native CI job records its own samples. Run `node test/integration/provider-completions.mjs` with Node 24 and the pinned V toolchain.

## Scheduled and held prompts

The [V release test](../../hashish/internal/durable/wake_test.v) checks the queue, the lease and the message index after a restart, abort, expired hold or repeated receipt. The [signed-in integration](../../test/integration/generation.mjs) also checks reauthorization, rejection of fabricated signals, frozen input and usage. The [signal comparison](../../scripts/vroom-signals-conformance.mjs) replays 339 decisions from the pinned source.

| Local Linux x86-64 operation | p50 | p95 | p99 |
| --- | ---: | ---: | ---: |
| Commit a release | 4.932 ms | 11.883 ms | 15.834 ms |
| Claim and publish the prompt | 4.736 ms | 9.585 ms | 13.353 ms |
| Both commits | 9.966 ms | 19.178 ms | 22.755 ms |

[Raw nanoseconds](wake-ns.json) cover 10 warmups and 100 timed pairs in a temporary product on a shared Linux machine with V 0.5.3 at `396bde5` and GCC 14.2. Each pair uses a fresh room. One stopwatch records the release and combined elapsed time. Subtraction gives the claim time for that pair. Percentiles use the nearest rank of each series. Timing includes SQLite persistence. It excludes room setup, initial submission, authentication, context assembly, provider calls, receipt replay and settlement. All 110 synthetic turns settled with one prompt, one answer and one usage record each.

See [how to run the benchmark](signals.md#reproduce-the-checks). The OS matrix checks every sample sum and the three percentile ranks independently.

## Deferred model turns

The [source-pinned comparison](../../scripts/vroom-deferred-conformance.mjs) covers 56 poll schedules, 28 interrupted polls, six cancellation cases and four restarts across two providers. [Durable tests](../../hashish/internal/durable/deferred_test.v) compare wake times and recovery decisions and check lease expiry, duplicate abort receipts and metering. The [signed-in flow](../../test/integration/generation.mjs) exercises a follow-up, a later edit, revoked access and an unavailable worker during cleanup. The [interruption test](../../test/integration/deferred-recovery.mjs) kills the host during cancellation and while polling each of two synthetic adapters. It checks recovery under the original identity, provider and policy after expiry.

The [signed-in restart test](../../test/integration/deferred-recovery.mjs) uses two synthetic providers and isolated Secret Service collections. It checks that each provider receives its own job ID and exact conversion data across restarts, a missing item blocks a poll, replacement tokens take effect and an interrupted cancellation can resume. Private job contents must stay out of the room, transcript and audit database. The [V checks](../../test/verification/handle_steps.v) cover the decisions behind release, replacement and cleanup. They assume the host reports the correct identity, time and storage results.

Run `HASHISH_JOB_PIPE_BENCH=1 v -cc gcc hashish/internal/extensions/deferred_test.v` to measure the [private worker pipe](../../hashish/internal/extensions/deferred_test.v). The native jobs publish 100 measurements after ten warmups as `Vroom private job pipe`. These times include starting a local worker and exchanging its control frame. They exclude provider network latency and keystore access.

The [storage benchmark](../../hashish/internal/chord/delivery_test.v) measures one commit, two cancellation claims, one due scan and one acknowledgement on a private database. Each operation opens its own connection. A simulated clock replaces the reservation wait. The benchmark excludes worker and provider time. After 10 warmups, CI checks all 100 samples and recomputes the nearest-rank percentiles for each native target.

| Synthetic worker on Linux x86-64 | Pairs | p50 | p95 | p99 |
| --- | ---: | ---: | ---: | ---: |
| Start and poll | 32 | 14.370 ms | 53.715 ms | 56.673 ms |

[Raw nanoseconds](deferred-ns.json) include two V processes, pipe I/O and scheduling on a shared host. The requested two-second wait, authorization, durable storage and provider latency fall outside the timed window. Percentiles use the nearest rank. With 32 pairs, p99 is the slowest pair. The [process test](../../test/integration/deferred-worker.mjs) also checks three cancellation receipts and 90 malformed requests separately. See the [setup and reproduction guide](deferred.md#observe-and-verify).

## Overflow recovery

The [source comparison](../../scripts/vroom-overflow-recovery-conformance.mjs) drives the pinned Pi generation task through 18 scenarios and records [22 failed requests](../../hashish/internal/durable/testdata/pi-overflow-recovery.json). Seventeen report overflow and five are ordinary 503 responses. The [V comparison](../../hashish/internal/durable/overflow_recovery_conformance_test.v) tests [the verified routing and placement decisions](../../hashish/internal/contracts/overflow_recovery.v) against those observations.

| Pi decision | Requests | Result |
| --- | ---: | --- |
| Wait for a summary | 11 | Eight placed summaries permit another request. A declined, failed or aborted child stops the turn. |
| Wait for transient retry | 4 | Advance the attempt under the approved retry policy. |
| Stop immediately | 7 | No additional request. Includes repeated overflow with another possible cut. |

Pi runs the resumed provider request in this comparison. Vroom accepts [interactive review](summaries.md#recover-a-rejected-prompt) or [one prior approval](summaries.md#approve-one-recovery-before-sending). The [V recovery tests](../../hashish/internal/durable/overflow_recovery_test.v) cover a lost receipt, interruption before publication, changed grants and context, concurrent edits, a second overflow and the remaining retry budget after a previous 503. The [signed-in test](../../test/integration/generation.mjs) exercises the local HTTP provider, actor and task binding, duplicate prevention, mobile review, usage and replay in a new CLI process. Each of the three preapproved cases sends three requests with distinct keys. The first request fails, the second summarizes and the third either answers or ends the task on a second rejection. Exact replay makes no further calls. The scheduled case checks the time of the first lease. The native test injects a claim one millisecond early, a claim at the deadline and a clock rollback before the continuation. A real remote provider may apply different billing or token accounting.

Two additional signed-in cases submit two saved files in reverse path order. They exercise interactive review and prior consent. Both compare the original and resumed provider inputs to the preview and check one copy of each file and question per answer request. The summary request contains none of them. After manual approval the test edits one file and deletes the other before dispatch. [Browser tests](../../test/integration/canvas-ui.mjs) check desktop and mobile review, including timed activation and invalid references. The [sequence model](../../test/verification/completions.v) verifies that each approved slot remains tied to the original revision. Native tests check denial during publication, draft reuse and changed or missing references.

The [signed-in catalog cases](../../test/integration/model-tools.mjs) exercise a single read followed by manual approval and resumption in a new CLI process, two reads with prior approval, a duplicate provider call ID and a second rejection. They compare assistant and tool messages before and after recovery, count actual read spans, verify distinct provider request keys and check the original usage budget. Revoking a grant blocks both selection and publication. The [engine test](../../hashish/internal/engine/tool_round_test.v) supplies a stored output distinguishable from the live catalog to detect unintended execution. The [sequence proof](../../test/verification/retained.v) covers reuse, duplicate IDs and remaining call slots given valid host facts. This covers the call and result boundary in the pinned [Pi compaction tests](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/test/harness-compaction.test.ts#L294) for selected, read-only catalog tools. Discovery and external side effects remain outside these checks.

Run `HASHISH_RETAINED_BENCH=1 .tools/v/v -cc gcc hashish/internal/engine/tool_round_test.v` to measure reconstruction of one and four saved reads. Each workload uses one catalog node, ten warmups and 100 measured projections. The test compares the complete packet each time. Measurements cover the loaded broker, record checks and packet assembly. They exclude storage, sign-in, lease renewal and provider calls.

Each native CI target runs the following [benchmark](../../hashish/internal/durable/overflow_bench_test.v).

```sh
HASHISH_OVERFLOW_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/overflow_bench_test.v
```

The timer starts at confirmation after an overflow with four earlier messages and one question. Each run uses a fixed local summary of three messages, ten warmups and 100 measured pairs. Resume includes authorization callbacks, rebuilding the packet and committing the note and task together. Replay retrieves the receipt. The test checks the task identity, unchanged attempt, one recorded question and usage. It excludes network latency, interactive review and the final answer. The `Vroom overflow recovery batch` marker carries raw nanoseconds and nearest-rank percentiles.

## Stream errors without an HTTP failure

The [pinned classifier](../../scripts/vroom-stream-errors-conformance.mjs) supplies 223 messages that exercise all 71 transient patterns in Pi’s `isRetryableAssistantError`. The [V worker](../../sdk/extension/stream_errors.v) matched 95 retry candidates and 128 refusals. Each positive case also has a billing veto. Extra controls distinguish status numbers from identifiers and cover whitespace, non-ASCII separators and plan codes.

Run `node scripts/vroom-stream-errors-conformance.mjs /path/to/pi --check` to reproduce the oracle. Run `node test/integration/provider-errors.mjs` to send the same inputs in HTTP 200 event streams. Sixteen additional cases check typed errors, mixed replies, duplicate keys, context limits, missing terminators and chunk boundaries. The test checks the entire reply and stderr for every worker.

On shared Linux x64 with V 0.5.3 and GCC, the 223 [timed cases](stream-errors-ns.json) took **16.22 ms at the median, 27.86 ms at p95 and 36.95 ms at p99**. Each sample includes a new worker process, a loopback request and process exit. Compilation, the extra controls, scheduling and live inference are excluded. Percentiles use nearest rank.

`bash scripts/verify.sh --recovery` proves [nine SDK decisions](../../sdk/extension/retry_decisions.v) and [two worker decisions](../../examples/extensions/local-model/stream_decisions.v). The rules cover failure flags, status codes, input limits, veto precedence, code boundaries, optional separators, error admission and final stream outcomes. The [SDK tests](../../sdk/extension/stream_errors_test.v) also enumerate 4,816 status and flag combinations, of which 219 can produce a frame. Protocol decoding and phrase matching use differential and integration tests.

## Provider retry delays

The [pin](../../scripts/vroom-provider-delay-conformance.mjs) exercises two functions from Pi at `2411087`. Its provider helper handles milliseconds, seconds, dates, precedence and the default 60-second ceiling. Pi falls back to jitter when no header applies. The comparison detects that branch without treating its jitter as a server request. Pi’s agent helper computes the approved backoff separately. Vroom takes the longer wait within the [owner’s cap](../durable.md#provider-retry-delays). This combines both decisions into one persisted retry. Vroom accepts unsigned decimal syntax and canonical HTTP dates. It excludes permissive numeric prefixes, nonstandard dates and independent in-worker retries.

The pinned inputs cover 28 header pairs at a fixed clock, including past and future dates. The V scheduler, private draft logic and compiled browser rule check 112 outcomes across four schedules. [Sequence proofs](../../test/verification/delay.v) check agreement between worker and host and recovery of the exact timestamp. The [store tests](../../hashish/internal/durable/retry_test.v) reject malformed records, deny an early claim and clear the minimum after a successful claim. [Browser tests](../../test/integration/canvas-ui.mjs) exercise the final millisecond before resuming an opted-in private draft. The signed-in 429 fixture verifies a 2,750 ms delay and a sleeping graph node.

Both workers also run 22 relative header cases and 15 framing, precedence and refusal controls over a loopback HTTP connection. On a shared Linux x64 host with V 0.5.3 and GCC, the [relative header cases](provider-delay-ns.json) took a median of 11.12 ms and p95 of 15.53 ms in plain mode. Streaming took 14.44 ms and 28.55 ms respectively. Timing includes process launch, the HTTP exchange and process exit. It excludes compilation, scheduled sleep and model inference.

```sh
node scripts/vroom-provider-delay-conformance.mjs /path/to/pi --check
bash scripts/verify.sh --sequences
node test/integration/provider-errors.mjs
```

## Scheduled model retries

The [pinned comparison](../../scripts/vroom-retry-conformance.mjs) executes Pi’s Durable request, interruption and retry phases with a simulated clock. It covers every HTTP status from 400 through 599 and 52 timing cases. Of those, 32 schedule another attempt and 20 finish. Run `node scripts/vroom-retry-conformance.mjs /path/to/pi --check` with Node 24. The [V tests](../../hashish/internal/durable/retry_test.v) compare the classifier, timestamps, terminal reasons and next attempt against the [fixture](../../hashish/internal/durable/testdata/pi-retry.json). The comparison also passes the status and a synthetic JSON diagnostic to the pinned Durable classifier with automatic compaction disabled.

| Provider cases | Inputs | End turn | Keep scheduled retry |
| --- | ---: | ---: | ---: |
| Quotas, billing, subscriptions and similar wording | 33 | 18 | 15 |
| Context size, throttles and similar wording | 67 | 42 | 25 |

For example, a 429 with `insufficient_quota` ends the turn even alongside “too many requests”. A 429 with “too many tokens” alone indicates overflow. Adding “rate limit” preserves the transient response. The fixture also checks ASCII matching around non-ASCII letters, whitespace and line separators. The generator checks the two Pi classifiers separately and runs the scheduling branch. It exercises 27 applicable overflow patterns. Vroom requires an explicit context diagnostic even for HTTP 413. An empty or unrelated 413 stays terminal without offering review.

The [worker and host test](../../hashish/internal/extensions/protocol_test.v) checks all 100 outcomes and compares the worker's candidate set to the [verified rule](../../hashish/internal/contracts/retry.v) for 200 statuses. The rule proves that a limit prevents a retry. Text recognition, network framing and SQLite are tested separately. This covers bounded, uncompressed UTF-8 response bodies. It excludes provider-specific SDK normalization, promotions based on text, overflow inferred from successful usage and automatic compaction.

Run `node test/integration/provider-errors.mjs` from the repository root using Node 24 and the pinned V compiler. The test builds the plain and streamed workers. Each mode runs 14 HTTP framing and media checks, 23 overflow controls, then the 100 provider cases in fixture order. The controls distinguish 400 and 413 context diagnostics from status alone, reject ambiguous JSON, preserve billing precedence and prevent ordinary retry after overflow. The loopback service receives one POST per process. Tests include an error split across chunks, a 65,536-byte boundary, malformed and incomplete replies, an empty body and a misleading retry hint on HTTP 400.

The worker groups longer diagnostic patterns by words that every member of a group requires. For example, a body without `context` skips all context-window phrases. A keyword by itself cannot stop a retry. [Boundary checks](../../sdk/extension/overflow_test.v) exercise all groups in a single 65,536-byte body and check late matches and throttling exceptions.

A committed failure survives a restart. A process that stops after receiving a provider rejection and before saving it leaves an unresolved lease. An authorized worker can make another request after lease expiry and backoff. The same task ID is reused. Providers that ignore the idempotency key can charge for both attempts.

The [local measurements](provider-errors-ns.json) include process launch, V worker startup, one loopback request, response handling, writing the result and process exit. They exclude compilation, the 14 initial checks, the model service and the host scheduler. Each timing covers a different synthetic input. These are nearest-rank percentiles from one shared Linux x64 run under concurrent load with GCC 14.2, V 0.5.3 at `396bde5` and Node 24.22.3. The [native workflow](../../.github/workflows/native.yml) logs each platform's raw samples.

| Worker | Samples | Median ms | p95 ms | p99 ms |
| --- | ---: | ---: | ---: | ---: |
| Plain | 100 | 13.55 | 37.77 | 45.62 |
| Streaming | 100 | 16.56 | 35.70 | 63.18 |

The [signed-in fixture](../../test/integration/generation.mjs) checks manual recovery after a temporary 429 and foreground recovery after a 503. It reopens terminal tasks for a denied 403, exhausted quota, context overflow and a chunked subscription limit. It checks one provider call per terminal task, no retries or previews and no diagnostic markers in prompts, task history, telemetry or local databases. It also covers interrupted streams, cancellation during a delay, request IDs and usage. The [browser suite](../../test/integration/canvas-ui.mjs) checks early and due controls, manual and supervised mode, focus retention and repeat failures.

The same `HASHISH_PREVIEW_BENCH` command also runs 110 delayed turns in a separate SQLite room, dropping the first ten samples. A test clock advances directly to one millisecond before the deadline and then to the deadline. The benchmark measures real elapsed time for each database operation. It excludes the delay itself, scan intervals, identity checks and provider time. The [local run](preview-measurements.json) recorded 551 commits and 110 replies. An early attempt made no write.

The [retry benchmark](../../hashish/internal/durable/bench_test.v) repeats those 110 turns in a second product. This time the 429 reports 19 input tokens and 2 output tokens. The test requires the same 551 commits, 110 failed attempts, 110 replies and a single combined model row. `scheduleRetryNs` and `meteredRetryNs` contain the 100 measured samples per run. The runs are sequential, so host load and cache state can affect the comparison. `retryStorage` and `meteredStorage` measure logical document bytes, including versions.

| Linux x64 with V 0.5.3 and GCC | Samples | Median ms | p95 ms | p99 ms |
| --- | ---: | ---: | ---: | ---: |
| Record failure and deadline | 100 | 4.23 | 6.68 | 12.57 |
| Reject early claim | 100 | 0.58 | 1.75 | 4.09 |
| Claim at the deadline | 100 | 4.29 | 8.83 | 15.79 |

## Local turn measurements

The [provider integration](../../test/integration/generation.mjs) checks a real compiled worker against a deterministic HTTP fixture, including an interrupted request, a retry, revocation during inference, rejection of a credential-shaped response and per-user token totals. The authentication test uses isolated Secret Service buses and synthetic credentials. It checks login, migration, unavailable storage and verified logout.

The [turn benchmark](../../hashish/internal/durable/bench_test.v) used 100 samples per operation after 10 warmups on Linux x86-64. [Raw distributions](measurements.json) are under `generation`. The timings cover V and SQLite work only. They exclude sign-in, broker checks, packet serialization, model compute, network time and any wait for lease expiry.

| Operation | p50 ms | p95 ms |
| --- | ---: | ---: |
| Submit, claim, read history and commit reply | 23.91 | 36.90 |
| Resume an expired claim and complete | 18.64 | 28.16 |
| Discover eligible work across 16 rooms | 7.17 | 12.09 |
| Read a historical 32 KiB input | 9.82 | 16.80 |

The benchmark verified usage after 220 accepted replies. The turn room reached 835 commits, 3,165 versions and 1,634,041 logical bytes.

## Room map and handoff measurements

The [signed-in Chromium scenario](../../test/integration/vroom-quality.mjs) displayed the fork relationship on the room map, filtered by an exact room address and previewed two references. It requested a specific NIST enhancement alongside the stage guidance. The [two-user API test](../../test/integration/vroom.mjs) checked that the CLI and canvas API rendered the same bytes even with reversed reference order.

The Linux x86-64 benchmark ran 300 timed requests against the signed-in V server after five warmup rounds. Each handoff selected one message, rendered the operate-stage brief and returned the graph, citations, guidance and prompt. Measurements include local TLS identity checks, policy admission, storage, rendering and JSON transfer. They exclude an external model. These measurements describe one run on a shared host. At 50 samples the 99th percentile equals the maximum.

| Operation | p50 ms | p95 ms | p99 ms | Mean ms | Ops/s | Mean JSON bytes |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| append | 105.11 | 183.04 | 275.94 | 122.06 | 8.19 | 149.94 |
| retry | 102.09 | 209.28 | 442.43 | 120.54 | 8.30 | 149.94 |
| watchOne | 101.45 | 188.57 | 199.12 | 117.00 | 8.55 | 332.76 |
| read | 104.15 | 171.80 | 201.62 | 113.76 | 8.79 | 8156.06 |
| context | 111.31 | 234.03 | 481.89 | 137.99 | 7.25 | 11562.46 |
| handoff | 187.86 | 357.75 | 369.27 | 206.44 | 4.84 | 22118.34 |

The foreground server reached 21,400 KiB peak RSS. Its room and audit databases grew by 106,496 and 684,032 bytes. See `handoffBrowserAndApi` in [the recorded results](measurements.json).

## Signed-in browser and system keystore

The Linux test ran the browser scenario and 250 measured API requests with a separate Secret Service keyring per test identity. The response came from a local fixture. The numbers below include revalidation with the test issuer, broker checks, SQLite and JSON. They exclude model generation. For each operation, five warmups preceded 50 measured calls. The 99th percentile is the maximum at this sample size.

| Operation | p50 ms | p95 ms | p99 ms | Mean ms | Ops/s |
| --- | ---: | ---: | ---: | ---: | ---: |
| append | 97.74 | 176.11 | 218.20 | 108.02 | 9.26 |
| retry | 93.39 | 142.10 | 149.14 | 98.94 | 10.11 |
| watchOne | 93.87 | 187.24 | 250.51 | 101.73 | 9.83 |
| read | 93.49 | 121.59 | 143.77 | 96.22 | 10.39 |
| context | 104.02 | 179.83 | 197.98 | 115.21 | 8.68 |

The foreground server reached 20,732 KiB peak RSS. It used 8.31 CPU seconds during the measured rounds. The room and audit databases grew by 106,496 and 569,344 bytes. See `secretServiceBrowserAndApi` in [the recorded results](measurements.json). Run-to-run differences on the shared host prevent attributing a speed change to keystore work alone.

## Signed-in performance baseline

The following baseline predates native credential storage and model turns.

The [loopback workload](../../test/integration/vroom-quality.mjs) uses one client and a new Dispatch room on shared Debian 13 x86-64 with a four-core quota, V 0.5.3 at `396bde5`, GCC 14.2, SQLite 3.46.1 and Node 24.22.3. It performs five warmup rounds followed by 50 measured rounds. Each round appends one short message, retries it, watches the last revision, reads the growing transcript and builds a 32 KiB context packet. Each result is checked. Duplicate receipts, skipped entries, a wrong latest message or a budget overrun fail the run.

Timing includes the loopback HTTP request, live identity revalidation against a local HTTPS issuer, broker and policy checks, persistence, telemetry, serialization and client parsing. This is elapsed time for one serial client. Rates are reciprocals of mean latency. JSON sizes are averages after compact re-encoding. At 50 samples the nearest-rank p99 equals the slowest request.

[Recorded measurements](measurements.json) include an API run following the live browser scenario and a separate run without a browser. The fixture sizes and load varied. The two runs illustrate variability on a shared runner.

| Run | Operation | p50 ms | p95 ms | p99 ms | Mean ms | Ops/s | Mean JSON bytes |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| API | append | 124.89 | 207.96 | 338.54 | 135.69 | 7.37 | 149.94 |
| API | retry | 125.13 | 202.94 | 254.75 | 134.96 | 7.41 | 149.94 |
| API | watchOne | 114.47 | 195.28 | 214.33 | 125.27 | 7.98 | 332.76 |
| API | read | 113.61 | 189.15 | 240.96 | 125.4 | 7.97 | 8156.06 |
| API | context | 130.25 | 229.71 | 323.24 | 140.48 | 7.12 | 11135.42 |
| After browser | append | 163.51 | 453.58 | 2059.2 | 238.53 | 4.19 | 149.94 |
| After browser | retry | 186.75 | 435.43 | 1106.92 | 222.94 | 4.49 | 149.94 |
| After browser | watchOne | 188.33 | 319.4 | 726.24 | 202.22 | 4.95 | 332.76 |
| After browser | read | 176.74 | 463.15 | 647.88 | 201.3 | 4.97 | 8156.06 |
| After browser | context | 189.78 | 450.33 | 524.19 | 219.64 | 4.55 | 11135.42 |

The API run completed 250 measured requests. The V server reached a process high-water mark of 18,016 KiB RSS including startup. During the measured rounds it consumed 10.58 CPU seconds across its threads at 100 ticks per second. The main Vroom database grew by 106,496 bytes and the audit database by 577,536 bytes. These are changes in file sizes, excluding temporary files and journals. Linux process I/O counters in the JSON include write activity beyond net file growth. Child process CPU is excluded. The browser run omits CPU data because its initial counter covered only one thread.

[Storage measurements](../chord.md) isolate document writes, receipt lookup, projections and change replay. [Session measurements](../durable.md) exercise 1,024 messages and 110 recovery tasks, including a bounded context read at the same revision as a full transcript. These three experiments have different timing boundaries and contention.

The numbers are single-run baselines for regression investigation. Repeat under equivalent load before drawing performance conclusions. Comparative Pi results, simultaneous client capacity, sustained load, fault injection at the OS boundary, wide-area latency, model cost and first-token timing remain unmeasured.

## Interactive terminal

The [keyboard reader](terminal.md) uses [native navigation](navigation.md), the V transcript reader and [output filtering](terminal-filter.md). Reproduce the [navigation timing](terminal.md#measure-a-navigation-step) separately from the [signed-in terminal check](../../test/integration/vroom-terminal.py). The latter requires the Linux integration environment, Python 3 with its standard library and a pseudo-terminal. Run it via the OAuth suite so it has a disposable identity, an isolated keyring and a synthetic product. It never prints the terminal recording.

The [launcher protocol](pipe.md), [channel](channel.md) and [prompt controller](terminal-prompts.md) can be replayed independently. A successful protocol test grants no authority to open a URL, read a file, use the clipboard or run a plugin. The V contracts cover [page progression and live following](../../hashish/internal/contracts/terminal.v) alongside the existing argument and access decisions. Native keyboard handling, the protocol and the renderer are covered by tests.

## Private task sessions

The [task session example](task-session.md) resumes a typed review from the private Chord adapter. The [reference comparison](../../scripts/vroom-task-session-conformance.mjs) runs the pinned Pi scheduler decision methods, signal code, example tools and timer wrapper with a controlled clock. It checks eight scenarios with 72 request and response pairs and 12 timer cases. With `HASHISH_STORE_CLI` set, Pi also imports the V archive and compares the task records. The [integration tests](../../test/integration/task-session.mjs) reopen the V process around each command. The [native tests](../../hashish/internal/durable/task_session_test.v) cover simultaneous observers, stale writers and rollback when a callback fails.

```sh
HASHISH_STORE_CLI="$PWD/bin/hashish" node --disable-warning=ExperimentalWarning scripts/vroom-task-session-conformance.mjs ../pi --check
node --test test/integration/task-session.mjs
.tools/v/v -cc gcc hashish/internal/durable/task_timers_test.v
HASHISH_MEMORY_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/task_session_test.v
bash scripts/verify.sh --recovery
bash scripts/verify.sh --sequences
```

The benchmark times a new private store, declaration, two deliveries in reverse order, two steps, two reopens and final close. The six commits include initial storage creation. It drops ten warmups and retains 100 nanosecond samples. Compare like filesystems, compilers and runners. The measured interval excludes network delays and external workers.

The [task](../../hashish/internal/contracts/task_session.v) and [timer](../../hashish/internal/contracts/task_timers.v) contracts specify admission, routing, joins, checkpoints, publication and timer selection. The [sequence models](../../test/verification/task_session_steps.v) compose these decisions across retries, partial completion and cancellation. Native locking, I/O, clock scheduling and host callbacks require separate tests.

## Private turn telemetry

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-turn-telemetry-conformance.mjs /path/to/pi --check
HASHISH_MEMORY_BENCH=1 v -cc gcc hashish/internal/durable/turn_telemetry_test.v
v -cc gcc -o bin/turn-restart test/integration/turn_restart
node --test test/integration/turn-restart.mjs
bash scripts/verify.sh --sequences
```

The [comparison](../../scripts/vroom-turn-telemetry-conformance.mjs) executes the pinned Pi submission and phase wrappers, publication loop, report function and typed instruments. Two supplied histories use V checkpoint names and committed effects. The [V tests](../../hashish/internal/durable/turn_telemetry_test.v) produce those histories through actual private turns. They compare 15 spans, 20 events and 23 measurements, with parent and link positions replacing random IDs. Status excludes diagnostics. Timing checks use measured durations and event order. Counts and signed sums cover aggregation across ten-second boundaries.

The [process test](../../test/integration/turn-restart.mjs) kills the host at seven turn boundaries. Each fresh process checks the prior trace, exactly one resumed phase when work remains, replay after tool commit, and balanced task counts in the recovered lease. A second restart of an idle turn must produce empty arrays. Additional tests cover late callbacks, revoked reads, a stale writer, note isolation, compaction, hook failure and recorder capacity.

The [V contracts](../../hashish/internal/contracts/durable_signals.v) and [sequence checks](../../test/verification/signal_steps.v) model task replacement, release, interrupted publication, recovery and due polls. They do not prove the clock, callbacks, recorder implementation or storage. Native CI times creation, admission, close, drain, reopen, completion and final drain with a local model. Each measured run has two spans and five samples. Ten warmups precede 100 recorded runs.

## Private turn sessions

The [turn host](turns.md) uses [eight decision contracts](../../hashish/internal/contracts/turns.v) and [four sequence models](../../test/verification/turn_steps.v). The models cover the hook commit boundary, last handoff, grouped follow-ups and close while a callback is in flight. The solver checks the pure decisions. Native tests cover callback scheduling, process-local locks, storage and replay.

```sh
bash scripts/verify.sh --recovery
bash scripts/verify.sh --sequences
node --disable-warning=ExperimentalWarning scripts/vroom-turns-conformance.mjs ../pi --check
v -cc gcc test hashish/internal/durable/turn_session_test.v hashish/internal/durable/turn_recovery_test.v
v -cc gcc -o bin/turn-restart test/integration/turn_restart
node --test test/integration/turn-restart.mjs
HASHISH_MEMORY_BENCH=1 v -cc gcc hashish/internal/durable/turn_session_test.v
```

The [pinned comparison](../../scripts/vroom-turns-conformance.mjs) exercises Pi's generation phases, hook tasks, inbox and settlements with synthetic completions. V checks 64 schedules including both completion orders, host and tool serialization, two independent queue modes and termination by tools or a hook. The [process test](../../test/integration/turn-restart.mjs) kills a private worker at seven boundaries and checks the exact callback sequence after reopening twice. The native test holds callbacks at a barrier to observe overlap. Recovery tests close before and after recording a hook task and check access revocation, stale publication and invalid history.

Each timed iteration creates a private store, records one prompt, requests two parallel tools, queues a steer, reopens, completes the round, reopens again and reads the final answer. Seven committed sequences include the declaration and registry. CI retains 100 samples after 10 warmups and checks the nearest-rank median, p95 and p99 on each native runner.

## Conversation-owned summaries

The [private summary host](turn-summaries.md) uses [eight decision contracts](../../hashish/internal/contracts/turn_summary.v) and [four sequence models](../../test/verification/turn_summary_steps.v). The solver checks hook precedence, resets, abort ownership and poll eligibility. The [comparison](../../scripts/vroom-summary-hooks-conformance.mjs) runs the pinned scheduler hook loop and compaction, submission and boundary functions with synthetic storage, model replies and time. V checks 30 schedules across idle, busy, reset, handoff, background and blocking cases.

The [native tests](../../hashish/internal/durable/turn_compaction_test.v) hold the foreground and background callbacks at a barrier, stop each independently and reopen. They also exercise access revocation, changed registry settings, an eight-item inbox and cancellation under blocking pressure. The [restart test](../../test/integration/summary-restart.mjs) uses real SDK adapters with synthetic providers in fresh processes. It checks a pending response, one poll, one usage record, stable replay and no private handle in output or product files. On Linux a second isolated Secret Service session must refuse recovery. The pinned Pi summary path strips deferred mode. Deferred summary support is an extension in V.

```sh
bash scripts/verify.sh --recovery
bash scripts/verify.sh --sequences
node --disable-warning=ExperimentalWarning scripts/vroom-summary-hooks-conformance.mjs ../pi --check
v -cc gcc test hashish/internal/durable/turn_compaction_test.v
v -cc gcc -o bin/summary-restart test/integration/summary_restart
node --test test/integration/summary-restart.mjs
HASHISH_MEMORY_BENCH=1 v -cc gcc hashish/internal/durable/turn_compaction_test.v
```

Set `HASHISH_TEST_KEYSTORE=1` in an isolated test account to include the private job test. CI runs all three adapters. The benchmark creates a conversation, saves a prompt and answer, schedules a summary, reopens for a hook decision and reopens to repeat the same request. It checks six commits, two reopens and zero provider calls. Each native runner records 100 samples after 10 warmups.

## Agent settings and creation

The [comparison](../../scripts/vroom-agents-conformance.mjs) runs the pinned Pi creation methods and document definitions with a real Pi memory session. The [V tests](../../hashish/internal/durable/conversation_session_test.v) compare 96 steps in 13 conversations, including 39 observations during creation. Each of nine fields is set, omitted, reopened, saved at a message, cleared and recovered through a fork. Provider IDs differ by design. Each host checks version, uniqueness and stability. Separate tests check task ownership, hidden entries, grant withdrawal, invalid patches, close during a hook and competing writers.

The [process test](../../test/integration/turn-restart.mjs) kills a native V process during a creation hook, during the initializer and just after publication, once each for a root and a fork. Each case checks two subsequent processes. The [seven contracts](../../hashish/internal/contracts/conversation.v) and [four sequence models](../../test/verification/conversation_steps.v) cover field replacement, numeric bounds, tool grants, visible history and ordered publication. The solver checks these decisions. The callback code and underlying storage are covered by runtime tests.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-agents-conformance.mjs ../pi --check
bash scripts/verify.sh --recovery
bash scripts/verify.sh --sequences
v -cc gcc -o bin/turn-restart test/integration/turn_restart
node --test test/integration/turn-restart.mjs
HASHISH_MEMORY_BENCH=1 v -cc gcc hashish/internal/durable/conversation_session_test.v
```

The benchmark times creation, one message, a settings change, a historical fork, two reopens and reads of both agents. It includes five commits with the stream declaration. On shared Linux x86-64 with V 0.5.3 (396bde5) and GCC 14.2, 100 measured cycles after ten warmups took 53.22 ms at p50, 81.10 ms at p95 and 141.12 ms at p99. Concurrent builds were running. Native CI records each platform separately under `conversation_session` with all 100 samples.

## Private provider blocks

The [comparison](../../scripts/vroom-provider-blocks.mjs) runs Pi's assistant event queue, partial writer and Chord tracker on 18 synthetic response traces. The [V tests](../../hashish/internal/durable/provider_stream_test.v) compare all 165 frames. The cases include interleaved and corrected text, redacted status blocks, Unicode, tool argument updates, error before start, interruption, truncation and deferral. The tests also reopen a completed turn and check that the status block and obsolete text stayed private.

[Five decision functions](../../hashish/internal/contracts/provider_events.v) and [four sequence models](../../test/verification/provider_steps.v) check ordering, block identity, byte bounds, terminal admission and extraction of ordinary answer text. The parser, callbacks and event queue have separate runtime tests. The [host](provider-stream.md) operates on normalized messages with explicit grants.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-partial-conformance.mjs ../pi --check
bash scripts/verify.sh --recovery
bash scripts/verify.sh --sequences
HASHISH_MEMORY_BENCH=1 v -cc gcc hashish/internal/durable/provider_stream_test.v
```

Each timed cycle opens a private stream, consumes 15 events across three interleaved blocks, takes 15 snapshots and closes. On shared Linux x86-64 with V 0.5.3 (396bde5) and GCC 14.2, 100 measured cycles after ten warmups took 0.745 ms at p50, 1.952 ms at p95 and 2.937 ms at p99. This measures local processing. It excludes inference and network time. Each native CI target logs the raw samples under `provider_stream`.

## Native MCP connections

The [comparison](../../scripts/vroom-mcp-peers-conformance.mjs) runs Pi's request header builder, session capture, content type parser and JSON-RPC line reader at the pinned revision. The [V tests](../../hashish/internal/mcpclient/peers_test.v) check both sets of headers, five media types and every byte split of five sample replies. The samples include a split UTF-8 character, LF and CRLF, an unfinished line, malformed JSON and a wrong protocol version.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-mcp-peers-conformance.mjs ../pi --check
v -cc gcc hashish/internal/mcpclient/peers_test.v
v -cc gcc -o bin/mcp-catalog test/integration/mcp_catalog
v -cc gcc -o bin/mcp-stdio test/integration/mcp_stdio
HASHISH_TEST_KEYSTORE=1 node --test --test-reporter=spec test/integration/mcp-peers.mjs
```

The [native test](../../test/integration/mcp-peers.mjs) starts a [separate V worker](../../test/integration/mcp_stdio/main.v) and a loopback server. Before registration it checks that the worker can run in its own directory without the parent’s search path. Both must list only the permitted tool, complete an approved call and refuse the next call after revocation. The tests exercise a changed executable, stalled and broken pipes, oversized replies, redirects, session mismatches, lost responses and credential replacement. The HTTP test uses a fresh synthetic identity and bearer per scenario. Run it on a test account. Linux uses a private Secret Service bus. CI unlocks a disposable macOS Keychain and uses the Windows runner's Credential Manager. Without the environment flag the HTTP test is skipped.

The test also records 100 call durations per transport after ten warmups. Each sample includes a fresh list, grant checks, a single echo call and result validation. HTTP includes four reads from the system credential store. Process startup, first discovery and credential provisioning are excluded. Use the raw nanoseconds to compare equivalent environments. Loopback traffic cannot estimate remote provider latency.

The [seven decisions](../../hashish/internal/contracts/mcp_peers.v) and [four sequence models](../../test/verification/mcp_peer_steps.v) cover transport selection, grant expiry, credential continuity, HTTP response admission, session continuity, line framing and release after close. The proofs assume accurate observations of time, grant state, peer identity and I/O. The host, operating system, TLS stack and peer implementation are outside these proofs. The [guide](mcp-catalog.md#connect-a-registered-mcp-server) covers deployment limits.

## External MCP catalog

The [comparison](../../scripts/vroom-mcp-catalog-conformance.mjs) runs the pinned Pi worker's grant selection and collision logic with its namespace and schema builders. The [V tests](../../hashish/internal/durable/mcp_catalog_test.v) compare all 24 declarations in five configurations in both tool orders. They exercise stale revisions, grant changes, reentrant calls, malformed envelopes, credential markers, output validation and a concurrent change notification.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-mcp-catalog-conformance.mjs ../pi --check
HASHISH_MEMORY_BENCH=1 v -cc gcc hashish/internal/durable/mcp_catalog_test.v
mkdir -p bin
v -cc gcc -o bin/mcp-catalog test/integration/mcp_catalog
node --test --test-reporter=spec test/integration/mcp-catalog.mjs
bash scripts/verify.sh --recovery
bash scripts/verify.sh --sequences
```

The [HTTP test](../../test/integration/mcp-catalog.mjs) records which raw tools reach each loopback peer. Two private turns cover cursor paging, overlapping names, reordered listings, a silent withdrawal, a new grant and durable answers. The [example](mcp-catalog.md) runs offline. For the local benchmark, each sample opens one private catalog, initializes a synthetic peer, reads its listing twice, checks and executes one read and closes. CI checks 100 raw durations after 10 warmups. Network latency and real provider costs are excluded.

The [six production decisions](../../hashish/internal/contracts/mcp_catalog.v) and [four sequence models](../../test/verification/mcp_catalog_steps.v) cover the operation lease, handshake, page limits, revision reuse, dispatch, name length and late replies. The proofs assume accurate host grants and transport observations. The compiler, peer behavior, JSON parsing, callback scheduling and network are tested separately.

## Native plugin workers

The [native test](../../test/integration/plugin-worker.mjs) launches a [V host](../../test/integration/plugin_host/main.v) and a [separate plugin](../../test/integration/plugin_fixture/main.v). Run it on Linux, macOS or Windows. Use the matching C compiler and append `.exe` to Windows output filenames.

```sh
mkdir -p bin
.tools/v/v -cc gcc -o bin/plugin-host test/integration/plugin_host
.tools/v/v -cc gcc -o bin/plugin-fixture test/integration/plugin_fixture
node test/integration/plugin-worker.mjs
.tools/v/v -cc gcc hashish/internal/pluginworker/worker_test.v
.tools/v/v -cc gcc hashish/internal/chord/worker_process_test.v
bash scripts/verify.sh --sequences
```

The test holds a reply until the host changes a grant, expires it or closes the handle. The host rejects an overlapping request. The fixture logs one dispatch in each trial. Other scenarios cover duplicate ownership, reverse cleanup, an invalid image digest, method drift, startup failure, malformed output, oversized diagnostics, timeouts and process exit. On Linux the test checks that the child has disappeared from `/proc` while its host is still running. Timing includes worker and method permission checks before and after dispatch, request framing, an echo in the same running process and the final idle event. It excludes compilation, startup, hashing and teardown. The fixture uses in-memory grants, runs 10 warmups and reports all 100 samples in nanoseconds with observed p50, p95 and p99.

[Production decisions](../../hashish/internal/contracts/plugin_worker.v) and the [plugin](../../test/verification/plugin_worker_steps.v) and [worker recovery models](../../test/verification/worker_process_steps.v) cover method admission, expiry across dispatch, completion versus close, reply order, idle windows and a lost link after release. The solver assumes correct observations of clocks, process state and authorization. Process isolation and OS cleanup require native tests.

The [reference generator](../../scripts/vroom-worker-process-conformance.mjs) needs Linux, Node 24, local process locks and a trusted Pi checkout. It verifies three pinned package trees, writes regular Git blobs to a temporary directory and starts the published child entry directly. It uses the same `workerMain` export as the server entry. The [test adapter](../../scripts/reference/worker/capture.mjs) wraps the Notes example for the reference runtime without starting the server bundler. Run this only in the isolated reference job or an equivalent test account.

```sh
node scripts/vroom-worker-process-conformance.mjs ../pi --check
```

Ten child processes cover normal startup, a live Notes read with 1,000 local echo calls, shutdown during startup, SIGTERM, disconnect, removal, rejected reload, skipped and partial loads and a redacted fatal error. The replay uses observed Chord controls, process status and cleanup order. It normalizes installation paths and converts each reported Map to a list. Expected V recovery actions are assertions from the test harness. These traces exercise the V supervisor's handling of reload reports. The native V SDK currently runs one fixed plugin per child.

## Worker base snapshots

Build the same fixture twice with different version constants. The two real host processes use separate approved image digests. The test changes the installation both before the first launch and between launches. It verifies recovery after cache loss, a substituted executable, a second Vroom remaining active through shutdown, rejection of the old approval after restart and a successful launch of the new version.

```sh
mkdir -p bin
.tools/v/v -cc gcc -o bin/base-host test/integration/base_host
.tools/v/v -cc gcc -o bin/base-v1 test/integration/base_fixture
.tools/v/v -cc gcc -d next_plugin -o bin/base-v2 test/integration/base_fixture
node test/integration/plugin-base.mjs
.tools/v/v -cc gcc hashish/internal/extensions/base_test.v
bash scripts/verify.sh --sequences
```

Use clang on macOS and add `.exe` to Windows output names. The [test](../../test/integration/plugin-base.mjs) reports executable size, time to verify and capture the build, time to start the first child, and ten later launches with their median and maximum. Times are in nanoseconds. Each launch includes fresh authorization, the address lock, image verification and the readiness exchange. The first also writes the private image. Timing stops before the version check and teardown. These are observations from a synthetic local installation.

On Linux, run `node --disable-warning=ExperimentalWarning scripts/vroom-worker-base-conformance.mjs ../pi --check` with a trusted Pi checkout and Node 24. The reference uses the pinned `readRecorded` and `workerBaseOf` on a prebuilt module. It starts five child processes. The reference peer uses its own directory for the same build. In V two rooms can use one private directory. The [contract checks](../../hashish/internal/contracts/worker_base.v) and [sequence models](../../test/verification/worker_base_steps.v) cover the 256-child limit, refusal after close, cleanup after the last release and restoration only when idle. The [private filesystem tests](../../hashish/internal/extensions/base_test.v) check the actual OS behavior.

## Installed plugin sources

The [reference runner](../../scripts/vroom-installed-sources-conformance.mjs) loads the pinned Git objects for Roam’s effective source list, artifact records, candidate checks, publication and startup decisions. The [V suite](../../hashish/internal/roomplugins/installed_test.v) compares 512 combinations of layers, prior ownership, artifact identity, pending targets, copy completeness and admission. It also compares 18 conflicting-name batches in both input orders and four repository names.

The six cases from [Pi’s unshadowing tests](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/plugin-sources/unshadowing.test.ts) run at the source publication boundary. The runner supplies copy availability and a fixed clock. Vroom uses disposable installed copies and a private SQLite database. The checks cover reuse of an identical copy, missing approval, missing dependencies, an already claimed name, interruption before removal and loss of the replacement before publication. The last two stop after the durable intent and reopen the store. Physical symlink failures, remote fetches and package-manager execution are outside this test.

The [CLI tests](../../test/integration/plugin-sources.test.mjs) use separate processes for review and follow. They check recovery, two competing writers, different installation paths, withheld origins, malformed input, corrupt state and redaction. The [nine source contracts](../../hashish/internal/contracts/plugin_sources.v) contribute 129 proved obligations. The [nine sequence models](../../test/verification/source_steps.v) add 13. The proofs cover the decisions made from validated inputs. They assume accurate filesystem observations and SQLite transaction semantics.

Run with a trusted Pi checkout, Node 24, V, Z3 and a built `bin/hashish`.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-installed-sources-conformance.mjs "$PI_REPO" --check
HASHISH_SOURCE_BENCH=1 .tools/v/v -nocache -cc gcc -cflags "-pipe" hashish/internal/roomplugins/installed_test.v
node --test --test-concurrency=1 test/integration/plugin-scan.test.mjs test/integration/plugin-sources.test.mjs
bash scripts/verify.sh --recovery
bash scripts/verify.sh --sequences
```

The [100 samples](installed-measurements.json) alternate one app approval and one file override after ten warmups. Both copies are installed locally. One Linux x86-64 run used V 0.5.3 at `396bde5` with GCC. The clock excludes fixture writes and process startup. Follow includes a fresh preview, two durable commits, revalidation and the resulting report. Each reopen reads from a new database connection and checks the expected commit. Nearest-rank times are in milliseconds.

| Operation | Median | p95 | Maximum |
|---|---:|---:|---:|
| Preview | 1.841 | 5.437 | 11.546 |
| Follow | 15.854 | 40.300 | 75.657 |
| Reopen | 1.463 | 4.303 | 9.763 |

See [the installed source guide](plugins.md#select-installed-sources) for the supported input forms and trust boundary.

## Multi-room plugin updates

Run these commands from the repository root with Node 24, the V compiler and a trusted Pi checkout at `$PI_REPO`. The first two commands run on Linux in CI. The native tests run on Linux, macOS and Windows. Substitute clang on macOS and add `.exe` to the Windows output names.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-source-admission-conformance.mjs "$PI_REPO" --check
node --disable-warning=ExperimentalWarning scripts/vroom-rollout-conformance.mjs "$PI_REPO" --check
mkdir -p bin
.tools/v/v -cc gcc hashish/internal/pluginworker/origin_test.v
.tools/v/v -cc gcc hashish/internal/pluginworker/rollout_test.v
.tools/v/v -cc gcc -o bin/rollout-host test/integration/rollout_host
.tools/v/v -cc gcc -o bin/rollout-v1 test/integration/rollout_fixture
.tools/v/v -cc gcc -d next_plugin -o bin/rollout-v2 test/integration/rollout_fixture
node test/integration/plugin-rollout.mjs
bash scripts/verify.sh --sequences
```

The [policy replay](../../hashish/internal/pluginworker/origin_test.v) covers 480 decisions about installer-supplied keys. The [delivery replay](../../hashish/internal/pluginworker/rollout_test.v) checks 104 decisions and an eight-step worker history. The pinned reference records which version is applied after a build failure, plugin failure and host failure. The [native test](../../test/integration/plugin-rollout.mjs) induces these with a digest mismatch, method disagreement and late grant denial. It compares the applied, failed or unchanged outcome, active methods, call counts, process identities and staged files. It also tests process loss, revocation and close during calls and updates. In the Pi comparison the failure is an outcome category. The public V API withholds diagnostic details.

The native test logs raw nanoseconds around `apply` for a two-room host. In one Linux x64 run with V 0.5.3 and GCC, ten alternating replacements took 80.62 ms at the median and 131.49 ms at most. Reapplying the active version after ten warmups took 0.075 ms at the median, 0.149 ms at p95 and 0.331 ms at p99 over 100 samples. A replacement includes verifying the installed build, starting two workers, checking grants and retiring the previous workers. Timing excludes installing the file and calling methods afterward. These observations depend on the machine and load.

The [source decisions](../../hashish/internal/contracts/plugin_origin.v), [update decisions](../../hashish/internal/contracts/plugin_rollout.v) and [six sequence models](../../test/verification/rollout_steps.v) cover explicit policy, deadlines, writer exclusion, retry, delivery and close. The proofs assume the supplied facts about grants, readiness and clocks. Native tests cover parsing, filesystem operations, process lifetime and selected thread interleavings.

## Code mode recovery

Run from the repository root with Node 24, the pinned V compiler and a trusted Pi checkout at `$PI_REPO`. Use Clang on macOS. Add `.exe` to the Windows output name.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-codemode-conformance.mjs "$PI_REPO" --check
node scripts/vroom-inventory.mjs "$PI_REPO" --check
.tools/v/v -cc gcc hashish/internal/durable/code_session_test.v
.tools/v/v -cc gcc run examples/vroom/codemode
mkdir -p bin
.tools/v/v -cc gcc -o bin/code-restart test/integration/code_restart
node --test --test-reporter=spec test/integration/code-restart.mjs
bash scripts/verify.sh --recovery
bash scripts/verify.sh --sequences
```

The [comparison](../../scripts/vroom-codemode-conformance.mjs) reads two literal scripts from pinned Pi tests. It runs reviewed reference functions for permissions, options, matching, JSON equality and the direct-call hint. The replay predicate comes from Pi's tool handler. [Native checks](../../hashish/internal/durable/code_session_test.v) also cover all four combinations of recorded and current replay policy, a mismatched binding in a well-formed store, revoked access, close inside a callback, invalid arguments, duplicate signals, denial and expiry.

The [17 process tests](../../test/integration/code-restart.mjs) kill the V host at each of 11 committed boundaries and inside each of four callbacks. Two more cases kill successive processes using the same store. The tests check the exact reopen sequence, ordered results, stable retry keys and a second terminal read with zero dispatches. An interrupted unsafe tool is never retried. A replayable callback may run more than once before it has a recorded result. See [the host contract](codemode.md).

One Linux x64 run with V 0.5.3 and GCC measured 100 opens of the completed 13-commit store after 10 warmups. The median was 6.31 ms, p95 was 8.13 ms and p99 was 9.22 ms. Each sample includes opening, validating the history, reading the terminal result with `run()` and closing. It excludes process startup, compilation and external work. The test prints raw nanoseconds and nearest-rank percentiles. Timing depends on load and hardware.

The [six V contracts](../../hashish/internal/contracts/codemode.v) cover caller permission, elapsed time, the next action, approval, cursor advancement and permission to publish. The [five sequence models](../../test/verification/codemode_steps.v) distinguish retry, interruption and expiration after a lost intent. A focused solver run discharged 74 production checks and 20 sequence checks. These proofs assume accurate facts from the host and storage. Parser behavior, OS leases and callback effects are tested separately.

## Terminal action consent

Use Node 24, the pinned V compiler and a trusted Pi checkout at `$PI_REPO`. Substitute Clang for GCC on macOS.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-tui-action-conformance.mjs "$PI_REPO" --check
node --disable-warning=ExperimentalWarning scripts/vroom-tui-prompt-conformance.mjs "$PI_REPO" --check
node scripts/vroom-inventory.mjs "$PI_REPO" --check
.tools/v/v -cc gcc hashish/internal/chord/tui_prompt_test.v
.tools/v/v -cc gcc hashish/internal/storage/bounded_test.v
.tools/v/v -cc gcc hashish/internal/storage/jsonl_store_test.v
.tools/v/v -cc gcc hashish/internal/nativefs/recovery_test.v
HASHISH_TUI_ACTION_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomterminal/action_host_test.v
.tools/v/v -cc gcc run examples/vroom/terminal-actions
bash scripts/verify.sh --recovery
bash scripts/verify.sh --sequences
```

The [comparison](../../scripts/vroom-tui-action-conformance.mjs) exercises Pi's original launcher, confirmation and action handlers with an in-memory terminal, mock file handles and a recording opener. It extracts the clipboard payload from Pi's terminal control sequence. The [native tests](../../hashish/internal/roomterminal/action_host_test.v) compare the V callbacks and 19 byte-identical reply frames across 27 cases. For eight invalid requests, the host matches the refusal and ID while using one generic message. The tests do not read or write a desktop clipboard, open a browser or start a plugin.

The native host reads real temporary files. Tests cover missing entries, hard links, replacement with identical bytes, in-place edits of the same length, growth, removal, directories, a file exactly 16 MiB long and another one byte over. Unix tests check linked files and directories. Other cases cover revoked permission before and after dispatch, a shorter grant, an expired original grant, time reversal, failed display and reply writes, cancellation, a stale client and a callback that closes its own session.

Each measurement covers decoding one Chord request, authorization, prompt generation, confirmation, dispatch and encoded reply delivery to a recording adapter. The clock advances by 300 ms in the fixture without a human wait. Attachment measurements include two opens, reads and digests of a 4,096-byte local file. One Linux x64 run with V 0.5.3 and GCC produced the following timings in microseconds. Each row includes 100 samples after 10 warmups. CI recomputes the percentiles from each runner's raw observations.

| Operation | Median µs | p95 µs | p99 µs |
|---|---:|---:|---:|
| Copy | 45.97 | 121.09 | 140.48 |
| Open URL | 40.49 | 137.70 | 271.62 |
| Attach | 196.22 | 381.69 | 530.92 |

The [six decision functions](../../hashish/internal/contracts/terminal_consent.v) and [five sequences](../../test/verification/terminal_consent_steps.v) produced 55 production checks and 10 sequence checks. Their premises include accurate clocks, identity and size facts, live grants and a trusted display. The [host guide](terminal-prompts.md#authorize-an-action) describes the narrower target rules and the limits of revocation.

## Live native views

Run from the repository root with the pinned V compiler, Z3, Node 24 and a trusted Pi checkout at `$PI_REPO`.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-surfaces-conformance.mjs "$PI_REPO" --check
.tools/v/v -cc gcc run examples/vroom/surfaces
HASHISH_SURFACE_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomterminal/surfaces_test.v
scripts/verify.sh --recovery
scripts/verify.sh --sequences
```

The [native tests](../../hashish/internal/roomterminal/surfaces_test.v) compare 60 rendered messages and their reports, 897 formatted values, six theme states, five reload states and three watched draws against [pinned Chord code](../../scripts/vroom-surfaces-conformance.mjs). They also cover malformed messages, filtered output, an unapproved build, a callback that loses access before display, one failing view, reentry and revision exhaustion.

Each sample opens one in-memory host, installs the base pack, mounts German and English views, takes a reference, adds a theme and locale override, updates the count, withdraws the pack and releases both views and the host. It includes three reloads and seven draws. Pack construction, file I/O, network calls, physical rendering and result assertions are outside the timer. Authorization uses a local fixture.

The initial implementation at [ba25026](https://github.com/HashWarlock/hashish/commit/ba25026fc5c500c144ba8263c0fe0c6607a116c7) ran on shared Linux x64 with V 0.5.3 at `396bde5` and GCC. Its 100 samples after ten warmups measured 0.191 ms median, 0.566 ms p95 and 1.361 ms p99 per session. Native CI records the raw nanoseconds and checks sample counts and percentiles on every target. Timing varies by host and load.

The formatter recognizes supported canonical tags directly and validates other input through the existing locale parser. Only nonintegral values need decimal text conversion. An extended comparison against the pinned formatters matched 51,181 outputs across 13 profiles, using 2,689 numbers and 624 timestamps for both dates and times. The smaller fixture above runs in CI.

The [eleven production decisions](../../hashish/internal/contracts/surfaces.v) and [five sequence models](../../test/verification/surface_steps.v) produced 111 uncached obligations. They cover revision reservation and retirement, access, message admission, fallback, clock boundaries, decimal digit accumulation, rounding carry and delivery after a second grant check. Decimal proofs start from validated decimal digits. The pinned comparison tests the float conversion. Injecting 23 individual defects into temporary copies of the models produced 31 disproved checks. The fault-injection run used a 20 million unit solver limit to resolve a query on an intentionally incorrect carry. The unchanged code passes with the default budget. The proofs assume accurate grant inputs. The trusted callbacks, event loop, internationalization data and terminal display are tested separately.

## Native terminal streams

Use Node 24 and a trusted Pi checkout at the [pinned revision](upstream.json). Use Clang on macOS.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-terminal-stream-conformance.mjs "$PI_REPO" --check
.tools/v/v -cc gcc hashish/internal/roomterminal/attachment_test.v
.tools/v/v -cc gcc run examples/vroom/terminal-stream
bash scripts/verify.sh --recovery
bash scripts/verify.sh --sequences
HASHISH_TERMINAL_STREAM_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomterminal/attachment_test.v
```

The [generator](../../scripts/vroom-terminal-stream-conformance.mjs) loads the pinned Roam keyboard, vendored Ghostty VT WebAssembly, output pump and viewer directly from Git objects. The browser field, socket and clock are test adapters. Viewer acknowledgements enter after schema validation. The [V replay](../../hashish/internal/roomterminal/attachment_test.v) compares 1,368 key combinations and 63 edit events, including text composition, mobile correction, sticky modifiers and paste. The default cursor and application cursor cases cover function keys through F24. Chord's in-memory link carries the encoded bytes. No upstream executable is shipped with the client.

The flood includes a partial snapshot, live packets, an empty packet and two resizes. Seven virtual frames preserve all 458,796 bytes and the ordered parse operations. The test checks the byte digest and balances acknowledgements after each frame. Separate checks exercise a replaced snapshot, two independent windows, delayed acknowledgements, closed connections, role changes, rollback, oversized work, reentrant close and failing callbacks.

The [14 production decisions](../../hashish/internal/contracts/terminal_stream.v) have 171 proved checks. [Five transition models](../../test/verification/terminal_stream_steps.v) add 20 checks for snapshot replacement, delayed credit, old debt, resynchronization and keyboard admission. These cover the specified decisions. The parser implementation, transport, real clocks, authorization provider and UI still need runtime testing.

On Linux x64 with V 0.5.3 at `396bde5` and GCC, the opt-in benchmark timed enqueue and drain of a 256 KiB snapshot, twelve 64 KiB writes and three resizes. All 100 measured runs credited 1 MiB each after ten warmups. Median time was 121.231 µs, p95 was 680.910 µs and p99 was 2,178.787 µs. The timer includes packet copies, real clock checks and local callbacks. The parser only counts work. Attachment setup, rendering, network time, persistence and a remote grant lookup are excluded. Trials 1 through 100 are measured. The median averages the middle pair and percentiles use nearest rank. Results describe this host and workload.

## Terminal recovery and client launch

Repeat the comparisons with Node 24 and a trusted checkout at the [pinned Pi revision](upstream.json). Use Clang on macOS. Run the Python console test on Linux or macOS with the compiled example path.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-terminal-recovery-conformance.mjs "$PI_REPO" --check
node --disable-warning=ExperimentalWarning scripts/vroom-terminal-client-conformance.mjs "$PI_REPO" --check
.tools/v/v -cc gcc hashish/internal/roomterminal/terminal_program_test.v
.tools/v/v -cc gcc hashish/internal/roomterminal/terminal_client_test.v
mkdir -p bin
.tools/v/v -cc gcc -o bin/terminal-recovery examples/vroom/terminal-recovery
bin/terminal-recovery
python3 test/integration/vroom-recovery.py bin/terminal-recovery
bash scripts/verify.sh --recovery
bash scripts/verify.sh --sequences
HASHISH_TERMINAL_RECOVERY_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomterminal/terminal_program_test.v
```

[Program replay](../../hashish/internal/roomterminal/terminal_program_test.v) checks 200 ring reads and 51 steps across four sessions against Pi's running terminal, viewer, ring and access watch. Every step compares writes, resizes, viewer events, the next offset and retained bytes while the program is held. The [generator](../../scripts/vroom-terminal-recovery-conformance.mjs) supplies a text parser, validated events, a test socket and deterministic timing. V tests also check stale feeds, partial replay, dropped input, expiry, access changes, backpressure, invalid offsets, parser failure and ambiguous writes.

[Launcher replay](../../hashish/internal/roomterminal/terminal_client_test.v) matches 14 events across three sessions. The [generator](../../scripts/vroom-terminal-client-conformance.mjs) runs the pinned launcher's start and finish paths with an inert response and a recording sandbox. V receives frames one byte at a time and checks posted input, sizes, filtered output, mode changes and exit codes. Additional tests cover consent, grant loss, startup failures, malformed frames, attempted socket selection and cleanup errors.

The [example](../../examples/vroom/terminal-recovery/main.v) exchanges framed input, output, resize and exit messages with a separate local V process over private pipes. On Linux x64 the [PTY test](../../test/integration/vroom-recovery.py) verified raw keyboard mode, one copy of the recovered output, the display reset and exact restoration of the original terminal flags and control characters. It repeated the restoration check on cancellation. These checks use a fixed program and synthetic grants. Network authentication, a production emulator, remote bundle loading and recovery of an OS process after host loss are separate integration work.

The [recovery](../../hashish/internal/contracts/terminal_recovery.v) and [client](../../hashish/internal/contracts/terminal_client.v) modules add 18 decisions and 279 proved obligations. [Eight sequence models](../../test/verification/terminal_recovery_steps.v) add 28 obligations for duplicate output, silent replay, stale feeds, drive changes, offline grants, history, prompts and shutdown. The proofs cover V decision logic. Device APIs, parsers, host callbacks, scheduling and the actual transport require runtime checks.

### Recovery timings

Linux x64, V 0.5.3 at `396bde5`, GCC. Each run restores 1 MiB from byte 1,234, attaches an authorized viewer and reads the retained range. The test compares both copies and skipped counts, reconnects and confirms a full retransmission adds no output. The last checks run outside the timers.

| Operation | Median ms | p95 ms | p99 ms |
| --- | ---: | ---: | ---: |
| Connect and replay 1 MiB | 4.289 | 6.016 | 8.662 |
| Attach viewer and read snapshot | 0.459 | 2.257 | 2.731 |
| Read retained bytes | 0.188 | 0.874 | 1.223 |

Ten warmups precede 100 measured runs. The median averages the middle two values. Percentiles use nearest rank. Timers include buffer copies, local permission checks and a text-only parser. They exclude program allocation, network time, disk I/O and full terminal emulation. These measurements describe one host.

## Native host bridge and relay

Run from the repository root with Node 24 and the [pinned Pi checkout](upstream.json). Substitute its local directory for `/path/to/pi`. The Linux socket test opens three local WebSockets with synthetic credentials. It runs only on explicit request. Use Clang on macOS.

```sh
node scripts/vroom-host-bridge-conformance.mjs /path/to/pi --check
node scripts/vroom-relay-conformance.mjs /path/to/pi --check
HASHISH_BRIDGE_BENCH=1 .tools/v/v -cc gcc hashish/internal/roombridge/host_test.v
HASHISH_RELAY_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomrelay/relay_test.v
HASHISH_LINK_SOCKET_TEST=1 .tools/v/v -cc gcc hashish/internal/roomrelay/socket_test.v
bash scripts/verify.sh --recovery
bash scripts/verify.sh --sequences
```

[Host replay](../../hashish/internal/roombridge/host_test.v) compares 38 host messages, 50 page messages, 19 route keys, 84 steps in 21 handshakes and 522 steps in 47 desktop window traces. The tests compare ordered effects and cover visibility. Additional V cases check the sender, origin, grant, two rendered frames, route restoration, a replaced document and sign-out.

[Relay replay](../../hashish/internal/roomrelay/relay_test.v) checks eight socket sessions, 99 heartbeat decisions, 25 close codes and four access reports. The [Linux loopback test](../../hashish/internal/roomrelay/socket_test.v) registers a host and pairs a local service with a channel. It checks text and binary traffic, close code 1008 on both peers after revocation and 1001 on host sign-out. See [host responsibilities](bridge.md) for the WebView, identity, keystore and authenticated gateway integrations that remain outside these tests.

The [bridge](../../hashish/internal/contracts/host_bridge.v) and [relay](../../hashish/internal/contracts/relay_access.v) add 22 decisions with 225 proved obligations. [Nine sequence models](../../test/verification/bridge_steps.v) add 14 obligations. These proofs cover the V decisions under their stated inputs. The caller supplies trustworthy time, browser events, transport completions and identity data. Runtime tests cover adapter behavior.

### Window and channel timings

Linux x64, V 0.5.3 at `396bde5`, GCC. Ten warmups precede 100 measured trials per operation. The median averages the two middle samples. Percentiles use nearest rank.

| Operation | Median ms | p95 ms | p99 ms |
| --- | ---: | ---: | ---: |
| Replay 522 window steps with assertions | 0.1977 | 0.5019 | 1.0369 |
| Open an authorized channel | 0.0827 | 0.8139 | 2.0544 |
| Transfer 1 MiB across both directions | 4.5170 | 22.1704 | 71.2650 |

The channel test uses in-memory adapters and 256 messages of 4 KiB. It includes local authorization checks and write acknowledgements. These samples were taken while the solver was active. They exclude network latency, browser rendering and live gateway authentication.

## Background service

The [pinned generator](../../scripts/vroom-service-conformance.mjs) loads Roam's original command and status functions with test adapters for time, process launch and server replies. The [V replay](../../hashish/internal/roomservice/control_test.v) checks all 16 combinations of four commands and four initial states, including six refusals. It compares status exit codes, PID, port, host, start time and the order of stop, release and launch. V also rejects stale probes, malformed numbers, links and oversized control files. The [source comparison](comparisons.md#background-service) records the limits.

The [Linux sign-in test](../../test/integration/vroom-service.mjs) uses a disposable HTTPS issuer, a private Secret Service and a copy of Dispatch. Concurrent launchers return one listener. Revoking the live identity at the issuer denies map and room reads, link reuse and restart. After restoring the identity, the test suspends the listener and checks refusal, resumes it, restarts it and verifies one copy of the saved message after a repeated write. It then terminates the test process, restores the room through a fresh start with browser workers and Chord links enabled and verifies port release even when the caller cannot reach the keyring. Only the test harness signals processes. It checks the executable and exact argument vector of its own disposable server first.

The [native launcher test](../../test/integration/service-host.test.mjs) exercises the same launch, lock, credential store, browser authorization, shutdown and rebind paths with a fixed response in place of product data. It runs on the native Linux, macOS and Windows CI targets. A separate [engine test](../../hashish/internal/engine/service_test.v) checks the launch environment and the portfolio binding. Local native results below are Linux x64 only. A target type check is independent of a native execution result.

The [ten service decisions](../../hashish/internal/contracts/service.v) add 103 proved obligations. [Six sequence models](../../test/verification/service_steps.v) add seven obligations covering duplicate launches, uncertain ownership, restart, loss of a process, timeout and loss of approval. The proofs assume accurate OS locks, trusted identity checks, fresh random input and monotonic elapsed time. Native calls, file operations, credential store availability and actual scheduling rely on runtime tests.

### Reproduce

Use the [pinned checkout](upstream.json), Node 24 and the project compiler. Run the Linux sign-in suite with its required local worker fixtures, OpenSSL, D-Bus and Secret Service as in [the native workflow](../../.github/workflows/native.yml). It provisions synthetic accounts. The optional timing flag adds two warmups and 12 measured cycles.

```sh
node scripts/vroom-service-conformance.mjs /path/to/pi --check
HASHISH_SERVICE_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomservice/control_test.v
.tools/v/v -cc gcc -o bin/hashish cmd/hashish
HASHISH_SERVICE_TIMINGS=1 node --test --test-reporter=spec test/integration/oauth.test.mjs
bash scripts/verify.sh --recovery
bash scripts/verify.sh --sequences
```

### Local timings

V 0.5.3 at `396bde5` with GCC on Linux x64. Each command runs in its own process. Timings include process overhead, any local identity and credential checks and waiting for the service. The room read and port rebind used to confirm each cycle happen outside the timers. Compilation and solver activity shared the same host.

| Command | Median ms | Minimum ms | Maximum ms |
| --- | ---: | ---: | ---: |
| Start while stopped | 892.745 | 522.756 | 1202.920 |
| Status | 86.325 | 59.883 | 251.546 |
| Start while running | 543.029 | 244.567 | 771.114 |
| Restart | 1109.437 | 778.401 | 1707.200 |
| Stop | 203.976 | 163.203 | 365.124 |

The isolated V loop decodes 1,000 status responses and evaluates start, restart and stop for each response. Across 100 measured runs after ten warmups, median time was 4.707 ms, p95 was 15.404 ms and p99 was 25.127 ms. This excludes all file, process and network operations. The median averages the middle pair. Percentiles use nearest rank.

## Plugin switches and live changes

The [pinned comparison](../../scripts/vroom-settings-conformance.mjs) exercises 49 device, file and application combinations. Seven refuse startup. The [V reader](../../hashish/internal/roomplugins/layers_test.v) checks all 44 selections and sources for each remaining configuration, plus the rejected and pending pointers. [Eight image comparisons](../../hashish/internal/storage/startup_image_test.v) cover equality, replacement, deletion and restoration with two different baselines.

The [signed-in test](../../test/integration/vroom-apply.mjs) changes a private switch file under an active listener, attempts a stale save, revokes access and checks recovery after an invalid edit. It replaces a disposable copy of the executable and checks that the warning clears after restoration or restart. A separate [native host](../../test/integration/rollout_host/main.v) switches approved V worker code in two rooms and retains the server process. [Browser tests](../../test/integration/canvas-ui.mjs) verify that locked controls show their owner and cannot submit edits.

The [nine decisions](../../hashish/internal/contracts/plugin_policy.v) add 54 proved obligations. [Six sequence models](../../test/verification/policy_apply_steps.v) check replacement, replay, repair, a conflicting file, a denial and a missing grant. The proofs assume correct application inputs. The [service tests](../../hashish/internal/roomservice/apply_test.v) check the control records, challenge and OS locks independently.

### Signed-in apply time

V 0.5.3 at `396bde5`, GCC and Linux x64. The test used one synthetic product, a private HTTPS identity provider, an isolated system keyring and a 12 MB test executable. Process launch, authentication, listener polling, image comparison and switch loading are included. Each pair changes a switch and then immediately reapplies the same file. The first two pairs warm up the service. Other builds and checks ran concurrently. These samples describe that host and load.

| Command | Measured samples | Median ms | Minimum ms | Maximum ms |
| --- | ---: | ---: | ---: | ---: |
| Apply a changed switch file | 12 | 551.391 | 444.925 | 817.283 |
| Reapply the same file | 12 | 576.205 | 446.563 | 1002.998 |

To repeat, use the background service prerequisites above. The standalone macOS fixture requires `HASHISH_TEST_KEYCHAIN` to point to the disposable `hashish-test.keychain-db` configured as the default and sole user Keychain by CI. The signed-in test runs on Linux.

```sh
node scripts/vroom-settings-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc hashish/internal/roomplugins/layers_test.v
.tools/v/v -cc gcc hashish/internal/storage/startup_image_test.v
.tools/v/v -cc gcc hashish/internal/roomservice/apply_test.v
bash scripts/verify.sh --sequences
HASHISH_APPLY_TIMINGS=1 node --test --test-reporter=spec test/integration/oauth.test.mjs
```

## Reading position and transcripts

[Vroom's transcript controller](../../hashish/internal/canvas/vroom.js) keeps the first visible row at the same offset during redraw. A paused reader can resume after late content arrives. Wheel, touch, pointer, key and external scroll events end restoration. Follow mode still tracks the newest entry. Replacing the transcript releases its observers.

| Comparison | What ran |
| --- | --- |
| [Reading position](../../scripts/vroom-viewport-conformance.mjs) | 26 restore, seven entry-position and two scroller-record callbacks ran against the shipped WebAssembly module and DOM adapter. The 500 ms quiet period restarts on growth. The optional tab record holds up to 100 positions per namespace and falls back to frame-local memory when storage refuses a write. |
| [Browser](../../test/integration/viewport.mjs) | Headless Chromium ran the production scroll controller with synthetic rows. Adding 200 px above a row kept it 15 px below the top. Checks cover user takeover, replacement, follow, fractional pixels and no jump after the quiet period. |
| [Text and routes](../../scripts/vroom-transcript-text-conformance.mjs) | 20 quote, three content and three steps-route callbacks supplied examples. [V replay](../../hashish/internal/roomtranscript/text_test.v) checks 18 message splits, 150 previews, 11 partial texts, 17 routes and four large inputs, including additional Unicode, malformed markup and seeded cases. |
| [Live updates](../../scripts/vroom-transcript-live-conformance.mjs) | Five live-store callbacks and one row-cache callback plus an additional delivery sequence produce 59 events in six sessions, seven row-cache operations and 15 inbox cases. [V replay](../../hashish/internal/roomtranscript/live_test.v) compares each visible snapshot and the order of listener notifications. |

The [public V API](../../hashish/transcript_text_test.v) formats caller-supplied text and parses navigation segments. Offsets count UTF-16 code units. Scope each frame reducer and row cache to one authorized conversation. Give each immutable host object a distinct positive ID. Zero means absent. On a positive ticket from `publish`, schedule one `frame(ticket)` and notify the returned subscription IDs in order. `settle()` publishes pending changes immediately and retires the ticket. Discard this state when the conversation or grant changes. Keep authorization at the source. A successful route parse grants no access.

The [reader and plugin checks](#reader-and-plugin-checks) below extend the canvas with quotes and coalesced live updates. The browser test supplies a synthetic transcript. The tab-record API takes caller-supplied storage and the controller opens no persistent store. Full plugin composition, navigation across frames and device testing remain open.

### Transcript verification and timing

The [viewport decisions](../../cmd/vroom_viewport/decisions.v), [text gates](../../hashish/internal/contracts/transcript_text.v), [frame gates](../../hashish/internal/contracts/transcript_live.v) and [two](../../test/verification/viewport_steps.v) [sequence suites](../../test/verification/transcript_steps.v) proved 99 conditions in 24 functions with zero skipped, disproved or unknown. This covers discrete decisions such as losing a frame ticket, dropping a system reply and staying inside a code fence. Geometry, DOM events, storage, text parsing, host object identities and callback delivery have executable tests. The compiled viewport occupies 5,037 bytes of its 6,144-byte limit.

Linux x64, V 0.5.3 `396bde5`, GCC with `-pipe`, Node 24.22.3 and Z3 4.8.12. Measurements use 20 process runs after one warm-up on a shared builder with concurrent compilation. The median averages the middle pair and p95 uses nearest rank. Each preview timer excludes input construction and output validation. Each burst timer includes the final frame delivery. These single-host measurements are a baseline.

| Local operation | Median (ms) | p95 (ms) |
| --- | ---: | ---: |
| 10,000 updates, one frame, one listener | 33.162 | 79.077 |
| Preview 200,001 bytes of alternating code spans | 70.906 | 102.857 |
| Preview 400,001 bytes of mixed runs | 87.043 | 187.373 |
| Preview 300,000 bytes of unmatched emphasis | 104.765 | 194.266 |
| Preview 100,004 bytes of unmatched brackets | 18.811 | 25.546 |

Use a pinned checkout, the repository compiler, installed browser test dependencies and `CHROMIUM_PATH` pointing at Chromium.

```sh
for name in viewport transcript-text transcript-live; do
  node --disable-warning=ExperimentalWarning scripts/vroom-"$name"-conformance.mjs ../pi --check
done
node test/integration/pane-viewport.test.mjs
.tools/v/v -cc gcc -cflags -pipe hashish/internal/roomtranscript/text_test.v
.tools/v/v -cc gcc -cflags -pipe hashish/internal/roomtranscript/live_test.v
.tools/v/v -cc gcc -cflags -pipe hashish/transcript_text_test.v
```

## Documentation tools and worker recovery

The [source comparison](../../scripts/vroom-docs-tools-conformance.mjs) evaluates the pinned Docs functions and the shared worker guard with synthetic registry data. The [V tests](../../hashish/internal/roomplugins/docs_tools_test.v) use a private SQLite switch store. The [public API test](../../hashish/docs_tools_test.v) runs a documentation read through a durable code session.

| Scope | Result on Linux x86-64 with V 0.5.3 |
| --- | --- |
| Read and outline | All 20 read outcomes matched, including missing sections, invalid combinations, paths with Work and path-free outlines. V returned all 5,001 headings in order across the same 13 pages. Each page stayed within 30,000 UTF-16 units. |
| Access and recovery | All eight switch combinations and seven live guard outcomes matched. Withdrawing Work during a read suppressed the answer. Reopening the code journal returned the first result with no duplicate read. A disabled tool or changed revision blocked replay. |
| Identity and lookup | Four Pi identity callbacks passed. V matched eight visibility combinations and eight nearby ID outcomes. The three upstream search queries were checked against the authorized documentation tools alone. |
| Settings | The V panel preserved the saved value on a pending or rejected change, accepted a separate edit, retried and committed an inherited override as one change. The combined page tests below exercise existing switches in a browser. The override form still needs a browser test. |
| Proof scope | [Three decision functions](../../hashish/internal/contracts/docs_tools.v) yielded 25 proved obligations with zero unknown, disproved or skipped. They cover read modes, result release and safe page arithmetic. Runtime tests cover the host callbacks and durable storage. |

Use `node --disable-warning=ExperimentalWarning scripts/vroom-docs-tools-conformance.mjs .reference/pi --check` for the pinned fixture. Run both V test files above and `.tools/v/v verify --resource-limit 2000000 hashish/internal/contracts/docs_tools.v` for local verification. The comparisons use a trusted source adapter. They leave the full multi-plugin discovery ranking, remote file sources and native OS runs open. See [tool overrides](#tool-settings-and-overrides) for browser results.

## Tool settings and overrides

The [source comparison](../../scripts/vroom-agent-tool-pages-conformance.mjs) executes four pinned page tests and adds Docs and Agent to Agent. It runs Pi's registration, settings, override and worker logic with synthetic storage and grants. The [V implementation tests](../../hashish/internal/roomplugins/switch_groups_test.v) compare the resulting [fixture](../../hashish/internal/roomplugins/testdata/pi-agent-tool-pages.json) with private SQLite state.

| Check | Result and scope |
| --- | --- |
| Reference transitions | All 73 matched across Places and Things (39), Review (5), Plugin Controls (14), Terminals (7), Docs (3) and Agent to Agent (5). Management switches count once per group. |
| Draft and recovery | A delayed read inherited the parent choices. Pending reads, cancellation, corruption and sign-out did not create an override. Permanent denial or a missing row selected the defaults. Changing the parent after opening did not replace a draft. Concurrent edits on three separate rows preserved each change. |
| Access | The [public host](../../hashish/agent_tool_pages_test.v) rendered six groups in eight catalogs. A plugin operation lost access when Work was withdrawn. Agent management, direct operations with matching suffixes, scope changes and disabled tools were checked separately. |
| Browser | The [Chromium test](../../test/integration/agent-tool-pages.mjs) ran with page scripts disabled at 390 and 1,280 pixels on Linux. It compared both forms with the reference, submitted 24 POSTs across refusal and retry, reopened saved settings and discarded 12 drafts without a POST. The test uses a local pipe and an intercepted host. Production identity, CSRF protection, physical screen readers and complete plugin deployment remain outside this test. |
| Verification | V proved 120 obligations across 12 functions in [switch groups](../../hashish/internal/contracts/switch_groups.v), [panels](../../hashish/internal/contracts/model_panel.v), [pages](../../hashish/internal/contracts/tool_page.v) and [tool access](../../hashish/internal/contracts/tool_switches.v). Of those, 17 concern the new group decisions. Callbacks and persistence are exercised at runtime. Both new V test files passed target checks for Windows and macOS. Native execution here used Linux x86-64. |
| Render cost | V 0.5.3 with TCC, five warmups and 100 samples. Rendering all six groups (19,957 bytes with synthetic labels) from SQLite took 4.61 ms at p50, 8.87 ms at p95 and 9.65 ms at p99. The timings include server-side checks and markup in this workspace. They exclude network and browser work. |

Run with the pinned reference checkout and the integration dependencies installed.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-agent-tool-pages-conformance.mjs .reference/pi --check
HASHISH_GROUP_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomplugins/switch_groups_test.v
.tools/v/v -cc gcc -o /tmp/agent-tool-pages hashish/agent_tool_pages_test.v
/tmp/agent-tool-pages
CHROMIUM_PATH=/path/to/chromium node test/integration/agent-tool-pages.mjs /tmp/agent-tool-pages
for part in switch_groups model_panel tool_page tool_switches
do
  .tools/v/v verify --resource-limit 2000000 "hashish/internal/contracts/$part.v"
done
```

## Combined tool settings

The [V page](../../hashish/internal/roomplugins/tool_page.v) binds the authorized Docs, Models and Subagents settings for one person. The [test host](../../hashish/internal/roomplugins/tool_page_test.v) uses synthetic roles and private SQLite storage. The [browser test](../../test/integration/tool-page.mjs) intercepts form submissions locally with page scripts disabled. It passes each selected button value to V over a pipe and renders the next V response.

- On Linux x86-64, Chromium passed at 390 and 1,280 pixels. Both views contained three named groups and eight switches with no horizontal overflow. Tab, Space, Enter and click produced the expected submission order. Each view sent six edits. The three management switches retained independent values on reopen.
- Downgrading Docs to a viewer after render refused the stale request, preserved its value and kept Models editable. Restoring access enabled retry. All eight controls were disabled on the read-only visit and a direct write failed.
- Native tests rejected mixed people, roots, rooms and products, duplicate and unsupported panels, malformed keys, a closed visit and a late write from an older session. V proved six obligations in [two decision functions](../../hashish/internal/contracts/tool_page.v). These proofs cover scope selection and switch admission. The role checks and the SQLite commit run in the tests.
- The browser test exercises the V fragment inside an isolated form. A production host supplies authentication, CSRF checks and a session generation. This does not cover the full Vroom shell, remote deployments, override forms or physical phone accessibility.

Run `.tools/v/v -cc gcc -o /tmp/tool-page hashish/internal/roomplugins/tool_page_test.v` on Linux, then `CHROMIUM_PATH=/path/to/chromium node test/integration/tool-page.mjs /tmp/tool-page` with the integration dependencies installed. The [native workflow](../../.github/workflows/native.yml) runs this check with its pinned comparisons.

## Reader and plugin checks

The canvas requests a quote view only for a complete room read. After authorization, the server verifies the product and room against the returned snapshot. It inspects up to 256 KiB of candidate text, newest first, with a 4,096-byte limit per message and a budget of 2,048 blocks. The client displays the added text with DOM text nodes. The original entries remain intact for search, references and exports. A partial read, an ordinary API call or a message outside these limits keeps its original representation.

The [reader](../../cmd/vroom_reader/choices.v) uses V compiled to WebAssembly. An upward scroll as small as two pixels pauses automatic following. The browser settles pending updates before measuring that position. The [frame tests](../../test/integration/pane-reader.test.mjs) cover 10,000 updates, callbacks from retired rooms, a room replacement during a draw and all 128 combinations of preview inputs.

The [native plugin registry](../../hashish/internal/roomregistry/parts.v) supports `.session_parts` and `.composer_parts`. Each item carries a key, a reference to a trusted native implementation and a control descriptor. Chord orders the contributions. Duplicate names are reported first. Suggestions with matching characters may coexist if position and space limits agree. A side panel opened only through a command stays out of the menu. An invocation requires the exact winning entry and a current grant before and after the host call. Check effects again at the host commit boundary.

The [public example](../../hashish/transcript_parts_test.v) opens a product-scoped panel, calls the selected implementation and reads a typed route. A malformed route requests replacement with the starting path, including inner segments. An invalid start fails closed. An empty replacement is distinct from keeping the current address.

| Local Linux check | Result |
| --- | --- |
| Pinned reader gestures | Six callbacks and 2,023 ordered observations matched. Chrome restore, positions and scrollers also passed 35 callbacks. |
| Pinned session, composer, coding and host routes | 13 callback bodies ran. One exercises TypeScript types only. The runtime comparison covers eight compositions, five routes and three segment comparisons. The generator strips types. A separate V compile probe rejected both a mismatched formatter and an opener value of the wrong type. |
| Native V | Registry, controls, public API, server and quote projection suites passed. The existing registry replay matched 245 snapshots and 21 preference snapshots. |
| Browser and layout | 109 tests across 22 pane suites and 16 focused Chromium canvas scenarios passed. Chromium 156, Firefox 153 and WebKit 26.5 each passed desktop and 390-pixel touch layouts against a synthetic V server, including wrong-room and wrong-product refusals. |
| Formal verification | 192 conditions proved across 23 functions with zero skipped, unknown or disproved. Includes the 19 existing live frame conditions. The scope is the reader, frame and plugin decisions plus their sequences. Browser events, callbacks and native adapters are exercised separately. |
| Generated assets | Reader WebAssembly measured 4,118 bytes against an 8,192-byte limit. The clean rebuild matched. |

A Node 24.22.3 scheduler benchmark submitted 10,000 updates and delivered the latest value for each key in one synthetic frame. After ten warmups, 50 samples measured median and p95 of 0.527 and 5.944 ms for one key and 0.811 and 4.338 ms for 100 keys. These timings exclude DOM layout, painting, model inference and transport.

Run from the repository root with the same pinned checkout and browser prerequisites as the preceding section.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-reader-gesture-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-transcript-parts-conformance.mjs ../pi --check
node test/integration/pane-reader.test.mjs
node test/integration/viewport.mjs
.tools/v/v -cc gcc -cflags -pipe hashish/internal/roomregistry/parts_test.v
.tools/v/v -cc gcc -cflags -pipe hashish/transcript_parts_test.v
.tools/v/v -cc gcc -cflags -pipe hashish/internal/canvas/transcript_test.v
.tools/v/v -cc gcc -cflags -pipe -o bin/room-reader test/integration/room_reader
node test/integration/transcript-reader.mjs
```

The registry supplies native composition and dispatch. Rendering every contributed panel, browser history across composed pages, remote deployment, other host adapters and the full plugin action and recovery matrix remain open. Phone-sized browser checks leave physical iPhone VoiceOver and Android TalkBack runs outstanding.

## Product page selection and recovery

Open a product on the map. Under **Overview**, choose **Open page** next to a published component. The inspector focuses its title and shows the other available pages as tiles. **Search apps** appears above seven or more alternatives. It matches prefixes of title words, ignoring case and accents. Page text and hidden components are excluded.

Use **Back** or **Forward** to return to a page in this product. The browser keeps a bounded set of 96 temporary references per tab and puts an opaque reference in session history. Restoring a reference requests the current authorized map. Changing the account, product or read grant retires the old scope. When the app disappears but the product remains readable, **Open default view** replaces the missing page with the overview. A withdrawn title is never recovered from old page content. The local canvas keeps its root URL. These references expire on reload and cannot be shared as links.

The [public V example](../../hashish/page_order_test.v) registers a native app for an authorized product and resolves its Settings path. Use `page_apps()` for a fresh ordered snapshot and `draw_app()` to invoke its selected entry. The [resolver](../../hashish/internal/roomregistry/app_order.v) honors explicit views, named apps and the nearest inherited app. An inert ancestor can affect the root without being read. Settings uses the registered path. A missing app discards its old segments. Hidden apps can be addressed explicitly when authorized and stay out of the switcher and automatic home selection.

Each registry has a private random identity. A ticket is valid only within its issuing instance, even if another registry has an identical plugin, key, value, position and ticket. The host checks that identity, the winning entry and the active grant before invocation and before releasing a result. Host implementations remain responsible for checking side effects at commit time.

| Check | Local result |
| --- | --- |
| Pinned app and view order | 27 original callbacks produced 45 app and 25 view decisions. Native V matched all 70. The browser module also matched 20 app and 22 view selections from the same fixture. |
| Pinned React components | Eight original stand-in callbacks passed in offline Chromium. Compared 48 fallback and tile states, six menu sizes and 66 Unicode searches. The stand-in supplies synthetic locations, history and component primitives. |
| Current registry | Twelve equal-ticket replays across accounts, products, rooms and reopened registries were refused for apps, session parts and composer controls. Invalid Settings paths, stale callbacks, withdrawal during a call and promotion of the next registered winner were also tested. |
| Browser | Chromium 156, Firefox 153 and WebKit 26.5 passed desktop and 390-pixel touch history, revocation, account changes and title filtering. Chromium also passed two map regression scenarios. The phone recovery target measured at least 48 CSS pixels. |
| V server | The live loopback suite withdrew an app while a draft was open, withheld its old content, rejected its old form, preserved the draft and returned to the default without a new history step. |
| Focused proof run | 277 conditions in 26 functions, including the existing registry contracts. No failures, unknown results or skipped functions. The proof covers integer and Boolean decisions and sequences. Runtime tests cover DOM behavior, identity generation and host calls. |
| Build | 4,214 bytes of page WebAssembly under an 8,192-byte limit. Generated assets matched. The 23 pane suites passed 113 tests. |
| Platform scope | Native Linux x64. The page-order suite passed static V checks for Linux ARM64 and both AMD64 and ARM64 Windows and macOS. Those checks do not exercise native operating system behavior. |

### Registry timing

The [native benchmark](../../hashish/internal/roomregistry/registry_test.v) registers 24 contributors, reads the winning commands, removes the first contributor and reads the promoted winner. Each build ran six times in rotating order on a shared Linux x64 machine. Each run discarded three warm-ups and retained 30 samples. The table reports milliseconds over 180 samples per build using nearest-rank p95.

| Operation | Previous median | Current median | Previous p95 | Current p95 |
| --- | ---: | ---: | ---: | ---: |
| Open and register 24 contributors | 0.273 | 0.341 | 3.007 | 3.834 |
| Read | 0.547 | 0.516 | 4.452 | 4.555 |
| Remove and promote | 0.492 | 0.501 | 3.951 | 4.574 |
| Close | 0.0014 | 0.0014 | 0.0027 | 0.0034 |

The baseline is `fac01ff`. The first implementation copied even empty Settings paths during grant checks and measured a 1.045 ms median read. Detaching only populated paths reduced that to 0.516 ms. The current registration median increased by 0.068 ms against the baseline. High-percentile timings also increased in this run. Shared machine load can affect these measurements.

Run the checks from the repository root with V, GCC, the pinned Pi checkout and browser dependencies available.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-page-order-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-app-fallback-conformance.mjs ../pi --check
.tools/v/v -cc gcc -cflags -pipe hashish/internal/roomregistry/page_order_test.v
.tools/v/v -cc gcc -cflags -pipe hashish/page_order_test.v
node test/integration/pane-product-pages.test.mjs
node --experimental-sqlite --test --test-name-pattern='product page history' test/integration/canvas-ui.mjs
npm run test:product-pages --prefix test/integration
```

For the four browser scenarios, set `HASHISH_PAGE_FIREFOX=1` or `HASHISH_ROOM_WEBKIT=1` individually. The history adapter operates on the local product inspector. Full cross-frame navigation, durable external addresses for all page types, remote deployments, broader plugin replay and physical mobile screen-reader checks remain open.

## Page moves and embedded views

A user can keep the selected app and tab when a workspace moves. The [native V host](../../hashish/internal/roomregistry/page_host.v) replaces the address in the same history entry. Back follows an earlier path only if this document previously showed the same target there. A fresh document refuses the old path. On removal, the host can return the nearest readable parent without the former target's tab or name. When an app disappears during a move, its private path segments are dropped.

The host belongs to one reader, product, room and document. It remembers at most 256 distinct target paths in memory. Older paths may require a fresh link. A changed reader grant clears the record. A tab can show only a view offered for that target. An explicit missing view cannot fall back to a different component. Switching items resets the embedded component's navigation. An unreadable row yields no embedded controls.

The V API accepts resolved local paths up to 65,536 bytes with at most 512 segments per path or modal value. It rejects external locations, raw fragments, unresolved dot segments and invalid encodings. The parser handles escaped separators in synced groups and modal panels. Paths select a page and carry no authority. The private canvas inspector continues to use the opaque references described above. The new host is available to native callers and test fixtures. Publishing external deep links and wiring every browser frame to this host remain open.

| Local comparison | Result |
| --- | --- |
| [Addresses](../../scripts/vroom-page-routes-conformance.mjs) | All 21 route callbacks. V matched 112 addresses, 19 name checks and 12 formatting refusals. |
| [Decisions](../../scripts/vroom-page-host-conformance.mjs) | Six original drawn-page callbacks, 17 retention cases, 332 decisions and 75 address changes. Synthetic hooks supply registry, location, hold and grant facts to the pinned functions. |
| [Moves](../../hashish/testing/page_history_test.v) | All five original page-follow callbacks ran with in-memory placement, browser probes and history. V matched 14 observations across open, move, arrival, Back and reload. Separate V tests included Forward and pending traversal. |
| [Hosted views](../../scripts/vroom-hosted-view-conformance.mjs) | Seven hosted-view callbacks and one embedded-part callback ran with pinned React components in isolated Chromium. Native V matched 48 tab choices, 24 part decisions, redraw counts and correction counts. The stand-ins supply the component registry, command scope storage and synthetic placements. |
| [Access](../../hashish/internal/roomregistry/page_host_test.v) | Refused stale, revoked, cross-document and superseded frames. A change of invocation grant or app owner during rendering withholds the result. Restored access requires a fresh frame. |
| [Formal checks](../../test/verification/page_host_steps.v) | 106 conditions proved across nine decision functions and nine sequence checks. Zero unknown, disproved or skipped. These proofs cover the predicates over supplied facts. Parsing, lookup, React, native callbacks and operating systems have separate tests. |
| Platform scope | Linux x64 runtime with V 0.5.3. Static checks passed on Linux ARM64 and both AMD64 and ARM64 Windows and macOS. The 23 canvas pane suites passed 113 tests locally. |

### Page host timing

The [benchmark](../../hashish/internal/roomregistry/page_host_test.v) registers 24 synthetic apps. The page includes a thing, two inner segments and a modal. The initial implementation read five registry snapshots per app draw. The revised host uses the winning entries from the two permission checks, one before calling the host and one before releasing its result.

Four runs per build alternated order on the shared Linux x64 machine. Each run discarded 30 warm-ups and recorded 300 observations per operation. The table reports milliseconds at the median and 95th percentile across 1,200 observations. Both versions were measured during development. CPU contention also affected the unchanged operations. The callback joined two strings and performed no I/O. This is a local microbenchmark.

| Operation | Initial median | Revised median | Initial p95 | Revised p95 |
| --- | ---: | ---: | ---: | ---: |
| Parse and format | 0.0149 | 0.0126 | 0.0485 | 0.0287 |
| Resolve a page | 0.8661 | 0.6420 | 5.7057 | 4.2486 |
| Authorize and draw | 3.6650 | 0.6317 | 9.6055 | 4.3584 |
| Keep a page during loading | 0.7648 | 0.5325 | 5.6934 | 4.0249 |

Run from the repository root with V, GCC, Z3, Chromium and the integration dependencies installed. Substitute the path of the pinned Pi checkout for `../pi`.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-page-routes-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-page-host-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-hosted-view-conformance.mjs ../pi --check
.tools/v/v -cc gcc -cflags -pipe hashish/internal/roomregistry/page_routes_test.v
.tools/v/v -cc gcc -cflags -pipe hashish/internal/roomregistry/page_decisions_test.v
HASHISH_PAGE_BENCH=1 .tools/v/v -cc gcc -cflags -pipe hashish/internal/roomregistry/page_host_test.v
.tools/v/v -cc gcc -cflags -pipe hashish/testing/page_history_test.v
.tools/v/v -cc gcc -cflags -pipe hashish/page_host_test.v
proof_dir=$(mktemp -d)
cp hashish/internal/contracts/page_host.v test/verification/page_host_steps.v "$proof_dir/"
.tools/v/v verify --resource-limit 2000000 "$proof_dir/"*.v
```

## Framed links and visit recovery

A product list can link to another workspace without reading its contents. The [V page host](plugin-testing.md#open-links-from-a-hosted-view) resolves an address directly when the workspace is on the visible path and the named apps are present. Otherwise it sends an arrival address for the receiving page to resolve. Access loss retires the previous handler. Back can return to the original product after a refused visit.

These comparisons run against the [pinned source](upstream.json). The three groups cover **93 distinct upstream test callbacks**. Repeating a callback in another browser adds evidence for the same behavior.

| Check | Local evidence |
| --- | --- |
| [Destinations and moves](../../scripts/lib-pinned-page-links.mjs) | 42 URL and five destination cases, plus ten view-host callbacks. V matched 42 address results, 12 arrivals, 45 generated links, 27 screen pairs and 18 moves. The hooks use synthetic registry, history and placement data. |
| [Clicks and providers](../../scripts/vroom-frame-links-conformance.mjs) | All 23 original link callbacks and the pane-provider callback passed for both the Pi listener and the V WebAssembly adapter in Chromium, Firefox and WebKit on Linux x64. A second set of probes covered shadow DOM, reactivation, path boundaries, a base change, access withdrawal and cleanup. |
| [Visit recovery](../../scripts/vroom-page-visits-conformance.mjs) | Pi's 12 handshake callbacks used its fake page and frame scheduler. V matched 106 events, 28 replies and 45 ordered hook deliveries in 13 sessions, including a restarted bridge, stale hello, hidden visit and final stop. |
| [Access checks](../../hashish/internal/roomregistry/page_links_test.v) | Refused a different principal, product, room, origin or frame. Tested withdrawn approval, expired connection, changed prefix, reconnect, sign-out, stale target generation and invalid addresses. The [history tests](../../hashish/testing/page_history_test.v) reject writes from an older slot. |
| [Formal checks](../../test/verification/page_link_steps.v) | 193 proof obligations across 34 functions covering the link decisions, host bridge policies and their sequences. Zero unknown, disproved or skipped. The proof scope excludes browser behavior, the native authorization callbacks and transport implementations. |

The browser suite uses two synthetic origins and real embedded documents. It runs the pinned React probes and router, a small menu substitute, isolated page data and a test history adapter. On browsers without the Navigation API a pushState observer records pushes. The live canvas retains its opaque room history. Remote deployment, integration with every plugin host, native platform runs and physical phone accessibility remain separate acceptance work.

### Time to build 50 links

Local Linux x64, V 0.5.3 and GCC, one registered app, one authenticated frame, and 50 synthetic thing identifiers with the same destination. Each of four runs discarded ten warm-ups and measured 100 pairs in the same process. Each pair generated the individual links first, then the batch. The test asserted identical addresses and zero target lookups. The batch checks the binding once before releasing all results. Timings include address construction and the in-memory authorization callbacks.

| Method | Samples | Median | p95 | p99 |
| --- | ---: | ---: | ---: | ---: |
| Individual | 400 | 2.186 ms | 5.571 ms | 6.966 ms |
| Batch | 400 | 0.163 ms | 1.673 ms | 2.842 ms |

To reproduce, install the integration dependencies from the lockfile, set `CHROMIUM_PATH` and use a local checkout at the pinned Pi commit. The optional `HASHISH_FRAME_ENGINE` values `firefox` and `webkit` use installed Playwright browsers.

```sh
for name in page-host frame-links page-visits host-bridge; do
  node --disable-warning=ExperimentalWarning "scripts/vroom-$name-conformance.mjs" ../pi --check
done
.tools/v/v -cc gcc -cflags -pipe hashish/internal/roombridge/page_visit_test.v
.tools/v/v -cc gcc -cflags -pipe hashish/internal/roombridge/host_test.v
.tools/v/v -cc gcc -cflags -pipe hashish/testing/page_history_test.v
.tools/v/v -cc gcc -cflags -pipe hashish/page_host_test.v
for run in 1 2 3 4; do
  HASHISH_LINK_BENCH=1 .tools/v/v -cc gcc -cflags -pipe hashish/internal/roomregistry/page_links_test.v
done
proof_dir=$(mktemp -d)
cp hashish/internal/contracts/page_links.v hashish/internal/contracts/host_bridge.v test/verification/page_link_steps.v "$proof_dir/"
.tools/v/v verify --resource-limit 2000000 "$proof_dir/"*.v
```

## Target commands and invitation sheets

[Hosted commands](plugin-testing.md#share-a-target-from-a-page) keep an ordinary link available during an invitation request. They withhold it while the public base is unresolved. One-day invitations allow a single use for Admin and unlimited uses for Viewer, Participant and Editor.

The [comparison](../../scripts/vroom-target-commands-conformance.mjs) runs **17 original Pi callbacks** in isolated Chromium, covering ten target commands, four invitation row tests and three group creation tests. Three consecutive checks reproduced the same fixture. The React host supplies the menu shell, dialog primitives, service answers, clipboard and history. The component code, messages, role order, link rules, address formatting and test bodies come from the pinned source.

| Check | Local result |
| --- | --- |
| [Native command comparison](../../hashish/internal/roomregistry/page_commands_test.v) | 60 menus, eight role offers, 16 invitation lists, three group outcomes and 12 Settings links matched. Additional tests covered replay, expiry during copy, failed writes and permission withdrawal. |
| [Signed workspace](../../hashish/testing/invite_links_test.v) | The existing 43 Pi tests matched 419 steps and 286 final records. An additional V scenario checked simultaneous redemption and revocation, independent sessions, directory reload, fresh consent and sign-in withdrawal. |
| [Public API](../../hashish/page_host_test.v) | An authorized product page copied its public address, issued a synthetic single-use Admin offer, confirmed a revocation and created a group. |
| [Formal checks](../../test/verification/page_command_steps.v) | 97 proof obligations across 13 decision functions and 11 scenarios. None unknown, disproved or skipped. The proofs cover decisions including a changed revision during confirmation. Storage and clipboard effects use executable tests. |
| Dashboard | 113 tests passed across 23 suites. None failed or skipped. |
| Platforms | Native Linux x64 execution and static command checks for Linux ARM64, Windows x64 and ARM64, macOS x64 and ARM64. |

These checks exercise the public V interface and the signed fixture with synthetic users. Full plugin composition, deployed services, native runs on other operating systems and physical phone accessibility still need independent evidence.

### Command timings

Linux x64, V 0.5.3 and GCC. Each of four runs discards ten warm-ups, then measures 100 pairs in order. The first operation reads one authenticated menu. The second reads and orders 50 invitation rows, including 26 closed rows. Both use a local in-memory grant reader and a synthetic snapshot. Network, durable storage, key store and browser rendering time are excluded. Percentiles use nearest rank.

| Operation | Samples | Median | p95 | p99 |
| --- | ---: | ---: | ---: | ---: |
| Command menu | 400 | 0.0213 ms | 0.0626 ms | 1.4536 ms |
| 50 invitation rows | 400 | 0.0820 ms | 0.9665 ms | 4.5900 ms |

Run with the integration lockfile installed, `CHROMIUM_PATH` available and the Pi checkout at the [pinned commit](upstream.json). The optional timing output gives integer nanoseconds for the menu and list in that order.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-target-commands-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/internal/roomregistry/page_commands_test.v
.tools/v/v -cc gcc hashish/testing/invite_links_test.v
.tools/v/v -cc gcc hashish/page_host_test.v
proof=$(mktemp -d)
cp hashish/internal/contracts/page_commands.v test/verification/page_command_steps.v "$proof/"
.tools/v/v verify --resource-limit 2000000 "$proof/"*.v
HASHISH_COMMAND_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomregistry/page_commands_test.v
```

## Hosted sheets and Settings

The [comparison](../../scripts/vroom-page-sheets-conformance.mjs) runs 28 original Pi callbacks from eight Things test files in an isolated Chromium page. It uses the pinned React components with stand-ins for widget primitives, services, command delivery and navigation. Three consecutive checks reproduced the [fixture](../../hashish/internal/roomregistry/testdata/pi-page-sheets.json).

| Check | Observed result |
| --- | --- |
| [V host](../../hashish/internal/roomregistry/page_sheets_test.v) | Matched 64 menus, three Settings destinations, eight title saves or cancellations, six viewport steps, 19 dismissals and four focus decisions. Covered duplicate presses, changed grants and stale replies separately. |
| [Signed workspace](../../hashish/testing/page_settings_test.v) | The viewer lacked edit and removal rights. One rename persisted after reload. Back before write preserved the revision. Confirmed deletion persisted and returned to the parent Settings. |
| [V proofs](../../test/verification/page_sheet_steps.v) | 139 conditions proved in 11 decision functions and 10 scenarios. None unknown, disproved or skipped. Cancellation delivery, persistence and browser events use executable tests. |
| [Dashboard](../../test/integration/canvas-ui.mjs) | Three Chromium tests covered pending reply dismissal and retry, touch comments and read-only access. The 23 dashboard unit suites passed all 113 tests. The new V WebAssembly module is 5,908 bytes with a 6,144-byte limit. |
| Platforms | Native execution on Linux x64. Static checks of the sheet suite passed for Linux ARM64, Windows x64 and ARM64, macOS x64 and ARM64. |

The comparison exercises individual hosted components and synthetic grants. Cross-plugin composition, remote deployment, native runs on other operating systems and physical phone accessibility need separate evidence.

### Settings timings

Linux x64, V 0.5.3 and GCC. Each of four runs discarded ten warm-up pairs and measured 100 pairs. The first operation resolves one Settings menu. The second opens a row, starts a rename, types a title, cancels the edit and closes the sheet. Both use a synthetic local permission reader. These measurements exclude disk, service calls and rendering. Percentiles use nearest rank.

| Operation | Samples | Median | p95 | p99 |
| --- | ---: | ---: | ---: | ---: |
| Settings menu | 400 | 0.0257 ms | 0.0707 ms | 1.7603 ms |
| Edit and cancel | 400 | 0.0931 ms | 1.7771 ms | 4.1646 ms |

Use the [pinned Pi checkout](upstream.json), the integration lockfile and a local Chromium build. The optional timing lines give integer nanoseconds for each pair.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-page-sheets-conformance.mjs ../pi --check
node --test --test-name-pattern='pending reply keeps|touch interaction posts|view-only users' test/integration/canvas-ui.mjs
.tools/v/v -cc gcc run scripts/build-vroom-canvas.v --check
.tools/v/v -cc gcc hashish/internal/roomregistry/page_sheets_test.v
.tools/v/v -cc gcc hashish/testing/page_settings_test.v
.tools/v/v -cc gcc hashish/page_host_test.v
proof=$(mktemp -d)
cp hashish/internal/contracts/page_sheets.v test/verification/page_sheet_steps.v "$proof/"
.tools/v/v verify --resource-limit 2000000 "$proof/"*.v
HASHISH_SHEET_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomregistry/page_sheets_test.v
```

## Workspace Settings and managed rows

The [browser comparison](../../scripts/vroom-workspace-settings-conformance.mjs) ran 20 original Pi test callbacks from six Things test files. Three Chromium runs matched the [recorded outputs](../../hashish/internal/roomregistry/testdata/pi-workspace-settings.json). The page uses pinned Pi React, grouping, visibility, ordering and routing code. Its [test host](../../test/integration/pi-workspace-settings.tsx) supplies synthetic directory reads, action lifetimes, primitive controls, history, registry contents and service replies. The signed V tests exercise storage separately.

| Check | Result |
| --- | --- |
| [Native comparison](../../hashish/internal/roomregistry/page_workspace_test.v) | 96 workspace menus, 192 row permission cases, 24 app and view lists, six rendered lists and four guest routes matched. Two guest routes inherited an app from a parent. The other two refused to open the parent. |
| [Signed directory](../../hashish/testing/page_workspace_test.v) | Demotion during a rename blocked the write. Reload kept the original name. Authorized changes to the name, inheritance and app selection survived reload. The test also hid and restored an inherited item, archived and restored a workspace, cancelled deletion with Back and confirmed deletion into the authorized parent. |
| List behavior | Fold state survived a change in membership. Removing the selected row dismissed its sheet. The inherited version stayed active when the local manager lacked access to its override. The tests include accented names, duplicate titles, interface groups and omitted kinds. |
| Writes | Repeated Hide and Archive presses sent one request. Newer opener choices suppressed late replies. Back cancelled removal. Loss of parent access prevented navigation. |
| [Formal checks](../../test/verification/page_workspace_steps.v) | 84 conditions proved across 14 decision functions and 11 scenarios. None disproved, unknown or skipped. These cover permission and reply decisions. Concurrency, collation, browser events and disk effects use executable tests. |
| [Public API](../../hashish/page_host_test.v) | The root had no delete action. The registered app was selectable and a replacement retired the old scope. |
| Regression checks | All 113 dashboard tests passed across 23 suites. The sheet suite also replayed the previous 28 callbacks. |
| Platform coverage | Linux x64 native execution. Static checks passed for Linux ARM64, Windows x64 and ARM64, macOS x64 and ARM64. |

These results cover the page host and test service. Full plugin composition, deployed services, native runs on the other targets and physical phone accessibility remain open. The browser comparison runs component callbacks in isolation. It does not establish that the full workspace Settings screen is available in the product dashboard.

The benchmark calls `view()` on a group of 100 synthetic items with an in-memory role reader. Each of four Linux x64 processes ran ten warm-up pairs followed by 100 measured pairs using V 0.5.3 and GCC. The timer excludes the fold toggle, browser rendering, storage and network calls. The table reports the median and nearest-rank percentiles for each sample set.

| Concurrent work | Group | Samples | Median | p95 | p99 |
| --- | --- | ---: | ---: | ---: | ---: |
| Builds running | Folded group | 400 | 0.2845 ms | 6.4282 ms | 20.5430 ms |
| Builds running | Expanded group | 400 | 0.4258 ms | 12.4772 ms | 32.1002 ms |
| Builds finished | Folded group | 400 | 0.1742 ms | 1.6915 ms | 3.0878 ms |
| Builds finished | Expanded group | 400 | 0.2812 ms | 2.3474 ms | 3.9146 ms |

To repeat with the pinned Pi checkout at `../pi`, run these commands from the repository root. Repeat the last command four times for 400 pairs.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-workspace-settings-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/internal/roomregistry/page_workspace_test.v
.tools/v/v -cc gcc hashish/testing/page_workspace_test.v
.tools/v/v -cc gcc hashish/page_host_test.v
.tools/v/v -cc gcc hashish/internal/roomregistry/page_sheets_test.v
proof=$(mktemp -d)
cp hashish/internal/contracts/page_workspace.v test/verification/page_workspace_steps.v "$proof/"
.tools/v/v verify --resource-limit 2000000 "$proof/"*.v
HASHISH_PLACE_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomregistry/page_workspace_test.v
```

## Signed workspace moves

The [reference comparison](../../scripts/vroom-workspace-move-conformance.mjs) runs the original Pi destination test and evaluates the pinned permission, structural, role, loss and report functions. The adapter supplies synthetic indices, projected share rows, granted ticks and error identifiers. The [V replay](../../hashish/internal/roomroles/move_report_test.v) compares all 392 cases with the [pinned output](../../hashish/internal/roomroles/testdata/pi-workspace-move.json).

| Decision | Cases |
| --- | ---: |
| Picker eligibility | 16 |
| Move at each parent and Share on the child | 8 |
| Edge, cycle, same-parent retry, kind and container | 32 |
| Empty report, including the independent archive notice | 256 |
| Lost inherited items and replacement overrides | 32 |
| Party access before and after the move | 32 |
| Disclosing or counting item and party rows | 16 |

The [V contracts](../../hashish/internal/contracts/move_report.v) and [eight scenarios](../../test/verification/move_report_steps.v) proved 87 conditions in 17 functions, with zero skipped, disproved or unknown. These checks cover decisions. The [signed service test](../../hashish/testing/workspace_move_test.v) exercises Chord persistence, time-of-use checks and reload. It follows selected Pi workspace move scenarios with synthetic identities. It does not execute Pi's complete workspace store suite.

- Previewing the move left the revision unchanged. One inherited board was named and one counted. The private title was absent. The owner could read both. One party lost access. The projected row excluded owner, elevation and local extras.
- Stored choices came from one live subtree, including a reference on an item. Archiving a leaf removed its counts and raised the warning. Restore brought the leaf back. Invalid references and failed reads failed the preview.
- Revoking a permission at any of the three locations blocked preview and commit. A permission change during a read suppressed the response. An unrelated write during a failed read also suppressed the stale error.
- An authorized move changed the parent and removed one group use in a single revision. Reload preserved the change. Retrying through the former parent failed. Retrying at the new parent made no further change.

The signed API reads a snapshot on demand. The [Move dialog](#move-dialog-and-live-previews) below adds a live subscription, destination picker and ordered plugin actions to the V page host. The report uses the fixture's item declarations and message labels with string parameters. Full application composition, deployment and physical phone accessibility remain open.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-workspace-move-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/internal/roomroles/move_report_test.v
.tools/v/v -cc gcc hashish/testing/workspace_move_test.v
proof=$(mktemp -d)
cp hashish/internal/contracts/move_report.v test/verification/move_report_steps.v "$proof/"
.tools/v/v verify --resource-limit 2000000 "$proof/"*.v
HASHISH_MOVE_BENCH=1 .tools/v/v -cc gcc hashish/testing/workspace_move_test.v
```

### Move preview timings

One Linux x64 executable built with V 0.5.3 and GCC ran 18 tests across signed moves, [workspace Settings](../../hashish/testing/page_workspace_test.v), [authority](../../hashish/testing/workspace_authority_test.v), [session grants](../../hashish/testing/session_grants_test.v) and [observers](../../hashish/testing/workspace_observers_test.v). All passed. Authority replayed 606 steps, session grants 586 and observers 60. The signed Move test also passed static checks for Linux ARM64, Windows x64 and ARM64, and macOS x64 and ARM64. Native results for those targets remain outstanding.

Four processes each ran ten warm-ups followed by 100 measured previews. The timer covers the signed directory reads, proposed group cleanup, inherited item and party access, synthetic choice reader and final permission check. The fixture had four workspaces in the moving subtree, one local board, two inherited boards and one group use. No browser, remote calls or committed writes were timed. The percentiles use nearest ranks.

| Operation | Samples | Median | p95 | p99 | Maximum |
| --- | ---: | ---: | ---: | ---: | ---: |
| Signed Move preview | 400 | 0.6938 ms | 3.7049 ms | 5.9160 ms | 6.8619 ms |

## Move dialog and live previews

The [Chromium comparison](../../scripts/vroom-move-dialog-conformance.mjs) ran all eight original test callbacks from Pi's two MoveDialog suites three times at the [pinned revision](upstream.json). It uses Pi's React dialog, move hooks, option collector, probe, labels and picker helper. The [test host](../../test/integration/pi-move-dialog.tsx) supplies in-memory directory data, lightweight controls, history and transport. The original callbacks include report text for lost access, a translated stored choice and the archived warning. Three additional traces cover a guarded item, a report refresh and a failed follow-up.

The [V replay](../../hashish/internal/roomregistry/page_move_dialog_test.v) matched the [11 traces and 49 states](../../hashish/internal/roomregistry/testdata/pi-move-dialog.json) on row order and actions, disabled and selected states, option keys and checks, named lost items, the Admin requirement, confirmation availability and closure. It also checked the V modal and drawer modes, rejected a late answer after returning to the same destination, refreshed the option registry and cancelled a pending read on retirement. A write failure allowed retry. A failure in the second selected action stopped later actions and prevented a second move.

The [signed directory tests](../../hashish/testing/page_move_dialog_test.v) cover a restricted item, a role change, coalesced notifications, a stale error, Back, a changed report before submission and both workspace and item persistence after reload. The [public example](../../hashish/vroom_move_test.v) exercises a host-defined reader, writer and selected catalog update. The [ten decisions](../../hashish/internal/contracts/move_dialog.v) and [eight scenarios](../../test/verification/move_dialog_steps.v) proved 80 conditions with zero unknown, disproved or skipped. These proofs cover the decision functions. Callback code, storage, native bindings and rendering rely on separate tests.

This covers the V page host and the signed test directory. Integrating all plugin hosts, production browser routing, remote transport and physical phone accessibility remain open. The Chromium run measures behavior on synthetic data. It does not certify pixel layout or compatibility with real assistive technology.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-move-dialog-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/internal/roomregistry/page_move_dialog_test.v
.tools/v/v -cc gcc hashish/vroom_move_test.v
.tools/v/v -cc gcc hashish/testing/page_move_dialog_test.v
proof=$(mktemp -d)
cp hashish/internal/contracts/move_dialog.v test/verification/move_dialog_steps.v "$proof/"
.tools/v/v verify --resource-limit 2000000 "$proof/"*.v
HASHISH_PICKER_BENCH=1 .tools/v/v -cc gcc hashish/testing/page_move_dialog_test.v
```

### Live picker timings

On Linux x64, V 0.5.3 with GCC ran 20 tests across the signed picker, workspace moves, Settings, authority, session grants and observers. All passed. Static checks of the signed picker test passed for Linux ARM64, macOS x64 and ARM64, and Windows x64 and ARM64. Those five checks did not execute the binary on the target.

Four processes each discarded ten warm-up views and measured the next 100 calls to `view()!` with the same workspace destination selected and the listener active. Each sample includes permission checks, reading the current level, computing visible and hidden losses and formatting the stored choice. These local results exclude browser rendering, network calls and writes. The percentiles use nearest ranks.

| Operation | Samples | Median | p95 | p99 | Maximum |
| --- | ---: | ---: | ---: | ---: | ---: |
| Live picker view | 400 | 4.1171 ms | 11.6271 ms | 31.0425 ms | 74.9097 ms |

## Hosted page rendering

The [Chromium comparison](../../scripts/vroom-page-paint-conformance.mjs) compiles Pi's PageView component, hosted-route hook, history callback and two probe route parsers from the [pinned source](upstream.json). A [small React host](../../test/integration/pi-page-paint.tsx) supplies registration, component output and a history recorder. The [V replay](../../hashish/internal/roomregistry/page_paint_test.v) compares drawing app, root, focus presence, route value, remaining segments, mount continuity, component renders and address replacements. The 27 updates across eight traces yielded 18 component renders and six corrections.

The [V renderer](../../hashish/internal/roomregistry/page_paint.v) rechecks the page, app and invocation grant around callbacks. Linux tests exercise late replies after history movement, a new entry at the same address, access loss during parsing or drawing, malformed starts, active overlays, changed component revisions and separate Settings targets. The [window tests](../../hashish/testing/page_paint_test.v) exercise path visibility, openers, history state, revoked targets, nested sheets and tab routes.

A combined Linux x64 build ran 27 test functions across the eight internal page suites, including the opt-in benchmark. The public host tests exercised a catalog route. Six window tests ran against in-memory history. Opening a target with no view retired the previous component even when the same app reopened next. Static checks on the renderer tests passed for Linux ARM64 and for macOS and Windows on x64 and ARM64. Native runs on those five targets are pending. The module boundary scan covered 1,258 sources.

The [seven decision functions](../../hashish/internal/contracts/page_paint.v) and [eight scenarios](../../test/verification/page_paint_steps.v) proved 40 conditions with no skipped, unknown or disproved results. These proofs cover the pure decisions. They do not prove the behavior of an arbitrary component, native binding or browser.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-page-paint-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/internal/roomregistry/page_paint_test.v
.tools/v/v -cc gcc hashish/page_host_test.v
.tools/v/v -cc gcc hashish/testing/page_paint_test.v
proof=$(mktemp -d)
cp hashish/internal/contracts/page_paint.v test/verification/page_paint_steps.v "$proof/"
.tools/v/v verify --resource-limit 2000000 "$proof/"*.v
HASHISH_PAINT_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomregistry/page_paint_test.v
```

### Original page suites

These results cover Pi's own test runner separately from the comparison above. Each case in the [fixture](../../hashish/internal/roomregistry/testdata/pi-page-paint.json) has a source path, line and title. The [results checker](../../scripts/vroom-page-paint-results.mjs) verifies the titles and totals against spec reporter logs. A fixture entry alone gives no execution credit. Pi's full world includes its own server, browser and test plugins. Passing a Pi test does not establish that V implements every behavior it asserts.

Use a clean checkout of the exact revision in `docs/vroom/upstream.json`, Node 26.15.1, its locked packages and Chromium. The test runner uses source conditions but needs compiled workspace imports. This run used the revision in Pi's `nix/model-catalog.json`, verified the catalog bytes against that revision, hydrated the checkout with `packages/ai/scripts/hydrate-model-catalog.ts` and compiled the local packages with their build configurations. Use a short private cache path on Linux to accommodate the supervisor socket. Run the following from Hashish after preparing the checkout.

```sh
logs=$(mktemp -d)
cache=$(mktemp -d)
(
  cd ../pi/apps/roam
  XDG_CACHE_HOME="$cache" PI_ROAM_BROWSER_TESTS=1 CHROMIUM_BIN=/usr/bin/chromium \
    node --disable-warning=ExperimentalWarning scripts/test.ts --serial --ungrouped \
    --file-timeout 3600 --node-arg=--test-timeout=300000 --logs "$logs" \
    plugins/things/test/page-view.stand-ins.test.tsx \
    plugins/things/test/page-hosting.test.ts plugins/things/test/page-view.test.ts
)
node scripts/vroom-page-paint-results.mjs "$logs"
```

The 50 Pi cases passed across three suites, with 9 stand-in, 12 hosting and 29 page-view cases. The first page-view attempt recorded 20 passes. One wrong-path case exceeded its 120-second limit and the file reached 900 seconds before eight more cases finished. Rerunning only those nine cases with the limits above passed, including the wrong-path check in 168 seconds. The phone cases use browser viewports. Physical screen-reader checks remain open.

For a partial run, keep the interrupted log in a separate directory and use Pi's `--name` filter for every case without a pass. Give the checker the completed suites and filtered retry logs in `$logs` and the partial file in `$prior`. It requires a disjoint set of named passes, validates groups and titles against the pin, and requires a clean summary for every final log. This accounts for Pi running both home tests at each viewport before switching to the next one.

```sh
node scripts/vroom-page-paint-results.mjs "$logs" --resume-from="$prior"
```

### Hosted page timing

We measured `PageHost.paint` on Linux x64 with V 0.5.3 and GCC. Each of two processes discarded ten warm-up pairs and recorded 200 pairs. Each pair switches the route and paints the same frame again, checking the redraw flag and mount identity. Timing starts after page resolution and includes the local permission checks, test component and history decisions. It excludes DOM updates, network requests and persistent writes. Percentiles use nearest rank. The two runs show how scheduling affects the slowest samples on this machine.

After the browser exited

| Operation | Samples | Median | p95 | p99 | Maximum |
| --- | ---: | ---: | ---: | ---: | ---: |
| Changed route | 400 | 0.1139 ms | 1.4928 ms | 3.4308 ms | 9.1707 ms |
| Retained route | 400 | 0.0800 ms | 0.5247 ms | 4.2778 ms | 10.7746 ms |

During the concurrent Pi browser run

| Operation | Samples | Median | p95 | p99 | Maximum |
| --- | ---: | ---: | ---: | ---: | ---: |
| Changed route | 400 | 0.1727 ms | 11.0663 ms | 23.4178 ms | 137.9217 ms |
| Retained route | 400 | 0.1115 ms | 5.1973 ms | 10.4923 ms | 17.3135 ms |

## Durable terminal calls

The [terminal host guide](terminal-tools.md) documents authorization, recovery and remaining coverage for each of Pi's 41 terminal test files. This pass checks the worker API and portable decisions. The deployment still needs a trusted machine adapter, a compatible matcher, live screen sampling and browser integration. A worker supplies no database paths or permission decisions.

### Vroom results

| Evidence | Result | What it covers |
| --- | --- | --- |
| [Pinned comparison](../../scripts/vroom-terminal-calls-conformance.mjs) | 247 matches across 12 groups | Plain text, tool reports, waiting, typed edits, routes, activity, selection, machine access, socket addresses, reconnect and splitter ranges. |
| [Chord SQLite](../../test/integration/pi-terminal-store.mjs) | Five snapshots and five key decisions | Two executions of the Pi store produced identical bytes. V compared ordered rows, cursor, exit state, number reuse, cleanup and claim states. |
| [V store tests](../../hashish/internal/roomterminal/tool_store_test.v) | Passed on Linux x64 | Lost replies, mismatched task IDs, rollover, active window cap, live revocation, query plans, one-day retention and isolation. |
| [Process recovery](../../hashish/internal/roomterminal/tool_restart_test.v) | Passed on Linux x64 | A separate process exits after recording the device token and again in a new run after the database commit. In each run a competing process attempts a duplicate send, another send and a close during dispatch. All three require reconciliation. Ten additional runs per failure point passed. |
| [Public integration](../../hashish/terminal_tools_test.v) | Passed on Linux x64 | Sends to an inert device once, reads from a live program ring, replays the original output, lists and captures without consuming unread bytes and rejects a withdrawn grant. |
| [Pure decisions](../../hashish/internal/contracts/terminal_calls.v) and [scenarios](../../test/verification/terminal_call_steps.v) | 246 proved in 28 functions | Fifteen decision functions and thirteen scenarios, with zero unknown, skipped or disproved conditions. An earlier wait contract left event ordering ambiguous. The final contract gives a match priority over closure, exit, timeout and quiet. |

A [controlled replay](../../hashish/internal/roomterminal/tool_replay_test.v) checks why a hidden terminal can have no unread activity. Across 14 updates, the first terminal prints output and the second exits while the person moves to a third terminal. If both changes arrive after their two-second grace periods, both rows are unread. Revisiting the rows clears them in turn. If each job finishes while it is still visible, neither row is unread. Pi and V agree on both schedules. This comparison isolates the state decisions from the browser's timing.

The proof covers the specified pure decisions. Process execution, SQLite, clocks, authorization callbacks, regular expressions and transport effects require separate tests. In particular, a disconnect before durable confirmation needs an independent machine receipt. Vroom holds the call for owner reconciliation. It cannot infer the outcome from the missing response.

The combined test executable contained 26 test functions from the tool replay, store, terminal program and attachment suites. The three opt-in timing routines are separate from the functional checks. The process test and public integration ran in separate executables. Static compiler checks passed for the four combined suites and the process test on Linux ARM64, macOS x64 and ARM64, and Windows x64 and ARM64. Native execution on those targets remains a release check. Module boundaries passed across 1,264 V sources.

Existing checks still matched 1,368 terminal key combinations, 63 input events, seven parse frames, two viewers and 200 retained-output reads across four sessions. The separate terminal theme comparison also passed.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-terminal-calls-conformance.mjs ../pi --check
for s in tool_replay tool_store tool_restart terminal_program attachment
do
  .tools/v/v -cc gcc "hashish/internal/roomterminal/${s}_test.v"
done
.tools/v/v -cc gcc hashish/terminal_tools_test.v
proof=$(mktemp -d)
cp hashish/internal/contracts/terminal_calls.v test/verification/terminal_call_steps.v "$proof/"
.tools/v/v verify --resource-limit 2000000 "$proof/"*.v
HASHISH_CALL_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomterminal/tool_store_test.v
```

### Pi terminal suites

Use the [original page suite setup](#original-page-suites) for the exact Pi checkout, verified model catalog, locked dependencies, built workspace packages and Chromium. This run used Node 26.15.1 and built the local Pi environment daemon from the pinned source with Rust 1.100.1. Use a private temporary home, synthetic data and a short cache path for the test supervisor. The first command here runs in Hashish. The store comparison runs in the Pi terminal plugin directory.

```sh
repo=$PWD
logs=$(mktemp -d)
cache=$(mktemp -d)
(
  cd ../pi/packages/env
  node scripts/build-daemon.mjs
)
(
  cd ../pi/apps/roam/plugins/terminals
  node --disable-warning=ExperimentalWarning --conditions=source --input-type=module \
    < "$repo/test/integration/pi-terminal-store.mjs" > "$logs/pi-store.json"
)
cmp "$logs/pi-store.json" hashish/internal/roomterminal/testdata/pi-terminal-sqlite.json
(
  cd ../pi/apps/roam
  XDG_CACHE_HOME="$cache" PI_ROAM_BROWSER_TESTS=1 CHROMIUM_BIN=/usr/bin/chromium \
    node --disable-warning=ExperimentalWarning scripts/test.ts --serial --ungrouped \
    --file-timeout 3600 --node-arg=--test-timeout=600000 --logs "$logs" \
    plugins/terminals/test/*.test.ts plugins/terminals/test/*.test.tsx
)
node scripts/vroom-terminal-results.mjs "$logs"
```

The original Pi application passed 239 cases from 232 declarations across 41 terminal suites after retries. The first tools-object run lacked the environment daemon. Building the pinned daemon and rerunning the suite passed all 19 cases. A phone tool-card stand-in timed out on the first attempt. All four cases in that file passed in an isolated run. In the pane suite the unread-marker case timed out. The two-person reconnect case reached its expected sizing state, then failed on an unexpected route heartbeat error. The log also reported esbuild subprocess deadlocks. Both cases passed when rerun alone in a fresh cache with the same Pi source. The report retains the other 16 original passes. The timing comparison demonstrates two possible event orders. It does not establish the cause of the timeout.

The [results checker](../../scripts/vroom-terminal-results.mjs) requires complete coverage of each suite, matching each pinned group, title and count with no failures, cancellations, omissions or skips. Supply earlier logs separately with `--previous=PATH`. A full successful rerun replaces that file. Alternatively, pass a separate folder with `--supplement=PATH` to rerun exactly the failed cases. This requires a complete first report, no file-level failure, no skipped tests and a disjoint set of successes on retry. The checker rejects overlapping reports. Browser emulation leaves the physical phone accessibility checks open.

### Terminal store timings

V 0.5.3 on Linux x64, GCC, local SQLite and an in-memory device returning one byte. Each run measured 100 pairs after five warm-ups. Each pair checked the output and the replay flag. The tables combine two processes per condition and use nearest-rank percentiles. Measurements include policy checks, SQLite transactions and output sampling. They exclude actual shell startup, network latency and rendering.

After the browser and compiler jobs finished

| Operation | Samples | Median | p95 | p99 | Maximum |
| --- | ---: | ---: | ---: | ---: | ---: |
| First send | 200 | 12.8760 ms | 40.8589 ms | 104.1275 ms | 318.3412 ms |
| Same task replay | 200 | 0.7525 ms | 5.0997 ms | 40.6216 ms | 46.5522 ms |

During concurrent browser and compiler work

| Operation | Samples | Median | p95 | p99 | Maximum |
| --- | ---: | ---: | ---: | ---: | ---: |
| First send | 200 | 60.8655 ms | 184.0516 ms | 280.3867 ms | 325.1108 ms |
| Same task replay | 200 | 1.1905 ms | 17.4411 ms | 75.4135 ms | 168.2425 ms |

## Terminal screen rendering

The [terminal host guide](terminal-tools.md#render-a-terminal) describes the view lifetime and [machine controls](terminal-tools.md#show-tools-and-machine-settings). The [coverage table](terminal-tools.md#evidence) recorded direct comparisons for selected behavior in 19 of Pi's 41 terminal suites, corresponding V tests in ten and narrower evidence in twelve at this stage. See [terminal color and contrast](#terminal-color-and-contrast) for the current breakdown. These classifications describe the evidence available for each suite. The 239 original Pi test results above belong to the earlier reference run.

| Check | Observed result | Scope |
| --- | --- | --- |
| [Screen and pane](../../scripts/vroom-terminal-display-conformance.mjs) | 21 frames, 26 replaced rows, 566 hit tests and five copy ranges | Pinned Pi row drawing, wide text, block glyphs, marked wraps, scale, cursor, scrolling and UTF-16 selection. Chromium compares V span contents and styles with Pi. |
| [Lifecycle](../../hashish/internal/roomterminal/screen_frames_test.v) | 13 pane updates and ten selection events | Title and unread change flags, removal, temporary loss of reachability, renewal and release at exactly 15 seconds. V tests also reject invalid frames, stale handles and skipped deltas. |
| [Messages](../../hashish/internal/roomterminal/terminal_messages.v) | 926 rendered examples covering 98 terminal keys in eight languages | Count and sentence position, digit grouping, argument substitution, language fallback and different spacing at Chinese text boundaries. |
| [Settings and commands](../../scripts/vroom-terminal-ui-conformance.mjs) | 25 cards, six command scopes, five machine lists and seven one-use confirmations | Selected pinned Pi components with controlled host hooks. V checks revoked access, duplicate and late actions, hidden owners and replaced programs. |
| [Browser controls](../../test/integration/pi-terminal-ui.tsx) | Passed at 390 and 1,280 CSS pixels | Synthetic Chromium events for focus, Escape, direct links, error text, Ctrl and Cmd shortcuts, cancellation and revoked views. No live machine actions. |
| [Public API](../../hashish/terminal_display_test.v) and [embedded assets](../../hashish/internal/canvas/server_test.v) | Passed on Linux x64 | Two public tests and the canvas server suite. Direct asset paths remain unavailable. The browser compiles WebAssembly under the server's script policy. |
| [Screen](../../hashish/internal/contracts/terminal_display.v) and [control](../../hashish/internal/contracts/terminal_ui.v) proofs | 239 proved across 34 functions, zero disproved, unknown or skipped | V 0.5.3 `396bde5` with Z3 4.8.12. Fifteen pure decision functions and 19 scenarios. The proof boundary excludes DOM code, the emulator, transport, authentication and callbacks. |

The Linux x64 run combined six suites with 36 test functions, four of which are opt-in timing routines. The screen timing routine ran separately. The same combined source passed V compiler checks for Linux ARM64, macOS x64 and ARM64, and Windows x64 and ARM64. Native runs on those five targets are still needed. The module boundary check covered 1,273 V sources.

The [reference page](../../test/integration/pi-terminal-display.tsx) and the UI comparison run in network-isolated headless Chromium. Both scripts read Git objects at the [pinned revision](upstream.json). In check mode the [trace runner](../../scripts/lib-terminal-trace.mjs) runs the corresponding V test and supplies its output to the browser. In write mode the source of the expected results is Pi alone. The existing comparison workflow discovers both scripts. Browser stand-ins do not verify the deployed machine service, complete plugin composition or physical screen readers.

### Reproduce the terminal checks

Use the repository V toolchain, Node with TypeScript stripping, the pinned Pi checkout, Chromium and Z3. The local comparison used Node 24.22.3. Set `CHROMIUM_PATH` to the installed browser and `HASHISH_CC` to override the default compiler.

```sh
npm ci --prefix test/integration --ignore-scripts --no-audit --no-fund
export CHROMIUM_PATH=/usr/bin/chromium
node --disable-warning=ExperimentalWarning scripts/vroom-terminal-display-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-terminal-ui-conformance.mjs ../pi --check
for suite in screen_frames terminal_ui tool_replay tool_store terminal_program attachment
do
  .tools/v/v -cc gcc "hashish/internal/roomterminal/${suite}_test.v"
done
.tools/v/v -cc gcc hashish/terminal_display_test.v
.tools/v/v -cc gcc hashish/internal/canvas/server_test.v
proof=$(mktemp -d)
for area in terminal_display terminal_ui
do
  cp "hashish/internal/contracts/${area}.v" "test/verification/${area}_steps.v" "$proof/"
done
.tools/v/v verify --resource-limit 2000000 "$proof/"*.v
for run in 1 2
do
  HASHISH_SCREEN_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomterminal/screen_frames_test.v
done
```

### Screen timing

Two Linux x64 processes each warmed ten pairs and measured 200 pairs of complete 80-column, 24-row ASCII frames. Each pair changed every row and then repeated the same frame. Every change produced 24 replacements. Every repeat produced zero patches. The benchmark times `draw` only, excluding serialization, network, emulator and browser work.

| Update | Samples | Median | p95 | p99 | Maximum |
| --- | ---: | ---: | ---: | ---: | ---: |
| Changed rows | 400 | 0.2911 ms | 1.3492 ms | 3.0371 ms | 119.7744 ms |
| Unchanged rows | 400 | 0.0786 ms | 0.2871 ms | 0.6550 ms | 1.0689 ms |

One changed frame in the second process took 119.77 ms. The measurement includes this outlier. Its cause was not isolated. This microbenchmark cannot establish an end-to-end frame-rate guarantee.

## Machine terminal recovery

The [host guide](terminal-tools.md#recover-retained-terminals) covers startup, ownership and failure handling. Of 41 Pi terminal suites, the [coverage table](terminal-tools.md#evidence) showed 21 with direct comparisons, 11 with corresponding V tests and nine with narrower evidence at this stage. The earlier 239 Pi cases establish reference behavior. Each V comparison checks only its listed scenarios.

| Check | Observed result | Scope |
| --- | --- | --- |
| [Pinned Pi reader](../../scripts/vroom-terminal-machines-conformance.mjs) and [V replay](../../hashish/internal/roomterminal/kept_host_test.v) | 15 passes, 12 admissions, 23 tags, six close decisions and eight binary frames matched | Pi's reader, permission function, tag validator, close logic, Chord splices and pi-env frame encoder. The driver supplies host hooks, schema primitives, a deterministic clock and a simulated machine. |
| [Real local daemon](../../hashish/internal/roomterminal/kept_daemon_test.v) | Three consecutive restart runs passed on Linux x64 | Two private workspaces. Drop the receipt after launch, restart the connection and host, adopt the existing program, replay its output and persist exit code 7. Confirm both closes, verify the foreign scope is intact, then drain both test scopes. |
| [Recovery and refusal](../../hashish/internal/roomterminal/kept_replay.v) | Passed on Linux x64 | One active recovery request, duplicate frames, retained versus live bytes, gaps, cancellation and retry intervals from one to 30 seconds. Also check policy changes in flight, first exit wins, rejected or uncertain closes, and ambiguous launch tags. |
| [Test teardown](../../hashish/testing/kept_terminals_test.v) and [public API](../../hashish/terminal_machine_test.v) | Passed on Linux x64 | Six ordered cleanup steps with two failures. An invalid workspace never starts cleanup. Public callers test machine scope, access denial, shared reads and shutdown. |
| [Decisions](../../hashish/internal/contracts/terminal_machine.v) and [scenarios](../../test/verification/terminal_machine_steps.v) | 158 proved, zero disproved, unknown, skipped or cached | Twelve decision functions and 18 scenarios. Includes frame lengths, grants, epoch and deadline checks, ordered updates, matching, adoption, close outcomes, resume positions, phase-specific errors and retry bounds. |

The eight combined terminal suites contain 46 test functions, including five optional timing routines and the opt-in daemon test. Linux x64 ran the functional checks and live daemon. The machine timing routine ran separately. V compiler checks covered Linux ARM64, macOS x64 and ARM64, and Windows x64 and ARM64. Native execution on those five targets is still open.

The proof scope excludes callbacks, the operating system, SQLite, the parser and the daemon. The local integration uses the test executable as both child programs. It does not exercise remote deployment, production transport credentials or mobile assistive technology. Checks 06.12, 06.13 and 16.02 remain [open](acceptance.md).

### Machine read timing

Each process warmed up for ten pairs, then measured 100 pairs on a shared Linux x64 host. The first reader fetched the list, consulted two SQLite-backed rooms and projected 16 rows. The second reader used the same machine pass with independent permissions. The test asserts one machine list per pair. These wall-clock measurements include the simulated machine adapter and exclude network and browser time.

| Process | Fresh median | Fresh p95 | Shared median | Shared p95 |
| --- | ---: | ---: | ---: | ---: |
| 1 | 7.137 ms | 20.906 ms | 0.915 ms | 5.103 ms |
| 2 | 5.133 ms | 13.493 ms | 0.401 ms | 3.893 ms |

### Reproduce machine recovery

Use a clean checkout of [Pi at the pinned revision](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708) at `../pi`. The run used V 0.5.3 at `396bde5`, Z3 4.8.12, Node 24.22.3 and Rust 1.100.1. Run these commands from the Hashish root on Linux. Only the final block starts the local daemon and child fixtures. An unset `HASHISH_TEST_PI_ENV` skips that case.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-terminal-machines-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-inventory.mjs ../pi --check
.tools/v/v -cc gcc hashish/internal/roomterminal/kept_host_test.v
.tools/v/v -cc gcc hashish/testing/kept_terminals_test.v
.tools/v/v -cc gcc hashish/terminal_machine_test.v
proof=$(mktemp -d)
cp hashish/internal/contracts/terminal_machine.v test/verification/terminal_machine_steps.v "$proof/"
.tools/v/v verify --resource-limit 2000000 "$proof/"*.v
for run in 1 2
do
  HASHISH_KEPT_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomterminal/kept_host_test.v
done
```

```sh
test "$(git -C ../pi rev-parse HEAD)" = 24110871cb139a4a4cfb77fcec32cc6ceb147708 || exit 1
(cd ../pi/packages/env/daemon && cargo build --locked) || exit 1
lab=$(mktemp -d)
.tools/v/v -cc gcc -o "$lab/check" hashish/internal/roomterminal/kept_daemon_test.v
HASHISH_TEST_PI_ENV="$(realpath ../pi/packages/env/daemon/target/debug/pi-env)" timeout 65 "$lab/check"
```

## Terminal color and contrast

The [host guide](terminal-tools.md#follow-the-page-theme) describes the V API and the small browser adapter. The [suite table](terminal-tools.md#evidence) records 26 direct comparisons, 11 corresponding V test groups and four groups with narrower evidence. These groups cover 41 terminal suites. Pane reconnection, complete pane rendering, keyboard routing and role-specific pane updates still need broader comparisons.

### Reference and V checks

| Check | Result | Scope |
| --- | --- | --- |
| [Pi tests](../../scripts/vroom-terminal-colors-conformance.mjs) | 35 passed from the pinned tree | Five level tests, three color-space tests, 17 palette tests, six CSS tests and four Ghostty tests. The driver supplies a test runner and the local file read for the pinned WebAssembly binary. |
| [V solver](../../hashish/internal/roomterminal/terminal_palette_test.v) | 67 reference palettes matched before contrast corrections | All 1,072 ANSI entries, 490 level targets, 123 forward or inverse conversions and 25 CSS colors. Rounded colors and palette entries compare exactly. Continuous channels use explicit tolerances. An achromatic sample has no meaningful hue angle. |
| [Ghostty frames](../../hashish/internal/roomterminal/screen_frames.v) | Seven frames in four sequences | V renders true color, double-width cells, combining marks, background erase and changed rows from the original emulator. With V colors, libghostty-vt returned all 126 expected OSC 4, 10 and 11 replies and the expected ANSI cell colors across seven palettes. |
| [Browser](../../test/integration/pi-terminal-colors.tsx) | Five theme observations in network-isolated Chromium | Actual Paper, Midnight and Grove styles in a shadow root. Also simulate a media query event, change the root scheme, withhold a reply and reject stale, repeated, malformed and retired updates. The previous screen and settings comparisons passed again. |
| [Public API](../../hashish/terminal_palette_test.v) and [embedded assets](../../hashish/internal/canvas/server_test.v) | Passed on Linux x64 | CSS conversion, default palette, expired stream, embedded assets and script policy. The host grant tests cover denial, revocation and mode 2031 without buffering notifications across a disconnect. |
| [Decisions](../../hashish/internal/contracts/terminal_colors.v) and [scenarios](../../test/verification/terminal_colors_steps.v) | 54 proved across 14 functions | Six decisions and eight scenarios. No skipped, unknown, disproved or cached obligations. The proof concerns bounded inputs, version ordering, scheme choice, repair routing, publication and notifications. Numerical color conversion, contrast and browser events have separate executable tests. |

The Linux x64 run combined nine suites with 53 test functions, including six optional timing routines. It repeated the local pi-env restart check. The palette timer ran separately. The combined source passed static compiler checks on Linux ARM64, macOS x64 and ARM64, and Windows x64 and ARM64. Native execution on these five targets is still open. The tests use Pi's emulator for interoperability. Production installation and remote transport remain host responsibilities.

### Deliberate contrast corrections

Pi's emphasis threshold can retain page text that misses the intended minimum on the background or selection. The V implementation checks the final sRGB colors on both surfaces. With page foreground `#f6f6f6`, four of 67 fixtures required white text and a matching cursor. Ratios below use the lower of the two surfaces. The ANSI table and page background are unchanged. All 63 other palettes remained identical.

| Background | Pi minimum | Vroom minimum |
| --- | ---: | ---: |
| `#707070` | 4.1881 | 4.5261 |
| `#747474` | 4.1881 | 4.5261 |
| `#757575` | 4.1881 | 4.5261 |
| `#767676` | 4.1359 | 4.5261 |

The default foreground passed the 4.5 to 1 threshold on both surfaces across another 1,024 grayscale and 512 colored combinations. A program can choose its own foreground and background. These checks do not establish accessibility of every program or of a physical screen reader.

### Palette timing

Two Linux x64 processes measured 670 full palette calculations each, ten passes over 67 pages after a warm-up pass. This includes contrast repair and excludes browser, emulator and network work. These observations are from a shared machine.

| Process | Median | p95 | Maximum |
| --- | ---: | ---: | ---: |
| 1 | 0.3481 ms | 3.2577 ms | 7.0122 ms |
| 2 | 0.3472 ms | 3.3387 ms | 9.8766 ms |

### Reproduce terminal color checks

Use the same clean Pi checkout and V, Node and Z3 versions as for [machine recovery](#reproduce-machine-recovery). The comparison runs the V color tests and consumes their output in Ghostty and Chromium.

```sh
npm ci --prefix test/integration --ignore-scripts --no-audit --no-fund
export CHROMIUM_PATH=/usr/bin/chromium
node --disable-warning=ExperimentalWarning scripts/vroom-terminal-colors-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/terminal_palette_test.v
.tools/v/v -cc gcc hashish/internal/canvas/server_test.v
proof=$(mktemp -d)
cp hashish/internal/contracts/terminal_colors.v test/verification/terminal_colors_steps.v "$proof/"
.tools/v/v verify --resource-limit 2000000 "$proof/"*.v
HASHISH_PALETTE_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomterminal/terminal_palette_test.v
```

## Terminal pane and access

The [pane comparison](../../scripts/vroom-terminal-pane-conformance.mjs) runs selected React components, the command scope and the WebAssembly key encoder from Pi `24110871cb139a4a4cfb77fcec32cc6ceb147708`. The [V suite](../../hashish/internal/roomterminal/pane_shell_test.v) uses an in-memory machine and the real V program, viewer, input and display modules. [Chromium](../../test/integration/pi-terminal-pane.tsx) checks the resulting models, events and frames in a network-isolated page. See the [host guide](terminal-tools.md#connect-a-terminal-pane).

| Local check | Result |
| --- | --- |
| React and V | All 14 pane states matched. Cases include loading, denial, restored read or use, missing routes, duplicate names, a failed renderer, an unreachable machine, and known and unknown exits. |
| Live V sessions | Removed queued bytes on withdrawal. Rejected stale paints, input, grants, duplicate machine rows and a different room. Reattached after a program replacement. Preserved the last screen on exit 7. |
| Actions | Tested selection, machine choice, open, restart, close and explicit confirmation. Replacing a row or losing access retires the pending answer. Permission to execute still comes from the host. |
| Keyboard | All 36 cases matched. Ctrl+K and Ctrl+R sent bytes 0B and 12. Ctrl+= reached the page zoom handler. Ghostty consumes Shift for the tested shifted number keys. Literal characters without a physical key code retain their own modifiers. |
| Browser | Checked 29 successive models and four paints. A 375 px viewer panned to EDGE near the end of a 160-column, 46-row display without resizing it. The list kept its width on a failed save. Repeated output preserved focus and row identity. |
| Regression | The combined Linux x64 run passed 61 tests in 11 files, including a real restart against the pinned local Pi environment daemon. The display, UI, color and pane browser comparisons passed with fresh V transcripts. The public shell and embedded canvas tests passed separately. |
| Proofs | V and Z3 proved 130 conditions over [six decisions](../../hashish/internal/contracts/terminal_pane.v) and [nine scenario functions](../../test/verification/terminal_pane_steps.v). Zero disproved, unknown, skipped or cached. The proofs cover decision logic. Browser, emulator and transport behavior have separate tests. |
| Other targets | V type-checked the 11-file set for Linux ARM64, Windows x64 and ARM64, and macOS x64 and ARM64. These results establish type compatibility only. The import boundary check covered 1,287 production V sources. |

Seven repeats of the compiled Linux test measured 1,000 successive two-row updates per run with an unchanged selection. Totals in milliseconds were 190.720, 169.771, 761.232, 118.945, 128.296, 309.444 and 219.774. The median was 190.720 ms per 1,000 updates. The measured section includes snapshot validation, role checks, activity tracking and localized view projection. It excludes the initial load, machine operations, DOM and network. The shared host also ran concurrent builds. No latency guarantee follows from these samples.

Reproduce the focused checks from a checkout with the integration dependencies and local Chromium installed.

```sh
.tools/v/v -cc gcc hashish/internal/roomterminal/pane_shell_test.v
.tools/v/v -cc gcc hashish/terminal_pane_test.v
node --disable-warning=ExperimentalWarning scripts/vroom-terminal-pane-conformance.mjs ../pi --check
```

The [terminal evidence matrix](terminal-tools.md#evidence) now has 30 suites with selected direct comparisons and 11 with corresponding V tests. The earlier 239-case run was on Pi. The new comparison uses host stand-ins for session state, layout primitives and machine I/O, recorded V results for browser callbacks, and a local zoom handler. It measures DOM mutations. React commit counts remain unmeasured. The full deployed host, page history, shared driving and all bundled plugin workflows still need end-to-end evidence. A narrow Chromium viewport supplies no physical VoiceOver or TalkBack result.

## Signed plugin panes

The [pinned comparison](../../scripts/vroom-pane-host-conformance.mjs)
runs Pi's pane band, chip strip, tree helpers, close list and command
lookup in Chromium. It supplies synthetic component properties and
stand-ins for design primitives. The [V replay](../../hashish/internal/roomplugins/pane_layout_test.v)
uses the recorded answers from the pinned revision. The fixture contains
no session or grant identifiers.

| Check | Result |
| --- | --- |
| Projection | 10 layouts matched for tab order, labels, icons, focus, group endings, zoom and mounted or visible bodies. |
| Editing | 24 drop proposals matched. Repeating all 24 against a nested layout produced no edit. The 12 close choices protected the fixed tab. |
| Gestures | 14 swipe cases cover the 60 px threshold, strict horizontal dominance, pointer changes, cancellation, nested layouts and a canvas. |
| Commands | 12 command lookups matched on each of the two layouts. A hosted header cannot invoke a content-only action. |
| Signed page | Five projections from a signed-in loopback client exercise save, phone mode, withdrawal and restoration. A hidden panel is inert. A retired or superseded control cannot dispatch. The signed host also covers component replacement and sign-out during a callback. A separate browser case checks default scope within a nested layout and encodes checkbox and select values. The phone strip fits a 375 px container. |
| Product restart | The saved review survived a SQLite restart. A new mount rejected the previous mount's command. The compiled public host checked a close proposal and retired its projection on teardown. |
| Proof | V and Z3 proved 186 conditions across six [decision functions](../../hashish/internal/contracts/pane_host.v) and seven [scenarios](../../test/verification/pane_host_steps.v). None were skipped, unknown, disproved or cached. |

V 0.5.3 (396bde5) and Z3 4.8.12 were used locally. The Linux x64 run covered 22 product and layout tests, 12 signed page
tests, 12 canvas server tests and a public API test. The signed page
fixture used different saved values for the two panes in the final
replay so removal could be distinguished from a matching value in the
other pane. V also type-checked the product, signed page and canvas
suites for Linux ARM64 and both AMD64 and ARM64 on Windows and macOS.

Eleven Linux x64 samples of 10,000 in-memory tab decisions took a
median of 10.680 ms per batch, with a range of 1.514 to 34.119 ms
during concurrent builds. Each decision requested activation in an
existing three-tab layout. This measurement excludes I/O, persistence,
painting and network latency.

Run the [mounted page](../../hashish/testing/page_panes_test.v) and
[product transaction](../../hashish/internal/roomplugins/page_forms_test.v)
tests with the repository's V compiler.

```sh
.tools/v/v -cc gcc hashish/internal/roomplugins/pane_layout_test.v
.tools/v/v -cc gcc hashish/internal/roomplugins/page_forms_test.v
.tools/v/v -cc gcc hashish/testing/page_panes_test.v
.tools/v/v -cc gcc hashish/plugin_panes_test.v
.tools/v/v -cc gcc hashish/internal/canvas/server_test.v
```

With the pinned Pi checkout and the integration dependencies installed,
run the browser replay with

```sh
node scripts/vroom-pane-host-conformance.mjs "$PI" --check
```

The [host contract](plugin-testing.md#mount-a-group-of-plugin-panes)
keeps layout edits under the caller's authority. These tests cover
selected Pi behavior. Full plugin composition, other adapters, deployed
hosts, native platform checks and real phone screen readers still require
separate evidence. The proof covers V decisions only. It excludes DOM
events, external callbacks, serialization, transactions and I/O.
## MCP file recovery

The [comparison](../../scripts/vroom-mcp-files-conformance.mjs) ran
all 17 synchronous Pi file-config tests against the pinned TypeScript
parser. The V tests compare the shared subset using a separate set of
34 selections. Pi's switch and report hooks run against in-memory
document and subscription stand-ins. The process tests below run Vroom
directly with a local worker.

| Check | Linux x64 result |
| --- | --- |
| Machine and project files | 34 V selections matched Pi, including disabled entries, project overrides, namespace collisions and malformed data. Five partial writes and the initial switch values matched. |
| Policy storage | Two handles saw the same lock across reopen. An outdated writer and changes without the correct grant failed. Rolled-back writes left the previous revision intact and sent no notification. |
| Status | Five role pairs and 12 report states matched. A second worker cannot keep a departed worker's report visible. Reset, reissue and access withdrawal were exercised. |
| Worker supervision | The parent observed 14 checkpoints and five distinct child starts. No child remained after withdrawal, disabled reload, lost Work, obsolete read, denied access, failed invocation, cancellation or close. |
| Authorization | A new launch required an approved registration and current server grant. Tool permissions were checked independently. An unauthorized endpoint, credential override or change to the command was refused. |
| Proofs | V 0.5.3 (396bde5) and Z3 4.8.12 proved 101 conditions across eight [decisions](../../hashish/internal/contracts/mcp_files.v) and nine [scenarios](../../test/verification/mcp_file_steps.v). No unknown, disproved, cached or skipped conditions. |

The two V suites covered 12 policy and catalog tests and 12 client and
report tests. Four Node integration tests passed, including the isolated
operating system keyring and loopback HTTP checks. The [process probe](../../test/integration/mcp_catalog/files.v)
waits for the worker to acknowledge receipt of a stalled request before
committing a lock. The parent checks that the child is gone at the
next checkpoint. No interrupted call was automatically reissued.

With 10 warmups and 100 samples per transport the existing managed
peer benchmark measured the following end-to-end call times, in ms.

| Local transport | Median | p95 | p99 |
| --- | ---: | ---: | ---: |
| Private pipes | 4.36 | 8.57 | 10.87 |
| Loopback HTTP with isolated keyring | 61.81 | 147.99 | 256.66 |

These are local samples under build load. They measure the managed
peer path separately from the file-backed lifecycle. V type checks
covered Linux ARM64 and both AMD64 and ARM64 on macOS and Windows.
Native results on those targets require hosted or device execution.

### Reproduce the checks

Use the pinned Pi checkout and the repository compiler. Stage the two proof inputs together so V resolves the shared contracts module.
The HTTP fixture requires the isolated test keyring described in [native MCP connections](#native-mcp-connections).

```sh
node scripts/vroom-mcp-files-conformance.mjs "$PI" --check
.tools/v/v -cc gcc hashish/internal/durable/mcp_file_policy_test.v
.tools/v/v -cc gcc hashish/internal/durable/mcp_catalog_test.v
.tools/v/v -cc gcc hashish/internal/mcpclient/file_session_test.v
.tools/v/v -cc gcc hashish/internal/mcpclient/peers_test.v
proof_dir=$(mktemp -d)
cp hashish/internal/contracts/mcp_files.v test/verification/mcp_file_steps.v "$proof_dir/"
.tools/v/v verify --resource-limit 2000000 "$proof_dir"/*.v
mkdir -p bin
.tools/v/v -cc gcc -o bin/mcp-catalog test/integration/mcp_catalog
.tools/v/v -cc gcc -o bin/mcp-stdio test/integration/mcp_stdio
node --test test/integration/mcp-catalog.mjs
HASHISH_TEST_KEYSTORE=1 node --test test/integration/mcp-peers.mjs
```

The [V host API](mcp-catalog.md#recover-mcp-file-sessions) expects a
trusted location generation, input reader, reviewed registrations and
live grant callbacks. Automatic filesystem watching, full Pi worker
composition, raw program arguments, environment expansion, settings UI,
and complete remote sign-in and reporting flows remain outside these
checks. Only the decision functions and scenarios were formally proved.
SQLite, process supervision, IPC and live host callbacks were exercised
by tests.

## MCP workspace verification

The [pinned comparison](../../scripts/vroom-mcp-workspace-conformance.mjs)
ran two Pi agent tests, the server key test and five of nine sign-in
tests. The sign-in callbacks ran with Pi's store and credential code
and local document, vault, access and exchange adapters. The [fixture](../../hashish/internal/durable/testdata/pi-mcp-workspace.json)
records the scripts, role combinations, key examples and cleanup results.
The V host uses its own OS keystore. The two implementations have
different storage layouts.

| Check | Linux x64 result |
| --- | --- |
| Authority | All 20 role, actor and lock combinations matched. The five Pi scripts ran through Chord with generated record IDs substituted. The V host rejects an unauthorized submission with a generic refusal. Only the read can replay after interruption. |
| Signed settings | Creating an override and saving each switch passed. Stale revisions, revoked edits, foreign principals and locked writes failed. A fresh edit succeeded after a refusal. These assertions run at the signed V page boundary. |
| Server identity | Six Pi server keys matched. Invalid addresses, another workspace's login and a different loopback machine could not acquire the original session. |
| Credential recovery | With a disposable Linux keyring the tests covered an interrupted first save, failed replacement, revoked permission, recovery of the selected slot, stale exchange, corrupt selector and logout. |
| HTTP recovery | Five processes opened the same store in sequence. A 401 rotated once. A nested renewal did not take over. A second tool call required a new listing and explicit invocation. Refusal cleared the grant. Sign-out persisted across the next launch. |
| Formal checks | V 0.5.3 (396bde5) and Z3 4.8.12 proved 121 conditions across eight [decisions](../../hashish/internal/contracts/mcp_workspace.v) and ten [scenarios](../../test/verification/mcp_workspace_steps.v). None were skipped, unknown, disproved or cached. |

The regression run passed 56 V tests across 12 files. The durable,
client and plugin suites grouped tests by module (23, 14 and 14).
Four vault tests and the signed host test ran separately. Five Node
integration tests passed. Static compiler checks for the host, workspace
and login covered Linux arm64 and both amd64 and arm64 for Windows and
macOS. Native execution here covered Linux amd64.

The loopback fixture counted all requests, including initialization and
discovery. It separately counted tool calls. A failed tool call counts
once. No automatic replay followed the 401.

| Process | HTTP requests | Tool calls |
| --- | ---: | ---: |
| First sign-in | 0 | 0 |
| Rotation and explicit second call | 11 | 2 |
| Refused renewal | 5 | 1 |
| Sign-in and sign-out | 0 | 0 |
| Reopen after sign-out | 0 | 0 |

Separate [catalog probes](../../test/integration/mcp_catalog/peers.v)
timed one approved echo per sample after ten warmups. The 100 measured
calls per transport ran on a shared Linux host during compilation.
The HTTP sample includes local system credential access. These timings
exclude sign-in, discovery and startup.

| Transport | p50 ms | p95 ms | p99 ms |
| --- | ---: | ---: | ---: |
| Standard I/O | 8.30 | 16.40 | 29.21 |
| Loopback HTTP | 58.50 | 209.52 | 479.54 |

To reproduce, set `PI` to the pinned checkout and use an isolated
account with a disposable keyring as described under
[native MCP connections](#native-mcp-connections).

```sh
node scripts/vroom-mcp-workspace-conformance.mjs "$PI" --check
node scripts/vroom-inventory.mjs "$PI" --check
proof_dir=$(mktemp -d)
cp hashish/internal/contracts/mcp_workspace.v test/verification/mcp_workspace_steps.v "$proof_dir/"
.tools/v/v verify --resource-limit 2000000 "$proof_dir"/*.v
for file in hashish/internal/durable/{mcp_workspace,mcp_file_policy,mcp_catalog,code_session}_test.v \
            hashish/internal/mcpclient/{file_login,file_session,peers}_test.v \
            hashish/internal/roomplugins/{page_forms,product_page,pane_layout}_test.v \
            hashish/mcp_settings_test.v
do
  .tools/v/v -cc gcc "$file" || exit 1
done
HASHISH_TEST_KEYSTORE=1 .tools/v/v -cc gcc hashish/internal/keystore/keystore_test.v
mkdir -p bin
.tools/v/v -cc gcc -o bin/mcp-catalog test/integration/mcp_catalog
.tools/v/v -cc gcc -o bin/mcp-stdio test/integration/mcp_stdio
node --test test/integration/mcp-catalog.mjs
HASHISH_TEST_KEYSTORE=1 node --test test/integration/mcp-peers.mjs
```

The [host contract](mcp-catalog.md#workspace-settings) requires trusted
ancestry, machine grants and exchange callbacks. Live OAuth discovery
and registration, challenge history, the full sign-in sheet and browser
focus behavior, cross-process invalidation and complete plugin host
composition still need checks. The proofs cover the decision functions
and scenarios. The keyring, SQLite, UI and network use executable tests.

## MCP OAuth verification

The [pinned comparison](../../scripts/vroom-mcp-oauth-conformance.mjs)
runs four original Pi file sign-in test bodies. The earlier
[workspace comparison](../../scripts/vroom-mcp-workspace-conformance.mjs)
runs the other five. Together they exercise all nine callbacks in
`file-sign-in.test.ts`. The reference adapters use in-memory documents,
a test vault and a local browser handoff. The V client runs in separate
processes with a real, disposable Linux system keyring.

### Sign-in and recovery

The [V client](../../test/integration/mcp_catalog/oauth.v) opened a
workspace, discovered a provider, registered a public client and used
S256 PKCE. Pi's original HTTP server checked the redirect URI and
verifier. The test parent followed the authorization URL to its redirect
and submitted the response to the V return registry. No live identity
provider, hosted HTTPS callback or physical browser participated.

| Pi test server | Registration requests | Accepted | Code exchanges | Successful refreshes |
| --- | ---: | ---: | ---: | ---: |
| Standard discovery, cancellation, grant changes and restart | 7 | 7 | 1 | 1 |
| Alternate metadata path and pasted return | 1 | 1 | 1 | 0 |
| HTTPS registration refused, explicit local return selected | 2 | 1 | 1 | 0 |

The 20 processes in these three runs shared the authenticated product
directory and disposable vault. A viewer could not register. Six
attempts ended before code exchange through cancellation, signal closure,
a changed machine grant, a superseding sign-out, a wrong issuer or user
denial. After a successful exchange, a new process called the echo tool.
A later 401 rotated the credential without retrying the failed operation.
The next process could invoke the tool. A refused refresh made the
following process require sign-in again.

The [fixture](../../hashish/internal/mcpclient/testdata/pi-mcp-oauth.json)
records Pi's machine requests. V matched all three ordered sequences for
resource metadata, issuer metadata, registration and token requests.
V first sends a credential-free GET to the reviewed MCP resource to
read its challenge. That probe, the browser request and subsequent MCP
calls are outside the OAuth sequence comparison.

### Failure handling and proofs

- Six challenge examples matched Pi. With 65 server keys, the oldest
  entry was evicted. Replacing a key moved it to the end.
- The [failure harness](../../test/integration/mcp-oauth.mjs) used
  another 22 processes. Fifteen malformed or refused sign-in cases
  ended at the expected hop. A second listener received zero requests.
  Tests covered an outage, an ambiguous error, a successful refresh
  without a replacement refresh token, definitive refusal and reopen.
- The auth and MCP client suites passed 34 V tests in seven files.
  The return tests include 59 operations from ten pinned Pi tests.
  Seven Node integration tests passed across the catalog, peer and
  pinned provider runs.
- V 0.5.3 (396bde5) and Z3 4.8.12 proved 68 conditions across seven
  [decisions](../../hashish/internal/contracts/mcp_oauth.v) and eight
  [scenarios](../../test/verification/mcp_oauth_steps.v). No unknown,
  disproved, skipped or cached conditions. The proofs cover choices
  given validated inputs. Parsing, networking, callback delivery and
  keyring behavior use executable tests.

The [catalog benchmark](../../test/integration/mcp_catalog/peers.v)
ran on shared Linux amd64 with ten warmups and 100 measured echo calls
per transport. These calls use the existing connection and exclude
sign-in. A separate, single process observation for authorization,
exchange, a listing and a tool call was 1.11 seconds, including startup.

| Transport | p50 ms | p95 ms | p99 ms |
| --- | ---: | ---: | ---: |
| Standard I/O | 4.89 | 9.04 | 9.31 |
| Loopback HTTP | 20.35 | 35.51 | 45.07 |

### Repeat the checks

Use the pinned Pi tree, Node 24 and an isolated keyring as described
under [native MCP connections](#native-mcp-connections). Passing both
environment variables on the final command enables the V process test
with Pi's original provider. Without them, that script runs the four
reference callbacks and checks the recorded fixture.

```sh
proof_dir=$(mktemp -d)
cp hashish/internal/contracts/mcp_oauth.v test/verification/mcp_oauth_steps.v "$proof_dir/"
.tools/v/v verify --resource-limit 2000000 "$proof_dir"/*.v
for file in hashish/internal/auth/{oauth_returns,oauth_redirect,oauth_https}_test.v \
            hashish/internal/mcpclient/{oauth,file_login,file_session,peers}_test.v
do
  .tools/v/v -cc gcc "$file" || exit 1
done
mkdir -p bin
.tools/v/v -cc gcc -o bin/mcp-catalog test/integration/mcp_catalog
.tools/v/v -cc gcc -o bin/mcp-stdio test/integration/mcp_stdio
node --test test/integration/mcp-catalog.mjs
HASHISH_TEST_KEYSTORE=1 node --test test/integration/mcp-peers.mjs
node scripts/vroom-mcp-workspace-conformance.mjs "$PI" --check
HASHISH_MCP_FIXTURE="$PWD/bin/mcp-catalog" HASHISH_TEST_KEYSTORE=1 \
  node scripts/vroom-mcp-oauth-conformance.mjs "$PI" --check
```

The [native client](mcp-catalog.md#authorize-an-mcp-file-server)
supports reviewed public clients, quoted Bearer challenges and an
explicit machine grant. Remote machine routing, full sign-in sheets,
live provider behavior, other client authentication methods and complete
plugin composition still need separate checks. Native execution in this
run covered Linux amd64.

## MCP sign-in requests

The [comparison](../../scripts/vroom-mcp-sign-in-conformance.mjs) executes
the pinned Pi tool and its reconnect effect with explicit host stand-ins.
The [fixture](../../hashish/internal/mcpclient/testdata/pi-mcp-sign-in.json)
records 25 effect transitions and eight agent calls. The six Pi form tests
supply behavioral cases. The browser exercise runs V's form in Chromium
and uses Pi’s test provider. It does not mount the React application.

| Check | Evidence |
| --- | --- |
| Request and inbox | An agent can ask only for an unsourced challenge. First connection waits are bounded. Inherited and separately held servers preserve the right workspace. The electorate freezes at creation. Current editor access is checked again at reply. |
| Connection | The original challenge and a connecting status keep the attempt. A different challenge, address, credential or grant cancels it. A failure leaves the request open. Restored connectivity offers Done. |
| Browser | A private page posts a single-use ticket. Chromium needs a same-origin referrer policy on the form to preserve the Origin header. The outgoing redirect and callback suppress referrers. Code and ticket values are excluded from logs. |
| Recovery | Delayed status, failed reconnect, failed reply, repeated callback, stale POST, managed source, already connected and lost access exercise separate branches. Only a confirmed connection can send an automatic acknowledgement. |
| Proof | V and Z3 proved 46 conditions across [seven decisions](../../hashish/internal/contracts/mcp_sign_in.v) and [eight scenarios](../../test/verification/mcp_sign_in_steps.v). Zero disproved, unknown, skipped or cached. |

Linux amd64 passed 73 V tests in three groups with V 0.5.3
(`396bde5`). The request host passed 35, the MCP client 23 and auth 15.
The general requests replay included 489 steps and 25 refusals.
The compiler also accepted the integration target and both focused
test files on Linux ARM64, Windows x64 and ARM64, and macOS x64 and
ARM64. These 15 checks used `v -check`. Only Linux amd64 ran natively.

All eight Node integration tests passed on Linux. Chromium 156 ran nine
browser scenarios with five OAuth exchanges. The app's cookie and referrer
were absent at the provider and callback. The 1,120 px desktop and 360 px
touch sign-ins took 6,846 ms and 5,500 ms respectively on this shared
runner. These single observations include fixture startup, the keyring,
page navigation, MCP discovery, an echo call, settlement and replay
checks. They cannot establish a production latency percentile.

The proof covers the pure predicates. Browser events, callback timing,
credential service behavior, live grants and SQLite or Chord writes
require executable tests. The engine imports the product context
under an explicit alias so that V's standard context package and
the full public harness compile together.

### Reproduce the checks

Use the pinned Pi checkout, the repository V toolchain and Node 24.
The optional browser run below requires Linux with a private D-Bus
session, GNOME Keyring and Chromium. It creates synthetic users under
temporary roots. Do not point the fixture at an existing user profile.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-mcp-sign-in-conformance.mjs ../pi --check
proof_dir="$(mktemp -d)"
cp hashish/internal/contracts/mcp_sign_in.v test/verification/mcp_sign_in_steps.v "$proof_dir/"
.tools/v/v verify --resource-limit 2000000 "$proof_dir"/*.v
.tools/v/v -cc gcc hashish/internal/mcpclient/sign_in_form_test.v
.tools/v/v -cc gcc hashish/testing/mcp_sign_in_test.v
npm ci --prefix test/integration --ignore-scripts --no-audit --no-fund
mkdir -p bin
.tools/v/v -cc gcc -o bin/mcp-catalog test/integration/mcp_catalog
HASHISH_MCP_FIXTURE="$PWD/bin/mcp-catalog" HASHISH_TEST_KEYSTORE=1 \
  CHROMIUM_PATH="$(command -v chromium)" node --disable-warning=ExperimentalWarning \
  scripts/vroom-mcp-sign-in-conformance.mjs ../pi --check
```

The [host guide](mcp-catalog.md#respond-to-an-mcp-sign-in-request) describes
the adapter boundary. The mounted test uses a synthetic signed identity
and controlled failure injection. A live identity provider, remote
machine routing, the full conversation and settings surfaces, and native
phone screen readers remain outside this evidence.

## MCP server settings

The [comparison](../../scripts/vroom-mcp-settings-conformance.mjs) ran seven of Pi’s original command and transport tests against the pinned code. It also ran the make-state calculation and the save callback with local stand-ins for React and the server. The [V tests](../../hashish/internal/mcpclient/server_settings_test.v) reproduced 12 command lines, 19 draft checks, 12 suggested names, four make states and ten save sequences. The upstream browser and store suites supplied cases for independent tests. Their full runtimes were outside this comparison.

Two editors shared a SQLite row. An untouched address followed the other editor’s change at save time. A conflicting address and an invalid address submitted with Enter each blocked both writes. A refused local connection kept the new alias and the old connection. Retry committed just the pending connection. Replacing a route and then restoring it left the earlier catalog unusable. Revocation at the commit check rolled back the write. A missing, ambiguous or unapproved choice could not supply a new destination or executable.

The [Chromium test](../../test/integration/mcp-settings.mjs) ran twice on Linux x64 at 1160 × 950 and 390 × 844 CSS pixels. It covered status, tools, escaped descriptions, connection callbacks, concurrent edits, viewer and inherited access, file ownership, a managed account, touch selection and recovery. A fresh V process used the saved alias to call a real pinned stdio worker. Removing Work blocked a second call. The settings page uses synthetic account and connection-status callbacks. See [sign-in requests](#mcp-sign-in-requests) for separate provider and keyring tests.

Each run timed 26 requests from writing the loopback bridge’s input to receiving the V response. Median latency was 13.605 ms and 26.313 ms. The 95th percentiles were 47.011 ms and 107.776 ms. These samples include the local process pipe and exclude navigation, layout and worker startup. Concurrent builds shared this machine. The samples are observations, with too few requests for a latency target.

V and Z3 proved 77 conditions across eight [decisions](../../hashish/internal/contracts/mcp_settings.v) and eight [scenarios](../../test/verification/mcp_settings_steps.v). None were disproved, unknown, skipped or cached. These cover field permissions, login visibility, conflicts, ordering, registration, live selection and ticket checks. The database, parser, callback implementation and browser are covered by executable tests. The focused Linux run passed 27 MCP client and 23 durable tests. Six existing catalog and peer integrations passed, including loopback HTTP with an isolated keyring.

The combined MCP target type-checked on Linux Arm64, Windows x64 and Arm64, and macOS x64 and Arm64. A separate worker build exposed a V import collision. A channel parameter could implicitly import `sync` over the public function with the same name. The explicit anonymous runtime import keeps that API callable. The worker host then type-checked on Linux Arm64, Windows x64 and macOS Arm64. The [prior Arm64 job](https://github.com/HashWarlock/hashish/actions/runs/52922843560/job/163846850280) failed in the worker-version step. Its annotation reported exit code 1. The full log was unavailable, so the hosted cause is unconfirmed.

The page refreshes values on navigation and submission. Live updates while idle, per-row React rendering costs, deployment into every product page, production account adapters, physical mobile accessibility and native execution on the other platforms remain unverified. The command parser matches the tested inputs. Launch remains limited to a reviewed installed worker with a pinned digest. The editor does not provide general-purpose command execution.

### Repeat the settings checks

Use the pinned Pi checkout, the repository V compiler and Z3. Install the integration suite’s Playwright dependency and Chromium. The following commands assume the repository root, `PI_ROOT` pointing to the checkout, and `CHROMIUM_PATH` pointing to the local browser if Playwright did not install it.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-mcp-settings-conformance.mjs "$PI_ROOT" --check
.tools/v/v -cc gcc hashish/internal/mcpclient/server_settings_test.v
proof_dir="$(mktemp -d)"
cp hashish/internal/contracts/mcp_settings.v test/verification/mcp_settings_steps.v "$proof_dir/"
.tools/v/v verify --resource-limit 2000000 "$proof_dir"/*.v
mkdir -p bin
.tools/v/v -cc gcc -o bin/mcp-catalog test/integration/mcp_catalog
.tools/v/v -cc gcc -o bin/mcp-stdio test/integration/mcp_stdio
node --test --test-reporter=spec test/integration/mcp-settings.mjs
.tools/v/v -check test/integration/base_host
.tools/v/v -cc gcc -o bin/base-host test/integration/base_host
.tools/v/v -cc gcc -o bin/base-v1 test/integration/base_fixture
.tools/v/v -cc gcc -d next_plugin -o bin/base-v2 test/integration/base_fixture
node test/integration/plugin-base.mjs
```

## MCP transport policy

The [generator](../../scripts/vroom-mcp-policy-conformance.mjs) ran six original Pi queue tests, including release of the cancelled caller, and obtained 20 expected results from the pinned MCP store. It used Pi’s transport comparison, fact calculation and sign-in check. The host, file generation, policy verdict, identity and document transaction were test adapters. The 13 cited cases in Pi’s policy suite specify the behaviors to compare. This exercise did not run that entire suite inside the Pi application.

The [V comparisons](../../hashish/internal/mcpclient/route_policy_test.v) matched all 20 outcomes. They check the route, life, revision changes, sign-in eligibility and credential continuity. The recovery tests also compare an unchanged server with changes interrupted before and after commit. The [SQLite tests](../../hashish/internal/durable/mcp_settings_test.v) migrated a six-column selection without changing a second workspace, refused a corrupt row and rejected stale settlement and credential writes.

The [Linux interruption run](../../test/integration/mcp-policy.mjs) used the pinned HTTP server twice on separate loopback ports, temporary product storage and one isolated Secret Service per run. A fresh V process performed each operation. Both runs passed.

| Boundary | Observed result |
| --- | --- |
| Stop after prepare | No connection until the host explicitly activated the pending life. |
| Stop after marking a change | The selection stayed closed until recovery selected the original address. Repeating recovery kept its revision. |
| Stop after committing a change | Recovery selected the new address and required a new sign-in. |
| Revoke permission during discovery | The stale tool list did not reach the caller. A denied sign-in could not replace the selection. Restoring permission allowed a new catalog. |
| Move during discovery | A fresh catalog at B worked before A replied. The late A response supplied no tools. Returning to A required sign-in. |
| Inspect the two peers and product store | Each peer received only its own credential. The settings database contained neither bearer nor either address. A second principal could not reuse the first sign-in. |

Each run used 33 processes. The timing interval starts before process creation and ends on exit. It includes startup, local storage and any vault and loopback operations. Three killed processes and two deliberately stalled listings are excluded. Nearest-rank p99 is the slowest sample here. Concurrent compilation and verification on this host affected the measurements. These are small mixed workloads.

| Linux x64 | Timed processes | Median | p95 | p99 | Initializations A / B |
| --- | ---: | ---: | ---: | ---: | ---: |
| First passing run | 28 | 273.10 ms | 1,439.96 ms | 2,376.77 ms | 7 / 2 |
| New ports and credentials | 28 | 188.38 ms | 1,965.09 ms | 2,935.80 ms | 7 / 2 |

V and Z3 proved 102 conditions across ten [decisions](../../hashish/internal/contracts/mcp_route.v) and ten [scenarios](../../test/verification/mcp_route_steps.v). None were disproved, unknown, skipped or cached. These checks cover the state transitions and guards. SQLite, scheduling, keystore behavior and network effects require executable tests. All 31 client and 25 durable tests in the selected groups passed, as did six catalog and peer integration tests and the desktop and phone-size Chromium settings exercise. The integration target passed static checks for Linux Arm64, macOS x64 and Arm64, and Windows x64 and Arm64. Native execution here was Linux x64. Live provider deployments, physical devices and cleanup of abandoned OS credential records remain outside this comparison.

To reproduce the focused checks, use Node 24, the pinned Pi checkout, the repository V compiler, Z3, GCC and SQLite. The Linux exercise requires a private D-Bus session, GNOME Keyring and Secret Service libraries. See [host responsibilities](mcp-catalog.md#recover-an-mcp-route).

```sh
proof_dir="$(mktemp -d)"
cp hashish/internal/contracts/mcp_route.v test/verification/mcp_route_steps.v "$proof_dir/"
.tools/v/v verify --resource-limit 2000000 "$proof_dir"/*.v
.tools/v/v -cc gcc hashish/internal/mcpclient/route_policy_test.v
.tools/v/v -cc gcc hashish/internal/durable/mcp_settings_test.v
.tools/v/v -cc gcc -o "$proof_dir/mcp-catalog" test/integration/mcp_catalog
HASHISH_ROUTE_FIXTURE="$proof_dir/mcp-catalog" HASHISH_TEST_KEYSTORE=1 \
  node --disable-warning=ExperimentalWarning scripts/vroom-mcp-policy-conformance.mjs ../pi --check
```

## MCP managed sign-in

A server created by a plugin follows its account provider across restarts. [The managed sign-in checks](../../scripts/vroom-mcp-source-conformance.mjs) run three pinned Pi tests and compare seven creation requests and ten provider changes with V. These cover a different caller, a missing provider, the wrong address, a blocked move, a restored workspace and a policy change while disconnected. A failed deletion notice keeps the server closed until a retry. See [host responsibilities](mcp-catalog.md#manage-a-server-through-an-account-provider).

[Connection diagnostics](../../scripts/vroom-mcp-messages-conformance.mjs) run seven pinned Pi tests with isolated dependencies. V matches 83 catalog keys and their parameter counts, five transport comparisons, three status comparisons and 38 failure classifications. Vroom uses its own wording. The settings test in Chromium displayed the reason for a refused connection and withheld unrecognized provider text. The test covers desktop and phone widths, two editors, a cold restart and Work revocation.

Each Linux x64 run used two loopback peers, synthetic accounts and a new OS keyring. Killing a writer after the vault write left the previous credential usable. Recovery erased the interrupted write. Signing out and replacing the server address each invalidated a delayed tool list. The peers checked every bearer they received. Removal succeeded after a failed notification and a restart.

| Build | Processes | Timed | Median | p95 | p99 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Before the settings message change | 45 | 42 | 120.43 ms | 579.22 ms | 983.34 ms |
| Final build with new ports and credentials | 45 | 42 | 118.28 ms | 950.88 ms | 1,337.52 ms |

The times include startup, local storage, any vault and loopback operations, and process exit. Each sample set excludes one killed writer and two deliberately stalled listings. Nearest-rank p99 is the slowest timed process. Competing builds and proofs affected these small samples. The final build also passed the 33-process route test with three crashes and two stalled listings, six catalog and peer integration tests, 37 V client tests and 28 V storage tests.

V and Z3 proved 187 conditions across eight decisions and ten scenarios for [provider changes](../../hashish/internal/contracts/mcp_source.v) and [failure classification](../../hashish/internal/contracts/mcp_failure.v). Those results are included in the 905 conditions across 142 MCP functions. Both runs had zero unknown, disproved, skipped or cached results. These proofs cover the V decisions. The integration tests exercise the database, keystore, process and network effects separately.

The catalog target passed static checks for Linux Arm64, macOS x64 and Arm64, and Windows x64 and Arm64. Native execution here was Linux x64. The test host supplies authenticated identity, provider versions, policy and change signals. Live account providers, physical mobile screen readers and legacy keys created before slot tracking remain outside these checks.

Use Node 24, the pinned Pi Git tree at `../pi`, the repository V compiler, Z3, GCC and SQLite. The Linux run needs D-Bus, GNOME Keyring and the Secret Service libraries. The two reference scripts can also run without the Linux fixtures.

```sh
proof_dir="$(mktemp -d)"
cp hashish/internal/contracts/mcp*.v test/verification/mcp*.v "$proof_dir/"
.tools/v/v verify --resource-limit 2000000 "$proof_dir"/*.v
.tools/v/v -cc gcc hashish/internal/mcpclient/managed_source_test.v
.tools/v/v -cc gcc hashish/internal/mcpclient/messages_test.v
.tools/v/v -cc gcc hashish/internal/durable/mcp_slots_test.v
node --disable-warning=ExperimentalWarning scripts/vroom-mcp-messages-conformance.mjs ../pi --check
.tools/v/v -cc gcc -o "$proof_dir/mcp-catalog" test/integration/mcp_catalog
HASHISH_SOURCE_FIXTURE="$proof_dir/mcp-catalog" HASHISH_TEST_KEYSTORE=1 \
  node --disable-warning=ExperimentalWarning scripts/vroom-mcp-source-conformance.mjs ../pi --check
```

## MCP device configuration

The [comparison](../../scripts/vroom-mcp-keeper-conformance.mjs) runs the six pinned Pi file parser tests with small schema adapters. It records 51 entries and exercises the Pi keeper against a synthetic device and sign-in writer. For each entry the [V tests](../../hashish/internal/mcpclient/kept_files_test.v) compare the disposition, transport, arguments, folder and unapplied fields. For eight placement attempts they compare readiness, refusal, disabled or accepted state. Four accepted entries each generated one successful update and one missing-document failure in the reference host.

The [V host](../../test/integration/mcp_catalog/keeper.v) and [restart test](../../test/integration/mcp-keeper.mjs) exercise selected scenarios from Pi's server and file ownership tests. Only the parser tests run as original callbacks. This exercise uses two pre-registered loopback peers with synthetic accounts and an isolated OS keyring. The product host supplies the generation, the authenticated role and device readiness. File observation, path placement, administrator declarations, and integrating the full plugin host remain separate work. See [device configuration](mcp-catalog.md#keep-device-servers-in-sync).

A canceled first creation uncovered a storage failure. The transaction rolled back the table creation but left a SQLite file. A later inspection rejected the file and prevented a retry. [The store](../../hashish/internal/durable/mcp_settings.v) treats only an empty schema with version zero as uninitialized. A database whose table has been dropped must still fail closed.

V and Z3 proved 85 conditions across five [decisions](../../hashish/internal/contracts/mcp_keeper.v) and six [sequences](../../test/verification/mcp_keeper_steps.v). The combined verification covered 990 conditions across 153 MCP functions, including those 85. Both runs had zero unknown, skipped, disproved or cached results. The proof covers layer precedence, placement, authority and server lifecycle decisions. Database, keyring and network effects require the separate native tests.

Both Linux x64 runs on the corrected build covered 13 file generations. The administrator first overrode the local registration, then supplied malformed and refused replacements. A late tool list from the first server could not replace the second server's list. Returning to the original address required a fresh sign-in. Disabling the entry removed it and re-adding it created a new life. Each peer received only its own credential.

| Linux x64 | Processes | Timed | Median | p95 | p99 |
| --- | ---: | ---: | ---: | ---: | ---: |
| First run | 34 | 33 | 145.76 ms | 911.16 ms | 1,099.28 ms |
| Fresh ports and keyring | 34 | 33 | 167.91 ms | 1,005.19 ms | 1,085.48 ms |

Each interval includes process startup, any SQLite, vault or loopback work and process exit. One intentionally delayed listing per run was excluded. The nearest-rank p99 is the maximum of 33 mixed samples. Other tests and proofs ran concurrently. All 41 client and 29 persistence tests in the selected groups passed. The catalog integration target passed static checks on Linux Arm64, Windows x64 and Arm64 and macOS x64 and Arm64.

Use the [managed sign-in prerequisites](#mcp-managed-sign-in) with a trusted pinned Pi checkout. The native exercise reads and writes synthetic files only in a private test directory. To run the upstream file comparisons alone, omit the two fixture environment variables.

```sh
proof_dir="$(mktemp -d)"
cp hashish/internal/contracts/mcp_keeper.v test/verification/mcp_keeper_steps.v "$proof_dir/"
.tools/v/v verify --resource-limit 2000000 "$proof_dir"/*.v
.tools/v/v -cc gcc hashish/internal/durable/mcp_settings_test.v
.tools/v/v -cc gcc hashish/internal/mcpclient/kept_files_test.v
.tools/v/v -cc gcc -o "$proof_dir/mcp-catalog" test/integration/mcp_catalog
HASHISH_KEPT_FIXTURE="$proof_dir/mcp-catalog" HASHISH_TEST_KEYSTORE=1 \
  node --disable-warning=ExperimentalWarning --test-reporter=spec scripts/vroom-mcp-keeper-conformance.mjs ../pi --check
```


## MCP worker lifetime

The [comparison](../../scripts/vroom-mcp-lifetime-conformance.mjs) executes
the direct case from Pi’s pinned `file-kill.test.ts` against a controlled
process observer. It checks that a surviving child and a reused process
identity both fail Pi’s assertions. The [V integration test](../../test/integration/mcp-lifetime.test.mjs)
makes real MCP calls and measures process lifetime independently of Vroom.

| Operation | Linux x64 observation |
|---|---|
| Call an approved local server | The server and its child run in the supervisor’s group. |
| Kill the host without cleanup | The server, child and supervisor disappear. A separate workspace keeps its original pair. |
| Reopen the product file policy | The new server answers an echo request. It and its child have new process IDs. |
| Lose the supervisor link | A poll fails closed. The other server remains available. |
| Compete for a shared action | One of eight callers obtains the gate. A later call succeeds after release. |

Eight Linux runs included 24 hard host exits. Every run preserved the other
workspace through the first two exits and removed its tree on the third.
The median observed cleanup time was 58.64 ms. The 95th percentile was
137.04 ms by nearest rank and the maximum was 197.61 ms. Measurements run
from the kill request until no group members remain, including scheduling
and the observer’s 10 ms polling interval on a shared build machine.

The group supervisor precedes the server. Its ready signal has a five-second
deadline. The parent resolves the executable digest after acknowledgement
and guards group cleanup with a child status check that preserves the PID.
Windows uses a job with termination on last handle close. Processes that
leave a POSIX group and remote services lie outside that group’s lifetime.
Vroom does not run a Pi daemon for this comparison.

The V compiler used for these checks returns false from
`sync.Mutex.try_lock()` on Windows unless compiled with `-d windows_7`.
[Atomic admission](../../hashish/internal/mcpclient/try_gate.v) lets the
first request proceed under default flags and refuses reentrant requests
without waiting. OAuth renewal, sign-in forms, settings edits and recovery
rounds share this pattern. The workspace and OAuth probes exercise rotation,
a provider outage, refusal and explicit reconnection across processes.

The 27 guard conditions cover four decisions and six verification scenarios.
The combined MCP run includes those checks and proved 1,017 conditions
across 163 functions with no unknown, skipped, disproved or cached results.
Native process creation, signals, credential storage and atomic operations
need runtime tests. Cross-target compiler checks cover Windows and macOS on
x64 and Arm64 plus Linux Arm64. They do not establish native execution.

The transcript preference test now waits for the fallback preview frame.
Three desktop and three phone-layout runs in Chromium confirmed that the
private draft survives an unsupported preference version. These runs use
browser layouts. Physical phone screen-reader checks remain open.

### Repeat the lifetime checks

Run from the Hashish root with a trusted Pi checkout, Node 24, V and Z3.
Use the system compiler for your platform. In Linux containers use a
reaping init so orphaned test children release their process IDs.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-mcp-lifetime-conformance.mjs ../pi --check
v hashish/internal/nativeprocess/room_process_test.v
v hashish/internal/mcpclient/try_gate_test.v
mkdir -p bin
v -o bin/mcp-catalog test/integration/mcp_catalog
v -o bin/mcp-stdio test/integration/mcp_stdio
node --test --test-reporter=spec test/integration/mcp-lifetime.test.mjs
bash scripts/verify.sh --sequences
```

## MCP tool negotiation

The [comparison](../../scripts/vroom-mcp-capabilities-conformance.mjs) runs
Pi’s pinned `followTools` loop with its fake JSON-RPC server. A controlled
client emits a change notification after the initial listing. V repeats
the same sequence through the durable catalog and checks the public tool
names and the calls that reached the server.

| Server capabilities | First listing and refresh | Tool list requests |
|---|---|---|
| Prompts only, resources only or empty | Both lists are empty | Zero per connection |
| Tools, static tools or tools alongside prompts | Both lists contain the approved echo tool | Two per connection |

A mixed catalog test calls the tool server and rejects an invented tool
on the prompts server. Eight invalid declarations fail before the initialized
notification. The comparison covers tool negotiation. It does not exercise
prompt execution or resource retrieval.

The catalog proof checked 103 conditions across 14 functions with zero
skipped, cached, unknown or disproved results. Its three new scenarios
cover every action on the no-tools connection, rejection of a malformed
declaration and the grant required to call a tool.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-mcp-capabilities-conformance.mjs ../pi --check
v hashish/internal/durable/mcp_catalog_test.v
v verify --resource-limit 2000000 hashish/internal/contracts/mcp_catalog.v test/verification/mcp_catalog_steps.v
```

## MCP worker calls and name changes

The [worker comparison](../../scripts/vroom-mcp-worker-conformance.mjs)
runs all eight callbacks from Pi’s pinned worker suite. It uses the original
script bodies, assertions, naming rules and fake MCP server responses.
The test supplies an in-memory workspace for server creation, edits and
removal. The [V replay](../../hashish/internal/durable/mcp_catalog_test.v)
opens a catalog for each configuration and compares every public tool
name and namespace in order.

| Pi worker case | V catalog observation |
|---|---|
| Call the advertised echo tool | Check the destination, original name, arguments and returned text. |
| Add a tool during a session | Keep the same connection. Reject the old revision on notification, refresh and return the new tool’s error payload. |
| Duplicate a server name, then rename it | Only the nearest server keeps the plain name. Renaming restores both plain names. |
| Set and clear an alias | Replace the public name and restore it when the alias is cleared. |
| Inspect the server API | Compare the complete `api("mcp__Local")` text, including both signatures, argument types and the shared MCP content type. |
| Inspect Things | Compare each display name and `toolsIn` entry in the host’s hold order. |
| List two tools that normalize to the same name | Retain both disambiguated tool names and the plain echo name. |
| Call a server before it finishes connecting | Compare the connecting prompt, sleeping state, deadline, original arguments and final result. |

The comparison uses eight configurations with eleven catalog snapshots.
For the first two cases and the discovery cases, V executes five original
scripts and reopens each journal. The name, alias and collision cases
compare the ordered declarations those scripts inspected. The tests also
check three direct calls against their original JSON-RPC parameters.

For the last case, the reference runs Pi’s first-connect, prompt, lookup
and missing-tool functions. A test queue models the worker and a promise
models its file signal. V holds the initialization callback on a channel,
reopens the sleeping session, releases the connection and checks that the
single dispatched call stays single after another reopen. The restart
proof checks a wake immediately before, at and after the minute boundary.
Additional tests cover a shorter script timeout, a failed connection, an
absent tool, changed bindings, withdrawn access and an interrupted intent.

The [HTTP test](../../test/integration/mcp-catalog.mjs) exercises the
[public V adapter](../../test/integration/mcp_catalog/worker.v) against
two local servers with a shared alias. The script sees one approved tool.
The test checks its API, Things row, result and dispatch count after a
restart. See [scope and limits](mcp-catalog.md#run-a-private-mcp-script).
The fixtures use synthetic accounts and local peers.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-mcp-catalog-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-mcp-worker-conformance.mjs ../pi --check
v hashish/internal/durable/mcp_catalog_test.v
```

## MCP settings in a browser

The [web comparison](../../scripts/vroom-mcp-web-conformance.mjs) records
the assertions from Pi’s two file-managed settings callbacks using a
synthetic page. Removing the address, its value or the file notice, or
adding an address field, Delete or Move must invalidate the reference.
All six changes are checked in each layout. The generator also reads the
editor’s tool naming hint and the steps to disclose a diagnostic.

The [Chromium replay](../../test/integration/mcp-settings.mjs) checks the
[V settings page](../../hashish/internal/mcpclient/settings_page.v) at
1280 × 900 and 390 × 844 using accessible labels. The file controls the
address. Its owner can still edit the alias. A forged form with a replacement
URL must return HTTP 403 and leave both values unchanged. The test also
checks the file-managed local command and the keyboard controls for
diagnostics. The original provider details stay subject to redaction.

These cases cover the managed rows and part of the desktop editor.
Creating a connection, the full interactive sign-in flow and remaining
editor interactions need their own comparisons. Browser sizes alone
cannot establish VoiceOver or TalkBack behavior on a phone.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-mcp-web-conformance.mjs ../pi --check
node --test test/integration/mcp-settings.mjs
```

Use the same compiled settings and stdio fixtures and Playwright setup
as the settings integration test in the native workflow.

## MCP status without a worker hold

The [comparison](../../scripts/vroom-mcp-file-view-conformance.mjs) runs
the four desktop and phone callbacks about opening an idle session and
releasing its last worker. A page adapter records the reference transitions.
The [V probe](../../test/integration/mcp_catalog/file_view.v) keeps a
product’s file board open for both traces. It reads an empty board,
connects a real server and calls echo, publishes the report, then closes
the session while the reporter is still attached. The board must reject
the old report. Each read must leave the configuration read count unchanged.

The [process test](../../test/integration/mcp-lifetime.test.mjs) checks
the operating system at every observation. It requires zero, one and
zero live workers, with one launch per cycle. The V host releases the
session explicitly. This checks status and process ownership, leaving
Pi’s timed idle scheduling, the full file settings interface and its
remaining four browser cases outside this comparison.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-mcp-file-view-conformance.mjs ../pi --check
node --test test/integration/mcp-lifetime.test.mjs
```

## Files server

The [local host](../../hashish/internal/roomfiles/server.v) implements the read and write decisions behind the [mounted file API](files.md#serve-a-mounted-file). The [workspace comparison](../../scripts/vroom-workspace-files-conformance.mjs) uses the pinned source in [upstream.json](upstream.json). The [response comparison](../../scripts/lib-pinned-files-server.mjs) exercises Pi's route encoding, page headers and Chord byte answers with a synthetic reader. It records 34 responses and the source locations of 46 integration tests. [V tests](../../hashish/internal/roomfiles/server_test.v) compare the statuses, encoded paths, lengths, offsets, chunk sizes and headers against those answers.

| Check | Evidence and scope |
| --- | --- |
| Original Pi server | All 46 tests in 12 suites passed on Linux x64 with Node 26.15.1 in a temporary checkout. The generated AI catalog came from the matching `@earendil-works/pi-ai` 1.11.0 release. The tests ran in Pi. |
| V host | GCC 14.2.0 and V 0.5.3 `396bde5` on Linux x64. Local tests exercise real directories, synthetic sign-ins, grant changes, stale listings, expired and substituted URLs, a cancelled response, replacement files, ranges, HTML sandbox headers and exclusive attachments. |
| Decision proofs | 88 obligations in 11 functions passed with zero unknown, skipped or cached checks. [Contracts](../../hashish/internal/contracts/file_server.v) and [steps](../../test/verification/file_server_steps.v) cover identity, generation, expiry, ticket binding, range status, page size, chunk release and writes. Native I/O, the host callbacks, HTTP parsing and concurrent scheduling remain outside those proofs. |
| Additional Pi suites | The broader Files and Mentions Node run exposed a missing search daemon. Its nine search cases passed on rerun with the matching 1.11.0 daemon. The exact 5,000-entry completion passed on an isolated retry. The pasted share-link test passed twice after building the web bundle first. See [transfer results](#file-transfers) for this separate baseline and the browser cases enabled later. |

A combined GCC build ran 33 V test functions from the workspace, lookup, viewer and server suites. The Linux directory check created 5,000 real files and then added one. Both `Workspace.complete` and `FileHold.complete` returned 20 ranked matches at each size. Each reported `partial=false` at exactly 5,000 and `partial=true` at 5,001. Set `HASHISH_FILES_SERVER_LIMIT=1` to repeat it. This exercise covers the V boundary independently of the upstream timeout.

The server suite also checks that a changed link cannot redirect a previously issued download. The V compiler checked this suite for Windows x64 and Arm64, macOS x64 and Arm64, and Linux Arm64. Native execution here was limited to Linux x64.

The [timing samples](file-server-measurements.json) use a 1 MiB file in memory-backed storage. The range starts at 512 KiB. Each operation ran 10 warm-ups and 100 measured iterations on a shared host with concurrent builds. Times include the in-process host and exclude network, browser and external identity provider latency.

| Operation | p50 ms | p95 ms | p99 ms |
| --- | ---: | ---: | ---: |
| Issue a one-use link | 0.110 | 2.120 | 2.666 |
| Serve and pull 256 KiB | 5.097 | 9.804 | 14.300 |
| Reject replay | 0.014 | 0.951 | 2.760 |

```sh
node scripts/vroom-workspace-files-conformance.mjs "$PI_CHECKOUT" --check
HASHISH_FILES_SERVER_BENCH=1 HASHISH_FILES_SERVER_LIMIT=1 v -cc gcc hashish/internal/roomfiles/server_test.v
v -cc gcc run examples/vroom/workspace
proof=$(mktemp -d)
cp hashish/internal/contracts/file_server.v test/verification/file_server_steps.v "$proof/"
v verify --resource-limit 2000000 "$proof"
```

For the optional upstream baseline, use a separate Pi checkout at the pinned revision with its own runtime, built package dependencies and generated catalog. Run this from `apps/roam`.

```sh
node --conditions=source --test --test-force-exit --test-reporter=spec plugins/files/test/server.test.ts
```

The [comparison ledger](comparisons.md) links all 46 registrations to the native test suite. Those links identify related behavior. Live HTTP integration with real sign-ins, distributed subscriptions, transport cancellation during a blocked read, relay framing, chip rendering, localized messages and real-device coverage remain open. Windows rejects reparse points. The V host enforces portable component rules and keeps reserved credential paths out of hidden listings. A synthetic `.pi` folder exercises project data without exposing private storage.
## File transfers

The [V upload panel](../../hashish/internal/roomfiles/upload_panel.v) controls selection, confirmation, cancellation and retry. The [stream](../../hashish/internal/roomfiles/uploads.v) validates the body and current grant before [publication](../../hashish/internal/nativefs/landing.v). See [host instructions](files.md#stream-a-file).

| Evidence | Result | Scope |
| --- | --- | --- |
| Original Pi server tests | 23 passed | Thirteen upload cases, six attachment cases and four transfer cases |
| Original path and pane tests | 30 passed | Nineteen shared path cases and eleven Files spot cases |
| Original upload interactions | 10 passed | Three DOM tests, five desktop Chromium cases and two Chromium phone-layout cases |
| [Pinned fixtures](../../hashish/internal/roomfiles/pi-transfers.json) | 257 comparisons | 226 path results, eight attachment names, sixteen permission comparisons and seven publication outcomes |
| [V tests](../../hashish/internal/roomfiles/server_test.v) and [path replay](../../hashish/internal/roomfiles/paths_test.v) | 45 test functions across five local suites | Combined GCC run on Linux x64 with synthetic sessions, temporary directories, upload and range benchmarks and the 5,000 and 5,001 entry cases |
| [Decision rules](../../hashish/internal/contracts/file_upload.v) and [composition proofs](../../test/verification/file_upload_steps.v) | 244 proved in sixteen functions | Zero disproved, unknown, skipped or cached. Includes declared and actual size, reach, replacement authority, notification, cancellation and progress. |
| Compiler checks | Five target pairs | Windows and macOS on x64 and Arm64, Linux on Arm64. These were type checks. Runtime results here are for Linux x64. |

The 63 original Pi cases correspond to 62 registration lines because one loop registers cancellation at two different steps. Only the selected desktop upload group ran from `pane.test.ts`. The DOM tests used the test dependencies from the pinned lockfile with lifecycle scripts disabled. The [generator](../../scripts/lib-pinned-files-transfers.mjs) captures calls from Pi's path suites and simulates machine failures for `land`. Its seven outcomes compare the public status and warning policy. The V tests separately exercise native publication, a real stage exchange on Unix, interruption, stale file identity, two writers and exact reader invalidation. The directory-sync failure is simulated.

A previous pasted-link request exceeded its 30-second deadline. On an instrumented retry the initial home page took 41.059 seconds. Building the initial page before importing the original suite let all four cases pass. A second run with the [warm-up script](../../scripts/check-pi-file-transfers.mjs) and default test deadlines also passed, with 13.579 seconds for the home page. Those are separate runs on a shared machine. The cold build cost remains visible and no original fetch timeout was increased.

### File transfer timings

The [raw samples](file-transfer-measurements.json) record ten warm-ups and 100 measured operations per row on Linux x64. The upload measurement starts after ticket issuance. It includes four 256 KiB chunks, access checks, file flush, replacement and notification. The combined build shared CPU with other checks. The focused run executed the server suite on its own. These measurements use memory-backed storage and exclude network, browser and identity provider latency.

| Run | Operation | p50 ms | p95 ms | p99 ms |
| --- | --- | ---: | ---: | ---: |
| Combined | Replace 1 MiB | 7.082 | 28.582 | 99.507 |
| Combined | Issue a download link | 0.074 | 0.986 | 2.440 |
| Combined | Pull a 256 KiB range | 0.282 | 6.132 | 10.764 |
| Combined | Deny a replay | 0.012 | 0.027 | 0.051 |
| Focused | Replace 1 MiB | 1.680 | 5.380 | 7.584 |
| Focused | Issue a download link | 0.047 | 0.728 | 1.483 |
| Focused | Pull a 256 KiB range | 0.131 | 1.111 | 1.891 |
| Focused | Deny a replay | 0.007 | 0.012 | 0.901 |

### Reproduce the transfer checks

From Hashish with the pinned checkout available locally, run the comparison and the two main test files. Each V suite also runs independently.

```sh
node scripts/vroom-workspace-files-conformance.mjs "$PI_CHECKOUT" --check
v -cc gcc hashish/internal/roomfiles/paths_test.v
HASHISH_FILES_UPLOAD_BENCH=1 HASHISH_FILES_SERVER_LIMIT=1 v -cc gcc hashish/internal/roomfiles/server_test.v
v -cc gcc run examples/vroom/workspace
proof=$(mktemp -d)
cp hashish/internal/contracts/file_upload.v test/verification/file_upload_steps.v "$proof/"
v verify --resource-limit 2000000 "$proof"
```

For the reference cases use the prepared, disposable Pi checkout described above with Node 26.15.1, the pinned test dependencies and Chromium. Set `HASHISH` to the absolute Hashish checkout path. Run each command from Pi's `apps/roam`. Chromium uses fresh profiles and loopback services.

```sh
baseline() {
  node --conditions=source --test --test-isolation=none --test-force-exit --test-reporter=spec "$@"
}
baseline plugins/files/test/upload.test.ts
baseline plugins/files/test/attachments.test.ts
baseline "$HASHISH/scripts/check-pi-file-transfers.mjs"
baseline plugins/files/test/spot.test.ts test/full-paths.test.ts
baseline --import @earendil-works/pi-roam/v1/testing/page plugins/files/test/uploads.test.tsx
export PI_ROAM_BROWSER_TESTS=1 CHROMIUM_BIN=/usr/bin/chromium
baseline plugins/files/test/files-rows.test.ts
baseline --test-name-pattern='uploads in the Files pane' plugins/files/test/pane.test.ts
```

These browser results exercise Pi. Hashish supplies a callable native panel model and link parser. Browser rendering, end-to-end remote credentials and real-device assistive technology still need their own tests. The proof boundary excludes native calls, operating system crash behavior, UI scheduling and callbacks that block while reading.

## Test server bases

The [comparison](../../scripts/vroom-plugin-testing-conformance.mjs) runs the three [pinned Pi cases](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/testing-bases.test.ts#L16) using Pi's test server setup and restart functions. It substitutes a local registry and recording methods for the actual compiler. Both default and explicit recorded mode select the checkout recorder twice. Installed mode selects the installed implementation twice, without reading checkout inputs.

The [V tests](../../hashish/testing/server_bases_test.v) exercise the three choices, an unavailable reader, malformed fingerprints, changed inputs, restoration, unregistered workers, stale edits and stop during an outstanding read. The [production decisions](../../hashish/internal/contracts/fixture_bases.v) and [composed transitions](../../test/verification/fixture_base_steps.v) proved 35 obligations across five functions with no skipped, unknown or cached results. The proof assumes the supplied comparison and worker authorization results. The runtime checks cover digest validation and concurrency. Full dependency discovery in an external build system remains outside the fixture.

```sh
node scripts/vroom-plugin-testing-conformance.mjs "$PI_REPO" --check
v hashish/testing/server_bases_test.v
```

## Signed-in checks

On Linux, build the [CLI](../platforms.md) and run the real sign-in workflows with Node 24, curl, OpenSSL, a private D-Bus and GNOME Keyring. Each named case creates a new temporary home, local TLS issuer, synthetic account and credential store. The two-user workflows add an independently signed-in reviewer. Each product gets its own reviewed policy. The compiler builds test workers for ephemeral loopback endpoints. No external account or model is required.

```sh
node --test test/integration/oauth.test.mjs
node --test --test-name-pattern='signed-in recovery' test/integration/oauth.test.mjs
node --test --test-name-pattern='signed-in workflow' test/integration/oauth.test.mjs
```

The first command runs every default case. The next two select individual checks. For Chromium coverage, install Playwright from the locked integration dependencies, set `CHROMIUM_PATH` to a trusted Chromium binary and export `HASHISH_VROOM_BROWSER=1` before running the same commands. The CI job also builds `bin/vroom-reader` from `examples/vroom/remote` and sets `HASHISH_VROOM_READER=bin/vroom-reader` and `HASHISH_LIVE_PROVIDER_TEST=1` for the native client and local stream.

| Test name prefix after `signed-in` | Coverage |
| --- | --- |
| `service` | Concurrent start, crash recovery, key rotation, worker recovery and revocation |
| `recovery` | Interrupted private tool arguments, queued resets, two pending provider polls and a lost cancellation response |
| `model tools` | Catalog visibility, tool budgets, private summaries and replay after failure |
| `role access` | Owner grants, invitation redemption, directory changes and backup restoration |
| `lifecycle files` | Lost upload receipt in Chromium, confirmed replacement, restart, peer and revoked access |
| `product map` | Map edits, context, forks, stale references, terminal, signed links and optional desktop and mobile viewports |
| `generation` | Provider choice, retry, usage, streams and model output isolation |
| `context pressure` | Budget decisions, compacted context and approved overflow recovery |
| `room workers` | Supervisor, views, terminal browser and remote session transport |
| `model policy` | Stream status, cache behavior and access withdrawal |
| `extension workers` | Build four extension workers, route approved calls and reject disallowed ones |
| `workflow` | Credentials, scoped MCP tools, activity, telemetry, logout and migration races |

A single shared sign-in used to run out of time before later checks could report. Each case now has its own eight-minute deadline, or twelve minutes with the browser enabled. Per-call, worker build and service recovery deadlines are unchanged. Tests in this file run sequentially by default. The [issuer fixture](../../test/integration/oauth.test.mjs) releases resources in reverse acquisition order, including on cancellation.

All 12 named groups passed across focused Linux x64 runs with Node 24.22.3 and the CLI built at `5b25b1e`. The new V navigation API ran separately in the workspace example and native tests. This was a set of local runs. It does not establish the duration of a single CI job.

- The service recovered a held room in 1.374 seconds against a four-second limit. The separate interruption test took 365.857 seconds including builds and confirmed that a partially received tool request led to one approved read and one answer. The provider resumed two polls and recovered a lost cancellation response.
- The map, Chromium, terminal and signed link group took 628.188 seconds. The test closes the mobile dialog before selecting the desktop Files control. Both the browser and CLI file checks recovered two revisions after restart and refused conflicting, cross-user and revoked retries. An induced cancellation also released the map process, listeners and temporary credential homes.
- The supervisor and model tools initially timed out under load. They passed on separate reruns. Later worker builds used `VFLAGS='-cflags -pipe -d use_openssl'`. The local stream initially missed a preview timing observation. The test provider now waits for an independent CLI read of the persisted preview before closing the stream. Both providers returned timing samples for completed and interrupted text, and neither produced a text sample for a refusal. The artificial delays make these unsuitable for measuring production response time.

The [local benchmark](../../test/integration/vroom-quality.mjs) used a separate synthetic product with five warm-up cycles and 50 measured cycles. Each cycle appended a message and checked the replay receipt, changed entry, complete history, bounded context and referenced handoff. The server reached 29,032 KiB of resident memory. These milliseconds include authentication and concurrent test activity on a shared host. Use `HASHISH_VROOM_BENCH=1` with the signed-in product map case to run the same measurements inside the broader workflow.

| Operation | Median (ms) | P95 (ms) | P99 (ms) |
| --- | ---: | ---: | ---: |
| Append a message | 326.1 | 517.7 | 670.1 |
| Repeat the same write | 325.1 | 548.0 | 641.6 |
| Read one change | 333.2 | 557.0 | 646.6 |
| Read full history | 315.4 | 458.6 | 521.9 |
| Build context | 339.1 | 561.8 | 759.2 |
| Prepare a handoff | 616.3 | 955.5 | 1020.2 |

## File suggestions

The [Files source comparison](../../scripts/vroom-file-source-conformance.mjs) runs all six [Pi tests](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/files/test/file-source.test.ts#L55). The original tests issue 14 queries. Four more exercise a folder alias, punctuation, and two failures with the same message but different owners. Pi supplies the search, path and ranking logic. Its machine, translated errors, icons and context are stand-ins.

The [V replay](../../hashish/internal/roomfiles/source_test.v) checks routing, the 25 returned suggestions and the combined order across workspaces. It compares keys, machine and path, labels, typed text, file kinds, hints, scores and continuations. It also checks that invalid rows, cancellation and stale grants cannot publish results.

The [signed-in host](../../hashish/internal/roomfiles/server_test.v) exercises an actual temporary mount with synthetic sessions. A typed path skips other machines before authorization. A folder with spaces can be mentioned directly. A local folder such as `src/` can continue a path. Aliases resolve to the same key on systems with link support. The test checks a role downgrade, a changed generation, lost listing permission, a revoked session and a change of folder grants. Explicit absence produces no suggestions for completion. Denial fails the call.

The [five decisions](../../hashish/internal/contracts/file_suggestions.v) and [two composition checks](../../test/verification/file_suggestion_steps.v) prove 51 obligations under the 2,000,000 resource limit. The solver covers routing, grant and release conditions, folder continuation and score order. Filesystem calls, session callbacks, Unicode collation and UI rendering remain outside that proof. The [workspace example](../../examples/vroom/workspace/main.v) takes a selected suggestion through an authenticated partial download. This native test does not establish remote browser or phone behavior.

## File navigation

The [comparison generator](../../scripts/lib-pinned-file-open.mjs) runs all 16 [Pi file-open tests](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/files/test/file-open.test.ts) and records 99 calls. The page uses stand-ins for pane tokens and workspace identity. The schema adapter checks the pinned machine and path constraints. The [V tests](../../hashish/internal/roomfiles/paths_test.v) replay the recorded results and check invalid inputs, UTF-8 boundaries and ambiguous routes.

| Behavior | Results |
| --- | ---: |
| Accept or refuse a stored subject | 31 |
| Identify a query, split the path and join a listed name | 40 |
| Display paths and completion labels | 20 |
| Choose the pane, folder scope and cross-machine key | 8 |

All 99 results matched on Linux x64. The V compiler also checked the path and navigation tests for Linux arm64 and for both x64 and arm64 on macOS and Windows. These five checks do not execute target binaries. The [decision functions](../../hashish/internal/contracts/file_open.v) and [composed checks](../../test/verification/file_open_steps.v) proved 38 obligations across six functions with zero skipped, disproved or unknown. The proof covers decisions given validated inputs. The fixture exercises actual parsing. Neither grants access to a mounted folder.

```sh
node scripts/vroom-workspace-files-conformance.mjs "$PI_REPO" --check
.tools/v/v -cc gcc hashish/internal/roomfiles/paths_test.v
proof_dir=$(mktemp -d)
cp hashish/internal/contracts/file_open.v test/verification/file_open_steps.v "$proof_dir/"
.tools/v/v verify --resource-limit 2000000 "$proof_dir"
```

## Lifecycle uploads

Open [Lifecycle files](files.md#upload-from-the-map) from a signed-in product. The V [rules](../../cmd/vroom_files/file_panel.v) govern selection, drafts, name conflicts, confirmation, content and receipt recovery. The [browser adapter](../../hashish/internal/canvas/transfers.js) supplies the file picker, strict decoding, hashing, network calls and controls. The map has no access to the native machine mounts.

| Check | Observed result on Linux x64 |
| --- | --- |
| [Pinned Files hook](../../scripts/lib-pinned-file-panel.mjs) | Fourteen snapshots of the original hook with controlled transport and React stand-ins. The generator also runs Pi's file-drag callback with three path cases. |
| [Wasm replay](../../test/integration/pane-files.test.mjs) | Four tests passed. Includes the 4 GiB plus one byte conversion case, 16 pending files, 64 saved files, stale consent, cancellation and receipt evidence. The module is 4,363 bytes with a 4,608-byte build limit. |
| [Decision proofs](../../test/verification/file_panel_steps.v) | 87 production obligations plus three composition checks. All 90 proved with no skipped, unknown or cached results. The five production functions were also proved directly. Count those obligations once. |
| [Browser checks](../../test/integration/lifecycle-transfers.mjs) | Chromium passed seven upload scenarios and 25 related cases for drafts, reviews, access and attachments. Firefox and WebKit each passed five upload scenarios, including a 320-pixel phone layout. WebKit hit one product-opening timeout before a full rerun passed at the original deadline. |
| [Authenticated workflow](../../test/integration/vroom-quality.mjs) | A focused run used the compiled V server, synthetic TLS issuer, private Linux keyring, temporary product and Chromium. Dropping a successful response produced one revision. A second confirmed write replaced the file. After a process restart the two exact versions were readable. |
| [Native host](../../hashish/internal/roomfiles/drag.v) | 24 Files server tests and 12 map asset and server tests passed. A file drag issues a single-use target only on demand. Tests reject a revoked session, changed role, changed folder list, missing reach, directory and reused ticket. |

Pi requests a machine upload address after finding an unused name. The product editor asks before each publication because every saved file is shared with product readers. Same-path selections wait for the earlier card, then ask to replace a saved file. The V writer checks the room revision. The browser confirms a write only after matching the local event and the manifest. The host keeps the original request ID for a retry on the same snapshot.

The [30 samples](lifecycle-upload-measurements.json) measure one 4,096-byte replacement from clicking **Replace** to rendering the exact text after the authenticated refresh. The run used five warm-ups, Chromium 156, SQLite in memory-backed storage and a shared Linux x64 machine during other browser tests. The median was 3,038.2 ms, p95 was 4,656.6 ms and p99 was 4,958 ms. Picking a file is outside the measurement. This includes authorization, the write, refreshing the map and room, checking the manifest and opening the version again. It is a baseline for further performance work.

### Reproduce lifecycle checks

Use the pinned V compiler, Node 24, a Playwright browser and the [pinned checkout](comparisons.md). The signed-in checks also require the Linux integration test dependencies, including a private Secret Service daemon. Run from the repository root.

```sh
node scripts/vroom-workspace-files-conformance.mjs ../pi --check
v -cc gcc run scripts/build-vroom-canvas.v --check
node --test test/integration/pane-files.test.mjs
node --test --test-name-pattern='lifecycle upload' test/integration/canvas-ui.mjs
v -cc gcc hashish/internal/roomfiles/server_test.v
v -cc gcc hashish/internal/canvas/server_test.v
v verify --resource-limit 2000000 cmd/vroom_files/file_panel.v
mkdir -p bin
v -cc gcc -o bin/hashish cmd/hashish
HASHISH_VROOM_BROWSER=1 HASHISH_LIFECYCLE_BENCH=1 node --test test/integration/oauth.test.mjs
```

The signed-in suite includes other services and workers. The isolated file measurement and restart check cover the file path only. Real iOS VoiceOver and Android TalkBack checks, remote machine transfer controls and the rest of the bundled plugin matrix remain open.
