# Translation catalog review

The [V catalog checks](../../hashish/internal/chord/catalog_freshness.v) help a translator find missing text and decide which catalogs to revisit after an English edit. They model Roam's [translations plugin](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/translations) at the [pinned revision](upstream.json). See the [Pi license](PI-LICENSE).

## Check one language

Use `review_catalogs` with the target locale, the ordered English declarations and one language's catalogs. Supply keys in declaration order. Each `CatalogWord` represents a literal or an opaque formatter. The program never executes the source text.

- `missing` preserves English source and key order. A key needs a translation when it is absent, its literal is empty or it changes between a literal and a function. Spaces count as text. The review includes the declaring file and original English value. `shown()` removes type-stripping padding and body indentation from formatter source for the translator.
- `duplicates`, `unknown` and `wrong_locale` identify structural problems. The last catalog for a repeated namespace supplies the key check. A wrong locale is reported independently.
- `obsolete` is a Hashish addition. It identifies extra keys in known namespaces. They do not appear in Roam's untranslated list.
- `review_plugin_texts` compares names with the built-in plugin inventory and checks for missing or blank titles and descriptions.

For Vroom's [literal catalogs](translations.md), pass `review_translation_patches` the English declarations and the selected patches for one locale. It checks the first catalog of each nonempty source against what that language provides directly. Runtime fallback can display English while a key still needs translation.

`roam_catalog_languages()` returns the seven declared languages in order. This inventory describes the reference page. It does not change the Vroom UI, agent instructions or prompts.

| Locale | Language |
| --- | --- |
| `de` | German |
| `ja` | Japanese |
| `zh-Hans` | Simplified Chinese |
| `zh-Hant` | Traditional Chinese |
| `ko` | Korean |
| `es` | Spanish |
| `fr` | French |

## Review edit history

`catalog_freshness` accepts facts from a trusted history reader. The check is advisory. Even an English comment change can flag a catalog.

| Field | Evidence |
| --- | --- |
| `committed` | The translated file has a last commit. New files have no stale warning. |
| `later` | At least one English change occurred between the translated file's last commit and HEAD. |
| `english_dirty` | The English file has staged or unstaged changes. |
| `catalog_dirty` | The translated file has staged or unstaged changes. |

For committed catalogs, `pending` means only the English file has uncommitted edits. `stale` is true for either a later commit or a pending edit. Editing both files clears the pending flag while a later English commit still counts. This V module does not run Git or collect diffs.

## Pinned comparison

Run with Node 24 and a local Pi checkout containing the pinned commit.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-catalog-freshness-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc hashish/internal/chord/catalog_freshness_test.v
```

The [generator](../../scripts/vroom-catalog-freshness-conformance.mjs) checks the Roam tree ID and reads its Git blobs. It evaluates the pinned catalog declarations in memory with a stand-in for plugin message registration. It verifies all 41 English sources, 3,420 keys including 724 formatters, 23,940 translated entries and 308 plugin title and description pairs across seven languages. At this revision every key has a nonempty translation of the expected form and there are no extra keys. This check cannot assess translation quality or formatter results.

The [fixture](../../hashish/internal/chord/testdata/pi-catalog-freshness.json) records names and forms instead of distributing the translated strings. The [V replay](../../hashish/internal/chord/catalog_freshness_test.v) uses representative nonempty values with those forms. It checks 287 deliberate faults against `untranslated` in `sources.ts`, 16 simulated history combinations against `stale.ts` and six source formatting examples against `english.ts`. Separate V assertions cover obsolete keys, plugin label errors, fallback isolation, duplicates, unknown namespaces and locale mismatches. The history comparison uses a controlled Git adapter. It makes no claim about the age of live files.

## Local scan timing

Set `HASHISH_CATALOG_FRESHNESS_BENCH=1` before running the V test to emit a JSON sample. The timed operation reviews one locale's 41 catalogs, including 41 missing or malformed entries and 41 extra keys. It excludes compilation, fixture preparation, Git access and rendering.

The Linux x64 GCC run under shared build load measured a median of **1.406 ms**, p95 of **2.230 ms** and p99 of **2.405 ms**. These are nearest ranks after ten warmups. The sample is a local observation, with no cross-platform comparison.

<details>
<summary>100 samples in collection order, nanoseconds</summary>

```text
971442 1059981 843300 979046 913045 1004379 983349 957013 868950 1043747
869987 850042 836680 909726 870235 1603509 1030875 1002337 1074362 938911
946097 1079297 1400785 1034436 995173 1020049 892605 828048 1219684 1091285
1186198 1380106 1317668 1544619 1914401 2029343 1223756 2326662 1350460 1972600
1161888 1276912 1548174 1409732 1619925 1880054 1554930 1443669 1428156 1484200
1690309 1216077 1339352 1542313 1529513 1271009 1396158 1553021 1392150 2400343
1415348 1751365 1746940 1760455 1784465 1327912 1405727 1722148 1542897 1599217
1804303 1675787 2276904 1411125 2093751 1649481 1257585 1456407 1601858 1742555
2230056 1497418 1157167 1324432 1297854 1423637 1542567 1589035 1511492 1578820
1630634 1344300 1549215 1235652 1490126 1422029 13486713 2404664 1412225 1011234
```

</details>
