module messaging

import hashish.internal.contracts
import hashish.internal.model { digest, parse_json, plan_field, plan_id, render, sha, strings_any, valid_digest }
import hashish.internal.schema { schema_type }
import json2
import time

// The orchestrator supplies the address from the approved workflow and run.
pub struct Address {
pub:
	trace_id       string
	correlation_id string
	workflow_id    string
	edge_id        string
	source_node    string
	target_node    string
	policy_digest  string
}

// Keep one canonical snapshot. Neither a producer retaining a nested map nor
// a consumer changing its copy can change a message that is in flight.
pub struct EdgeMessage {
	payload string
pub:
	id           string
	address      Address
	timestamp    i64 // UTC milliseconds since the Unix epoch
	schema_id    string
	payload_hash string
}

fn run_label(value string) bool {
	return value.len in 1 .. 129 && value.bytes().all(it.is_alnum() || it in [`-`, `_`, `:`, `.`])
}

fn (a Address) valid() bool {
	return run_label(a.trace_id) && run_label(a.correlation_id) && plan_id(a.workflow_id)
		&& plan_id(a.edge_id) && plan_id(a.source_node) && plan_id(a.target_node)
		&& a.source_node != a.target_node && valid_digest(a.policy_digest)
}

// The digest detects accidental changes within a run. Authorization remains
// with the broker. Encode boundaries explicitly even for opaque run labels.
fn (a Address) message_id(timestamp i64, schema_id string, payload_hash string) string {
	return digest(strings_any(['edge-v1', a.trace_id, a.correlation_id, a.workflow_id, a.edge_id,
		a.source_node, a.target_node, a.policy_digest, timestamp.str(), schema_id, payload_hash]))
}

fn matches_schema(fields map[string]json2.Any, payload map[string]json2.Any) bool {
	mut matches := 0
	for key, kind in fields {
		value := payload[key] or { continue }
		if plan_field(key) && kind is string && kind != 'null' && schema_type(value, kind) {
			matches++
		}
	}
	return contracts.message_shape(fields.len, payload.len, matches)
}

pub fn create(address Address, fields map[string]json2.Any, payload map[string]json2.Any) !EdgeMessage {
	if !address.valid() || !matches_schema(fields, payload) {
		return error('Invalid edge address or payload')
	}
	body := render(payload, .canonical)
	schema_id := digest(fields)
	payload_hash := sha(body)
	timestamp := time.utc().unix_milli()
	return EdgeMessage{
		payload:      body
		id:           address.message_id(timestamp, schema_id, payload_hash)
		address:      address
		timestamp:    timestamp
		schema_id:    schema_id
		payload_hash: payload_hash
	}
}

pub fn (msg EdgeMessage) deliver(expected Address, fields map[string]json2.Any) !map[string]json2.Any {
	id := expected.message_id(msg.timestamp, msg.schema_id, msg.payload_hash)
	if !contracts.message_admitted(expected.valid(), msg.address == expected, msg.timestamp,
		msg.schema_id == digest(fields), msg.payload_hash == sha(msg.payload), msg.id == id) {
		return error('Invalid edge envelope')
	}
	value := parse_json(msg.payload) or { return error('Invalid edge payload') }
	// A number that loses precision during decoding must never reach a worker.
	if value !is map[string]json2.Any || !matches_schema(fields, value.as_map())
		|| render(value, .canonical) != msg.payload {
		return error('Invalid edge payload')
	}
	return value.as_map()
}
