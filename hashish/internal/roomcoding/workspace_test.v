module roomcoding

import hashish.internal.chord
import hashish.internal.model
import hashish.internal.roomenv
import json2
import os
import rand
import time

struct Site {
	base string
mut:
	member             bool   = true
	live               bool   = true
	edit               bool   = true
	make               bool   = true
	admin              bool   = true
	share              bool   = true
	work               bool   = true
	machine            string = 'this-device'
	generation         i64    = 7
	machine_generation i64    = 3
	expires            i64    = 4102444800000
	deny               string
	target             string
	revoking           bool
	area_edits         int
	decline_area_edit  int
	spy                []string
	seen               []Address
	next               []json2.Any
}

fn setup() !Site {
	base := os.join_path(os.temp_dir(), 'coding-' + rand.uuid_v4())
	os.mkdir(base, mode: 0o700)!
	for path in ['p3', 'next'] {
		dir := os.join_path(base, 'work', path)
		os.mkdir_all(dir)!
		os.write_file(os.join_path(dir, 'readme.txt'), 'project ' + path)!
	}
	return Site{ base: os.real_path(base) }
}

fn (mut site Site) host() Host {
	return Host{
		selection: roomenv.Selection{
			root:      os.join_path(site.base, 'work')
			machine:   site.machine
			product:   'billing'
			room:      '00000000-0000-0000-0000-000000000007'
			principal: 'sha256:' + 'a'.repeat(64)
		}
		models:    ['local', 'review']
		version:   1
		inherited: Defaults{ model: 'review', shared: true, opens_with: 'pi.transcript.session' }
		authorize: fn [mut site] (q Check) Grant {
			if q.action == 'edit_area' {
				site.area_edits++
				if site.area_edits == site.decline_area_edit { return Grant{} }
			}
			return Grant{
				member:     site.member && q.product == 'billing' && q.address.project == 'ledger'
				live:       site.live
				approved:   q.action != site.deny && (site.target == '' || site.target != q.target)
				edit:       site.edit
				admin:      site.admin
				make:       site.make
				share:      site.share
				generation: site.generation
				expires_ms: site.expires
			}
		}
		machine:   fn [mut site] (q roomenv.Request) roomenv.Grant {
			return roomenv.Grant{
				member:     site.member
				live:       site.live
				machine:    q.machine == site.machine
				work:       site.work
				approved:   q.folder in ['p3', 'next'] && q.action in ['select', 'describe', 'resolve',
					'read']
				generation: site.machine_generation
				expires_ms: site.expires
			}
		}
		generate:  fn [mut site] (a Address, input json2.Any) !json2.Any {
			site.seen << a
			site.spy << model.encode(input)
			if site.revoking { site.member = false }
			if site.next.len == 0 { return error('sensitive provider failure') }
			return site.next.pop_left()
		}
	}
}

fn (mut site Site) create() !Workspace {
	return open(site.base, 'ledger', site.host(), Create{ name: 'Ledger', folder: 'p3/.' })!
}

fn (mut site Site) reopen() !Workspace {
	return open(site.base, 'ledger', site.host(), none)!
}

fn first() Start {
	return Start{ project: 'ledger', revision: 1, prompt: 'Check the totals.' }
}

fn with_files() Start {
	return Start{ ...first(), files: [attachment('keep.txt', 'invoice 37'.bytes())] }
}

fn done(text string) json2.Any {
	return {
		'answer': json2.Any(text)
	}
}

fn call(name string, path string) json2.Any {
	return {
		'calls': json2.Any([json2.Any({
			'id':        json2.Any('inspect')
			'name':      name
			'arguments': {
				'path': json2.Any(path)
			}
		})])
	}
}

fn test_project_inherits_defaults_changes_only_future_sessions_and_recovers() ! {
	mut site := setup()!
	defer { os.rmdir_all(site.base) or {} }
	p := site.create()!
	assert p.project()! == Project{'Ledger', false, Defaults{'p3', 'review', true, 'pi.transcript.session'}, 1}
	if _ := site.reopen() {
		assert false
	}
	before := p.start('before', first())!
	assert before.address.defaults == p.project()!.defaults
	assert before.phase == 'model' && before.placed
	changed := Defaults{ ...p.project()!.defaults, folder: 'p3/../next', model: 'local' }
	after := p.edit('change', 1, changed)!
	assert after.revision == 2 && after.defaults.folder == 'next'
	assert p.edit('change', 1, changed)! == after
	if _ := p.start('stale', first()) {
		assert false
	}
	if _ := p.edit('stale', 1, changed) {
		assert false
	}
	assert p.start('before', first())! == before
	second := p.start('after', Start{ ...first(), revision: 2, restricted: true })!
	assert !second.address.defaults.shared
	assert second.address.defaults.folder == 'next'
	assert second.address.defaults.model == 'local'
	site.next = [call('read', 'readme.txt'), call('read', 'readme.txt')]
	assert p.step('before')!.phase == 'tools'
	assert p.step('after')!.phase == 'tools'
	assert site.seen == [before.address, second.address]
	p.close()
	q := site.reopen()!
	defer { q.close() }
	assert q.project()! == after
	assert site.spy.len == 2
	site.next = [done('p3 checked'), done('next checked')]
	for id in ['before', 'after'] {
		assert q.step(id)!.phase == 'model'
		assert q.step(id)!.phase == 'idle'
		assert !site.spy.last().contains(site.base)
	}
	assert site.spy[2].contains('project p3') && !site.spy[2].contains('project next')
	assert site.spy[3].contains('project next') && !site.spy[3].contains('project p3')
	assert q.answer('before', 'before')! == 'p3 checked'
	assert q.answer('after', 'after')! == 'next checked'
	if _ := q.answer('after', 'before') {
		assert false
	}
}

fn test_held_first_send_survives_closing_and_follow_up_cannot_overtake() ! {
	mut site := setup()!
	defer { os.rmdir_all(site.base) or {} }
	p := site.create()!
	start := p.start('main', with_files())!
	assert start.phase == 'uploading' && start.first == first().prompt && !start.placed
	assert p.send('later', 'main', 'and this too')!.waiting == 1
	if _ := p.step('main') {
		assert false
	}
	assert site.spy.len == 0
	p.close()
	q := site.reopen()!
	assert q.view('main')!.waiting == 1
	data := 'invoice 37'.bytes()
	assert q.upload('put', 'main', 'keep.txt', data)!.phase == 'model'
	assert q.upload('put', 'main', 'keep.txt', data)!.count == 2
	assert q.start('main', with_files())!.waiting == 0
	assert q.file('main', 'keep.txt')! == data
	q.close()
	r := site.reopen()!
	defer { r.close() }
	site.next = [call('read_upload', 'keep.txt'), done('first reply'), done('second reply')]
	assert r.step('main')!.phase == 'tools'
	assert site.spy[0].contains('keep.txt') && !site.spy[0].contains('invoice 37')
	assert site.spy[0].contains(first().prompt) && !site.spy[0].contains('and this too')
	assert r.step('main')!.phase == 'model'
	assert r.step('main')!.phase == 'model'
	assert site.spy[1].contains('invoice 37') && !site.spy[1].contains('and this too')
	assert r.step('main')!.phase == 'idle'
	assert site.spy[2].contains('and this too')
	site.deny = 'view'
	if _ := r.start('main', with_files()) {
		assert false
	}
	if _ := r.send('later', 'main', 'and this too') {
		assert false
	}
	if _ := r.send('third', 'main', 'New request') {
		assert false
	}
	if _ := r.file('main', 'keep.txt') {
		assert false
	}
	if _ := r.answer('main', 'main') {
		assert false
	}
	site.deny = ''
	assert r.answer('main', 'main')! == 'first reply'
	assert r.answer('main', 'later')! == 'second reply'
	if _ := r.send('later', 'main', 'changed') {
		assert false
	}
	if _ := r.start('main', first()) {
		assert false
	}
	assert r.send('later', 'main', 'and this too')!.count == 2
}

fn test_failed_upload_keeps_draft_retry_in_same_session_once() ! {
	mut site := setup()!
	defer { os.rmdir_all(site.base) or {} }
	p := site.create()!
	p.start('main', with_files())!
	failed := p.upload_failed('failed', 'main', 'keep.txt')!
	assert failed.phase == 'draft' && failed.first == first().prompt
	assert failed.files[0].status == 'failed'
	if _ := p.resume('go', 'main') {
		assert false
	}
	if _ := p.upload('put', 'main', 'keep.txt', 'invoice 38'.bytes()) {
		assert false
	}
	if _ := p.upload('put', 'main', 'other.txt', 'invoice 37'.bytes()) {
		assert false
	}
	p.close()
	q := site.reopen()!
	defer { q.close() }
	row := q.upload('put', 'main', 'keep.txt', 'invoice 37'.bytes())!
	assert row.phase == 'draft' && row.files[0].status == 'ready' && !row.placed
	if _ := q.step('main') {
		assert false
	}
	assert q.resume('go', 'main')!.phase == 'model'
	site.next = [done('sent')]
	assert q.step('main')!.phase == 'idle'
	if _ := q.upload_failed('late', 'main', 'keep.txt') {
		assert false
	}
	assert q.resume('go', 'main')!.phase == 'idle'
	assert q.start('main', with_files())!.count == 1
	assert q.owner.state.sessions.len == 1 && site.spy.len == 1
}

fn test_project_creation_rights_default_model_and_folder_boundaries() ! {
	mut site := setup()!
	defer { os.rmdir_all(site.base) or {} }
	site.edit = false
	if _ := site.create() {
		assert false
	}
	site.edit = true
	site.work = false
	if _ := site.create() {
		assert false
	}
	site.work = true
	site.admin = false
	if _ := open(site.base, 'ledger', site.host(), Create{ name: 'Ledger', folder: 'p3', private_project: true }) {
		assert false
	}
	for folder in ['../work/p3', 'p3/../../work/p3', '../.hashstack',
		os.join_path(site.base, 'work-other')] {
		if _ := open(site.base, 'ledger', site.host(), Create{ name: 'Ledger', folder: folder }) {
			assert false
		}
	}
	h := site.host()
	if _ := open(site.base, 'ledger', Host{ ...h, selection: roomenv.Selection{ ...h.selection, root: site.base } },
		Create{ name: 'Ledger', folder: 'p3' }) {
		assert false
	}
	if _ := open(site.base, 'ledger', h, Create{ name: 'Ledger', folder: 'p3', model: 'missing' }) {
		assert false
	}
	site.admin = true
	project := open(site.base, 'ledger', h, Create{
		name:            'Private'
		folder:          os.join_path(h.selection.root, 'p3')
		private_project: true
		model:           'local'
	})!
	defer { project.close() }
	assert project.project()!.private_project
	site.make = false
	if _ := project.start('main', first()) {
		assert false
	}
	site.make = true
	if _ := project.start('main', Start{ ...first(), project: 'another' }) {
		assert false
	}
	if _ := project.start('main', Start{ ...first(), model: 'unknown' }) {
		assert false
	}
	if _ := project.start('main', Start{ ...first(), folder: '../outside' }) {
		assert false
	}
	site.target = 'local'
	if _ := project.start('main', first()) {
		assert false
	}
	site.target = ''
	row := project.start('main', Start{ ...first(), folder: 'next' })!
	assert !row.address.defaults.shared && row.address.defaults.folder == 'next'
	assert row.address.defaults.model == 'local'
	assert project.owner.state.revision == 2
}

fn test_creation_and_file_approval_never_grant_send() ! {
	mut site := setup()!
	defer { os.rmdir_all(site.base) or {} }
	p := site.create()!
	p.start('pending', with_files())!
	site.deny = 'send'
	assert p.start('bare', first())!.phase == 'draft'
	assert p.upload('put', 'pending', 'keep.txt', 'invoice 37'.bytes())!.phase == 'draft'
	if _ := p.resume('resend', 'pending') {
		assert false
	}
	if _ := p.step('bare') {
		assert false
	}
	assert site.spy.len == 0
	p.close()
	q := site.reopen()!
	defer { q.close() }
	site.deny = ''
	assert q.upload('put', 'pending', 'keep.txt', 'invoice 37'.bytes())!.phase == 'draft'
	assert q.start('bare', first())!.phase == 'draft'
	assert q.resume('resend', 'pending')!.placed
	assert q.resume('resend-bare', 'bare')!.placed
}

fn test_no_provider_keeps_the_request_available_for_retry() ! {
	mut site := setup()!
	defer { os.rmdir_all(site.base) or {} }
	h := Host{ ...site.host(), models: [], inherited: Defaults{} }
	p := open(site.base, 'ledger', h, Create{ name: 'Ledger', folder: 'p3' })!
	if _ := p.start('main', first()) {
		assert false
	} else {
		assert err.msg() == 'Choose a model to start'
	}
	assert p.owner.state.sessions.len == 0
	p.close()
	q := site.reopen()!
	defer { q.close() }
	assert q.start('main', first())!.address.defaults.model == 'local'
}

fn test_expired_changed_and_revoked_grants_close_delivery_and_history() ! {
	mut site := setup()!
	defer { os.rmdir_all(site.base) or {} }
	p := site.create()!
	site.share = false
	assert !p.start('main', first())!.address.defaults.shared
	site.next = [call('read', 'readme.txt'), done('private')]
	assert p.step('main')!.phase == 'tools'
	assert p.step('main')!.phase == 'model'
	site.deny = 'read'
	if _ := p.step('main') {
		assert false
	}
	if _ := p.view('main') {
		assert false
	}
	assert site.spy.len == 1
	site.deny = ''
	site.revoking = true
	if _ := p.step('main') {
		assert false
	}
	if _ := p.view('main') {
		assert false
	}
	site.member = true
	site.revoking = false
	assert p.view('main')!.phase == 'model'
	if _ := p.answer('main', 'main') {
		assert false
	}
	if _ := p.step('main') {
		assert false
	} else {
		assert !err.msg().contains('sensitive')
	}
	site.next = [done('permitted')]
	assert p.step('main')!.phase == 'idle'
	assert p.answer('main', 'main')! == 'permitted'
	site.generation++
	if _ := p.answer('main', 'main') {
		assert false
	}
	p.close()
	q := site.reopen()!
	defer { q.close() }
	site.machine_generation++
	if _ := q.answer('main', 'main') {
		assert false
	}
	site.machine_generation--
	site.live = false
	if _ := q.view('main') {
		assert false
	}
	site.live = true
	site.expires = time.now().unix_milli()
	if _ := q.view('main') {
		assert false
	}
	if _ := q.send('two', 'main', 'Again') {
		assert false
	}
}

fn test_invalid_calls_links_and_replaced_directories_fail_closed() ! {
	mut site := setup()!
	defer { os.rmdir_all(site.base) or {} }
	p := site.create()!
	p.start('s', first())!
	for bad in [call('execute', 'id'), call('read', '../secret'), call('read', '/tmp/no'),
		call('read_upload', 'unknown'), call('read', '.hashstack/state'), call('read', 'x\\relative')] {
		site.next = [bad]
		if _ := p.step('s') {
			assert false
		}
		assert p.view('s')!.phase == 'model'
	}
	work := os.join_path(site.base, 'work', 'p3')
	$if !windows {
		os.symlink('readme.txt', os.join_path(work, 'alias'))!
		site.next = [call('read', 'alias')]
		p.step('s')!
		if _ := p.step('s') {
			assert false
		}
	}
	p.close()
	os.rename(work, work + '-former')!
	os.mkdir(work)!
	q := site.reopen()!
	defer { q.close() }
	if _ := q.view('s') {
		assert false
	}
	if _ := q.start('other', first()) {
		assert false
	}
	assert q.edit('approve', 1, q.project()!.defaults)!.revision == 2
	assert q.start('other', Start{ ...first(), revision: 2 })!.placed
	if _ := q.step('s') {
		assert false
	}
}

fn test_mismatched_owner_replay_and_invalid_receipt() ! {
	mut site := setup()!
	defer { os.rmdir_all(site.base) or {} }
	p := site.create()!
	p.start('s', first())!
	key := p.owner.key
	p.close()
	h := site.host()
	if _ := open(site.base, 'ledger', Host{ ...h, version: 2 }, none) {
		assert false
	}
	if _ := open(site.base, 'ledger', Host{ ...h, selection: roomenv.Selection{ ...h.selection, principal: 'sha256:' + 'b'.repeat(64) } }, none) {
		assert false
	}
	if _ := site.create() {
		assert false
	}
	text := json2.encode(Event{ op: 'send', request: 'bad', session: 's', data: 'Forged' })
	chord.commit(site.base, scope, key, 2, '3', model.sha('different'), {
		'event': json2.Any(text)
	}, [])!
	if _ := site.reopen() {
		assert false
	}
	assert site.spy.len == 0
}

fn test_attachment_inputs_bound_queue_and_do_not_disclose_across_sessions() ! {
	mut site := setup()!
	defer { os.rmdir_all(site.base) or {} }
	p := site.create()!
	defer { p.close() }
	for name in ['../file', 'x/y', '', ':file', '.', 'x\\file'] {
		if _ := p.start('s', Start{ ...first(), files: [attachment(name, []u8{})] }) {
			assert false
		}
	}
	data := [u8(0), 255, 3]
	binary := attachment('data.bin', data)
	if _ := p.start('s', Start{ ...first(), files: [binary, binary] }) {
		assert false
	}
	p.start('s', Start{ ...first(), files: [binary, attachment('more', []u8{})] })!
	p.start('other', first())!
	for i in 0 .. 8 {
		p.send('later-' + i.str(), 's', 'Follow ' + i.str())!
	}
	if _ := p.send('extra', 's', 'Later') {
		assert false
	}
	assert !p.upload('first', 's', 'data.bin', data)!.placed
	if _ := p.file('other', 'data.bin') {
		assert false
	}
	site.deny = 'read_upload'
	if _ := p.file('s', 'data.bin') {
		assert false
	}
	if _ := p.upload('second', 's', 'more', []u8{}) {
		assert false
	}
	site.deny = ''
	done_view := p.upload('second', 's', 'more', []u8{})!
	assert done_view.placed && done_view.waiting == 0 && done_view.count == 9
	assert p.file('s', 'data.bin')! == data
	site.next = [call('read_upload', 'data.bin')]
	assert p.step('s')!.phase == 'tools'
	if _ := p.step('s') {
		assert false
	}
}

struct Reference {
	revision string
	statuses []string
	projects []RefProject
	sends    []RefSend
}

struct RefProject {
	custom          bool
	shared          bool
	hidden          bool
	picked          bool
	machine         string
	folder          string
	model           string
	private_project bool
	opens_with      string
}

struct RefSend {
	closed     bool
	restricted bool
	moved      bool
	selected   bool
	order      []string
}

struct LaunchEvents {
mut:
	order []string
}

fn test_pinned_project_and_start_composer_decisions() ! {
	data := $embed_file('testdata/pi-coding.json').to_string()
	ref := json2.decode[Reference](data)!
	assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	mut statuses := []string{}
	for workspace in ['ready', 'loading', 'unavailable', 'failed'] {
		for defaults in ['ready', 'loading', 'failed'] {
			for models in ['ready', 'loading', 'failed', 'unavailable'] {
				for mask in 0 .. 12 {
					statuses << Readiness{workspace, mask >= 6, mask % 6 >= 3, mask % 3 != 0, mask % 3 == 2, defaults, models}.state()
				}
			}
		}
	}
	assert statuses.len == 576 && statuses == ref.statuses
	assert ref.projects.len == 16 && ref.sends.len == 16
	for test in ref.projects {
		mut site := setup()!
		defer { os.rmdir_all(site.base) or {} }
		if test.custom { site.machine = 'builder' }
		h := site.host()
		host := Host{ ...h, inherited: Defaults{ ...h.inherited, shared: test.shared } }
		p := open(site.base, 'ledger', host, Create{
			name:            'Test'
			folder:          'p3/.'
			private_project: test.hidden
			model:           if test.picked { 'local' } else { '' }
		})!
		row := p.project()!
		assert p.owner.state.revision == 1
		assert row.defaults == Defaults{test.folder, test.model, test.shared, test.opens_with}
		assert row.private_project == test.private_project
		assert p.start('first', first())!.address.machine == test.machine
		p.close()
	}
	for test in ref.sends {
		mut site := setup()!
		defer { os.rmdir_all(site.base) or {} }
		h := site.host()
		host := if test.selected { h } else { Host{ ...h, models: [], inherited: Defaults{} } }
		p := open(site.base, 'ledger', host, Create{ name: 'Test', folder: 'p3' })!
		mut events := &LaunchEvents{}
		input := Start{
			...with_files()
			project:    if test.moved { 'moved' } else { 'ledger' }
			restricted: test.restricted
		}
		visible := fn [p, test, mut events] () bool {
			row := p.view('s') or { return false }
			events.order << 'made'
			if row.phase == 'uploading' && row.first == first().prompt { events.order << 'handed' }
			return !test.closed
		}
		show := fn [mut events] (id string) {
			assert id == 's'
			events.order << 'opened'
		}
		if row := p.launch('s', input, visible, show) {
			assert row.address.defaults.shared == !test.restricted
			assert p.launch('s', input, visible, show)! == row
			assert p.upload('put', 's', 'keep.txt', 'invoice 37'.bytes())!.placed
		} else {
			if err.msg() == 'Choose a model to start' { events.order << 'login' }
			events.order << 'kept'
			assert p.owner.state.sessions.len == 0
		}
		assert events.order == test.order
		p.close()
	}
}

fn launch_step(p Workspace, output chan string) {
	row := p.step('main') or {
		output <- 'refused'
		return
	}
	output <- row.phase
}

fn test_waiting_model_allows_followup_and_drops_late_reply_on_shutdown() ! {
	mut site := setup()!
	defer { os.rmdir_all(site.base) or {} }
	arrived := chan int{cap: 1}
	release := chan int{cap: 1}
	output := chan string{cap: 1}
	host := Host{
		...site.host()
		generate: fn [arrived, release] (_ Address, _ json2.Any) !json2.Any {
			arrived <- 1
			_ := <-release
			return done('Too late')
		}
	}
	p := open(site.base, 'ledger', host, Create{ name: 'Test', folder: 'p3' })!
	p.start('main', first())!
	spawn launch_step(p, output)
	_ := <-arrived
	if _ := p.step('main') {
		assert false
	}
	assert p.send('follow', 'main', 'Follow')!.count == 2
	p.request_close()
	release <- 1
	outcome := <-output
	assert outcome == 'refused'
	p.close()
	q := site.reopen()!
	defer { q.close() }
	assert q.view('main')!.phase == 'model'
	site.next = [done('Ready'), done('Done')]
	assert q.step('main')!.phase == 'model'
	assert q.step('main')!.phase == 'idle'
	assert !site.spy[1].contains('Too late')
	assert q.answer('main', 'follow')! == 'Done'
}

fn test_coding_cost_samples() ! {
	mut samples := [][]i64{}
	for i in 0 .. 33 {
		mut site := setup()!
		defer { os.rmdir_all(site.base) or {} }
		mut timer := time.new_stopwatch()
		p := site.create()!
		created := timer.elapsed().nanoseconds()
		timer.restart()
		p.start('first', with_files())!
		p.upload('put', 'first', 'keep.txt', 'invoice 37'.bytes())!
		sent := timer.elapsed().nanoseconds()
		site.next = [call('read', 'readme.txt'), done('Checked')]
		timer.restart()
		for _ in 0 .. 3 { p.step('first')! }
		worked := timer.elapsed().nanoseconds()
		p.close()
		timer.restart()
		q := site.reopen()!
		assert q.answer('first', 'first')! == 'Checked'
		restored := timer.elapsed().nanoseconds()
		q.close()
		if i >= 3 { samples << [created, sent, worked, restored] }
	}
	println(json2.encode(samples))
	println('Coding workspace timings recorded')
}

fn area_command(part string) json2.Any {
	return {
		'kind': json2.Any('focus')
		'view': json2.Any({
			'kind': json2.Any('part')
			'part': json2.Any(part)
			'tabs': json2.Any('one')
			'piece': json2.Any([json2.Any('design')])
		})
	}
}

fn test_coding_area_restart_namespaces_and_stale_writes() ! {
	mut site := setup()!
	defer { os.rmdir_all(site.base) or {} }
	p := site.create()!
	initial := p.start('primary', first())!
	p.start('other', first())!
	assert p.area('primary', '')!.revision == 0
	first_layout := p.edit_area('primary', '', 0, area_command('files'))!
	assert first_layout.revision == 1
	assert model.encode(first_layout.layout).contains('side:files')
	assert p.edit_area('primary', '', 1, area_command('files'))!.revision == 1
	if _ := p.edit_area('primary', '', 0, area_command('old')) { assert false }
	assert p.area('primary', '2')!.revision == 0
	assert p.area('other', '')!.revision == 0
	assert p.edit_area('primary', '2', 0, area_command('changes'))!.revision == 1
	if _ := p.area('primary', '02') { assert false }
	if _ := p.area('missing', '') { assert false }
	assert p.view('primary')! == initial
	p.close()
	if _ := p.area('primary', '') { assert false }
	q := site.reopen()!
	defer { q.close() }
	recovered := q.area('primary', '')!
	assert model.digest(recovered.layout) == model.digest(first_layout.layout)
	assert recovered.revision == 1
	branch := model.encode(q.area('primary', '2')!.layout)
	assert branch.contains('side:changes') && !branch.contains('side:files')
	assert q.view('primary')! == initial
	assert site.spy.len == 0
}

fn test_coding_area_private_routes_and_editor_revocation() ! {
	mut site := setup()!
	defer { os.rmdir_all(site.base) or {} }
	p := site.create()!
	defer { p.close() }
	p.start('a', first())!
	p.edit_area('a', '', 0, area_command('files'))!
	full := p.edit_area('a', '', 1, area_command('restricted'))!
	site.target = model.render(json2.Any({
		'conversation': json2.Any('')
		'view': model.field(area_command('restricted').as_map(), 'view')
	}), .canonical)
	partial := p.area('a', '')!
	body := model.encode(partial.layout)
	assert !body.contains('restricted') && body.contains('side:files')
	if _ := p.edit_area('a', '', 2, area_command('other')) { assert false }
	site.target = ''
	assert model.digest(p.area('a', '')!.layout) == model.digest(full.layout)
	site.edit = false
	assert p.area('a', '')!.revision == 2
	if _ := p.edit_area('a', '', 2, area_command('other')) { assert false }
	site.edit = true
	site.deny = 'area_view'
	assert !model.encode(p.area('a', '')!.layout).contains('design')
	site.deny = 'area'
	if _ := p.area('a', '') { assert false }
	site.deny = ''
	site.generation++
	if _ := p.area('a', '') { assert false }
}

fn test_coding_area_writer_rollback_and_close_focus() ! {
	mut site := setup()!
	defer { os.rmdir_all(site.base) or {} }
	p := site.create()!
	p.start('a', first())!
	site.decline_area_edit = 2
	if _ := p.edit_area('a', '', 0, area_command('rejected')) { assert false }
	assert site.area_edits == 2
	assert p.area('a', '')!.revision == 0
	assert p.edit_area('a', '', 0, area_command('files'))!.revision == 1
	p.edit_area('a', '', 1, area_command('history'))!
	cmd := model.parse_json('{"kind":"close","focused":"side:history","closed":["side:history","transcript"]}')!
	closed := p.edit_area('a', '', 2, cmd)!
	assert closed.focus == 'side:files' && closed.revision == 3
	assert model.encode(closed.layout).contains('transcript')
	p.close()
	q := site.reopen()!
	defer { q.close() }
	assert q.area('a', '')!.revision == 3
	assert !model.encode(q.area('a', '')!.layout).contains('rejected')
}

fn test_coding_area_rejects_unmatched_chord_receipt() ! {
	mut site := setup()!
	defer { os.rmdir_all(site.base) or {} }
	p := site.create()!
	defer { p.close() }
	p.start('a', first())!
	id := model.sha(json2.encode([p.owner.key, 'a', '']))
	text := model.encode(p.area('a', '')!.layout)
	chord.commit(site.base, area_scope, id, 0, '1', model.sha('another layout'), {
		'layout': json2.Any(text)
	}, [])!
	if _ := p.area('a', '') { assert false }
}

fn test_coding_phone_history_tracks_committed_tabs_across_restart() ! {
	mut site := setup()!
	defer { os.rmdir_all(site.base) or {} }
	p := site.create()!
	p.start('session', first())!
	files := model.parse_json('{"kind":"navigate","focused":"transcript","narrow":true,"action":{"kind":"open","focus":true,"view":{"kind":"part","part":"files","piece":[]}}}')!
	file := model.parse_json('{"kind":"navigate","focused":"side:files","narrow":true,"action":{"kind":"open","focus":true,"placement":"grouped","tab":"pending","view":{"kind":"part","part":"file","tabs":"each","piece":["src/main.v"]}}}')!
	first_step := p.edit_area('session', '', 0, files)!
	assert first_step.history == 'push' && first_step.route == ['~side', 'files']
	preview := p.edit_area('session', '', 1, file)!
	assert preview.history == 'replace' && preview.route == ['~side', 'file', 'src/main.v']
	assert preview.focus == 'side:file/src%2Fmain.v'
	shown := route(preview.route) or { return error('missing file route') }
	assert shown.inner == ['src/main.v']
	p.close()
	q := site.reopen()!
	defer { q.close() }
	resumed := q.area('session', '')!
	assert resumed.history == '' && resumed.route.len == 0
	assert model.digest(resumed.layout) == model.digest(preview.layout)
	close := model.parse_json('{"kind":"navigate","focused":"side:file/src%2Fmain.v","narrow":true,"action":{"kind":"close","closed":["side:file/src%2Fmain.v"]}}')!
	back := q.edit_area('session', '', resumed.revision, close)!
	assert back.history == 'replace' && back.focus == 'side:files'
	assert back.route == ['~side', 'files'] && back.revision == 3
}
