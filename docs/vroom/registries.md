# Hand off a release between product teams

The [V example](../../examples/vroom/registry/main.v) starts with two teams that both cover Billing. Billing owns the release. When it withdraws, Platform takes over. The release stays on hold until a single update clears the open finding and adds the approval.

```sh
.tools/v/v -cc gcc run examples/vroom/registry
```

```text
Billing  |  Billing team  |  Hold
Billing  |  Platform  |  Hold
Billing  |  Platform  |  Ship
```

The example detaches the observer before reopening a finding. That last write produces no fourth line.

## Build a view

1. Create one `hashish.new_vroom_state()` per trusted host. Call `state.registry('product.owners')!` to create or reuse its registry. The host checks product access, assigns plugin identities and installs trusted callbacks. Keep the registry and writable handles private. A team name in a table grants no permissions.
2. Use `contribute` for JSON or `follow` for a signal from the same host. The identity is the plugin name and an optional object type. The empty type denotes a plugin-wide contribution. Use `remove()` on the returned handle to withdraw it. A second removal cannot withdraw a replacement.
3. Choose a single provider. Use `serve_index` to combine a map of keys and an optional list of items, or `serve` with a pure synchronous V function. Plugin name, then object type, determine row order. The plugin-wide row comes first. For duplicate keys, the first contributor wins. Equal integer ranks keep table order. Rows retain their plugin, optional type and original contract version. The index exposes `table`, `keyed` pairs and `ordered` items.
4. Call `view(version)!` to obtain a read-only signal. Install `accept_input` and `accept_reader` separately before serving if older versions need conversion. A reader cannot infer compatibility from an input upgrade. Newer versions are refused. Removing a provider drops its adapters and invalidates every result that relied on it.
5. Use `state.writable` for a changing fact. Pass its `signal()` and other signals to `state.derive`. Submit several writes with `state.commit([a.write(x), b.write(y)])!`. Validation precedes publication. The last assignment to a repeated source wins. An unwatched value computes on demand.

## Observe and recover

An observation includes the initial JSON snapshot. Each callback receives `value`, `failed` or `ended`. Inspect `failed()!` if a registry has a last good result. When composition or a reader conversion fails, `read()` can still return that result while all its owners remain. A downstream calculation excludes failed inputs. Retiring a required owner removes even a fallback several registries away. Healing delivers the current value even if it equals the earlier one.

Callbacks receive detached data. Keep them short. A competing operation during dispatch returns a busy error. A callback may detach an observer, including itself. Detaching stops future deliveries and allows an in-flight callback to finish. `close()!` ends remaining observers and releases the host's state. Repeated close and dispose calls are safe.

Call `publish()!` to check for unserved registries. `reports()!` drains up to 256 events, including conflict keys and plugin names. Keep them within the product boundary. Callback error text and contribution values stay out of reports. `counts()!` includes dropped reports, computations, compositions and conversions.

## Scope

This in-process API uses JSON values and compares their encoded bytes, including key order. It accepts positive versions up to 9,007,199,254,740,991. A host has up to 4,096 nodes. Each registry allows 256 contributors and 4,096 combined index items. A commit accepts 1 to 256 writes. A node allows 256 inputs and 256 observers. JSON values have a 1 MiB limit. Dependency cycles are rejected when adding an edge. Evaluation stops beyond 128 levels.

Persist decisions in [Vroom documents](documents.md) and rebuild live views after a restart. The host controls authorization and scheduling. This API does not load external code or implement Pi's plugin lifecycle, parked readers, asynchronous iterators or JavaScript object identity.

See the [pinned comparison](../../scripts/vroom-registries-conformance.mjs), [V tests](../../hashish/internal/chord/live_registry_test.v), [proof scope](../platforms.md#formal-verification) and [timing method](quality.md#registry-contributions-and-reactive-batches).
