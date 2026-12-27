module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { digest, field, str_field }
import json2
import rand

const bad_reset = 'Invalid queued Vroom reset'

fn reset_range(revision int, handoff bool, mut summary map[string]json2.Any, mut put map[string]json2.Any) {
	summary['resetRevision'] = revision
	if handoff {
		summary['hasResetMessage'] = true
	} else {
		summary.delete('hasResetMessage')
	}
	summary['messageCount'] = 0
	summary['pinCount'] = 0
	put['pins'] = []json2.Any{}
}

// A room can have independent tasks. A conversation cut is safe only
// when every other active task descends from this particular run.
fn reset_chain(root string, product string, snapshot chord.Snapshot, summary map[string]json2.Any,
	id string) !(chord.Snapshot, string, int) {
	ids := active_ids(root, product, summary)!
	if id !in ids { return error(bad_reset) }
	tasks := chord.select_at(root, product, snapshot.id, snapshot.revision, ids.map('task-' + it))!
	links := waiting_links(tasks, ids)!
	mut current := id
	mut descendants := 0
	for (current in links) {
		current = links[current]
		descendants++
		if descendants >= ids.len { return error(bad_reset) }
	}
	return tasks, links[id], descendants
}

fn queue_reset(root string, product string, snapshot chord.Snapshot, args map[string]json2.Any,
	mut summary map[string]json2.Any, mut entry map[string]json2.Any, mut put map[string]json2.Any) ! {
	id := str_field(args, 'taskId')
	tasks, _, descendants := reset_chain(root, product, snapshot, summary, id)!
	mut task := stored_task(tasks, id)!
	if !contracts.reset_admission(snapshot.revision, number(field(summary, 'activeTasks'))!,
		descendants, field(summary, 'archived') == json2.Any(false),
		'resetTaskId' !in summary && 'resetRequest' !in task,
		str_field(task, 'actor') == str_field(entry, 'actor'),
		str_field(task, 'status') == 'running', str_field(task, 'kind') == 'generation') {
		return error(bad_reset)
	}
	// Admission is visible. The continuation cannot enter the active
	// conversation, a model input or an export until the reset commits.
	entry['action'] = 'queue_reset'
	entry.delete('message')
	task['resetRequest'] = args
	summary['resetTaskId'] = id
	put['task-' + id] = task
}

fn pending_reset(summary map[string]json2.Any, task map[string]json2.Any) !bool {
	targeted := str_field(summary, 'resetTaskId') == str_field(task, 'id')
	if targeted != ('resetRequest' in task) { return error(bad_reset) }
	return targeted
}

fn discard_reset(mut summary map[string]json2.Any, mut task map[string]json2.Any) {
	task.delete('resetRequest')
	summary.delete('resetTaskId')
}

// A checkpoint that wins the lease decides whether the request stays
// queued, is withdrawn, or will be committed as the next revision.
fn take_reset(operation Operation, mut summary map[string]json2.Any, mut task map[string]json2.Any) !int {
	state := contracts.reset_boundary(pending_reset(summary, task)!, operation == .respond,
		operation == .tool_result, str_field(task, 'status') in ['failed', 'aborted'])
	if state < 0 { return error(bad_reset) }
	if state != 0 { discard_reset(mut summary, mut task) }
	if state == 2 {
		task['status'] = 'aborted'
		task['reason'] = 'reset'
	}
	return state
}

// Bind the private payload to the original actor, task, revision and
// idempotency receipt. A reconstructed worker must use the same request.
fn reset_record(root string, product string, snapshot chord.Snapshot, actor string, id string,
	state int) !(int, map[string]json2.Any) {
	before := stored_task(snapshot, id)!
	args := field(before, 'resetRequest').as_map()
	revision := validate(args, 'apply')!
	if revision < 1 || revision >= snapshot.revision { return error(bad_reset) }
	request := str_field(args, 'requestId')
	fingerprint := digest(json2.Any({
		'actor':   json2.Any(actor)
		'product': product
		'args':    args
	}))
	prior := chord.lookup(root, product, snapshot.id, request, fingerprint)!
	next := contracts.reset_revision(snapshot.revision, revision + 1, state,
		prior.duplicate && prior.revision == revision + 1 && str_field(args, 'action') == 'reset'
		&& str_field(args, 'id') == snapshot.id && str_field(args, 'taskId') == id
		&& str_field(before, 'actor') == actor)
	if next == 0 { return error(bad_reset) }
	mut draft := {
		'kind': json2.Any('pi.reset')
		'head': json2.Any('self')
	}
	if 'message' in args {
		draft['model'] = [json2.Any({
			'role': json2.Any('user')
			'content': field(args, 'message')
		})]
	}
	q := inbox_snapshot(1, [json2.Any({
		'id':    json2.Any(revision + 1)
		'mode':  'write'
		'entry': draft
	})])!
	plan := q.apply_boundary(InboxBoundary{
		at: if state == 2 { 'postTools' } else { 'final' }
		entry_ids: [i64(next)]
	})!
	if !plan.reset || plan.head != next || plan.entries.len != 1 || !plan.remaining.checkpoint() {
		return error(bad_reset)
	}
	mut reset := {
		'action': json2.Any('reset')
		'at': timestamp()
		'actor': actor
		'requestId': rand.uuid_v4()
		'taskId': id
		'queueRequestId': request
	}
	if 'message' in args { reset['message'] = field(args, 'message') }
	return next, reset
}

// Both positions are historically addressable. No worker can see an
// answer or tool result at the live head before the reset and successor.
fn commit_reset(root string, product string, snapshot chord.Snapshot, state int,
	mut summary map[string]json2.Any, mut entry map[string]json2.Any, mut put map[string]json2.Any,
	guard fn () !) !chord.Receipt {
	id := str_field(entry, 'taskId')
	next, mut reset := reset_record(root, product, snapshot, str_field(entry, 'actor'), id, state)!
	original := checked_summary(snapshot, product)!
	tasks, child_id, descendants := reset_chain(root, product, snapshot, original, id)!
	if descendants != number(field(summary, 'activeTasks'))! { return error(bad_reset) }
	if stage_entry(root, product, snapshot.revision, mut summary, mut entry, mut put)!.len != 0 {
		return error(bad_reset)
	}
	mut second := map[string]json2.Any{}
	mut after := summary.clone()
	reset_range(next, 'message' in reset, mut after, mut second)
	if child_id != '' {
		mut child := stored_task(tasks, child_id)!
		child['readyRevision'] = next
		child['readyReset'] = if 'message' in reset { 'handoff' } else { 'empty' }
		child['updatedAt'] = field(reset, 'at')
		second['task-' + child_id] = child
	}
	remove := stage_entry(root, product, next - 1, mut after, mut reset, mut second)!
	return chord.commit_pair_retiring(root, product, snapshot.id, snapshot.revision,
		chord.PairWrite{str_field(entry, 'requestId'), digest(entry), put},
		chord.PairWrite{str_field(reset, 'requestId'), digest(reset), second}, remove, guard)!
}

// Verify the reset and preceding event at their frozen revisions before
// the engine can publish the new prompt. Neither event is a fresh grant.
fn check_reset_parent(root string, product string, room string, ready int,
	task map[string]json2.Any, event map[string]json2.Any, parent map[string]json2.Any) ! {
	if ready < 3 { return error(bad_reset) }
	prev := chord.select_at(root, product, room, ready - 1, ['entry-' + (ready - 1).str()])!
	prior := committed_entry(prev.docs, ready - 1)!
	actor := str_field(task, 'actor')
	id := str_field(task, 'waitingFor')
	kind := if 'message' in event { 'handoff' } else { 'empty' }
	bound := str_field(event, 'action') == 'reset' && str_field(event, 'taskId') == id
		&& str_field(event, 'actor') == actor && str_field(event, 'queueRequestId') != ''
		&& str_field(task, 'readyReset') == kind && str_field(prior, 'taskId') == id
		&& str_field(prior, 'actor') == actor && str_field(parent, 'actor') == actor
		&& same_model(parent, task) && str_field(parent, 'policyDigest') == str_field(task, 'policyDigest')
	if !contracts.reset_predecessor(bound, str_field(prior, 'action') == 'respond',
		str_field(parent, 'status') == 'completed', str_field(prior, 'action') == 'tool_result',
		str_field(parent, 'status') == 'aborted' && str_field(parent, 'reason') == 'reset') {
		return error(bad_reset)
	}
}
