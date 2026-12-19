# Running Hashish on different operating systems

The native CLI, V library and stdio MCP server share the same code. Install Git, Bash, a C compiler and SQLite with FTS5. Download the official [V 0.5.3 bootstrap archive](https://github.com/vlang/v/releases/tag/0.5.3) matching your OS and CPU. Add its extracted `v` directory to `PATH`. Run all commands from the repository root.

The release compiler predates `v verify`. [Setup](../scripts/bootstrap-v.sh) fetches the exact V commit in [`mise.toml`](../mise.toml), builds it with the release compiler and reuses the archive's platform libraries. The resulting `.tools/v/v version` reports the same base version with the pinned commit prefix. Rerun setup after a change to `v_revision`. The first build needs GitHub access. The optional mise tasks use the same setup.

[Native CI](../.github/workflows/native.yml) targets Linux and macOS on x64 and Arm64, plus Windows x64. It verifies the V bootstrap archive against a pinned SHA-256 digest, builds the pinned compiler, builds and tests the library and CLI, checks the catalogs and tests repeated sync, policy review and rule generation. A passing job applies to its specific runner. Other V targets, including BSD, need a native build and the same checks before deployment. Mobile, browser and embedded targets have no packaging or runtime support here.

For signed-in operations, [configure the identity provider](authentication.md) and install curl 7.55 or newer on Unix or curl 8.3 or newer on Windows. Local catalog checks and policy review work without a provider.

## Linux

On Debian or Ubuntu install `build-essential libsqlite3-dev pkg-config`. With GNU ld, the versioned runtime library `libsqlite3.so.0` also works without the development package.

```sh
bash scripts/bootstrap-v.sh
.tools/v/v -cc gcc -o bin/hashish cmd/hashish
.tools/v/v -cc gcc test hashish cmd/hashish
./bin/hashish check
./bin/hashish sync --root examples/dispatch
./bin/hashish rules inspect result
```

After building, run `node --test test/integration/oauth.test.mjs` with Node.js 24, OpenSSL and curl to test the signed-in CLI and MCP server. This Linux test starts a loopback HTTPS provider, creates an isolated home and product, verifies the user’s workflow trace, then revokes the session while MCP is running. It needs no company account or npm packages.

## macOS

Install the Xcode command line tools with `xcode-select --install`. The system SQLite library on current macOS includes FTS5.

```sh
bash scripts/bootstrap-v.sh
.tools/v/v -cc clang -o bin/hashish cmd/hashish
.tools/v/v -cc clang test hashish cmd/hashish
./bin/hashish check
./bin/hashish sync --root examples/dispatch
./bin/hashish rules inspect result
```

## Windows

Install [MSYS2](https://www.msys2.org/) and use its UCRT64 terminal to install the compiler and matching SQLite package.

```sh
pacman -S --needed mingw-w64-ucrt-x86_64-gcc mingw-w64-ucrt-x86_64-sqlite3
```

Use PowerShell with Git for Windows installed. Adjust the MSYS2 and Git locations if needed. Keep the UCRT64 directory on the runtime path for the SQLite DLL and its dependencies, including when launching from an MCP client.

```powershell
$env:Path = "C:\msys64\ucrt64\bin;$env:Path"
& "C:\Program Files\Git\bin\bash.exe" scripts/bootstrap-v.sh
.\.tools\v\v.exe -cc gcc -o bin/hashish.exe cmd/hashish
.\.tools\v\v.exe -cc gcc test hashish cmd/hashish
.\bin\hashish.exe check
.\bin\hashish.exe sync --root examples/dispatch
.\bin\hashish.exe rules inspect result
```

Windows normally prevents replacing a SQLite file held by a reader. Hashish copies the committed snapshot into a read-only in-memory database before returning an index handle. Allow one index's worth of RAM per open handle. Close handles promptly. A separate program holding the original database open can still block sync.

## Formal verification

Install [Z3](https://github.com/Z3Prover/z3) with `apt install z3` on Ubuntu or `brew install z3` on macOS. On Windows, add the solver's `bin` directory to `PATH`. You can also set `Z3_EXE` to its absolute path. Ordinary builds and tests need no solver.

```sh
.tools/v/v verify hashish/contracts.v
```

Both Linux CI jobs and `mise run release` require this check to pass. A skipped function, a counterexample, an unknown result or a solver error fails verification. V checks contracts at runtime in ordinary builds and removes those checks in `-prod` builds.

* `agent_has_grant` accepts exactly registered agents who are the master or have the requested grant. Registry lookups and tool denials remain separate broker checks.
* `context_page_end` assumes a valid start offset and a nonnegative budget. It proves that the endpoint stays within the input, consumes the available budget unless the input ends first, and avoids integer overflow. UTF-8 boundary adjustment happens afterward.

These are [experimental V proofs](https://github.com/vlang/v/blob/396bde5bf02b30ab3c3e5e7f01fbcc5078f25e92/doc/formal_verification.md) of the selected functions. Caller behavior, the rest of the harness and compiled binaries remain outside the proof.

## Moving a catalog between machines

* Keep catalog references relative with forward slashes. Use UTF-8 and preserve LF line endings for pinned files and indexed text. The repository's [Git attributes](../.gitattributes) prevent checkout conversions. Apply equivalent attributes when creating a product in a separate repository.
* Use a local filesystem with SQLite locking and same-directory file replacement. Use one catalog writer per product. Grant access only to trusted OS users through directory permissions or Windows ACLs.
* Rebuild the disposable `.hashstack/memory.sqlite` index with `sync`. Preserve `.hashstack/lifecycle.sqlite`, `.hashstack/audit.sqlite` and any other durable state when migrating a product. Stop all writers before moving it. Users should sign in on the new machine and leave session credentials on their original host.
* Optional services and external clients have their own [connector requirements](connectors.md). The native build and local tests need no database server.
