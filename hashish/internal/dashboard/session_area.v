module dashboard

// Pi coding/area-grid.ts (MIT, docs/vroom/PI-LICENSE). A layout holds
// view descriptors only. It grants no authority to load their contents.
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { field, str_field, strings_any }
import json2

const transcript_id = 'transcript'

struct AreaView {
	kind  string
	key   string
	tabs  string
	piece []string
}

pub struct SessionArea {
	tree   PaneNode
	views  map[string]AreaView
	last   string
	unseen []string
	recent []string
}

pub fn new_area() SessionArea {
	return SessionArea{ tree: tab_group([transcript_id]) }
}

fn area_text(text string, limit int) bool {
	return text.len <= limit && !text.contains_u8(0) && utf8.validate_str(text)
}

fn area_list(raw json2.Any) ![]string {
	if raw !is []json2.Any || raw.as_array().len > 48 { return error(invalid_panes) }
	mut out := []string{}
	for part in raw.as_array() {
		if part !is string || !area_text(part.str(), 1024) { return error(invalid_panes) }
		out << part.str()
	}
	return out
}

// Encode each route segment independently, as encodeURIComponent does.
// An escaped slash inside a segment is distinct from a path separator.
fn area_segment(text string) string {
	mut out := []u8{cap: text.len}
	for b in text.bytes() {
		if b.is_alnum() || b in [u8(45), 95, 46, 33, 126, 42, 39, 40, 41] {
			out << b
		} else {
			out << `%`
			out << '0123456789ABCDEF'[b >> 4]
			out << '0123456789ABCDEF'[b & 15]
		}
	}
	return out.bytestr()
}

fn area_start(head string, rest []string) []string {
	mut out := [head]
	out << rest
	return out
}

fn (v AreaView) pane() string {
	if v.kind == 'thing' { return 'thing:' + v.key }
	if v.tabs == 'one' { return 'side:' + v.key }
	return 'side:' + area_start(v.key, v.piece.map(area_segment(it))).join('/')
}

fn area_view(raw json2.Any) !AreaView {
	if raw !is map[string]json2.Any { return error(invalid_panes) }
	obj := raw.as_map()
	kind := str_field(obj, 'kind')
	key := str_field(obj, kind)
	if kind !in ['thing', 'part'] || key == '' || !area_text(key, 256) { return error(invalid_panes) }
	tabs := if kind == 'thing' { '' } else if 'tabs' in obj { str_field(obj, 'tabs') } else { 'one' }
	if kind == 'part' && tabs !in ['one', 'each'] { return error(invalid_panes) }
	view := AreaView{kind, key, tabs, area_list(field(obj, 'piece'))!}
	if view.pane().len > 256 { return error(invalid_panes) }
	return view
}

fn (v AreaView) value() json2.Any {
	mut data := {
		'kind': json2.Any(v.kind)
		'piece': json2.Any(strings_any(v.piece))
	}
	data[v.kind] = v.key
	if v.kind == 'part' { data['tabs'] = v.tabs }
	return data
}

pub fn (a SessionArea) snapshot() json2.Any {
	mut views := map[string]json2.Any{}
	for id, view in a.views { views[id] = view.value() }
	return {
		'tree': a.tree.json_tree()
		'views': json2.Any(views)
		'lastThing': pane_string(a.last)
		'unseen': json2.Any(strings_any(a.unseen))
		'recent': json2.Any(strings_any(a.recent))
	}
}

fn area_history(raw json2.Any, tree PaneNode, unique bool) []string {
	mut out := []string{}
	if raw is []json2.Any {
		panes := tab_set(tree.order())
		for id in raw.as_array() {
			if id is string && id.str() in panes && (!unique || id.str() !in out) {
				out << id.str()
			}
		}
	}
	return out
}

fn (tree PaneNode) dimensions() (int, int) {
	mut count, mut depth := 1, 0
	for child in tree.children {
		n, d := child.dimensions()
		count += n
		if d >= depth { depth = d + 1 }
	}
	return count, depth
}

fn (a SessionArea) checked() !SessionArea {
	nodes, depth := a.tree.dimensions()
	if !contracts.area_shape(a.tree.containing(transcript_id) != none, a.tree.order().len,
		nodes, depth, model.encode(a.snapshot()).len) {
		return error(invalid_panes)
	}
	return a
}

// A page slot can predate per-file tabs, pending tabs or focus history.
// Discard stale descriptors and dangling references. Never synthesize a
// missing transcript in an existing record.
pub fn read_area(raw json2.Any) !SessionArea {
	if raw !is map[string]json2.Any { return error(invalid_panes) }
	row := raw.as_map()
	items := field(row, 'views')
	if items !is map[string]json2.Any { return error(invalid_panes) }
	parsed := parse_panes(field(row, 'tree'))!
	mut views := map[string]AreaView{}
	for id in parsed.order() {
		if id == transcript_id { continue }
		view := area_view(field(items.as_map(), id)) or { continue }
		if contracts.area_retained(false, true, view.pane() == id, true) { views[id] = view }
	}
	tree := parsed.visible_tree(tab_set(area_start(transcript_id, views.keys())))
	last := str_field(row, 'lastThing')
	return SessionArea{
		tree: tree
		views: views
		last: if tree.named(last) != none { last } else { '' }
		unseen: area_history(field(row, 'unseen'), tree, false)
		recent: area_history(field(row, 'recent'), tree, true)
	}.checked()
}

// Only the host constructs the predicate. Rebuild the projection without
// disclosing hidden names, paths, group IDs or previous focus.
pub fn (a SessionArea) project_area(allow fn (json2.Any) bool) (SessionArea, bool) {
	mut kept := map[string]AreaView{}
	for id, view in a.views {
		if contracts.area_retained(false, true, view.pane() == id, allow(view.value())) {
			kept[id] = view
		}
	}
	if kept.len == a.views.len { return a, true }
	allowed := tab_set(area_start(transcript_id, kept.keys()))
	tree := a.tree.visible_tree(allowed)
	return SessionArea{
		tree: tree
		views: kept
		last: if tree.named(a.last) != none { a.last } else { '' }
		unseen: a.unseen.filter(it in allowed)
		recent: a.recent.filter(it in allowed)
	}, false
}
