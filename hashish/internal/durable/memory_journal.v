module durable

// Optional Vroom checkpointing for an interactive MemoryStorage session.
// Collect resolved writes once, then reopen and validate a new format 1
// directory before the filesystem adapter can publish it. No paths here.
import hashish.internal.contracts
import json2

struct MemoryJournal {
	previous i64
mut:
	stored    int
	fragments map[string][]string
	remaining int = recovery_max_bytes
	records   int = recovery_max_records
}

pub fn new_staged_store(files map[string]string) !&MemoryStorage {
	recovered := if files.len == 0 {
		recover_jsonl({'main.jsonl': ''})!
	} else {
		recover_jsonl(files)!
	}
	mut journal := &MemoryJournal{ previous: recovered.state.seq }
	for name, bytes in recovered.files {
		journal.fragments[name] = [bytes]
		journal.remaining -= bytes.len
		journal.records -= bytes.count('\n')
	}
	mut store := memory_from_store(recovered)
	store.journal = journal
	return store
}

fn (mut j MemoryJournal) append(d &MemoryDraft) ! {
	batch := encode_jsonl_batch(d.writes, d.part.seq)!
	mut count := j.fragments.len
	for name, _ in batch.parts {
		if name !in j.fragments { count++ }
	}
	if count > 256 || batch.size > j.remaining || batch.ordinal + 1 > j.records {
		return error(recovery_limit)
	}
	for name, lines in batch.parts { j.fragments[name] << lines }
	j.remaining -= batch.size
	j.records -= batch.ordinal + 1
	j.stored++
}

// This freezes the session. The receipt may be sent to stdout only after
// the host has successfully published the verified files.
fn (mut s MemoryStorage) seal(expected i64) !json2.Any {
	if !contracts.memory_can_publish(s.journal != none, s.closed, s.pending != none,
		s.state.seq, expected) {
		return error(memory_refusal)
	}
	j := s.journal or { return error(memory_refusal) }
	s.closed = true
	s.sealed = true
	return {
		'copied': json2.Any(true)
		'previousSequence': j.previous
		'lastSequence': s.state.seq
		'stored': j.stored
	}
}

pub fn (s &MemoryStorage) publish_ready() bool {
	return s.sealed && s.closed && s.journal != none
}

pub fn (s &MemoryStorage) staged_files() !map[string]string {
	if !s.publish_ready() { return error(memory_refusal) }
	j := s.journal or { return error(memory_refusal) }
	mut combined := map[string]string{}
	for name, parts in j.fragments { combined[name] = parts.join('') }
	projected := recover_jsonl(combined)!
	reopened := recover_jsonl(projected.files)!
	if reopened.files != projected.files || reopened.state.seq != s.state.seq
		|| reopened.state.claimed != s.state.claimed || reopened.state.lookup != s.state.lookup
		|| reopened.state.current != s.state.current || reopened.state.lifetimes != s.state.lifetimes
		|| reopened.state.by_address != s.state.by_address || reopened.state.revisions != s.state.revisions
		|| reopened.state.snapshot() != s.state.snapshot() {
		return error(memory_refusal)
	}
	return projected.files.clone()
}
