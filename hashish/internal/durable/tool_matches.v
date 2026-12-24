module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { digest, field, read_alias, str_field, strings_any }
import json2
import rand
import time

// Only a person's own manual edits advance this marker. A fork starts a
// new revision sequence and inherits the selection at its cut, not a clock.
fn tool_edit_key(actor string) string {
	return 'edited-' + tool_key(actor)
}

// Reserve up to eight new names per authorized call before the first call.
// Hidden or temporarily unavailable names still occupy their saved slots.
pub fn require_match_capacity(root string, product string, actor string, id string, revision int,
	candidates []string, limit int) ! {
	if limit !in 2 .. 5 { return error('Invalid discovery budget') }
	_, prior := tool_names(root, product, actor, id, revision)!
	if prior.len + 8 * limit > 32 && model.loaded_tool_names(prior, candidates).len > 32 {
		return error('Clear saved tools or turn off saving matches')
	}
}

// Reconstruct names from the host's sealed continuation. Neither the worker
// nor the caller supplies a list of tools to persist. A digest ties the
// entire declaration sequence to the result committed under this lease.
fn matched_names(task map[string]json2.Any, packet map[string]json2.Any) ![]string {
	intent := field(task, 'toolIntent').as_map()
	limit := model.tool_call_limit(task, 4)!
	if str_field(packet, 'toolMode') != 'read' || model.tool_call_limit(packet, 4)! != limit {
		return error('Unverified tool discovery budget')
	}
	ids := model.read_result_ids(packet, limit)!
	saved_count := model.initial_tool_count(packet)!
	if ('includeSavedTools' in task) != (saved_count > 0) {
		return error('Unverified saved tool offer')
	}
	if !contracts.match_receipt('saveToolMatches' in task && model.discovery_requested(task)!,
		str_field(intent, 'name') == 'tool_search',
		str_field(task, 'toolSearchDigest') == str_field(packet, 'toolSearchDigest'),
		str_field(task, 'toolOutputDigest') == digest(packet),
		ids.len > 0 && ids.last() == str_field(intent, 'id')) {
		return error('Unverified tool discovery result')
	}
	results := field(packet, 'toolResults').as_array()
	last := results.last().as_map()
	if str_field(last, 'name') != 'tool_search' || str_field(last, 'arguments') != str_field(intent, 'arguments')
		|| results.len != read_history(task, limit)!.len + 1 {
		return error('Unverified tool discovery sequence')
	}
	mut names := []string{}
	for index, value in field(packet, 'modelTools').as_array() {
		if index <= saved_count { continue }
		name := str_field(value.as_map(), 'name')
		if !read_alias(name) || name == 'tool_search' || name in names {
			return error('Invalid saved discovery alias')
		}
		names << name
	}
	return names
}

// A second commit preserves the fork boundary between the result and the
// load. Replaying the last search after either commit is idempotent.
// A manual edit wins against every subsequent load from this prompt.
pub fn save_tool_matches(root string, product string, actor string, id string, task_id string,
	lease string, packet map[string]json2.Any, guard fn () !) !bool {
	validate_scope(product)!
	validate_actor(actor)!
	validate_id(id)!
	validate_id(task_id)!
	key := tool_key(actor)
	marker := tool_edit_key(actor)
	for _ in 0 .. 8 {
		snapshot := chord.select_docs(root, product, id, ['summary', 'task-' + task_id, key, marker])!
		mut summary := checked_summary(snapshot, product)!
		task := stored_task(snapshot, task_id)!
		if !contracts.durable_settle(str_field(task, 'actor') == actor,
			str_field(task, 'status') == 'running', lease != '' && str_field(task, 'lease') == lease,
			time.now().unix_milli() < field(task, 'leaseUntil').i64()) {
			return error('Vroom task lease lost')
		}
		matches := matched_names(task, packet)!
		original := if 'queuedRevision' in task { number(field(task, 'queuedRevision'))! - 1 }
			else { number(field(task, 'inputRevision'))! }
		edited := if marker in snapshot.docs { number(field(snapshot.docs, marker))! } else { 0 }
		if edited > snapshot.revision { return error('Invalid selection edit revision') }
		prior := if key in snapshot.docs { saved_names(field(snapshot.docs, key))! } else { []string{} }
		merged := model.loaded_tool_names(prior, matches)
		if !contracts.append_matches(original, edited, prior.len, merged.len) {
			if edited <= original && merged.len > 32 { return error('Saved tool limit exceeded') }
			return false
		}
		guard()!
		until := field(task, 'leaseUntil').i64()
		final_check := fn [guard, until] () ! {
			guard()!
			if time.now().unix_milli() >= until { return error('Vroom task lease lost') }
		}
		mut entry := {
			'action':    json2.Any('tool_load')
			'actor':     actor
			'requestId': rand.uuid_v4()
			'at':        timestamp()
			'taskId':    task_id
		}
		mut put := {key: json2.Any(strings_any(merged))}
		commit_entry_checked(root, product, digest(entry), snapshot.revision, mut summary, mut entry,
			mut put, final_check) or {
			if err.msg() == 'Revision conflict' { continue }
			return err
		}
		return true
	}
	return error('Revision conflict')
}
