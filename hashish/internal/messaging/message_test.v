module messaging

import hashish.internal.model { field, parse_json, sha, valid_digest }
import json2

fn sample_address() Address {
	return Address{'run-1', 'group-1', 'triage', 'urgent-route', 'score', 'expedite', sha('approved')}
}

fn test_snapshot_is_typed_and_isolated_from_producer_and_consumers() ! {
	address := sample_address()
	fields := {
		'urgent': json2.Any('boolean')
		'info':   json2.Any('object')
	}
	mut info := {
		'queue': json2.Any('expedite')
	}
	msg := create(address, fields, {
		'info':   json2.Any(info)
		'urgent': true
	})!
	info['queue'] = 'changed'
	assert valid_digest(msg.id)
	assert valid_digest(msg.schema_id)
	assert msg.payload_hash == sha('{"info":{"queue":"expedite"},"urgent":true}')
	assert msg.timestamp > 0
	first := msg.deliver(address, {
		'info':   json2.Any('object')
		'urgent': 'boolean'
	})!
	assert field(first, 'urgent') == json2.Any(true)
	mut nested := field(first, 'info').as_map()
	assert field(nested, 'queue') == json2.Any('expedite')
	nested['queue'] = 'also changed'
	second := msg.deliver(address, fields)!
	assert field(field(second, 'info').as_map(), 'queue') == json2.Any('expedite')
}

fn test_reject_wrong_address_schema_and_altered_envelope() ! {
	a := sample_address()
	fields := {
		'urgent': json2.Any('boolean')
	}
	msg := create(a, fields, {
		'urgent': json2.Any(true)
	})!
	for changed in [
		Address{ ...a, trace_id: 'run-2' },
		Address{ ...a, correlation_id: 'group-2' },
		Address{ ...a, workflow_id: 'other' },
		Address{ ...a, edge_id: 'standard-route' },
		Address{ ...a, source_node: 'other' },
		Address{ ...a, target_node: 'standard' },
		Address{ ...a, policy_digest: sha('different') },
	] {
		if _ := msg.deliver(changed, fields) {
			assert false, 'Message reached another route'
		}
	}
	for changed in [
		EdgeMessage{ ...msg, address: Address{ ...a, source_node: 'other' } },
		EdgeMessage{ ...msg, timestamp: msg.timestamp + 1 },
		EdgeMessage{ ...msg, id: sha('other') },
		EdgeMessage{ ...msg, schema_id: sha('other') },
		EdgeMessage{ ...msg, payload_hash: sha('other') },
		EdgeMessage{ ...msg, payload: '{"urgent":false}' },
	] {
		if _ := changed.deliver(a, fields) {
			assert false, 'Corrupt message reached a consumer'
		}
	}
	if _ := msg.deliver(a, {
		'urgent': json2.Any('string')
	}) {
		assert false, 'Delivery ignored a changed schema'
	}
}

fn test_creation_requires_a_valid_route_and_exact_nonempty_shape() {
	a := sample_address()
	fields := {
		'urgent': json2.Any('boolean')
	}
	payload := {
		'urgent': json2.Any(false)
	}
	for invalid in [
		Address{ ...a, trace_id: '' },
		Address{ ...a, correlation_id: 'bad label' },
		Address{ ...a, workflow_id: 'Unknown' },
		Address{ ...a, edge_id: '' },
		Address{ ...a, source_node: a.target_node },
		Address{ ...a, policy_digest: 'unapproved' },
	] {
		if _ := create(invalid, fields, payload) {
			assert false
		}
	}
	empty := map[string]json2.Any{}
	if _ := create(a, empty, empty) {
		assert false
	}
	for invalid in [empty, {
		'other': json2.Any(true)
	}, {
		'urgent': json2.Any('false')
	}, {
		'urgent': json2.Any(false)
		'extra':  json2.Any(0)
	}] {
		if _ := create(a, fields, invalid) {
			assert false
		}
	}
}

fn test_delivery_rejects_numbers_changed_by_json_decoding() ! {
	a := sample_address()
	fields := {
		'priority': json2.Any('integer')
	}
	valid := create(a, fields, {
		'priority': json2.Any(-1)
	})!
	assert field(valid.deliver(a, fields)!, 'priority').i64() == -1
	msg := create(a, fields, {
		'priority': json2.Any(i64(9007199254740993))
	})!
	if delivered := msg.deliver(a, fields) {
		assert field(delivered, 'priority').i64() == 9007199254740993
	}
}

fn test_receiver_rechecks_shape_independently_of_digest_checks() ! {
	a := sample_address()
	fields := {
		'ids': json2.Any('array')
	}
	valid := create(a, fields, parse_json('{"ids":[1,2]}')!.as_map())!
	assert field(valid.deliver(a, fields)!, 'ids').as_array().len == 2
	for body in ['{"ids":"1,2"}', '{"other":true}', '{"ids":[],"other":true}', '[]', 'bad'] {
		hash := sha(body)
		changed := EdgeMessage{
			...valid
			payload:      body
			payload_hash: hash
			id:           a.message_id(valid.timestamp, valid.schema_id, hash)
		}
		if _ := changed.deliver(a, fields) {
			assert false, 'Incorrectly typed payload delivered'
		}
	}
}
