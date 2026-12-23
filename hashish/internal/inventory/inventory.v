// System Inventory consumes metadata only. No contract, route or backing
// service in a submission can trigger file access or a network request.
module inventory

import hashish.internal.model { digest, encode, field, render, sorted_keys, str_field }
import hashish.internal.security { outcome_integer, outcome_matches }
import json2

pub const schema = 'hashish.system-inventory/v1'
const max_bytes = 4 * 1024 * 1024
const count_limit = 2147483647

fn api_metadata(input json2.Any, path string, checking bool) !json2.Any {
	mut keys := ['type', 'contract', 'operations']
	if checking { keys << 'protocol' }
	api := record(input, path, keys)!
	kind := slug(field(api, 'type'), path + '.type')!
	wire := protocol(kind, path + '.type')!
	if checking && str_field(api, 'protocol') != wire {
		return error('${path}.protocol disagrees with API type')
	}
	return {
		'type':       json2.Any(kind)
		'contract':   contract_path(field(api, 'contract'), path + '.contract')!
		'operations': operations(api, path + '.operations')!
		'protocol':   wire
	}
}

fn gateway_metadata(input json2.Any, path string, checking bool) !json2.Any {
	mut keys := ['type', 'public', 'tls']
	if checking { keys << 'family' }
	gateway := record(input, path, keys)!
	kind := slug(field(gateway, 'type'), path + '.type')!
	family := gateway_family(kind)
	if checking && str_field(gateway, 'family') != family {
		return error('${path}.family disagrees with gateway type')
	}
	return {
		'type':   json2.Any(kind)
		'public': flag(field(gateway, 'public'), path + '.public')!
		'tls':    flag(field(gateway, 'tls'), path + '.tls')!
		'family': family
	}
}

fn backend_metadata(input json2.Any, path string) !json2.Any {
	backend := record(input, path, ['type', 'store'])!
	return {
		'type':  json2.Any(slug(field(backend, 'type'), path + '.type')!)
		'store': slug(field(backend, 'store'), path + '.store')!
	}
}

fn security_metadata(input json2.Any, path string) !json2.Any {
	posture := record(input, path, ['auth', 'critical'])!
	auth := slug(field(posture, 'auth'), path + '.auth')!
	if auth !in ['oauth2', 'oidc', 'mtls', 'api-key', 'none'] {
		return error('${path}.auth must be oauth2, oidc, mtls, api-key or none')
	}
	return {
		'auth':     json2.Any(auth)
		'critical': number(field(posture, 'critical'), path + '.critical', count_limit)!
	}
}

fn quality_metadata(input json2.Any, path string) !json2.Any {
	quality := record(input, path, ['coverage', 'tests', 'failed', 'latencyMs'])!
	tests := number(field(quality, 'tests'), path + '.tests', count_limit)!
	return {
		'coverage':  json2.Any(number(field(quality, 'coverage'), path + '.coverage', 100)!)
		'tests':     tests
		'failed':    number(field(quality, 'failed'), path + '.failed', tests)!
		'latencyMs': number(field(quality, 'latencyMs'), path + '.latencyMs', count_limit)!
	}
}

fn service(input json2.Any, path string, checking bool) !map[string]json2.Any {
	mut keys := ['id', 'stack', 'api', 'gateway', 'backend', 'security', 'quality']
	if checking { keys << 'digest' }
	raw := record(input, path, keys)!
	mut result := {
		'id':       json2.Any(slug(field(raw, 'id'), path + '.id')!)
		'stack':    slug(field(raw, 'stack'), path + '.stack')!
		'api':      api_metadata(field(raw, 'api'), path + '.api', checking)!
		'gateway':  gateway_metadata(field(raw, 'gateway'), path + '.gateway', checking)!
		'backend':  backend_metadata(field(raw, 'backend'), path + '.backend')!
		'security': security_metadata(field(raw, 'security'), path + '.security')!
		'quality':  quality_metadata(field(raw, 'quality'), path + '.quality')!
	}
	fingerprint := digest(result)
	if checking && str_field(raw, 'digest') != fingerprint {
		return error('${path}.digest does not match the normalized service')
	}
	result['digest'] = fingerprint
	// An altered spelling or reordered operation list can normalize to the
	// same digest. Require the original service to already be canonical.
	if checking && render(input, .canonical) != render(result, .canonical) {
		return error('${path} is not canonical. Normalize the source inventory again')
	}
	return result
}

fn inventory_report(input json2.Any, checking bool) !json2.Any {
	keys := if checking { ['schema', 'services', 'digest'] } else { ['version', 'services'] }
	doc := record(input, 'inventory', keys)!
	if checking {
		if str_field(doc, 'schema') != schema {
			return error('Expected inventory schema ${schema}')
		}
	} else if !outcome_integer(field(doc, 'version')) || field(doc, 'version').f64() != 1 {
		return error('Expected inventory.version 1')
	}
	list := collection(field(doc, 'services'), 'services')!
	mut services := map[string]json2.Any{}
	mut last := ''
	mut used := 0
	for i, raw in list {
		path := 'services[${i}]'
		item := service(raw, path, checking)!
		id := str_field(item, 'id')
		if id in services {
			return error('${path}.id duplicates another service after normalization')
		}
		if checking && id < last { return error('Inventory services must be sorted by id') }
		last = id
		used += encode(item).len
		if used > max_bytes { return error('Split the inventory into reports of at most 4 MiB') }
		services[id] = json2.Any(item)
	}
	if checking && str_field(doc, 'digest').len != 71 {
		return error('Expected inventory.digest from a normalized report')
	}
	// Inspect the supplied metadata only after rejecting unknown fields,
	// unsupported types and unbounded arrays and strings.
	if !outcome_matches('noCredentials', json2.Any(json2.null), input) {
		return error('Remove credentials from service metadata and operation names')
	}
	mut rows := []json2.Any{cap: list.len}
	for id in sorted_keys(services.keys()) { rows << services[id]! }
	mut result := {
		'schema':   json2.Any(schema)
		'services': json2.Any(rows)
	}
	fingerprint := digest(result)
	if checking && str_field(doc, 'digest') != fingerprint {
		return error('Inventory digest does not match the services')
	}
	result['digest'] = fingerprint
	if encode(result).len > max_bytes {
		return error('Split the inventory into reports of at most 4 MiB')
	}
	return json2.Any(result)
}

// normalize produces canonical service metadata and a deterministic report.
// Unsafe deployment characteristics remain visible for downstream decisions.
pub fn normalize(input json2.Any) !json2.Any {
	return inventory_report(input, false)
}

// validate rederives every field from the source facts and compares both
// digest levels. These digests check consistency. Establish publisher identity separately.
pub fn validate(report json2.Any) !json2.Any {
	return inventory_report(report, true)
}
