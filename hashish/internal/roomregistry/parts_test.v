module roomregistry

import json2
import time

const parts_user = 'sha256:' + 'b'.repeat(64)
const parts_room = '00000000-0000-0000-0000-000000000001'

fn allow_part(_ Check) Grant {
	return Grant{true, true, true, 1, time.now().unix_milli() + 60000}
}

struct PartRow {
	plugin  string
	key     string
	control Control
}

struct PartCase {
	kind      Kind
	rows      []PartRow
	kept      []string
	header    []string
	side      []string
	menu      []string
	conflicts []PartReport
}

struct PieceCase {
	shaped      bool
	piece       []string
	value       string
	inner       []string
	replace     bool
	replacement []string
}

struct SegmentCase {
	a     []string
	b     []string
	equal bool
}

struct PartFixtures {
	revision string
	checks   []string
	cases    []PartCase
	routes   []PieceCase
	segments []SegmentCase
}

struct Tab {
	name  string
	inner []string
}

fn parse_tab(path []string) ?Tab {
	if path.len == 0 { return Tab{} }
	if path[0].len < 2 || path[0][0] != `t` || !path[0][1..].bytes().all(it.is_digit()) {
		return none
	}
	return Tab{path[0], path[1..].clone()}
}

fn tab_piece(tab Tab) []string {
	if tab.name == '' { return []string{} }
	mut path := [tab.name]
	path << tab.inner
	return path
}

fn test_pinned_session_composer_frame_and_hosted_routes() ! {
	input := $embed_file('@VMODROOT/hashish/internal/roomregistry/testdata/pi-parts.json').to_string()
	pi := json2.decode[PartFixtures](input)!
	assert pi.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert pi.checks.len == 13 && pi.cases.len == 8
	for row in pi.cases {
		registry := open(parts_user, 'billing', parts_room, row.kind, allow_part)!
		mut groups := map[string][]Item{}
		for source in row.rows {
			groups[source.plugin] << Item{ key: source.key, reference: source.key, control: source.control }
		}
		// Chord determines order, independent of registration time.
		for plugin in groups.keys().reverse() {
			registry.register(Owner{plugin, ''}, groups[plugin])!
		}
		view := registry.read()!
		assert view.entries.map(it.item.key) == row.kept
		assert view.parts.header == row.header
		assert view.parts.side == row.side
		assert view.parts.menu == row.menu
		assert view.parts.reports == row.conflicts
		assert view.conflicts.len == row.conflicts.len
		registry.close()!
	}
	assert pi.routes.len == 5 && pi.segments.len == 3
	for route in pi.routes {
		if route.shaped {
			result := hosted_piece[Tab](route.piece, parse_tab, tab_piece)!
			assert result.value == Tab{route.value, route.inner}
			assert result.replace == route.replace && result.replacement == route.replacement
		} else {
			assert bare_piece(route.piece) == route.replace && route.replacement.len == 0
		}
	}
	for pair in pi.segments {
		assert (pair.a == pair.b) == pair.equal
	}
	if _ := hosted_piece[Tab](['bad'], fn (_ []string) ?Tab { return none }, tab_piece) {
		assert false, 'A shape with no start cannot restore a malformed path'
	}
}

fn rejected_part(_ Entry) !json2.Any {
	assert false, 'A stale or forged panel reached the host'
	return json2.Any('')
}

fn test_control_ticket_refusal_replacement_and_withdrawal_during_dispatch() ! {
	r := open(parts_user, 'billing', parts_room, .session_parts, allow_part)!
	defer { r.close() or {} }
	item := Item{ key: 'pane', reference: 'native', control: Control{ slot: 'side' } }
	owner := Owner{'a', ''}
	first := r.register(owner, [item])!
	r.register(Owner{'b', ''}, [item])!
	entry := r.read()!.entries[0]
	assert entry.owner == owner
	assert entry.item.control == Control{ slot: 'side', placement: 'beside', opens: 'menu', tabs: 'one' }
	second := first.replace([item])!
	if _ := r.control(entry, rejected_part) { assert false }
	current := r.read()!.entries[0]
	assert current.ticket != entry.ticket
	if _ := r.control(Entry{ ...current, owner: Owner{'b', ''} }, rejected_part) { assert false }
	if _ := r.control(current, fn [second] (_ Entry) !json2.Any {
		second.remove()!
		return json2.Any('withhold')
	}) { assert false }
	assert r.read()!.entries[0].owner.plugin == 'b'
	if _ := r.command('pane', rejected_part) { assert false }
}

fn test_control_metadata_restrictions_and_role_denial() ! {
	for kind in [Kind.composer_parts, .session_parts, .commands] {
		r := open(parts_user, 'billing', parts_room, kind, fn (q Check) Grant {
			if q.action == 'invoke' { return Grant{} }
			return allow_part(q)
		})!
		owner := Owner{'a', ''}
		for invalid in [Control{ slot: 'side', opens: 'always' },
			Control{ slot: 'header', character: '/' }, Control{ slot: 'suggestions', character: 'xx' },
			Control{ slot: 'suggestions', character: '\n' }, Control{ slot: 'suggestions', character: '#', spaces: -2 },
			Control{ slot: 'other' }] {
			if _ := r.register(owner, [Item{ key: 'bad', reference: 'native', control: invalid }]) {
				assert false
			}
		}
		valid := match kind {
			.composer_parts { Control{ slot: 'suggestions', character: '@' } }
			.session_parts { Control{ slot: 'header' } }
			else { Control{} }
		}
		r.register(owner, [Item{ key: 'action', reference: 'native', control: valid }])!
		entry := r.read()!.entries[0]
		if _ := r.control(entry, rejected_part) { assert false }
		r.close()!
	}
}
