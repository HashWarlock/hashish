module durable

import hashish.internal.chord
import hashish.internal.model { field, str_field }
import hashish.internal.schema { schema_integer }
import json2

// The worker stores a pending task with a validated retry deadline. Its
// recorded phase stays asleep until a claim changes the checkpoint. Wall
// clock time alone must not change the graph for a fixed revision.
fn room_graph_record(task map[string]json2.Any, ordinal i64) !(TaskGraphRecord, int) {
	status := str_field(task, 'status')
	attempt := number(field(task, 'attempt'))!
	lease_until, problem := schema_integer(field(task, 'leaseUntil'))
	if status !in ['sleeping', 'pending', 'running'] || problem != 0 || 'result' in task || 'reason' in task {
		return error('Invalid active Vroom task')
	}
	validate_actor(str_field(task, 'actor'))!
	generation := 'kind' in task
	if generation {
		if str_field(task, 'kind') != 'generation' || !valid_name(str_field(task, 'provider')) {
			return error('Invalid Vroom generation')
		}
	} else if !valid_name(str_field(task, 'skill')) || 'preview' in task || 'provider' in task {
		return error('Invalid Vroom check')
	}
	if status == 'running' {
		if attempt == 0 || !graph_id(lease_until) { return error('Invalid running Vroom task') }
		validate_id(str_field(task, 'lease'))!
	} else if 'lease' in task || lease_until != 0 || 'preview' in task {
		return error('Invalid pending Vroom task')
	}
	if 'retryPolicy' !in task && (attempt > 3 || (status == 'pending' && attempt == 3 && 'resumePending' !in task)) {
		return error('Invalid Vroom task attempt')
	}
	// Reuse the scheduler's validation of the full policy and recomputed
	// deadline. No claim, model execution or permission grant takes place.
	claim_decision(task, true, 0)!
	mut state := TaskGraphState{ status: status }
	if status == 'sleeping' {
		state = generation_sleep(task)!
	} else if status == 'pending' && ('retry' in task || 'deferred' in task) {
		retry := field(field(task, 'retry').as_map(), 'at').i64()
		poll := field(field(task, 'deferred').as_map(), 'at').i64()
		state = TaskGraphState{ status: 'sleeping', until: f64(if retry > 0 { retry } else { poll }) }
	}
	return TaskGraphRecord{
		id:              ordinal
		kind:            if generation { 'generation' } else { 'check' }
		version:         1
		conversation_id: 1
		state:           state
	}, attempt
}

// The caller authorizes this product and room. Both indexed reads share
// one Chord view. Legacy summaries recover IDs at the exact same revision.
// Numeric graph keys are local to this projection. Only UUIDs leave it.
pub fn room_task_graph(root string, product string, id string) !json2.Any {
	validate_scope(product)!
	validate_id(id)!
	mut view := chord.read_view(root)!
	defer { view.close() }
	return room_graph_in(view, root, product, id)!
}

fn room_graph_in(view chord.ReadView, root string, product string, id string) !json2.Any {
	snapshot := view.select_docs(product, id, ['summary'])!
	summary := checked_summary(snapshot, product)!
	if 'activeTaskIds' in summary {
		queue := field(summary, 'activeTaskIds')
		if queue !is []json2.Any || queue.len > 32 { return error('Invalid Vroom queue') }
	}
	mut ids := active_ids(root, product, summary)!
	archived := field(summary, 'archived')
	if archived !is bool || (archived.bool() && ids.len > 0) {
		return error('Invalid active Vroom queue')
	}
	ids.sort()
	for task_id in ids { validate_id(task_id)! }
	mut edges := []json2.Any{}
	mut records := []TaskGraphRecord{cap: ids.len}
	mut attempts := []int{cap: ids.len}
	mut deadlines := []string{cap: ids.len}
	mut released := []bool{cap: ids.len}
	if ids.len > 0 {
		tasks := view.select_docs(product, id, ids.map('task-' + it))!
		if tasks.revision != snapshot.revision { return error('Inconsistent Vroom queue revision') }
		waiting_links(tasks, ids)!
		for i, task_id in ids {
			task := stored_task(tasks, task_id)!
			record, attempt := room_graph_record(task, i64(i + 1))!
			if 'waitingFor' in task && 'readyRevision' !in task {
				parent := str_field(task, 'waitingFor')
				records << TaskGraphRecord{
					...record
					state: TaskGraphState{ status: 'waiting', policy: 'failFast', on: [i64(ids.index(parent) + 1)] }
				}
			} else {
				records << record
			}
			attempts << attempt
			deadlines << if str_field(task, 'status') == 'sleeping' { 'wakeAt' }
				else if 'deferred' in task && 'retry' !in task { 'pollAt' } else { 'retryAt' }
			released << ('memos' in task)
		}
	}
	registry := TaskGraphRegistry{
		definitions: {
			'check':      TaskGraphDefinition{ version: 1 }
			'generation': TaskGraphDefinition{ version: 1 }
		}
	}
	cold := TaskGraphMount{}
	graph, _ := cold.project(TaskGraphCommit{ tasks: records }, registry, true)!
	mut nodes := []json2.Any{cap: ids.len}
	for i, task_id in ids {
		node := graph.value.tasks[i64(i + 1)] or { return error('Missing Vroom graph node') }
		if node.blocked != '' { return error('Unsupported Vroom graph node') }
		mut item := {
			'id':      json2.Any(task_id)
			'kind':    json2.Any(node.kind)
			'attempt': json2.Any(attempts[i])
			'status':  json2.Any(node.state.status)
		}
		if until := node.state.until { item[deadlines[i]] = i64(until) }
		if node.state.signals.len > 0 {
			item['waitForRelease'] = true
			if released[i] { item['released'] = true }
		}
		for parent in node.state.on {
			edges << json2.Any({'from': json2.Any(ids[int(parent) - 1]), 'to': task_id})
		}
		nodes << json2.Any(item)
	}
	// A waiting edge names the predecessor and its direct successor.
	return {
		'product':  json2.Any(product)
		'id':       json2.Any(id)
		'revision': json2.Any(snapshot.revision)
		'nodes':    json2.Any(nodes)
		'edges':    json2.Any(edges)
	}
}
