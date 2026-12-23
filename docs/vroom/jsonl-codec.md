# Durable JSONL records

The [V codec](../../hashish/internal/durable/jsonl_codec.v) validates one complete format-1 record. Call `jsonl_marker` for a commit or `jsonl_sidecar` for a task or document. Pass the line without its LF. Both functions return `!map[string]json2.Any`. The writer `jsonl_line` checks either shape and returns compact UTF-8 JSON with one trailing LF. A trailing CR in an input line counts as JSON whitespace.

```v
marker := durable.jsonl_marker('{"format":1,"type":"commit","seq":1,"writes":[]}')!
assert durable.jsonl_line(marker)! == '{"format":1,"type":"commit","seq":1,"writes":[]}\n'
```

Storage callers must enforce authorization, record ordering, cross-file references, document operation semantics, crash recovery and durability. This codec performs no I/O. Failed calls return `Invalid Durable JSONL record` without echoing any input.

Use [offline recovery](jsonl-recovery.md) to match records to commits and recover a directory.

## Wire contract

The [pinned Pi source](upstream.json) provides the [line writer](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/jsonl/storage.ts#L132), [JSON parser](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/jsonl/storage.ts#L137), [write validator](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/jsonl/storage.ts#L145), [marker parser](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/jsonl/storage.ts#L195), [document validator](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/jsonl/storage.ts#L216) and [sidecar parser](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/durable/src/storage/jsonl/storage.ts#L225). See the [license](PI-LICENSE).

- `format` must equal 1. IDs are signed safe integers from −9,007,199,254,740,991 through 9,007,199,254,740,991. Sequences and document versions are positive safe integers. Ordinals are nonnegative safe integers.
- A marker parser rebuilds `format`, `type` (`commit`), `seq` and `writes` in that order. It preserves every field of each accepted write. An empty writes array is valid.
- A sidecar parser preserves all fields, including extra fields on the envelope. Each `record` has `seq`, `ordinal` and `payload`.
- The writer retains the supplied map's field order. It uses Hashish's compact JSON rendering. JavaScript may order numeric property names differently and can render numbers differently, including signed zero. Compare decoded values when exchanging arbitrary application data.

| Location | Type | Required fields in addition to type |
| --- | --- | --- |
| Write | `conversation`, `entry`, `submission` | `value.id` |
| Write | `task` | `value.id` and `value.state.status` equal to `terminal` |
| Write | `document.retire` | `id` |
| Write | `task.sidecar`, `document.change` | `id` and `ordinal` |
| Write | `document.create` | `record.id` and `ordinal` |
| Payload | `task` | `value.id` and a `value.state` object. Only a status of `terminal` is excluded, so a missing status passes this check. |
| Payload | `document` | `id`, `content.version` and either `content.kind` set to `base` with an object `value` or `delta` with an array `ops` in `content` |

## Bounds and evidence

Hashish limits a line to 4,194,304 bytes before LF, 64 nested containers and 65,536 JSON values, counting the root and all containers. Object keys contribute bytes only. The reader rejects raw LF, malformed UTF-8, unpaired surrogate escapes, duplicate keys at any depth including escaped spellings, and nonfinite numbers. The writer checks native strings, keys and numeric values before encoding, rejects native dates and rechecks the final byte count after escaping.

The [generator](../../scripts/vroom-jsonl-codec-conformance.mjs) checks the pinned Durable Git tree, extracts the two parsers and their dependencies from the committed sources, and runs them with Pi's writer. The [V tests](../../hashish/internal/durable/jsonl_codec_test.v) replay the resulting [688 cases](../../hashish/internal/durable/testdata/pi-jsonl-codec.json) offline. They check exact output bytes for every mutually accepted record, a second round trip, and sanitized errors for all refusals.

| Record | Probes | Rejected by both | Identical output | Additional V refusals |
| --- | ---: | ---: | ---: | ---: |
| Marker | 391 | 305 | 79 | 7 |
| Sidecar | 297 | 251 | 39 | 7 |

The 14 intentional differences cover eight duplicate keys, two raw line feeds, two overflowing numbers and two lone surrogate escapes. Native tests also cover malformed byte strings, nonfinite native numbers and the byte, depth and value limits.

Run from the Hashish root with Node 24 for the optional fixture check. The V tests need only the checked-in fixture.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-jsonl-codec-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc hashish/internal/durable/jsonl_codec_test.v
HASHISH_JSONL_CODEC_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/jsonl_codec_test.v
```

## Local measurement

One shared Linux x86_64 host with V 0.5.3 `396bde5` and GCC 14.2.0 ran 10 warmups and 100 timed samples per record. Each sample parses, validates and re-encodes a synthetic line in memory. The test checks the output bytes outside the timed interval. These nearest-rank percentiles describe a single run and exclude storage latency.

| Input | Bytes before LF | p50 ms | p95 ms | p99 ms |
| --- | ---: | ---: | ---: | ---: |
| Commit with 128 entries | 14,661 | 2.515 | 3.790 | 9.294 |
| Document base with 64 KiB of text | 65,679 | 1.832 | 3.212 | 3.838 |

<details>
<summary>Raw marker samples in nanoseconds</summary>

```text
3349739 3045874 3789815 2935374 3015795 2425379 2950525 2375528 2501024 2554766
2574845 2428060 2428312 2362169 2380582 2394800 2307086 2231878 2396300 2619857
2514845 2837750 2462564 3485159 3189152 2510044 2585158 2598457 2387339 2528217
2652454 2613553 2391475 2473816 2333245 2811311 2988785 3306638 2716354 2724191
2414720 2424548 2509668 2421875 2425046 2470557 2426562 2417359 2289189 2294666
4567649 2053891 2131094 2256457 2137882 2134204 2012916 2044269 2146824 2233057
2138711 2555421 2326601 2613161 4329609 3140320 2445692 2388569 59189472 2509075
2424672 2774279 8618404 3420599 2754354 2294346 2705525 3224514 2909160 2816377
3125067 2774343 3560977 3090117 2949740 2245031 2454616 2551891 3575900 2879816
2230172 2537521 2149749 2793866 9293991 3196129 2348121 2483624 2564463 2750098
```

</details>

<details>
<summary>Raw sidecar samples in nanoseconds</summary>

```text
1577213 1601724 2100881 1835363 2305002 2198583 2299839 1772997 3780608 3681708
2089498 2152341 3710008 1730649 2179256 1616554 1751122 1539977 1595443 2235225
1690845 1669447 1572040 2275508 2131925 2267653 1654845 2132773 1832537 1787094
1617037 1832127 1669233 1870041 1496511 1923695 1682701 1620480 1503885 1674811
3872618 2289894 1983930 2728032 3212224 1802296 1629877 2247679 2016722 1817572
3838488 3082902 1649834 2140863 2275955 2690242 2040862 1777990 1650708 1968013
1520376 2728394 1614852 1697412 1647233 1838046 1592012 1661503 1845708 2061328
2026895 1552526 2131097 1592131 1904375 1723143 1969486 1760227 1564131 1758185
1860408 1842371 1660690 2219663 1599003 1579608 1608518 1731335 1570376 1580653
1985186 1656253 1560259 1724135 2791668 2161000 1878771 1779185 1957037 2118108
```

</details>
