// Embedded, single-request adapter for the official database drivers.
// Input is data on stdin. Never evaluate a query supplied by a product.
'use strict'
const path = require('node:path')
const env = process.env
const driver = name => require(path.join(env.HASHSTACK_DRIVERS, 'node_modules', name))

// Stop on overflow, never silently return a truncated set for approval.
async function collect(cursor, project = x => x) {
  const records = []
  let bytes = 2
  for await (const item of cursor) {
    const row = project(item)
    bytes += Buffer.byteLength(JSON.stringify(row)) + (records.length ? 1 : 0)
    if (bytes > 1024 * 1024 || records.length >= 100) throw Error()
    records.push(row)
  }
  return records
}

async function mongodb({ operation, productId, catalog, updates }) {
  const { MongoClient } = driver('mongodb')
  const uri = env.HASHSTACK_MONGODB_URI
  // Only a literal loopback development server can use plaintext.
  const local = /^mongodb:\/\/127\.0\.0\.1:\d+\/?$/.test(uri)
  const client = new MongoClient(uri, {
    ...(local ? { directConnection: true } : { tls: true }),
    serverSelectionTimeoutMS: 8000,
    timeoutMS: 12000
  })
  try {
    if (!local && (client.options.rejectUnauthorized === false || client.options.checkServerIdentity)) throw Error()
    const db = client.db(env.HASHSTACK_MONGODB_DATABASE || 'hashstack')
    if (operation === 'pull') {
      return await collect(db.collection('hashstack_records').find({ productId }, {
        projection: { _id: 0, productId: 1, system: 1, recordId: 1, outcome: 1, fields: 1 }
      }).sort({ system: 1, recordId: 1 }).limit(101))
    }
    const result = await db.collection('hashstack_catalog').replaceOne(
      { _id: productId }, { _id: productId, catalog, updates }, { upsert: true })
    if (!result.acknowledged) throw Error()
    return { productId, published: updates.length }
  } finally {
    await client.close()
  }
}

async function neo4j({ operation, productId, catalog, updates }) {
  const neo = driver('neo4j-driver')
  const uri = env.HASHSTACK_NEO4J_URI
  if (!/^(bolt|neo4j)\+s:\/\//.test(uri) && !/^bolt:\/\/127\.0\.0\.1:\d+$/.test(uri)) throw Error()
  const client = neo.driver(uri, neo.auth.basic(env.HASHSTACK_NEO4J_USER, env.HASHSTACK_NEO4J_PASSWORD), {
    connectionTimeout: 8000, maxTransactionRetryTime: 0, telemetryDisabled: true
  })
  const session = client.session({
    database: env.HASHSTACK_NEO4J_DATABASE || 'neo4j',
    defaultAccessMode: operation === 'pull' ? neo.session.READ : neo.session.WRITE
  })
  try {
    if (operation === 'pull') {
      const cursor = session.run(
        'MATCH (r:HashstackRecord {productId: $productId}) ' +
        'RETURN r.productId AS productId, r.system AS system, r.recordId AS recordId, ' +
        'r.outcome AS outcome, r.fieldsJson AS fields ' +
        'ORDER BY system, recordId LIMIT 101', { productId })
      return await collect(cursor, row => ({ ...row.toObject(), fields: JSON.parse(row.get('fields')) }))
    }
    // One transaction. Deactivate resolved items, retaining their identity for audit.
    await session.run(
      'MERGE (p:HashstackProduct {productId: $productId}) SET p.catalogJson = $catalogJson ' +
      'WITH p OPTIONAL MATCH (p)-[:HAS_UPDATE]->(old:HashstackUpdate {productId: $productId}) ' +
      'SET old.active = false WITH DISTINCT p UNWIND $updates AS item ' +
      'MERGE (u:HashstackUpdate {productId: $productId, id: item.id}) ' +
      'SET u += item, u.active = true MERGE (p)-[:HAS_UPDATE]->(u)',
      { productId, catalogJson: JSON.stringify(catalog), updates })
    return { productId, published: updates.length }
  } finally {
    await session.close()
    await client.close()
  }
}

async function run(line) {
  const request = JSON.parse(line)
  if (!['pull', 'publish'].includes(request.operation)) throw Error()
  const adapter = request.backend === 'mongodb' ? mongodb : neo4j
  const body = JSON.stringify(await adapter(request))
  if (Buffer.byteLength(body) > 1024 * 1024) throw Error()
  // V on Windows decodes each pipe chunk separately. Keep chunks ASCII so a
  // UTF-8 character split across two reads survives intact.
  process.stdout.write(Buffer.from(body).toString('base64'), () => process.exit(0))
}

// One newline-framed request so no platform-specific pipe close is required.
require('node:readline').createInterface({ input: process.stdin })
  .once('line', line => run(line).catch(() => process.exit(1)))
