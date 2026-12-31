module roomregistry

import json2
import os
import time

struct PlaceMenuCase {
	access PageWorkspaceRead
	share bool
	menu PageWorkspaceMenu
}

struct PlaceRowCase {
	access PageWorkspaceRead
	row PageManagedRow
	direct bool
	anchored bool
	actions PageRowActions
	more bool
}

struct PlaceOptionsCase {
	thing bool
	views []string
	selected string
	above string
	fallback string
	choices []string
}

struct PlaceLayoutCase {
	rows []PageManagedRow
	omit []string
	closed []string
	opened []string
	labels []string
	idle []string
	hidden []string
}

struct PlaceGuest {
	initial string
	final string
	kind string
	present bool
	rows []PageRow
	app string
	root string
}

fn guest_host(row PlaceGuest) !PageHost {
	r := open('sha256:'+'a'.repeat(64),'operations','00000000-0000-0000-0000-000000000006',.page_apps,fn (_ Check) Grant {
		return Grant{true,true,true,1,time.now().unix_milli()+60000}
	})!
	r.register(Owner{ plugin: 'roam-test-app' }, [Item{ key: 'roam-test-app.global', reference: 'global' }])!
	return r.page_host(fn [row] (t PageTarget) PageRead {
		if !row.present || row.rows.last().workspace != t.workspace { return PageRead{} }
		return PageRead{ state: 'ready', version: 1, rows: row.rows }
	})!
}

struct PlaceCases {
	guests []PlaceGuest
	revision string
	checks []string
	menus []PlaceMenuCase
	actions []PlaceRowCase
	options []PlaceOptionsCase
	layouts []PlaceLayoutCase
}

fn visible_members(list PageRowList) []PageListedRow {
	mut members := []PageListedRow{}
	for group in list.groups { members << group.rows }
	return members
}

fn test_workspace_matches_pi_components() ! {
	body := $embed_file('@VMODROOT/hashish/internal/roomregistry/testdata/pi-workspace-settings.json').to_string()
	pi := json2.decode[PlaceCases](body)!
	assert pi.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert pi.checks.len == 20 && pi.guests.len == 4 && pi.menus.len == 96 && pi.actions.len == 192
	assert pi.options.len == 24 && pi.layouts.len == 6
	for i, row in pi.menus {
		assert row.access.menu(row.share, row.access.views.len > 0) == row.menu, i.str()
	}
	for i, row in pi.actions {
		entry := row.row.listed(row.access, row.anchored, row.direct, false, 1)
		assert entry.actions == row.actions, i.str()
		assert entry.more == row.more, i.str()
	}
	apps := PageApps{ entries: [
		PageApp{ id: 'roam-test-app.global', listed: true },
		PageApp{ id: 'roam-test-app.nested', listed: true },
		PageApp{ id: 'roam-test-app.unlisted' },
	] }
	for row in pi.options {
		assert apps.opening_choices(row.thing, row.views, row.selected)! == row.choices
		assert apps.pick(PageFace{}, [PageRow{'pi', row.above}])!.id == row.fallback
	}
	for i, row in pi.layouts {
		a := PageWorkspaceRead{ present: true, parent: 'team', hide: true, rows: row.rows }
		o := PageListOptions{ pane: true, phone: true, omit: row.omit }
		folded := a.listing(o, [])!
		assert visible_members(folded).map(it.id) == row.closed, i.str()
		all := a.listing(o, folded.groups.map(it.key))!
		assert all.hidden.map(it.id) == row.hidden
		members := visible_members(all)
		assert members.map(it.id) == row.opened
		assert members.filter(it.idle).map(it.id) == row.idle
		mut labels := []string{}
		for item in members {
			suffix := if item.idle { ' (not in effect)' } else if item.source != '' { ' (from ' + item.source + ')' } else { '' }
			labels << item.name + suffix + item.aside
		}
		assert labels == row.labels
	}
	for i, row in pi.guests {
		host := guest_host(row)!
		frame := host.page(row.initial, '', false)!
		first := frame.display.kind == 'replace'
		address := if first { host.correction(frame, row.initial)! } else { row.initial }
		assert address == row.final
		next := host.page(address, '', false)!
		assert next.display.kind == row.kind, i.str()
		assert next.display.id == row.app && next.display.root == row.root
		if !row.present {
			assert !first && next.display.kind == 'unavailable'
			if _ := host.links(next) { assert false }
		}
		host.close()!
		host.doc.registry.close()!
	}
	println('PASS 20 Pi callbacks, four guest paths, 96 workspace menus, 192 row permissions, 24 app and view choices and 6 rendered lists')
}

const place_test_target = PageTarget{'workspace','team',''}
const place_full = PageWorkspaceRead{
	present: true
	parent: 'pi'
	parent_move: true
	rename: true
	hide: true
	move: true
	person: true
	locks_ready: true
	name: 'Team'
	views: ['lab.board']
}

@[heap]
struct PlaceFixture {
mut:
	grant_parent bool = true
	share bool = true
	version i64 = 1
	access PageWorkspaceRead = place_full
	writes int
	aborts int
}

fn (s &PlaceFixture) rights(q PageSubject) PageCommandGrant {
	visible := q.target == place_test_target || (s.grant_parent && q.target.workspace == 'pi')
	return PageCommandGrant{visible, s.share, s.version, time.now().unix_milli()+60000, 'ready',''}
}

fn (s &PlaceFixture) snapshot(q PageSubject) !PageWorkspaceRead {
	assert q.target == place_test_target && q.product == 'operations'
	return s.access
}

fn place_sites() !(Registry, PageHost) {
	r := open('sha256:'+'a'.repeat(64),'operations','00000000-0000-0000-0000-000000000006',.page_apps,fn (_ Check) Grant {
		return Grant{true,true,true,1,time.now().unix_milli()+60000}
	})!
	r.register(Owner{ plugin: 'lab' }, [Item{ key: 'lab.list', reference: 'list' },
		Item{ key: 'lab.private', reference: 'private', app: AppOptions{ unlisted: true } }])!
	return r,r.page_host(fn (t PageTarget) PageRead {
		mut path := [PageRow{'pi','lab.list'}]
		if t.workspace != 'pi' { path << PageRow{t.workspace,'lab.private'} }
		return PageRead{ state: 'ready', version: 1, rows: path,
			views: PageViews{ own: [PageView{ id: 'lab.view', nests: true }] } }
	})!
}

fn (s &PlaceFixture) bind(h PageHost) !PageWorkspace {
	cmd := h.links(h.tab(place_test_target, '', [])!)!.commands('https://pi.test',s.rights)!
	return cmd.workspace(PageListOptions{},s.snapshot)!
}

fn place_no_write(_ PageWorkspaceChange, _ PageSheetSignal) ! {
	assert false
}

fn place_success(_ PageWorkspaceChange, _ PageSheetSignal) ! {}

fn place_item(id string) PageManagedRow {
	return PageManagedRow{ id: id, name: id, kind: 'lab.bell', title: 'Bell', admitted: true, places: true }
}

fn test_place_actions_and_live_folds() ! {
	r,h := place_sites()!
	defer {
		h.close() or {}
		r.close() or {}
	}
	mut s := &PlaceFixture{}
	p := s.bind(h)!
	assert p.view()!.default_app == 'lab.list'
	assert p.view()!.choices == ['view lab.board','app lab.list']
	assert p.view()!.menu.move
	s.share = false
	assert !p.view()!.menu.move && p.view()!.menu.delete
	for value in ['app lab.private','view missing','app lab.list/extra'] {
		if _ := p.apply(PageWorkspaceEdit{ action: 'opener', value: value }, place_no_write) { assert false }
	}
	s.access = PageWorkspaceRead{ ...place_full, rename: false, selected: 'app lab.private' }
	assert p.view()!.selected == 'app lab.private' && !p.view()!.menu.edit
	if _ := p.apply(PageWorkspaceEdit{ action: 'opener' }, place_no_write) { assert false }
	s.access = PageWorkspaceRead{ ...place_full, rows: [place_item('gong'),place_item('bell')] }
	p.fold('lab.bell')!
	assert visible_members(p.view()!.list).map(it.id) == ['bell','gong']
	s.access = PageWorkspaceRead{ ...place_full, rows: [place_item('chime'),place_item('gong'),place_item('bell')] }
	assert visible_members(p.view()!.list).map(it.id) == ['bell','chime','gong']
	p.select_row('bell')!
	if _ := p.open_row('gong') { assert false }
	s.access = PageWorkspaceRead{ ...place_full, rows: [place_item('chime'),place_item('gong')] }
	assert p.view()!.selected_row == ''
	moved := p.open_row('gong')!
	assert moved.kind == 'push' && moved.path.contains('/t/gong/settings')
	p.fold('lab.bell')!
	if _ := p.open_row('gong') { assert false }
	s.access = PageWorkspaceRead{ ...place_full, rows: [place_item('gong'),place_item('gong')] }
	if _ := p.view() { assert false }
	s.access = PageWorkspaceRead{ ...place_full, parent: 'alien' }
	if _ := p.view() { assert false }
	s.access = PageWorkspaceRead{ ...place_full, present: false }
	if _ := p.view() { assert false }
	println('PASS role and parent changes, unlisted apps, inactive pages, live folds, disappearing rows, one-step routes and malformed rows')
}

fn test_place_pending_edits_and_parent_return() ! {
	r,h := place_sites()!
	defer {
		h.close() or {}
		r.close() or {}
	}
	mut s := &PlaceFixture{}
	p := s.bind(h)!
	req := PageWorkspaceEdit{ action: 'opener', value: 'app lab.list' }
	answer := p.apply(req, fn [p] (_ PageWorkspaceChange, _ PageSheetSignal) ! {
		assert p.apply(PageWorkspaceEdit{ action: 'opener', value: 'view lab.board' }, place_success)!.step == 'saved'
		return error('private stale failure')
	})!
	assert answer.step == 'dropped'
	hide := PageWorkspaceEdit{ action: 'hide', id: 'file' }
	above := PageManagedRow{ ...place_item('file'), origin: 'pi', source: 'Global' }
	s.access = PageWorkspaceRead{ ...place_full, rows: [above] }
	p.select_row('file')!
	s.access = PageWorkspaceRead{ ...s.access, locks_ready: false }
	if _ := p.apply(hide, place_no_write) { assert false }
	s.access = PageWorkspaceRead{ ...place_full, rows: [PageManagedRow{ ...above, locked: true }] }
	if _ := p.apply(hide, place_no_write) { assert false }
	s.access = PageWorkspaceRead{ ...place_full, rows: [above] }
	assert p.apply(hide, fn [p,hide,mut s] (_ PageWorkspaceChange, _ PageSheetSignal) ! {
		s.writes++
		if _ := p.apply(hide,place_no_write) { assert false }
	})!.step == 'saved'
	assert s.writes == 1 && p.view()!.selected_row == ''
	q := p.ask_delete(true)!
	s.access = PageWorkspaceRead{ ...place_full, parent_move: false }
	if _ := q.confirm(place_no_write) { assert false }
	s.access = place_full
	if _ := q.confirm(place_no_write) { assert false }
	back := p.ask_delete(false)!
	assert back.confirm(fn [back,mut s] (_ PageWorkspaceChange, signal PageSheetSignal) ! {
		signal.on_abort(fn [mut s] () { s.aborts++ })!
		assert back.dismiss('escape')!.step == 'ignored'
		assert back.dismiss('back')!.step == 'aborted'
		assert signal.aborted()
	})!.step == 'dropped'
	assert s.aborts == 1 && p.view()!.menu.delete
	retry := s.bind(h)!.ask_delete(false)!
	assert retry.confirm(fn (_ PageWorkspaceChange, _ PageSheetSignal) ! {
		return error('internal cause')
	})!.step == 'retry'
	assert retry.view()!.failed
	s.grant_parent = false
	assert retry.confirm(place_success)! == PageSheetResult{ step: 'dropped' }
	s.grant_parent = true
	a := s.bind(h)!
	archive := PageWorkspaceEdit{ action: 'archive' }
	exit := a.apply(archive, fn [a,h,archive,mut s] (change PageWorkspaceChange, signal PageSheetSignal) ! {
		s.writes++
		assert change.parent == 'pi'
		if _ := a.apply(archive,place_no_write) { assert false }
		if _ := a.ask_delete(true) { assert false }
		h.tab(place_test_target, '', [])!
		assert !signal.aborted()
	})!
	assert exit.step == 'dropped' && s.writes == 2
	println('PASS superseded opener, pending Hide and Archive, lock loading, demotion, Back cancellation, retry, parent refusal and held parent after departure')
}

fn test_place_timings() ! {
	if os.getenv('HASHISH_PLACE_BENCH') != '1' { return }
	r,h := place_sites()!
	defer {
		h.close() or {}
		r.close() or {}
	}
	mut rows := []PageManagedRow{}
	for i in 0 .. 100 { rows << place_item('bell-' + (100-i).str()) }
	mut s := &PlaceFixture{ access: PageWorkspaceRead{ ...place_full, rows: rows } }
	p := s.bind(h)!
	for i in 0 .. 110 {
		mut timer := time.new_stopwatch()
		folded := p.view()!
		t1 := timer.elapsed().nanoseconds()
		p.fold('lab.bell')!
		timer.restart()
		opened := p.view()!
		t2 := timer.elapsed().nanoseconds()
		assert folded.list.groups[0].folded && opened.list.groups[0].rows.len == 100
		p.fold('lab.bell')!
		if i >= 10 { println('TIMING ' + t1.str() + ' ' + t2.str()) }
	}
}
