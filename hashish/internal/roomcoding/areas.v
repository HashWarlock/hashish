module roomcoding

// The private layout has its own Chord object. Cursor and tab changes
// never advance a model turn or consume a coding session's event budget.
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.dashboard
import hashish.internal.model
import json2

const area_scope = 'vroom:coding:area:v1'

pub struct Area {
pub:
	revision int
	layout   json2.Any
	focus    string
	history  string
	route    []string
}

struct AreaRecord {
	id       string
	revision int
	grid     dashboard.SessionArea
	complete bool
}

fn (r &Runner) area_member(s Conversation, conversation string) bool {
	return (conversation == '' || conversation_key(conversation)) && r.active()
		&& r.binding.check(s, 'view', '') && r.binding.ok(s.address, 'area', conversation)
}

fn (r &Runner) area_projection(s Conversation, grid dashboard.SessionArea,
	conversation string) (dashboard.SessionArea, bool) {
	b := r.binding
	return grid.project_area(fn [b, s, conversation] (view json2.Any) bool {
		// Bind the permission to the full route. A grant for a component
		// alone does not implicitly authorize a different file or branch.
		target := model.render(json2.Any({
			'conversation': json2.Any(conversation)
			'view': view
		}), .canonical)
		return b.ok(s.address, 'area_view', target)
	})
}

fn (r &Runner) load_area(s Conversation, conversation string) !AreaRecord {
	if !r.area_member(s, conversation) { return error(unavailable) }
	id := model.sha(json2.encode([r.key, s.address.session, conversation]))
	saved := chord.read(r.root, area_scope, id) or { return error(unavailable) }
	mut grid := dashboard.new_area()
	if saved.revision > 0 {
		text := model.str_field(saved.docs, 'layout')
		if saved.docs.len != 1 || text.len !in 1 .. 65537 { return error(unavailable) }
		receipt := chord.lookup(r.root, area_scope, id, saved.revision.str(), model.sha(text)) or {
			return error(unavailable)
		}
		if !receipt.duplicate || receipt.revision != saved.revision { return error(unavailable) }
		raw := model.parse_json(text) or { return error(unavailable) }
		if !model.unique_json_keys(text, raw) { return error(unavailable) }
		grid = dashboard.read_area(raw) or { return error(unavailable) }
	}
	projected, complete := r.area_projection(s, grid, conversation)
	if !r.area_member(s, conversation) { return error(unavailable) }
	return AreaRecord{id, saved.revision, projected, complete}
}

fn (r &Runner) area_writable(s Conversation, conversation string, prior AreaRecord,
	next dashboard.SessionArea, expected int) bool {
	if !prior.complete || !r.area_member(s, conversation) { return false }
	_, old_ok := r.area_projection(s, prior.grid, conversation)
	_, new_ok := r.area_projection(s, next, conversation)
	g := r.binding.host.grant(s.address, 'edit_area', conversation)
	return contracts.area_commit(r.area_member(s, conversation), g.edit, old_ok && new_ok,
		r.binding.permitted(g, 'edit_area', false), expected, prior.revision)
}

// The empty conversation selects the main area. An alternate conversation
// must use the canonical positive decimal ID accepted by the coding route.
pub fn (p Workspace) area(id string, conversation string) !Area {
	mut r := p.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	s := r.state.get(id)!
	record := r.load_area(s, conversation)!
	return Area{ revision: record.revision, layout: record.grid.snapshot() }
}

// Only a current, fully visible snapshot is writable. Reload after a
// conflict or an uncertain result. A stale edit cannot create a new group.
pub fn (p Workspace) edit_area(id string, conversation string, expected int, change json2.Any) !Area {
	mut r := p.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	s := r.state.get(id)!
	prior := r.load_area(s, conversation)!
	if !prior.complete || expected != prior.revision { return error(unavailable) }
	move := prior.grid.move_area(change) or { return error(unavailable) }
	next := move.grid
	if !r.area_writable(s, conversation, prior, next, expected) { return error(unavailable) }
	if prior.grid == next { return Area{expected, next.snapshot(), move.focus, move.history, move.route} }
	layout := next.snapshot()
	text := model.encode(layout)
	owner := r
	result := chord.commit_checked(r.root, area_scope, prior.id, expected, (expected + 1).str(),
		model.sha(text), { 'layout': json2.Any(text) }, [], fn [owner, s, conversation, prior, next, expected] () ! {
		if !owner.area_writable(s, conversation, prior, next, expected) { return error(unavailable) }
	}) or { return error(unavailable) }
	if result.duplicate || result.revision != expected + 1
		|| !r.area_writable(s, conversation, prior, next, expected) {
		return error(unavailable)
	}
	return Area{result.revision, layout, move.focus, move.history, move.route}
}
