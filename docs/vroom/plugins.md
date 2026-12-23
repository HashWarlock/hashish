# Preview plugin dependencies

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

`states` lists each plugin’s **current** switch, source, direct requirements, server, worker and web entry points, and upstream test file count. A required dependency includes its immediate parent and the original seed. When mandatory discovery fails the state list is empty. Every response has `"mode": "referencePreview"` and `"applied": false`. Runtime capabilities still require [broker approval](../extensions.md).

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

## Verify the port

The [comparison script](../../scripts/vroom-plugin-conformance.mjs) reads Git objects from a trusted local Pi clone at the [recorded revision](upstream.json). It runs the upstream required-plugin and switch decisions with the bundled folders already chosen. To regenerate expected results in memory and compare them with the committed catalog and fixtures, use Node 24 and the pinned V compiler.

```sh
node scripts/vroom-plugin-conformance.mjs ../pi --check
.tools/v/v -cc gcc test hashish/internal/roomplugins
```

The [catalog](../../hashish/internal/roomplugins/catalog.json) covers 53 dependency links across 44 plugins. The [108 comparisons](../../hashish/internal/roomplugins/testdata/pi-plugins.json) include the defaults, both switch directions for every plugin and 19 policy variations. The V tests compare state order, switch source, dependency ancestry, companion names and normalized refusal paths. Additional cases exercise missing entry points, duplicate requests, missing dependencies and a 2,048-node cycle.

This checks selection of already chosen, shipped manifests. Folder discovery, source validation, installation, loading, live updates and rollback still need runtime support. Test counts describe the upstream inventory and give no assurance that the corresponding plugin has been ported.
