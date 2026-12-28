module durable

import hashish.internal.chord
import hashish.internal.model { field, key_order, str_field }
import json2

const default_provider_key = 'provider-default'

struct ProviderChoice {
	provider     string
	model_id     string
	thinking     string
	run_thinking string
}

// Keep the original scalar for a worker with no selected model. A model
// and its optional levels occupy one versioned document. Missing fields
// in a partial choice are never inferred from a newer provider policy.
fn saved_provider(snapshot chord.Snapshot) !ProviderChoice {
	if default_provider_key !in snapshot.docs { return ProviderChoice{} }
	value := field(snapshot.docs, default_provider_key)
	if value is string {
		provider := str_field(snapshot.docs, default_provider_key)
		if valid_name(provider) { return ProviderChoice{ provider: provider } }
	} else if value is map[string]json2.Any {
		provider := str_field(value, 'provider')
		model_id := str_field(value, 'modelId')
		if value.len == 2 + 2 * int('thinkingLevel' in value) && valid_name(provider)
			&& valid_model(model_id) && valid_thinking_choice(value) {
			return ProviderChoice{provider, model_id, str_field(value, 'thinkingLevel'),
				str_field(value, 'runThinkingLevel')}
		}
	}
	return error('Invalid Vroom provider setting')
}

fn project_provider(snapshot chord.Snapshot, mut result map[string]json2.Any) ! {
	choice := saved_provider(snapshot)!
	if choice.provider != '' { result['defaultProvider'] = choice.provider }
	if choice.model_id != '' { result['defaultModelId'] = choice.model_id }
	if choice.thinking != '' {
		result['defaultThinkingLevel'] = choice.thinking
		result['defaultRunThinkingLevel'] = choice.run_thinking
	}
}

// The authorized settings panel needs the compare-and-swap revision and
// archive state, but no title, transcript, files, pins or active work.
pub fn provider_setting(root string, product string, id string) !json2.Any {
	validate_scope(product)!
	validate_id(id)!
	snapshot := chord.select_docs(root, product, id, ['summary', default_provider_key])!
	summary := checked_summary(snapshot, product)!
	archived := field(summary, 'archived')
	if 'archived' in summary && archived !is bool { return error('Invalid Vroom archive state') }
	mut result := {
		'id':       json2.Any(id)
		'product':  product
		'revision': field(summary, 'revision')
		'archived': archived is bool && archived
	}
	project_provider(snapshot, mut result)!
	return result
}

fn newest_first(a &json2.Any, b &json2.Any) int {
	at := str_field(a.as_map(), 'updatedAt')
	bt := str_field(b.as_map(), 'updatedAt')
	if at > bt { return -1 }
	if at < bt { return 1 }
	return key_order(str_field(a.as_map(), 'id'), str_field(b.as_map(), 'id'))
}

fn public_summary(snapshot chord.Snapshot, product string) !map[string]json2.Any {
	mut summary := checked_summary(snapshot, product)!
	summary.delete('activeTaskIds')
	summary.delete('independentAt')
	summary.delete('emptyIndexAt')
	summary.delete('emptyHead')
	summary.delete('legacyThrough')
	summary.delete('summaryDigest')
	summary.delete('hasResetMessage')
	return summary
}

pub fn list(root string, product string) ![]json2.Any {
	mut view := chord.read_view(root)!
	defer { view.close() }
	return list_in(view, product)
}

pub fn list_in(view chord.ReadView, product string) ![]json2.Any {
	validate_scope(product)!
	mut rooms := []json2.Any{}
	for snapshot in view.list(product, 'summary')! {
		rooms << json2.Any(public_summary(snapshot, product)!)
	}
	rooms.sort_with_compare(newest_first)
	return rooms
}

fn committed_entry(docs map[string]json2.Any, revision int) !map[string]json2.Any {
	key := 'entry-' + revision.str()
	item := docs[key] or { return error('Missing Vroom entry') }
	entry := item.as_map()
	if number(field(entry, 'revision'))! != revision { return error('Unexpected Vroom revision') }
	if str_field(entry, 'action') == 'reset' && 'message' in entry
		&& !text_ok(str_field(entry, 'message'), 4096, true) {
		return error('Invalid Vroom continuation')
	}
	return entry
}

// The child sees a frozen prefix of the parent's active transcript. Keep
// each original (room, revision) pair so two branches do not collide.
fn inherited(root string, product string, summary map[string]json2.Any, depth int) ![]json2.Any {
	if 'sourceId' !in summary { return []json2.Any{} }
	if depth >= 16 { return error('Vroom fork depth exceeded') }
	source := str_field(summary, 'sourceId')
	validate_id(source)!
	snapshot := chord.at(root, product, source, number(field(summary, 'sourceRevision'))!)!
	parent := checked_summary(snapshot, product)!
	reset := number(field(parent, 'resetRevision'))!
	mut entries := if reset == 0 { inherited(root, product, parent, depth + 1)! } else { []json2.Any{} }
	start := reset - int('hasResetMessage' in parent)
	for offset in start .. snapshot.revision {
		mut entry := committed_entry(snapshot.docs, offset + 1)!.clone()
		entry['inherited'] = true
		entry['sourceId'] = source
		entries << json2.Any(entry)
	}
	return entries
}

pub fn read(root string, product string, id string) !json2.Any {
	return read_room(root, product, id, false, StepReader{})!
}

// For the authorized engine only. A stored alias never grants access to a
// provider. Resolve it against current approvals before presenting it.
pub fn read_with_provider(root string, product string, id string) !json2.Any {
	return read_room(root, product, id, true, StepReader{})!
}

// One consistent snapshot for the local transcript, optional preference,
// live state and checkpoints. Worker fencing tokens stay private.
fn read_room(root string, product string, id string, with_provider bool, reader StepReader) !json2.Any {
	validate_scope(product)!
	validate_id(id)!
	snapshot := chord.read(root, product, id)!
	mut result := public_summary(snapshot, product)!
	if with_provider {
		project_provider(snapshot, mut result)!
		selection := profile_selection(snapshot)!
		if selection.profile != '' {
			result['compactionProvider'] = selection.provider
			result['compactionProfile'] = selection.profile
		}
	}
	mut entries := inherited(root, product, result, 0)!
	mut tasks := []json2.Any{}
	for offset in 0 .. snapshot.revision {
		entry := committed_entry(snapshot.docs, offset + 1)!
		entries << json2.Any(entry)
		action := str_field(entry, 'action')
		if action in ['submit', 'queue', 'hold'] || (action == 'generate' && 'afterTaskId' !in entry && 'wake' !in entry) {
			task_id := str_field(entry, 'taskId')
			mut task := stored_task(snapshot, task_id)!
			view := reader.rows(task, field(result, 'archived').bool())
			public_task(mut task)!
			task.delete('streamSteps')
			if rows := view { task['streamSteps'] = rows }
			// Only the worker lookup needs the original prompt budget for placement.
			task.delete('onOverflow')
			task.delete('resumeRequestId')
			task.delete('resumePending')
			task.delete('overflowInputRevision')
			task.delete('toolCallLimit')
			task.delete('allowToolSearch')
			task.delete('toolSearchDigest')
			task.delete('includeSavedTools')
			task.delete('saveToolMatches')
			tasks << json2.Any(task)
		}
	}
	result['entries'] = entries
	result['tasks'] = tasks
	result['pins'] = field(snapshot.docs, 'pins')
	return result
}

// A watch cursor addresses this room only. Inherited entries cannot change,
// so clients hydrate them once via read and resume at the local revision.
pub fn watch(root string, product string, id string, since int, limit int) ![]json2.Any {
	mut view := chord.read_view(root)!
	defer { view.close() }
	return watch_in(view, product, id, since, limit)
}

pub fn watch_in(view chord.ReadView, product string, id string, since int, limit int) ![]json2.Any {
	validate_scope(product)!
	validate_id(id)!
	mut entries := []json2.Any{}
	for change in view.watch(product, id, since, limit)! {
		entries << json2.Any(committed_entry(change.put, change.revision)!)
	}
	return entries
}
