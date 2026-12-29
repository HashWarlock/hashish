# Local execution environments

A trusted V host can give a product Vroom access to a selected project folder and a registry of approved programs. The [example](../../examples/vroom/environment/main.v) sorts two release approvals in the inventory folder, checks their exact values, withdraws Work and attempts the check again.

```sh
.tools/v/v -cc gcc run examples/vroom/environment
```

```text
Tools run on this-device in inventory.
Inventory is ready for release.
No machine is available.
Work permission withdrawn. Launch refused.
```

The example registers the system sort utility at an absolute path and approves only the argument `release.txt`. On Windows it uses `System32\sort.exe` under `SystemRoot`. On macOS and Linux it uses `/usr/bin/sort` or `/bin/sort`. The child needs neither the parent’s PATH nor Hashish’s runtime libraries. V checks both the exit status and the two complete output lines before reporting success.

## Machine selection

Call `hashish.select_vroom_machine(selection, authorize)` with a `VroomMachineSelection` and a callback returning `VroomMachineGrant`. The caller owns the trusted absolute root, working folder, installed executables, variables and cancellation signal. Keep credentials in the system keystore. The host must supply the current signed-in principal and resolve memberships, held machine references, Work permission and operation approval from trusted state. The example uses temporary in-memory grants.

Use `/` between components in relative requests on every OS, including Windows. A native absolute path returned by a directory handle can be reused within the selected folder. Relative backslashes are rejected so a second spelling cannot change how the host interprets a permission check.

Each request names the actor, product, room, machine, folder, action and path. Rename includes the destination. Execution includes the registered name, exact arguments, working directory and whether a shell is involved. Check all fields and deny unknown actions. Approvals cover the selected tree, including resolved in-tree links on reads and descendants of a listed or watched directory. Use separate roots for data with different access levels.

A grant needs a positive generation and an expiry in Unix milliseconds. Advance the generation on replacement or reload. Old handles check the original expiry, fresh grant, generation and directory identity. `await_vroom_machine` can wait for a reloading `this-device` entry. Its callback should block until state changes or return false on cancellation. Other missing machines fail immediately. The prompt hides the absolute mount and reports no machine when access is lost.

## Execution and files

- Map program names to reviewed, immutable absolute paths outside writable content. Use `env.start` with a `VroomEnvironmentCommand`. Prefer fixed argument vectors. A shell needs explicit registration and a separate live shell grant. Children receive only configured variables and Windows adds `SystemRoot`.
- Keep one owner per handle. Call `poll(false)` regularly until exit and always call `close()`. Stdout and stderr have independent UTF-8 decoders. Call `poll(true)` to cancel one process. A selection-wide cancellation signal also stops pending work. Timeouts and revocations take effect at checks, including before delivery. Already completed effects remain. A caller that stops polling must close the child.
- Optional spill retains up to 16 MiB of combined raw output and writes a private file when a byte or line threshold is exceeded. Reading that file requires fresh access. Remove it when done. The original diagnostic-only worker still returns byte counts for stderr.
- Open binary readers hold a snapshot of up to 16 MiB across renames. Line scans use byte offsets. Writes use a sibling temporary file and replacement. Flush a file and its parent explicitly for durability. Propagate errors if the filesystem cannot provide the requested flush.
- Directory readers page through up to 100,000 names. Recursive listings support entry, byte and time budgets, exclusions and local worktree ignore patterns. Matching uses V globs and excludes global Git configuration. Watches poll metadata and content, including external changes. They fail once on lost access or exhausted limits. A scan permits up to 100,000 paths, 64 MiB total and 16 MiB per file.

The host must control concurrent writes to the tree. The working directory sets where a command starts. It cannot confine a program running with host privileges. This API has no public command endpoint, SSH adapter or signed-in browser machine picker. Use a separate OS sandbox for untrusted code.

## Verification

Use Node 24, a trusted checkout of the [pinned Pi source](upstream.json) and the repository compiler. The Linux comparison uses synthetic files in disposable directories.

```sh
.tools/v/v -cc gcc hashish/internal/roomenv/machine_test.v
.tools/v/v -cc gcc hashish/internal/roomenv/files_test.v
.tools/v/v -cc gcc -o bin/environment-test test/integration/environment
HASHISH_ENVIRONMENT="$PWD/bin/environment-test" node --disable-warning=ExperimentalWarning scripts/vroom-environment-conformance.mjs ../pi --check
bash scripts/verify.sh --recovery
```

The [comparison](../../scripts/vroom-environment-conformance.mjs) runs the pinned machine selector with in-memory entries. Its five scenarios cover an absent plugin, a wait, cancellation, withdrawal and reload. Seven upstream test names are tracked in the [manifest](../../hashish/internal/roomenv/testdata/pi-environment.json). The full Roam daemon suite remains outside this check.

With `HASHISH_ENVIRONMENT` set, Pi and Vroom both run the original 24 Linux environment cases. Vroom also runs five optional directory listing cases and [additional checks](../../test/integration/environment.test.mjs). Without the executable the script only checks source references, the manifest and the selector. See [measurements](quality.md#local-execution-environments), [V decisions](../../hashish/internal/contracts/environment.v) and [recovery models](../../test/verification/environment_steps.v). The proofs cover the decision functions. Native process and filesystem behavior depend on runtime tests.
