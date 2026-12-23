# System Inventory technical architecture

System Inventory uses the [native inventory module](../../../hashish/internal/inventory) inside Hashish. The product directory is a catalog. Build the executable from the repository root using the [shared build instructions](../../../README.md). The [runtime manifest](runtime.json) records the reviewed V revision. When changing the compiler, review the root `mise.toml`, this manifest and its catalog pin together.

## Execute the boundary

Run these commands from the repository root with the built executable on your path. Use a shell that writes UTF-8 JSON. Store reports from a real portfolio in a private working directory.

```sh
hashish pipeline inventory products/fixtures/portfolio.json > inventory.json
hashish pipeline delivery inventory.json
```

After a successful first command, the file contains the complete [inventory document](inventory.md). If conversion fails, discard any empty or incomplete redirected file. The portfolio fixture intentionally triggers blocked delivery with exit status 2. Use `products/fixtures/ready.json` for a passing example.

The integrated `hashish pipeline run products/fixtures/portfolio.json --root products/delivery-pipeline` command also retains run versions under the selected product. Protect that directory with local filesystem access controls.

## Native data flow

1. [[component:Manifest reader]] validates the [input contract](input.md). Object members are required and unexpected fields are rejected. Do not include request bodies, authentication material or connection strings.
2. [[component:Service normalizer]] applies explicit classification tables, rejects duplicate service IDs and operation labels after normalization, and orders the results. The operation labels remain inert text.
3. [[component:Inventory validator]] reconstructs the report from its constituent declarations. The delivery consumer checks the derived values and content digests before it plans a service.

The catalog graph and Vroom documents have their own lifecycles. A catalog sync indexes approved design and policy records. It does not import manifests into room conversations.

## Verification

Run `.tools/v/v test hashish/internal/inventory` in a bootstrapped checkout. Exercise these cases when changing the schema.

| Change | Expected observation |
| --- | --- |
| Reverse the operation order | The normalized report remains identical. |
| Add an ID that differs from an existing ID only in letter case | The manifest fails validation. |
| Set failed tests above the total | The manifest fails validation. |
| Report one failure among ten tests | The inventory records the measurement and delivery evaluates it. |
| Change a derived family in a saved report | Delivery rejects the report before planning. |

See the [network boundary](network.mmd) and [[adr:0001-versioned-inventory]].
