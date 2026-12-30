# Item and workspace creation coverage

**87 of 109 core callbacks** have direct replays. The Harness plugin has a separate row. Each entry requires the pinned title, source line, a trace with steps and a V test that reads it. Related checks in other suites can exercise the same code.

See [results and scope](quality.md#creation-permissions-and-visibility) for executed tests. The [inventory](../../scripts/vroom-creation-coverage.mjs) checks coverage independently of execution. It counts both variants of the leaf rule.

| Source file | Callbacks | In replay | Remaining | Evidence |
| --- | ---: | ---: | ---: | --- |
| [test/things/held-make.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/held-make.test.ts) | 1 | 1 | 0 | [V test](../../hashish/testing/agent_creation_test.v) · [trace](../../hashish/testing/testdata/agent_creation.json) |
| [test/things/keyed-make.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/keyed-make.test.ts) | 11 | 11 | 0 | [V test](../../hashish/testing/server_make_test.v) · [trace](../../hashish/testing/testdata/server_make.json) |
| [test/things/make-policy.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make-policy.test.ts) | 4 | 4 | 0 | [V test](../../hashish/testing/server_make_test.v) · [trace](../../hashish/testing/testdata/server_make.json) |
| [test/things/make-workspace-tool.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make-workspace-tool.test.ts) | 2 | 2 | 0 | [V test](../../hashish/testing/agent_creation_test.v) · [trace](../../hashish/testing/testdata/agent_creation.json) |
| [test/things/make.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts) | 28 | 6 | 22 | [V test](../../hashish/testing/server_make_test.v) · [trace](../../hashish/testing/testdata/server_make.json) |
| [test/things/makes.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/makes.test.ts) | 10 | 10 | 0 | [V test](../../hashish/internal/roomroles/creation_test.v) · [trace](../../hashish/internal/roomroles/testdata/creation_offers.json) |
| [test/things/making-rules.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/making-rules.test.ts) | 25 | 25 | 0 | [V test](../../hashish/testing/making_rules_test.v) · [trace](../../hashish/testing/testdata/making_rules.json) |
| [test/things/pending-makes.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts) | 28 | 28 | 0 | [V test](../../hashish/testing/pending_makes_test.v) · [trace](../../hashish/testing/testdata/pending_makes.json) |
| [plugins/harness/test/agent-make.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/harness/test/agent-make.test.ts) | 8 | 8 | 0 | [V test](../../hashish/testing/agent_creation_test.v) · [trace](../../hashish/testing/testdata/agent_creation.json) |

## Remaining callbacks

### make.test.ts

- [Line 189](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L189) makes only what `makes` offers, as its caller (the maker's rows), with `makeThing` granted while it offers anything
- [Line 219](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L219) checks the pair before anything is written or prepared, and again in the commit
- [Line 246](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L246) is refused at the commit when Make went while `making` waited, and `deleted` clears what it prepared
- [Line 291](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L291) refuses, at its commit, a server make whose workspace kind was withdrawn after it was staged: no line
- [Line 321](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L321) refuses a make whose kind was reloaded while its offer was read: the new `making` never gets the old input
- [Line 385](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L385) starts no withdrawn `making` after the pending make was written, and runs no `deleted`
- [Line 456](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L456) refuses a make whose workspace kind was removed, or its plugin reloaded, while `making` waited
- [Line 504](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L504) lets another plugin's reload pass: a workspace kind registered beside it, a kind evolved beside it
- [Line 533](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts#L533) refuses a make into a workspace below a removed one (cut, not swept yet), from server code too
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
