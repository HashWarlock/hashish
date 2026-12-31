module mcpclient

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.keystore
import hashish.internal.model
import rand

fn (s ServerSettings) account_key(row durable.McpSelection, slot string) !string {
	if !model.valid_uuid(slot) && durable.mcp_slot_version(slot) == 0 { return error(refused) }
	return model.sha([s.target.principal, s.target.product, s.target.workspace, s.target.server,
		row.life, row.epoch, row.route, slot].join('\x00'))[7..]
}

fn (s ServerSettings) retire_slot(row durable.McpSelection, slot string) {
	if !model.valid_uuid(slot) && durable.mcp_slot_version(slot) == 0 { return }
	// Slots created before the reservation journal need one direct deletion.
	// New slots are removed by collect_accounts, with durable retries.
	if s.store.tracks_slot(s.target.principal, row, slot) or { return } { return }
	key := s.account_key(row, slot) or { return }
	keystore.erase_mcp(key) or {}
}

fn (s ServerSettings) retire_account(row durable.McpSelection) {
	slot := s.store.account(s.target.principal, row) or { return }
	s.retire_slot(row, slot)
	s.collect_accounts() or { s.policy.pending(s.target) }
}

// Retry cleanup on activation, after publication, or from a trusted host.
// The journal and derived vault keys are scoped to this authenticated user.
pub fn (s ServerSettings) collect_accounts() !int {
	return s.store.collect_slots(s.target.principal, fn [s] (row durable.McpSelection, slot string) ! {
		keystore.erase_mcp(s.account_key(row, slot)!)!
	}) or { return error(refused) }
}

fn (s ServerSettings) account_scope(base SettingsSnapshot) !string {
	if base.row.source == '' && base.rights.source != '' { return error(refused) }
	if base.choice.transport.kind != 'http' { return '' }
	slot := s.store.account(s.target.principal, base.row)!
	if base.row.source != '' && !s.source_session(base, durable.mcp_slot_version(slot)) {
		return error(refused)
	}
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
	return base.row.source == '' && contracts.mcp_route_signin(rights == base.rights && rights.generation > 0, rights.fields() >= 2,
		base.choice.transport.kind == 'http', s.request(base) == req, !allowed)
}

// Only a trusted sign-in adapter supplies the bearer. Store it under a
// fresh OS key before publishing the pointer. Never erase a competing
// writer's key on rollback or on stale callback delivery.
pub fn (s ServerSettings) select_bearer(req SettingsRequest, token string) ! {
	if token == '' { return error(refused) }
	s.write_account(req, token, '', 0)!
}

pub fn (s ServerSettings) sign_out(req SettingsRequest) ! {
	s.write_account(req, '', '', 0)!
}

fn (s ServerSettings) write_account(req SettingsRequest, token string, by string, version i64) ! {
	id := s.line_key()
	s.policy.lines.enter(id, chan int{})!
	defer { s.policy.lines.leave(id) }
	base := s.snapshot()!
	clearing := token == ''
	current := fn [s, req, base, by, version, clearing] () bool {
		return s.account_allowed(base, req, by, version, clearing)
	}
	if !current() { return error(refused) }
	old := s.store.account(s.target.principal, base.row)!
	if clearing {
		s.store.select_account(s.target.principal, base.row, old, 'out', current) or { return error(refused) }
	} else {
		prefix := if by == '' { '' } else { version.str() + '/' }
		slot := prefix + rand.uuid_v4()
		key := s.account_key(base.row, slot)!
		s.store.reserve_slot(s.target.principal, base.row, slot) or { return error(refused) }
		s.store.publish_account(s.target.principal, base.row, old, slot, current, fn [key, token] () ! {
			keystore.store_mcp(key, token)!
		}) or {
			s.collect_accounts() or { s.policy.pending(s.target) }
			return error(refused)
		}
	}
	s.retire_slot(base.row, old)
	s.collect_accounts() or { s.policy.pending(s.target) }
}
