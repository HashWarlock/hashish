module testing

import context
import hashish.internal.roomregistry
import hashish.internal.chord
import hashish.internal.model { str_field }
import time

fn sheet_store(host Host) !chord.Snapshot {
	return chord.read(host.runtime.dirs.state, record_scope, directory_object)!
}

fn test_signed_title_and_confirmation() ! {
	ctx := context.background()
	host := test_server(Options{ plugins: [people_plugin(PeopleConfig{ user: 'Ann', now: fn () i64 {
		return 1700000000000
	} })!] })!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	owner := 'Bearer ' + host.token('person', t.owner(ctx)!.person)!
	root := host.hold_workspace(owner, 'pi', ctx)!
	workspace := thing_json(root.edit('makeWorkspace', '{"kind":"test.area","name":"Lab","input":{}}', ctx)!)!.str()
	w := host.hold_workspace(owner, workspace, ctx)!
	id := thing_json(w.edit('makeThing', '{"kind":"test.board","name":"Demo","input":{}}', ctx)!)!.str()
	user := t.person('Pat', [workspace], 'viewer', ctx)!.person
	other := host.hold_workspace('Bearer ' + host.token('person', user)!, workspace, ctx)!
	page := w.page_invites(ctx)!
	s := page.subject(id)
	reg := roomregistry.open(s.principal, s.product, s.room, .page_apps, fn (_ roomregistry.Check) roomregistry.Grant {
		return roomregistry.Grant{true, true, true, 1, time.now().unix_milli() + 60000}
	})!
	defer { reg.close() or {} }
	h := reg.page_host(fn [page] (target roomregistry.PageTarget) roomregistry.PageRead {
		access := page.authorize(page.subject(target.id), roomregistry.PageCommandGrant{ visible: true })
		if !access.visible { return roomregistry.PageRead{} }
		return roomregistry.PageRead{
			state:   'ready'
			version: 1
			rows:    [roomregistry.PageRow{ workspace: target.workspace }]
			views:   roomregistry.PageViews{ own: [roomregistry.PageView{ id: 'lab.view', nests: true }] }
		}
	})!
	defer { h.close() or {} }
	cmd := h.links(h.tab(s.target, '', [])!)!.commands('https://test.example', fn [page] (q roomregistry.PageSubject) roomregistry.PageCommandGrant {
		return page.authorize(q, roomregistry.PageCommandGrant{ visible: true, share: true, generation: 1, expires_ms: time.now().unix_milli() + 60000 })
	})!
	options := roomregistry.PageSettingsAccess{ here: true, admitted: true, places: true, move: true, rename: true, own_title: true, face_delete: true, request_delete: true, face_move: true, request_move: true }
	sheets := cmd.sheets(fn [w, options, ctx] (q roomregistry.PageSubject) roomregistry.PageSettingsAccess {
		return w.page_settings(q, options, ctx) or { roomregistry.PageSettingsAccess{} }
	})!
	viewer := other.page_invites(ctx)!.subject(id)
	denied := other.page_settings(viewer, options, ctx)!
	assert !denied.rename && !denied.move && !denied.places
	if _ := other.page_settings(s, options, ctx) {
		assert false
	}
	assert sheets.settings()!.delete && sheets.settings()!.rename
	row := sheets.show(roomregistry.PageSheetOptions{ kind: 'row', name: 'Demo' })!
	row.rename()!
	row.type_name('   Flight plan   ')!
	write := fn [w, ctx] (change roomregistry.PageSheetChange, signal roomregistry.PageSheetSignal) ! {
		w.page_write(change, signal, ctx)!
	}
	rev := sheet_store(host)!.revision
	assert row.blur(write)!.step == 'saved'
	host.reload_people(ctx)!
	saved := sheet_store(host)!
	assert saved.revision == rev + 1
	assert str_field(saved.docs['thing/' + id]!.as_map(), 'name') == 'Flight plan'
	row.dismiss('cancel')!
	first := sheets.show(roomregistry.PageSheetOptions{ kind: 'delete' })!
	gone := first.confirm(fn [first, w, ctx] (change roomregistry.PageSheetChange, signal roomregistry.PageSheetSignal) ! {
		assert first.dismiss('back')!.step == 'aborted'
		assert signal.aborted()
		w.page_write(change, signal, ctx)!
	})!
	assert gone.step == 'dropped' && gone.move.kind == '' && sheet_store(host)!.revision == saved.revision
	question := sheets.show(roomregistry.PageSheetOptions{ kind: 'delete' })!
	reply := question.confirm(write)!
	assert reply.step == 'navigate' && reply.move.kind == 'push' && reply.move.path == '/at/w/' + workspace + '/settings'
	host.reload_people(ctx)!
	assert 'thing/' + id !in sheet_store(host)!.docs
	if _ := cmd.menu() {
		assert false
	}
	println('PASS signed page, denied viewer, isolated sessions, one rename after reload, Back before write, removal and return to Settings')
}
