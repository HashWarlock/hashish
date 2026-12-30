module roomplugins

import hashish.internal.contracts
import hashish.internal.model
import json2

// A book is private to a single transaction. Discard it on any refusal.
// Only the owner can write the defaults. Reports affect the observations
// and can retire choices for conversations that the worker actually owns.
struct SessionBook {
mut:
	profile  map[string]json2.Any
	settings map[string]json2.Any
	listed   map[string]json2.Any
	archived map[string]json2.Any
}

fn (b &SessionBook) thread_name(key string) string {
	return source_text(model.field(b.settings, key), 'name')
}

fn (b &SessionBook) occupied(name string, except string) bool {
	for key, value in b.settings {
		if key != except && key !in b.archived && source_text(value, 'name') == name { return true }
	}
	return false
}

fn (b &SessionBook) check() ! {
	if !profile_keys(b.profile, ['createdAt', 'main', 'model', 'location', 'standIn'], [])
		|| !source_uint(model.field(b.profile, 'createdAt')) || !profile_label(model.str_field(b.profile, 'main'))
		|| !profile_model(model.field(b.profile, 'model')) || !profile_location(model.field(b.profile, 'location'))
		|| !profile_string(model.field(b.profile, 'standIn'), true)
		|| b.settings.len > 1024 || b.listed.len > 1024 {
		return error(owner_invalid)
	}
	main := model.str_field(b.profile, 'main')
	mut active := map[string]bool{}
	for key, value in b.settings {
		if !profile_settings(value) || key != source_text(value, 'conversation') {
			return error(owner_invalid)
		}
		name := source_text(value, 'name')
		if name == '' { continue }
		if key == main || key !in b.listed { return error(owner_invalid) }
		if key in b.archived { continue }
		if name in active { return error(owner_invalid) }
		active[name] = true
	}
	for key, value in b.listed {
		if !profile_observation(value) || key != source_text(value, 'conversation') {
			return error(owner_invalid)
		}
	}
	for key, value in b.archived {
		if value !is bool || !value.bool() || key !in b.listed { return error(owner_invalid) }
	}
}

fn unobserved_thread(key string, name string) json2.Any {
	return {
		'conversation':   json2.Any(key)
		'name':           name
		'model':          json2.null
		'location':       json2.null
		'run':            {
			'kind': json2.Any('idle')
		}
		'lastActivityAt': 0
	}
}

fn (mut b SessionBook) choose_model(key string, mut row map[string]json2.Any, asked json2.Any, registering bool) {
	default_model := model.field(b.profile, 'model')
	source := contracts.session_model_source(registering, b.thread_name(key) != '', asked !is json2.Null,
		default_model !is json2.Null)
	match source {
		0 { row.delete('model') }
		1 { row['model'] = json2.null }
		2 { row['model'] = asked }
		else { row['model'] = default_model }
	}
}

fn (mut b SessionBook) register_agent(data json2.Any) ! {
	if !profile_settings(data) || !profile_keys(data, ['conversation', 'name'], [
		'model',
		'location',
		'tools',
		'forkedAt',
		'reply',
	]) {
		return error(owner_invalid)
	}
	key := source_text(data, 'conversation')
	name := source_text(data, 'name')
	if !contracts.session_register_agent(key == model.str_field(b.profile, 'main'), name == 'main',
		b.thread_name(key) != '', b.occupied(name, key)) {
		return error(owner_invalid)
	}
	mut row := data.as_map().clone()
	b.choose_model(key, mut row, source_value(data, 'model'), true)
	b.settings[key] = row
	b.listed[key] = unobserved_thread(key, name)
	b.archived.delete(key)
}

fn (mut b SessionBook) edit(method string, data json2.Any) ! {
	if method == 'named' && profile_keys(data, [], []) {
		b.profile['standIn'] = ''
		return
	}
	if method == 'addAgent' {
		b.register_agent(data)!
		return
	}
	key := source_text(data, 'conversation')
	target := 'conversation' in data.as_map()
	if target && !profile_label(key) { return error(owner_invalid) }
	main := key == model.str_field(b.profile, 'main')
	name := b.thread_name(key)
	if method == 'setMain' {
		if !profile_keys(data, ['conversation'], []) || name != '' { return error(owner_invalid) }
		if key !in b.listed { b.listed[key] = unobserved_thread(key, 'main') }
		b.profile['main'] = key
		return
	}
	if method == 'archive' {
		hidden := source_value(data, 'archived')
		if !profile_keys(data, ['conversation', 'archived'], []) || hidden !is bool
			|| !contracts.session_archive_choice(key in b.listed, main, key in b.archived, hidden,
				name != '' && b.occupied(name, key)) {
			return error(owner_invalid)
		}
		if hidden.bool() { b.archived[key] = true } else { b.archived.delete(key) }
		return
	}
	column := match method {
		'setModel' { 'model' }
		'moveLocation' { 'location' }
		'setTools' { 'tools' }
		'setCompaction' { 'compaction' }
		else { return error(owner_invalid) }
	}
	scope := contracts.session_choice_scope(column in ['model', 'location'], target, main, key in b.listed, name != '')
	if scope == 0 || !profile_keys(data, [column], ['conversation']) { return error(owner_invalid) }
	value := source_value(data, column)
	if scope in [1, 3] { b.profile[column] = value }
	if scope == 1 { return }
	mut row := if key in b.settings {
		model.field(b.settings, key).as_map().clone()
	} else {
		{
			'conversation': json2.Any(key)
		}
	}
	if column == 'model' {
		b.choose_model(key, mut row, value, false)
	} else if column == 'location' && value is json2.Null {
		row.delete('location')
	} else {
		row[column] = value
	}
	if row.len == 1 { b.settings.delete(key) } else { b.settings[key] = row }
}

fn (mut b SessionBook) observe_threads(data json2.Any, whole bool) ! {
	mut next := map[string]json2.Any{}
	mut ended := map[string]bool{}
	for entry in source_list(data, 'conversations') {
		key := source_text(entry, 'conversation')
		if !profile_observation(entry) || key in next { return error(owner_invalid) }
		next[key] = entry
	}
	for item in source_list(data, 'ended') {
		if item !is string || !profile_label(item) || item.str() in ended || item.str() in next {
			return error(owner_invalid)
		}
		ended[item.str()] = true
	}
	if next.len > 1024 || ended.len > 1024 { return error(owner_invalid) }
	main := model.str_field(b.profile, 'main')
	keys := if whole { b.listed.keys() } else { ended.keys() }
	for key in keys {
		if contracts.session_end_choice(key == main, b.thread_name(key) != '', whole, key in next, key in ended) {
			b.listed.delete(key)
			b.settings.delete(key)
			b.archived.delete(key)
		}
	}
	for key, value in next {
		if whole || key in b.listed { b.listed[key] = value }
	}
}

struct ThreadOrder {
	id string
	at i64
}

fn (b &SessionBook) snapshot(session string, agent string, work SessionWork) string {
	mut out := b.profile.clone()
	out['session'] = session
	out['agentThing'] = agent
	out['work'] = {
		'incarnation':   json2.Any(work.incarnation)
		'seq':           work.seq
		'run':           work.run
		'busy':          work.busy
		'wakeAt':        work.wake_at
		'lastMessageAt': work.last_message_at
		'answeredAt':    work.answered_at
		'pending':       work.pending()
	}
	mut variants := []json2.Any{}
	for key in b.settings.keys().sorted() { variants << model.field(b.settings, key) }
	out['settings'] = variants
	mut order := []ThreadOrder{cap: b.listed.len}
	for key, row in b.listed {
		order << ThreadOrder{key, source_value(row, 'lastActivityAt').i64()}
	}
	order.sort_with_compare(fn (a &ThreadOrder, b &ThreadOrder) int {
		if a.at == b.at { return model.key_order(b.id, a.id) }
		return if a.at > b.at { -1 } else { 1 }
	})
	mut visible := []json2.Any{}
	mut hidden := []json2.Any{}
	mut agents := []json2.Any{}
	mut retired := []json2.Any{}
	for entry in order {
		key := entry.id
		item := model.field(b.listed, key)
		if key in b.archived { hidden << json2.Any(key) } else { visible << item }
		if b.thread_name(key) == '' { continue }
		mut sub := item.as_map().clone()
		sub['forked'] = 'forkedAt' in model.field(b.settings, key).as_map()
		if key in b.archived { retired << json2.Any(sub) } else { agents << json2.Any(sub) }
	}
	out['conversations'] = visible
	out['archived'] = hidden
	out['subagents'] = agents
	out['archivedAgents'] = retired
	return model.render(out, .canonical)
}
