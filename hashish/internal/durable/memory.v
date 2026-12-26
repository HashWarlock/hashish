module durable

// Pi Durable MemoryStorage, packages/durable/src/storage/memory.ts.
// See docs/vroom/PI-LICENSE. A store belongs to one ordered caller.
// All state, including minted IDs and a pending preparation, is local to it.
import hashish.internal.contracts
import json2

const memory_closed = 'Memory storage is closed'
const memory_refusal = 'Memory storage request rejected'

@[noinit]
pub struct MemoryStorage {
mut:
	state     JsonlState
	next_id   i64 = 2
	pending   ?MemoryDraft
	applied   i64
	view      ?JsonlReader
	remaining int = recovery_max_records
	closed    bool
	journal   ?&MemoryJournal
	sealed    bool
}

pub fn new_memory_store() &MemoryStorage {
	return &MemoryStorage{}
}

// One bounded snapshot. Nothing here retains a path or writes to disk.
pub fn open_memory_store(files map[string]string) !&MemoryStorage {
	return memory_from_store(recover_jsonl(files)!)
}

fn memory_from_store(recovered &JsonlRecovery) &MemoryStorage {
	mut store := &MemoryStorage{
		state: recovered.state
		remaining: recovery_max_records - recovered.state.claimed.len
	}
	for id, _ in store.state.claimed {
		store.next_id = contracts.memory_next_id(store.next_id, id)
	}
	return store
}

pub fn (s &MemoryStorage) is_closed() bool {
	return s.closed
}

pub fn (mut s MemoryStorage) close() {
	s.closed = true
	s.journal = none
	s.sealed = false
	s.pending = none
	s.view = none
	s.state = JsonlState{}
	s.applied = 0
}

pub fn (mut s MemoryStorage) mint_id() !i64 {
	if !contracts.memory_can_mint(s.closed, s.next_id) { return error(memory_refusal) }
	id := s.next_id
	s.next_id = contracts.memory_next_id(id, id)
	return id
}

pub fn (mut s MemoryStorage) query(request map[string]json2.Any) !json2.Any {
	if s.closed { return error(memory_closed) }
	if s.view == none {
		s.view = JsonlRecovery{ state: s.state }.reader()
	}
	view := s.view or { return error(memory_refusal) }
	return view.query(request)!
}

pub struct MemoryPreview {
pub:
	seq    i64
	writes []json2.Any
}

fn (s &MemoryStorage) prepare(writes []json2.Any, seq i64, mut copies JsonlCopyBudget) !MemoryDraft {
	if writes.len > s.remaining || !contracts.memory_can_prepare(s.closed, s.state.seq, seq) {
		return error(memory_refusal)
	}
	return s.state.draft(writes, seq, mut copies)!
}

fn (s &MemoryStorage) detached_draft(writes []json2.Any, seq ?i64) !MemoryDraft {
	if s.closed { return error(memory_closed) }
	mut copies := JsonlCopyBudget{}
	mut d := s.prepare(writes, seq or { s.state.seq + 1 }, mut copies)!
	d.writes = tail_snapshot(d.writes).as_array()
	return d
}

fn (d &MemoryDraft) preview() MemoryPreview {
	return MemoryPreview{
		seq: d.part.seq
		writes: tail_snapshot(d.writes).as_array()
	}
}

// The caller receives its own tree, including resolved document copies.
// The single staged batch remains invisible until apply succeeds.
pub fn (mut s MemoryStorage) prepare_commit(writes []json2.Any, seq ?i64) !MemoryPreview {
	d := s.detached_draft(writes, seq)!
	// A rejected replacement leaves the previous proposal available.
	s.pending = d
	s.applied = 0
	return d.preview()
}

pub fn (mut s MemoryStorage) discard() ! {
	if s.closed { return error(memory_closed) }
	s.pending = none
	s.applied = 0
}

fn (mut s MemoryStorage) install(d &MemoryDraft) ! {
	if !contracts.memory_can_apply(s.closed, s.state.seq, d.base, d.part.seq) {
		return error(memory_refusal)
	}
	if mut journal := s.journal { journal.append(d)! }
	s.view = none
	s.state.install(d)
	s.remaining -= d.writes.len
	for id, _ in d.part.claimed {
		s.next_id = contracts.memory_next_id(s.next_id, id)
	}
	s.pending = none
}

// Repeating apply on the last applied preparation returns its sequence.
// An intervening successful write invalidates an unapplied preparation.
pub fn (mut s MemoryStorage) apply() !i64 {
	if s.closed { return error(memory_closed) }
	d := s.pending or {
		if contracts.memory_can_replay(s.closed, s.state.seq, s.applied) { return s.applied }
		return error(memory_refusal)
	}
	s.install(d)!
	s.applied = d.part.seq
	return s.applied
}

pub struct MemoryCommit {
pub:
	refused  bool
	receipts []i64
}

fn allow_memory_apply(_ i64) ! {}

pub fn (mut s MemoryStorage) commit(batches [][]json2.Any, receive fn (int, i64)) !MemoryCommit {
	result := s.commit_guarded(batches, receive, allow_memory_apply) or {
		if s.journal != none { s.close() }
		return err
	}
	if result.refused && s.journal != none {
		s.close()
		return error(memory_refusal)
	}
	return result
}

// Temporary sessions report every installed batch, even on a later failure.
// A staged callback could re-enter and seal a rejected prefix. Only notify
// those callers once every batch in this request has succeeded.
fn (mut s MemoryStorage) commit_guarded(batches [][]json2.Any, receive fn (int, i64),
	before_apply fn (i64) !) !MemoryCommit {
	if s.closed { return error(memory_closed) }
	if batches.len > 64 { return error(memory_refusal) }
	mut copies := JsonlCopyBudget{}
	mut receipts := []i64{cap: batches.len}
	defer {
		if s.journal == none || receipts.len == batches.len {
			for i, seq in receipts { receive(i, seq) }
		}
	}
	for writes in batches {
		d := s.prepare(writes, s.state.seq + 1, mut copies) or { break }
		before_apply(d.part.seq)!
		s.install(d)!
		receipts << d.part.seq
	}
	return MemoryCommit{ refused: receipts.len != batches.len, receipts: receipts }
}
