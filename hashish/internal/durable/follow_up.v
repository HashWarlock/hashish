module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { digest, field, str_field, strings_any, valid_digest }
import json2
import rand

// An unspecified model stays unspecified for the entire chain. Explicit
// choices are case-sensitive, including when both workers share an alias.
fn same_model(parent map[string]json2.Any, child map[string]json2.Any) bool {
	return str_field(parent, 'provider') == str_field(child, 'provider')
		&& ('modelId' in parent) == ('modelId' in child)
		&& str_field(parent, 'modelId') == str_field(child, 'modelId')
		&& str_field(parent, 'thinkingLevel') == str_field(child, 'thinkingLevel')
		&& str_field(parent, 'runThinkingLevel') == str_field(child, 'runThinkingLevel')
}

fn same_generation(parent map[string]json2.Any, child map[string]json2.Any, vacant bool) bool {
	return contracts.durable_dependency(str_field(parent, 'kind') == 'generation'
		&& str_field(child, 'kind') == 'generation',
		str_field(parent, 'status') in ['pending', 'running'],
		str_field(parent, 'actor') == str_field(child, 'actor'),
		same_model(parent, child),
		str_field(parent, 'policyDigest') == str_field(child, 'policyDigest')
			&& digest(field(parent, 'maxPolls')) == digest(field(child, 'maxPolls'))
			&& digest(field(parent, 'retryPolicy')) == digest(field(child, 'retryPolicy')), vacant)
}

// Each edge owns a single-slot inbox. Its conversation is local to this
// projection of one Chord room. The queue revision is the submission ID.
fn follow_up_inbox(task map[string]json2.Any) !Inbox {
	queued := number(field(task, 'queuedRevision'))!
	prompt := str_field(task, 'prompt')
	if queued <= 1 || number(field(task, 'inputRevision'))! != queued - 1
		|| !text_ok(prompt, 4096, true) || str_field(task, 'status') != 'pending'
		|| str_field(task, 'kind') != 'generation' || number(field(task, 'attempt'))! != 0
		|| number(field(task, 'leaseUntil'))! != 0 || 'lease' in task || 'retry' in task
		|| 'deferred' in task || 'providerRequestId' in task || 'providerTicket' in task
		|| str_field(task, 'waitingFor') != str_field(task, 'afterTaskId') {
		return error('Invalid queued Vroom follow-up')
	}
	validate_id(str_field(task, 'waitingFor'))!
	return inbox_snapshot(1, [json2.Any({
		'id':      json2.Any(queued)
		'mode':    'followUp'
		'content': prompt
	})])!
}

// Validate all dependencies on the same bounded queue snapshot. A chain
// moves strictly forward in admission order, even after earlier placement.
fn waiting_links(tasks chord.Snapshot, ids []string) !map[string]string {
	mut links := map[string]string{}
	for id in ids {
		task := stored_task(tasks, id)!
		if 'waitingFor' !in task {
			if 'readyRevision' in task { return error('Unexpected Vroom placement') }
			continue
		}
		follow_up_inbox(task)!
		parent_id := str_field(task, 'waitingFor')
		queued := number(field(task, 'queuedRevision'))!
		if queued > tasks.revision { return error('Future Vroom admission') }
		if 'readyRevision' in task {
			ready := number(field(task, 'readyRevision'))!
			if parent_id in ids || !contracts.durable_placement(queued, ready, tasks.revision, true, true) {
				return error('Invalid Vroom response boundary')
			}
			continue
		}
		if parent_id !in ids { return error('Missing Vroom predecessor') }
		parent := stored_task(tasks, parent_id)!
		if !same_generation(parent, task, parent_id !in links)
			|| ('queuedRevision' in parent && number(field(parent, 'queuedRevision'))! >= queued) {
			return error('Invalid Vroom task dependency')
		}
		links[parent_id] = id
	}
	return links
}

fn queue_follow_up(root string, product string, snapshot chord.Snapshot, summary map[string]json2.Any,
	mut entry map[string]json2.Any, mut task map[string]json2.Any) ! {
	parent_id := str_field(entry, 'afterTaskId')
	ids := active_ids(root, product, summary)!
	if parent_id !in ids { return error('Vroom predecessor unavailable') }
	tasks := chord.select_at(root, product, snapshot.id, snapshot.revision, ids.map('task-' + it))!
	links := waiting_links(tasks, ids)!
	if !same_generation(stored_task(tasks, parent_id)!, task, parent_id !in links) {
		return error('Vroom predecessor unavailable')
	}
	inbox := inbox_snapshot(1, [])!
	admitted := inbox.admit_submission({
		'type':      json2.Any('input')
		'requestId': field(task, 'id')
		'content':   field(task, 'prompt')
		'whenBusy':  'followUp'
	}, InboxAdmissionState{
		next_id:  i64(snapshot.revision) + 1
		busy:     true
		boundary: InboxBoundary{ at: 'final' }
	})!
	if admitted.status != 'queued' { return error('Expected a queued follow-up') }
	task['queuedRevision'] = admitted.id
	task['afterTaskId'] = parent_id
	task['waitingFor'] = parent_id
	entry['action'] = 'queue'
}

// The parent and all dependent changes share one compare-and-swap. A
// scheduled retry is not a terminal failure. Only the immediate successor
// becomes ready, and no model input is placed by a settling worker.
fn settle_follow_ups(root string, product string, snapshot chord.Snapshot, task map[string]json2.Any,
	mut summary map[string]json2.Any, mut entry map[string]json2.Any, mut put map[string]json2.Any) ! {
	status := str_field(task, 'status')
	if str_field(task, 'kind') != 'generation' || status !in ['aborted', 'failed', 'completed']
		|| number(field(summary, 'activeTasks'))! <= 1 || independent_queue(summary, snapshot.revision) {
		return
	}
	ids := active_ids(root, product, summary)!
	tasks := chord.select_at(root, product, snapshot.id, snapshot.revision, ids.map('task-' + it))!
	links := waiting_links(tasks, ids)!
	mut current := str_field(task, 'id')
	mut withdrawn := []string{}
	for (current in links) {
		child_id := links[current]
		mut child := stored_task(tasks, child_id)!
		child['updatedAt'] = field(entry, 'at')
		// A follow-up depends on actual answer text. An empty length stop
		// cannot provide it, so withdraw the chain in the same commit.
		if status == 'completed' && final_answer(entry) {
			child['readyRevision'] = snapshot.revision + 1
			put['task-' + child_id] = child
			return
		}
		inbox := follow_up_inbox(child)!
		withdrawal := inbox.withdraw_aborted_inputs()!
		if withdrawal.actions.len != 1 { return error('Expected a withdrawn follow-up') }
		child['status'] = 'aborted'
		child['reason'] = 'predecessor_withdrawn'
		child.delete('waitingFor')
		update_queue(root, product, mut summary, child)!
		put['task-' + child_id] = child
		withdrawn << child_id
		current = child_id
	}
	if withdrawn.len > 0 { entry['withdrawn'] = strings_any(withdrawn) }
}

// Bind placement to the exact task the engine reauthorized and the
// immutable response that released it. A second worker cannot append the
// prompt twice. After a crash, normal pending work resumes at claim.
pub fn place_follow_up(root string, product string, actor string, id string, expected map[string]json2.Any,
	context_digest string) ! {
	validate_scope(product)!
	validate_actor(actor)!
	validate_id(id)!
	task_id := str_field(expected, 'id')
	validate_id(task_id)!
	if !valid_digest(context_digest) { return error('Invalid follow-up context') }
	key := 'task-' + task_id
	for _ in 0 .. 8 {
		snapshot := chord.select_docs(root, product, id, ['summary', key])!
		mut summary := checked_summary(snapshot, product)!
		mut task := stored_task(snapshot, task_id)!
		inbox := follow_up_inbox(task)!
		parent_id := str_field(task, 'waitingFor')
		ready := number(field(task, 'readyRevision'))!
		queued := number(field(task, 'queuedRevision'))!
		ids := active_ids(root, product, summary)!
		if !contracts.durable_placement(queued, ready, snapshot.revision,
			digest(task) == digest(expected), str_field(task, 'actor') == actor && task_id in ids
				&& parent_id !in ids && field(summary, 'archived') == json2.Any(false)) {
			return error('Vroom follow-up unavailable')
		}
		answer := chord.select_at(root, product, id, ready, ['entry-' + ready.str(),
			'task-' + parent_id])!
		parent := stored_task(answer, parent_id)!
		event := committed_entry(answer.docs, ready)!
		if 'readyReset' in task {
			check_reset_parent(root, product, id, ready, task, event, parent)!
		} else if !final_answer(event) || str_field(event, 'taskId') != parent_id
			|| str_field(event, 'actor') != actor || str_field(event, 'provider') != str_field(task, 'provider')
			|| !same_model(parent, task)
			|| ('modelId' in task && str_field(event, 'model') != str_field(task, 'modelId'))
			|| str_field(parent, 'status') != 'completed' || str_field(parent, 'actor') != actor
			|| str_field(parent, 'policyDigest') != str_field(task, 'policyDigest') {
			return error('Invalid Vroom predecessor response')
		}
		plan := inbox.apply_boundary(InboxBoundary{
			at:        'final'
			entry_ids: [i64(snapshot.revision) + 1]
		})!
		if plan.users != [i64(queued)] || plan.entries.len != 1 {
			return error('Invalid Vroom follow-up plan')
		}
		message := field(plan.entries[0].as_map(), 'model').as_array()[0].as_map()
		task.delete('waitingFor')
		task.delete('readyRevision')
		task.delete('readyReset')
		task['inputRevision'] = ready
		task['contextDigest'] = context_digest
		task['updatedAt'] = timestamp()
		mut entry := {
			'action':        json2.Any('generate')
			'actor':         actor
			'requestId':     rand.uuid_v4()
			'taskId':        task_id
			'afterTaskId':   parent_id
			'at':            field(task, 'updatedAt')
			'provider':      field(task, 'provider')
			'policyDigest':  field(task, 'policyDigest')
			'contextDigest': context_digest
			'role':          field(message, 'role')
			'message':       field(message, 'content')
		}
		mut put := {
			key: json2.Any(task)
		}
		commit_entry(root, product, digest(entry), snapshot.revision, mut summary, mut entry, mut put) or {
			if err.msg() == 'Revision conflict' { continue }
			return err
		}
		return
	}
	return error('Revision conflict')
}

// A stale context or approval consumes no leases and cannot crowd out
// newer work. An intervening abort or placement wins over this decision.
pub fn decline_follow_up(root string, product string, actor string, id string, expected map[string]json2.Any) ! {
	checkpoint(root, product, actor, id, str_field(expected, 'id'), .decline, '', expected, false, 0)!
}
