module connectors

import encoding.base64
import hashish.internal.contracts
import hashish.internal.keystore
import hashish.internal.model { encode, field, parse_json, str_field }
import json2
import os
import strings
import time

pub const connector_failure = 'Catalog driver failed. Check the driver installation, endpoint, permissions and data limits.'

// The operator supplies absolute paths outside the product and independent
// database credentials. Never pass through NODE_OPTIONS, NODE_PATH or unrelated
// secrets. No executable, URI or query can be supplied by an agent or record.
fn connector_environment(request map[string]json2.Any, size int) !map[string]string {
	backend := str_field(request, 'backend')
	driver := contracts.connector_driver(backend, str_field(request, 'operation'),
		str_field(request, 'productId'), size)
	required := match driver {
		contracts.driver_mongodb { ['HASHSTACK_MONGODB_URI'] }
		contracts.driver_neo4j { ['HASHSTACK_NEO4J_URI', 'HASHSTACK_NEO4J_USER', 'HASHSTACK_NEO4J_PASSWORD'] }
		else { return error('Invalid catalog request, unknown backend or request exceeds 4 MiB') }
	}
	// Resolve the entire endpoint and account from a single source. Never
	// apply a stored password to an endpoint supplied by the environment.
	stored := keystore.selected(backend)!
	credentials := if stored { keystore.integration(backend)! } else { map[string]string{} }
	mut env := map[string]string{}
	for key in required {
		value := if stored { credentials[key] } else { os.getenv(key) }
		if value.trim_space() == '' { return error('Configure ' + key) }
		env[key] = value
	}
	for key in ['HASHSTACK_' + backend.to_upper() + '_DATABASE', 'SystemRoot', 'TEMP', 'TMP', 'TMPDIR'] {
		if value := os.getenv_opt(key) { env[key] = value }
	}
	dir := os.getenv('HASHSTACK_DRIVERS')
	env['HASHSTACK_DRIVERS'] = dir
	package := if driver == contracts.driver_mongodb { 'mongodb' } else { 'neo4j-driver' }
	if !os.is_abs_path(dir) || !os.is_dir(os.join_path(dir, 'node_modules', package)) {
		return error('Set HASHSTACK_DRIVERS to the absolute path of the trusted drivers installation')
	}
	return env
}

fn connector_call(request map[string]json2.Any) !json2.Any {
	body := encode(request)
	env := connector_environment(request, body.len)!
	node := os.getenv('HASHSTACK_NODE')
	if !os.is_abs_path(node) || !os.is_file(node) {
		return error('Set HASHSTACK_NODE to the absolute path of the trusted Node executable')
	}
	mut p := os.new_process(node)
	p.set_args(['--input-type=commonjs', '--eval',
		$embed_file('@VMODROOT/connectors/bridge.cjs').to_string()])
	p.set_work_folder(env['HASHSTACK_DRIVERS'])
	p.set_environment(env)
	p.set_redirect_stdio()
	p.run()
	defer { p.close() }
	if p.pid <= 0 { return error(connector_failure) }
	p.stdin_write(body + '\n')
	timer := time.new_stopwatch()
	mut output := strings.new_builder(1024)
	// Never echo a connection string, server error or raw database response.
	for p.is_alive() {
		if !contracts.connector_in_budget(timer.elapsed().nanoseconds(), output.len) {
			p.signal_kill()
			p.wait()
			return error(connector_failure)
		}
		block := p.stdout_read()
		p.stderr_read()
		if block.len == 0 {
			time.sleep(5 * time.millisecond)
		} else {
			output.write_string(block)
		}
	}
	p.wait()
	if p.code == 0 { output.write_string(p.stdout_slurp()) }
	if !contracts.connector_in_budget(timer.elapsed().nanoseconds(), output.len) {
		return error(connector_failure)
	}
	return connector_reply(p.code, output.str())!
}

fn connector_reply(status int, payload string) !json2.Any {
	decoded := base64.decode_strict(payload) or { return error(connector_failure) }
	if !contracts.connector_payload_allowed(status, decoded.len) { return error(connector_failure) }
	return parse_json(decoded.bytestr()) or { return error(connector_failure) }
}

// The caller runs reconcile on all records before building or publishing a graph.
pub fn connector_pull(backend string, product_id string) ![]json2.Any {
	result := connector_call({
		'backend':   json2.Any(backend)
		'operation': 'pull'
		'productId': product_id
	})!
	if result !is []json2.Any || result.as_array().len > contracts.max_source_records {
		return error('Expected at most 100 source records')
	}
	for record in result.as_array() {
		if record !is map[string]json2.Any
			|| !contracts.connector_product(product_id, str_field(record.as_map(), 'productId') == product_id) {
			return error('Invalid catalog response or source product mismatch')
		}
	}
	return result.as_array()
}

pub fn connector_publish(backend string, product_id string, catalog map[string]json2.Any, updates []json2.Any) !json2.Any {
	if !contracts.connector_product(product_id, str_field(field(catalog, 'meta').as_map(), 'id') == product_id) {
		return error('Catalog product ID mismatch')
	}
	for item in updates {
		if !contracts.connector_product(product_id, str_field(item.as_map(), 'productId') == product_id)
			|| str_field(item.as_map(), 'id') == '' {
			return error('Invalid update or product ID mismatch')
		}
	}
	result := connector_call({
		'backend':   json2.Any(backend)
		'operation': 'publish'
		'productId': product_id
		'catalog':   catalog
		'updates':   updates
	})!
	if result !is map[string]json2.Any || !contracts.publication_acknowledged(product_id,
		str_field(result.as_map(), 'productId') == product_id,
		encode(field(result.as_map(), 'published')) == updates.len.str()) {
		return error(connector_failure)
	}
	return json2.Any({
		'backend':   json2.Any(backend)
		'productId': product_id
		'published': updates.len
	})
}
