# Review a product against systems of record

A source owner or ingestion job projects each relevant record into MongoDB or Neo4j. Hashish reads the projection for one product, compares the fields with its reviewed Git catalog and proposes corrections. Publishing writes the full product catalog and a stakeholder queue to the same database. A ticketing or notification worker can consume that queue. The harness never sends messages or edits the upstream records.

For local comparisons use [the Dispatch fixture](../examples/harness/compare.json). Its sample policy forbids remote catalog tools. [Sign-in](authentication.md) still requires the identity provider. Keep that policy for local evaluation.

## Install the optional drivers

Use Node.js 24 and a reviewed copy of the [connector directory](../connectors/) in an operator-controlled location. Run `npm ci --ignore-scripts` there to install the locked MongoDB and Neo4j drivers. The V binary embeds the fixed driver program. Keep both the runtime and installed drivers outside agent-writable directories.

Use [system credential storage](authentication.md#integration-credentials) for the connection URI and any username and password. Provide those variables once at import. After provisioning, set `HASHISH_MONGODB_CREDENTIAL=system` or `HASHISH_NEO4J_CREDENTIAL=system` in the trusted host in place of the connection credentials. Keep the driver paths and any database name in the launcher. Keep passwords and connection strings out of project files and shell profiles. Hashish passes the selected backend's settings to its driver and does not save them with the [OAuth session](authentication.md#session-lifecycle-and-boundaries). Restrict database privileges to the records and outputs for the products the host manages.

| Variable | Value |
| --- | --- |
| `HASHSTACK_NODE` | Absolute path of the Node executable, including `.exe` on Windows |
| `HASHSTACK_DRIVERS` | Absolute path of the directory containing the connector package and `node_modules` |
| `HASHSTACK_MONGODB_URI` | MongoDB connection URI with TLS and certificate verification |
| `HASHSTACK_MONGODB_DATABASE` | Optional, defaults to `hashstack` |
| `HASHSTACK_NEO4J_URI` | Verified TLS endpoint using `neo4j+s://` or `bolt+s://` |
| `HASHSTACK_NEO4J_USER`, `HASHSTACK_NEO4J_PASSWORD` | Neo4j credentials |
| `HASHSTACK_NEO4J_DATABASE` | Optional, defaults to `neo4j` |

Configure only the selected backend. For disposable local tests, literal `mongodb://127.0.0.1:27123` and `bolt://127.0.0.1:27687` forms allow plaintext with the chosen port. The environment selects the actual endpoint. Keep it fixed between review and publication.

## Prepare the data

For MongoDB 5+ store this document in `hashstack_records`. Dotted field names are literal keys. For Neo4j use a `HashstackRecord` node with the same string properties and encode the `fields` object as a JSON string named `fieldsJson`.

```json
{
  "productId": "dispatch",
  "system": "service-directory",
  "recordId": "svc-31",
  "outcome": "Route delivery exceptions to the current owner",
  "fields": {
    "people.productOwner.id": "retired-owner",
    "identity.name": "Dispatch"
  }
}
```

Identify records uniquely by product, system and record ID. Project one to 64 string fields per record using declared catalog paths and explicit array indexes. Use an empty string for a missing value. Omitted fields are outside the comparison. Include the complete set of records for each review. An empty set produces an empty queue. The harness fails on invalid data, more than 100 records or more than 1 MiB of compact input. Updates are limited to 3 MiB and the publication request to 4 MiB.

Use separate, dedicated output storage. For Neo4j create uniqueness constraints before allowing concurrent writers.

```cypher
CREATE CONSTRAINT hashstack_product IF NOT EXISTS
FOR (p:HashstackProduct) REQUIRE p.productId IS UNIQUE
```

```cypher
CREATE CONSTRAINT hashstack_update IF NOT EXISTS
FOR (u:HashstackUpdate) REQUIRE (u.productId, u.id) IS UNIQUE
```

## Authorize and review

After assigning a signed-in user to the appropriate agent with direct skill access, include these grants in the reviewed registry. Set each skill's `backend` to `mongodb` or `neo4j`. Grant the review skill to the analyst and restrict publishing to authorized stewards. Master access is still subject to directives and publication approval. Workflow [outcome rules](security.md) apply to node results. For direct publication, review the records and destination separately.

```json
{
  "tools": ["catalog.review", "catalog.publish"],
  "toolchains": ["v-native", "node-drivers"],
  "productManagement": ["catalog.publish"],
  "skills": {
    "review_records": {
      "description": "Compare records and propose stakeholder updates.",
      "steps": ["catalog.review"],
      "backend": "mongodb"
    },
    "publish_records": {
      "description": "Publish the reviewed catalog and stakeholder queue.",
      "steps": ["catalog.review", "catalog.publish"],
      "backend": "mongodb"
    }
  }
}
```

1. Run `hashish review` against the selected product and policy. After validating the registry, standards and target database, configure `HASHSTACK_POLICY_SHA256` and `HASHSTACK_AGENT` in the host.
2. Save `{"skill":"review_records","args":{}}` as `review.json`. Run `hashish run review.json`. Check the record count, the full catalog to be shared, observed and expected values, and stakeholder routing. A skill with steps `["catalog.review","context.build"]` and an approved `context.build` tool can also assemble a brief from the same source data.
3. Only after approval, supply the returned `reviewDigest` as `HASHSTACK_PUBLISH_SHA256` for a single invocation. Save `{"skill":"publish_records","args":{}}` as `publish.json` and run `hashish run publish.json`. Hashish re-reads the source and rejects a changed review. Keep secrets and approvals out of request files.
4. Reconcile the queue with the source owner. Repeat review and publication after the owner confirms a correction. A transport timeout can leave the commit outcome unknown. Read the destination before retrying. Repeating the same publication is idempotent.

## Consume the queue

MongoDB replaces one `hashstack_catalog` document per product in a single write. Read the current queue with `db.hashstack_catalog.findOne({_id:"dispatch"}).updates`. The `catalog` property holds the product. Store delivery receipts separately.

Neo4j stores `catalogJson` on the product and applies all updates in one transaction. Previously reported findings that have cleared remain inactive. Apply the organization's retention policy to these nodes.

```cypher
MATCH (:HashstackProduct {productId: "dispatch"})-[:HAS_UPDATE]->(u:HashstackUpdate {active: true})
RETURN u.stakeholder, u.id, u.system, u.recordId, u.field, u.issue,
       u.expected, u.observed, u.outcome
ORDER BY u.stakeholder, u.id
```

Use `id` as a stable work item key and track changes to its values. Resolve `stakeholder` from the reviewed catalog. Route `unassigned` items for manual triage. Treat source values as untrusted data in downstream tools. Protect output storage and access logs as carefully as the source catalog.
