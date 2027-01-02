module mcpclient

import hashish.internal.model
import json2
import os
import rand

struct KeptExample {
	name      string
	raw       string
	kind      string
	transport Transport
	ignored   []string
}

struct KeptPlacement {
	raw   string
	ready bool
	kind  string
}

struct KeptExamples {
	revision   string
	tests      []string
	cases      []KeptExample
	placements []KeptPlacement
}

fn test_pinned_kept_entries_and_device() ! {
	data := $embed_file('@VMODROOT/hashish/internal/mcpclient/testdata/pi-mcp-keeper.json').to_string()
	refs := json2.decode[KeptExamples](data)!
	assert refs.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert refs.tests.len == 6 && refs.cases.len == 51 && refs.placements.len == 8
	for sample in refs.cases {
		files := kept_files(1, KeptInput{text: '{"mcpServers":{' + json2.encode(sample.name) + ':' + sample.raw + '}}'},
			KeptInput{absent: true})!
		layer, entry := files.resolve_entry(sample.name)
		assert layer == 'local'
		assert entry.kind == sample.kind
		assert entry.transport == sample.transport
		assert entry.ignored == sample.ignored
		report := files.report(sample.name)
		assert report.kind == sample.kind
		assert (report.reason != '') == (sample.kind == 'refused')
		assert !report.str().contains('m4rk') && !files.str().contains('m4rk')
	}
	for step in refs.placements {
		entry := kept_entry('files', model.parse_json(step.raw)!)
		effect := if entry.kind != 'server' { entry.kind } else {
			['refused', 'waiting', 'entry'][kept_device(entry.transport.folder, false, step.ready)]
		}
		assert effect == step.kind
	}
	assert kept_device('/work', true, true) == 0
	assert kept_device('C:\\work', true, true) == 2
	assert kept_device('\\\\host\\share', true, false) == 1
	println('PASS 6 pinned file tests, 51 entries and 8 device placements')
}

fn kept_example(text string) KeptInput {
	return KeptInput{text: '{"mcpServers":{"docs":' + text + '}}'}
}

fn test_kept_layer_priority_and_privacy() ! {
	absent := KeptInput{absent: true}
	local := kept_example('{"url":"https://a.example/mcp"}')
	admin := kept_example('{"url":"https://b.example/mcp","timeout":30,"protocol":"auto"}')
	bad := kept_example('{"command":"worker","env":{"TOKEN":"private-value"}}')
	off := kept_example('{"enabled":false,"headers":{"a":"private-value"}}')
	assert kept_files(1, local, admin)!.report('docs').ignored == ['timeout','protocol']
	assert kept_files(1, local, bad)!.report('docs').kind == 'refused'
	assert kept_files(1, local, off)!.report('docs').kind == 'disabled'
	assert kept_files(1, local, absent)!.report('docs').layer == 'local'
	assert kept_files(1, absent, absent)!.report('docs').kind == 'absent'
	assert !bad.str().contains('private-value')
	if _ := kept_files(0, local, admin) { assert false }
	for input in [KeptInput{}, KeptInput{unreadable: true}, KeptInput{absent: true, text: '{}'},
		KeptInput{text: '{"mcpServers":'}, KeptInput{text: '{"mcpServers":{"docs":1,"docs":2}}'},
		KeptInput{text: '{"mcpServers":[]}'}, KeptInput{text: ' '.repeat(262145)}] {
		assert kept_files(2, local, input)!.report('docs').kind == 'hold'
		assert kept_files(2, input, absent)!.report('docs').kind == 'hold'
		assert kept_files(2, input, admin)!.report('docs').layer == 'admin'
	}
	println('PASS administrator precedence, disabled entries, duplicate names, truncation and failed reads')
}

@[heap]
struct KeptProbe {
mut:
	version i64 = 1
	reads   int
	change  int
	work    bool = true
	approve bool = true
	retire  bool = true
}

fn kept_fixture(root string, mut probe KeptProbe) !ServerSettings {
	target := SettingsTarget{model.sha('host'), 'orders', '6e4f6031-a355-41bc-82da-b8361ac7ba0e', 'docs'}
	mut choices := []ServerChoice{}
	for url in ['https://a.example/mcp', 'https://b.example/mcp'] {
		choices << ServerChoice{Peer{id: 'docs', name: 'Docs', url: url}, Transport{kind: 'http', url: url}}
	}
	folder := $if windows { 'C:\\work' } $else { '/work' }
	worker := Peer{id: 'docs', name: 'Docs', worker: 'ext.docs', worker_digest: model.sha('worker')}
	choices << ServerChoice{worker, Transport{kind: 'stdio', command: 'worker', args: ['--local'], folder: folder}}
	return server_settings(root, target, choices, SettingsPolicy{
		rights: fn (_ SettingsTarget) SettingsRights {
			return SettingsRights{generation: 1, editor: true, kept: true, create: true}
		}
		approve: fn [mut probe] (_ SettingsTarget, _ string) bool { return probe.approve }
		work: fn [mut probe] (_ SettingsTarget, _ string) bool { return probe.work }
		delegate: fn [mut probe] (_ SettingsTarget, action string) bool {
			return action == 'keeper' || (action == 'retire' && probe.retire)
		}
		file: fn [mut probe] (_ SettingsTarget) i64 {
			probe.reads++
			if probe.change > 0 && probe.reads == probe.change { probe.version++ }
			return probe.version
		}
	})!
}

fn test_kept_lifecycle_and_commit_checks() ! {
	root := os.join_path(os.temp_dir(), 'kept-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut probe := &KeptProbe{}
	s := kept_fixture(root, mut probe)!
	absent := KeptInput{absent: true}
	a := kept_example('{"url":"https://a.example/mcp"}')
	b := kept_example('{"url":"https://b.example/mcp"}')
	start := kept_files(1, a, absent)!
	probe.change = 3
	if _ := s.follow_kept(start, '', true) { assert false }
	assert s.store.inspect()!.phase == 0
	local := kept_files(2, a, absent)!
	probe.approve = false
	if _ := s.follow_kept(local, '', true) { assert false }
	probe.approve = true
	made := s.follow_kept(local, '', true)!
	assert made.kind == 'created' && made.life != ''
	life := made.life
	if _ := s.follow_kept(local, '', true) { assert false }
	initial := s.store.read()!
	renamed := s.update_alias(initial, 'Records', s.rights())!
	assert s.follow_kept(kept_files(2, b, a)!, life, true)!.kind == 'unchanged'
	assert s.store.read()! == renamed
	override := kept_files(2, a, b)!
	probe.change = probe.reads + 4
	if _ := s.follow_kept(override, life, true) { assert false }
	assert probe.version == 3
	preserved := s.store.read()!
	assert preserved.epoch == initial.epoch && preserved.route == initial.route
	assert s.follow_kept(kept_files(3, a, absent)!, life, true)!.kind == 'unchanged'
	if _ := s.follow_kept(override, life, true) { assert false }
	assert s.follow_kept(kept_files(3, a, b)!, life, true)!.kind == 'written'
	assert s.store.read()!.epoch != initial.epoch
	assert s.store.read()!.alias == 'Records'
	assert s.follow_kept(kept_files(3, a, absent)!, life, true)!.kind == 'written'
	assert s.store.read()!.route == initial.route
	missing := kept_files(3, absent, absent)!
	probe.retire = false
	if _ := s.follow_kept(missing, life, true) { assert false }
	probe.retire = true
	probe.change = probe.reads + 3
	if _ := s.follow_kept(missing, life, true) { assert false }
	assert s.store.read()!.life == life && probe.version == 4
	assert s.follow_kept(kept_files(4, absent, absent)!, life, true)!.kind == 'removed'
	local4 := kept_files(4, a, absent)!
	assert s.follow_kept(local4, life, true)!.kind == 'missing'
	new_host := kept_fixture(root, mut probe)!
	again := new_host.follow_kept(local4, '', true)!
	assert again.life != life
	if _ := s.follow_kept(kept_files(4, absent, absent)!, life, true) { assert false }
	println('PASS stale creation, A to B to A at commit, alias, credential epoch, missing data and new life')
}

fn test_kept_worker_exact_reviewed_choice() ! {
	root := os.join_path(os.temp_dir(), 'kept-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut probe := &KeptProbe{}
	s := kept_fixture(root, mut probe)!
	absent := KeptInput{absent: true}
	folder := $if windows { 'C:\\work' } $else { '/work' }
	draft := '{"command":"worker","args":["--local"],"cwd":' + json2.encode(folder) + '}'
	worker := kept_files(1, kept_example(draft), absent)!
	assert s.follow_kept(worker, '', false)!.kind == 'waiting'
	other := kept_files(1, kept_example(draft.replace('--local','--other')), absent)!
	assert s.follow_kept(other, '', true)!.reason == 'unregistered'
	probe.work = false
	if _ := s.follow_kept(worker, '', true) { assert false }
	probe.work = true
	assert s.follow_kept(worker, '', true)!.kind == 'created'
	assert s.snapshot()!.choice.transport.args == ['--local']
	println('PASS device setup, exact approved arguments and independent Work grant')
}
