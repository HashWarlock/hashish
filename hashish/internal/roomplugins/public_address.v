module roomplugins

// Pi's public-address store and server projections. See docs/vroom/PI-LICENSE.
// The store never binds a listener or resolves a name. The embedding server
// owns its loopback authority, identity, grants and other contributions.
import encoding.punycode
import hashish.internal.contracts
import hashish.internal.storage
import json2
import os

const address_db = '.hashstack/public-address.sqlite'
const address_table = 'CREATE TABLE public_address (' +
	'id INTEGER PRIMARY KEY CHECK(id=1), ' +
	'hosts TEXT NOT NULL CHECK(length(CAST(hosts AS BLOB)) BETWEEN 2 AND 8417)) WITHOUT ROWID'
const address_denied = 'Public address unavailable'

pub struct AddressGrant {
pub:
	role     string
	live     bool
	approved bool
}

pub struct AddressView {
pub:
	hosts  []string
	others []string
	origin string
}

pub struct AddressChange {
pub:
	add    []string
	remove []string
}

@[noinit]
pub struct Addresses {
	root      string
	authorize fn (bool) AddressGrant @[required]
	other     []string
}

pub fn public_addresses(root string, other []string, authorize fn (bool) AddressGrant) !Addresses {
	if root == '' || !os.is_dir(root) || os.is_link(root) || other.len > 256 {
		return error(address_denied)
	}
	mut unique := []string{}
	for name in other {
		if !address_name(name, true) { return error(address_denied) }
		if name !in unique { unique << name }
	}
	unique.sort()
	return Addresses{root, authorize, unique}
}

fn (a Addresses) allowed(edit bool) bool {
	g := a.authorize(edit)
	role := ['viewer', 'participant', 'editor', 'admin'].index(g.role) + 1
	return contracts.address_access(role, g.live, g.approved, edit)
}

// Stored names are already in browser spelling. In particular, an
// alternative numeric IPv4 spelling must never alias a stored value.
fn address_name(raw string, adding bool) bool {
	if raw.len < 1 || raw.len > 260 { return false }
	host := raw.all_before(':')
	if raw.contains(':') {
		port := raw.all_after(':')
		if port.len > 5 || !port.bytes().all(it.is_digit())
			|| !contracts.address_port(port.int(), port.len, port.int().str() == port, adding) {
			return false
		}
	}
	labels := host.split('.')
	for part in labels {
		if part == '' || part[0] == `-` || part[part.len - 1] == `-`
			|| !part.bytes().all(it.is_digit() || (it >= `a` && it <= `z`) || it == `-`) {
			return false
		}
		if adding && part.starts_with('xn--') {
			label := punycode.decode(part[4..]) or { return false }
			// Preserve the ASCII label, never display or route the decoded text.
			if (punycode.encode(label) or { return false }) != part[4..] { return false }
		}
	}
	if !adding { return true }
	last := labels.last()
	if last.starts_with('0x') && last[2..].bytes().all(it.is_hex_digit()) { return false }
	if !last.bytes().all(it.is_digit()) { return true }
	return labels.len == 4 && labels.all(it.len <= 3 && it.int() <= 255 && it.int().str() == it)
}

fn address_state(db PreferenceQuery) ![]string {
	header := db.query('PRAGMA application_id', [])!
	version := db.query('PRAGMA user_version', [])!
	schema := db.query("SELECT CASE WHEN type='table' AND name='public_address'
		AND sql=? THEN 1 ELSE 0 END FROM sqlite_master LIMIT 2", [address_table])!
	if header == [['0']] && version == [['0']] && schema.len == 0 { return []string{} }
	if header != [['1213419605']] || version != [['1']] || schema != [['1']] {
		return error(address_denied)
	}
	rows := db.query("SELECT id, CASE WHEN typeof(hosts)='text' AND length(CAST(hosts AS BLOB))
		BETWEEN 2 AND 8417 THEN hosts ELSE '' END FROM public_address LIMIT 2", [])!
	if rows.len != 1 || rows[0][0] != '1' { return error(address_denied) }
	text := rows[0][1]
	if !discovery_json(text, 8417, 2) { return error(address_denied) }
	hosts := json2.decode[[]string](text, strict: true)!
	if hosts.len > 32 || json2.encode(hosts) != text { return error(address_denied) }
	for i, name in hosts {
		if !address_name(name, true) || name in hosts[..i] { return error(address_denied) }
	}
	return hosts
}

fn (a Addresses) current() ![]string {
	path := storage.private_sqlite_path(a.root, address_db)!
	if !os.exists(path) { return []string{} }
	mut db := storage.private_sqlite_reader(a.root, address_db)!
	defer { db.close() }
	db.exec('BEGIN')!
	return address_state(db)!
}

pub fn (a Addresses) view() !AddressView {
	if !a.allowed(false) { return error(address_denied) }
	hosts := a.current() or { return error(address_denied) }
	if !a.allowed(false) { return error(address_denied) }
	origin := if hosts.len > 0 { 'https://' + hosts[0] } else { '' }
	return AddressView{hosts, a.other.filter(it !in hosts), origin}
}

// Server-side routing only. Membership of this list never authorizes a
// command. Authentication is a separate gate on every request.
pub fn (a Addresses) admits(host string) bool {
	if !address_name(host, true) { return false }
	hosts := a.current() or { return false }
	return contracts.address_route(false, true, true, host in hosts, host in a.other)
}

pub fn (a Addresses) change(delta AddressChange) ![]string {
	return a.apply_addresses(delta, false)!
}

fn (a Addresses) apply_addresses(delta AddressChange, guarded bool) ![]string {
	if !a.allowed(true) || delta.add.len > 32 || delta.remove.len > 32
		|| delta.add.any(!address_name(it, true)) || delta.remove.any(!address_name(it, false)) {
		return error(address_denied)
	}
	return a.commit_addresses(delta, guarded) or { return error(address_denied) }
}

fn (a Addresses) commit_addresses(delta AddressChange, guarded bool) ![]string {
	mut db := storage.private_sqlite_writer(a.root, address_db)!
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000;
		PRAGMA synchronous=FULL; BEGIN IMMEDIATE;')!
	current := address_state(db)!
	// The editor's last read can race a second SQLite writer. Check the
	// original and proposed names again inside the same write transaction.
	if !contracts.address_guarded_change(guarded, delta.remove.len > 0,
		delta.remove.all(it in current), delta.add.len > 0, delta.add.any(it in current)) {
		return error(address_denied)
	}
	if db.query('PRAGMA user_version', [])! == [['0']] {
		db.exec(address_table + '; PRAGMA application_id=1213419605; PRAGMA user_version=1;')!
	}
	mut next := []string{}
	for name in current {
		if contracts.address_position(true, name in delta.remove, name in delta.add) == 1 {
			next << name
		}
	}
	for name in delta.add {
		if name !in next { next << name }
	}
	if next.len > 32 { return error(address_denied) }
	stmt := db.prepare('INSERT OR REPLACE INTO public_address(id,hosts) VALUES(1,?)')!
	defer { stmt.close() }
	stmt.insert_one([json2.encode(next)], address_denied)!
	stored := address_state(db)!
	if !contracts.address_commit(true, a.allowed(true), stored == next, stored.len) {
		return error(address_denied)
	}
	db.commit()!
	return stored
}
