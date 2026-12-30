# Things request coverage

**105 of 119 callbacks** have a pinned fixture and a V replay. 14 callbacks remain open. These counts track the Things request tests only. See [quality checks](quality.md#elevation-requests) for run results and the limits of the test host.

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
| [request-thing](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-thing.test.ts) | 14 | 0 | Open |
| [request-type](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-type.test.ts) | 5 | 5 | [V test](../../hashish/testing/request_inbox_test.v) · [trace](../../hashish/testing/testdata/request_inbox.json) |
| [request-workspace](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-workspace.test.ts) | 5 | 5 | [V test](../../hashish/testing/requests_test.v) · [trace](../../hashish/testing/testdata/requests.json) |

## Make requests (14)

- [Line 204](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-thing.test.ts#L204) checks suggestions before storing them and accepts only a name for an interface
- [Line 216](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-thing.test.ts#L216) reads the original version's Make targets and choices unchanged
- [Line 223](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-thing.test.ts#L223) is not available through the public generic raise
- [Line 236](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-thing.test.ts#L236) binds a concrete request to the exact kind and workspace, using the respondent as maker
- [Line 275](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-thing.test.ts#L275) freezes people with Make for an interface and rejects an unrelated or currently forbidden choice
- [Line 291](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-thing.test.ts#L291) revokes the response tick when a frozen recipient can no longer Make the requested kind
- [Line 304](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-thing.test.ts#L304) does not reinterpret an exact kind as an interface after a reload
- [Line 339](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-thing.test.ts#L339) rechecks Make for the chosen kind at commit, even if the person can still make another implementation
- [Line 365](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-thing.test.ts#L365) bad Make input, a failing hook and a failed final write leave no thing or response
- [Line 404](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-thing.test.ts#L404) commits one thing and one response across two prepared competitors and replay after reopening
- [Line 459](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-thing.test.ts#L459) decline settles without making anything and a late answer cannot make a thing
- [Line 470](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-thing.test.ts#L470) a Make decline rechecks expiry at commit
- [Line 493](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-thing.test.ts#L493) expiry before commit leaves no thing and retires the preparation
- [Line 528](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-thing.test.ts#L528) retries the worker invocation and projects only status and dates

## Reproduce

```sh
node scripts/vroom-inventory.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-request-rules-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-requests-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-request-inbox-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-session-requests-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-request-elevation-conformance.mjs ../pi --check
v -cc gcc -cflags -pipe hashish/testing/request_rules_test.v
v -cc gcc -cflags -pipe hashish/testing/requests_test.v
v -cc gcc -cflags -pipe hashish/testing/request_inbox_test.v
v -cc gcc -cflags -pipe hashish/testing/session_requests_test.v
v -cc gcc -cflags -pipe hashish/testing/request_elevation_test.v
```
