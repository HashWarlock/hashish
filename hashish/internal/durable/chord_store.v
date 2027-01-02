module durable

// Local Durable adapter over Hashish Chord. One Chord object holds one
// owner and one role. Each immutable outer revision carries an atomic
// group of Pi commits with their own sequence numbers.
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { encode, field, json_member_count, sha, str_field }
import json2
import os
import sync

const store_scope = 'durable:store:v1'

@[noinit]
pub struct ChordStore {
	owner &StoreOwner
}

struct StoreOwner {
	root     string
	name     string
	label    string
	writable bool
mut:
	gate       &sync.Mutex = sync.new_mutex()
	closed     bool
	replica    bool
	revision   int
	mint       i64 = 2
	projection &StoreProjection
}

fn (o &StoreOwner) load() !(&StoreProjection, int, bool) {
	mut view := chord.read_view(o.root)!
	defer { view.close() }
	mut projection := &StoreProjection{owner: o.label}
	mut revision := 0
	mut replica := false
	mut series := StoreFragments{}
	for {
		page := view.watch(store_scope, o.name, revision, 100)!
		if page.len == 0 { break }
		for change in page {
			if change.put.len != 1 || change.remove.len != 0 { return error(store_invalid) }
			part := query_object(change.put, 'batch')!
			publication := view.lookup(store_scope, o.name, change.revision.str(), sha(encode(part)))!
			if !publication.duplicate || publication.revision != change.revision { return error(store_invalid) }
			data := series.accept(part, revision > 0 && !replica)!
			if data.len == 0 {
				revision = change.revision
				continue
			}
			role := field(data, 'replica')
			if data.len != 3 || str_field(data, 'owner') != o.label || role !is bool { return error(store_invalid) }
			if revision == 0 { replica = role.bool() }
			if replica != role.bool() { return error(store_invalid) }
			if 'archive' in data {
				items := field(data, 'archive')
				if items !is []json2.Any || !contracts.archive_target(replica, revision,
					projection.memory.state.seq == 0, true) { return error(store_invalid) }
				projection = store_from_archive(o.label, items.as_array())!
			} else {
				items := field(data, 'commits')
				if items !is []json2.Any || items.as_array().len !in 1 .. 65 { return error(store_invalid) }
				projection.replay(items.as_array())!
			}
			revision = change.revision
		}
	}
	if series.bytes.len > 0 { return error(store_invalid) }
	return projection, revision, replica
}

fn (mut o StoreOwner) persist(start int) ! {
	o.persist_guarded(start, false, fn () ! {})!
}

fn (mut o StoreOwner) persist_guarded(start int, local bool, guard fn () !) ! {
	data := {
		'owner': json2.Any(o.label)
		'replica': o.replica
		'commits': o.projection.commits[start..]
	}
	o.publish_guarded(data, local, guard)!
}

fn (mut o StoreOwner) publish_batch(data map[string]json2.Any) ! {
	o.publish_guarded(data, false, fn () ! {})!
}

fn (mut o StoreOwner) publish_guarded(data map[string]json2.Any, local bool, guard fn () !) ! {
	raw := encode(data)
	if local && raw.len > 1048571 {
		// Apply the same nesting, member and byte bounds as reassembly
		// before publishing an otherwise unrecoverable packet.
		members := json_members_bounded(raw, false, store_packet_limit)!
		mut budget := JsonlBudget{ bytes: store_packet_limit }
		if !budget.accepts(data, 0) || budget.members != members { return error(store_invalid) }
		parts := store_fragments(raw)!
		o.revision = chord.commit_fragments(o.root, store_scope, o.name, o.revision, parts, guard)!
		o.mint = o.projection.next
		return
	}
	publication := chord.commit_checked(o.root, store_scope, o.name, o.revision, (o.revision + 1).str(),
		sha(raw), {'batch': json2.Any(data)}, [], guard)!
	if publication.duplicate || publication.revision != o.revision + 1 { return error(store_invalid) }
	o.revision = publication.revision
	o.mint = o.projection.next
}

fn new_store_owner(root string, name string, mode string, owner string) !&StoreOwner {
	if mode !in ['create', 'read', 'write', 'replica'] || name.len !in 1 .. 129
		|| !name.bytes().all(it.is_alnum() || it in [45, 46, 95]) || owner.len !in 1 .. 129
		|| !owner.bytes().all(it.is_digit() || (it >= 97 && it <= 122) || it in [45, 46, 47, 64, 95, 126])
		|| root == '' || root.contains('\x00') { return error(store_invalid) }
	base := os.abs_path(root)
	if !os.is_dir(base) || os.is_link(base) { return error(store_invalid) }
	$if !windows {
		if os.lstat(base)!.mode & 0o077 != 0 { return error(store_invalid) }
	}
	return &StoreOwner{root: base, name: name, label: owner, writable: mode != 'read',
		replica: mode == 'replica', projection: &StoreProjection{owner: owner}}
}

// The host chooses a private root, logical store and owner before reading
// any untrusted frame. The replica's first accepted transfer creates it.
pub fn open_chord_store(root string, name string, mode string, owner string) !ChordStore {
	mut o := new_store_owner(root, name, mode, owner)!
	loaded, revision, replica := o.load()!
	if revision == 0 {
		if mode == 'create' {
			declaration := o.projection.declaration()!
			o.projection.declare(declaration)!
			o.persist(0)!
		} else if mode != 'replica' { return error(store_invalid) }
	} else {
		if mode == 'create' || (o.writable && o.replica != replica) { return error(store_invalid) }
		o.replica = replica
		o.projection = loaded
		o.revision = revision
		o.mint = loaded.next
	}
	return ChordStore{owner: o}
}

pub fn (s ChordStore) close() {
	mut o := s.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	o.closed = true
	o.projection.memory.close()
	o.projection.commits = []
	o.projection.base = []
}

pub fn (s ChordStore) is_closed() bool {
	mut o := s.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	return o.closed
}

pub fn (s ChordStore) status() !json2.Any {
	mut o := s.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	if o.closed { return error(store_invalid) }
	mut result := {'readOnly': json2.Any(!o.writable), 'replica': o.replica, 'owner': o.label,
		'lastSequence': o.projection.memory.state.seq, 'nextId': o.mint}
	if o.projection.floor > 0 { result['outboxFloor'] = o.projection.floor }
	return result
}

pub fn (s ChordStore) refresh() !i64 {
	mut o := s.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	if o.closed { return error(store_invalid) }
	loaded, revision, replica := o.load()!
	if revision < o.revision || (revision > 0 && replica != o.replica)
		|| loaded.commits.len < o.projection.commits.len { return error(store_invalid) }
	store_same(o.projection.base, loaded.base)!
	for i, old in o.projection.commits { store_same(old, loaded.commits[i])! }
	o.projection = loaded
	o.revision = revision
	if o.mint < loaded.next { o.mint = loaded.next }
	return loaded.memory.state.seq
}

pub fn (s ChordStore) mint_id() !i64 {
	mut o := s.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	if o.closed || !o.writable || o.replica || o.mint >= jsonl_safe_max { return error(store_invalid) }
	id := o.mint
	o.mint = contracts.store_raise(id, id)
	return id
}

pub fn (s ChordStore) query(request map[string]json2.Any) !json2.Any {
	mut o := s.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	if o.closed { return error(store_invalid) }
	value := o.projection.memory.session_query(request, o.writable && !o.replica)!
	if value is json2.Null && str_field(request, 'op') == 'findDocument' {
		mut address := query_object(request, 'address')!.clone()
		if str_field(address, 'key') != '' { return value }
		if 'key' in address { address.delete('key') } else { address['key'] = '' }
		mut alternate := request.clone()
		alternate['address'] = address
		return o.projection.memory.query(alternate)!
	}
	return value
}

// Rebuild the previously visible prefix after an aborted speculative
// update. No reader or callback can observe a proposal while the lock is held.
fn (mut o StoreOwner) restore(start int) {
	if o.projection.commits.len == start { return }
	mut restored := &StoreProjection{owner: o.label}
	if o.projection.floor > 0 {
		restored = store_from_archive(o.label, o.projection.base) or {
			o.closed = true
			return
		}
	}
	restored.replay(o.projection.commits[..start]) or {
		o.closed = true
		return
	}
	o.projection = restored
}

fn (mut o StoreOwner) write(expected i64, items []json2.Any, importing bool) !LiveCommit {
	return o.write_guarded(expected, items, importing, false, fn () ! {})!
}

fn (mut o StoreOwner) write_guarded(expected i64, items []json2.Any, importing bool, local bool, guard fn () !) !LiveCommit {
	o.gate.lock()
	defer { o.gate.unlock() }
	start := o.projection.commits.len
	if !contracts.store_publish(o.closed, o.writable, o.replica, importing, o.projection.memory.state.seq, expected)
		|| items.len > 64 { return error(store_invalid) }
	if items.len == 0 { return LiveCommit{previous: expected} }
	mut persisted := false
	defer { if !persisted { o.restore(start) } }
	if importing {
		o.projection.replay(items)!
	} else {
		next := store_watermark(o.mint, items)
		mut copies := JsonlCopyBudget{}
		for batch in items {
			if batch !is []json2.Any { break }
			o.projection.stage(batch.as_array(), next, none, mut copies) or { break }
		}
	}
	accepted := o.projection.commits.len - start
	if accepted == 0 { return LiveCommit{previous: expected, refused: true} }
	if importing && accepted != items.len { return error(store_invalid) }
	o.persist_guarded(start, local, guard)!
	persisted = true
	visible := contracts.store_visible(importing, items.len, accepted, persisted)
	if visible != accepted {
		o.closed = true
		return error(store_invalid)
	}
	mut receipts := []i64{cap: visible}
	for i in 0 .. visible { receipts << contracts.pi_receipt(persisted, expected, visible, i) }
	return LiveCommit{previous: expected, refused: visible < items.len, receipts: receipts}
}

fn (s ChordStore) publish(request map[string]json2.Any, receive fn (int, i64)) !LiveCommit {
	mut o := s.owner
	result := o.write(query_id(request, 'expectedSequence')!, field(request, 'batches').as_array(), false)!
	for i, seq in result.receipts { receive(i, seq) }
	return result
}

pub fn (s ChordStore) commit(text string, receive fn (int, i64)) !LiveCommit {
	return s.publish(commit_request(text)!, receive)!
}

// A native caller can transfer a complete outbox group larger than a
// line on stdin. Detach the caller's data before retaining any records.
pub fn (s ChordStore) apply_commits(expected i64, commits []json2.Any) !i64 {
	mut budget := JsonlBudget{values: recovery_max_values, bytes: 1048576}
	if commits.len > 64 || !budget.accepts(commits, 0) { return error(store_invalid) }
	items := tail_snapshot(commits).as_array()
	mut o := s.owner
	return o.write(expected, items, true)!.sequence()
}

pub fn (s ChordStore) apply_batch(text string) !i64 {
	request, _, _ := parse_memory_frame(text)!
	if str_field(request, 'op') != 'applyBatch' { return error(store_invalid) }
	return s.apply_request(request, text)!
}

fn (s ChordStore) apply_request(request map[string]json2.Any, text string) !i64 {
	query_keys(request, ['op', 'expectedSequence', 'commits'])!
	expected := query_id(request, 'expectedSequence')!
	items := field(request, 'commits')
	if items !is []json2.Any { return error(store_invalid) }
	check_commit_numbers(text, 5)!
	mut o := s.owner
	result := o.write(expected, items.as_array(), true)!
	return result.sequence()
}

pub fn (s ChordStore) outbox(after i64, limit i64) !json2.Any {
	mut o := s.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	length := o.projection.commits.len
	offset := contracts.archive_offset(o.projection.floor, o.projection.memory.state.seq, after)
	if o.closed || offset < 0 || offset > length || limit < 1 || limit > 1000 { return error(store_invalid) }
	end := if offset + int(limit) < length { offset + int(limit) } else { length }
	return tail_snapshot(o.projection.commits[offset..end])
}

pub fn (s ChordStore) export_archive() !json2.Any {
	mut o := s.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	if o.closed { return error(store_invalid) }
	return o.projection.archive()
}

pub fn (s ChordStore) exchange(text string) !json2.Any {
	request, count, used := parse_memory_frame(text)!
	match str_field(request, 'op') {
		'applyBatch' { return json2.Any(s.apply_request(request, text)!) }
		'export' {
			query_keys(request, ['op'])!
			return s.export_archive()!
		}
		'outbox' {
			query_keys(request, ['op', 'after', 'limit'])!
			if json_member_count(text, true) != count { return error(store_invalid) }
			return s.outbox(query_id(request, 'after')!, query_id(request, 'limit')!)!
		}
		else { return dispatch_store(s, text, request, count, used)! }
	}
}
