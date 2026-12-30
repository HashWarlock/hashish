# Workspace list and menu coverage

**99 of 99 cases** have direct V replays across these four files. The label component uses four parameterized cases. Its hooks and rendered elements run in stand-ins. See [executed checks](quality.md#workspace-item-lists-and-the-new-menu) for the scope of the comparison.

| Pinned file | Cases | In replay | Left | Evidence |
|---|---:|---:|---:|---|
| [test/things/list-objects.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/list-objects.test.ts) | 68 | 68 | 0 | [V test](../../hashish/testing/item_lists_test.v) · [Trace](../../hashish/testing/testdata/item_lists.json) · [Sharing](../../hashish/testing/sharing_test.v) · [Trace](../../hashish/testing/testdata/sharing.json) |
| [test/things/override-state.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/things/override-state.test.ts) | 11 | 11 | 0 | [V test](../../hashish/testing/creation_page_test.v) · [Trace](../../hashish/testing/testdata/creation_page.json) |
| [plugins/things/test/add-offers.test.ts](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/things/test/add-offers.test.ts) | 16 | 16 | 0 | [V test](../../hashish/testing/creation_page_test.v) · [Trace](../../hashish/testing/testdata/creation_page.json) |
| [plugins/things/test/from-label.stand-ins.test.tsx](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/things/test/from-label.stand-ins.test.tsx) | 4 | 4 | 0 | [V test](../../hashish/testing/item_lists_test.v) · [Trace](../../hashish/testing/testdata/item_lists.json) |

All original cases in these four files have matching traces. This inventory covers 22 item and 46 sharing cases in the list suite. Four sharing cases use raw cache inputs. The other 42 use a signed V test host. The [acceptance ledger](acceptance.md) tracks the remaining integration, plugin and device work.
