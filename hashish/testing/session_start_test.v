module testing

import json2
import os
import time

struct StartCase {
	caller  string
	asked   string
	preset  string
	box     string
	device  string
	port    string
	local   string
	calls   []string
	result  string
	machine string
	folder  string
	tick    string
}

struct PinnedStarts {
	revision string
	cases []StartCase
}

struct StartProbe {
mut:
	calls []string
	lookups []string
	session string
}

fn start_choice(kind string, preset bool) SessionChoice {
	return match kind {
		'device' { if preset { SessionChoice{} } else { SessionChoice{kind: 'device'} } }
		'inherit' { SessionChoice{} }
		'scratch' { SessionChoice{'scratch', 'box', ''} }
		else { SessionChoice{'folder', 'box', if preset { '/preset' } else { '/work/./' }} }
	}
}

fn probe_start(row StartCase) ! {
	mut probe := &StartProbe{}
	kind := if row.caller == 'agent' { 'worker' } else { row.caller }
	machines := SessionMachines{
		parent: 'team'
		device: if row.device == 'none' { '' } else { 'desk' }
		preset: start_choice(row.preset, true)
		server_code: row.caller == 'server'
		answer: fn [row, kind, mut probe] (q MachineQuery) !MachineAnswer {
			assert q.actor.kind == kind && q.parent == 'team'
			if kind != 'server' { assert q.actor.id == 'person-1' }
			probe.lookups << q.machine
			granted := if q.machine == 'box' { row.box } else { row.device }
			if granted in ['gone', 'other'] { return MachineAnswer{} }
			return MachineAnswer{true, 'use' in granted.fields(), 'work' in granted.fields(), 1}
		}
		place: fn [row, kind, mut probe] (p SessionPlacement) !PlacedFolder {
			assert p.query.parent == 'team' && p.query.actor.kind == kind
			machine := p.query.machine
			probe.calls << machine + if p.scratch { ':scratch' } else { ':place' }
			if probe.session != '' { assert p.session == probe.session }
			probe.session = p.session
			assert p.typed == if p.scratch { '' } else { '/work/./' }
			state := if machine == 'box' { row.port } else { row.local }
			if state == 'fail' { return error('sensitive connector details') }
			if state == 'missing' { return PlacedFolder{} }
			path := if p.scratch { '/scratch/' + p.session } else { '/work' }
			return PlacedFolder{path, fn () bool { return true }}
		}
	}
	s := test_server(Options{plugins: [test_model_provider()], machines: machines})!
	defer { s.close() or {} }
	bearer := if kind == 'server' { '' } else { 'Bearer ' + s.token(kind, 'person-1')! }
	h := test_harness(s, HarnessOptions{start: start_choice(row.asked, false), bearer: bearer}) or {
		assert err.msg() == unavailable
		assert probe.calls == row.calls
		assert row.result in ['denied', 'missing', 'failed'], row.str()
		return
	}
	defer { h.close() or {} }
	assert probe.calls == row.calls
	assert row.result in ['scratch', 'at', 'nowhere'], row.str()
	if probe.session != '' { assert probe.session == h.session }
	snapshot := h.session_defaults()!
	if row.result == 'nowhere' {
		assert snapshot.location == none
		return
	}
	location := snapshot.location or { return error('expected a machine') }
	assert location.machine == row.machine
	assert location.folder == row.folder.replace('/session', '/' + h.session)
	if row.tick != '' {
		assert row.tick == if kind == 'worker' { 'work' } else { 'use' }
		assert probe.lookups.filter(it == row.machine).len == 2
	} else {
		assert kind == 'server'
	}
}

fn test_machine_start_matches_pinned_reference() ! {
	pin := json2.decode[PinnedStarts]($embed_file('testdata/pi-session-start.json').to_string(),
		strict: true
	)!
	assert pin.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert pin.cases.len == 129
	mut clock := time.new_stopwatch()
	for row in pin.cases { probe_start(row)! }
	println('Session selection | 129 pinned machine outcomes and connector traces in ${clock.elapsed().milliseconds()} ms')
}

struct MountState {
mut:
	queries int
	placed int
	folder string
	lease int = 1
	fault string
}

fn start_mount(root string, mut state MountState) SessionMount {
	return SessionMount{
		machine: 'box'
		parent: 'team'
		product: 'billing'
		root: root
		permit: fn [mut state] (_ SessionPlacement) int { return state.lease }
	}
}

fn mount_server(root string, mut state MountState) !Host {
	mount := start_mount(root, mut state)
	machines := SessionMachines{
		parent: 'team'
		device: 'box'
		answer: fn [mut state] (q MachineQuery) !MachineAnswer {
			state.queries++
			if q.actor.id != 'ann' || q.machine != 'box' { return MachineAnswer{} }
			if state.placed > 0 {
				match state.fault {
					'revoked' { return MachineAnswer{true, false, true, 1} }
					'replaced' { return MachineAnswer{true, true, true, 2} }
					'error' { return error('private detail') }
					'lease' { state.lease++ }
					'renamed' {
						os.rename(state.folder, state.folder + '-old')!
						os.mkdir(state.folder)!
					}
					else {}
				}
			}
			return MachineAnswer{true, true, false, 1}
		}
		place: fn [mount, mut state] (p SessionPlacement) !PlacedFolder {
			folder := mount.place(p)!
			state.placed++
			state.folder = folder.folder
			match state.fault {
				'bad' { return PlacedFolder{'../private', folder.intact} }
				'unchecked' { return PlacedFolder{folder.folder, none} }
				else { return folder }
			}
		}
	}
	return test_server(Options{plugins: [test_model_provider()], machines: machines})!
}

fn refused_start(s Host, opts HarnessOptions) ! {
	if h := test_harness(s, opts) {
		h.close()!
		assert false, 'unexpected session'
	} else {
		assert err.msg() == unavailable
	}
}

fn test_mount_places_existing_folders_and_rejects_other_machines_and_unsafe_paths() ! {
	tree := make_tree()!
	defer { tree.remove() or {} }
	mut state := &MountState{}
	s := mount_server(tree.dirs.home, mut state)!
	defer { s.close() or {} }
	bearer := 'Bearer ' + s.token('person', 'ann')!
	base := os.join_path(tree.dirs.home, 'build')
	os.mkdir(base)!
	os.write_file(os.join_path(base, 'note'), 'review')!
	mut invalid := ['.', 'relative', os.join_path(base, 'note'), tree.dirs.cache,
		os.join_path(base, 'gone'), base + '/../../cache', base + '\x00']
	$if !windows {
		link := os.join_path(base, 'link')
		os.symlink(tree.dirs.cache, link)!
		invalid << link
	}
	for path in invalid {
		refused_start(s, HarnessOptions{bearer: bearer, start: SessionChoice{'folder', 'box', path}})!
	}
	refused_start(s, HarnessOptions{bearer: bearer, start: SessionChoice{'scratch', 'unknown', ''}})!
	refused_start(s, HarnessOptions{bearer: bearer, location: SessionLocation{'box', base}})!
	refused_start(s, HarnessOptions{bearer: bearer, start: SessionChoice{'server', '', ''}})!
	refused_start(s, HarnessOptions{bearer: 'Bearer fake'})!
	refused_start(s, HarnessOptions{})!
	assert state.placed == 0
	h := test_harness(s, HarnessOptions{bearer: bearer, start: SessionChoice{'folder', 'box', base + '/./'}})!
	defer { h.close() or {} }
	assert (h.session_defaults()!.location or { return error(unavailable) }) == SessionLocation{'box', base}
	h.restart()!
	assert (h.session_defaults()!.location or { return error(unavailable) }) == SessionLocation{'box', base}
	assert state.placed == 1
}

fn test_mount_scratch_uses_session_name_preserves_retries_and_rechecks_before_return() ! {
	tree := make_tree()!
	defer { tree.remove() or {} }
	for fault in ['revoked', 'replaced', 'error', 'lease', 'renamed', 'bad', 'unchecked', 'ok'] {
		mut state := &MountState{fault: fault}
		s := mount_server(tree.dirs.home, mut state)!
		bearer := 'Bearer ' + s.token('person', 'ann')!
		if fault == 'ok' {
			h := test_harness(s, HarnessOptions{bearer: bearer})!
			expected := os.join_path(tree.dirs.home, 'scratch', h.session)
			assert state.folder == expected
			assert (h.session_defaults()!.location or { return error(unavailable) }) == SessionLocation{'box', expected}
			assert os.ls(expected)!.len == 0
			note := os.join_path(expected, 'review')
			os.write_file(note, 'keep')!
			mount := start_mount(tree.dirs.home, mut state)
			q := MachineQuery{'team', 'box', s.authenticate(bearer) or { return error(unavailable) }}
			assert mount.place(SessionPlacement{q, h.session, true, ''})!.folder == expected
			if _ := mount.place(SessionPlacement{q, '../escape', true, ''}) { assert false }
			h.close()!
			assert os.read_file(note)! == 'keep'
		} else {
			refused_start(s, HarnessOptions{bearer: bearer})!
		}
		assert state.placed == 1
		assert state.queries == if fault in ['bad', 'unchecked'] { 1 } else { 2 }
		s.close()!
		assert os.is_dir(state.folder)
	}
	println('Native mount | revoked, changed, missing and replaced placements refused, scratch retained')
}
