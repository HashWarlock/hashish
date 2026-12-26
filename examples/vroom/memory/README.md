# Try a Durable store in memory

For concurrent V callers, run `.tools/v/v -cc gcc run examples/vroom/memory/shared` from the repository root. [The example](shared/main.v) retries a prepared conversation from two threads and rejects an older plan. See [shared storage](../../../docs/vroom/memory.md#share-a-store-between-v-callers) for the expected output.

Use the built Hashish CLI from the repository root. These examples use synthetic data and require no account. The optional directory supplies the committed state of a stopped Pi Durable JSONL store. Each process keeps its changes in memory and discards them on exit.

```sh
bin/hashish vroom memory-store < examples/vroom/memory/plan.jsonl
bin/hashish vroom memory-store examples/vroom/recovery < examples/vroom/memory/copy.jsonl
```

In PowerShell, pipe the requests into the executable.

```powershell
Get-Content examples/vroom/memory/plan.jsonl | .\bin\hashish.exe vroom memory-store
Get-Content examples/vroom/memory/copy.jsonl | .\bin\hashish.exe vroom memory-store examples/vroom/recovery
```

| Input | Expected result |
| --- | --- |
| [Stage a review](plan.jsonl) | The first commit creates conversation 1. The store issues ID 2. The staged entry is absent until `apply`. Both calls return sequence 7. The final lookup finds one review at sequence 7. |
| [Copy a plan](copy.jsonl) | The [source](../recovery) has count 3 and an unfinished update. The two batches receive `[[0,5],[1,6]]`. Document 3 changes to count 8. The copy in conversation 4 retains count 3. Run the example again to see the original state. |

For an interactive session, omit the input redirection. Send one JSON object per line using UTF-8. A missing record returns `{"result":null}`. A rejected request returns `{"error":"Request rejected"}`. A refused commit reports how many earlier batches were stored. End the session with `{"op":"close"}`.

Only load files you are authorized to read. Stop writers before opening the source. Output can include private content. To save changes to a new directory, use [commit-store](../queries/README.md#commit-a-change-to-a-new-copy) with a clean source and a separate request file.

## Publish a private copy

Run [publish.jsonl](publish.jsonl) with `stage-store` to save the session to a **new** directory. Choose an unused name under the selected root. These commands use the [synthetic store](../recovery).

```sh
bin/hashish vroom stage-store examples/vroom/recovery reviewed < examples/vroom/memory/publish.jsonl
bin/hashish vroom inspect-store reviewed
```

In PowerShell, use the following commands.

```powershell
Get-Content examples/vroom/memory/publish.jsonl | .\bin\hashish.exe vroom stage-store examples/vroom/recovery reviewed
.\bin\hashish.exe vroom inspect-store reviewed
```

The source ends at sequence 4. The example creates a draft at sequence 7, applies it twice to show that the same preparation is stored once, then approves it at sequence 8. Document 4 preserves both versions. The last response confirms publication.

```json
{"result":{"copied":true,"previousSequence":4,"lastSequence":8,"stored":2}}
```

The source stays unchanged. Only `publish` writes the copy. It must match the last sequence and there must be no unapplied preparation. To start empty, omit the source directory. A fresh store starts at sequence 0. Format 1 retains committed writes only. An ID issued by `mintId` without a corresponding write may be issued again after reopening.

Use `{"op":"close"}` to cancel. Any rejected request, refused batch, changed source or premature end of input stops the session without publishing. Once `publish` succeeds, the process exits. Treat the output and stored files as private.

If the CLI reports that the store was published but it could not write the receipt, inspect the destination before retrying. An existing directory cannot be replaced. If a writer loses a race to publish, treat any remaining private `.vroom-recovery-*` directory as [incomplete and confidential](../../../docs/vroom/jsonl-recovery.md).
