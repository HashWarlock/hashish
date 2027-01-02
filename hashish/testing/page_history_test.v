module testing

import hashish.internal.roomregistry
import time
import json2

@[heap]
struct Placement {
mut:
	path []string
}

fn (p &Placement) lookup(t roomregistry.PageTarget) roomregistry.PageRead {
	mut rows := []roomregistry.PageRow{}
	for id in p.path {
		opener := match id {
			'work' { 'roam-test-app.app' }
			'nested' { 'roam-test-app.nested' }
			else { '' }
		}
		rows << roomregistry.PageRow{ workspace: id, app: opener }
		if id == t.workspace {
			return roomregistry.PageRead{ state: 'ready', version: 1, rows: rows }
		}
	}
	if t.workspace == 'other' {
		return roomregistry.PageRead{
			state:   'ready'
			version: 1
			rows:    [
				roomregistry.PageRow{ workspace: 'pi' },
				roomregistry.PageRow{ workspace: 'work', app: 'roam-test-app.app' },
				roomregistry.PageRow{ workspace: 'other' },
			]
		}
	}
	return roomregistry.PageRead{}
}

fn history_fixture() !roomregistry.Registry {
	r := roomregistry.open('sha256:' + 'f'.repeat(64), 'operations',
		'00000000-0000-0000-0000-000000000005', .page_apps, fn (_ roomregistry.Check) roomregistry.Grant {
			return roomregistry.Grant{true, true, true, 1, time.now().unix_milli() + 60000}
		})!
	r.register(roomregistry.Owner{'roam-test-app', ''}, [
		roomregistry.Item{ key: 'roam-test-app.app', reference: 'local' },
		roomregistry.Item{ key: 'roam-test-app.nested', reference: 'nested' },
		roomregistry.Item{ key: 'roam-test-app.global', reference: 'global' },
	])!
	return r
}

fn test_recorded_page_follows_an_open_target() ! {
	r := history_fixture()!
	defer { r.close() or {} }
	for branch in ['other', 'nested', 'outside', 'ancestor'] {
		before := if branch == 'ancestor' {
			['pi', 'place', 'own']
		} else {
			['pi', 'work', 'child']
		}
		after := match branch {
			'outside' { ['pi', 'private', 'child'] }
			'ancestor' { ['pi', 'private', 'place', 'own'] }
			else { ['pi', 'work', branch, 'child'] }
		}
		piece := '/-/t2?app=roam-test-app.' + if branch == 'ancestor' { 'global' } else { 'app' }
		start := '/w/' + before.join('/') + piece
		mut state := &Placement{ path: before }
		host := r.page_host(state.lookup)!
		mut window := recorded_window([PageLocation{ path: start, state: '{"key":2}' }], 0)!
		binding := PageBinding(host)
		first := window.resolve_page(binding, '', false)!
		assert first.display.kind == 'app' && first.display.piece == ['t2']
		state.path = after.clone()
		moved := window.resolve_page(binding, '', false)!
		assert moved.display.kind == 'app' && moved.display.id == first.display.id
		assert moved.display.piece == ['t2'] && moved.mount == first.mount
		assert window.current()!.location.path == '/w/' + after.join('/') + piece
		assert window.entries().len == 1 && window.current()!.location.state == '{"key":2}'
		assert window.calls() == ['replaceState']
		host.close()!
	}
	println('PASS open workspace, different opener, no opener and ancestor moves keep the app, piece and history length')
}

fn test_recorded_page_back_and_reload() ! {
	r := history_fixture()!
	defer { r.close() or {} }
	mut state := &Placement{ path: ['pi', 'work', 'child'] }
	host := r.page_host(state.lookup)!
	binding := PageBinding(host)
	start := '/w/pi/work/child?app=roam-test-app.app'
	mut w := recorded_window([PageLocation{ path: start }], 0)!
	assert w.resolve_page(binding, '', false)!.display.kind == 'app'
	w.push_state('/at/w/other?from=roam-test-app.app', 'null')!
	assert w.resolve_page(binding, '', false)!.display.kind == 'app'
	assert w.current()!.location.path == '/w/pi/work/other?app=roam-test-app.app'
	state.path = ['pi', 'work', 'other', 'child']
	w.traverse(-1, false)
	assert w.resolve_page(binding, '', false)!.display.kind == 'app'
	assert w.current()!.location.path == '/w/pi/work/other/child?app=roam-test-app.app'
	assert w.entries().len == 2
	w.traverse(1, false)
	assert w.current()!.location.path == '/w/pi/work/other?app=roam-test-app.app'
	host.close()!
	fresh := r.page_host(state.lookup)!
	w.push_state(start, 'null')!
	assert w.resolve_page(PageBinding(fresh), '', false)!.display.kind == 'unavailable'
	assert w.current()!.location.path == start
	w.traverse_to('e0', '')!
	if _ := w.resolve_page(PageBinding(fresh), '', false) {
		assert false
	}
	w.turn()!
	w.end()
	if _ := w.resolve_page(PageBinding(fresh), '', false) {
		assert false
	}
	fresh.close()!
	for path in ['/w/pi?access_token=secret', '/?modal=bad~', '//host/w/pi', '/w/../bad',
		'/x?view=launch'] {
		if _ := recorded_window([PageLocation{ path: path }], 0) {
			assert false
		}
	}
	println('PASS arrival, Back, Forward, reload, pending traversal, closed window and private query refusals')
}

struct FollowStep {
	op      string
	address string
	rows    []roomregistry.PageRow
	after   string
	kind    string
	id      string
	piece   []string
	count   int
}

struct FollowTrace {
	reader string
	steps  []FollowStep
}

struct FollowFixture {
	revision string
	checks   []string
	registry []roomregistry.PageApp
	traces   []FollowTrace
}

fn test_original_page_follow_sequences() ! {
	source := $embed_file('@VMODROOT/hashish/internal/roomregistry/testdata/pi-page-follow.json').to_string()
	pi := json2.decode[FollowFixture](source)!
	assert pi.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert pi.checks.len == 5 && pi.traces.len == 5
	r := history_fixture()!
	defer { r.close() or {} }
	assert r.page_apps()!.apps.entries.map(it.id) == pi.registry.map(it.id)
	mut observations := 0
	for trace in pi.traces {
		mut state := &Placement{}
		mut host := r.page_host(state.lookup)!
		mut w := recorded_window([PageLocation{ path: '/' }], 0)!
		for step in trace.steps {
			state.path = step.rows.map(it.workspace)
			match step.op {
				'open', 'reload' {
					host.close()!
					host = r.page_host(state.lookup)!
					if step.op == 'open' {
						if w.current()!.location.path == '/' {
							w.replace_state(step.address, 'null')!
						} else {
							w.push_state(step.address, 'null')!
						}
					}
				}
				'push' { w.push_state(step.address, 'null')! }
				'back' { w.traverse(-1, false) }
				'move' {}
				else {
					assert false
				}
			}
			assert w.current()!.location.path == step.address
			answer := w.resolve_page(PageBinding(host), '', false)!
			assert w.current()!.location.path == step.after
			assert w.entries().len == step.count
			assert answer.display.kind == step.kind && answer.display.id == step.id
			assert answer.display.piece == step.piece
			observations++
		}
		host.close()!
	}
	assert observations == 14
	println('PASS 14 history observations from all five pinned Pi page-follow callbacks')
}

fn test_links_use_the_originating_history_entry() ! {
	r := history_fixture()!
	defer { r.close() or {} }
	start := '/w/pi/work/child?app=roam-test-app.app'
	mut state := &Placement{ path: ['pi', 'work', 'child'] }
	host := r.page_host(state.lookup)!
	defer { host.close() or {} }
	binding := PageBinding(host)
	mut w := recorded_window([PageLocation{ path: start, state: '{"id":1}' }], 0)!
	first := w.current()!
	frame := w.resolve_page(binding, '', false)!
	links := host.links(roomregistry.PageFrame(frame))!
	target := roomregistry.PageTarget{ kind: 'workspace', workspace: 'other' }
	dest := roomregistry.PageDestination{}
	local := links.move(target, dest, roomregistry.PageOptions{ provider: true, replace: true })!
	w.apply_move(first, PageMove(local))!
	assert w.calls().len == 0
	open := links.move(target, dest, roomregistry.PageOptions{})!
	w.apply_move(first, PageMove(open))!
	assert w.current()!.location.path == '/at/w/other?from=roam-test-app.app'
	if _ := w.apply_move(first, PageMove(open)) {
		assert false
	}
	active := w.resolve_page(binding, '', false)!
	assert active.display.kind == 'app' && w.calls() == ['pushState', 'replaceState']
	assert w.current()!.location.path == '/w/pi/work/other?app=roam-test-app.app'
	w.traverse(-1, false)
	assert w.current()! == first
	fresh := w.resolve_page(binding, '', false)!
	again := host.links(roomregistry.PageFrame(fresh))!
	to := roomregistry.PageTarget{ kind: 'workspace', workspace: 'private' }
	denied := again.move(to, dest, roomregistry.PageOptions{})!
	w.apply_move(first, PageMove(denied))!
	assert w.resolve_page(binding, '', false)!.display.kind == 'unavailable'
	assert w.current()!.location.path == '/at/w/private?from=roam-test-app.app'
	w.traverse(-1, false)
	assert w.current()! == first && w.resolve_page(binding, '', false)!.display.kind == 'app'
	if _ := w.apply_move(first, PageMove{ kind: 'push', path: '/w/pi?token=private' }) {
		assert false
	}
	assert w.current()! == first
	println('PASS provider, source slot, push and correction, denial, Back and private query rejection')
}
