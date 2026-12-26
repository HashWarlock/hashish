module chord

import hashish.internal.model { field, parse_json, render, str_field }
import json2
import os
import time

struct RegistryLog {
mut:
	events   []json2.Any
	watches  []LiveObservation
	computes int
}

fn registry_sample(name string) !json2.Any {
	text := $embed_file('@VMODROOT/hashish/internal/chord/testdata/pi-registries.json').to_string()
	return field(parse_json(text)!.as_map(), name)
}

fn live_equal(actual json2.Any, expected json2.Any) {
	assert render(actual, .canonical) == render(expected, .canonical)
}

fn provider_names(value json2.Any) []string {
	return field(value.as_map(), 'table').as_array().map(str_field(it.as_map(), 'plugin'))
}

fn live_snapshot(s LiveState, source LiveSignal, old LiveSignal, mut log RegistryLog, expected json2.Any) ! {
	value := source.read()!
	projection := old.read()!
	live_equal(old.read()!, projection)
	counts := s.counts()!
	live_equal({
		'value':       value
		'projected':   projection
		'composes':    counts.composes
		'upgrades':    counts.adapts
		'projections': counts.projections
		'reports':     s.reports()!
		'calls':       log.events
	}, expected)
	log.events.clear()
}

fn test_registry_matches_pi_across_replacements() ! {
	trace := registry_sample('snapshots')!.as_array()
	assert trace.len == 7
	s := new_live_state()
	defer { s.close() or {} }
	r := s.registry('app.release')!
	late := s.writable(parse_json('{"routes":{"/x":"two"},"items":[{"name":"second","order":1}]}')!)!
	late_entry := r.follow('@b/two', 'b.store', 3, late.signal())!
	facet := parse_json('{"routes":{"/x":"one","/y":"one"},"items":[{"name":"late","order":1},{"name":"first","order":0}]}')!
	early := r.contribute('@a/one', '', 3, facet)!
	legacy := s.writable(parse_json('{"old":"old"}')!)!
	r.follow('@a/one', 'a.store', 2, legacy.signal())!
	r.contribute('@c/three', '', 4, map[string]json2.Any{})!
	r.contribute('@d/four', '', 1, map[string]json2.Any{})!
	r.accept_input(2, fn (x json2.Any) !json2.Any {
		return {
			'routes': json2.Any({
				'/old': field(x.as_map(), 'old')
			})
		}
	})!
	r.accept_reader(2, fn (x json2.Any) !json2.Any {
		return provider_names(x).join(',')
	})!
	r.serve_index('host', 3, 'routes', 'items', 'order')!
	source := r.view(3)!
	old := r.view(2)!
	old.read()!
	mut log := &RegistryLog{}
	watch := source.observe(fn [mut log] (kind string, value json2.Any) ! {
		assert kind == 'value'
		log.events << json2.Any(provider_names(value).map(json2.Any(it)))
	})!
	live_equal(watch.initial, field(trace[0].as_map(), 'value'))
	live_snapshot(s, source, old, mut log, trace[0])!
	s.commit([legacy.write(parse_json('{"old":"new"}')!),
		late.write(parse_json('{"routes":{"/x":"new"},"items":[{"name":"check","order":0}]}')!)])!
	live_snapshot(s, source, old, mut log, trace[1])!
	early.remove()!
	live_snapshot(s, source, old, mut log, trace[2])!
	early.remove()!
	live_snapshot(s, source, old, mut log, trace[3])!
	replacement := r.contribute('@a/one', '', 3, facet)!
	live_snapshot(s, source, old, mut log, trace[4])!
	watch.dispose()
	late_entry.remove()!
	live_snapshot(s, source, old, mut log, trace[5])!
	replacement.remove()!
	live_snapshot(s, source, old, mut log, trace[6])!
}

fn live_sum(rows []json2.Any) !json2.Any {
	mut total := 0
	for row in rows {
		x := field(row.as_map(), 'value').int()
		if x < 0 { return error('negative') }
		total += x
	}
	return total
}

fn live_sample(view LiveSignal) !json2.Any {
	value := view.read() or { json2.Any(json2.null) }
	status := if view.failed()! { 'failed' } else { 'value' }
	return [json2.Any(status), value]
}

fn live_kinds(s LiveState) ![]json2.Any {
	return s.reports()!.map(json2.Any(str_field(it.as_map(), 'kind')))
}

fn test_registry_failure_matches_pi() ! {
	s := new_live_state()
	defer { s.close() or {} }
	r := s.registry('app.failure')!
	first := s.writable(1)!
	part := r.follow('@a/one', '', 1, first.signal())!
	second := s.writable(2)!
	r.follow('@b/two', '', 1, second.signal())!
	r.serve('host', 1, live_sum)!
	v := r.view(1)!
	mut outcomes := [live_sample(v)!]
	for x in [-1, -2] {
		second.set(x)!
		outcomes << live_sample(v)!
	}
	part.remove()!
	outcomes << live_sample(v)!
	for x in [3, -1] {
		second.set(x)!
		outcomes << live_sample(v)!
	}
	r.unserve('host')!
	outcomes << live_sample(v)!
	live_equal(outcomes, registry_sample('outcomes')!)
	live_equal(live_kinds(s)!, registry_sample('failureReports')!)
}

fn test_live_derived_batches_match_pi() ! {
	s := new_live_state()
	defer { s.close() or {} }
	left := s.writable(2)!
	right := s.writable(3)!
	sum := s.derive([left.signal(), right.signal()], fn (a []json2.Any) !json2.Any {
		return a[0].int() + a[1].int()
	})!
	product := s.derive([left.signal(), right.signal()], fn (a []json2.Any) !json2.Any {
		return a[0].int() * a[1].int()
	})!
	mut log := &RegistryLog{}
	status := s.derive([sum, product], fn [mut log] (a []json2.Any) !json2.Any {
		log.computes++
		if a[0].int() < 0 { return error('negative') }
		return a
	})!
	initial := status.read()!
	listener := status.observe(fn [mut log] (kind string, value json2.Any) ! {
		mut event := [json2.Any(kind)]
		if kind == 'value' { event << value }
		log.events << json2.Any(event)
	})!
	live_equal(listener.initial, initial)
	for pair in [[4, 5], [4, 5], [5, 4], [-10, 2], [-11, 2], [5, 4]] {
		s.commit([left.write(pair[0]), right.write(pair[1])])!
	}
	listener.dispose()
	s.commit([left.write(7), right.write(8)])!
	before := log.computes
	final := status.read()!
	live_equal({
		'initial':    initial
		'events':     log.events
		'beforeRead': before
		'final':      final
		'computes':   log.computes
		'errors':     live_kinds(s)!
	}, registry_sample('reactive')!)
}

fn live_one(rows []json2.Any) !json2.Any {
	if rows.len != 1 { return error('Expected a single owner') }
	return live_sum(rows)!
}

fn test_registry_retires_transitive_inputs_and_rejects_cycles() ! {
	s := new_live_state()
	defer { s.close() or {} }
	a := s.registry('app.a')!
	b := s.registry('app.b')!
	c := s.registry('app.c')!
	entry := a.contribute('team', '', 1, 7)!
	a.serve('one', 1, live_one)!
	b.follow('team', '', 1, a.view(1)!)!
	b.serve('two', 1, live_one)!
	c.follow('team', '', 1, b.view(1)!)!
	c.serve('three', 1, live_one)!
	v := c.view(1)!
	if _ := a.follow('back', '', 1, v) {
		assert false
	}
	assert v.read()!.int() == 7
	entry.set(-1)!
	assert v.failed()!
	assert v.read()!.int() == 7
	entry.remove()!
	if _ := v.read() {
		assert false
	}
	newer := a.contribute('team', '', 1, 8)!
	entry.remove()!
	if _ := entry.set(9) {
		assert false
	}
	assert v.read()!.int() == 8
	newer.set(-2)!
	assert v.failed()!
	assert v.read()!.int() == 8
	a.unserve('one')!
	if _ := v.read() {
		assert false
	}
	a.serve('other', 1, live_one)!
	if _ := v.read() {
		assert false
	}
	newer.set(9)!
	assert !v.failed()!
	assert v.read()!.int() == 9
}

fn same_value(x json2.Any) !json2.Any {
	return x
}

fn test_registry_limits_and_independent_reader_rights() ! {
	s := new_live_state()
	defer { s.close() or {} }
	for invalid in ['', 'Bad.Name', 'a\x00b', 'x'.repeat(257)] {
		if _ := s.registry(invalid) {
			assert false
		}
	}
	r := s.registry('app.names')!
	for ver in [i64(-1), 0, 9007199254740992] {
		if _ := r.view(ver) {
			assert false
		}
		if _ := r.contribute('team', '', ver, 1) {
			assert false
		}
	}
	r.contribute('team', '', 1, 5)!
	if _ := r.contribute('team', '', 1, 6) {
		assert false
	}
	s.publish()!
	s.publish()!
	live_equal(s.reports()!, parse_json('[{"kind":"registry_undeclared","registry":"app.names","plugins":["team"]}]')!)
	r.accept_input(1, same_value)!
	if _ := r.accept_input(1, same_value) {
		assert false
	}
	r.serve('owner', 2, live_sum)!
	alias := s.registry('app.names')!
	if _ := alias.serve('intruder', 2, live_sum) {
		assert false
	}
	if _ := alias.unserve('intruder') {
		assert false
	}
	if _ := r.accept_reader(1, same_value) {
		assert false
	}
	assert alias.view(2)!.read()!.int() == 5
	if _ := r.view(1)!.read() {
		assert false
	}
	if _ := r.view(3)!.read() {
		assert false
	}
	r.unserve('owner')!
	r.accept_reader(1, same_value)!
	r.serve('replacement', 2, live_sum)!
	assert r.view(1)!.read()!.int() == 0
	live_equal(live_kinds(s)!, parse_json('["contribution_refused"]')!)
}

fn test_registry_projection_failure_is_local_and_cached() ! {
	s := new_live_state()
	defer { s.close() or {} }
	r := s.registry('app.release')!
	owner := r.contribute('a', '', 2, 1)!
	r.accept_reader(1, fn (value json2.Any) !json2.Any {
		if value.int() > 1 { return error('private adapter text') }
		return value
	})!
	r.serve('owner', 2, live_one)!
	current := r.view(2)!
	old := r.view(1)!
	assert old.read()!.int() == 1
	owner.set(2)!
	assert old.failed()!
	assert old.read()!.int() == 1
	assert current.read()!.int() == 2
	extra := r.contribute('b', '', 3, 0)!
	assert current.read()!.int() == 2
	assert old.failed()!
	assert s.counts()!.projections == 2
	extra.remove()!
	owner.set(1)!
	assert !old.failed()!
	assert s.counts()!.projections == 2
	live_equal(live_kinds(s)!, parse_json('["registry_failed","contribution_refused"]')!)
	owner.set(3)!
	assert old.failed()!
	owner.remove()!
	if _ := old.read() {
		assert false
	}
}

fn test_live_rejects_untrusted_or_partial_writes() ! {
	s := new_live_state()
	other := new_live_state()
	defer { other.close() or {} }
	a := s.writable(5)!
	b := s.writable(6)!
	foreign := other.writable(7)!
	if _ := s.commit([a.write(8), foreign.write(9)]) {
		assert false
	}
	if _ := s.commit([a.write(8), b.write('x'.repeat(1048577))]) {
		assert false
	}
	if _ := s.commit([]) {
		assert false
	}
	if _ := s.commit([a.write(8)].repeat(257)) {
		assert false
	}
	if _ := s.derive([foreign.signal()], live_sum) {
		assert false
	}
	r := s.registry('safe')!
	if _ := r.follow('team', '', 1, foreign.signal()) {
		assert false
	}
	assert a.signal().read()!.int() == 5
	assert b.signal().read()!.int() == 6
	assert foreign.signal().read()!.int() == 7
	s.commit([a.write(8), a.write(9)])!
	assert a.signal().read()!.int() == 9
	s.close()!
	s.close()!
	if _ := a.set(10) {
		assert false
	}
	if _ := a.signal().read() {
		assert false
	}
	if _ := r.contribute('team', '', 1, 2) {
		assert false
	}
}

fn test_live_observer_isolation_and_detach_during_delivery() ! {
	s := new_live_state()
	a := s.writable(1)!
	mut log := &RegistryLog{}

	a.signal().observe(fn [a, mut log] (kind string, _ json2.Any) ! {
		if kind == 'ended' { return }
		if _ := a.set(3) {
			assert false
		} else {
			assert err.msg() == live_busy
		}
		for watch in log.watches { watch.dispose() }
		return error('private observer text')
	})!
	log.watches << a.signal().observe(fn (_ string, _ json2.Any) ! {
		assert false
	})!
	watch := a.signal().observe(fn [mut log] (kind string, value json2.Any) ! {
		log.events << json2.Any([json2.Any(kind), value])
	})!
	a.set(2)!
	assert a.signal().read()!.int() == 2
	live_equal(s.reports()!, parse_json('[{"kind":"listener_error"}]')!)
	s.close()!
	watch.dispose()
	watch.dispose()
	live_equal(log.events, parse_json('[["value",2],["ended",null]]')!)
}

fn test_live_dispatch_excludes_other_writers() ! {
	s := new_live_state()
	defer { s.close() or {} }
	a := s.writable(1)!
	ready := chan bool{cap: 1}
	resume := chan bool{cap: 1}
	watch := a.signal().observe(fn [ready, resume] (kind string, _ json2.Any) ! {
		if kind != 'value' { return }
		ready <- true
		_ := <-resume
	})!
	writer := spawn a.set(2)
	select {
		_ := <-ready {
		}
		10 * time.second {
			return error('Observer did not run')
		}
	}
	if _ := a.set(3) {
		assert false
	} else {
		assert err.msg() == live_busy
	}
	if _ := s.close() {
		assert false
	} else {
		assert err.msg() == live_busy
	}
	watch.dispose()
	resume <- true
	writer.wait()!
	assert a.signal().read()!.int() == 2
	a.set(3)!
}

fn test_live_index_numeric_keys_and_detached_data() ! {
	s := new_live_state()
	defer { s.close() or {} }
	r := s.registry('products')!
	mut items := {
		'b':   json2.Any(0)
		'11':  json2.Any(1)
		'2':   json2.Any(2)
		'012': json2.Any(3)
	}
	r.contribute('one', '', 1, {
		'routes': json2.Any(items)
	})!
	items['b'] = 5
	r.serve_index('host', 1, 'routes', '', '')!
	v := r.view(1)!
	mut first := v.read()!.as_map()
	pairs := field(first, 'keyed').as_array()
	assert pairs.map(it.as_array()[0].str()) == ['2', '11', 'b', '012']
	assert field(pairs[2].as_array()[1].as_map(), 'value').int() == 0
	first.delete('keyed')
	assert field(v.read()!.as_map(), 'keyed').as_array().len == 4
}

fn test_live_commit_and_withdraw_timing() ! {
	measuring := os.getenv('HASHISH_MEMORY_BENCH') == '1'
	mut samples := []i64{cap: 100}
	for round in 0 .. (if measuring { 110 } else { 1 }) {
		s := new_live_state()
		registry := s.registry('product.release')!
		a := s.writable(1)!
		b := s.writable(2)!
		owner := registry.follow('alpha', '', 1, a.signal())!
		registry.follow('beta', '', 1, b.signal())!
		registry.serve('catalog', 1, live_sum)!
		status := s.derive([registry.view(1)!], fn (values []json2.Any) !json2.Any {
			return values[0].int() * 2
		})!
		mut log := &RegistryLog{}
		watch := status.observe(fn [mut log] (kind string, value json2.Any) ! {
			if kind == 'value' { log.events << value }
		})!
		timer := time.new_stopwatch()
		s.commit([a.write(3), b.write(4)])!
		owner.remove()!
		watch.dispose()
		b.set(5)!
		elapsed := timer.elapsed().nanoseconds()
		assert watch.initial.int() == 6
		assert log.events.map(it.int()) == [14, 8]
		counts := s.counts()!
		assert counts.composes == 3 && counts.computes == 3
		assert status.read()!.int() == 10
		s.close()!
		if round >= 10 { samples << elapsed }
	}
	if !measuring { return }
	mut sorted := samples.clone()
	sorted.sort()
	println(json2.encode({
		'contributors': json2.Any(2)
		'withdrawals':  1
		'deliveries':   2
		'warmup':       10
		'samples':      samples.len
		'p50Ns':        sorted[49]
		'p95Ns':        sorted[94]
		'p99Ns':        sorted[98]
		'ns':           json2.Any(samples.map(json2.Any(it)))
	}))
}

fn test_registry_omitted_owners_do_not_retry_a_failed_table() ! {
	s := new_live_state()
	defer { s.close() or {} }
	r := s.registry('test.release')!
	owner := r.contribute('one', '', 1, 3)!
	r.serve('catalog', 1, live_one)!
	view := r.view(1)!
	assert view.read()!.int() == 3
	owner.set(-1)!
	assert view.failed()!
	ignored := r.contribute('ignored', '', 2, 7)!
	assert view.failed()!
	ignored.remove()!
	assert view.failed()!
	assert s.counts()!.composes == 2
	assert view.read()!.int() == 3
	owner.remove()!
	if _ := view.read() {
		assert false
	}
	assert s.counts()!.composes == 3
}

fn test_registry_adaptation_failure_heals_and_reports_once() ! {
	s := new_live_state()
	defer { s.close() or {} }
	r := s.registry('test.adapter')!
	owner := r.contribute('team', 'product', 1, 1)!
	r.accept_input(1, fn (v json2.Any) !json2.Any {
		if v.int() < 0 { return error('private text') }
		return v
	})!
	r.serve('catalog', 2, live_sum)!
	view := r.view(2)!
	for x in [-1, -2, 1, -1] {
		owner.set(x)!
		assert view.read()!.int() == (if x < 0 { 0 } else { 1 })
	}
	events := s.reports()!
	assert events.len == 2
	for event in events {
		live_equal(event, parse_json('{"registry":"test.adapter","plugin":"team","type":"product","kind":"contribution_failed"}')!)
	}
}
