module durable

import hashish.internal.contracts
import hashish.internal.model { encode, parse_json, str_field }
import json2
import os
import rand
import time

fn script_dir() !string {
	root := os.join_path(os.temp_dir(), 'vroom-code-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn script_fixture() !map[string]json2.Any {
	return parse_json($embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-codemode.json').to_string())!.as_map()
}

fn script_host() CodeHost {
	return CodeHost{
		principal: 'sha256:' + '1'.repeat(64)
		product:   'billing'
		room:      '3b385249-9a25-411b-bd4d-2bfa341756bc'
		authorize: fn (_ string, _ string) bool { return true }
	}
}

fn script_tool(name string, calls chan string) CodeTool {
	return CodeTool{
		name:    name
		version: 1
		script:  true
		accept:  fn (args json2.Any) bool { return args is map[string]json2.Any }
		execute: fn [calls, name] (id string, args json2.Any) !json2.Any {
			assert id.starts_with('sha256:') && id.len == 71
			calls <- name
			return args
		}
	}
}

fn script_text(source string) json2.Any {
	return {
		'code': json2.Any(source)
	}
}

fn test_code_reference_decisions_and_parser() ! {
	f := script_fixture()!
	assert str_field(f, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert f['scopes']!.as_array().len == 16
	for item in f['scopes']!.as_array() {
		a := item.as_array().map(it.int() == 1)
		assert contracts.code_admit(false, a[0], a[1], a[2], a[3]) == a[4]
		assert contracts.code_admit(true, a[0], a[1], a[2], a[3]) == a[5]
	}
	assert f['policies']!.as_array().len == 4
	for item in f['policies']!.as_array() {
		a := item.as_array().map(it.int() == 1)
		assert contracts.code_action(4, true, false, a[0], a[1], false) == if a[2] { 3 } else { 4 }
	}
	assert 'waiting' in f['parked']!.as_array().map(it.str())
	assert code_parse(str_field(f, 'script'))!.calls.len == 3
	assert code_parse(str_field(f, 'unsafe'))!.caught
	calls := chan string{cap: 1}
	tools := f['catalog']!.as_array().map(script_tool(it.str(), calls))
	r := code_registry(script_host(), tools, 'release', 'test')!
	for item in f['names']!.as_array() {
		pair := item.as_array()
		index := r.resolve(pair[0].str(), true) or { -1 }
		actual := if index == -1 { '' } else { tools[index].name }
		assert actual == pair[1].str()
	}
	for item in f['equalities']!.as_array() {
		obj := item.as_map()
		mut same := true
		store_same(parse_json(str_field(obj, 'left'))!, parse_json(str_field(obj, 'right'))!) or { same = false }
		assert same == obj['same']!.bool()
	}
	for item in f['timeouts']!.as_array() {
		pair := item.as_array()
		source := '// @options: {"timeout_ms":' + pair[0].str() + '}\nreturn await tools.read({});'
		if plan := code_parse(source) {
			assert plan.timeout == pair[1].i64()
		} else {
			assert pair[1].i64() == -1
		}
	}
	assert calls.len == 0
}

fn test_code_parse_entire_program_before_dispatch() ! {
	root := script_dir()!
	defer { os.rmdir_all(root) or {} }
	calls := chan string{cap: 16}
	tools := [script_tool('grep', calls),
		CodeTool{ ...script_tool('direct', calls), model: true, script: false },
		script_tool('set-limit', calls), script_tool('set_limit', calls)]
	s := open_code_session(root, 'scope', 'create', 'test', script_host(), tools)!
	defer { s.close() }
	if _ := s.submit('call', 'grep', map[string]json2.Any{}) {
		assert false
	} else {
		assert err.msg() == str_field(script_fixture()!, 'hint')
	}
	if _ := s.submit('call', 'codemode', {
		'code':     json2.Any('return await tools.grep({});')
		'approved': true
	}) {
		assert false
	}
	if _ := s.submit('call', 'codemode', {
		'code': json2.Any(1)
	}) {
		assert false
	}
	start := 'const first = await tools.grep({}); '
	good := 'return await tools.grep({});'
	mut long := ''
	for i in 0 .. 16 { long += 'const x' + i.str() + ' = await tools.grep({}); ' }
	for source in [
		'',
		'return 3;',
		start + 'return await tools.direct({});',
		start + 'return await tools.unknown({});',
		start + 'return await tools.setLimit({});',
		start + 'return await tools.codemode({});',
		start + 'return await tools.grep(next);',
		start + 'return first.__proto__;',
		start + 'return first.name.constructor;',
		start + 'return first' + '.x'.repeat(13) + ';',
		start + 'return first["secret"];',
		start + 'for (const b of first.output) if (b.type === "image") image(b); return first;',
		start + 'for (const b of first.output) if (b.type === "image") print(b); return first;',
		start + 'for (const b of first.output) if (b.type === "image") image(first); return first;',
		start + start + good,
		'return await tools.grep({x: 1,"\\u0078": 2});',
		'return await tools.grep({__proto__: null});',
		'return await tools.grep({a:1e500});',
		'return await tools.grep({a:9007199254740993});',
		'return await tools.grep({a: ' + '['.repeat(16) + '0' + ']'.repeat(16) + '});',
		'return await tools.grep({a:[' + '0,'.repeat(513) + ']});',
		'return await tools.grep(["arg"]);',
		good + ' throw "bad";',
		good + '\x00',
		good + ' '.repeat(16384),
		'// @options: {"timeout_ms":0}\n' + good,
		'// @options: {"timeout_ms":1,"timeout_ms":2}\n' + good,
		'// @options: {"timeout_ms":2,"owner":true}\n' + good,
		'\n// @options: {"timeout_ms":1}\n' + good,
		long + good,
	] {
		if _ := s.submit('call', 'codemode', script_text(source)) {
			assert false, source
		}
	}
	assert s.status()!.as_map()['sequence']!.int() == 2
	assert calls.len == 0
	input := script_text('const x = await tools.grep({q: "Billing"}); return await tools.set_limit({terms: [x,true,null,-2,0.25]});')
	s.submit('call', 'codemode', input)!
	assert s.submit('call', 'codemode', input)!.as_map()['sequence']!.int() == 3
	if _ := s.submit('other', 'codemode', input) {
		assert false
	}
	if _ := s.submit('call', 'codemode', script_text(good)) {
		assert false
	}
	got := s.run()!.as_map()
	assert got['status']!.str() == 'completed'
	store_same(got['result']!, parse_json('{"terms":[{"q":"Billing"},true,null,-2,0.25]}')!)!
	assert calls.len == 2
	first := <-calls
	second := <-calls
	assert first == 'grep' && second == 'set_limit'
	assert s.run()!.as_map()['journaled']!.int() == 2 && calls.len == 0
}

fn test_code_grants_and_private_store_binding() ! {
	root := script_dir()!
	defer { os.rmdir_all(root) or {} }
	calls := chan string{cap: 4}
	base := script_host()
	t := script_tool('grep', calls)
	tools := [CodeTool{ ...t, gated: true }]
	for name in ['codemode', 'pi.codemode.fake', '', 'bad name'] {
		if _ := open_code_session(root, 'bound', 'create', 'test', base, [CodeTool{ ...t, name: name }]) {
			assert false
		}
	}
	for unbound in [CodeTool{...t, image_output:true}, CodeTool{...t, binding: 'invalid'},
		CodeTool{...t, binding:'sha256:' + '1'.repeat(64)}] {
		if _ := open_code_session(root, 'bound', 'create', 'test', base, [unbound]) { assert false }
	}
	if _ := open_code_session(root, 'bound', 'create', 'test', base, [t, t]) {
		assert false
	}
	if _ := open_code_session(root, 'bound', 'create', 'test', base, [CodeTool{ ...t, script: false }]) {
		assert false
	}
	denied := CodeHost{ ...base, authorize: fn (kind string, _ string) bool {
		return kind != 'script'
	} }
	s := open_code_session(root, 'bound', 'create', 'test', denied, tools)!
	if _ := s.submit('req', 'grep', map[string]json2.Any{}) {
		assert false
	} else {
		assert err.msg() == code_invalid
	}
	input := script_text('return await tools.grep({q:"approved"});')
	if _ := s.submit('req', 'codemode', input) {
		assert false
	}
	s.close()
	a := open_code_session(root, 'bound', 'write', 'test', base, tools)!
	if _ := open_code_session(root, 'bound', 'write', 'test', base, tools) {
		assert false
	}
	a.submit('req', 'codemode', input)!
	waiting := a.run()!
	mut args := waiting.as_map()['arguments']!.as_map()
	args['q'] = 'changed'
	assert a.status()!.as_map()['arguments']!.as_map()['q']!.str() == 'approved'
	a.close()
	if _ := a.run() {
		assert false
	}
	for other in [denied, CodeHost{ ...base, principal: 'sha256:' + '2'.repeat(64) },
		CodeHost{ ...base, product: 'elsewhere' },
		CodeHost{ ...base, room: '3b385249-9a25-411b-bd4d-2bfa341756bd' }] {
		if _ := open_code_session(root, 'bound', 'write', 'test', other, tools) {
			assert false
		}
	}
	for other in [t, CodeTool{ ...tools[0], version: 2 }, CodeTool{ ...tools[0], model: true }] {
		if _ := open_code_session(root, 'bound', 'write', 'test', base, [other]) {
			assert false
		}
	}
	if _ := open_code_session(root, 'bound', 'write', 'other', base, tools) {
		assert false
	}
	untrusted := CodeHost{ ...base, authorize: fn (kind string, _ string) bool {
		return kind !in ['answer', 'abort']
	} }
	b := open_code_session(root, 'bound', 'write', 'test', untrusted, tools)!
	if _ := b.answer('req', 'c1', true) {
		assert false
	}
	if _ := b.abort('req') {
		assert false
	}
	b.close()
	c := open_code_session(root, 'bound', 'write', 'test', base, tools)!
	defer { c.close() }
	if _ := c.answer('req', 'c2', true) {
		assert false
	}
	if _ := c.answer('other', 'c1', true) {
		assert false
	}
	assert c.run()!.as_map()['status']!.str() == 'waiting' && calls.len == 0
	c.answer('req', 'c1', true)!
	if _ := c.answer('req', 'c1', false) {
		assert false
	}
	assert c.run()!.as_map()['result']!.as_map()['q']!.str() == 'approved'
	assert calls.len == 1
	observed := <-calls
	assert observed == 'grep'
}

fn test_code_direct_access_and_changes_to_replay_policy() ! {
	root := script_dir()!
	defer { os.rmdir_all(root) or {} }
	base := script_host()
	calls := chan string{cap: 10}
	t := CodeTool{ ...script_tool('lookup', calls), model: true, script: false }
	args := parse_json('{"q":"release"}')!
	s := open_code_session(root, 'single', 'create', 'test', base, [t])!
	s.submit('req', 'lookup', args)!
	store_same(s.run()!.as_map()['result']!, args)!
	s.close()
	assert calls.len == 1
	for saved in [true, false] {
		for current in [true, false] {
			name := 'replay' + saved.str() + current.str()
			a := open_code_session(root, name, 'create', 'test', base, [CodeTool{ ...t, replay_safe: saved }])!
			a.submit('req', 'lookup', args)!
			assert a.step()!.as_map()['sequence']!.int() == 4
			a.close()
			before := calls.len
			b := open_code_session(root, name, 'write', 'test', base, [CodeTool{ ...t, replay_safe: current }])!
			assert calls.len == before
			view := b.run()!.as_map()
			if current && saved {
				assert view['status']!.str() == 'completed'
				assert calls.len == before + 1
			} else {
				assert view['error']!.str() == 'Tool lookup was interrupted and may have partially run'
				assert calls.len == before
			}
			b.close()
			c := open_code_session(root, name, 'write', 'test', base, [t])!
			store_same(c.run()!, view)!
			c.close()
		}
	}
	assert calls.len == 2
}

fn test_code_deny_abort_expire_and_invalid_data() ! {
	root := script_dir()!
	defer { os.rmdir_all(root) or {} }
	calls := chan string{cap: 8}
	base := script_host()
	t := CodeTool{ ...script_tool('charge', calls), gated: true }
	source := str_field(script_fixture()!, 'unsafe')
	for action in ['deny', 'abort', 'expire'] {
		s := open_code_session(root, action, 'create', 'test', base, [t])!
		text := if action == 'expire' { '// @options: {"timeout_ms":1}\n' + source } else { source }
		s.submit('request', 'codemode', script_text(text))!
		if action == 'expire' {
			time.sleep(5 * time.millisecond)
			s.close()
		} else {
			assert s.run()!.as_map()['status']!.str() == 'waiting'
			if action == 'abort' { s.abort('request')! } else { s.answer('request', 'c1', false)! }
			s.close()
		}
		b := open_code_session(root, action, 'write', 'test', base, [t])!
		if _ := b.answer('request', 'c1', true) {
			assert false
		}
		view := b.run()!.as_map()
		if action == 'deny' {
			assert view['result']!.str() == 'rejected: Tool charge was denied'
		} else {
			assert view['error']!.str() == if action == 'abort' {
				'Script aborted'
			} else {
				'Script timed out'
			}
		}
		assert calls.len == 0
		b.close()
	}
	for i, bad in [
		CodeTool{ ...t, accept: fn (_ json2.Any) bool { return false } },
		CodeTool{ ...t, execute: fn (_ string, _ json2.Any) !json2.Any {
			return error('private detail')
		} },
		CodeTool{ ...t, execute: fn (_ string, _ json2.Any) !json2.Any {
			return json2.Any('x'.repeat(2049))
		} },
	] {
		s := open_code_session(root, 'bad' + i.str(), 'create', 'test', base, [CodeTool{ ...bad, gated: false }])!
		s.submit('request', 'codemode', script_text(source))!
		assert s.run()!.as_map()['result']!.str() == if i == 0 {
			'rejected: Invalid tool arguments'
		} else {
			'rejected: Tool charge failed'
		}
		assert calls.len == 0
		s.close()
	}
}

fn test_code_withhold_after_revocation_and_close_inside_a_callback() ! {
	root := script_dir()!
	defer { os.rmdir_all(root) or {} }
	calls := chan string{cap: 4}
	base := script_host()
	t := CodeTool{ ...script_tool('scan', calls), model: true }
	for action in ['revoke', 'close'] {
		handles := chan CodeSession{cap: 1}
		revoked := chan bool{cap: 1}
		host := CodeHost{ ...base, authorize: fn [revoked] (_ string, _ string) bool {
			return revoked.len == 0
		} }
		tool := CodeTool{
			...t
			execute: fn [calls, handles, revoked, action] (_ string, _ json2.Any) !json2.Any {
				calls <- 'started'
				other := <-handles
				if _ := other.run() {
					assert false
				}
				if action == 'revoke' { revoked <- true } else { other.close() }
				return json2.Any('confidential')
			}
		}
		s := open_code_session(root, action, 'create', 'test', host, [tool])!
		handles <- s
		s.submit('request', 'scan', map[string]json2.Any{})!
		if _ := s.run() {
			assert false
		}
		if _ := s.status() {
			assert false
		}
		s.close()
		b := open_code_session(root, action, 'write', 'test', base, [t])!
		assert b.status()!.as_map()['sequence']!.int() == 4
		result := b.run()!.as_map()
		assert result['status']!.str() == 'failed' && 'result' !in result
		b.close()
	}
	assert calls.len == 2
}

fn test_code_refuse_a_forged_marker_in_a_valid_store() ! {
	root := script_dir()!
	defer { os.rmdir_all(root) or {} }
	calls := chan string{cap: 1}
	base := script_host()
	t := CodeTool{ ...script_tool('scan', calls), model: true }
	s := open_code_session(root, 'bad', 'create', 'test', base, [t])!
	s.submit('request', 'scan', map[string]json2.Any{})!
	s.step()!
	// A valid packet with the correct key and digest but a different binding.
	next, writes := s.runner.registry.reduce_code(s.runner.state, time.now().unix_milli(), 'result', 'c1', 'ok')!
	assert next.phase == 5
	s.close()
	mut event := writes[0].as_map()['value']!.as_map()['data']!.as_map()
	event['binding'] = 'sha256:' + '0'.repeat(64)
	wrong := code_record(4, event)
	store := open_chord_store(root, 'bad', 'write', 'test')!
	reply := store.commit(encode({
		'expectedSequence': json2.Any(4)
		'batches':          [json2.Any(wrong)]
	}), ignore_memory_receipt)!
	assert !reply.refused && reply.receipts == [i64(5)]
	store.close()
	if _ := open_code_session(root, 'bad', 'write', 'test', base, [t]) {
		assert false
	}
	assert calls.len == 0
}

fn test_code_result_projection_and_nested_call_limits() ! {
	plan := code_parse('return { rows: (await tools.list({})).map((r) => [r.a, r.b ?? null]), detail: await tools.describe({}) };')!
	assert plan.calls.map(it.name) == ['list', 'describe']
	rows := parse_json('[{"a":"ok","secret":"hidden"},{"a":1,"b":false}]')!
	result := plan.result.evaluate([rows, json2.Any('shown')])!
	store_same(result, parse_json('{"rows":[["ok",null],[1,false]],"detail":"shown"}')!)!
	for source in [
		'return { rows: (await tools.list({})).map((r) => [r.__proto__]) };',
		'return (await tools.list({})).map((r) => [r.constructor]);',
		'return (await tools.list({})).map((r) => [r.a ?? await tools.delete({})]);',
		'return (await tools.list({})).map((r) => [other.a]);',
		'return (await tools.list({})).map((r) => [r["a"]]);',
		'return (await tools.list({})).map((r) => [r.a, r.b, r.c, r.d, r.e, r.f, r.g, r.h, r.i]);',
		'return await tools.list({x: await tools.write({})});',
		'return {result: await api("mcp__A", "other")};',
		'return {result: await api("mcp__A\\n// hidden")};',
		'const api = await tools.x({}); return await api("mcp__A");',
		'const a = await tools.list({}); return {a,a};',
		'return [' + 'await tools.list({}),'.repeat(17) + '];',
	] {
		if _ := code_parse(source) { assert false, source }
	}
	// Neither a similar ordinary tool nor a direct model call can take
	// the place of the script-only global.
	calls := chan string{cap: 1}
	r := code_registry(script_host(), [script_tool('pi_codemode_api', calls)], 'api', 'test')!
	if _ := r.compile('test', 'codemode', script_text('return await api("mcp__A");')) {
		assert false
	}
	assert calls.len == 0
}
