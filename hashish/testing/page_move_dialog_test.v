module testing

import context
import hashish.internal.roomregistry
import hashish.internal.chord
import hashish.internal.model { encode }
import json2
import os
import time

fn picker_binding(w HeldWorkspace, item string, ctx context.Context) !(roomregistry.Registry, roomregistry.PageHost, roomregistry.PageCommands) {
	a := w.page_invites(ctx)!
	q := a.subject(item)
	r := roomregistry.open(q.principal, q.product, q.room, .page_apps, fn (_ roomregistry.Check) roomregistry.Grant {
		return roomregistry.Grant{true, true, true, 1, time.now().unix_milli() + 60000}
	})!
	h := r.page_host(fn [a, w, q, ctx] (t roomregistry.PageTarget) roomregistry.PageRead {
		if t != q.target { return roomregistry.PageRead{} }
		if !a.authorize(q, roomregistry.PageCommandGrant{ visible: true }).visible {
			return roomregistry.PageRead{}
		}
		v, _, _, _ := w.read_workspace(ctx) or { return roomregistry.PageRead{} }
		path := v.walk(w.at) or { return roomregistry.PageRead{} }
		return roomregistry.PageRead{
			state:   'ready'
			version: 1
			rows:    path.reverse().map(roomregistry.PageRow{ workspace: it.at })
			views:   roomregistry.PageViews{ own: [roomregistry.PageView{ id: 'test.view', nests: true }] }
		}
	})!
	cmd := h.links(h.tab(q.target, '', [])!)!.commands('https://test.example', fn [a] (s roomregistry.PageSubject) roomregistry.PageCommandGrant {
		return a.authorize(s, roomregistry.PageCommandGrant{ visible: true, share: true, generation: 1, expires_ms: time.now().unix_milli() + 60000 })
	})!
	return r, h, cmd
}

fn picker_make(w HeldWorkspace, kind string, name string, ctx context.Context) !string {
	method := if workspace_maker(kind) { 'makeWorkspace' } else { 'makeThing' }
	return thing_json(w.edit(method, encode({
		'kind':  json2.Any(kind)
		'name':  name
		'input': map[string]json2.Any{}
	}), ctx)!)!.str()
}

fn picker_revision(host Host) !int {
	return chord.read(host.runtime.dirs.state, record_scope, directory_object)!.revision
}

struct PickerField {
mut:
	id    string
	n     int
	calls int
	run   ?fn () !
}

fn test_live_workspace_move_picker() ! {
	ctx := context.background()
	mut links := &PickerField{}
	read := fn [mut links] (scope WorkspaceMoveScope, _ context.Context) ![]WorkspaceChoiceCount {
		links.calls++
		if action := links.run {
			links.run = none
			action()!
			return error('stale private error')
		}
		if links.id in scope.lost {
			return [WorkspaceChoiceCount{links.id, WorkspaceChoiceLabel{'demo', 'source', []}, links.n}]
		}
		return []WorkspaceChoiceCount{}
	}
	host := test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user:            'Owner'
			move_references: [WorkspaceMoveReader(read)]
			now:             fn () i64 { return 1700000000000 }
		})!]
	})!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	owner := 'Bearer ' + host.token('person', t.owner(ctx)!.person)!
	root := host.hold_workspace(owner, 'pi', ctx)!
	a := picker_make(root, 'test.area', 'Source', ctx)!
	b := picker_make(root, 'test.area', 'Destination', ctx)!
	left := host.hold_workspace(owner, a, ctx)!
	right := host.hold_workspace(owner, b, ctx)!
	child := picker_make(left, 'test.area', 'Project', ctx)!
	leaf := picker_make(left, 'test.leaf', 'Unlisted leaf', ctx)!
	visible := picker_make(left, 'test.board', 'Roadmap', ctx)!
	hidden := picker_make(left, 'test.board', 'Restricted title', ctx)!
	reader := t.person('Manager', [a, b], 'editor', ctx)!.person
	admin := host.hold_workspace(owner, child, ctx)!
	admin.set_role(reader, 'admin', '', ctx)!
	left.set_role(reader, 'none', hidden, ctx)!
	w := host.hold_workspace('Bearer ' + host.token('person', reader)!, child, ctx)!
	links.id = hidden
	links.n = 1
	reg, h, cmd := picker_binding(w, '', ctx)!
	defer {
		h.close() or {}
		reg.close() or {}
	}
	place := cmd.workspace(roomregistry.PageListOptions{}, fn [w, ctx] (q roomregistry.PageSubject) !roomregistry.PageWorkspaceRead {
		return w.workspace_page(q, PageWorkspacePolicy{}, ctx)
	})!
	driver := w.move_driver('', MovePageOptions{
		message: fn (what WorkspaceChoiceLabel) string { return 'Saved ' + what.key }
	}, ctx)!
	other := admin.move_driver('', MovePageOptions{}, ctx)!
	if _ := place.move_dialog(false, other) {
		assert false
	}
	assert t.workspace_counts().attachments == 0
	panel := place.move_dialog(true, driver)!
	assert t.workspace_counts().attachments == 1
	first := panel.view()!
	assert first.level == a && !first.confirm && first.form == 'drawer'
	assert first.rows.any(it.id == child && it.action == 'pick' && it.disabled)
	assert !first.rows.any(it.id == leaf)
	if _ := panel.enter(b) {
		assert false
	}
	if _ := panel.choose(child) {
		assert false
	}
	if _ := panel.choose(a) {
		assert false
	}
	panel.up()!
	above := panel.view()!
	assert above.level == 'pi' && above.rows.any(it.id == b && it.action == 'enter')
	assert above.rows.any(it.action == 'here' && it.disabled)
	panel.enter(b)!
	panel.choose(b)!
	view := panel.view()!
	assert view.confirm && view.impact.items == ['Roadmap'] && view.impact.unseen_items == 1
	assert view.impact.choices == [roomregistry.PageMoveChoice{'Saved source', 1, ''}]
	assert !view.str().contains(hidden) && !view.str().contains('Restricted title')
	assert !panel.changed()
	links.n = 2
	t.move_references_changed(ctx)!
	t.move_references_changed(ctx)!
	assert panel.changed() && !panel.changed()
	assert panel.view()!.impact.choices[0].count == 2
	links.run = fn [left, visible, ctx] () ! {
		left.edit('renameThing', encode({
			'thing': json2.Any(visible)
			'name':  'Plan'
		}), ctx)!
		left.edit('renameThing', encode({
			'thing': json2.Any(visible)
			'name':  'New plan'
		}), ctx)!
	}
	reads := links.calls
	fresh := panel.view()!
	assert fresh.impact.items == ['New plan'] && links.calls == reads + 2 && !panel.changed()
	right.set_role(reader, 'viewer', '', ctx)!
	assert panel.changed() && !panel.view()!.confirm
	if _ := panel.confirm() {
		assert false
	}
	right.set_role(reader, 'editor', '', ctx)!
	assert panel.changed() && panel.view()!.confirm
	assert panel.dismiss('back')!.step == 'closed' && t.workspace_counts().attachments == 0
	assert admin.workspace_page(admin.page_invites(ctx)!.subject(''), PageWorkspacePolicy{}, ctx)!.parent == a
	println('PASS signed workspace picker, inert route, hidden choice IDs, change coalescing, superseded error, demotion and Back')
	second := place.move_dialog(false, driver)!
	second.up()!
	second.enter(b)!
	second.choose(b)!
	assert second.view()!.confirm
	if os.getenv('HASHISH_PICKER_BENCH') == '1' {
		for i in 0 .. 110 {
			timer := time.new_stopwatch()
			display := second.view()!
			ns := timer.elapsed().nanoseconds()
			assert display.confirm && display.impact.items == ['New plan']
			if i >= 10 { println('TIMING ' + ns.str()) }
		}
	}
	links.n = 3
	t.move_references_changed(ctx)!
	before := picker_revision(host)!
	assert second.confirm()!.step == 'review' && picker_revision(host)! == before
	assert second.view()!.impact.choices[0].count == 3
	answer := second.confirm()!
	assert answer.step == 'moved' && answer.to == b
	assert picker_revision(host)! == before + 1 && t.workspace_counts().attachments == 0
	host.reload_people(ctx)!
	v, _, _, _ := admin.read_workspace(ctx)!
	assert v.parent_of(child) == b
	println('PASS impact change prevented an unreviewed write, confirmed through the parent once and survived reload')
}

fn test_signed_item_move_to_leaf() ! {
	ctx := context.background()
	host := test_server(Options{ plugins: [people_plugin(PeopleConfig{ user: 'Owner' })!] })!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	owner := 'Bearer ' + host.token('person', t.owner(ctx)!.person)!
	root := host.hold_workspace(owner, 'pi', ctx)!
	a := picker_make(root, 'test.area', 'Team', ctx)!
	left := host.hold_workspace(owner, a, ctx)!
	leaf := picker_make(root, 'test.leaf', 'Session', ctx)!
	right := host.hold_workspace(owner, leaf, ctx)!
	id := thing_json(t.call('make', '{"kind":"test.guard","workspace":"' + a + '","name":"Asset","input":{},"by":{"kind":"plugin","plugin":"test.maker"}}', ctx)!)!.str()
	reader := t.person('Editor', [a], 'admin', ctx)!.person
	right.set_role(reader, 'editor', '', ctx)!
	w := host.hold_workspace('Bearer ' + host.token('person', reader)!, a, ctx)!
	reg, h, cmd := picker_binding(w, id, ctx)!
	defer {
		h.close() or {}
		reg.close() or {}
	}
	access := roomregistry.PageSettingsAccess{ here: true, admitted: true, places: true, move: true, face_move: true, request_move: true }
	sheets := cmd.sheets(fn [w, ctx, access] (q roomregistry.PageSubject) roomregistry.PageSettingsAccess {
		return w.page_settings(q, access, ctx) or { roomregistry.PageSettingsAccess{} }
	})!
	driver := w.move_driver(id, MovePageOptions{}, ctx)!
	panel := sheets.move_dialog(true, driver)!
	panel.up()!
	row := panel.view()!
	assert row.rows.any(it.id == leaf && !it.disabled && it.action == 'pick')
	if _ := panel.enter(leaf) {
		assert false
	}
	panel.choose(leaf)!
	denied := panel.view()!
	assert !denied.confirm && denied.needs == 'admin' && denied.rows.any(it.id == leaf && it.disabled)
	right.set_role(reader, 'admin', '', ctx)!
	assert panel.changed()
	ready := panel.view()!
	assert ready.confirm && ready.needs == '' && ready.impact.empty()
	assert panel.confirm()!.step == 'moved'
	host.reload_people(ctx)!
	v, _, _, _ := left.read_workspace(ctx)!
	assert v.item_home(id) == leaf
	println('PASS signed guarded item to leaf, Admin requirement, role recovery, destination write and reload')
}
