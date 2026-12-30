# Things request coverage

**72 of 119 callbacks** have a pinned fixture and a V replay. 47 callbacks remain open. These counts track the Things request tests only. See [quality checks](quality.md#worker-session-requests) for run results and the limits of the test host.

The [inventory](../../scripts/vroom-request-coverage.mjs) checks file names, callback titles, loop variants, trace revisions and source locations where recorded. Run the comparisons and V tests separately to verify behavior.

| Pi test file | Callbacks | In replay | Evidence |
| --- | ---: | ---: | --- |
| [request-answer](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-answer.test.ts) | 5 | 5 | [V test](../../hashish/testing/requests_test.v) · [trace](../../hashish/testing/testdata/requests.json) |
| [request-elevation](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts) | 33 | 0 | Open |
| [request-inbox](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-inbox.test.ts) | 9 | 9 | [V test](../../hashish/testing/request_inbox_test.v) · [trace](../../hashish/testing/testdata/request_inbox.json) |
| [request-lifecycle](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-lifecycle.test.ts) | 13 | 13 | [V test](../../hashish/testing/requests_test.v) · [trace](../../hashish/testing/testdata/requests.json) |
| [request-raise](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-raise.test.ts) | 12 | 12 | [V test](../../hashish/testing/requests_test.v) · [trace](../../hashish/testing/testdata/requests.json) |
| [request-rules](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-rules.test.ts) | 4 | 4 | [V test](../../hashish/testing/request_rules_test.v) · [trace](../../hashish/testing/testdata/request_rules.json) |
| [request-server](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-server.test.ts) | 3 | 3 | [V test](../../hashish/testing/request_inbox_test.v) · [trace](../../hashish/testing/testdata/request_inbox.json) |
| [request-session](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-session.test.ts) | 16 | 16 | [V test](../../hashish/testing/session_requests_test.v) · [trace](../../hashish/testing/testdata/session_requests.json) |
| [request-thing](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-thing.test.ts) | 14 | 0 | Open |
| [request-type](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-type.test.ts) | 5 | 5 | [V test](../../hashish/testing/request_inbox_test.v) · [trace](../../hashish/testing/testdata/request_inbox.json) |
| [request-workspace](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-workspace.test.ts) | 5 | 5 | [V test](../../hashish/testing/requests_test.v) · [trace](../../hashish/testing/testdata/requests.json) |

## Elevation requests (33)

- [Line 173](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L173) only the worker raises an elevation ask, and its authenticated session is the one elevated
- [Line 202](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L202) an elevation ask names the asking session or a live workspace above it
- [Line 213](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L213) an elevation ask takes no explicit recipients
- [Line 227](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L227) an elevation ask needs a reason of 1 to 500 characters
- [Line 239](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L239) pending elevation asks join by session and workspace, not by attempt; a closed one captures no new ask
- [Line 250](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L250) an elevation ask replaces an expired pending one without waiting for the deadline loop
- [Line 262](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L262) freezes Admins at the asked place, the owner only as fallback, and revokes response authority on demotion
- [Line 296](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L296) addresses a person Admin by an elevation alone at the asked place; its Take back revokes their response
- [Line 323](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L323) approval writes the elevation (the approver's, its end, the request), Privacy and the settlement together
- [Line 345](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L345) an addressee no longer holding Share where it was granted sees only settlement status
- [Line 369](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L369) an answer needs Share at its place, the asked one or one below it on the session's path, and an end ahead
- [Line 391](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L391) an answer won't grant after the session moves off the asked path
- [Line 401](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L401) approval leaves the agents' role row at the place as it was, the elevation on top
- [Line 414](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L414) racing answers commit one elevation
- [Line 425](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L425) a decline closes the ask without an elevation or a Private transition
- [Line 433](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L433) expiry at the committing turn rolls back the staged elevation, Privacy and response
- [Line 456](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L456) a role ask is no longer raised
- [Line 472](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L472) tells the agents of an elevation's end by its time and of another's Take back, never of their own drop
- [Line 492](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L492) a retry of an invocation answers the request it raised, approved since, never a new ask
- [Line 504](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L504) tells the agents of an end their store recorded but went down before telling
- [Line 536](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L536) tells the agents of an end that came while the store was closed, once it is open
- [Line 560](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L560) places an end in the conversation chosen at its first try, a retry after main changed too
- [Line 592](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L592) tells the agents of an end while the grant's place is archived, and of their place's removal
- [Line 622](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L622) tells two ends in one millisecond apart
- [Line 640](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L640) asks the request access again as an elevation is granted or goes, never as only its end changes
- [Line 652](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L652) a first ask renews nothing; one after an approval renews it, wherever and however long ago
- [Line 668](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L668) a declined or expired ask renews nothing, nor hides the approval before it
- [Line 689](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L689) forgets what a session renews with the session
- [Line 701](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L701) forgets what an archived session renews when a place above it is removed
- [Line 713](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L713) shows a renewal's place only to an answerer holding Share there
- [Line 786](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L786) finishes a removal cut short by a crash as the store starts again, clearing what is left below
- [Line 804](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L804) tells the agents of their place's removal by name, an end passed while a crash held up the sweep
- [Line 827](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/request-elevation.test.ts#L827) tells no archived session of an end a restore sweeps, a live one of its archived place's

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
v -cc gcc -cflags -pipe hashish/testing/request_rules_test.v
v -cc gcc -cflags -pipe hashish/testing/requests_test.v
v -cc gcc -cflags -pipe hashish/testing/request_inbox_test.v
v -cc gcc -cflags -pipe hashish/testing/session_requests_test.v
```
