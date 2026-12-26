# Recover a Pi Durable directory

Use `inspect-store` to check a **stopped** Pi Durable format 1 JSONL store. Use `recover-store` to save a separate copy of the committed data. Neither command edits the source, connects to a provider, signs in, opens a live Vroom or runs tasks. Vroom continues to store live rooms in SQLite.

**Keep the source and recovered files private.** A store can contain conversation text, tool arguments, model responses, private documents and credentials supplied by external software. The copy preserves committed content. Its report shows counts only. Product grants cannot control copies on disk.

## Try the example

From the Hashish repository root, [build the CLI](../../README.md#inspect-a-workflow-offline). Run each command separately. The [synthetic store](../../examples/vroom/recovery) has four published commits and an unfinished fifth update.

```sh
bin/hashish vroom inspect-store examples/vroom/recovery
bin/hashish vroom recover-store examples/vroom/recovery restored
bin/hashish vroom inspect-store restored
```

On Windows use `bin\hashish.exe`. The first inspection exits with 2 and reports `needsRecovery` as true. The second command creates a new folder named `restored` and returns the original report with `copied` set to true. If that folder exists, choose another name. The final inspection exits with 0.

| Observation | Original | Recovered copy |
| --- | ---: | ---: |
| Commits | 4 | 4 |
| Current documents | 1 | 1 |
| Files | 2 | 2 |
| Bytes on input | 1,270 | 824 |
| Records awaiting a commit | 1 | 0 |
| Obsolete records | 2 | 0 |
| Incomplete trailing bytes | 0 | 0 |

The third commit contains a replacement base for document 3. Applying the fourth commit to that base yields `{"count":3}`. The fifth record would change the count to 4, but no marker confirms it. Reopening the copy gives the same state and identical file contents.

## Check a real store

1. Stop the writer and make a separate backup. Use a private, trusted directory that other accounts cannot modify. Do not run concurrent writers during recovery.
2. Choose that parent directory with `--root`. Use a relative path for the source. For example, if `archive` contains `incoming/room/main.jsonl`, run `hashish vroom inspect-store incoming/room --root archive`.
3. Review the counts and warnings. To keep a clean copy in `archive/reviewed`, run `hashish vroom recover-store incoming/room reviewed --root archive`.
4. Inspect `reviewed` under the same root. Check the original against your backup and keep it until the new copy has been reviewed. Reopening a store in a program that can execute its tasks requires separate trust and authorization.

The destination must be a new direct child of the root. Use 1 to 128 ASCII letters, digits, periods, underscores or hyphens, starting with a letter or digit. Trailing periods and Windows device names are refused. Nested destinations, links and replacements are refused. Omit `--policy` for both commands.

| Exit | Interpretation |
| --- | --- |
| 0 | Inspection found a clean store, or recovery successfully published a copy. |
| 2 | Inspection found readable commits with removable material. Review the counts before making a copy. |
| 1 | Invalid source, unsupported data, a resource limit, or a filesystem failure. Read the error and retain the original. If a directory sync failed after publication, verify the destination separately. |

A zero exit code establishes structural consistency within the supported profile. A missing final marker can look like an earlier valid store. The command cannot authenticate a source, detect every possible deletion, or verify application-specific content. For Vroom transcript counts and digest checks use [`inspect-export`](portable.md) instead.

## What recovery does

The [recovery contracts](../../hashish/internal/contracts/jsonl.v) track the retained byte range after each complete sidecar record. Obsolete records may precede the retained range. Unconfirmed records may follow it. A later commit after that tail or an attempt to reclaim a retained prefix stops recovery. The [native tests](../../hashish/internal/durable/jsonl_recovery_test.v) check all 81 four-record orderings and compare recovered bytes and state with Pi.

The [V reader](../../hashish/internal/storage/jsonl_store.v) checks the recognized names and sizes, reads each file through protected handles, then rechecks the bytes and directory inventory. These checks can catch a changing source but cannot provide an atomic view of a running writer.

- Read `main.jsonl`, `doc-N.jsonl`, `task-N.jsonl` and the matching sidecar `.reclaim` files. N is a canonical nonnegative decimal integer. Unrelated files and subdirectories are outside the copy. A main log is required, even for an empty store.
- Validate complete records with the [JSONL codec](jsonl-codec.md). Each line may start with one UTF-8 byte order mark, which counts toward its size. Only a final line missing LF may be discarded as incomplete. Sequences must increase. A sidecar may contain several records at one sequence in increasing ordinal order.
- Confirm each payload by filename, sequence and ordinal. A missing live payload, duplicate confirmation, wrong identity, malformed complete record or confirmed record after an unconfirmed tail stops recovery.
- A terminal task can lose its earlier payloads. A retired current-only document can lose its content. A confirmed replacement base can supersede earlier content for a current-only document. Rewindable document history remains intact. A superseded payload, if present, still has to match its marker.
- [Replay](../../hashish/internal/durable/jsonl_state.v) global IDs, task and submission replacements, document addresses, retirements, bases and Chord edits. Preserve retained lines verbatim. Reopen the resulting files in memory before writing. No report contains record data or filenames.
- Stage files in a private sibling directory and write `main.jsonl` last. Flush and close each file before an exclusive directory rename. POSIX uses modes 0700 and 0600. Windows requires a filesystem supporting persistent ACLs. A protected access list grants the process user and SYSTEM full control at creation. The files inherit those permissions. If a failure leaves a private `.vroom-recovery-*` directory, treat it as confidential and incomplete. The program avoids deleting any path another process might have exchanged.

`tornBytes` counts bytes after the last complete line across the selected logs. `unconfirmedRecords` counts complete sidecar records with no published marker. `reclaimedRecords` counts confirmed records made obsolete by later state. `leftoverReclaims` counts unfinished replacement files. The report's `counts` object includes conversations, entries, all current task and submission records, and unretired documents.

## Scope and limits

The inspector accepts up to 63 source path components, 256 recognized files, 16 MiB of input, 65,536 complete records, 65,536 writes and 1,048,576 parsed JSON values in total. Individual lines have the [codec limits](jsonl-codec.md#bounds-and-evidence). Replay also bounds materialized state and cumulative edit work. A batch can include up to 512 literal Chord edits. The reader checks delta application eagerly and requires valid scope IDs, object results and supported task and submission statuses. It may reject inputs that Pi would defer validating until a later read.

The [contract checks](../../hashish/internal/contracts/jsonl.v) cover record ordering, eligibility for reclamation, confirmation and uncommitted suffixes. Authentication of external data, I/O, OS guarantees and complete state reconstruction fall outside those proofs. [Read committed records, page through history or apply changes to a fresh copy](jsonl-queries.md). Live commits, in-place repair and coordinated recovery with a running writer remain open.

## Reproduce the checks

The [comparison generator](../../scripts/vroom-jsonl-recovery-conformance.mjs) runs the pinned Pi implementation on a memory-backed filesystem. It compares read-only and writable recovery and reopens each repaired result. The [V tests](../../hashish/internal/durable/jsonl_recovery_test.v) check exact bytes, counts, current records and repeat recovery. The [CLI suite](../../test/integration/jsonl-store.mjs) repeats the cases on disk and tests refusal of linked inputs and occupied destinations.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-jsonl-recovery-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/internal/durable/jsonl_recovery_test.v
.tools/v/v -cc gcc hashish/internal/durable/jsonl_state_test.v
.tools/v/v -cc gcc hashish/internal/durable/jsonl_interrupt_test.v
node --test test/integration/jsonl-store.mjs
```

Of 46 stores, 12 were already clean, 11 could be recovered, and 23 were rejected. A separate [interruption test](../../hashish/internal/durable/jsonl_interrupt_test.v) cuts a two-commit store at every byte of its new task, document and marker records. It covers 551 interrupted positions, including incomplete UTF-8 characters. If a marker survives but a required task or document record is incomplete, recovery must fail.

The [benchmark](quality.md#durable-store-recovery) exercises an interrupted update with an uncommitted replacement base.
