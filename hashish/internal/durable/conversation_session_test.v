module durable

import hashish.internal.model { encode, field, parse_json, render, str_field }
import json2
import os
import rand
import time

fn conversation_dir() !string {
	root := os.join_path(os.temp_dir(), 'vroom-conversations-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn agent_permit(_ string, _ string) bool { return true }

fn agent_event(events chan json2.Any, event string, input json2.Any) !json2.Any {
	docs := query_object(input.as_map(), 'documents')!
	events <- json2.Any({
		'event':     json2.Any(event)
		'documents': docs
	})
	if event == 'init' { return json2.null }
	before := str_field(query_object(docs, 'vroom.metadata')!, 'text')
	if event == 'created' && before == '' { return parse_json('{"metadata":{"text":"created"}}')! }
	if event == 'review' && before == 'created' {
		return parse_json('{"metadata":{"text":"reviewed"}}')!
	}
	return json2.null
}

fn agent_fixture(data map[string]json2.Any, events chan json2.Any) ConversationHost {
	mut installed := []AgentExtension{}
	for raw in field(data, 'installed').as_array() {
		ext := raw.as_map()
		mut tools := []AgentTool{}
		for item in field(ext, 'tools').as_array() {
			t := item.as_map()
			callers := if 'callers' in t { agent_list(t, 'callers') } else { ['model', 'tools'] }
			tools << AgentTool{str_field(t, 'name'), callers, field(t, 'deferred').bool()}
		}
		installed << AgentExtension{str_field(ext, 'name'), tools, agent_list(ext, 'sections')}
	}
	mut created := []ConversationHook{}
	for name in ['created', 'review'] {
		created << ConversationHook{
			name:  name
			apply: fn [events, name] (draft json2.Any) !json2.Any {
				return agent_event(events, name, draft)!
			}
		}
	}
	return ConversationHost{ authorize: agent_permit, installed: installed, defaults: agent_list(data, 'defaults'), created: created }
}

fn agent_compare_documents(raw json2.Any, expected json2.Any, room i64, mut providers map[i64]string) ! {
	mut docs := raw.as_map().clone()
	provider := str_field(query_object(docs, 'pi.provider')!, 'sessionId')
	assert provider.len == 36 && provider[14] == `7` && provider[19] in '89ab'.bytes()
	if previous := providers[room] {
		assert previous == provider
	} else {
		assert provider !in providers.values()
		providers[room] = provider
	}
	docs.delete('pi.provider')
	assert render(docs, .canonical) == render(expected, .canonical)
}

fn test_conversation_documents_follow_pi_through_forks_and_reopens() ! {
	data := parse_json($embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-agents.json').to_string())!.as_map()
	assert str_field(data, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	root := conversation_dir()!
	defer { os.rmdir_all(root) or {} }
	events := chan json2.Any{cap: 6}
	host := agent_fixture(data, events)
	mut s := open_conversations(root, 'agents', 'create', 'demo', host)!
	defer { s.close() }
	mut rooms := map[string]i64{}
	mut entries := map[string]i64{}
	mut providers := map[i64]string{}
	steps := field(data, 'steps').as_array()
	assert steps.len == 96
	mut calls := 0
	for index, row in steps {
		step := row.as_map()
		room := str_field(step, 'room')
		at := str_field(step, 'at')
		op := str_field(step, 'op')
		prior := s.owner.sequence()
		id := rooms[room]
		opts := ConversationOptions{
			agent: if 'agent' in step {
				query_object(step, 'agent')!
			} else {
				map[string]json2.Any{}
			}
			init:  fn [events, room] (draft json2.Any) !json2.Any {
				agent_event(events, 'init', draft)!
				return {
					'metadata': json2.Any({
						'text': json2.Any(room)
					})
				}
			}
		}
		match op {
			'root' { rooms[room] = s.root(opts)! }
			'create' { rooms[room] = s.create(opts)! }
			'fork' { rooms[room] = s.fork(rooms[str_field(step, 'parent')], entries[at], opts)! }
			'configure' { s.configure(id, opts.agent)! }
			'append' { entries[at] = s.append(id, at)! }
			'load' { s.add_tools(id, agent_list(step, 'names'))! }
			'reopen' {
				s.close()
				s = open_conversations(root, 'agents', 'write', 'demo', host)!
			}
			else {
				assert false
			}
		}
		if op in ['root', 'create', 'fork'] {
			assert s.owner.sequence() == prior + int(id == 0)
		}
		if op == 'reopen' || (op == 'configure' && opts.agent.len == 0) {
			assert s.owner.sequence() == prior
		}
		expected := field(step, 'events').as_array()
		assert events.len == expected.len
		for item in expected {
			seen := <-events
			assert str_field(seen.as_map(), 'event') == str_field(item.as_map(), 'event')
			agent_compare_documents(field(seen.as_map(), 'documents'), field(item.as_map(), 'documents'),
				rooms[room], mut providers)!
			calls++
		}
		actual := s.snapshot(rooms[room])!.as_map()
		agent_compare_documents(field(actual, 'documents'), field(step, 'documents'), rooms[room], mut providers)!
		assert render(field(actual, 'agent'), .canonical) == render(field(step, 'resolved'), .canonical), 'step ' + index.str()
	}
	assert calls == 39 && providers.len == 13
}

fn test_conversation_owner_forks_and_visibility() ! {
	root := conversation_dir()!
	defer { os.rmdir_all(root) or {} }
	host := ConversationHost{ authorize: agent_permit }
	s := open_conversations(root, 'visibility', 'create', 'demo', host)!
	defer { s.close() }
	room := s.root(ConversationOptions{ agent: {
		'cwd': json2.Any('/before')
	} })!
	first := s.append(room, 'Visible')!
	s.configure(room, {
		'cwd': json2.Any('/after')
	})!
	last := s.append(room, 'Private')!
	task := s.owner.store.owner.projection.next
	row := {
		'id':             json2.Any(task)
		'conversationId': room
		'kind':           'review'
		'background':     true
		'state':          {
			'status': json2.Any('pending')
		}
	}
	result := s.owner.store.commit(encode({
		'expectedSequence': json2.Any(s.owner.sequence())
		'batches':          [json2.Any([json2.Any({
			'type':  json2.Any('task')
			'value': row
		})])]
	}), ignore_memory_receipt)!
	assert !result.refused
	opts := ConversationOptions{ owner_task: task }
	owned := s.create(opts)!
	branch := s.fork(room, first, opts)!
	assert str_field(query_object(s.snapshot(owned)!.as_map(), 'agent')!, 'cwd') == '/after'
	assert str_field(query_object(s.snapshot(branch)!.as_map(), 'agent')!, 'cwd') == '/before'
	assert query_id(query_object(query_object(s.snapshot(branch)!.as_map(), 'conversation')!, 'owner')!, 'taskId')! == task
	messages := field(s.context(branch)!.as_map(), 'messages').as_array()
	assert messages.len == 1 && str_field(messages[0].as_map(), 'content') == 'Visible'
	before := s.owner.sequence()
	if _ := s.fork(branch, last, opts) {
		assert false
	}
	if _ := s.fork(owned, first, opts) {
		assert false
	}
	if _ := s.fork(room, 0, opts) {
		assert false
	}
	if _ := s.create(ConversationOptions{ owner_task: first }) {
		assert false
	}
	if _ := s.root(opts) {
		assert false
	}
	assert s.owner.sequence() == before
	s.close()
	limited := open_conversations(root, 'visibility', 'write', 'demo', ConversationHost{
		authorize: fn (action string, target string) bool {
			return action != 'read' || target != '1'
		}
	})!
	defer { limited.close() }
	if _ := limited.context(branch) {
		assert false
	}
	if _ := limited.fork(branch, first, ConversationOptions{}) {
		assert false
	}
	if _ := limited.snapshot(room) {
		assert false
	}
	if _ := limited.create(opts) {
		assert false
	}
	assert limited.owner.sequence() == before
}

fn test_conversation_creation_and_agent_errors_roll_back() ! {
	root := conversation_dir()!
	defer { os.rmdir_all(root) or {} }
	host := ConversationHost{ authorize: agent_permit }
	s := open_conversations(root, 'atomic', 'create', 'demo', host)!
	defer { s.close() }
	invalid := ConversationOptions{
		agent: {
			'cwd': json2.Any('/attempt')
		}
		init:  fn (_ json2.Any) !json2.Any { return error('sensitive error') }
	}
	if _ := s.root(invalid) {
		assert false
	} else {
		assert err.msg() == agent_invalid
	}
	assert s.owner.sequence() == 1
	room := s.root(ConversationOptions{})!
	assert room == 1
	entry := s.append(room, 'A')!
	before := s.snapshot(room)!
	if _ := s.fork(room, entry, invalid) {
		assert false
	}
	for value in [
		'{"maxTurns":0}',
		'{"maxTurns":1.1}',
		'{"maxTurns":9007199254740992}',
		'{"model":{"provider":"local","modelId":"x","key":"x"}}',
		'{"thinkingLevel":"forever"}',
		'{"tools":{"add":["new"]}}',
		'{"extensions":[null]}',
		'{"instructions":"Authorization: Bearer abc"}',
		'{"cwd":"bad\\u0000name"}',
		'{"maxTurns":1,"compaction":{"modelOverrides":{"local/m":{"reserveTokens":-1}}}}',
		'{"compaction":{"enabled":1}}',
		'{"compaction":{"keepRecentTokens":2.5}}',
		'{"compaction":{"backgroundTokens":9007199254740992}}',
		'{"other":"unknown"}',
	] {
		if _ := s.configure(room, parse_json(value)!) {
			assert false, value
		}
	}
	store_same(before, s.snapshot(room)!)!
	if _ := open_conversations(root, 'atomic', 'write', 'demo', host) {
		assert false
	}
	s.close()
	for invalid_patch in ['{"metadata":{"token":"private"}}', '{"provider":{}}', 'error'] {
		failing := open_conversations(root, 'atomic', 'write', 'demo', ConversationHost{
			authorize: agent_permit
			created:   [
				ConversationHook{
					name:  'fails'
					apply: fn [invalid_patch] (_ json2.Any) !json2.Any {
						if invalid_patch == 'error' { return error('private') }
						return parse_json(invalid_patch)!
					}
				},
			]
		})!
		if _ := failing.fork(room, entry, ConversationOptions{}) {
			assert false
		} else {
			assert err.msg() == agent_invalid
		}
		failing.close()
	}
	reopened := open_conversations(root, 'atomic', 'write', 'demo', host)!
	defer { reopened.close() }
	store_same(before, reopened.snapshot(room)!)!
	assert reopened.owner.store.owner.projection.memory.state.conversations.len == 1
}

fn test_conversation_saved_settings_do_not_grant_access() ! {
	root := conversation_dir()!
	defer { os.rmdir_all(root) or {} }
	ext := AgentExtension{ name: 'product', tools: [AgentTool{ name: 'review' }] }
	host := ConversationHost{ authorize: agent_permit, installed: [ext] }
	s := open_conversations(root, 'policy', 'create', 'demo', host)!
	defer { s.close() }
	room := s.root(ConversationOptions{})!
	s.add_tools(room, ['review', 'deploy'])!
	before := s.snapshot(room)!
	assert agent_list(query_object(before.as_map(), 'agent')!, 'tools') == ['review']
	s.close()
	for denied in ['tool', 'extension'] {
		limited := open_conversations(root, 'policy', 'write', 'demo', ConversationHost{
			...host
			authorize: fn [denied] (action string, _ string) bool {
				return action != denied && action != 'model'
			}
		})!
		value := limited.add_tools(room, ['review'])!.as_map()
		assert agent_list(value, 'tools').len == 0 && agent_list(value, 'callable').len == 0
		assert agent_list(value, 'deferred').len == 0
		if _ := limited.configure(room, parse_json('{"model":{"provider":"private","modelId":"v1"}}')!) {
			assert false
		}
		current := limited.snapshot(room)!.as_map()
		store_same(field(current, 'documents'), field(before.as_map(), 'documents'))!
		assert field(current, 'sequence') == field(before.as_map(), 'sequence')
		limited.close()
	}
	reconnected := open_conversations(root, 'policy', 'write', 'demo', ConversationHost{
		...host
		installed: [AgentExtension{ name: 'product', tools: [AgentTool{ name: 'deploy', deferred: true }] }]
	})!
	defer { reconnected.close() }
	assert agent_list(query_object(reconnected.snapshot(room)!.as_map(), 'agent')!, 'tools') == ['deploy']
}

fn test_conversation_configuration_permission_applies_to_hooks_and_options() ! {
	root := conversation_dir()!
	defer { os.rmdir_all(root) or {} }
	host := ConversationHost{
		authorize: fn (op string, _ string) bool { return op != 'configure' }
	}
	s := open_conversations(root, 'locked', 'create', 'demo', host)!
	defer { s.close() }
	if _ := s.root(ConversationOptions{ agent: {
		'cwd': json2.Any('/skip')
	} }) {
		assert false
	}
	if _ := s.root(ConversationOptions{
		init: fn (_ json2.Any) !json2.Any {
			return parse_json('{"agent":{"instructions":"late"}}')!
		}
	}) {
		assert false
	}
	assert s.owner.sequence() == 1
	room := s.root(ConversationOptions{})!
	assert room == 1
	if _ := s.configure(room, parse_json('{"tools":[]}')!) {
		assert false
	}
	if _ := s.add_tools(room, ['log']) {
		assert false
	}
	assert s.owner.sequence() == 2
}

fn test_conversation_mid_hook_revocation_close_and_reentry() ! {
	root := conversation_dir()!
	defer { os.rmdir_all(root) or {} }
	for action in ['revoke', 'close', 'reenter'] {
		active := chan ConversationSession{cap: 1}
		revoked := chan bool{cap: 1}
		later := chan bool{cap: 1}
		host := ConversationHost{
			authorize: fn [revoked] (op string, name string) bool {
				return !(revoked.len > 0 && op == 'hook' && name == 'policy')
			}
			created:   [
				ConversationHook{
					name:  'policy'
					apply: fn [active, revoked, action] (_ json2.Any) !json2.Any {
						s := <-active
						if action == 'close' { s.close() }
						if action == 'revoke' { revoked <- true }
						if action == 'reenter' {
							if _ := s.create(ConversationOptions{}) { return error('Reentered') }
						}
						return parse_json('{"agent":{"instructions":"draft"}}')!
					}
				},
				ConversationHook{
					name:  'publish'
					apply: fn [later] (_ json2.Any) !json2.Any {
						later <- true
						return json2.null
					}
				},
			]
		}
		s := open_conversations(root, action, 'create', 'demo', host)!
		active <- s
		if id := s.root(ConversationOptions{}) {
			assert action == 'reenter' && id == 1
			assert later.len == 1
		} else {
			assert action != 'reenter' && later.len == 0
		}
		s.close()
		again := open_conversations(root, action, 'write', 'demo', ConversationHost{ authorize: agent_permit })!
		assert again.owner.sequence() == if action == 'reenter' { 2 } else { 1 }
		again.close()
	}
}

fn test_conversation_reopen_and_historical_fork_latency() ! {
	root := conversation_dir()!
	defer { os.rmdir_all(root) or {} }
	measuring := os.getenv('HASHISH_MEMORY_BENCH') == '1'
	host := ConversationHost{ authorize: agent_permit }
	mut samples := []i64{}
	for i in 0 .. (if measuring { 110 } else { 1 }) {
		name := 'agent-' + i.str()
		timer := time.new_stopwatch()
		s := open_conversations(root, name, 'create', 'demo', host)!
		id := s.root(ConversationOptions{ agent: {
			'instructions': json2.Any('Review invoices')
		} })!
		at := s.append(id, 'April')!
		s.configure(id, {
			'instructions': json2.Any('Review refunds')
		})!
		s.close()
		resumed := open_conversations(root, name, 'write', 'demo', host)!
		fork := resumed.fork(id, at, ConversationOptions{})!
		resumed.close()
		view := open_conversations(root, name, 'write', 'demo', host)!
		parent := view.snapshot(id)!.as_map()
		branch := view.snapshot(fork)!.as_map()
		view.close()
		elapsed := timer.elapsed().nanoseconds()
		assert query_id(branch, 'sequence')! == 5
		assert str_field(query_object(parent, 'agent')!, 'instructions') == 'Review refunds'
		assert str_field(query_object(branch, 'agent')!, 'instructions') == 'Review invoices'
		if i >= 10 { samples << elapsed }
	}
	if !measuring { return }
	mut sorted := samples.clone()
	sorted.sort()
	println(encode({
		'forks':   json2.Any(1)
		'commits': 5
		'reopens': 2
		'warmup':  10
		'samples': samples.len
		'p50Ns':   sorted[49]
		'p95Ns':   sorted[94]
		'p99Ns':   sorted[98]
		'ns':      json2.Any(samples.map(json2.Any(it)))
	}))
}
