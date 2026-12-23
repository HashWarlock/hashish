# Discover plugins and preview dependencies

Use `hashish vroom plugin-plan` to inspect the 44 bundled Roam manifests at [the reference revision](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins). This offline V command reports the effect of a proposed switch before anyone installs or approves code. It reads only the embedded inventory and an optional local plan. It cannot install plugins, change any setting, read a Vroom, run a worker or grant a capability.

## Try a change

From the repository root, run the inventory, then ask what it takes to enable context when both context and search are off.

```sh
bin/hashish vroom plugin-plan
bin/hashish vroom plugin-plan examples/vroom/plugin-plan.json
```

The [example plan](../../examples/vroom/plugin-plan.json) contains the following request.

```json
{
  "plugins": ["pi.context"],
  "on": true,
  "switches": { "pi.context": false, "pi.search": false }
}
```

The result includes `"status": "needsCompanions"` and `"also": ["pi.search"]`. The command exits with code 2. Add `pi.search` to `plugins` to check the combined request. If the plan sets `"deny": ["pi.search"]` instead, the first request is refused. The reported dependency chain starts at `pi.context` and goes through `pi.search`.

## Read the result

`states` lists each plugin’s **current** switch, source, direct requirements, server, worker and web entry points, and upstream test file count. A required dependency includes its immediate parent and the original seed. When mandatory discovery fails the state list is empty. The bundled planner reports `"mode": "referencePreview"`. All previews report `"applied": false`. Runtime capabilities still require [broker approval](../extensions.md).

| Status | Meaning | Exit |
| --- | --- | ---: |
| `inventory` | Display the current selection with no proposed switch. | 0 |
| `consistent` | The proposed group needs no further switches. | 0 |
| `namedOnly` | Only the names in the request were checked. The dependency walk was explicitly omitted. | 0 |
| `needsCompanions` | Include the additional names in `also` to check the complete change. | 2 |
| `refused` | Inspect `problems` for a missing, unknown, denied, locked or required plugin. | 2 |

Malformed input exits with code 1. Use a root-relative file of at most 64 KiB, with forward slashes and no symlinks. Each list or switch map accepts up to 128 entries. A plan may contain the following fields.

| Field | Meaning |
| --- | --- |
| `required` | Require these names and their dependencies alongside the six mandatory base plugins. |
| `deny` | Block these names. Denying a required plugin refuses discovery. |
| `fileOn` and `fileOff` | Lock listed names on or off. A name on both lists falls through to the next source. |
| `switches` | Set the starting application preferences by name and boolean value. |
| `plugins` and `on` | Propose enabling or disabling a nonempty list. Supply both fields together. |
| `others` | The default `ask` walks dependencies when enabling and dependents when disabling. Use `leave` for a named-only check. |

Required plugins take precedence after discovery succeeds. For the remaining plugins, the order is denial, the base backup lock, file switches, application preferences and manifest defaults. The graph walk visits each name once and follows dependencies through unchanged switches. It reports blockers before proposing any extra names. Unknown policy keys, duplicate keys, malformed names and attempts to replace the base list are rejected.

## Scan a product

Run the [local example](../../examples/vroom/discovery) from the repository root. It contains one release review plugin with an inert web entry point. Its package listing excludes a drafts folder.

```sh
bin/hashish vroom plugin-scan examples/vroom/discovery/own
bin/hashish vroom plugin-scan examples/vroom/discovery/own examples/vroom/discovery/plan.json
bin/hashish vroom plugin-watch examples/vroom/discovery/own examples/vroom/discovery/plan.json
```

The first command lists 45 states. The second proposes enabling `sample.review` and exits with code 2. The result includes `"also": ["pi.context", "pi.markdown-documents"]`. The watcher prints one compact JSON snapshot immediately, polls every second and prints another line only when the report changes. Stop it with Ctrl+C.

Both commands take a product-relative plugin root, an optional plan and an optional shared plugin root, in that order. Set the product directory with `--root`. Use an empty JSON object as the plan to inspect two roots without requesting a change. Keep the roots separate. A root cannot contain the other root.

### Interpret a local preview

- `mode` is `localPreview`. Each state identifies its origin as `shipped`, `own` or `shared`.
- `folders` records each folder’s layer, relative name, claimed plugin, entry points, verdict and reason. When available it includes the manifest digest, the status of the name in `plugin.ts`, documentation flags and warning codes. A declined declaration means the tokenizer could not confirm a literal. No plugin code runs.
- An own folder takes precedence at the same relative path. The scanner then compares names across folders. An own claim shadows a shared claim. Duplicate claims in the same layer are refused. The `pi` and `earendil` namespaces are reserved. Local folders cannot fulfill administrator requirements.
- One refused folder makes the entire scan `refused` even when its name is absent from the plan. Other rows remain available for diagnosis. Malformed inputs and unsafe roots fail with code 1. Treat every report as diagnostic data. A chosen folder has no runtime permission.
- While watching, an unreadable scan after startup emits `unavailable` with empty lists. During an incomplete edit, the watcher keeps the last accepted name for that folder to prevent a different folder from taking it. Removing the folder in a successful scan releases the name. Restarting the process clears this history. A change to entry point contents alone will not trigger an event.

### Folder layout and limits

Ordinary plugin roots accept direct children and one `@scope/name` level. A folder uses `plugin.json` and at least one `server`, `worker` or `web` file with a `.ts`, `.tsx`, `.js` or `.mjs` extension. Ordinary folders support the `src/` fallback. Standalone entry points are grouped and reported as refused. A root or repository can use `package.json` with `chord.plugins` to list folders explicitly. Listed folders require their entry points at the top level.

The [sample listing](../../examples/vroom/discovery/own/package.json) uses a wildcard and a leading `!` exclusion. Exclusions apply to the full set. Empty, malformed, overlapping or unsafe listings stop the scan. Use the exact lowercase filenames `package.json`, `plugin.json` and `plugin.ts` on every operating system. Wildcards descend up to six levels. Patterns use printable ASCII and forward slashes. Use literal names for specific folders and include `*` or `?` to start wildcard expansion.

| Per input | Limit |
| --- | --- |
| Manifest, declaration or package | 16 KiB each, valid UTF-8. JSON nesting up to 64 levels |
| Glob | 256 bytes, 64 alternatives, 4,096 expanded bytes |
| Package | 64 listing entries |
| Layer | 128 listing entries, 256 alternatives, 16,384 match checks, 1,024 positive matches before exclusions. The product of pattern length in tokens and path length in bytes is limited to 16,777,216 in total |
| Directory walk per layer | 1,024 directories, 1,024 entries per directory, 16,384 total entries, 128 candidates |

Choose a trusted product directory with stable ancestors. Reads check path components and reject links for selection files. Directory changes are checked on a best-effort basis. Each directory listing is allocated before its entry count is checked. A scan provides no atomic filesystem snapshot. Reports include relative names and digests, so review them before sharing.

## Verify the port

The [comparison script](../../scripts/vroom-plugin-conformance.mjs) reads Git objects from a trusted local Pi clone at the [recorded revision](upstream.json). It runs the upstream required-plugin and switch decisions with the bundled folders already chosen. To regenerate expected results in memory and compare them with the committed catalog and fixtures, use Node 24 and the pinned V compiler.

```sh
node scripts/vroom-plugin-conformance.mjs ../pi --check
node scripts/vroom-discovery-conformance.mjs ../pi --check
node --test test/integration/plugin-scan.test.mjs
.tools/v/v -cc gcc test hashish/internal/roomplugins
```

The [catalog](../../hashish/internal/roomplugins/catalog.json) covers 53 dependency links across 44 plugins. The [108 comparisons](../../hashish/internal/roomplugins/testdata/pi-plugins.json) include the defaults, both switch directions for every plugin and 19 policy variations. The V tests compare state order, switch source, dependency ancestry, companion names and normalized refusal paths. Additional cases exercise missing entry points, duplicate requests, missing dependencies and a 2,048-node cycle.

The [discovery comparisons](../../scripts/vroom-discovery-conformance.mjs) cover 139 manifests, 108 declaration samples and 74 folder verdicts in 50 groups. The [glob cases](../../hashish/internal/roomplugins/testdata/pi-globs.json) compare 600 path matches and 600 decisions about descending into a directory. The [CLI tests](../../test/integration/plugin-scan.test.mjs) use the built binary to exercise exclusions, precedence, refusal, recovery and non-execution. See the [timing results](quality.md#plugin-discovery).

These checks cover metadata and switch decisions. Source trust, installation, runtime activation, live reload and rollback are still open. Test counts describe the upstream inventory. Each plugin’s behavior needs separate verification.
