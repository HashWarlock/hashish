module durable

// Pi Scheduler.#walkDown and #waitCycle on a materialized live view.
// Positive keys are tasks, negative keys conversations. No recursion.
struct TaskGraphTree {
	children map[i64][]i64
}

fn (g &TaskGraph) ownership() !TaskGraphTree {
	mut parents := map[i64]i64{}
	mut children := map[i64][]i64{}
	for id, node in g.tasks {
		if !graph_id(id) || id != node.id || !graph_id(node.conversation_id)
			|| (node.owner != 0 && !graph_id(node.owner)) {
			return error('Invalid task identity')
		}
		parent := if node.owner == 0 { -node.conversation_id } else { node.owner }
		parents[id] = parent
		children[parent] << id
		for conversation in node.conversations {
			if !graph_id(conversation) || -conversation in parents {
				return error('Invalid or repeated conversation owner')
			}
			parents[-conversation] = id
			children[id] << -conversation
		}
	}
	// Each vertex is colored once. An active chain may end at an
	// absent owner because terminal tasks are outside this view.
	mut visited := map[i64]i64{}
	for start, _ in g.tasks {
		mut cursor := start
		for (cursor in parents) {
			if prior := visited[cursor] {
				if prior == start { return error('Cyclic task ownership') }
				break
			}
			visited[cursor] = start
			cursor = parents[cursor]
		}
	}
	return TaskGraphTree{ children: children }
}

fn (g &TaskGraph) walk(tree TaskGraphTree, start i64, cross_background bool, walked map[i64]bool) []i64 {
	mut found := []i64{}
	mut stack := [start]
	for stack.len > 0 {
		cursor := stack.pop()
		for child in tree.children[cursor] {
			if child < 0 {
				stack << child
				continue
			}
			if !cross_background && g.tasks[child].background { continue }
			found << child
			if child !in walked { stack << child }
		}
	}
	return found
}

// Owned work includes task-owned children and work in owned conversations.
// A background task excludes its ordinary subtree unless requested.
pub fn (g &TaskGraph) descendants(id i64, cross_background bool) ![]i64 {
	if id !in g.tasks { return error('Unknown graph task') }
	return g.walk(g.ownership()!, id, cross_background, {})
}

// Return a path from a proposed join target to the waiter. A nonempty
// path would close a wait cycle. Traversal is limited to this live view.
pub fn (g &TaskGraph) wait_cycle(waiter i64, on []i64) ![]i64 {
	if waiter !in g.tasks || on.any(!graph_id(it)) { return error('Invalid graph wait') }
	tree := g.ownership()!
	mut via := map[i64]i64{}
	mut walked := map[i64]bool{}
	mut stack := []i64{}
	for id in on {
		if id in via { continue }
		via[id] = 0
		stack << id
	}
	for stack.len > 0 {
		id := stack.pop()
		if id == waiter {
			mut path := []i64{}
			mut cursor := id
			for cursor != 0 {
				path << cursor
				cursor = via[cursor]
			}
			return path.reverse()
		}
		node := g.tasks[id] or { continue }
		if node.state.status == 'waiting' && !node.abort_requested {
			for other in node.state.on {
				if other in via { continue }
				via[other] = id
				stack << other
			}
		}
		if id in walked { continue }
		walked[id] = true
		for other in g.walk(tree, id, false, walked) {
			walked[other] = true
			if other in via { continue }
			via[other] = id
			stack << other
		}
	}
	return []
}
