module roomrelay

import hashish.internal.contracts
import json2
import os
import time

const room = '3b385249-9a25-411b-bd4d-2bfa341756bc'
const one = '5711508b-ea4b-4cee-a639-36ac79701307'
const two = '5711508b-ea4b-4cee-a639-36ac79701308'
const origin = 'https://fixture.invalid'

fn actor(i int) string { return 'sha256:' + i.str().repeat(64) }

fn member_fixture(n int) RelayMember {
	return RelayMember{
		kind:      if n == 4 { 'guest' } else { 'user' }
		subject:   ['', 'owner', 'amy', 'zoe', 'guest'][n]
		principal: actor(n)
	}
}

fn request(id string, person int, ticket string) string {
	identity := member_fixture(person)
	opts := if ticket == '' { '' } else { ',"channel_ticket":"${ticket}"' }
	return '{"type":"connection_open","version":2,"kind":"ws","connection_id":"${id}",' +
		'"request":{"method":"GET","path":"/chord","headers":[["Origin","${origin}"]]},' +
		'"principal":{"kind":"${identity.kind}","id":"${identity.subject}","organization_id":"org"},' +
		'"public_origin":"${origin}"${opts}}'
}

struct Fixture {
mut:
	now       i64 = 1000
	expiry    i64 = 120000
	locked    bool
	signed    int = 1
	grants    []string
	opened    int
	ended     int
	users     []string
	guests    []string
	reports   int
	local     int = 101
	attaches  int
	upgrades  []int = [101]
	attempts  []string
	closed    []int
	transfers []string
	fail      string
}

fn adapter(mut f Fixture) Adapter {
	return Adapter{
		owner:        actor(1)
		account:      'owner'
		organization: 'org'
		product:      'billing'
		room:         room
		origin:       origin
		current:      fn [mut f] () string {
			return if f.signed == 0 { '' } else { actor(f.signed) }
		}
		locked:       fn [mut f] () bool { return f.locked }
		authorize:    fn [mut f] (u string, p string, r string, kind string) i64 {
			assert p == 'billing' && r == room && kind in ['read', 'manage']
			if (kind == 'manage' && u != actor(1)) || u !in f.grants { return 0 }
			return f.expiry
		}
		connect:      fn [mut f] (protocol string, bridge string, path string, tickets bool, replace bool) ! {
			assert protocol == 'pi-server.host.v6' && bridge == 'pi-host' && path == '/_pi-roam/invite/' && tickets && replace
			f.opened++
			if f.fail == 'connect' { return error('sensitive token') }
		}
		report:       fn [mut f] (users []string, guests []string) ! {
			if f.fail == 'report' { return error('private grant') }
			f.users = users.clone()
			f.guests = guests.clone()
			f.reports++
		}
		disconnect:   fn [mut f] () { f.ended++ }
		attach:       fn [mut f] (id string, principal string) !int {
			assert id in [one, two] && principal in f.grants
			f.attaches++
			return f.local
		}
		pair:         fn [mut f] (id string, protocol string, ticket string) !int {
			assert id in [one, two] && protocol == 'pi-server.channel.v1'
			at := f.attempts.len
			f.attempts << if ticket == '' { 'bearer' } else { 'ticket' }
			if f.fail == 'pair' { return error('sensitive header') }
			if f.fail == 'revoke' { f.grants = [actor(1)] }
			return f.upgrades[at % f.upgrades.len]
		}
		send:         fn [mut f] (_ string, out bool, data []u8, binary bool) ! {
			if f.fail == 'send' { return error('sensitive output') }
			f.transfers << if data.len > 32 { 'large' } else { '${out}/${binary}/' + data.hex() }
		}
		closed:       fn [mut f] (_ string, code int) { f.closed << code }
	}
}

fn start(mut f Fixture) !Relay {
	f.grants = [actor(1), actor(2), actor(3), actor(4)]
	return with_clock(adapter(mut f), fn [mut f] () i64 { return f.now })!
}

struct ClockCase {
	now    i64
	heard  i64
	pinged i64
	action string
}

struct CloseCase {
	code int
	send int
}

struct ReportCase {
	persons []string
	users   []string
	guests  []string
}

struct PairCase {
	local    int
	ticket   bool
	upgrades []int
	attempts []string
	tokens   int
	paired   bool
	refusal  int
	pauses   []bool
}

struct Expected {
	revision string
	clocks   []ClockCase
	closes   []CloseCase
	roles    []ReportCase
	sessions []PairCase
}

fn reference() !Expected {
	raw := $embed_file('@VMODROOT/hashish/internal/roomrelay/testdata/relay.json').to_string()
	data := json2.decode[Expected](raw, strict: true)!
	assert data.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return data
}

fn test_switch_off_by_default_owner_only_lock_sign_out_and_new_generation() ! {
	mut f := &Fixture{}
	r := start(mut f)!
	assert r.status() == 'off' && f.opened == 0
	f.signed = 2
	if _ := r.enable([]) {
		assert false
	}
	f.signed = 1
	f.locked = true
	if _ := r.enable([]) {
		assert false
	}
	assert f.opened == 0
	f.locked = false
	link := r.enable([member_fixture(2)])!
	r.enable([member_fixture(2)])!
	assert r.status() == 'online' && f.opened == 1 && f.reports == 1
	assert link.control('{"version":2,"type":"ping"}')! == '{"version":2,"type":"pong"}'
	a := link.open(request(one, 2, 'example'))!
	r.disable()!
	assert r.status() == 'off' && a.code() == 1001 && f.users.len == 0 && f.ended == 1
	again := r.enable([member_fixture(2)])!
	link.close()
	if _ := link.open(request(one, 2, '')) {
		assert false
	}
	b := again.open(request(one, 2, ''))!
	if _ := a.forward(true, [u8(1)], true) {
		assert false
	}
	assert b.code() == 0 && f.closed == [1001]
	r.sign_out()
	assert b.code() == 1001 && f.ended == 2 && r.status() == 'off'
	if _ := r.enable([]) {
		assert false
	}
}

fn test_pinned_reports_isolate_accounts_and_withdraw_guests_and_users() ! {
	data := reference()!
	assert data.roles.len == 4
	mut f := &Fixture{}
	r := start(mut f)!
	members := [member_fixture(1), member_fixture(3), member_fixture(2), member_fixture(4),
		member_fixture(4)]
	link := r.enable(members)!
	a := link.open(request(one, 2, 'example'))!
	b := link.open(request(two, 4, 'example'))!
	for report in data.roles {
		f.grants = [actor(1)]
		for id in report.persons { f.grants << actor(id.int()) }
		if '2' in report.persons { f.grants << actor(4) }
		link.refresh(members)!
		assert f.users == report.users && f.guests == report.guests
	}
	assert a.code() == 1008 && b.code() == 1008 && f.closed == [1008, 1008]
	if _ := a.forward(true, 'private'.bytes(), false) {
		assert false
	}
	if _ := link.open(request(one, 2, '')) {
		assert false
	}
	assert f.transfers.len == 0 && f.reports == 3
	r.disable()!
}

fn test_pinned_upgrade_ticket_refusals_flow_heartbeat_and_close_codes() ! {
	data := reference()!
	assert data.sessions.len == 8 && data.clocks.len == 99 && data.closes.len == 25
	for row in data.clocks {
		assert ['wait', 'ping', 'lost'][contracts.relay_heartbeat(row.now, row.heard, row.pinged)] == row.action
	}
	for row in data.closes {
		assert contracts.relay_close(row.code) == row.send
	}
	for case in data.sessions {
		mut f := &Fixture{ local: case.local, upgrades: case.upgrades }
		r := start(mut f)!
		link := r.enable([])!
		if ch := link.open(request(one, 1, if case.ticket { 'example' } else { '' })) {
			assert case.paired
			mut pause := []bool{}
			for n in [196609, 65535, 1] { pause << ch.forward(true, []u8{len: n}, true)! }
			pause << !ch.completed(true, 196609)!
			assert pause == case.pauses
			assert !ch.forward(false, 'ok'.bytes(), false)!
			assert f.transfers.last() == 'false/false/6f6b'
			ch.close(4000)
			assert f.closed == [4000]
		} else {
			assert !case.paired && f.closed == [case.refusal]
		}
		assert f.attempts == case.attempts && f.attempts.filter(it == 'bearer').len == case.tokens
		r.sign_out()
	}
}

fn test_reject_wrong_origin_route_identity_ticket_and_duplicate_control() ! {
	mut f := &Fixture{}
	r := start(mut f)!
	link := r.enable([member_fixture(2)])!
	raw := request(one, 2, 'example')
	for wire in [raw.replace(origin, 'https://other.invalid'), raw.replace('org"', 'elsewhere"'),
		raw.replace('/chord', '/unknown'), raw.replace('"user"', '"service_account"'),
		raw.replace('"amy"', '"amy","joining":true'), raw.replace('"amy"', '"zoe"'),
		raw.replace('example', 'x'.repeat(257)), raw.replace('example', 'bad\\nheader'),
		raw.replace('"version":2', '"version":2,"version":2'), raw.replace('GET', 'POST'),
		raw.replace('"Origin"', '"Other"'), raw + '!', raw.replace(one, 'invalid')] {
		if _ := link.open(wire) {
			assert false
		} else {
			assert err.msg() == unavailable
		}
	}
	assert f.attaches == 0 && f.attempts.len == 0
	ch := link.open(raw)!
	if _ := link.open(raw) {
		assert false
	}
	assert f.attaches == 1 && ch.code() == 0
	f.grants = [actor(1)]
	if _ := ch.forward(false, 'private'.bytes(), false) {
		assert false
	}
	assert ch.code() == 1008 && f.transfers.len == 0
	r.disable()!
}

fn test_reject_ambiguous_roster_and_foreign_guest() ! {
	mut f := &Fixture{}
	r := start(mut f)!
	members := [member_fixture(2), member_fixture(4)]
	link := r.enable(members)!
	raw := request(one, 4, '')
	if _ := link.open(raw.replace('"org"', '"elsewhere"')) {
		assert false
	}
	assert f.attaches == 0
	channel := link.open(raw.replace(',"organization_id":"org"', ''))!
	f.grants = [actor(1), actor(2), actor(4)]
	conflict := RelayMember{ kind: 'user', subject: 'amy', principal: actor(3) }
	if _ := link.refresh([member_fixture(2), conflict, member_fixture(4)]) {
		assert false
	}
	assert channel.code() == 1001 && f.ended == 1 && r.status() == 'off'
	assert f.users.len == 0 && f.guests.len == 0
	if _ := r.enable([conflict, member_fixture(2)]) {
		assert false
	}
	assert f.ended == 2 && r.status() == 'off'
}

fn test_rollback_expiry_access_and_adapter_failures_close_once() ! {
	for op in ['lock', 'expiry', 'rollback', 'logout', 'lost', 'excess', 'credit', 'send', 'report',
		'pair', 'revoke', 'connect'] {
		mut f := &Fixture{}
		r := start(mut f)!
		if op in ['connect', 'report', 'pair', 'revoke'] { f.fail = op }
		link := r.enable([member_fixture(2)]) or {
			assert op in ['connect', 'report'] && err.msg() == unavailable && f.ended == 1
			continue
		}
		ch := link.open(request(one, 2, 'example')) or {
			assert op in ['pair', 'revoke'] && err.msg() == unavailable && f.closed.len == 1
			r.sign_out()
			continue
		}
		match op {
			'lock' { f.locked = true }
			'expiry' { f.now = f.expiry }
			'rollback' { f.now-- }
			'logout' { f.signed = 0 }
			'lost' {
				f.now += 20000
				assert link.tick()! == '{"version":2,"type":"ping"}'
				f.now += 40000
			}
			'credit' {
				if _ := ch.completed(true, 1) {
					assert false
				}
			}
			'excess' {
				assert ch.forward(false, []u8{len: 262145}, true)!
				if _ := ch.forward(false, [u8(1)], true) {
					assert false
				}
			}
			'send' {
				f.fail = 'send'
				if _ := ch.forward(true, [u8(1)], true) {
					assert false
				} else {
					assert err.msg() == unavailable
				}
			}
			else {
				assert false
			}
		}
		link.tick() or { assert err.msg() == unavailable }
		assert ch.code() != 0
		ch.close(1000)
		r.sign_out()
		assert f.closed.len == 1 && f.ended == 1
	}
}

fn test_measure_relay() ! {
	if os.getenv('HASHISH_RELAY_BENCH') != '1' { return }
	mut f := &Fixture{}
	r := start(mut f)!
	link := r.enable([member_fixture(2)])!
	payload := []u8{len: 4096, init: 65}
	println('trial,open_ns,pass_ns,bytes')
	for trial in -9 .. 101 {
		wire := request(one, 2, 'example')
		t := time.new_stopwatch()
		ch := link.open(wire)!
		open := t.elapsed().nanoseconds()
		for i in 0 .. 256 {
			assert !ch.forward(i % 2 == 0, payload, true)!
			assert !ch.completed(i % 2 == 0, payload.len)!
		}
		elapsed := t.elapsed().nanoseconds() - open
		ch.close(1000)
		f.transfers.clear()
		println('${trial},${open},${elapsed},1048576')
	}
	r.sign_out()
}
