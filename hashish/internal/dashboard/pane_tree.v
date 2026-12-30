module dashboard

// Vroom's grouped panes. Group IDs survive a reorder. Each split owns
// the relative shares of its immediate children. Updates copy only the
// changed paths and never mutate a caller's stored snapshot.
import hashish.internal.model { field, str_field, strings_any }
import json2
import math

const invalid_panes = 'Invalid Vroom pane layout'

struct PaneNode {
	group    string
	tabs     []string
	active   string
	pending  string
	zoomed   bool
	axis     string
	children []PaneNode
	sizes    []f64
}

fn tab_group(tabs []string) PaneNode {
	return PaneNode{ group: 'g1', tabs: tabs.clone(), active: tabs[0] or { '' } }
}

fn initial_panes() PaneNode {
	return tab_group([])
}

fn pane_string(id string) json2.Any {
	if id == '' { return json2.null }
	return id
}

fn (n PaneNode) json_tree() json2.Any {
	if n.axis == '' {
		mut obj := {
			'kind':      json2.Any('group')
			'paneGroup': n.group
			'tabs':      strings_any(n.tabs)
			'active':    pane_string(n.active)
			'pending':   pane_string(n.pending)
		}
		if n.zoomed { obj['zoomed'] = true }
		return obj
	}
	return {
		'kind':      json2.Any('split')
		'direction': n.axis
		'children':  n.children.map(it.json_tree())
		'sizes':     n.sizes.map(json2.Any(it))
	}
}

fn pane_number(raw json2.Any) !f64 {
	match raw {
		i8, i16, i32, int, i64, u8, u16, u32, u64, f32, f64 {}
		else { return error(invalid_panes) }
	}
	val := raw.f64()
	if math.is_nan(val) || math.is_inf(val, 0) { return error(invalid_panes) }
	return val
}

fn normalized_sizes(values []f64) []f64 {
	mut total := 0.0
	for val in values { total += val }
	return values.map(it / total)
}

struct PaneReader {
	// The persisted dashboard always uses 48. The pure reader also runs
	// the reference algorithm's 56-way split stress test in memory.
	max_tabs int = 48
mut:
	tabs   map[string]bool
	groups map[string]bool
	zoomed bool
	nodes  int
}

fn (mut r PaneReader) parse(raw json2.Any, depth int) !PaneNode {
	if depth > 24 || r.nodes >= 95 || raw !is map[string]json2.Any { return error(invalid_panes) }
	r.nodes++
	row := raw.as_map()
	match str_field(row, 'kind') {
		'group' {
			group := str_field(row, 'paneGroup')
			tabs := field(row, 'tabs')
			if group.len !in 1 .. 65 || group in r.groups || group.contains('\x00')
				|| tabs !is []json2.Any || tabs.as_array().len > r.max_tabs - r.tabs.len {
				return error(invalid_panes)
			}
			r.groups[group] = true
			mut names := []string{}
			for item in tabs.as_array() {
				if item !is string { return error(invalid_panes) }
				id := item.str()
				if id.len !in 1 .. 257 || id.contains('\x00') || id in r.tabs {
					return error(invalid_panes)
				}
				r.tabs[id] = true
				names << id
			}
			shown := str_field(row, 'active')
			pending := str_field(row, 'pending')
			zoom := field(row, 'zoomed')
			active := if shown in names {
				shown
			} else if names.len > 0 {
				names[0]
			} else {
				''
			}
			zoomed := zoom is bool && zoom && !r.zoomed && names.len > 0
			if zoomed { r.zoomed = true }
			return PaneNode{
				group:   group
				tabs:    names
				active:  active
				pending: if pending in names {
					pending
				} else {
					''
				}
				zoomed:  zoomed
			}
		}
		'split' {
			axis := str_field(row, 'direction')
			children := field(row, 'children')
			sizes := field(row, 'sizes')
			if axis !in ['row', 'column'] || children !is []json2.Any || sizes !is []json2.Any
				|| children.as_array().len > r.max_tabs || children.as_array().len != sizes.as_array().len {
				return error(invalid_panes)
			}
			mut nodes := []PaneNode{}
			mut shares := []f64{}
			for i, child in children.as_array() {
				part := sizes.as_array()[i] or { return error(invalid_panes) }
				share := pane_number(part)!
				if share <= 0 || share > 1e100 { return error(invalid_panes) }
				nodes << r.parse(child, depth + 1)!
				shares << share
			}
			if shares.len > 0 && normalized_sizes(shares).any(it <= 0) {
				return error(invalid_panes)
			}
			return PaneNode{ axis: axis, children: nodes, sizes: normalized_sizes(shares) }
		}
		else { return error(invalid_panes) }
	}
}

fn (mut reader PaneReader) read(value json2.Any) !PaneNode {
	raw := reader.parse(value, 0)!
	return raw.tidy() or { initial_panes() }
}

fn parse_panes(value json2.Any) !PaneNode {
	mut reader := PaneReader{}
	return reader.read(value)!
}

fn (n PaneNode) groups() []PaneNode {
	if n.axis == '' { return [n] }
	mut groups := []PaneNode{}
	for child in n.children { groups << child.groups() }
	return groups
}

fn (n PaneNode) order() []string {
	mut names := []string{}
	for row in n.groups() { names << row.tabs }
	return names
}

fn (n PaneNode) containing(pane string) ?PaneNode {
	for row in n.groups() {
		if pane in row.tabs { return row }
	}
	return none
}

fn (n PaneNode) named(group string) ?PaneNode {
	for row in n.groups() {
		if group == row.group { return row }
	}
	return none
}

fn (n PaneNode) substitute(group string, replacement PaneNode) PaneNode {
	if n.axis == '' {
		if n.group == group { return replacement }
		return n
	}
	return PaneNode{ ...n, children: n.children.map(it.substitute(group, replacement)) }
}

// Empty groups yield their space to the preceding sibling. Leading
// empty groups carry forward to the first survivor. Merge equal axes
// only after this redistribution so nested proportions are preserved.
fn (n PaneNode) tidy() ?PaneNode {
	if n.axis == '' {
		if n.tabs.len == 0 { return none }
		return n
	}
	mut live := []PaneNode{}
	mut shares := []f64{}
	mut leading := 0.0
	for i, child in n.children {
		if kept := child.tidy() {
			live << kept
			shares << n.sizes[i] + leading
			leading = 0.0
		} else if shares.len > 0 {
			shares[shares.len - 1] += n.sizes[i]
		} else {
			leading += n.sizes[i]
		}
	}
	if live.len == 0 { return none }
	if live.len == 1 { return live[0] }
	mut nodes := []PaneNode{}
	mut sizes := []f64{}
	for i, child in live {
		if child.axis == n.axis {
			nodes << child.children
			for part in child.sizes { sizes << part * shares[i] }
		} else {
			nodes << child
			sizes << shares[i]
		}
	}
	return PaneNode{ axis: n.axis, children: nodes, sizes: normalized_sizes(sizes) }
}
