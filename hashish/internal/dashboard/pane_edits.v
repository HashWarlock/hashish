module dashboard

struct PaneEdit {
	op        string
	pane      string
	group     string
	anchor    string
	direction string
	first     string
	second    string
	share     f64
	closed    []string
	tabs      []string
	focused   string
}

struct PaneOutcome {
	tree     PaneNode
	replaced string
	focus    string
}

fn (n PaneNode) zoom(target string) PaneNode {
	if n.axis == '' { return PaneNode{ ...n, zoomed: n.group == target } }
	return PaneNode{ ...n, children: n.children.map(it.zoom(target)) }
}

fn (n PaneNode) insert(group string, pane string, before string, pending bool) PaneNode {
	old := n.named(group) or { return n }
	mut tabs := old.tabs.filter(it != pane)
	mut pos := tabs.index(before)
	if before == pane { pos = old.tabs.index(pane) }
	if pos < 0 { pos = tabs.len }
	tabs.insert(pos, pane)
	return n.substitute(group, PaneNode{
		...old
		tabs:    tabs
		active:  pane
		pending: if pending && old.pending == '' { pane } else { old.pending }
	})
}

fn (n PaneNode) split(group string, pane string, edge string, pending bool, fresh string) PaneNode {
	old := n.named(group) or { return n }
	added := PaneNode{ group: fresh, tabs: [pane], active: pane, pending: if pending {
		pane
	} else {
		''
	} }
	prev := edge in ['left', 'top']
	split := PaneNode{
		axis:     if edge in ['left', 'right'] { 'row' } else { 'column' }
		sizes:    [0.5, 0.5]
		children: if prev { [added, old] } else { [old, added] }
	}
	return n.substitute(group, split).tidy() or { n }
}

// A closed active tab hands focus to the next surviving tab to the right,
// then to the closest one on the left. Access filtering prefers the first
// visible tab instead.
fn successor(order []string, id string, gone map[string]bool) string {
	pos := order.index(id)
	for i := pos + 1; i < order.len; i++ {
		if order[i] !in gone { return order[i] }
	}
	for i := pos - 1; i >= 0; i-- {
		if order[i] !in gone { return order[i] }
	}
	return ''
}

fn (n PaneNode) prune(gone []string, filtering bool) PaneNode {
	return n.without_tabs(tab_set(gone), filtering)
}

// Build membership once per edit, including a close of a whole group.
fn tab_set(ids []string) map[string]bool {
	mut gone := map[string]bool{}
	for id in ids { gone[id] = true }
	return gone
}

fn (n PaneNode) without_tabs(gone map[string]bool, filtering bool) PaneNode {
	if n.axis != '' { return PaneNode{ ...n, children: n.children.map(it.without_tabs(gone, filtering)) } }
	tabs := n.tabs.filter(it !in gone)
	active := if n.active in tabs {
		n.active
	} else if tabs.len == 0 {
		''
	} else if filtering {
		tabs[0]
	} else {
		successor(n.tabs, n.active, gone)
	}
	return PaneNode{ ...n, tabs: tabs, active: active, pending: if n.pending in tabs {
		n.pending
	} else {
		''
	} }
}

fn (n PaneNode) close_tabs(ids []string, focused string, fresh string) PaneOutcome {
	gone := tab_set(ids)
	next := n.without_tabs(gone, false).tidy() or { PaneNode{ group: fresh } }
	if focused !in gone { return PaneOutcome{ tree: next, focus: focused } }
	if group := n.containing(focused) {
		if row := next.named(group.group) { return PaneOutcome{ tree: next, focus: row.active } }
	}
	return PaneOutcome{ tree: next, focus: successor(n.order(), focused, gone) }
}

fn (n PaneNode) replace_tab(pane string, next string) PaneNode {
	if pane == next || n.containing(pane) == none { return n }
	tree := if n.containing(next) != none { n.prune([next], false).tidy() or { n } } else { n }
	row := tree.containing(pane) or { return n }
	return tree.substitute(row.group, PaneNode{
		...row
		tabs:    row.tabs.map(if it == pane { next } else { it })
		active:  if row.active == pane { next } else { row.active }
		pending: if row.pending == pane { next } else { row.pending }
	})
}

// A focus command follows its tab out of zoom. Plain activate preserves
// the host's zoom, including for edits in a background group.
fn (n PaneNode) focus_tab(pane string) PaneNode {
	row := n.containing(pane) or { return n }
	base := if row.zoomed { n } else { n.zoom('') }
	return base.substitute(row.group, PaneNode{ ...row, active: pane })
}

fn (n PaneNode) edit(e PaneEdit, fresh string) PaneOutcome {
	pane := e.pane
	keep := PaneOutcome{ tree: n }
	match e.op {
		'resize' { return PaneOutcome{ tree: n.resize(e.direction, e.first, e.second, e.share) } }
		'close' { return n.close_tabs(e.closed, e.focused, fresh) }
		'replace' { return PaneOutcome{ tree: n.replace_tab(pane, e.anchor) } }
		'zoom' {
			if pane == '' { return PaneOutcome{ tree: n.zoom('') } }
		}
		'seed' {
			return PaneOutcome{ tree: tab_group(e.tabs) }
		}
		'focus' {
			return PaneOutcome{ tree: n.focus_tab(pane) }
		}
		'tab' {
			if n.containing(pane) != none { return PaneOutcome{ tree: n.focus_tab(pane) } }
			return PaneOutcome{ tree: n.insert(e.group, pane, '', false).focus_tab(pane) }
		}
		'open', 'pending', 'activate' {
			if row := n.containing(pane) {
				return PaneOutcome{ tree: n.substitute(row.group, PaneNode{ ...row, active: pane }) }
			}
			if e.op == 'activate' { return keep }
			if e.op == 'open' {
				for group in n.groups() {
					if e.anchor == '' || e.anchor !in group.tabs {
						return PaneOutcome{ tree: n.insert(group.group, pane, '', false) }
					}
				}
				return PaneOutcome{ tree: n.split(n.groups()[0].group, pane, 'right', false, fresh) }
			}
			target := n.named(e.group) or { return keep }
			if target.pending != '' {
				return PaneOutcome{ tree: n.replace_tab(target.pending, pane), replaced: target.pending }
			}
			return PaneOutcome{ tree: n.insert(target.group, pane, '', true) }
		}
		else {}
	}
	row := n.containing(pane) or { return keep }
	match e.op {
		'keep' {
			if row.pending != pane { return keep }
			return PaneOutcome{ tree: n.substitute(row.group, PaneNode{ ...row, pending: '' }) }
		}
		'mark' {
			if row.pending == pane { return keep }
			marked := n.substitute(row.group, PaneNode{ ...row, pending: pane })
			if row.pending == '' { return PaneOutcome{ tree: marked } }
			return PaneOutcome{ tree: marked.close_tabs([row.pending], '', fresh).tree, replaced: row.pending }
		}
		'zoom' { return PaneOutcome{ tree: n.zoom(row.group) } }
		'move', 'split' {
			if n.named(e.group) == none { return keep }
			if e.group == row.group {
				if e.op == 'move' {
					return PaneOutcome{ tree: n.insert(row.group, pane, e.anchor, false) }
				}
				if row.tabs.len == 1 { return keep }
			}
			without := n.prune([pane], false).tidy() or { return keep }
			if e.op == 'move' {
				return PaneOutcome{ tree: without.insert(e.group, pane, e.anchor, row.pending == pane) }
			}
			return PaneOutcome{ tree: without.split(e.group, pane, e.direction, row.pending == pane, fresh) }
		}
		else { return keep }
	}
}
