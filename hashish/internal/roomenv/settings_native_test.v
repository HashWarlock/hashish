module roomenv

import hashish.internal.contracts
import hashish.internal.nativefs
import json2
import os
import rand
import time

// Only the test host reads the fixture's display preference. No login
// program, real home directory, environment variable or key is used.
struct MonitorFixture {
	root string
	fish bool
	separate bool
mut:
	path string = 'theme'
	folders []string
	calls int
	blocked string
	member bool = true
	version i64 = 1
	fail bool
	cancel bool
	revoke_at int
}

fn fixture_root() !string {
	root := os.join_path(os.temp_dir(), 'settings-notify-' + rand.uuid_v4())
	os.mkdir_all(root)!
	return root
}

fn fixture_monitor(mut b MonitorFixture) !&SettingsMonitor {
	machine := select_machine(Selection{
		principal: 'sha256:' + 'c'.repeat(64)
		product: 'inventory'
		room: '00000000-0000-0000-0000-000000000021'
		machine: 'this-device'
		root: b.root
		cancelled: fn [b] () bool { return b.cancel }
	}, fn [b] (r Request) Grant {
		return Grant{
			member: b.member
			live: true
			work: true
			machine: r.machine == 'this-device'
			approved: r.action != b.blocked && (r.action in ['select', 'watch', 'read', 'list', 'resolve']
				|| (r.action == 'settings' && ((r.args == ['ROOM_THEME'] && r.target in ['a', 'b'])
					|| (b.separate && r.args == ['ROOM_LAYOUT'] && r.target == 'b'))))
			generation: b.version
			expires_ms: 4102444800000
		}
	})!
	reader := fn [mut b] (names []string) !LoginRead {
		if b.separate {
			b.calls++
			mut observations := map[string]string{}
			mut files := []string{}
			for name in names {
				if name !in ['ROOM_THEME', 'ROOM_LAYOUT'] { return error('invalid request') }
				file := if name == 'ROOM_THEME' { 'theme' } else { 'extra/layout' }
				files << file
				observations[name] = os.read_file(os.join_path(b.root, file))!
			}
			return LoginRead{kind: 'shell', values: observations, files: files}
		}
		if names != ['ROOM_THEME'] { return error('invalid request') }
		b.calls++
		if b.fail { return error('unavailable') }
		if b.calls == b.revoke_at { b.version++ }
		mut values := map[string]string{}
		if b.fish {
			values['ROOM_THEME'] = os.read_file(os.join_path(b.root, 'conf.d', 'keys.fish'))!
			return LoginRead{kind: 'shell', values: values, folders: b.folders}
		}
		if b.path in ['theme', 'missing/nested/theme', 'conf.d/theme', 'link'] {
			file := os.join_path(b.root, b.path)
			if os.exists(file) { values['ROOM_THEME'] = os.read_file(file)! }
		}
		return LoginRead{kind: 'shell', values: values, files: [b.path], folders: b.folders}
	}
	if b.fish { return machine.watch_fish_settings(reader) }
	return machine.watch_settings(reader)
}

fn (mut m SettingsMonitor) events_until(mut b MonitorFixture, calls int, test string) ![]SettingsNotice {
	mut all := []SettingsNotice{}
	timer := time.new_stopwatch()
	mut attempts := 0
	for b.calls < calls && timer.elapsed() < 5 * time.second {
		attempts++
		assert attempts < 50
		all << m.wait(900)!
		if m.f.stopped || m.f.watch == 0 { break }
	}
	assert b.calls == calls, 'expected ${calls} reads, got ${b.calls} after ${attempts} waits in ${test}'
	return all
}

fn test_native_edit_coalescing_and_rename() ! {
	root := fixture_root()!
	defer { os.rmdir_all(root) or {} }
	file := os.join_path(root, 'theme')
	os.write_file(file, 'gold')!
	mut b := &MonitorFixture{root: root}
	mut m := fixture_monitor(mut b)!
	defer { m.close() }
	id := m.register('a', ['ROOM_THEME'])!
	if _ := m.wait(-1) { assert false }
	if _ := m.wait(1001) { assert false }
	assert b.calls == 0
	first := m.wait(0)!
	assert first.len == 2 && m.status_current(first[0])
	assert m.resolve(first[1])!.text == 'gold' && !first.str().contains('gold')
	verification := m.wait(0)!
	assert verification.len == 0 && b.calls == 2
	idle := m.wait(15)!
	assert idle.len == 0 && b.calls == 2
	assert m.f.paths.event_ms == -1
	os.write_file(os.join_path(root, 'history'), 'irrelevant')!
	unrelated := m.wait(150)!
	assert unrelated.len == 0
	$if linux { assert m.f.paths.event_ms == -1 }
	assert b.calls == 2
	os.write_file(file, 'blue')!
	first_edit := m.wait(300)!
	assert first_edit.len == 0
	assert b.calls == 2 && m.f.paths.event_ms >= 0
	os.write_file(file, 'jade')!
	timer := time.new_stopwatch()
	mut changes := m.events_until(mut b, 3, @FN)!
	elapsed := timer.elapsed().milliseconds()
	assert elapsed >= 480 && changes.len == 1
	assert m.resolve(changes[0])!.text == 'jade'
	assert m.resolve(first[1]) == none
	println('two edits, one read after ${elapsed} ms')
	temp := os.join_path(root, 'save')
	os.write_file(temp, 'onyx')!
	replace(temp, file)!
	changes = m.events_until(mut b, 4, @FN)!
	assert changes.len == 1 && m.resolve(changes[0])!.text == 'onyx'
	m.follow('a', id, [])!
	assert m.handles.len == 0 && m.resolve(changes[0]) == none
	m.follow('a', id, ['ROOM_THEME'])!
	resumed := m.wait(0)!
	assert resumed.len == 1 && b.calls == 5
	m.remove('a', id)
	assert m.handles.len == 0
	m.close()
	after_close := m.wait(0)!
	assert after_close.len == 0 && m.register('a', ['ROOM_THEME']) == none
}

fn test_absent_parent_appears_then_disappears() ! {
	root := fixture_root()!
	defer { os.rmdir_all(root) or {} }
	mut b := &MonitorFixture{root: root, path: 'missing/nested/theme'}
	mut m := fixture_monitor(mut b)!
	defer { m.close() }
	m.register('a', ['ROOM_THEME'])!
	first := m.events_until(mut b, 2, @FN)!
	assert !m.resolve(first.last())!.present && '/' in m.handles
	dir := os.join_path(root, 'missing', 'nested')
	os.mkdir_all(dir)!
	os.write_file(os.join_path(dir, 'theme'), 'gold')!
	made := m.events_until(mut b, 3, @FN)!
	assert made.len == 1 && m.resolve(made[0])!.text == 'gold'
	assert '/missing/nested' in m.handles
	os.rmdir_all(dir)!
	gone := m.events_until(mut b, 4, @FN)!
	assert gone.len == 1 && !m.resolve(gone[0])!.present
	assert '/missing' in m.handles
}

fn test_directory_replacement_rebinds_events() ! {
	root := fixture_root()!
	defer { os.rmdir_all(root) or {} }
	folder := os.join_path(root, 'conf.d')
	file := os.join_path(folder, 'theme')
	os.mkdir_all(folder)!
	os.write_file(file, 'gold')!
	mut b := &MonitorFixture{root: root, path: 'conf.d/theme', folders: ['conf.d']}
	mut m := fixture_monitor(mut b)!
	defer { m.close() }
	m.register('a', ['ROOM_THEME'])!
	m.events_until(mut b, 2, @FN)!
	old := m.handles['/conf.d'] or { return error('folder not armed') }
	before := nativefs.prefix_under(root, ['conf.d', 'theme'], 0)!.file
	assert m.same_file('/conf.d/theme', before)!
	os.rename(folder, os.join_path(root, 'old'))!
	os.mkdir_all(folder)!
	os.write_file(file, 'jade')!
	changed := m.events_until(mut b, 3, @FN)!
	assert m.resolve(changed.last())!.text == 'jade'
	new := m.handles['/conf.d'] or { return error('folder not rearmed') }
	assert new.identity != old.identity
	assert !m.same_file('/conf.d/theme', before)!
	$if macos {
		// A rename of the parent leaves the old file alive. The watch
		// must now refer to the replacement before its first in-place edit.
		watched := m.handles['/conf.d/theme'] or { return error('file not rearmed') }
		assert watched.file && m.same_file('/conf.d/theme', watched.identity)!
	}
	os.write_file(file, 'blue')!
	last := m.events_until(mut b, 4, @FN)!
	assert m.resolve(last.last())!.text == 'blue'
}

fn test_file_watch_identity_needs_live_grants_and_an_unchanged_target() ! {
	root := fixture_root()!
	defer { os.rmdir_all(root) or {} }
	file := os.join_path(root, 'theme')
	os.write_file(file, 'gold')!
	mut b := &MonitorFixture{root: root}
	mut m := fixture_monitor(mut b)!
	defer { m.close() }
	first := nativefs.prefix_under(root, ['theme'], 0)!
	assert first.data.len == 0 && first.file.size == 4
	assert m.same_file('/theme', first.file)!
	os.write_file(file, 'longer')!
	assert m.same_file('/theme', first.file)!
	for denied in ['watch', 'read'] {
		b.blocked = denied
		if _ := m.same_file('/theme', first.file) { assert false }
	}
	b.blocked = ''
	os.write_file(os.join_path(root, 'save'), 'longer')!
	replace(os.join_path(root, 'save'), file)!
	assert !m.same_file('/theme', first.file)!
	assert !contracts.settings_same_object(2, 3, 1, 3)
	assert !contracts.settings_same_object(2, 0, 2, 0)
	assert contracts.settings_same_object(max_u64, max_u64, max_u64, max_u64)
	$if !windows {
		os.symlink('theme', os.join_path(root, 'alias'))!
		if _ := m.same_file('/alias', first.file) { assert false }
	}
}

fn test_native_cached_access_and_late_result_are_revoked() ! {
	root := fixture_root()!
	defer { os.rmdir_all(root) or {} }
	os.write_file(os.join_path(root, 'theme'), 'gold')!
	for blocked in ['read', 'watch'] {
		mut denied := &MonitorFixture{root: root, blocked: blocked}
		mut waiting := fixture_monitor(mut denied)!
		defer { waiting.close() }
		waiting.register('a', ['ROOM_THEME'])!
		waiting.wait(0)!
		waiting.wait(0)!
		assert denied.calls == 1 && waiting.f.stopped && waiting.handles.len == 0
	}
	for blocked in ['read', 'watch', 'settings'] {
		mut b := &MonitorFixture{root: root}
		mut m := fixture_monitor(mut b)!
		defer { m.close() }
		m.register('a', ['ROOM_THEME'])!
		first := m.events_until(mut b, 2, @FN)!
		assert m.resolve(first.last())!.text == 'gold'
		b.blocked = blocked
		assert m.resolve(first.last()) == none && m.handles.len == 0
		b.blocked = ''
		assert m.resolve(first.last()) == none
		m.close()
	}
	mut b := &MonitorFixture{root: root, revoke_at: 1}
	mut m := fixture_monitor(mut b)!
	defer { m.close() }
	m.register('a', ['ROOM_THEME'])!
	late := m.wait(0)!
	assert late.all(it.kind != 'changed')
	assert m.handles.len == 0 && m.f.watch == 0 && b.calls == 1
}

fn test_real_changes_withdraw_and_restore_settings() ! {
	root := fixture_root()!
	defer { os.rmdir_all(root) or {} }
	file := os.join_path(root, 'theme')
	os.write_file(file, 'gold')!
	mut b := &MonitorFixture{root: root}
	mut m := fixture_monitor(mut b)!
	defer { m.close() }
	m.register('a', ['ROOM_THEME'])!
	first := m.events_until(mut b, 2, @FN)!
	b.fail = true
	os.write_file(file, 'jade')!
	gone := m.events_until(mut b, 3, @FN)!
	assert gone.len == 1 && m.status_current(gone[0])
	assert gone[0].uncovered == ['ROOM_THEME'] && m.resolve(first.last()) == none
	b.fail = false
	os.write_file(file, 'blue')!
	recovered := m.events_until(mut b, 4, @FN)!
	assert recovered.map(it.kind) == ['changed', 'status']
	assert m.resolve(recovered[0])!.text == 'blue'
	assert m.status_current(recovered[1]) && recovered[1].uncovered.len == 0
	b.blocked = 'read'
	withdrawn := m.wait(0)!
	assert withdrawn.len > 0 && m.handles.len == 0 && b.calls == 4
	assert m.resolve(recovered[0]) == none
	assert m.f.stopped
	b.blocked = ''
	m.reload()
	restored := m.events_until(mut b, 6, @FN)!
	assert restored.any(it.kind == 'changed')
	assert m.resolve(recovered[0]) == none
	b.cancel = true
	m.wait(0)!
	assert m.handles.len == 0 && m.f.watch == 0
}

fn test_source_plan_rejects_unapproved_paths_and_releases_every_handle() ! {
	root := fixture_root()!
	defer { os.rmdir_all(root) or {} }
	for path in ['../theme', '/etc/theme', 'private//theme', 'a/../b', 'a\\b', ''] {
		mut b := &MonitorFixture{root: root, path: path}
		mut m := fixture_monitor(mut b)!
		m.register('a', ['ROOM_THEME'])!
		first := m.wait(0)!
		second := m.wait(0)!
		assert first.all(it.kind == 'status') && second.all(it.kind == 'status')
		assert m.f.stopped && m.handles.len == 0
		m.close()
	}
	$if !windows {
		outside := fixture_root()!
		defer { os.rmdir_all(outside) or {} }
		os.symlink(outside, os.join_path(root, 'redirect'))!
		mut b := &MonitorFixture{root: root, path: 'redirect/theme'}
		mut m := fixture_monitor(mut b)!
		defer { m.close() }
		m.register('a', ['ROOM_THEME'])!
		m.wait(0)!
		m.wait(0)!
		assert m.f.stopped && m.handles.len == 0
	}
}

fn test_native_link_target_changes_and_retargeting() ! {
	$if windows { return }
	root := fixture_root()!
	defer { os.rmdir_all(root) or {} }
	os.mkdir_all(os.join_path(root, 'nested'))!
	target := os.join_path(root, 'nested', 't')
	file := os.join_path(root, 'link')
	os.write_file(target, 'jade')!
	os.symlink('nested/t', file)!
	mut b := &MonitorFixture{root: root, path: 'link'}
	mut m := fixture_monitor(mut b)!
	defer { m.close() }
	m.register('a', ['ROOM_THEME'])!
	first := m.events_until(mut b, 2, @FN)!
	assert m.resolve(first.last())!.text == 'jade' && '/nested' in m.handles
	os.write_file(target, 'gold')!
	next := m.events_until(mut b, 3, @FN)!
	assert m.resolve(next.last())!.text == 'gold'
	os.write_file(os.join_path(root, 'theme'), 'blue')!
	os.symlink('theme', os.join_path(root, 'tmp'))!
	replace(os.join_path(root, 'tmp'), file)!
	last := m.events_until(mut b, 4, @FN)!
	assert m.resolve(last.last())!.text == 'blue' && '/nested' !in m.handles
}

fn test_classify_stale_missing_and_failed_events() {
	for n in 0 .. 128 {
		active, allowed := n & 1 != 0, n & 2 != 0
		gone, same := n & 4 != 0, n & 8 != 0
		fail, named, wanted := n & 16 != 0, n & 32 != 0, n & 64 != 0
		step := contracts.settings_event(active, allowed, gone, same, fail, named, wanted)
		assert (step == 1) == (active && allowed && !gone && same && !fail && (!named || wanted))
		assert (step == 2) == (active && allowed && (gone || !same))
		assert (step == -1) == (active && (!allowed || (!gone && same && fail)))
	}
	assert contracts.settings_wait(1000, -1, 1, false) == 1000
	assert contracts.settings_wait(1000, 5, 504, false) == 1
	assert contracts.settings_wait(1000, 5, 505, false) == 0
	assert contracts.settings_wait(900, 1, 1, true) == 0
	assert contracts.settings_wait(1, 3, 2, false) == -1
	assert contracts.settings_wait(1000, max_i64 - 10, max_i64, false) == 490
}

fn test_registry_needs_two_authorized_notifications() {
	for bit in 0 .. 32 {
		user, system := bit & 1 != 0, bit & 2 != 0
		first, change, live := bit & 4 != 0, bit & 8 != 0, bit & 16 != 0
		for count in [-1, 0, 1, 2, 3] {
			step := contracts.settings_registry_signal(user, system, count, first, change, live)
			assert (step == 1) == (live && user && system && count == 2 && (first || change))
			assert (step < 0) == (live && (!user || !system || count != 2))
			assert step in [-1, 0, 1]
		}
	}
}

struct FishExpectation {
	revision string
	fish []string
}

fn test_native_fish_discovery_and_in_place_edit() ! {
	data := $embed_file('@VMODROOT/hashish/internal/roomenv/testdata/pi-settings-fish.json').to_string()
	tape := json2.decode[FishExpectation](data, strict: true)!
	assert tape.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	root := fixture_root()!
	defer { os.rmdir_all(root) or {} }
	folder := os.join_path(root, 'conf.d')
	os.mkdir_all(os.join_path(folder, 'sub'))!
	snippet := os.join_path(folder, 'keys.fish')
	notes := os.join_path(folder, 'notes.txt')
	nested := os.join_path(folder, 'sub', 'deep.fish')
	os.write_file(snippet, 'gold')!
	os.write_file(notes, 'notes')!
	os.write_file(nested, 'deep')!
	mut b := &MonitorFixture{root: root, fish: true, folders: ['conf.d']}
	mut m := fixture_monitor(mut b)!
	defer { m.close() }
	m.register('a', ['ROOM_THEME'])!
	first := m.events_until(mut b, 2, @FN)!
	assert first.len == 2 && m.resolve(first[1])!.text == 'gold'
	assert m.f.paths.sources.map(local_name(it)) == tape.fish
	os.write_file(notes, 'extra')!
	os.write_file(nested, 'test')!
	ignored := m.wait(100)!
	quiet := m.wait(650)!
	assert ignored.len == 0 && quiet.len == 0 && b.calls == 2
	os.write_file(snippet, 'jade')!
	change := m.events_until(mut b, 3, @FN)!
	assert change.len == 1 && m.resolve(change[0])!.text == 'jade'
	os.write_file(os.join_path(folder, 'layout.fish'), 'grid')!
	discovery := m.events_until(mut b, 5, @FN)!
	assert discovery.len == 0
	assert m.f.paths.sources == ['/conf.d/keys.fish', '/conf.d/layout.fish']
	b.blocked = 'list'
	if _ := m.resolve(change[0]) { assert false }
	assert m.handles.len == 0
	m.wait(0)!
	assert b.calls == 5
}

fn test_native_removing_one_follower_releases_its_private_sources() ! {
	root := fixture_root()!
	defer { os.rmdir_all(root) or {} }
	os.mkdir(os.join_path(root, 'extra'))!
	file := os.join_path(root, 'theme')
	os.write_file(file, 'gold')!
	os.write_file(os.join_path(root, 'extra', 'layout'), 'grid')!
	mut b := &MonitorFixture{root: root, separate: true}
	mut m := fixture_monitor(mut b)!
	defer { m.close() }
	m.register('a', ['ROOM_THEME'])!
	id := m.register('b', ['ROOM_LAYOUT'])!
	notes := m.events_until(mut b, 2, @FN)!
	layout := notes.filter(it.name == 'ROOM_LAYOUT').first()
	assert m.resolve(layout)!.text == 'grid' && '/extra' in m.handles
	m.remove('b', id)
	assert m.handles.len == 0 && m.f.paths.stamps.len == 0
	assert m.resolve(layout) == none
	fresh := m.events_until(mut b, 4, @FN)!
	assert fresh.len == 1 && m.resolve(fresh[0])!.text == 'gold'
	assert '/extra' !in m.handles && m.f.paths.sources == ['/theme']
	assert m.resolve(layout) == none
	os.write_file(file, 'jade')!
	updates := m.events_until(mut b, 5, @FN)!
	assert updates.len == 1 && m.resolve(updates[0])!.text == 'jade'
}
