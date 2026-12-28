module roombackup

import crypto.aes
import crypto.rand
import encoding.hex
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { valid_digest, valid_principal }
import json2

const magic = 'VROOM01\n'
const invalid = 'Invalid workspace backup, identity, approval or key'

pub struct Scope {
pub:
	product  string
	user     string
	approval string
	name     string
	radius   ?Radius
}

// Recheck the signed-in identity and keystore immediately before I/O.
// Publication also needs a complete payload and an empty destination.
pub struct Authorization {
pub:
	approved    bool
	identity    bool
	key_current bool
}

fn (auth Authorization) publish(complete bool, empty bool) ! {
	if !contracts.backup_publish(complete, empty, auth.approved, auth.identity, auth.key_current) {
		return error('Workspace access, destination or backup key changed')
	}
}

struct Archive {
	version int
	totals  durable.WorkspaceTotals
	items   []chord.HistoryRevision
}

// The selected folder may change across computers. The public name,
// approved product, policy and user must still match exactly.
fn (scope Scope) associated() ![]u8 {
	destination(scope.name)!
	if !valid_digest(scope.approval) || !valid_principal(scope.user) { return error(invalid) }
	mut fields := [magic, scope.product, scope.approval, scope.user, scope.name]
	if remote := scope.radius {
		fields << ['radius', remote.gateway, remote.server]
	}
	return json2.encode(fields).bytes()
}

fn seal(scope Scope, secret string, archive Archive) ![]u8 {
	plain := json2.encode(archive)
	if !contracts.backup_budget(0, plain.len) { return error('Backup exceeds 16 MiB') }
	key := hex.decode(secret) or { return error(invalid) }
	if key.len != 32 { return error(invalid) }
	cipher := aes.new_aes_gcm(key)!
	nonce := rand.bytes(aes.gcm_nonce_size)!
	mut output := magic.bytes()
	output << nonce
	output << cipher.encrypt(plain.bytes(), nonce, scope.associated()!)!
	return output
}

fn open_archive(scope Scope, secret string, data []u8) !Archive {
	if !contracts.backup_envelope(data.len, data.len >= 8 && data[..8].bytestr() == magic) {
		return error(invalid)
	}
	key := hex.decode(secret) or { return error(invalid) }
	if key.len != 32 { return error(invalid) }
	cipher := aes.new_aes_gcm(key)!
	plain := cipher.decrypt(data[20..], data[8..20], scope.associated()!) or { return error(invalid) }
	record := json2.decode[Archive](plain.bytestr(), strict: true) or { return error(invalid) }
	if record.version != 1 || json2.encode(record) != plain.bytestr()
		|| durable.check_workspace(scope.product, record.items)! != record.totals {
		return error(invalid)
	}
	return record
}

pub fn backup(root string, target string, scope Scope, secret string, guard fn () !Authorization) !durable.WorkspaceTotals {
	dir := if target == 'radius' { '' } else { folder(root, target)! }
	if (scope.radius != none) != (dir == '') { return error(invalid) }
	scope.associated()!
	items := durable.workspace_history(root, scope.product)!
	totals := durable.check_workspace(scope.product, items)!
	data := seal(scope, secret, Archive{1, totals, items})!
	// Never publish an unreadable archive, even after a codec change.
	open_archive(scope, secret, data)!
	if remote := scope.radius {
		remote.transfer(scope, true, encode_batch(data)!, guard)!
	} else {
		save(dir, scope.name, data, guard)!
	}
	return totals
}

pub fn restore(root string, target string, scope Scope, secret string, guard fn () !Authorization) !durable.WorkspaceTotals {
	data := if remote := scope.radius {
		if target != 'radius' { return error(invalid) }
		decode_batch(remote.transfer(scope, false, [], guard)!)!
	} else {
		load(folder(root, target)!, scope.name)!
	}
	record := open_archive(scope, secret, data)!
	chord.restore_history(root, scope.product, record.items, fn [guard] (complete bool, empty bool) ! {
		auth := guard()!
		auth.publish(complete, empty)!
	})!
	return record.totals
}
