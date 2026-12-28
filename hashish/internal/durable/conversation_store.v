module durable

// A dedicated, private Pi Durable stream. Entry commit numbers and
// rewindable documents share the same Chord transaction and lineage.
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { encode, field }
import json2
import sync

@[noinit]
pub struct ConversationSession {
	owner &ConversationRunner
}

struct ConversationRunner {
	store ChordStore
	host  ConversationHost
mut:
	gate   &sync.Mutex = sync.new_mutex()
	lease  chord.WorkerLock
	closed bool
	busy   bool
	feeds  map[i64]&LocalIndex
	wake   i64
}

pub fn open_conversations(root string, name string, mode string, owner string, host ConversationHost) !ConversationSession {
	if mode !in ['create', 'write'] || !host.authorize('session', name) {
		return error(agent_invalid)
	}
	bound := host.bind()!
	valid := new_store_owner(root, name, mode, owner)!
	mut lease := chord.lock_worker(valid.root, 'durable', name, 'conversations', 'local')!
	store := open_chord_store(valid.root, name, mode, owner) or {
		lease.release()
		return error(agent_invalid)
	}
	return ConversationSession{&ConversationRunner{ store: store, host: bound, lease: lease }}
}

fn (r &ConversationRunner) allows(action string, id i64) bool {
	return r.host.authorize('session', r.store.owner.name) && r.host.authorize(action, id.str())
}

fn (mut r ConversationRunner) begin() ! {
	if !r.host.authorize('session', r.store.owner.name) { return error(agent_invalid) }
	r.gate.lock()
	defer { r.gate.unlock() }
	if r.closed || r.busy { return error(agent_invalid) }
	r.busy = true
}

// Retire subscriptions before releasing the writer. Deliver the final
// notification outside the mutex so a search host can drop the feed.
fn (mut r ConversationRunner) release_and_unlock() {
	indexes := r.feeds.values()
	r.feeds.clear()
	r.store.close()
	r.lease.release()
	r.gate.unlock()
	for index in indexes { index.changed() }
}

fn (mut r ConversationRunner) finish() {
	r.gate.lock()
	r.busy = false
	room := r.wake
	r.wake = 0
	if r.closed {
		r.release_and_unlock()
		return
	}
	if index := r.feeds[room] {
		// A derived reader must never run under the commit gate.
		r.gate.unlock()
		index.changed()
		return
	}
	r.gate.unlock()
}

// A hook may close its own session. The worker holds the lease until
// the hook returns and the in-flight draft has been discarded.
pub fn (s ConversationSession) close() {
	mut r := s.owner
	r.gate.lock()
	if !r.closed {
		r.closed = true
		if !r.busy {
			r.release_and_unlock()
			return
		}
	}
	r.gate.unlock()
}

fn (r &ConversationRunner) sequence() i64 {
	return r.store.owner.projection.memory.state.seq
}

fn (mut r ConversationRunner) commit(stage int, start i64, allowed bool, writes []json2.Any) ! {
	r.gate.lock()
	defer { r.gate.unlock() }
	if !contracts.agent_publish(stage, allowed, !r.closed, start, r.sequence()) {
		return error(agent_invalid)
	}
	if writes.len == 0 { return }
	frame := encode({
		'expectedSequence': json2.Any(start)
		'batches':          [json2.Any(writes)]
	})
	result := r.store.commit(frame, ignore_memory_receipt) or {
		r.closed = true
		return error(agent_invalid)
	}
	if result.refused || result.previous != start || result.receipts != [start + 1] {
		r.closed = true
		return error(agent_invalid)
	}
	r.index_committed(writes)
}

fn agent_address(id i64, kind string) map[string]json2.Any {
	return {
		'kind':  json2.Any(kind)
		'scope': {
			'kind':           json2.Any('conversation')
			'conversationId': id
		}
	}
}

fn agent_version(name string) int {
	return if name == 'pi.live' { 4 } else { 1 }
}

fn agent_content(name string, value json2.Any) json2.Any {
	return {
		'kind':    json2.Any('base')
		'version': agent_version(name)
		'value':   value
	}
}

fn agent_create_document(room i64, id i64, name string, value json2.Any) json2.Any {
	mut record := agent_address(room, name)
	record['id'] = id
	rewind := name in ['pi.agent', 'vroom.metadata']
	record['history'] = if rewind { 'rewindable' } else { 'latest' }
	record['fork'] = if rewind { 'asOf' } else { 'initial' }
	return {
		'type':    json2.Any('document.create')
		'record':  record
		'content': agent_content(name, value)
	}
}

fn (r &ConversationRunner) document(room i64, name string, at i64) !(i64, json2.Any) {
	p := r.store.owner.projection
	if room < 1 || room !in p.memory.state.conversations || !r.allows('read', room) {
		return error(agent_invalid)
	}
	record := p.memory.state.find_document(agent_address(room, name), at)!
	id := query_id(record.as_map(), 'id')!
	doc := p.memory.state.read_document(id, at)!.as_map()
	if query_id(doc, 'version')! != agent_version(name) || field(doc, 'value') !is map[string]json2.Any {
		return error(agent_invalid)
	}
	value := field(doc, 'value')
	if name == 'pi.agent' {
		normalized := agent_change(map[string]json2.Any{}, value)!
		store_same(normalized, value)!
	}
	if name == 'vroom.metadata' { agent_object(value)! }
	return id, value
}

fn (r &ConversationRunner) snapshot(room i64) !json2.Any {
	mut docs := map[string]json2.Any{}
	for name in conversation_docs {
		_, value := r.document(room, name, -1)!
		docs[name] = value
	}
	agent := r.host.resolve(docs['pi.agent']!)!
	if !r.allows('read', room) { return error(agent_invalid) }
	return {
		'conversation': tail_snapshot(r.store.owner.projection.memory.state.conversations[room]!)
		'sequence':     r.sequence()
		'documents':    docs
		'agent':        agent
	}
}

pub fn (s ConversationSession) snapshot(room i64) !json2.Any {
	mut r := s.owner
	r.begin()!
	defer { r.finish() }
	return r.snapshot(room) or { return error(agent_invalid) }
}

pub fn (s ConversationSession) context(room i64) !json2.Any {
	mut r := s.owner
	r.begin()!
	defer { r.finish() }
	reader := JsonlRecovery{ state: r.store.owner.projection.memory.state }.reader()
	for segment in reader.lineage(room, jsonl_last)! {
		if !r.allows('read', segment.id) { return error(agent_invalid) }
	}
	return r.store.query({
		'op':             json2.Any('readContext')
		'conversationId': room
	})!
}

pub fn (s ConversationSession) append(room i64, text string) !i64 {
	mut r := s.owner
	r.begin()!
	defer { r.finish() }
	if !text_ok(text, 4096, true) || !r.allows('append', room) { return error(agent_invalid) }
	start := r.sequence()
	r.document(room, 'pi.agent', -1)!
	id := r.store.owner.projection.next
	message := {
		'role':      json2.Any('user')
		'content':   text
		'timestamp': start + 1
	}
	entry := {
		'id':             json2.Any(id)
		'conversationId': room
		'kind':           'pi.user'
		'model':          [json2.Any(message)]
	}
	r.commit(5, start, r.allows('append', room) && r.allows('read', room), [
		json2.Any({
			'type':  json2.Any('entry')
			'value': entry
		}),
	])!
	return id
}

fn (s ConversationSession) edit(room i64, change json2.Any, load bool) !json2.Any {
	mut r := s.owner
	r.begin()!
	defer { r.finish() }
	if !r.allows('configure', room) { return error(agent_invalid) }
	start := r.sequence()
	id, previous := r.document(room, 'pi.agent', -1)!
	value := if load {
		agent_load_tools(previous, agent_names(change)!)!
	} else {
		agent_change(previous, change)!
	}
	resolved := r.host.resolve(value)!
	mut writes := []json2.Any{}
	// No-op updates must not create a new document revision.
	store_same(previous, value) or {
		writes << json2.Any({
			'type':    json2.Any('document.change')
			'id':      id
			'content': agent_content('pi.agent', value)
		})
	}
	r.commit(5, start, r.allows('configure', room) && r.allows('read', room), writes)!
	return resolved
}

pub fn (s ConversationSession) configure(room i64, change json2.Any) !json2.Any {
	return s.edit(room, change, false) or { return error(agent_invalid) }
}

pub fn (s ConversationSession) add_tools(room i64, names []string) !json2.Any {
	return s.edit(room, names.map(json2.Any(it)), true) or { return error(agent_invalid) }
}
