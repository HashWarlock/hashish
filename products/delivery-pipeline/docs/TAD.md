# Delivery Pipeline technical architecture

The [delivery module](../../../hashish/internal/delivery) runs in the native Hashish CLI. The product directory contains catalog records for that shared implementation. Build from the [repository root](../../../README.md). The [runtime manifest](runtime.json) records the reviewed V revision. Review the root `mise.toml`, manifest and catalog pin together when changing the compiler.

## Execution paths

Run from the repository root with the built executable on your path. The standalone command accepts the [validated inventory](input.md) and writes a delivery report to standard output.

```sh
hashish pipeline delivery inventory.json
```

For a versioned review, start with the raw manifest. Select the same root for each command so the reader opens the correct history.

```sh
hashish pipeline run products/fixtures/portfolio.json --root products/delivery-pipeline
hashish pipeline history --root products/delivery-pipeline
hashish pipeline latest --root products/delivery-pipeline
```

The portfolio fixture intentionally exits with status 2 after saving a blocked report. Use `products/fixtures/ready.json` for a passing run. The integrated command persists a combined inventory and delivery snapshot in `.hashstack/pipelines.sqlite` under the selected root. Repeating identical input and rules against the same latest snapshot keeps one version. `hashish pipeline show <digest>` retrieves the selected snapshot when given the same root. Protect local reports, exports and the database as internal evidence.

## Tracing a decision

Each service has six stages. The API stage consumes the normalized service. The gateway and backend stages depend on the API result. Security and quality each depend on the gateway and backend results. Exit depends on both checks. See the [dependency diagram](network.mmd).

For each stage, `needs` maps prerequisite IDs to their output digests. `inputDigest` covers the canonical object with `serviceDigest` and `needs`. The `outputDigest` covers the stage result. A change to the source service therefore changes the input fingerprint even if a stage still returns the same result. Separate guidance records identify the stage, applicable controls and decision digest.

## Verification

Run `.tools/v/v test hashish/internal/delivery` in a bootstrapped checkout. Verify that every operation index appears exactly once in a route and once in a handler group. For an otherwise passing service, check coverage of 79 and 80 percent, latency of 500 and 501 ms, and zero tests with zero failures. For an internal service using mutual TLS, disabling TLS must block delivery even when the service is private.

The [output contract](delivery.md) lists the gates and issue codes. See [[adr:0001-separate-readiness-gates]] for the rationale.
