module durable

// Pi packages/durable/src/harness/{harness,agent}.ts. See docs/vroom/PI-LICENSE.
// Callbacks see a detached draft, never the store, its handles or other rooms.
import hashish.internal.contracts
import hashish.internal.model { field }
import json2
import rand

const conversation_docs = ['pi.live', 'pi.inbox', 'pi.usage', 'pi.provider', 'pi.agent',
	'vroom.metadata']

pub struct ConversationOptions {
pub:
	agent      map[string]json2.Any
	init       ?fn (json2.Any) !json2.Any
	owner_task i64
}

struct ConversationDraft {
	room   i64
	parent i64
	source i64
	owner  i64
	task   i64
	record map[string]json2.Any
mut:
	edited bool
	docs   map[string]json2.Any
}

fn (r &ConversationRunner) permitted(d &ConversationDraft) bool {
	if !r.allows('create', d.room) || !r.allows('read', d.room) { return false }
	if d.parent != 0 && (!r.allows('fork', d.parent) || !r.allows('read', d.parent)
		|| !r.allows('read', d.source)) {
		return false
	}
	if d.task != 0 && (!r.allows('owner', d.task) || !r.allows('read', d.owner)) { return false }
	r.gate.lock()
	defer { r.gate.unlock() }
	return !r.closed
}

fn (r &ConversationRunner) draft(room i64, parent i64, at i64, task i64) !ConversationDraft {
	mut record := {
		'id': json2.Any(room)
	}
	mut owner := i64(0)
	mut source := i64(0)
	mut point := i64(0)
	if task < 0 { return error(agent_invalid) }
	if task > 0 {
		if !r.allows('owner', task) { return error(agent_invalid) }
		row := r.store.owner.projection.memory.state.tasks[task] or { return error(agent_invalid) }
		owner = query_id(row.as_map(), 'conversationId')!
		record['owner'] = {
			'conversationId': json2.Any(owner)
			'taskId':         task
		}
	}
	if parent != 0 {
		if !r.allows('fork', parent) || !r.allows('read', parent) { return error(agent_invalid) }
		// An inherited entry belongs to its original writer, even for a nested fork.
		row := r.store.query({
			'op':             json2.Any('entry')
			'id':             at
			'conversationId': parent
		})!
		if row is map[string]json2.Any {
			source = query_id(query_object(row, 'entry')!, 'conversationId')!
			point = contracts.agent_point(true, source, query_id(row, 'commitSeq')!, r.sequence())
		}
		record['parent'] = {
			'conversationId': json2.Any(parent)
			'at':             at
		}
	}
	empty := map[string]json2.Any{}
	mut d := ConversationDraft{
		room:   room
		parent: parent
		source: source
		task:   task
		owner:  owner
		record: record
		docs:   {
			'pi.live':        json2.Any(empty)
			'pi.inbox':       {
				'items': json2.Any([]json2.Any{})
			}
			'pi.usage':       {
				'models': json2.Any(empty)
				'tools':  empty
			}
			'pi.provider':    {
				'sessionId': json2.Any(rand.uuid_v7())
			}
			'pi.agent':       empty
			'vroom.metadata': empty
		}
	}
	match contracts.agent_origin(parent != 0, point > 0, task > 0, owner > 0, r.permitted(d)) {
		1 {}
		2 {
			_, agent := r.document(owner, 'pi.agent', -1)!
			d.docs['pi.agent'] = agent
		}
		3 {
			for name in ['pi.agent', 'vroom.metadata'] {
				_, value := r.document(source, name, point)!
				d.docs[name] = value
			}
		}
		else { return error(agent_invalid) }
	}
	return d
}

fn (r &ConversationRunner) ready(d &ConversationDraft, hooks []string) bool {
	if !r.permitted(d) || (d.edited && !r.allows('configure', d.room)) { return false }
	for name in hooks {
		if !r.host.authorize('hook', name) { return false }
	}
	r.host.resolve(d.docs['pi.agent'] or { return false }) or { return false }
	return true
}

fn (mut d ConversationDraft) apply(hook ConversationHook) ! {
	input := tail_snapshot({
		'conversation': json2.Any(d.record)
		'documents':    d.docs
	})
	change := hook.apply(input)!
	if change is json2.Null { return }
	patch := agent_object(change)!
	query_keys(patch, ['metadata', 'agent'])!
	if 'agent' in patch {
		d.edited = true
		d.docs['pi.agent'] = agent_change(d.docs['pi.agent']!, field(patch, 'agent'))!
	}
	if 'metadata' in patch {
		d.docs['vroom.metadata'] = tail_snapshot(agent_object(field(patch, 'metadata'))!)
	}
}

fn (s ConversationSession) make(root bool, parent i64, at i64, options ConversationOptions) !i64 {
	mut r := s.owner
	r.begin()!
	defer { r.finish() }
	if root && options.owner_task != 0 { return error(agent_invalid) }
	start := r.sequence()
	p := r.store.owner.projection
	if root && 1 in p.memory.state.conversations {
		r.snapshot(1)!
		return 1
	}
	id := if root { i64(1) } else { p.next }
	first := if root { p.next } else { p.next + 1 }
	patch := tail_snapshot(agent_object(options.agent)!)
	mut d := r.draft(id, parent, at, options.owner_task)!
	d.edited = options.agent.len > 0
	mut hooks := []string{}
	mut stage := contracts.agent_stage(1, r.ready(d, hooks))
	for stage > 0 && stage < 5 {
		match stage {
			2 {
				for hook in r.host.created {
					hooks << hook.name
					if !r.ready(d, hooks) { return error(agent_invalid) }
					d.apply(hook)!
				}
			}
			3 { d.docs['pi.agent'] = agent_change(d.docs['pi.agent']!, patch)! }
			4 {
				if init := options.init {
					hooks << 'init'
					if !r.ready(d, hooks) { return error(agent_invalid) }
					d.apply(ConversationHook{ name: 'init', apply: init })!
				}
			}
			else { return error(agent_invalid) }
		}
		stage = contracts.agent_stage(stage, r.ready(d, hooks))
	}
	if stage == 0 { return error(agent_invalid) }
	mut writes := [json2.Any({
		'type':  json2.Any('conversation')
		'value': d.record
	})]
	for index, name in conversation_docs {
		writes << agent_create_document(id, first + index, name, d.docs[name]!)
	}
	r.commit(stage, start, r.ready(d, hooks), writes)!
	return id
}

pub fn (s ConversationSession) root(options ConversationOptions) !i64 {
	return s.make(true, 0, 0, options) or { return error(agent_invalid) }
}

pub fn (s ConversationSession) create(options ConversationOptions) !i64 {
	return s.make(false, 0, 0, options) or { return error(agent_invalid) }
}

pub fn (s ConversationSession) fork(parent i64, at i64, options ConversationOptions) !i64 {
	if parent <= 0 || at <= 0 { return error(agent_invalid) }
	return s.make(false, parent, at, options) or { return error(agent_invalid) }
}
