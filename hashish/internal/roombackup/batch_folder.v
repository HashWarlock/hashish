module roombackup

import crypto.aes
import crypto.rand as secure
import crypto.subtle
import encoding.hex
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.nativefs
import json2
import os
import rand
import sync

// Only the host can construct a folder. The key callback re-reads the
// system keystore. A target ID names one approved location. On rotation
// or a new destination, retire the service and open a new folder.
pub struct FolderPolicy {
pub:
	target string
	access fn (string) !StreamAccess @[required]
	key    fn () !string             @[required]
}

@[heap]
struct PartBudget {
mut:
	lock &sync.Mutex = sync.new_mutex()
	used int
}

fn (mut b PartBudget) reserve(delta int) ! {
	b.lock.lock()
	defer { b.lock.unlock() }
	if delta > 67108864 - b.used || delta < -b.used { return error(upload_invalid) }
	b.used += delta
}

@[noinit]
pub struct BatchFolder {
	path   string
	id     nativefs.LocalIdentity
	scope  Scope
	policy FolderPolicy
	key    []u8
	budget &PartBudget
}

struct SlotHeader {
	version int
	after   i64
	to      i64
	device  string
	archive bool
	series  string
	parts   int
	length  int
}

pub struct StoredBatch {
pub:
	slot   BatchSlot
	device string
	bytes  []u8
}

fn backup_secret(policy FolderPolicy) ![]u8 {
	secret := policy.key() or { return error(invalid) }
	if !contracts.backup_key(secret.len, secret.bytes().all(it.is_digit() || it in 97 .. 103)) {
		return error(invalid)
	}
	return hex.decode(secret) or { return error(invalid) }
}

pub fn batch_folder(root string, path string, scope Scope, policy FolderPolicy) !BatchFolder {
	if scope.radius != none || scope.product == '' || policy.target == '' { return error(invalid) }
	scope.associated()!
	dir := folder(root, path)!
	return BatchFolder{dir, nativefs.environment_directory(dir)!, scope, policy, backup_secret(policy)!, &PartBudget{}}
}

fn (f BatchFolder) intact() bool {
	nativefs.check_service_dir(f.path) or { return false }
	id := nativefs.environment_directory(f.path) or { return false }
	if id != f.id { return false }
	now := backup_secret(f.policy) or { return false }
	return subtle.constant_time_compare(f.key, now) == 1
}

fn (f BatchFolder) lookup(session string) !StreamAccess {
	if !valid_session(session) { return error(upload_invalid) }
	current := f.policy.access(session)!
	if current.target != f.policy.target || current.device.len > 128 { return error(upload_paused) }
	return current
}

fn (f BatchFolder) authorize(session string) !StreamAccess {
	grant := f.lookup(session)!
	if contracts.upload_permission(grant.enabled, grant.unlocked, grant.exists, grant.target != '', grant.revision != '') != 3
		|| grant.device == '' || !f.intact() {
		return error(upload_paused)
	}
	return grant
}

fn (f BatchFolder) current(session string, expected StreamAccess) bool {
	actual := f.authorize(session) or { return false }
	return actual == expected
}

// A slot is visible as one immutable directory. No supplied name becomes
// a path component. Bind every envelope to its namespace and position.
fn (f BatchFolder) label(name string, after i64) string {
	return 'slot-' + model.sha(json2.encode([f.scope.product, f.scope.name, f.policy.target, name]))[7..] + '-' + after.str()
}

fn (f BatchFolder) associated_slot(label string, part string) ![]u8 {
	return json2.encode(['vroom-slot/1', f.scope.associated()!.bytestr(), label, part]).bytes()
}

fn (f BatchFolder) encrypt_part(label string, part string, data []u8) !string {
	aead := aes.new_aes_gcm(f.key)!
	nonce := secure.bytes(aes.gcm_nonce_size)!
	mut sealed := nonce.clone()
	sealed << aead.encrypt(data, nonce, f.associated_slot(label, part)!)!
	return sealed.bytestr()
}

fn (f BatchFolder) open_part(label string, file string, part string, limit int) ![]u8 {
	envelope := nativefs.snapshot_under(f.path, [label, file], limit + 28, none) or { return error(invalid) }
	if envelope.data.len <= 28 { return error(invalid) }
	cipher := aes.new_aes_gcm(f.key)!
	return cipher.decrypt(envelope.data[12..], envelope.data[..12], f.associated_slot(label, part)!) or { return error(invalid) }
}

fn (f BatchFolder) header(name string, after i64) !SlotHeader {
	plain := f.open_part(f.label(name, after), 'slot.vrb', 'header', 4096)!
	h := json2.decode[SlotHeader](plain.bytestr(), strict: true) or { return error(invalid) }
	if h.version != 1 || h.after != after || !contracts.backup_range(h.after, h.to, true)
		|| h.device.len !in 1 .. 129 || h.series.len != 32 || !h.series.bytes().all(it.is_hex_digit())
		|| h.parts !in 0 .. 257 || h.length !in 0 .. 16777217 || json2.encode(h) != plain.bytestr() {
		return error(invalid)
	}
	return h
}

fn (f BatchFolder) contents(label string, h SlotHeader) ![]u8 {
	mut data := []u8{cap: h.length}
	for i in 0 .. h.parts {
		piece := f.open_part(label, i.str() + '.vrb', h.series + '-' + i.str(), chunk_bytes)!
		if !contracts.backup_budget(data.len, piece.len) || piece.len > h.length - data.len {
			return error(invalid)
		}
		data << piece
	}
	if data.len != h.length { return error(invalid) }
	return data
}

// Authenticate all parts and recheck the same host grant before releasing
// any recovered data. A failed read never returns a partial body.
pub fn (f BatchFolder) read_batch(session string, copy_id string, after i64) !StoredBatch {
	if after < 0 || (copy_id != '' && !valid_copy(copy_id)) { return error(upload_invalid) }
	grant := f.authorize(session)!
	name := if copy_id == '' { session } else { session + '.' + copy_id }
	h := f.header(name, after)!
	data := f.contents(f.label(name, after), h)!
	if !f.current(session, grant) { return error(upload_paused) }
	return StoredBatch{BatchSlot{after, h.to, h.archive, copy_id}, h.device, data}
}

fn (f BatchFolder) prior(r BatchRequest) !BatchOpen {
	mut head := i64(0)
	// Traverse committed headers only. An interruption cannot leave a
	// stale head cache. Reject an orphan even if its directory is present.
	for os.exists(os.join_path(f.path, f.label(r.name, head))) {
		h := f.header(r.name, head)!
		if head == r.slot.after {
			f.contents(f.label(r.name, head), h)!
			return BatchOpen{ result: BatchResult{ kind: 'exists', to: h.to, device: h.device } }
		}
		head = h.to
	}
	if head != r.slot.after {
		return BatchOpen{ result: BatchResult{ kind: 'not_head', head: head } }
	}
	return BatchOpen{}
}

@[heap]
struct PendingSlot {
	folder  BatchFolder
	request BatchRequest
	label   string
	series  string
mut:
	parts []string
	size  int
	done  bool
}

fn (mut p PendingSlot) discard() ! {
	if p.done { return }
	p.done = true
	mut budget := p.folder.budget
	budget.reserve(-p.size)!
	p.parts.clear()
}

fn (mut p PendingSlot) push(data []u8) ! {
	if p.done || data.len > chunk_bytes { return error(invalid) }
	if data.len == 0 { return }
	if p.parts.len >= 256 || !contracts.backup_budget(p.size, data.len) { return error(invalid) }
	mut budget := p.folder.budget
	budget.reserve(data.len)!
	p.size += data.len
	p.parts << p.folder.encrypt_part(p.label, p.series + '-' + p.parts.len.str(), data)!
}

fn (mut p PendingSlot) commit(guard PublishGuard) !BatchResult {
	if p.done { return error(invalid) }
	r := p.request
	f := p.folder
	label := p.label
	header := SlotHeader{1, r.slot.after, r.slot.to, r.access.device, r.slot.archive, p.series, p.parts.len, p.size}
	body := f.encrypt_part(label, 'header', json2.encode(header).bytes())!
	complete := p.size == 0 || p.parts.len > 0
	check := fn [f, label, guard, complete] () bool {
		return contracts.upload_publish(guard(), f.intact(), complete, os.exists(os.join_path(f.path, label)))
	}
	if !check() { return error(invalid) }
	nativefs.publish_chunks(f.path, '.pending-' + rand.uuid_v4(), label, p.parts, body, check)!
	p.discard()!
	return BatchResult{ kind: 'created' }
}

fn (f BatchFolder) open_slot(r BatchRequest) !BatchOpen {
	if !contracts.backup_range(r.slot.after, r.slot.to, r.slot.copy == '' || valid_copy(r.slot.copy)) {
		return error(upload_invalid)
	}
	name := if r.slot.copy == '' { r.session } else { r.session + '.' + r.slot.copy }
	if r.name != name || !f.current(r.session, r.access) { return error(upload_paused) }
	prior := f.prior(r)!
	if !f.current(r.session, r.access) { return error(upload_paused) }
	if prior.result != none { return prior }
	mut pending := &PendingSlot{
		folder:  f
		request: r
		label:   f.label(name, r.slot.after)
		series:  hex.encode(secure.bytes(16)!)
	}
	return BatchOpen{
		writer: BatchWriter{
			push:    fn [mut pending] (data []u8) ! { pending.push(data)! }
			publish: fn [mut pending] (guard PublishGuard) !BatchResult {
				return pending.commit(guard)!
			}
			cancel:  fn [mut pending] () ! { pending.discard()! }
		}
	}
}

fn (f BatchFolder) describe_copy(info CopyDetails, grant StreamAccess, guard PublishGuard) ! {
	if !info.name.starts_with(info.copy_of + '.') || !valid_copy(info.name.all_after('.'))
		|| info.from != grant.device || info.reason != 'diverged' || !f.current(info.copy_of, grant) || !guard() {
		return error(upload_invalid)
	}
	label := f.label(info.name, -1)
	if os.exists(os.join_path(f.path, label)) {
		// Repeating the same description after a lost acknowledgement is safe.
		if f.open_part(label, 'slot.vrb', 'copy', 4096)!.bytestr() != json2.encode(info) {
			return error(invalid)
		}
		return
	}
	data := f.encrypt_part(label, 'copy', json2.encode(info).bytes())!
	nativefs.publish_chunks(f.path, '.pending-' + rand.uuid_v4(), label, [], data, fn [guard, f] () bool {
		return guard() && f.intact()
	})!
}

pub fn (f BatchFolder) read_copy(session string, copy_id string) !CopyDetails {
	if !valid_copy(copy_id) { return error(upload_invalid) }
	grant := f.authorize(session)!
	name := session + '.' + copy_id
	raw := f.open_part(f.label(name, -1), 'slot.vrb', 'copy', 4096)!
	info := json2.decode[CopyDetails](raw.bytestr(), strict: true)!
	if info.name != name || info.copy_of != session || info.reason != 'diverged' || !f.current(session, grant) {
		return error(invalid)
	}
	return info
}

pub fn (f BatchFolder) target() StreamTarget {
	return StreamTarget{
		access:   fn [f] (session string) !StreamAccess { return f.lookup(session)! }
		open:     fn [f] (r BatchRequest) !BatchOpen { return f.open_slot(r)! }
		describe: fn [f] (info CopyDetails, grant StreamAccess, guard PublishGuard) ! {
			f.describe_copy(info, grant, guard)!
		}
	}
}
