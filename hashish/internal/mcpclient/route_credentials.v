module mcpclient

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.keystore
import hashish.internal.model
import rand

fn (s ServerSettings) account_key(row durable.McpSelection, slot string) !string {
	if !model.valid_uuid(slot) { return error(refused) }
	return model.sha([s.target.principal, s.target.product, s.target.workspace, s.target.server,
		row.life, row.epoch, row.route, slot].join('\x00'))[7..]
}

fn (s ServerSettings) retire_slot(row durable.McpSelection, slot string) {
	if !model.valid_uuid(slot) { return }
	key := s.account_key(row, slot) or { return }
	// Slot selection was already revoked durably. System-vault deletion
	// is best effort and cannot reselect an expired credential.
	keystore.erase_mcp(key) or {}
}

fn (s ServerSettings) retire_account(row durable.McpSelection) {
	slot := s.store.account(s.target.principal, row) or { return }
	s.retire_slot(row, slot)
}

fn (s ServerSettings) account_scope(base SettingsSnapshot) !string {
	if base.choice.transport.kind != 'http' { return '' }
	slot := s.store.account(s.target.principal, base.row)!
	if slot == '' && base.row.epoch == base.row.life {
		// A pre-migration server may use its existing peer credential
		// until sign-out, a new sign-in or the first move.
		legacy := binding(s.target.principal, s.target.product, base.choice.peer)!
		return legacy[7..]
	}
	return s.account_key(base.row, slot)!
}

fn (s ServerSettings) signable(base SettingsSnapshot, req SettingsRequest) bool {
	allowed := s.admitted(base.row.route)
	rights := s.rights()
	return contracts.mcp_route_signin(rights == base.rights && rights.generation > 0, rights.fields() >= 2,
		base.choice.transport.kind == 'http', s.request(base) == req, !allowed)
}

// Only a trusted sign-in adapter supplies the bearer. Store it under a
// fresh OS key before publishing the pointer. Never erase a competing
// writer's key on rollback or on stale callback delivery.
pub fn (s ServerSettings) select_bearer(req SettingsRequest, token string) ! {
	if token == '' { return error(refused) }
	s.change_account(req, token)!
}

pub fn (s ServerSettings) sign_out(req SettingsRequest) ! {
	s.change_account(req, '')!
}

fn (s ServerSettings) change_account(req SettingsRequest, token string) ! {
	id := s.line_key()
	s.policy.lines.enter(id, chan int{})!
	defer { s.policy.lines.leave(id) }
	base := s.snapshot()!
	if !s.signable(base, req) { return error(refused) }
	old := s.store.account(s.target.principal, base.row)!
	slot := if token == '' { 'out' } else { rand.uuid_v4() }
	if token != '' {
		key := s.account_key(base.row, slot)!
		keystore.store_mcp(key, token) or {
			s.retire_slot(base.row, slot)
			return error(refused)
		}
	}
	s.store.select_account(s.target.principal, base.row, old, slot, fn [s, req, base] () bool {
		return s.signable(base, req)
	}) or {
		s.retire_slot(base.row, slot)
		return error(refused)
	}
	s.retire_slot(base.row, old)
}
