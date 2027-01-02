module roomplugins

import json2

fn (snapshot PublicationSnapshot) required_intact() bool {
	mut stack := []string{}
	mut by_name := map[string]PublicationItem{}
	for item in snapshot.items {
		if item.required { stack << item.name }
		by_name[item.name] = item
	}
	mut checked := map[string]bool{}
	for stack.len > 0 {
		key := stack.pop()
		if key in checked { continue }
		item := by_name[key] or { return false }
		if !item.enabled { return false }
		checked[key] = true
		stack << read_manifest(item.manifest, false).requires
	}
	return true
}

fn (snapshot PublicationSnapshot) changed(key string, entry PublicationItem, removing bool) []PublicationItem {
	mut rows := snapshot.items.filter(it.key != key)
	if !removing { rows << entry }
	return rows
}

fn publication_result(key string, outcome json2.Any) json2.Any {
	return {
		'source':  json2.Any(key)
		'label':   json2.Any(key)
		'outcome': outcome
	}
}

fn publication_reply(changes []json2.Any) json2.Any {
	return {
		'changes':       json2.Any(changes)
		'rollout':       json2.Any({
			'kind': json2.Any('none')
		})
		'restartNeeded': json2.Any(false)
	}
}

fn publication_failure(key string, why string) json2.Any {
	return publication_reply([publication_result(key, source_problem('refused', why))])
}

fn (mut s PublicationHost) publish_one(change json2.Any) !json2.Any {
	if source_kind(change) == 'remove' {
		key := source_key(change)
		if !s.state.removable(change) { return publication_failure(key, publication_changed) }
		remaining := s.state.changed(key, PublicationItem{}, true)
		if !(PublicationSnapshot{ items: remaining }).required_intact() {
			return publication_failure(key, 'Required plugin dependency')
		}
		s.commit_snapshot(remaining, 1)!
		return publication_reply([publication_result(key, json2.Any({
			'kind': json2.Any('removed')
		}))])
	}
	staged := source_value(change, 'staged')
	key := source_key(staged)
	next := s.package_for(source_text(staged, 'request'), source_value(staged, 'artifact')) or {
		return publication_failure(key, 'Source review changed. Look it up again.')
	}
	if !s.state.accepts(next, staged, true) || key in s.state.conflicts([next]) {
		return publication_failure(key, 'Source or dependencies changed. Look it up again.')
	}
	selected := source_names(source_value(change, 'turnOn'))!
	mut items := s.state.switches(selected, true, s.state.offered(next))!
	items << PublicationItem{ ...next, revision: s.state.revision + 1 }
	if !(PublicationSnapshot{ items: items }).required_intact() {
		return publication_failure(key, 'Missing required plugin dependency')
	}
	// Turning on offered dependencies and installing the new manifest
	// share one durable commit. The next switch effect only acknowledges it.
	s.commit_snapshot(items, 1)!
	return publication_reply([publication_result(key, json2.Any({
		'kind':     json2.Any('installed')
		'artifact': source_body(next.artifact)!
	}))])
}

// Prepare the whole update before judging names. Replacing A with B and
// C with A is valid even when the second change was submitted first.
fn (mut s PublicationHost) publish_updates(batch []json2.Any) !json2.Any {
	mut requested := []string{}
	mut chosen := []PublicationItem{}
	mut refused := map[string]bool{}
	for change in batch {
		if source_kind(change) != 'update' { return error(source_invalid) }
		staged := source_value(change, 'staged')
		key := source_key(staged)
		if key == '' || key in requested { return error(source_invalid) }
		requested << key
		item := s.package_for(source_text(staged, 'request'), source_value(staged, 'artifact')) or {
			refused[key] = true
			continue
		}
		if !s.state.accepts(item, staged, false) {
			refused[key] = true
			continue
		}
		chosen << item
	}
	conflicts := s.state.conflicts(chosen)
	mut replacements := map[string]PublicationItem{}
	for item in chosen {
		if item.key in conflicts { refused[item.key] = true } else { replacements[item.key] = item }
	}
	mut projected := []PublicationItem{}
	for row in s.state.items {
		item := replacements[row.key] or {
			projected << row
			continue
		}
		// Switches belong to names. Retain the setting of a name which
		// moves to a different source in the same publication.
		prior := s.state.by_name(item.name) or { item }
		projected << PublicationItem{ ...item, revision: s.state.revision + 1, enabled: item.required || prior.enabled }
	}
	if !(PublicationSnapshot{ items: projected }).required_intact() {
		for key in requested { refused[key] = true }
	}
	mut results := []json2.Any{}
	for key in requested {
		if key in refused {
			results << publication_result(key, source_problem('refused', 'Source changed or name unavailable'))
			continue
		}
		before := s.state.by_key(key) or { return error(source_invalid) }
		after := replacements[key] or { return error(source_invalid) }
		results << publication_result(key, json2.Any({
			'kind': json2.Any('updated')
			'from': source_body(before.artifact)!
			'to':   source_body(after.artifact)!
		}))
	}
	passing := requested.len - refused.len
	if passing > 0 { s.commit_snapshot(projected, passing)! }
	return publication_reply(results)
}

fn (mut s PublicationHost) publish_batch(value json2.Any) !json2.Any {
	if value !is []json2.Any || value.as_array().len !in 1 .. 257 || s.state.revision >= 2147483647 {
		return error(source_invalid)
	}
	batch := value.as_array()
	if batch.len == 1 && source_kind(batch[0]) in ['add', 'remove'] {
		return s.publish_one(batch[0])!
	}
	return s.publish_updates(batch)!
}

fn (mut s PublicationHost) change_switches(args json2.Any, acknowledge bool) !json2.Any {
	if args !is map[string]json2.Any || args.as_map().len != 2 || source_value(args, 'on') !is bool {
		return error(source_invalid)
	}
	names := source_names(source_value(args, 'plugins'))!
	if names.len == 0 { return error(source_invalid) }
	on := source_flag(args, 'on')
	next := s.state.switches(names, on, names) or {
		return source_problem('refused', 'Plugin switch unavailable')
	}
	if !(PublicationSnapshot{ items: next }).required_intact() {
		return source_problem('refused', 'Required plugin dependency')
	}
	if next != s.state.items {
		if acknowledge { return error(publication_changed) }
		s.commit_snapshot(next, names.len)!
	}
	mut switched := []json2.Any{}
	for name in names {
		switched << json2.Any({
			'plugin': json2.Any(name)
			'on':     json2.Any(on)
		})
	}
	return {
		'kind':     json2.Any('delivered')
		'switched': json2.Any(switched)
	}
}
