module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { field, sha, valid_principal }
import hashish.internal.schema { schema_integer }
import json2
import strconv

fn meter_key(user string) !string {
	if !valid_principal(user) { return error('Signed-in Vroom principal required') }
	return 'usage-' + sha(user)[7..]
}

fn empty_usage() map[string]json2.Any {
	return {
		'responses': json2.Any(i64(0))
		'inputTokens': json2.Any(i64(0))
		'outputTokens': json2.Any(i64(0))
	}
}

fn sum_usage(total map[string]json2.Any, delta map[string]json2.Any) !map[string]json2.Any {
	if total.len != 3 || delta.len != 3 { return error('Invalid Vroom usage document') }
	mut next := empty_usage()
	for name in ['responses', 'inputTokens', 'outputTokens'] {
		current, invalid := schema_integer(field(total, name))
		added, outside := schema_integer(field(delta, name))
		if invalid != 0 || outside != 0 { return error('Invalid Vroom usage counter') }
		value := contracts.durable_counter(current, added)
		if value < 0 { return error('Invalid or overflowing Vroom usage counter') }
		next[name] = value
	}
	return next
}

// Chord decodes dynamic JSON numbers through json2.Any. Preserve the
// entire i64 range in storage as canonical decimal strings while exposing
// integer counters at the public boundary.
fn stored_usage(total map[string]json2.Any) json2.Any {
	mut encoded := map[string]json2.Any{}
	for key, value in total { encoded[key] = value.i64().str() }
	return encoded
}

fn usage_document(value json2.Any) !map[string]json2.Any {
	if value !is map[string]json2.Any || value.as_map().len != 3 {
		return error('Invalid Vroom usage document')
	}
	mut decoded := empty_usage()
	for name in ['responses', 'inputTokens', 'outputTokens'] {
		raw := field(value.as_map(), name)
		if raw !is string || raw.str().len !in 1 .. 20 { return error('Invalid Vroom usage count') }
		count := strconv.parse_int(raw.str(), 10, 64) or { return error('Invalid Vroom usage count') }
		if count < 0 || count.str() != raw.str() { return error('Invalid Vroom usage count') }
		decoded[name] = count
	}
	return decoded
}

// Each room records only its own accepted responses. A fork inherits the
// transcript but never the parent's meter. No provider attempts, prompts
// or model text are copied into this private document.
fn updated_usage(snapshot chord.Snapshot, key string, result map[string]json2.Any) !json2.Any {
	previous := if key in snapshot.docs { usage_document(field(snapshot.docs, key))! } else { empty_usage() }
	return stored_usage(sum_usage(previous, {
		'responses': json2.Any(i64(1))
		'inputTokens': field(result, 'inputTokens')
		'outputTokens': field(result, 'outputTokens')
	})!)
}

pub fn usage(root string, product string, user string) !json2.Any {
	validate_scope(product)!
	key := meter_key(user)!
	mut total := empty_usage()
	for snapshot in chord.list(root, product, key)! {
		total = sum_usage(total, usage_document(field(snapshot.docs, key))!)!
	}
	return total
}
