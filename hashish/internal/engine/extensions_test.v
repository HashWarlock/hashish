module engine

import hashish.internal.broker { Broker }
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
