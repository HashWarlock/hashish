module hashish

import hashish.internal.contracts
import json2
import os
import rand
import time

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
    if (this.productId === "reviewed") return yield {
      productId:"reviewed", system:"CRM", recordId:"1", outcome:"Routing",
      fields:{"identity.name":"stale"}
    }
    yield {productId:this.productId}
  }
  replaceOne({_id}, {catalog,updates}, {upsert}) {
    assert.equal(this.name, "hashstack_catalog")
    assert.equal(_id,catalog.meta.id)
    assert.equal(updates[0].observed, _id === "reviewed" ? "stale" : "😀")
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
	check_publication_review()!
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

// Exercise the real review and publish path against the local driver above.
fn check_publication_review() ! {
	h := Harness{
		broker:  Broker{
			product_id: 'reviewed'
			pin:        sha('policy')
			master:     'operator'
			agents:     {
				'operator': []string{}
			}
			skills:     {
				'review': Skill{ steps: ['catalog.review'], backend: 'mongodb' }
				'write':  Skill{ steps: ['catalog.review', 'catalog.publish'], backend: 'mongodb' }
			}
		}
		product: parse_json('{"meta":{"id":"reviewed"},"identity":{"name":"Fresh"}}')!.as_map()
	}
	args := map[string]json2.Any{}
	host := Host{ actor: 'operator' }
	review := h.invoke(host, 'review', args)!
	pin := str_field(review.as_map(), 'reviewDigest')
	assert valid_principal(pin)
	if _ := h.invoke(host, 'write', args) {
		assert false, 'Missing operator approval allowed publication'
	} else {
		assert err.msg().contains('HASHSTACK_PUBLISH_SHA256')
	}
	approved := Host{ ...host, publish: pin }
	changed := Harness{ ...h, broker: Broker{ ...h.broker, pin: sha('changed policy') } }
	if _ := changed.invoke(approved, 'write', args) {
		assert false, 'A stale review allowed publication'
	} else {
		assert err.msg().contains('Review digest mismatch')
	}
	result := h.invoke(approved, 'write', args)!
	assert field(result.as_map(), 'published').int() == 1
}

fn test_connector_routing_and_approval_boundaries() {
	pin := sha('review')
	for backend in ['mongodb', 'neo4j', 'sql', ''] {
		known := backend in ['mongodb', 'neo4j']
		for action in ['pull', 'publish', 'replace', ''] {
			driver := contracts.connector_driver(backend, action, 'orders', 4194304)
			assert (driver != 0) == (known && action in ['pull', 'publish'])
		}
		assert contracts.connector_driver(backend, 'pull', '', 1) == 0
		assert contracts.connector_driver(backend, 'publish', 'orders', 4194305) == 0
		assert contracts.publication_allowed('catalog.review', backend, pin, true) == known
		assert !contracts.publication_allowed('catalog.compare', backend, pin, true)
		assert !contracts.publication_allowed('catalog.review', backend, '', true)
		assert !contracts.publication_allowed('catalog.review', backend, pin, false)
	}
}

fn test_connector_response_and_reconciliation_limits() {
	assert contracts.connector_in_budget(20 * time.second, 1398104)
	assert !contracts.connector_in_budget(20 * time.second + 1, 0)
	assert !contracts.connector_in_budget(1, 1398105)
	assert contracts.connector_payload_allowed(0, 1048576)
	assert !contracts.connector_payload_allowed(0, 1048577)
	assert !contracts.connector_payload_allowed(0, 0)
	assert !contracts.connector_payload_allowed(1, 100)
	assert !contracts.publication_acknowledged('', true, true)
	assert !contracts.publication_acknowledged('orders', false, true)
	assert !contracts.publication_acknowledged('orders', true, false)
	assert contracts.source_batch_allowed(100, 1048576)
	assert !contracts.source_batch_allowed(100, 1048577)
	assert !contracts.source_fields_allowed(false, 1)
	assert contracts.source_fields_allowed(true, 64)
	assert !contracts.source_fields_allowed(true, 65)
	assert contracts.source_value_allowed(256, true, 8192, false)
	assert !contracts.source_value_allowed(257, true, 0, false)
	assert !contracts.source_value_allowed(1, true, 1, true)
	assert contracts.source_issue(true, true, true) == contracts.missing_catalog
}

fn test_connector_frames_require_canonical_base64_and_success() ! {
	assert connector_reply(0, 'e30=')! is map[string]json2.Any
	for invalid in ['', 'e30', 'e31=', 'e30=\n', '!!!!', 'bm90IGpzb24='] {
		if _ := connector_reply(0, invalid) {
			assert false, invalid
		} else {
			assert err.msg() == connector_failure
		}
	}
	if _ := connector_reply(1, 'e30=') {
		assert false
	}
}
