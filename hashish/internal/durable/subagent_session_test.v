module durable

import hashish.internal.chord
import hashish.internal.model
import json2
import os
import rand
import time

const sub_room = '00000000-0000-0000-0000-000000000123'

struct SubTest {
mut:
	generation i64  = 7
	expires    i64  = 4102444800000
	approved   bool = true
	use        bool = true
	enabled    bool = true
	block      string
	denied     int
	revoking   bool
	next       []json2.Any
	seen       []json2.Any
	ran        []string
	names      []string
}

fn sub_root() !string {
	root := os.join_path(os.temp_dir(), 'delegated-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn (mut provider SubTest) host() SubagentHost {
	return SubagentHost{
		principal: 'sha256:' + 'b'.repeat(64)
		product:   'billing'
		room:      sub_room
		models:    ['local', 'other']
		version:   1
		authorize: fn [mut provider] (check SubagentCheck) SubagentGrant {
			return SubagentGrant{
				member:     check.principal == 'sha256:' + 'b'.repeat(64) && check.product == 'billing' && check.room == sub_room
				live:       true
				active:     true
				use:        provider.use
				enabled:    provider.enabled
				approved:   provider.approved && (provider.block == '' || check.target != provider.block)
					&& (provider.denied == 0 || check.child.id != provider.denied)
				generation: provider.generation
				expires_ms: provider.expires
			}
		}
		generate:  fn [mut provider] (a SubagentAddress, request json2.Any) !json2.Any {
			provider.seen << request
			provider.names << a.model + '/' + a.name
			if provider.next.len == 0 { return error('private provider error') }
			return provider.next.pop_left()
		}
	}
}

fn (mut provider SubTest) tool(name string, namespace string, main_only bool) SubagentTool {
	return SubagentTool{
		name:        name
		namespace:   namespace
		version:     1
		main_only:   main_only
		replay_safe: true
		accept:      fn (args json2.Any) bool { return args.as_map().len == 0 }
		execute:     fn [mut provider, name] (address SubagentAddress, key string, _ json2.Any) !string {
			if !model.valid_digest(key) { return error('invalid key') }
			provider.ran << address.name + '/' + name
			if provider.revoking { provider.approved = false }
			return 'private review'
		}
	}
}

fn (mut p SubTest) tools() []SubagentTool {
	return [p.tool('read', '', false), p.tool('release', '', true),
		p.tool('catalog_check', 'catalog', false), p.tool('catalog_update', 'catalog', true)]
}

fn (mut p SubTest) open(root string, mode string) !Subagents {
	return open_subagents(root, 'children', mode, 'billing', p.host(), p.tools())!
}

fn test_subagent_management_is_a_separately_registered_namespace() ! {
	mut p := &SubTest{}
	name := sub_prefix + 'config'
	for tool in [p.tool(name, '', false), p.tool('read', sub_namespace, false),
		p.tool(sub_prefix + 'spawn', sub_namespace, false), p.tool(sub_prefix + 'stop', '', false)] {
		if _ := sub_binding(p.host(), [tool], 'children', 'billing') { assert false }
	}
	b := sub_binding(p.host(), [p.tool(name, sub_namespace, false)], 'children', 'billing')!
	assert b.selection(false, []).len == 0
	assert b.selection(false, [name]).len == 0
	assert b.selection(false, [sub_namespace]).map(it.name) == [name]
	assert b.selection(true, []).map(it.name) == [name]
}

fn test_mail_namespace_cannot_be_delegated_even_with_a_missing_scope_flag() ! {
	mut host := &SubTest{}
	root := sub_root()!
	defer { os.rmdir_all(root) or {} }
	direct := mail_namespace + '__send'
	items := [host.tool('read', '', false), host.tool(direct, '', false),
		host.tool('stop', mail_namespace, false)]
	for mode in ['create', 'write'] {
		session := open_subagents(root, 'children', mode, 'billing', host.host(), items)!
		if mode == 'create' {
			session.spawn_child('inherit', SubagentOptions{name: 'first', task: 'Check'})!
			session.spawn_child('named', SubagentOptions{name: 'second', task: 'Check',
				tools: [direct, mail_namespace, 'stop', 'read']})!
		}
		views := session.list(false)!
		assert views.len == 2
		for view in views {
			assert 'read' in view.tools && direct !in view.tools && mail_namespace !in view.tools
		}
		session.close()
	}
}

fn sub_call_reply(name string, args json2.Any) json2.Any {
	return {
		'calls': json2.Any([json2.Any({
			'id':        json2.Any('first')
			'name':      name
			'arguments': args
		})])
	}
}

fn sub_script(code string) json2.Any {
	return sub_call_reply('codemode', {
		'code': json2.Any(code)
	})
}

fn sub_text(text string) json2.Any {
	return {
		'answer': json2.Any(text)
	}
}

fn test_child_turn_reopens_between_callbacks_and_delivers_once() ! {
	root := sub_root()!
	defer { os.rmdir_all(root) or {} }
	mut p := &SubTest{}
	p.next = [sub_call_reply('read', map[string]json2.Any{}), sub_text('Reviewed')]
	s := p.open(root, 'create')!
	defer { s.close() }
	options := SubagentOptions{ name: 'reviewer', task: 'Check invoices', model: 'other', tools: [
		'read',
		'release',
	] }
	view := s.spawn_child('one', options)!
	assert view.agent.id == 1 && view.agent.model == 'other'
	assert view.tools == ['read', 'codemode', sub_prefix + 'send', sub_prefix + 'answer',
		sub_prefix + 'list']
	assert s.spawn_child('one', options)! == view
	if _ := s.spawn_child('one', SubagentOptions{ ...options, task: 'different' }) {
		assert false
	}
	if _ := s.spawn_child('two', options) {
		assert false
	}
	if _ := p.open(root, 'write') {
		assert false
	}
	assert s.run('one', 1)!.state == 'working'
	assert p.ran.len == 0
	s.close()
	second := p.open(root, 'write')!
	defer { second.close() }
	assert second.run('one', 1)!.state == 'working'
	assert p.ran == ['reviewer/read']
	second.close()
	third := p.open(root, 'write')!
	defer { third.close() }
	assert third.run('one', 1)!.text == 'Reviewed'
	assert p.names == ['other/reviewer', 'other/reviewer']
	assert model.encode(p.seen[1]).contains('private review')
	assert !model.encode(p.seen).contains('catalog_update')
	assert !model.encode(p.seen).contains('release')
	assert third.result('one')! == third.answer(1)!
	assert third.pending()!.len == 1
	report := third.pending()![0]
	assert report.from == view.agent && report.text == 'Reviewed' && report.state == 'answered'
	third.close()
	last := p.open(root, 'write')!
	defer { last.close() }
	assert last.pending()! == [report]
	last.acknowledge(report.key)!
	last.acknowledge(report.key)!
	assert last.pending()!.len == 0
	last.close()
	again := p.open(root, 'write')!
	defer { again.close() }
	assert again.pending()!.len == 0
	assert again.run('one', 5)!.text == 'Reviewed'
	assert p.ran.len == 1 && p.seen.len == 2
}

fn test_model_and_tool_boundaries_do_not_disclose_ungranted_content() ! {
	root := sub_root()!
	defer { os.rmdir_all(root) or {} }
	mut p := &SubTest{}
	s := p.open(root, 'create')!
	defer { s.close() }
	for bad in [SubagentOptions{ name: 'main', task: 'run' },
		SubagentOptions{ name: 'bad', task: 'run', model: 'missing' },
		SubagentOptions{ name: 'a\nb', task: 'run' }, SubagentOptions{ name: 'x', task: '' }] {
		if _ := s.spawn_child('refuse', bad) {
			assert false
		}
	}
	assert s.list(false)!.len == 0
	for idx, reply in [
		sub_call_reply('release', map[string]json2.Any{}),
		sub_call_reply('read', map[string]json2.Any{}),
		sub_call_reply('catalog_check', map[string]json2.Any{}),
		sub_script('return await tools.catalog_update({});'),
		sub_script('return await tools.pi__subagents__tools__spawn({});'),
		sub_script('return await tools.pi__subagents__tools__stop({});'),
		sub_script('return await tools.pi__subagents__tools__update({});'),
		sub_script('return await tools.read({});'),
		sub_script('return await tools.catalog_check({});'),
	] {
		p.next << reply
		key := 'blocked' + idx.str()
		row := s.spawn_child(key, SubagentOptions{ name: key, task: 'test', tools: ['catalog_check'], once: true })!
		assert row.tools == sub_kept
		result := s.run(key, 3)!
		assert result.state == 'failed'
		assert !result.text.contains('private')
		assert p.ran.len == 0
	}
	assert s.pending()!.len == 0
	assert s.list(false)!.len == 0
	assert s.list(true)!.len == 9
	p.next = [sub_script('return await tools.catalog_check({});'), sub_text('Approved')]
	approved := s.spawn_child('approved', SubagentOptions{ name: 'blocked1', task: 'verify', tools: ['catalog'], wait: true })!
	assert 'catalog' in approved.tools && 'catalog_check' !in approved.tools
	assert s.run('approved', 3)!.text == 'Approved'
	assert p.ran == ['blocked1/catalog_check']
	assert model.encode(p.seen.last()).contains('private review')
	assert !model.encode(p.seen).contains('catalog_update')
	assert !model.encode(p.seen).contains('__spawn')
	if _ := s.send('collision', 2, 'restore', false) {
		assert false
	}
	assert s.list(false)!.len == 1
}

fn test_live_reference_and_grant_expiry_before_and_after_dispatch() ! {
	root := sub_root()!
	defer { os.rmdir_all(root) or {} }
	mut p := &SubTest{}
	s := p.open(root, 'create')!
	defer { s.close() }
	opt := SubagentOptions{ name: 'inspector', task: 'inspect' }
	p.block = 'catalog_check'
	if _ := s.spawn_child('ask', opt) {
		assert false
	}
	p.block = ''
	p.enabled = false
	if _ := s.spawn_child('ask', opt) {
		assert false
	}
	p.enabled = true
	p.use = false
	if _ := s.spawn_child('ask', opt) {
		assert false
	}
	p.use = true
	s.spawn_child('ask', opt)!
	p.next = [sub_call_reply('read', map[string]json2.Any{}), sub_text('Approved')]
	s.step(1)!
	p.block = 'read'
	if _ := s.step(1) {
		assert false
	}
	assert p.ran.len == 0
	p.block = ''
	p.revoking = true
	if _ := s.step(1) {
		assert false
	}
	assert p.ran.len == 1
	if _ := s.pending() {
		assert false
	}
	p.approved = true
	p.revoking = false
	assert s.result('ask')!.state == 'working'
	p.generation++
	if _ := s.step(1) {
		assert false
	}
	s.close()
	current := p.open(root, 'write')!
	defer { current.close() }
	p.expires = time.now().unix_milli()
	if _ := current.step(1) {
		assert false
	}
	p.expires = 4102444800000
	p.enabled = false
	if _ := current.send('again', 1, 'new task', false) {
		assert false
	}
	assert current.run('ask', 2)!.text == 'Approved'
	assert p.ran.len == 2
	assert current.pending()!.len == 1
	p.enabled = true
	p.block = 'read'
	if _ := current.answer(1) {
		assert false
	}
	assert current.pending()!.len == 0
	assert current.list(true)!.len == 0
}

fn test_user_stop_requires_both_grants_but_not_agent_delegation() ! {
	root := sub_root()!
	defer { os.rmdir_all(root) or {} }
	mut p := &SubTest{}
	s := p.open(root, 'create')!
	defer { s.close() }
	s.spawn_child('check', SubagentOptions{name: 'reviewer', task: 'Check'})!
	p.enabled = false
	p.use = false
	if _ := s.stop('agent', 1, false) { assert false }
	p.block = 'stop'
	if _ := s.user_stop('refused', 1, false) { assert false }
	p.block = ''
	p.approved = false
	if _ := s.user_stop('inactive', 1, false) { assert false }
	p.approved = true
	assert s.result('check')!.state == 'working'
	s.user_stop('authorized', 1, false)!
	assert s.result('check')!.state == 'stopped'
	assert s.pending()!.len == 1
}

fn test_subagent_model_choice_captured_once_including_retry_and_restart() ! {
	root := sub_root()!
	defer { os.rmdir_all(root) or {} }
	mut p := &SubTest{}
	choices := chan string{cap: 4}
	choices <- 'other'
	choices <- 'local'
	choices <- 'missing'
	choices <- ''
	host := SubagentHost{
		...p.host()
		current_model: fn [choices] () !string {
			if choices.len == 0 { return error('unexpected choice') }
			return <-choices
		}
	}
	assert !json2.encode(SubEvent{op: 'spawn'}).contains('captured')
	options := SubagentOptions{name: 'one', task: 'Check'}
	s := open_subagents(root, 'session', 'create', 'billing', host, [])!
	assert s.spawn_child('one', options)!.agent.model == 'other'
	assert s.spawn_child('two', SubagentOptions{name: 'two', task: 'Check', model: 'local'})!.agent.model == 'local'
	assert choices.len == 3
	s.close()
	recovered := open_subagents(root, 'session', 'write', 'billing', host, [])!
	defer { recovered.close() }
	assert recovered.spawn_child('one', options)!.agent.model == 'other'
	if _ := recovered.spawn_child('one', SubagentOptions{...options, model: 'other'}) { assert false }
	assert choices.len == 3
	p.next = [sub_text('Checked')]
	assert recovered.run('one', 2)!.agent.model == 'other'
	assert recovered.update('update', 1, '', none)!.agent.model == 'local'
	assert recovered.update('update', 1, '', none)!.agent.model == 'local'
	for i in 0 .. 3 {
		if _ := recovered.spawn_child('bad' + i.str(), SubagentOptions{name: 'bad', task: 'Check'}) {
			assert false
		}
	}
	assert choices.len == 0
	assert recovered.list(false)!.len == 2
	recovered.close()
	third := open_subagents(root, 'session', 'write', 'billing', host, [])!
	defer { third.close() }
	assert third.update('update', 1, '', none)!.agent.model == 'local'
	assert third.result('one')!.agent.model == 'other'
}

fn test_stop_archive_restore_and_queued_delivery_semantics() ! {
	root := sub_root()!
	defer { os.rmdir_all(root) or {} }
	mut p := &SubTest{}
	s := p.open(root, 'create')!
	defer { s.close() }
	s.spawn_child('start', SubagentOptions{ name: 'invoice', task: 'Verify', tools: []string{} })!
	s.send('new', 1, 'Additional context', false)!
	s.user_stop('person', 1, true)!
	assert s.result('start')!.state == 'stopped'
	assert s.result('new')!.state == 'stopped'
	assert s.pending()!.len == 1
	assert s.pending()![0].text == 'The user stopped this subagent.'
	assert s.list(false)!.len == 0
	assert !s.send('restore', 1, 'Run', false)!.archived
	s.stop('parent', 1, false)!
	assert s.pending()!.len == 1
	view := s.update('change', 1, 'other', ['read'])!
	assert view.agent.model == 'other'
	p.next = [sub_call_reply('read', map[string]json2.Any{}), sub_text('Checked')]
	s.send('again', 1, 'Review again', false)!
	s.step(1)!
	s.send('steer', 1, 'Also check tax', false)!
	s.run('again', 2)!
	assert s.result('steer')!.text == 'Checked'
	assert model.encode(p.seen.last()).contains('Also check tax')
	assert s.pending()!.len == 2
}

fn test_mismatched_registries_and_damaged_log_do_not_replay_callbacks() ! {
	root := sub_root()!
	defer { os.rmdir_all(root) or {} }
	mut p := &SubTest{}
	s := p.open(root, 'create')!
	s.spawn_child('hello', SubagentOptions{ name: 'reader', task: 'Read' })!
	s.close()
	mut changed := p.tools()
	changed[0] = SubagentTool{ ...changed[0], version: 2 }
	if _ := open_subagents(root, 'children', 'write', 'billing', p.host(), changed) {
		assert false
	}
	if _ := open_subagents(root, 'children', 'write', 'other', p.host(), p.tools()) {
		assert false
	}
	payload := json2.encode(SubEvent{ op: 'tools', id: 1, run: 10, phase: 2, text: '[]' })
	chord.commit(root, sub_store, 'children', 2, '3', model.sha(payload), {
		'event': json2.Any(payload)
	}, [])!
	if _ := p.open(root, 'write') {
		assert false
	}
	assert p.seen.len == 0 && p.ran.len == 0
}

struct SubAllow {
	inherit bool
	input   []string
	allowed []string
	shown   []string
}

struct SubGate {
	status  string
	active  bool
	use     bool
	enabled bool
	live    bool
	ran     bool
}

struct SubAlias {
	archived []bool
	id       int
}

struct SubFixture {
	revision string
	grants   []SubAllow
	actions  []SubGate
	aliases  []SubAlias
	answers  []SubagentResult
	order    []int
}

struct SubLoading {
mut:
	waiting bool
	cancel  bool
	waits   int
}

fn test_pinned_pi_selectors_call_gates_aliases_order_and_outcomes() ! {
	fixture := json2.decode[SubFixture]($embed_file('testdata/pi-subagents.json').to_string())!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.grants.len == 65 && fixture.actions.len == 24 && fixture.aliases.len == 8
	mut p := &SubTest{}
	b := sub_binding(p.host(), p.tools(), 'children', 'billing')!
	for grant in fixture.grants {
		selected := b.selection(grant.inherit, grant.input)
		mut allowed := selected.map(it.name)
		allowed << sub_kept
		assert allowed == grant.allowed
		assert sub_tools(selected) == grant.shown
	}
	for row in fixture.actions {
		mut h := &SubLoading{ waiting: row.status == 'loading' }
		host := SubagentHost{
			...p.host()
			authorize:   fn [row, mut h] (req SubagentCheck) SubagentGrant {
				setup := req.action == 'session'
				return SubagentGrant{
					member:     true
					live:       setup || row.live
					loading:    !setup && h.waiting
					active:     setup || row.active
					approved:   true
					use:        row.use
					enabled:    row.enabled
					generation: 1
					expires_ms: 4102444800000
				}
			}
			wait_change: fn [mut h] (_ SubagentCheck) bool {
				h.waits++
				h.waiting = false
				return !h.cancel
			}
		}
		binding := sub_binding(host, [], 'children', 'billing')!
		assert binding.settled(SubagentAddress{}, 'send', 'main') == row.ran
		assert h.waits == if row.status == 'loading' { 1 } else { 0 }
		h.cancel = true
		h.waiting = true
		assert !binding.settled(SubagentAddress{}, 'send', 'main')
	}
	for alias in fixture.aliases {
		mut state := SubState{}
		for index, archived in alias.archived {
			state.children << SubChild{ scope: SubScope{ address: SubagentAddress{index + 1, 'reviewer', 'local'} }, archived: archived }
		}
		assert state.find('reviewer') == alias.id
	}
	mut views := []SubagentView{}
	for i, status in ['idle', 'working', 'failed', 'working', 'stopped'] {
		views << SubagentView{ agent: SubagentAddress{ id: i + 1 }, state: status, last_activity: i + 1 }
	}
	assert sub_order(mut views).map(it.agent.id) == fixture.order
	root := sub_root()!
	defer { os.rmdir_all(root) or {} }
	s := p.open(root, 'create')!
	defer { s.close() }
	p.next = [sub_text('Checked')]
	s.spawn_child('test', SubagentOptions{ name: 'agent', task: 'work' })!
	mut results := [s.run('test', 1)!]
	s.send('second', 1, 'Stop', false)!
	s.user_stop('stop', 1, false)!
	results << s.result('second')!
	s.send('third', 1, 'Fail', false)!
	results << s.run('third', 1)!
	assert results.len == fixture.answers.len
	for i, result in results {
		assert result.state == fixture.answers[i].state && result.text == fixture.answers[i].text
	}
}

fn test_peer_carriers_keep_sender_and_cannot_restore_archives() ! {
	root := sub_root()!
	defer { os.rmdir_all(root) or {} }
	mut p := &SubTest{}
	s := p.open(root, 'create')!
	defer { s.close() }
	empty := SubagentOptions{ name: 'review', task: 'Check', tools: []string{}, wait: true }
	s.spawn_child('review', empty)!
	s.spawn_child('test', SubagentOptions{ ...empty, name: 'test' })!
	p.next = [sub_text('Initial'),
		sub_script('return await tools.pi__subagents__tools__send({to:"test",message:"Run again"});'),
		sub_text('Asked'), sub_text('Green'), sub_text('Final')]
	s.run('test', 1)!
	assert s.run('review', 3)!.text == 'Asked'
	assert s.run('test', 1)!.text == 'Initial'
	assert s.answer(2)!.state == 'working'
	s.step(2)!
	assert s.pending()!.len == 1
	message := s.pending()![0]
	assert message.to == 1 && message.from.id == 2 && message.text == 'Green'
	if _ := s.acknowledge(message.key) {
		assert false
	}
	s.relay(message.key)!
	s.relay(message.key)!
	assert s.pending()!.len == 0
	s.step(1)!
	assert model.encode(p.seen.last()).contains('Green')
	assert s.pending()!.len == 0
	p.denied = 2
	if _ := s.answer(1) {
		assert false
	}
	p.denied = 0
	s.stop('archive', 2, true)!
	s.send('ask', 1, 'Ask sibling', true)!
	p.next = [sub_script('return await tools.pi__subagents__tools__send({to:"test",message:"No"});')]
	assert s.run('ask', 2)!.state == 'failed'
	assert s.list(false)!.len == 1
}

fn test_forward_into_private_parent_twice_even_across_lost_acknowledgement() ! {
	root := sub_root()!
	defer { os.rmdir_all(root) or {} }
	mut p := &SubTest{}
	p.next = [sub_text('Checked')]
	s := p.open(root, 'create')!
	defer { s.close() }
	s.spawn_child('run', SubagentOptions{ name: 'child', task: 'Go' })!
	s.run('run', 1)!
	report := s.pending()![0]
	host := TurnHost{
		model:     'local'
		version:   1
		authorize: fn (_ string, _ string) bool { return true }
		generate:  fn (input json2.Any) !json2.Any {
			messages := model.field(input.as_map(), 'messages').as_array()
			if messages.len != 1 || !model.encode(messages).contains('Checked') {
				return error('Unexpected parent input')
			}
			return {
				'answer': json2.Any('Seen')
			}
		}
	}
	wrong := open_turn_session(root, 'different', 'create', 'billing', host, [])!
	defer { wrong.close() }
	if _ := s.deliver(report.key, wrong) {
		assert false
	}
	parent := open_turn_session(root, sub_room, 'create', 'billing', host, [])!
	defer { parent.close() }
	// Receiver persisted this exact input before the sender crashed.
	key := model.sha(s.owner.binding.manifest + '/' + report.key)
	parent.submit(key, model.encode({
		'sender':       json2.Any('child')
		'conversation': 1
		'outcome':      'answered'
		'text':         'Checked'
	}), 'steer')!
	s.close()
	recovered := p.open(root, 'write')!
	defer { recovered.close() }
	recovered.deliver(report.key, parent)!
	recovered.deliver(report.key, parent)!
	assert recovered.pending()!.len == 0
	assert model.field(parent.view()!.as_map(), 'submissions').as_array().len == 1
	parent.step()!
	assert model.encode(parent.answer(key)!).contains('Seen')
}

fn test_fork_stops_before_parent_run_and_does_not_copy_private_notes() ! {
	root := sub_root()!
	defer { os.rmdir_all(root) or {} }
	mut p := &SubTest{}
	s := p.open(root, 'create')!
	defer { s.close() }
	host := TurnHost{
		model:     'local'
		version:   1
		authorize: fn (_ string, _ string) bool { return true }
		generate:  fn (_ json2.Any) !json2.Any {
			return {
				'answer': json2.Any('Prior decision')
			}
		}
	}
	parent := open_turn_session(root, sub_room, 'create', 'billing', host, [])!
	defer { parent.close() }
	parent.submit('old', 'Earlier release', 'reject')!
	parent.step()!
	parent.write_note('private', 'Private note', '')!
	parent.submit('new', 'Keep this out', 'reject')!
	parent.submit('queue', 'Also private', 'steer')!
	opts := SubagentOptions{ name: 'audit', task: 'Verify invoices', tools: []string{} }
	s.spawn_fork('fork', opts, parent)!
	s.spawn_child('fresh', SubagentOptions{ ...opts, name: 'fresh' })!
	s.close()
	resumed := p.open(root, 'write')!
	defer { resumed.close() }
	p.next = [sub_text('OK'), sub_text('Current')]
	resumed.step(1)!
	resumed.step(2)!
	fork := model.encode(p.seen[0])
	assert fork.contains('Earlier release') && fork.contains('Prior decision') && fork.contains('Verify invoices')
	assert !fork.contains('Private note') && !fork.contains('Keep this out') && !fork.contains('Also private')
	assert !model.encode(p.seen[1]).contains('Earlier release')
	p.block = resumed.owner.state.get(1)!.fork
	if _ := resumed.answer(1) {
		assert false
	}
	assert resumed.answer(2)!.text == 'Current'
	snapshot := '[{"role":"toolResult","toolName":"release"}]'
	if _ := sub_prior(snapshot, resumed.owner.state.get(1)!.scope) {
		assert false
	}
}

fn sub_stepping(s Subagents, result chan string) {
	s.step(1) or {
		result <- 'refused'
		return
	}
	result <- 'published'
}

fn test_stop_during_model_discards_late_results_without_losing_accepted_messages() ! {
	root := sub_root()!
	defer { os.rmdir_all(root) or {} }
	mut p := &SubTest{}
	ready := chan bool{cap: 1}
	finish := chan bool{cap: 1}
	result := chan string{cap: 1}
	h := SubagentHost{
		...p.host()
		generate: fn [ready, finish] (_ SubagentAddress, _ json2.Any) !json2.Any {
			ready <- true
			select {
				_ := <-finish {
				}
				10 * time.second {
					return error('deadline')
				}
			}
			return {
				'answer': json2.Any('Late answer')
			}
		}
	}
	s := open_subagents(root, 'children', 'create', 'billing', h, p.tools())!
	defer { s.close() }
	s.spawn_child('work', SubagentOptions{ name: 'billing', task: 'Review' })!
	spawn sub_stepping(s, result)
	select {
		_ := <-ready {
		}
		10 * time.second {
			return error('Model never entered')
		}
	}
	assert s.answer(1)!.state == 'working'
	if _ := s.step(1) {
		assert false
	}
	s.send('two', 1, 'Steer', false)!
	s.user_stop('cancel', 1, false)!
	finish <- true
	outcome := <-result
	assert outcome == 'refused'
	assert s.pending()!.len == 1
	assert s.result('two')!.state == 'stopped'
	assert s.answer(1)!.state == 'stopped'
	s.close()
	resumed := p.open(root, 'write')!
	defer { resumed.close() }
	assert resumed.answer(1)!.state == 'stopped'
	assert resumed.pending()!.len == 1
	assert !json2.encode(resumed.pending()!).contains('Late answer')
}

fn test_subagent_cost_samples() ! {
	mut p := &SubTest{}
	mut samples := [][]i64{}
	for i in 0 .. 33 {
		root := sub_root()!
		defer { os.rmdir_all(root) or {} }
		p.next = [sub_call_reply('read', map[string]json2.Any{}), sub_text('Ready')]
		s := p.open(root, 'create')!
		mut timer := time.new_stopwatch()
		s.spawn_child('ask', SubagentOptions{ name: 'review', task: 'Review', tools: ['read'] })!
		start := timer.elapsed().nanoseconds()
		timer.restart()
		s.run('ask', 3)!
		turn := timer.elapsed().nanoseconds()
		s.close()
		timer.restart()
		current := p.open(root, 'write')!
		reopen := timer.elapsed().nanoseconds()
		assert current.answer(1)!.text == 'Ready'
		assert current.pending()!.len == 1
		timer.restart()
		current.acknowledge(current.pending()![0].key)!
		ack := timer.elapsed().nanoseconds()
		current.close()
		if i >= 3 { samples << [start, turn, reopen, ack] }
	}
	assert p.ran.len == 33 && p.seen.len == 66
	println(json2.encode(samples))
}
