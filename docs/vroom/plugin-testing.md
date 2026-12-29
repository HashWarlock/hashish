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

## Run an isolated plugin

Give `testing.test_plugin(plugin, facet)!` a `testing.Plugin` and a `testing.Facet`. The default is a server. Choose `kind: 'worker'` and supply a session for a worker. The worker runtime carries an idle interval of 300,000 ms by default. The host hands it to the fixture. There is no background idle process. Stubs can contribute to the same registries. A worker's optional server stand-ins can declare server commands and configuration files.

Each start creates a private temporary directory. The test home, data, state and cache live under it. Configuration and data share one directory, with plugin files under `data/plugins`. The directory names are available on `host.runtime.dirs`. Use `testing.stand_in_config()` for empty configuration at generation one. Neither layer reads personal settings.

Supply a `start` callback that returns a cleanup function for any fixture resources. The host runs registered cleanup functions in reverse order, including when a later setup fails. If a callback fails before returning its cleanup function, it owns that partial setup. Always call `host.close()!` when finished.

A declaration consists of a registry kind, an optional object type and items. Names and duplicates follow the [native registry rules](plugin-registries.md). Inspect `host.registry(kind)!`. A command handler receives the caller, winning reference and arguments. It owns any role checks beyond the test identity.

## Exercise a test server

1. Pass built-in fixtures and plugins to `testing.test_server(options)!`. Use `leave_out` for named built-ins. Unknown exclusions and duplicate active names fail setup. The test server carries a 300 ms idle interval by default.
2. Obtain a test-only identity with `host.token('person', 'casey')!`. Pass `'Bearer ' + token` to `host.command`. Each issuance for a person has a distinct sign-in ID. Unknown or malformed headers have no identity. An isolated facet instead runs as its host principal.
3. Use `host.on_close` to register client cleanup. Set `recording` to count commands, worker restarts and callers joining an in-progress restart. Counts start over in the replacement server. Reading a counter without recording fails.
4. Call `host.stop()!` to retire tokens, drain work and close resources while keeping the data. A failed client cleanup cannot prevent plugin cleanup. Call `next := host.restart()!` to transfer the same data to a fresh test server. Only a successful restart transfers ownership. The previous handle can no longer delete the directory.
5. Call `close` on the final owner to remove its private tree. The host checks directory identity before reopening or deleting a tree. A replaced directory fails the check. Where a test deliberately replaces a directory it must restore it or clean up both paths itself.

Only trusted test code belongs here. The module opens no listener. Its opaque random tokens live in one test instance's memory and work only with that instance. No real account or credential is needed. The [dependency check](../../scripts/check-boundaries.awk) keeps the production API, service and CLI independent of the test module. Compiled callbacks have the test process's privileges. This facility provides no sandbox for untrusted code.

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

## Coverage against Pi

[Acceptance item 06.12](acceptance.md#06-plugin-lifecycle-and-toolkit) remains open. The [pinned comparison](../../scripts/vroom-plugin-testing-conformance.mjs) executes Pi's test code with local stand-ins for the file system, transport, model, plugin loader and worker. The [V suite](../../hashish/testing/fixture_test.v) exercises the corresponding native behavior using real directories, Chord registries and Durable stores. See the [source links](comparisons.md) and [measurements](quality.md#testing-plugins).

| Pi testing surface | Verified here | Remaining work |
| --- | --- | --- |
| Single plugin and worker | Separate directories, runtime identity, stubs, registry calls and failed setup | Source discovery, compilation, module loading and base cache invalidation |
| Test server | Built-in exclusions, test identities, command execution, stop, handover and client failure | Real loopback clients, running page and worker hosts, apply diagnostics and an editable plugin root |
| Harness | Model opt-in, plugin selection, prompt and tool inspection, action replacement, restart and replay | Live agent settings, subscribed holdings and full worker script replacement |
| Test helpers | Absent configuration, typed script calls, fixed classifier, section overlays and hold selection | Complete Things fixtures, test places, named waits and image model fixtures |
| Interface contracts | Explicit test tools and validators | Machine connector, model provider and vault test suites |
| Page and browser testing | No claim in this module | DOM stand-ins, page worlds, browser drivers, accessibility and visual comparisons |
