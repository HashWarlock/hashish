module mcpclient

import hashish.internal.durable
import hashish.internal.model
import json2
import os
import rand
import time

struct SelectionRow {
	machine      string
	project      string
	machine_file bool @[json: 'machineFile']
	project_file bool @[json: 'projectFile']
	names        []string
	rejected     int
}

struct FileWrite {
	patch        string
	machine_file bool @[json: 'machineFile']
	project_file bool @[json: 'projectFile']
}

struct FileAdmission {
	kind  string
	here  bool
	read  bool
	write bool
}

struct ReportStep {
	op      string
	session string
	who     string
	one     string
	two     string
}

struct FileAnswers {
	admissions []FileAdmission
	state      []ReportStep
	revision   string
	initial    FileWrite
	writes     []FileWrite
	rows       []SelectionRow
}

fn sample_file_registration() map[string]Peer {
	mut peers := map[string]Peer{}
	for id, name in {
		'mcp-files': 'fake'
		'tasks':     'tasks'
		'left':      'a-b'
		'right':     'a_b'
	} {
		peers[name] = Peer{ id: id, name: name, worker: 'ext.' + id, worker_digest: model.sha(id) }
	}
	peers['web'] = Peer{ id: 'host', name: 'web', url: 'https://tools.example.org/mcp' }
	return peers
}

fn test_pinned_mcp_files_and_switches() ! {
	answers := json2.decode[FileAnswers]($embed_file('@VMODROOT/hashish/internal/mcpclient/testdata/pi-mcp-files.json').to_string(),
		strict: true
	)!
	assert answers.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert answers.rows.len == 34 && answers.writes.len == 5
	peers := sample_file_registration()
	for i, row in answers.rows {
		plan := select_files(peers, durable.McpFileSettings{ machine_file: row.machine_file, project_file: row.project_file },
			FileSnapshot{ machine: row.machine, project: row.project, settings_known: true })!
		assert plan.peers.map(it.name) == row.names, i.str()
		assert plan.rejected == row.rejected, i.str()
	}
	root := os.join_path(os.temp_dir(), 'mcp-switches-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	p := durable.open_mcp_file_policy(root, model.sha('user'), 'orders', true, fn (_ string, _ string, _ string) i64 {
		return 1
	})!
	mut state := p.read()!
	assert state.machine_file == answers.initial.machine_file && state.project_file == answers.initial.project_file
	for write in answers.writes {
		state = p.edit(state.revision, write.patch)!
		assert state.machine_file == write.machine_file && state.project_file == write.project_file
	}
	println('PASS 34 Pi machine/project selections, initial switches and 5 partial writes')
}

fn test_only_preapproved_unmodified_peer_can_be_selected() ! {
	peers := sample_file_registration()
	settings := durable.McpFileSettings{ project_file: true }
	for bad in [
		'{"command":"other"}',
		'{"command":"ext.mcp-files","args":["run"]}',
		'{"command":"ext.mcp-files","env":{"KEY":"private"}}',
		'{"command":"ext.mcp-files","enabled":true,"enabled":false}',
		'{"command":"ext.mcp-files","cwd":"/tmp"}',
		'{"command":"ext.mcp-files","url":"https://tools.example.org/mcp"}',
		'{"command":"ext.mcp-files","protocol":"2026-07-28"}',
		'{"command":"ext.mcp-files","timeout":10}',
		'{"command":"ext.mcp-files","worker_digest":"other"}',
		'{"command":"ext.mcp-files","headers":{"Authorization":"private"}}',
	] {
		text := '{"mcpServers":{"fake":' + bad + '}}'
		plan := select_files(peers, settings, FileSnapshot{ machine: text })!
		assert plan.peers.len == 0 && plan.rejected == 1
	}
	for url in ['https://other.example.org/mcp', 'https://name:private@tools.example.org/mcp',
		'https://tools.example.org/mcp?secret'] {
		text := '{"mcpServers":{"web":{"url":"' + url + '"}}}'
		assert select_files(peers, settings, FileSnapshot{ machine: text, settings_known: true })!.peers.len == 0
	}
	text := '{"mcpServers":{"fake":{"command":"ext.mcp-files"},"web":{"url":"https://tools.example.org/mcp"}}}'
	for known in [true, false] {
		for taken in [true, false] {
			input := FileSnapshot{
				machine:        text
				settings_known: known
				taken:          if taken {
					['host', 'host']
				} else {
					[]string{}
				}
			}
			plan := select_files(peers, settings, input)!
			assert plan.peers.map(it.name) == if known && !taken {
				['fake', 'web']
			} else {
				['fake']
			}
		}
	}
	println('PASS immutable bindings, no credential or command overrides, HTTP waits for Settings and yields on takeover')
}

@[heap]
struct FileWatch {
mut:
	epoch   i64 = 1
	auth    i64 = 1
	reads   int
	denied  bool
	release fn () = fn () {}
}

fn (mut probe FileWatch) read(machine bool, project bool) !FileSnapshot {
	assert machine && !project
	probe.reads++
	probe.release()
	return FileSnapshot{ machine: '{"mcpServers":{"fake":{"command":"ext.mcp-files"}}}' }
}

fn test_mcp_file_reentrant_unload_lost_work_and_stale_policy() ! {
	root := os.join_path(os.temp_dir(), 'mcp-files-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut probe := &FileWatch{}
	policy := durable.open_mcp_file_policy(root, model.sha('operator'), 'orders', true, fn [probe] (_ string, _ string, _ string) i64 {
		return probe.auth
	})!
	peer := sample_file_registration()['fake'] or { return error('test registration') }
	from := fn [probe] () i64 { return probe.epoch }
	deny := fn (_ string, _ string, _ string, _ string, _ string) i64 { return 0 }
	for invalid in [[peer, peer], [Peer{ ...peer, alias: 'different' }],
		[Peer{ ...peer, name: 'bad/name' }]] {
		if _ := open_files(policy, invalid, from, probe.read, deny) {
			assert false
		}
	}
	session := open_files(policy, [peer], from, probe.read, deny)!
	defer { session.close() }
	probe.release = fn [session] () { session.withdraw() }
	if _ := session.refresh() {
		assert false
	}
	probe.release = fn [mut probe] () { probe.epoch++ }
	if _ := session.refresh() {
		assert false
	}
	probe.release = fn [session] () {
		if _ := session.refresh() {
			assert false
		}
	}
	active := session.refresh()!.as_map()
	assert active['tools']!.as_array().len == 0
	first := active['revision']!.str()
	assert session.refresh()!.as_map()['revision']!.str() == first
	assert probe.reads == 3
	probe.auth++
	renewed := session.refresh()!.as_map()['revision']!.str()
	assert renewed != first && probe.reads == 4
	probe.epoch = 0
	if _ := session.refresh() {
		assert false
	}
	probe.epoch = 8
	locked := policy.apply(policy.read()!.revision, '{"value":{"machineFile":false},"lock":true}')!
	assert !locked.machine_file
	off := session.refresh()!.as_map()['revision']!.str()
	assert session.reload()!.as_map()['revision']!.str() != off && probe.reads == 4
	assert session.refresh()!.as_map()['tools']!.as_array().len == 0
	probe.auth = 0
	if _ := session.refresh() {
		assert false
	}
	probe.auth = 9
	session.close()
	if _ := session.reload() {
		assert false
	}
	println('PASS reentrant withdraw, stale file read, concurrent refresh, replaced grant, lost Work, disabled reload and final close')
}

fn test_file_policy_change_during_grant_lookup() ! {
	root := os.join_path(os.temp_dir(), 'mcp-grant-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut probe := &FileWatch{}
	policy := durable.open_mcp_file_policy(root, model.sha('operator'), 'orders', true, fn (_ string, _ string, _ string) i64 {
		return 1
	})!
	start := policy.read()!
	peer := sample_file_registration()['fake'] or { return error('test registration') }
	session := open_files(policy, [peer], fn () i64 { return 1 }, probe.read, fn [policy, start, mut probe] (_ string, _ string, _ string, _ string, _ string) i64 {
		if !probe.denied {
			probe.denied = true
			policy.apply(start.revision, '{"lock":true,"value":{"machineFile":false}}') or { panic(err) }
		}
		return time.now().unix() + 60
	})!
	defer { session.close() }
	if _ := session.refresh() {
		assert false
	}
	assert probe.denied
	assert session.refresh()!.as_map()['tools']!.as_array().len == 0 && probe.reads == 1
	println('PASS lock during server authorization cancels discovery')
}

@[heap]
struct BoardFixture {
	one string = rand.uuid_v4()
	two string = rand.uuid_v4()
	a   string = rand.uuid_v4()
	b   string = rand.uuid_v4()
	c   string = rand.uuid_v4()
mut:
	worker  i64   = 2
	person  i64   = 3
	observe fn () = fn () {}
}

fn (q &BoardFixture) allowed(product string, session string, role string, who string) i64 {
	if product != 'orders' || session !in [q.one, q.two] { return 0 }
	if role == 'worker' {
		if (session == q.one && who in [q.a, q.b]) || (session == q.two && who == q.c) {
			return q.worker
		}
	}
	if role == 'server' && who == model.sha('server') { return 1 }
	if role == 'person' && who == model.sha('reader') {
		q.observe()
		return q.person
	}
	return 0
}

fn test_pinned_report_board_and_role_admissions() ! {
	answers := json2.decode[FileAnswers]($embed_file('@VMODROOT/hashish/internal/mcpclient/testdata/pi-mcp-files.json').to_string(),
		strict: true
	)!
	assert answers.admissions.len == 5 && answers.state.len == 12
	root := os.join_path(os.temp_dir(), 'board-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut fixture := &BoardFixture{}
	policy := durable.open_mcp_file_policy(root, model.sha('operator'), 'orders', true, fn (_ string, _ string, _ string) i64 {
		return 1
	})!
	catalog := open_files(policy, [], fn () i64 { return 1 }, fn (_ bool, _ bool) !FileSnapshot {
		return FileSnapshot{ machine: '{"mcpServers":{"private":{"command":"sensitive"}}}' }
	}, fn (_ string, _ string, _ string, _ string, _ string) i64 { return 0 })!
	defer { catalog.close() }
	board := file_board('orders', fixture.allowed)!
	for test in answers.admissions {
		id := if test.kind == 'worker' {
			if test.here { fixture.a } else { fixture.c }
		} else if test.kind == 'server' {
			model.sha('server')
		} else {
			if test.here { model.sha('reader') } else { model.sha('outsider') }
		}
		if _ := board.read(fixture.one, test.kind, id) {
			assert test.read
		} else {
			assert !test.read
		}
		if writer := board.attach(fixture.one, id, catalog) {
			assert test.write
			if _ := writer.report() {
				assert false
			}
			writer.close()
		} else {
			assert !test.write
		}
	}
	catalog.refresh()!
	mut reports := map[string]FileReporter{}
	read := fn [board] (session string) !string {
		status := board.read(session, 'person', model.sha('reader'))!
		if status.kind == 'known' {
			assert status.refused == 1 && status.machine_file && !status.project_file
			assert !json2.encode(status).contains('private') && !json2.encode(status).contains('sensitive')
		}
		return status.kind
	}
	for step in answers.state {
		s := if step.session == 'one' { fixture.one } else { fixture.two }
		id := match step.who {
			'a' { fixture.a }
			'b' { fixture.b }
			else { fixture.c }
		}
		match step.op {
			'bind' { reports[id] = board.attach(s, id, catalog)! }
			'report' {
				r := reports[id] or { return error('missing link') }
				r.report()!
			}
			'reset' { board.reset() }
			'close' {
				r := reports[id] or { return error('missing link') }
				r.close()
				if _ := r.report() {
					assert false
				}
			}
			else {
				assert false
			}
		}
		assert read(fixture.one)! == step.one
		assert read(fixture.two)! == step.two
	}
	r := board.attach(fixture.one, fixture.a, catalog)!
	defer { r.close() }
	r.report()!
	fixture.worker++
	assert read(fixture.one)! == 'missing'
	if _ := r.report() {
		assert false
	}
	replaced := board.attach(fixture.one, fixture.a, catalog)!
	defer { replaced.close() }
	replaced.report()!
	fixture.observe = fn [board] () { board.reset() }
	assert read(fixture.one)! == 'missing'
	fixture.observe = fn () {}
	replaced.report()!
	catalog.reload()!
	assert read(fixture.one)! == 'missing'
	replaced.report()!
	assert read(fixture.one)! == 'known'
	policy.edit(policy.read()!.revision, '{"machineFile":false}')!
	assert read(fixture.one)! == 'missing'
	if _ := replaced.report() {
		assert false
	}
	fixture.person = 0
	if _ := read(fixture.one) {
		assert false
	}
	println('PASS 5 Pi role pairs and 12 report states, session isolation, link drop, regrant, reset, replay and revocation')
}
