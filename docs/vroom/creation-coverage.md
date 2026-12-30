# Item and workspace creation coverage

**109 of 109 core callbacks** have direct replays. The Harness plugin has a separate row. Each entry requires the pinned title, source line, a trace with steps and a V test that reads it. Related checks in other suites can exercise the same code.

See [results and scope](quality.md#signed-creation-and-atomic-workspace-parts) for executed tests. The [inventory](../../scripts/vroom-creation-coverage.mjs) checks coverage independently of execution. It counts both variants of the leaf rule.

| Source file | Callbacks | In replay | Remaining | Evidence |
| --- | ---: | ---: | ---: | --- |
| [test/things/held-make.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/held-make.test.ts) | 1 | 1 | 0 | [V test](../../hashish/testing/agent_creation_test.v) · [trace](../../hashish/testing/testdata/agent_creation.json) |
| [test/things/keyed-make.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/keyed-make.test.ts) | 11 | 11 | 0 | [V test](../../hashish/testing/server_make_test.v) · [trace](../../hashish/testing/testdata/server_make.json) |
| [test/things/make-policy.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make-policy.test.ts) | 4 | 4 | 0 | [V test](../../hashish/testing/server_make_test.v) · [trace](../../hashish/testing/testdata/server_make.json) |
| [test/things/make-workspace-tool.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make-workspace-tool.test.ts) | 2 | 2 | 0 | [V test](../../hashish/testing/agent_creation_test.v) · [trace](../../hashish/testing/testdata/agent_creation.json) |
| [test/things/make.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/make.test.ts) | 28 | 28 | 0 | [V test](../../hashish/testing/server_make_test.v) · [trace](../../hashish/testing/testdata/server_make.json), [V test](../../hashish/testing/composite_test.v) · [trace](../../hashish/testing/testdata/composite.json) |
| [test/things/makes.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/makes.test.ts) | 10 | 10 | 0 | [V test](../../hashish/internal/roomroles/creation_test.v) · [trace](../../hashish/internal/roomroles/testdata/creation_offers.json) |
| [test/things/making-rules.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/making-rules.test.ts) | 25 | 25 | 0 | [V test](../../hashish/testing/making_rules_test.v) · [trace](../../hashish/testing/testdata/making_rules.json) |
| [test/things/pending-makes.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/pending-makes.test.ts) | 28 | 28 | 0 | [V test](../../hashish/testing/pending_makes_test.v) · [trace](../../hashish/testing/testdata/pending_makes.json) |
| [plugins/harness/test/agent-make.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/harness/test/agent-make.test.ts) | 8 | 8 | 0 | [V test](../../hashish/testing/agent_creation_test.v) · [trace](../../hashish/testing/testdata/agent_creation.json) |

Every callback in these files has a replay. Other plugin APIs and production hosts are tracked separately in [acceptance](acceptance.md).
