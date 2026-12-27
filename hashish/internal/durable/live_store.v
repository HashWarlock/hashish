module durable

// Pi format 1 journal. See docs/vroom/PI-LICENSE. File paths come from
// the host alone. A cached projection serves reads between publications.
import hashish.internal.contracts
import hashish.internal.model { field, json_member_count, str_field }
import hashish.internal.storage
import json2
import sync

const journal_refusal = 'Durable journal request rejected'
const journal_uncertain = 'Journal publication interrupted. Reopen and check the committed sequence before retrying.'

@[noinit]
pub struct LiveStore {
	owner &LiveOwner
}

struct LiveOwner {
	dir    storage.JournalDirectory
	writer bool
mut:
	gate   &sync.Mutex = sync.new_mutex()
	memory &MemoryStorage
	// Until cleanup, the actual published bytes can include obsolete
	// revisions. The projection reads only the retained records.
	disk     map[string]string
	retained map[string]string
	closed   bool
	failed   bool
	observe  fn (string, string) ! = journal_noop
}

fn journal_noop(_ string, _ string) ! {}

fn writer_snapshot(dir &storage.JournalDirectory) !JsonlRecovery {
	dir.enter()!
	defer { dir.leave() }
	snapshot := dir.read()!
	recovery := recover_jsonl(snapshot)!
	// Fail before editing an invalid or non-convergent journal.
	check := recover_jsonl(recovery.files)!
	if check.files != recovery.files || check.state.seq != recovery.state.seq {
		return error(journal_refusal)
	}
	dir.repair(snapshot, recovery.files, true, journal_noop)!
	return recovery
}

pub fn open_live_store(root string, name string, mode string) !LiveStore {
	if mode !in ['create', 'read', 'write'] { return error(journal_refusal) }
	writer := mode != 'read'
	dir := storage.open_journal_directory(root, name, writer, mode == 'create')!
	mut opened := false
	defer { if !opened { dir.close() } }
	recovery := if writer {
		writer_snapshot(dir)!
	} else {
		recover_jsonl(dir.snapshot(journal_noop)!)!
	}
	result := LiveStore{
		owner: &LiveOwner{
			dir:      dir
			writer:   writer
			memory:   memory_from_store(recovery)
			disk:     recovery.files
			retained: recovery.files
		}
	}
	opened = true
	return result
}

fn (o &LiveOwner) allowed(mutation bool) bool {
	return contracts.journal_access(o.closed, o.failed, o.writer, mutation)
}

fn (mut o LiveOwner) stop(failed bool) {
	if o.closed { return }
	o.closed = true
	o.failed = failed
	o.memory.close()
	o.disk = map[string]string{}
	o.retained = map[string]string{}
	o.dir.close()
}

pub fn (s LiveStore) close() {
	mut o := s.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	o.stop(false)
}

pub fn (s LiveStore) is_closed() bool {
	mut o := s.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	return o.closed
}

pub fn (s LiveStore) status() !json2.Any {
	mut o := s.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	if !o.allowed(false) { return error(journal_refusal) }
	return {
		'readOnly':           json2.Any(!o.writer)
		'lastSequence':       o.memory.state.seq
		'maintenancePending': o.disk != o.retained
	}
}

pub fn (s LiveStore) query(request map[string]json2.Any) !json2.Any {
	mut o := s.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	if !o.allowed(false) { return error(journal_refusal) }
	return o.memory.session_query(request, o.writer)!
}

pub fn (s LiveStore) mint_id() !i64 {
	mut o := s.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	if !o.allowed(true) { return error(journal_refusal) }
	return o.memory.mint_id()!
}

// A failed append may leave an empty, unconfirmed sidecar. No previously
// visible record can change at a fixed sequence.
fn same_records(left map[string]string, right map[string]string) bool {
	for name, data in left {
		if right[name] != data { return false }
	}
	for name, data in right {
		if name !in left && data.len > 0 { return false }
	}
	return true
}

// A reader can keep a stable view across pages. Refresh is explicit and
// can only advance along the same marker history. Failure keeps the old view.
pub fn (s LiveStore) refresh() !i64 {
	mut o := s.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	if o.writer || !o.allowed(false) { return error(journal_refusal) }
	recovery := recover_jsonl(o.dir.snapshot(o.observe)!)!
	prefix := recovery.files['main.jsonl'].starts_with(o.retained['main.jsonl'])
	if !contracts.journal_refresh(o.memory.state.seq, recovery.state.seq, prefix,
		recovery.state.seq != o.memory.state.seq || same_records(o.retained, recovery.files)) {
		return error(journal_refusal)
	}
	o.memory = memory_from_store(recovery)
	o.retained = recovery.files.clone()
	o.disk = recovery.files.clone()
	return recovery.state.seq
}

pub struct LiveCommit {
pub:
	previous i64
	refused  bool
	receipts []i64
}

fn (result &LiveCommit) sequence() i64 {
	return result.previous + result.receipts.len
}

// After a successful marker flush, cleanup is best effort. A failed
// replacement may leave a .reclaim file. Check and retry it on the next
// write or writable open. Never use the old target after a nested commit.
fn (mut o LiveOwner) compact(planned i64) ! {
	if o.disk == o.retained { return }
	snapshot := o.dir.read()!
	if !contracts.journal_reclaim(o.allowed(true), true, o.memory.state.seq, planned, snapshot == o.disk) {
		return error(journal_refusal)
	}
	o.dir.repair(snapshot, o.retained, false, o.observe) or {
		remaining := o.dir.read()!
		check := recover_jsonl(remaining)!
		if check.state.seq == planned && check.files == o.retained {
			o.disk = remaining.clone()
		}
		return error(journal_refusal)
	}
	o.disk = o.retained.clone()
}

fn (s LiveStore) cleanup(planned i64) {
	mut o := s.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	if !o.allowed(true) || o.memory.state.seq != planned || o.disk == o.retained { return }
	o.dir.enter() or { return }
	defer { o.dir.leave() }
	o.compact(planned) or { return }
}

fn (mut o LiveOwner) write(request map[string]json2.Any) !LiveCommit {
	if !o.allowed(true) { return error(journal_refusal) }
	expected := field(request, 'expectedSequence').i64()
	if expected != o.memory.state.seq { return error(journal_refusal) }
	if field(request, 'batches').as_array().len == 0 { return LiveCommit{ previous: expected } }
	plan := plan_batches(o.retained, request)!
	if plan.stored == 0 { return LiveCommit{ previous: expected, refused: true } }
	// Reopen the proposed retained bytes before touching the journal.
	reopened := recover_jsonl(plan.files)!
	if reopened.files != plan.files || reopened.state.seq != expected + plan.stored {
		return error(journal_refusal)
	}
	o.dir.check_append(plan.appended, plan.sidecars)!
	mut next := memory_from_store(reopened)
	if next.next_id < o.memory.next_id { next.next_id = o.memory.next_id }
	o.dir.enter()!
	defer { o.dir.leave() }
	o.compact(expected)!
	if o.dir.read()! != o.disk { return error(journal_refusal) }
	phase := o.dir.publish(o.disk, plan.appended, plan.sidecars, o.observe) or {
		o.failed = true
		return error(journal_uncertain)
	}
	mut receipts := []i64{cap: plan.stored}
	for i in 0 .. plan.stored {
		seq := contracts.journal_receipt(phase, expected, plan.stored, i)
		if seq == 0 {
			o.failed = true
			return error(journal_uncertain)
		}
		receipts << seq
	}
	o.memory = next
	o.disk = plan.appended.clone()
	o.retained = plan.files.clone()
	return LiveCommit{ previous: expected, refused: plan.refused, receipts: receipts }
}

fn (s LiveStore) exclusive(request map[string]json2.Any) !LiveCommit {
	mut o := s.owner
	o.gate.lock()
	defer {
		// write has released the publication lock, including on failure.
		if o.failed { o.stop(true) }
		o.gate.unlock()
	}
	return o.write(request)!
}

fn (s LiveStore) publish(request map[string]json2.Any, receive fn (int, i64)) !LiveCommit {
	result := s.exclusive(request)!
	if result.receipts.len > 0 {
		defer { s.cleanup(result.sequence()) }
		for i, seq in result.receipts { receive(i, seq) }
	}
	return result
}

// Use the commit-store request format. Callbacks can query the same
// handle or publish a successor, and are never called under a lock.
pub fn (s LiveStore) commit(text string, receive fn (int, i64)) !LiveCommit {
	return s.publish(commit_request(text)!, receive)!
}

// The stream accepts the same bounded frames as memory-store, with a
// mandatory expectedSequence for writes. No path is accepted in a frame.
pub fn (s LiveStore) exchange(text string) !json2.Any {
	return exchange_store(s,text)!
}

interface PersistentSession {
	status() !json2.Any
	refresh() !i64
	mint_id() !i64
	close()
	publish(map[string]json2.Any, fn (int,i64)) !LiveCommit
	query(map[string]json2.Any) !json2.Any
}

fn exchange_store(s PersistentSession, text string) !json2.Any {
	request, count, used := parse_memory_frame(text)!
	return dispatch_store(s, text, request, count, used)!
}

fn dispatch_store(s PersistentSession, text string, request map[string]json2.Any, count int, used int) !json2.Any {
	op := str_field(request, 'op')
	match op {
		'status', 'refresh', 'close', 'mintId' {
			query_keys(request, ['op'])!
			if op == 'status' { return s.status()! }
			if op == 'refresh' { return json2.Any(s.refresh()!) }
			if op == 'mintId' { return json2.Any(s.mint_id()!) }
			s.close()
			return json2.null
		}
		'commit' {
			if request.len != 3 || !jsonl_integer(request, 'expectedSequence', 0)
				|| field(request, 'batches') !is []json2.Any {
				return error(journal_refusal)
			}
			check_commit_numbers(text, 4)!
			result := s.publish(request, ignore_memory_receipt)!
			return MemoryCommit{ refused: result.refused, receipts: result.receipts }.response()
		}
		else {
			if count > 32 || used > 40 || json_member_count(text, true) != count {
				return error(journal_refusal)
			}
			return s.query(request)!
		}
	}
}
