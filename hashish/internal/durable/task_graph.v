module durable

// Data projection and commit decisions ported from Pi
// packages/durable/src/harness/task-graph.ts (MIT, docs/vroom/PI-LICENSE).
import math

const max_graph_id = i64(9_007_199_254_740_991)

pub struct TaskGraphSignal {
pub:
	signal string
	key    string
}

// Only fields allowed in the derived graph. The trusted adapter extracts
// the checkpoint's phase, signal names and keys, and outcome status.
pub struct TaskGraphState {
pub:
	status  string
	phase   string
	on      []i64
	policy  string
	until   ?f64
	signals []TaskGraphSignal
	outcome string
}

pub struct TaskGraphRecord {
pub:
	id              i64
	kind            string
	version         int
	conversation_id i64
	owner           i64
	background      bool
	abort_requested bool
	restart         bool
	state           TaskGraphState
}

pub struct TaskGraphConversation {
pub:
	id    i64
	owner i64
}

pub struct TaskGraphCommit {
pub:
	memory        bool
	tasks         []TaskGraphRecord
	conversations []TaskGraphConversation
}

pub struct TaskGraphDefinition {
pub:
	version int
	migrate bool
	// Failed migrations only for this exact installed definition.
	failed []i64
}

pub struct TaskGraphRegistry {
pub:
	unavailable bool
	definitions map[string]TaskGraphDefinition
}

pub struct TaskGraphNode {
pub:
	id              i64
	kind            string
	conversation_id i64
	owner           i64
	background      bool
	abort_requested bool
	state           TaskGraphState
	conversations   []i64
	blocked         string
}

pub struct TaskGraph {
pub:
	tasks map[i64]TaskGraphNode
}

pub enum TaskGraphAction {
	set
	remove
	conversations
	block
	unblock
}

// A set carries a node. The other operations carry only the field
// affected. More than one operation can address a task in one commit.
pub struct TaskGraphOp {
pub:
	kind          TaskGraphAction
	id            i64
	node          TaskGraphNode
	conversations []i64
	blocked       string
}

pub struct TaskGraphFrame {
pub:
	value TaskGraph
	ops   []TaskGraphOp
}

// The private table persists only what a registry refresh reads in
// addition to the visible node, even on a commit with no visible change.
struct TaskGraphSubject {
	version int
	restart bool
}

struct TaskGraphMount {
	value    TaskGraph
	subjects map[i64]TaskGraphSubject
}

fn graph_id(n i64) bool {
	return n > 0 && n <= max_graph_id
}

fn graph_state(state TaskGraphState) !TaskGraphState {
	match state.status {
		'pending', 'running' {
			return TaskGraphState{ status: state.status, phase: state.phase }
		}
		'waiting' {
			if state.policy !in ['any', 'failFast', 'allSettled'] || state.on.any(!graph_id(it)) {
				return error('Invalid task wait')
			}
			return TaskGraphState{ status: state.status, phase: state.phase, on: state.on.clone(), policy: state.policy }
		}
		'sleeping' {
			if deadline := state.until {
				if deadline < 0 || math.is_nan(deadline) || math.is_inf(deadline, 0) {
					return error('Invalid sleep deadline')
				}
			} else if state.signals.len == 0 {
				return error('Expected a sleep deadline or signal')
			}
			return TaskGraphState{ status: state.status, phase: state.phase, until: state.until, signals: state.signals.clone() }
		}
		'completing' {
			if state.outcome !in ['completed', 'failed', 'aborted', 'orphaned', 'faulted'] {
				return error('Invalid task outcome')
			}
			return TaskGraphState{ status: state.status, outcome: state.outcome }
		}
		else { return error('Invalid live task state') }
	}
}

// Scheduler.blockedReason and #fit. No migration code runs here.
fn graph_blocked(node TaskGraphNode, subject TaskGraphSubject, registry TaskGraphRegistry) string {
	if node.state.status in ['running', 'completing'] || (node.abort_requested && !subject.restart)
		|| registry.unavailable {
		return ''
	}
	def := registry.definitions[node.kind] or { return 'missing_task' }
	if def.version < subject.version { return 'task_too_old' }
	if def.version > subject.version && (!def.migrate || node.id in def.failed) {
		return 'migration_failed'
	}
	return ''
}

// Apply task changes before conversation creation regardless of publication
// order. Build into a fresh value so a failed commit leaves the prior view
// unchanged. All host input must be serialized in commit order.
fn (mount &TaskGraphMount) project(commit TaskGraphCommit, registry TaskGraphRegistry, initial bool) !(TaskGraphMount, []TaskGraphOp) {
	mut nodes := mount.value.tasks.clone()
	mut subjects := mount.subjects.clone()
	mut ops := []TaskGraphOp{}
	mut records := commit.tasks.clone()
	if initial { records.sort(a.id < b.id) }
	for record in records {
		id := record.id
		if !graph_id(id) { return error('Invalid graph task ID') }
		if record.state.status == 'terminal' {
			if initial || id !in nodes { continue }
			subjects.delete(id)
			nodes.delete(id)
			ops << TaskGraphOp{ kind: .remove, id: id }
			continue
		}
		if !graph_id(record.conversation_id) || record.kind == '' || record.version < 1
			|| (record.owner != 0 && (!graph_id(record.owner) || record.background))
			|| (record.restart && !record.abort_requested) {
			return error('Invalid graph task metadata')
		}
		previous := nodes[id] or { TaskGraphNode{} }
		if previous.id != 0 && (initial || previous.kind != record.kind || previous.owner != record.owner
			|| previous.background != record.background || previous.conversation_id != record.conversation_id) {
			return error('Conflicting graph task identity')
		}
		subject := TaskGraphSubject{record.version, record.restart}
		subjects[id] = subject
		projected := TaskGraphNode{
			id:              id
			kind:            record.kind
			conversation_id: record.conversation_id
			owner:           record.owner
			background:      record.background
			abort_requested: record.abort_requested
			state:           graph_state(record.state)!
			conversations:   previous.conversations
		}
		next := TaskGraphNode{ ...projected, blocked: graph_blocked(projected, subject, registry) }
		if previous == next { continue }
		nodes[id] = next
		if !initial { ops << TaskGraphOp{ kind: .set, id: id, node: next } }
	}
	mut created := map[i64][]i64{}
	for conversation in commit.conversations {
		if !graph_id(conversation.id) || (conversation.owner != 0 && !graph_id(conversation.owner)) {
			return error('Invalid graph conversation')
		}
		if conversation.owner in nodes {
			created[conversation.owner] << conversation.id
		}
	}
	for id, ids in created {
		node := nodes[id]
		mut owned := node.conversations.clone()
		owned << ids
		owned.sort()
		nodes[id] = TaskGraphNode{ ...node, conversations: owned }
		if !initial { ops << TaskGraphOp{ kind: .conversations, id: id, conversations: owned } }
	}
	graph := TaskGraph{ tasks: nodes }
	graph.ownership()!
	return TaskGraphMount{ value: graph, subjects: subjects }, ops
}

fn (mount &TaskGraphMount) refresh(registry TaskGraphRegistry) (TaskGraphMount, []TaskGraphOp) {
	mut ops := []TaskGraphOp{}
	mut nodes := mount.value.tasks.clone()
	for id, subject in mount.subjects {
		node := nodes[id]
		blocked := graph_blocked(node, subject, registry)
		if blocked == node.blocked { continue }
		nodes[id] = TaskGraphNode{ ...node, blocked: blocked }
		action := if blocked == '' { TaskGraphAction.unblock } else { TaskGraphAction.block }
		ops << TaskGraphOp{ kind: action, id: id, blocked: blocked }
	}
	return TaskGraphMount{ value: TaskGraph{ tasks: nodes }, subjects: mount.subjects.clone() }, ops
}
