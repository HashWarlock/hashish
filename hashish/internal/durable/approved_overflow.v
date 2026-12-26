module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { digest, field, str_field, valid_digest }
import json2

fn overflow_eligible(turn map[string]json2.Any) bool {
	if 'includeTools' in turn || 'allowToolCalls' in turn {
		if !retained_reads(turn) { return false }
	}
	return turn.keys().all(it !in ['afterTaskId',
		'waitForRelease', 'maxPolls', 'autoCompact', 'queuedRevision'])
}

fn overflow_consent(value json2.Any) !string {
	if value !is map[string]json2.Any || value.as_map().len != 2
		|| field(value.as_map(), 'share') != json2.Any(true)
		|| !valid_digest(str_field(value.as_map(), 'hash')) {
		return error('Expected approval to share the reviewed overflow summary')
	}
	return str_field(value.as_map(), 'hash')
}

// Rebuild the exact prefix the owner saw before submission, even after a
// lost acknowledgement. A later cut includes the prompt in the retained
// suffix and therefore has a different hash. Compare its contents below.
fn original_selection(root string, product string, id string, revision int, pin string,
	hooks AutoSummary) !map[string]json2.Any {
	validate_scope(product)!
	validate_id(id)!
	keep := hooks.policy.keep_recent_tokens
	if !hooks.allowed || !hooks.policy.enabled || revision <= 0 || !valid_digest(pin)
		|| !contracts.summary_budget(hooks.context_window, hooks.policy.reserve_tokens, keep,
			hooks.policy.background_tokens) {
		return error('Overflow approval unavailable')
	}
	hooks.guard()!
	snapshot := chord.select_at(root, product, id, revision, ['summary','context-summary'])!
	summary := checked_summary(snapshot, product)!
	if field(summary, 'archived') != json2.Any(false) || number(field(summary, 'activeTasks'))! != 0 {
		return error('Overflow approval requires an idle room')
	}
	selection := summary_selection(root, product, snapshot, summary, int(keep), false)!
	plan := summary_envelope(product, id, revision, int(keep), selection)!.as_map()
	if str_field(plan, 'hash') != pin || selection.entries.len == 0 || !can_draft_plan(plan) {
		return error('Review the original overflow selection')
	}
	return plan
}

// Consent is part of the idempotent submission and stored only with the
// task. It cannot be added at execution time or supplied by a worker.
pub fn generate_with_overflow(root string, product string, actor string, turn map[string]json2.Any,
	hooks AutoSummary) !json2.Any {
	validate_actor(actor)!
	if !overflow_eligible(turn) || str_field(turn, 'policyDigest') != hooks.pin {
		return error('Expected a reviewed direct generation')
	}
	pin := overflow_consent(field(turn, 'onOverflow'))!
	id := str_field(turn, 'id')
	revision := validate(turn, 'generate')!
	original_selection(root, product, id, revision, pin, hooks)!
	pressure := context_pressure(root, product, id, revision, str_field(turn, 'prompt'), hooks.context_window, hooks.policy)!
	if pressure.status == 'blocking' || pressure.through <= pressure.previous_through
		|| hooks.policy.keep_recent_tokens + pressure.prompt_tokens > 20000 {
		return error('Overflow recovery requires an eligible original prompt')
	}
	return generate_checked(root, product, actor, turn, hooks.guard)!
}

// A stable, separate key lets the owner reuse a completed private draft
// after process loss. The ordinary overflow path handles the atomic pair,
// revalidation, budget checks, and the single-use resume fence.
pub fn recover_approved(root string, product string, actor string, id string, task_id string,
	hooks AutoSummary) !json2.Any {
	validate_scope(product)!
	validate_actor(actor)!
	validate_id(id)!
	validate_id(task_id)!
	snapshot := chord.select_docs(root, product, id, ['summary', 'task-' + task_id])!
	task := stored_task(snapshot, task_id)!
	if str_field(task, 'actor') != actor || str_field(task, 'policyDigest') != hooks.pin {
		return error('Overflow recovery unavailable')
	}
	pin := overflow_consent(field(task, 'onOverflow'))!
	plan := overflow_plan(root, product, actor, id, snapshot.revision, task_id, hooks)!.as_map()
	original := original_selection(root, product, id, number(field(task, 'inputRevision'))!, pin, hooks)!
	mut matches := true
	for key in ['previousThrough', 'previousSummary', 'through', 'entries'] {
		if digest(field(plan, key)) != digest(field(original, key)) { matches = false }
	}
	if !contracts.overflow_preapproved(hooks.allowed, valid_digest(pin), overflow_eligible(task),
		str_field(task, 'status') == 'failed' && str_field(task, 'reason') == 'context_overflow',
		field(task, 'overflowReview') == json2.Any(true), 'resumeRequestId' in task, matches) {
		return error('Overflow selection changed')
	}
	mut args := {
		'id':          json2.Any(id)
		'requestId':   auto_child_id('overflow:' + task_id)
		'revision':    snapshot.revision
		'prompt':      field(task, 'prompt')
		'autoCompact': json2.Any({
			'overflowTaskId': json2.Any(task_id)
			'hash':           field(plan, 'hash')
			'share':          true
		})
	}
	for name in choice_fields(task) { args[name] = field(task, name) }
	return auto_compact(root, product, actor, args, hooks)!
}
