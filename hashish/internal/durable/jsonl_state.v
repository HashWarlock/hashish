module durable

// Recovery projection of Pi packages/durable/src/storage/memory.ts.
// See docs/vroom/PI-LICENSE. A failed replay invalidates this private state.
// Only complete, joined commits can reach it. A document.copy has already
// become a document.create before Pi writes the marker.
import hashish.internal.chord
import hashish.internal.model { encode, field, str_field }
import json2

const jsonl_bad_state = 'Invalid Durable JSONL state'
const jsonl_delta_work = 67_108_864

struct JsonlState {
mut:
	seq           i64
	claimed       map[i64]string
	conversations map[i64]json2.Any
	entries       map[i64]json2.Any
	tasks         map[i64]json2.Any
	submissions   map[i64]json2.Any
	documents     map[i64]JsonlDocument
	current       map[string]i64
	budget        JsonlBudget = JsonlBudget{ values: recovery_max_values, bytes: recovery_max_bytes }
	work          i64         = jsonl_delta_work
}

struct JsonlDocument {
mut:
	record  map[string]json2.Any
	address string
	version i64
	value   json2.Any = json2.null
	deltas  int
}

struct JsonlDocAction {
mut:
	create  map[string]json2.Any
	content map[string]json2.Any
	retire  bool
}

// Keep IDs reserved after retirement. Only task and submission records can
// be updated in place, including several times in the same commit.
fn (mut s JsonlState) claim(value json2.Any, kind string) !i64 {
	if !jsonl_identity(value) { return error(jsonl_bad_state) }
	id := field(value.as_map(), 'id').i64()
	if previous := s.claimed[id] {
		if kind !in ['task', 'submission'] || previous != kind { return error(jsonl_bad_state) }
	}
	s.claimed[id] = kind
	return id
}

fn (mut s JsonlState) store_record(kind string, value json2.Any) ! {
	id := s.claim(value, kind)!
	match kind {
		'conversation' {
			if 'owner' in value.as_map() && field(value.as_map(), 'owner') is json2.Null {
				return error(jsonl_bad_state)
			}
			s.conversations[id] = tail_snapshot(value)
		}
		'entry' { s.entries[id] = tail_snapshot(value) }
		'task' {
			state := field(value.as_map(), 'state')
			if state !is map[string]json2.Any || str_field(state, 'status') !in [
				'pending',
				'running',
				'waiting',
				'sleeping',
				'completing',
				'terminal',
			] {
				return error(jsonl_bad_state)
			}
			s.tasks[id] = tail_snapshot(value)
		}
		'submission' {
			if str_field(value.as_map(), 'status') !in ['queued', 'placed', 'done', 'unanswered'] {
				return error(jsonl_bad_state)
			}
			s.submissions[id] = tail_snapshot(value)
		}
		else { return error(jsonl_bad_state) }
	}
}

// Address identity is independent of extra scope fields and insertion order.
// Omission of a family key is distinct from the empty string.
fn jsonl_address(record map[string]json2.Any) !string {
	scope := field(record, 'scope')
	if scope !is map[string]json2.Any || field(record, 'kind') !is string || 'retiredAt' in record {
		return error(jsonl_bad_state)
	}
	kind := str_field(scope, 'kind')
	mut parts := [field(record, 'kind'), json2.Any(kind)]
	if kind in ['conversation', 'task'] {
		name := kind + 'Id'
		if !jsonl_integer(scope, name, -jsonl_safe_max) { return error(jsonl_bad_state) }
		parts << json2.Any(field(scope, name).i64())
	} else if kind != 'session' {
		return error(jsonl_bad_state)
	}
	if key := record['key'] {
		if key !is string { return error(jsonl_bad_state) }
		parts << key
	}
	return encode(parts)
}

// Durable stores literal Chord Op tuples. The more permissive WireOp
// dictionary and path elision are confined to the transport codec.
fn jsonl_literal_op(raw json2.Any) bool {
	if raw !is []json2.Any { return false }
	value := raw.as_array()
	if value.len < 2 || value[0] !is string { return false }
	verb := value[0].str()
	if verb == 'r' { return value.len == 2 }
	if value[1] !is []json2.Any { return false }
	return match verb {
		'd' { value.len == 2 }
		's', 'a', 't', 'm' { value.len == 3 }
		'p' { value.len == 5 }
		else { false }
	}
}

// A short append can repeatedly copy a large document. Charge the sum of
// key/string bytes and JSON nodes of the input tree and edits per operation
// across the entire replay, including empty batches that traverse the base.
fn (mut s JsonlState) apply_edits(base json2.Any, ops []json2.Any) !json2.Any {
	if ops.len > 512 || !ops.all(jsonl_literal_op(it)) { return error(jsonl_bad_state) }
	mut budget := JsonlBudget{ values: recovery_max_values, bytes: recovery_max_bytes }
	if !budget.accepts(base, 0) || !budget.accepts(ops, 0) { return error(jsonl_bad_state) }
	size := recovery_max_bytes - budget.bytes + recovery_max_values - budget.values
	cost := i64(size) * int_max(1, ops.len)
	if cost > s.work { return error(jsonl_bad_state) }
	s.work -= cost
	result := chord.apply_delta(base, ops) or { return error(jsonl_bad_state) }
	if result !is map[string]json2.Any { return error(jsonl_bad_state) }
	return result
}

fn (mut s JsonlState) apply_actions(actions map[i64]JsonlDocAction, seq i64) ! {
	// Free retiring addresses first. Replacement may precede retirement
	// in the same batch. A create plus retire never occupies its address.
	for id, action in actions {
		if action.create.len == 0 {
			previous := s.documents[id] or { return error(jsonl_bad_state) }
			if action.retire { s.current.delete(previous.address) }
		}
	}
	for id, action in actions {
		mut doc := JsonlDocument{}
		if action.create.len > 0 {
			doc.record = tail_snapshot(action.create).as_map()
			doc.record['createdAt'] = seq
			doc.address = jsonl_address(doc.record)!
			if !action.retire {
				if doc.address in s.current { return error(jsonl_bad_state) }
				s.current[doc.address] = id
			}
		} else {
			doc = s.documents[id] or { return error(jsonl_bad_state) }
		}
		if action.content.len > 0 {
			version := field(action.content, 'version').i64()
			if str_field(action.content, 'kind') == 'base' {
				doc.version = version
				doc.value = tail_snapshot(field(action.content, 'value'))
				doc.deltas = 0
			} else {
				if doc.version != version { return error(jsonl_bad_state) }
				ops := tail_snapshot(field(action.content, 'ops')).as_array()
				doc.value = s.apply_edits(doc.value, ops)!
				doc.deltas++
			}
		}
		if action.retire {
			s.documents.delete(id)
		} else {
			s.documents[id] = doc
		}
	}
}

fn (mut s JsonlState) replay(writes []json2.Any, seq i64) ! {
	if seq <= s.seq || seq > jsonl_safe_max || !s.budget.accepts(writes, 0) {
		return error(jsonl_bad_state)
	}
	mut actions := map[i64]JsonlDocAction{}
	for raw in writes {
		if raw !is map[string]json2.Any { return error(jsonl_bad_state) }
		kind := str_field(raw, 'type')
		if kind in ['conversation', 'entry', 'task', 'submission'] {
			s.store_record(kind, field(raw, 'value'))!
			continue
		}
		creating := kind == 'document.create'
		mut id := i64(0)
		if creating {
			id = s.claim(field(raw, 'record'), 'document')!
		} else if kind in ['document.change', 'document.retire'] && jsonl_identity(raw) {
			id = field(raw, 'id').i64()
		} else {
			return error(jsonl_bad_state)
		}
		mut action := actions[id] or { JsonlDocAction{} }
		if kind == 'document.retire' {
			if action.retire { return error(jsonl_bad_state) }
			action.retire = true
		} else {
			content := field(raw, 'content')
			if action.content.len != 0 || !jsonl_content(content) { return error(jsonl_bad_state) }
			action.content = content.as_map()
			if creating { action.create = field(raw, 'record').as_map() }
		}
		actions[id] = action
	}
	s.apply_actions(actions, seq)!
	s.seq = seq
}

fn (s JsonlState) counts() map[string]json2.Any {
	return {
		'conversations': json2.Any(s.conversations.len)
		'entries':       s.entries.len
		'tasks':         s.tasks.len
		'submissions':   s.submissions.len
		'documents':     s.documents.len
	}
}

fn jsonl_ordered(table map[i64]json2.Any) []json2.Any {
	mut ids := table.keys()
	ids.sort()
	return ids.map(tail_snapshot(table[it] or { json2.Any(json2.null) }))
}

// Synthetic comparison tests only. Never expose transcript data in a
// recovery report. Conserve the same ownership boundary on reads as writes.
fn (s JsonlState) snapshot() json2.Any {
	mut docs := []json2.Any{cap: s.documents.len}
	mut ids := s.documents.keys()
	ids.sort()
	for id in ids {
		doc := s.documents[id]
		docs << json2.Any({
			'record':          tail_snapshot(doc.record)
			'version':         json2.Any(doc.version)
			'value':           tail_snapshot(doc.value)
			'deltasSinceBase': json2.Any(doc.deltas)
		})
	}
	return {
		'conversations': json2.Any(jsonl_ordered(s.conversations))
		'entries':       json2.Any(jsonl_ordered(s.entries))
		'tasks':         json2.Any(jsonl_ordered(s.tasks))
		'submissions':   json2.Any(jsonl_ordered(s.submissions))
		'documents':     json2.Any(docs)
	}
}
