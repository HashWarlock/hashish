module testing

import encoding.hex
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

fn fixture_object(events chan string, revoked chan bool) TestObject {
	return TestObject{
		name: 'demo.product'
		version: 1
		fingerprint: '0123456789abcdef'
		admit: fn [events, revoked] (actor Actor, params json2.Any) !ObjectBinding {
			if actor.kind != 'person' || actor.id != 'owner' || params !is string || params.str() !in ['billing','review'] {
				return error('private admission details')
			}
			product := params.str()
			events <- 'open ' + product
			return ObjectBinding{
				permissions:[0,2]
				members:{0:json2.Any(product),2:json2.Any(actor.id)}
				methods:[1,3]
				live: fn [revoked] () bool { return revoked.len == 0 }
				invoke: fn [events,revoked,product] (method int, args json2.Any) !json2.Any {
					events <- 'method ' + method.str()
					if method == 3 { revoked <- true }
					if args.str() == 'fail' { return error('private error details') }
					return json2.Any(product + ' ' + args.str())
				}
				close: fn [events,product] () ! { events <- 'close ' + product }
			}
		}
	}
}

fn test_chord_object_admission_grants_failure_recovery_and_restart() ! {
	events := chan string{cap:48}
	revoked := chan bool{cap:4}
	obj := fixture_object(events,revoked)
	server := test_server(Options{plugins:[socket_fixture()]})!
	defer { server.close() or {} }
	if _ := server.loopback(ListenerOptions{objects:[obj,obj]}) { assert false }
	site := server.loopback(ListenerOptions{objects:[obj]})!
	owner := site.client('person','owner')!
	guest := site.client('person','viewer')!
	if _ := guest.hold(obj.name,1,obj.fingerprint,'billing') { assert false }
	if _ := owner.hold(obj.name,2,obj.fingerprint,'billing') { assert false }
	if _ := owner.hold(obj.name,1,'ffffffffffffffff','billing') { assert false }
	if _ := owner.hold(obj.name,1,obj.fingerprint,'private') { assert false }
	assert events.len == 0
	first := owner.hold(obj.name,1,obj.fingerprint,'billing')!
	second := owner.hold(obj.name,1,obj.fingerprint,'review')!
	assert first.permissions == [0,2]
	assert first.members[0]!.str() == 'billing' && second.members[2]!.str() == 'owner'
	if _ := first.call(2,'blocked') { assert false }
	if _ := guest.call_at(first.id,1,'other') { assert false }
	assert events.len == 2
	if _ := first.call(1,'fail') { assert false } else { assert err.msg() == unavailable }
	assert first.call(1,'ok')!.str() == 'billing ok'
	first.release()!
	first.release()!
	if _ := first.call(1,'gone') { assert false }
	assert second.call(1,'ok')!.str() == 'review ok'
	assert owner.principal()!.id == 'owner'
	// A role change inside the method must suppress its result and
	// dispose the binding exactly once, even on later release or close.
	if _ := second.call(3,'do not return') { assert false }
	if _ := second.call(1,'gone') { assert false }
	second.release()!
	assert events.len == 8
	for expected in ['open billing','open review','method 1','method 1','close billing',
		'method 1','method 3','close review'] {
		actual := <-events
		assert actual == expected
	}
	_ := <-revoked
	live := owner.hold(obj.name,1,obj.fingerprint,'review')!
	next := server.restart()!
	defer { next.close() or {} }
	assert events.len == 2
	if _ := live.call(1,'old') { assert false }
	fresh := next.loopback(ListenerOptions{objects:[obj]})!
	client := fresh.client('person','owner')!
	active := client.hold(obj.name,1,obj.fingerprint,'billing')!
	assert active.call(1,'again')!.str() == 'billing again'
	client.close()
	next.stop()!
	assert events.len == 5
	for expected in ['open review','close review','open billing','method 1','close billing'] {
		actual := <-events
		assert actual == expected
	}
	println('Bound two Chord objects, isolated grants, suppressed revoked results and cleaned up on release, restart and disconnect.')
}

fn test_invalid_hold_scope_and_id_reuse_cannot_dispatch() ! {
	events := chan string{cap:4}
	revoked := chan bool{cap:1}
	obj := fixture_object(events,revoked)
	server := test_server(Options{plugins:[socket_fixture()]})!
	defer { server.close() or {} }
	site := server.loopback(ListenerOptions{objects:[obj]})!
	req := Probe{site.address,'Bearer '+server.token('person','owner')!,false,''}
	mut remote := ObjectSession{site:site,req:req}
	defer { remote.dispose() }
	mut msg := [json2.Any('H'),json2.Any(2),json2.Any(obj.name),json2.Any(1),json2.Any(obj.fingerprint),
		site_part(json2.Any('billing')),json2.Any([json2.Any('server'),json2.Any(map[string]json2.Any{})])]
	normal := site_message(msg)!
	msg[6] = json2.Any([json2.Any('worker'),json2.Any(map[string]json2.Any{})])
	if _,_ := remote.receive(1,site_message(msg)!) { assert false }
	msg[6] = json2.Any([json2.Any('server'),json2.Any(map[string]json2.Any{})])
	msg << json2.Any({'kind':json2.Any('person')})
	if _,_ := remote.receive(1,site_message(msg)!) { assert false }
	assert events.len == 0
	remote.receive(1,normal)!
	if _,_ := remote.receive(1,normal) { assert false }
	remote.release(2)
	if _,_ := remote.receive(1,normal) { assert false }
	assert events.len == 2
}

struct BindingPairs {
	revision string
	object_pairs []FixturePair
}

struct FixturePair {
	tx string
	rx string
	call bool
}

fn test_pinned_pi_hold_call_release_frames() ! {
	examples := json2.decode[BindingPairs]($embed_file('@VMODROOT/hashish/testing/testdata/pi-object-binding.json').to_string(),strict:true)!
	assert examples.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert examples.object_pairs.len == 10
	events := chan string{cap:16}
	revoked := chan bool{cap:1}
	server := test_server(Options{plugins:[socket_fixture()]})!
	defer { server.close() or {} }
	site := server.loopback(ListenerOptions{objects:[fixture_object(events,revoked)]})!
	req := Probe{site.address,'Bearer '+server.token('person','owner')!,false,''}
	mut remote := ObjectSession{site:site,req:req}
	defer { remote.dispose() }
	mut sequence := 1
	mut replies := 0
	for pair in examples.object_pairs {
		answer,advance := remote.receive(sequence,hex.decode(pair.tx)!)!
		assert advance == pair.call
		assert answer.hex() == pair.rx
		if advance { sequence++ }
		if answer.len > 0 { replies++ }
	}
	assert sequence == 5 && replies == 8 && remote.handles.len == 0
	println('Matched ten requests and eight replies byte for byte with the pinned Chord codecs.')
}

fn test_object_cleanup_error_prevents_test_host_handoff() ! {
	server := test_server(Options{plugins:[socket_fixture()]})!
	defer { server.close() or {} }
	obj := TestObject{
		name:'demo.close'
		version:1
		fingerprint:'0123456789abcdef'
		admit:fn (_ Actor,_ json2.Any) !ObjectBinding {
			return ObjectBinding{
				live: fn () bool { return true }
				invoke: fn (_ int,_ json2.Any) !json2.Any { return error('unavailable') }
				close: fn () ! { return error('private release error') }
			}
		}
	}
	site := server.loopback(ListenerOptions{objects:[obj]})!
	client := site.client('person','owner')!
	binding := client.hold(obj.name,1,obj.fingerprint,json2.null)!
	binding.release()!
	if _ := server.restart() { assert false } else { assert err.msg() == unavailable }
	server.stop() or { assert err.msg() == failed_stop; return }
	assert false
}
