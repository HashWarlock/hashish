module roomenv

import json2
import os
import rand
import time

struct StampScript {
	revision     string
	measurements []StampObservation
}

struct StampObservation {
	sample  int
	kind    string
	size    i64
	hash    string
	entries []string
}

struct SnapshotRights {
mut:
	root      string
	switching bool
	deny      string
	reads     int
	revoke    int
	generation i64 = 1
}

fn stamp_machine(mut state SnapshotRights) !Environment {
	return select_machine(Selection{
		principal: 'sha256:' + 'd'.repeat(64)
		product: 'inventory'
		room: '00000000-0000-0000-0000-000000000021'
		machine: 'this-device'
		root: state.root
	}, fn [mut state] (r Request) Grant {
		if r.action == 'read' {
			state.reads++
			if state.reads == state.revoke { state.generation++ }
			if state.switching {
				state.switching = false
				os.rename(os.join_path(state.root, 'fd'), os.join_path(state.root, 'swap')) or {
					return Grant{}
				}
			}
		}
		return Grant{
			member: true
			live: true
			machine: r.machine == 'this-device'
			work: true
			approved: r.action in ['select', 'watch', 'read', 'list'] && r.action != state.deny
			generation: state.generation
			expires_ms: 4102444800000
		}
	})!
}

fn compare_stamp(actual SettingsStamp, expected StampObservation, index int) {
	assert index == expected.sample
	assert actual.kind == expected.kind
	assert actual.size == expected.size
	assert actual.hash == expected.hash
	assert actual.entries == expected.entries
	if actual.kind == 'file' { assert actual.mtime > 0 }
}

fn test_pinned_snapshots_on_a_selected_machine() ! {
	data := $embed_file('@VMODROOT/hashish/internal/roomenv/testdata/pi-settings-stamps.json').to_string()
	script := json2.decode[StampScript](data, strict: true)!
	assert script.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	rows := script.measurements
	assert rows.len == 6
	root := os.join_path(os.temp_dir(), 'vroom-stamp-' + rand.uuid_v4())
	os.mkdir_all(root)!
	defer { os.rmdir_all(root) or {} }
	mut state := &SnapshotRights{root: root}
	e := stamp_machine(mut state)!
	sample := os.join_path(root, 'sample')
	os.write_file(sample, 'export A=1\n')!
	compare_stamp(e.settings_stamp('sample')!, rows[1], 0)
	$if !windows {
		result := os.exec(['mkfifo', os.join_path(root, 'fd')])
		assert result.exit_code == 0
		compare_stamp(e.settings_stamp('fd')!, rows[0], 0)
		os.write_file(os.join_path(root, 'swap'), 'placeholder')!
		state.switching = true
		compare_stamp(e.settings_stamp('swap')!, rows[2], 1)
		assert !state.switching && !os.exists(os.join_path(root, 'fd'))
		os.symlink(sample, os.join_path(root, 'link'))!
		assert e.settings_stamp('link') == none
	}
	folder := os.join_path(root, 'conf.d')
	os.mkdir_all(os.join_path(folder, 'sub'))!
	os.write_file(os.join_path(folder, 'keys.fish'), 'A1')!
	reads := state.reads
	compare_stamp(e.settings_stamp('conf.d')!, rows[3], 2)
	os.write_file(os.join_path(folder, 'keys.fish'), 'A2')!
	os.write_file(os.join_path(folder, 'sub', 'deep.fish'), 'A3')!
	compare_stamp(e.settings_stamp('conf.d')!, rows[4], 2)
	assert reads == state.reads
	content := []u8{len: 3145733, init: 7}
	os.write_file_array(sample, content)!
	timer := time.new_stopwatch()
	large := e.settings_stamp('sample')!
	elapsed := timer.elapsed().microseconds()
	compare_stamp(large, rows[5], 3)
	assert state.reads - reads >= 49
	println('${large.size} bytes, 49 hash updates, ${elapsed} µs')
	state.revoke = state.reads + 4
	assert e.settings_stamp('sample') == none
	assert state.generation == 2
}

fn test_snapshot_access_and_change_delivery() ! {
	root := os.join_path(os.temp_dir(), 'vroom-scan-' + rand.uuid_v4())
	os.mkdir_all(root)!
	defer { os.rmdir_all(root) or {} }
	mut state := &SnapshotRights{root: root}
	e := stamp_machine(mut state)!
	sample := os.join_path(root, 'sample')
	os.write_file(sample, 'gold')!
	for denied in ['watch', 'read', 'list'] {
		state.deny = denied
		path := if denied == 'list' { '.' } else { 'sample' }
		assert e.settings_stamp(path) == none
	}
	state.deny = ''
	assert e.settings_stamp('../invalid') == none
	assert e.settings_stamp('absent')!.kind == 'none'
	$if !windows {
		os.write_file(os.join_path(root, '😀'), '')!
		os.write_file(os.join_path(root, '\ue001'), '')!
		assert e.settings_stamp('.')!.entries == ['sample', '😀', '\ue001']
	}
	// Forward a native observation and a synthetic host event through
	// the watcher, the quiet period, re-read and authorized delivery.
	mut owner := settings_followers(fn (_ string, name string) bool { return name == 'ROOM_THEME' })
	defer { owner.close() }
	_, _ := owner.register('test.a', ['ROOM_THEME'])!
	first := owner.request()
	gold := e.settings_stamp('sample')!
	past := {'/sample': gold}
	scan := SettingsScan{files: ['/sample'], stamps: past}
	initial := owner.complete_files(first.token, {'ROOM_THEME': 'gold'}, {}, scan)!
	assert owner.resolve(initial[0])!.text == 'gold'
	check := owner.request()
	assert owner.complete_files(check.token, {'ROOM_THEME': 'gold'}, past, scan)!.len == 0
	os.write_file(sample, 'blue')!
	assert owner.file_event(first.watch, '/', 'change', 'sample', 50)
	now := e.settings_stamp('sample')!
	assert now.size == gold.size && now.hash != gold.hash
	fresh := SettingsScan{files: ['/sample'], stamps: {'/sample': now}}
	owner.settle(first.watch, 549, fresh)
	assert owner.request().token == 0
	owner.settle(first.watch, 550, fresh)
	req := owner.request()
	assert req.token > 0
	news := owner.complete_files(req.token, {'ROOM_THEME': 'blue'}, fresh.stamps, fresh)!
	assert owner.resolve(news[0])!.text == 'blue'
	assert owner.resolve(initial[0]) == none
}
