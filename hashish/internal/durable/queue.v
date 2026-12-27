module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { field, str_field, strings_any }
import json2
import time

// Authorization needs the stored provider and policy before taking a lease.
// Keep the fencing token private even while another worker holds a claim.
pub fn task_info(root string, product string, id string, task_id string) !json2.Any {
	validate_scope(product)!
	validate_id(id)!
	validate_id(task_id)!
	snapshot := chord.select_docs(root, product, id, ['summary', 'task-' + task_id])!
	checked_summary(snapshot, product)!
	mut task := stored_task(snapshot, task_id)!
	public_task(mut task)!
	return task
}

// The active queue is private metadata in the versioned summary. Rooms
// predating the queue require a scan only while old work is outstanding.
// The next task mutation records the recovered queue in its transaction.
fn active_ids(root string, product string, summary map[string]json2.Any) ![]string {
	active := number(field(summary, 'activeTasks'))!
	if active > 32 { return error('Invalid Vroom queue size') }
	mut ids := []string{}
	if 'activeTaskIds' in summary {
		for raw in field(summary, 'activeTaskIds').as_array() {
			if raw !is string { return error('Invalid Vroom queue ID') }
			id := raw.str()
			validate_id(id)!
			if id in ids { return error('Duplicate Vroom queue ID') }
			ids << id
		}
	} else if active > 0 {
		snapshot := chord.at(root, product, str_field(summary, 'id'), number(field(summary, 'revision'))!)!
		for key, value in snapshot.docs {
			if !key.starts_with('task-') || str_field(value.as_map(), 'status') !in ['sleeping', 'pending', 'running'] {
				continue
			}
			id := key[5..]
			validate_id(id)!
			ids << id
		}
	}
	if ids.len != active { return error('Inconsistent Vroom queue') }
	return ids
}

// Only a queue observed from empty can be known to have no dependencies.
// Stamp the proof at every commit. A legacy writer that adds a follow-up
// cannot silently carry a stale fast path into a newer revision.
fn independent_queue(summary map[string]json2.Any, revision int) bool {
	if 'independentAt' !in summary || 'activeTaskIds' !in summary || revision < 1 { return false }
	stamp := number(field(summary, 'independentAt')) or { return false }
	return stamp == revision
}

fn update_queue(root string, product string, mut summary map[string]json2.Any, task map[string]json2.Any) ! {
	mut ids := active_ids(root, product, summary)!
	id := str_field(task, 'id')
	if str_field(task, 'status') in ['sleeping', 'pending', 'running'] {
		if ids.len == 0 { summary['independentAt'] = field(summary, 'revision') }
		if 'waitingFor' in task { summary.delete('independentAt') }
		if id !in ids { ids << id }
	} else {
		index := ids.index(id)
		if index < 0 { return error('Missing active Vroom task') }
		ids.delete(index)
	}
	if ids.len > 32 { return error('Too many active Vroom tasks') }
	summary['activeTasks'] = ids.len
	if ids.len > 0 {
		summary['activeTaskIds'] = strings_any(ids)
	} else {
		summary.delete('activeTaskIds')
		summary.delete('independentAt')
	}
}

struct Candidate {
	created string
	room    string
	id      string
	kind    string
}

pub fn pending(root string, product string, actor string, limit int) ![]json2.Any {
	return discover(root, product, actor, limit, false, [], '', '')!
}

// Aliases cannot contain a slash. Preserve the legacy bare alias only
// for workers without a model selector, even on a mixed-version queue.
pub fn queue_model(provider string, model_id string) string {
	if model_id == '' { return provider }
	return provider + '/' + model_id
}

// Both levels belong to the reviewed choice. The separator is outside
// the vocabulary of provider names, model IDs and thinking levels.
pub fn queue_choice(provider string, model_id string, thinking string, run_thinking string) string {
	key := queue_model(provider, model_id)
	if thinking == '' && run_thinking == '' { return key }
	return key + '#' + thinking + '#' + run_thinking
}

// Filter generations before choosing the oldest tasks. Revoked providers
// cannot crowd out newer runnable work. An empty list permits checks only.
pub fn pending_for(root string, product string, actor string, limit int, allowed_providers []string, opts QueuePolicy) ![]json2.Any {
	return discover(root, product, actor, limit, true, allowed_providers, '', opts.pin)!
}

// Check the current summary only. A browser view must not launch workers
// for an archived room, an unknown address, or an ambiguous summary.
pub fn room_open(root string, product string, id string) !bool {
	validate_scope(product)!
	validate_id(id)!
	snapshot := chord.select_docs(root, product, id, ['summary'])!
	summary := checked_summary(snapshot, product)!
	return field(summary, 'archived') == json2.Any(false)
}

@[params]
pub struct QueuePolicy {
pub:
	pin string
}

// A room worker must never fall back to a product-wide scan. Read exactly
// this room, even when another room has an older task or a broken queue.
pub fn pending_in_room(root string, product string, actor string, id string, limit int,
	allowed_providers []string, opts QueuePolicy) ![]json2.Any {
	validate_id(id)!
	return discover(root, product, actor, limit, true, allowed_providers, id, opts.pin)!
}

// Discovery never grants a lease. Read each room at its summary revision,
// keep only the earliest limit candidates, then let claim recheck ownership,
// status and expiry against the most recent state.
fn discover(root string, product string, actor string, limit int, restrict_providers bool,
	allowed_providers []string, room string, pin string) ![]json2.Any {
	validate_scope(product)!
	validate_actor(actor)!
	if limit < 1 || limit > 100 { return error('Expected a Vroom task limit of 1 to 100') }
	mut allowed := map[string]bool{}
	for key in allowed_providers { allowed[key] = true }
	mut queue := []Candidate{}
	now := time.now().unix_milli()
	snapshots := if room == '' {
		chord.list(root, product, 'summary')!
	} else {
		[chord.select_docs(root, product, room, ['summary'])!]
	}
	for snapshot in snapshots {
		summary := checked_summary(snapshot, product)!
		ids := active_ids(root, product, summary)!
		if ids.len == 0 { continue }
		tasks := chord.select_at(root, product, snapshot.id, snapshot.revision, ids.map('task-' + it))!
		for id in ids {
			task := stored_task(tasks, id)!
			if str_field(task, 'actor') != actor { continue }
			kind := if str_field(task, 'kind') == 'generation' { 'generation' } else { 'check' }
			if kind == 'generation' && restrict_providers {
				provider := str_field(task, 'provider')
				key := queue_choice(provider, str_field(task, 'modelId'), str_field(task, 'thinkingLevel'),
					str_field(task, 'runThinkingLevel'))
				if !contracts.poll_route(valid_name(provider), key in allowed, 'deferred' in task,
					pin != '', str_field(task, 'policyDigest') == pin) {
					continue
				}
			}
			if 'waitingFor' in task && 'readyRevision' !in task { continue }
			if claim_decision(task, true, now)! !in [1, 2] { continue }
			item := Candidate{str_field(task, 'createdAt'), snapshot.id, id, kind}
			mut pos := queue.len
			for pos > 0 && queue[pos - 1].created > item.created { pos-- }
			if pos >= limit { continue }
			queue.insert(pos, item)
			if queue.len > limit { queue.delete_last() }
		}
	}
	mut result := []json2.Any{}
	for item in queue {
		result << json2.Any({
			'id': json2.Any(item.room)
			'taskId': json2.Any(item.id)
			'kind': json2.Any(item.kind)
		})
	}
	return result
}
