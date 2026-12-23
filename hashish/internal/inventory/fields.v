module inventory

import encoding.utf8
import hashish.internal.model { field, sorted_keys, strings_any }
import hashish.internal.security { outcome_integer }
import json2

// Error paths contain only field names from the schema and array positions.
// Unknown keys and rejected data can themselves carry sensitive information.
fn record(value json2.Any, path string, keys []string) !map[string]json2.Any {
	if value !is map[string]json2.Any {
		return error('${path} must be an object')
	}
	obj := value.as_map()
	for key in keys {
		if key !in obj { return error('${path}.${key} is required') }
	}
	if obj.len != keys.len {
		return error('${path} has unexpected fields. Allowed fields are ${keys.join(', ')}')
	}
	return obj
}

fn collection(value json2.Any, path string) ![]json2.Any {
	if value !is []json2.Any || value.as_array().len !in 1 .. 257 {
		return error('${path} must be an array of 1 to 256 items')
	}
	return value.as_array()
}

fn flag(value json2.Any, path string) !bool {
	if value !is bool { return error('${path} must be a boolean') }
	return value.bool()
}

fn number(value json2.Any, path string, maximum int) !int {
	if !outcome_integer(value) || value.f64() < 0 || value.f64() > f64(maximum) {
		return error('${path} must be an integer from 0 to ${maximum}')
	}
	return value.int()
}

fn slug(value json2.Any, path string) !string {
	if value is string && value.len in 1 .. 65 && value[0] != `-`
		&& value[value.len - 1] != `-` && !value.contains('--')
		&& value.bytes().all(it.is_alnum() || it == `-`) {
		return value.to_lower_ascii()
	}
	return error('${path} must be 1 to 64 ASCII letters or digits with optional single hyphens between words')
}

// A contract identifies a logical artifact. It is never resolved relative to
// the host filesystem, opened as a file, or treated as a URL.
fn contract_path(value json2.Any, path string) !string {
	if value is string && value.len in 1 .. 257 {
		for part in value.split('/') {
			if part.len == 0 || !part[0].is_alnum() || part.ends_with('.')
				|| !part.bytes().all(it.is_alnum() || it in [`-`, `_`, `.`]) {
				return error('${path} needs relative path segments such as contracts/orders.v1.yaml')
			}
		}
		return value
	}
	return error('${path} must be a relative contract name of 1 to 256 bytes')
}

fn operation_name(value json2.Any, path string) !string {
	if value is string && value.len in 1 .. 257 && utf8.validate_str(value) {
		mut start := -1
		mut end := 0
		mut offset := 0
		for ch in value.runes_iterator() {
			if ch < 0x20 || (ch >= 0x7f && ch <= 0x9f) || ch in [rune(0x2028), 0x2029, 0xfeff] {
				return error('${path} must be a single line without control characters')
			}
			if !utf8.is_space(ch) {
				if start < 0 { start = offset }
				end = offset + ch.length_in_bytes()
			}
			offset += ch.length_in_bytes()
		}
		if start >= 0 { return value[start..end] }
	}
	return error('${path} must be a nonblank UTF-8 operation of 1 to 256 bytes')
}

// Operation names are case sensitive in several protocols. Strip boundary
// whitespace only and reject ambiguous duplicates after normalization.
fn operations(api map[string]json2.Any, path string) ![]json2.Any {
	list := collection(field(api, 'operations'), path)!
	mut unique := map[string]bool{}
	for i, item in list {
		name := operation_name(item, '${path}[${i}]')!
		if name in unique { return error('${path}[${i}] duplicates an earlier operation') }
		unique[name] = true
	}
	return strings_any(sorted_keys(unique.keys()))
}

fn protocol(api_type string, path string) !string {
	return match api_type {
		'openapi', 'rest' { 'http' }
		'graphql' { 'graphql' }
		'grpc' { 'grpc' }
		'asyncapi', 'event' { 'event' }
		'soap' { 'soap' }
		'websocket' { 'websocket' }
		else {
			return error('${path} must be openapi, rest, graphql, grpc, asyncapi, event, soap or websocket')
		}
	}
}

// Unknown implementations remain visible as their original slug. Do not
// infer that an unrecognized gateway means the service has no gateway.
fn gateway_family(gateway string) string {
	return match gateway {
		'none' { 'none' }
		'kong', 'tyk', 'krakend', 'apisix' { 'api-gateway' }
		'aws-api-gateway', 'azure-apim', 'apigee', 'google-api-gateway' { 'managed' }
		'istio', 'linkerd', 'consul', 'kuma' { 'service-mesh' }
		'nginx', 'envoy', 'haproxy', 'traefik', 'caddy' { 'reverse-proxy' }
		else { 'other' }
	}
}
