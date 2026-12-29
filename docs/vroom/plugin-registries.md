# Plugin registries

A product team can offer a review command alongside the organization's default. In the [V example](../../examples/vroom/plugin-registry/main.v), Inventory and Platform register the same key in reverse alphabetical order. Inventory handles the first review. After Inventory leaves, the same command reaches Platform.

```sh
.tools/v/v -cc gcc run examples/vroom/plugin-registry
```

```text
Review   |  inventory before platform
Billing  |  Inventory reviewed the release.
Billing  |  Platform reviewed the release.
```

## Host integration

1. Call `hashish.open_vroom_registry(principal, product, room, kind, authorize)!` once for the signed-in principal, product, Vroom and registry. Use the principal digest and room UUID from the authenticated host. The registry is in memory. Rebuild it from the approved installations after restart.
2. Supply a trusted `authorize` callback. It receives a `VroomRegistryCheck` containing that scope, the action, the contributor and the declarations. Check membership, plugin activation and exact broker approval. Return a positive generation and an exclusive Unix deadline in milliseconds. Rotate the generation whenever an authorization changes, including temporary revocation. A default grant denies access.
3. Assign each plugin and optional local object type on the host. Register one list of `VroomRegistryItem` values per pair. A reference identifies a trusted host implementation. Keep executable code, request bodies, secrets and credentials outside the table. Never take a plugin identity or grant from chat.
4. Keep the returned `VroomRegistration` for the life of that facet or local object. Call `replace(items)!` for a change, keep the new ticket, and call `remove()!` on failure, restart or unload. An old ticket cannot edit or remove a replacement. Losing approval retires a registration when the host checks it. A stale registration cannot become active by restoring the old grant.
5. Call `read()!` for the current entries and conflict reports. A conflict names the key and contributing plugins. The owner's object type and position are available on each entry. A failed read grants no permission to reuse a previous result. Call `close()!` when the session ends.

The host checks `register` for each live declaration and `read` for each view. It checks `invoke` before calling a command or opening a link and again on return. A command runs outside the table lock. A replacement, withdrawal or lost grant during the call suppresses its output. The native handler must authorize any writes at commit time. Vroom cannot undo a write the handler already made. Overlapping or reentrant table operations fail closed.

## Composition

[Chord](registries.md) orders contributions by plugin and then by object type, with the facet first. The host assigns names of up to 256 lowercase ASCII letters, digits or characters from `-./@_`. Keys are limited to 128 ASCII characters. The host accepts up to 256 owners per registry and 64 items per list. Single-value registries take exactly one item. A reference is a printable ASCII identifier of up to 256 bytes. The native host resolves these identifiers. It does not execute contributed source.

| Registry | Result |
| --- | --- |
| ServerRuntime, WorkerRuntime | Host-owned runtime labels. A plugin cannot replace them. |
| WorkerRunners, PageRoot | First entry. Every later entry reports a conflict. |
| WorkerRunnerWraps | Every wrapper in plugin order. Apply the first innermost. |
| WorkerRefusals | Last entry per key at the key's first position. |
| LinkOpened | Start each approved hook independently. Close the returned link once to release successful hooks in opening order. A failed hook or disposer reports its owner and leaves later hooks running. A hook revoked during setup is released immediately. |
| PageHeadScripts | Always-run references followed by signed-out references, in table order within each group. A signed-in renderer must skip entries marked `signed_out`. |
| ConfigFiles | Every candidate grouped by name. Report all owners of a repeated name. The configuration reader chooses the incumbent. |
| ServerCommands | First command per name. Report the later owners. |
| WorkerBusy | Sum nonnegative counts. Reject a sum above the safe integer limit of 9,007,199,254,740,991. |
| Components | Resolve plain values and replacements separately. The first explicit replacement wins over a plain entry. Repeating a token within one class of one contribution keeps its last value. |
| PageConnection | First state, defaulting to `connecting`. Other permitted values are `connected` and `waiting`. |
| LinkBase, KeyLog | First present reference. An empty reference represents an absent entry. |
| Commands | First declaration by ID. A duplicate in one setup is also reported. Report malformed default shortcuts on winners only. Hosts can supply up to 32 bindings of 128 bytes each. |
| KeyRules, CommandMenu | First contribution, without a duplicate report. |
| ThingPages, WorkspacePages, RequestViews, PersonViews, GroupViews, ModalRoutes | First declaration by key. Report subsequent declarations. |
| InterfaceHeadings | Group by interface, retaining one heading per plugin and reporting a repeat by that plugin. |
| RequestTypes | Last local declaration in one record, then first owner across records. |
| PiSettings | First by part, sorted by order with stable ties. |
| PageHolds | Flatten in table order, with the plugin name and local position as the key. |
| MakeElsewhere | First per kind, silently. |

## Verification scope

The [comparison](../../scripts/vroom-facet-registries-conformance.mjs) executes pinned server, worker, page and selected Things composers using local stand-ins for runtime dependencies. The [V tests](../../hashish/internal/roomregistry/registry_test.v) replay the same insertions and removals, including objects sharing a plugin name. They check all 245 snapshots, 36 shortcuts and six hook events. See the [measurements](quality.md#plugin-registries) and [source index](comparisons.md).

Acceptance row 06.10 now cites [the server registry tests](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/server.test.ts#L124). Its former [loader test](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/testing-register.test.ts) covers TypeScript imports. The plugin test API remains open in 06.12. This native host covers contribution lifetimes and composition. The browser renderer, remote installation, and interactions inside individual bundled plugins have separate acceptance criteria.
