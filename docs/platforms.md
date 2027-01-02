# Running Hashish on different operating systems

The native CLI, V library and stdio MCP server share the same code. Install Git, Bash, a C compiler and SQLite with FTS5. Download the official [V 0.5.3 bootstrap archive](https://github.com/vlang/v/releases/tag/0.5.3) matching your OS and CPU. Add its extracted `v` directory to `PATH`. Run all commands from the repository root.

The release compiler predates `v verify`. [Setup](../scripts/bootstrap-v.sh) fetches the exact V commit in [`mise.toml`](../mise.toml), builds it with the release compiler and reuses the archive's platform libraries. The resulting `.tools/v/v version` reports the same base version with the pinned commit prefix. Rerun setup after a change to `v_revision`. The first build needs GitHub access. The optional mise tasks use the same setup.

[Native CI](../.github/workflows/native.yml) targets Linux and macOS on x64 and Arm64, plus Windows x64. It verifies the V bootstrap archive against a pinned SHA-256 digest, builds the pinned compiler, builds and tests the library and CLI, checks the catalogs and tests repeated sync, policy review and rule generation. A passing job applies to its specific runner. Other V targets, including BSD, need a native build and the same checks before deployment. Mobile, browser and embedded targets have no packaging or runtime support here.

For signed-in operations, [configure the identity provider](authentication.md), unlock the user's OS credential store and install curl 7.55 or newer on Unix or curl 8.3 or newer on Windows. Local catalog checks and policy review work without a provider or an unlocked store.

Multilingual [tool search](vroom/tool-search.md#unicode-word-matching) uses the system ICU library on first use. Linux needs the distribution's ICU runtime with versioned symbols (major 60–90) in a standard system library directory. The macOS adapter loads the system libicucore and Windows uses the system copy of icu.dll on current Windows 10 or 11. ASCII-only searches do not load ICU. If the library or a required symbol is unavailable, a Unicode search returns an error and offers no new tools.

## Linux

On Debian or Ubuntu install `build-essential libsqlite3-dev pkg-config libsecret-1-0 libicu-dev`. The executable links to `libsecret-1.so.0` and `libglib-2.0.so.0` even for offline commands. With GNU ld, the versioned runtime library `libsqlite3.so.0` also works without the development package.

For sign-in, use an unlocked Secret Service provider such as GNOME Keyring on the user's D-Bus session. On Debian or Ubuntu, `gnome-keyring` and `dbus-user-session` supply these services. An MCP launcher or headless process needs access to the same bus and collection. Check the launcher's `DBUS_SESSION_BUS_ADDRESS` if the CLI works and MCP cannot access the credential. There is no file fallback.

```sh
bash scripts/bootstrap-v.sh
.tools/v/v -cc gcc -o bin/hashish cmd/hashish
.tools/v/v -cc gcc test hashish cmd/hashish sdk/extension examples/extensions
./bin/hashish check
./bin/hashish sync --root examples/dispatch
./bin/hashish rules inspect result
```

After building, run `node --test test/integration/oauth.test.mjs` with Node.js 24, OpenSSL, curl, `dbus-daemon` and `gnome-keyring`. This Linux test starts an isolated D-Bus session, keyring and loopback HTTPS provider, verifies the user's workflow trace, then revokes the session while MCP is running. It needs no company account or npm packages. To run one [signed-in check](vroom/quality.md#signed-in-checks), use a test name filter. For example, `node --test --test-name-pattern='signed-in recovery' test/integration/oauth.test.mjs` runs interrupted provider and tool recovery with real leases.

## macOS

Install the Xcode command line tools with `xcode-select --install`. The system SQLite library on current macOS includes FTS5. The Keychain adapter uses the built-in Security and CoreFoundation frameworks. Unlock the user's login keychain and review any Keychain access prompts for the executable.

```sh
bash scripts/bootstrap-v.sh
.tools/v/v -cc clang -o bin/hashish cmd/hashish
.tools/v/v -cc clang test hashish cmd/hashish sdk/extension examples/extensions
./bin/hashish check
./bin/hashish sync --root examples/dispatch
./bin/hashish rules inspect result
```

## Windows

Install [MSYS2](https://www.msys2.org/) and use its UCRT64 terminal to install the compiler and matching SQLite package.

```sh
pacman -S --needed mingw-w64-ucrt-x86_64-gcc mingw-w64-ucrt-x86_64-sqlite3
```

Use PowerShell with Git for Windows installed. Adjust the MSYS2 and Git locations if needed. Keep the UCRT64 directory on the runtime path for the SQLite DLL and its dependencies, including when launching from an MCP client. Windows Credential Manager is built in. Run the launcher under the signed-in Windows account and allow storage of local generic credentials.

```powershell
$env:Path = "C:\msys64\ucrt64\bin;$env:Path"
& "C:\Program Files\Git\bin\bash.exe" scripts/bootstrap-v.sh
.\.tools\v\v.exe -cc gcc -o bin/hashish.exe cmd/hashish
.\.tools\v\v.exe -cc gcc test hashish cmd/hashish sdk/extension examples/extensions
.\bin\hashish.exe check
.\bin\hashish.exe sync --root examples/dispatch
.\bin\hashish.exe rules inspect result
```

Windows normally prevents replacing a SQLite file held by a reader. Hashish copies the committed snapshot into a read-only in-memory database before returning an index handle. Allow one index's worth of RAM per open handle. Close handles promptly. A separate program holding the original database open can still block sync.

## Testing the credential store

Set `HASHISH_TEST_KEYSTORE=1` in the test process environment and run the platform's V test command above with `hashish/internal/keystore` as the test directory. The opt-in test writes, replaces and deletes a disposable credential under a random account. It requires a working user credential store and may prompt for access. Changing `HOME` alone does not isolate a system keyring.

## Formal verification

Install [Z3](https://github.com/Z3Prover/z3) with `apt install z3` on Ubuntu or `brew install z3` on macOS. On Windows, add the solver's `bin` directory to `PATH`. You can also set `Z3_EXE` to its absolute path. Ordinary builds and tests need no solver.

```sh
bash scripts/verify.sh
```

Both Linux CI jobs and `mise run release` run the same check as `mise run verify`. The [script](../scripts/verify.sh) passes every file in `hashish/internal/contracts` explicitly to `v verify` so the verifier rejects files excluded on the current platform. A skipped function, missing proved postcondition, counterexample, unknown result or solver error fails verification. V evaluates contracts at runtime in ordinary builds and removes those checks in `-prod` builds. The decision functions themselves run in both builds.

For a shorter development run, choose a scope below. All three commands check all source boundaries and require a proved postcondition for every function in the selected files. Use the full command above before release.

| Command | Equivalent mise task | Decisions |
| --- | --- | --- |
| `bash scripts/verify.sh --core` | `mise run verify-core` | Access, broker, extensions, roles, invitations, security rules, graph, messaging, routing and workflow |
| `bash scripts/verify.sh --recovery` | `mise run verify-recovery` | Durable leases, retries, provider selection, budget profiles, polling, cancellation reservations and acknowledgements, wake, overflow, summary dispatch, JSONL recovery, journal publication, Pi SQLite migrations and publication, prepared batches, receipt replay, Chord commits, registry versions, observer delivery, job dispatch and recovery, Pi document storage and replay, reconnects, queues, heartbeats, Vroom commands, access, page output, acknowledgements and worker stream error gates |
| `bash scripts/verify.sh --sequences` | `mise run verify-sequences` | Combined writer, reader, reconnect timer, worker, retry, lease, completion, overflow, restart, competing memory plans, journal and SQLite receipts, registry withdrawal, subscriber recovery, job interruption, stale workers, finish retries, cancellation after a lost reply, provider withdrawal, document replacement and checkpoint boundaries |

The full run includes [sequence checks](../test/verification). Composed queries use a two-million-unit solver work budget so Z3 can finish the image wire-size bound on Linux ARM64. An unknown result still fails verification. The script puts the original decision functions in a temporary module, changing only the two private workers’ module declarations. This lets the verifier call their private functions without exposing them to production callers. It also rechecks their dependencies. Count the new obligations in the sequence files separately to avoid counting those dependencies twice. The models assume that inputs were decoded correctly and that callers apply the decisions in the specified order. Integration tests cover the corresponding I/O and storage paths.

For repeated edits, use V’s [exact-query cache](https://github.com/vlang/v/blob/396bde5bf02b30ab3c3e5e7f01fbcc5078f25e92/doc/formal_verification.md) in a directory that only you control. Rerun your chosen scope in the same shell. Changes to the working directory, process environment or solver can invalidate cached proofs.

```sh
proof_cache=$(mktemp -d)
bash scripts/verify.sh --core --cache-dir "$proof_cache"
bash scripts/verify.sh --recovery --cache-dir "$proof_cache"
```

The cache is opt-in. V reports the number of identical successful queries it reused. Anyone able to write to the cache can influence verification. Keep it private and separate from source control and downloaded artifacts. Both Linux CI jobs and the release task always use a fresh proof run.

Both the full and recovery runs verify the [standalone SDK rules](../sdk/extension/retry_decisions.v) and the [streaming worker](../examples/extensions/local-model/stream_decisions.v). The full run also verifies the [standalone routing decision](../examples/extensions/new-domain/routing/routing.v). Other workers need their own review, tests and any applicable proofs. The SDK and example V tests are included in each native CI job. The Linux integration test builds the example workers and exercises their authenticated CLI and MCP paths.

A [source check](../scripts/check-boundaries.awk) scans production V files for all platforms before the proof run. It checks [domain dependencies](../hashish/README.md) and flags direct C calls, compiler directives and unsafe blocks outside the native adapters. Keep contracts free of imports and target selection. Call each exported function directly as `contracts.name(...)` from production. The check looks for that spelling and cannot establish that the call is reachable or receives correct facts.

The harness passes typed facts to a [pure V module](../hashish/internal/contracts). The proofs apply to the decision functions for all inputs satisfying their stated preconditions. For example, the graph planner assigns one bit to each validated node index from 0 through 31. The verifier checks that placement adds exactly one fresh bit with all ancestors present and that an output joins every worker. Tests exercise the translation of node names and dependencies into those bits.

| Production decisions | What V and Z3 check | What callers and tests establish |
| --- | --- | --- |
| [Capability broker](../hashish/internal/contracts/broker.v) | Approval and MCP admission, security role separation, principal assignment, skill composition, backend eligibility and denial of either tool even for the master | Registry membership, tool allowlists, directive compilation and approval digest comparison |
| [Owner grants](../hashish/internal/contracts/role_commands.v) and [roles](../hashish/internal/contracts/rbac.v) | Target scope, non-transitive grants, revocation despite an intervening denial, unchanged role scope and approval checks | Current identity, policy and role comparisons, effective agent permissions and durable storage |
| [Extensions](../hashish/internal/contracts/extensions.v) and [process limits](../hashish/internal/contracts/process.v) | Tool and toolchain approval, isolated worker composition, caller scope, reply shape, file permissions, byte and time limits | Parsing registries and JSON, computing and comparing SHA-256 digests, process I/O, OS privileges and worker behavior |
| [Security rules](../hashish/internal/contracts/rules.v) | Pack and rule counts, agent and target binding, required agreement with the compiled manifest, ordered rule identity and predicate checks, limits and final acceptance | Parsing packs, selecting outcomes, computing digests, comparing IDs and canonical JSON, reading the trace and logging |
| [Node graph](../hashish/internal/contracts/graph.v) | Node bit bounds, transitive union, binding to a single ancestor, dependency and gate requirements, worker eligibility and the output join | Resolving IDs, detecting a pass with no progress, validating selector syntax and dispatching workers |
| [Routing](../hashish/internal/contracts/routing.v) and [messages](../hashish/internal/contracts/messaging.v) | First-match selection, one active target per group, dependency checks, single delivery, recording a fresh active node, required completions, message shape and envelope acceptance | Compiling cases and branch joins, matching scalar values, building addresses, checking types and digests, connecting the per-run inbox to broker checks and traces |
| [Workflow](../hashish/internal/contracts/workflow.v) | Master eligibility, runtime node positions, evidence and cleanliness decisions, exit operand shape and type, integer comparisons, release only with matching counts for planned and recorded nodes and results, complete routes, an empty inbox, approved exit and nonempty output | Counting set bits in the completed mask, validating inputs, collecting evidence, projecting typed fields, comparing canonical JSON and reporting results |
| [Access](../hashish/internal/contracts/access.v) | Audit scope, exclusive routing, workflow-only restrictions and bounded token expiry without overflow | Provider responses, identity binding, clock readings and session storage |
| [Context](../hashish/internal/contracts/context.v) | Page endpoints and packet budget reservations including separators | UTF-8 boundaries, encoded lengths, evidence selection and final serialization |
| [Chord workers](../hashish/internal/contracts/chord_worker.v), [held addresses](../hashish/internal/contracts/worker_route.v) and [browser views](../hashish/internal/contracts/worker_views.v) | Idle eligibility, idle limits, hold counts, capacity, browser view actions and expiry, launch gates and recovery after a lost link | Monotonic clock, event ordering, process termination, lock release, scoped task discovery and settlement |
| [Live follower](../hashish/internal/contracts/follow.v) | Watch member selection, frame bounds, revision continuity, empty replacements, cursor commit after a complete write and retry exhaustion | Decoding, process pipes, sign-in, read authorization, downstream storage and actual write counts |
| [Vroom](../hashish/internal/contracts/vroom.v), [Durable](../hashish/internal/contracts/durable.v) and [Chord](../hashish/internal/contracts/chord.v) | Access prerequisites, anchor freshness, reset boundaries, room transitions, lease ownership, retry bounds, revision conflicts and page limits | Registry selection, SQLite isolation, replay, recovery, delta compatibility, exact encoded sizes, UI and real credential checks |
| [SDK](../sdk/extension/retry_decisions.v) and [worker](../examples/extensions/local-model/stream_decisions.v) | Failure flags, status classes, diagnostic size and precedence, code boundaries, optional separators, error admission and final stream outcome | UTF-8 validation, provider text matching, HTTP parsing, I/O and worker redaction |
| [Compaction policy](../hashish/internal/contracts/compaction_policy.v) and [sequence models](../test/verification/budget_steps.v) | Layer precedence, explicit zero, room disablement, selection after revocation, access gates, strict pressure thresholds | Manifest parsing, authenticated lookup, SQLite and the browser |
| [Queued resets](../hashish/internal/contracts/queued_reset.v) and [sequence models](../test/verification/reset_steps.v) | Owner and chain admission, revision bounds, settlement order, lease loss, replay and context shape | Receipt reconstruction, transaction rollback, access checks and actual messages sent to the worker |
| [Tool arguments](../hashish/internal/contracts/partial.v) and [interruption sequences](../test/verification/partial_steps.v) | Ordered fragments, size limits, identity, latest successful save, lease ownership and exclusive final or interrupted records | Worker framing, parsing, permissions, credential checks, database transactions and recovery after process loss |
| [Unicode tool search](../hashish/internal/contracts/segmentation.v) and [sequence models](../test/verification/segment_steps.v) | Bounds on UTF-16 transformations, character category selection, forward progress, complete iteration, word status and query term limits | ICU normalization, case conversion, dictionary data, ABI calls and UTF-16 decoding |
| [Catalog recovery](../hashish/internal/contracts/tool_recovery.v) and [sequence model](../test/verification/retained.v) | Opt-in, bounded complete prefixes, ordered intent and result events, reuse of committed reads, remaining slots | Live grants, source inspection, exact provider bytes, event ownership and database durability |
| [File context](../hashish/internal/contracts/attachments.v) | Access, ordered slot bounds, distinct queue and recovery origins, original revision and unchanged selection on resume | Task history, reference equality, digest checks, role changes and provider request contents |
| [Completion decisions](../hashish/internal/contracts/completion.v) and [rejection recovery](../hashish/internal/contracts/overflow_recovery.v) | Output limit, independent context warnings, receipt eligibility, decreasing history links and single-use approval of the same selection | Decoded usage, worker request limit, stored history, authorization, selection comparison and provider calls |
| [Lease recovery](../hashish/internal/contracts/recovery.v) and [retries](../hashish/internal/contracts/retry.v) | Exact expiry, invalid checkpoints, attempt limits, retry and poll precedence, failure classification and overflow continuation | Typed timestamps, lease UUIDs, reviewed policy, stored request identity, worker effects and atomic commits |
| [Memory storage](../hashish/internal/contracts/memory.v) and [competing plans](../test/verification/memory_race.v) | Safe ID and sequence ranges, publication, stale plan rejection and stable receipts under serialized calls | Mutex behavior, scheduling, detachment, callbacks and state installation |
| [Registry decisions](../hashish/internal/contracts/registry.v) and [sequence models](../test/verification/registry_steps.v) | Compatible versions, first eligible owner, stale withdrawal, fallback retirement, batch admission and observer delivery | Host identity, JSON values, propagation of dependencies, lock scheduling, callbacks and their side effects |
| [Private provider jobs](../hashish/internal/contracts/handles.v) and [restart models](../test/verification/handle_steps.v) | Enrollment, API and model binding, expiry, frame size, mode continuity and slot retirement under competing claims | JSON decoding, current identity and grants, time source, OS keystore, SQLite commits, pipes and provider responses |
| [Job decisions](../hashish/internal/contracts/job.v) and [sequence models](../test/verification/job_steps.v) | Admission, version fencing, restored phase and restart count, claim eligibility, cancellation, outcomes, retry deadlines and blocked data visibility | Trusted identity, decoding, clock and token issuance, lock scheduling, SQLite, host callbacks and external effects |
| [Live tool output](../hashish/internal/contracts/tool_output.v) and [sequence models](../test/verification/output_steps.v) | Window and skipped-count admission, counter capacity, progress charges, stop and final delivery claims | UTF-8 decoding, overlap detection, observable scheduler order, V callbacks and host authorization |
| [Pi document storage](../hashish/internal/contracts/document_store.v) and [sequence models](../test/verification/persistence_steps.v) | Sequence checks, allocator saturation, record identity, checkpoint selection, base and delta ordering, stale writers and replacement | Private path selection, SQLite implementation, schema comparison, payload validation and host scheduling |
| [Document decisions](../hashish/internal/contracts/document_fences.v) and [transaction models](../test/verification/document_steps.v) | Sealed access, compatible declarations, pin retention, cancellation before admission, all-or-nothing visibility and stale cleanup | Handle identity, actual FIFO scheduling, schema parsing, SQLite transactions, time and snapshots |
| [Durable on Chord](../hashish/internal/contracts/store_adapter.v) and [replay models](../test/verification/store_steps.v) | Exclusive publication roles, contiguous sequences, saturating allocation, atomic replica visibility and source prefix decisions | File permissions, JSON decoding, generated indexes, SQLite isolation, actual archive and outbox agreement |
| [Pi SQLite](../hashish/internal/contracts/pi_sqlite.v) and [upgrade and retry models](../test/verification/sqlite_steps.v) | Contiguous upgrade decisions, ID and sequence bounds, revision order, retention, stale retry rejection and receipt eligibility | Schema and record decoding, SQL execution, SQLite transaction atomicity, callback timing and power loss |
| [Live journals](../hashish/internal/contracts/journal.v) and [publication steps](../test/verification/journal_steps.v) | Access, bounded retry, monotone refresh, append and flush order, receipt eligibility, stale cleanup rejection | Lock semantics, syscall results, callback scheduling, filesystem persistence and physical power loss |
| [JSONL recovery](../hashish/internal/contracts/jsonl.v) | Newer base selection, confirmation and bounds of the retained byte range after each record | Reading complete lines, matching a marker to the exact sidecar, reconstructing state and publishing the copy |
| [Reconnects](../hashish/internal/contracts/connection.v), [channels](../hashish/internal/contracts/channel.v) and [transports](../hashish/internal/contracts/transport.v) | Callback identity, timeout and wake decisions, capped backoff, queue limits, output tail retention, pause accounting, heartbeat expiry and fence acknowledgement | Event order, clock readings, current handles, actual socket and IPC delivery, listener cleanup |
| [Vroom link](../hashish/internal/contracts/chord_link.v) | Poll eligibility, bounded contiguous revisions and advancement only on acknowledgement of an outstanding page | Authenticating each read, checking room and product identity, decoding entries, retaining the offer and saving the client cursor |
| [Canvas](../hashish/internal/contracts/canvas.v) and [map](../hashish/internal/contracts/productmap.v) | Endpoint selection, request size and authorization facts, browser operation allowlist, direct access and case visibility | HTTP parsing, loopback binding, random session keys, identity checks, product selection, skill resolution and browser behavior |
| [Layout](../hashish/internal/contracts/layout.v) | Integer coordinate bounds, edit type and field count, required membership and distinct endpoints | Decoding numbers, resolving portfolio membership and permissions, ordering product IDs, storage and transactions |
| [Discussion](../hashish/internal/contracts/discussion.v) | Revision and size requirements, reply scope, independent review and eligibility for context | Hash comparison, credential detection, authoritative actor identity, SQL transactions and replay |
| [Knowledge index](../hashish/internal/contracts/knowledge.v) | Filter size limits, prefix interval membership, facet hit counts and result cap | Projecting authorized rows, canonical encoding, hashing, building the compressed tree, finding intervals, posting lists and text matching |
| [Lifecycle](../hashish/internal/contracts/lifecycle.v) | Legal case transitions, state preservation by messages and single-use observations | SQLite locking, persistence, event ordering and replay |
| [SQLite](../hashish/internal/contracts/persistence.v) | Open modes, signed byte counts and binding positions, complete bindings, read and write separation, row and backup completion, one-row inserts and commit state | Native handles, SQL statements, SQLite return codes, rollback, FTS5 and durability |
| [Catalog index](../hashish/internal/contracts/index.v) | Generation and completeness, freshness, exact ID precedence, ambiguous prefixes and remaining search capacity | Building and comparing digests, metadata reads, SQL ordering and indexing |
| [Credentials](../hashish/internal/contracts/credentials.v) | Operator action and service allowlist, distinct account names and OAuth isolation | Platform credential APIs, session migration, secrets in process memory |
| [Files and sessions](../hashish/internal/contracts/files.v) | Full write and successful close, session size limits, legacy file type, links, reparse points, ownership and permission masks | OS metadata, exclusive creation, replacement, directory permissions, system credential stores and legacy Windows DPAPI decryption |
| [JSON validation](../hashish/internal/contracts/validation.v) | Type compatibility, integer range classification and bounds, lengths, cardinality, uniqueness, required and additional fields, generated paths and ordering at a differing key byte | Strict decoding, traversal, truncation, schema references, regex and enum matching, encoding distinct values and comparing key prefixes |
| [Connectors](../hashish/internal/contracts/connectors.v) | Backend and operation selection, byte and time limits, product scope, update classification, stakeholder role, fresh review approval and acknowledgement | Comparing IDs and digests, base64 decoding, trusted driver configuration, process I/O, transactions and service responses |
| [Telemetry](../hashish/internal/contracts/telemetry.v) | Admissible event metadata, terminal count, outcome partition, nondecreasing cumulative buckets and the final count | Reading SQLite snapshots, filtering users and traces, timing, grouping by category and rendering Prometheus text |
| [CLI](../hashish/internal/contracts/cli.v) and [MCP](../hashish/internal/contracts/mcp.v) | Command arity, option scopes, telemetry format, numeric bounds, JSON-RPC routing, notifications, session initialization and protocol selection | Reading arguments and lines, decoding fields, mapping protocol versions, calling the host and writing replies |
| [HTTPS and OAuth](../hashish/internal/contracts/https.v) and [GitHub](../hashish/internal/contracts/github.v) | HTTP status parsing, frame acceptance, budgets, origin approval, polling deadlines, token responses, identity checks and credential routing | URL parsing, issuer configuration, clock and process observations, curl, GitHub CLI, TLS and provider behavior |

Rules and exit criteria share `checks_advance`. Starting at zero, only a successful check at the next expected index advances the count. A skipped, repeated or failed check puts the count in a permanent rejection state. Completion requires a positive count equal to the required total. The runtime checks every node's rules, including those on the terminal exit, before returning output.

V's [experimental verifier](https://github.com/vlang/v/blob/396bde5bf02b30ab3c3e5e7f01fbcc5078f25e92/doc/formal_verification.md) excludes modules containing C directives. Hashish confines direct bindings to [SQLite](../hashish/internal/sqlite), [ICU](../hashish/internal/nativeicu), [file operations](../hashish/internal/nativefs), [worker processes](../hashish/internal/nativeprocess), [OS credential stores](../hashish/internal/keystore) and [legacy Windows DPAPI](../hashish/internal/dpapi). The proof assumes correct caller facts, V semantics and solver results for the host target. The outer harness uses dynamic JSON and other types the verifier cannot model. Test each adapter on its target OS and exercise both acceptance and rejection paths when adding a contract.

## Moving a catalog between machines

* Keep catalog references relative with forward slashes. Use UTF-8 and preserve LF line endings for pinned files and indexed text. The repository's [Git attributes](../.gitattributes) prevent checkout conversions. Apply equivalent attributes when creating a product in a separate repository.
* Use a local filesystem with SQLite locking and same-directory file replacement. Use one catalog writer per product. Grant access only to trusted OS users through directory permissions or Windows ACLs.
* Rebuild the disposable `.hashstack/memory.sqlite` index with `sync`. Preserve `.hashstack/vroom.sqlite`, `.hashstack/lifecycle.sqlite`, `.hashstack/audit.sqlite` and any other durable state when migrating a product. Stop all writers before moving it. Users should sign in on the new machine and leave session credentials on their original host.
* Optional services and external clients have their own [connector requirements](connectors.md). The native build and local tests need no database server.
