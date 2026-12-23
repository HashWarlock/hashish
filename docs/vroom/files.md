# Product lifecycle files

Every Vroom has a versioned filesystem in the product's `.hashstack/vroom.sqlite`. The same stage directories appear in new and existing rooms, including at revisions with no saved files. Open a room, select **Lifecycle files**, choose a stage and select **New file**. Enter a filename, write the content and select **Save file**. Product readers can open the saved version. Drafts stay in the editor.

| Directory | Example | Purpose |
| --- | --- | --- |
| `plan` | `outcome.md` | Business outcome, owner and measures |
| `design` | `boundaries.md` | Data flows and trust boundaries |
| `build` | `manifest.json` | Inputs and build record |
| `verify` | `review.md` | Assessment evidence |
| `release` | `rollback.md` | Release and rollback decisions |
| `operate` | `runbook.md` | Monitoring and ownership |
| `respond` | `incident.txt` | Containment and recovery |
| `retire` | `retention.md` | Retention and sanitization decisions |

## Read or update a file

Run these commands in the product directory after [sign-in](README.md#launch-from-a-product). Replace the example ID and revision with the values returned by your product.

```sh
hashish vroom list
hashish vroom files a7accbea-b029-4701-a1cb-bb1e335c67b4
```

Save this example as `request.json`. Use the **room** revision from the listing. Generate a new UUID for each new operation and keep the same request unchanged when retrying.

```json
{
  "id": "a7accbea-b029-4701-a1cb-bb1e335c67b4",
  "revision": 3,
  "requestId": "06ee98f8-f32b-43b2-b90e-4c02cae45977",
  "action": "put_file",
  "path": "plan/outcome.md",
  "content": "Review courier exceptions within one business day."
}
```

```sh
hashish vroom write request.json
hashish vroom file a7accbea-b029-4701-a1cb-bb1e335c67b4 plan/outcome.md 4
hashish vroom checkout a7accbea-b029-4701-a1cb-bb1e335c67b4 4
```

Use `move_file` with `path` and `destination` to rename a file or change its stage. Use `remove_file` with just `path` alongside the operation metadata. A concurrent update invalidates stale writes. Review the new revision before resubmitting. A reset preserves files. A fork copies the selected revision. Archived rooms are read-only.

Use `vroom.read` with `id` and `files: true` to get the manifest, or `id` and `path` to get one body. Both reads and all three CLI read commands accept an optional revision and default to the current revision. The manifest lists paths, byte counts, last change revisions and digests. File bodies stay out of ordinary transcript reads, message search and telemetry.

## Refer to one saved version

Copy a saved file reference into [Build handoff](handoffs.md). For example, `vroom://dispatch/a7accbea-b029-4701-a1cb-bb1e335c67b4/file/4/plan/outcome.md` selects a single path as it existed at room revision 4. The resolver checks the source, destination and any required reference grant. The selected text is untrusted evidence. It supplies no permission to execute a tool or change policy. A move or removal preserves authorized historical reads.

## Storage and limits

* A room can hold up to 64 files. Each file holds up to 4,096 UTF-8 bytes of nonblank text. JSON files must parse. Credential markers are rejected. Keep credentials in the system keystore.
* Use `stage/filename.ext` up to 64 bytes long. Start a filename with a lowercase ASCII letter or digit. Continue with those characters, hyphens or underscores. Use `.md`, `.txt` or `.json`. Nested directories, device names and parent traversal are rejected.
* The local CLI can export a verified snapshot into `.hashstack/vrooms/<product>/<room>/r<revision>/` with all eight directories and `vroom.json`. A reserved product directory name receives an underscore prefix. No browser or remote tool chooses a host path.
* Use a trusted product directory. On POSIX use an owner-controlled directory without group or other write permissions. On Windows restrict the parent directory's inherited ACL. Exported files are plaintext and remain after sign-out or revocation. Protect and remove local copies according to your retention policy.
* Repeating checkout validates an existing snapshot and refuses conflicting files. Local edits do not sync back. Save changes through the room editor or `vroom.write`.
