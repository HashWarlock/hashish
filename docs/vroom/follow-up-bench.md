# Follow-up persistence measurements

The [opt-in V benchmark](../../hashish/internal/durable/follow_up_bench_test.v) measures two [follow-up operations](../../hashish/internal/durable/follow_up.v) on a disposable SQLite store. Each call includes the reads, validation and commit performed inside Durable. Chord uses SQLite `synchronous = FULL`.

| Operation | Samples | p50 (ms) | p95 (ms) | p99 (ms) |
| --- | ---: | ---: | ---: | ---: |
| Place a follow-up using a historical answer | 100 | 5.741 | 11.646 | 17.930 |
| Abort one task and withdraw 31 successors | 100 | 10.533 | 16.474 | 22.765 |

This single run used Linux 6.18.64 x86-64 on shared KVM hardware reporting an Intel Xeon Platinum 8573C, five visible virtual CPUs, a four-CPU quota and a 16 GiB memory limit. Temporary files used an overlay filesystem. The build used V 0.5.3 `396bde5` and GCC 14.2.0. Other processes could affect the timings. These numbers represent local storage operations. They exclude sign-in, policy evaluation, context construction, model inference, transport and UI rendering.

## Workload and checks

A synthetic room starts with one generation request and 31 waiting follow-ups in a chain. This fills the 32-task queue at revision 33. Only the first prompt is visible. Each iteration runs placement then withdrawal on separate copies of the respective closed fixtures. Copying, setup, validation of the resulting state and cleanup happen outside the measured intervals.

- **Placement** uses a fixture with a claim at revision 34, an answer at 35 and a separate note at 36. The timer covers `place_follow_up` with a prepared context digest. Replay must show the new prompt at revision 37, four visible messages and 31 active tasks. The placed task uses the answer at revision 35 as input. The other 30 successors remain waiting.
- **Withdrawal** starts from the full queue at revision 33. The timer covers `abort` on the first request. Replay must show revision 34, all 32 tasks aborted, the 31 successor IDs in order and no active tasks. Each successor has the reason `predecessor_withdrawn`. The original prompt remains the only visible message.

The test discards ten warmups for each operation and reports nearest-rank percentiles over the next 100 calls. The copies reuse the same synthetic inputs and can benefit from filesystem caches. The run measures one writer at a time.

## Reproduce

From the repository root with the pinned compiler, run

```sh
HASHISH_FOLLOW_UP_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/follow_up_bench_test.v
```

Without the environment variable, the benchmark returns before creating the fixtures. The command emits one JSON object with raw nanoseconds and percentile values for each operation.

<details>
<summary>Placement samples in nanoseconds, in run order</summary>

```text
5088363 6104374 4052478 6367322 5491291 7292522 3702627 15667327 25836294 10712232
4614442 10540849 3628287 7348585 5208939 6699624 4521612 9193262 4977270 5569467
6439166 6737860 4630179 5422693 5012949 6966099 5853559 3976616 3779375 6887482
4516688 17929547 6348730 4906615 3957223 4778383 7166830 8943455 5259088 4906986
4805561 5740599 4804544 8690187 4726595 8354467 5231362 6524807 6897972 5972527
4776605 4932922 6349732 6808597 6876171 8493270 5040153 4665702 3928724 4559652
3623793 5358921 5223250 5886408 6273107 14434087 5243483 8030726 4751697 10684046
14123226 8858491 5644648 5323535 6241554 4499591 7628307 7781643 5801594 6248531
5982100 5479788 5444122 5824562 11646180 6965092 4639794 4483228 5580925 6122362
9036368 7286607 4575021 4934944 5515830 4055357 3771452 7829921 8593800 5785524
```

</details>

<details>
<summary>Withdrawal samples in nanoseconds, in run order</summary>

```text
14360197 12874716 9402919 11868798 11146453 9120187 11533988 14675105 10307452 9892916
11714938 20423976 8963895 9650179 13583516 9645578 12602094 10145181 10383921 13480402
12381043 9999061 7422502 7527873 8687564 11019922 15067683 11988231 8948560 10533428
9072643 23827950 15124921 9488087 11592054 8132328 15288661 11167408 10689186 10525824
8131013 15124955 8889109 8741663 16714642 14890139 12892647 10126583 9871930 11012424
9398759 14980928 8014621 9363130 13727808 9669631 10423039 12446019 9947652 12062258
9576682 9455475 14129977 11997928 9624128 17291573 9317946 11204687 9949758 13441017
22764795 9292788 12122101 10194001 12107405 10799658 12335810 10266280 10801236 9714487
10345961 13352463 10018150 10732667 10003920 9457923 11721933 8866114 13902688 10735764
9542855 10995203 9180365 10184900 11245086 10020171 9265592 16474070 9416202 11084058
```

</details>

## Independent answers

A room with many unrelated model tasks should not need to read all their prompts whenever one answer commits. The first release with follow-ups checked every active task for dependents. At 32 independent tasks the median response write increased from 4.504 ms to 6.155 ms in an initial six-pair test.

The optimized queue records the revision at which the active tasks are known to be independent. This private field starts when the first task enters an empty queue. The first dependent task clears it. The field only advances with a matching prior revision. Older writers, absent metadata and stale revisions fall back to reading the bounded queue. A room that used follow-ups can use the shortcut again once its queue empties. The [compatibility test](../../hashish/internal/durable/follow_up_test.v) checks cancellation after a simulated earlier writer advances the revision without updating this field.

A second comparison ran all six permutations of the three builds on the same shared Linux x64 host with GCC and V 0.5.3 at 396bde5. Values are medians of six run-level nearest-rank percentiles in milliseconds. Each cell uses 100 measured writes per run, following ten warmups. Shared host timings vary.

| Active tasks | Build | p50 | p95 | p99 |
| ---: | --- | ---: | ---: | ---: |
| 1 | 063b13d | 3.781 | 8.293 | 13.321 |
| 1 | 68f84bb | 3.637 | 6.304 | 9.089 |
| 1 | Optimized | 3.597 | 5.376 | 8.902 |
| 8 | 063b13d | 4.061 | 6.669 | 9.410 |
| 8 | 68f84bb | 4.560 | 7.707 | 11.676 |
| 8 | Optimized | 3.888 | 5.921 | 8.223 |
| 32 | 063b13d | 4.433 | 7.033 | 9.436 |
| 32 | 68f84bb | 5.920 | 10.198 | 13.770 |
| 32 | Optimized | 4.486 | 6.910 | 10.311 |

Each call commits the first answer to a fresh copy of the same closed SQLite fixture for that queue size. The timer excludes cloning, inference and the subsequent read that checks active tasks and message counts. At 32 tasks the shortcut recovered most of the median cost. The optimized p99 remained 0.875 ms above 063b13d.

Run the current measurement from the repository root.

```sh
HASHISH_INDEPENDENT_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/follow_up_bench_test.v
```
