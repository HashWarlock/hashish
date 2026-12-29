module testing

import crypto.rand as cryptorand
import hashish.internal.model
import hashish.internal.roombackup

// Return the current revision for an authorized session and an empty
// string for a denial. Use a fresh revision on regrant or role changes.
pub type BackupGrant = fn (string) string

@[noinit]
pub struct BackupFixture {
	host    Host
	service roombackup.Uploads
	store   roombackup.BatchFolder
	// A disposable test key exists only in this fixture and in its host
	// callbacks. It is never written to the test tree or sent to a client.
	secret    string
	namespace string
}

pub fn (h Host) test_backups(grant BackupGrant) !BackupFixture {
	return h.attach_backups(grant, cryptorand.bytes(32)!.hex(), cryptorand.bytes(12)!.hex())!
}

fn (h Host) attach_backups(grant BackupGrant, secret string, namespace string) !BackupFixture {
	mut s := h.instance
	s.enter()!
	defer { s.work.done() }
	if s.plan.tier != 3 || !s.tree.intact() { return error(unavailable) }
	scope := roombackup.Scope{
		name:     namespace
		product:  'test'
		user:     model.sha('test-owner')
		approval: model.sha(namespace)
	}
	policy := roombackup.FolderPolicy{
		target: 'local'
		access: fn [grant, s] (session string) !roombackup.StreamAccess {
			if !s.live() || !s.tree.intact() { return error(unavailable) }
			revision := grant(session)
			return roombackup.StreamAccess{revision != '', true, true, 'local', 'fixture', revision}
		}
		key:    fn [secret, s] () !string {
			if !s.live() { return error(unavailable) }
			return secret
		}
	}
	store := roombackup.batch_folder(s.tree.dirs.data, s.tree.dirs.state, scope, policy)!
	service := roombackup.upload_service(store.target(), 60000)!
	h.on_close(fn [service] () ! { service.close()! }) or {
		service.close()!
		return err
	}
	return BackupFixture{h, service, store, secret, namespace}
}

pub fn (b BackupFixture) object() TestObject {
	return backup_object(b.service)
}

// An in-process fixture handoff can reopen encrypted slots only on the
// receiving host's original private tree and with a new policy callback.
pub fn (b BackupFixture) reopen(h Host, grant BackupGrant) !BackupFixture {
	mut prior := b.host.instance
	prior.lifecycle.lock()
	defer { prior.lifecycle.unlock() }
	if !prior.handed || prior.tree.dirs.root != h.instance.tree.dirs.root || !prior.tree.intact() {
		return error(unavailable)
	}
	return h.attach_backups(grant, b.secret, b.namespace)!
}

pub fn (b BackupFixture) read(session string, copy_id string, after i64) ![]u8 {
	mut s := b.host.instance
	s.enter()!
	defer { s.work.done() }
	return b.store.read_batch(session, copy_id, after)!.bytes
}
