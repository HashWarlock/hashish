module roomservice

import json2
import os

fn test_only_canonical_bounded_apply_receipts_may_reach_cli() ! {
	for item in [Applied{}, Applied{policy: 2, base: true}, Applied{policy: 1, deny: true,
		reloaded: true, compared: true, rejected: 512}] {
		text := json2.encode(item)
		assert decode_apply(text)! == item
		assert 3 * 64 + 3 + text.len <= 512
		for changed in [text + ' ', text.replace('{', '{"policy":0,'), text.replace('{', '{"extra":0,'),
			text.replace('"base":', '"origin":'), '{}', 'null', '[]'] {
			if _ := decode_apply(changed) { assert false, changed }
		}
	}
	for item in [Applied{policy: 3}, Applied{policy: 1}, Applied{policy: 2, required: true},
		Applied{deny: true}, Applied{reloaded: true}, Applied{rejected: -1}, Applied{rejected: 513}] {
		if _ := decode_apply(json2.encode(item)) { assert false }
	}
}

fn test_listener_consumes_only_a_fresh_authorized_command_once() ! {
	path := os.join_path(os.temp_dir(), 'vroom-apply-' + fresh_id()!)
	os.mkdir(path, mode: 0o700)!
	defer { os.rmdir_all(path) or {} }
	d := Directory{path, fresh_id()!}
	owner := d.claim(false)!
	defer { owner.release() }
	assert owner.held
	instance, binding := fresh_id()!, fresh_id()!
	mut host := &Host{
		dir:      d
		guard:    owner
		instance: instance
		binding:  binding
		attached: true
		metadata: [instance, binding, '2', '5000', '1'].join('\n')
	}
	d.set('intent', instance)!
	id := fresh_id()!
	d.set('ask', id)!
	request := [id, instance, binding].join('\n')
	d.set('apply', request)!
	calls := chan bool{cap: 8}
	reload := fn [calls] (ticket Ticket) !Applied {
		calls <- ticket.current()
		return Applied{compared:true, reloaded:true}
	}
	assert host.poll_changes(reload)!
	assert calls.len == 0
	controller := d.exclusive()!
	defer { controller.release() }
	for bad in [id, request + '\n', request.replace(id, fresh_id()!),
		request.replace(binding, fresh_id()!), request.replace(instance, fresh_id()!)] {
		d.set('apply', bad)!
		assert host.poll_changes(reload)!
		assert calls.len == 0
	}
	d.set('apply', request)!
	assert host.poll_changes(reload)!
	assert calls.len == 1
	valid := <-calls
	assert valid
	first := d.read('applied')!
	assert first.starts_with(request + '\n')
	assert decode_apply(first[request.len+1..])!.reloaded
	assert host.poll_changes(reload)!
	d.set('ask', fresh_id()!)!
	assert host.poll_changes(reload)!
	assert calls.len == 0 && d.read('applied')! == first
	d.set('intent', fresh_id()!)!
	assert !host.poll_changes(reload)!
}
