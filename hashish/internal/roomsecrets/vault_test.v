module roomsecrets

import crypto.sha256
import hashish.internal.keystore
import hashish.internal.model { field, parse_json, string_list }
import os
import rand
import time

@[heap]
struct Accounts {
	root string
mut:
	keys       map[string][]u8
	parts      map[string][]u8
	epoch      i64 = 1
	blocked    string
	offline    string
	change     string
	interrupt  string
	reads      int
	writes     int
	loads      int
	erases     int
	provisions int
}

fn accounts() !&Accounts {
	path := os.real_path(os.temp_dir())
	root := os.join_path(path, 'secrets-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return &Accounts{ root: root }
}

fn (mut p Accounts) provision(id string) !string {
	p.provisions++
	if id !in p.keys { p.keys[id] = sha256.sum(id.bytes()) }
	if p.interrupt == 'provision' { return error('private provision failure') }
	return sha256.sum(p.keys[id]).hex()
}

fn (mut p Accounts) load(id string, _ string) ![]u8 {
	p.loads++
	if p.offline == id { return keystore.VaultKeyMissing{} }
	key := p.keys[id] or { return keystore.VaultKeyMissing{} }
	if p.change == 'load' { p.epoch++ }
	return key.clone()
}

fn (mut p Accounts) store(slot string, part int, value []u8) ! {
	p.writes++
	p.parts[slot + part.str()] = value.clone()
	if p.change == 'store' { p.epoch++ }
	if p.interrupt == 'store' + part.str() { return error('private storage failure') }
}

fn (mut p Accounts) read(slot string, part int) ![]u8 {
	p.reads++
	if p.interrupt == 'read' { return error('private read failure') }
	item := p.parts[slot + part.str()] or { return []u8{} }
	return item.clone()
}

fn (mut p Accounts) erase(slot string, part int) ! {
	p.erases++
	if p.interrupt == 'erase' { return error('private erase failure') }
	p.parts.delete(slot + part.str())
}

fn (mut p Accounts) host() Host {
	return Host{p.root, sha256.hexhash('synthetic'), fn [p] (op string, item string) i64 {
		if op == p.blocked || item == 'forbidden' { return 0 }
		return p.epoch
	}, Backend{
		provision: fn [mut p] (id string) !string { return p.provision(id)! }
		load:      fn [mut p] (id string, fp string) ![]u8 { return p.load(id, fp)! }
		store:     fn [mut p] (slot string, part int, value []u8) ! { p.store(slot, part, value)! }
		read:      fn [mut p] (slot string, part int) ![]u8 { return p.read(slot, part)! }
		erase:     fn [mut p] (slot string, part int) ! { p.erase(slot, part)! }
	}, none}
}

fn check_value(h Host, token string, want []u8) ! {
	h.with_secret('app', token, fn [want] (data []u8) ! {
		assert data == want
	})!
}

fn no_use(_ []u8) ! {
	assert false
}

@[heap]
struct Borrow {
mut:
	value []u8
}

fn test_interrupted_registration_and_replayed_prepare_never_recreate_a_verified_key() ! {
	mut p := accounts()!
	defer { os.rmdir_all(p.root) or {} }
	h := p.host()
	if _ := h.put('app', [u8(1)]) {
		assert false
	} else {
		assert err.msg() == key_missing
	}
	assert p.keys.len == 0
	p.interrupt = 'provision'
	if _ := h.initialize() {
		assert false
	} else {
		assert err.msg() == failed
	}
	assert p.keys.len == 1
	p.interrupt = ''
	a := p.host().initialize()!
	assert a.primary in p.keys
	assert a == h.initialize()!
	assert p.provisions == 2
	p.offline = a.primary
	p.interrupt = 'provision'
	if _ := h.prepare(a.primary) {
		assert false
	}
	pending := h.position()!
	assert pending.kind == 'preparing'
	assert pending.target in p.keys
	if _ := h.switch_vault(a.primary, pending.target) {
		assert false
	}
	p.interrupt = ''
	b := p.host().prepare(a.primary)!
	assert b == pending
	assert b == h.prepare(a.primary)!
	assert p.provisions == 4
	assert p.keys.len == 2
	p.keys[b.target] = []u8{len: 32, init: 7}
	if _ := h.prepare(a.primary) {
		assert false
	} else {
		assert err.msg() == key_missing
	}
	if _ := h.switch_vault(a.primary, b.target) {
		assert false
	}
	assert p.provisions == 4
	h.cancel(a.primary, b.target)!
	h.cancel(a.primary, b.target)!
	assert h.position()! == a
	next := h.prepare(a.primary)!
	assert next.target != b.target
	h.cancel(a.primary, b.target) or {
		assert err.msg() == denied
		assert h.position()! == next
		return
	}
	assert false
}

fn test_interrupted_native_write_and_lost_cleanup_resume_after_reopen() ! {
	mut p := accounts()!
	defer { os.rmdir_all(p.root) or {} }
	h := p.host()
	h.initialize()!
	token := h.put('app', [u8(1)])!
	large := []u8{len: 65536, init: u8(index % 239)}
	for stage in ['store0', 'store1'] {
		p.interrupt = stage
		h.replace('app', token, large) or {
			assert err.msg() == failed
			assert p.parts.len > 1
			p.interrupt = ''
			check_value(p.host(), token, [u8(1)])!
			assert p.parts.len == 1
			continue
		}
		assert false
	}
	p.interrupt = 'erase'
	h.replace('app', token, large) or { assert err.msg() == failed }
	assert p.parts.len == 3
	p.interrupt = ''
	check_value(p.host(), token, large)!
	assert p.parts.len == 2
	p.interrupt = 'erase'
	h.remove('app', token) or { assert err.msg() == failed }
	p.interrupt = ''
	assert p.host().saved_things()!.len == 0
	assert p.parts.len == 0
	h.remove('app', token)!
	h.replace('app', token, large) or {
		assert err.msg() == denied
		return
	}
	assert false
}

fn test_secret_scope_grant_changes_and_borrowed_bytes() ! {
	mut p := accounts()!
	defer { os.rmdir_all(p.root) or {} }
	h := p.host()
	a := h.initialize()!
	token := h.put('app', 'private marker 9657'.bytes())!
	accesses := p.loads
	h.with_secret('other', token, no_use) or { assert err.msg() == denied }
	h.with_secret('forbidden', token, no_use) or { assert err.msg() == denied }
	h.remove('other', token)!
	assert p.loads == accesses
	p.blocked = 'inventory'
	if _ := h.saved_things() {
		assert false
	}
	p.blocked = 'prepare'
	if _ := h.prepare(a.primary) {
		assert false
	}
	p.blocked = 'get'
	h.with_secret('app', token, no_use) or { assert err.msg() == denied }
	p.blocked = ''
	p.change = 'load'
	h.with_secret('app', token, no_use) or { assert err.msg() == denied }
	p.change = 'store'
	h.replace('app', token, [u8(2)]) or { assert err.msg() == denied }
	p.change = ''
	check_value(h, token, 'private marker 9657'.bytes())!
	assert p.parts.len == 1
	for fail in [false, true] {
		mut observed := &Borrow{}
		h.with_secret('app', token, fn [mut observed, fail] (data []u8) ! {
			observed.value = data[..]
			if fail { return error('private callback detail') }
		}) or { assert fail && err.msg() == failed }
		assert observed.value.len == 'private marker 9657'.len
		assert observed.value.all(it == 0)
	}
	p.offline = a.primary
	h.with_secret('app', token, no_use) or { assert err.msg() == key_missing }
	before := p.loads
	h.remove('app', token)!
	assert p.loads == before
	assert p.parts.len == 0
}

fn test_values_sealed_outside_the_table_survive_rotation() ! {
	mut p := accounts()!
	defer { os.rmdir_all(p.root) or {} }
	h := p.host()
	a := h.initialize()!
	plain := 'Vroom synthetic carry-over 6153'.bytes()
	token := h.put('app', plain)!
	blob := h.seal(plain)!
	assert blob.nonce != h.seal(plain)!.nonce
	assert blob.vault == a.primary
	if _ := h.seal([]u8{len: 65537}) {
		assert false
	}
	if _ := h.put('app', []u8{len: 65537}) {
		assert false
	}
	b := h.prepare(a.primary)!
	at := h.switch_vault(a.primary, b.target)!
	assert at == p.host().switch_vault(a.primary, b.target)!
	assert at == h.prepare(a.primary)!
	h.cancel(a.primary, b.target) or { assert err.msg() == denied }
	h.finish(at.primary)!
	h.finish(at.primary)!
	if _ := h.prepare(a.primary) {
		assert false
	}
	assert h.position()!.kind == 'idle'
	assert h.seal(plain)!.vault == at.primary
	assert p.keys.len == 2
	p.host().unseal(blob, fn [plain] (v []u8) ! {
		assert v == plain
	})!
	p.offline = a.primary
	h.unseal(blob, no_use) or { assert err.msg() == key_missing }
	check_value(h, token, plain)!
	db := os.read_bytes(os.join_path(p.root, h.file()))!
	assert !db.bytestr().contains(plain.bytestr())
	for _, part in p.parts {
		assert !db.bytestr().contains(part.bytestr())
	}
	for _, key in p.keys {
		assert !db.bytestr().contains(key.bytestr())
	}
	h.replace('app', token, [])!
	check_value(h, token, [])!
}

fn test_durable_page_cursor_new_writes_replacements_deletes_and_source_offline() ! {
	mut p := accounts()!
	defer { os.rmdir_all(p.root) or {} }
	h := p.host()
	first := h.initialize()!
	mut tokens := []string{}
	for _ in 0 .. 19 { tokens << h.put('app', [u8(1)])! }
	tokens.sort()
	target := h.prepare(first.primary)!.target
	h.switch_vault(first.primary, target)!
	assert !h.finish_page(target)!
	assert h.position()!.source == first.primary
	p.offline = first.primary
	check_value(h, tokens[15], [u8(1)])!
	if _ := h.finish_page(target) {
		assert false
	} else {
		assert err.msg() == key_missing
	}
	h.replace('app', tokens[16], [u8(2)])!
	h.remove('app', tokens[17])!
	last := h.put('app', [u8(3)])!
	h.replace('app', tokens[18], [u8(4)])!
	p.host().finish(target)!
	check_value(h, tokens[16], [u8(2)])!
	check_value(h, tokens[18], [u8(4)])!
	check_value(h, last, [u8(3)])!
	h.with_secret('app', tokens[17], no_use) or { assert err.msg() == denied }
	assert p.parts.len == 19
	assert h.position()!.kind == 'idle'
}

fn test_refuse_unreadable_destination_even_if_no_source_is_left() ! {
	mut p := accounts()!
	defer { os.rmdir_all(p.root) or {} }
	h := p.host()
	a := h.initialize()!
	b := h.prepare(a.primary)!
	h.switch_vault(a.primary, b.target)!
	token := h.put('app', [u8(1)])!
	first := p.parts.keys()[0]
	p.parts[first] = []u8{len: 40, init: 65}
	if _ := h.finish_page(b.target) {
		assert false
	} else {
		assert value_damaged(err)
	}
	assert h.position()!.kind == 'transferring'
	h.replace('app', token, [u8(2)])!
	h.finish(b.target)!
	assert h.position()!.kind == 'idle'
}

fn test_inventory_pinned_first_token_order_and_keeping_past_a_page() ! {
	mut p := accounts()!
	defer { os.rmdir_all(p.root) or {} }
	h := p.host()
	a := h.initialize()!
	seed_inventory(h, a.primary)!
	path := os.join_path(os.dir(@FILE), 'testdata', 'pi-secrets.json')
	expected := string_list(parse_json(os.read_file(path)!)!.as_map(), 'inventory')
	assert h.saved_things()! == expected
	assert p.reads == 0 && p.loads == 1
	mut tokens := []string{}
	mut samples := []i64{}
	for _ in 0 .. 70 {
		sw := time.new_stopwatch()
		tokens << h.put('app', [u8(7)])!
		samples << sw.elapsed().microseconds()
	}
	samples.sort()
	println('Secrets metadata and simulated custody, 70 puts, microseconds p50=' + samples[34].str() + ' p95=' + samples[66].str())
	before := p.loads
	h.keep_only('app', [tokens[0], tokens[68]])!
	assert p.loads == before
	assert p.parts.len == 2
	assert h.saved_things()!.len == 68
	check_value(h, tokens[68], [u8(7)])!
	h.keep_only('app', [])!
	assert h.saved_things()! == expected
	assert p.parts.len == 0
}

fn seed_inventory(h Host, vault string) ! {
	s := h.session(h.admit('inventory', '')!)!
	defer { s.close() }
	s.begin()!
	for i in 0 .. 70 {
		token := (i + 1).hex()
		s.one('INSERT INTO items VALUES(?,?,?,?,?)', [
			'0'.repeat(64 - token.len) + token,
			'item-' + (i % 67).str(),
			vault,
			opaque()!,
			'1',
		])!
	}
	s.publish()!
}

fn attempt_change(h Host, at Position) string {
	h.change(at, 'start') or { return err.msg() }
	return 'rotated'
}

fn test_competing_owner_requests_check_the_exact_confirmed_position() ! {
	mut p := accounts()!
	defer { os.rmdir_all(p.root) or {} }
	h := p.host()
	at := h.initialize()!
	token := h.put('app', [u8(57)])!
	p.blocked = 'change'
	if _ := h.change(at, 'start') {
		assert false
	} else {
		assert err.msg() == denied
	}
	p.blocked = ''
	p.offline = at.primary
	if _ := h.change(at, 'start') {
		assert false
	} else {
		assert err.msg() == 'pi.secrets.migration-failed'
	}
	assert h.position()! == at
	assert p.keys.len == 1
	p.offline = ''
	if _ := h.change(at, 'resume') {
		assert false
	}
	first := spawn attempt_change(h, at)
	second := spawn attempt_change(p.host(), at)
	mut results := [first.wait(), second.wait()]
	results.sort()
	assert results == ['pi.secrets.vault-changed', 'rotated']
	assert p.keys.len == 2
	assert h.position()!.kind == 'idle'
	check_value(h, token, [u8(57)])!
}

fn test_owner_settings_cancel_then_resume_the_same_reserved_target() ! {
	mut p := accounts()!
	defer { os.rmdir_all(p.root) or {} }
	h := p.host()
	at := h.initialize()!
	token := h.put('app', [u8(42)])!
	p.interrupt = 'provision'
	if _ := h.change(at, 'start') {
		assert false
	} else {
		assert err.msg() == 'pi.secrets.migration-failed'
	}
	reservation := p.host().position()!
	assert reservation.kind == 'preparing'
	assert h.change(reservation, 'cancel')! == at
	if _ := h.change(at, 'start') {
		assert false
	}
	new_reservation := h.position()!
	assert new_reservation.target != reservation.target
	if _ := h.change(reservation, 'resume') {
		assert false
	} else {
		assert err.msg() == 'pi.secrets.vault-changed'
	}
	p.interrupt = 'read'
	if _ := h.change(new_reservation, 'resume') {
		assert false
	}
	transit := p.host().position()!
	assert transit.kind == 'transferring'
	assert transit.primary == new_reservation.target
	if _ := h.change(transit, 'cancel') {
		assert false
	}
	p.interrupt = ''
	done := p.host().change(transit, 'resume')!
	assert done == h.position()!
	assert done.kind == 'idle'
	assert done.primary == new_reservation.target
	check_value(h, token, [u8(42)])!
}

fn test_malformed_selection_and_unregistered_row_refuse_key_access_and_replacement() ! {
	mut p := accounts()!
	defer { os.rmdir_all(p.root) or {} }
	h := p.host()
	h.initialize()!
	token := h.put('app', [u8(1)])!
	loads := p.loads
	update_fixture(h, 'UPDATE items SET vault=?', [opaque()!])!
	h.with_secret('app', token, no_use) or { assert err.msg() == denied }
	h.replace('app', token, [u8(5)]) or { assert err.msg() == denied }
	assert p.loads == loads
	update_fixture(h, 'UPDATE selection SET stage=?', ['bad'])!
	if _ := h.initialize() {
		assert false
	} else {
		assert err.msg() == denied
	}
	if _ := h.put('app', [u8(7)]) {
		assert false
	}
	update_fixture(h, 'DELETE FROM selection WHERE id=1', [])!
	if _ := h.initialize() {
		assert false
	} else {
		assert err.msg() == denied
	}
	assert p.loads == loads && p.provisions == 1
}

fn update_fixture(h Host, query string, args []string) ! {
	s := h.session(h.admit('initialize', '')!)!
	defer { s.close() }
	s.begin()!
	s.one(query, args)!
	s.publish()!
}

fn seed_mixed(h Host) ! {
	s := h.session(h.admit('finish', '')!)!
	defer { s.close() }
	state := s.selection()!
	for i in 1 .. 18 {
		id := i.hex()
		token := '0'.repeat(64 - id.len) + id
		reg := if i % 2 == 1 { state.other } else { state.primary }
		s.write_item(Item{ binding: Binding{token, 'app'} }, reg, [u8(i)], false)!
	}
	// The interrupted source has no committed item, only an intent.
	// Unpublished destination writes serialize behind the journal guard.
	blob := h.backend.wrap(state.other, Binding{opaque()!, 'app'}, [u8(19)])!
	s.stage(blob)!
}

fn test_pinned_sweep_visits_both_registrations_and_collects_the_unbound_source() ! {
	mut p := accounts()!
	defer { os.rmdir_all(p.root) or {} }
	h := p.host()
	first := h.initialize()!
	target := h.prepare(first.primary)!.target
	h.switch_vault(first.primary, target)!
	seed_mixed(h)!
	path := os.join_path(os.dir(@FILE), 'testdata', 'pi-secrets.json')
	sweep := field(parse_json(os.read_file(path)!)!.as_map(), 'sweep').as_map()
	bounds := field(sweep, 'bounds').as_array()
	visits := string_list(sweep, 'visits')
	moves := string_list(sweep, 'moves')
	discards := string_list(sweep, 'discards')
	reads := p.reads
	writes := p.writes
	erases := p.erases
	assert !h.finish_page(target)!
	assert p.reads - reads == bounds[0].str().int()
	assert p.host().finish_page(target)!
	assert p.reads - reads == visits.len
	assert p.writes - writes == moves.len
	assert p.erases - erases == moves.len + discards.len
	assert h.saved_things()! == ['app']
	p.offline = first.primary
	for row in visits {
		id := row.int().hex()
		check_value(h, '0'.repeat(64 - id.len) + id, [u8(row.int())])!
	}
}

@[heap]
struct LinkedProbe {
	fault string
mut:
	calls   int
	pending []string
	saved   string
	live    bool
	unclear bool
}

fn (mut p LinkedProbe) links() Associations {
	return Associations{
		reserve: fn [mut p] (thing string, token string) !string {
			p.calls++
			if p.fault == 'exhausted' || (p.fault == 'collision' && p.calls == 1) {
				return 'collision'
			}
			p.pending = [thing, token]
			p.saved = token
			if p.fault == 'reserve' { return error('interrupted') }
			return 'reserved'
		}
		commit:  fn [mut p] (thing string, token string) !string {
			assert p.pending == [thing, token]
			if p.fault == 'changed' { return 'changed' }
			if p.fault in ['before', 'unclear'] {
				p.unclear = p.fault == 'unclear'
				return error('interrupted')
			}
			p.live = true
			p.pending.clear()
			if p.fault == 'after' { return error('interrupted') }
			return 'committed'
		}
		bound:   fn [p] (thing string, token string) !bool {
			if p.unclear { return error('unavailable') }
			return thing == 'app' && p.saved == token && p.live
		}
		cancel:  fn [mut p] (_ string, _ string) ! { p.pending.clear() }
		remove:  fn [mut p] (_ string, _ string) ! { p.live = false }
		pending: fn [p] () ![]string { return p.pending.clone() }
	}
}

fn test_pinned_put_promotion_and_recovery_interruptions() ! {
	path := os.join_path(os.dir(@FILE), 'testdata', 'pi-secrets.json')
	writes := field(parse_json(os.read_file(path)!)!.as_map(), 'writes').as_array()
	assert writes.len == 10
	for sample in writes {
		row := sample.as_map()
		fault := field(row, 'fault').str()
		mut p := accounts()!
		defer { os.rmdir_all(p.root) or {} }
		mut records := &LinkedProbe{ fault: fault }
		h := p.host().linked(records.links())!
		h.initialize()!
		if fault == 'insert' { p.interrupt = 'store0' }
		mut returned := true
		token := h.put('app', [u8(9)]) or {
			returned = false
			''
		}
		if fault == 'unclear' {
			assert p.parts.len == 1 && records.pending.len == 2
			h.reconcile() or { assert err.msg() == failed }
			assert p.parts.len == 1
			records.unclear = false
		}
		if fault == 'remove' { records.live = false }
		p.interrupt = ''
		assert returned == field(row, 'returned').bool(), fault
		if returned {
			assert token == records.saved
		}
		assert records.calls == field(row, 'attempts').str().int(), fault
		r := p.host().linked(records.links())!
		live := field(row, 'live').bool()
		assert records.pending.len == 0 && records.live == live, fault
		assert p.parts.len == int(live), fault
		assert r.saved_things()!.len == int(live), fault
		if live { check_value(r, records.saved, [u8(9)])! }
	}
}
