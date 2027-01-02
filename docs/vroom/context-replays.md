# Context plugin test map

The pinned context plugin declares 27 tests in eight files. The tools comparison executes 20 callbacks. The settings comparison executes seven callbacks in Chromium. This index checks the revision, file set, title, order and recorded input range for each callback. Positions start at zero. Ranges include both ends.

The [tool tests](../../hashish/internal/roomcontext/context_test.v) replay the recorded history responses, handoff decisions, excerpts and settings changes. They check six card states and eight guidance states separately. A shared check covers only that aspect of a callback. Suite setup is listed on the first row of a file. Cases for the history-read suite use its original selectors against a seeded conversation. The [panel tests](../../hashish/internal/roomcontext/panel_test.v) replay the observations from each browser case. See [recovery tests](../../hashish/internal/roomcontext/recovery_test.v) and [scope](quality.md#conversation-context-tools). These local tests use controlled identities, workspaces and browser services.

## handoff-card.test.ts

[Comparison](../../scripts/vroom-context-tools-conformance.mjs) · [Recorded inputs](../../hashish/internal/roomcontext/testdata/pi-context-tools.json)

| Pi line | Test | Callback | V replay inputs |
| ---: | --- | --- | --- |
| [23](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context/test/handoff-card.test.ts#L23) | names the attempt without claiming it succeeded | `tests[0]` | Shared handoff card states |
| [32](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context/test/handoff-card.test.ts#L32) | shows the note neither in the step nor as a result | `tests[1]` | Shared handoff card states |

## history-excerpts.test.ts

[Comparison](../../scripts/vroom-context-tools-conformance.mjs) · [Recorded inputs](../../hashish/internal/roomcontext/testdata/pi-context-tools.json)

| Pi line | Test | Callback | V replay inputs |
| ---: | --- | --- | --- |
| [23](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context/test/history-excerpts.test.ts#L23) | quotes the recorded sender and said text, not the sender block or mention expansions | `tests[3]` | `excerpts[0]` |
| [50](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context/test/history-excerpts.test.ts#L50) | shows tool names, status, thinking placeholders and context markers without returning internal contents | `tests[4]` | `excerpts[1]` |
| [82](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context/test/history-excerpts.test.ts#L82) | cuts a later entry or clips an oversized first entry, accounting for the quote's prefix | `tests[5]` | `excerpts[2…3]` |

## history-read.test.ts

[Comparison](../../scripts/vroom-context-tools-conformance.mjs) · [Recorded inputs](../../hashish/internal/roomcontext/testdata/pi-context-tools.json)

| Pi line | Test | Callback | V replay inputs |
| ---: | --- | --- | --- |
| [39](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context/test/history-read.test.ts#L39) | uses exact ids for around zero, deduplicates neighbors and does not read another conversation | `tests[6]` | `cases[0…1]` |
| [62](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context/test/history-read.test.ts#L62) | continues a range without skipping entries or losing the upper bound | `tests[7]` | `cases[2…3]` |
| [85](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context/test/history-read.test.ts#L85) | takes the tail from before the head, not before where the compaction marker was appended | `tests[8]` | `cases[4]` |

## history-tools.test.ts

[Comparison](../../scripts/vroom-context-tools-conformance.mjs) · [Recorded inputs](../../hashish/internal/roomcontext/testdata/pi-context-tools.json)

| Pi line | Test | Callback | V replay inputs |
| ---: | --- | --- | --- |
| [65](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context/test/history-tools.test.ts#L65) | finds originals before compaction and after the model hands off to a fresh context | `tests[9]` | `cases[5…11]`, `controls[0]`, `changes[0]` |
| [206](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context/test/history-tools.test.ts#L206) | keeps handoff out of Code Mode and refuses invalid notes without resetting | `tests[10]` | `controls[1…7]`, `changes[1]` |
| [254](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context/test/history-tools.test.ts#L254) | only gives history guidance when Code Mode can search and read the earlier entries | `tests[11]` | `changes[2]`, Shared guidance states |
| [274](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context/test/history-tools.test.ts#L274) | labels recorded senders consistently in search hits and exact quotes | `tests[12]` | `cases[12…13]`, `changes[3]` |
| [323](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context/test/history-tools.test.ts#L323) | reports an incomplete index and can still read original entries while indexing is unavailable | `tests[13]` | `cases[14…16]`, `changes[4]` |
| [395](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context/test/history-tools.test.ts#L395) | continues a truncated range from the first omitted entry, retaining its upper bound | `tests[14]` | `cases[17…18]`, `changes[5]` |

## search-limit.test.ts

[Comparison](../../scripts/vroom-context-panel-conformance.mjs) · [Recorded inputs](../../hashish/internal/roomcontext/testdata/pi-context-panel.json)

| Pi line | Test | Callback | V replay inputs |
| ---: | --- | --- | --- |
| [10](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context/test/search-limit.test.ts#L10) | picks the default search limit without opening a sheet and keeps it on reload (phone) | `cases[6]` | 9 panel observations |

## switches.stand-ins.test.tsx

[Comparison](../../scripts/vroom-context-panel-conformance.mjs) · [Recorded inputs](../../hashish/internal/roomcontext/testdata/pi-context-panel.json)

| Pi line | Test | Callback | V replay inputs |
| ---: | --- | --- | --- |
| [84](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context/test/switches.stand-ins.test.tsx#L84) | shows Agents pick their own tools after the tool switches, and flips it alone | `cases[0]` | 4 panel observations |
| [102](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context/test/switches.stand-ins.test.tsx#L102) | keeps the saved limit through a pending and refused pick, then retries just the limit | `cases[1]` | 12 panel observations |
| [127](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context/test/switches.stand-ins.test.tsx#L127) | returns focus to the trigger when another writer replaces the open custom count | `cases[2]` | 3 panel observations |
| [142](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context/test/switches.stand-ins.test.tsx#L142) | never writes the initial preset when another writer replaces an open custom limit | `cases[3]` | 3 panel observations |
| [158](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context/test/switches.stand-ins.test.tsx#L158) | losing Edit closes the list and leaves a read-only count | `cases[4]` | 6 panel observations |
| [173](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context/test/switches.stand-ins.test.tsx#L173) | Override here starts from the inherited count and stages both changes until Make | `cases[5]` | 10 panel observations |

## switches.test.ts

[Comparison](../../scripts/vroom-context-tools-conformance.mjs) · [Recorded inputs](../../hashish/internal/roomcontext/testdata/pi-context-tools.json)

| Pi line | Test | Callback | V replay inputs |
| ---: | --- | --- | --- |
| [126](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context/test/switches.test.ts#L126) | give search, read and handoff through Pi's seeded context tools | `tests[15]` | Suite setup `changes[6]` |
| [130](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context/test/switches.test.ts#L130) | leave only read once the session's own switch search and handoff off, and refuse a search | `tests[16]` | `changes[7]` |
| [157](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context/test/switches.test.ts#L157) | give them back once both are switched on again at once, each flip holding | `tests[17]` | `changes[8…9]` |
| [163](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context/test/switches.test.ts#L163) | answer a search asking for no number with the search limit's hits | `tests[18]` | `cases[19]`, `changes[10]` |
| [182](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context/test/switches.test.ts#L182) | lack the kind's own tools while &#96;manage&#96; is off, and refuse a call of them | `tests[19]` | `changes[11…12]` |

## web.test.tsx

[Comparison](../../scripts/vroom-context-tools-conformance.mjs) · [Recorded inputs](../../hashish/internal/roomcontext/testdata/pi-context-tools.json)

| Pi line | Test | Callback | V replay inputs |
| ---: | --- | --- | --- |
| [14](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context/test/web.test.tsx#L14) | names the search and read steps without adding transcript rows or results | `tests[2]` | Shared tool card states |
