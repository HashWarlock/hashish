module main

// Synthetic identities, tree and model. The settings, offers, controls,
// rendered HTML, durable journal and admission checks are production V.
import hashish
import hashish.internal.durable
import hashish.internal.model
import hashish.internal.roomplugins as plugins
import json2
import os
import time

const room = '38ab09a4-a3b4-4d2a-a345-2448f6884b40'

struct Command {
	op       string
	id       string = 'pi'
	nearest  string = 'pi'
	source   string
	agent    bool
	child    bool
	role     string = 'editor'
	locked   bool
	hidden   bool
	read_only bool
	tool     string
	args     json2.Any
	name     string
	task     string
	current  string = 'faux-1'
	model_id string
	answer   string = 'Reviewed'
	other    string = 'Reviewed'
	on       bool
	enabled  ?bool
	disabled ?[]string
}

struct World {
	root string
mut:
	panel  ?hashish.VroomModelPanel
	edits  map[string]plugins.ModelEdit
	offer  ?plugins.ToolOffer
	gate   &Live = &Live{}
}

@[heap]
struct Live {
mut:
	state string = 'live'
}

fn (f &World) family(c Command) !hashish.VroomToolFamily {
	who := if c.agent { 'worker' } else { 'person' }
	mut gate := f.gate
	return hashish.vroom_tool_family(f.root, hashish.VroomToolScope{
		principal: model.sha(who)
		product: 'billing'
		room: room
		kind: hashish.vroom_subagent_tools
		thing: c.id
		agent: c.agent
	}, fn [c, gate] (_ hashish.VroomToolCheck) hashish.VroomToolAccess {
		return hashish.VroomToolAccess{
			role: c.role
			live: gate.state != 'ended'
			loading: gate.state == 'loading'
			approved: !c.hidden
			main: !c.child
			locked: c.locked
			nearest: if gate.state == 'moved' { 'other' } else { c.nearest }
		}
	}, fn [mut gate] (_ hashish.VroomToolCheck) ! { gate.state = 'live' })!
}

fn (f &World) worker(mode string, o plugins.ToolOffer, c Command) !hashish.VroomSubagents {
	host := durable.SubagentHost{
		principal: model.sha('worker')
		product: 'billing'
		room: room
		models: ['faux-1', 'faux-thinking']
		current_model: fn [c] () !string { return c.current }
		version: 1
		authorize: fn (_ durable.SubagentCheck) durable.SubagentGrant {
			return durable.SubagentGrant{member: true, live: true, active: true,
				approved: true, use: true, enabled: true, generation: 1, expires_ms: 4102444800000}
		}
		generate: fn [c] (agent durable.SubagentAddress, _ json2.Any) !json2.Any {
			return {'answer': json2.Any(if agent.model == 'faux-1' { c.answer } else { c.other })}
		}
	}
	return hashish.open_vroom_delegation(f.root, 'children', mode, 'billing',
		hashish.VroomSubagentHost(host), [], hashish.VroomToolOffer(o))!
}

fn (mut f World) handle(c Command) !string {
	family := f.family(c)!
	input := plugins.SubagentInput{enabled: c.enabled, disabled: c.disabled}
	match c.op {
		'spec' { return json2.encode(hashish.vroom_subagent_tool_spec()) }
		'card' { return json2.encode(hashish.vroom_subagent_card(c.tool, c.args)) }
		'state' { f.gate.state = c.name }
		'model', 'again', 'registry' {
			o := f.family(Command{agent: true})!.offer()!
			s := f.worker(if c.op == 'model' { 'create' } else { 'write' }, o, c)!
			defer { s.close() }
			if c.op == 'registry' { return json2.encode(s.list(true)!.map(it.agent)) }
			if c.op == 'model' {
				s.spawn_child('spawn', durable.SubagentOptions{name: c.name, task: c.task, model: c.model_id})!
			} else {
				s.send('again', 1, c.task, false)!
			}
			return json2.encode(s.run(if c.op == 'model' { 'spawn' } else { 'again' }, 8)!)
		}
		'make' { return json2.encode(family.make_subagents(input)!) }
		'read' { return json2.encode(family.subagent_settings()!) }
		'stored' {
			row := family.subagent_stored()!
			if !row.written { return 'null' }
			return json2.encode(row.value)
		}
		'set' { return json2.encode(family.set_subagents(c.on)!) }
		'manage' { return json2.encode(family.switch_tool('manage', c.on)!.disabled.filter(it == 'manage')) }
		'remove' { family.remove()! }
		'offer' {
			o := family.offer()!
			f.offer = o
			return json2.encode(o.tools())
		}
		'invoke' {
			o := f.offer or { return error('no offer') }
			o.check(c.tool)!
			return '{}'
		}
		'config', 'switch', 'override' {
			agent := f.family(Command{...c, agent: true, id: c.nearest})!
			o := agent.offer()!
			if c.op == 'switch' {
				if c.id != c.nearest { return error('unexpected destination') }
				return json2.encode(o.subagent_switch(c.tool, c.on)!)
			}
			target := plugins.ToolFamily(family)
			if c.op == 'config' { return json2.encode(o.subagent_config(target)!) }
			parent := f.family(Command{...c, agent: true, id: c.source})!
			return json2.encode(o.subagent_override(target, plugins.ToolFamily(parent), input)!)
		}
		'panel', 'form' {
			if old := f.panel { old.close() }
			if c.op == 'form' {
				target := f.family(Command{...c, id: 'local', hidden: false, role: 'editor'})!
				f.panel = hashish.vroom_subagent_form(target, family, hashish.VroomSubagentInput{})!
			} else {
				f.panel = hashish.vroom_subagent_settings(family, c.read_only)!
			}
		}
		'html', 'pick', 'start', 'submit', 'apply', 'cancel' {
			p := f.panel or { return error('missing panel') }
			match c.op {
				'pick' { p.pick(c.tool, c.on)! }
				'start' { f.edits[c.tool] = p.start(c.tool, c.on)! }
				'submit' { f.edits[c.tool] = p.submit()! }
				'apply', 'cancel' {
					edit := f.edits[c.tool] or { return error('missing edit') }
					f.edits.delete(c.tool)
					if c.op == 'apply' { edit.apply()! } else { assert edit.cancel() }
				}
				else {}
			}
			return json2.encode(p.html()!)
		}
		'queue', 'resume', 'ack' {
			o := f.family(Command{agent: true})!.offer()!
			s := f.worker(if c.op == 'queue' { 'create' } else { 'write' }, o, c)!
			defer { s.close() }
			if c.op == 'queue' {
				s.spawn_child('review', durable.SubagentOptions{name: 'reviewer', task: 'Review'})!
				s.send('follow', 1, 'Check the diagram', false)!
			} else if c.op == 'resume' {
				if _ := s.send('unexpected', 1, 'Refuse', false) { return error('accepted revoked call') }
				assert s.run('review', 8)!.text == 'Reviewed'
				assert s.run('follow', 8)!.text == 'Reviewed'
				for report in s.pending()! { s.acknowledge(report.key)! }
			}
			return json2.encode(s.pending()!)
		}
		'bench' {
			o := family.offer()!
			mut samples := []i64{}
			for i in 0 .. 110 {
				sw := time.new_stopwatch()
				o.check('pi__subagents__tools__list')!
				if i >= 10 { samples << sw.elapsed().nanoseconds() }
			}
			return json2.encode(samples)
		}
		else { return error('unknown operation') }
	}
	return 'null'
}

fn main() {
	mut f := &World{root: os.args[1]}
	for {
		line := os.get_raw_line()
		if line.len == 0 { break }
		c := json2.decode[Command](line) or { panic(err) }
		value := f.handle(c) or {
			println(json2.encode({'error': err.msg()}))
			flush_stdout()
			continue
		}
		println('{"value":' + value + '}')
		flush_stdout()
	}
}
