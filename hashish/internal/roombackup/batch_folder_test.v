module roombackup

import hashish.internal.model
import os
import rand

struct LocalSample {
	root    string
	path    string
	scope   Scope
	policy  FolderPolicy
	rotated chan bool
}

fn local_sample() !LocalSample {
	dir := os.join_path(os.temp_dir(), 'vroom-test-slots-' + rand.uuid_v4())
	root := os.join_path(dir, 'product')
	path := os.join_path(dir, 'owner')
	os.mkdir_all(root, mode: 0o700)!
	os.mkdir_all(path, mode: 0o700)!
	scope := Scope{ product: 'store', name: 'history', user: model.sha('author'), approval: model.sha('policy') }
	rotated := chan bool{cap: 1}
	policy := FolderPolicy{
		target: 'one'
		access: fn (session string) !StreamAccess {
			return StreamAccess{session in ['billing', 'sales'], true, true, 'one', 'workstation', 'rev1'}
		}
		key:    fn [rotated] () !string {
			return if rotated.len == 0 { 'a1'.repeat(32) } else { 'c4'.repeat(32) }
		}
	}
	return LocalSample{root, path, scope, policy, rotated}
}

fn (s LocalSample) reopen() !BatchFolder {
	return batch_folder(s.root, s.path, s.scope, s.policy)!
}

fn batch_once(bytes []u8) BatchSource {
	return fn [bytes] () !BodyPiece { return BodyPiece{bytes, true} }
}

fn skip_read() !BodyPiece {
	return error('body request on replay')
}

fn test_reopen_batch_folder_and_read_authorized_slots_in_order() ! {
	s := local_sample()!
	defer { os.rmdir_all(os.dir(s.root)) or {} }
	store := s.reopen()!
	u := upload_service(store.target(), 60000)!
	defer { u.close() or {} }
	payload := 'first signed record'.bytes()
	session := 'billing'
	pending := u.begin(session, BatchSlot{ to: 7 })!
	u.append(session, pending.upload, payload)!
	assert os.ls(s.path)!.len == 0
	u.drain(session)!
	assert store.budget.used == 0
	assert os.ls(s.path)!.len == 0
	w := u.remote(session)
	assert w.put(session, 0, 7, false, batch_once(payload))!.kind == 'created'
	st := u.begin(session, BatchSlot{ after: 7, to: 9, archive: true })!
	u.append(session, st.upload, 'first '.bytes())!
	u.append(session, st.upload, 'second'.bytes())!
	assert u.finish(session, st.upload)!.kind == 'created'
	assert w.put(session + '.42abcdea', 0, 1, false, batch_once('copy'.bytes()))!.kind == 'created'
	u.describe(session, '42abcdea', '2026-12-01')!
	u.describe(session, '42abcdea', '2026-12-01')!
	u.close()!
	assert store.budget.used == 0
	for child in os.ls(s.path)! {
		assert !child.contains(session)
		for file in os.ls(os.join_path(s.path, child))! {
			raw := os.read_file(os.join_path(s.path, child, file))!
			for private_value in [s.scope.approval, s.scope.user, 'workstation', 'first signed record',
				session, 'a1'.repeat(32)] {
				assert !raw.contains(private_value)
			}
		}
	}
	restored := s.reopen()!
	assert restored.read_batch(session, '', 0)!.bytes == payload
	next := restored.read_batch(session, '', 7)!
	assert next.slot == BatchSlot{7, 9, true, ''}
	assert next.bytes.bytestr() == 'first second'
	assert restored.read_batch(session, '42abcdea', 0)!.bytes.bytestr() == 'copy'
	desc := restored.read_copy(session, '42abcdea')!
	assert desc.copy_of == session && desc.from == 'workstation' && desc.reason == 'diverged'
	if _ := restored.read_batch('sales', '', 0) {
		assert false
	}
	if _ := restored.read_batch(session, '../bad', 0) {
		assert false
	}
	other := batch_folder(s.root, s.path, Scope{ ...s.scope, user: model.sha('other') }, s.policy)!
	if _ := other.read_batch(session, '', 0) {
		assert false
	}
	up := upload_service(restored.target(), 60000)!
	defer { up.close() or {} }
	agent := up.remote(session)
	dup := agent.put(session, 0, 1, false, skip_read)!
	assert dup.kind == 'exists' && dup.device == 'workstation' && dup.to == 7
	gap := agent.put(session, 12, 13, false, skip_read)!
	assert gap.kind == 'not_head' && gap.head == 9
	assert agent.put(session, 9, 10, false, batch_once([u8(0), 255]))!.kind == 'created'
	// Swapping authenticated parts within the same slot must not be
	// acknowledged as a healthy retry. No partial restore is possible.
	path := os.join_path(s.path, restored.label(session, 7))
	first := os.join_path(path, '0.vrb')
	last := os.join_path(path, '1.vrb')
	os.write_file(first, os.read_file(last)!)!
	if _ := restored.read_batch(session, '', 7) {
		assert false
	}
	if _ := agent.put(session, 7, 9, true, skip_read) {
		assert false
	}
	println('Folder | encrypted replay, owner, copy metadata, head, retry and damaged part checks passed')
}

fn test_changed_key_and_replaced_folder_cannot_publish() ! {
	s := local_sample()!
	defer { os.rmdir_all(os.dir(s.root)) or {} }
	store := s.reopen()!
	u := upload_service(store.target(), 60000)!
	defer { u.close() or {} }
	first := u.begin('billing', BatchSlot{ to: 1 })!
	u.append('billing', first.upload, 'private'.bytes())!
	s.rotated <- true
	if _ := u.finish('billing', first.upload) {
		assert false
	}
	assert os.ls(s.path)!.len == 0 && store.budget.used == 0
	_ := <-s.rotated
	next := u.begin('billing', BatchSlot{ to: 1 })!
	u.append('billing', next.upload, 'private'.bytes())!
	os.rename(s.path, s.path + '-old')!
	os.mkdir(s.path, mode: 0o700)!
	if _ := u.finish('billing', next.upload) {
		assert false
	}
	assert os.ls(s.path)!.len == 0 && os.ls(s.path + '-old')!.len == 0
	assert store.budget.used == 0
	if _ := batch_folder(s.root, s.root, s.scope, s.policy) {
		assert false
	}
}

fn test_slot_guard_after_flush_and_exclusive_destination() ! {
	s := local_sample()!
	defer { os.rmdir_all(os.dir(s.root)) or {} }
	store := s.reopen()!
	r := BatchRequest{'billing', 'billing', BatchSlot{ to: 1 }, s.policy.access('billing')!}
	entry := store.open_slot(r)!
	writer := entry.writer or { return error('expected writer') }
	writer.push('denied'.bytes())!
	calls := chan int{cap: 3}
	if _ := writer.publish(fn [calls] () bool {
		calls <- 1
		return calls.len == 1
	}) {
		assert false
	}
	writer.cancel()!
	assert calls.len == 2
	assert !os.exists(os.join_path(s.path, store.label('billing', 0)))
	if _ := store.read_batch('billing', '', 0) {
		assert false
	}
	first := store.open_slot(r)!
	second := store.open_slot(r)!
	a := first.writer or { return error('expected writer') }
	b := second.writer or { return error('expected writer') }
	a.push('winner'.bytes())!
	b.push('later'.bytes())!
	assert a.publish(fn () bool { return true })!.kind == 'created'
	if _ := b.publish(fn () bool { return true }) {
		assert false
	}
	b.cancel()!
	assert store.budget.used == 0
	assert s.reopen()!.read_batch('billing', '', 0)!.bytes.bytestr() == 'winner'
	println('Publication | late revocation, key rotation, replaced target and exclusive slot checks passed')
}
