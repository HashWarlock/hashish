module hashish

import os
import rand

fn test_connectors_reject_invalid_scope_before_launch() ! {
	if _ := connector_pull('sql', 'orders') {
		assert false
	}
	catalog := parse_json('{"meta":{"id":"orders"}}')!.as_map()
	if _ := connector_publish('mongodb', 'other', catalog, []) {
		assert false
	}
	if _ := connector_publish('neo4j', 'orders', catalog, [parse_json('{"productId":"other","id":"a"}')!]) {
		assert false
	}
}

// With Node available, exercise the actual embedded adapter against driver
// stand-ins. No installed package or database connection is required.
fn test_connectors_isolate_credentials_and_serialize_data() ! {
	node := os.find_abs_path_of_executable('node') or { return }
	path := os.join_path(os.temp_dir(), 'hashstack-connector-' + rand.uuid_v4())
	os.mkdir(path, mode: 0o700)!
	env := os.environ()
	settings := {
		'HASHSTACK_DRIVERS':        path
		'HASHSTACK_NODE':           node
		'HASHSTACK_MONGODB_URI':    'mongodb://127.0.0.1:27123'
		'HASHSTACK_NEO4J_URI':      'bolt://127.0.0.1:27687'
		'HASHSTACK_NEO4J_USER':     'tester'
		'HASHSTACK_NEO4J_PASSWORD': 'private'
		'NODE_OPTIONS':             '--invalid'
	}
	defer {
		for key, _ in settings {
			if key in env { os.setenv(key, env[key], true) } else { os.unsetenv(key) }
		}
		os.rmdir_all(path) or {}
	}
	for key, value in settings { os.setenv(key, value, true) }
	for name in ['mongodb', 'neo4j-driver'] {
		os.mkdir_all(os.join_path(path, 'node_modules', name))!
	}
	os.write_file(os.join_path(path, 'node_modules', 'mongodb', 'index.js'), r'
const assert = require("node:assert/strict")
assert.equal(process.env.HASHSTACK_NEO4J_PASSWORD, undefined)
assert.equal(process.env.NODE_OPTIONS, undefined)
exports.MongoClient = class {
  constructor(uri) { assert.equal(uri, "mongodb://127.0.0.1:27123") }
  db() { return this }
  collection(name) { this.name = name; return this }
  find({productId}) {
    assert.equal(this.name, "hashstack_records")
    this.productId = productId
    return this
  }
  sort() { return this }
  limit(n) { assert.equal(n,101); return this }
  *[Symbol.iterator]() {
    if (this.productId === "wrong") return yield {productId:"foreign"}
    if (this.productId === "large") return yield* Array(101).fill({productId:"large"})
    yield {productId:this.productId}
  }
  replaceOne({_id}, {catalog,updates}, {upsert}) {
    assert.equal(this.name, "hashstack_catalog")
    assert.equal(_id,catalog.meta.id)
    assert.equal(updates[0].observed,"😀")
    return {acknowledged:upsert}
  }
  close() {}
}')!
	os.write_file(os.join_path(path, 'node_modules', 'neo4j-driver', 'index.js'), r'
const assert = require("node:assert/strict")
assert.equal(process.env.HASHSTACK_MONGODB_URI,undefined)
exports.auth = {basic: (user,pass) => assert.equal(pass,"private")}
exports.driver = () => exports
exports.session = () => exports
exports.close = () => {}
exports.run = (query,params) => {
  assert(!query.includes(params.productId))
  if(params.productId === "bad") throw Error(process.env.HASHSTACK_NEO4J_PASSWORD)
  if(query.startsWith("MATCH")) return [{
    toObject:()=>({productId:params.productId}), get:()=>"{}"}]
  assert(query.includes("MERGE"))
  assert.equal(JSON.parse(params.catalogJson).meta.id,params.productId)
  assert.equal(params.updates[0].observed,"😀")
}')!
	catalog := parse_json('{"meta":{"id":"orders"}}')!.as_map()
	update := parse_json('{"productId":"orders","id":"a","observed":"😀"}')!
	for backend in ['mongodb', 'neo4j'] {
		assert connector_pull(backend, 'orders')!.len == 1
		result := connector_publish(backend, 'orders', catalog, [update])!.as_map()
		assert field(result, 'published').int() == 1
	}
	for id in ['wrong', 'large'] {
		if _ := connector_pull('mongodb', id) {
			assert false
		}
	}
	if _ := connector_pull('neo4j', 'bad') {
		assert false
	} else {
		assert err.msg() == connector_failure
	}
}
