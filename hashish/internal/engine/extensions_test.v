module engine

import hashish.internal.broker { Broker }
import hashish.internal.extensions { Manifest }
import hashish.internal.model { encode, field, sha }
import hashish.internal.telemetry { RunTrace }
import json2
import os
import rand
import time

fn test_only_host_data_reaches_connector_and_exporter() ! {
	root := os.join_path(os.temp_dir(), 'hs-scope-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	h := Harness{ root: root, broker: Broker{ product_id: 'dispatch' } }
	own := RunTrace{root, 'trace1', sha('caller')}
	other := RunTrace{root, 'trace2', sha('someone else')}
	own.event('agent', 'skill.own', '', 'success', time.new_stopwatch())!
	other.event('agent', 'skill.hidden', '', 'denied', time.new_stopwatch())!
	host := Host{ user: own.user, trace: own }
	injected := {
		'user':      json2.Any(other.user)
		'productId': json2.Any('another')
	}
	assert encode(h.worker_input(host, 'connector', injected)!) == '{"productId":"dispatch"}'
	payload := h.worker_input(host, 'exporter', injected)!
	assert payload.keys() == ['metrics']
	summary := field(field(payload, 'metrics').as_map(), 'summary').as_map()
	assert field(summary, 'events').int() == 1
	assert field(summary, 'denied').int() == 0
	for key in [own.user, other.user, 'trace1', 'trace2', 'hidden', 'skill.own'] {
		assert !encode(payload).contains(key)
	}
}

fn test_credential_in_model_evidence_is_blocked_before_transport() {
	worker := Manifest{
		name: 'ext.model-fixture'
		kind: 'tool'
		input: {
			'prompt': json2.Any('string')
			'requestId': json2.Any('string')
			'context': json2.Any('object')
		}
		output: {
			'text': json2.Any('string')
			'model': json2.Any('string')
			'inputTokens': json2.Any('integer')
			'outputTokens': json2.Any('integer')
		}
	}
	input := {
		'requestId': json2.Any('request')
		'prompt': json2.Any('Read the latest catalog')
		'context': json2.Any({ 'evidence': json2.Any([json2.Any('GH_TOKEN=fixture')]) })
	}
	for inference in [false, true] {
		if _ := execute_worker(worker, input, inference, extensions.ignore_preview, extensions.ignore_delta) {
			assert false
		} else {
			assert err.msg() == 'Model request contains a potential credential'
		}
	}
}

fn retry_budget() map[string]json2.Any {
	return {
		'enabled': json2.Any(true)
		'maxRetries': json2.Any(3)
		'baseDelayMs': json2.Any(2000)
		'maxAgentDelayMs': json2.Any(60000)
	}
}

fn test_generation_retry_budget_must_match_approval() {
	policy := retry_budget()
	task := {'retryPolicy': json2.Any(policy)}
	assert same_retry_policy(task, policy)
	assert same_retry_policy({}, {})
	assert !same_retry_policy(task, {})
	assert !same_retry_policy({}, policy)
	assert !same_retry_policy({'retryPolicy': json2.Any('')}, {})
	mut changed := retry_budget()
	changed['maxRetries'] = 8
	assert !same_retry_policy({'retryPolicy': json2.Any(changed)}, policy)
	changed = retry_budget()
	changed['baseDelayMs'] = 1
	assert !same_retry_policy({'retryPolicy': json2.Any(changed)}, policy)
}

fn test_private_job_scope_follows_approval_and_request_across_leases() ! {
	room := rand.uuid_v4()
	slot := rand.uuid_v4()
	mut task := {
		'actor':             json2.Any('mapper@a')
		'policyDigest':      json2.Any(sha('approved'))
		'provider':          json2.Any('ext.model-wait')
		'modelId':           json2.Any('local')
		'id':                json2.Any(rand.uuid_v4())
		'providerRequestId': json2.Any(rand.uuid_v4())
	}
	scope := job_scope('billing', room, task, slot)!
	task['lease'] = rand.uuid_v4()
	assert job_scope('billing', room, task, slot)! == scope
	assert job_scope('orders', room, task, slot)! != scope
	assert job_scope('billing', rand.uuid_v4(), task, slot)! != scope
	assert job_scope('billing', room, task, rand.uuid_v4())! != scope
	for key, changed in {
		'actor':             'mapper@b'
		'policyDigest':      sha('changed')
		'provider':          'ext.other'
		'modelId':           'remote'
		'id':                rand.uuid_v4()
		'providerRequestId': rand.uuid_v4()
	} {
		mut other := task.clone()
		other[key] = changed
		assert job_scope('billing', room, other, slot)! != scope
		other[key] = ''
		if _ := job_scope('billing', room, other, slot) { assert false, key }
	}
	if _ := job_scope('billing', 'invalid', task, slot) { assert false }
	if _ := job_scope('billing', room, task, 'invalid') { assert false }
}
