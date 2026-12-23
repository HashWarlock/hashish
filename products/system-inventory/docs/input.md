# Service manifest v1

Supply one UTF-8 JSON object in a local file of at most 8 MiB to `hashish pipeline inventory <input.json>`. The root requires the integer `version` equal to 1 and a `services` array with 1 to 256 items. Every field in this example is required. Do not add undeclared fields.

```json
{
  "version": 1,
  "services": [{
    "id": "parcel-status",
    "stack": "go",
    "api": {
      "type": "openapi",
      "contract": "contracts/parcel.v1.yaml",
      "operations": ["GET /parcels/{id}", "POST /parcels"]
    },
    "gateway": {"type": "kong", "public": true, "tls": true},
    "backend": {"type": "http", "store": "postgresql"},
    "security": {"auth": "oidc", "critical": 0},
    "quality": {"coverage": 91, "tests": 80, "failed": 0, "latencyMs": 230}
  }]
}
```

| Field | Acceptance rule |
| --- | --- |
| `id`, `stack`, `backend.type`, `backend.store`, `gateway.type` | Use 1 to 64 ASCII letters and digits with optional single hyphens between words. Values normalize to lowercase. Service IDs must be unique after normalization. |
| `api.type` | Use a supported type from the [protocol table](inventory.md). |
| `api.contract` | Use a logical relative path of 1 to 256 bytes with slash-separated segments. Start each segment with an ASCII letter or digit. Other characters may be ASCII letters, digits, dots, underscores and hyphens. A segment cannot end with a dot. |
| `api.operations` | Supply 1 to 256 distinct single-line labels, each 1 to 256 UTF-8 bytes. Labels must contain visible text. Control characters and line separators are prohibited. Boundary whitespace is trimmed. Case is significant. |
| `gateway.public`, `gateway.tls` | Supply JSON booleans. Use gateway type `none` to declare that there is no gateway. |
| `security.auth` | Choose `oidc`, `oauth2`, `mtls`, `api-key` or `none`. Declare the mechanism only. |
| `security.critical`, `quality.tests`, `quality.failed`, `quality.latencyMs` | Use integers between 0 and 2,147,483,647 inclusive. Failed tests cannot exceed the test count. Report latency in milliseconds. |
| `quality.coverage` | Use an integer percentage between 0 and 100 inclusive. |

The complete normalized report, including derived fields and digests, must fit in 4 MiB of compact JSON. Divide larger portfolios into separate manifests and track all batches during review.

The [portfolio fixture](../../fixtures/portfolio.json) exercises several stacks. For an invalid manifest, correct the field indicated by the validation error at the source and rerun the command.
