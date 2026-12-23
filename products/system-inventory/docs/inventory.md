# Inventory v1 output contract

The `hashish pipeline inventory` command emits one JSON object. The receiving product uses [[api:exposes:Inventory v1]] to start planning. Retain the complete document when passing it between commands.

| Member | Meaning |
| --- | --- |
| `schema` | The exact string `hashish.system-inventory/v1`. |
| `services` | Services ordered by normalized ID. Each preserves the [manifest fields](input.md) with normalized slugs and sorted operation names. Three additional fields appear on each service. |
| `services[].api.protocol` | Protocol derived from the declared API type. |
| `services[].gateway.family` | Gateway family derived from the implementation name. |
| `services[].digest` | Content digest of the individual normalized service. |
| `digest` | Content digest of the entire report, including each service digest. |

## API protocols

| API type | Protocol |
| --- | --- |
| `openapi`, `rest` | `http` |
| `graphql` | `graphql` |
| `grpc` | `grpc` |
| `asyncapi`, `event` | `event` |
| `soap` | `soap` |
| `websocket` | `websocket` |

## Gateway families

| Gateway type | Family |
| --- | --- |
| `none` | `none` |
| `kong`, `tyk`, `krakend`, `apisix` | `api-gateway` |
| `aws-api-gateway`, `azure-apim`, `apigee`, `google-api-gateway` | `managed` |
| `istio`, `linkerd`, `consul`, `kuma` | `service-mesh` |
| `nginx`, `envoy`, `haproxy`, `traefik`, `caddy` | `reverse-proxy` |
| Any other valid slug | `other` |

An unknown gateway keeps its normalized type so a reviewer can identify it. An unsupported API type fails validation because delivery needs a recognized protocol.

## Reading the portfolio fixture

The [sample portfolio](../../fixtures/portfolio.json) declares `orders` as OpenAPI behind Kong and `shipping` as gRPC behind Istio. The first becomes `http` with gateway family `api-gateway`. The second retains `grpc` with gateway family `service-mesh`. The `orders` service lists its GET operation first after sorting, even though the source lists POST first.

## Change detection

Hashish computes SHA-256 over its canonical JSON representation of the object with its own `digest` member omitted. Object keys sort by UTF-8 bytes. Arrays retain their order after normalization. Digests use the `sha256:` prefix and lowercase hexadecimal. A digest detects changed content relative to a trusted copy. Verify the producer and evidence separately.

[Delivery Pipeline](../../delivery-pipeline/docs/input.md) validates this representation again. Regenerate it from the manifest after corrections.
