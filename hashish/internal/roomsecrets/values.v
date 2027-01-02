module roomsecrets

import crypto.subtle
import hashish.internal.contracts

struct Item {
	binding Binding
	vault   string
	slot    string
	parts   int
}

fn item_from(row []string) !Item {
	if !digest(row[0]) || !identifier(row[1]) || !digest(row[2]) || !digest(row[3])
		|| row[4] !in ['1', '2'] {
		return refusal(damaged)
	}
	return Item{Binding{row[0], row[1]}, row[2], row[3], row[4].int()}
}

fn (s &Journal) lookup(token string) !Item {
	if !digest(token) { return refusal(denied) }
	rows := s.rows('SELECT token,thing,vault,slot,parts FROM items WHERE token=? AND thing=?',
		[token, s.grant.thing], 1)!
	if rows.len == 0 { return Item{} }
	return item_from(rows[0])!
}

fn (s &Journal) required(token string) !Item {
	itm := s.lookup(token)!
	if itm.slot == '' { return refusal(denied) }
	return itm
}

// The only copy of the wrapped bytes is in the keychain. The first
// 16 characters are the nonce, the last 24 the authentication tag.
fn (s &Journal) open_item(state Selection, item Item) ![]u8 {
	reg := state.key_for(item.vault)!
	mut raw := []u8{}
	for part in 0 .. item.parts {
		mut data := s.host.backend.read(item.slot, part) or { return refusal(failed) }
		defer { subtle.secure_zero(mut data) }
		if data.len == 0 { return refusal(missing) }
		if data.len > 65536 || (part + 1 < item.parts && data.len != 65536) {
			return refusal(damaged)
		}
		raw << data
	}
	defer { subtle.secure_zero(mut raw) }
	if contracts.vault_parts(raw.len) != item.parts { return refusal(damaged) }
	body := raw.bytestr()
	blob := Sealed{reg.vault, reg.fingerprint, body[..16], body[16..body.len - 24], body[body.len - 24..]}
	return s.host.backend.unwrap(blob, item.binding)!
}

fn (s &Journal) stage(blob Sealed) !(string, int) {
	slot := opaque()!
	data := (blob.nonce + blob.ciphertext + blob.tag).bytes()
	parts := contracts.vault_parts(data.len)
	if parts == 0 { return refusal(failed) }
	s.begin()!
	s.abandoned(slot, parts)!
	s.publish()!
	for part in 0 .. parts {
		end := if part + 1 == parts { data.len } else { 65536 }
		s.host.backend.store(slot, part, data[part * 65536..end]) or { return refusal(failed) }
	}
	return slot, parts
}

fn (s &Journal) write_item(old Item, reg Registration, value []u8, sweep bool) ! {
	b := old.binding
	blob := s.host.backend.wrap(reg, b, value)!
	slot, parts := s.stage(blob)!
	s.begin()!
	if old.slot == '' {
		s.one('INSERT INTO items(token,thing,vault,slot,parts) VALUES(?,?,?,?,?)',
			[b.token, b.thing, reg.vault, slot, parts.str()])!
	} else {
		s.one('UPDATE items SET vault=?,slot=?,parts=? WHERE token=? AND thing=? AND vault=? AND slot=?',
			[reg.vault, slot, parts.str(), b.token, b.thing, old.vault, old.slot])!
		s.abandoned(old.slot, old.parts)!
	}
	s.one('DELETE FROM garbage WHERE slot=?', [slot])!
	if sweep { s.mark(b.token)! }
	s.publish()!
	s.recover()!
}

// Callers retain ownership of their input buffers. No credential bytes
// or exception details enter product logs, models or indexed documents.
pub fn (h Host) put(thing string, value []u8) !string {
	if thing == '' || value.len > max_value { return refusal(denied) }
	s := h.session(h.admit('put', thing)!)!
	defer { s.close() }
	state := s.selection()!
	for attempt in 0 .. 4 {
		token := opaque()!
		if s.rows('SELECT 1 FROM items WHERE token=?', [token], 1)!.len != 0 { continue }
		b := Binding{token, thing}
		if !s.reserve(b, attempt)! { continue }
		s.write_item(Item{ binding: b }, state.primary, value, false) or {
			if records := h.records { records.cancel(thing, token) or {} }
			return err
		}
		if s.promote(b)! { return token }
	}
	return refusal(failed)
}

pub fn (h Host) replace(thing string, token string, value []u8) ! {
	if thing == '' || value.len > max_value { return refusal(denied) }
	s := h.session(h.admit('replace', thing)!)!
	defer { s.close() }
	item := s.required(token)!
	if !h.bound(item.binding)! { return refusal(denied) }
	state := s.selection()!
	state.key_for(item.vault)!
	s.write_item(item, state.primary, value, false)!
}

fn (h Host) read(g Grant, token string) ![]u8 {
	s := h.session(g)!
	defer { s.close() }
	item := s.required(token)!
	if !h.bound(item.binding)! { return refusal(denied) }
	return s.open_item(s.selection()!, item)!
}

// The plaintext is borrowed only for this callback. Release the lock
// before invoking host code so it can perform a subsequent operation.
pub fn (h Host) with_secret(thing string, token string, use fn ([]u8) !) ! {
	if thing == '' { return refusal(denied) }
	g := h.admit('get', thing)!
	mut value := h.read(g, token)!
	defer { subtle.secure_zero(mut value) }
	if !h.bound(Binding{token, thing})! { return refusal(denied) }
	h.check(g)!
	use(value) or { return refusal(failed) }
}

fn (s &Journal) forget(item Item) ! {
	s.one('DELETE FROM items WHERE token=? AND thing=? AND slot=?',
		[item.binding.token, item.binding.thing, item.slot])!
	s.abandoned(item.slot, item.parts)!
}

pub fn (h Host) remove(thing string, token string) ! {
	if thing == '' { return refusal(denied) }
	s := h.session(h.admit('remove', thing)!)!
	defer { s.close() }
	if !digest(token) { return }
	item := s.lookup(token)!
	if item.slot == '' { return }
	s.unlink(item.binding)!
	s.discard(item)!
}

pub fn (h Host) keep_only(thing string, tokens []string) ! {
	if thing == '' { return refusal(denied) }
	s := h.session(h.admit('keepOnly', thing)!)!
	defer { s.close() }
	mut keep := map[string]bool{}
	for token in tokens {
		if !digest(token) { return refusal(denied) }
		keep[token] = true
	}
	mut after := ''
	s.begin()!
	for {
		page := s.rows('SELECT token,thing,vault,slot,parts FROM items WHERE thing=? AND token>? ORDER BY token LIMIT 64', [
			thing,
			after,
		], 64)!
		for row in page {
			item := item_from(row)!
			after = item.binding.token
			if after !in keep {
				s.unlink(item.binding)!
				s.forget(item)!
			}
		}
		if page.len < 64 { break }
	}
	s.publish()!
	s.recover()!
}

// Enumerate committed bindings only, preserving first-token order.
// Settings cannot read a value or a wrapping key via this projection.
pub fn (h Host) saved_things() ![]string {
	s := h.session(h.admit('inventory', '')!)!
	defer { s.close() }
	mut seen := map[string]bool{}
	mut things := []string{}
	mut after := ''
	for {
		rows := s.rows('SELECT token,thing FROM items WHERE token>? ORDER BY token LIMIT 64', [after], 64)!
		for row in rows {
			if !digest(row[0]) || !identifier(row[1]) { return refusal(damaged) }
			after = row[0]
			if row[1] in seen { continue }
			if !h.bound(Binding{row[0], row[1]})! { continue }
			seen[row[1]] = true
			things << row[1]
		}
		if rows.len < 64 { break }
	}
	h.check(s.grant)!
	return things
}
