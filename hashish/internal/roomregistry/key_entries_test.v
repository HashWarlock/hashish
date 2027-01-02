module roomregistry

import hashish.internal.model
import json2
import os
import rand
import time

fn test_whole_preference_rejects_invalid_edits_and_keeps_real_arguments() ! {
	for text in ['[', '[]', 'null', '{"a":[]}', '{"a":{"add":["mod+nope"]}}', '{"a":{"add":null}}',
		'{"a":{"drop":[]}}', '{"a":{"remove":[{"key":"k"}]}}', '{"a":{"add":[{"key":"k","other":true}]}}',
		'{"a":{"add":["k"],"add":[]}}', '{"a":{"add":["k",]}}', '{"a":{},}', '{"a":{}}//',
		'{"a":{"add":[{"key":"k","args":1e500}]}}', '['.repeat(65) + ']'.repeat(65),
		'{"a":{"add":[' + '"k",'.repeat(50) + '"x"]}}'] {
		if _ := read_key_entries(text) { assert false, text }
	}
	raw := r'{"$schema":"ignored","a":{"add":[{"key":"mod+shift+t","args":{"token":"MARK","n":[1,2]}}]}}'
	first := read_key_entries(raw)!
	assert !first.str().contains('MARK') && !json2.encode(first).contains('MARK')
	assert !first.export_json()!.contains('schema')
	same := read_key_entries(r'{"a":{"add":[{"key":"shift+mod+t","args":{"n":[1,2],"token":"MARK"}}]}}')!
	assert first.changes_to(same)!.len == 0
	assert first.changes_to(read_key_entries(raw.replace('1,2', '2,1'))!)!.len == 1
	again := first.edit(.add, 'a', 'shift+mod+t', '')!
	assert first.export_json()! == again.export_json()!
	hidden := first.edit(.remove, 'a', 'shift+mod+t', '')!
	also := hidden.edit(.add, 'a', 'mod+shift+t', 'null')!
	assert also.export_json()! == '{"a":{"add":[{"key":"mod+shift+t","args":null}],"remove":["shift+mod+t"]}}'
	popped := also.edit(.drop_own, 'a', 'shift+mod+t', '')!
	assert popped.edit(.add, 'a', 'mod+shift+t', '')!.export_json()! == '{}'
	assert popped.edit(.restore, 'a', 'mod+shift+t', '')!.export_json()! == '{}'
	assert first.edit(.reset, 'a', '', '')!.export_json()! == '{}'
	assert first.export_json()!.contains('MARK')
	for bad in ['1e500', 'true false', '{"a":1,"a":0}', '[]//', '{"a":1,}', '[1,]'] {
		if _ := first.edit(.add, 'a', 'f2', bad) { assert false, bad }
	}
}

@[heap]
struct KeyPolicy {
mut:
	owner bool = true
	person bool = true
	generation i64 = 1
	tick bool
	allowed bool = true
}

fn (mut p KeyPolicy) grant(_ string) KeyGrant {
	if p.tick { p.generation++ }
	return KeyGrant{Grant{true, true, p.allowed, p.generation, time.now().unix_milli() + 60000}, p.person, p.owner}
}

fn (mut p KeyPolicy) files(admin string, pi string) !KeyFiles {
	return new_key_files(admin, pi, fn [mut p] (person string) KeyGrant { return p.grant(person) })!
}

fn test_command_args_are_private_to_the_current_authorized_winner() ! {
	mut p := &KeyPolicy{}
	user := model.sha('reader')
	r := open(user, 'billing', '00000000-0000-0000-0000-000000000001', .commands,
		fn [mut p, user] (_ Check) Grant { return p.grant(user).grant })!
	defer { r.close() or {} }
	handle := r.register(Owner{'tiles', ''}, [Item{key:'open', reference:'tab', keys:['mod+t']}])!
	event := [ShortcutPress{key:'t',code:'KeyT',ctrl:true}]
	show := fn (winner Entry, args ?json2.Any) !json2.Any {
		assert winner.item.reference == 'tab'
		value := args or { return json2.Any('absent') }
		return value
	}
	base := read_key_entries('{"open":{"add":[{"key":"mod+t","args":"MARK"}]}}')!
	hidden := base.edit(.remove, 'open', 'mod+t', '')!
	assert r.shortcut_with_args(KeyLayers{pi:base}, false, event, show)!.str() == 'absent'
	rules := KeyLayers{pi:hidden}
	assert !json2.encode(r.key_preview(rules, false)!).contains('MARK')
	assert !rules.str().contains('MARK')
	assert r.shortcut_with_args(rules, false, event, show)!.str() == 'MARK'
	for raw in ['null', 'false', '0', '""', '["first",false]', '{"session":"s1"}'] {
		person := hidden.edit(.add, 'open', 'mod+t', raw)!
		answer := r.shortcut_with_args(KeyLayers{pi:hidden, person:person}, false, event, show)!
		assert model.encode(answer) == raw, raw
	}
	p.allowed = false
	if _ := r.shortcut_with_args(rules, false, event, show) { assert false }
	p.allowed = true
	if _ := r.shortcut_with_args(rules, false, event,
		fn [mut p] (_ Entry, _ ?json2.Any) !json2.Any {
			p.generation++
			return 'private'
		}) { assert false }
	handle.remove()!
	if _ := r.shortcut_with_args(rules, false, event, show) { assert false }
}

fn test_private_key_layers_recover_per_source_and_never_revive_deleted_files() ! {
	root := os.join_path(os.temp_dir(), 'hs-keys-' + rand.uuid_v4())
	admin := os.join_path(root, 'admin')
	pi := os.join_path(root, 'pi')
	dir := os.join_path(admin, keys_dir)
	os.mkdir_all(dir)!
	os.mkdir_all(pi)!
	defer { os.rmdir_all(root) or {} }
	mut p := &KeyPolicy{}
	files := p.files(admin, pi)!
	defer { files.close() }
	user := model.sha('reader')
	start := files.read(user)!
	assert start.generation > 0 && start.pi.export_json()! == '{}'
	path := os.join_path(pi, keys_main)
	one := os.join_path(dir, '10-one.json')
	two := os.join_path(dir, '20-two.json')
	os.write_file(os.join_path(admin, keys_main), '{"a":{"add":["f1"],"remove":["f2"]}}')!
	os.write_file(two, '{"a":{"add":["f4"]}}')!
	os.write_file(one, '{"a":{"add":["f3"]},"b":{"remove":["f8"]}}')!
	os.write_file(os.join_path(dir, '.ignore.json'), '[]')!
	os.write_file(os.join_path(pi, keys_main), '\xef\xbb\xbf// test\n' +
		r'{"$schema":"ignored","p":{"add":[{"key":"mod+t","args":"https://MARK/x,}"},]},' +
		r'"skip/~":{"add":[{"key":"mod+MARK","args":"MARK"}]}, // bad' + '\n}')!
	keys := files.wait(user, start.generation, 200)!
	assert keys.generation == start.generation + 1
	assert keys.admin.export_json()! == '{"a":{"add":["f4"],"remove":["f2"]},"b":{"remove":["f8"]}}'
	assert keys.pi.export_json()! == '{"p":{"add":[{"key":"mod+t","args":"https://MARK/x,}"}]}}'
	report := files.inspect(user)!
	assert keys.generation == report.generation
	assert !model.encode(report.file).contains('MARK')
	assert model.encode(report.file).contains('/skip~1~0')
	assert model.encode(report.file).contains('mod+t (with args)')
	assert !model.encode(report.layers).contains('MARK')
	os.write_file(one, '[]')!
	os.write_file(two, '{"a":{"add":["f5"]}}')!
	os.write_file(path, '[]')!
	recovered := files.read(user)!
	assert recovered.pi.export_json()! == keys.pi.export_json()!
	assert recovered.admin.export_json()! == keys.admin.export_json()!.replace('f4','f5')
	assert files.inspect(user)!.layers.as_map()['pi']!.as_map()['kept']!.bool()
	restarted := p.files(admin, pi)!
	assert restarted.read(user)!.pi.export_json()! == '{}'
	restarted.close()
	os.rm(path)!
	assert files.read(user)!.pi.export_json()! == '{}'
	os.write_file(path, '[]')!
	assert !files.inspect(user)!.layers.as_map()['pi']!.as_map()['held']!.bool()
	assert files.read(user)!.pi.export_json()! == '{}'
	os.write_file(path, '{"p":{"add":["f9"]}}')!
	assert files.read(user)!.pi.export_json()!.contains('f9')
	moved := os.join_path(root, 'original')
	os.rename(pi, moved)!
	os.mkdir(pi)!
	os.write_file(path, '{"untrusted":{"add":["f1"]}}')!
	assert files.inspect(user)!.layers.as_map()['pi']!.as_map()['held']!.bool()
	assert files.read(user)!.pi.export_json()! == '{"p":{"add":["f9"]}}'
	os.rm(path)!
	os.rmdir(pi)!
	os.rename(moved, pi)!
	assert files.inspect(user)!.layers.as_map()['pi']!.as_map()['kind']!.str() == 'read'
	os.rm(path)!
	os.mkdir(path)!
	assert files.inspect(user)!.layers.as_map()['pi']!.as_map()['held']!.bool()
	assert files.read(user)!.pi.export_json()!.contains('f9')
	os.rmdir(path)!
	$if !windows {
		os.symlink(two, path)!
		assert files.inspect(user)!.layers.as_map()['pi']!.as_map()['held']!.bool()
		os.rm(path)!
	}
	os.write_file(path, '   ')!
	assert files.read(user)!.pi.export_json()! == '{}'
	p.owner = false
	if _ := files.inspect(user) { assert false }
	assert files.read(user)!.generation > 1
	p.person = false
	if _ := files.read(user) { assert false }
	p.person = true
	p.owner = true
	p.tick = true
	if _ := files.inspect(user) { assert false }
	if _ := files.read(user) { assert false }
	p.tick = false
	p.allowed = false
	if _ := files.read(user) { assert false }
	p.allowed = true
	files.close()
	if _ := files.inspect(user) { assert false }
}

fn test_key_files_benchmark() ! {
	if os.getenv('HASHISH_KEYS_BENCH') != '1' { return }
	root := os.join_path(os.temp_dir(), 'hs-keys-bench-' + rand.uuid_v4())
	admin := os.join_path(root, 'admin')
	pi := os.join_path(root, 'pi')
	dir := os.join_path(admin, keys_dir)
	os.mkdir_all(dir)!
	os.mkdir_all(pi)!
	defer { os.rmdir_all(root) or {} }
	os.write_file(os.join_path(admin, keys_main), '{"help":{"add":["f1"]}}')!
	os.write_file(os.join_path(dir, '10-open.json'), '{"open":{"add":["f2"]}}')!
	path := os.join_path(pi, keys_main)
	os.write_file(path, '{"next":{"add":["f3"]}}')!
	mut p := &KeyPolicy{}
	files := p.files(admin, pi)!
	defer { files.close() }
	user := model.sha('bench')
	mut generation := files.read(user)!.generation
	for mode in ['unchanged', 'changed', 'malformed'] {
		mut ns := []i64{}
		for i in 0 .. 110 {
			suffix := if i % 2 == 0 { ' ' } else { '' }
			if mode == 'changed' { os.write_file(path, '{"next":{"add":["f4"]}}' + suffix)! }
			if mode == 'malformed' { os.write_file(path, '[' + suffix)! }
			timer := time.new_stopwatch()
			now := files.read(user)!
			took := timer.elapsed().nanoseconds()
			assert now.generation == generation + if mode == 'unchanged' { 0 } else { 1 }
			assert now.pi.export_json()!.contains(if mode == 'unchanged' { 'f3' } else { 'f4' })
			generation = now.generation
			if i >= 10 { ns << took }
		}
		ns.sort()
		println('key files ${mode} n=100 p50=${ns[49]} p95=${ns[94]} p99=${ns[98]} ns')
	}
}
