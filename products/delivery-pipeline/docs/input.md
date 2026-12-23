# Inventory v1 consumer contract

Delivery Pipeline accepts the complete JSON document produced by [[external:system-inventory]]. Run the two commands separately when transferring evidence between teams. Run them from the repository root using a shell that writes UTF-8.

```sh
hashish pipeline inventory products/fixtures/portfolio.json > inventory.json
hashish pipeline delivery inventory.json
```

Run the second command only if the first succeeded. The [producer contract](../../system-inventory/docs/inventory.md) defines API protocol and gateway family mappings. The raw manifest has a `version` field. Delivery requires a normalized report with these top-level members.

| Member | Check before planning |
| --- | --- |
| `schema` | Must equal `hashish.system-inventory/v1`. |
| `services` | Must contain 1 to 256 canonical services sorted by unique normalized ID. Each includes `id`, `stack`, `api`, `gateway`, `backend`, `security`, `quality` and `digest`. |
| `digest` | Must match the canonical inventory, including its per-service digests. |

The consumer rederives `api.protocol` and `gateway.family`, verifies the normalized operation order and recomputes each service digest. It rejects undeclared fields, duplicate IDs, invalid measurements and inconsistent digests. The CLI accepts local JSON files up to 8 MiB. The normalized inventory is limited to 4 MiB of compact JSON including all digests.

A structurally invalid report stops processing. Regenerate it from the corrected source. A valid report containing disappointing measurements proceeds to the [readiness gates](delivery.md). Use the producer's review process to verify who measured those values and how recently.

The integrated `hashish pipeline run` command accepts a raw manifest, constructs the inventory and invokes the same consumer. Its saved snapshot contains both documents. Pass the inventory component alone when invoking the standalone delivery command.
