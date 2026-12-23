module engine

import encoding.base64
import hashish.internal.broker { Broker, Skill }
import hashish.internal.connectors { connector_publish, connector_pull }
import hashish.internal.model { encode, field, parse_json, sha, str_field, valid_principal }
import hashish.internal.telemetry { RunTrace, audit_report, metrics, prometheus }
import json2
import os
import rand
import time

// With Node available, exercise the actual embedded adapter against driver
// stand-ins. No installed package or database connection is required.
fn test_connectors_isolate_credentials_and_serialize_data() ! {
	node := os.find_abs_path_of_executable('node') or { return }
	path := os.join_path(os.temp_dir(), 'hashstack-connector-' + rand.uuid_v4())
	os.mkdir(path, mode: 0o700)!
	env := os.environ()
	settings := {
		'HASHISH_MONGODB_CREDENTIAL': ''
		'HASHISH_NEO4J_CREDENTIAL':   ''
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
	check_split_connector_frame(node, path)!
	catalog := parse_json('{"meta":{"id":"orders"}}')!.as_map()
	update := parse_json('{"productId":"orders","id":"a","observed":"😀"}')!
	for backend in ['mongodb', 'neo4j'] {
		assert connector_pull(backend, 'orders')!.len == 1
		result := connector_publish(backend, 'orders', catalog, [update])!.as_map()
		assert field(result, 'published').int() == 1
	}
	check_publication_review(path)!
	for id in ['wrong', 'large'] {
		if _ := connector_pull('mongodb', id) {
			assert false
		}
	}
	if _ := connector_pull('neo4j', 'bad') {
		assert false
	} else {
		assert err.msg() == connectors.connector_failure
	}
}

// Keep stdin open until the adapter exits, just like connector_call. Force
// the first byte of a four-byte character to end the first 4096-byte read.
fn check_split_connector_frame(node string, path string) ! {
	mut env := {
		'HASHSTACK_DRIVERS':     path
		'HASHSTACK_MONGODB_URI': 'mongodb://127.0.0.1:27123'
	}
	$if windows { env['SystemRoot'] = os.getenv('SystemRoot') }
	mut p := os.new_process(node)
	p.set_args(['--input-type=commonjs', '--eval',
		$embed_file('@VMODROOT/connectors/bridge.cjs').to_string()])
	p.set_environment(env)
	p.set_work_folder(path)
	p.set_redirect_stdio()
	p.run()
	defer { p.close() }
	assert p.pid > 0
	prefix := '{"backend":"mongodb","operation":"pull","productId":"'
	frame := ' '.repeat(4095 - prefix.len) + prefix + '😀"}\r\n'
	p.stdin_write(frame[..4096])
	p.stdin_write(frame[4096..])
	timer := time.new_stopwatch()
	for p.is_alive() {
		if timer.elapsed() > 20 * time.second {
			p.signal_kill()
			p.wait()
			return error('Connector did not finish a CRLF frame with stdin open')
		}
		time.sleep(5 * time.millisecond)
	}
	p.wait()
	assert p.code == 0
	assert p.stdout_slurp() == base64.encode_str('[{"productId":"😀"}]')
}

fn publication_host(root string, approval string) Host {
	return Host{
		actor:   'operator'
		publish: approval
		trace:   RunTrace{root, rand.uuid_v4(), 'anonymous'}
	}
}

// Inspect just this request. Neither the approval nor the returned evidence
// may enter the activity stream, even when the driver rejects the request.
fn publication_events(host Host) ![]string {
	trace := host.trace
	report := audit_report(trace.root, trace.user, trace.id, 100)!
	body := encode(report)
	for sensitive in ['mongodb://', 'private', 'CRM', 'Routing', 'identity.name', 'stale', 'Fresh'] {
		assert !body.contains(sensitive)
	}
	if host.publish != '' {
		assert !body.contains(host.publish)
	}
	mut events := []string{}
	for item in field(report.as_map(), 'events').as_array().reverse() {
		row := item.as_map()
		assert str_field(row, 'trace') == trace.id
		assert str_field(row, 'user') == trace.user
		action := str_field(row, 'action')
		if action.starts_with('tool.') || action.starts_with('connector.') {
			assert str_field(row, 'agent') == host.actor
			events << action + ' ' + str_field(row, 'outcome')
		}
	}
	return events
}

// Exercise the real review and publish path against the local driver above.
fn check_publication_review(root string) ! {
	h := Harness{
		root:    root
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
	host := publication_host(root, '')
	review := h.invoke(host, 'review', args)!
	pin := str_field(review.as_map(), 'reviewDigest')
	assert valid_principal(pin)
	pull := ['tool.catalog.review started', 'connector.mongodb.pull started',
		'connector.mongodb.pull success', 'tool.catalog.review success']
	assert publication_events(host)! == pull
	missing := publication_host(root, '')
	if _ := h.invoke(missing, 'write', args) {
		assert false, 'Missing operator approval allowed publication'
	} else {
		assert err.msg().contains('HASHSTACK_PUBLISH_SHA256')
	}
	assert publication_events(missing)! == ['tool.catalog.publish denied']
	stale := publication_host(root, pin)
	changed := Harness{ ...h, broker: Broker{ ...h.broker, pin: sha('changed policy') } }
	if _ := changed.invoke(stale, 'write', args) {
		assert false, 'A stale review allowed publication'
	} else {
		assert err.msg().contains('Review digest mismatch')
	}
	mut rejected := pull.clone()
	rejected << 'tool.catalog.publish denied'
	assert publication_events(stale)! == rejected
	approved := publication_host(root, pin)
	result := h.invoke(approved, 'write', args)!
	assert field(result.as_map(), 'published').int() == 1
	mut published := pull.clone()
	published << ['tool.catalog.publish started', 'connector.mongodb.publish started',
		'connector.mongodb.publish success', 'tool.catalog.publish success']
	assert publication_events(approved)! == published

	foreign := Harness{ ...h, broker: Broker{ ...h.broker, product_id: 'wrong' } }
	invalid := publication_host(root, '')
	if _ := foreign.invoke(invalid, 'review', args) {
		assert false, 'Accepted a record from a different product'
	}
	assert publication_events(invalid)! == ['tool.catalog.review started',
		'connector.mongodb.pull started', 'connector.mongodb.pull failure',
		'tool.catalog.review failure']

	// Four successful connector operations and one rejected reply. Denied
	// publications never call the driver and count only at the tool layer.
	text := prometheus(metrics(root, 'anonymous', '')!)!
	assert text.contains('hashish_actions_total{category="connector",outcome="success"} 4\n')
	assert text.contains('hashish_actions_total{category="connector",outcome="failure"} 1\n')
	assert text.contains('hashish_actions_total{category="tool",outcome="denied"} 2\n')
	assert !text.contains('mongodb')
}
