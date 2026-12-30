# Session recovery coverage

The [comparison](../../scripts/vroom-session-recovery-conformance.mjs) runs 22 of the 58 test callbacks in four pinned Pi suites. The other 36 fall outside this replay. Coverage here measures callback selection for the [V recovery checks](../../hashish/testing/session_recovery_test.v). A selected callback can also exercise behavior outside the work columns compared in V. See the [test scope](quality.md#session-worker-recovery).

| Pi file | Callbacks | Selected | Outside this replay |
| --- | ---: | ---: | ---: |
| store.test.ts | 43 | 11 | 32 |
| session-removed.test.ts | 1 | 1 | 0 |
| sweep.test.ts | 2 | 2 | 0 |
| start-pass.test.ts | 12 | 8 | 4 |

## store.test.ts

| Pi line | Callback | Replay |
| ---: | --- | --- |
| [96](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L96) | names Durable's root main at the make; setMain moves it, a report never | Outside |
| [108](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L108) | is written by A's making with the session's resolved start values: nowhere is none | Outside |
| [118](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L118) | writes the location as resolved; nothing is made on disk | Outside |
| [160](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L160) | are the folders of the sessions a person made, per machine, newest first; none for others' makes | Outside |
| [173](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L173) | keep the five newest per person and machine: a folder used again moves first, the oldest goes past five | Outside |
| [184](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L184) | are the make's own use: a make recorded again changes nothing, an older one arriving late evicts nothing | Outside |
| [197](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L197) | keep a use in the oldest's millisecond that their order ranks above it, in the oldest's place | Outside |
| [208](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L208) | rank a tie in the oldest's millisecond by code point, as the read orders them | Outside |
| [220](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L220) | keep a make's own folder when the session moved before its `made` ran: the move a use of its mover's | Outside |
| [234](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L234) | follow a person's move of a session or a conversation, never an agent's | Outside |
| [250](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L250) | goes with its session: the removal runs A's deleted, the worker's data and A's rows go | Store |
| [260](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L260) | is tried again after a failing runner: A's rows stay until the worker's data went | Store |
| [279](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L279) | removes the worker's data first, then A's rows; a failing removal keeps them for the retry | Outside |
| [293](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L293) | leaves nothing a late report or choice could write | Outside |
| [304](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L304) | decides by the base's current worker, the stored incarnation and seq | Store |
| [316](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L316) | applies a new worker's whole report, then its changes in seq order; behind and gaps change nothing | Store |
| [331](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L331) | refuses an older worker's report once its successor is current, and any report while none is | Store |
| [346](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L346) | decides again in the commit's step: a worker replaced between the body and the commit is refused | Store |
| [356](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L356) | keeps its decision across a restart: the stored incarnation and seq, nothing in memory | Store |
| [365](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L365) | answers the current worker's report at or below the last seq behind, with that seq: a whole one after it applies | Store |
| [385](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L385) | writes only the fence and the observed columns, never a choice | Outside |
| [400](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L400) | keeps the worker's count of conversations at work | Store |
| [412](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L412) | whole: replaces the conversations, removing those it no longer names with their choices | Outside |
| [431](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L431) | changes: updates the listed conversations, removes the ended ones with their choices | Outside |
| [452](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L452) | never writes a choice, and its times only move forward | Outside |
| [471](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L471) | keeps the next wake (none: 0); pending while at work or a wake is set | Store |
| [486](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L486) | is pending while Durable has a task that can run, also outside a run; a report leaving it out keeps it | Store |
| [506](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L506) | store a conversation's compaction set and cleared, an untouched one as unset | Outside |
| [522](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L522) | refuse a conversation the worker never reported; the main one is always there | Outside |
| [532](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L532) | take the main conversation A's row names, before any report names it; the root once main moved is refused | Outside |
| [547](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L547) | move the session's default with the main conversation, as A's row names it in the write; another alone | Outside |
| [563](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L563) | set the session's default model with the main conversation's, in the one write; a subagent's alone | Outside |
| [587](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L587) | name a subagent's model always: main's as it is then where none is given, copied; main's own null clears | Outside |
| [634](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L634) | drop a conversation's move with null: it follows its owner again | Outside |
| [648](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L648) | register a subagent with its first choices in one write: its name unique, known before any report | Outside |
| [675](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L675) | register no subagent named main; a forked one is listed forked | Outside |
| [693](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L693) | are never removed by a report, nor is the main conversation: a whole one sent before them, a change ending them | Outside |
| [716](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L716) | are never main: setMain refuses a registered subagent | Outside |
| [729](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L729) | keep a tools allowlist as a choice; null is a choice too (everything again) | Outside |
| [745](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L745) | archive a reported subagent, never the main conversation nor an unknown one | Outside |
| [800](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L800) | follow every write of a model or a location: A's insert, the defaults, a conversation's own, a drop | Outside |
| [834](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L834) | are gone with A's rows and with an ended conversation | Outside |
| [852](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L852) | are read by session too: A's rows of sessions, their conversations' choices by agent | Outside |

## session-removed.test.ts

| Pi line | Callback | Replay |
| ---: | --- | --- |
| [10](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/session-removed.test.ts#L10) | retries a failed cleanup step before removing the agent thing's row | Removal |

## sweep.test.ts

| Pi line | Callback | Replay |
| ---: | --- | --- |
| [21](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/sweep.test.ts#L21) | deletes the data of sessions without a row, reporting each; a failing one holds up none | Sweep |
| [42](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/sweep.test.ts#L42) | reports a runner that can't list what it keeps, and deletes nothing | Sweep |

## start-pass.test.ts

| Pi line | Callback | Replay |
| ---: | --- | --- |
| [112](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/start-pass.test.ts#L112) | starts a session at work on the shared sessions server, the plugin built as a Pi builds it | Outside |
| [141](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/start-pass.test.ts#L141) | sweeps, then starts every session at work or with a wake, skipping archived and idle ones | Startup |
| [162](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/start-pass.test.ts#L162) | starts a session whose only work is a task outside a run (a compaction on an idle conversation) | Startup |
| [175](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/start-pass.test.ts#L175) | starts a session at work and with a wake once | Startup |
| [188](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/start-pass.test.ts#L188) | starts at most four at once | Startup |
| [208](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/start-pass.test.ts#L208) | runs again after its backoff, with no change of the runner | Runner change |
| [245](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/start-pass.test.ts#L245) | a report starts nothing, a wake due or not | Startup |
| [264](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/start-pass.test.ts#L264) | sweeps and removes the data a wrap keeps elsewhere, as the local runner's | Outside |
| [291](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/start-pass.test.ts#L291) | a wrap's change is a pass of its own: the new composition swept, then the sessions started | Outside |
| [326](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/start-pass.test.ts#L326) | a start the route retries on the new runner during its sweep keeps its session's data | Outside |
| [400](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/start-pass.test.ts#L400) | a pass never waits on a replaced runner's listing: the new runner sweeps and starts before it answers | Runner change |
| [440](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/start-pass.test.ts#L440) | nothing starts; the next runner's pass sweeps first | Runner change |
