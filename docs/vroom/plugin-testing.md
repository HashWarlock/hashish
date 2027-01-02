# Testing Vroom plugins

Use `import hashish.testing` in a native test or an offline example. A test can load a compiled plugin, exercise a command, or submit a prompt to a Durable worker with a scripted model. The [Billing example](../../examples/vroom/plugin-testing/main.v) keeps its review result across a worker restart.

```sh
.tools/v/v -cc gcc run examples/vroom/plugin-testing
.tools/v/v -cc gcc test hashish/testing
```

```text
Billing  |  Check saved. Restarting the worker.
Review   |  No critical findings.
Billing  |  Ready for owner review.
```

## Build typed test inputs

Use `testing.test_ids()` for synthetic IDs. Each ID retains its V type and serializes to its wire value. A session can become a workspace through `session.workspace()`. Use `ids.thing_as[Note](name)` to distinguish two kinds that share the same textual identifier. Use `testing.id_of(kind, row)` to narrow a stored row by kind or implemented interface.

```v
ids := testing.test_ids()
root := ids.workspace('pi')
team := ids.workspace('billing')
url := testing.target_path([root, team], ids.thing('ticket:9'), face: 'view',
    view: ids.view('demo.files'))!
assert url.len > 0
assert ids.folder('/team/notes/../decisions')!.value == '/team/decisions'
```

The folder helper normalizes absolute POSIX, Windows drive and network share paths without opening the filesystem. Directory access still goes through a machine connector. Use `testing.browser_options(env)` to test the skip reason and screenshot folder with an explicit environment. `testing.browser_defaults()` reads the three Pi test settings. Neither launches a browser.

`loader.built_in_plugin(name)!` resolves a declared logical folder in the current built-in checkout. `host.serve_config_files()!` returns owners and conflicts in its config registry. Use `testing.stand_in_config()` to test an absent config layer and a detachable reader.

## Test one Things kind

Supply a trusted `testing.KindPlugin` with a server plugin, a `MakeKind` declaration and a binding callback. The callback selects the granted names, static members, live signals and callable methods from the signed actor's effective role. It must release its resources in `close`. The [working example](../../hashish/testing/kind_server_test.v) also provides a worker part that reads a live note.

```v
server := testing.kind_server(spec, ctx, [])!
defer { server.close() or {} }
person := server.person('Ada', '')!
actor := testing.Actor{kind: 'person', id: person.person}
note := server.thing_in(server.pi, name: 'Launch review')!
group := server.holders([actor], server.pi, note)!
defer { group.release() or {} }
assert group.held[0].member(0)!.str() == 'editor'
```

Use `holding` for a single callback, `holders` for simultaneous references and `granted` to inspect sorted names. The host follows every bound state signal. A failed acquisition releases earlier bindings before returning. Setting the role to `'none'` denies access. Passing V's `none` removes the override. A change of access revision invalidates the previous snapshot. Reacquire after permission changes.

`server.workspace(session)!` creates a place with an editor grant for that session. `giving` resolves all requested IDs and depths together and passes ordered references to the worker's registered part. `testing.tool_names(part)` lists its tools. `testing.run_tool(part, name, args, ctx)!` checks the arguments, invokes one matching action and joins its text output. A retained reference cannot be used outside the callback. `testing.expect_refused` checks the structured reason and optional message key. Test infrastructure errors fail this expectation.

Reload replaces a declared server factory and refreshes the make registration. An unsuccessful build preserves the working edition. A successful reload closes the old bindings. The Things store and per-session workers survive. Use `kind_server_on(spec, ctx, [], false)` to disable counting for a timing run. Event streams and binary payload tests use the [loopback host](#bind-a-test-object).

## Run an isolated plugin

Give `testing.test_plugin(plugin, facet)!` a `testing.Plugin` and a `testing.Facet`. The default is a server. Choose `kind: 'worker'` and supply a session for a worker. The worker runtime carries an idle interval of 300,000 ms by default. Supply an `on_idle` callback to [test worker shutdown](#test-worker-shutdown) with a virtual clock. Stubs can contribute to the same registries. A worker's optional server stand-ins can declare server commands and configuration files.

Each start creates a private temporary directory. The test home, data, state and cache live under it. Configuration and data share one directory, with plugin files under `data/plugins`. The directory names are available on `host.runtime.dirs`. Use `testing.stand_in_config()` for empty configuration at generation one. Neither layer reads personal settings.

Supply a `start` callback that returns a cleanup function for any fixture resources. The host runs registered cleanup functions in reverse order, including when a later setup fails. If a callback fails before returning its cleanup function, it owns that partial setup. Always call `host.close()!` when finished.

A declaration consists of a registry kind, an optional object type and items. Names and duplicates follow the [native registry rules](plugin-registries.md). Inspect `host.registry(kind)!`. A command handler receives the caller, winning reference and arguments. It owns any role checks beyond the test identity.

### Test worker shutdown

Use absolute milliseconds starting from zero. Advancing the clock calls the host once for each completed idle interval. The callback receives a stop request. The host decides whether to retire the worker or keep it available for another case.

```v
host := testing.test_plugin(testing.Plugin{ name: 'pi.runner' }, testing.Facet{
	kind: 'worker'
	session: 'billing'
	idle_ms: 1000
	on_idle: fn () { println('Idle') }
})!
defer { host.close() or {} }
object := host.hold_worker(.reference)!
object.release(10000)!
assert !host.advance_worker(9999)!
assert host.worker_activity()!.lingering == 1
assert !host.advance_worker(10000)!
assert host.advance_worker(11000)!
assert !host.advance_worker(12000)!
```

Isolated tool calls count automatically until they return or fail. Hold a `.job` for background work or `.busy` for an additional plugin signal. Release each handle once. Only a `.reference` can have a positive delay. An object remains busy until the clock observes its expiration. A full idle interval then starts. There are at most 256 live handles, including calls and lingering objects. A declared `worker_busy` count also blocks a stop.

Use `worker_activity()!` to inspect the counts. Call `end_worker()!` to take ownership of shutdown, disarm pending timers and prevent new work. Outstanding calls and releases may finish. Call `close()!` for final cleanup. Clock reversal, an absent callback and a server fixture all prevent clock operations. See the [executable cases](../../hashish/testing/worker_idle_test.v).

### Test stored worker sessions

Use a test server with the `pi.runner` plugin selected. The [worker directory tests](../../hashish/testing/worker_files_test.v) place synthetic data in the server’s private `data/workers` folder. The API accepts a session ID. The host owns all paths.

```v
files := host.worker_files(testing.WorkerStops{
	stop: stop_session
	drain: finish_queued_start
})!
sessions := files.stored(ctx)!
if 'billing' in sessions {
	files.remove('billing', ctx)!
}
```

Both callbacks take a session ID and return `!`. Suspend the route and wait for its current worker in `stop`. In `drain` wait for a queued start to settle and stop any replacement. Keep callbacks independent of the same session’s file queue and allow them to finish after cancellation. Use a V `context.Context` for each operation.

A listing returns sorted session directories. IDs start with an ASCII letter or digit, continue with letters, digits, hyphens or underscores and contain at most 128 bytes. The V host also excludes Windows device names on every OS. Unknown paths, aliases, links and replaced directories cannot authorize deletion. A valid session with no directory still follows the stop sequence.

Cancellation lets the caller leave a blocked listing or stop. The host keeps its cleanup lease until the underlying work returns. Once deletion starts, the caller waits for its actual result. Read or remove operations require the selected runner and a live test server. Removals for a given session run in arrival order. Different sessions can proceed independently. Up to 64 requests may be outstanding per host. A failed deletion can leave a private `.retiring-` directory for fixture teardown.

## Load a reviewed V checkout

Use `facet_inputs(root, path, layout)!` to inspect a private fixture folder relative to a trusted root. The returned rows contain folder, repository, manifest name, kind, enabled flag and digest. A scoped folder such as `@acme/suite/polls` keeps its full name. The manifest name, such as `acme.polls`, identifies the plugin on a test server.

- Choose `.plugins` for a folder of repositories. The scanner follows explicit `chord.plugins` listings in `package.json`. Choose `.standalone` for a single plugin or `.builtins` for a trusted built-in tree.
- Use a V module with `plugin.json` and at least one of `server.v`, `worker.v` or `web.v` at its root. The fingerprint covers regular files through 32 levels, including nested V sources, manifests, C headers and binary assets. An edit inside a listed plugin affects that plugin. A change in its shared repository affects every member. The scanner excludes Git metadata. It includes unused files, so keep build outputs elsewhere.
- For a linked build, the test host supplies reviewed `LinkedFacet` entries. Each pairs a known input with a V function compiled into the test binary. Use `facet_loader(root, path, layout, links)!` to create a cache for this checkout. Call `close` when finished. Linked builds use only the supplied callbacks. For native builds, see [Compile reviewed V facets](#compile-reviewed-v-facets).

### Review imported modules

Use the same options for discovery, approval and loading. Automatic discovery is off by default. The [Billing example](../../examples/vroom/compiled-facets/main.v) authorizes the `modules` namespace in its private checkout.

```v
options := testing.FacetOptions{ import_roots: ['modules'] }
dependencies := testing.facet_dependencies(root, 'plugins', .plugins, options)!
inputs := testing.facet_inputs(root, 'plugins', .plugins, options)!
```

Review the relative names and each digest before granting access. `import modules.messages` selects `modules/messages` and follows its imports in approved namespaces. A namespace may contain several path components, such as `library/shared`. Imports in shared repository code apply to every member. All V files in a selected tree count, including generated sources already present, platform files and conditional branches. An asset edit inside the tree affects only its consumers. A new file in an unrelated sibling directory leaves the approval intact.

For files outside those namespaces, add `dependencies: [testing.FacetDependency{folder: 'billing', path: 'assets/labels'}]`. Manual declarations and discovered modules selecting the same bytes share a digest. The host can declare up to 64 namespaces and 64 explicit inputs. Each plugin may reach 64 distinct directories. Duplicate visits and cycles count once. The compiler decides whether the imports are valid V.

A missing imported directory marks that plugin's rows `unresolved`. Its workers report `failed` without running a callback. Recheck and approve the new inputs after restoring the directory. Unsafe paths, overlapping namespaces, a bare namespace import, a missing explicit directory and links fail discovery. The loader never fetches packages. A trusted test host may [generate an entry](#generate-a-reviewed-entry) using an explicit V function.

In a built-in copy, the host can explicitly select `copy/auth/contracts`. A provider that imports `copy.auth.contracts.session` then receives the session module. The auth plugin's manifest and private entry stay out of the provider's build. Call `loader.dirty_folders()!` for a fresh, sorted comparison with the opening snapshot. An edit to that contract marks `auth` and `providers`. Editing auth's private server marks only `auth`. This check also finds added and removed folders, requires no builds, and clears a mark after exact restoration. It runs on demand.

Use `loader.plugin_facet(folder, kind)!` to resolve one entry. A cached entry is checked against a fresh inventory before return. Changes during a build prevent publication. Restoring the reviewed bytes makes a previous successful build eligible again. Concurrent requests share a build. A failed build leaves no cache entry. Use `loader.worker_scripts()!` to inspect enabled workers in discovery order. A build can fail independently. Invalid discovery rejects the root. Select only successful registrations when building a test server.

To test an edit, review the new source and open a new loader with the updated approval and implementation. Call `loader.apply_workers(server, expected, folders)!` with the current server revision and the requested folders. Then call `h.reload_workers()!`. A renamed plugin, changed repository, missing build or altered tool contract blocks the batch. Active test workers keep the last approved snapshot until an edit is explicitly applied.

### Generate a reviewed entry

Use a host callback when a server, worker or web entry needs a build step. In the [preferences example](../../test/integration/browser_sessions/choices.v), a small `web.v` supplies the module declaration. A separate V file supplies the verified function bodies.

```v
options := testing.FacetOptions{
	generators: [testing.FacetGenerator{
		folder: 'preferences'
		kind: 'web'
		sources: ['decisions/preference_choice.v']
		generate: choice_source
	}]
}
inputs := testing.facet_inputs(root, 'preferences', .standalone, options)!
```

Pass the same options to `compiled_facets` after reviewing the input. The generator has signature `fn (entry string, files map[string]string) !string`. It receives the original entry and the declared files from a single snapshot. It must be deterministic, safe to run concurrently and free of side effects. The loader can call it during discovery, before an approval decision, on cache hits and at exit. Only the trusted host can register code. It runs in the test process with the host’s privileges.

- Choose an existing folder and entry kind. The loader accepts up to 64 generators and up to 64 additional files per generator. Name each file relative to the private root, in a directory outside the plugin tree, SDK, Git metadata and installed packages. Duplicate entries, aliases, links, missing files and traversal fail discovery.
- Return a nonempty V source file in UTF-8. It counts against the same 64 KiB file limit, 512 files and 4 MiB as physical inputs. The original stays on disk. The private compiler receives the generated entry and selected modules. Declaring a generator input alone never copies that input into the compiler tree.
- Each approval binds the template, source names and bytes, output bytes and resolved imports. Review changes even when they generate the same code. The exit check names changed source files for successful builds. If those files are unchanged but the generator fails or returns different code, it reports the entry name. Restoring the original inputs permits reuse only after the normal grant checks.

### Check inputs at test exit

Wrap the entire suite with `loader.run_checked(body)!`. The body receives the loader and returns `!`. The runner rechecks the files used by successful builds after the body and its deferred cleanup return, including on a returned error or an early `close`. Keep the checkout available until the check finishes. In an executable, use the [Billing entry point](../../examples/vroom/compiled-facets/main.v) pattern.

```v
loader.run_checked(review_billing) or {
    eprintln(err.msg())
    exit(1)
}
```

Read the changed paths relative to the private root. Repeated and nested runs on one loader are refused. A failed checkout identity check withholds names. Callback errors are reported generically to keep private messages out of logs. The runner is scoped to this suite. A forced termination, panic or direct `exit` inside the body bypasses the final check. Return errors to the runner.

For manual teardown use `loader.close_checked()!` to retire the loader and fail the test if a kept input changed or disappeared. The error names the affected relative paths. Use `loader.changed_inputs()!` to inspect the same list while the loader remains open. Failed builds contribute no files. As in Chord, the final check skips installed packages under `node_modules` and ignores files restored to their original bytes. It reports each changed file once. Before reuse, full discovery also detects newly added files. Use plain `close()` for an intentional edit test or as a deferred fallback.

See the [V tests](../../hashish/testing/facet_loader_test.v) for an end-to-end checkout, edit, restart and cleanup. The [pinned comparison](../../scripts/vroom-facet-loading-conformance.mjs) checks Chord’s listing and input audit alongside Roam’s cache with filesystem and build substitutes. V uses real temporary directories. The cache tests use linked callbacks and the compiler tests build executable files. The scanner accepts at most 64 plugins, 512 input files and 4 MiB per checkout. Individual files have a 64 KiB limit and selection documents a 16 KiB limit.

## Start from a built-in checkout

Open a loader with `.builtins` and inspect `loader.builtins(['chrome'])!`. The preview reports selected folders and omitted manifest names without invoking a builder. The original reviewed checkout supplies the list used to report missing plugins. Use `loader.test_server(testing.Options{ leave_out: ['chrome'], plugins: [extra] })!` to start the server with those built-ins and a separately supplied plugin.

In this method `leave_out` names top-level plugin folders. A manifest name, an unrelated folder or a previously removed plugin fails the selection. The loader discovers the current checkout for each call, skips excluded folders, builds enabled server and worker entries and checks the inventory again before startup. A failed build prevents startup. A trusted replacement such as `pi.chrome` may be supplied in `plugins` when the corresponding folder was left out. The replacement keeps its own identity. Use a new loader when approving edits. The ordinary `testing.test_server` helper still accepts already constructed plugins and uses their manifest names for exclusions.

## Compile reviewed V facets

Run [Billing](../../examples/vroom/compiled-facets/main.v) with the repository's V compiler and GCC. Use `-cc clang` on macOS.

```sh
.tools/v/v -cc gcc run examples/vroom/compiled-facets
```

```text
Reader   |  Review denied.
Casey    |  Hold for review
Worker   |  Hold for review
Recovery |  Hold for review
```

Use this test API only with trusted V code and a trusted toolchain. The compiler and its children have the host account's privileges. The private checkout and limited build environment provide no OS sandbox. Keep secrets out of the test files.

1. Review the inputs and record each approved digest outside the checkout. Use an `ext.` plugin name followed by a valid plan ID. Each native server or worker entry is a V program that implements [the worker protocol](../../sdk/worker/worker.v). The server declares commands. The worker declares replay-safe tools with host argument validators and an optional final `sections` method. The limit is 32 methods per entry.
2. Call `testing.compiled_facets(root, path, layout, builds, permit, options)!`. Each `FacetBuild` selects one reviewed input. The host's `FacetPermit` checks the input, ordered methods and operation. Return zero to deny or a Unix time in seconds at which access ends. Validate the image digest after compilation, the session and method for worker calls and the caller for server commands. The host checks `compile` during the build, `publish` on reuse, `start` on launch, `member` for calls and `command` before and after a server request.
3. Call `loader.server_plugin(folder)!` to combine the server and worker from the same checkout for a test server. To test the worker alone, use `loader.plugin_facet(folder, 'worker')!`, then `test_plugin` with a worker session. Check `isolated_sections()!` and `isolated_tool(name, receipt, args)!`. The tool must return exactly the result accepted by Durable, such as `{"text":"Hold for review"}`. Check the [example worker](../../examples/vroom/compiled-facets/plugins/billing/worker.v) for the envelope.
4. Use the [checked runner](#check-inputs-at-test-exit) when the source is expected to remain unchanged. To try a reviewed edit while a turn is open, apply the new worker to the server, settle the original turn and then reload the harness. A restarted server needs a fresh sign-in.

The compiler uses a private copy of the approved files, the pinned worker SDK, V's standard library and explicit module paths. It never requests package installation. It rejects builds taking 120 seconds or longer, combined diagnostics and output over 256 KiB, and executables larger than 16 MiB. Each host launches its own child from the captured image. Keep dependencies explicit, including files referenced by `$embed_file`. A web entry has a separate [WebAssembly build](#compile-a-web-fixture).

### Compile a web fixture

Start with a reviewed `web.v` in the same checkout. Use a V `module main` with an empty `fn main() {}` and public functions for the reviewed operations. The [preference example](../../test/integration/browser_sessions/choices.v) uses a [generator](#generate-a-reviewed-entry) to prepare the production V decision functions for the browser. The WebAssembly backend needs the function bodies without their postconditions. The native verifier checks those postconditions in the [original source](../../hashish/internal/contracts/preference_choice.v).

```v
build := testing.FacetBuild{
	input: approved
	exports: ['preference_change', 'preference_pick', 'preference_answer']
}
loader := testing.compiled_facets(root, 'preferences', .standalone, [build], permit)!
defer { loader.close() }
web := loader.web_facet(approved.folder)!
assert web.exports == build.exports
loader.close_checked()!
```

Here `approved` is the reviewed web input and `permit` is the test host's authorization callback. The host authorizes `compile` for the input and ordered members, `publish` for the image digest and `web` for each delivery. Reject unknown operations. A cached build still requires fresh publication and delivery decisions. The loader checks the checkout again after the callback. A returned byte snapshot belongs to the trusted adapter. Revocation blocks later requests. The adapter must dispose of previously delivered code when access ends.

- Declare one to 32 distinct function names. A web entry cannot also declare native tools, commands or prompt sections. `loader.server_plugin` ignores web entries.
- The [V reader](../../hashish/testing/facet_web.v) limits the image to 1 MiB and checks section lengths, the version, the exact export set and the absence of imports and automatic start sections. The pinned compiler adds `memory`, `__v_alloc`, `main` and `_start`. Use only declared operations. The browser must validate the full module and instantiate it with no imports.
- The compiler keeps a private home, module path and working tree. V reuses its own compiler tools via the host's absolute `VTOOLS_CACHE_DIR` or platform cache. Use a trusted compiler cache. No user V flags, package fetches or worker SDK are needed by a web entry.

The [loopback example](../../test/integration/choice-fixture.mjs) checks the digest, asks the WebAssembly engine to validate the module, and renders a choice row using synthetic options. Only signed-in contexts can open the page. Run both [browser cases](quality.md#signed-in-browser-sessions) after building the driver.

```sh
CHROMIUM_PATH=/usr/bin/chromium node test/integration/browser-sessions.mjs bin/browser-sessions --choices
```

## Exercise a test server

1. Pass built-in fixtures and plugins to `testing.test_server(options)!`. Use `leave_out` for named built-ins. Unknown exclusions and duplicate active names fail setup. The test server carries a 300 ms idle interval by default.
2. Obtain a test-only identity with `host.token('person', 'casey')!`. Pass `'Bearer ' + token` to `host.command`. Each issuance for a person has a distinct sign-in ID. Unknown or malformed headers have no identity. An isolated facet instead runs as its host principal.
3. Use `host.on_close` to register client cleanup. Set `recording` to count commands, worker restarts and callers joining an in-progress restart. Counts start over in the replacement server. Reading a counter without recording fails.
4. Call `host.stop()!` to retire tokens, drain work and close resources while keeping the data. A failed client cleanup cannot prevent plugin cleanup. Call `next := host.restart()!` to transfer the same data to a fresh test server. Only a successful restart transfers ownership. The previous handle can no longer delete the directory.
5. Call `close` on the final owner to remove its private tree. The host checks directory identity before reopening or deleting a tree. A replaced directory fails the check. Where a test deliberately replaces a directory it must restore it or clean up both paths itself.

Only trusted test code belongs here. The server starts without a listener. A test can explicitly [enable a private loopback listener](#test-a-client-over-loopback). Its opaque random tokens live in one test instance's memory and work only with that instance. No real account or credential is needed. The [dependency check](../../scripts/check-boundaries.awk) keeps the production API, service and CLI independent of the test module. Compiled callbacks have the test process's privileges. This facility provides no sandbox for untrusted code.

### Check compiler inputs before a worker update

A [test server](../../hashish/testing/server_bases.v) can guard worker replacement against changes in the server, worker and page code they depend on. Choose the mode when creating the server.

- A checkout uses `bases: .recorded` by default. Supply `base_reader` from the trusted build host. It returns `testing.BaseInputs` with lowercase `sha256:` fingerprints of the server and worker inputs. Supply a page fingerprint when there is a page. The compiled-in fixture has no mutable inputs to inspect if no reader is supplied.
- A host with installed code can set `bases: .installed`. It skips the checkout reader. The server still checks the worker registry, the expected revision and every edit in the batch.
- The `recording` option controls telemetry independently of `bases`.

Call `server.record_bases()!` to record the initial values or inspect a later comparison. The first eligible `apply_workers` also creates a record. A changed input blocks the entire edit. The review lists only the affected areas in server, worker and page order. Failed reads, invalid digests and overlapping edits cannot replace the record or advance the revision. Restore the inputs or restart the server with a reviewed build. A restart preserves the mode and reader and takes a fresh record on the next comparison.

The reader runs outside the server lock and may use the private tree. It must return before the test owner can finish stopping the host. Keep any compiler work bounded and never stop the same host inside the callback. The host compares the snapshots supplied by the build adapter. The adapter owns discovery, hashing and the relationship between each snapshot and the compiled code.

See [worker tests](../../hashish/testing/server_bases_test.v) and [comparison results](quality.md#test-server-bases).

## Test a client over loopback

Call `site := host.loopback(testing.ListenerOptions{})!` on a multi-plugin test server. The address always uses an ephemeral IPv4 loopback port. This opt-in helper neither starts the product map nor changes production routing. Use only synthetic principals, data and trusted test callbacks.

- Call `site.client('person', 'casey')!` to start a signed-in client. Use `principal()!` to check its sign-in and `command(name, args)!` to exercise the live server registry. A handler must check its own permissions. A refused command returns a generic error and leaves the client usable.
- Test HTTP authentication with `GET /_probe/principal` at `site.address`, using a token from this server. The route refuses browser origins, cookies, request bodies and duplicate headers. Missing or foreign credentials get HTTP 401. An unlisted host gets HTTP 403. Keep authorization headers out of logs.
- For public address tests pass a live `authorize` callback in `ListenerOptions`. It receives the authenticated actor and an edit flag. Return an `AddressGrant` with the current role, session liveness and approval. The optional `other` list represents host contributions from other plugins. Use the client's `addresses()!` and `change_addresses(delta)!` on this same server.
- Call `site.client_at('person', 'casey', 'proxy.example:8443')!` for an admitted authority with an explicit port. Only the HTTP Host header changes. The client connects directly to the private test socket without a DNS lookup or proxy. Removing the host also prevents further calls on its live sockets.
- Close individual clients with `close()`. The server closes remaining clients and joins the listener on stop. After restart, open a new listener. The host list persists in the private tree. Sign-ins expire and old client handles cannot reach the new server.

This [V suite](../../hashish/testing/loopback_test.v) uses real HTTP and binary WebSockets with Chord hello, call, result and error frames. A prebound test object supports identity, commands and address operations. A server can also [register test objects](#bind-a-test-object). The listener serves six simultaneous connections, with four waiting slots, one request per HTTP connection, 16 KiB per WebSocket message by default and 256 sequential calls per connection. The [transport contracts](../../hashish/internal/contracts/fixture_transport.v) and [recovery model](../../test/verification/fixture_transport_steps.v) cover authorization at dispatch and response, replay and restart.

## Drive a conversation

Include `testing.test_model_provider()` explicitly in the test server's plugin list. Select only the registered plugin or repository names required by the worker. `testing.worker_scripts` resolves those selections in server order, collapsing overlapping matches. It returns native names. It does not compile source text. A missing selector, duplicate tool, missing model fixture, or tool without a replay guarantee prevents startup.

- Start with `testing.test_harness(server, options)!`. Its session and workspace share an ID. Its store is separate from the server's data. Closing the server also closes its workers.
- Use `respond` to replace the answer queue. Supply plain text, `call_answer` for a single tool call or `calls_answer` for an ordered batch. A driven queue consumes one entry per committed model response. Exhaustion leaves the request pending for the next `respond`. The separate `scripted` helper selects by assistant history and repeats the final answer as Pi's provider does.
- Use `ask` for a complete prompt. For a recovery test, use `submit` with an explicit ID, `step` to commit one phase, and `settle` with the same ID to finish. Inspect `view` for the durable phase and submission statuses.
- Read `latest`, `results` and `sections` for the most recent model request. Only text blocks contribute to the result text. Later system sections replace earlier ones. A null value removes a section. The `held` helper prefers the concrete kind's slot over the first interface fallback.
- Use `reload` to replace approved native actions between turns. A batch must preserve each owner, name and version. The original argument validator remains in force. A pending call prevents replacement. A failed update leaves the old actions in place.
- Call `restart` from the controlling test to interrupt work. Concurrent callers join one restart. A tool interrupted before commit may be called again with the **same call ID**. Use an idempotent action or check an effect receipt. The test checks one durable result after two invocations. It cannot guarantee a single external effect.
- Call `close` to drain pending work, release SQLite and remove the private directory. Do not wait on the host from inside its own callbacks. A controller in another thread may stop or restart it. The scripted queue and observation history live in the test process. Worker restart keeps them. Process termination does not.

The test server accepts 64 active plugins, 256 synthetic sign-ins and 256 client cleanups. One harness accepts 32 tools, a queue of 128 responses, and eight calls per response. A single `settle` performs up to 256 steps. Durable applies its own validation to requests and responses.

## Test image and classifier tools

With the test provider registered, inspect `h.faux_models()!` for the two conversation models and the image and classifier definitions. The image and classifier run entirely in memory. They do not advance the scripted response queue or read a real model credential.

```v
picture := h.generate_images('faux-image', 'Preview Billing')!
questions := [
    testing.ClassifierQuestion{ id: 'eligible', kind: 'bool' },
    testing.ClassifierQuestion{ id: 'priority', kind: 'score' },
    testing.ClassifierQuestion{ id: 'verdict', kind: 'choice', choices: ['review', 'hold'] },
]
reply := h.classify_batch('faux-classifier', questions)!
```

Every image result carries one base64-encoded transparent 1×1 PNG. The classifier returns a probability of one, a score of zero or the first listed choice. An empty choice list returns the empty string. The response includes provider, model, API, stop reason and a timestamp in milliseconds. A closed or restarting worker cannot supply a result.

Use at most 32 KiB for an image prompt and 64 uniquely named questions in a batch. Each choice question accepts up to 64 ordered strings of up to 256 bytes. The [tool test](../../hashish/testing/faux_models_test.v) exercises a nested provider call and recovery from a committed receipt.

### Prepare worker images

Use `h.images()!` to process image bytes in a worker test. An isolated worker facet exposes the same processor through `instance.runtime.images`. A server facet has no processor.

```v
images := h.images()!
thumbnail := images.prepare(bytes, 'image/png', testing.ImageLimits{ max_width: 200 })!
result := images.after_tool(tool_result, false, testing.ImageLimits{})!
```

A prepared image includes base64 `data` and `mimeType`. A resize adds the original and final dimensions in `resized`. A format change adds `convertedFrom`. A damaged image or one that cannot fit returns JSON null. Invalid limits and retired handles return errors. Set the second argument of `after_tool` to `true` to leave a nested result unchanged.

Acquire a new processor when the worker restarts. [Worker tests](../../hashish/testing/worker_images_test.v) cover retired plugins, failed replacements, restart and shutdown. [Direct comparisons](../../hashish/internal/roomimages/processor_test.v) check the result against Pi and Photon.

## Check live plugin replacement

The [linked probe](../../hashish/testing/hot_swap_linked.v) starts a private V server, a Durable session worker, a test model and one signed-in page. Use it to verify which version a user sees after an update. Every run owns its data directories and closes the clients on exit.

1. Give each `HotSwapPlugin` a `Plugin` with its fixed name, command declarations and tool schemas. For each implemented kind supply a versioned `server`, `worker` or `web` builder. Version zero is the initial load. The server and worker builders return factories. The page builder returns a `HotSwapScript` with a fresh reviewed digest and loader.
2. Set the suite's test person, owner policy, live component permissions and digest approval. The ordinary checks run on each load. A missing grant, a changed document or a missing live version stops the run.
3. Use `tour` to inspect the signed client's commands, worker turns and rendered page frame. A failed setup must preserve just that host's previous working version. Other hosts may advance. Compare intentional failures explicitly.
4. Run at least two updates. The `together` lane edits every component, `idle` tours only once and `alone` edits one plugin at a time. Supply `alone` to limit the changed plugins while observing the others.

~~~v
// suite contains trusted, linked V factories and the reviewer's policies.
for lane in ['together', 'idle', 'alone'] {
    report := testing.hot_swap_linked(suite, testing.HotSwapSequence{
        lane: lane
        applies: 3
    }, context.background())!
    assert report.clean(), report.apply_failures.str() + report.retained.str()
}
~~~

See the [runnable suite](../../hashish/testing/hot_swap_test.v) for a rejected command, worker and page update followed by recovery. For a custom host or removal test, pass a `HotSwapDriver` to [`hot_swap_probe`](../../hashish/testing/hot_swap.v). Use the offer's [factory or loader adapter](../../hashish/testing/hot_swap_host.v) to attach its marker to the installed instance. Finish setup before returning from `apply`. Custom hosts can store the result of `offer.retain()!` with the instance instead. Each offer transfers its marker only once. The probe checks the current version and allows a replaced version to survive until the following update, with up to five seconds for handover. An unsupported collector stops the probe.

### Replace a server command

A linked `Plugin.server` returns a command handler and cleanup hook. Read `host.server_revision(name)!` and submit that revision with `host.apply_server(name, revision, factory)!`. Only the test host can submit a factory. Existing command keys and access checks stay in force. New callers switch immediately. A call still using the old version must finish before its cleanup runs, and the caller receives no stale result.

For a compiled server, review the changed source and create a new `FacetLoader` with `testing.compiled_facets`. Use that loader to replace the executable. In this example `reviewed` is the new loader, `ext.billing` is the registered plugin name and `billing` is its folder.

```v
revision := host.server_revision('ext.billing')!
next := reviewed.apply_server(host, revision, 'billing')!
assert next == revision + 1
```

The new build must come from the same checkout, layout, repository and plugin folder. It must have a different input digest and exactly the same ordered command names. The host starts the new child privately, checks approval again and rescans the inputs before switching. A linked factory cannot replace a compiled server. Server and worker revisions advance independently.

A conflicting revision, changed compiler input, expired grant or failed setup leaves the current handler in place. A cleanup failure after publication is reported and blocks restart. Otherwise restart reopens the latest accepted version with a new sign-in. See the [server implementation](../../hashish/testing/server_edits.v), [Billing example test](../../hashish/testing/facet_compiler_test.v) and [measurements](quality.md#live-plugin-replacement).

## Replace a running worker plugin

A test server can now ship a new implementation of a selected plugin to its workers. Add a compiled V factory to the plugin’s `worker` field. It receives the worker’s session ID and private directories and returns a `WorkerFacet`. Supply one action per declared tool, the prompt sections this plugin owns and a cleanup callback. A plugin that contributes only sections needs no actions. Release partial setup in the factory if it returns an error.

```v
version := server.worker_revision()!
server.apply_workers(version, [testing.WorkerEdit{
    plugin: 'inventory'
    load:   revised_inventory
}])!
h.reload_workers()!
versions := h.worker_versions()!
println(versions['inventory'])
```

- The server accepts one revision at a time. Stale revisions, duplicate names and unregistered factories fail the entire edit. A worker receives only its selected plugins. Existing argument validators, version numbers, replay rules and tool order stay in force.
- A reload prepares changed objects while the worker is idle. An unsuccessful factory keeps its prior object. Other valid edits take effect and the call returns `WorkerFailure` with the failed names. Retry with `reload_workers`. The harness’s `worker_revision` identifies the server snapshot it considered. Read `worker_versions` for the actual versions running, including any retained after failure.
- A mismatched action set, duplicate prompt key or superseded snapshot cancels publication. The harness releases acquired objects in reverse order. If retiring the old objects fails after publication, the new versions remain active and cleanup reports the failure.
- A restart creates fresh objects on the same Durable store. A pending turn resumes with the versions that accepted it. Reload after that turn settles to take newer edits. The fixture keeps factories in memory across worker and server restarts within the same test process.

The [pinned comparison](../../scripts/vroom-plugin-testing-conformance.mjs) runs Chord’s worker runtime and facet loader with a local evaluator. The [V tests](../../hashish/testing/worker_edits_test.v) check tool results, prompt sections, unchanged objects, setup failures, retries and restarts. The [decisions](../../hashish/internal/contracts/worker_edits.v) and [sequence models](../../test/verification/worker_edit_steps.v) cover admission and recovery. Compiling new source and dynamically installing arbitrary modules remain outside this fixture.

## Bind a test object

Pass up to 64 reviewed `testing.TestObject` entries in `ListenerOptions.objects`. Each has a name, positive version and 16-character lowercase hexadecimal contract fingerprint. These values identify the contract. They grant no access. Configure each version explicitly.

1. In `admit(actor, params)`, check the signed-in actor, validate parameters and authorize the requested object. Return an `ObjectBinding` with an initial snapshot, sorted grant and method indices, live permission check, invocation callback and cleanup. Expose only approved members. Reject by returning an error. The remote client sees a generic denial.
2. Call `held := client.hold(name, version, fingerprint, params)!`. Read `held.permissions` and `held.members`. These are snapshots. A session can own at most 32 live objects and attempt 256 bindings. This method uses the local server address with empty parameters. To select a [named session](#route-a-page-to-a-session-worker), use `hold_session`. Principals come from the signed-in transport.
3. Call `held.call(index, value)!`. The server checks the method allowlist and live permission before invocation. Check permission at the point of any side effect in the implementation too. Losing access during a method suppresses the result and retires the binding. A failed response cannot undo side effects.
4. Call `held.release()!`. The client follows Chord's one-way release with a ping to wait for cleanup. Release is idempotent. Disconnect and restart close outstanding bindings. A cleanup failure prevents handing the test tree to the next host.

The [live tests](../../hashish/testing/loopback_test.v) include two objects, cross-client isolation, revocation during dispatch, cleanup and restart. The [pinned codecs](../../scripts/vroom-link-conformance.mjs) encode ten requests and eight replies for the [frame test](../../hashish/testing/testdata/pi-object-binding.json). The [decisions](../../hashish/internal/contracts/fixture_holds.v) and [sequence tests](../../test/verification/fixture_holds_steps.v) cover admission, ID reuse, response release and restart. The host supports JSON snapshots, live members and serial calls, including [binary payloads](#send-bytes-in-methods). A [session worker](#route-a-page-to-a-session-worker) receives a delegated identity on a separate named route. The listener stays on loopback.

### Send bytes in methods

The [standalone example](../../examples/vroom/byte-methods/main.v) sends a 1 MiB receipt and checks the returned bytes. Run `.tools/v/v -cc gcc run examples/vroom/byte-methods`.

1. Register a method index in `ObjectBinding.methods` and the same index in `payloads` with a `PayloadMethod`. Declare `arguments`, `result` or both in its `PayloadSchema`. The existing `invoke` handles ordinary methods. A schema mismatch never falls through to it.
2. Use `testing.Payload` for scalars and byte arrays. Assemble nested records and lists with `testing.payload_record` and `testing.payload_list`. Read them with `testing.payload_fields` and `testing.payload_items`. Check the shape and limits of the application data inside the handler.
3. Call `held.call_payload(index, value, schema)!`. The arguments and result have independent segment tables. An empty table still identifies a schema with possible bytes. The key `$bytes` is reserved only in such a value. Treat decoded byte views as read-only. Repeated references to one segment share its storage.
4. Set `ListenerOptions.large_segments` to `true` only for larger test transfers. Each method request or response can then carry up to 1 MiB of raw segments plus 16 KiB of metadata. The default 16 KiB total limit still applies to all other messages. The test server only accepts uncompressed method parts.

The server checks grant and session liveness before dispatch, on callback return and again after flushing pending state. Closing a connection retires its bindings. A lost reply does not undo a side effect. See the [measurements and tests](quality.md#method-byte-segments).

### Test a worker backup

Run `v -cc gcc run examples/vroom/backup-stream` from the repository root. The [complete example](../../examples/vroom/backup-stream/main.v) tests a denied worker, a successful write, a simulated host crash and a retry that sends no body.

1. On a test server, call `store := host.test_backups(grant)!`. The callback returns the current revision for each authorized worker session. Return an empty string to deny access. Change the revision on every new grant or change of role.
2. Register `store.object()` with `ListenerOptions{large_segments: true}` and connect a worker. Call `worker.put_backup(name, after, to, archive, read)!` with its own session name or that name followed by a dot and eight lowercase hexadecimal digits.
3. Return `testing.BackupPiece{bytes: data, end: true}` for the final piece. The worker combines or splits pieces into calls of at most 1 MiB. The server chooses the session, device and folder. A duplicate or a gap answers before the first read. `worker.describe_backup(copy_id, at)!` records the server's attribution of a divergent copy.
4. After `host.crash()!` and `next := host.restart()!`, use `recovered := store.reopen(next, grant)!`. Register the new object, sign in again and use `recovered.read(session, copy_id, after)!` on the host to check the recovered bytes. Use an empty copy ID for the main history.

Each fixture uses synthetic identities and a random in-memory test key. Reopen requires the same private test tree and the caller's retained fixture. The key expires with the test process. The fixture never reads a personal keyring. For a real workspace, use the owner-authorized backup and restore commands. See the [checks and limits](quality.md#worker-backup-streams).

## Follow an object and receive events

Expose only the live state and event sources authorized for the signed-in person. On admission, set `followed` to a map of member indices to signals from `hashish.new_vroom_state()`. For example, use `{1: count.signal()}` where `count` is a writable value. Set `events` to a separate map such as `{0: activity}` where `activity := testing.EventSource{}`. Static and followed state must use distinct indices. A fixture can share one source between bindings.

```v
held := client.hold_following('demo.product', 1, '0123456789abcdef', 'billing', [1])!
count.set(2)!
activity.emit(173, 'saved')!
changes := held.updates()!
assert changes.values[1]!.int() == 2
assert changes.events[0].value.str() == 'saved'
held.follow([])!
held.release()!
```

- `hold_following` takes the initial snapshot and subscribes as one operation. `follow` replaces the entire set. Unchanged members keep their current value. Adding a dropped member starts with a fresh value or failure.
- The server pushes over the established socket, including while idle. `updates` acknowledges pushes, waits for the server to process earlier work, returns the current followed values and drains received events. Failed members appear only in `failed` until recovery. Event timestamps come from the fixture clock in milliseconds.
- Two unacknowledged state messages pause further state pushes. A busy member keeps its most recent value. Events use a separate window of 32 messages per connection. A shared event occupies one message across recipients on a connection when it fits the 16 KiB limit. `activity.dropped()` counts deliveries skipped at the source. Each client binding buffers up to 256 events between reads and reports excess in `changes.dropped`.
- An access loss invalidates the binding. Releasing an object detaches its subscriptions. The client ignores late updates from a previous subscription and rejects reads after revocation, release or restart.

The [stream tests](../../hashish/testing/loopback_streams_test.v) replay [18 pinned steps](../../hashish/testing/testdata/pi-object-stream.json) with the actual Pi hold and event queue. The [four decisions](../../hashish/internal/contracts/fixture_streams.v) and [three sequences](../../test/verification/fixture_streams_steps.v) have 33 proved conditions. See [loopback measurements](quality.md#chord-test-server-streams).

## Inspect a worker update

Use `h.worker_report()!` before and after a reload. The report takes one snapshot of the server's published scripts and one of the selected worker objects while reload is excluded. `running` names the revision in use, `offered` the revision the server can supply and `failed` the last rejected factory revision. A later edit alone cannot clear a failure. A successful reload publishes the replacements and clears resolved failures.

- `status.kind` reports a current failure before pending changes. The count includes each plugin once. Results exclude unselected plugins and private factory errors.
- `status.rows` lists the selected plugins in worker order. A failed plugin can keep its old object while a sibling is already running the new revision. `status.changes` lists pending edits with their reasons. A preview never starts a worker.
- Page errors and unrelated hosts are outside this per-worker view. The [pinned comparison](../../scripts/vroom-plugin-control-conformance.mjs) also checks the underlying projection on multi-host inputs, restarts, device policy, shadowed folders, missing requirements and outstanding repository changes. The [V recovery test](../../hashish/testing/worker_edits_test.v) exercises two edits around a failed load and a restart.

## Wait for a worker or page

Run the [Billing example](../../examples/vroom/case-waits/main.v) to watch a submitted request survive a worker restart. The worker opens a real private Durable store. The model response is scripted.

```sh
.tools/v/v -cc gcc run examples/vroom/case-waits
```

```text
Billing  |  Review saved.
Worker   |  Generation 2 restored.
Billing  |  Ready for owner review.
```

Use `testing.run_wait_case(name, limit, body, teardown)!` for one cooperative timeout. Pass the supplied `testing.CaseWaits` handle to each callback or thread belonging to the case. Two simultaneous cases can use the same display name. Each owns its own waits.

- Use `c.within('saved', mut parent)!` to give an operation a child `context.Context`. The returned ticket exposes `ctx`. Parent cancellation and case cancellation both reach the child. Neither changes the parent. For a label evaluated only on cancellation use `c.begin(what)!`.
- Use `c.eventually(probe, accepts)!` for a result visible only by polling. Both callbacks may fail. The helper retries every 10 ms until a result passes or the case ends. It records the most recent unsuccessful observation for a later timeout. A probe that finishes after cancellation cannot supply a successful answer.
- Use `c.pending(what)!` for work that should disappear from diagnostics once complete. Call `ticket.settle()` on success or failure. Repeating it is safe. An unfinished pending ticket is cancelled even on clean teardown. A pending ticket started after teardown is already cancelled.
- For a page fixture, create `p := testing.new_page_errors(false, '')`, then call `c.use_page(p)!` once or more. A new `c.page_wait(where)!` observes the pages attached at that moment. An unexpected view crash reported with `p.report(text, true)` immediately cancels the ticket, even if the crash happened before the wait. A host error or an expected view crash only contributes a diagnostic. Registering a page in one case cannot attach it to another case.
- Deliver console warnings to `p.warn(line)`. Call `p.check_warnings()!` from teardown. A timestamped warning fails this check unless the second argument of `new_page_errors` gives a nonempty reason to allow warnings. Read `p.warnings()` and `p.errors()` for snapshots. The fixture records the first line up to 200 UTF-16 units and preserves complete Unicode characters.

The runner always calls teardown after the body returns. A timeout stops waits even while the body is still running. A failed teardown also stops and reports named waits. On ordinary completion, including a body failure with successful teardown, named waits are forgotten. A caller can instead own the lifecycle with `testing.new_case_waits(name)` and `c.end(abort_case)`. The first end drains the case exactly once.

Handle `testing.WaitFailure` to inspect `timeout`, `cleanup_failed` and `report.summary()`. The summary lists waits in registration order. Nothing is printed automatically. Use public synthetic labels, page messages and values. A thrown probe error is reduced to a generic message unless the callback deliberately returns `testing.ProbeFailure{ label: '...' }`. Keep credentials, real customer data and arbitrary adapter output out of all diagnostics.

A case allows 4,096 attached waits, including named history, and 64 distinct pages. The timer cannot interrupt a blocked native function. Keep label callbacks short, honor cancellation in worker code and join threads before returning. A browser adapter also has its own transport and polling limits.

### Use V test hooks and caller locations

The [executable V suite](../../test/integration/case_hooks/hooks_test.v) installs the native `before_each` and `after_each` callbacks. Use one hook pair per sequential suite. V invokes the pair for each test. Pass the handle obtained inside the test to its workers. A late worker that retains that handle cannot start a wait against the next case.

```v
const suite = testing.new_case_hooks()

fn before_each() {
    suite.before_each('Review', 15 * time.second) or { panic(err) }
}

fn after_each() {
    suite.after_each(fn () ! {}) or { panic(err) }
}

fn test_review() ! {
    c := suite.current()!
    ticket := c.page_wait_at(at: @FILE_LINE)!
    defer { ticket.settle() }
    assert !ticket.aborted()
}
```

Use `c.wait_on_page(callback, at: @FILE_LINE)!` to run a cooperative callback with a `context.Context`. The helper refuses a late start or a page that already crashed, removes listeners on return and rejects a result if cancellation won. The callback must watch its context and stop polling. Callback errors receive a generic label. The case still reports the first public page failure or the wait that was active at timeout.

Use `at: @FILE_LINE` on `Browser.wait_for` for the same caller label. For a wrapped call, add `callers: [testing.WaitFrame{at: caller}]` with the caller's own `@FILE_LINE`. V supplies the relative path and line at the point of use. Omitting the location on the receiver method preserves the existing browser label.

To capture callers automatically, build the tests with `-d callstack` and use [the package functions](../../hashish/testing/wait_trace.v). They capture locations when the wait starts, even if teardown runs on a different thread.

```v
ticket := testing.page_wait(c)!
ticket.settle()
testing.wait_on_page(c, callback)!
entry := testing.wait_for(page, '#entry', ready)!
```

The pinned V compiler records package function calls and omits receiver calls from this trace. Use the package forms above for automatic locations. Without the compiler flag, the functions use the existing fallback labels. An explicit location or caller list takes precedence in either build.

Automatic capture inspects up to 32 recent frames and keeps up to three test locations, innermost first. It uses the compiler's basename and line number for `main` or a test file. Helpers in other modules may need explicit locations. No directories, function names, file contents or browser values are read into the report. For a [runnable example](../../test/integration/case_trace/wait_trace_test.v), use `v -d callstack -cc gcc test/integration/case_trace/wait_trace_test.v`.

Pass `public_source` only for a public fixture. This optional function returns the synthetic source text for its frame. The [formatter](../../hashish/testing/wait_sites.v) never opens the path in the label. It considers the first location and up to 32 supplied callers, retains three eligible frames, and skips absolute paths, parent traversal, package and Pi testing frames. A frame can show up to five lines of a multiline call, limited to 200 UTF-16 units without cutting a character. Text over 1 MiB is omitted. The function runs only when evaluating a diagnostic. Keep it fast and independent of the wait.

## Share a preference between test clients

An isolated test server can opt into personal preferences. A second sign-in for the same person observes committed updates. A different person has a separate row. A worker cannot open the object.

```v
site := server.loopback(testing.ListenerOptions{ preferences: true })!
reader := site.client('person', 'leo')!
writer := site.client('person', 'leo')!
theme := reader.preference('pi.chrome.theme')!
editor := writer.preference('pi.chrome.theme')!
editor.set(1, 'dark')!
assert theme.current()!.as_map()['value']!.str() == 'dark'
editor.close()!
theme.close()!
```

Use `page.client.preference(key)!` from a linked page. Version 1 supports `pi.chrome.theme`, `pi.chrome.language` and `pi.transcript.detail`. An unknown valid key reads as version zero and rejects writes. The client supplies only a declared key, version and value. The server derives the person and storage directory. It serializes writes and uses the [same revision check and SQLite store](../../hashish/internal/roomplugins/personal_store.v) as the map. The fixture publishes changes made through its listener.

On restart, start a new listener with preferences enabled and sign in again. Clients attached to the old listener cannot read or write. The [live tests](../../hashish/testing/personal_test.v) use four connections, two people, a worker and a restart. The fixture has its own contract identity and uses Chord's explicit follow set for the current value.

## Follow command keys

Use [the signed-in fixture](../../hashish/testing/command_keys_test.v) for Commands defaults and owner diagnostics. Pass an absolute administrator folder or an empty string and a permission callback to `server.command_keys`. Return the current membership, owner flag, grant generation and expiry in Unix milliseconds. Supply those objects to `server.loopback` with `preferences: true` to test personal writes separately.

- Hold `client.command_keys()!` for the member’s shared defaults. Call `current()!` after a file change to collect `admin` and `keys` from the same generation.
- Use `client.command_keys_file()!` as an owner for `layers` and `file`. Report paths and rejection reasons stay in this view. Key labels omit arguments.
- Change the role or generation while a handle is open. The next collection must fail. Workers and removed members cannot acquire defaults. A member cannot acquire the report. Close each handle and the host.

The [pinned replay](../../scripts/vroom-command-keys-conformance.mjs) exercises these objects over the private Chord listener. The host checks for changes on collection. It does not require an operating system file notification.

## Follow the page language

Use `language := client.page_language()!`, read `language.pick()!` and call `language.close()!` on teardown. With no active `pi.chrome`, no preference storage, or a worker principal, the initial pick is JSON `null` and writes fail. This lets the page use the browser language immediately. The server identifies the plugin by its name, independent of its repository folder.

With `pi.chrome` present and `preferences: true`, the signed-in person can call `language.choose('pt-BR')!` or `language.choose(json2.null)!`. This follows and changes the same private setting as `client.preference('pi.chrome.language')!`. Both handles receive committed changes. A reconnect or restart needs a new handle. See [the reference replay](../../hashish/testing/page_language_test.v).

## Recover session workers

Use this fixture with synthetic sign-ins and a disposable server directory.
For the product API see [Resume session workers](plugins.md#resume-session-workers).

- Register `pi.sessions`, `pi.runner` and the People plugin with `session_agents: true`. Declare any cleanup plugin names in `PeopleConfig.session_cleanups`, in execution order. Reopen with the same owners. The private row saves their names alongside the observed work.
- Obtain `files := host.worker_files(stops)!` from that server. Install `things.serve_sessions(files, hooks)!` with a current-worker lookup, start handler, event sink and ordered cleanup handlers. The lookup and plugin approval callbacks run under the writer lock. Keep them fast and non-reentrant. Start and cleanup take a cancellation context. Event sinks should return promptly.
- Issue `things.session_publisher(header, incarnation)!` on the trusted server using its signed worker identity and the runtime’s incarnation. Send only a typed `SessionReport` through that handle. The runtime lookup checks it on receipt and again in the commit. Calling `report` changes no permissions or desired settings. A removed session answers `gone`. A new runner invalidates old publishers.
- An optional `SessionHooks.resolve` looks up the runner before the first sweep. A lookup error retries with backoff. Returning false waits for another registration. While absent, the host can accept signed observations from a still-current worker. It starts nothing and removes no storage.
- A new runner lists its private storage, sweeps orphans and resumes eligible sessions in agent order, at most four starts at once. A failed listing skips deletion. One failed sweep leaves that session for the next runner. Replacing the runner cancels its pass. `unserve_sessions()!` withdraws it without removing checkpoints.
- Removing a workspace withdraws access and marks its private agent row in one Chord commit. The host stops and drains the worker before removing its files. It then runs each cleanup callback before discarding the row. Failures retry with delays from 100 ms to five seconds. A restart replays the sequence, so cleanup handlers must be idempotent. Affected session IDs and event kinds reach the sink. Private exception details stay local.
- A rename before deletion records the session and directory identity in a reserved name. A later pass can finish the same removal. It rejects conflicting or replaced directories. Unrecognized legacy staging names are never guessed.

For a runner plugin with a separate store, create
`wrapped := host.wrapped_worker_files('test.wrap', stops)!` and include it
in `SessionHooks.wraps`. Register that plugin first. Each approved owner gets
one private directory under the host's data root. A missing approval,
duplicate owner or foreign host blocks registration. Call `serve_sessions`
again after changing only the wrapper. The new pass lists every store before
removing any orphans. A failed listing skips deletion for the whole pass.

If a start fails after its runner was withdrawn, the route can retry on a
resolved replacement while its listing is pending. It checks the agent,
pending work, workspace state and cancellation before starting. A replacement
gets four slots shared by retries and the ordinary pass. A refusal on the
current runner ends that route.

The [replay](../../hashish/testing/session_recovery_test.v) exercises the
[worker lifecycle](../../hashish/testing/session_pass.v) with a real local
store and synthetic start and stop handlers. The
[file tests](../../hashish/testing/worker_files_test.v) inject an interruption
after rename. The host does not manage remote machine storage.

## Route a page to a session worker

Enable `PeopleConfig{session_agents: true}` when creating the Things fixture.
Creating a `test.session` workspace also creates its fixed `pi.sessions.agent`
item in the same Chord commit. Grant people access on that item or its workspace.
An archived session, an unrelated workspace or a session without the item gives
the reader no access. Use `session_items` to restrict the available item kinds.
For example, `['test.defaults']` offers one creation until that slot is occupied.
The creation menu and signed write check use the same selection.

Register each worker on the server. Use `TestThings.session_route` to bind its
objects to the committed directory. The page selects only a name and contract.

```v
route := things.session_route(session, [conversation])!
site := server.loopback(testing.ListenerOptions{sessions: [route]})!
page := site.link_page(cases, testing.PageOptions{person: ann}, driver)!
defer { page.close() or {} }
params := json2.Any({'session': json2.Any(session)})
feed := page.client.hold_session(session, conversation.name, conversation.version,
    conversation.fingerprint, params, [0])!
first := feed.members[0]!
latest := feed.updates()!.values[0]!
feed.release()!
```

Define `conversation` as a `SessionObject`. Set `ticks` in contract order and
map every permitted method number to a tick in `requires_tick`. For example,
`ticks: ['send', 'read']` and `requires_tick: {0: 'read', 1: 'send'}` let a
viewer invoke only method zero. Permission indices refer to tick positions.
Missing mappings deny both ordinary and segmented calls. Return only the
members and signals this caller may read from the admission callback.

- The host verifies the connection before invoking the worker. The worker sees
  the session, agent item, person, stable `person:<id>` key and granted ticks.
  Two sign-ins for the same person have independent sockets and lifetimes.
- The page receives `forbidden` for an unnamed session or missing grant.
  Only a reader with access can observe an explicit `worker_refused` result.
  A worker cannot use this page route to reach another worker.
- `session_access` checks the authenticated caller. A person can query their
  own key. A worker can query callers in its own session. Keep
  `server_session_access` and the directory setup APIs in trusted test code.
- A change to the answer invalidates an old hold even if permission returns
  before the next read. Acquire a new hold after restoration. A restart also
  requires a fresh sign-in. Closing a hold releases its reader.
- A standalone `SessionRoute` can use a test access callback instead of Things.
  Keep it side-effect free, return a positive generation for each grant and
  advance the generation on revocation. Never take this callback from a page.

### Run a session tool in a child process

For a compiled V tool, select the approved worker with
`loader.plugin_facet('billing', 'worker')!`. Create the registration on the
server that will own the listener.

```v
methods := [testing.SessionMethod{tool: 'inspect', tick: 'send'}]
object := server.compiled_session_object(worker, 1, '1234567890abcdef',
    ['read', 'send'], methods)!
route := things.session_route(session, [object])!
```

The method index is its position in `methods`. A caller needs at least one
permitted method to start this worker. The compiled worker accepts exactly
`{session}` as hold parameters. Each hold owns its child process. The
`FacetPermit` callback must approve `session` for the person and `session_method`
for the selected tool in addition to the existing compile, publish, start and
member operations. Return an exclusive Unix deadline. The worker sees
`session`, `callerKey`, `agentThing`, the single required `tick`, a fresh
`receipt` and nested `arguments`. The host validates arguments before dispatch
and checks admission again at delivery. No failed call is automatically retried.
A worker must check authority at any external write it performs.

The [route test](../../hashish/testing/session_route_test.v) uses loopback
WebSockets, synthetic identities and local callbacks. The [process test](../../hashish/testing/session_process_test.v)
launches a separate reviewed V executable. Native code must be trusted.
Remote deployment and production identity federation require separate checks.

## Link a page to a test server

Use `testing.open_page(cases, options, listener, page_options, driver)!` for an isolated test server and its first browser adapter. To put a second page on a running server, call `site.link_page(cases, page_options, driver)!` on the original loopback listener. A shared server stays with its owner. If the driver fails to close a linked page, the test server records a cleanup failure and refuses to hand its data to a replacement. Always call `page.close()!` in teardown.

1. Give `PageOptions` either a synthetic person ID or a trusted `resolve(host) !string` callback. A failed lookup ends setup. The helper creates a separate sign-in for each page.
2. The driver receives a scoped `LocalClient` and a `BrowserRequest`. It can call commands or [subscribe to objects](#follow-an-object-and-receive-events) using this identity. The adapter still owns rendering and browser isolation. A response is checked against the original session before use.
3. Call `page.open('/w/billing/review')!` or use the browser methods below. The `origin` names the loopback transport. The test listener provides Chord and an identity probe. The adapter supplies the page content.
4. Inspect `cases.diagnostics()` while running or `cases.end(false).diagnostics` after teardown. Each case lists its linked servers and pages in registration order. Use `cases.use_server(host)!` to include a server without a page. A restart gets a new journal.

The [server journal](../../hashish/testing/server_reports.v) separates background errors, apply waiting notes and page errors. `host.report(testing.ServerIssue{kind: 'apply_waiting', message: 'comparing bases'})!` records a public fixture label. Each journal keeps 1,024 entries. `clean()` fails for a background error, page error in a page report, disallowed warning or overflow. A matching server page log is informational. Use explicit assertions on `clean()` in cases that require a clean run. Keep credentials and private adapter output out of every message.

The [V tests](../../hashish/testing/open_page_test.v) compare six [Pi page lifecycles and six reports](../../hashish/testing/testdata/pi-testing.json) using synthetic adapters. They also exercise three concurrent page connections, a denied command, sign-in retirement, server restart and the journal limit. V and Z3 proved 48 conditions for the [decisions](../../hashish/internal/contracts/fixture_pages.v) and [sequences](../../test/verification/fixture_pages_steps.v).

## Drive signed-in browser sessions

[Start a page](../../hashish/testing/browser.v) with `testing.start_browser(cases, errors, viewport, driver)!`. Give each page its own `PageErrors` instance and call `close()` in teardown. The V driver checks the session ID, reply sequence, case lifetime and input limits. One action runs at a time per page. A close during an action suppresses the reply and retires the context when the action returns. Repeated close calls retry failed cleanup and leave a successful cleanup alone.

Use `open` with a relative path, `ready` with a visible element ID, `click`, `type_text`, `text`, `key` with Enter or Escape, and `navigate` with back, forward or reload. Use lowercase names for keys and history operations. The adapter keeps screenshots in its own temporary directory. Restrict inputs, error messages and snapshots to synthetic fixtures. The V case carries no account credentials. The adapter must isolate contexts, enforce the origin, sign in and enforce its own timeout.

Call `browser.wheel(x, y, dx, dy)!` with a point inside the current viewport in CSS pixels and a nonzero scroll vector. Each delta must be between -4,096 and 4,096. A lost wheel acknowledgement retires the browser. A missing Back or Forward entry returns an error and leaves the page usable.

The [driver comparison](../../scripts/vroom-browser-probes-conformance.mjs) runs six Pi browser driver callbacks and three Pi context callbacks against Chromium using a local signed-in fixture. The adapter observes the page and supplies the fixture origin. V handles page lifetimes, size changes, typing, clicks, wheel events, navigation, screenshots, diagnostics and disposal. The same command runs eight [process cases](#manage-a-browser-process) in local fixtures.

```sh
CHROMIUM_PATH=/usr/bin/chromium node --disable-warning=ExperimentalWarning scripts/vroom-browser-probes-conformance.mjs ../pi --check
```

The [live case](../../test/integration/browser_sessions/main.v) runs desktop and phone-sized contexts together. A [Playwright adapter](../../test/integration/browser-sessions.mjs) serves a disposable loopback application and injects a different HTTP-only session cookie into each context. It refuses off-origin requests. A third session checks that a fresh page starts with empty storage. See [browser measurements](quality.md#signed-in-browser-sessions).

### Hold multiple pages open

Use one [page manager](../../hashish/testing/browser_pages.v) per serial driver stream. A run can open 32 pages at once and issue up to 4,096 handles. The host must keep handles local to the run. Each page has its own command sequence, waits and error log.

```v
pages := testing.browser_pages(driver)
defer { pages.finish() or {} }
a := pages.start(testing.Viewport{})!
b := pages.start(testing.Viewport{width: 390, height: 844, phone: true})!
pages.page(a)!.browser.open('/w/pi')!
pages.page(b)!.browser.open('/w/pi')!
pages.close(a)!
assert pages.page(b)!.browser.text('#identity')! == 'Signed in'
pages.finish()!
```

A failed start consumes its handle. Closing retires the handle before asking the adapter to dispose of the context. `finish` prevents starts through every copy and attempts all remaining closes. Retry it after outstanding input settles or an adapter recovers from a failed close. See [page isolation and disposal](quality.md#page-isolation-and-disposal).

### Manage a browser process

Use `testing.browser_process(true)` for a test runner that shares Chromium between cases. Use `false` in a script that should release Chromium when its last page closes. Keep one controller per host. The host must serialize observations using a monotonic clock in milliseconds.

```v
owner := testing.browser_process(true)
start := owner.observe(testing.BrowserObservation{event: 'acquire', ms: 1})!
assert start.action == 'launch'
// After the host connects to the private child, acknowledge this generation.
ready := owner.observe(testing.BrowserObservation{
    event: 'ready'
    generation: start.generation
    ms: 100
})!
assert ready.action == 'keep'
```

Pair each page number with the generation that created it. Send `release` after disposing of that page. Report a process exit with `exit`, a failed connection with `failed` and end the run with `finish`. A late event from an earlier generation fails. Keep the current generation on any refused request.

The [host adapter](../../test/integration/browser-lifetime.mjs) supplies a private directory, owns the child and translates V instructions into I/O. During shutdown, send `tick` while the process is alive and `exit` once it has stopped. Only a matching private directory can receive `remove` after exit. Report `removed` on success or `retry` to repeat the identity check. See [process recovery](quality.md#browser-process-recovery) for timing and test boundaries.

### Inspect a tile and move it

Use IDs on the fixture page. Call `settled` to wait until the element has no running animations in its subtree, is opaque and receives a centre hit. Use `box` to read its bounds. This excerpt runs inside the signed-in case.

```v
desktop.settled('#tile')!
desktop.drag('#tile', 290, 380,
	held: fn (mouse testing.HeldDrag) ! {
		assert mouse.text('#pointer')! == 'held 290,380'
		mouse.screenshot()!
	}
)!
assert desktop.text('#pointer')! == 'drop 290,380'
phone.swipe(92, 286, 270, 430)!
assert phone.text('#pointer')! == 'swiped 270,430'
```

V sends ten moves in order and reserves space for release before the gesture starts. Only `text` and `screenshot` are available through the held handle, up to eight observations. Concurrent and nested inspections fail immediately. The handle expires before release on all targets, including default Windows builds. Use `hover` and `press_mouse` for a stationary pointer or `tap` for a touch target. Touch requires a phone viewport. A failed input sequence with an uncertain key or pointer state retires the context.

### Test shortcuts and focus

```v
desktop.type_text('#input', 'hello')!
desktop.insert_text('!')!
desktop.press('Backspace')!
desktop.press('ArrowDown')!
desktop.press('k', ctrl: true)!
desktop.key('enter')!
assert desktop.accessibility()!.any(it.role == 'textbox' && it.name == 'Search'
	&& it.focused && it.value == 'hello')
```

`element` returns a detached snapshot with text, value, visibility, focus and disabled state. Check `found` to distinguish a missing element from an empty one. `wait_for` applies a V predicate to successive snapshots. Both `wait_for` and `settled` stop polling after 500 samples or eight seconds. Set a timeout on the adapter itself for blocked calls. `accessibility` returns the role, name, value and focus of up to 256 unignored nodes. Oversized responses fail the test instead of returning a partial tree. Each page has a 4,096-command budget. Cleanup remains available after exhaustion.

Change the viewport with `size(width, height, phone)` and `color_scheme('dark')` or `color_scheme('light')`. Read back the acknowledged `viewport()`. Use `history()` for up to 128 relative paths or `about:blank` entries and the active index. `allow_warnings(reason)` scopes expected warnings to this page. `leave()` navigates to the blank document and returns just the new warnings. The loopback fixture briefly records its synthetic pagehide warnings in tab-local session storage and consumes them once. `console_lines()` retains the last 256 lines. Use synthetic data throughout.

The [pinned comparisons](../../scripts/vroom-browser-sessions-conformance.mjs) include selected input helpers from the provider, session and command plugins. They cover the keys and target coordinates those helpers send. The full plugin journeys and physical screen reader checks have [separate acceptance criteria](acceptance.md).

### Compare rendered pixels

For synthetic pages, capture before and during a drag and compare a stable area of the tile. Wait for the tile to settle before taking the first screenshot. The [live case](../../test/integration/browser_sessions/visual.v) uses a device scale of one and excludes labels so it can run with different system fonts.

```v
desk := testing.Viewport{}
normal := testing.browser_capture(root, 0, desk)!
held := testing.browser_capture(root, 2, desk)!
fill := testing.PixelRegion{36, 296, 112, 16}
drag := normal.compare(held, region: fill)!
assert drag.changed == 1792 && drag.max_delta == 226
assert drag.first_x == fill.x && drag.first_y == fill.y
```

The host owns a private temporary directory and writes each `capture-<index>.png` once. Indices run from 0 through 4,095. The reader rejects symbolic links. For in-memory fixtures, use `testing.browser_image(bytes, view)!`. Supply a single PNG up to 20 MiB matching the viewport. Both dimensions must be between 240 and 4,096 pixels.

By default, `compare` checks the entire image and allows zero differences. The optional `region` must fit both equal-sized images. A pixel counts once if any RGBA channel differs by more than `tolerance` (0–255). The result matches if at most `limit` pixels changed. Coordinates are absolute, or −1 when no pixel exceeded the tolerance. The peak difference includes changes within tolerance. Reports omit pixel buffers. See [browser pixel comparisons](quality.md#browser-pixel-comparisons).

### Check which components redrew

A V test driver can report one committed component tree with `testing.render_events(nodes)!`. Supply `RenderNode` values in preorder with the root at depth zero. Append the events to `BrowserReply.events`. A component counts on its first commit and subsequently when `worked` is true. Set `previous` on updates. Mark a reused child list with `reused_children`. A memo wrapper passes its key to its immediate children, including through another memo wrapper.

```v
events := testing.render_events([
    testing.RenderNode{},
    testing.RenderNode{ depth: 1, kind: .memo, key: 'dispatch' },
    testing.RenderNode{ depth: 2, kind: .component, name: 'ProductRow' },
])!
// Return events in the reply for this request. After the action completes
// the test can read just this component's keys.
assert page.rendered('ProductRow')! == [testing.RenderKey{true, 'dispatch'}]
assert page.rendered('ProductRow')!.len == 0
```

`Browser.rendered` and `OpenedPage.rendered` consume only the named component’s keys in commit order. `keyed` distinguishes an absent key from an empty one. A key may contain a newline, as Pi’s model keys do. A linked page rechecks the original sign-in before a read. Render records stay out of console and error reports. Use synthetic names and keys only.

The [V replay](../../hashish/testing/page_renders_test.v) covers malformed trees, concurrent page identities and four model screens. The adapter accepts up to 16,384 nodes in one tree, depth 128 and 4,096 unread render records per page. A name is at most 256 UTF-8 bytes and a record at most 1,024. The separate limit of 64 diagnostic events still applies. A malformed or oversized batch fails as a unit.

## Hold and release Chord frames

Use `testing.recorded_link(forward)` to inspect outbound traffic on a synthetic test link. Supply the underlying transport's send callback. The owner still controls inbound traffic, shutdown and receiver scheduling. The [in-memory Chord test](../../hashish/testing/frames_test.v) connects two real V endpoints without opening a socket.

```v
module main

import encoding.hex
import hashish.testing

fn main() {
	link := testing.recorded_link(fn (data []u8) ! {
		println(testing.frame_of(data).kind)
	})
	link.gate('app.notes')!
	hold := hex.decode('01ac02096170702e6e6f746573020123456789abcdef107b226964223a317d06736572766572027b7d00')!
	link.send(hold)!
	link.send([u8(2), 1])!
	assert link.held().len == 2
	link.release_count(1)!
	assert link.holds()[0].contract == 'app.notes'
	assert link.gated()
	link.release()!
	assert link.sent().len == 2
}
```

The callback prints `hold` and then `release`. The second frame has no matching name. It stays behind the first until the caller releases it.

- `gate(text)` starts holding at the first frame containing the UTF-8 bytes of `text`. An empty match selects every frame. Once a message is held, subsequent sends queue in order even if the match changes.
- Inspect `sent()`, `holds()` and `held()` for snapshots. Use `gated()` as a probe in `CaseWaits.eventually` when the sender runs in another thread.
- `release_count(n)` sends at most the first `n` queued messages. A negative count releases zero. `release()` sends the entire queue. An empty queue at release disarms the gate. A busy link refuses overlapping writes and releases. Reading a snapshot during a callback is safe.
- A failed callback leaves the failed message and its successors queued during release. Successful earlier messages stay recorded. A direct send failure records nothing. Return success only after the receiver accepts the bytes. If delivery can succeed before an error is returned, use a receipt or idempotent receiver.

One recorder accepts at most 4,096 total messages and 8 MiB across sent and held messages. The individual frame limit is 4 MiB. A match has at most 4,096 bytes. Create a fresh recorder for each test. Only pass synthetic traffic. Snapshots can include uncompressed hold parameters.

The observer reads the low five kind bits and the first unsigned integer for page holds, releases, calls and follows. It reports `other` for opaque, compressed, truncated or wrapped holds. A traced hold can cause Pi's page counter to report the trace as a contract. V omits this diagnostic while forwarding the same bytes. Use the full Chord decoder for routing, validation and envelope fields. The page counter cannot authorize traffic.

## Check a plugin interface

Run one of these suites against a test implementation. Each case starts with a fresh fixture. The [vault example](../../examples/vroom/interface-kits/main.v) uses synthetic bytes and requires no account or keystore access.

```sh
.tools/v/v -cc gcc run examples/vroom/interface-kits
```

```text
Vaults   |  6 checks passed.
Billing  |  Inventory cannot load the Billing record.
```

Every runner accepts a public suite name and a zero-argument setup function. Return a new test subject and its cleanup callback. If setup fails before returning, release any partially created resources in setup. The runner attempts the remaining cases after an error. Failed cleanup fails that case, even when its check would have been skipped.

```v
report := testing.vault_backend_cases('Sample vaults', setup) or {
    if err is testing.CaseFailure {
        eprintln(err.report.failed)
    }
    return err
}
println(report.passed)
```

Use a non-sensitive suite name. The [runner](../../hashish/testing/kits.v) returns stable case names in `passed`, `failed` and `skipped`. A `CaseFailure` contains the complete report. Adapter errors, paths and credential values are excluded from the message. Adapters are trusted code, so avoid logging private details in the adapter itself.

### Machine connector

Call `testing.machine_connector_cases(name, setup)!` with a [MachineUnderTest](../../hashish/testing/machine_kit.v). Pass a test machine ID, a connector and a cleanup function. Each successful connection supplies a host and a close callback. The adapter runs the commands on the selected machine and owns the temporary directory operations.

The five cases check the home directory, command output and status, a Unicode file round trip, absolute hidden paths and a second connection after close. The expected output is `pi` with status 3 through POSIX sh or status 0 through Windows cmd. A Windows home may start with a drive or a network share. A single leading slash means POSIX. Removal runs even if the file read fails.

The [local example in the test suite](../../hashish/testing/local_connector_test.v) grants one command in a private directory. It withdraws each connection's grant, confirms that a stale reference can no longer read the home directory and checks for leftover files. Use only disposable test machines and folders.

### Model provider

Call `testing.model_provider_cases(name, setup)!` with a [ModelProviderUnderTest](../../hashish/testing/provider_kit.v). Bind maker, reader, agent and outsider to four principals on one provider. Each hold supplies only the methods available to that principal. A release callback closes any observations after each inspection. Snapshots must remain readable after release.

The nine cases cover the signed-in catalog and its order, request authorization, unfinished sign-in attempts, visible refresh state, management permissions, refreshing live and static catalogs, cache defaults, partial cache updates and authorization by model revision. A provider-wide credential uses an absent request. Only the revision case is then skipped. With a configured model, return a typed `testing.Refusal` with `.needs_model` for an empty request or `.stale` for a superseded definition. The kit receives only presence flags in `AuthFields`.

For asynchronous plugins, `observe(.refreshed)` and `observe(.warming_off)` wait for those values. Use the calling test's cancellation or deadline in the adapter. Return an error if the observation cannot complete. The kit checks the actual results and orders model names and IDs by UTF-16 code units as Chord does.

#### Deploy a provider for a test

Use [`testing.deployed_provider`](../../hashish/testing/provider_client.v) as the setup function's return value. Each case gets a private listener. Bind a `ProviderAddress` to one workspace and provider, map the four `ProviderClients` to test identities and supply a [`ProviderDeployment`](../../hashish/testing/provider_server.v). The server derives the actor from the session. It refuses extra address fields, including a caller-supplied identity.

- Return a `ProviderGrant` for the current actor. An empty revision denies the hold. Only people may read or manage, and only workers may use credentials. Change the revision on revocation, regrant or a change of route. Implement `grant` so the server can recheck it while a call runs.
- Have `open` return just the allowed callbacks. A method outside the grant invalidates the hold. The server checks the grant before and after each successful call. Guard writes inside the plugin's transaction too. A discarded reply cannot undo an earlier write.
- Use [`testing.authorize_model`](../../hashish/testing/provider_request.v) to check the model and revision before and after lookup. The scope must identify the account, route and grant generation. Keep keys in the system vault and return only presence flags. Apply `settings.changed(patch)!` under the provider write lock.
- Use `release` to end each observation. The kit closes the host and calls the supplied cleanup function even on setup or case failure. A connection failure while testing an outsider fails the case.

The [native fixture](../../test/integration/provider_host/main.v) shows all four principals. [Its test](../../test/integration/provider-host.test.mjs) uses disposable system keys and synthetic catalogs. It sends no requests to vendors. See the [measured results](quality.md#model-provider-deployments).

#### Follow the model catalog

Create one [`testing.provider_rows(initial)!`](../../hashish/testing/provider_rows.v) per account and set `ProviderDeployment.models` to that source. Readers and workers can subscribe through a signed-in client. Each subscription uses the grant for that workspace and provider. Release the subscription before closing its client. Close the source when the deployment ends.

```v
watch := client.follow_models(address)!
defer { watch.stop() or {} }
view := watch.current()!
if view.failed {
    println('Catalog unavailable')
} else {
    for row in view.rows {
        println(row.name)
    }
}
```

On the host, `catalog.publish(rows)!` accepts any order and requires distinct model IDs. It sorts by UTF-16 name and then ID. Invalid input leaves the current list intact. `catalog.fail()!` marks the catalog unavailable and removes its visible rows. Publishing an empty list is a successful update. The next successful publication sends a complete value even if it repeats the last good list. A lost grant ends the reference and a later grant requires a new subscription. See the [recovery tests](quality.md#ordered-model-recovery).

### Vault backend

Call `testing.vault_backend_cases(name, setup)!` with a [VaultUnderTest](../../hashish/testing/vault_kit.v) and two distinct empty test vaults. The six cases check lowercase SHA-256 fingerprints, stable provisioning, exact key reload, absence without provisioning, rejection of incorrect fingerprints and separation between vaults. Each successful load must return a fresh caller-owned buffer of 32 bytes. The kit clears the returned bytes after use, including unexpected successful loads. It makes no guarantee about copies inside an adapter or the runtime.

Map the backend's missing-key error to `testing.Refusal{ kind: .key_missing }`. An unrelated error with the same message fails the test. Use synthetic data and dedicated test vaults. The [native adapter](../../test/integration/vault_host/main.v) binds this contract to [Vroom’s system vault](../../hashish/internal/keystore/vault.v). The [native test](../../test/integration/vault-host.test.mjs) runs all six cases and checks a shared vault across six competing V processes. Run it only in a disposable OS test account.

### Native vault custody

An authorized V host opens a vault with a canonical product directory and a 64-character lowercase hexadecimal scope digest for the approved product and principal. The vault identifier is a separate, bounded segment. The host must recheck access before using the adapter. No map, HTTP or plugin command accepts an OS credential account or returns key bytes.

`provision` returns only the fingerprint of a stored 32-byte key. A later provision reads the same key. `load` returns a fresh buffer only for a matching fingerprint. Clear this buffer with `crypto.subtle.secure_zero` after use. An absent key or a wrong fingerprint yields `VaultKeyMissing`. A malformed credential or unavailable service fails without creating a replacement. `retire` requires the current fingerprint and verifies removal.

Linux uses Secret Service and macOS uses Keychain. A lock on the existing directory serializes cooperating Vroom processes. Windows uses a named mutex and Credential Manager. The scope includes the canonical directory path. Moving the product changes its account identity. This adapter does not migrate existing credentials or recover a lost key. Keep the product directory stable. No key or fallback file is written there.

See the [verification evidence](quality.md#native-vault-custody) for the tested cases and platform boundaries.

## Test Things and sharing

Create a `testing.Plugin` named `pi.things` with a compiled `things` factory. The factory receives the server’s test runtime. It returns a `testing.ThingService` with an `invoke` callback, an optional `share` callback and a `close` function. The [example adapter in the tests](../../hashish/testing/things_test.v) records operations in memory. Use synthetic data and keep the adapter inside the test executable.

Call `host.things_store(ctx)!` to obtain the root workspace ID in `store.pi`. Concurrent callers on a running host share one binding. A failed first read releases it and permits a fresh attempt. A restart requires a new binding and new test credentials. Callbacks should honor the supplied context and return before closing their host.

- Use `store.call(method, args, ctx)!` only for trusted test setup. It forwards one of [32 server methods](../../hashish/testing/things.v) with a JSON object. The linked test adapter owns each method’s schema, effects and return value. The [built-in People adapter](#test-people-and-workspace-access) handles all 32 methods within its fixture kinds. Use `store.made_pending(ctx)!` for a snapshot of pending work.
- Use `store.read(name, keys, ctx)!` for the [16 queries](../../hashish/testing/thing_queries.v). For example, `store.read('children', '{"parent":"billing"}', ctx)!` returns encoded rows in page order. A single-record lookup returns zero or one row. List reads ask for 100 rows at a time. Invalid rows, duplicate keys, repeated cursors, cancellation or a failed page discard the entire read. Each reply is limited to 1 MiB and a collection to 128 pages and 4 MiB.
- Use `store.share(header, row, choice, ctx)!` to test client choices. Supply a person’s test bearer header, a JSON party and its displayed extra roles, and a choice of `rung`, `extra`, `inherit` or `remove`. Include a thing ID to change one item. The [client path](../../hashish/testing/thing_share.v) forwards one change to the separate sharing callback. That callback must authorize the signed-in actor against the current grants before writing. The host rejects unknown sign-ins and worker credentials. It never falls back to the privileged setup callback.

## Test people and workspace access

Use `testing.people_plugin` with `test_server` for a private, Chord-backed directory. Assign synthetic identities only. The example below creates an editor on a product, checks the inherited role in a child workspace and signs in the fixture owner. It needs `context` and `hashish.testing`.

```v
ctx := context.background()
plugin := testing.people_plugin(testing.PeopleConfig{
    user:       'ann'
    workspaces: ['billing', 'review']
    parents:    {'review': 'billing'}
})!
host := testing.test_server(testing.Options{ plugins: [plugin] })!
defer { host.close() or {} }
store := host.things_store(ctx)!
editor := store.person('Leo', ['billing'], 'editor', ctx)!
session := 'Bearer ' + host.token('person', editor.person)!
assert store.role_at(session, 'review', ctx)!.role == 'editor'
owner := store.owner(ctx)!
admin := 'Bearer ' + host.token('person', owner.person)!
store.set_owner(admin, editor.person, true, ctx)!
assert store.role_at(session, 'review', ctx)!.role == 'admin'
store.set_owner(admin, editor.person, false, ctx)!
assert store.role_at(session, 'review', ctx)!.role == 'editor'
```

Each host owns its directory. Paths and credentials stay outside the records. A crash preserves the directory while invalidating its old handles and test sign-ins. Reopen the store on the restarted host and issue a fresh token. Closing the host removes the test data. This fixture has no connection to production accounts.

### Choose the right caller

- **Test setup** can create or rename people and groups, assign memberships and workspace roles, mark a workspace private and apply or withdraw an elevation. `store.person` defaults to Editor. It creates the person and applies each requested workspace separately. Earlier writes survive a later refusal.
- **Sign-in providers** can be simulated with `store.set_source_groups`. It replaces one named provider’s memberships for one person in one commit. `store.remove_member` preserves provider and Thing memberships.
- **A signed-in person** can inspect their own effective workspace role with `role_at` and group access with `group_access`. Only a group’s manager can use `rename_group`. An owner manages people-managed groups. A workspace Admin manages its own groups. Provider groups allow inspection only. Owner changes require a current owner and preserve the machine owner.
- **Share** accepts root role changes by a signed-in owner through the fixture. The separate `testing.order_share` helper sorts rows already visible to the caller. It puts people present first, then owners, higher roles and named parties. It compares folded names and party keys by UTF-16 code unit. The display flags grant no permissions.

Parents default to `pi`. The fixture rejects unknown parents, cycles and more than 128 configured and created workspaces combined. A workspace group can hold a role in its own subtree. Admin access crosses private boundaries. Ordinary roles stop at the first private workspace and a direct None blocks ordinary group access. Elevation overlays the stored role. An `until` value of zero lasts until `takeBack`. Other values use UTC milliseconds. A test can inject a clock through `PeopleConfig.now`. Expired grants immediately lose access and disappear from live queries. Use `store.expire_elevations(ctx)!` to drain expired records when using a synthetic clock. The wall clock drives a single deadline worker. Reopening drains outstanding cuts and overdue grants.

The fixture limits a directory to 4,096 records and a change to 256 writes. Use a custom [Things adapter](#test-things-and-sharing) for arbitrary kinds, plugin extras in stored roles, delegated identity and full session agents. See [tested behavior and measurements](quality.md#people-and-workspace-access).

## Test workspace permissions and navigation

Use the [people fixture](#test-people-and-workspace-access) and a signed header. A person or agent can follow a path to a nested workspace without receiving a role in its ancestors. For navigation use `store.workspace_info(header, at, ctx)!` and `store.workspace_children(header, at, ctx)!`. An empty `at` resolves to Pi. A child on the path shows its ID, name, kind, leaf flag and `inert` status. Only a present child exposes its access summary. An unrelated workspace and an unknown ID give the same refusal.

For an editor, acquire a handle while present. In this example `team` is a non-root workspace and `header` belongs to an Editor or Admin.

```v
held := host.hold_workspace(header, team, ctx)!
if held.rights(ctx)!.rename {
    held.edit('setName', '{"name":"Billing"}', ctx)!
}
for item in held.managed_items('test.board', ctx)! {
    if item.let_in { println(item.thing) }
}
```

The handle binds the workspace and actor. Each write checks the signed identity and role again against the directory revision *before* the write. The target workspace in `archiveWorkspace` and `removeWorkspace` names a child. The editor cannot override the parent or supply a grant source. Use `held.invite` for an invitation and `store.revoke_invite` to withdraw it.

| Task | Editor methods | Required workspace role |
|---|---|---|
| Create an item or a workspace | `makeThing`, `makeWorkspace` | The current menu must offer the kind. The signed handle supplies the creator and parent. |
| Rename or choose an item's view | `setName`, `renameThing`, `setView` | Editor or Admin. The item must live here. |
| Manage visibility | `hideThing`, `setShowsThings` | Editor for a person, Admin for an agent |
| Move or remove an item | `moveThing`, `removeThing` | Editor or Admin. A move also checks Move and Share at the origin and visibility on the way down. |
| [Move a workspace](#preview-and-move-a-workspace) | `moveWorkspace` | Move in the current and destination parents plus Share in the moved workspace. |
| Archive, restore or remove a workspace | `archiveWorkspace`, `removeWorkspace` | Editor or Admin. A restore checks the nearest live parent. |
| Change access | `setRole`, `unsetRole`, `setPrivate`, `makeGroup` | Admin. Grants also check the picker, the group's scope and the item's role. |

`held.place_needs('test.guard', ctx)!` returns `admin` when a caller lacks the protected item's placement role. Calling `store.board_kinds(false, ctx)!` unloads the board declarations. The stored Admin requirement survives. A workspace can have one `test.defaults` item. Explicitly hiding an inherited default also hides other inherited defaults unless explicitly shown. Calling `store.extra_workspace_kind(false, ctx)!` makes the test plugin's existing workspaces leaves until it returns.

See the [source comparison and limitations](quality.md#workspace-rights-and-navigation) and the [runnable V tests](../../hashish/testing/workspace_authority_test.v).

## Watch workspace items and find shared items

Use a signed header from the [people fixture](#test-people-and-workspace-access). The empty workspace ID means Pi. `ItemFilter.from` accepts `here`, `above` or an empty string for both.

```v
items := store.watch_items(header, team, testing.ItemFilter{ management: true }, ctx)!
defer { items.close() }
current := items.read(ctx)!
for row in current.rows {
    origin := current.from_label(row.from)
    println(row.name + ' · ' + origin.text)
    if row.hidden || !row.let_in || !row.available { continue }
    println(row.ticks)
}
```

`rows` runs from the root to the local workspace, with item IDs breaking ties. `page` gives the same IDs in folded name order with hidden items last. `from_label` resolves only the returned path. It displays “inherited” for an unknown workspace.

A person may have permission to move or hide an agent tool without being able to run it. `management` includes these rows with no ticks. A hidden row can describe what the caller could use if it were shown. Recheck access at dispatch. Treat all returned fields as display data.

```v
where := store.watch_location(header, team, item_id, '', ctx)!
defer { where.close() }
result := where.read(ctx)!
if result.placement == 'denied' { return }
for step in result.path {
    if step.present { println(step.name) }
}
```

The fourth argument limits a lookup to a named ancestor where the caller is present. Leave it empty to allow an item-only grant at its exact home. An item-only grant can show an inert path. It grants no list or editor access. A denied location returns neither rows nor a path.

Read a held subscription after a commit to get its current value. Repeated renames before a read refresh one row. Reads check the signed identity and current roles even on a cache hit. Release subscriptions with `close()` and acquire new handles after a host restart or plugin reload.

## Build a New menu

Starting with a [signed workspace](#test-workspace-permissions-and-navigation), obtain offers and visible inherited defaults from the same directory revision.

```v
menu := held.creation_menu(ctx)!
sections := menu.page(testing.CreatePage{
    recommended: ['test.board']
    folded: ['test.defaults']
    titles: {'test.board': 'Board', 'test.defaults': 'Defaults'}
    query: ''
}, ctx)!
for offer in sections.recommended { println(offer.title) }
```

The page can narrow by kind or interface with `wanted`. Supply `interfaces` to map a kind to an interface and `headings` to name each interface. Groups contain at least two offers. Search matches folded word prefixes in titles and headings. It also searches the configuration section.

Only an inherited, readable, visible default can supply `overrides` for a form. Use `listing.defaults(kind, makes, move, hide)` on the hierarchy order to inspect the effective value and the value that would apply after removing the local item. The writer checks current permissions again on submission.

See the [coverage checklist](item-coverage.md), [list tests](../../hashish/testing/item_lists_test.v) and [New menu tests](../../hashish/testing/creation_page_test.v).

## Watch access and preview a change

Use a signed test identity and workspace ID. The [Share subscription](../../hashish/testing/sharing_watch.v) reads the latest committed revision. Pass an empty item ID for workspace access.

```v
people := store.watch_share(header, workspace, '', ctx)!
defer { people.close() }
snapshot := people.read(ctx)!
for row in snapshot.rows { println(row) }
```

Each string in `rows` encodes one party. The rows are in party key order. Use `page` for the list fixture’s name order, with unnamed agents last. For the Share dialog, pass the visible parties and current presence IDs to [`testing.order_share`](../../hashish/testing/thing_order.v). It also groups by presence, ownership and rank. The `set` field records the assigned role. The effective `role` can be lower on an inherited item. The `opens` flag describes access to a party's page. Always check the current permission for the requested action.

- Use `store.watch_private(header, workspace, ctx)!` to preview who would lose access if the workspace became private.
- Use `store.watch_inherited(header, workspace, thing, party_key, ctx)!` to read the role without the selected party's own row. The result is in `value` as JSON, or `null` if no grant remains.
- Close both handles when their sheets close. Repeated reads check the session, role expiry and the current workspace before returning cached data. An item-only grant cannot enumerate a workspace.

For [detail sheets](../../hashish/testing/share_details.v), call `store.share_details(header, query, ctx)!` on each refresh. These are signed snapshot reads. The adapter does not deliver browser events.

| `testing.ShareDetails.list` | Other query fields | Required access |
|---|---|---|
| `links` | `workspace` | Share at that workspace |
| `linkPeople` | `workspace` and `invite` | Share at that workspace and an available target |
| `agents` | `workspace` and `agents_on` | Share at that workspace. The interface registration must match and both audiences need a usable tick |
| `personRoles` | `person` | Owner |

A link row omits the secret and its verifier. A member added through a link can keep a stronger existing role. The `goes` field predicts whether removing the people brought by this link removes the account. Revocation rechecks the live grants in its own write. See the [replay and measurement scope](quality.md#sharing-and-invitations).

For a [live owner check](../../hashish/testing/owner_scope.v), keep the signed handle and read it again after each change.

```v
access := store.owner_access(header)!
if access.read(ctx)! {
    for person in access.role_persons(workspace, ctx)! { println(person) }
}
```

The roster includes owners and people with a role on a live workspace or item in the selected branch. Members of a group with such a role also appear. Pass an empty workspace ID for the root. A None row or an unrelated membership adds nobody. The roster checks ownership again on every call. Workspace Admin alone cannot read it.

## Test creation, archive and recovery

A signed handle can retain a menu across writes. Read it again after a role change or plugin reload. The host checks each write against the current registration and grants. The example uses a person with Editor access to a workspace that can contain children.

```v
team_view := host.hold_workspace(header, team, ctx)!
menu := team_view.creation_menu(ctx)!
if 'test.board' in menu.read(ctx)!.kinds {
    team_view.edit('makeThing', '{"kind":"test.board","name":"Roadmap","input":{}}', ctx)!
}
```

- `menu.read(ctx)!` returns sorted names and per-menu counts. A change in the caller’s rank, the local occupancy of an override kind or the visible catalog makes the next read recompute the choices. Ordinary board writes and replacing just a hook leave those choices alone. A leaf cannot contain another workspace. Login is for people. Creating defaults and guides requires Editor for people and Admin for agents.
- The trusted test host can call `store.bind_workspace_kind('test.extra', binding, ctx)!` to install a replacement creation hook. The hook runs outside the writer. A replacement while the hook is running invalidates its unfinished write. The fixture also supports enabling or disabling `test.session`.
- Use `held.stage_removal(child, ctx)!` to capture a parent and child together. Calling `commit(ctx)!` checks the parent and the caller again. The signed editor rejects a moved child. A retained workspace or board handle checks current access with `present(ctx)`, including after an archive and restore.
- A successful `test.seeded` write records the item and a pending completion in the same revision. The trusted fixture lists pending work with `store.made_pending(ctx)!` and runs one hook with `store.deliver_made(id, hook, ctx)!`. Use the item ID to deduplicate side effects. A crash before acknowledgement leaves the hook available for retry. A failed attempt increments a bounded counter. The store omits the error text.
- Archiving a subtree during setup can prevent a new item from committing. After the item commits, the pending hook blocks archiving its original and current homes. Removal discards the pending item. A late completion cannot recreate it. The trusted fixture reads archive times with `store.archived_at(workspace, ctx)!`.

See [comparison scope and timings](quality.md#workspace-archive-and-creation), [archive tests](../../hashish/testing/workspace_archive_test.v) and [creation tests](../../hashish/testing/workspace_creation_test.v).

### Check creation permissions

Enable the optional making fixture when creating a fresh test host. The owner and one fixed `test.switches` item are created together. The owner can see the seed. A second item of that kind is unavailable in the root menu.

```v
config := testing.PeopleConfig{user: 'Ann', making_rules: true}
host := testing.test_server(testing.Options{plugins: [testing.people_plugin(config)!]})!
defer { host.close() or {} }
store := host.things_store(ctx)!
owner := store.owner(ctx)!
header := 'Bearer ' + host.token('person', owner.person)!
root := host.hold_workspace(header, config.pi, ctx)!
menu := root.creation_menu(ctx)!
choices := menu.read(ctx)!
items := root.listed_items('test.switches', ctx)!
assert 'test.switches' !in choices.kinds
assert items.len == 1 && !items[0].hidden
```

Use `listed_items(kind, ctx)!` on a signed workspace to read usable fixture items. Pass an empty kind to include all supported kinds. Visible rows run from the root to the current workspace. A hidden row comes last and requires both permission to manage visibility and access if shown. Hiding an inherited override affects only that kind. A further descendant cannot restore a row that never reached it.

The host checks the write even if the caller kept a menu from an earlier revision. For example, a duplicate local override returns `forbidden/oneHere`. For custom fixtures, `PendingWorkspace.leaf` forbids child workspaces and `MakeKind.applies_only_below` limits the item to workspaces that can contain children. The persisted restrictions also apply to moves after restart without those bindings.

A workspace setup can supply up to 32 parts, each of a different kind. The host checks the full list and captures its registered hooks before starting the first item. If the list fails validation, the workspace cleanup runs without calling item hooks. Registration, policy and parent checks run again before publication.

See [permission checks and timings](quality.md#creation-permissions-and-visibility) and the [native replay](../../hashish/testing/making_rules_test.v).

### Register a workspace with parts

A trusted test plugin can register a workspace type with an initial set of items. Set `people: true` to let authorized people use the signed workspace editor. The default allows server setup only. This example assumes `store` is the test Things store and `parent` is a held workspace where the signed person is an Editor.

```v
store.bind_make_kind(testing.MakeKind{ name: 'demo.badge' }, ctx)!
store.bind_pending_workspace(testing.PendingWorkspace{
    name: 'demo.studio'
    people: true
    setup: testing.WorkspaceSetup{
        prepare: fn (_ testing.MakePreparation, _ context.Context) ![]testing.WorkspacePart {
            return [testing.WorkspacePart{ kind: 'demo.badge', name: 'Starter' }]
        }
    }
}, ctx)!
studio := parent.edit('makeWorkspace', '{"kind":"demo.studio","name":"Design","input":{}}', ctx)!
```

Use `bind_make_kind` or `bind_pending_workspace` to replace one registration. Their plural forms replace the corresponding registry. An operation keeps the registration it checked. Another kind's replacement leaves it valid. Use the optional `checkpoint` callback to test a change after the offer, after journal creation or just before commit. These callbacks run outside the directory lock.

The editor derives the person from the signed hold. It rejects wire fields such as `by`, `caller`, `key`, `prepared` and `fixed`. Only trusted setup may mark a part as fixed. A `WorkspaceAppearance` callback can set privacy, hide inherited items with `quiet` and supply an opening target. The commit includes the workspace, parts, system grants and any pending notifications.

Supply `deleted` when setup allocates resources. Make cleanup safe to repeat with the same ID. Workspace preparation with no cleanup skips the journal. Item preparation always journals its ID, even for a hook with no cleanup. The worker only delivers notifications for registered post-commit hooks. See the [creation replay and timings](quality.md#signed-creation-and-atomic-workspace-parts).

### Recover pending creation

Use a `PendingHook` in the [local test host](../../hashish/testing/pending_worker.v) to exercise completion across a crash. Bind the local handlers again on each restart, then start the worker once per host.

```v
store := host.things_store(ctx)!
received := chan string{cap: 8}
store.bind_make_kinds([testing.MakeKind{
    name: 'demo.dashboard'
    pending: testing.PendingHook{
        run: fn [received] (call testing.PendingCall, _ context.Context) ! {
            received <- call.thing
        }
    }
}], [], ctx)!
store.start_pending_makes(ctx)!
id := store.make_registered(testing.ServerMake{
    kind: 'demo.dashboard'
    plugin: 'demo'
    workspace: project
    name: 'Delivery'
}, ctx)!
delivered := <-received
assert delivered == id
```

- Use only nonsecret fixture input. An item job retains its validated input until acknowledgement. The optional `failure` string is a fixed public message. The worker discards exceptions. Treat `call.thing` as an idempotency key and honor cancellation. A crash between a side effect and acknowledgement can repeat a call.
- Use `bind_pending_workspaces` for registered workspace kinds. A workspace call receives its original parent and creator without the setup input. A `WorkspaceSetup` can request up to 32 fixed parts. The registered parts and workspace commit together. A missing part prevents the entire write.
- Inspect `made_pending(ctx)!` and `pending_stats(ctx)!`. Missing handlers and unreadable input wait for compatible bindings. A failed attempt retries after one second, doubling to a minute. Retry deadlines are local to the worker. Five consecutive interruptions pause a job until the corresponding registry changes or the host restarts. A manual `deliver_made` cannot bypass the worker.
- The worker attempts cleanup of abandoned preparations at startup. Inspect `pending_make_cleanup(ctx)!` and use `retry_make_cleanup(id, ctx)!` for failures. The bounded `pending_abort_reports(ctx)!` channel reports interrupted cancellations for the current host. A workspace removal notification is best effort.

See [replay scope and timings](quality.md#interrupted-creation-and-delivery) and the [V tests](../../hashish/testing/pending_makes_test.v).

### Create a server item with a stable ID

Use the [local server fixture](../../hashish/testing/server_make.v) when a plugin must find its own item after a retry, a move or a restart. Register a trusted implementation before making the first call.

```v
store := host.things_store(ctx)!
store.bind_make_kinds([testing.MakeKind{ name: 'demo.dashboard' }], [], ctx)!
request := testing.ServerMake{
    workspace: project
    plugin: 'demo'
    kind: 'demo.dashboard'
    name: 'Delivery'
    key: 'weekly'
}
id := store.make_registered(request, ctx)!
assert id == store.thing_id_for('demo.dashboard', 'weekly', ctx)!
assert id == store.make_registered(request, ctx)!
```

- The root UUID, kind and exact UTF-8 key determine the ID. A root label uses the persisted machine UUID as its namespace. Omitting the key creates a fresh UUIDv7. An empty key is a stable key. An ID grants no access.
- A live retry returns the prior ID without changing the item or repeating preparation. An archived item blocks reuse. A deleted item can be recreated only after cleanup. Set `single: true` for a kind with at most one item in a workspace. The directory checks that constraint on the proposed revision, including moves.
- `keyed_activity(ctx)!` reports active claims, queued callers, blocked turns, preparations and retirements. A cancellation releases just that caller. When a host stops, queued calls fail. Bind the plugin again on restart and use `pending_make_cleanup(ctx)!` and `retry_make_cleanup(id, ctx)!`. Hooks must handle repeated delivery for the same item. A preparation or deletion hook should avoid waiting on another make of its own key.
- A registered `URLPreparation` maps its input to JSON containing one `url` field or the literal `null` for the declared address. The server can supply a prepared value. Signed callers cannot supply a key or bypass preparation. Use `install_make_urls('{"kinds":{"demo.service":{"allow":[{"url":"https://a.test/docs"}]}}}', ctx)!` to replace the complete device policy snapshot. An invalid update leaves the current revision unchanged.
- The [URL matcher](../../hashish/testing/creation_runs.v) checks an HTTP or HTTPS origin and whole path segments. It accepts ASCII DNS names and canonical IPv4 addresses. It rejects credentials, query strings, fragments and ambiguous paths. Use public, nonsecret fixture URLs. The directory stores the judged URL, which the trusted host can inspect with `judged_row(id, ctx)!`.

See [the replay and timing limits](quality.md#stable-ids-and-device-policy) for the tested scope.

### Create through a signed session

Use `PeopleConfig{user: 'Ann', places: true}` for the Chord-backed Place fixture. The test host issues a worker credential for an existing `test.session`. The agent can name the parent but cannot choose a different maker. In the example, `session` has Editor or Admin at `project`.

```v
worker_header := 'Bearer ' + host.token('worker', session)!
here := host.hold_workspace(worker_header, session, ctx)!
board := here.make_as_agents(project, 'test.board', 'Roadmap', '{}', ctx)!
defaults := here.in_effect_at(project, 'test.defaults', ctx)!
places := here.places_plugin(ctx)!
```

- Pass an empty workspace ID for the session’s own items. To make a child workspace, provide the parent ID. An agent receives no maker grant. Private children require Admin at the parent, including when a trusted server creates one for a session. A person can use `team_view.make_through('test.board', 'Roadmap', '{}', ctx)!` with a signed handle.
- `in_effect_at` returns a visible item’s ID and name, or empty fields when none applies. It checks inherited visibility and confirms authority again before releasing the result. An unknown target and an inaccessible target have the same refusal.
- Add `places` with `test_model_provider()` to the worker test server and select `pi.test-places`. The worker’s `make` tool stores the receipt and new workspace in one Chord revision. Rebind the signed session after a host restart. A repeated call must still have access, the same parent, arguments and privacy. A removed child leaves a receipt that prevents recreation. The fixture permits up to 128 workspaces and 512 receipts.
- To change interactive creation policy, call `store.bind_make_policy([testing.MakeRestriction{kind: 'test.board', locked: 'organization'}], ctx)!`. This trusted call replaces the whole set, up to 512 item kinds. Use `[]` to clear it. Invalid declarations, blocked creation, listed-only kinds and active locks take precedence in that order. A lock in progress wins over an existing lock. Each field takes `admin`, `organization` or `pi`. The host retains only the effective refusal and its layer. The returned list identifies changed kinds.
- The policy affects signed creation, menus and Make answers, including in-flight answers. The trusted setup interface is separate. The fixture accepts compiled restrictions. Live policy files, plugin loading and real credentials need separate integration checks.

See the [creation inventory](creation-coverage.md), [test host](../../hashish/testing/agent_creation_test.v) and [results](quality.md#creation-policies-and-agent-tools).

### Observe a policy lock

Use a local test server with the People plugin. The [reader](../../hashish/testing/policy_snapshots.v) never opens the store. It reports `installed == false` before binding and between bindings. A store reload preserves the reader. Closing the host ends pending waits. Supply a context with a deadline to `until`.

```v
reader := server.policy_snapshots(ctx)!
store := server.things_store(ctx)!
store.install_policy_locks([testing.PolicyRequest{
    kind: 'test.board'
    by: 'organization'
    fields: ['on', 'notes']
    withholds: ['write']
}], ctx)!
pending := reader.read(ctx)!.gates['test.board']
store.step_policy_lock(pending, testing.PolicyStep{
    action: .bind
    seed: board_id
    values: '{"on":true}'
}, ctx)!
bound := reader.read(ctx)!.gates['test.board']
store.step_policy_lock(bound, testing.PolicyStep{
    action: .read
    values: '{"on":true,"notes":false}'
}, ctx)!
active := reader.until(fn (p testing.PolicyNow) bool {
    return 'test.board' in p.locked
}, ctx)!
assert active.locked['test.board'].fields['notes'] == 'false'
```

Use an existing board ID. The trusted fixture supplies synthetic converted values and the actual read result of its test adapter. Do not pass credentials. A field contains canonical JSON, or the empty string while frozen. The reader exposes copies. Chord stores the request, field names, withheld permissions and policy generation. Bound values, current attempts, registrations and confirmations stay in memory.

- `generation` advances on changes to effective creation restrictions, URL rules, lock requests or protected items. Rebinding or restoring a kind starts another attempt even when that generation stays the same.
- A pending or failed mandatory lock blocks the kind. A verified lock exposes its seed and removes the named ticks. For a custom kind, map method slots to granted ticks in `KindBinding.method_ticks`. While ticks are withheld, unmapped methods are unavailable.
- A failed Pi request moves to `released`. A failed administrator or organization request stays in `gates` with state `heldClosed`. Use the latest entry to retry. Clear requests with `store.install_policy_locks([], ctx)!`. An existing `bind_make_policy` refusal still applies independently.
- The original attempt's timeout remains valid across a bind. Its read result is stale after a change to bound values. A retry has a fresh attempt ID even at an identical clock reading.

See [policy evidence and limits](quality.md#installed-policy-and-lock-recovery).

### Check a plugin field before a write

Call `registry.check_locks(kind, seed, changes, ctx)!` with the current seed ID and up to 64 `testing.PolicyChange` entries. Supply `from` and `to` as JSON text. A pending field permits an unchanged write. A bound field also permits its expected value. The first conflict returns `forbidden/policyLocked`. A cancelled context or an uninstalled policy stops the check.

Use `registry.read(ctx)!.effects_open(kind)` to check whether the kind is registered and has no pending or failed mandatory gate. A snapshot is a point-in-time observation. When implementing a store, repeat the write check inside the commit guard. [Radius](plugins.md#test-radius-switches-and-recovery) uses the same field rule under the directory lease and rechecks the sign-in, ownership, approval and cancellation at Chord publication.

### Protect an item from deletion

Install the complete set of protected items from a trusted server plugin. Each entry maps a keyed item to a field on another kind. Use the same kind and key as the original `ServerMake`.

```v
control := testing.PolicySwitch{kind: 'test.board', field: 'tools'}
store.install_policy_keeps([
    testing.PolicyKeep{kind: 'test.remote', key: 'fixture-key', control: control},
], ctx)!
id := store.thing_id_for('test.remote', 'fixture-key', ctx)!
now := server.policy_snapshots(ctx)!.read(ctx)!
layer := now.kept_by(id)
```

An empty `layer` means no active protection. A pending field protects its target until a value is bound. Only boolean true continues protection after binding. A missing field, an unregistered controlling kind and a released request give no protection. For a repeated ID the final valid entry wins. Invalid input rejects the entire replacement. Chord stores the resolved ID, kind and field. The original key stays with the caller.

A direct deletion returns `forbidden/policyKept` even for server code. Moving the item carries the protection with it. A signed caller who archives or removes its containing workspace receives `forbidden/policyKeptInside`, including when the item was archived earlier. Restores and trusted server removal of a whole workspace remain possible. A replacement item under the same key immediately inherits the current policy. Clear the mapping with `store.install_policy_keeps([], ctx)!`. See [tests and limits](quality.md#protection-across-workspace-changes).

## Watch workspace children

Creating a workspace handle leaves the child list detached. Attach while a page is open. A notification carries no row data. Read `children(ctx)!` for the current authorized result. Signals coalesce, so use the latest snapshot.

```v
watch := store.attach_workspace(header, team, 'children', ctx)!
defer { watch.detach() }
for row in watch.children(ctx)! {
    println(row.name)
}
if watch.changed() {
    updated := watch.children(ctx)!
    println(updated.len)
}
```

For a scoped subscription use `store.with_children(header, team, ctx, visit)!`. It detaches on return and error. The `detach` function can be passed to a cleanup routine on its own. Repeated calls are safe. The host closes old subscriptions on reload.

A present child can show its activity, summary, access and the signed viewer’s marks. A route through an inert child only exposes its position and identity. Migration callbacks run outside the writer lock. After migration the reader checks the directory revision, registration generation and signed role again.

The test host accepts `children`, `path`, `line`, `things`, `share`, `picker`, `archived` and `selection` as attachment sources. Only the children source returns child rows. Other sources signal a refresh through their existing authorized readers. Trusted tests can inspect `store.workspace_counts()` to check path reuse and cleanup. See the [observer comparison](quality.md#workspace-observers) and [V tests](../../hashish/testing/workspace_observers_test.v).

## Test workspace defaults and personal marks

Use the built-in `people_plugin` on a test server. The methods below are local test APIs. Give signed operations a test sign-in and keep registry and raw storage calls in the trusted fixture.

| Purpose | V methods | Access and behavior |
|---|---|---|
| Select an app for the installation | `host.hold_default_app(header, ctx)!`, then `read(ctx)!` or `set_app(id, ctx)!` | A person can read the app and the current `can_set` flag. Only an owner can change the app. An empty read means no selection. A plugin can call `store.offer_default_app(id, ctx)!` while none is set. |
| Choose a workspace's opening view | `store.opening(header, workspace, ctx)!` and `held.set_opening(target, ctx)!` | An Editor or Admin can set a view or app reference as JSON. Pass the JSON literal `null` to clear it. A person whose only access is through a child can read the ancestor's opening target. |
| Track a person's position | `testing.define_mark(spec)!`, `store.register_marks([mark], ctx)!`, `store.set_mark(header, at, row, name, value, ctx)!` and `store.mark_value(header, at, row, name, ctx)!` | The sign-in identifies the person. Use JSON text for the value and fallback. A rising numeric mark never decreases. Setting an ordinary mark to its fallback deletes its entry. |
| Publish a row's facts | `store.register_summary(spec, ctx)!`, `store.call('setFacts', args, ctx)!` and `store.facts_of(ids, ctx)!` | Trusted plugins can set `touchedAt`, `attention` and `summary` independently. Reads preserve request order and omit unknown, archived or removed rows. |

```v
seen := testing.define_mark(testing.MarkSpec{
    name: 'test.seen'
    scalar: 'integer'
    fallback: '0'
    minimum: i64(0)
    rises: true
})!
store.register_marks([seen], ctx)!
change := store.stage_mark(header, store.pi, store.pi, 'test.seen', '42', ctx)!
change.commit(ctx)!
assert store.mark_value(header, store.pi, store.pi, 'test.seen', ctx)! == '42'
```

`register_marks` replaces the active list. A staged mark checks the declaration's identity, the current sign-in, row access and the previous committed value. Registering the same definition again preserves its identity. Creating a new definition with the same name invalidates the staged write. Use `stored_marks(ctx)!` in test setup to inspect values while a plugin is absent.

## Test versioned row facts

The directory accepts `test.noted` and `test.board` items and a leaf `test.chat` workspace with empty input. A `RowSummary` declares a kind, a positive version and a map of field names to `string`, `nonempty`, `boolean`, `integer`, `number` or `json`. A `json` field admits any strict JSON value. Append `?` to a type for an optional field. A shape change requires a higher version and a migration function taking the stored JSON and its version. Return strict JSON in the new shape. Keep migrations pure.

To test a reload, call `store.stage_facts(args, ctx)!`, replace or remove the declaration with `register_summary` or `drop_summary`, then call `commit(ctx)!` on the pending write. A changed registration invalidates a pending summary. A failed migration hides that row's summary and increments the count from `summary_failures()!`. Read the original stored version with `stored_facts(id, ctx)!`.

After restart the store recovers the rows and fingerprints. Register the plugin declarations again and sign in with a fresh test token. The [V tests](../../hashish/testing/row_settings_test.v) and [comparison results](quality.md#workspace-defaults-marks-and-facts) document the supported cases and limits.

## Test workspace activity and recovery

Use a person’s test header to request `workspace_info(header, at, ctx)!`. An empty ID means the root, whose parent is null. Someone who can reach a child through an ancestor sees its navigation fields. Only a person present in the workspace gets its privacy and visibility settings or can subscribe to its activity. The initial poll returns the activity and reports the current workspace details as changed.

~~~v
watch := store.watch_activity(header, chat, ctx)!
defer { watch.close() }
initial := watch.poll(ctx)!
assert initial.changed
store.call('setFacts', '{"kind":"test.chat","row":"' + chat + '","attention":"working"}', ctx)!
assert watch.changed()
update := watch.poll(ctx)!
assert update.changed && !update.info_changed
~~~

A signal carries no data and consumes one pending notification. Several commits can share a notification. Poll for the latest authorized state. A role change during a migration invalidates the read. A subsequent poll after losing access detaches the subscription. The host allows 256 activity watchers. `fact_delivery()!` exposes test counters for permission passes and activity visits. A fact-only publication visits just the listeners for its rows.

Use `open_summary_view(header, parent, kind, field, descending, ctx)!` and call `rows(ctx)!` to read direct children sorted by one numeric summary field. IDs break ties. Missing values sort last in either direction. A missing declaration or sort field yields an empty view until restored. World selections of items require a current owner. Workspace rows also require visibility to the signed-in reader. General filter expressions, multiple keys and browser delivery remain separate work.

For a plugin with its own durable source, configure `PeopleConfig.publishers` with the kind and the trusted fixture plugin ID. This API is for the local test author. It does not authenticate arbitrary plugin code. The example assumes `'test.chat': 'test.notes'` and a live chat workspace.

~~~v
spec := testing.RowSummary{
    kind: 'test.chat'
    version: 1
    fields: {'turns': 'integer'}
}
publisher := store.start_publisher('test.notes', spec, ctx)!
publisher.record(chat, '{"turns":8}', ctx)!
assert publisher.reconcile(ctx)! == 1
assert publisher.reconcile(ctx)! == 0
~~~

To exercise crash recovery, interrupt the host between `record` and `reconcile`. Reopen the host, get the new store and call `start_publisher` again. It checks the stored version and field definitions before committing the declaration and any repairs together. It preserves separate attention and timestamp fields. A rebind retires the previous handle. The source holds up to 256 distinct row IDs per plugin and kind, including retired IDs. Repair skips missing rows. Source upgrades need compatible stored versions. See the [restart replay](../../hashish/testing/row_settings_test.v) and [failed upgrade test](../../hashish/testing/fact_views_test.v).

Other test setup operations include the following.

- `archived_of(ids, ctx)!` reads live and archived workspace keys once per ID. It omits unknown and removed workspaces. This trusted lookup grants no access.
- `seed_item(name, args, hook, ctx)!` runs a trusted creation hook outside the directory lock. At most 32 hooks can run at once. A busy key or a changed input fails. An identical retry returns the committed ID. Keep external effects idempotent because a crash before the commit can repeat the hook.
- `testing.summary_object(properties)!` checks foreign property descriptors before accepting a JSON object. Getters are refused without invocation. The V code never needs to run a JavaScript getter.

## Test temporary session access

On a test server with `people_plugin`, use `store.call('makeWorkspace', args, ctx)!` to create a `test.area` or a leaf `test.session`. The parent goes in `workspace`. Pass a name, an input object and a trusted `by` source. Use `private` for an area and `shared` for a session. A person who creates the workspace gets Admin. The session's own agents get Editor. These are system rows. The host refuses attempts to supply system sources through ordinary role changes.

Use the following methods with a test Authorization header. The server derives the caller from the current sign-in.

| Method | What to check |
|---|---|
| `store.scope_access(header, at, ctx)!` | A path to a descendant can be visible without making the reader present at its ancestor. |
| `store.offered_workspaces(header, ctx)!` | A grant by itself can add a place to the picker. |
| `store.watch_scope(header, at, ctx)!` | Poll for the current role, role changes and the number of lookups. A loss of presence, a stale sign-in or a full queue ends the watch. |
| `store.session_grants(header, session, ctx)!` | A reader in the session sees active grants. A place outside their access has a blank name. |
| `store.watch_session(header, session, ctx)!` | Poll for the current list after a change. Call `close()` on each watch. Each watch type supports up to 256 concurrent readers per directory. |
| `store.take_back(header, at, party_json, ctx)!` | Share permission must still hold at commit. A session agent may use its own Admin grant to withdraw it. |
| `host.hold_workspace(header, at, ctx)!` | A person can read `share_rows(ctx)!`, `locate_person(id, ctx)!` and `child_elevations(ctx)!`. Each read resolves the current rights and the source of the role. |

Only trusted setup can issue `elevate`. An outside grant makes its agents' session private in the same commit. Withdrawal or expiry leaves it private. An archive of either endpoint suspends the grant. On restore, the host checks the deadline before applying privacy again.

For **trusted server setup** only, pass `workspace`, the current `parent` and the destination `to` to `moveReport` or `moveWorkspace`. For a signed caller, use the [permission-filtered report](#preview-and-move-a-workspace). A preview leaves the directory unchanged. A move removes grants and invitations that leave a managing workspace. The report covers the test tree and local item visibility. It has no external plugin choice providers.

For crash tests, `store.cut_workspace(id, ctx)!` removes access and retains only redacted references from other sessions to descendants. `store.sweep_workspace_cuts(ctx)!` removes up to 128 references. A restart drains any remaining batches. The usual `removeWorkspace` completes both phases together. See [session grant results](quality.md#session-grants-and-recovery).

## Inspect Things callers

Use `actor.thing_caller()!` to describe who acted. The caller’s `key()` returns `person:<id>`, `worker:<session>` or `server`. The test server authenticates each operation independently. A stored key contains no sign-in and cannot authorize an action.

| Operation | Result |
| --- | --- |
| `testing.thing_caller_of_key(key)!` | The person, session agent or server named by a trusted key. A group or source key is refused. |
| `testing.thing_asker_of_key(key)!` | An optional caller. The reserved `agents` query has no specific caller. |
| `actor.thing_author()!` | The author kept in `madeBy`. The server uses the Things plugin. |
| `actor.thing_source()!` | The origin stored on a row. A person's or worker’s manual action survives their departure. |
| `testing.thing_acts_as(source)!` | The source to store for an action on behalf of the given JSON source. |
| `testing.thing_caller_of(source)!` | The caller description for the given JSON source. A person or agent acts as itself. An automated action runs as the server. |

## Manage a group as a signed-in person

Call `store.hold_group(header, id, ctx)` with a synthetic sign-in. The resulting `HeldGroup` belongs to that person and test host. Each poll and action uses the current directory. The first poll reports a change. Unrelated writes leave `changed` false. A poll that detects lost access closes the handle. A later grant requires a fresh handle.

```v
view := store.hold_group(header, id, ctx)!
defer { view.close() }
update := view.poll(ctx)!
if update.changed {
    sheet := update.state.sheet({}, {'demo.teams': 'Teams'})!
    for row in sheet.rows {
        println(row.name + ' · ' + row.sources)
    }
}
```

The English member sheet joins sources by person. A manager can use `choices(query, ctx)`, `add_member`, `remove_member` and `rename`. Removing a manual entry preserves memberships supplied by a provider or Thing. The directory checks authority and picker visibility again at commit. To delete the group, call `store.remove_group(header, workspace, id, ctx)`. The workspace returns the result even when deletion removes the caller’s own Admin role. The fixture polls synchronously. Browser updates and localization need separate checks.

### Watch access changes

Use a watch when a page needs to learn that a group has become visible again. A watch returns access levels only. If the last poll of the group itself was denied, acquire a new `HeldGroup` before showing any names.

```v
watch := store.watch_group(header, id, ctx)!
defer { watch.close() }
notice := watch.poll(ctx)!
for change in notice.changes {
    println(change)
}
println(notice.access)
```

The first poll returns the current level. A later poll drains that watch’s queued changes in commit order. The three levels are `none`, `see` and `change`. Polling also rechecks temporary grants against the clock. A cancelled read leaves the queue intact. A test directory accepts 256 watches. A watch ends if a 129th unread change arrives. Releasing the watch or restarting the host ends its subscription. Closing one watch leaves independent holders active.

A test worker may use its own authenticated session for `hold_group` and `watch_group`. Only a live session with Admin at the workspace that manages the group can edit it. A worker cannot use a person's ownership or group membership, or delete a group through a workspace. Recheck the picker before offering a new member.

`GroupUpdate.rows` retains the same immutable object for an unchanged person, source and name. `rebuilt` counts newly allocated named rows. `state.members` still supplies value copies for building the sheet. `GroupNotice.workspace_reads` counts distinct workspaces consulted per role evaluation, including ancestors. The directory also reads and validates a Chord snapshot on each poll.

### Synchronize a roster

Run `v -cc gcc run examples/vroom/roster` on Linux. The [example](../../examples/vroom/roster/main.v) creates a synthetic reviewer and a group, grants Viewer through Share, crashes the host and reconnects the roster. No identity provider credentials are required.

1. A trusted test plugin calls `store.connect_roster(scope, ctx)` with a plugin, provider and deployment scope. Reconnecting supersedes the old handle.
2. Call `sync_people(members, exclude, ctx)` with the complete enrollment list. An empty `exclude` keeps all valid subjects. The same provider can reuse a person across scopes. Use `scope.group_id(subject)` for a group’s stable ID.
3. Call `sync_groups(groups, ctx)` with a trusted snapshot. This replaces that source’s memberships, retires missing groups and can reactivate saved grants. Call `verify(ctx)` after synchronization to offer groups in `store.share_groups` and allow new grants. The picker requires workspace Admin.
4. Call `disconnect(ctx)` to suspend that source. Restart also drops external memberships. Both preserve local memberships, the saved groups and their grant rows. An owner may edit an existing grant while the source is offline. Promoting a None row counts as a new grant.

The fixture accepts up to 128 connected sources. Each snapshot is limited to 256 people or groups. The directory permits 256 synchronized memberships across all connected sources so it can suspend them in one write on restart. The directory write limit also applies. See [measurements and coverage](quality.md#group-management-and-roster-recovery).

## Test delegated requests

Use a [held workspace](../../hashish/testing/requests.v) to ask a question as the current person. The role must reach Participant at the workspace. A caller supplies the type, input, reason, optional recipients, lifetime in milliseconds and retry key. The host derives the workspace and author. A viewer, worker or trusted server cannot act as the signed person.

Run the [two-person release review](../../examples/vroom/requests/main.v) with `v -cc gcc run examples/vroom/requests`. Ada asks Bo to review the release. Bo chooses Later. The example restarts the fixture after a crash and verifies the outcome and session revocation.

These fixture tokens are synthetic and local to one server instance. A restart requires a fresh sign-in. The [native tests](../../hashish/testing/requests_test.v) include concurrent retries, a crash between sessions, role changes under the writer and recovery of a pending ballot.

- `request_inbox` accepts `count`, `revision`, `page` and `actionablePage`. Pages are newest first. Pass `{"closed":false,"limit":10}` to `page`. Supply the returned `next` as `after`. Actionable pages omit `closed`. Compare revision values for changes in that person's visible rows.
- `HeldRequest.call` accepts `rights`, `read`, `answer`, `decline` or `withdraw`. Only the asker can withdraw. A saved handle rechecks the current authorization. A later promotion cannot add a member to an earlier request.
- `raise_as_server` is a separate trusted test API. It takes a workspace and a person, plugin or agent source. A server acting for an agent cannot supply worker delivery metadata. Keys are scoped by workspace, type and source. A retry reads the original outcome even after closure.
- Set `PeopleConfig.request_forms` to register declarations by qualified name at startup. For live changes, see [Versioned request forms](#versioned-request-forms). A host-supplied custom decision receives a JSON tally and may return an empty string to wait. It must be deterministic and cannot reenter the directory. Expiry gives it one final turn.
- `resolve_request(rule, tally)!` applies the [four built-in rules](../../hashish/testing/request_rules.v) without opening a server. A pending decision is JSON `null`. A resolved majority can carry `{"value":null}` when nobody can win. A winning null vote also carries a count.

The [pinned comparison and measurements](quality.md#signed-requests-and-recovery) describe the fixture boundaries and reproducible checks.

### Versioned request forms

A trusted V plugin can publish a set of short names through [`serve_request_types`](../../hashish/testing/request_registry.v). A complete call replaces that plugin's active set. Removing a type keeps its last accepted version in Chord. The return value lists names rejected as incompatible. A malformed proposal rejects the entire call.

```v
poll := testing.RequestForm{
	shape:         .declared
	input_schema:  '{"type":"object","properties":{"question":{"type":"string"}},"required":["question"],"additionalProperties":false}'
	answer_schema: '{"type":"object","properties":{"vote":{"type":"boolean"}},"required":["vote"],"additionalProperties":false}'
	rule:          '{"kind":"majority","field":"vote"}'
	tally:         'when-closed'
}
refused := store.serve_request_types('release.review', {'poll': poll}, ctx)!
assert refused.len == 0
active := store.registered_request('release.review.poll', ctx)!
assert active.input_at('{"question":"Ship?"}', 1)! == '{"question":"Ship?"}'
```

Use `define_request` for a standalone declaration. The [schema compiler](../../hashish/internal/durable/request_schema.v) accepts the durable document vocabulary and ordered string literal unions. It rejects unsupported keywords. The request fixtures use the Participant threshold and static rule tags. A custom rule on a declared form needs a result schema. The original acknowledgement and boolean ballot shortcuts still work.

For an upgrade, increase `version` and supply `RequestMigration`. Its input and answer callbacks receive JSON and the version of that value. Its majority field callback maps a stored field to the current vote field. The [executable example](../../hashish/testing/request_inbox_test.v) shows old and new responses settling one vote. Callbacks run inside a directory operation and must be pure. The registry persists the accepted fingerprint and a local digest, never the callbacks. Each new host needs a compatible declaration before it can interpret a stored request.

`always`, `after-answer` and `when-closed` control when eligible people see individual responses. The policy stays with the request across upgrades. An ordinary voter sees their own answer even while the full tally is hidden. A person who asked can see the tally. An observer who did not ask receives only the public outcome. The [inbox comparison](quality.md#request-forms-and-inbox) covers link revocation, schema incompatibility and the saved result of a closed request.

### Test worker session requests

Bind an authenticated worker to its own session. Use a new invocation number for each new call. Retrying the same invocation in the same conversation with the same tool call returns its original receipt, even after settlement.

```v
worker := h.hold_session_requests(worker_header, session, ctx)!
receipt := worker.call('raise', '{"type":"pi.things.question","input":{"question":"Proceed?"},"why":"Review the release","origin":{"conversation":"2","toolCall":"call_1"},"invocation":"11"}', ctx)!
open := worker.call('page', '{"closed":false,"limit":10}', ctx)!
```

- The [session handle](../../hashish/testing/session_requests.v) also accepts `read` and `withdraw` with an object containing only `request`. A worker can read status and dates for its own session. The response omits recipients, replies and the reason.
- A custom `RequestForm` needs `worker_raise: true`. Set `raised_by` to `people` or `agents` to restrict the source. Leave it empty for either. Setting `notice: false` wakes the task identified by the invocation when the request settles. Ordinary raises require Participant access at both the asking session and the target.
- From a trusted server, call `store.run_request_bridge(route, ctx)!` until cancellation. The route takes a session ID, a JSON payload and a cancellation context. Return `{"kind":"delivered","entry":"entry-id"}` or `{"kind":"gone"}`. A route must respect cancellation. Deduplicate repeated submissions by kind and request ID, including the conversation for cards, notices and wakes. External success can precede a crash that prevents the acknowledgment from committing.
- For one attempt at a time, read `store.pending_request_deliveries(ctx)!` and pass a reference to `store.deliver_request(job, route, ctx)!`. A false result means no final acknowledgment committed. Read pending work again before retrying. Keep these calls inside the trusted server. The [replay and recovery tests](quality.md#worker-session-requests) use synthetic conversations.

### Test elevation requests

A worker can request Admin access at its own live session or a workspace above it. Give a reason of 1 to 500 characters and omit `to`. In this example the parent is `pi`. An addressed Admin can approve the request at that workspace or narrow the grant to a workspace on the path to the session. The responder needs Share at both places when the change commits.

```v
worker := h.hold_session_requests(worker_header, session, ctx)!
receipt := worker.call('raise', '{"type":"pi.things.elevation","workspace":"pi","input":{},"why":"Install release tools","origin":{"conversation":"2","toolCall":"call_1"},"invocation":"1"}', ctx)!
```

Use the `request` ID from the receipt with `h.hold_request(admin_header, request, ctx)!`. Call `answer` with `{"answer":{"workspace":"pi","until":0}}` or `decline` with `{}`. Use a future Unix timestamp in milliseconds for a time limit. Zero keeps the grant until revocation. New invocations for the same session and workspace join the open request. Retrying an old invocation returns its own receipt. A renewal hides the previous workspace from anyone who has lost Share there.

The trusted delivery route must also handle `{"kind":"main"}` for an end notice. Return `{"kind":"main","conversation":"19"}` with the session's actual main conversation or `{"kind":"gone"}` when the destination has disappeared. The test host saves the chosen conversation before placing the notice. Deduplicate by notice ID on retry. The [elevation replay](quality.md#elevation-requests) tests delivery failures and restart.

### Test Make requests

Use Make when a worker needs a person to choose and create an item. Give the worker Participant access at its session and the target workspace. This example uses `pi` as the target and an Editor as the respondent.

```v
store := h.things_store(ctx)!
store.bind_make_kinds([testing.MakeKind{
    name: 'test.request-thing.basic'
    at_least: 'editor'
}], [], ctx)!
worker := h.hold_session_requests(worker_header, session, ctx)!
receipt := worker.call('raise', '{"type":"pi.things.thing","workspace":"pi","input":{"kind":"test.request-thing.basic","prefill":{"name":"Lab"}},"why":"Create the project board","origin":{"conversation":"2","toolCall":"call_make"},"invocation":"1"}', ctx)!
```

Read `request` from the receipt. Get the recipient handle with `h.hold_request(editor_header, request, ctx)!`. Pass `{"answer":{"kind":"test.request-thing.basic","name":"Lab","input":{}}}` to `answer`, or pass `{}` to `decline`. Only a worker can raise this built-in form. An exact retry returns the current receipt without creating another item.

- The trusted host replaces the whole [catalog](../../hashish/testing/make_catalog.v) on each call to `bind_make_kinds`. Register implementations with `implements_name`, `version` and `fingerprint`. Use `MakeInterface.versions` to specify known versions and identities. A same-version conflict prevents selection. An interface accepts only a suggested name. A concrete kind can also suggest a subset of its `input_schema` fields. Suggestions are stored in the request. Keep secrets out of them.
- The [writer](../../hashish/testing/request_thing.v) freezes the target category and recipients when the request is raised. At commit it checks the chosen kind, current permission, registration, restore state and deadline. The first successful answer creates the item, gives its maker Admin, records the result ID and queues any `made` notification in one revision. The reply records the name and kind. Only the preparation hook receives the submitted creation input.
- Pair `making` with `deleted` when preparation may allocate resources. The [cleanup journal](../../hashish/testing/make_recovery.v) records the item ID and kind before the hook starts. After a restart, register the trusted hooks again. For each ID in `store.pending_make_cleanup(ctx)!`, call `store.retry_make_cleanup(id, ctx)!`. Use `store.made_pending(ctx)!` and `store.deliver_made(id, hook, ctx)!` for committed items. Both hooks must tolerate repeats for the same ID. A cleanup may run even if preparation stopped before allocating resources.

The [Make replay](quality.md#make-requests) covers interruption, registration changes, concurrent answers and loss of permission.

## Test workspace invitations

Run `v -cc gcc run examples/vroom/invitations` on Linux. The [example](../../examples/vroom/invitations/main.v) uses synthetic accounts. Sam starts with Editor access to Inventory, accepts a one-use Viewer invitation to Billing, and keeps the Inventory grant when the owner withdraws Billing access after a restart. No message leaves the test process.

```v
ticket := store.invite(admin, 'billing', testing.InviteOffer{
    role: 'viewer'
    note: 'Release reviewer'
}, ctx)!
fragment := ticket.url.all_after('#')
response := store.join_invite(user, fragment, ctx)!
store.revoke_invite(admin, 'billing', ticket.invite, true, ctx)!
```

Use the signed-in methods for user actions. `admin` and `user` are test Authorization headers. `invite` checks Admin at the workspace. An optional `group` also requires management rights and a valid placement in the workspace tree. `join_invite` binds the grant to the authenticated person. It preserves an equal or higher existing role. The provider route keeps the secret after the fragment marker. Never include the URL, fragment, key or sign-in in logs or telemetry.

A link defaults to one use and expires after seven days. Set `uses` to a positive count or set `unlimited` to true. `expires` is a duration in milliseconds. A new link sweeps at most 100 expired, unused links, oldest first. Used links remain available for revocation. `revoke_invite` with `false` ends the link and leaves its grants. With `true` it also retracts the rows written by the link and retires a newcomer whose account has no other support. Other users and unrelated grants survive.

### Exercise the sign-in provider

Only trusted test setup can use `store.call` with `createInvite`, `inviteLink`, `redeemInvite`, `spendInvite` and `revokeInvite`. The setup API can name identities. Keep it out of model, plugin worker and browser input.

- For a newcomer, check `redeemInvite` with just `link`. An `asks` result leaves the directory unchanged. Only one-use links suggest the optional note.
- Submit `link` and `name`. A `made` result contains the new person, workspace and path. A one-use link remembers that person across interrupted sign-in attempts. Accept only the completion that wins `spendInvite` with that link and person. Discard a losing sign-in.
- A refusal changes no grants. Removing a group removes invitations that would join it. Trusted `deleteEverythingFrom` cleans up a named Thing or plugin source and its dependent permissions. It cannot target manual, person or agent sources.

### Test board access and recovery

Run `v -cc gcc run examples/vroom/item-access`. The [example](../../examples/vroom/item-access/main.v) creates a release plan in Billing. An owner shares the plan from a child workspace after reloading the directory. Sam gets Viewer access to the plan alone.

```text
Billing   | Sam can view the release plan only.
Archive   | The plan is unavailable.
Revoke    | Plan access removed. Inventory Editor access retained.
```

Use `host.hold_workspace(header, workspace, ctx)!` to hold a signed person's reference. It binds the session and the workspace. Calls reacquire the current test directory and recheck permissions. After `host.reload_people(ctx)!`, obtain a fresh `host.things_store(ctx)!` for raw store calls. A restart also invalidates the old session.

- `store.role_on(header, workspace, thing, ctx)!` resolves the item at home or through a descendant. The descendant must give the caller some access. Its contribution stops at Participant. A higher home role survives. An effective None on the item blocks access through a descendant. The pure resolver retains only the home side's plugin roles.
- Use `held.set_role(person, role, item, ctx)!` for a person offered by Share. An empty item applies the grant to the workspace. To invite to a single board, supply its ID as `InviteOffer.target`. The person sharing or copying needs Admin at the workspace and on that item. Redemption opens its home path.
- A worker token can only revoke a link in a workspace where its session agents have Admin. It cannot remove a person still signing in or remove people from a link whose target it cannot see. The fixture gets the session from the authenticated worker. `store.remove_person` requires an owner and a locally managed non-owner. Removal clears that person's enrollments in all scopes.
- Trusted setup can `make`, `rename`, `move` or `remove` a `test.board`, and use `setDefaults` or `setSwitch` for inherited visibility. Read `thing`, `placeOf`, `placesIn`, `madeBy` and `switchesIn` from the test store. An item hidden or moved out of reach makes a link answer `gone`. It can work again if the item returns. Removal deletes its targeted links.
- `setArchived` marks a branch in one revision. Restore through the nearest live ancestor. Restoring a nested workspace reopens its path and the part of its subtree taken by that archive. Separate archives remain closed. Visiting a valid unspent link into an archived workspace clears it. A spent link remains available for later revocation. `removeWorkspace` permanently retires the configured subtree across restarts. An oversized cut fails atomically.

The supplied adapter supports two test workspace kinds, one synthetic board kind and a bounded Chord commit. It does not run Pi's background deletion jobs or lifecycle hooks for arbitrary kinds. See [the reference comparisons and timings](quality.md#item-roles-and-recovery).

### Keep invitation secrets outside Chord

The directory saves a verifier and the invitation metadata. Without a key loader a link can be shared at creation only. To enable a later authorized `invite_link` copy, supply `PeopleConfig.invite_key` from the host’s system keystore. Return a fresh 32-byte buffer each time. The fixture clears the returned buffer after use. See the [isolated native vault test](../../test/integration/vault_host/invite.v).

The copy operation rechecks permissions after loading the key. A missing or changed key prevents copying. A previously issued link can still redeem against its verifier until it expires, is spent or is revoked. To withdraw access, revoke the invitation. These are private test-server APIs. Live delivery and delegated agent identities are outside this example.

## Bind records to a Thing

The [Billing example](../../examples/vroom/thing-recovery/main.v) interrupts a deletion, reopens the server and finishes the pending review when its plugin registers. Run `v -cc gcc run examples/vroom/thing-recovery` from the repository root.

Use `store := jobs.records()!` on an approved test server to set up an ordinary Thing. Use synthetic association IDs only. The field `token` identifies a reservation in the test database. Keep credentials in the system keystore.

```v
record := testing.ThingRecord{
    owner: 'billing.review'
    thing: 'release-42'
    token: 'review-42'
}
store.set_phase(record.thing, .live)!
assert store.reserve(record)! == 'reserved'
assert store.pending(record.owner)! == [record]
assert store.commit(record)! == 'committed'
assert store.is_bound(record)!
```

A live ordinary Thing or one currently being made can accept a reservation. Workspaces, missing Things and archived rows cannot. Two reservations for the same token collide. A mismatched owner, Thing or token cannot commit, cancel or remove another binding. Use `write := store.stage_commit(record)!` and `write.publish()!` to exercise a race with undo. A changed record snapshot, a new make or a reloaded store rejects the old promotion.

The [private Chord store](../../hashish/testing/thing_records.v) keeps live and archived rows, pending reservations and committed bindings across restarts. The making flag is local to the running store. Use `store.pending(owner)!` for the first recoverable reservation and `store.cancel_pending(record)!` to release it. Only committed rows appear in `store.of_thing(owner, thing)!`. Use `store.remove(record)!` after cleanup.

Retirement reads owners in name order from both pending and committed rows. It checks again after the kind's deletion hook and on each repeated attempt. A plugin with several rows runs once per pass. The fixture supplies the phase changes and the decision to enqueue retirement. It does not implement the full Things creation or permissions service.

## Track calls during cleanup

One [call tracker](../../hashish/testing/thing_calls.v) belongs to each test server that enables `pi.things`. Wrap a trusted plugin operation in `calls.run`. While it runs, the server tracks both the Thing ID and its workspace ID, counting a shared ID only once. Returning an error releases both counts. Reloading a plugin or its job store keeps this activity. A fresh server starts empty.

```v
calls := host.thing_calls()!
reply := calls.run('roadmap-42', 'product', fn () !string {
    return 'written'
})!
assert reply == 'written'
calls.until_quiet('roadmap-42', ctx, fn () ! {
    // Perform the idempotent cleanup here.
})!
```

A cleanup can overlap a call that was already running or one that starts and finishes before cleanup returns. In either case the tracker waits for the last writer, then repeats the cleanup. A retirement watches the entire sequence from the kind's hook through the last record owner. While one retirement waits, `jobs.step()!` can serve another target. These repeats increment `pi.things.cleanup-reruns` with recording enabled. They do not increase the failure count or consume the retry delay.

For a manual check, take `watch := calls.watch(id)!`, then `sample := watch.mark()!`. Use `watch.quiet_since(sample)!` to detect overlap and `watch.idle(ctx)!` to wait until all current writers finish. Always call `watch.release()` when done. Cancellation ends the wait while the active call stays counted. The tracker only sees wrapped calls.

## Recover workspace removal

A signed-in user can remove a child through `stage_removal(child, ctx)!.commit(ctx)!`. The host checks the parent and current access at commit time. A successful cut revokes the entire branch. A held page loses access immediately, including while descendant rows await cleanup.

Bind `workspace_gone` on a `MakeKind` or `PendingWorkspace` to observe each removed workspace. A workspace maker can also define its own `WorkspaceSetup.deleted` hook. Both receive the workspace ID and a cancellable context. Set `workspace_owner` to the approved plugin that supplies the callback. The default is the host's `pi.things` fixture. Only trusted local code can bind these hooks.

The first cleanup registration starts a background worker by default. For repeatable recovery tests set `PeopleConfig{ workspace_jobs: true }` before creating the host. This records every cut and holds execution until the test drives it. Rebind the declarations after a reload or restart before resuming. Use the same declaration value to model unchanged code.

```v
jobs := things.workspace_jobs()!
things.cut_workspace(team, ctx)!
assert jobs.runs(ctx)!.remove == 1
for jobs.step(ctx)! {}
pending := jobs.runs(ctx)!
assert pending.remove == 0 && pending.gone == 0 && pending.retire == 0
```

- `step` takes one ready job through a leaf commit, a notification or a retirement. A false result means nothing was ready. Check `runs` for delayed or blocked work. `step_before_clear` accepts a local checkpoint for injecting a failure or process interruption after the claim.
- `start(ctx)!` runs up to four claims concurrently and is safe to call again. The store cancels its worker on close. A new store must bind its plugins again. Start the worker explicitly when the restored registry is intentionally empty.
- `reports()!` drains up to 256 diagnostics with job name, ID and attempt count. A failed hook retries after one second, doubling to a minute. Tests can control time with `PeopleConfig.now` and `step`.
- Use idempotent hooks. A broadcast resolves each current registration in name order. One failure allows the remaining hooks to run and retries the entire group. A kind uninstalled before its turn is skipped. Retirement waits for the removed workspace's own maker. Wrap concurrent methods in `host.thing_calls()!.run(...)` so cleanup can repeat after an overlapping write.
- Five interrupted sweeps wait for the next process. Five interrupted notifications wait for changed hook contributions or the next process. An unchanged declaration inside a fresh table keeps the gate closed. A successful gate transition survives a same-process store reload.

Without registered cleanup or a held job fixture, ordinary removal stays synchronous. The existing staged-cut fixture can still inspect its detached rows. Its batch cleanup skips all rows reserved by durable sweeps. The [tests](../../hashish/testing/workspace_removal_test.v) exercise both delivery modes and the [quality record](quality.md#workspace-removal-and-recovery) gives the limits.

## Recover cleanup for removed people

A people directory stores one private batch of removed IDs in the same Chord commit that removes the accounts. Access is revoked immediately. The test host waits for an approved plugin to handle the batch. It records a host ID during delivery and a fingerprint of contributing steps when a batch pauses. A directory reload alone cannot count as a process crash or release a paused batch. Recovery can repeat an earlier successful step, so use idempotent cleanup keyed by person ID.

On a test server with `people_plugin` and a trusted plugin named `demo.accounts`, use the host handle to bind its cleanup.

```v
jobs := things.removed_jobs()!
cleanup := testing.removed_step('sessions', fn (people []string, ctx context.Context) ! {
    assert people.len > 0
})!
jobs.reload('demo.accounts', 0, [cleanup])!
for jobs.step(ctx)! {}
```

- Each `step` selects at most one batch. It calls the current contributors in plugin and type order with a copy of the IDs. A missing contributor is skipped. An empty registry keeps work pending. `runs(ctx)!` includes delayed and interrupted jobs.
- Use the revision returned by `reload` for the next update. Passing an empty list withdraws that plugin. Keep the same step value to simulate unchanged code. Use a new step for a replacement.
- A failed callback schedules another attempt from the beginning. `advance(milliseconds)!` moves the manual clock. `reports()!` drains bounded reports containing the job ID, code and count. Plugin error messages stay private.
- Call `reload_store(ctx)!` to invalidate any outstanding attempt. For process loss use `host.crash()!` and `host.restart()!`, then reopen the store and register the hooks again. After five consecutive interruptions, the host pauses the job until a contribution changes or a fresh host takes over.

See [results and replay instructions](quality.md#removed-people-and-plugin-cleanup).

## Bind secrets to product items

Declare both `pi.things` and `pi.secrets` in an isolated test server. Use a disposable OS keychain for this opt-in integration. Grant `recover` to the trusted fixture on startup. A new server instance needs its own host and cleanup registration. Old callers lose authority when the instance closes.

```v
jobs := server.thing_jobs()!
store := jobs.records()!
vault := server.thing_secrets(policy)!
vault.initialize()!
cleanup := testing.secret_cleanup(vault)
jobs.reload('pi.secrets', 0, fn [cleanup] () ![]testing.ThingHook {
    return [cleanup]
})!
store.set_phase('deployment', .making)!
token := vault.put('deployment', [u8(7)])!
store.set_phase('deployment', .live)!
vault.remove('deployment', token)!
```

The record store reserves an opaque token for the exact item and owner. The promotion checks the original make, store generation and revision. A workspace or an archived target cannot reserve a new value. The durable retirement job invokes the kind's deletion callback first, discovers record owners and waits for their cleanup hooks. To simulate a failed creation, move the item to `.absent` and run its retirement job. Reopen the server and rebind hooks to check recovery.

`thing_secrets` reconciles unfinished records before returning. It drops abandoned rows, keeps confirmed commits and withholds access while the record service cannot resolve a lost reply. Only synthetic service identity and record metadata live in the test store. The [integration fixture](../../test/integration/vault_host/things.v) uses native custody and removes its test key. See [scope and evidence](quality.md#secrets-and-vault-rotation).

## Recover a Things retirement

When a test removes a Thing, its kind can have a deletion hook and other plugins can own records that need cleanup. On a test server with `pi.things`, the [retirement queue](../../hashish/testing/thing_jobs.v) stores those jobs in the private SQLite directory. Supply the kind and the record owners as compiled plugins on that server. The queue discovers owners with [saved records](#bind-records-to-a-thing). Test code can also name additional owners explicitly.

```v
jobs := host.thing_jobs()!
card := testing.thing_hook('card', fn (task testing.ThingTask) ! {
    println('Remove card ${task.thing}')
})!
notes := testing.thing_cleanup(fn (task testing.ThingTask) ! {
    println('Remove notes for ${task.thing}')
})
jobs.reload('demo.kind', 0, fn [card] () ![]testing.ThingHook { return [card] })!
jobs.reload('demo.notes', 0, fn [notes] () ![]testing.ThingHook { return [notes] })!
jobs.retire('demo.kind', 'card', 'roadmap-42', owners: ['demo.notes'])!
for jobs.step()! {}
assert jobs.runs()! == 0
```

Each call to `step` processes saved outcomes and invokes at most one hook. A false return means no job is ready. Check `runs` for work still waiting. Repeated requests for the same Thing return its existing run ID until finish. A missing hook waits for its owner. A failure restarts deletion and cleanup in order. Advance the fixture clock with `jobs.advance(1000)!` for the first retry. The delay doubles up to one minute. Keep hooks idempotent because a crash can interrupt a call after a side effect.

Use `host.crash()!` to leave in-flight reservations on disk and `next := host.restart()!` to recover the private tree. Sign in again and register hooks on the new host. After the fifth interrupted attempt, the [durable store](../../hashish/internal/durable/job_chain.v) atomically transfers the key to a fresh run. The new run waits for a change to the kind or one of its record owners in that process. Republishing the same hook value, reloading an unrelated plugin or returning a rejected edit leaves it waiting. `jobs.reload_store()!` reopens the store under the current host, keeping the registrations. Once the changed code passes the gate, that decision survives a store reload. Old callbacks cannot settle a new invocation.

The [reference replay](../../hashish/testing/thing_jobs_test.v) uses an explicit list of at most 32 additional owners. The host accepts up to 64 plugins and 64 queued targets. It simulates crash timing with test hosts. A [separate test](../../hashish/internal/durable/job_host_test.v) exits real writer processes. Read interruption and retry codes with `jobs.reports()!`. These reports omit raw callback errors and retain up to 256 events before draining. Enable `recording` to count deletion attempts with `host.count('pi.things.retire.attempts')!`.

## Make a test workspace

Use `places := testing.test_places('billing')!` for one synthetic agent session. Add `places.plugin()` and `testing.test_model_provider()` to the test server and select `pi.test-places` in the harness. For the private example, grant Admin with `places.set_role('billing', 'admin')!`. The worker’s `make` tool accepts a parent ID, a name of 1 to 200 characters and an optional privacy flag.

```json
{"workspace":"billing","name":"Release review","private":true}
```

The response contains just the workspace ID. Inspect `places.created()` in the test to check the parent, name and privacy setting. Editor or Admin can create a shared child. A private child requires Admin on the parent. Give the agent an explicit role on a child before creating a workspace under it. A repeated receipt with the same arguments reuses the ID while access holds. A changed request or withdrawn grant fails. The [test directory](../../hashish/testing/places_fixture.v) holds up to 512 workspaces in memory and survives a worker restart within the same test. It is separate from the product catalog and real user grants.

## Follow agent settings and grants

Use `HarnessOptions{follow_agent: true}` to start a worker that waits for a server snapshot. The [executable example](../../hashish/testing/agent_test.v) ties the `check` tool to the `use` grant on a held thing. Only the server that opened this harness can call `publish_agent(h, expected, frame)` or `end_agent(h, expected)`. Start at version zero and keep the version each write returns. A stale version changes nothing.

A frame carries synthetic model and location labels, per-conversation choices, archived keys and held references. The last row for a conversation wins. An archive marker also applies to a conversation with no row. The fixture accepts the faux model for execution. An omitted tool list allows the selected tools. An empty list hides them all. A tool requiring a grant must also have that grant on the current reference. Inspect the last model request with `offered_tools()`.

Use `held(thing, predicate, wait)` with a named [case wait](#wait-for-a-worker-or-page). The predicate gets a detached record. A concrete kind takes precedence over an interface reference. An intervening update discards an old predicate result. Restart, denial, close and cancellation interrupt the old subscription. A denied worker keeps its last known settings marked ended. Publish a restored frame and restart to resume pending work.

The [source comparison](../../scripts/vroom-agent-follow-conformance.mjs) executes Pi's publication and denial callbacks, conversation folding and hold selection with synthetic labels. These fixtures do not open locations or connect to model providers.

### Set a session location and model

Use `HarnessOptions.location` for an already placed location on a server without machine adapters. A session without a location reports `none`. This option checks the spelling of the path without opening it. It accepts POSIX, Windows drive and Windows share roots on every OS. Machine IDs use the fixture's label rules. The folder limit is 4,096 UTF-8 bytes.

```v
h := testing.test_harness(server, testing.HarnessOptions{
    follow_agent: true
    location: testing.SessionLocation{ machine: 'desk', folder: '/workspace/Billing' }
})!
defer { h.close() or {} }
v1 := server.publish_agent(h, 0, testing.AgentFrame{ main: '1', model: 'faux-1' })!
started := h.session_defaults()!
v2 := server.agent_location(h, v1, none)!
v3 := server.agent_model(h, v2, started.model)!
assert v3 == 3
```

`session_defaults()` returns the main conversation, test provider, model, thinking level, structured location and end state. The structured location is separate from the synthetic labels in `AgentFrame`. With `follow_agent` off, the fixture starts with conversation `1` and `faux-1` with thinking off. With it on, read the settings after the first server snapshot.

A partial edit must use the owning server and current version. It preserves other conversations and grants. The test provider accepts settings for `faux-1` with thinking off or `faux-thinking` with a known thinking level. The scripted worker executes `faux-1` only. An unsupported effective model blocks a request. The [tests](../../hashish/testing/session_defaults_test.v) check that restoring the original choice resumes requests and that an ended worker cannot be reactivated by an edit.

### Follow the session’s providers

Use `testing.Options.providers` to attach a `SessionProviders` source when creating a test server. Supply a function from the host’s worker actor to a fresh list of `SessionProvider` entries. Each entry names a `ProviderDeployment`, hierarchy depth, optional account label, provider name and availability. The source, access and grant callbacks are data lookups. Keep them independent of the harness because Durable checks them during dispatch. Change the grant revision on every withdrawal, regrant or route change.

The [catalog](../../hashish/testing/session_providers.v) reads the deployment’s Chord `ProviderRows` at inspection, submission, dispatch and publication. Missing first rows keep the list incomplete. Previously listed accounts with the same grant remain visible while a new account loads. Missing access and failed feeds disappear immediately. An empty list can still identify a healthy account. Accounts sort by descending depth, then ID. A supplied account label takes precedence over the provider name.

Use `h.session_models()!` from the trusted test or `server.read_session_models(h, bearer)!` for an authenticated reader. Only the worker belonging to that session is admitted automatically. The optional `access` callback lets another reader see the public rows. Recheck membership after reading. No account handle or credential is returned.

The scripted chat worker requires the `model` account to offer `faux-1`. Other accounts can offer the same ID without becoming substitutes. A lost offer blocks a queued step. Inspection and restart remain available. A changed grant during execution prevents publication. The [native tests](../../hashish/testing/session_providers_test.v) cover those changes and parallel tools. See [results](quality.md#live-session-providers). This adapter checks current values on demand. It does not push updates into a production page or open a live model account.

### Start on a selected machine

Configure `testing.Options.machines` with a `SessionMachines` value on the test server. Bind `answer` to the parent’s current grant and `place` to a trusted connector. The connector receives a synthetic actor, parent, machine ID, session ID and typed path or scratch request. It never receives the bearer token. Use `testing.SessionMount.place` for a serialized local test mount. Bind the root and machine in the host and return a positive generation from `permit` while access is valid.

```v
bearer := 'Bearer ' + server.token('person', 'ann')!
h := testing.test_harness(server, testing.HarnessOptions{
    bearer: bearer
    start: testing.SessionChoice{kind: 'scratch', machine: 'box'}
})!
place := h.session_defaults()!.location or { return error('missing test location') }
assert place.machine == 'box'
h.close()!
```

- A person needs `use` and a worker needs `work`. The host alone can enable `server_code` for internal starts. These have no bearer or caller tick. A configured server rejects `HarnessOptions.location` to prevent a caller from bypassing placement.
- A `folder` choice must name a full path on the selected machine. A `scratch` choice creates or reuses the folder named by the session ID. Explicit choices fail if access or the connector is missing.
- Omit `start` to inherit a usable preset. A preset folder already has its machine spelling. Select `device` to skip the preset. A missing default or missing scratch connector can fall through to a device scratch folder, then to no location. A connection or directory error always stops creation.
- The harness rechecks the actor, grant generation and placement after worker setup. Failed publication closes the worker. A scratch folder survives a refused start, worker restart and session close. The test owner cleans up its mount.

The [native examples and tests](../../hashish/testing/session_start_test.v) exercise the local mount, typed paths, grant changes, directory replacement and retries. See the [comparison results](quality.md#session-starts). This selection applies at creation. Editing a location as metadata later does not grant file access.

## Update live page sources

Use `testing.stand_in_value(initial)!` to publish a JSON value. Call `watch` to get a subscription with an initial snapshot. Its callback receives subsequent replacements. Reordering an object's fields is silent. Call `detach()` on the subscription to stop delivery. Removing another listener during a callback takes effect on the next change.

For lists, use `testing.stand_in_rows('products', ['id'], ['name'], rows)!` with an array of JSON objects. The key breaks ties in the sort order. Duplicate keys and missing sort fields fail before publication. Call `set` with the next array as a JSON value. An unchanged row produces no edit.

1. Register `feed.object(grant)!` with the private test listener. The callback maps the signed-in actor to a positive grant number, or zero to deny. Use a new number after each permission change.
2. Open `mut view := feed.list(reader, 2)!` on a signed-in test client. Use zero to show all rows. Read `view.current()!`, then `view.more()!` to advance. Both recheck the grant. The boundary follows the sort position even if the last row on that page is deleted.
3. Close the view, client and listener before closing the feed. Register cleanup immediately after each successful acquisition. Use a single writer for each fixture.

The client already has access to the whole member. A smaller page changes the visible rows only. See the [working V fixture](../../hashish/testing/page_sources_test.v) and [pinned results](quality.md#live-page-sources).

## Record page navigation and plugin calls

Use one `testing.recorded_window(start, position)!` per case. Each `PageLocation` has a local path, a JSON state string and a same-document flag. Use `push_state(path, state)!` to discard forward history or `replace_state(path, state)!` to keep the current slot with a fresh ID. An empty path keeps the current address. Call `drain()` to inspect the ordered events since the previous read.

Queue an owner move with `traverse_to(key, info)!` and deliver it at an explicit `turn()!`. A person's `traverse(delta, pop_only)` cancels a pending move. Pass true for popstate-only notification. Closing with `end()` discards any pending traversal, including when a later turn runs. The V fixture accepts one pending owner move and uses the [browser driver's local path rules](../../hashish/testing/browser.v). It records navigation events without opening a real page.

Use `testing.stand_in_calls(answers)` to record a method name, contract and JSON snapshots of parameters and arguments. The callback receives a call and a context. Return an encoded JSON result, including the string `'null'` for an explicit null. An empty string means no answer. `answer` records before it invokes the callback. Use `record` and `respond` separately for calls handled in two stages. Keep each recorder on one thread.

The [pinned generator](../../scripts/vroom-page-stand-ins-conformance.mjs) exercises six method outcomes and 28 navigation steps. The [V tests](../../hashish/testing/page_stand_ins_test.v) compare 50 events, slot states, IDs, failures and call order. The [two history decisions](../../hashish/internal/contracts/page_testing.v) have 56 proved conditions.

## Test pointer capture and cancellation

Use one [recorded window](../../hashish/testing/page_window.v) per case. A listener name identifies one callback per event type and target. Returning true stops the event after that target's listeners. A failed callback returns its error to the test. In either case, the window releases the pointer after dispatching `pointerup` or `pointercancel`.

```v
mut page := testing.recorded_window([testing.PageLocation{ path: '/' }], 0)!
defer { page.end() }
dom := page.dom()
divider := dom.element()!
signal := testing.window_signal()
divider.listen('pointerdown', 'drag', testing.WindowOptions{ signal: signal }, fn [divider] (event testing.WindowEvent) !bool {
    divider.set_pointer_capture(event.pointer_id)
    return false
})!
divider.dispatch(testing.WindowEvent{ kind: 'pointerdown', pointer_id: 7, bubbles: true })!
assert divider.has_pointer_capture(7)
divider.dispatch(testing.WindowEvent{ kind: 'pointerup', pointer_id: 7, bubbles: true })!
assert !divider.has_pointer_capture(7)
signal.abort()
```

Callbacks run on the test loop. Use `dom.document()` and `dom.window()` to observe bubbling. Reusing a signal across windows is safe. Closing a page releases its registrations, sizes and pointer captures. Other windows retain their registrations until they close or the shared signal aborts. A window accepts up to 1,024 listeners with 1–128 byte names and event types.

To simulate an element's size, supply `dom.set_sizes([testing.ElementSize{ selector: '[data-wide]', width: 300 }])!` and pass the element's matching selectors to `divider.client_size(['[data-wide]'])`. The first matching rule determines both dimensions. Omitted sides default to zero. Use the [browser driver](#drive-signed-in-browser-sessions) for layout, hit testing, complex event paths and focus.

## Test a page in a workspace

Use `testing.page_world(cases, options, driver, ctx)!` with a native `pi.things` adapter. It starts a private test server, makes Team under the store’s root and signs a person into the browser. The default is Anna, an editor. Set `role` to `owner`, `guest`, `viewer`, `participant`, `editor` or `admin`. A guest must redeem a viewer invitation and receive a new identity. A refusal, a request for more information, an existing person or the owner’s ID stops setup. The V fixture checks the machine owner for every role, including ordinary members.

```v
world := testing.page_world(cases, testing.WorldOptions{
	server: testing.Options{ plugins: [things] }
	role: 'guest'
}, driver, ctx)!
defer { world.close() or {} }
world.record_frames()!
world.page.browser.record_attribute('data-probe-value')!
world.probe('settings', {})!
world.shows('#title')!
assert world.gone('#missing')!
```

The [server writes](../../hashish/testing/world_writes.v) are for trusted test setup. The browser driver receives only its own client. Use `world.writes.thing(name, kind, workspace)!` to create a record. An empty workspace defaults to Team. A new person or group gets editor access there. `role(party, role, workspace, thing)!` takes a party encoded as JSON. Use `'none'` for an explicit denial or an empty string to remove the override. An empty thing selects the workspace. `hide` turns off a thing’s switch. `rename` checks for a workspace first and refuses mismatched store results.

`probe` builds a local workspace path. Pass `{'w': 'child', 'q': 'release notes'}` to switch workspaces and add query text. Up to 32 parameters fit within a 4,096-byte path. Keys and workspace names are restricted identifiers. A parameter cannot replace the probe name. General browser navigation still requires a plain local path. `shows` and `gone` check presence by element ID.

The [browser fixture](../../test/integration/world-fixture.mjs) records up to 32 public `data-` attributes from the next document. Read `attribute_values(name)!` for distinct values including transient changes. `sent_frames()!` and `holds()!` report outgoing fixture messages in order. Each new document starts fresh. Read at most 256 items per snapshot within the browser’s 16 KiB response limit. Oversized, malformed and private results fail the observation. The [browser example](../../test/integration/browser_sessions/world.v) uses a disposable WebSocket intercepted by Playwright. A separate [frame gate](#hold-and-release-chord-frames) controls partial releases on native test links.

### Test workspace pages across browsers

Run the [workspace matrix](quality.md#workspace-page-tests) from the repository root after installing the integration dependencies and the desired Playwright browser. The `--world` command accepts `chromium`, `webkit` or `firefox`. It defaults to Chromium. A local Chromium executable can be specified with `CHROMIUM_PATH`. The other two engines use their Playwright installations.

The same editor and guest roles run independently on desktop and touch. The fixture records the trusted pointer event and confirms that all three operations attempted after sign-out are denied. The general browser and choice suites still require Chromium DevTools.

## Insert text at the caret

Use `testing.page_editor` for a text commit from a keyboard input method or dictation. Each insertion delivers the whole phrase. It sends no individual key events. Use the [browser driver](#drive-signed-in-browser-sessions) for a live page.

```v
mut doc := testing.page_editor({
	'message': testing.EditField{
		parts: [testing.EditPart{ text: 'ask now' }]
	}
})!
defer { doc.close() or {} }
doc.caret('message', testing.EditPoint{ node: 0, offset: 4 })!
accepted := doc.insert_text('message', '@Leo ')!
assert accepted
assert doc.parts('message')![0].text == 'ask @Leo now'
```

Call `select_range` with an ordered `EditSelection` to replace a selection. A text offset counts UTF-16 units. A point with `node: -1` counts child nodes. An inline element such as a mention chip is one child. It can be replaced as a whole. This helper supports a flat list of text and element children. Nested DOM layout, composition timing and microphone capture are outside its scope.

Each field may supply `prevent: fn (event testing.TextInputEvent) bool`. Returning true cancels the edit. Read `events(field)!` to see the cancelled `beforeinput` or the successful `beforeinput` and `input` pair. A missing caret, focus in another field, malformed UTF-8, a split surrogate pair or an oversized replacement fails without emitting an event. The document supports 64 named fields, each with 256 children, 64 KiB of text and 4,096 event slots. Each insert accepts up to 4,096 bytes.

## Exercise responsive page layouts

Create one `StandInMedia` per host. The [V implementation](../../hashish/testing/page_media.v) answers the subset of media queries that Pi's page test environment implements. Width is independent of touch capability. At 768 pixels the narrow layout switches off even on a touch device. `narrow_query()` returns the same query for every subscriber on this host.

```v
media := testing.stand_in_media(testing.Viewport{ width: 767, phone: true })!
defer { media.end() }
narrow := media.narrow_query()
assert narrow.matches()
narrow.listen('tile', fn (event testing.MediaChange) {
	println(event.matches)
})!
media.set_viewport(testing.Viewport{ width: 768, phone: true, dark: true })!
assert !narrow.matches()
assert media.match_media('(pointer: coarse) and (prefers-color-scheme: dark)')!.matches()
narrow.remove('tile')
```

- `match_media` accepts a UTF-8 query up to 2,048 bytes. Combine conditions with `and`. Width comparisons support pixels and rem units, with 16 pixels per rem. The stand-in also answers `min-width`, `max-width`, `pointer`, `hover` and `prefers-color-scheme`. Unsupported queries resolve to false.
- Deliver changes synchronously on the test's event loop. Each list keeps the first callback for a given key. A registered `on_change` hook runs before the listener snapshot. The host allows 256 active lists and 256 listeners per list.
- Call `end()` between pages. It drops the active listeners and their backing arrays. A new page can reuse an old query by subscribing again. [Replay tests](../../hashish/testing/page_media_test.v) check notification order, removal during delivery, separate hosts and the exact 48rem threshold. See the [measurements](quality.md#responsive-page-queries).

## Test search recovery and commands

Run these from the repository root with the [pinned Pi checkout](upstream.json), Node 24, the integration dependencies and `CHROMIUM_PATH` pointing to Chromium. Use a private temporary directory with SQLite FTS5 and ICU available. Only synthetic sessions enter the comparisons.

```sh
for suite in storage delivery panel; do
  node --disable-warning=ExperimentalWarning "scripts/vroom-search-$suite-conformance.mjs" /path/to/pi --check || exit 1
done
.tools/v/v -cc gcc hashish/internal/roomsearch/search_storage_test.v
HASHISH_SEARCH_DELIVERY_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomsearch/delivery_test.v
.tools/v/v -cc gcc hashish/internal/roomsearch/message_panel_test.v
.tools/v/v -cc gcc run examples/vroom/search-delivery
```

The [storage adapter](../../scripts/lib-pinned-search.mjs) runs Pi's database and server code with local grants and location data. The [worker fixture](../../scripts/vroom-search-delivery-conformance.mjs) invokes Pi's Indexer, Durable SessionImpl and memory storage. It uses real SQLite operations, the pinned Chord binary codec and a paired memory link to drop a committed reply. A host clock advances the retry test. The idle case uses a wall-clock timer. The model, workspace actions, operator of the worker lifetime and reload boundary are simulated.

The [Chromium fixture](../../test/integration/search-panel-frame.tsx) supplies a command shell, controls and local permissions for Pi's original hook, results and callback assertions. The [native V replay](../../hashish/internal/roomsearch/message_panel_test.v) checks selected observations and live SQLite tickets. Native tests simulate reconnect by discarding a committed receipt and attaching afresh. They simulate reload by abandoning an unpublished read before reopening the index. These checks do not certify a production plugin process, remote network, device screen reader or native rendering.

## Test conversation context tools

Use a trusted Pi checkout at the revision in [upstream.json](upstream.json). The comparison scripts take synthetic inputs. They need Node 24, the pinned [integration dependencies](../../test/integration/package-lock.json) and a Chromium executable in `CHROMIUM_PATH` for the page cases.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-context-tools-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-context-panel-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/internal/roomcontext/context_test.v
.tools/v/v -cc gcc hashish/internal/roomcontext/panel_test.v
.tools/v/v -cc gcc hashish/internal/roomcontext/recovery_test.v
.tools/v/v -cc gcc run examples/vroom/context-tools
```

The [context replay map](context-replays.md) links every pinned declaration to its callback and recorded inputs. The tools generator checks the declared order and detects gaps in the recorded ranges. It also runs the pinned [search deadline](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context/history-tools.ts#L159) against an injected clock and local Chord object. The [V recovery test](../../hashish/internal/roomcontext/recovery_test.v) checks the same reply, timeout and refusal categories using the [recorded cases](../../hashish/internal/roomcontext/testdata/pi-context-wait.json). These five probes are additional checks of Pi behavior. They do not add upstream test declarations.

The first comparison loads original Pi callbacks, the context worker, server settings methods, Chord schema constructors, Durable transaction code and a disposable SQLite index. It supplies the caller, model responses, plugin host, grants, compaction trigger and script environment. Only the pinned scripts run. Each V history replay loads the corresponding records into a private Chord store, closes it and then checks the complete text and structured reply. For the lagging index case, the V test supplies the empty result directly at the provider boundary. A missing worker has its own test.

The second comparison runs Pi’s settings components, dropdown decisions and page callbacks with an isolated browser shell. It uses a test dropdown primitive, watch values, grants and a simulated phone reload. The V tests compare the visible count, pending state, selection, errors, disabled switches and outgoing edits. They also exercise real local settings writes and reopen the saved count. These fixtures do not run a device screen reader.

## Exercise Session Info

The [V fixture](../../test/integration/session_pane/main.v) creates a private disposable Chord session. The [browser adapter](../../test/integration/session-info.mjs) drives the V form through intercepted navigations, with all network destinations blocked. It sends synthetic button commands over standard input. It also appends text that looks like markup and revokes Configure before delivery. A real host must authenticate the request and protect the form against cross-site requests.

With the pinned integration dependencies and Chromium installed, run these commands from the repository root. The integration test command also runs this fixture. To capture screenshots, add `--` and an existing output directory to the first command.

```sh
npm --prefix test/integration run test:session-info
.tools/v/v -cc gcc test hashish/internal/roomdebug
node scripts/vroom-session-info-conformance.mjs ../pi --check
```

The [upstream adapter](../../scripts/vroom-session-info-conformance.mjs) runs Pi's React callbacks with stand-ins. The native fixture renders its own HTML, including the selected entry, entirely in V. See [results and limits](quality.md#session-info).

## Mount a reviewed page plugin

Run the [checkout example](../../examples/vroom/page-plugins/main.v) with a local listener. It uses synthetic data and approved V callbacks. The page never chooses a file, compiler command or remote module.

```sh
.tools/v/v -cc gcc run examples/vroom/page-plugins
```

```text
Checkout | Release review opened.
Update   | The previous view stayed available. The owner reported one failure.
Recovery | The revised view opened. The failure cleared.
Access   | The view closed after revocation.
```

1. Start `testing.test_server`. Create a [report service](../../hashish/testing/page_plugins.v) with `host.page_plugins(owner)!` and register `pages.objects()` in the listener. The owner function receives the authenticated actor. Return a positive generation for an owner and zero otherwise. Change that number whenever membership changes, even after restoring access. Keep the callback read-only. It can run under the report lock.
2. Send the **whole** desired list to `pages.apply_web(builds, approved)!`. A successful build has a logical name and SHA-256 digest. A build failure has public diagnostic lines and an empty digest. The previous artifact stays only when the host approves that exact version again. Omit a name to remove it. The service checks for a concurrent publication before committing.
3. Create a [page](../../hashish/testing/page_mount.v) with `pages.mount(client, access, load)!` and defer `page.close()`. Use one root per sign-in and view. Give `access` the current product and registry policy. Return zero to withhold the component, or a positive generation specific to that grant. Resolve the exact script in a trusted registry inside `load`. Return a component with a plain-text view and a cleanup callback, or a public failure. Keep unrelated errors and secrets out of all display data.
4. Call `page.refresh()!` after each update. The returned frame contains escaped markup, load attempts, failures and whether reports were delivered. A failed replacement may retain a still-authorized previous component. A new grant requires a fresh instance. The test checks sign-in, grant and catalog state before returning the frame. Clear the displayed content on error. A closed root needs a new mount.

Reporting and rendering use separate permissions. An authorized reader can see a component without getting owner diagnostics. The `page_reporter()!` and `follow_plugins()!` handles are limited to current owners. Release each handle after use. The observer sends a revision only. The trusted host inspects details with `pages.failures()!`. A worker named `web` has a separate entry from the page. Restarting the server drops the previous diagnostic history and invalidates its handles.

### Report an error from a page

Install the People fixture and register `pages.objects()` in the server listener. Give the person a live directory row. The reporting method accepts synthetic error text only. Keep credentials in the system keystore and strip private application data before building any report.

```v
reporter := client.page_error_reporter()!
defer { reporter.release() or {} }
reporter.call(0, json2.Any({
    'page':    json2.Any('billing-review')
    'errors':  [json2.Any({
        'kind':       json2.Any('reported')
        'message':    'Review is unavailable'
        'frames':     []json2.Any{}
        'components': []json2.Any{}
        'count':      1
    })]
    'counts':  []json2.Any{}
    'dropped': 0
}))!
```

`page_error_reporter()` is write-only. Workers cannot bind it. Use `follow_page_errors()` for an owner-only revision signal. The trusted host can read `pages.page_errors()!` and `pages.page_error_revision()!`. Use the authorized runtime snapshot’s `pageErrors` field for the control plugin. Never forward the full snapshot as a public event.

Use `pages.map_page_errors(lookup)!` to register a local symbol lookup. Resolve an exact script URL and coordinates against trusted build metadata and return `testing.WebPosition` with the approved plugin and digest. Never fetch a URL supplied by the client. Unknown or outdated mappings produce a page-level error. A web publication during lookup invalidates the pending report. The [signed fixture](../../hashish/testing/page_diagnostics_test.v) exercises this race, role changes, duplicate counts and observer permissions.

For a browser fixture, call `page.collect_page_errors()!` to buffer early exceptions before signing in, or connect a signed person directly. The browser then sends validated exception events automatically. A driver can supply a render failure, a rejected promise, a hidden script error or a caught error directly.

```v
page.connect_page_errors(client)!
page.capture_page_error(testing.PageFault{
    kind:       'render'
    message:    'Review is unavailable'
    stack:      '    at open (https://demo.invalid/acme.js:41:22)'
    components: '    at Review (https://demo.invalid/acme.js:30:4)'
    object_id:  1
})!
```

Send the same positive `object_id` when multiple handlers see the same object. Leave it at zero for primitives. Use `forwarded: true` for a browser event that echoes an error you have already forwarded. Call `page.scripts_changed()!` after the page takes new scripts. Close the browser when the case ends. Closing discards pending reports and releases the handle. A disconnected browser cannot transfer pending errors to another sign-in. See the [scope and measurements](quality.md#signed-page-diagnostics).

### Exercise a component editor

Set `testing.WebComponent.controls` to a `testing.WebControls` with the same callbacks as the [product editor](plugins.md#collect-a-private-review). Read the handle from `page.refresh()!.forms[plugin]` and call `page.submit(handle, action, fields)!` with a string map. Refresh again to inspect the saved answer. A test page keeps answers in memory for its own sign-in and release. The product host persists answers in its private SQLite journal.

The [interaction tests](../../hashish/testing/page_actions_test.v) cover stale input, duplicate delivery, changed grants, catalog replacement during a callback and sign-out. The fixture refuses issued credentials in form fields and responses. Keep test data synthetic.

### Reproduce the page checks

Use a local Pi checkout containing the [pinned revision](comparisons.md), the project compiler and the browser dependencies in `test/integration`. Set `CHROMIUM_PATH` to a local Chromium executable when using a system browser.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-plugin-failures-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-page-plugins-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/testing/page_plugins_test.v
.tools/v/v -cc gcc hashish/testing/page_mount_test.v
.tools/v/v -cc gcc hashish/testing/page_actions_test.v
```

The comparison runs the original callbacks with local fixture services. Chromium loads the pinned Chord host and facets on the Pi side. On the V side the same pinned module supplies a load outcome to the test process. V manages publication, retries, teardown, authorization, rendering and reporting over local Chord. The example uses only compiled V callbacks. These checks cover the [page and report lifecycle](quality.md#page-plugins-and-failure-recovery). Production routing and the full Pi browser shell remain outside this fixture.

## Test a product page

Run these checks from the repository root using the project compiler and the dependencies in `test/integration`. Set `CHROMIUM_PATH` when using a local Chromium executable.

```sh
for suite in page_surface deployment_page product_page page_parts page_forms
do
  .tools/v/v -cc gcc -cflags -pipe "hashish/internal/roomplugins/${suite}_test.v"
done
npm --prefix test/integration run test:product-pages
.tools/v/v -cc gcc run examples/vroom/product-pages
```

The [engine test](../../hashish/internal/engine/product_pages_test.v) binds two products and a local test identity to the normal map handler. It rejects another product’s mount, rejects duplicates, keeps a component through a bad filter request and checks a mixed portfolio after one product loses room access. The [Chromium driver](../../test/integration/product-pages.mjs) starts the opt-in loopback server with a disposable catalog. It writes a Vroom and a message, checks the live count and disables the built-in summary. It then sends a failed release and a repair through a private driver directory outside the catalog. It checks that the owner receives the failure, the viewer retains the prior text and a revoked component disappears during a dialog without overwriting a draft.

The [product page](plugins.md#show-components-on-a-product) uses the launcher’s production broker, catalog, deployment, SQLite, map transport and browser. The test substitutes a local identity verifier and compiled release fixtures. It does not contact an identity provider or run remote web scripts. The [Pi page comparison](#reproduce-the-page-checks) is a separate, source-pinned fixture. These [measurements](quality.md#product-page-checks) count the two tests separately.

## Replay plugin rollouts

Set `PI` to the [pinned checkout](comparisons.md). Install the integration dependencies once. Use the pinned V compiler, Node 24 and GCC. The following commands run the 21 control rollout cases, check the [134-entry map](control-replays.md) and exercise both native releases.

```sh
npm ci --prefix test/integration --ignore-scripts --no-audit --no-fund
node --disable-warning=ExperimentalWarning scripts/vroom-deployment-conformance.mjs "$PI" --check
for suite in deployment_access deployment_bridge deployment_lifecycle deployment_page deployment_recovery deployment_workers control_report
do
  .tools/v/v -cc gcc -cflags -pipe "hashish/internal/roomplugins/${suite}_test.v"
done
mkdir -p bin
.tools/v/v -cc gcc -cflags -pipe -o bin/rollout-host test/integration/rollout_host
.tools/v/v -cc gcc -cflags -pipe -o bin/rollout-v1 test/integration/rollout_fixture
.tools/v/v -cc gcc -cflags -pipe -d next_plugin -o bin/rollout-v2 test/integration/rollout_fixture
node --test test/integration/plugin-rollout.mjs
```

Run all nine linked comparisons to refresh the behavioral evidence for the entire control plugin. The [test map](control-replays.md) associates every direct declaration with one array position. The map checker rejects changed source files, duplicate mappings, unmatched titles and wrong pins. Each linked script runs the corresponding pinned tests with its own adapter. The comparison jobs also need Chromium for the [agent cases](#replay-agent-controls).

The rollout replay preserves Pi’s callbacks and assertions. It replaces the test-server imports and the built-in folder path. Temporary directories hold the pinned manifests, source files and edits. The local adapter uses esbuild for fixture syntax and fixed setup probes for failures and process identity. It never imports a supplied plugin. Built-in facets are tracked by digest. The final case uses the full set of built-in manifests without starting the full Pi application.

The V process owns the [deployment](plugins.md#apply-plugins-across-running-hosts), grant checks, state transitions, last record and owner view. A restart launches a fresh V process on the same product directory. Worker starts use child processes. Three cases pause between stages to admit, replace or retire a worker. The owner adapter reconnects to a fresh V panel after the control server facet changes.

Use `HASHISH_DEPLOYMENT_BENCH=1` with `deployment_lifecycle_test.v` to record the local apply and poll samples. The separate native integration verifies both rooms using compiled workers and checks their process IDs. Production signing, remote routing and a full browser page load are outside these fixtures.

## Replay agent controls

Set `PI` to the [pinned Pi checkout](comparisons.md) and `CHROMIUM_PATH` to an installed Chromium executable. Run these commands from Hashish with Node 24, GCC and the pinned V toolchain.

```sh
npm ci --prefix test/integration --ignore-scripts --no-audit --no-fund
node --disable-warning=ExperimentalWarning scripts/vroom-agent-control-conformance.mjs "$PI" --check
.tools/v/v -cc gcc hashish/internal/roomplugins/agent_bridge_test.v
.tools/v/v -cc gcc hashish/internal/roomplugins/agent_access_test.v
.tools/v/v -cc gcc hashish/internal/roomplugins/agent_recovery_test.v
.tools/v/v -cc gcc hashish/internal/roomplugins/agent_activity_test.v
.tools/v/v -cc gcc hashish/internal/roomplugins/agent_kit_test.v
.tools/v/v -cc gcc run examples/vroom/plugin-sources
```

The comparison compiles a V worker unless `HASHISH_AGENT_DRIVER` selects a local test binary. It runs the original 13 tool callbacks and the released-apply callback using synthetic identities, an isolated session and a local runtime. Only pinned scripts execute. The fixture checks temporary plugin files with esbuild and tracks their command declarations. It does not load a user plugin. The interrupted switch test terminates a V process after the test runtime records the change. A new process opens the same SQLite ledger and resumes the same call ID. A separate contention test holds an apply open while a second process requests it.

The two browser callbacks retain Pi’s script, assertions, status polling and transcript clicks. The launcher, production sign-in, plugin host and supervisor are local adapters. Chromium displays the V activity markup in a test session. The adapter replaces the V endpoint, checks the new process ID and resumes a restart with the original receipt. Set `HASHISH_AGENT_SHOTS` to an existing test output directory to retain the two captures.

Set `HASHISH_AGENT_BENCH=1` for [receipt timings](quality.md#agent-plugin-controls). With `HASHISH_KIT_INSPECT=1`, the starter test prints the generated files as a JSON object. To test an independently reviewed starter, put the Hashish checkout on the V module path, run both generated V tests and compile its directory. The worker accepts `status` and `increment` with an empty JSON object.

## Replay owner controls

With `PI` pointing at the [pinned checkout](comparisons.md), run these commands from Hashish. Leave `HASHISH_OWNER_DRIVER` unset to compile a fresh bridge.

```sh
node scripts/vroom-owner-panel-conformance.mjs "$PI" --check
node scripts/vroom-control-cards-conformance.mjs "$PI" --check
.tools/v/v -cc gcc hashish/internal/roomplugins/owner_bridge_test.v
.tools/v/v -cc gcc hashish/internal/roomplugins/owner_lifecycle_test.v
.tools/v/v -cc gcc hashish/internal/roomplugins/owner_catalog_test.v
.tools/v/v -cc gcc hashish/internal/roomplugins/owner_documents_test.v
.tools/v/v -cc gcc hashish/internal/roomplugins/control_cards_test.v
.tools/v/v -cc gcc run examples/vroom/plugin-sources
```

The owner script executes all ten original `plugins-object` callbacks against the compiled V panel. It uses Pi's observable values, test runtime, temporary documents and assertions. A local world supplies principals and a transport. The supervisor records a requested restart without stopping a process. The next nine callbacks write and edit real temporary plugin folders. V scans their manifests, names, server file digests and switch state. The test adapter recognizes the fixture's literal command and registry declarations. It never executes a furnished plugin. The [catalog adapter](plugins.md#manage-plugins-as-an-owner) separately tests durable changes across owners.

The cards script removes the four JSX item renderers and runs the pinned description callbacks. It records two original cases plus a matrix covering every installed control tool. V compares complete display labels, grouping flags and summaries. Browser rendering and actual agent authorization require their own tests.

For [timings](quality.md#owner-plugin-controls), set `HASHISH_PANEL_BENCH=1` when running `owner_lifecycle_test.v`. That test uses 201 synthetic folders in memory.

## Replay plugin publication

From the repository root, set `PI` to the [pinned checkout](comparisons.md). Use the same V, Node and Git setup as the other comparisons. Leave `HASHISH_PUBLICATION_DRIVER` unset to build a fresh test host.

```sh
node scripts/vroom-source-publication-conformance.mjs "$PI" --check
.tools/v/v -cc gcc hashish/internal/roomplugins/publication_bridge_test.v
.tools/v/v -cc gcc hashish/internal/roomplugins/publication_security_test.v
.tools/v/v -cc gcc hashish/internal/roomplugins/publication_create_test.v
.tools/v/v -cc gcc run examples/vroom/plugin-sources
```

The five source callbacks use disposable local folders and Git history. The reference adapter runs Pi's controller and publication decisions. The second adapter sends the same commands to a compiled [V catalog](plugins.md#publish-reviewed-plugins). Compare the recorded outcomes, offers, switches and final enabled maps. Both adapters substitute local copies for package acquisition. Neither executes the plugins.

Three creation callbacks provide five replies to replay in V. After Pi runs its own assertions, the recorder replaces the typed and created paths with distinct labels in the portable transcript. Compare each request, returned record, text and failure flag. The fourth callback exercises the V filesystem with synthetic owner paths and no directory approval. It checks three protected destinations and one folder retained after refusal. The V tests also cover conflicting authors, required names and dependencies, revoked grants, invalid manifests, separate product scopes and damaged storage.

For timings set `HASHISH_PUBLICATION_BENCH=1` when running the security suite. To inspect the generated worker, set `HASHISH_STARTER_SAMPLE=1` when running the creation suite. Only compile the starter in a trusted checkout. See [measurements and scope](quality.md#plugin-publication).

## Replay plugin source changes

Run the [source controller](plugins.md#manage-plugin-sources) with disposable data from the pinned checkout. Use the same Node and V setup as the other [comparisons](comparisons.md).

```sh
node scripts/vroom-source-control-conformance.mjs "$PI" --check
node scripts/vroom-control-answers-conformance.mjs "$PI" --check
.tools/v/v -cc gcc hashish/internal/roomplugins/source_object_test.v
.tools/v/v -cc gcc hashish/internal/roomplugins/source_recovery_test.v
.tools/v/v -cc gcc hashish/internal/roomplugins/control_answers_test.v
.tools/v/v -cc gcc run examples/vroom/source-control
```

The first script runs the Pi callbacks twice. The Pi controller and a compiled V controller use the same scripted base, synthetic identity and clock. The adapter compares actual requests and completed effects. It replaces random preview tickets in the transcript and checks staged copies before mapping them back to the original test objects. The two command callbacks use the Pi command and status adapters on both sides. The second script checks the pinned answer records. The V answer test independently renders those records and compares all lines and failure flags.

Set `HASHISH_SOURCE_BENCH=1` on the recovery test for [timing samples](quality.md#plugin-source-control). The controller tests make no requests to external registries. The test adapter has no production transport or package execution privileges.

## Mount a group of plugin panes

A trusted V host chooses the groups, their order, the active tabs and the
actions that belong in the header. The signed-in page supplies the visible
content. A missing or denied plugin does not get a tab. A kept, hidden
body has no fields, text or actions. The browser gets no submission handle.

```v
plan := testing.WebPanePlan{
    groups: [testing.WebPaneGroup{
        id: 'work'
        active: 'review'
        tabs: [
            testing.WebPaneSlot{plugin: 'review', hosted: true, header: ['refresh']},
            testing.WebPaneSlot{plugin: 'design', closable: true, keep: true},
        ]
    }]
    focused: 'review'
}
view := page.panes(plan)!
decision := page.pane_event(testing.WebPaneEvent{
    layout: view.layout
    revision: view.revision
    pane: 'review'
    kind: 'command'
    action: 'save'
}, {'note': 'Approved'})!
assert decision.scope == 'view review'
```

This example assumes a signed-in `MountedWeb` with the review component
in [the executable fixture](../../hashish/testing/page_panes_test.v).
Refresh after a command or accepted layout change. For phone chips set
`phone: true`. The server checks the page, current edition, component and
action grants again. It rejects an event for an older revision, a hidden
command, or a content action sent through the header.

A compiled product host can use `page.panes(plan, writable)!` with
`hashish.VroomPanelPlan`. Read `panes.view()!` immediately before
display. Call `panes.act(event, fields, allowed)!` with the product's
live permission check. Form commands go through the same per-person
SQLite transaction as a product page. Layout decisions are proposals.
The host must apply them through its authorized layout store and render
again. A second render invalidates the first frame.

The [dashboard adapter](../../hashish/internal/canvas/plugin-panes.js)
accepts `VroomPluginPanes.mount(element, view, {event})`. Connect
`event(request, fields)` to the same signed-in host. A trusted caller
can supply `tab`, `bar` and `end` renderers. Use `update(view)` on
refresh and `retire()` on sign-out or teardown. The signed host remains
responsible for access and response ordering. The adapter introduces no
public route and the default map still renders its existing product cards.

See the [comparison and limitations](quality.md#signed-plugin-panes).

## Check a message catalog

Use the [localized reader](translations.md#use-the-bundled-plugin-translations) for end-user views. To test original declarations, load the English catalogs once per trusted host. Each language view keeps its own formatting locale. Use the same view for the compact price and its accessible description.

```v
import hashish
import hashish.testing
import json2

fn test_conversation_cost() ! {
	bundle := hashish.vroom_message_catalogs()!
	catalog := bundle.catalog('pi.transcript')!
	view := catalog.language('en-US')!
	assert view.cost_figure(0.00041)! == '<\$0.01'
	assert view.text('costFigureName', [json2.Any(0.00041)])! == 'Cost of this conversation: \$0.00041'

	files := bundle.catalog('pi.files')!
	assert testing.check_catalog(files.native, files.arities, {})! == 85
}
```

For a custom plugin, define a `testing.MessageCatalog` with the plugin, namespace, locale, literal messages and local functions. Pass its arities and a sample map to `testing.check_catalog`. Omitted samples supply `1` for each parameter. For callbacks expecting a list, pass an explicit sample as in the [author tests](../../hashish/testing/catalog_test.v). The check renders every key twice, once in its own catalog and once through a second language. It fails on blank output, a raw key, an invalid argument count or a missing replacement.

Only trusted local callbacks receive flat lists of UTF-8 text. [Wire messages](../../hashish/internal/chord/message_functions.v) retain their scalar parameter contract. See [measured coverage](quality.md#bundled-plugin-messages) for supported formats.


## Coverage against Pi

[Acceptance item 06.12](acceptance.md#06-plugin-lifecycle-and-toolkit) remains open. The [pinned comparison](../../scripts/vroom-plugin-testing-conformance.mjs) executes Pi's test code with local stand-ins for the file system, transport, model, plugin loader and worker. The [V suite](../../hashish/testing/fixture_test.v) exercises the corresponding native behavior using real directories, Chord registries and Durable stores. The [interface comparison](../../scripts/vroom-interface-kits-conformance.mjs) runs the three Pi suites on synthetic adapters and records their case results for the [V tests](../../hashish/testing/kits_test.v). The [case wait comparison](../../scripts/vroom-case-waits-conformance.mjs) executes the pinned case hooks and page helpers with synthetic signals and messages. See the [source links](comparisons.md) and [wait measurements](quality.md#case-waits), [frame measurements](quality.md#page-frame-recording) and [plugin timings](quality.md#testing-plugins).

| Pi testing surface | Verified here | Remaining work |
| --- | --- | --- |
| Single plugin and worker | Private directories, stubs, registries, [worker idle time and lingering objects](#test-worker-shutdown), scoped V checkout discovery, binary assets, [automatic local imports and explicit dependencies](#review-imported-modules), [compiled server commands and worker tools](#compile-reviewed-v-facets), [V WebAssembly fixtures](#compile-a-web-fixture), [generated entries](#generate-a-reviewed-entry), cache invalidation, [test process exit checks](#check-inputs-at-test-exit) and failed setup | Loading full page components |
| Test server | [Server command replacement](#replace-a-server-command), [signed plugin updates](#check-live-plugin-replacement), [built-in selection](#start-from-a-built-in-checkout), [base records across restart](#check-compiler-inputs-before-a-worker-update), [worker storage and cancellation](#test-stored-worker-sessions), [copied contract edits](#review-imported-modules), [language fallback](#follow-the-page-language), [HTTP and binary WebSocket clients](#test-a-client-over-loopback), identity, command execution, host revocation, [registered object holds](#bind-a-test-object), [segmented calls](#send-bytes-in-methods), [followed state and events](#follow-an-object-and-receive-events), [linked page clients and case diagnostics](#link-a-page-to-a-test-server), [named session routes and delegated caller identity](#route-a-page-to-a-session-worker), stop, handover and client failure | Remote deployment, production identity federation and interactive components beyond the [compiled V product page](#test-a-product-page) |
| Harness | Model opt-in, plugin selection, prompt and tool inspection, [live settings and subscribed holdings](#follow-agent-settings-and-grants), [session locations and model changes](#set-a-session-location-and-model), [machine selection and scratch folders](#start-on-a-selected-machine), [live provider changes](#follow-the-sessions-providers), whole compiled worker replacement, [per-worker apply reports](#inspect-a-worker-update), failed-edit retry, restart and replay | No remaining gap identified in these scripted chat cases. See Interface contracts and Page and browser testing for live integrations. |
| Test helpers | [Typed IDs and pages](#build-typed-test-inputs), [kind server and worker parts](#test-one-things-kind), [message catalogs](#check-a-message-catalog), absent configuration, typed script calls, [image and classifier fixtures](#test-image-and-classifier-tools), [worker images](#prepare-worker-images), section overlays, hold selection, [Things bindings and sharing](#test-things-and-sharing), [durable people, groups and workspace roles](#test-people-and-workspace-access), [temporary session grants and moves](#test-temporary-session-access), [defaults and marks](#test-workspace-defaults-and-personal-marks), [versioned facts](#test-versioned-row-facts), [caller identity and history](#inspect-things-callers), [group actions and roster sync](#manage-a-group-as-a-signed-in-person), [group watches and worker authority](#watch-access-changes), [signed requests and ballots](#test-delegated-requests), [workspace invitations](#test-workspace-invitations), [Share lists, previews and owner checks](#watch-access-and-preview-a-change), [item permissions and recovery](#test-board-access-and-recovery), [test workspace creation](#make-a-test-workspace), [creation permissions](#check-creation-permissions), [retirement through crashes and reloads](#recover-a-things-retirement), [cleanup for removed people](#recover-cleanup-for-removed-people), [workspace removal](#recover-workspace-removal), [overlapping writes](#track-calls-during-cleanup), [record writes and owner discovery](#bind-records-to-a-thing) | The host also covers [versioned request forms](#versioned-request-forms), private tallies, [session requests](#test-worker-session-requests), [elevation requests](#test-elevation-requests) and [Make requests](#test-make-requests). Remaining Things operations include other custom creation hooks and live workspace pages. Item invitations and worker actions have test-host coverage. |
| Interface contracts | [Five machine, nine provider and six vault cases](#check-a-plugin-interface), including a real local connector, a [system vault](#native-vault-custody) and [three provider deployments](#deploy-a-provider-for-a-test) | Production account, catalog and sign-in integration and native results across platforms |
| Waits | [Named waits, probe retry, cancellation and ordered reports](#wait-for-a-worker-or-page), [native V hooks, automatic caller locations, lazy labels and cleanup](#use-v-test-hooks-and-caller-locations) | Native results across platforms. The compiler omits receiver frames and only supplies basenames. Use explicit locations for those frames. |
| Page and browser testing | [Live page values and paged rows](#update-live-page-sources), [signed pane groups and scoped actions](#mount-a-group-of-plugin-panes), [Recorded outbound frames and partial release](#hold-and-release-chord-frames), [signed-in pages](#drive-signed-in-browser-sessions), [multi-page isolation](#hold-multiple-pages-open), [process recovery](#manage-a-browser-process), [component renders](#check-which-components-redrew), [drag and touch](#inspect-a-tile-and-move-it), [pixel comparisons](#compare-rendered-pixels), [shortcuts, focus and accessibility snapshots](#test-shortcuts-and-focus), [recorded history and server calls](#record-page-navigation-and-plugin-calls), [responsive queries](#exercise-responsive-page-layouts), [text insertion and cancellation](#insert-text-at-the-caret), [workspace probes and link observations](#test-a-page-in-a-workspace), [component lifetime and owner reports](#mount-a-reviewed-page-plugin), [component editors](#exercise-a-component-editor), [live product page updates and access changes](#test-a-product-page), [page movement and recovery](#follow-a-page-through-a-move), page diagnostics, warnings, crash handling and [retired Transcript tool cards](quality.md#transcript-reading) | Broader DOM support, arbitrary component layouts, full browser shell and wider cross-engine visual coverage |

## Test product boards

Run the following checks against the pinned Pi checkout and a V build with SQLite. The generators use temporary data. Only synthetic items and identities enter the replay.

```sh
npm ci --prefix test/integration --ignore-scripts --no-audit --no-fund
for suite in store drawing picture host; do
  node --disable-warning=ExperimentalWarning "scripts/vroom-board-${suite}-conformance.mjs" ../pi --check
done
for suite in store drawing motion picture host text; do
  .tools/v/v -cc gcc "hashish/internal/roomboard/${suite}_test.v"
done
HASHISH_BOARD_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomboard/collaboration_test.v
.tools/v/v -cc gcc run examples/vroom/board
```

The [store runner](../../scripts/vroom-board-store-conformance.mjs) loads the original canvas store and tests into the pinned Chord host with Node SQLite. Board creation and caller setup are local. The V replay checks 94 operations, including six refusals, ordered IDs, selected row contents and two query plans. Large results compare ordered ID digests. The retirement case checks that both tables are empty and an old V handle is refused.

The [drawing runner](../../scripts/vroom-board-drawing-conformance.mjs) runs the original drawing, font, tool call, live and robustness callbacks and additional inputs with synthetic IDs and a controlled clock. The V [drawing tests](../../hashish/internal/roomboard/drawing_test.v) compare normalized shapes, compact views, glyphs, transcript hints, partial edits, retained history, bounds and eraser geometry. The [motion tests](../../hashish/internal/roomboard/motion_test.v) replay the original live changes and rate decisions. Additional V checks exercise a full relay window, expiry, permission changes, forged identity, cross-room access and retirement.

The [picture runner](../../scripts/vroom-board-picture-conformance.mjs) uses the pinned Pi rasterizer, font, geometry and PNG writer. The [V tests](../../hashish/internal/roomboard/picture_test.v) compare raw RGB digests, omission counts and the original PNG example after inflation. Set `HASHISH_BOARD_PNG` to a disposable output path to save the mixed-board PNG.

The [collaboration suite](../../hashish/internal/roomboard/collaboration_test.v) uses independent handles, a changing grant and a SQLite trigger that aborts the second insert. It checks the saved revision after reopening, then verifies undo and redo. See [product boards](board.md) for the API and integration limits.

## Replay the board host

The [board runner](../../scripts/vroom-board-host-conformance.mjs) loads the pinned canvas server and test callbacks through the [kind adapter](../../scripts/lib-pinned-kind.mjs). It verifies Git objects at the recorded revision and checks four installed dependency versions and their lockfile integrity values against Pi. It uses Pi's Things test host, Chord, Node SQLite, telemetry, text folds and viewer presence. It registers test hooks locally, narrows unrelated barrel exports and disables HTTP, admin configuration and worker startup. The session marker covers the original server denials. For two additional successful sends, a local receiver captures the exact input passed by Pi's `sent` function to SessionControl. This fixture does not boot a model worker.

The [host suite](../../hashish/internal/roomboard/host_test.v) compares the captured values, including all 69 default and translated labels. It tests a linked workspace, same-tab viewers, delayed movement, grant rotation, release, reload and a writer that bypasses the cache. The [text suite](../../hashish/internal/roomboard/text_test.v) checks the two selection envelopes, stale access while sending, overlapping edits, Unicode offsets, undo, redo and identity changes on erase or replacement.

```sh
HASHISH_BOARD_HOST_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomboard/text_test.v
.tools/v/v -cc gcc run examples/vroom/board-host
```

The [example](../../examples/vroom/board-host/main.v) opens a private durable queue and retries a selection across a restart. It uses synthetic principals and a local model callback. Continue with the [worker and session replay](#replay-the-board-worker-and-session) below. The interactive board page requires a separate browser host.

## Replay the board worker and session

From a checkout with the test dependencies installed, run the following comparisons. Keep the pinned checkout local. Both scripts read immutable Git objects. Neither starts a process for a model provider.

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-board-worker-conformance.mjs ../pi --check
node --disable-warning=ExperimentalWarning scripts/vroom-board-send-conformance.mjs ../pi --check
HASHISH_BOARD_WORKER_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomboard/worker_test.v
.tools/v/v -cc gcc hashish/internal/durable/turn_drawn_test.v
.tools/v/v -cc gcc run examples/vroom/board-worker
```

The [worker runner](../../scripts/vroom-board-worker-conformance.mjs) loads the actual Pi worker, maker policy and Things server. Its [test adapter](../../scripts/lib-pinned-canvas-worker.mjs) supplies the device, model and code-mode transport. It evaluates only the pinned test program. Never feed arbitrary model output to this adapter. V replays the calls against a private store and compares ordered item IDs, every small row, the edges of large pages, errors, decoded images and active viewer motion. Separate V checks exercise cancellation, grant changes, hidden references and workspace isolation.

The [send runner](../../scripts/vroom-board-send-conformance.mjs) loads the original six send callbacks. Its [session adapter](../../scripts/lib-pinned-canvas-session.mjs) uses the local Chord and Things board server, a [minimal session contract](../../scripts/lib-pinned-canvas-session-contract.mjs), a synthetic page link, transaction and assistant. The board send, sender formatting, harness draft, Durable admission and inbox placement come from the pin. The fixture normalizes generated board IDs and the synthetic principal. The [V replay](../../hashish/internal/durable/turn_drawn_test.v) compares every request, both model parts, the stored entry data, duplicate placement and both denial reasons. It also checks revocation while a request waits and replay after a process-style close and reopen.

These local adapters exercise selected production functions. The local page checks below exercise the editor separately. Testing the remote session service and provider still requires their hosts.

## Replay the board page

Use Node 24, the pinned compiler, the locked `test/integration` packages and a local Chromium executable. Run from the repository root with a checkout of [Pi at the pinned revision](upstream.json) in `../pi`.

```sh
export CHROMIUM_PATH="$(command -v chromium)"
node --disable-warning=ExperimentalWarning scripts/vroom-board-page-conformance.mjs ../pi --check
.tools/v/v -cc gcc hashish/internal/roomboard/screen_test.v
.tools/v/v -cc gcc run examples/vroom/board-view
```

The [runner](../../scripts/vroom-board-page-conformance.mjs) loads the pinned board component, view helpers and test bodies through Git. It runs the original ten control cases and three Chromium callbacks on the Pi component and on V. The [page adapter](../../test/integration/board-page-frame.tsx) maps the test actor’s selector to the opaque V handle and waits for the native mount before reading the camera. Stand-ins supply an identity camera, board-local bounds and synthetic pointer events. The three browser cases use measured geometry and real Chromium input. The Pi [shell adapter](../../test/integration/board-page-host.tsx) substitutes the service bindings, page slots, icons, editor service, schema constructors and message hooks. It supplies local state and layout rules. These checks compare behavior. They do not assert pixel equality with Pi or interoperability with its running service.

The [V fixture](../../hashish/internal/roomboard/screen_test.v) binds two people to a temporary SQLite board per case. The second hold reads the saved rows and observes motion. The comparison records the edit sequence and view results in the [fixture](../../hashish/internal/roomboard/testdata/pi-board-page.json). Clear on Pi’s empty test board is observed through a successful confirmed command. A separate V test covers clearing a populated board and a concurrent revision. The V-only dark phone exercise covers touch, keyboard, literal markup in labels, revoked access and the color palette.

Set `HASHISH_BOARD_SHOTS` to an empty private directory to keep the browser screenshots under `pi/` and `v/`. The subprocess test protocol accepts synthetic input only. Never expose the test driver as a service. Production authentication and the remote relay are separate from this test.

## Follow a page through a move

Use one [page host](../../hashish/page_host_test.v) per document or embedded tab. Create it from the reader's `.page_apps` registry with `registry.page_host(lookup)!`. The trusted lookup checks the target against current membership and returns a `VroomPageRead`. A readable target needs a positive access version, the actual path rows ending at its workspace, and the components available to this reader. Increment the version when access changes. Only supply failure messages safe for the user.

1. Call `host.page(address, home, pending)!` with the local page path, the preferred home app and whether that preference is pending.
2. On a replacement, call `host.correction(frame, current_address)!` immediately before replacing the history entry. This checks the live authorization and current page, preserving a modal still open on that entry. If the page changed, resolve again.
3. Render the issued frame through `host.render`. The callback receives the authorized app entry for an app. For views and parts, choose the implementation from the authorized lookup by target and component. Callbacks must check any writes at their own commit boundary.
4. Call `host.step` for an app or view navigation. Use `host.repair` to apply a typed parser's automatic correction once the page becomes current. A retained display can initiate an explicit navigation. It cannot rewrite the next entry.
5. Use `host.tab` to select a nested view, or `host.part` to draw a thing's own component. `host.move_part` keeps an embedded view's inner navigation local. Switching items starts a fresh view. Close the host when the page ends.

For an isolated test, [RecordedWindow.resolve_page](../../hashish/testing/page_history.v) runs a single correction in memory. The [move suite](../../hashish/testing/page_history_test.v) changes the location behind an open page, checks that Back still works and starts a fresh host to verify an old path is rejected. The recorded window accepts local routes with the four defined page fields. The network browser still restricts navigation to its existing allowed paths.

See [comparison results and limits](quality.md#page-moves-and-embedded-views).

## Open links from a hosted view

Start with the [public example](../../hashish/page_host_test.v). Bind one `host.links(frame)!` for a page or tab. For a cross-origin parent, use `host.framed_links(frame, bridge)!` after the authorized bridge has sent its ready frame. The bridge and registry must agree on principal, product and room. Supply the origin from trusted browser metadata. Keep each bridge on its owner loop.

- Build one address with `links.href(target, destination)!` or a whole list with `links.hrefs(targets, destination)!`. Pass only identifiers the reader may see. Build these outside the render callback. The list operation checks the current authorization before releasing the result and never loads the target records.
- Use `auto` for the drawing app, `default` for the target's defaults, `settings` for its settings, or `piece` for a section of the current app. An explicit `app` or `view` also needs an ID. The native modal link builder writes only the typed page route and modal. Unrelated query fields stay in the source document.
- Call `links.move(target, destination, options)!` from an event. An `open` result belongs to the nearest pane provider, including when the caller requested replacement. A `push` creates a history entry. A `replace` reuses the current entry. For an arrival path, resolve it with the destination reader's page host. The receiving host checks access even when the sender already knows the full path.
- For a click, supply the document's HTTPS origin, current local address, browser-resolved absolute URL and event fields to `links.follow`. Only `browser` delegates to the browser. A `reactivate` renews the current screen and `close` dismisses its modal. Discard a refused action. In tests, pass the originating history slot and the result to `RecordedWindow.apply_move` before calling `resolve_page`.

For an embedded browser document the [DOM adapter](../../cmd/vroom_apps/loader.js) exposes `VroomPageOrder.follow(document, router)`. The host supplies `pageOf`, `routeOf`, `sameTarget` and `current()`. The last function must return the authorized base, navigate and reactivate callbacks for the current grant, or null after withdrawal. Call the returned disposer on unmount. The browser listener classifies clicks. It grants no access to data or native handlers.

On a cached page hide, call `bridge.hide()!` and suspend delivery. On restore, send the greeting from `bridge.restore()!`, pass each new host message to `receive` and forward any `outbound` appearance reply. Call `frame` on each paint tick. Rebind after readiness. The last accepted sequence survives a hide. A repeated hello refreshes capabilities and invalidates old handlers even if its values are stale. `new_vroom_signal_page` is for pages that consume no layout metrics and share no link base. `stop` sends the final goodbye once.

See [frame test results and limits](quality.md#framed-links-and-visit-recovery).

## Share a target from a page

The [public V example](../../hashish/page_host_test.v) binds commands to the displayed frame. The host supplies an HTTPS origin, a live grant reader, and the effects that may reach the native clipboard or workspace service. Use one binding per mounted target. Close it on unmount or sign-out and change the generation when the grant is replaced. A new frame needs a new binding.

- Call `commands.menu()!` again when the public address or permission changes. Copy link waits for a ready public base. An empty ready base means the document origin. A connected parent supplies the prefix for a framed link.
- Share opens for a workspace other than the root, or for a thing. A reader without Share gets a read-only sheet. Binding the sheet gives no permission to issue a link. Copy invite link offers Viewer, Participant, Editor and Admin to authorized users. All expire after one day. Admin links are single use.
- A pending invite leaves regular copy available. Send a returned invitation address directly to the clipboard. Keep it out of command logs, notifications and history. A failure to copy can follow successful creation. Look up the existing row before retrying.
- Use `invitations(group, read)!` to select a list and refresh at `next_expiry`. Read the selected people and the visible rows at one revision. Show the removal preview only after they load. Revoke requires a fresh question if the revision changes. Compare the confirmed revision again under the service write lock.
- Group creation and role assignment are two writes. Only retry creation before a group exists. If assignment fails, offer the returned link to the group. Back while assignment is pending suppresses the final navigation.

The [signed test adapter](../../hashish/testing/page_invites.v) intersects the page's permission with current directory access on every read. The [integration test](../../hashish/testing/invite_links_test.v) uses an isolated host, synthetic sessions and a fake vault. The fixture adds no public sharing endpoint to the private product map.

## Edit a title and confirm a change

Bind one stack to the displayed page with `commands.sheets(read)!`. The [public V example](../../hashish/page_host_test.v) shows the calls. Supply the current item, placement, title ownership and role flags in `read`. Use `sheets.settings()!` when drawing the menu and refresh it on role changes. The [signed test host](../../hashish/testing/page_settings.v) intersects those flags with directory rights and authenticates the session again on write.

- Open a row with `sheets.show`. Call `rename`, then `type_name`. Enter blurs the field. Call `blur(write)!` once from that blur. Blank and unchanged titles make no write. A refusal leaves the draft for retry. Escape cancels an in-place edit, then closes the row on the next press.
- Send commands only to the top sheet. Pass viewport changes to `resize`. A picker opened on a phone becomes a desktop modal on a wider screen. A desktop popover closes when it loses its anchor on a narrow screen.
- Use `kind: 'delete'` for removal and give `confirm` a writer that binds its request cancellation with `signal.on_abort`. Back cancels pending work. Escape, Cancel and outside presses wait. On `dropped`, discard the reply. If a write already committed, reload from the service.
- Apply a returned move only for `navigate`. The host rechecks the parent workspace before returning to Settings. Keep the command scope alive while the service removes the item, then replace the page. Close the scope on sign-out. A new frame retires the old stack.

The dashboard uses the V [browser module](../../cmd/vroom_sheets/loader.js) for dismissal during saves. The remaining sheet operations are available to a trusted host. The [test results](quality.md#hosted-sheets-and-settings) describe which interactions were exercised in Pi, V and the dashboard.

## Manage a workspace from Settings

Use `commands.workspace(options, read)!` on a workspace page. The [public example](../../hashish/page_host_test.v) binds one workspace to the current command scope. The host supplies a fresh, authorized read with rows ordered from the root to the current workspace. Omit names the reader cannot see. An inactive ancestor can contribute its registered app without granting access to its own Settings.

- Call `view()!` to read the menu, opening choices, grouped rows and disabled items. A host can omit kinds. `fold(key)!` and `select_row(id)!` change only this document. Pass the empty ID to close the row. A fold stays open across list updates. A row that disappears loses its selection.
- Use `open_row(id)!` for the proposed page move. The default destination is Settings, including for a bare management row. In direct mode the user must have permission to open the item. The destination still needs its own access check.
- Offer only controls allowed by both the workspace kind and the host. Archive and Delete require Move on the parent. Moving the workspace also requires Share on the workspace. The root has none of these controls. A reader without Rename can see the selected app but cannot change it.
- Call `apply` for rename, opener, inheritance, hide, enable and archive. An opener value is an offered key such as `app delivery.orders`. An empty value restores the default. Hide requires a selected inherited item and a ready lock policy. Enable requires a disabled item and current placement rights.
- Keep the parent held through archive. Rebind on restore. Use `ask_delete(phone)!` to confirm deletion. Back aborts the pending request and ignores a late reply. Apply a returned move only on `navigate`. Treat `dropped` as a reason to reread before any retry.

The [signed adapter](../../hashish/testing/page_workspace.v) uses synthetic people and the existing directory write checks. The Move and Create offers tell the host when it may present those flows. The write API in this section does not implement destination picking or creation. See [comparison results](quality.md#workspace-settings-and-managed-rows).

## Preview and move a workspace

Hold the **current parent** using the signed caller's session. Use the row's `leaf` flag and the destination's current Move permission for the picker. The [signed example](../../hashish/testing/workspace_move_test.v) tests the whole operation against a temporary Chord directory.

```v
parent := host.hold_workspace(header, parent_id, ctx)!
if parent.move_candidate(child_id, row, destination_rights.move) {
    report := parent.move_report(child_id, row.workspace, ctx)!
    println(report.group_uses.roles)
    println(report.unseen_things)
}
```

Ask the user to confirm after displaying the report. To commit, call `parent.edit('moveWorkspace', payload, ctx)!` with a JSON object containing only `workspace` and `to`. The service supplies the actor and parent. Both operations check Move on the two parents and Share on the child. The commit checks the original edge and permissions again. The stored parent and removed group grants and invitations change together. A retry through the old parent fails. A retry through the current parent with that same destination does no work.

The report describes a single read. Fetch a new one if the destination or directory changes. The move rechecks access but does not reserve the previewed state. A child can carry its own items to the new parent. Inherited items lost to new agents appear by name only when the reader can access them at the old parent. A replacement for the same override kind prevents a loss. The report lists visible parties using the common share fields and counts other parties.

Trusted test plugins can register `PeopleConfig.move_references` readers at startup. Each receives lost item IDs plus the live workspace and item IDs below the moving workspace. The result lists positive counts with a message namespace, key and string parameters. As in Pi, counts identify their referenced item by ID even if its name is hidden. Do not expose these raw references through public links. A failed reader or invalid count fails the preview. A directory change, expired permission or reload during the read invalidates the result. See the [results and outstanding work](quality.md#signed-workspace-moves).

## Choose a Move destination

Start on the page for the item or workspace being moved. Use the [public V example](../../hashish/vroom_move_test.v) for a host with custom readers. The [signed example](../../hashish/testing/page_move_dialog_test.v) binds a held workspace to a synthetic directory. Here `w` is the workspace being moved, `page` is its Settings controller, and `phone` selects the initial layout.

```v
driver := w.move_driver('', MovePageOptions{}, ctx)!
dialog := page.move_dialog(phone, driver)!
first := dialog.view()!
for row in first.rows {
    println([row.action, row.name])
}
```

For an individual item, hold its current workspace, pass the item ID to `move_driver` and call `sheets.move_dialog(phone, driver)!` on the item's Settings controller. The source, parent, kind and caller come from the binding.

1. Render the enabled actions in the returned order. Call `up()!`, `enter(row.id)!` or `choose(row.id)!` as appropriate. Both **Move here** and picking a leaf use `choose`. Workspace moves omit leaves. An inert ancestor can lead to a visible destination.
2. Reread `view()!` after navigation and when `changed()` is true. Use `resize(phone)!` for viewport changes. A directory change signals a refresh without transmitting any row content. An external fixture that changes stored references should call `move_references_changed(ctx)!` on its Things service.
3. Display `needs` for a required role or `impact` for a workspace report. A choice without a visible item name keeps its count. Render a neutral label for the omitted name. Supply a trusted message formatter for localized labels. Keep the raw report inside the adapter.
4. Pass checkbox changes to `check(index, value)!`. A live report keeps the checks. A new destination or a changed option registry resets them. Supply only approved actions for the source kind. Each action must check its own authority and honor its cancellation signal.
5. Enable Move only when `view.confirm` is true. On `confirm()!`, handle `review` by displaying the new view for fresh confirmation. On `retry`, check the source before retrying. On `partial`, the move succeeded. Identify the failed option and reconcile the remaining work separately. On `dropped`, reread the directory before deciding what happened. On `moved`, refresh the page at the new location.

Use `dismiss('back')!` or `dismiss('escape')!` to close. Retiring the command also cancels the outstanding read or action and releases the subscription. Cancellation cannot undo a committed change. The final report comparison does not reserve a directory revision or protect against changes after the last read. The signed writer checks the parent and permissions at commit. See the [comparison and test results](quality.md#move-dialog-and-live-previews).

## Render a hosted page

The [public V example](../../hashish/page_host_test.v) renders a catalog route. Give each document a fresh page host. Its lookup returns the authorized path, access generation and available views for the requested target. Set `PageRead.inert` to the ordered subset of workspace IDs which are visible only as a path to that target. An app can display this distinction without requesting an ancestor. Direct access to an item inside an inert workspace does not grant access to that workspace.

1. Call `page` with the local address, preferred home app and pending state. If the result is `replace`, confirm the address with `correction`, replace the current entry and resolve again. Loading, unavailable and unknown pages have no app content to publish.
2. For an app, view or Settings face, call `paint` with its frame and a `VroomPagePainter`. Supply a positive component revision. Increment it when replacing the renderer or route parser. The location reader supplies a positive history entry ID, the live address and whether this is the page decided for that address. Use a new ID even when a new entry has the same URL.
3. A route reader accepts a piece by returning a valid value and any remaining segments. An unrecognized piece falls back to the start. The start must parse the empty piece and supply its complete canonical segments if its address is nonempty. The host checks that parsing those segments yields the same value and remainder.
4. Compute output from `VroomPageProps` and the winning entry. Keep the renderer free of side effects. An app receives its own ID in `drawing` from the first render. The app's root or home has no focus. Settings state follows the target. A retained app can move to a different focus without losing its mount.
5. Use the result only while the location still matches. Keep the existing component when the mount ID stays the same. Publish `output` only when `redraw` is true. For a nonempty `replacement`, update the current history entry in place. The result preserves the latest modal selection. A page held during navigation cannot replace the next page's address.

The [recorded window](../../hashish/testing/page_paint.v) implements this history check in V. Use `paint_page` with a `PageComponent` for a single commit. Use `show_sheet` with the current slot and a bound Settings controller. Nested sheets share one extra history entry. `close_sheet` closes the topmost layer. `pick_sheet` consumes that entry. Back, Forward and window retirement release the live layers. No sheet handles are serialized. See the [checks and limitations](quality.md#hosted-page-rendering).

## Recover terminal calls

Use the [terminal host guide](terminal-tools.md) to bind a worker to an authorized room, dispatch input and reconcile a machine action after a disconnect. The [public test](../../hashish/terminal_tools_test.v) connects an in-memory terminal program and viewer to the durable store. It also verifies that listing and inspecting the screen preserve unread output. The [suite matrix](terminal-tools.md#evidence) links each pinned Pi test file to the scope of its V coverage.
