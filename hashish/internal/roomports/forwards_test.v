module roomports

import json2
import net
import time
import os

struct Fixture {
	revision string
	rows     []Step
}

struct Step {
	action   string
	port     int
	role     string
	provided bool
	label    string
	accepted bool
	id       int
	rows     []Row
}

struct Row {
	id   int
	name string
	port int
}

fn box() Scope {
	return Scope{'sha256:' + 'a'.repeat(64), 'billing', '00000000-0000-0000-0000-000000000001', 'box'}
}

fn allow(s Scope, port int) Grant {
	assert s == box() && port > 0
	return Grant{true, true, true, 1, max_i64}
}

fn test_pinned_owner_and_lifecycle() ! {
	data := $embed_file('@VMODROOT/hashish/internal/roomports/testdata/pi-private-ports.json').to_string()
	fixture := json2.decode[Fixture](data, strict: true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.rows.len == 30
	owner := box().owner
	d := create(box(), [1, 5173, 8080, 65535], allow)!
	defer { d.shutdown() }
	mut ids := map[string]int{}
	for i, step in fixture.rows {
		actor := if step.role == 'owner' { owner } else { 'sha256:' + 'b'.repeat(64) }
		mut answer := 0
		mut present := false
		if step.action == 'open' {
			title := if step.provided { ?string(step.label) } else { ?string(none) }
			if f := d.open(actor, step.port, title) {
				assert f.id.len == 24 && f.route == '/_vroom/ports/' + f.id
				if f.id !in ids { ids[f.id] = ids.len + 1 }
				answer = ids[f.id]
				present = true
			}
		} else {
			for row in d.list(owner)! {
				if row.port == step.port && (d.close(actor, row.id) or { false }) {
					answer = ids[row.id]
					present = true
				}
			}
		}
		assert step.accepted == present, 'step ${i}'
		assert step.id == answer
		actual := d.list(owner)!
		assert actual.len == step.rows.len
		for k, row in actual {
			assert step.rows[k] == Row{ids[row.id], row.name, row.port}
		}
	}
	assert ids.len == 5
}

struct Auth {
mut:
	now   i64   = 42
	grant Grant = Grant{true, true, true, 1, 100}
}

fn (mut a Auth) table() !Directory {
	return with_clock(box(), [5173], fn [mut a] (_ Scope, _ int) Grant { return a.grant },
		fn [mut a] () i64 { return a.now })!
}

fn test_deny_and_withdraw() ! {
	owner := box().owner
	mut a := &Auth{}
	d := a.table()!
	defer { d.shutdown() }
	if _ := d.open(owner, 5174, none) {
		assert false
	}
	if _ := d.list('') {
		assert false
	}
	for grant in [Grant{false, true, true, 1, 100}, Grant{true, false, true, 1, 100},
		Grant{true, true, false, 1, 100}, Grant{true, true, true, 0, 100}, Grant{true, true, true, 1, 42}] {
		a.grant = grant
		if _ := d.open(owner, 5173, none) {
			assert false
		}
	}
	for mode in 0 .. 6 {
		a.now = 42
		a.grant = Grant{true, true, true, 1, 100}
		f := d.open(owner, 5173, 'hello')!
		if _ := d.get(owner, 'GET', f.route, fn [mut a, mode] (port int) !string {
			assert port == 5173
			match mode {
				0 { a.now = 100 }
				1 { a.now = 40 }
				2 { a.grant = Grant{true, true, true, 2, 100} }
				3 { a.grant = Grant{false, true, true, 1, 100} }
				4 { a.grant = Grant{true, false, true, 1, 100} }
				else { a.grant = Grant{true, true, false, 1, 100} }
			}
			return 'private data'
		}) {
			assert false
		}
		assert d.list(owner)!.len == 0
	}
}

fn test_close_while_in_flight() ! {
	owner := box().owner
	d := create(box(), [5173], allow)!
	before := d.open(owner, 5173, 'preview')!
	if _ := d.get(owner, 'GET', before.route, fn [d, owner, before] (port int) !string {
		assert d.close(owner, before.id)!
		fresh := d.open(owner, port, none)!
		assert fresh.id != before.id
		return 'old response'
	}) {
		assert false
	}
	assert !d.close(owner, before.id)!
	assert d.list(owner)!.len == 1
	after := d.list(owner)![0]
	for path in [before.route, after.route + '?x', after.route + '/', after.id, ''] {
		if _ := d.get(owner, 'GET', path, fn (_ int) !string { panic('stale or malformed route') }) {
			assert false
		}
	}
	if _ := d.get(owner, 'GET', after.route, fn [d] (_ int) !string {
		d.shutdown()
		return 'revoked'
	}) {
		assert false
	}
	if _ := d.open(owner, 5173, none) {
		assert false
	}
}

fn serve_one(mut l net.TcpListener, reply string) !string {
	mut c := l.accept()!
	defer { c.close() or {} }
	c.set_read_timeout(3 * time.second)
	mut raw := ''
	mut buf := []u8{len: 1024}
	for !raw.contains('\r\n\r\n') && raw.len <= 1024 {
		n := c.read(mut buf)!
		raw += buf[..n].bytestr()
	}
	c.write_string(reply)!
	return raw
}

fn test_only_owner_reaches_live_loopback_until_close() ! {
	mut upstream := net.listen_tcp(.ip, '127.0.0.1:0')!
	defer { upstream.close() or {} }
	upstream.set_accept_timeout(5 * time.second)
	port := int(upstream.addr()!.port()!)
	d := create(box(), [port], allow)!
	defer { d.shutdown() }
	owner := box().owner
	guest := 'sha256:' + 'c'.repeat(64)
	f := d.open(owner, port, 'Billing')!
	for actor in ['', guest] {
		reply := d.handle(actor, 'GET', f.route)
		assert reply.status_code == 404 && reply.body == unavailable
	}
	assert d.handle(owner, 'POST', f.route).status_code == 404
	body := 'billing ready'
	task := spawn serve_one(mut upstream, 'HTTP/1.1 200 OK\r\nSet-Cookie: sensitive\r\nContent-Length: ${body.len}\r\n\r\n${body}')
	response := d.handle(owner, 'GET', f.route)
	request := task.wait()!
	assert request == 'GET / HTTP/1.1\r\nHost: 127.0.0.1:${port}\r\nAccept: text/plain\r\nConnection: close\r\n\r\n'
	assert response.body == body && response.status_code == 200
	assert !response.header.contains(.set_cookie)
	assert response.header.values(.cache_control) == ['no-store']
	assert d.close(owner, f.id)!
	closed := d.handle(owner, 'GET', f.route)
	assert closed.status_code == 404 && closed.body == unavailable
	assert d.list(owner)!.len == 0
}

fn test_refuse_nonlocal_response_shapes() ! {
	for head in ['HTTP/1.1 302 Found\r\nLocation: https://example.org', 'HTTP/1.1 200 OK',
		'HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nContent-Length: 1',
		'HTTP/1.1 200 OK\r\nContent-Length: 1\r\ncontent-length: 1',
		'HTTP/1.1 200 OK\r\nContent-Length: -1', 'HTTP/1.1 200 OK\r\nContent-Length: 99999999'] {
		if _ := length(head) {
			assert false
		}
	}
}

fn test_forward_cost() ! {
	if os.getenv('HASHISH_PORT_BENCH') != '1' { return }
	mut times := []i64{}
	owner := box().owner
	d := create(box(), [5173], allow)!
	defer { d.shutdown() }
	for i in 0 .. 33 {
		start := time.new_stopwatch()
		f := d.open(owner, 5173, 'billing')!
		assert d.list(owner)!.len == 1
		assert d.get(owner, 'GET', f.route, fn (_ int) !string { return 'ready' })! == 'ready'
		assert d.close(owner, f.id)!
		ns := start.elapsed().nanoseconds()
		if i >= 3 { times << ns }
	}
	println(json2.encode(times))
}
