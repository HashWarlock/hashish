module dashboard

import hashish.internal.contracts

// Each prefix identifies one node. A nonempty value is the node's split
// (e.g. "x50"). An empty value marks a leaf. Every branch must agree on
// the split at every shared ancestor, independently of tile order.
fn pane_paths(panes map[string]string, visible map[string]bool) !map[string]string {
	mut nodes := map[string]string{}
	mut active := map[string]bool{}
	for id, path in panes {
		if !contracts.dashboard_pane(path.len) { return error('Invalid dashboard pane depth') }
		for i := 0; i < path.len; i += 4 {
			if !path[i + 1].is_digit() || !path[i + 2].is_digit()
				|| !contracts.dashboard_branch(path[i..i + 1], path[i + 1..i + 3].int(), path[i + 3..i + 4]) {
				return error('Invalid dashboard split')
			}
			parent := path[..i]
			split := path[i..i + 3]
			if parent in nodes && nodes[parent] != split {
				return error('Inconsistent dashboard split')
			}
			nodes[parent] = split
			if id in visible { active[path[..i + 4]] = true }
		}
		if path in nodes { return error('Duplicate pane or pane overlapping a split') }
		nodes[path] = ''
	}
	mut keep := map[string]bool{}
	for parent, split in nodes {
		if split == '' { continue }
		a := parent + split + 'a'
		b := parent + split + 'b'
		valid, retain := contracts.dashboard_siblings(a in nodes, b in nodes, a in active, b in active)
		if !valid { return error('Missing dashboard split sibling') }
		if retain { keep[parent] = true }
	}
	// Removing a divider promotes the surviving child's entire subtree
	// without changing the proportions of the splits below it.
	mut projected := map[string]string{}
	for id, path in panes {
		if id !in visible { continue }
		mut pane := ''
		for i := 0; i < path.len; i += 4 {
			if path[..i] in keep { pane += path[i..i + 4] }
		}
		projected[id] = pane
	}
	return projected
}
