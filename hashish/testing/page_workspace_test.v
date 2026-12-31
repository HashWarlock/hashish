module testing

import context
import hashish.internal.model { encode }
import hashish.internal.roomregistry
import json2
import time

fn place_page(w HeldWorkspace, root HeldWorkspace, ctx context.Context) !(roomregistry.Registry, roomregistry.PageHost, roomregistry.PageWorkspace) {
	page := w.page_invites(ctx)!
	parent := root.page_invites(ctx)!
	s := page.subject('')
	reg := roomregistry.open(s.principal, s.product, s.room, .page_apps, fn (_ roomregistry.Check) roomregistry.Grant {
		return roomregistry.Grant{true, true, true, 1, time.now().unix_milli() + 60000}
	})!
	reg.register(roomregistry.Owner{ plugin: 'lab' }, [roomregistry.Item{ key: 'lab.workspace', reference: 'workspace' }])!
	grant := fn [page, parent] (q roomregistry.PageSubject) roomregistry.PageCommandGrant {
		limit := roomregistry.PageCommandGrant{ visible: true, share: true, generation: 1, expires_ms: time.now().unix_milli() + 60000 }
		if q.target.workspace == 'pi' { return parent.authorize(q, limit) }
		return page.authorize(q, limit)
	}
	h := reg.page_host(fn [page, parent, grant] (t roomregistry.PageTarget) roomregistry.PageRead {
		who := if t.workspace == 'pi' { parent.subject('') } else { page.subject('') }
		if who.target != t || !grant(who).visible { return roomregistry.PageRead{} }
		mut rows := [roomregistry.PageRow{ workspace: 'pi' }]
		if t.workspace != 'pi' { rows << roomregistry.PageRow{ workspace: t.workspace } }
		return roomregistry.PageRead{
			state: 'ready'
			version: 1
			rows: rows
			views: roomregistry.PageViews{ own: [roomregistry.PageView{ id: 'lab.view', nests: true }] }
		}
	})!
	cmd := h.links(h.tab(s.target, '', [])!)!.commands('https://test.example', grant)!
	place := cmd.workspace(roomregistry.PageListOptions{}, fn [w, ctx] (q roomregistry.PageSubject) !roomregistry.PageWorkspaceRead {
		return w.workspace_page(q, PageWorkspacePolicy{ views: ['lab.view'], titles: { 'test.board': 'Board' } }, ctx)
	})!
	return reg, h, place
}

fn test_signed_workspace_edits() ! {
	ctx := context.background()
	host := test_server(Options{ plugins: [people_plugin(PeopleConfig{ user: 'Ann', now: fn () i64 {
		return 1700000000000
	} })!] })!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	owner := 'Bearer ' + host.token('person', t.owner(ctx)!.person)!
	root := host.hold_workspace(owner, 'pi', ctx)!
	ws := thing_json(root.edit('makeWorkspace', '{"kind":"test.area","name":"Lab","input":{}}', ctx)!)!.str()
	id := thing_json(root.edit('makeThing', '{"kind":"test.board","name":"Inherited","input":{}}', ctx)!)!.str()
	w := host.hold_workspace(owner, ws, ctx)!
	viewer := t.person('Pat', [ws], 'viewer', ctx)!.person
	other := host.hold_workspace('Bearer ' + host.token('person', viewer)!, ws, ctx)!
	if _ := other.workspace_page(w.page_invites(ctx)!.subject(''), PageWorkspacePolicy{}, ctx) {
		assert false
	}
	denied := other.workspace_page(other.page_invites(ctx)!.subject(''), PageWorkspacePolicy{}, ctx)!
	assert !denied.rename && !denied.hide && !denied.parent_move && !denied.owner
	// A writer loses Rename between opening the menu and reaching storage.
	w.set_role(viewer, 'editor', '', ctx)!
	worker, window, editing := place_page(other, HeldWorkspace{host, other.actor, 'pi'}, ctx)!
	defer {
		window.close() or {}
		worker.close() or {}
	}
	assert editing.view()!.menu.rename && !editing.view()!.menu.delete
	stale := editing.apply(roomregistry.PageWorkspaceEdit{ action: 'rename', value: 'Unauthorized' },
		fn [other, w, viewer, ctx] (change roomregistry.PageWorkspaceChange, signal roomregistry.PageSheetSignal) ! {
			w.set_role(viewer, 'viewer', '', ctx)!
			other.workspace_write(change, signal, ctx)!
		})!
	assert stale.step == 'dropped'
	host.reload_people(ctx)!
	assert !editing.view()!.menu.rename && editing.view()!.name == 'Lab'
	reg, h, place := place_page(w, root, ctx)!
	defer {
		h.close() or {}
		reg.close() or {}
	}
	view := place.view()!
	assert view.menu.move && view.menu.archive && view.menu.delete && view.menu.inherit && view.menu.edit
	assert view.list.groups.len == 1 && view.list.groups[0].rows[0].source == 'Global'
	write := fn [w, ctx] (change roomregistry.PageWorkspaceChange, signal roomregistry.PageSheetSignal) ! {
		w.workspace_write(change, signal, ctx)!
	}
	place.select_row(id)!
	assert place.apply(roomregistry.PageWorkspaceEdit{ action: 'hide', id: id }, write)!.step == 'saved'
	host.reload_people(ctx)!
	hidden := place.view()!
	assert hidden.list.hidden.len == 1 && hidden.list.hidden[0].id == id && hidden.list.hidden[0].enable
	assert hidden.list.groups.len == 0 && hidden.selected_row == ''
	assert place.apply(roomregistry.PageWorkspaceEdit{ action: 'enable', id: id }, write)!.step == 'saved'
	assert place.view()!.list.hidden.len == 0
	assert place.apply(roomregistry.PageWorkspaceEdit{ action: 'inherit', shown: false }, write)!.step == 'saved'
	assert place.apply(roomregistry.PageWorkspaceEdit{ action: 'rename', value: '  Dispatch  ' }, write)!.step == 'saved'
	assert place.apply(roomregistry.PageWorkspaceEdit{ action: 'opener', value: 'app lab.workspace' }, write)!.step == 'saved'
	host.reload_people(ctx)!
	again := place.view()!
	assert !again.inherited && again.name == 'Dispatch' && again.selected == 'app lab.workspace'
	assert place.apply(roomregistry.PageWorkspaceEdit{ action: 'opener' }, write)!.step == 'saved'
	assert place.view()!.selected == ''
	assert place.apply(roomregistry.PageWorkspaceEdit{ action: 'archive' }, write)!.step == 'saved'
	assert !w.present(ctx)
	host.reload_people(ctx)!
	assert !w.present(ctx)
	root.edit('archiveWorkspace', encode({ 'workspace': json2.Any(ws), 'archived': json2.Any(false) }), ctx)!
	assert w.present(ctx)
	if _ := place.view() { assert false }
	r2, h2, restored := place_page(w, root, ctx)!
	defer {
		h2.close() or {}
		r2.close() or {}
	}
	q := restored.ask_delete(true)!
	assert q.confirm(fn [q, w, ctx] (change roomregistry.PageWorkspaceChange, signal roomregistry.PageSheetSignal) ! {
		assert q.dismiss('back')!.step == 'aborted'
		w.workspace_write(change, signal, ctx)!
	})!.step == 'dropped'
	assert w.present(ctx)
	r3, h3, final_page := place_page(w, root, ctx)!
	defer {
		h3.close() or {}
		r3.close() or {}
	}
	last := final_page.ask_delete(false)!
	outcome := last.confirm(write)!
	assert outcome.step == 'navigate' && outcome.move.path == '/at/w/pi'
	host.reload_people(ctx)!
	assert !w.present(ctx) && root.present(ctx)
	println('PASS signed session isolation, demotion during rename, inherited item hide and enable, rename, inheritance, app choice, reload, archive and restore, Back, removal and parent navigation')
}
