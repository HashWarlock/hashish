module roomsecrets

import hashish.internal.contracts

// One namespace per authenticated host. Record callbacks run under the
// journal guard and deal only with Thing IDs and opaque tokens.
pub struct Associations {
pub:
	reserve fn (string, string) !string @[required]
	commit  fn (string, string) !string @[required]
	cancel  fn (string, string) !       @[required]
	remove  fn (string, string) !       @[required]
	bound   fn (string, string) !bool   @[required]
	pending fn () ![]string             @[required]
}

// Use this constructor only for a dedicated Things store. A caller must
// never attach the same record namespace to multiple private vaults.
pub fn linked_host(root string, product string, principal string, policy Policy, records Associations) !Host {
	return host(root, product, principal, policy)!.linked(records)!
}

fn (h Host) linked(records Associations) !Host {
	linked := Host{ ...h, records: records }
	linked.reconcile()!
	return linked
}

fn (h Host) bound(b Binding) !bool {
	if records := h.records {
		return records.bound(b.thing, b.token) or { return refusal(failed) }
	}
	return true
}

fn (s &Journal) discard(item Item) ! {
	s.begin()!
	s.forget(item)!
	s.publish()!
	s.recover()!
}

fn (s &Journal) reconcile_item(item Item) ! {
	b := item.binding
	bound := s.host.bound(b) or { return refusal(failed) }
	if contracts.vault_binding_recovery(true, bound, identifier(b.thing) && digest(b.token)) == 1 {
		s.discard(item)!
	}
}

// The host guard excludes in-flight promotions. A pending token with
// ciphertext is discarded before the reservation is cancelled. A lost
// commit reply has a committed record and survives this sweep.
pub fn (h Host) reconcile() ! {
	records := h.records or { return refusal(denied) }
	s := h.session(h.admit('recover', '')!)!
	defer { s.close() }
	for {
		key := records.pending() or { return refusal(failed) }
		if key.len == 0 { break }
		if key.len != 2 || !identifier(key[0]) || !digest(key[1]) { return refusal(denied) }
		rows := s.rows('SELECT token,thing,vault,slot,parts FROM items WHERE token=? AND thing=?', [
			key[1],
			key[0],
		], 1)!
		if rows.len == 1 { s.reconcile_item(item_from(rows[0])!)! }
		h.check(s.grant)!
		records.cancel(key[0], key[1]) or { return refusal(failed) }
	}
	mut after := ''
	for {
		page := s.rows('SELECT token,thing,vault,slot,parts FROM items WHERE token>? ORDER BY token LIMIT 50', [after], 50)!
		for row in page {
			item := item_from(row)!
			after = item.binding.token
			s.reconcile_item(item)!
		}
		if page.len < 50 { break }
	}
	h.check(s.grant)!
}

fn (s &Journal) reserve(b Binding, attempt int) !bool {
	records := s.host.records or { return true }
	reply := records.reserve(b.thing, b.token) or { return refusal(failed) }
	match contracts.vault_reservation(attempt, reply == 'reserved', reply == 'collision', s.host.live(s.grant)) {
		1 { return true }
		2 { return false }
		else { return refusal(denied) }
	}
}

fn (s &Journal) promote(b Binding) !bool {
	records := s.host.records or { return true }
	s.host.check(s.grant)!
	result := records.commit(b.thing, b.token) or {
		// If the store cannot resolve a lost reply, leave the pair for
		// startup. Never remove an unconfirmed or committed association.
		s.reconcile_item(s.required(b.token)!)!
		records.cancel(b.thing, b.token) or { return refusal(failed) }
		return refusal(failed)
	}
	if result != 'committed' {
		s.reconcile_item(s.required(b.token)!)!
		records.cancel(b.thing, b.token) or { return refusal(failed) }
		if result != 'changed' { return refusal(failed) }
		s.host.check(s.grant)!
		return false
	}
	s.host.check(s.grant)!
	return true
}

fn (s &Journal) unlink(b Binding) ! {
	if records := s.host.records {
		s.host.check(s.grant)!
		records.remove(b.thing, b.token) or { return refusal(failed) }
	}
}
