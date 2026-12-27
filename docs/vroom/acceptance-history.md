# Earlier Vroom measurements

These five acceptance checks use recorded runs. Each result applies to the stated environment and revision. Current CI runs the tests linked from the [acceptance matrix](acceptance.md).

## Restart

09.09 · Host background execution · [Hashish 2dd412b](https://github.com/HashWarlock/hashish/commit/2dd412b23d9d8f29a556894cc3a3391dc64d9617)

A signed-in product worker ran in the background with the map closed. A replacement received only the product directory. It discovered the interrupted job after lease expiry, reused the saved result and completed the original task with a single reply. The process is launched by its parent. OS service installation and automatic boot remain open.

```text
Stopped after create, tool_search, generate, claim, tool_intent, tool_result
Restarted after 120135 ms with events create, tool_search, generate, claim, tool_intent, tool_result, claim, respond
Viewer-free worker restart passed. One read, one reply, two accepted charges and an identical provider retry.
✔ viewer-free Vroom worker restart with a saved result (177192.295819ms)
ℹ tests 1
ℹ suites 0
ℹ pass 1
ℹ fail 0
ℹ cancelled 0
ℹ skipped 0
ℹ todo 0
ℹ duration_ms 177543.59411
```

## Rounds

09.14 · Continue general tool loops · [Hashish 2dd412b](https://github.com/HashWarlock/hashish/commit/2dd412b23d9d8f29a556894cc3a3391dc64d9617)

One signed-in turn called three distinct approved tools. The query returned the ID for page lookup. The page hash selected evidence for a brief. Matching call IDs and result ordering survived each handoff. One final response, no additional execution on replay. Scope covers three sequential native read-only catalog tools.

```text
After three calls create, tool_search, tool_search, tool_search, generate, claim, tool_intent, tool_result, tool_intent, tool_result, tool_intent, tool_result, respond
Approved query, page and brief used the same record. Three distinct tools, four requests, one answer. Receipt replay made no additional calls.
✔ three distinct authorized catalog reads and one reply (46224.022282ms)
ℹ tests 1
ℹ suites 0
ℹ pass 1
ℹ fail 0
ℹ cancelled 0
ℹ skipped 0
ℹ todo 0
ℹ duration_ms 46527.494764
```

## Intent

09.15 · Recover interrupted tool loops · [Hashish 2dd412b](https://github.com/HashWarlock/hashish/commit/2dd412b23d9d8f29a556894cc3a3391dc64d9617)

Stopped two signed-in runs at the committed tool_intent, before a result. A current revocation stopped one. The approved one resumed once and spent one read. Native tests and the replay contract cover unsafe stored policy. Scope covers read-only catalog tools.

```text
Stopped a test process after a safe intent, before any result. Remaining lease in ms 88619
Stopped a test process after a safe intent, before any result. Remaining lease in ms 88651
With current access revoked, no result, reply, successful read or new provider request.
With current access approved create, tool_search, generate, claim, tool_intent, claim, tool_result, respond
One authorized read after the two interruptions. Terminal replay did not spend another call.
✔ interruption after intent and current access checks (193564.619519ms)
ℹ tests 1
ℹ suites 0
ℹ pass 1
ℹ fail 0
ℹ cancelled 0
ℹ skipped 0
ℹ todo 0
ℹ duration_ms 194194.903236
```

## Output

12.04 · Verify output across runtimes · [Hashish 2dd412b](https://github.com/HashWarlock/hashish/commit/2dd412b23d9d8f29a556894cc3a3391dc64d9617)

All seven pinned OutputBuffer cases and the 17 stored stream fixtures ran in Node and offline Chromium on Linux. V matched the accepted steps, stored byte counts, retained text bytes, dropped bytes and dropped lines across 27 streams and 2,361 snapshots. No claim about other browsers or simultaneous process pipes.

```json
{
  "revision": "24110871cb139a4a4cfb77fcec32cc6ceb147708",
  "node": "v24.22.3",
  "chromium": "156.0.8078.79",
  "offline": true,
  "tests": 7,
  "pinned": {
    "streams": 10,
    "steps": 4214,
    "snapshots": 2246
  },
  "additional": {
    "streams": 17,
    "steps": 115,
    "snapshots": 115
  },
  "total": {
    "streams": 27,
    "steps": 4329,
    "snapshots": 2361
  },
  "result": "V matched 27 streams, 4329 input steps, 2361 snapshots."
}
```

## Catalog

16.01 · Measure larger product catalogs · [Hashish 726c16e](https://github.com/HashWarlock/hashish/commit/726c16e032a61b466b87743865763da38b7f8087)

In-process V map on Linux x64 with a test identity and real policy, stores and search. Checked every component and room across 16 products at 16, 256, 1,024 and 4,096 components. Timings include JSON encoding. Network, OAuth and browser timing are separate.

### 16 components

Across 16 products and 48 rooms, each operation ran 32 times. Peak process memory was 37.65 MiB.

| Operation | p50 ms | p95 ms | p99 ms | Maximum ms | Largest reply in bytes | Errors | Omissions |
|---|---:|---:|---:|---:|---:|---:|---:|
| create | 49.3810 | 60.1349 | 60.8745 | 60.8745 | 149 | 0 | 0 |
| search | 69.9709 | 94.9498 | 100.7756 | 100.7756 | 224 | 0 | 0 |
| pin | 49.2083 | 61.8610 | 63.7807 | 63.7807 | 146 | 0 | 0 |
| context | 53.2522 | 67.7026 | 68.2102 | 68.2102 | 8456 | 0 | 0 |
| refresh | 662.5571 | 791.6733 | 793.5246 | 793.5246 | 163295 | 0 | 0 |

### 256 components

Across 16 products and 48 rooms, each operation ran 32 times. Peak process memory was 46.16 MiB.

| Operation | p50 ms | p95 ms | p99 ms | Maximum ms | Largest reply in bytes | Errors | Omissions |
|---|---:|---:|---:|---:|---:|---:|---:|
| create | 52.3821 | 87.5250 | 144.7012 | 144.7012 | 149 | 0 | 0 |
| search | 80.2743 | 114.6322 | 115.1422 | 115.1422 | 224 | 0 | 0 |
| pin | 56.2690 | 69.9367 | 74.9194 | 74.9194 | 146 | 0 | 0 |
| context | 55.7614 | 101.4787 | 112.7104 | 112.7104 | 8461 | 0 | 0 |
| refresh | 748.0355 | 974.6338 | 992.2789 | 992.2789 | 231359 | 0 | 0 |

### 1,024 components

Across 16 products and 48 rooms, each operation ran 32 times. Peak process memory was 71.74 MiB.

| Operation | p50 ms | p95 ms | p99 ms | Maximum ms | Largest reply in bytes | Errors | Omissions |
|---|---:|---:|---:|---:|---:|---:|---:|
| create | 60.0513 | 84.1335 | 88.9279 | 88.9279 | 149 | 0 | 0 |
| search | 94.0759 | 117.9932 | 118.0573 | 118.0573 | 224 | 0 | 0 |
| pin | 58.2732 | 91.4623 | 97.9053 | 97.9053 | 146 | 0 | 0 |
| context | 63.8885 | 106.9888 | 181.6931 | 181.6931 | 8461 | 0 | 0 |
| refresh | 872.5274 | 1018.0474 | 1072.3796 | 1072.3796 | 451007 | 0 | 0 |

### 4,096 components

Across 16 products and 48 rooms, each operation ran 32 times. Peak process memory was 183.34 MiB.

| Operation | p50 ms | p95 ms | p99 ms | Maximum ms | Largest reply in bytes | Errors | Omissions |
|---|---:|---:|---:|---:|---:|---:|---:|
| create | 93.5600 | 174.4373 | 179.1102 | 179.1102 | 149 | 0 | 0 |
| search | 163.2318 | 570.5468 | 666.4951 | 666.4951 | 224 | 0 | 0 |
| pin | 93.6618 | 157.7554 | 178.8468 | 178.8468 | 146 | 0 | 0 |
| context | 95.2743 | 210.2173 | 212.0156 | 212.0156 | 8466 | 0 | 0 |
| refresh | 1463.5015 | 2127.1845 | 2168.2781 | 2168.2781 | 1339583 | 0 | 0 |
