module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { digest, field, str_field, valid_digest }
import json2
import rand
import time

const lease_ms = 30000

// Only trusted callers that have resolved an approved read-only skill submit
// work. An ordinary transcript edit cannot create or settle a task.
pub fn submit(root string, product string, actor string, args map[string]json2.Any) !json2.Any {
	return write(root, product, actor, args, 'submit')!
}

pub fn abort(root string, product string, actor string, args map[string]json2.Any) !json2.Any {
	return write(root, product, actor, args, 'abort')!
}

fn stored_task(snapshot chord.Snapshot, id string) !map[string]json2.Any {
	record := snapshot.docs['task-' + id] or { return error('Unknown Vroom task') }
	task := record.as_map()
	if str_field(task, 'id') != id { return error('Inconsistent Vroom task') }
	return task.clone()
}

fn edit_task(snapshot chord.Snapshot, mut summary map[string]json2.Any, mut entry map[string]json2.Any,
	mut put map[string]json2.Any) ! {
	active := field(summary, 'activeTasks').int()
	if str_field(entry, 'action') == 'submit' {
		if active >= 32 { return error('Too many active Vroom tasks') }
		id := str_field(entry, 'requestId')
		entry['taskId'] = id
		summary['activeTasks'] = active + 1
		put['task-' + id] = json2.Any({
			'id':         json2.Any(id)
			'actor':      field(entry, 'actor')
			'skill':      field(entry, 'skill')
			'target':     field(entry, 'target')
			'hash':       field(entry, 'hash')
			'createdAt':  field(entry, 'at')
			'updatedAt':  field(entry, 'at')
			'status':     json2.Any('pending')
			'attempt':    json2.Any(0)
			'leaseUntil': json2.Any(i64(0))
		})
		return
	}
	id := str_field(entry, 'taskId')
	mut task := stored_task(snapshot, id)!
	if str_field(task, 'actor') != str_field(entry, 'actor')
		|| str_field(task, 'status') !in ['pending', 'running'] {
		return error('Cannot abort Vroom task')
	}
	task.delete('lease')
	task['status'] = 'aborted'
	task['updatedAt'] = field(entry, 'at')
	task['leaseUntil'] = i64(0)
	summary['activeTasks'] = active - 1
	put['task-' + id] = task
}

pub fn claim(root string, product string, actor string, id string, task_id string) !json2.Any {
	return checkpoint(root, product, actor, id, task_id, .claim, '', {}, false, 0)!
}

pub fn complete(root string, product string, actor string, id string, task_id string, lease string,
	result map[string]json2.Any) !json2.Any {
	// The durable receipt contains counts and a revision only. Persisting
	// evidence would let a later reader bypass current catalog permissions.
	if result.len != 4 || !valid_digest(str_field(result, 'digest')) {
		return error('Invalid Vroom task result')
	}
	for name in ['evidenceCount', 'bytes', 'omitted'] {
		number(field(result, name))!
	}
	return checkpoint(root, product, actor, id, task_id, .complete, lease, result, false, 0)!
}

pub fn fail(root string, product string, actor string, id string, task_id string, lease string,
	retryable bool) !json2.Any {
	return checkpoint(root, product, actor, id, task_id, .fail, lease, {}, retryable, 0)!
}

enum Operation {
	claim
	complete
	fail
}

// Claim and settlement can race unrelated appends. Retry only the metadata
// transaction, never execute a skill inside this loop. A fresh lease fences
// every previous worker. A process crash costs one of the three attempts.
fn checkpoint(root string, product string, actor string, id string, task_id string, operation Operation,
	lease string, result map[string]json2.Any, retryable bool, clock_ms i64) !json2.Any {
	validate_scope(product)!
	validate_actor(actor)!
	validate_id(id)!
	validate_id(task_id)!
	key := 'task-' + task_id
	for _ in 0 .. 8 {
		snapshot := chord.select_docs(root, product, id, ['summary', key])!
		mut summary := checked_summary(snapshot, product)!
		mut task := stored_task(snapshot, task_id)!
		owner := str_field(task, 'actor') == actor
		status := str_field(task, 'status')
		attempt := field(task, 'attempt').int()
		now := if clock_ms == 0 { time.now().unix_milli() } else { clock_ms }
		expired := now >= field(task, 'leaseUntil').i64()
		mut action := operation.str()
		if operation == .claim {
			match contracts.durable_claim(status, owner, expired, attempt) {
				1 {
					task['status'] = 'running'
					task['lease'] = rand.uuid_v4()
					task['leaseUntil'] = now + lease_ms
					task['attempt'] = attempt + 1
				}
				2 {
					task['status'] = 'failed'
					task['reason'] = 'restart_limit'
					action = 'fail'
				}
				3 { return task }
				else { return error('Vroom task unavailable') }
			}
		} else {
			matches := lease != '' && lease == str_field(task, 'lease')
			if !contracts.durable_settle(owner, status == 'running', matches, !expired) {
				return error('Vroom task lease lost')
			}
			if operation == .complete {
				task['status'] = 'completed'
				task['result'] = result
			} else if contracts.durable_retry(retryable, attempt) {
				task['status'] = 'pending'
			} else {
				task['status'] = 'failed'
				task['reason'] = if retryable { 'retry_limit' } else { 'declined' }
			}
		}
		if str_field(task, 'status') != 'running' {
			task.delete('lease')
			task['leaseUntil'] = i64(0)
		}
		if str_field(task, 'status') in ['failed', 'completed'] {
			summary['activeTasks'] = field(summary, 'activeTasks').int() - 1
		}
		at := timestamp()
		task['updatedAt'] = at
		mut entry := {
			'action':    json2.Any(action)
			'actor':     json2.Any(actor)
			'requestId': json2.Any(rand.uuid_v4())
			'at':        json2.Any(at)
			'taskId':    json2.Any(task_id)
			'status':    field(task, 'status')
			'attempt':   field(task, 'attempt')
		}
		if 'result' in task { entry['result'] = field(task, 'result') }
		if 'reason' in task { entry['reason'] = field(task, 'reason') }
		mut put := {key: json2.Any(task)}
		commit_entry(root, product, digest(entry), snapshot.revision, mut summary, mut entry, mut put) or {
			if err.msg() == 'Revision conflict' { continue }
			return err
		}
		return task
	}
	return error('Revision conflict')
}
