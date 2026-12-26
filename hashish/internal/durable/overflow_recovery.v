module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { digest, field, str_field }
import json2

// Only a direct, unmodified turn may resume. Validate every intervening
// event, including the paired intent and result of each retained read.
// Any other room edit, preview, discovery or policy choice closes review.
fn overflow_chain(root string, product string, id string, failed int, task map[string]json2.Any) bool {
	if str_field(task, 'kind') != 'generation' || !overflow_eligible(task)
		|| 'resumeRequestId' in task || 'overflowInputRevision' in task {
		return false
	}
	input := number(field(task, 'inputRevision')) or { return false }
	attempt := number(field(task, 'attempt')) or { return false }
	if input < 1 || attempt < 1 || attempt > 9 { return false }
	pairs := if 'toolOutputs' in task { field(task, 'toolOutputs').as_array().len } else { 0 }
	if 'retainToolResults' in task {
		if pairs !in 1 .. 5 || failed - input != 2 + attempt + 2 * pairs { return false }
		limit := model.tool_call_limit(task, 4) or { return false }
		history := read_history(task, limit) or { return false }
		check_retained(task, limit, history.len, true) or { return false }
	} else if failed - input != 1 + 2 * attempt { return false }
	mut names := []string{}
	for r in input .. failed { names << 'entry-' + r.str() }
	history := chord.select_at(root, product, id, failed - 1, names) or { return false }
	before := committed_entry(history.docs, input) or { return false }
	task_id := str_field(task, 'id')
	if str_field(before, 'action') == 'compact' && str_field(before, 'requestId') == auto_child_id(task_id) {
		return false
	}
	// In both routes the first two events admit and start the prompt.
	// For a timer, publication belongs to the first claim, not admission.
	first := committed_entry(history.docs, input + 1) or { return false }
	scheduled := str_field(first, 'action') == 'hold'
	if str_field(first, 'requestId') != task_id || 'wake' in first {
		return false
	}
	if scheduled {
		start := start_ms(field(first, 'wakeAt')) or { return false }
		activation := committed_entry(history.docs, input + 2) or { return false }
		at := start_ms(field(activation, 'activatedAt')) or { return false }
		if 'message' in first || !contracts.overflow_timer('waitForRelease' in first,
			str_field(activation, 'wake'), start, at) { return false }
	} else if 'wakeAt' in first || 'waitForRelease' in first { return false }
	mut position := 0
	mut claims := 1
	for r in input + 1 .. failed {
		row := committed_entry(history.docs, r) or { return false }
		if str_field(row, 'taskId') != task_id || field(row, 'actor') != field(task, 'actor')
			|| 'interrupted' in row {
			return false
		}
		action := str_field(row, 'action')
		if scheduled && r == input + 1 { continue }
		if 'wake' in row && (!scheduled || r != input + 2) { return false }
		if r == input + 1 || (scheduled && r == input + 2) {
			if action != 'generate' || field(row, 'message') != field(task, 'prompt') { return false }
		} else if pairs > 0 && r - input > 2 {
			position = contracts.retained_event(position, pairs, action)
			if action == 'claim' { claims++ }
			if position < 0 || str_field(row, 'status') != 'running'
				|| field(row, 'attempt').int() != claims { return false }
		} else if (r - input) % 2 == 0 {
			if action != 'claim' { return false }
		} else if action != 'fail' || str_field(row, 'status') != 'pending' {
			return false
		}
	}
	return pairs == 0 || (position == pairs * 2 && claims == attempt)
}

struct OverflowTurn {
	original map[string]json2.Any
	attached []json2.Any
	task     map[string]json2.Any
	input    int
	keep     i64
	pressure ContextPressure
}

// Read the failed generation at the requested cut so a later, exact
// receipt replay can recheck the original authorization and input digest.
fn overflow_turn(root string, product string, actor string, id string, revision int,
	task_id string, hooks AutoSummary) !OverflowTurn {
	validate_id(task_id)!
	if revision < 1 || revision > 2147483645 || !hooks.allowed {
		return error('Overflow review unavailable')
	}
	hooks.guard()!
	snapshot := chord.select_at(root, product, id, revision, ['summary', 'task-' + task_id,
		'entry-' + revision.str()])!
	head := checked_summary(snapshot, product)!
	task := stored_task(snapshot, task_id)!
	last := committed_entry(snapshot.docs, revision)!
	if str_field(task, 'actor') != actor || str_field(task, 'policyDigest') != hooks.pin
		|| ('retryPolicy' in task) != (hooks.retry.len > 0)
		|| (hooks.retry.len > 0 && digest(field(task, 'retryPolicy')) != digest(hooks.retry))
		|| str_field(task, 'status') != 'failed' || str_field(task, 'reason') != 'context_overflow'
		|| field(task, 'overflowReview') != json2.Any(true) || str_field(last, 'taskId') != task_id
		|| str_field(last, 'action') != 'fail' || str_field(last, 'reason') != 'context_overflow'
		|| field(head, 'archived') != json2.Any(false) || number(field(head, 'activeTasks'))! != 0
		|| !overflow_chain(root, product, id, revision, task) {
		return error('Overflow review unavailable')
	}
	input := number(field(task, 'inputRevision'))!
	original := read_context_at(root, product, id, input, 32768)!.as_map()
	// Reopen only the original immutable file versions. Never put file
	// projections into the conversation from which the summary is drafted.
	attached := if 'attachments' in task {
		resolve_attachments(root, product, id, generation_source_revision(input, task)!,
			field(task, 'attachments'))!
	} else { []json2.Any{} }
	if hooks.projection(original, attached, task, true)!.base != str_field(task, 'contextDigest') {
		return error('Original generation context changed')
	}
	pressure := context_pressure(root, product, id, input, str_field(task, 'prompt'), hooks.context_window, hooks.policy)!
	// The original question is now the newest message. Retain it in full
	// in addition to the policy suffix, and compare with the pre-send cut.
	keep := hooks.policy.keep_recent_tokens + pressure.prompt_tokens
	if keep > 20000 || contracts.overflow_recovery(true, 'resumeRequestId' in task,
		hooks.policy.enabled, pressure.through > pressure.previous_through, false) != 1 {
		return error('No eligible overflow selection')
	}
	return OverflowTurn{original, attached, task, input, keep, pressure}
}

// The review cannot include the question in its summary child. The
// request must match the original prompt and model exactly when accepted.
pub fn overflow_plan(root string, product string, actor string, id string, revision int,
	task_id string, hooks AutoSummary) !json2.Any {
	validate_scope(product)!
	validate_actor(actor)!
	validate_id(id)!
	turn := overflow_turn(root, product, actor, id, revision, task_id, hooks)!
	plan := summary_plan(root, product, id, revision, int(turn.keep))!.as_map()
	if number(field(plan, 'through'))! != turn.pressure.through
		|| number(field(plan, 'total'))! - 1 != turn.pressure.total || !can_draft_plan(plan) {
		return error('Overflow selection unavailable')
	}
	hooks.guard()!
	return plan
}

// The summary belongs to the new cut. Project its retained entries and
// pins from the original input, excluding the already recorded question.
fn summarized_room(root string, product string, input chord.Snapshot, mid chord.Snapshot) !map[string]json2.Any {
	note := saved_summary(mid, checked_summary(mid, product)!)!
	if !contracts.overflow_resume(note.len > 0, field(note, 'revision').int() == mid.revision
		&& str_field(note, 'sourceId') == input.id) {
		return error('Missing placed summary')
	}
	prior := project_with_summary(root, product, input, 32768, note)!.as_map()
	mut room := public_summary(mid, product)!
	for key in ['entries', 'omittedEntries', 'pins', 'contextSummary'] {
		room[key] = field(prior, key)
	}
	return room
}

pub fn resumed_context(root string, product string, id string, revision int,
	task map[string]json2.Any) !json2.Any {
	base := number(field(task, 'overflowInputRevision'))!
	request := str_field(task, 'resumeRequestId')
	validate_id(request)!
	if base < 1 || base >= revision || revision != number(field(task, 'inputRevision'))! {
		return error('Invalid recovery revision')
	}
	input := chord.select_at(root, product, id, base, ['summary', 'pins', 'context-summary'])!
	task_id := str_field(task, 'id')
	validate_id(task_id)!
	mid := chord.select_at(root, product, id, revision, ['summary', 'context-summary',
		'entry-' + revision.str(), 'task-' + task_id])!
	// The summary and continuation commit together. At the first revision
	// the task still holds its original, authorized source references.
	submitted := stored_task(mid, task_id)!
	if str_field(submitted, 'status') != 'failed' || str_field(submitted, 'reason') != 'context_overflow'
		|| field(submitted, 'actor') != field(task, 'actor')
		|| !contracts.attachment_resume(number(field(submitted, 'inputRevision'))!, base,
			'attachments' in submitted, 'attachments' in task,
			field(submitted, 'attachments') == field(task, 'attachments')) {
		return error('Recovery source changed')
	}
	check_resumed_reads(submitted, task)!
	note := committed_entry(mid.docs, revision)!
	if str_field(note, 'action') != 'compact' || str_field(note, 'requestId') != auto_child_id(request)
		|| field(note, 'actor') != field(task, 'actor') || field(note, 'automatic') != json2.Any(true) {
		return error('Invalid recovery summary')
	}
	return summarized_room(root, product, input, mid)!
}

fn stage_resume(root string, product string, recovery OverflowTurn, turn map[string]json2.Any,
	hashes []string, mut summary map[string]json2.Any, mut entry map[string]json2.Any, mut put map[string]json2.Any) ! {
	mut task := recovery.task.clone()
	task.delete('reason')
	task.delete('overflowReview')
	task.delete('onOverflow')
	task['inputRevision'] = field(turn, 'revision')
	task['contextDigest'] = field(turn, 'contextDigest')
	task['resumeRequestId'] = field(turn, 'requestId')
	task['overflowInputRevision'] = recovery.input
	task['resumePending'] = true
	task['status'] = 'pending'
	if 'retainToolResults' in task { bind_recovered_reads(mut task, hashes)! }
	task['updatedAt'] = field(entry, 'at')
	entry['action'] = 'resume'
	entry['taskId'] = field(task, 'id')
	entry['status'] = 'pending'
	entry['attempt'] = field(task, 'attempt')
	update_queue(root, product, mut summary, task)!
	put['task-' + str_field(task, 'id')] = task
}

fn compact_receipt(product string, turn map[string]json2.Any, revision int, overflow_id string) json2.Any {
	mut ack := receipt(product, turn, revision).as_map().clone()
	if overflow_id != '' { ack['taskId'] = overflow_id }
	return ack
}
