module testing

import hashish.internal.chord
import hashish.internal.model
import json2
import net
import os
import time

fn fixture_listener_options() ListenerOptions {
	return ListenerOptions{
		other: ['second.example', 'other.example']
		authorize: fn (actor Actor, edit bool) AddressGrant {
			role := if actor.id == 'owner' && actor.kind == 'person' { 'admin' } else { 'viewer' }
			return AddressGrant{role, true, actor.id != 'stranger'}
		}
	}
}

fn socket_fixture() Plugin {
	return Plugin{
		name: 'billing'
		declarations: [Declaration{kind: .server_commands, items: [Item{key: 'review', reference: 'status'}]}]
		command: fn (actor Actor, ref string, args json2.Any) !json2.Any {
			if actor.kind != 'person' || actor.id != 'owner' || ref != 'status' {
				return error('private diagnostic sentinel')
			}
			return args
		}
	}
}

fn visit(address string, host string, auth string) !(int, string) {
	mut conn := net.dial_tcp(address)!
	defer { conn.close() or {} }
	conn.set_read_deadline(time.now().add(3 * time.second))
	auth_line := if auth == '' { '' } else { 'Authorization: ' + auth + '\r\n' }
	conn.write_string('GET /_probe/principal HTTP/1.1\r\nHost: ${host}\r\n' + auth_line + 'Connection: close\r\n\r\n')!
	mut buf := []u8{len: 2048}
	mut raw := ''
	for raw.len < 4096 {
		n := conn.read(mut buf)!
		if n <= 0 { break }
		raw += buf[..n].bytestr()
		if raw.contains('\r\n\r\n') && raw.all_after('\r\n\r\n').len == raw.all_after('Content-Length: ').int() { break }
	}
	assert raw.contains('Cache-Control: no-store')
	return raw.all_after(' ').int(), raw.all_after('\r\n\r\n')
}

fn test_http_sign_ins_live_requests_and_private_server_boundaries() ! {
	server := test_server(Options{})!
	defer { server.close() or {} }
	site := server.loopback(ListenerOptions{})!
	assert site.address.starts_with('127.0.0.1:')
	if _ := server.loopback(ListenerOptions{}) { assert false }
	token := server.token('person','casey')!
	pin := model.parse_json($embed_file('@VMODROOT/hashish/testing/testdata/pi-testing.json').to_string())!.as_map()
	for i, sample in model.string_list(pin, 'headers') {
		status, body := visit(site.address, site.address, sample.replace('@', token))!
		if model.field(pin, 'authentication').as_array()[i].bool() {
			assert status == 200
			identity := model.parse_json(body)!.as_map()
			assert model.str_field(identity,'person') == 'casey'
			assert model.str_field(identity,'signIn') != ''
			assert !body.contains(token)
		} else {
			assert status == 401 && body == ''
		}
	}
	for header in ['Bearer ' + token + '\r\nAuthorization: Bearer ' + token,
		'Bearer ' + token + '\r\nOrigin: https://stranger.example',
		'Bearer ' + token + '\r\nHost: ' + site.address,
		'Bearer ' + token + '\r\nContent-Length: 0'] {
		code, data := visit(site.address, site.address, header)!
		assert code == 400 && data == ''
	}
	other := test_server(Options{})!
	defer { other.close() or {} }
	another := other.loopback(ListenerOptions{})!
	status, _ := visit(another.address, another.address, 'Bearer ' + token)!
	assert status == 401
	person := site.client('person','casey')!
	if _ := person.addresses() { assert false }
	assert person.principal()!.id == 'casey'
	person.close()
	person.close()
	if _ := person.principal() { assert false }
	isolated := test_plugin(socket_fixture(), Facet{})!
	defer { isolated.close() or {} }
	if _ := isolated.loopback(ListenerOptions{}) { assert false }
	println('Matched all pinned HTTP authorization cases, refused duplicate headers, browser origins and foreign tokens.')
}

fn test_binary_commands_authorization_reopen_and_shutdown() ! {
	server := test_server(Options{plugins:[socket_fixture()], recording:true})!
	defer { server.close() or {} }
	site := server.loopback(fixture_listener_options())!
	first := site.client('person', 'owner')!
	second := site.client('person', 'owner')!
	worker := site.client('worker', 'owner')!
	owner := first.principal()!
	assert owner.kind == 'person' && owner.id == 'owner' && owner.sign_in != ''
	assert second.principal()!.sign_in != owner.sign_in
	assert worker.principal()! == Actor{'worker', 'owner', ''}
	if _ := worker.command('review', 'untrusted') { assert false } else {
		assert err.msg() == unavailable
	}
	if _ := worker.change_addresses(AddressChange{add: ['untrusted.example']}) { assert false }
	assert worker.addresses()!.hosts.len == 0
	if _ := first.command('missing', json2.null) { assert false }
	for value in ['ok','π🙂'.repeat(400), 'large'.repeat(2300)] {
		answer := first.command('review', value)!
		assert answer.str() == value
	}
	assert server.count('command')! == 5
	first.change_addresses(AddressChange{add:['proxy.example:8443']})!
	before := server.token('person','owner')!
	path := server.runtime.dirs.root
	next := server.restart()!
	defer { next.close() or {} }
	if _ := first.command('review', 'stale') { assert false }
	if _ := site.client('person','owner') { assert false }
	if mut stale := net.dial_tcp(site.address) {
		stale.close()!
		assert false
	}
	again := next.loopback(fixture_listener_options())!
	status, _ := visit(again.address, again.address, 'Bearer ' + before)!
	assert status == 401
	fresh := again.client_at('person','owner','proxy.example:8443')!
	assert fresh.addresses()!.origin == 'https://proxy.example:8443'
	assert fresh.command('review', 'new')!.str() == 'new'
	assert next.count('command')! == 1
	next.close()!
	assert !os.exists(path)
	println('Reopened the approved authority over WebSocket with a new sign-in and rejected the old client and token.')
}

fn test_http_and_existing_websocket_follow_live_host_changes() ! {
	server := test_server(Options{plugins:[socket_fixture()], recording:true})!
	defer { server.close() or {} }
	site := server.loopback(fixture_listener_options())!
	owner := site.client('person','owner')!
	guest := site.client('person','stranger')!
	if _ := guest.addresses() { assert false }
	name := 'review.example:9443'
	bearer := 'Bearer ' + server.token('person', 'owner')!
	before, _ := visit(site.address, name, bearer)!
	assert before == 403
	hosts := owner.change_addresses(AddressChange{add: [name, 'other.example']})!
	assert hosts == [name, 'other.example']
	assert owner.addresses()!.others == ['second.example']
	current, _ := visit(site.address, name, bearer)!
	assert current == 200
	anonymous, _ := visit(site.address, name, '')!
	assert anonymous == 401
	external := site.client_at('person','owner',name)!
	assert external.command('review','one')!.str() == 'one'
	owner.change_addresses(AddressChange{remove:[name]})!
	after, _ := visit(site.address, name, bearer)!
	assert after == 403
	if _ := external.command('review','two') { assert false }
	assert server.count('command')! == 1
	assert owner.addresses()!.origin == 'https://other.example'
	println('Host admission moved from 403 to 200 to 403 and the connected client lost dispatch access.')
}

fn test_no_replay_or_principal_override_before_dispatch() ! {
	server := test_server(Options{plugins:[socket_fixture()], recording:true})!
	defer { server.close() or {} }
	site := server.loopback(ListenerOptions{})!
	req := Probe{site.address, 'Bearer ' + server.token('person','owner')!,false,''}
	params := site_part(json2.Any([json2.Any('review'),json2.Any('ok')]))
	call := [json2.Any('c'),json2.Any(1),json2.Any(1),json2.Any(1),params]
	data := site_message(call)!
	assert chord.decode_binary(site.answer(req,1,data)!)!.tuple[0].str() == 'r'
	if _ := site.answer(req,2,data) { assert false }
	mut wrong := call.clone()
	wrong[2] = json2.Any(2)
	if _ := site.answer(req,1,site_message(wrong)!) { assert false }
	mut old := call.clone()
	old << json2.Any(json2.null)
	old << json2.Any(json2.null)
	old << json2.Any(true)
	old_frame := site_message(old)!
	assert chord.decode_binary(old_frame)!.tuple.len == 8
	if _ := site.answer(req,1,old_frame) { assert false }
	override := site_message([json2.Any('@'), json2.Any(1), json2.Any(call)])!
	if _ := site.answer(req,1,override) { assert false }
	assert server.count('command')! == 1
}
