module roomplugins

import hashish.internal.model
import json2
import os
import rand

@[heap]
struct WorkerPublicationProbe {
mut:
	errors map[string]bool
	sent   []string
}

fn observed_worker_plan(label string) string {
	return model.encode({
		'plugins':  json2.Any([json2.Any({
			'plugin':   json2.Any('charge')
			'root':     'local'
			'base':     false
			'approved': true
			'single':   false
			'manifest': '{"name":"team.charge","version":"1","title":"Charge","description":"Orders"}'
			'facets':   json2.Any({
				'worker': json2.Any(model.sha(label))
			})
		})])
		'problems': []json2.Any{}
	})
}

fn (mut probe WorkerPublicationProbe) server(root string) !PluginDeployment {
	return plugin_deployment(root, 'payments', model.sha('owner'), fn () i64 { return 3 }, fn [mut probe] (request string) !string {
		data := source_body(request)!
		assert source_kind(data) == 'worker'
		session := source_text(data, 'session')
		probe.sent << session
		if probe.errors[session] {
			return '{"failed":[{"plugin":"charge","lines":["Setup unavailable"]}]}'
		}
		return '{"failed":[]}'
	}, observed_worker_plan('one'))!
}

fn worker_issues(base PluginDeployment) ![]string {
	snap := source_body(base.snapshot()!)!
	mut sessions := []string{}
	for row in source_list(snap, 'failures') {
		host := source_value(row, 'host')
		if source_kind(host) == 'session' && source_list(row, 'failed').len > 0 {
			sessions << source_text(host, 'session')
		}
	}
	return sessions
}

fn test_holds_cannot_resurrect_retired_or_replaced_worker() ! {
	root := os.join_path(os.temp_dir(), 'deploy-held-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut p := &WorkerPublicationProbe{}
	h := p.server(root)!
	defer { h.close() }
	p.errors['server'] = true
	first := h.start_worker('server')!
	if _ := h.start_worker('server') {
		assert false
	}
	retired := h.stop_worker('server', first.incarnation)!
	p.errors['server'] = false
	second := h.start_worker('server')!
	second.publish()!
	before := h.snapshot()!
	first.publish()!
	retired.publish()!
	second.publish()!
	if _ := h.stop_worker('server', first.incarnation) {
		assert false
	}
	assert h.snapshot()! == before
	end := h.stop_worker('server', second.incarnation)!
	end.publish()!
	first.publish()!
	second.publish()!
	assert source_list(source_body(h.snapshot()!)!, 'failures').len == 1
	h.close()
	if _ := first.publish() {
		assert false
	}
}

fn test_rollback_clears_only_worker_already_on_the_repaired_version() ! {
	root := os.join_path(os.temp_dir(), 'deploy-peer-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut p := &WorkerPublicationProbe{}
	h := p.server(root)!
	defer { h.close() }
	for id in ['server', 'web'] {
		ready := h.start_worker(id)!
		ready.publish()!
	}
	p.errors['web'] = true
	two := observed_worker_plan('two')
	assert h.apply(h.inspect(two)!, '', '')! == 1
	assert worker_issues(h)! == ['web']
	p.errors['server'] = true
	assert h.apply(h.inspect(observed_worker_plan('three'))!, '', '')! == 2
	assert worker_issues(h)! == ['server', 'web']
	p.sent.clear()
	assert h.apply(h.inspect(two)!, '', '')! == 3
	assert p.sent == ['web']
	assert worker_issues(h)! == ['web']
	assert h.snapshot()!.contains('"dirty":["charge"]')
	p.errors['web'] = false
	assert h.apply(h.inspect(two)!, '', '')! == 4
	assert worker_issues(h)!.len == 0
	assert h.snapshot()!.contains('"dirty":[]')
}

fn test_delivery_started_after_worker_enumeration_uses_new_bytes() ! {
	root := os.join_path(os.temp_dir(), 'deploy-late-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut p := &WorkerPublicationProbe{}
	h := p.server(root)!
	defer { h.close() }
	ticket := h.begin(h.inspect(observed_worker_plan('second'))!, '', '')!
	h.step(ticket, 'server')!
	h.step(ticket, 'workers')!
	p.errors['late'] = true
	late := h.start_worker('late')!
	late.publish()!
	h.step(ticket, 'web')!
	assert worker_issues(h)! == ['late']
	assert h.snapshot()!.contains('"dirty":[]')
	assert !model.encode(source_value(source_body(h.snapshot()!)!, 'lastApply')).contains('late')
}
