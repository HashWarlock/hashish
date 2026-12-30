# Session recovery coverage

The [recovery](../../scripts/vroom-session-recovery-conformance.mjs) and [session store](../../scripts/vroom-session-store-conformance.mjs) comparisons run all 58 callbacks across these four pinned Pi files. Eleven store cases run in both comparisons and count once. Each callback produces inputs and expected results for a native V replay.

The comparisons use local host, clock and registry adapters. The server case supplies the worker principal locally. The route case uses the pinned runner resolver and retry loop with a local object hold. These checks do not build the Pi plugin bundle, exercise a production identity provider or cross a network.

| Pi file | Callbacks | Selected | Outside this replay |
| --- | ---: | ---: | ---: |
| store.test.ts | 43 | 43 | 0 |
| session-removed.test.ts | 1 | 1 | 0 |
| sweep.test.ts | 2 | 2 | 0 |
| start-pass.test.ts | 12 | 12 | 0 |

## store.test.ts

| Pi line | Callback | Replay |
| ---: | --- | --- |
| [96](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L96) | names Durable's root main at the make; setMain moves it, a report never | Store |
| [108](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L108) | is written by A's making with the session's resolved start values: nowhere is none | Store |
| [118](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L118) | writes the location as resolved; nothing is made on disk | Store |
| [160](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L160) | are the folders of the sessions a person made, per machine, newest first; none for others' makes | Store |
| [173](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L173) | keep the five newest per person and machine: a folder used again moves first, the oldest goes past five | Store |
| [184](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L184) | are the make's own use: a make recorded again changes nothing, an older one arriving late evicts nothing | Store |
| [197](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L197) | keep a use in the oldest's millisecond that their order ranks above it, in the oldest's place | Store |
| [208](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L208) | rank a tie in the oldest's millisecond by code point, as the read orders them | Store |
| [220](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L220) | keep a make's own folder when the session moved before its `made` ran: the move a use of its mover's | Store |
| [234](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L234) | follow a person's move of a session or a conversation, never an agent's | Store |
| [250](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L250) | goes with its session: the removal runs A's deleted, the worker's data and A's rows go | Store and recovery |
| [260](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L260) | is tried again after a failing runner: A's rows stay until the worker's data went | Store and recovery |
| [279](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L279) | removes the worker's data first, then A's rows; a failing removal keeps them for the retry | Store |
| [293](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L293) | leaves nothing a late report or choice could write | Store |
| [304](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L304) | decides by the base's current worker, the stored incarnation and seq | Store and recovery |
| [316](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L316) | applies a new worker's whole report, then its changes in seq order; behind and gaps change nothing | Store and recovery |
| [331](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L331) | refuses an older worker's report once its successor is current, and any report while none is | Store and recovery |
| [346](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L346) | decides again in the commit's step: a worker replaced between the body and the commit is refused | Store and recovery |
| [356](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L356) | keeps its decision across a restart: the stored incarnation and seq, nothing in memory | Store and recovery |
| [365](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L365) | answers the current worker's report at or below the last seq behind, with that seq: a whole one after it applies | Store and recovery |
| [385](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L385) | writes only the fence and the observed columns, never a choice | Store |
| [400](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L400) | keeps the worker's count of conversations at work | Store and recovery |
| [412](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L412) | whole: replaces the conversations, removing those it no longer names with their choices | Store |
| [431](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L431) | changes: updates the listed conversations, removes the ended ones with their choices | Store |
| [452](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L452) | never writes a choice, and its times only move forward | Store |
| [471](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L471) | keeps the next wake (none: 0); pending while at work or a wake is set | Store and recovery |
| [486](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L486) | is pending while Durable has a task that can run, also outside a run; a report leaving it out keeps it | Store and recovery |
| [506](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L506) | store a conversation's compaction set and cleared, an untouched one as unset | Store |
| [522](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L522) | refuse a conversation the worker never reported; the main one is always there | Store |
| [532](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L532) | take the main conversation A's row names, before any report names it; the root once main moved is refused | Store |
| [547](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L547) | move the session's default with the main conversation, as A's row names it in the write; another alone | Store |
| [563](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L563) | set the session's default model with the main conversation's, in the one write; a subagent's alone | Store |
| [587](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L587) | name a subagent's model always: main's as it is then where none is given, copied; main's own null clears | Store |
| [634](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L634) | drop a conversation's move with null: it follows its owner again | Store |
| [648](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L648) | register a subagent with its first choices in one write: its name unique, known before any report | Store |
| [675](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L675) | register no subagent named main; a forked one is listed forked | Store |
| [693](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L693) | are never removed by a report, nor is the main conversation: a whole one sent before them, a change ending them | Store |
| [716](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L716) | are never main: setMain refuses a registered subagent | Store |
| [729](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L729) | keep a tools allowlist as a choice; null is a choice too (everything again) | Store |
| [745](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L745) | archive a reported subagent, never the main conversation nor an unknown one | Store |
| [800](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L800) | follow every write of a model or a location: A's insert, the defaults, a conversation's own, a drop | Store |
| [834](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L834) | are gone with A's rows and with an ended conversation | Store |
| [852](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/store.test.ts#L852) | are read by session too: A's rows of sessions, their conversations' choices by agent | Store |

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
| [112](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/start-pass.test.ts#L112) | starts a session at work on the shared sessions server, the plugin built as a Pi builds it | Runner composition |
| [141](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/start-pass.test.ts#L141) | sweeps, then starts every session at work or with a wake, skipping archived and idle ones | Startup |
| [162](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/start-pass.test.ts#L162) | starts a session whose only work is a task outside a run (a compaction on an idle conversation) | Startup |
| [175](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/start-pass.test.ts#L175) | starts a session at work and with a wake once | Startup |
| [188](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/start-pass.test.ts#L188) | starts at most four at once | Startup |
| [208](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/start-pass.test.ts#L208) | runs again after its backoff, with no change of the runner | Runner change |
| [245](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/start-pass.test.ts#L245) | a report starts nothing, a wake due or not | Startup |
| [264](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/start-pass.test.ts#L264) | sweeps and removes the data a wrap keeps elsewhere, as the local runner's | Runner composition |
| [291](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/start-pass.test.ts#L291) | a wrap's change is a pass of its own: the new composition swept, then the sessions started | Runner composition |
| [326](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/start-pass.test.ts#L326) | a start the route retries on the new runner during its sweep keeps its session's data | Runner composition |
| [400](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/start-pass.test.ts#L400) | a pass never waits on a replaced runner's listing: the new runner sweeps and starts before it answers | Runner change |
| [440](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions/test/start-pass.test.ts#L440) | nothing starts; the next runner's pass sweeps first | Runner change |
