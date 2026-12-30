module roomregistry

import json2
import time

struct AppCase {
	op        string
	registry  PageApps
	face      PageFace
	rows      []PageRow
	asked     string
	preferred string
	pending   bool
	piece     []string
	from      string
	target    string
	own       string
	expected  PageFace
	path      []string
	segments  []string
}

struct ViewCase {
	query     PageViews
	shown     []string
	selection string
	selected  string
}

struct PageOrderFixture {
	revision string
	checks   []string
	cases    []AppCase
	choices  []ViewCase
}

fn test_page_order_against_pi() ! {
	text := $embed_file('@VMODROOT/hashish/internal/roomregistry/testdata/pi-page-order.json').to_string()
	pi := json2.decode[PageOrderFixture](text)!
	assert pi.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert pi.checks.len == 27 && pi.cases.len == 45 && pi.choices.len == 25
	for row in pi.cases {
		apps := row.registry
		match row.op {
			'pick' { assert apps.pick(row.face, row.rows)! == row.expected }
			'home' { assert apps.home(row.asked, row.preferred, row.pending)! == row.expected }
			'link' { assert app_link(row.face.id, row.target, row.own, apps.index()!) == row.expected }
			'arrival' {
				address := apps.arrive(row.target, row.face, row.from, row.rows, row.piece)!
				assert address.face == row.expected && address.path == row.path
				assert address.piece == row.segments
			}
			else { assert false }
		}
	}
	for row in pi.choices {
		match row.query.target {
			'own' { assert row.query.own_entries()!.map(it.id) == row.shown }
			'opening' {
				face := PageFace{ kind: row.query.asked, id: row.query.preferred }
				assert face.opened_view() == row.selected
			}
			else {
				result := row.query.select_view()!
				assert result.choices == row.shown
				assert result.face.kind == row.selection
				assert result.face.id == row.selected
			}
		}
	}
	println('PASS 45 app and 25 view decisions from 27 pinned callbacks')
}

fn approve_app(_ Check) Grant {
	return Grant{true, true, true, 1, time.now().unix_milli() + 60000}
}

fn reject_stale(_ Entry) !json2.Any {
	assert false, 'An untrusted navigation reached the host'
	return json2.Any('')
}

fn test_live_app_order_and_withdrawal() ! {
	registry := open('sha256:' + 'a'.repeat(64), 'billing',
		'00000000-0000-0000-0000-000000000001', .page_apps, approve_app)!
	defer { registry.close() or {} }
	hidden := Item{ key: 'agent', reference: 'internal', app: AppOptions{ unlisted: true } }
	task := Item{ key: 'tasks', reference: 'work', app: AppOptions{ settings: true, piece: ['~settings'] } }
	board := Item{ key: 'board', reference: 'map' }
	owner := Owner{'a', ''}
	registry.register(Owner{'z', ''}, [board, task])!
	original := registry.register(owner, [hidden, task])!
	view := registry.page_apps()!
	assert view.entries.map(it.item.key) == ['agent', 'tasks', 'board']
	assert view.apps.home('', '', false)!.id == 'tasks'
	assert view.apps.home('agent', '', false)!.id == 'agent'
	assert view.apps.tiles('tasks')! == ['board']
	assert view.apps.tiles('')! == ['tasks', 'board']
	mut damaged := view.apps.entries[1].piece.clone()
	damaged[0] = 'wrong'
	assert registry.page_apps()!.apps.entries[1].piece == ['~settings']
	next := original.replace([task])!
	if _ := registry.draw_app(view.entries[1], reject_stale) { assert false }
	current := registry.page_apps()!
	if _ := registry.draw_app(current.entries[0], fn [next] (_ Entry) !json2.Any {
		next.remove()!
		return json2.Any('retired')
	}) { assert false }
	assert registry.page_apps()!.apps.home('', '', false)!.id == 'board'
	for path in [['../secret'], [''], ['~settings', '..'], ['two/levels'], ['a'.repeat(129)]] {
		if _ := registry.register(owner, [Item{ key: 'bad', reference: 'x', app: AppOptions{
			settings: true
			piece: path
		} }]) { assert false }
	}
	println('PASS live registration, hidden defaults, replacement, revocation and five invalid settings paths')
}

fn test_defaults_stay_within_the_target() ! {
	for kind in ['workspace', 'thing', 'person', 'group'] {
		result := PageViews{ target: kind }.select_view()!
		assert result.face.kind == if kind in ['person', 'group'] { 'none' } else { 'settings' }
		assert result.face.fallback(kind, false) == PageFace{}
		assert PageFace{ kind: 'loading' }.fallback(kind, true).kind == 'loading'
		assert PageFace{ kind: 'app', id: 'bad' }.fallback(kind, true).kind == 'none'
	}
	pick := PageViews{
		target: 'workspace'
		tab: true
		kind: 'work'
		own: [PageView{ id: 'item' }]
		wide: [PageView{ id: 'item', nests: true }]
	}.select_view()!
	assert pick.face.fallback('workspace', true) == PageFace{ kind: 'view', id: 'item' }
	if _ := PageApps{}.arrive('workspace', PageFace{}, '', [], []) { assert false }
	if _ := (PageApps{ loading: true }).arrive('workspace', PageFace{}, '', [PageRow{'a', ''}], []) {
		assert false
	}
	println('PASS workspace, thing, person and group fallbacks and incomplete routes')
}

fn test_identical_tickets_in_different_registries_do_not_share_a_grant() ! {
	user := 'sha256:' + 'd'.repeat(64)
	other := 'sha256:' + 'e'.repeat(64)
	first := '00000000-0000-0000-0000-000000000001'
	second := '00000000-0000-0000-0000-000000000002'
	for kind in [Kind.page_apps, .session_parts, .composer_parts] {
		control := match kind {
			.session_parts { Control{ slot: 'header' } }
			.composer_parts { Control{ slot: 'controls' } }
			else { Control{} }
		}
		item := Item{ key: 'view', reference: 'native', control: control }
		r := open(user, 'billing', first, kind, approve_app)!
		r.register(Owner{'tools', ''}, [item])!
		entry := r.read()!.entries[0]
		assert entry.instance.len == 32
		for i in 0 .. 4 {
			fresh := open(if i == 0 { other } else { user },
				if i == 1 { 'catalog' } else { 'billing' },
				if i == 2 { second } else { first }, kind, approve_app)!
			fresh.register(Owner{'tools', ''}, [item])!
			now := fresh.read()!.entries[0]
			assert entry.ticket == now.ticket && entry.instance != now.instance
			assert entry.owner == now.owner && entry.item == now.item && entry.place == now.place
			if kind == .page_apps {
				if _ := fresh.draw_app(entry, reject_stale) { assert false }
			} else if _ := fresh.control(entry, reject_stale) { assert false }
			if _ := fresh.invoke_entry(entry, reject_stale) { assert false }
			fresh.close()!
		}
		r.close()!
	}
	println('PASS 12 equal-ticket refusals across principals, products, rooms and registry restarts')
}
