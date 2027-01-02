module durable

// Parse the bounded form of Pi's child message loop. No generated source,
// dynamic ranges, untrusted callbacks or expression evaluation by a JS VM.
import hashish.internal.contracts
import hashish.internal.model
import json2

struct SubProgram {
	calls  []SubPlan
	result CodeExpr
}

// JavaScript accepts single-quoted string literals. Restrict these
// to plain strings and escaped quotes/backslashes in the loop grammar.
fn (mut p CodeParser) sub_string() !string {
	p.space()
	if p.pos == p.text.len { return error(sub_unavailable) }
	if p.text[p.pos] == 34 { return p.quoted()! }
	p.need("'")!
	mut bytes := []u8{}
	for p.pos < p.text.len {
		mut ch := p.text[p.pos]
		p.pos++
		if ch == 39 { return bytes.bytestr() }
		if ch < 32 { return error(sub_unavailable) }
		if ch == 92 {
			if p.pos == p.text.len || p.text[p.pos] !in [34, 39, 92] { return error(sub_unavailable) }
			ch = p.text[p.pos]
			p.pos++
		}
		bytes << ch
	}
	return error(sub_unavailable)
}

fn (mut p CodeParser) sub_send_loop() !CodePlan {
	p.need('(')!
	p.need('const')!
	key := p.word()!
	if key in ['tools', 'const', 'await', 'return', 'true', 'false', 'null', 'for', 'of'] {
		return error(sub_unavailable)
	}
	p.need('of')!
	p.need('[')!
	mut messages := []string{}
	for {
		if messages.len == 16 { return error(sub_unavailable) }
		messages << p.sub_string()!
		if !p.take(',') { break }
	}
	for token in [']', ')', 'await', 'tools', '.', sub_prefix + 'send', '(', '{', 'to', ':'] {
		p.need(token)!
	}
	dest := p.sub_string()!
	p.need(',')!
	p.need('message')!
	if p.take(':') {
		p.need(key)!
	} else if key != 'message' { return error(sub_unavailable) }
	for token in ['}', ')', ';', 'return'] { p.need(token)! }
	text := p.sub_string()!
	p.take(';')
	p.space()
	if p.pos != p.text.len || !turn_text(text) { return error(sub_unavailable) }
	mut calls := []CodeCall{}
	for message in messages {
		call := CodeExpr{kind: 'literal', value: json2.Any({'to': json2.Any(dest), 'message': message})}
		calls << CodeCall{sub_prefix + 'send', call}
	}
	return CodePlan{calls: calls, result: CodeExpr{kind: 'literal', value: text}}
}

fn sub_code(name string, data json2.Any) !CodePlan {
	if name == 'codemode' && data is map[string]json2.Any && data.len == 1 {
		source := model.str_field(data, 'code')
		mut p := CodeParser{text: source}
		if p.take('for') { return p.sub_send_loop()! }
	}
	return code_plan(name, data)!
}

// Resolve all selectors and static arguments before dispatch. A result
// may combine previous values. A tool argument may not depend on one.
fn (scope SubScope) program(name string, data json2.Any) !SubProgram {
	if !task_value(data) { return error(sub_unavailable) }
	code := sub_code(name, data)!
	nested := name == 'codemode'
	if !contracts.sub_script_allowed(nested, code.calls.len, code.caught, code.timeout != 0,
		code.display != 0) { return error(sub_unavailable) }
	mut calls := []SubPlan{}
	for call in code.calls { calls << scope.select_call(nested, call)! }
	return SubProgram{calls, code.result}
}

// Resolve control destinations before starting the script. This is a
// preflight only. control() re-resolves under the live gate at use time.
fn (w &SubWork) can_control(plan SubPlan) bool {
	mut r := w.session.owner
	action := plan.name[sub_prefix.len..]
	if !r.binding.settled(w.address, action, plan.name) { return false }
	r.gate.lock()
	defer { r.gate.unlock() }
	sender := w.address.id
	if !r.access(r.state, sender, action, plan.name) { return false }
	if action == 'list' { return true }
	target := model.str_field(plan.args.as_map(), if action == 'send' { 'to' } else { 'name' })
	id := r.state.find(target)
	if action == 'answer' { return id > 0 && r.access(r.state, id, 'answer', sender.str()) }
	if !r.access(r.state, sender, 'send', id.str()) { return false }
	if target == 'main' { return r.access(r.state, sender, 'send', target) }
	other := r.state.get(id) or { return false }
	return !other.archived && !other.once && r.access(r.state, id, 'send', target)
}

fn (program SubProgram) accepted(w &SubWork, scope SubScope) bool {
	for plan in program.calls {
		if !w.current('tool', plan.name) { return false }
		if plan.index < 0 {
			if !w.can_control(plan) { return false }
		} else if !scope.tools[plan.index].accept(tail_snapshot(plan.args)) { return false }
	}
	return true
}

fn sub_operation(manifest string, agent int, assistant i64, id string, count int, index int) !string {
	slot := contracts.sub_script_slot(count, index)
	if slot < 0 || !task_label(id) { return error(sub_unavailable) }
	suffix := if slot == 0 { '' } else { '/' + slot.str() }
	return model.sha(manifest + '/' + agent.str() + '/' + assistant.str() + '/' + id + suffix)
}

fn (program SubProgram) execute(mut w SubWork, scope SubScope, manifest string, name string, id string) !string {
	mut values := []json2.Any{}
	for i, plan in program.calls {
		if !w.current('tool', name) || !w.current('tool', plan.name) { return error(sub_unavailable) }
		operation := sub_operation(manifest, w.address.id, w.assistant, id, program.calls.len, i)!
		mut value := json2.Any(json2.null)
		if plan.index < 0 {
			value = model.parse_json(w.control(plan, operation)!)!
		} else {
			tool := scope.tools[plan.index]
			if !contracts.sub_call(tool.name == plan.name, w.current('tool', tool.name), name == 'codemode',
				tool.namespace == '', tool.restricted_to_main()) { return error(sub_unavailable) }
			text := tool.execute(w.address, operation, tail_snapshot(plan.args))!
			if !turn_text(text) { return error(sub_unavailable) }
			value = text
		}
		if !w.current('tool', plan.name) || !task_value(value) { return error(sub_unavailable) }
		values << value
	}
	if !w.current('tool', name) { return error(sub_unavailable) }
	result := program.result.evaluate(values)!
	if !task_value(result) { return error(sub_unavailable) }
	return if result is string { result } else { model.encode(result) }
}
