module security

import hashish.internal.contracts
import hashish.internal.model { field, parse_json, str_field }
import hashish.internal.telemetry { RunTrace, audit_report }
import json2
import os
import rand

fn test_only_an_unbroken_sequence_of_passes_can_complete() {
	for total in 1 .. 129 {
		mut approved := 0
		mut done := false
		for index in 0 .. total {
			failed, accepted := contracts.checks_advance(total, approved, index, false)
			assert failed == -1 && !accepted
			retry, recovered := contracts.checks_advance(total, failed, index, true)
			assert retry == -1 && !recovered
			for wrong in [index - 1, index + 1] {
				invalid, completed := contracts.checks_advance(total, approved, wrong, true)
				assert invalid == -1 && !completed
			}
			approved, done = contracts.checks_advance(total, approved, index, true)
			assert approved == index + 1
			assert done == (approved == total)
		}
		extra, repeated := contracts.checks_advance(total, approved, total, true)
		assert extra == -1 && !repeated
	}
	empty, vacuous := contracts.checks_advance(0, 0, 0, true)
	assert empty == -1 && !vacuous
	last, finished := contracts.checks_advance(max_int, max_int - 1, max_int - 1, true)
	assert last == max_int && finished
}

fn test_rule_pack_scope_and_measurement_boundaries() {
	assert contracts.security_pack_count_valid(false, 0)
	assert !contracts.security_pack_count_valid(false, 1)
	assert !contracts.security_pack_count_valid(true, 0)
	assert contracts.security_pack_count_valid(true, 1)
	assert contracts.security_pack_count_valid(true, 16)
	assert !contracts.security_pack_count_valid(true, 17)
	for kind in ['input', 'context', 'agent', 'security', 'output', 'exit'] {
		assert contracts.contextual_check_allowed('recordedSteps', kind, '$', 2) == (kind == 'exit')
		assert contracts.contextual_check_allowed('pageMatch', kind, '$', 2) == (kind == 'output')
		assert contracts.contextual_check_allowed('evidenceMatch', kind, '$', 2) == (kind in [
			'agent',
			'output',
		])
	}
	assert !contracts.contextual_check_allowed('recordedSteps', 'exit', 'item', 2)
	assert !contracts.contextual_check_allowed('pageMatch', 'output', '$', 3)
	assert !contracts.measured_outcome_matches('maxBytes', 0, 0)
	assert contracts.measured_outcome_matches('maxBytes', 16777216, 16777216)
	assert !contracts.measured_outcome_matches('maxBytes', 16777216, 16777217)
	assert !contracts.measured_outcome_matches('maxBytes', 16777217, 1)
	assert !contracts.measured_outcome_matches('minItems', 65536, 65535)
	assert contracts.measured_outcome_matches('minItems', 65536, 65536)
	assert !contracts.measured_outcome_matches('minItems', 65537, max_int)
	assert !contracts.measured_outcome_matches('unknown', 1, 1)
}

// Compile the same policy shape used for local packs, varying only the checks.
fn page_limit_agent(limits []int) !SecurityAgent {
	mut pack := parse_json($embed_file('@VMODROOT/examples/harness/department.json').to_string())!.as_map().clone()
	mut control := field(pack, 'controls').as_array()[0].as_map().clone()
	mut rules := []json2.Any{}
	for index, limit in limits {
		rules << parse_json('{"id":"cap-${index}","kind":"output","outcome":"released-record",
			"check":{"op":"maxBytes","path":"page","value":${limit}}}')!
	}
	control['rules'] = rules
	pack['controls'] = [json2.Any(control)]
	validate_pack('department', pack)!
	node := parse_json('{"id":"result","kind":"output","outcome":"released-record"}')!.as_map()
	return compile_security('test', 'guard', {
		'local:department': json2.Any(pack)
	}, {
		'inspect': [node]
	})
}

fn test_rule_compilation_honors_the_execution_bound() ! {
	assert !contracts.ruleset_bound(0, 0, true, true, true)
	assert !contracts.ruleset_bound(129, 129, true, true, true)
	assert !contracts.ruleset_bound(1, 1, true, false, true)
	assert !contracts.ruleset_bound(1, 1, false, true, true)
	assert !contracts.ruleset_bound(1, 1, true, true, false)
	agent := page_limit_agent([]int{len: 128, init: 1})!
	assert agent.rules['inspect/result'].len == 128
	assert contracts.ruleset_bound(128, 128, true, true, true)
	if _ := page_limit_agent([]int{len: 129, init: 1}) {
		assert false
	} else {
		assert err.msg().contains('Too many rules')
	}
}

fn test_rule_enforcement_stops_at_first_denial_and_rejects_manifest_drift() ! {
	root := os.join_path(os.temp_dir(), 'hashish-rules-' + rand.uuid_v4())
	os.mkdir_all(root)!
	defer { os.rmdir_all(root) or {} }
	trace := RunTrace{root, 'rules', 'anonymous'}
	data := parse_json('{"page":"abc"}')!
	node := parse_json('{"id":"result","kind":"output","outcome":"released-record"}')!.as_map()
	guard := page_limit_agent([4, 2, 4])!
	for key in ['kind', 'outcome'] {
		mut changed := node.clone()
		changed[key] = 'other'
		guard.enforce('inspect', changed, data, json2.null, [], [], trace) or {
			assert err.msg().contains('approved manifest')
			continue
		}
		assert false, 'Changed node selected the original rules'
	}
	mut denial := ''
	guard.enforce('inspect', node, data, json2.null, [], [], trace) or { denial = err.msg() }
	assert denial.contains('department.cap-1 denied')
	events := field(audit_report(root, '', 'rules', 10)!.as_map(), 'events').as_array()
	assert events.len == 2
	assert str_field(events[0].as_map(), 'action') == 'rule.department.cap-1'
	assert str_field(events[0].as_map(), 'outcome') == 'denied'
	assert str_field(events[1].as_map(), 'outcome') == 'success'
	rules := guard.rules['inspect/result']
	replaced := SecurityRule{ ...rules[1], check: rules[0].check }
	for altered in [[rules[0], rules[2]], [rules[2], rules[0], rules[0]],
		[rules[0], replaced, rules[2]]] {
		inconsistent := SecurityAgent{
			...guard
			rules: {
				'inspect/result': altered
			}
		}
		inconsistent.enforce('inspect', node, data, json2.null, [], [], trace) or {
			assert err.msg().contains('approved manifest')
			continue
		}
		assert false, 'An unreviewed list of passing checks was accepted'
	}
}
