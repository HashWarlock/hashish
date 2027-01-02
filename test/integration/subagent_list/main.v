module main

// Local test transport. The issued viewer, deployment and agent names
// are synthetic. Only this fixture can act as the owner and the worker.
import hashish
import hashish.internal.model
import hashish.internal.roomplugins as plugins
import json2
import os
import time

struct Command {
	op       string
	id       string = 'session'
	query    string
	list     bool
	menu     bool
	expanded bool
	archive  bool
	key      string
	name     string
	rows     []json2.Any
	tool     string
	args     string
	details  ?string
	area     bool
	report   string
	input    string
	answer   string
	index    int
}

struct World {
	base hashish.VroomPluginDeployment
mut:
	lists   map[string]hashish.VroomSubagentList
	workers map[string]plugins.DeploymentNotice
	number  map[string]int
	queue   map[string][]plugins.SubagentChange
	links   map[string][]hashish.VroomSubagentReference
	threads map[string]map[string]hashish.VroomSubagentMessages
}

fn (mut f World) mount(c Command) ! {
	agent := 'agent-' + c.id
	if old := f.lists[c.id] { old.close() }
	f.links[c.id] = []hashish.VroomSubagentReference{}
	f.threads[c.id] = map[string]hashish.VroomSubagentMessages{}
	if c.op == 'init' {
		f.base.edit_session(c.id, agent, 'insert', '{"model":null,"location":null,"standIn":""}', '', 1)!
		f.workers[c.id] = f.base.start_worker(c.id)!
	}
	f.lists[c.id] = hashish.open_vroom_subagent_list(f.base, hashish.VroomSubagentScope{
		product: 'atlas'
		principal: model.sha('reader')
		session: c.id
		agent: agent
	}, fn [c] (s hashish.VroomSubagentScope) hashish.VroomSubagentAccess {
		return hashish.VroomSubagentAccess{generation:1, read:s.session == c.id, archive:c.archive}
	}, fn (_ string, _ string) string { return '' })!
}

fn (mut f World) report(c Command) ! {
	worker := f.workers[c.id] or { return error('No worker') }
	n := f.number[c.id] + 1
	body := json2.encode(c.rows)
	input := if n == 1 {
		'{"kind":"whole","seq":1,"run":{"kind":"idle"},"busy":0,"lastMessageAt":1,"answeredAt":0,"wakeAt":null,"active":false,"conversations":' + body + '}'
	} else {
		'{"kind":"changes","seq":${n},"conversations":' + body + '}'
	}
	reply := worker.report_session(input)!
	if reply.kind != 'applied' { return error('Report refused') }
	f.number[c.id] = n
}

// Only this local harness accepts fixture messages. Openers send the
// index of a server-held link or a key from a currently visible list.
fn (f &World) pane(id string, link hashish.VroomSubagentReference) !string {
	threads := (f.threads[id] or { return error('No source') }).clone()
	page := link.pane(fn [threads, id] (s hashish.VroomSubagentScope, key string) !hashish.VroomSubagentMessages {
		if s.session != id { return error('Wrong session') }
		return threads[key] or { hashish.VroomSubagentMessages{} }
	})!
	return json2.encode(page)
}

fn (mut f World) handle(c Command) !string {
	if c.op in ['init', 'reopen'] {
		f.mount(c)!
		return 'null'
	}
	p := f.lists[c.id] or { return error('Missing visit') }
	agent := 'agent-' + c.id
	display := plugins.SubagentDisplay{query:c.query, list:c.list, menu:c.menu, expanded:c.expanded}
	match c.op {
		'register' {
			f.base.edit_session(c.id, agent, 'addAgent', json2.encode({'conversation': c.key, 'name': c.name}), '', 2)!
		}
		'report' { f.report(c)! }
		'main' {
			f.base.edit_session(c.id, agent, 'setMain', json2.encode({'conversation':c.key}), '', 4)!
			data := model.parse_json(f.base.session_details(c.id)!)!
			return json2.encode(model.str_field(data.as_map(), 'main'))
		}
		'message' {
			link := p.sender(c.key, c.name)!
			markup := link.report(hashish.vroom_display_lines(c.report), c.area, f.links[c.id].len)!
			f.threads[c.id][c.key] = hashish.VroomSubagentMessages{c.input, c.answer}
			if c.area { f.links[c.id] << link }
			return json2.encode(markup)
		}
		'card' {
			if hashish.vroom_subagent_card(c.tool, c.args).verb != 'spawned' { return '""' }
			link := p.spawn_link(c.tool, c.args, c.details)!
			markup := link.card(f.links[c.id].len)!
			f.links[c.id] << link
			return json2.encode(markup)
		}
		'link' {
			links := f.links[c.id] or { return error('No links') }
			if c.index < 0 || c.index >= links.len { return error('No link') }
			return f.pane(c.id, links[c.index])!
		}
		'pane' { return f.pane(c.id, p.row_link(c.key)!)! }
		'external' {
			f.base.edit_session(c.id, agent, 'archive', json2.encode({
				'conversation': json2.Any(c.key)
				'archived': c.archive
			}), '', 3)!
		}
		'view' { return json2.encode(p.view(display, time.now().unix_milli())!) }
		'open' { return json2.encode(p.open(c.key)!) }
		'begin' { f.queue[c.id] = [p.begin(c.key, c.archive)!] }
		'all' { f.queue[c.id] = [p.begin_all()!] }
		'apply' {
			q := f.queue[c.id] or { return error('No edit') }
			if q.len != 1 { return error('Missing change') }
			f.queue[c.id] = q[0].apply()!
		}
		'bench' {
			mut ns := []i64{}
			for i in 0 .. 110 {
				watch := time.new_stopwatch()
				frame := p.view(display, time.now().unix_milli())!
				elapsed := watch.elapsed().nanoseconds()
				if frame.list == '' { return error('Missing list') }
				if i >= 10 { ns << elapsed }
			}
			return json2.encode(ns)
		}
		else { return error('Invalid operation') }
	}
	if c.op in ['all', 'begin', 'apply'] && f.queue[c.id].len > 0 {
		return json2.encode(f.queue[c.id][0].request()!)
	}
	return 'null'
}

fn main() {
	base := hashish.open_vroom_plugin_deployment(os.args[1], 'atlas', model.sha('owner'),
		fn () i64 { return 1 }, fn (_ string) !string { return '{"failed":[]}' },
		'{"plugins":[],"problems":[]}') or { panic(err) }
	defer { base.close() }
	mut f := World{base: base}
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
