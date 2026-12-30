# Things request coverage

**119 of 119 callbacks** have a pinned fixture and a V replay. These counts track the Things request tests only. See [quality checks](quality.md#make-requests) for run results and the limits of the test host.

The [inventory](../../scripts/vroom-request-coverage.mjs) checks file names, callback titles, loop variants, trace revisions and source locations where recorded. Run the comparisons and V tests separately to verify behavior.

| Pi test file | Callbacks | In replay | Evidence |
| --- | ---: | ---: | --- |
| [request-answer](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-answer.test.ts) | 5 | 5 | [V test](../../hashish/testing/requests_test.v) · [trace](../../hashish/testing/testdata/requests.json) |
| [request-elevation](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts) | 33 | 33 | [V test](../../hashish/testing/request_elevation_test.v) · [trace](../../hashish/testing/testdata/request_elevation.json) |
| [request-inbox](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-inbox.test.ts) | 9 | 9 | [V test](../../hashish/testing/request_inbox_test.v) · [trace](../../hashish/testing/testdata/request_inbox.json) |
| [request-lifecycle](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-lifecycle.test.ts) | 13 | 13 | [V test](../../hashish/testing/requests_test.v) · [trace](../../hashish/testing/testdata/requests.json) |
| [request-raise](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-raise.test.ts) | 12 | 12 | [V test](../../hashish/testing/requests_test.v) · [trace](../../hashish/testing/testdata/requests.json) |
| [request-rules](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-rules.test.ts) | 4 | 4 | [V test](../../hashish/testing/request_rules_test.v) · [trace](../../hashish/testing/testdata/request_rules.json) |
| [request-server](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-server.test.ts) | 3 | 3 | [V test](../../hashish/testing/request_inbox_test.v) · [trace](../../hashish/testing/testdata/request_inbox.json) |
| [request-session](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-session.test.ts) | 16 | 16 | [V test](../../hashish/testing/session_requests_test.v) · [trace](../../hashish/testing/testdata/session_requests.json) |
| [request-thing](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-thing.test.ts) | 14 | 14 | [V test](../../hashish/testing/request_thing_test.v) · [trace](../../hashish/testing/testdata/request_thing.json) |
| [request-type](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-type.test.ts) | 5 | 5 | [V test](../../hashish/testing/request_inbox_test.v) · [trace](../../hashish/testing/testdata/request_inbox.json) |
| [request-workspace](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-workspace.test.ts) | 5 | 5 | [V test](../../hashish/testing/requests_test.v) · [trace](../../hashish/testing/testdata/requests.json) |

## Reproduce

```sh
node scripts/vroom-inventory.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-request-rules-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-requests-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-request-inbox-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-session-requests-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-request-elevation-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-request-thing-conformance.mjs ../pi --check
v -cc gcc -cflags -pipe hashish/testing/request_rules_test.v
v -cc gcc -cflags -pipe hashish/testing/requests_test.v
v -cc gcc -cflags -pipe hashish/testing/request_inbox_test.v
v -cc gcc -cflags -pipe hashish/testing/session_requests_test.v
v -cc gcc -cflags -pipe hashish/testing/request_elevation_test.v
v -cc gcc -cflags -pipe hashish/testing/request_thing_test.v
```
