module references

import hashish.internal.model { field, render, sorted_keys, str_field, valid_digest }
import json2
import strconv

pub struct Address {
pub:
	uri      string
	product  string
	room     string
	kind     string
	revision int
	hash     string
	path     []string
}

const invalid = 'Invalid Vroom reference'

fn product_name(value string) bool {
	return value.len in 1 .. 129 && !value.starts_with('-') && !value.ends_with('-')
		&& !value.contains('--') && value.bytes().all((it >= `a` && it <= `z`) || it.is_digit() || it == `-`)
}

fn room_id(value string) bool {
	if value.len != 36 { return false }
	for i, ch in value {
		if i in [8, 13, 18, 23] {
			if ch != `-` { return false }
		} else if !ch.is_digit() && (ch < `a` || ch > `f`) {
			return false
		}
	}
	return true
}

// These identifiers never go through URL decoding, a network client or
// the filesystem. Reject aliases before comparing against an approved link.
pub fn parse(uri string) !Address {
	if uri.len > 256 || !uri.starts_with('vroom://') { return error(invalid) }
	parts := uri[8..].split('/')
	if (parts.len !in [2, 4] && (parts.len < 5 || parts.len > 12 || parts[2] != 'context')) || !product_name(parts[0]) || !room_id(parts[1]) {
		return error(invalid)
	}
	address := Address{ uri: uri, product: parts[0], room: parts[1] }
	if parts.len == 2 { return address }
	kind := parts[2]
	if kind == 'context' {
		hash := 'sha256:' + parts[3]
		if parts.len < 5 || !valid_digest(hash) { return error(invalid) }
		for key in parts[4..] {
			if key.len == 0 || key.len > 64 || !key.bytes().all(it.is_alnum() || it == `-` || it == `_`) {
				return error(invalid)
			}
		}
		return Address{ ...address, kind: kind, hash: hash, path: parts[4..].clone() }
	}
	if kind == 'record' {
		hash := 'sha256:' + parts[3]
		if !valid_digest(hash) { return error(invalid) }
		return Address{ ...address, kind: kind, hash: hash }
	}
	if kind !in ['entry', 'summary'] || parts[3].len > 10 { return error(invalid) }
	n := strconv.parse_int(parts[3], 10, 32) or { return error(invalid) }
	if n <= 0 || n.str() != parts[3] { return error(invalid) }
	return Address{ ...address, kind: kind, revision: int(n) }
}

pub fn room(product string, id string) !Address {
	if !product_name(product) || !room_id(id) { return error(invalid) }
	return parse('vroom://' + product + '/' + id)!
}

pub fn inputs(values []json2.Any) ![]Address {
	if values.len < 1 || values.len > 12 { return error(invalid) }
	mut by_uri := map[string]Address{}
	for item in values {
		if item !is string { return error(invalid) }
		address := parse(item.str())!
		if address.kind == '' || address.uri in by_uri { return error(invalid) }
		by_uri[address.uri] = address
	}
	mut ordered := []Address{}
	for uri in sorted_keys(by_uri.keys()) { ordered << by_uri[uri] }
	return ordered
}

// A source policy can constrain its own product as well. An explicitly
// empty list denies all exports. Never infer a grant from a URL prefix.
pub fn validate_policy(product string, principal map[string]json2.Any) ! {
	if 'referenceGrants' !in principal { return }
	mut seen := map[string]bool{}
	for grant in field(principal, 'referenceGrants').as_array() {
		source := parse(str_field(grant.as_map(), 'reference'))!
		target := parse(str_field(grant.as_map(), 'to'))!
		key := source.uri + '>' + target.uri
		if source.kind == '' || source.product != product || target.kind != '' || key in seen {
			return error('Invalid Vroom reference grant')
		}
		seen[key] = true
	}
}

pub fn granted(principal map[string]json2.Any, reference string, to string) bool {
	if 'referenceGrants' !in principal { return false }
	return field(principal, 'referenceGrants').as_array().any(str_field(it.as_map(), 'reference') == reference
		&& str_field(it.as_map(), 'to') == to)
}

// Only one scalar from the exact path. Never fall back to an enclosing
// object or follow an edge when a field is absent or has changed type.
pub fn scalar(data json2.Any, path []string) !string {
	if path.len == 0 || path.len > 8 { return error(invalid) }
	mut value := data
	for key in path {
		current := value
		if current is map[string]json2.Any {
			value = current.as_map()[key] or { return error(invalid) }
		} else if current is []json2.Any {
			i := strconv.parse_int(key, 10, 32) or { return error(invalid) }
			if i < 0 || i.str() != key || i >= current.as_array().len { return error(invalid) }
			value = current.as_array()[int(i)]
		} else {
			return error(invalid)
		}
	}
	if value is map[string]json2.Any || value is []json2.Any || value is json2.Null {
		return error(invalid)
	}
	if value is string { return value }
	return render(value, .canonical)
}
