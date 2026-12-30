module testing

import context
import hashish.internal.model { field, render }
import json2
import os
import time

struct ThingReference {
	revision string
	calls    []FixtureMethod
	reads    []FixtureRead
	shares   []FixtureShare
	orders   []FixtureOrder
	choices  []FixtureShare
	places   []TestPlace
	opens    int
	releases int
}

struct FixtureOrder {
	rows   []ShareParty
	here   []string
	answer []string
}

struct FixtureMethod {
	method string
	args   string
	answer string
}

struct FixtureRead {
	name  string
	keys  string
	steps []ThingRequest
	ns    []int
}

struct FixtureShare {
	party  string
	extras []string
	choice ShareChoice
	target string
	parts  []string
	method string
	args   string
}

@[heap]
struct ThingRecorder {
mut:
	opens    int
	released int
	denied   int
	requests []ThingRequest
	writes   []ThingRequest
	fault    string
	allowed  bool = true
}

fn (mut log ThingRecorder) plugin() Plugin {
	return Plugin{
		name:   'pi.things'
		things: fn [mut log] (runtime Runtime) !ThingService {
			assert runtime.kind == 'server' && os.is_dir(runtime.dirs.data)
			log.opens++
			return ThingService{
				close:  fn [mut log] () ! {
					log.released++
					if log.fault == 'cleanup' { return error('link was lost') }
				}
				invoke: fn [mut log] (req ThingRequest, ctx context.Context) !string {
					assert !thing_cancelled(ctx)
					if req.method == 'pi' {
						if log.fault == 'pi' { return error('store unavailable') }
						if log.fault == 'invalid' { return 'null' }
						return '"billing"'
					}
					log.requests << req
					if req.method == 'madePending' { return '[{"id":"pending"}]' }
					if req.limit == 0 {
						n := field(thing_args(req.args)!, 'n').int()
						return '{"received":' + n.str() + '}'
					}
					if req.limit == 1 {
						if log.fault == 'many' { return '{"items":[{},{}]}' }
						if req.args.contains('absent') { return '{"items":[]}' }
						return '{"items":[{"n":1}]}'
					}
					if log.fault == 'pages' {
						return '{"items":[{}],"next":"page-' + log.requests.len.str() + '"}'
					}
					if log.fault == 'bytes' {
						return '{"items":[{"x":"' + 'x'.repeat(870000) + '"}],"next":"page-' + log.requests.len.str() + '"}'
					}
					if req.after == '' { return '{"items":[{"n":1},{"n":2}],"next":"next-page"}' }
					match log.fault {
						'cycle' { return '{"items":[{"n":3}],"next":"next-page"}' }
						'wrong' { return '{"items":[false]}' }
						'dupe' { return '{"items":[],"items":[{}]}' }
						'limit' { return '{"items":[' + '{},'.repeat(100) + '{}]}' }
						'cursor' { return '{"items":[],"next":4}' }
						'refuse' { return error('page refused') }
						else { return '{"items":[{"n":3}]}' }
					}
				}
				share:  fn [mut log] (a Actor, req ThingRequest, ctx context.Context) !string {
					assert a.kind == 'person' && a.sign_in != '' && !thing_cancelled(ctx)
					if !log.allowed || a.id != 'owner' {
						log.denied++
						return error('role denied')
					}
					log.writes << req
					return '{"ok":true}'
				}
			}
		}
	}
}

fn thing_reference() !ThingReference {
	raw := $embed_file('@VMODROOT/hashish/testing/testdata/pi-thing-testing.json').to_string()
	data := json2.decode[ThingReference](raw, strict: true)!
	assert data.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return data
}

fn get_workspace(host Host) string {
	t := host.things_store(context.background()) or { return '' }
	return t.pi
}

fn test_pi_things_facade_commands_and_every_collection() ! {
	source := thing_reference()!
	mut log := &ThingRecorder{ fault: 'pi' }
	host := test_server(Options{ plugins: [log.plugin()] })!
	defer { host.close() or {} }
	ctx := context.background()
	if _ := host.things_store(ctx) {
		assert false
	}
	assert log.released == source.releases && log.released == 1
	log.fault = ''
	first := spawn get_workspace(host)
	second := spawn get_workspace(host)
	one := first.wait()
	two := second.wait()
	assert one == 'billing' && two == 'billing'
	t := host.things_store(ctx)!
	assert t.pi == 'billing' && log.opens == source.opens && log.opens == 2
	assert t.made_pending(ctx)! == ['{"id":"pending"}']
	assert source.calls.len == 32 && source.reads.len == 28
	for op in source.calls {
		assert t.call(op.method, op.args, ctx)! == op.answer
		assert log.requests.last() == ThingRequest{ method: op.method, args: op.args }
	}
	mut total := 0
	for query in source.reads {
		log.requests.clear()
		rows := t.read(query.name, query.keys, ctx)!
		assert rows.len == query.ns.len
		for i, n in query.ns {
			assert rows[i] == '{"n":' + n.str() + '}'
		}
		assert log.requests.len == query.steps.len
		for i, step in query.steps {
			actual := log.requests[i]
			assert actual.method == step.method && actual.limit == step.limit && actual.after == step.after
			assert render(thing_json(actual.args)!, .canonical) == render(thing_json(step.args)!, .canonical)
		}
		total += query.steps.len
	}
	assert total == 50 && log.opens == 2
	host.stop()!
	assert log.released == 2
	if _ := t.read('persons', '{}', ctx) {
		assert false
	}
	if _ := t.call('make', '{}', ctx) {
		assert false
	}
	if _ := host.things_store(ctx) {
		assert false
	}
	host.close()!
	assert log.released == 2
	if os.getenv('HASHISH_TEST_THINGS_BENCH') != '1' {
		println('Compared 32 TestThings methods, 28 reads and 50 page requests.')
	}
}

fn test_share_order_and_original_role_choices() ! {
	source := thing_reference()!
	assert source.orders.len == 6 && source.choices.len == 5
	for sample in source.orders {
		assert order_share(sample.rows, sample.here)!.map(it.party_key) == sample.answer
	}
	row := source.orders[0].rows[0]
	if _ := order_share([row, row], []) {
		assert false
	}
	if _ := order_share([ShareParty{ ...row, role: 'root' }], []) {
		assert false
	}
	mut log := &ThingRecorder{}
	host := test_server(Options{ plugins: [log.plugin()] })!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	key := 'Bearer ' + host.token('person', 'owner')!
	for choice in source.choices {
		shown := ShareRow{choice.party, choice.extras}
		t.share(key, shown, choice.choice, ctx)!
		written := log.writes.last()
		assert written.method == choice.method
		assert render(thing_json(written.args)!, .canonical) == render(thing_json(choice.args)!, .canonical)
	}
	assert log.writes.len == 5
	if os.getenv('HASHISH_TEST_THINGS_BENCH') != '1' {
		println('Share matched six orders and all five changes from the original role choices.')
	}
}

fn test_thing_share_choices_identity_denial_revocation_and_recovery() ! {
	source := thing_reference()!
	mut log := &ThingRecorder{}
	host := test_server(Options{ plugins: [log.plugin()] })!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	key := 'Bearer ' + host.token('person', 'owner')!
	view := 'Bearer ' + host.token('person', 'viewer')!
	worker := 'Bearer ' + host.token('worker', 'owner')!
	labels := share_labels([ShareLabel{'publish', 'Publish'}], [ShareLabel{'audit', 'Audit'}])
	assert labels.len == 2
	assert source.shares.len == 30
	for event in source.shares {
		row := ShareRow{event.party, event.extras}
		assert row.role_parts(labels, 'Editor') == event.parts
		page := row.target(t.pi)!
		if event.target == '' {
			assert page == ''
		} else {
			assert render(thing_json(page)!, .canonical) == render(thing_json(event.target)!, .canonical)
		}
		assert t.share(key, row, event.choice, ctx)! == '{"ok":true}'
		write := log.writes.last()
		assert write.method == event.method
		assert render(thing_json(write.args)!, .canonical) == render(thing_json(event.args)!, .canonical)
	}
	row := ShareRow{ party: '{"kind":"person","person":"pat"}' }
	edit := ShareChoice{ kind: 'extra', role: 'audit' }
	for header in [view, worker, '', key + ' '] {
		if _ := t.share(header, row, edit, ctx) {
			assert false
		}
	}
	log.allowed = false
	if _ := t.share(key, row, edit, ctx) {
		assert false
	}
	assert log.denied == 2 && log.writes.len == 30
	log.allowed = true
	for choice in [ShareChoice{ kind: 'rung', role: 'owner' },
		ShareChoice{ kind: 'inherit', role: 'admin' }, ShareChoice{ kind: 'extra' },
		ShareChoice{ kind: 'grant' }] {
		if _ := t.share(key, row, choice, ctx) {
			assert false
		}
	}
	if _ := t.share(key, ShareRow{ party: '{"kind":"group","group":"g","actor":"owner"}' }, edit, ctx) {
		assert false
	}
	assert log.writes.len == 30 && log.requests.len == 0
	next := host.restart()!
	defer { next.close() or {} }
	assert log.released == 1
	if _ := t.share(key, row, edit, ctx) {
		assert false
	}
	two := next.things_store(ctx)!
	if _ := two.share(key, row, edit, ctx) {
		assert false
	}
	assert log.writes.len == 30
	fresh := 'Bearer ' + next.token('person', 'owner')!
	two.share(fresh, row, edit, ctx)!
	assert log.writes.len == 31 && log.opens == 2
	next.close()!
	assert log.released == 2
	if os.getenv('HASHISH_TEST_THINGS_BENCH') != '1' {
		println('Compared 30 Pi Share actions. Checked rejection, restart and fresh sign-in.')
	}
}

fn test_things_fail_closed_and_recover() ! {
	mut log := &ThingRecorder{ fault: 'invalid' }
	ctx := context.background()
	if h := test_server(Options{ plugins: [Plugin{ ...log.plugin(), name: 'unknown' }] }) {
		h.close()!
		assert false
	}
	no_store := test_server(Options{})!
	if _ := no_store.things_store(ctx) {
		assert false
	}
	no_store.close()!
	host := test_server(Options{ plugins: [log.plugin()] })!
	defer { host.close() or {} }
	if _ := host.things_store(ctx) {
		assert false
	}
	assert log.released == 1
	log.fault = ''
	t := host.things_store(ctx)!
	for method in ['pi', 'madePending', 'release', 'setRoleExtra', 'things.one', ''] {
		if _ := t.call(method, '{}', ctx) {
			assert false
		}
	}
	for args in ['{"kind":"unknown"}', '{"kind":"agent","person":"x"}', '{"kind":"group","group":1}',
		'{"kind":"person","person":"pat","person":"anne"}'] {
		if _ := t.read('rolesOf', '{"party":' + args + '}', ctx) {
			assert false
		}
	}
	if _ := t.read('madeBy', '{"by":{"kind":"plugin","plugin":"a/b"},"kind":"x"}', ctx) {
		assert false
	}
	if _ := t.read('persons', '{"partyKey":"admin"}', ctx) {
		assert false
	}
	if _ := t.read('missing', '{}', ctx) {
		assert false
	}
	if _ := t.call('make', '{"id":1,"id":2}', ctx) {
		assert false
	}
	mut bg := context.background()
	done, cancel := context.with_cancel_cause(mut bg)
	cancel(error('closing test'))
	if _ := t.read('persons', '{}', done) {
		assert false
	}
	if _ := t.call('make', '{}', done) {
		assert false
	}
	assert log.requests.len == 0
	log.fault = 'many'
	if _ := t.read('thing', '{"thing":"t"}', ctx) {
		assert false
	}
	for fault in ['cycle', 'wrong', 'dupe', 'limit', 'cursor', 'refuse', 'pages', 'bytes'] {
		log.fault = fault
		log.requests.clear()
		if _ := t.read('persons', '{}', ctx) {
			assert false, fault
		}
		assert log.requests.len == if fault == 'pages' {
			128
		} else if fault == 'bytes' {
			5
		} else {
			2
		}
		log.fault = ''
		assert t.read('persons', '{}', ctx)!.len == 3
	}
	log.fault = 'cleanup'
	if _ := host.close() {
		assert false
	}
	assert !os.exists(host.runtime.dirs.root) && log.released == 2
}

fn test_thing_read_times() ! {
	if os.getenv('HASHISH_TEST_THINGS_BENCH') != '1' { return }
	mut log := &ThingRecorder{}
	ctx := context.background()
	host := test_server(Options{ plugins: [log.plugin()] })!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	mut samples := []i64{}
	for i in 0 .. 32 {
		mut timer := time.new_stopwatch()
		rows := t.read('persons', '{}', ctx)!
		ns := timer.elapsed().nanoseconds()
		assert rows.len == 3
		if i >= 2 { samples << ns }
	}
	println(json2.encode({
		'read': samples
	}))
}

fn test_places_through_durable_worker_recovery() ! {
	p := test_places('billing')!
	server := test_server(Options{ plugins: [test_model_provider(), p.plugin()] })!
	defer { server.close() or {} }
	h := test_harness(server, HarnessOptions{ plugins: ['pi.test-places'] })!
	defer { h.close() or {} }
	source := thing_reference()!.places
	assert source.len == 3
	for i, data in ['{"workspace":"billing","name":"First"}',
		'{"workspace":"billing","name":"Second","private":false}',
		'{"workspace":"test-place-1","name":"Review","private":true}'] {
		args := thing_json(data)!
		parent := source[i].parent
		p.set_role(parent, if i == 1 { 'editor' } else { 'admin' })!
		h.respond([call_answer('make', args)!, 'Created'])!
		assert h.ask('Create a test workspace')! == 'Created'
		assert p.created()[i] == source[i]
		last := h.results()!.last()
		assert last.tool == 'make' && !last.is_error
		assert last.text == '{"workspace":"' + source[i].workspace + '"}'
		h.restart()!
	}
	assert p.created() == source
	if os.getenv('HASHISH_TEST_THINGS_BENCH') != '1' {
		println('Compared 3 Place creations through a Durable worker with restarts.')
	}
}

fn test_place_authority_inputs_and_duplicate_receipts() ! {
	p := test_places('billing')!
	for text in [
		'{"workspace":"billing","name":""}',
		'{"workspace":"","name":"Review"}',
		'{"workspace":"billing","name":"Review","private":1}',
		'{"workspace":"billing","name":"Review","role":"admin"}',
		'{"workspace":"billing","name":"' + 'z'.repeat(201) + '"}',
		'null',
	] {
		assert !place_accept(thing_json(text)!)
	}
	args := thing_json('{"workspace":"billing","name":"Review","private":true}')!
	for role in ['none', 'viewer', 'participant'] {
		p.set_role('billing', role)!
		if _ := p.make('attempt', args) {
			assert false
		}
	}
	assert p.created().len == 0
	p.set_role('billing', 'editor')!
	if _ := p.make('attempt', args) {
		assert false, 'Editor made a private place'
	}
	assert p.created().len == 0
	p.set_role('billing', 'admin')!
	one := p.make('attempt', args)!
	assert p.make('attempt', args)! == one
	if _ := p.make('attempt', thing_json('{"workspace":"billing","name":"Review"}')!) {
		assert false
	}
	if _ := p.make('new', thing_json('{"workspace":"other","name":"Review"}')!) {
		assert false
	}
	p.set_role('billing', 'editor')!
	if _ := p.make('attempt', args) {
		assert false, 'Revoked Admin replayed a private creation'
	}
	p.set_role('billing', 'none')!
	if _ := p.make('attempt', args) {
		assert false
	}
	assert p.created().len == 1 && p.created()[0].is_private
}

fn test_things_cancellation_mid_read_keeps_rows_private() ! {
	mut bg := context.background()
	ctx, cancel := context.with_cancel_cause(mut bg)
	mut log := &ThingRecorder{}
	p := Plugin{
		name:   'pi.things'
		things: fn [cancel, mut log] (_ Runtime) !ThingService {
			return ThingService{
				close:  fn [mut log] () ! { log.released++ }
				invoke: fn [cancel, mut log] (q ThingRequest, _ context.Context) !string {
					if q.method == 'pi' { return '"billing"' }
					log.requests << q
					if q.after == '' { return '{"items":[{"n":1}],"next":"second"}' }
					cancel(error('cancelled while the page was in flight'))
					return '{"items":[{"n":2}]}'
				}
			}
		}
	}
	h := test_plugin(p, Facet{})!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	if _ := t.read('persons', '{}', ctx) {
		assert false
	}
	assert log.requests.len == 2 && thing_cancelled(ctx)
	assert t.read('persons', '{}', bg)!.len == 2
	h.close()!
	assert log.released == 1
}
