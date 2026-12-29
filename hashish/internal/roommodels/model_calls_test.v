module roommodels

import encoding.base64
import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { field, parse_json, render, str_field }
import hashish.internal.roomplugins
import hashish.testing
import json2
import os
import rand
import time

const session_id = '3b385249-9a25-411b-bd4d-2bfa341756bc'
const generation = '{"provider":"faux","model":"faux-image","input":[{"type":"text","text":"a dot"}]}'
const decision = '{"provider":"faux","model":"faux-classifier","state":{},"questions":{"ok":{"type":"bool","instructions":"Fine?","criteria":{"true":"yes","false":"no"}}}}'

fn private_root() !string {
	root := os.join_path(os.temp_dir(), 'vroom-model-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	os.mkdir(os.join_path(root, 'uploads'), mode: 0o700)!
	return root
}

fn family_for(root string, agent bool) !roomplugins.ToolFamily {
	return roomplugins.tool_family(root, roomplugins.ToolScope{
		principal: model.sha(if agent { 'model-agent' } else { 'model-owner' })
		product:   'billing'
		room:      session_id
		kind:      roomplugins.model_family
		thing:     'here'
		agent:     agent
	}, roomplugins.ToolHost{
		authorize: fn (q roomplugins.ToolCheck) roomplugins.ToolAccess {
			return roomplugins.ToolAccess{ role: 'admin', live: true, approved: true, nearest: q.scope.thing }
		}
	})!
}

fn model_family(root string) !roomplugins.ToolFamily {
	f := family_for(root, true)!
	f.make([], roomplugins.ToolLimits{})!
	return f
}

fn fixture() !map[string]json2.Any {
	return parse_json($embed_file('@VMODROOT/hashish/internal/roommodels/testdata/pi-worker.json').to_string())!.as_map()
}

fn fixture_accounts() ![]Provider {
	f := fixture()!
	descriptors := json2.decode[[]Descriptor](model.encode(field(f, 'rows')))!
	p := json2.decode[Provider](model.encode(field(f, 'account')))!
	return [Provider{ ...p, models: descriptors }]
}

fn host_for(root string) Host {
	return Host{
		catalog: fixture_accounts
		grant:   fn (id string) string { return if id == 'faux' { 'account-1' } else { '' } }
		uploads: os.join_path(root, 'uploads')
		make:    fn (_ Make) !Made { return Made{'other', 'overridden'} }
		call:    fn (_ Request) !json2.Any { return error('unexpected provider call') }
	}
}

fn provider_call(h testing.Harness, stopped chan string, request Request) !json2.Any {
	assert request.grant == 'account-1' && request.provider == 'faux'
	a := request.context.as_map()
	if request.kind == 'classifier' {
		mut questions := []testing.ClassifierQuestion{}
		for key, question in field(a, 'questions').as_map() {
			q := question.as_map()
			kind := str_field(q, 'type')
			choices := if kind == 'choice' {
				field(q, 'criteria').as_map().keys()
			} else {
				[]string{}
			}
			questions << testing.ClassifierQuestion{ id: key, kind: kind, choices: choices }
		}
		return h.classify_batch(request.model, questions)!
	}
	assert a.keys() == ['input']
	text := str_field(field(a, 'input').as_array()[0].as_map(), 'text')
	reply := h.generate_images(request.model, text)!
	if text != 'two' { return reply }
	assert request.options == {
		'aspectRatio': '1:1'
		'size':        '1K'
	}
	assert stopped.len > 0
	reason := <-stopped
	pixel := field(reply.as_map(), 'output').as_array()[0]
	first := parse_json('{"type":"text","text":"Review","private":"omit"}')!
	mut raw := {
		'stopReason': json2.Any(reason)
		'output':     json2.Any([first, pixel, pixel])
	}
	if reason == 'error' { raw['errorMessage'] = 'Unavailable' }
	return raw
}

// Only the random prefix and the machine-specific, private root vary.
fn compare_reply(r Reply, row map[string]json2.Any, folder string, files map[string]string) !int {
	mut paths := map[string]string{}
	if 'images' in r.subject.as_map() {
		actual := field(r.subject.as_map(), 'images').as_array()
		expected := field(field(row, 'subject').as_map(), 'images').as_array()
		assert actual.len == expected.len
		mut tag := ''
		for i, item in actual {
			path := str_field(item.as_map(), 'path')
			expected_path := str_field(expected[i].as_map(), 'path')
			assert os.dir(path) == os.join_path(folder, session_id)
			name := os.file_name(path)
			assert name.len > 9 && name[..8].bytes().all(it.is_hex_digit())
			assert name[8..] == expected_path.all_after_last('/')[8..]
			if i == 0 { tag = name[..8] }
			assert tag == name[..8]
			assert base64.encode(os.read_bytes(path)!) == files[expected_path]!
			$if !windows {
				assert os.stat(path)!.mode & 0o777 == 0o600
			}
			paths[json2.encode(path)] = json2.encode(expected_path)
		}
	}
	for key, value in {
		'value':   r.value
		'shown':   r.shown
		'subject': r.subject
	} {
		mut got := render(value, .canonical)
		for path, pinned in paths { got = got.replace(path, pinned) }
		assert got == render(field(row, key), .canonical), key
	}
	return paths.len
}

fn test_pinned_model_worker() ! {
	root := private_root()!
	defer { os.rmdir_all(root) or {} }
	pin := fixture()!
	assert str_field(pin, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert str_field(pin, 'session') == session_id
	assert field(pin, 'tests').as_array().len == 5
	assert field(pin, 'steps').as_array().len == 29
	mut files := map[string]string{}
	for item in field(pin, 'files').as_array() {
		files[str_field(item.as_map(), 'path')] = str_field(item.as_map(), 'data')
	}
	server := testing.test_server(testing.Options{ plugins: [testing.test_model_provider()] })!
	defer { server.close() or {} }
	h := testing.test_harness(server, testing.HarnessOptions{})!
	defer { h.close() or {} }
	h.respond(['approved'])!
	h.submit('review', 'Review a product release')!
	stopped := chan string{cap: 3}
	for reason in ['aborted', 'error', 'stop'] { stopped <- reason }
	f := model_family(root)!
	host := Host{
		...host_for(root)
		call: fn [h, stopped] (r Request) !json2.Any { return provider_call(h, stopped, r)! }
	}
	mut written := 0
	for i, entry in field(pin, 'steps').as_array() {
		row := entry.as_map()
		tool := str_field(row, 'tool')
		args := field(row, 'args')
		w := worker(f.offer()!, host)!
		match str_field(row, 'op') {
			'offer' {
				assert w.tools() == model.string_list(row, 'tools')
			}
			'make' {
				f.remove()!
				f.make([], roomplugins.ToolLimits{})!
				assert w.tools().len == 0
			}
			'switch' {
				result := family_for(root, false)!.switch_tool(tool, field(row, 'on').bool())!
				assert result.disabled == model.string_list(row, 'off')
			}
			'hidden' {
				assert tool !in w.tools()
				if _ := w.execute('hidden', tool, args) {
					assert false
				}
			}
			'refuse' {
				reason := str_field(row, 'reason')
				blocked := match reason {
					'no-models' {
						Host{ ...host, catalog: fn () ![]Provider { return error('offline') } }
					}
					'no-machine' { Host{ ...host, uploads: '' } }
					else { host }
				}
				item := worker(f.offer()!, blocked)!
				item.execute('refused', tool, args) or {
					assert err.msg() == if 'message' in row {
						str_field(row, 'message')
					} else {
						reason
					}
					continue
				}
				assert false, reason
			}
			'call' {
				assert field(row, 'replay').bool() == contracts.model_call_replay(operation(tool))
				r := w.execute('step-' + i.str(), tool, args) or { return error('step ' + i.str() + ' ' + err.msg()) }
				written += compare_reply(r, row, host.uploads, files)!
				assert os.ls(os.join_path(host.uploads, session_id)) or { []string{} }.len == written
			}
			else {
				assert false
			}
		}
	}
	assert written == 3 && files.len == 3 && stopped.len == 0
}

fn script_host() durable.CodeHost {
	return durable.CodeHost{
		principal: model.sha('model-agent')
		product:   'billing'
		room:      session_id
		authorize: fn (_ string, _ string) bool { return true }
	}
}

fn script_call(verb string, payload string) json2.Any {
	return {
		'code': json2.Any('return await tools.' + prefix + verb + '(' + payload + ');')
	}
}

fn test_restart_after_recorded_intent_and_cached_result_authority() ! {
	root := private_root()!
	defer { os.rmdir_all(root) or {} }
	f := model_family(root)!
	count := chan string{cap: 8}
	withdrawn := chan bool{cap: 1}
	host := Host{
		...host_for(root)
		grant: fn [withdrawn] (_ string) string {
			return if withdrawn.len == 0 { 'fresh' } else { 'regranted' }
		}
		call:  fn [count] (r Request) !json2.Any {
			assert model.valid_digest(r.id)
			count <- r.kind
			return parse_json('{"stopReason":"stop","answers":{"ok":{"type":"bool","probability":1}}}')!
		}
	}
	w := worker(f.offer()!, host)!
	tools := w.code_tools()!
	base := script_host()
	for i, verb in ['generate_images', 'classify'] {
		name := 'run' + i.str()
		a := durable.open_code_session(root, name, 'create', 'test', base, tools)!
		args := if i == 0 { generation } else { decision }
		if _ := a.submit('req', prefix + verb, parse_json(args)!) {
			assert false
		}
		a.submit('req', 'codemode', script_call(verb, args))!
		assert a.step()!.as_map()['sequence']!.int() == 4
		a.close()
		assert count.len == 0
		b := durable.open_code_session(root, name, 'write', 'test', base, w.code_tools()!)!
		view := b.run()!.as_map()
		if i == 0 {
			assert str_field(view, 'error').contains('was interrupted')
			assert count.len == 0
			assert os.ls(host.uploads)!.len == 0
		} else {
			assert str_field(view, 'status') == 'completed', model.encode(view)
			assert count.len == 1
			assert b.run()!.as_map()['status']!.str() == 'completed'
			assert count.len == 1
			withdrawn <- true
			if _ := b.status() {
				assert false
			}
		}
		b.close()
	}
	if _ := durable.open_code_session(root, 'run1', 'write', 'test', base, tools) {
		assert false
	}
	if _ := durable.open_code_session(root, 'run1', 'write', 'test', base, w.code_tools()!) {
		assert false
	}
	_ := <-withdrawn
	for i, other in [durable.CodeHost{ ...base, product: 'support' },
		durable.CodeHost{ ...base, principal: model.sha('somebody') },
		durable.CodeHost{ ...base, room: '3b385249-9a25-411b-bd4d-2bfa341756bd' }] {
		x := durable.open_code_session(root, 'other' + i.str(), 'create', 'test', other, tools)!
		if _ := x.submit('req', 'codemode', script_call('classify', decision)) {
			assert false
		}
		x.close()
	}
	f.remove()!
	f.make([], roomplugins.ToolLimits{})!
	if _ := durable.open_code_session(root, 'run1', 'write', 'test', base, tools) {
		assert false
	}
	fresh := worker(f.offer()!, host)!
	if _ := durable.open_code_session(root, 'run1', 'write', 'test', base, fresh.code_tools()!) {
		assert false
	}
	assert count.len == 1
}

fn test_original_worker_programs_in_durable_v() ! {
	root := private_root()!
	defer { os.rmdir_all(root) or {} }
	server := testing.test_server(testing.Options{ plugins: [testing.test_model_provider()] })!
	defer { server.close() or {} }
	h := testing.test_harness(server, testing.HarnessOptions{})!
	defer { h.close() or {} }
	h.respond(['approved'])!
	h.submit('review', 'Test the model tools')!
	stopped := chan string{cap: 1}
	host := Host{
		...host_for(root)
		call: fn [h, stopped] (r Request) !json2.Any { return provider_call(h, stopped, r)! }
	}
	f := model_family(root)!
	owner := family_for(root, false)!
	programs := field(fixture()!, 'programs').as_array()
	assert programs.len == 10
	mut passed := 0
	mut hidden := 0
	for i, item in programs {
		program := item.as_map()
		owner.set(model.string_list(program, 'off'), roomplugins.ToolLimits{})!
		w := worker(f.offer()!, host)!
		tools := w.code_tools()!
		store := 'program-' + i.str()
		code := durable.open_code_session(root, store, 'create', 'test', script_host(), tools)!
		args := json2.Any({
			'code': field(program, 'code')
		})
		ok := field(program, 'ok').bool()
		code.submit('req', 'codemode', args) or {
			code.close()
			assert !ok && model.string_list(program, 'off').len > 0
			hidden++
			continue
		}
		view := code.run()!.as_map()
		code.close()
		assert (str_field(view, 'status') == 'completed') == ok, model.encode(view)
		if !ok { continue }
		passed++
		got := field(view, 'result')
		expected := field(program, 'result')
		if field(program, 'displayed').bool() {
			images := field(view, 'images')
			assert model.encode(images) == model.encode(field(got.as_map(), 'images'))
			path := str_field(images.as_array()[0].as_map(), 'path')
			target := str_field(field(expected.as_map(), 'images').as_array()[0].as_map(), 'path')
			assert path.ends_with('-dot.png') && os.is_file(path)
			assert render(got, .canonical).replace(json2.encode(path), json2.encode(target)) == render(expected, .canonical)
			assert !model.encode(view).contains('iVBOR')
			resume := durable.open_code_session(root, store, 'write', 'test', script_host(), tools)!
			assert render(resume.run()!, .canonical) == render(view, .canonical)
			resume.close()
			assert os.ls(os.dir(path))!.len == 1
		} else {
			assert render(got, .canonical) == render(expected, .canonical)
		}
	}
	assert passed == 6 && hidden == 2
}

fn test_invalid_request_and_revoked_results_do_not_write() ! {
	root := private_root()!
	defer { os.rmdir_all(root) or {} }
	f := model_family(root)!
	pin := fixture()!
	data := str_field(field(pin, 'files').as_array()[0].as_map(), 'data')
	block := '{"type":"image","mimeType":"image/png","data":"' + data + '"}'
	result := parse_json('{"stopReason":"stop","output":[' + block + ']}')!
	seen := chan bool{cap: 8}
	grant := chan bool{cap: 1}
	host := Host{
		...host_for(root)
		grant: fn [grant] (_ string) string {
			return if grant.len == 0 { 'issued' } else { 'changed' }
		}
		call:  fn [seen, grant, result, f] (_ Request) !json2.Any {
			seen <- true
			if seen.len == 1 {
				grant <- true
			} else {
				f.switch_tool('images', false)!
			}
			return result
		}
	}
	w := worker(f.offer()!, host)!
	args := parse_json(generation)!
	for bad in ['"headers":{}', '"name":"../outside"', '"name":""', '"size":false',
		'"url":"https://invalid.example"', '"workspace":"other"',
		'"aspectRatio":"' + 'x'.repeat(21) + '"'] {
		request := parse_json('{' + bad + ',' + generation[1..])!
		if _ := w.execute('req', prefix + 'generate_images', request) {
			assert false, bad
		}
	}
	for content in [block.replace('image/png', 'image/jpeg'), block.replace(data, 'AA##'),
		block.replace('"data"', '"private":false,"data"'), [block].repeat(33).join(','), ''] {
		request := parse_json(generation.all_before('[') + '[' + content + ']}')!
		if _ := w.execute('req', prefix + 'generate_images', request) {
			assert false
		}
	}
	for payload in [decision.replace('"true":', '"maybe":'),
		decision.replace('"state":{}', '"state":[]'),
		decision.replace('"state":{}', '"images":[' + block + '],"state":{}'),
		decision.replace('"bool"', '"score"'), decision.replace('"instructions"', '"endpoint"')] {
		if _ := w.execute('req', prefix + 'classify', parse_json(payload)!) {
			assert false
		}
	}
	assert seen.len == 0
	if _ := w.execute('req', prefix + 'generate_images', args) {
		assert false
	}
	assert seen.len == 1 && grant.len == 1 && os.ls(host.uploads)!.len == 0
	_ := <-grant
	if _ := w.execute('req', prefix + 'generate_images', args) {
		assert false
	}
	assert seen.len == 2 && os.ls(host.uploads)!.len == 0
	f.switch_tool('images', true)!
	$if !windows {
		outside := os.join_path(root, 'outside')
		os.mkdir(outside, mode: 0o700)!
		os.symlink(outside, os.join_path(host.uploads, session_id))!
		if _ := w.execute('req', prefix + 'generate_images', args) {
			assert false
		}
		assert os.ls(outside)!.len == 0 && seen.len == 2
	}
}

fn test_admin_scope_and_inheritance() ! {
	root := private_root()!
	defer { os.rmdir_all(root) or {} }
	f := model_family(root)!
	received := chan Make{cap: 3}
	host := Host{
		...host_for(root)
		make: fn [received] (r Make) !Made {
			received <- r
			return Made{'new-place', 'elsewhere'}
		}
	}
	w := worker(f.offer()!, host)!
	if _ := w.execute('req', prefix + 'config', parse_json('{"thing":"another"}')!) {
		assert false
	}
	off := w.execute('req', prefix + 'switch', parse_json('{"thing":"here","tool":"images","on":false}')!)!
	assert model.encode(off.value) == '{"disabled":["images"]}'
	config := w.execute('req', prefix + 'config', parse_json('{"thing":"here"}')!)!
	assert model.encode(config.value) == model.encode(off.value)
	w.execute('first', prefix + 'make', parse_json('{}')!)!
	w.execute('second', prefix + 'make', parse_json('{"workspace":"there"}')!)!
	w.execute('third', prefix + 'make', parse_json('{"disabled":["manage","images","images"]}')!)!
	assert received.len == 3
	first := <-received
	second := <-received
	third := <-received
	assert first.disabled? == ['images']
	assert second.workspace == 'there' && second.disabled == none
	assert third.disabled? == ['images', 'manage']
	w.execute('lock', prefix + 'switch', parse_json('{"thing":"here","tool":"manage","on":false}')!)!
	if _ := w.execute('req', prefix + 'config', parse_json('{"thing":"here"}')!) {
		assert false
	}
	if _ := w.execute('req', prefix + 'switch', parse_json('{"thing":"here","tool":"manage","on":true}')!) {
		assert false
	}
	assert f.read()!.disabled == ['images', 'manage']
}

fn test_usage_meter_cannot_release_a_withdrawn_result() ! {
	root := private_root()!
	defer { os.rmdir_all(root) or {} }
	f := model_family(root)!
	counter := chan bool{cap: 2}
	host := Host{
		...host_for(root)
		call:  fn (_ Request) !json2.Any {
			return parse_json('{"stopReason":"stop","answers":{"ok":{"type":"bool","probability":1}},
				"usage":{"input":2,"output":1,"cacheRead":0,"cacheWrite":0,"totalTokens":3,
				"cost":{"input":0,"output":0,"cacheRead":0,"cacheWrite":0,"total":0}}}')!
		}
		meter: fn [counter, f] (id string, usage durable.Usage) ! {
			assert id == 'meter' && usage.total_tokens == 3
			counter <- true
			f.switch_tool('classifiers', false)!
		}
	}
	w := worker(f.offer()!, host)!
	if _ := w.execute('meter', prefix + 'classify', parse_json(decision)!) {
		assert false
	}
	assert counter.len == 1
}

fn test_local_model_call_timings() ! {
	if os.getenv('HASHISH_MODEL_CALLS_BENCH') != '1' { return }
	root := private_root()!
	defer { os.rmdir_all(root) or {} }
	f := model_family(root)!
	data := str_field(field(fixture()!, 'files').as_array()[0].as_map(), 'data')
	img := parse_json('{"stopReason":"stop","output":[{"type":"image","mimeType":"image/png","data":"' + data + '"}]}')!
	yes := parse_json('{"stopReason":"stop","answers":{"ok":{"type":"bool","probability":1}}}')!
	accounts := fixture_accounts()!
	host := Host{
		...host_for(root)
		catalog: fn [accounts] () ![]Provider { return accounts }
		call:    fn [img, yes] (r Request) !json2.Any {
			return if r.kind == 'classifier' { yes } else { img }
		}
	}
	w := worker(f.offer()!, host)!
	mut samples := map[string][]i64{}
	for i, verb in ['models', 'classify', 'generate_images'] {
		args := parse_json(['{"type":"classifier","query":"test class"}', decision, generation][i])!
		name := prefix + verb
		tag := ['list', 'classify', 'save'][i]
		mut times := []i64{}
		for j in 0 .. 31 {
			id := 'probe-' + j.str()
			timer := time.new_stopwatch()
			r := w.execute(id, name, args)!
			elapsed := timer.elapsed().nanoseconds()
			if i == 0 {
				assert r.value.as_array().len == 1
			} else {
				assert str_field(r.value.as_map(), 'stopReason') == 'stop'
			}
			if j > 0 { times << elapsed }
		}
		samples[tag] = times
	}
	assert os.ls(os.join_path(host.uploads, session_id))!.len == 31
	println(json2.encode(samples))
}

fn test_transcript_card_labels_and_session_private_file_chips() ! {
	root := private_root()!
	defer { os.rmdir_all(root) or {} }
	host := host_for(root)
	f := model_family(root)!
	w := worker(f.offer()!, host)!
	pin := fixture()!
	cards := field(pin, 'cards').as_array()
	assert cards.len == 20
	for row in cards {
		entry := row.as_map()
		card := w.card(str_field(entry, 'tool'), field(entry, 'running').bool(), field(entry, 'args'),
			json2.null, '')!
		assert card.title == str_field(entry, 'title') && card.model == str_field(entry, 'model')
		assert card.standalone == field(entry, 'standalone').bool() && card.images.len == 0
	}
	items := field(pin, 'items').as_array()
	assert items.len == 7
	name := prefix + 'generate_images'
	for item in items {
		// Translate each synthetic POSIX path before decoding the nested
		// fallback string, including Windows directory separators.
		mut paths := model.string_list(item.as_map(), 'paths')
		mut raw := model.encode(field(item.as_map(), 'subject'))
		mut output := str_field(item.as_map(), 'output')
		for file in field(pin, 'files').as_array() {
			original := str_field(file.as_map(), 'path')
			native := os.join_path(host.uploads, session_id, original.all_after_last('/'))
			raw = raw.replace(json2.encode(original), json2.encode(native))
			output = output.replace(json2.encode(original), json2.encode(native))
			paths = paths.map(if it == original { native } else { it })
		}
		card := w.card(name, false, json2.null, parse_json(raw)!, output)!
		assert card.images.map(it.path) == paths
		for chip in card.images {
			assert chip.caption == str_field(item.as_map(), 'caption') && chip.name == os.file_name(chip.path)
		}
	}
	bad := json2.Any({
		'images': json2.Any([json2.Any({
			'path': json2.Any(os.join_path(host.uploads, 'other', '01010101-dot.png'))
		})])
	})
	assert w.card(name, false, json2.null, bad, '')!.images.len == 0
	f.switch_tool('images', false)!
	if _ := w.card(name, false, json2.null, json2.null, '') {
		assert false
	}
}
