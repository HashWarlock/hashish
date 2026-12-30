module roomregistry

import json2
import os
import time

struct SheetPath {
	before string
	after  string
}

struct SheetDismissal {
	reason  string
	editing bool
	pending bool
	step    string
}

struct SheetChoice {
	access PageSettingsAccess
	share  bool
	menu   PageSettingsMenu
}

struct SheetTitle {
	value   string
	fail    bool
	enter   bool
	sent    string
	editing bool
}

struct SheetForm {
	phone bool
	shown string
	mode  string
}

struct SheetFocus {
	attached  bool
	elsewhere bool
	restore   bool
}

struct SheetExamples {
	revision string
	checks   []string
	paths    []SheetPath
	events   []SheetDismissal
	menus    []SheetChoice
	titles   []SheetTitle
	forms    []SheetForm
	focus    []SheetFocus
}

const sheet_target = PageTarget{'thing', 'pi', 'radius'}
const full_sheet_access = PageSettingsAccess{
	here: true
	places: true
	admitted: true
	move: true
	rename: true
	own_title: true
	face_move: true
	face_delete: true
	request_move: true
	request_delete: true
	request_opener: true
	has_choices: true
}

@[heap]
struct SheetFixture {
mut:
	access PageSettingsAccess = full_sheet_access
	share bool = true
	parent bool = true
	version i64 = 1
	sent []string
	aborts int
}

fn (s &SheetFixture) grant(q PageSubject) PageCommandGrant {
	return PageCommandGrant{q.target == sheet_target || (q.target.kind == 'workspace' && s.parent),
		s.share, s.version, time.now().unix_milli() + 60000, 'ready', ''}
}

fn (s &SheetFixture) rights(q PageSubject) PageSettingsAccess {
	assert q.target == sheet_target
	return s.access
}

fn sheet_host() !(Registry, PageHost) {
	r := open('sha256:' + 'a'.repeat(64), 'operations', '00000000-0000-0000-0000-000000000005',
		.page_apps, fn (_ Check) Grant {
		return Grant{true, true, true, 1, time.now().unix_milli() + 60000}
	})!
	r.register(Owner{ plugin: 'roam-home-probe' }, [
		Item{ key: 'roam-home-probe.home', reference: 'home' },
		Item{ key: 'roam-home-probe.own', reference: 'own', app: AppOptions{ settings: true, piece: ['~settings'] } },
	])!
	return r, r.page_host(fn (t PageTarget) PageRead {
		return PageRead{
			state: 'ready'
			version: 1
			rows: [PageRow{ workspace: 'pi' }]
			views: PageViews{ own: [PageView{ id: 'lab.view', nests: true }] }
		}
	})!
}

fn (s &SheetFixture) bind(h PageHost) !PageSheets {
	frame := h.tab(sheet_target, '', [])!
	return h.links(frame)!.commands('https://pi.test', s.grant)!.sheets(s.rights)!
}

fn test_pinned_settings_and_scopes() ! {
	data := $embed_file('@VMODROOT/hashish/internal/roomregistry/testdata/pi-page-sheets.json').to_string()
	pi := json2.decode[SheetExamples](data)!
	assert pi.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708' && pi.checks.len == 28
	assert pi.menus.len == 64 && pi.titles.len == 8 && pi.paths.len == 3
	assert pi.forms.len == 6 && pi.focus.len == 4 && pi.events.len == 19
	r, h := sheet_host()!
	defer {
		h.close() or {}
		r.close() or {}
	}
	for row in pi.paths {
		frame := h.page(row.before, '', false)!
		links := h.links(frame)!
		move := links.move(sheet_target, PageDestination{ kind: 'settings' }, PageOptions{})!
		first := h.page(move.path, '', false)!
		address := if first.display.kind == 'replace' { h.correction(first, move.path)! } else { move.path }
		assert address == row.after, row.before
	}
	mut s := &SheetFixture{}
	host := s.bind(h)!
	for row in pi.menus {
		s.access = row.access
		s.share = row.share
		assert host.settings()! == row.menu
	}
	s.access = full_sheet_access
	s.share = true
	for row in pi.events {
		p := host.show(PageSheetOptions{ kind: if row.editing { 'row' } else { 'confirm' } })!
		if row.editing { p.rename()! }
		if row.pending {
			reply := p.confirm(fn [p, row] (_ PageSheetChange, signal PageSheetSignal) ! {
				assert p.view()!.pending
				assert p.dismiss(row.reason)!.step == row.step
				assert signal.aborted() == (row.step == 'aborted')
			})!
			assert reply.step == if row.step == 'aborted' { 'dropped' } else { 'closed' }
		} else {
			assert p.dismiss(row.reason)!.step == row.step
		}
		if p.active() { assert p.dismiss('escape')!.step == 'closed' }
	}
	for row in pi.titles {
		s.sent.clear()
		p := host.show(PageSheetOptions{ kind: 'row', name: 'Plan' })!
		p.rename()!
		p.type_name(row.value)!
		reply := p.blur(fn [mut s, row] (change PageSheetChange, _ PageSheetSignal) ! {
			assert change.action == 'rename' && change.subject.target == sheet_target
			s.sent << change.name
			if row.fail { return error('private service failure') }
		})!
		assert s.sent == if row.sent == '' { []string{} } else { [row.sent] }
		assert reply.step == if row.fail { 'retry' } else if row.sent == '' { 'unchanged' } else { 'saved' }
		assert p.view()!.editing == row.editing && p.view()!.failed == row.fail
		if row.fail {
			assert p.view()!.draft == row.value
			assert p.blur(sheet_ok)!.step == 'saved'
		}
		p.dismiss('cancel')!
	}
	for start in [0, 3] {
		p := host.show(PageSheetOptions{ kind: 'picker', phone: pi.forms[start].phone })!
		for i in start .. start + 3 {
			row := pi.forms[i]
			if i != start && p.active() { assert p.resize(row.phone)! == (row.shown != '') }
			shown := if p.active() { p.view()!.form } else { '' }
			assert shown == row.shown && shown == row.mode
		}
		p.dismiss('back')!
	}
	for row in pi.focus {
		assert host.return_focus(row.attached, false, row.elsewhere) == row.restore
		assert !host.return_focus(row.attached, true, row.elsewhere)
	}
	println('PASS 28 Pi callbacks, 64 Settings menus, 3 Settings routes, 8 title edits, 6 picker changes, 19 dismissals and 4 focus checks')
}

fn sheet_ok(_ PageSheetChange, _ PageSheetSignal) ! {}

fn test_sheet_stack_refusals_and_cancellation() ! {
	r, h := sheet_host()!
	defer {
		h.close() or {}
		r.close() or {}
	}
	mut s := &SheetFixture{}
	host := s.bind(h)!
	if _ := host.cmd.sheets(s.rights) { assert false }
	if _ := host.show(PageSheetOptions{ kind: 'fake' }) { assert false }
	if _ := host.show(PageSheetOptions{ kind: 'confirm', rename_only: true }) { assert false }
	editor := host.show(PageSheetOptions{ kind: 'row', name: 'Board', rename_only: true })!
	assert editor.view()!.draft == 'Board'
	editor.type_name('😀'.repeat(100))!
	for invalid in ['😀'.repeat(101), 'a\x00b', '\xff'] {
		if _ := editor.type_name(invalid) { assert false }
	}
	q := host.show(PageSheetOptions{ kind: 'confirm', phone: true })!
	assert q.view()!.form == 'drawer'
	assert !editor.active() && editor.dismiss('escape')!.step == 'ignored'
	if _ := editor.blur(sheet_ok) { assert false }
	if _ := editor.view() { assert false }
	assert q.confirm(fn [q, host, mut s] (_ PageSheetChange, signal PageSheetSignal) ! {
		if _ := q.confirm(sheet_ok) { assert false }
		if _ := host.show(PageSheetOptions{}) { assert false }
		assert q.dismiss('cancel')!.step == 'ignored'
		assert q.dismiss('back')!.step == 'aborted'
		signal.on_abort(fn [mut s] () { s.aborts++ })!
		if _ := signal.on_abort(fn () {}) { assert false }
		assert signal.aborted()
	})!.step == 'dropped'
	assert s.aborts == 1 && editor.active()
	assert editor.blur(sheet_ok)!.step == 'closed'
	p := host.show(PageSheetOptions{ kind: 'row', rename_only: true })!
	s.access = PageSettingsAccess{}
	if _ := p.view() { assert false }
	s.access = full_sheet_access
	assert !p.active()
	d := host.show(PageSheetOptions{ kind: 'delete' })!
	assert d.confirm(fn [mut s] (_ PageSheetChange, _ PageSheetSignal) ! {
		s.parent = false
	})! == PageSheetResult{ step: 'dropped' }
	s.parent = true
	del := host.show(PageSheetOptions{ kind: 'delete' })!
	assert del.confirm(fn [mut s, h] (_ PageSheetChange, signal PageSheetSignal) ! {
		signal.on_abort(fn [mut s] () { s.aborts++ })!
		h.tab(sheet_target, '', [])!
		assert signal.aborted()
	})! == PageSheetResult{ step: 'dropped' }
	assert s.aborts == 2 && !del.active() && !host.return_focus(true, false, false)
	fresh := s.bind(h)!
	item := fresh.show(PageSheetOptions{ kind: 'row', name: 'Plan', rename_only: true })!
	item.type_name('Draft')!
	assert item.blur(fn [mut s] (_ PageSheetChange, signal PageSheetSignal) ! {
		signal.on_abort(fn [mut s] () { s.aborts++ })!
		s.version++
	})!.step == 'dropped'
	assert s.aborts == 3 && !item.active()
	println('PASS topmost scope, UTF-16 limits, permission changes, duplicate presses, early and late cancellation, replaced frame and parent denial')
}

fn test_sheet_cost() ! {
	if os.getenv('HASHISH_SHEET_BENCH') != '1' { return }
	r, h := sheet_host()!
	defer {
		h.close() or {}
		r.close() or {}
	}
	s := &SheetFixture{}
	host := s.bind(h)!
	for i in 0 .. 110 {
		mut timer := time.new_stopwatch()
		menu := host.settings()!
		t1 := timer.elapsed().nanoseconds()
		timer.restart()
		row := host.show(PageSheetOptions{ kind: 'row', name: 'Plan' })!
		row.rename()!
		row.type_name('New title')!
		one := row.dismiss('escape')!
		two := row.dismiss('escape')!
		t2 := timer.elapsed().nanoseconds()
		assert menu.rename && menu.delete && one.step == 'cancelled' && two.step == 'closed'
		if i >= 10 { println('TIMING ' + t1.str() + ' ' + t2.str()) }
	}
}
