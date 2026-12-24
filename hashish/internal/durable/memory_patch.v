module durable

// A detached write set for Pi's MemoryStorage.prepareCommit. See
// docs/vroom/PI-LICENSE. The existing replay validator mutates its private
// projection on the way to a refusal. Give it only the rows it can touch.
// Preparation never changes the live indexes, budgets or document metadata.
import hashish.internal.model { field, str_field }
import json2

struct MemoryDraft {
	base i64
mut:
	writes []json2.Any
	part      JsonlState
	addresses map[string]bool
	requests  map[string]bool
}

fn (mut d MemoryDraft) address(s &JsonlState, key string) {
	d.addresses[key] = true
	if id := s.current[key] { d.part.current[key] = id }
}

fn (mut d MemoryDraft) request(s &JsonlState, row map[string]json2.Any) {
	key := indexed_request(row) or { return }
	d.requests[key] = true
	if id := s.lookup.requests[key] { d.part.lookup.requests[key] = id }
}

fn (mut d MemoryDraft) seed(s &JsonlState, op map[string]json2.Any) ! {
	kind := str_field(op, 'type')
	mut id := i64(0)
	match kind {
		'conversation', 'entry', 'task', 'submission' {
			query_keys(op, ['type', 'value'])!
			value := query_object(op, 'value')!
			id = query_id(value, 'id')!
			if kind == 'submission' {
				if old := s.submissions[id] {
					d.part.submissions[id] = old
					d.request(s, old.as_map())
				}
				d.request(s, value)
			}
		}
		'document.create' {
			query_keys(op, ['type', 'record', 'content'])!
			record := query_object(op, 'record')!
			jsonl_create_record(record)!
			id = query_id(record, 'id')!
			content := query_object(op, 'content')!
			if str_field(content, 'kind') != 'base' { return error(jsonl_bad_state) }
			key, _ := jsonl_address(record)!
			d.address(s, key)
		}
		'document.retire', 'document.change' {
			if kind == 'document.retire' {
				query_keys(op, ['type', 'id'])!
			} else {
				query_keys(op, ['type', 'id', 'content'])!
			}
			id = query_id(op, 'id')!
			if doc := s.documents[id] {
				// Retirement adds a field to the record. The Chord editor
				// treats the value tree as immutable.
				d.part.documents[id] = JsonlDocument{ ...doc, record: doc.record.clone() }
				d.part.lifetimes[id] = s.lifetimes[id] or { return error(jsonl_bad_state) }
				d.address(s, doc.address)
			}
		}
		else { return error(jsonl_bad_state) }
	}
	if owner := s.claimed[id] { d.part.claimed[id] = owner }
}

fn (s &JsonlState) draft(input []json2.Any, seq i64, mut copies JsonlCopyBudget) !MemoryDraft {
	// Limit depth before copying values supplied by a native caller.
	mut budget := s.budget
	if !budget.accepts(input, 0) { return error(recovery_limit) }
	writes := s.resolve_copies(input, mut copies)!
	mut d := MemoryDraft{
		base: s.seq
		// Borrow the input for synchronous admission. Replay owns all
		// retained records. A longer-lived preparation takes a private
		// snapshot before control returns to the caller.
		writes: writes
		part: JsonlState{ seq: s.seq, budget: s.budget, edits: s.edits }
	}
	for raw in d.writes {
		if raw !is map[string]json2.Any { return error(jsonl_bad_state) }
		d.seed(s, raw.as_map())!
	}
	d.part.replay(d.writes, seq)!
	return d
}

// Everything that can refuse has run. The caller checks the base sequence
// before installing the patch. Appending only newly validated revisions
// keeps the cost of a change independent of the length of earlier history.
fn (mut s JsonlState) install(d &MemoryDraft) {
	part := d.part
	for id, kind in part.claimed { s.claimed[id] = kind }
	for id, row in part.conversations { s.conversations[id] = row }
	for id, row in part.entries { s.entries[id] = row }
	for id, seq in part.lookup.commits { s.lookup.commits[id] = seq }
	for id, row in part.tasks { s.tasks[id] = row }
	for id, row in part.submissions { s.submissions[id] = row }
	for key, _ in d.requests {
		if id := part.lookup.requests[key] {
			s.lookup.requests[key] = id
		} else {
			s.lookup.requests.delete(key)
		}
	}
	for key, _ in d.addresses {
		if id := part.current[key] {
			s.current[key] = id
		} else {
			s.current.delete(key)
		}
	}
	for id, life in part.lifetimes {
		s.lifetimes[id] = life
		if life.retired != 0 { s.documents.delete(id) }
	}
	for id, doc in part.documents { s.documents[id] = doc }
	for key, ids in part.by_address { s.by_address[key] << ids }
	for id, revisions in part.revisions { s.revisions[id] << revisions }
	s.budget = part.budget
	s.edits = part.edits
	s.seq = part.seq
}
