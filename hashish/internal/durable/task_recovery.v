module durable

// Rebuild the private scheduler from the validated Chord projection.
// Only a complete, well-formed group can install its routes. The signature
// of a waiting tool is fixed for the lifetime of the checkpoint.
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2

fn task_root() json2.Any {
	return {'id': json2.Any(1), 'taskSession': 1}
}

fn task_ids(value json2.Any) ![]i64 {
	if value !is []json2.Any || value.as_array().len > 8 { return error(task_invalid) }
	mut ids := []i64{}
	for raw in value.as_array() {
		ids << query_id({'id': raw}, 'id')!
	}
	return ids
}

fn task_result(state map[string]json2.Any) !json2.Any {
	outcome := query_object(state, 'outcome')!
	if 'result' !in outcome { return error(task_invalid) }
	return field(outcome, 'result')
}

fn (runner &TaskRunner) recover_child(parent i64, id i64, value json2.Any) !TaskSlot {
	if value !is map[string]json2.Any { return error(task_invalid) }
	row := value.as_map()
	slot := task_slot(id, field(row, 'input'), runner.tools)!
	state := query_object(row, 'state')!
	if str_field(state, 'status') == 'terminal' {
		result := task_result(state)!
		if !task_value(result) { return error(task_invalid) }
		child := TaskSlot{...slot, ended: true, result: result}
		store_same(value, child.row(parent))!
		return child
	}
	memos := if 'memos' in row { query_object(row, 'memos')! } else { map[string]json2.Any{} }
	check_sleep(slot.listing(), memos)!
	if memos.len != 0 {
		tool := slot.binding.tool
		memo := signal_memo(memos, signal_memo_name(tool.signal, tool.key))!
		if memos.len != 1 || !memo.present || memo.version != tool.version || !task_value(memo.value)
			|| !slot.binding.token.accepts(memo.value) { return error(task_invalid) }
	}
	child := TaskSlot{...slot, memos: memos}
	store_same(value, child.row(parent))!
	return child
}

fn (runner &TaskRunner) unique(group TaskGroup) ! {
	group.check()!
	if group.request in runner.groups { return error(task_invalid) }
	for slot in group.calls {
		if slot.route in runner.routes { return error(task_invalid) }
	}
}

fn (mut runner TaskRunner) install(group TaskGroup) {
	if group.request !in runner.groups {
		for index, slot in group.calls {
			runner.routes[slot.route] = TaskAddress{group.request, index}
		}
		runner.total += group.calls.len + 1
	}
	runner.groups[group.request] = group
}

fn (mut runner TaskRunner) recover() ! {
	store := runner.store.owner.projection
	state := &store.memory.state
	if state.seq == 1 && state.claimed.len == 0 && store.next == 2 { return }
	if state.tasks.len > 256 || state.tasks.len < 2 || state.claimed.len != state.tasks.len + 1 {
		return error(task_invalid)
	}
	store_same(state.conversations[1]!, task_root())!
	for value in jsonl_ordered(state.tasks) {
		row := value.as_map()
		if str_field(row, 'kind') != task_parent_kind { continue }
		id := query_id(row, 'id')!
		input := query_object(row, 'input')!
		ids := task_ids(field(input, 'children'))!
		if id != runner.total + 2 || !contracts.task_capacity(runner.total, ids.len, id) {
			return error(task_invalid)
		}
		mut calls := []TaskSlot{}
		for child in ids { calls << runner.recover_child(id, child, state.tasks[child]!)! }
		status := query_object(row, 'state')!
		progress := if str_field(status, 'status') == 'terminal' {
			outcome := task_result(status)!
			if outcome !is map[string]json2.Any { return error(task_invalid) }
			outcome.as_map()
		} else {
			query_object(status, 'checkpoint')!
		}
		group := TaskGroup{
			id: id
			request: str_field(input, 'requestId')
			policy: str_field(input, 'policy')
			calls: calls
			done: task_ids(field(progress, 'done'))!
		}
		runner.unique(group)!
		store_same(value, group.row())!
		runner.install(group)
	}
	if runner.total != state.tasks.len || store.next != runner.total + 2 { return error(task_invalid) }
}
