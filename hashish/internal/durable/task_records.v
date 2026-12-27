module durable

// Pi packages/durable/src/types.ts and test/examples/42-parallel-children.ts.
// See docs/vroom/PI-LICENSE. One committed task per key, plus its waiter.
// Signal values and results are never projected into TaskGraphRecord.
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2

struct TaskSlot {
	id      i64
	key     string
	route   string
	input   json2.Any
	binding TaskBinding
	memos   map[string]json2.Any
	ended   bool
	result  json2.Any = json2.null
}

struct TaskGroup {
	id       i64
	request  string
	policy   string
	calls    []TaskSlot
	done     []i64
}

fn (g TaskGroup) complete() bool {
	return g.done.len == g.calls.len
}

fn (g TaskGroup) waiting() []i64 {
	mut ids := []i64{}
	for slot in g.calls {
		if slot.id !in g.done { ids << slot.id }
	}
	return ids
}

fn (g TaskGroup) outcome() json2.Any {
	mut results := map[string]json2.Any{}
	for slot in g.calls { results[slot.key] = slot.result }
	return {'done': json2.Any(g.done.map(json2.Any(it))), 'results': results}
}

fn (slot TaskSlot) listing() TaskGraphState {
	if slot.ended { return TaskGraphState{status: 'terminal'} }
	return TaskGraphState{status: 'sleeping', phase: 'parked',
		signals: [TaskGraphSignal{slot.binding.token.name, slot.binding.tool.key}]}
}

fn (g TaskGroup) graph() []TaskGraphRecord {
	state := if g.complete() { TaskGraphState{status: 'terminal'} } else {
		TaskGraphState{status: 'waiting', phase: 'join', policy: g.policy, on: g.waiting()}
	}
	mut rows := [TaskGraphRecord{id: g.id, kind: task_parent_kind, version: 1, conversation_id: 1, state: state}]
	for child in g.calls {
		rows << TaskGraphRecord{id: child.id, kind: child.binding.tool.name, version: child.binding.tool.version,
			conversation_id: 1, owner: g.id, state: child.listing()}
	}
	return rows
}

fn task_terminal(result json2.Any) json2.Any {
	return {'status': json2.Any('terminal'), 'outcome': {'status': json2.Any('completed'), 'result': result}}
}

fn (slot TaskSlot) definition() json2.Any {
	return {'key': json2.Any(slot.key), 'tool': slot.binding.tool.name, 'match': slot.route, 'input': slot.input}
}

fn (slot TaskSlot) row(parent i64) json2.Any {
	tool := slot.binding.tool
	mut row := {
		'id': json2.Any(slot.id)
		'kind': tool.name
		'version': tool.version
		'conversationId': 1
		'owner': parent
		'background': false
		'abortRequested': false
		'input': slot.definition()
	}
	if slot.ended {
		row['state'] = task_terminal(slot.result)
	} else {
		signal := {'signal': json2.Any(tool.signal), 'key': tool.key}
		row['state'] = {
			'status': json2.Any('sleeping')
			'signals': [json2.Any(signal)]
			'checkpoint': {'phase': json2.Any('parked')}
		}
		if slot.memos.len != 0 { row['memos'] = slot.memos }
	}
	return row
}

fn (g TaskGroup) row() json2.Any {
	ids := g.calls.map(json2.Any(it.id))
	mut row := {
		'id': json2.Any(g.id)
		'kind': task_parent_kind
		'version': 1
		'conversationId': 1
		'background': false
		'abortRequested': false
		'input': {'requestId': json2.Any(g.request), 'policy': g.policy, 'children': ids}
	}
	if g.complete() {
		row['state'] = task_terminal(g.outcome())
	} else {
		row['state'] = {
			'status': json2.Any('waiting')
			'on': g.waiting().map(json2.Any(it))
			'policy': g.policy
			'checkpoint': {'phase': json2.Any('join'), 'done': g.done.map(json2.Any(it))}
		}
	}
	return row
}

fn task_slot(id i64, raw json2.Any, tools map[string]TaskBinding) !TaskSlot {
	if raw !is map[string]json2.Any { return error(task_invalid) }
	def := raw.as_map()
	query_keys(def, ['key','tool','match','input'])!
	key := str_field(def, 'key')
	route := str_field(def, 'match')
	binding := tools[str_field(def, 'tool')] or { return error(task_invalid) }
	input := field(def, 'input')
	if !task_label(key) || !task_label(route) || 'input' !in def || !task_value(input)
		|| !binding.tool.accept(tail_snapshot(input)) { return error(task_invalid) }
	return TaskSlot{id: id, key: key, route: route, input: input, binding: binding}
}

fn (g TaskGroup) check() ! {
	if !task_label(g.request) || g.policy !in ['any','allSettled'] { return error(task_invalid) }
	mut keys := map[string]bool{}
	mut routes := map[string]bool{}
	mut ended := []i64{}
	for i, slot in g.calls {
		if slot.id != g.id + 1 + i || slot.key in keys || slot.route in routes { return error(task_invalid) }
		keys[slot.key] = true
		routes[slot.route] = true
		if slot.ended { ended << slot.id }
	}
	if !contracts.task_checkpoint(g.policy == 'any', g.calls.len, ended.len, g.done.len) {
		return error(task_invalid)
	}
	for i, id in g.done {
		if id !in ended || id in g.done[..i] { return error(task_invalid) }
	}
}

fn (g TaskGroup) summary() json2.Any {
	mut ids := map[string]json2.Any{}
	for slot in g.calls { ids[slot.key] = slot.id }
	mut result := {'id': json2.Any(g.id), 'children': ids, 'done': g.done.map(json2.Any(it))}
	if g.complete() {
		result['status'] = 'terminal'
		result['results'] = field(g.outcome().as_map(), 'results')
	} else {
		result['status'] = 'waiting'
		result['on'] = g.waiting().map(json2.Any(it))
	}
	return tail_snapshot(result)
}
