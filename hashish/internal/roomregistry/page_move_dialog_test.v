module roomregistry

import json2
import time

struct DialogFrame {
	action  string
	id      string
	rows    []string
	confirm bool
	options []string
	closed  bool
	error   string
	lost    string
}

struct DialogTrace {
	workspace bool
	phone     bool
	from      string
	id        string
	option    string
	levels    []PageMoveLevel
	steps     []DialogFrame
}

struct DialogCorpus {
	revision  string
	callbacks []string
	traces    []DialogTrace
}

fn pinned_dialogs() ![]DialogTrace {
	data := $embed_file('@VMODROOT/hashish/internal/roomregistry/testdata/pi-move-dialog.json').to_string()
	pi := json2.decode[DialogCorpus](data)!
	assert pi.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert pi.callbacks.len == 8 && pi.traces.len == 11
	return pi.traces
}

@[heap]
struct DialogLab {
	trace DialogTrace
mut:
	items    []string
	needs    string
	registry i64
	state    string = 'ready'
	writes   []string
	offers   []string
	ran      []string
	fail     string
	stopped  int
	dirty    bool
	denied   bool
	on_read  ?fn (PageSheetSignal) !
	on_write ?fn (PageSheetSignal) !
}

fn (mut lab DialogLab) offer(key string, kind string) PageMoveOption {
	return PageMoveOption{
		kinds: [kind]
		offer: fn [mut lab, key] (q PageMoveRequest, signal PageSheetSignal) !PageMoveOffer {
			assert !signal.aborted()
			lab.offers << key + '/' + q.to
			return PageMoveOffer{
				key:        key
				label:      'Option ' + key
				by_default: true
				run:        fn [mut lab, key] (move PageMoveRequest, token PageSheetSignal) ! {
					assert !token.aborted()
					lab.ran << key + '/' + move.to
					if lab.fail == key { return error('step failed') }
				}
			}
		}
	}
}

fn (mut lab DialogLab) start(options []PageMoveOption) !(Registry, PageHost, PageMoveDialog) {
	tr := lab.trace
	r := open('sha256:' + 'a'.repeat(64), 'operations', '00000000-0000-0000-0000-000000000006',
		.page_apps, fn (_ Check) Grant {
			return Grant{true, true, true, 1, time.now().unix_milli() + 60000}
		})!
	h := r.page_host(fn [tr] (_ PageTarget) PageRead {
		mut rows := [PageRow{ workspace: tr.from }]
		if tr.workspace { rows << PageRow{ workspace: tr.id } }
		return PageRead{ state: 'ready', version: 1, rows: rows, views: PageViews{ own: [PageView{ id: 'lab.view', nests: true }] } }
	})!
	t := if tr.workspace {
		PageTarget{'workspace', tr.id, ''}
	} else {
		PageTarget{'thing', tr.from, tr.id}
	}
	cmd := h.links(h.tab(t, '', [])!)!.commands('https://test.example', fn (_ PageSubject) PageCommandGrant {
		return PageCommandGrant{ visible: true, share: true, generation: 1, expires_ms: time.now().unix_milli() + 60000 }
	})!
	driver := PageMoveDriver{
		kind:    'test.area'
		level:   fn [tr] (q PageMoveRequest, id string) !PageMoveLevel {
			assert q.from == tr.from && q.to == ''
			for l in tr.levels { if l.id == id { return l } }
			return error('invisible')
		}
		read:    fn [mut lab] (_ PageMoveRequest, signal PageSheetSignal) !PageMoveRead {
			if read := lab.on_read {
				lab.on_read = none
				read(signal)!
			}
			return PageMoveRead{
				state:    lab.state
				registry: lab.registry
				needs:    lab.needs
				impact:   PageMoveImpact{ items: lab.items.clone() }
			}
		}
		write:   fn [mut lab] (q PageMoveRequest, signal PageSheetSignal) ! {
			assert !signal.aborted() && q.to != '' && q.to != q.from
			lab.writes << q.to
			if write := lab.on_write {
				lab.on_write = none
				write(signal)!
			}
		}
		options: options
		watch:   fn [mut lab] (_ PageMoveRequest) !PageMoveEvents {
			return PageMoveEvents{
				changed: fn [mut lab] () bool {
					dirty := lab.dirty
					lab.dirty = false
					return dirty
				}
				close:   fn [mut lab] () { lab.stopped++ }
			}
		}
	}
	if tr.workspace {
		page := cmd.workspace(PageListOptions{}, fn [mut lab] (_ PageSubject) !PageWorkspaceRead {
			return PageWorkspaceRead{ present: true, parent: lab.trace.from, parent_move: !lab.denied, name: 'W' }
		})!
		return r, h, page.move_dialog(tr.phone, driver)!
	}
	sheets := cmd.sheets(fn (_ PageSubject) PageSettingsAccess {
		return PageSettingsAccess{ here: true, admitted: true, places: true, move: true, face_move: true, request_move: true }
	})!
	return r, h, sheets.move_dialog(tr.phone, driver)!
}

fn compare_dialog_frame(d PageMoveDialog, step DialogFrame, phone bool) ! {
	if step.closed {
		if _ := d.view() {
			assert false
		}
		return
	}
	v := d.view()!
	assert v.form == if phone { 'drawer' } else { 'modal' }
	assert v.confirm == step.confirm
	mut rows := []string{}
	for row in v.rows {
		id := if row.action == 'up' { '' } else { row.id }
		mode := if row.disabled { 'off' } else { 'on' }
		current := if row.current { 'yes' } else { 'no' }
		rows << [row.action, id, mode, current].join('|')
	}
	assert rows == step.rows
	mut checks := []string{}
	for check in v.options {
		checks << check.key + if check.checked { '+' } else { '-' }
	}
	assert checks == step.options
	assert (v.needs == 'admin') == (step.error == 'Admin')
	lost := if v.impact.items.len == 0 {
		''
	} else {
		'Stops coming here: ' + v.impact.items.join(', ')
	}
	assert lost == step.lost
	if step.error == 'Follow-up failed' {
		assert v.state == 'partial' && v.failed_option == 'check'
		if _ := d.confirm() {
			assert false
		}
	}
}

fn replay_dialog(i int, tr DialogTrace) ! {
	mut lab := &DialogLab{ trace: tr }
	// Inputs from the stand-in service and world fixtures, independent of the expected frames.
	if i in [0, 3, 6] { lab.items = ['Notes of A'] }
	if !tr.workspace { lab.needs = 'admin' }
	if tr.option == 'fail' { lab.fail = 'check' }
	key := if tr.option == 'on' { 'probeStep' } else { 'check' }
	mut options := []PageMoveOption{}
	if tr.option != '' { options << lab.offer(key, 'test.area') }
	r, h, d := lab.start(options)!
	defer {
		h.close() or {}
		r.close() or {}
	}
	for step in tr.steps {
		match step.action {
			'open' {}
			'up' { d.up()! }
			'enter' { d.enter(step.id)! }
			'choose' { d.choose(step.id)! }
			'toggle' { d.check(0, false)! }
			'changed' { lab.items = ['Plan'] }
			'granted' { lab.needs = '' }
			'confirm' {
				out := d.confirm()!
				assert out.step == if step.closed { 'moved' } else { 'partial' }
			}
			'back' {
				assert d.dismiss('back')!.step == 'closed'
			}
			else { return error('unexpected action') }
		}
		compare_dialog_frame(d, step, tr.phone)!
	}
	assert lab.writes.len == tr.steps.filter(it.action == 'confirm').len
	if tr.option != '' {
		assert lab.ran == [key + '/b']
		assert lab.offers.len == if tr.option == 'refresh' { 2 } else { 1 }
	}
	if !tr.steps.last().closed { d.dismiss('escape')! }
	assert lab.stopped == 1
}

fn test_pinned_move_dialogs() ! {
	mut frames := 0
	for i, tr in pinned_dialogs()! {
		replay_dialog(i, tr)!
		frames += tr.steps.len
	}
	assert frames == 49
	println('PASS 11 pinned Move dialog traces, 49 states, exact row and option order, loss, role and submit rules')
}

fn (mut lab DialogLab) selected() !(Registry, PageHost, PageMoveDialog) {
	options := [lab.offer('unrelated', 'test.other'), lab.offer('first', 'test.area'),
		lab.offer('skip', 'test.area'), lab.offer('second', 'test.area'),
		lab.offer('last', 'test.area')]
	r, h, d := lab.start(options)!
	d.up()!
	d.enter('b')!
	d.choose('b')!
	return r, h, d
}

fn test_move_dialog_supersession_and_retirement() ! {
	mut lab := &DialogLab{ trace: pinned_dialogs()!.last() }
	r, h, d := lab.selected()!
	defer {
		h.close() or {}
		r.close() or {}
	}
	lab.on_read = fn [d] (signal PageSheetSignal) ! {
		d.up()!
		d.choose('pi')!
		d.enter('b')!
		d.choose('b')!
		assert signal.aborted()
	}
	if _ := d.view() {
		assert false
	}
	assert lab.offers.len == 0 && lab.writes.len == 0
	if _ := d.confirm() {
		assert false
	}
	assert d.view()!.confirm
	d.check(0, false)!
	d.choose('b')!
	assert !d.view()!.options[0].checked && lab.offers.len == 4
	lab.registry++
	assert d.confirm()!.step == 'review'
	if _ := d.confirm() {
		assert false
	}
	assert d.view()!.options[0].checked && lab.offers.len == 8
	lab.on_read = fn [d] (signal PageSheetSignal) ! {
		d.sheet.host.cmd.close()
		assert signal.aborted()
	}
	if _ := d.view() {
		assert false
	}
	assert lab.stopped == 1 && lab.writes.len == 0
	println('PASS obsolete reply after returning to B, registry refresh and reader cancellation on retirement')
}

fn test_move_dialog_retry_and_options() ! {
	mut lab := &DialogLab{ trace: pinned_dialogs()!.last(), fail: 'second' }
	r, h, d := lab.selected()!
	defer {
		h.close() or {}
		r.close() or {}
	}
	for state in ['loading', 'failed', 'unavailable'] {
		lab.state = state
		view := d.view()!
		assert view.state == state && !view.confirm && view.options.len == 0
		if _ := d.confirm() {
			assert false
		}
	}
	lab.state = 'ready'
	assert d.view()!.confirm && lab.offers == ['first/b', 'skip/b', 'second/b', 'last/b']
	d.check(1, false)!
	lab.on_write = fn [d] (_ PageSheetSignal) ! {
		assert d.view()!.state == 'pending'
		if _ := d.confirm() {
			assert false
		}
		if _ := d.up() {
			assert false
		}
		return error('before commit')
	}
	assert d.confirm()!.step == 'retry' && lab.ran.len == 0
	view := d.view()!
	assert view.state == 'retry' && view.confirm && !view.options[1].checked
	reply := d.confirm()!
	assert reply.step == 'partial' && reply.failed_option == 'second'
	assert lab.ran == ['first/b', 'second/b']
	assert !d.view()!.confirm
	if _ := d.confirm() {
		assert false
	}
	assert lab.writes == ['b', 'b']
	d.dismiss('escape')!
	assert lab.stopped == 1
	println('PASS unavailable previews, duplicate prevention, pre-commit retry and stop on the first failed action')
}

fn test_move_dialog_back_and_revocation() ! {
	for pending in [true, false] {
		mut lab := &DialogLab{ trace: pinned_dialogs()!.last() }
		r, h, d := lab.selected()!
		defer {
			h.close() or {}
			r.close() or {}
		}
		assert d.resize(true)! && d.view()!.form == 'drawer'
		if pending {
			lab.on_write = fn [d] (signal PageSheetSignal) ! {
				assert d.dismiss('back')!.step == 'aborted'
				assert signal.aborted()
			}
			assert d.confirm()!.step == 'dropped' && lab.writes.len == 1
		} else {
			lab.denied = true
			if _ := d.confirm() {
				assert false
			}
			assert lab.writes.len == 0
		}
		assert lab.stopped == 1 && lab.ran.len == 0
	}
	println('PASS phone Back during a write and parent permission loss before confirmation')
}
