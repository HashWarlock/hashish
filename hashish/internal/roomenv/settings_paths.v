module roomenv

import hashish.internal.contracts

// A trusted adapter supplies the authorized path observations. No path in
// a trace or a plan is authority to open, read or start watching a file.
pub struct SettingsStamp {
pub:
	kind    string = 'none'
	size    i64
	mtime   i64
	hash    string
	entries []string
}

pub struct SettingsScan {
pub:
	files      []string
	folders    []string
	links      map[string]string
	missing    []string
	failing    []string
	stamps     map[string]SettingsStamp
	individual bool
}

pub struct SettingsPaths {
pub:
	folders []string
	files   []string
	stamps  []string
}

struct SettingsFiles {
mut:
	sources  []string
	dirs     []string
	parents  map[string]map[string]bool
	files    map[string]bool
	stamps   map[string]SettingsStamp
	previous map[string]bool
	event_ms i64 = -1
	retrace  bool
}

fn settings_parent(path string) string {
	parent := path.all_before_last('/')
	return if parent == '' { '/' } else { parent }
}

fn (mut state SettingsFiles) watch_parent(scan SettingsScan, folder string, name string) ! {
	mut current := folder
	mut entry := name
	for _ in 0 .. 128 {
		if current in scan.failing { return error(invalid_setting) }
		if current !in scan.missing {
			state.parents[current][entry] = true
			return
		}
		if current == '/' { break }
		entry = current.all_after_last('/')
		current = settings_parent(current)
	}
	return error(invalid_setting)
}

fn settings_stamp(s SettingsStamp) !SettingsStamp {
	if s.kind !in ['none', 'file', 'folder'] || s.size < 0 || s.hash.len > 256
		|| s.entries.len > 4096 || s.entries.any(it.len > 4096) {
		return error(invalid_setting)
	}
	return SettingsStamp{...s, entries: s.entries.clone()}
}

fn settings_files(files []string, dirs []string, scan SettingsScan) !SettingsFiles {
	if files.len > 256 || dirs.len > 256 || scan.links.len > 256
		|| scan.failing.len > 512 || scan.missing.len > 512 || scan.stamps.len > 768 {
		return error(invalid_setting)
	}
	mut state := SettingsFiles{sources: files.clone(), dirs: dirs.clone()}
	for file in files {
		target := scan.links[file] or { file }
		for path in [file, target] {
			if !settings_path(path) || path.ends_with('/') { return error(invalid_setting) }
			if path in state.stamps { continue }
			state.watch_parent(scan, settings_parent(path), path.all_after_last('/'))!
			if scan.individual { state.files[path] = true }
			state.stamps[path] = settings_stamp(scan.stamps[path] or { SettingsStamp{} })!
		}
	}
	for folder in dirs {
		if !settings_path(folder) || folder.ends_with('/') { return error(invalid_setting) }
		state.watch_parent(scan, folder, '')!
		state.watch_parent(scan, settings_parent(folder), folder.all_after_last('/'))!
		state.stamps[folder] = settings_stamp(scan.stamps[folder] or { SettingsStamp{} })!
	}
	return state
}

pub fn (mut f SettingsFollowers) paths() SettingsPaths {
	f.recheck()
	return SettingsPaths{f.paths.parents.keys(), f.paths.files.keys(), f.paths.stamps.keys()}
}

// Compare pre-read stamps of previously watched paths to the post-read
// observations. Verify newly discovered files and changes during a read,
// excluding repeated writes of the same path on consecutive reads.
pub fn (mut f SettingsFollowers) complete_files(token i64, values map[string]string,
	before map[string]SettingsStamp, after SettingsScan) ![]SettingsNotice {
	if !f.current(token) { return []SettingsNotice{} }
	if before.len > 768 { return error(invalid_setting) }
	mut state := settings_files(after.files, after.folders, after) or {
		return f.broken(f.watch)
	}
	mut verify := false
	for path, stamp in state.stamps {
		seen := path in f.paths.stamps
		old := before[path] or { SettingsStamp{} }
		changed := seen && old != stamp
		if changed { state.previous[path] = true }
		if contracts.settings_verify(seen, true, changed, path in f.paths.previous) {
			verify = true
		}
	}
	state.event_ms = f.paths.event_ms
	state.retrace = f.paths.retrace
	// The host may revoke one follower during the scan. Discard the
	// whole observation in that case, even if the watch stays alive.
	if !f.current(token) { return []SettingsNotice{} }
	notices := f.complete_current(token, values)!
	f.paths = state
	if verify { f.dirty = true }
	return notices
}

// Ignore unrelated entries before scheduling a timer or taking a stamp.
// Empty name denotes a change whose entry the platform did not identify.
pub fn (mut f SettingsFollowers) file_event(watch i64, path string, event string, name string,
	now i64) bool {
	if now < 0 || watch == 0 || f.watch != watch || now < f.paths.event_ms { return false }
	if event == 'file' {
		if path !in f.paths.files { return false }
		f.paths.files.delete(path)
	} else {
		if path !in f.paths.parents { return false }
		if event == 'gone' {
			f.paths.parents.delete(path)
			f.paths.retrace = true
		} else if event != 'change' || (name != '' && '' !in f.paths.parents[path] && name !in f.paths.parents[path]) {
			return false
		}
	}
	f.paths.event_ms = now
	return true
}

pub fn (f &SettingsFollowers) settle_due(watch i64, now i64) bool {
	return watch > 0 && f.watch == watch && contracts.settings_due(f.paths.event_ms, now, false)
}

// Call after the quiet period, once the outstanding read has settled.
// A compare refreshes watches for a changed target or a new parent even
// when the setting itself did not change.
pub fn (mut f SettingsFollowers) settle(watch i64, now i64, scan SettingsScan) []SettingsNotice {
	f.recheck()
	if !f.settle_due(watch, now) || f.pending != 0 { return []SettingsNotice{} }
	mut state := settings_files(f.paths.sources, f.paths.dirs, scan) or {
		return f.broken(watch)
	}
	if f.paths.retrace || f.paths.stamps != state.stamps { f.dirty = true }
	state.previous = f.paths.previous.clone()
	f.paths = state
	return []SettingsNotice{}
}
