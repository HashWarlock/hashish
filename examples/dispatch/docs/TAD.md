# Dispatch · Technical architecture

## Running prototype

Review `mise.toml`, run `mise trust` and `mise install`, then use `mise run test` or `mise run start`.

The [[technology:Node.js]] process binds to loopback. The HTTP adapter accepts [[api:exposes:GET /health]] and returns a JSON status without contacting another service. All other paths return 404. The contract and integration test are in docs/openapi.json and test/http.test.mjs.

## Proposed lookup

Keep the selection function pure. Given scans for a parcel, discard unconfirmed records, select the latest UTC timestamp and return a [[data:Handoff]]. Isolate the carrier client, depot tool and cache behind separate adapters. Authorize the support agent before reading the cache.

Use a two-second deadline for a live lookup. On timeout return the last confirmed scan with a stale label, subject to [[rule:data-classification]]. Never log the parcel identifier or an upstream response body. Count carrier failures and timeouts separately.

Before enabling lookup, test duplicate timestamps, missing depot names, expired records and unauthorized users. Disable lookup if cross-parcel cache reads occur. The liveness check must remain independent.
