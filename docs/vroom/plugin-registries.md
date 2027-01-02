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

## Keyboard shortcuts

The [native example](../../hashish/shortcut_test.v) binds a split command to `mod+k s`. A person presses Ctrl+K then S on Windows or Linux, or ⌘K then S on an Apple device. The same example withdraws the registration and checks that the shortcut no longer reaches the handler.

- Open a `.commands` registry for the current user and room. Supply up to 32 default shortcuts per command. Call `bindings(rules, apple)` to see the active keys, their display labels and problems. A preview conveys no permission to invoke a command.
- Supply changes in `VroomKeyRules` by command ID, in device policy, host and personal order (`admin`, `pi`, `person`). Each change removes canonical spellings, then puts new keys ahead of inherited ones. Invalid additions or removals reject that entire change for that command. A layer allows 32 additions and 32 removals per command. At most 4,096 keys may remain active.
- Send presses to `record_vroom_shortcut` only when editing a shortcut. Use the same monotonic millisecond clock for both presses. Keep the returned state on `recorded`. Enter commits, Escape cancels and `leave` keeps normal field handling. A second press may complete the shortcut through 1,000 ms. Reset the state on focus or account changes.
- Pass one or two completed presses only from the active command scope to `shortcut(rules, apple, presses, handler)`. Exclude ordinary typing, password entry and repeated events at the host. V ignores prevented events, modifiers alone and input method composition. A match uses the first eligible personal, host, device or default binding, in that order. The registry rechecks live access before the call and before releasing the result.

The native registry supports string bindings and physical codes such as `[KeyA]`. It keeps no key history. The desktop [dashboard editor](dashboard.md#personal-dashboard-shortcuts) handles personal tile actions. Platform-specific command declarations, the full Pi editor and browser menu integration remain outside this comparison.

### Store and dispatch keys

Use `read_vroom_key_entries` to validate a whole personal preference before replacing it. Each command has up to 50 additions and 50 removals. A bad entry rejects the import. Use `edit` to add, drop an own key, remove, restore or reset. Compare edits with `changes_to` and serialize a private copy with `export_json`. An empty argument string means no argument. The text `null` binds JSON null.

Open `open_vroom_key_files` once for trusted absolute admin and host directories. The admin directory is optional. The reader loads `keybindings.json` from each and merges the admin’s `keybindings.d/*.json` in name order. Each layer accepts at most 1 MiB, 64 levels and 128 drop-ins. The reader verifies directory identity and rechecks the caller’s grant. Use `read` or `wait` to collect defaults, `inspect` for an owner report and `close` on shutdown. A parse failure can reuse that file’s last valid contents. An unreadable source holds the previous layer. A settled deletion forgets the source.

Pass the shared and personal layers to `key_preview` and `shortcut_with_args`. The preview excludes arguments. Only the selected registration receives them after access checks. Shared files are visible to authorized members. Keep credentials in the system keystore. See the [public example](../../hashish/shortcut_test.v) and [measurements](quality.md#command-preferences-and-recovery).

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
| PreferenceViews, PreferenceSections, ProfileRows | First by preference name, section name or profile part. Report every duplicate with both owners, including repeats from one plugin. |

## Verification scope

The [comparison](../../scripts/vroom-facet-registries-conformance.mjs) executes pinned server, worker, page and selected Things composers using local stand-ins for runtime dependencies. The [V tests](../../hashish/internal/roomregistry/registry_test.v) replay the same insertions and removals, including objects sharing a plugin name. They check all 245 snapshots, 36 shortcuts and six hook events. The [preference comparison](../../scripts/vroom-personal-preferences-conformance.mjs) adds 21 snapshots for the three personal registries. Register a reference to a trusted component under `.preference_views`, `.preference_sections` or `.profile_rows`. A preference key can have 256 bytes. The other two registries use the usual 128-byte limit. See the [measurements](quality.md#plugin-registries) and [source index](comparisons.md).

Acceptance row 06.10 now cites [the server registry tests](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/server.test.ts#L124). Its former [loader test](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/test/testing-register.test.ts) covers TypeScript imports. The plugin test API remains open in 06.12. This native host covers contribution lifetimes and composition. The browser renderer, remote installation, and interactions inside individual bundled plugins have separate acceptance criteria.
