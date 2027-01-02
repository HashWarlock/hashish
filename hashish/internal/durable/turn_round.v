module durable

import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2

fn turn_block(text string) json2.Any {
	return {'type': json2.Any('text'), 'text': text}
}

fn (mut d TurnDraft) append_message(kind string, message json2.Any) i64 {
	id := d.allocate()
	mut entry := {'kind': json2.Any(kind), 'conversationId': 1, 'id': id, 'model': [message]}
	if kind == 'pi.reset' {
		d.state.head = id
		entry['head'] = id
		d.state.messages = []
		d.state.entries = []
	}
	d.emit('entry',entry)
	d.state.entries << json2.Any(entry)
	d.state.messages << message
	return id
}

fn (mut d TurnDraft) model(b TurnBindings, raw json2.Any) ! {
	if raw !is map[string]json2.Any || raw.as_map().len != 1 { return error(turn_invalid) }
	d.state.checked_run = 0
	response := raw.as_map()
	final := 'answer' in response
	mut blocks := []json2.Any{}
	if final {
		answer := field(response,'answer')
		if !turn_text(answer) { return error(turn_invalid) }
		blocks << turn_block(answer.str())
	} else {
		d.state.calls = b.calls(field(response,'calls'))!
		blocks = d.state.calls.map(it.block())
	}
	id := d.append_message('pi.assistant',{
		'role': json2.Any('assistant')
		'model': b.host.model
		'content': blocks
		'stopReason': if final { 'stop' } else { 'toolUse' }
		'timestamp': d.state.seq
	})
	d.state.assistant = id
	if final { d.advance(b.host,true)! }
}

// Record results as they arrived, but rebuild the hook and control slots
// in model call order. A duplicate, missing or foreign slot invalidates
// the entire event, including any earlier provisional transcript writes.
fn (mut d TurnDraft) outcomes(b TurnBindings, raw json2.Any) ! {
	calls := d.state.calls
	if raw !is []json2.Any || raw.as_array().len != calls.len { return error(turn_invalid) }
	serial := b.host.sequential || calls.any(b.tools[it.name].sequential)
	ids := calls.map(it.id)
	mut ordered := []json2.Any{len: calls.len, init: json2.null}
	for i, row in raw.as_array() {
		if row !is map[string]json2.Any { return error(turn_invalid) }
		id := str_field(row.as_map(),'id')
		index := ids.index(id)
		if index < 0 || (serial && index != i) || ordered[index] is map[string]json2.Any { return error(turn_invalid) }
		call := calls[index]
		tool := b.tools[call.name]!
		value := field(row.as_map(),'result')
		checked := tool.result(id,value)!
		store_same(row,checked)!
		mut message := {
			'role': json2.Any('toolResult')
			'toolCallId': id
			'toolName': call.name
			'content': [turn_block(str_field(value.as_map(),'text'))]
			'isError': false
			'timestamp': d.state.seq
		}
		if rule := b.reply {
			if call.name == 'reply' { d.record_reply(rule, call, value, mut message)! }
		}
		entry := d.append_message('pi.tool-result', message)
		ordered[index] = json2.Any({'id': json2.Any(id), 'entry': entry, 'result': field(checked.as_map(),'result')})
	}
	d.state.results = ordered
	if b.host.after_tools == none { d.end_round(b.host,d.reply != '')! }
}

fn (mut d TurnDraft) end_round(host TurnHost, terminate bool) ! {
	mut stops := 0
	mut winner := -1
	mut handoff := ''
	for index, row in d.state.results {
		control := field(row.as_map(),'result').as_map()
		if field(control,'terminate') == json2.Any(true) { stops++ }
		winner = contracts.turn_handoff(winner,index,'handoff' in control)
		if winner == index { handoff = str_field(control,'handoff') }
	}
	if winner >= 0 {
		d.append_message('pi.reset',{'role': json2.Any('user'),'content': handoff,'timestamp': d.state.seq})
	}
	final := contracts.turn_final(d.state.calls.len,stops,terminate)
	d.state.calls = []
	d.state.results = []
	d.state.hook_id = 0
	d.state.hook = json2.null
	d.advance(host,final)!
}

fn (mut d TurnDraft) hook_record(host TurnHost, state json2.Any) {
	d.emit('task',{
		'id': json2.Any(d.state.hook_id)
		'conversationId': 1
		'kind': 'vroom.after-tools'
		'version': host.version
		'input': d.state.hook
		'background': false
		'abortRequested': false
		'state': state
	})
}

fn (mut d TurnDraft) plan_hook(host TurnHost, raw json2.Any) ! {
	if host.after_tools == none { return error(turn_invalid) }
	if raw is json2.Null {
		d.end_round(host,false)!
		return
	}
	if raw !is map[string]json2.Any || !task_value(raw) { return error(turn_invalid) }
	id := d.allocate()
	d.state.hook_id = id
	d.state.hook = tail_snapshot(raw)
	d.hook_record(host,{'status': json2.Any('pending'), 'checkpoint': {'phase': json2.Any('afterTools')}})
}

fn (mut d TurnDraft) finish_hook(host TurnHost, raw json2.Any) ! {
	if host.finish_hook == none || raw !is bool { return error(turn_invalid) }
	d.hook_record(host,task_terminal(raw))
	d.end_round(host,raw.bool())!
}
