module testing

import hashish.internal.model { field, str_field }
import json2
import os
import time

fn test_minimal_request() ! {
	server := test_server(Options{ plugins: [test_model_provider()] })!
	defer { server.close() or {} }
	h := test_harness(server, HarnessOptions{})!
	h.respond(['approved', 'held'])!
	assert h.ask('Ship Billing?')! == 'approved'
	h.restart()!
	assert h.ask('Any changes?')! == 'held'
	h.close()!
	assert !os.exists(h.dirs.root)
}

fn reference() !map[string]json2.Any {
	text := $embed_file('@VMODROOT/hashish/testing/testdata/pi-testing.json').to_string()
	root := model.parse_json(text)!.as_map()
	assert str_field(root, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return root
}

fn test_pi_server_worker_and_directory_isolation() ! {
	pin := reference()!
	config := stand_in_config()
	assert model.render(config.state('policy.json'), .canonical) == model.render(field(pin, 'state'), .canonical)
	for version, accepted in field(pin, 'generations').as_array() {
		assert config.current(version) == accepted.bool()
	}
	for entry in field(pin, 'facets').as_array() {
		row := entry.as_map()
		kind := str_field(row, 'kind')
		facet := Facet{ kind: kind, session: if kind == 'worker' { 'billing' } else { '' } }
		plugin := Plugin{ name: 'sample' }
		first := test_plugin(plugin, facet)!
		second := test_plugin(plugin, facet)!
		assert first.runtime.kind == kind
		if kind == 'worker' {
			assert first.runtime.idle_ms == field(row, 'idle').int()
			assert first.registry(.worker_busy)!.busy == 0
			if _ := first.registry(.server_runtime) {
				assert false
			}
		} else {
			assert first.registry(.server_commands)!.entries.len == 0
			if _ := first.registry(.worker_runtime) {
				assert false
			}
		}
		one := first.runtime.dirs
		other := second.runtime.dirs
		assert one.root != other.root
		assert one.config == one.data && one.plugins == os.join_path(one.data, 'plugins')
		assert one.home != os.home_dir()
		for path in model.string_list(row, 'paths') {
			assert os.is_dir(os.join_path(one.root, path))
		}
		os.write_file(os.join_path(one.data, 'marker'), 'one')!
		assert !os.exists(os.join_path(other.data, 'marker'))
		if _ := first.token('person', 'casey') {
			assert false
		}
		first.close()!
		assert !os.exists(one.root) && os.exists(other.root)
		second.close()!
		assert !os.exists(other.root)
	}
}

@[heap]
struct Log {
mut:
	events []string
	paths  []string
}

fn (mut log Log) plugin() Plugin {
	return Plugin{
		name:  'lifecycle'
		start: fn [mut log] (rt Runtime) !Cleanup {
			log.events << 'start'
			log.paths << rt.dirs.root
			return fn [mut log] () ! { log.events << 'stop' }
		}
	}
}

fn test_pi_transfer_identities_and_cleanup() ! {
	pin := reference()!
	mut log := &Log{}
	opts := Options{ plugins: [log.plugin()], recording: true }
	one := test_server(opts)!
	assert one.runtime.idle_ms == field(pin, 'idle').int()
	token := one.token('person', 'casey')!
	bearer := 'Bearer ' + token
	first := one.authenticate(bearer) or { return error('no identity') }
	another := one.authenticate('Bearer ' + one.token('person', 'casey')!) or { return error('no identity') }
	assert first.id == 'casey' && first.sign_in != '' && first.sign_in != another.sign_in
	for i, header in model.string_list(pin, 'headers') {
		ok := one.authenticate(header.replace('@', token)) != none
		assert ok == field(pin, 'authentication').as_array()[i].bool(), header
	}
	one.on_close(fn [mut log] () ! { log.events << 'client' })!
	dir := one.runtime.dirs
	os.write_file(os.join_path(dir.data, 'fixture'), 'saved')!
	one.stop()!
	one.stop()!
	assert one.authenticate(bearer) == none
	if _ := one.token('worker', 'billing') {
		assert false
	}
	assert os.exists(dir.root)
	two := one.restart()!
	assert two.authenticate(bearer) == none
	if _ := one.restart() {
		assert false
	}
	one.close()!
	assert dir == two.runtime.dirs
	assert os.read_file(os.join_path(dir.data, 'fixture'))! == 'saved'
	two.close()!
	two.close()!
	assert !os.exists(dir.root)
	three := test_server(opts)!
	three.on_close(fn [mut log] () ! {
		log.events << 'client'
		return error('private sentinel')
	})!
	mut failed := false
	three.close() or { failed = err.msg() == failed_stop }
	assert failed
	assert !os.exists(three.runtime.dirs.root)
	assert log.events == model.string_list(pin, 'lifecycle')
}

fn test_pi_selections_and_model_provider_gate() ! {
	pin := reference()!
	for entry in field(pin, 'selections').as_array() {
		row := entry.as_map()
		mut plugins := [Plugin{ name: 'scan', repository: 'suite' },
			Plugin{ name: 'fix', repository: 'suite' }]
		if field(row, 'present').bool() { plugins << test_model_provider() }
		s := test_server(Options{ plugins: plugins })!
		requested := model.string_list(row, 'requested')
		actual := worker_scripts(s, requested) or {
			assert requested == ['other']
			[]string{}
		}
		assert actual == model.string_list(row, 'matched')
		if h := test_harness(s, HarnessOptions{ plugins: requested }) {
			assert field(row, 'ok').bool()
			assert h.session == h.workspace
			h.restart()!
			h.close()!
			h.close()!
			assert h.transitions() == model.string_list(pin, 'transitions')
		} else {
			assert !field(row, 'ok').bool()
		}
		s.close()!
	}
}

fn test_pi_scripted_answers_and_recording() ! {
	pin := reference()!
	for entry in field(pin, 'answers').as_array() {
		row := entry.as_map()
		mut messages := []json2.Any{}
		for _ in 0 .. field(row, 'size').int() {
			messages << json2.Any({
				'role': json2.Any('user')
			})
			messages << json2.Any({
				'role': json2.Any('assistant')
			})
		}
		assert scripted(model.string_list(row, 'steps'), messages)! == str_field(row, 'answer')
	}
	first := Call{'check', json2.Any({
		'product': json2.Any('billing')
	})}
	second := Call{'review', json2.Any({
		'id': json2.Any(2)
	})}
	assert call_answer(first.tool, first.args)! == str_field(pin, 'single')
	assert calls_answer([first, second])! == str_field(pin, 'multiple')
	assert decode_calls(str_field(pin, 'multiple'))!.map(it.tool) == ['check', 'review']
	assert decode_calls(str_field(pin, 'single'))![0].tool == 'check'
	messages := field(pin, 'messages').as_array()
	assert model.render(model.parse_json(json2.encode(tool_results(messages)))!, .canonical) == model.render(field(pin, 'results'), .canonical)
	assert model.render(model.parse_json(json2.encode(prompt_sections(messages)))!, .canonical) == model.render(field(pin, 'sections'), .canonical)
	for entry in field(pin, 'classifier').as_array() {
		row := entry.as_map()
		result := classify(str_field(row, 'type'), model.string_list(row, 'choices'))!
		assert model.render(result, .canonical) == model.render(field(row, 'result'), .canonical)
	}
	for entry in field(pin, 'held').as_array() {
		row := entry.as_map()
		mut holds := [Hold{'role', 'file', 'item', 'primary'}]
		if field(row, 'extra').bool() { holds << Hold{'tag', 'file', 'item', 'alternate'} }
		if field(row, 'direct').bool() { holds << Hold{'file', 'file', 'item', 'direct'} }
		if field(row, 'before').bool() { holds = holds.reverse() }
		assert held(holds, 'item')?.id == str_field(row, 'winner')
		assert held(holds, 'missing') == none
	}
	println('Matched the pinned facet, identity, lifecycle, selection and model cases.')
}

fn command_plugin(name string) Plugin {
	return Plugin{
		name:         name
		declarations: [Declaration{ kind: .server_commands, items: [Item{ key: 'review', reference: name }] }]
		command:      fn (actor Actor, ref string, _ json2.Any) !json2.Any {
			return json2.Any([actor.kind, actor.id, ref].join('/'))
		}
	}
}

fn test_live_facets_server_omission_and_counting() ! {
	alpha := command_plugin('alpha')
	beta := command_plugin('beta')
	if _ := test_server(Options{ built_in: [alpha], leave_out: ['typo'] }) {
		assert false
	}
	if _ := test_server(Options{ plugins: [alpha, alpha] }) {
		assert false
	}
	if _ := test_plugin(beta, Facet{ kind: 'worker' }) {
		assert false
	}
	if _ := test_plugin(beta, Facet{ session: 's' }) {
		assert false
	}
	if _ := test_server(Options{ plugins: [Plugin{ name: 'pi.test-model-provider' }] }) {
		assert false
	}
	first := test_server(Options{ built_in: [alpha], plugins: [beta], leave_out: ['alpha'], recording: true })!
	key := 'Bearer ' + first.token('person', 'owner')!
	assert first.command(key, 'review', json2.null)!.str() == 'person/owner/beta'
	assert first.count('command')! == 1
	second := first.restart()!
	first.close()!
	if _ := second.command(key, 'review', json2.null) {
		assert false
	}
	assert second.count('command')! == 0
	second.close()!
	server := test_plugin(beta, Facet{ stubs: [alpha] })!
	assert server.registry(.server_commands)!.conflicts[0].plugins == ['alpha', 'beta']
	assert server.command('', 'review', json2.null)!.str() == 'server//alpha'
	if _ := server.count('command') {
		assert false
	}
	if _ := server.restart() {
		assert false
	}
	server.close()!
	worker := test_plugin(Plugin{ name: 'jobs', declarations: [Declaration{ kind: .worker_busy, items: [Item{ count: 3 }] }] },
		Facet{ kind: 'worker', session: 'case', server: [beta], idle_ms: 700 })!
	assert worker.runtime.idle_ms == 700
	assert worker.registry(.worker_busy)!.busy == 3
	assert worker.command('', 'review', json2.null)!.str() == 'worker/case/beta'
	worker.close()!
}

fn test_failed_setup_releases_every_acquired_resource() ! {
	mut log := &Log{}
	bad := Plugin{
		name:  'broken'
		start: fn (_ Runtime) !Cleanup {
			return error('private diagnostic')
		}
	}
	if _ := test_server(Options{ plugins: [log.plugin(), bad] }) {
		assert false
	} else {
		assert err.msg() == unavailable
	}
	assert log.events == ['start', 'stop']
	assert !os.exists(log.paths[0])
}

fn test_changed_tree_is_never_deleted_or_reopened() ! {
	s := test_server(Options{})!
	dir := s.runtime.dirs
	s.stop()!
	other := dir.root + '-old'
	os.rename(dir.root, other)!
	defer { os.rmdir_all(other) or {} }
	os.mkdir(dir.root, mode: 0o700)!
	defer { os.rmdir_all(dir.root) or {} }
	marker := os.join_path(dir.root, 'foreign')
	os.write_file(marker, 'new owner')!
	if _ := s.restart() {
		assert false
	}
	mut blocked := false
	s.close() or { blocked = true }
	assert blocked
	assert os.read_file(marker)! == 'new owner'
}

fn approved_tool() Tool {
	return Tool{
		name:        'check'
		replay_safe: true
		accept:      fn (args json2.Any) bool {
			return args.as_map().len == 1 && str_field(args.as_map(), 'product') == 'billing'
		}
		execute:     fn (_ string, _ json2.Any) !json2.Any {
			return {
				'text': json2.Any('No issues')
			}
		}
	}
}

fn driven(plugins []Plugin) !Host {
	return test_server(Options{ built_in: [test_model_provider()], plugins: plugins })!
}

fn test_scripted_tool_receipt_and_continuation() ! {
	s := driven([Plugin{ name: 'inventory', tools: [approved_tool()] }])!
	h := test_harness(s, HarnessOptions{
		plugins:  ['inventory']
		sections: {
			'goal': 'release'
		}
	})!
	assert h.results()!.len == 0
	assert h.sections()!.len == 0
	pin := reference()!
	h.respond([str_field(pin, 'single'), 'Approved'])!
	h.submit('first', 'Review Billing')!
	h.step()!
	assert str_field(h.view()!.as_map(), 'phase') == 'tools'
	h.restart()!
	h.step()!
	h.restart()!
	assert h.settle('first')! == 'Approved'
	assert h.results()! == [Result{'check', false, 'No issues'}]
	assert h.sections()!['goal'] == 'release'
	assert h.generation() == 3
	// Exhaustion must leave this submission available on the next worker.
	h.submit('second', 'Publish?')!
	if _ := h.settle('second') {
		assert false
	}
	h.restart()!
	h.respond(['Ready'])!
	assert h.settle('second')! == 'Ready'
	assert h.settle('first')! == 'Approved'
	if _ := h.settle('unknown') {
		assert false
	}
	assert h.latest()!.len > 2
	s.stop()!
	assert !os.exists(h.dirs.root)
	if _ := h.latest() {
		assert false
	}
	mut refused := false
	h.restart() or { refused = true }
	assert refused
	s.close()!
}

fn test_tool_selection_limits_and_invalid_script_recovery() ! {
	t := approved_tool()
	s := driven([Plugin{ name: 'a', tools: [t] }, Plugin{ name: 'b', tools: [t] },
		Plugin{ name: 'unsafe-tool', tools: [Tool{ ...t, replay_safe: false }] }])!
	defer { s.close() or {} }
	for plugins in [['a', 'b'], ['missing'], ['unsafe-tool']] {
		if _ := test_harness(s, HarnessOptions{ plugins: plugins }) {
			assert false
		}
	}
	h := test_harness(s, HarnessOptions{ plugins: ['a'] })!
	for bad in ['\x01calls []', '\x01call check null', '\x01calls [{}]', '\x01call check [1]',
		'\x01call check', '\x01calls not-json'] {
		mut rejected := false
		h.respond([bad]) or { rejected = true }
		assert rejected
	}
	h.respond([call_answer('check', {
		'product': json2.Any('other')
	})!])!
	h.submit('review', 'Test')!
	mut denied := false
	h.step() or { denied = true }
	assert denied
	assert h.worker.model.cursor == 0
	h.respond(['call me tomorrow'])!
	assert h.settle('review')! == 'call me tomorrow'
}

fn paused_step(h Harness) bool {
	h.step() or { return false }
	return true
}

fn worker_restart(h Harness) bool {
	h.restart() or { return false }
	return true
}

fn wait_for_count(c CaseWaits, host Host, name string) ! {
	c.begin(fn [name] () string { return name })!
	c.eventually(fn [host, name] () !json2.Any {
		return host.count(name)!
	}, fn (value json2.Any) !bool {
		return value.int() > 0
	})!
}

fn test_pending_tool_restarts_join_and_replay_once() ! {
	run_wait_case('restart the Billing worker', 15 * time.second, pending_restart, no_cleanup) or {
		if err is WaitFailure && err.report.waits.len > 0 { return error(err.report.summary()) }
		return err
	}
}

fn pending_restart(c CaseWaits) ! {
	calls := chan string{cap: 2}
	release := chan bool{cap: 2}
	tool := Tool{
		...approved_tool()
		execute: fn [calls, release] (id string, _ json2.Any) !json2.Any {
			calls <- id
			select {
				_ := <-release {
				}
				20 * time.second {
					return error('Missing release')
				}
			}
			return {
				'text': json2.Any('Complete')
			}
		}
	}
	s := test_server(Options{
		plugins:   [test_model_provider(), Plugin{ name: 'inventory', tools: [tool] }]
		recording: true
	})!
	defer { s.close() or {} }
	h := test_harness(s, HarnessOptions{ plugins: ['inventory'] })!
	h.respond([str_field(reference()!, 'single'), 'Ready'])!
	h.submit('request', 'Review')!
	h.step()!
	work := spawn paused_step(h)
	mut id := ''
	select {
		started := <-calls {
			id = started
		}
		15 * time.second {
			return error('Tool did not start')
		}
	}
	left := spawn worker_restart(h)
	wait_for_count(c, s, 'worker.restart')!
	right := spawn worker_restart(h)
	wait_for_count(c, s, 'worker.join')!
	release <- true
	completed := work.wait()
	first := left.wait()
	second := right.wait()
	assert !completed && first && second
	assert h.generation() == 2
	assert h.worker.model.cursor == 1
	assert str_field(h.view()!.as_map(), 'phase') == 'tools'
	release <- true
	answer := h.settle('request')!
	assert answer == 'Ready'
	assert calls.len == 1
	replayed := <-calls
	assert replayed == id
	assert h.results()! == [Result{'check', false, 'Complete'}]
	h.close()!
	assert h.transitions() == model.string_list(reference()!, 'transitions')
	println('Two concurrent restarts joined. The interrupted tool reused its receipt and recorded one result.')
}

fn test_harness_cost() ! {
	mut start := []i64{}
	mut run := []i64{}
	mut restart := []i64{}
	mut settle := []i64{}
	mut cleanup := []i64{}
	pin := reference()!
	for i in 0 .. 33 {
		clock := time.new_stopwatch()
		server := driven([Plugin{ name: 'inventory', tools: [approved_tool()] }])!
		h := test_harness(server, HarnessOptions{ plugins: ['inventory'] })!
		a := clock.elapsed().nanoseconds()
		h.respond([str_field(pin, 'single'), 'Ready'])!
		h.submit('review', 'Release')!
		h.step()!
		h.step()!
		b := clock.elapsed().nanoseconds()
		h.restart()!
		c := clock.elapsed().nanoseconds()
		answer := h.settle('review')!
		assert answer == 'Ready'
		assert h.results()!.len == 1
		d := clock.elapsed().nanoseconds()
		server.close()!
		e := clock.elapsed().nanoseconds()
		assert !os.exists(h.dirs.root) && !os.exists(server.runtime.dirs.root)
		if i < 3 { continue }
		start << a
		run << b - a
		restart << c - b
		settle << d - c
		cleanup << e - d
	}
	println(json2.encode({
		'start':   start
		'run':     run
		'restart': restart
		'settle':  settle
		'cleanup': cleanup
	}))
}

fn test_reload_preserves_manifest_and_pending_tool() ! {
	s := driven([Plugin{ name: 'inventory', tools: [approved_tool()] }])!
	defer { s.close() or {} }
	h := test_harness(s, HarnessOptions{ plugins: ['inventory'] })!
	update := Update{
		plugin:      'inventory'
		tool:        'check'
		version:     1
		replay_safe: true
		execute:     fn (_ string, _ json2.Any) !json2.Any {
			return {
				'text': json2.Any('New result')
			}
		}
	}
	for batch in [[update, Update{ ...update, tool: 'none' }], [update, update],
		[Update{ ...update, version: 2 }], [Update{ ...update, plugin: 'other' }],
		[Update{ ...update, replay_safe: false }]] {
		mut rejected := false
		h.reload(batch) or { rejected = true }
		assert rejected
	}
	call := str_field(reference()!, 'single')
	h.respond([call, 'First', call, 'Second'])!
	h.submit('one', 'Review')!
	h.step()!
	mut refused := false
	h.reload([update]) or { refused = true }
	assert refused
	assert h.settle('one')! == 'First'
	assert h.results()![0].text == 'No issues'
	h.reload([update])!
	h.restart()!
	assert h.ask('Review again')! == 'Second'
	assert h.results()!.last().text == 'New result'
	h.close()!
	assert h.transitions() == model.string_list(reference()!, 'reload')
}
