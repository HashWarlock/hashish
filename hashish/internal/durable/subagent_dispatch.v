module durable

import hashish.internal.contracts
import hashish.internal.model
import json2

// This capability exists only during a single step. It is never exposed
// to a callback. In particular the model cannot choose a sender or a run.
struct SubWork {
	session   Subagents
	address   SubagentAddress
	run       i64
	assistant i64
mut:
	observed []int
}

struct SubPlan {
	name  string
	args  json2.Any
	index int
}

fn (scope SubScope) plan(name string, data json2.Any) !SubPlan {
	nested := name == 'codemode'
	plan := code_plan(name, data)!
	if plan.calls.len != 1 || plan.caught || plan.timeout != 0 || plan.result.kind != 'slot' {
		return error(sub_unavailable)
	}
	call := plan.calls[0]
	raw := call.args.evaluate([])!
	if raw !is map[string]json2.Any || !task_value(raw) { return error(sub_unavailable) }
	args := raw.as_map()
	if nested && call.name in sub_kept[1..] {
		match call.name {
			'pi__subagents__tools__list' {
				query_keys(args, ['archived'])!
				if 'archived' in args && model.field(args, 'archived') !is bool {
					return error(sub_unavailable)
				}
			}
			'pi__subagents__tools__answer' {
				query_keys(args, ['name'])!
				if !sub_name(model.str_field(args, 'name')) { return error(sub_unavailable) }
			}
			else {
				query_keys(args, ['to', 'message'])!
				if !sub_name(model.str_field(args, 'to')) || !turn_text(model.field(args, 'message')) {
					return error(sub_unavailable)
				}
			}
		}
		return SubPlan{call.name, args, -1}
	}
	for i, t in scope.tools {
		if t.name == call.name && contracts.sub_call(true, true, nested, t.namespace == '', t.restricted_to_main()) {
			return SubPlan{t.name, args, i}
		}
	}
	return error(sub_unavailable)
}

fn (w &SubWork) current(action string, target string) bool {
	mut r := w.session.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	child := r.state.get(w.address.id) or { return false }
	return child.turn.run == w.run && child.turn.assistant == w.assistant && !child.archived
		&& r.access(r.state, w.address.id, action, target)
}

fn (mut w SubWork) control(plan SubPlan, operation string) !string {
	mut r := w.session.owner
	action := plan.name[sub_prefix.len..]
	if !r.binding.settled(w.address, action, plan.name) { return error(sub_unavailable) }
	r.gate.lock()
	defer { r.gate.unlock() }
	args := plan.args.as_map()
	sender := w.address.id
	source := r.state.get(sender)!
	if source.turn.run != w.run || source.turn.assistant != w.assistant || source.archived
		|| !r.access(r.state, sender, action, plan.name) {
		return error(sub_unavailable)
	}
	if action == 'list' {
		mut rows := []json2.Any{}
		for c in r.state.children {
			id := c.scope.address.id
			if c.archived && model.field(args, 'archived') != json2.Any(true) { continue }
			if !r.access(r.state, id, 'list', sender.str()) { continue }
			rows << json2.Any({
				'name':     json2.Any(c.scope.address.name)
				'state':    c.view().state
				'archived': c.archived
			})
			if id !in w.observed { w.observed << id }
		}
		return model.encode({
			'agents': json2.Any(rows)
		})
	}
	name := model.str_field(args, if action == 'send' { 'to' } else { 'name' })
	id := r.state.find(name)
	if id == 0 && name != 'main' { return error(sub_unavailable) }
	if action == 'answer' {
		if !r.access(r.state, id, 'answer', sender.str()) { return error(sub_unavailable) }
		answer := r.state.get(id)!.answer()
		if id !in w.observed { w.observed << id }
		mut value := {
			'state': json2.Any(answer.state)
			'text':  answer.text
		}
		if result := answer.structured() { value['result'] = result }
		return model.encode(value)
	}
	r.publish(SubEvent{
		op:      'send'
		name:    name
		request: 'internal.' + operation
		id:      id
		sender:  sender
		run:     w.run
		phase:   int(w.assistant)
		text:    model.str_field(args, 'message')
	})!
	return '{"sent":true}'
}

fn (b SubBinding) child_tool(scope SubScope, work ?&SubWork, name string) TurnTool {
	return TurnTool{
		name:        name
		version:     b.host.version
		replay_safe: true
		sequential:  true
		accept:      fn [scope, work, name] (args json2.Any) bool {
			w := work or { return false }
			plan := scope.plan(name, args) or { return false }
			if !w.current('tool', plan.name) { return false }
			if plan.index < 0 { return true }
			return scope.tools[plan.index].accept(tail_snapshot(plan.args))
		}
		execute:     fn [scope, work, name, b] (id string, args json2.Any) !json2.Any {
			mut w := work or { return error(sub_unavailable) }
			plan := scope.plan(name, args)!
			if !w.current('tool', plan.name) { return error(sub_unavailable) }
			operation := model.sha(b.manifest + '/' + w.address.id.str() + '/' + w.assistant.str() + '/' + id)
			mut text := ''
			if plan.index < 0 {
				text = w.control(plan, operation)!
			} else {
				tool := scope.tools[plan.index]
				if !contracts.sub_call(tool.name == plan.name, w.current('tool', tool.name),
					name == 'codemode', tool.namespace == '', tool.restricted_to_main()) {
					return error(sub_unavailable)
				}
				text = tool.execute(w.address, operation, tail_snapshot(plan.args))!
			}
			if !w.current('tool', plan.name) { return error(sub_unavailable) }
			return {
				'text': json2.Any(text)
			}
		}
	}
}

// Use the production turn inbox, call validation and ordered tool results.
// Recovery asks for the same bindings with no live execution capability.
fn (b SubBinding) child_turn(scope SubScope, work ?&SubWork) !TurnBindings {
	mut tools := []TurnTool{}
	mut members := sub_kept[1..].clone()
	for t in scope.tools {
		if t.namespace == '' {
			tools << b.child_tool(scope, work, t.name)
		} else {
			members << t.name
		}
	}
	tools << b.child_tool(scope, work, 'codemode')
	if rule := scope.reply { tools << rule.tool(b.host.version) }
	host := TurnHost{
		model:      scope.address.model
		version:    b.host.version
		sequential: true
		steering:   'all'
		authorize:  fn [work] (kind string, name string) bool {
			w := work or { return false }
			return w.current(kind, name)
		}
		generate:   fn [b, work, members, scope] (request json2.Any) !json2.Any {
			w := work or { return error(sub_unavailable) }
			if !w.current('model', w.address.model) { return error(sub_unavailable) }
			mut input := request.as_map().clone()
			mut available := []string{}
			for member in members {
				if !w.current('tool', member) { continue }
				if member in sub_kept && !w.current(member[sub_prefix.len..], member) { continue }
				available << member
			}
			input['callable'] = model.strings_any(available)
			if rule := scope.reply {
				if !w.current('tool', 'reply') { return error(sub_unavailable) }
				input['replySchema'] = model.parse_json(rule.source)!
			}
			return b.host.generate(w.address, input)!
		}
	}
	base := turn_bind(host, tools)!
	return TurnBindings{...base, reply: scope.reply}
}

fn (mut r SubRunner) begin_child(id int) !SubChild {
	r.gate.lock()
	defer { r.gate.unlock() }
	if id in r.busy || !r.access(r.state, id, 'step', '') { return error(sub_unavailable) }
	ch := r.state.get(id)!
	if ch.archived || ch.turn.phase() !in [1, 2] { return error(sub_unavailable) }
	r.busy[id] = true
	return ch
}

fn (mut r SubRunner) end_child(id int) {
	r.gate.lock()
	defer { r.gate.unlock() }
	r.busy.delete(id)
	r.release()
}

// An interrupted callback can replay. A completed step commits once.
// Failures settle with a bounded reason. Never persist a callback error,
// which may contain provider credentials or private paths.
pub fn (s Subagents) step(id int) !SubagentView {
	mut r := s.owner
	ch := r.begin_child(id)!
	defer { r.end_child(id) }
	work := &SubWork{ session: s, address: ch.scope.address, run: ch.turn.run, assistant: ch.turn.assistant }
	binding := r.binding.child_turn(ch.scope, work)!
	phase := ch.turn.phase()
	mut op := if phase == 1 { 'model' } else { 'tools' }
	raw := binding.dispatch(ch.turn) or {
		op = 'failure'
		json2.Any(json2.null)
	}
	r.gate.lock()
	defer { r.gate.unlock() }
	actual := r.state.get(id)!
	if !contracts.sub_publish(r.access(r.state, id, 'step', ''), actual.archived, ch.turn.run,
		actual.turn.run, phase, actual.turn.phase(), ch.scope.address == actual.scope.address) {
		return error(sub_unavailable)
	}
	if op != 'failure' {
		binding.reduce(actual.turn, op, raw) or { op = 'failure' }
	}
	text := if op == 'failure' { '' } else { model.encode(raw) }
	r.publish(SubEvent{
		op:       op
		id:       id
		run:      ch.turn.run
		phase:    phase
		model:    ch.scope.address.model
		text:     text
		observed: work.observed.clone()
	})!
	return r.state.get(id)!.view()
}
