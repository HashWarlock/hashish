module testing

import hashish.internal.contracts
import hashish.internal.model { str_field }
import hashish.internal.nativeicu
import hashish.internal.roomroles

pub struct ItemFilter {
pub:
	kind       string
	from       string
	management bool
}

// A management row can identify an item with no ticks for this viewer.
// Ticks on a hidden row describe the effect of showing it, never a grant.
pub struct ItemListRow {
pub:
	thing     string
	kind      string
	name      string
	view      string
	from      string
	level     int
	hidden    bool
	available bool
	let_in    bool @[json: 'letIn']
	fixed     bool
	shares    bool
	ticks     []string
	places    bool
}

pub struct ItemPath {
pub:
	workspace string
	kind      string
	name      string
	present   bool
}

pub struct ItemListing {
pub:
	rows      []ItemListRow
	page      []string
	placement string
	path      []ItemPath
}

pub struct ItemOrigin {
pub:
	marker string
	text   string
}

// Never resolve a caller-supplied ID against the directory. Labels can
// only draw on the path disclosed by this particular signed read.
pub fn (s ItemListing) from_label(from string) ItemOrigin {
	i := s.path.map(it.workspace).index(from)
	name := if i < 0 { '' } else { s.path[i].name }
	decision := contracts.list_label(from == '', i >= 0, i == 0, name != '')
	text := match decision {
		0 { 'set here' }
		2 { 'from Global' }
		3 { 'from ' + name }
		else { 'inherited' }
	}
	return ItemOrigin{if decision == 0 { 'here' } else { 'above' }, text}
}

// The fixture declarations state their audience independently of the
// role on the item. Unknown registrations get no implicit tick.
fn item_ticks(kind string, rank int, worker bool) ([]string, bool) {
	mut ticks := []string{}
	match kind {
		'test.board' {
			if contracts.list_tick(rank, 2, 3, worker) { ticks << 'bash' }
			if contracts.list_tick(rank, 3, 1, worker) { ticks << 'draw' }
			if contracts.list_tick(rank, 1, 2, worker) { ticks << 'look' }
			if contracts.list_tick(rank, 4, 1, worker) { ticks << 'moderate' }
			if contracts.list_tick(rank, 1, 1, worker) { ticks << 'read' }
			if contracts.list_tick(rank, 2, 1, worker) { ticks << 'write' }
		}
		'test.tools', 'test.kit', 'test.login' {
			if contracts.list_tick(rank, 2, 3, worker) {
				ticks << if kind == 'test.login' { 'use' } else { 'run' }
			}
		}
		'test.renamer' {
			if contracts.list_tick(rank, 4, 1, worker) { ticks << 'rename' }
		}
		'test.poster', 'test.thread', 'test.preset', 'test.switches' {
			if contracts.list_tick(rank, 1, if kind == 'test.poster' { 2 } else { 1 }, worker) {
				ticks << 'read'
			}
		}
		'test.fixture', 'test.badge', 'test.guard', 'test.noted',
		'test.defaults', 'test.seeded', 'test.guide' {
			if contracts.list_tick(rank, 1, 1, worker) { ticks << 'use' }
		}
		else { return []string{}, false }
	}
	return ticks, true
}

struct ItemQuery {
	at     string
	filter ItemFilter
	thing  string
	under  string
}

struct ItemScope {
	q        ItemQuery
	r        WorkspaceReader
	steps    []roomroles.Step
	path     []ItemPath
	under_ok bool
}

fn compare_item_grants(a &roomroles.Grant, b &roomroles.Grant) int {
	if a.at != b.at { return if a.at < b.at { -1 } else { 1 } }
	if a.party == b.party { return 0 }
	return if a.party < b.party { -1 } else { 1 }
}

fn (v &PeopleView) item_scope(q ItemQuery, p PeopleRoles, worker bool) !ItemScope {
	steps := v.walk(q.at)!
	mut path := []ItemPath{}
	mut under_ok := q.under == ''
	mut rank := 0
	for i := steps.len - 1; i >= 0; i-- {
		step := steps[i]
		level := roomroles.decide(p.own, p.groups, steps[i..], p.grants)!.role
		rank = roomroles.ranks.index(level)
		if step.at == q.under && rank > 0 { under_ok = true }
		row := v.workspace_row(step.at)
		path << ItemPath{step.at, if step.at == v.config.pi {
			'pi.things.pi'
		} else {
			str_field(row, 'kind')
		}, str_field(row, 'name'), rank > 0}
	}
	// Chord can return rows in a different order after any commit. Bind
	// the cache to this viewer's grants in a canonical order only.
	mut grants := path_grants(p)
	grants.sort_with_compare(compare_item_grants)
	viewer := PeopleRoles{ ...p, grants: grants }
	return ItemScope{q, WorkspaceReader{viewer, rank, worker}, steps, path, under_ok}
}

struct OrderedItem {
	row       ItemListRow
	folded    []u16
	placement int
}

fn (v &PeopleView) list_item(scope ItemScope, id string) !OrderedItem {
	doc := v.docs['thing/' + id] or { return OrderedItem{} }
	row := doc.as_map()
	q := scope.q
	r := scope.r
	home := str_field(row, 'workspace')
	kind := str_field(row, 'kind')
	index := scope.steps.map(it.at).index(home)
	shown := index >= 0 && v.available_item(q.at, id)
	parent := !shown && index > 0 && r.right(5) && v.available_item(scope.steps[1].at, id)
	candidate := contracts.list_candidate(index >= 0, home == q.at, shown, parent, r.right(5),
		['', 'here', 'above'].index(q.filter.from), q.filter.kind == '' || q.filter.kind == kind)
	if candidate == 0 { return OrderedItem{} }
	decision := roomroles.decide_item(r.viewer.own, r.viewer.groups, scope.steps, r.viewer.grants, id, home)!
	rank := roomroles.ranks.index(decision.role)
	ticks, known := v.policy_ticks(kind, rank, r.worker)
	shares := contracts.list_share(candidate, r.right(6), rank)
	guard := v.guarded_item(id)
	places := !guard || contracts.placement_action(true, true, guard, r.rank) == 3
	fixed := 'fixed' in row
	exposure := contracts.list_exposure(candidate, ticks.len > 0, known, q.filter.management, home == q.at,
		places, r.right(3), r.right(5), shares, fixed, false)
	placement := contracts.list_placement(exposure, r.right(1), home == q.at, candidate == 2, scope.under_ok)
	if placement == 0 { return OrderedItem{} }
	name := str_field(row, 'name')
	result := ItemListRow{
		thing:     id
		kind:      kind
		name:      name
		view:      str_field(row, 'view')
		from:      if index == 0 { '' } else { home }
		level:     scope.steps.len - 1 - index
		hidden:    candidate == 2
		available: !(v.boards_absent && kind in ['test.board', 'test.guard'])
		let_in:    exposure == 2
		fixed:     fixed
		shares:    shares
		ticks:     ticks
		places:    places
	}
	return OrderedItem{result, nativeicu.folded_name(name)!, placement}
}

fn compare_item_page(a &OrderedItem, b &OrderedItem) int {
	if a.row.hidden != b.row.hidden { return if a.row.hidden { 1 } else { -1 } }
	diff := compare_party_text(a.folded, b.folded)
	if diff != 0 { return diff }
	return compare_item_world_id(a, b)
}

fn compare_item_world_id(a &OrderedItem, b &OrderedItem) int {
	if a.row.thing == b.row.thing { return 0 }
	return if a.row.thing < b.row.thing { -1 } else { 1 }
}

fn compare_item_level(a &OrderedItem, b &OrderedItem) int {
	if a.row.level != b.row.level { return a.row.level - b.row.level }
	return compare_item_world_id(a, b)
}

fn (scope ItemScope) snapshot(cache map[string]OrderedItem) ItemListing {
	if scope.q.thing != '' && cache.len == 0 { return ItemListing{ placement: 'denied' } }
	mut values := cache.values()
	values.sort_with_compare(compare_item_level)
	rows := values.map(ItemListRow{ ...it.row, ticks: it.row.ticks.clone() })
	placement := if scope.q.thing == '' {
		''
	} else {
		['denied', 'here', 'above', 'hidden'][values[0].placement]
	}
	values.sort_with_compare(compare_item_page)
	return ItemListing{rows, values.map(it.row.thing), placement, scope.path.clone()}
}
