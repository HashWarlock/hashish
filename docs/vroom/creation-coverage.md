# Item and workspace creation coverage

**13 of 109 core callbacks** have direct replays. The Harness plugin has a separate row. Each entry requires the pinned title, source line, a trace with steps and a V test that reads it. Related checks in other suites can exercise the same code.

See [results and scope](quality.md#creation-policies-and-agent-tools) for executed tests. The [inventory](../../scripts/vroom-creation-coverage.mjs) checks coverage independently of execution. It counts both variants of the leaf rule.

| Source file | Callbacks | In replay | Remaining | Evidence |
| --- | ---: | ---: | ---: | --- |
| [test/things/held-make.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/held-make.test.ts) | 1 | 1 | 0 | [V test](../../hashish/testing/agent_creation_test.v) · [trace](../../hashish/testing/testdata/agent_creation.json) |
| [test/things/keyed-make.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/keyed-make.test.ts) | 11 | 0 | 11 | Open |
| [test/things/make-policy.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make-policy.test.ts) | 4 | 0 | 4 | Open |
| [test/things/make-workspace-tool.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make-workspace-tool.test.ts) | 2 | 2 | 0 | [V test](../../hashish/testing/agent_creation_test.v) · [trace](../../hashish/testing/testdata/agent_creation.json) |
| [test/things/make.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts) | 28 | 0 | 28 | Open |
| [test/things/makes.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/makes.test.ts) | 10 | 10 | 0 | [V test](../../hashish/internal/roomroles/creation_test.v) · [trace](../../hashish/internal/roomroles/testdata/creation_offers.json) |
| [test/things/making-rules.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/making-rules.test.ts) | 25 | 0 | 25 | Open |
| [test/things/pending-makes.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts) | 28 | 0 | 28 | Open |
| [plugins/harness/test/agent-make.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/harness/test/agent-make.test.ts) | 8 | 8 | 0 | [V test](../../hashish/testing/agent_creation_test.v) · [trace](../../hashish/testing/testdata/agent_creation.json) |

## Remaining callbacks

### keyed-make.test.ts

- [Line 119](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/keyed-make.test.ts#L119) is the UUIDv5 of Pi's id and the kind's name and key, and never changes
- [Line 129](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/keyed-make.test.ts#L129) is another one per Pi, per kind and per key
- [Line 141](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/keyed-make.test.ts#L141) is the id a keyed make makes (`thingIdFor`)
- [Line 147](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/keyed-make.test.ts#L147) of a live thing answers it and makes nothing
- [Line 154](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/keyed-make.test.ts#L154) of a thing deleted makes it again under the same id
- [Line 166](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/keyed-make.test.ts#L166) waits while the earlier thing's retirement runs, then makes it with clean data
- [Line 188](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/keyed-make.test.ts#L188) made twice at once makes one thing
- [Line 194](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/keyed-make.test.ts#L194) given up while it waits makes nothing, and holds no later one back
- [Line 215](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/keyed-make.test.ts#L215) never makes while the sweep of a removed archive retires the earlier thing
- [Line 249](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/keyed-make.test.ts#L249) refuses while an archived thing holds its id
- [Line 264](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/keyed-make.test.ts#L264) is server code's alone: a make over the wire takes no key

### make-policy.test.ts

- [Line 128](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make-policy.test.ts#L128) prepares its input once, hands it to making and writes what it runs as the thing's fact
- [Line 141](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make-policy.test.ts#L141) is refused before making for what device policy denies, nothing prepared
- [Line 148](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make-policy.test.ts#L148) is refused at its commit when the policy narrowed while making ran
- [Line 165](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make-policy.test.ts#L165) takes a keeper's prepared value, checked by the kind's schema, instead of preparing

### make.test.ts

- [Line 177](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L177) are UUIDv7s: workspaces and things made one after another sort in the order they were made
- [Line 189](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L189) makes only what `makes` offers, as its caller (the maker's rows), with `makeThing` granted while it offers anything
- [Line 219](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L219) checks the pair before anything is written or prepared, and again in the commit
- [Line 246](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L246) is refused at the commit when Make went while `making` waited, and `deleted` clears what it prepared
- [Line 291](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L291) refuses, at its commit, a server make whose workspace kind was withdrawn after it was staged: no line
- [Line 321](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L321) refuses a make whose kind was reloaded while its offer was read: the new `making` never gets the old input
- [Line 385](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L385) starts no withdrawn `making` after the pending make was written, and runs no `deleted`
- [Line 438](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L438) refuses a make whose parent went while `making` waited
- [Line 456](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L456) refuses a make whose workspace kind was removed, or its plugin reloaded, while `making` waited
- [Line 486](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L486) refuses a kind's make whose plugin reloaded its hooks (the same declaration) while `making` waited
- [Line 504](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L504) lets another plugin's reload pass: a workspace kind registered beside it, a kind evolved beside it
- [Line 533](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L533) refuses a make into a workspace below a removed one (cut, not swept yet), from server code too
- [Line 550](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L550) keeps a leaf without workspaces; a workspace that holds them takes any workspace kind
- [Line 561](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L561) runs no `deleted` for a refused make whose kind has no `making`: nothing was prepared
- [Line 586](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L586) allows one thing of an override kind per workspace: two racing makes make one
- [Line 597](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L597) writes `making`'s answer in the commit, its own agents' row and the maker's, and starts no `made` job
- [Line 626](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L626) are started only for a phase its kind has a hook for: none, `making` only, `made` only, both
- [Line 681](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L681) an area's make is one commit: no making job is written down
- [Line 694](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L694) a workspace kind with `making` and `deleted` is written down, and a refused commit runs its `deleted`
- [Line 741](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L741) are made in their workspace's make commit, each kind's `making` before it and its `made` after it
- [Line 780](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L780) refuses an unregistered kind, two of one kind and an input its kind refuses: nothing written, the room's `deleted` run
- [Line 806](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L806) a commit refused after the parts' `making` runs every started part's `deleted`, the fixed thing's too
- [Line 826](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L826) a fixed thing's kind's plugin reloaded during its `making` refuses the make; nothing is retried
- [Line 850](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L850) a make keeps the registrations of both fixed kinds checked before the first hook
- [Line 877](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L877) the kind of the requested workspace is captured before waiting for its offer
- [Line 923](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L923) a starter thing (`fixed: false`) is made in the workspace's commit, then an ordinary thing: moved, removed
- [Line 950](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L950) only a workspace kind's `making` names them: the wire's makes take no `fixed`
- [Line 968](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L968) a private make is one commit: Leo, present in Team, never sees the room or its fixed thing

### making-rules.test.ts

- [Line 183](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/making-rules.test.ts#L183) 1, 2: a board by an Editor (the maker Admin of it), not by a Participant (needs Editor)
- [Line 199](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/making-rules.test.ts#L199) 3: a thread by a Participant
- [Line 204](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/making-rules.test.ts#L204) 4, 5: a login by a person at Editor; never by the session's agents (people only)
- [Line 210](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/making-rules.test.ts#L210) 6, 7, 8: Defaults (override) by an Editor where none lives; one here: no second; agents need Admin
- [Line 223](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/making-rules.test.ts#L223) 9: a kind with no `make` never (only its plugin makes it), the owner neither
- [Line 231](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/making-rules.test.ts#L231) 10, 11: no workspace kind in a leaf (a session holds no workspaces); one where workspaces are
- [Line 240](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/making-rules.test.ts#L240) a kind that only shapes workspaces made below: never in a session (people, agents, server code); above it, yes
- [Line 263](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/making-rules.test.ts#L263) a kind that only shapes workspaces made below: a leaf is never made with one (fixed)
- [Line 263](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/making-rules.test.ts#L263) a kind that only shapes workspaces made below: a leaf is never made with one (a starter)
- [Line 289](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/making-rules.test.ts#L289) a kind that only shapes workspaces made below: never moved into a session; into a place holding workspaces, yes
- [Line 304](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/making-rules.test.ts#L304) 15: a kind giving agents no tick, never by agents, though their rung reaches its make
- [Line 309](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/making-rules.test.ts#L309) 18: a fixed thing stays: removing or moving it is refused (`fixedStays`)
- [Line 331](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/making-rules.test.ts#L331) 21-23: a quiet place hides every thing from above, override kinds' too; its own stay; a shown override applies
- [Line 437](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/making-rules.test.ts#L437) 12: a seeded override thing stays in Pi: removing or moving it is refused (`fixedStays`)
- [Line 462](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/making-rules.test.ts#L462) 13: Override here at P by an Editor: it applies at P and below; removing it brings Pi's back
- [Line 483](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/making-rules.test.ts#L483) 13b: an override thing hidden at Q: none from above applies at Q and below, also after a restart
- [Line 513](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/making-rules.test.ts#L513) 25: a private workspace is one commit: Leo, an Editor at P, never sees it
- [Line 548](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/making-rules.test.ts#L548) leave it shared when they make a thing in it, or get a row on a thing living there
- [Line 555](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/making-rules.test.ts#L555) make it Private by a row on a thing living elsewhere, which stays until that row is gone
- [Line 568](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/making-rules.test.ts#L568) make it Private again when an archive brings an outside row of theirs back
- [Line 580](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/making-rules.test.ts#L580) make it Private when a thing they have a row on moves out of it
- [Line 600](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/making-rules.test.ts#L600) is named only on a thing living at or below its workspace, wherever the row is set from
- [Line 610](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/making-rules.test.ts#L610) keeps a thing with such a row where the group may be named: a move out of its subtree is refused
- [Line 627](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/making-rules.test.ts#L627) makes a second one in a place, still offered there, and moves one into a place that has one
- [Line 641](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/making-rules.test.ts#L641) lists every one on the path, Pi's first and the nearest last; each hideable, all hidden by a quiet place

### pending-makes.test.ts

- [Line 102](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts#L102) while `making` waited: the next start runs its kind's `deleted`, and its job settles
- [Line 138](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts#L138) while a fixed thing's `making` waited: the next start runs its kind's `deleted` and the workspace kind's
- [Line 183](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts#L183) a reload of the things plugin while `making` waits: the stopped make is cleaned up, and it makes nothing
- [Line 208](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts#L208) right after the commit (its `making` job not settled yet): the next start runs `made`, no `deleted`
- [Line 241](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts#L241) after the commit: the next start runs `made`
- [Line 262](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts#L262) refused: the make throws, and the store object keeps nothing of it
- [Line 286](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts#L286) five crashes in a row during `made`: it starts again, and in that incarnation waits for new code
- [Line 359](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts#L359) is tried again with backoff until it succeeds, its attempts and last error kept meanwhile (slow)
- [Line 403](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts#L403) waits while its kind's plugin is gone, and runs once it is back
- [Line 418](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts#L418) reads the thing again after waiting for its plugin: removed meanwhile, its hook never starts
- [Line 432](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts#L432) waiting for its plugin, ends when the thing is removed
- [Line 443](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts#L443) a removal of many pending things aborts their `made` in one pass over the runs
- [Line 469](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts#L469) never runs for a thing removed before it succeeded
- [Line 487](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts#L487) is counted: the thing's `deleted` runs again after it settles, and what it wrote late goes
- [Line 530](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts#L530) writes its thing's rows, and per-workspace rows only as updates: the gone workspace's row stays gone
- [Line 594](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts#L594) waits, reported, while the kind's new code can't read its stored input; runs when code that can is back
- [Line 663](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts#L663) runs after the commit, with the new workspace and its parent and no input
- [Line 678](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts#L678) is tried again after a throw, its attempts kept meanwhile
- [Line 697](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts#L697) runs again at the next start after a crash cut it off
- [Line 719](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts#L719) never runs for a refused make
- [Line 731](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts#L731) ends when the workspace is removed, and holds an archive of its subtree back until it ran
- [Line 785](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts#L785) a removal answers after its workspace's running `made` was told: a hook that heeds its signal sends nothing
- [Line 812](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts#L812) a `made` waiting for its plugin never starts for a workspace below a removed one, its line not swept yet
- [Line 863](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts#L863) stores no workspace input; a thing kind of the same name never runs its `made`; the workspace kind's next code does
- [Line 943](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts#L943) a `made` rerun at the next start never runs for a workspace below a removed one, its line not swept yet
- [Line 993](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts#L993) a removal answers once the abort reached its workspace's running `made`, not when the hook's cleanup ends
- [Line 1010](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts#L1010) removing an unrelated workspace never waits for another workspace's `made`
- [Line 1029](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts#L1029) the store ending while an aborted `made` still runs reports both aborts (the cut's and the sweep's), none unhandled
