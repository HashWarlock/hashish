# Export a Vroom transcript

Use **Browse messages → Export transcript → Download main.jsonl** to save the conversation at the revision shown. The export includes every committed user and assistant message visible at that revision, including inherited messages and originals covered by a summary. It excludes messages before the last reset at that revision. A new message, rename or reset leaves an older revision unchanged.

**Keep the file private.** Anyone who can open the file can read its contents. Revoking product access prevents new downloads but cannot revoke existing copies. Messages can contain business data or names even though the file omits room and product identifiers, authors, timestamps, references, tasks, previews, model metadata, leases and credentials stored by the host.

For a private Durable store with tool calls, results, summary markers and retained document history, use [Chord archive export and restore](chord-store.md#restore-a-session). A signed-in room download remains a text transcript. Keep private store archives separate from shared product files.

## Export from the CLI

With a [signed-in, approved reader](README.md#launch-from-a-product), choose a room and revision. Write to a new file in a private directory. Use a shell that preserves UTF-8 bytes on redirection. On Windows, use Command Prompt or PowerShell 7.4 or newer.

```sh
hashish vroom list
hashish vroom export ROOM_ID 3 > main.jsonl
hashish vroom inspect-export main.jsonl
```

The browser and CLI both call `vroom.read` with exactly `id` and `exportRevision`. The [V host](../../hashish/internal/engine/vroom.v) checks product access, reads [pages of 100 messages](../durable.md#browse-messages) and rechecks authorization before returning the result. The audit action is `vroom.export`. Run `hashish vroom stats` to see your outcome counts and p50, p95 and p99 latency for that operation. The browser confirms the scope, room, revision and count before saving the host's output. Cancel or close the dialog to discard a pending response.

Both interfaces require the complete file to fit within 4,096 messages and 4 MiB, including the header and line endings. An empty conversation yields just a header. If export fails, shell redirection may still have created an empty file. Verify the result before using it.

## Verify a download

Run `hashish vroom inspect-export main.jsonl --root PATH_TO_FOLDER` without a policy or sign-in. Supply a relative path inside the selected directory. The [file reader](../../hashish/internal/storage/bounded.v) rejects traversal, symlinks, hard links, special files and files larger than 4 MiB. Inspection reads the file without changing it, importing messages or running instructions. On the [three-message fixture](../../hashish/internal/durable/testdata/pi-portable.json) the output is

```json
{
  "format": "pi.durable.jsonl.v1",
  "complete": true,
  "expected": 3,
  "entries": 3,
  "userMessages": 2,
  "assistantMessages": 1,
  "completeBytes": 837,
  "trailingBytes": 0
}
```

| Exit | Meaning | Action |
| --- | --- | --- |
| 0 | All expected messages and their content digest match. | Check the file's source before relying on it. |
| 2 | A valid header was followed by fewer complete records than expected. | Download again. The report counts the readable prefix and any incomplete trailing bytes. |
| 1 | The header is missing, the file cannot be read, or a record, sequence, count or digest is invalid. | Discard the damaged copy and export again. |

A record ends at LF. If the last message has no LF, inspection excludes it from the count even when the JSON is otherwise complete. The digest covers the **whole** transcript. Partial counts alone cannot establish the integrity of the prefix. A digest can detect accidental changes. Anyone able to rewrite the file can also replace its digest, so authenticity requires a trusted source.

To check an entire directory, including Pi task and document sidecars, use [offline store recovery](jsonl-recovery.md). That command checks the storage structure. Use `inspect-export` to check the Vroom-specific message count and digest.

## Durable storage format

The [V writer and inspector](../../hashish/internal/durable/portable.v) use [Pi Durable format 1](jsonl-codec.md). Place the file in its own directory for read-only access with Pi's `JsonlStorage`. Each line is a commit marker.

- Sequence 1 creates root conversation 1 and entry 2 of kind `vroom.transcript`. Its data contains `version` 1, the number of `messages` and a `sha256:` content digest.
- Sequences 2 onward each store one `vroom.message` entry with ID one greater than the sequence. Its data contains only `role` and `text`. A role is `user` or `assistant`.
- For each message, hash the UTF-8 bytes of role, one space, the decimal UTF-8 byte length of the text, LF and the text itself, in order. This framing preserves embedded line breaks. The inspector accepts CRLF record separators as well as LF.

The file holds display data in application-specific entry kinds. It has no provider instructions, task sidecars or document history. It cannot restore an operational room, continue a model turn or grant access to a product. Vroom keeps its live data in SQLite.

## Verification and timing

The [pinned comparison](../../scripts/vroom-portable-conformance.mjs) executes Pi's `JsonlStorage.open`, `commit`, recovery and `scanEntries` over an in-memory filesystem. The [V tests](../../hashish/internal/durable/portable_test.v) compare four outputs byte for byte against Pi, including CRLF in message text, Unicode, escaped text and 103 messages. They check 17 full or partial scans, including a cut inside a multibyte character. Pi rejects all four additional malformed complete records. [Live room tests](../../hashish/internal/durable/page_test.v) exercise historical forks, resets, ordering across page boundaries and corruption. The [signed-in test](../../test/integration/portfolio-probe.mjs) checks both products, browser and CLI downloads, offline exit codes, full-device errors on Linux, private operation metrics, restart, access isolation and revocation.

The [verified V contracts](../../hashish/internal/contracts/portable.v) cover file and count limits and the incomplete, invalid and complete state decisions. The codec, hashing, storage reads and authorization flow are exercised by tests.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-portable-conformance.mjs ../pi --check
HASHISH_PORTABLE_BENCH=1 .tools/v/v -cc gcc hashish/internal/durable/portable_test.v
```

After 10 warmups, [100 timed samples](portable-ns.json) of writing and inspecting 100 messages (18,777 bytes) on shared Linux x64 with GCC 14.2 and V 0.5.3 at `396bde5` measured 5.263 ms p50, 10.036 ms p95 and 16.943 ms p99. The measurement includes message validation, framing, serialization, parsing and integrity checks. It excludes SQLite, sign-in, disk writes, network and browser work. These figures describe this workload and host.

## Back up and restore a workspace

Use these signed-in CLI commands to move a product's shared Vrooms to a new store. They include messages, revisions, upload contents, removals, fork history and retry receipts. Resolve active tasks and pending resets before taking a backup. Keep separate backups of the product directory, its approval configuration, the catalog, grants, audit records and external systems. Private drafts, account settings, running workers, login sessions and operating system credentials stay on the original machine.

1. Sign in as an owner of the approved product with direct map and Vroom read access. The new destination also requires Vroom write access. Use the same product ID, approval digest and owner identity on both computers. A backup grants no access.
2. Generate a random 32-byte key with a trusted secret manager. Retain an independent protected recovery copy. Supply its 64 lowercase hexadecimal digits as `HASHISH_VROOM_BACKUP_KEY` to `hashish credential store vroom-backup` at import time only. Provision the same key on the destination. No command can recover a lost key. See [credential storage](../authentication.md).
3. Select an existing absolute private directory outside the product. On Linux and macOS it must be owned by your user and inaccessible to group and other users. Use a new name of 1 to 64 lowercase letters, digits or hyphens for each snapshot.

Run the first command at the source and the second at a separately approved destination with an uninitialized Vroom store. Adjust the absolute paths on each machine.

```sh
hashish vroom backup /private/archives release-1 --root /products/dispatch
hashish vroom restore /private/archives release-1 --root /recovered/dispatch
```

Transfer the entire `vroom-release-1` directory with its encrypted `workspace.vrb`. Keep the name unchanged. Compare the reported room, revision and current file counts and open a recovered room before retiring the original. If a restore stops, retry the command. SQLite rolls back an incomplete transaction. A committed restore blocks another attempt, including a simultaneous restore. Restoring never merges stores.

### Radius target

Import a dedicated server credential with `hashish credential store vroom-radius` on both machines. Supply `HASHISH_RADIUS_GATEWAY` (HTTPS origin without a trailing slash), `HASHISH_RADIUS_SERVER_ID` and `HASHISH_RADIUS_TOKEN` only for that import. Both targets require the backup key. Use a trusted endpoint implementing the pinned Radius session sync protocol and system curl with TLS validation. Windows needs curl 8.3 or later for header expansion.

```sh
hashish vroom backup radius release-1 --root /products/dispatch
hashish vroom restore radius release-1 --root /recovered/dispatch
```

One gzip Chord batch contains an encrypted Vroom snapshot. A successful upload requires HTTP 201. After a lost response or conflict, try recovery to a fresh destination to verify the stored data before choosing a new name. The server can observe size, timing, server ID and a stable slot identifier. A changed product, policy, owner, name, gateway or server selects a different scope. The [integration test](../../test/integration/workspace-backup.mjs) uses a local TLS server. Live Radius, incremental synchronization and native Pi account recovery remain unverified. For stopped Pi installations use [migration](#migrate-a-stopped-pi-roam-installation).

### Workspace limits

Each archive supports at most 256 shared rooms, 4,096 total revisions and 16 MiB of serialized history. Both the compressed and expanded transport bodies are limited to 24 MiB. Each snapshot uses AES-256-GCM with a fresh nonce. Keep product content free of credentials. The backup faithfully retains data users have typed, including historical edits. Protect the restored database like the source. A forced stop during export or transfer can leave encrypted staging files in the selected folder or system temporary directory.

## Migrate a stopped Pi Roam installation

Use this once for the **last build before Pi Roam 1.0**, which recorded Chord schema 3. It converts the server and every worker store to the pinned reset schema 4. It does not import a Pi user into a product, grant access, or register an installation as a running Vroom.

1. Stop the server and supervisor. Keep every writer stopped until the command finishes. Take an independent backup.
2. Choose a private, operator-controlled parent directory. On Linux and macOS only the owner may have access. In the example below the installation is its direct child `data`, containing `server/store.sqlite` and optionally `workers/<session>/store.sqlite`.
3. Check for the old catalog, then preview. The inspection command exits with an upgrade message for a populated schema 3 catalog. A successful inspection alone does not establish that an installation can migrate.

```sh
hashish vroom inspect-install data --root /private/pi
hashish vroom migrate data --root /private/pi
```

The preview performs the conversions on a temporary sibling, reopens all converted databases for validation and removes the copy. It leaves the source database, write-ahead log and cache in place. If every store passes, review the reported stores and run the command with `apply`.

```sh
hashish vroom migrate data apply --root /private/pi
```

Apply repeats validation and checks for changes to the source. The report includes the backup path, such as `/private/pi/data.pre-reset-20261221-153012` in UTC. Retain this private backup until the new installation has been checked. The cache moves to the converted installation. Backup pause controls stay in the new copy and stale upload heads stay in the backup.

### Recover after interruption

With all writers still stopped, repeat the **apply** command if the original has moved to its backup and the converted directory still has `.migrated`. Vroom checks the server and worker stores again. Its marker records the backup name and checksums of both trees, excluding cache contents and discarded upload heads. It also recognizes Pi's empty marker with one matching backup. The marker detects accidental changes. The directory and marker must be controlled by a trusted operator.

If `data` and `data.migrating` both exist, the backup is ambiguous, or a check fails, preserve all copies. Determine which copy is authoritative before moving any directory. A leftover server endpoint, staged restore, unknown schema, incompatible active task, or a conversion that would discard rewindable Durable history also stops the upgrade.

### Operating limits

Use local storage with room for a full copy and temporary SQLite snapshots. The migration accepts up to 1,024 stores, 100,000 entries, 64 nested directories, 256 MiB per file and 1 GiB of checked file contents. The SQLite reader limits a result to 100,000 rows and 64 MiB. It refuses views, triggers, unsafe paths and hard-linked input files. Only direct links inside `plugin-sources` on Linux and macOS can be copied as links. Windows installations must use ordinary directories. This command never runs plugin code.

[Source comparison](../../scripts/vroom-migration-conformance.mjs) · [Recovery tests](../../hashish/internal/roommigration/directory_test.v) · [Decision contracts](../../hashish/internal/contracts/migration.v)
