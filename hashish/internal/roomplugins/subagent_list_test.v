module roomplugins

import hashish.internal.model
import json2
import os
import rand

const list_all = SubagentDisplay{list: true, expanded: true}

@[heap]
struct ListReader {
mut:
	epoch   i64 = 1
	archive bool = true
	read    bool = true
	revoke  int
}

fn list_root() !string {
	path := os.join_path(os.temp_dir(), 'vroom-agents-' + rand.uuid_v4())
	os.mkdir(path, mode: 0o700)!
	return path
}

fn list_host(root string) !PluginDeployment {
	return plugin_deployment(root, 'atlas', model.sha('owner'), fn () i64 { return 1 },
		fn (_ string) !string { return '{"failed":[]}' }, '{"plugins":[],"problems":[]}')!
}

fn (mut a ListReader) mount(h PluginDeployment, product string, agent string) !SubagentList {
	scope := SubagentScope{product, model.sha('reader'), 'review', agent}
	return h.subagent_list(scope, fn [mut a] (s SubagentScope) SubagentAccess {
		if a.revoke > 0 {
			a.revoke--
			if a.revoke == 0 { a.epoch++ }
		}
		return SubagentAccess{a.epoch, a.read && s.session == 'review' && s.principal == model.sha('reader'), a.archive}
	}, fn (q string, label string) !int { return if label.contains(q) { 1 } else { 0 } },
		fn (_ string, _ string) string { return 'Selected <Model>' })!
}

fn list_child(h PluginDeployment, key string, name string) ! {
	h.edit_session('review', 'a', 'addAgent', json2.encode({'conversation':key,'name':name}), '', 3)!
}

fn list_report(w DeploymentNotice, n int, rows string) ! {
	data := if n == 1 {
		'{"kind":"whole","seq":1,"run":{"kind":"idle"},"busy":0,"lastMessageAt":10,"answeredAt":0,"wakeAt":null,"active":false,"conversations":[' + rows + ']}'
	} else {
		'{"kind":"changes","seq":${n},"conversations":[' + rows + ']}'
	}
	assert w.report_session(data)!.kind == 'applied'
}

fn list_observation(i int, run string, at int) string {
	return '{"conversation":"${i}","name":"reported","model":null,"location":null,"run":${run},"lastActivityAt":${at}}'
}

fn list_setup(h PluginDeployment) !DeploymentNotice {
	h.edit_session('review', 'a', 'insert', '{"model":null,"location":null,"standIn":""}', '', 1)!
	list_child(h, '2', 'Réview-Logs')!
	list_child(h, '3', 'writer')!
	list_child(h, '4', 'design')!
	w := h.start_worker('review')!
	list_report(w, 1, [list_observation(2, '{"kind":"idle"}', 10),
		list_observation(3, '{"kind":"stopped"}', 20), list_observation(4, '{"kind":"idle"}', 25)].join(','))!
	return w
}

fn pane_body(scope SubagentScope, key string) !SubagentMessages {
	assert scope.session == 'review' && scope.product == 'atlas'
	return SubagentMessages{'<instruction>', key + '<output>'}
}

fn test_archived_links_are_stable_and_script_names_are_live() ! {
	root := list_root()!
	defer { os.rmdir_all(root) or {} }
	h := list_host(root)!
	defer { h.close() }
	list_setup(h)!
	mut a := &ListReader{archive: false}
	p := a.mount(h, 'atlas', 'a')!
	defer { p.close() }
	if _ := p.row_link('3') { assert false }
	p.view(list_all, 100)!
	row := p.row_link('3')!
	sender := p.sender('3', 'writer')!
	assert sender.report('<script>', false, 0)!.contains('&lt;script&gt;')
	assert !sender.report('words', false, 0)!.contains('data-agent-link')
	assert sender.report('words', true, 0)!.contains('data-agent-link="0"')
	args := '{"name":"writer","task":"hidden"}'
	spawn_tool := sub_prefix + 'spawn'
	card := p.spawn_link(spawn_tool, args, '{"conversation":"3"}')!
	script := p.spawn_link(spawn_tool, args, none)!
	assert !card.card(2)!.contains('hidden')
	assert !script.pane(pane_body)!.target.archived
	h.edit_session('review', 'a', 'archive', '{"conversation":"3","archived":true}', '', 11)!
	if _ := script.pane(pane_body) { assert false }
	list_child(h, '5', 'writer')!
	for link in [row, sender, card] {
		pane := link.pane(pane_body)!
		assert pane.target.archived && pane.target.conversation == '3'
		assert pane.path == '/-/~side/pi.subagents.pane/3'
		assert pane.markup.contains('Sending restores this subagent')
		assert pane.markup.contains('3&lt;output&gt;') && !pane.markup.contains('<instruction>')
	}
	assert script.pane(pane_body)!.target.conversation == '5'
	for invalid in ['{}', '', 'null', '{"conversation":"1"}', '{"conversation":"4"}',
		'{"conversation":"3","conversation":"5"}', '{"conversation":"missing"}'] {
		if _ := p.spawn_link(spawn_tool, args, invalid) { assert false }
	}
	if _ := p.spawn_link(spawn_tool, '{"name":"writer","name":"design"}', none) { assert false }
	if _ := p.spawn_link(sub_prefix + 'send', args, none) { assert false }
	if _ := p.sender('3', 'design') { assert false }
	if _ := p.sender('1', 'main') { assert false }
	a.read = false
	if _ := sender.pane(pane_body) { assert false }
	if _ := card.card(2) { assert false }
	if _ := sender.report('private', true, 0) { assert false }
}

fn test_pane_checks_changes_during_the_reader_callback() ! {
	root := list_root()!
	defer { os.rmdir_all(root) or {} }
	h := list_host(root)!
	defer { h.close() }
	list_setup(h)!
	mut a := &ListReader{}
	p := a.mount(h, 'atlas', 'a')!
	defer { p.close() }
	link := p.sender('3', 'writer')!
	if _ := link.pane(fn [h] (_ SubagentScope, _ string) !SubagentMessages {
		h.edit_session('review', 'a', 'archive', '{"conversation":"3","archived":true}', '', 11)!
		return SubagentMessages{'private', 'outdated'}
	}) { assert false }
	assert link.pane(pane_body)!.target.archived
	if _ := link.pane(fn (_ SubagentScope, _ string) !SubagentMessages {
		return SubagentMessages{'private', 'invalid\x00'}
	}) { assert false }
	if _ := link.pane(fn [mut a] (_ SubagentScope, _ string) !SubagentMessages {
		a.epoch++
		return SubagentMessages{'private', 'expired'}
	}) { assert false }
	if _ := link.report('private', true, 1) { assert false }
}

fn test_list_filters_scope_access_and_escape() ! {
	root := list_root()!
	defer { os.rmdir_all(root) or {} }
	h := list_host(root)!
	defer { h.close() }
	w := list_setup(h)!
	mut a := &ListReader{archive: false}
	if _ := a.mount(h, 'another', 'a') { assert false }
	if _ := a.mount(h, 'atlas', 'wrong') { assert false }
	p := a.mount(h, 'atlas', 'a')!
	if _ := p.open('2') { assert false }
	screen := p.view(SubagentDisplay{list: true, query: 'log rev'}, 100)!
	assert screen.list.contains('data-subagents-filter') && screen.list.contains('Réview-Logs')
	assert !screen.list.contains('writer') && !screen.list.contains('data-subagents-archive=')
	assert p.open('2')!.session == 'review'
	if _ := p.open('3') { assert false }
	if _ := p.begin('2', true) { assert false }
	if _ := p.begin_all() { assert false }
	a.archive = true
	if _ := p.begin('2', true) { assert false }
	h.edit_session('review', 'a', 'addAgent', '{"conversation":"5","name":"<unsafe>","forkedAt":9}', '', 2)!
	list_report(w, 2, '{"conversation":"5","name":"other","model":{"provider":"p","model":"1","thinking":"off"},"location":{"machine":"build","folder":"/private"},"run":{"kind":"failed","reason":"<img>","detail":"secret data"},"lastActivityAt":11}')!
	html := p.view(list_all, 100)!.list
	assert html.contains('Forked from the main conversation')
	assert html.contains('Selected &lt;Model&gt;')
	assert html.contains('&lt;img&gt;') && html.contains('&lt;unsafe&gt;')
	assert !html.contains('<img>') && !html.contains('private') && !html.contains('secret data')
	assert !html.contains('reported') && p.open('5')!.name == '<unsafe>'
	if _ := p.open('1') { assert false }
	p.view(SubagentDisplay{list: true, query: ' '}, 101)!
	if _ := p.begin_all() { assert false }
	p.view(SubagentDisplay{menu: true}, 102)!
	if _ := p.begin('3', true) { assert false }
	a.read = false
	if _ := p.view(list_all, 103) { assert false }
	if _ := p.open('3') { assert false }
	p.close()
	a.read = true
	if _ := p.view(list_all, 104) { assert false }
}

fn test_list_serial_archive_and_worker_restart() ! {
	root := list_root()!
	defer { os.rmdir_all(root) or {} }
	h := list_host(root)!
	defer { h.close() }
	w := list_setup(h)!
	mut a := &ListReader{}
	p := a.mount(h, 'atlas', 'a')!
	p.view(list_all, 1)!
	c := p.begin_all()!
	assert c.request()!.conversation == '4'
	assert p.view(list_all, 2)!.list.contains('aria-disabled="true"')
	if _ := p.begin_all() { assert false }
	if _ := p.begin('2', true) { assert false }
	next := c.apply()!
	assert next.len == 1 && next[0].request()!.conversation == '3'
	assert !c.cancel()
	if _ := c.apply() { assert false }
	list_report(w, 2, list_observation(3, '{"kind":"busy"}', 32))!
	if _ := next[0].apply() { assert false }
	after := p.view(list_all, 3)!
	assert after.list.contains('role="alert"') && after.list.contains('data-subagents-restore="design"')
	assert after.list.contains('data-subagents-archive="writer"') && !after.list.contains('archive-done')
	assert p.open('4')!.archived
	h.close()
	fresh := list_host(root)!
	defer { fresh.close() }
	if _ := p.open('4') { assert false }
	again := a.mount(fresh, 'atlas', 'a')!
	assert !again.view(SubagentDisplay{list:true}, 4)!.list.contains('design')
	if _ := again.open('4') { assert false }
	again.view(list_all, 4)!
	assert again.open('4')!.archived && !again.open('2')!.archived && !again.open('3')!.archived
	list_child(fresh, '5', 'design')!
	if _ := again.begin('4', false)!.apply() { assert false }
	assert again.view(list_all, 5)!.list.contains('role="alert"')
	assert again.open('5')!.name == again.open('4')!.name
	assert again.begin('5', true)!.apply()!.len == 0
	assert again.begin('4', false)!.apply()!.len == 0
	if _ := again.open('4') { assert false }
	again.view(list_all, 6)!
	assert !again.open('4')!.archived && again.open('5')!.archived
	assert fresh.state.workers.len == 0
}

fn test_list_revocation_at_commit_and_cancel() ! {
	root := list_root()!
	defer { os.rmdir_all(root) or {} }
	h := list_host(root)!
	defer { h.close() }
	list_setup(h)!
	mut a := &ListReader{}
	p := a.mount(h, 'atlas', 'a')!
	p.view(list_all, 1)!
	c := p.begin('3', true)!
	assert c.cancel() && !c.cancel()
	d := p.begin('3', true)!
	if _ := c.apply() { assert false }
	assert d.request()!.conversation == '3' && d.request()!.archived
	before := h.session_details('review')!
	a.revoke = 3
	if _ := d.apply() { assert false }
	assert a.epoch == 2
	assert h.session_details('review')! == before
	if _ := p.open('2') { assert false }
	again := a.mount(h, 'atlas', 'a')!
	again.view(list_all, 2)!
	batch := again.begin_all()!
	a.archive = false
	if _ := batch.apply() { assert false }
	assert h.session_details('review')! == before
	a.archive = true
	again.view(list_all, 3)!
	change := again.begin('2', true)!
	again.close()
	if _ := change.apply() { assert false }
	assert h.session_details('review')! == before
}

fn test_list_unreported_and_steered_runs() ! {
	root := list_root()!
	defer { os.rmdir_all(root) or {} }
	h := list_host(root)!
	defer { h.close() }
	w := list_setup(h)!
	mut a := &ListReader{}
	p := a.mount(h, 'atlas', 'a')!
	list_child(h, '5', 'fresh')!
	first := p.view(list_all, 0)!
	assert first.summary.contains('1 running') && !first.list.contains('data-subagents-elapsed')
	assert first.list.all_before('data-subagents-group="done"').contains('data-subagents-group="running"')
	assert first.list.contains('data-subagents-group="done"')
	list_report(w, 2, list_observation(5, '{"kind":"idle"}', 20))!
	assert p.view(list_all, 100)!.after_ms == 1500
	assert p.view(list_all, 1599)!.after_ms == 1
	list_report(w, 3, list_observation(5, '{"kind":"busy","work":{"startedAt":2000,"rounds":1,"step":{"kind":"working"}}}', 2000))!
	active := p.view(list_all, 1600)!
	assert active.summary == first.summary && active.after_ms == 0 && active.list.contains('>0s<')
	assert p.view(list_all, 64000)!.list.contains('>1m 02s<')
	list_report(w, 4, list_observation(5, '{"kind":"idle"}', 65000))!
	assert p.view(list_all, 65000)!.after_ms == 1500
	assert p.view(list_all, 66500)!.summary.contains('resting')
	for i in 2 .. 6 {
		p.view(list_all, 66501)!
		assert p.begin(i.str(), true)!.apply()!.len == 0
	}
	assert p.view(list_all, 66502)! == SubagentFrame{}
	if _ := p.open('5') { assert false }
}
