module roomenv

import hashish.internal.contracts
import hashish.internal.nativefs
import os
import time

// Internal addresses begin with '/'. They denote the selected root, never
// an OS root. Authorization always uses the original relative spelling.
fn local_name(path string) string {
	return if path == '/' { '.' } else { path[1..] }
}

fn (e Environment) setting_address(path string) !string {
	if os.is_abs_path(path) || path == '.' || !settings_path('/' + path) {
		return error(invalid_setting)
	}
	parts := path_parts(e.directory, path)!
	if parts.len == 0 || parts.len > 64 { return error(invalid_setting) }
	return '/' + path
}

fn (mut m SettingsMonitor) require_source(action string, path string) ! {
	req := m.env.selection.request(action, local_name(path))
	m.checks << req
	m.env.require_access(req)!
}

fn (mut m SettingsMonitor) locate(path string) !nativefs.Located {
	m.require_source('watch', path)!
	parts := path_parts(m.env.directory, local_name(path))!
	return nativefs.locate_under(m.env.directory, parts) or { return error(invalid_setting) }
}

// The source and target of a final symlink each need a watch grant.
// Never let an intermediate link or an unapproved target expand the root.
fn (mut m SettingsMonitor) trace_file(path string) !string {
	item := m.locate(path)!
	if item.kind != 'link' { return path }
	if item.count != local_name(path).split('/').len - 1 { return error(invalid_setting) }
	m.require_source('resolve', path)!
	parent := local_name(settings_parent(path))
	target := if os.is_abs_path(item.link) { item.link } else { os.join_path(parent, item.link) }
	resolved := os.norm_path(target)
	parts := path_parts(m.env.directory, resolved)!
	address := m.env.setting_address(parts.join('/'))!
	where := m.locate(address)!
	if where.kind !in ['file', 'missing'] { return error(invalid_setting) }
	return address
}

fn (mut m SettingsMonitor) add_parent(path string, mut missing []string, mut seen map[string]bool) ! {
	mut current := path
	for _ in 0 .. 65 {
		if current in seen { return }
		seen[current] = true
		item := m.locate(current)!
		if item.kind == 'folder' { return }
		if current == '/' || item.kind != 'missing' || missing.len >= 512 { return error(invalid_setting) }
		missing << current
		current = settings_parent(current)
	}
	return error(invalid_setting)
}

fn (mut m SettingsMonitor) drop(path string) {
	mut handle := m.handles[path] or { return }
	handle.close()
	m.handles.delete(path)
}

// A directory replacement need not send an event to its old files.
// Probe the authorized path through the same no-follow walk as a read.
// A zero-byte prefix obtains the identity without reading preferences.
fn (mut m SettingsMonitor) same_file(path string, held nativefs.LocalIdentity) !bool {
	m.require_source('watch', path)!
	m.require_source('read', path)!
	parts := path_parts(m.env.directory, local_name(path))!
	current := nativefs.prefix_under(m.env.directory, parts, 0)!.file
	return contracts.settings_same_object(held.device, held.inode, current.device, current.inode)
}

fn (mut m SettingsMonitor) install(wanted map[string]bool) ! {
	if wanted.len > 64 { return error(invalid_setting) }
	for path in m.handles.keys() {
		if path !in wanted { m.drop(path) }
	}
	for path, file in wanted {
		if prior := m.handles[path] {
			if prior.file && file && m.same_file(path, prior.identity)! { continue }
			if !prior.file && !file {
				// A parent may signal replacement before its child queue
				// wakes. Never keep watching the old directory in that case.
				m.require_source('watch', path)!
				current := nativefs.environment_directory(os.join_path(m.env.directory, local_name(path)))!
				if prior.identity == current { continue }
			}
		}
		m.drop(path)
		m.require_source('watch', path)!
		if file { m.require_source('read', path)! }
		parts := path_parts(m.env.directory, local_name(path))!
		m.handles[path] = nativefs.notify_under(m.env.directory, parts, file)!
	}
}

fn (mut m SettingsMonitor) previous_stamps() !map[string]SettingsStamp {
	mut before := map[string]SettingsStamp{}
	for path, _ in m.f.paths.stamps {
		name := local_name(path)
		m.env.require_access(m.env.selection.request('watch', name))!
		item := nativefs.locate_under(m.env.directory, path_parts(m.env.directory, name)!)!
		before[path] = if item.kind == 'link' { SettingsStamp{} } else { m.env.settings_stamp(name)! }
	}
	return before
}

// A directory stamp captures names only. Include each immediate Fish
// snippet as a separate file so that edits under an existing name are
// visible. Trace a final symlink using the same checks as an explicit file.
fn (mut m SettingsMonitor) add_snippets(files []string, folders []string) ![]string {
	mut paths := files.clone()
	for folder in folders {
		path := m.env.setting_address(folder)!
		item := m.locate(path)!
		if item.kind == 'missing' { continue }
		if item.kind != 'folder' { return error(invalid_setting) }
		m.require_source('list', path)!
		stamp := m.env.settings_stamp(folder)!
		if stamp.kind != 'folder' { return error(invalid_setting) }
		for entry in stamp.entries {
			if !entry.ends_with('.fish') { continue }
			source := folder + '/' + entry
			if source in paths { continue }
			child := m.locate(m.env.setting_address(source)!)!
			if child.kind !in ['file', 'link'] { continue }
			if paths.len >= 256 { return error(invalid_setting) }
			paths << source
		}
	}
	return paths
}

// Install before taking snapshots. A write racing the initial read is
// either in the snapshot or queued on the new notification handle.
fn (mut m SettingsMonitor) arm(files []string, folders []string, discover bool) !SettingsScan {
	if files.len > 256 || folders.len > 256 { return error(invalid_setting) }
	m.checks = []
	mut entries := []string{}
	mut dirs := []string{}
	mut links := map[string]string{}
	mut seen := map[string]bool{}
	mut missing := []string{}
	sources := if discover { m.add_snippets(files, folders)! } else { files.clone() }
	for file in sources {
		path := m.env.setting_address(file)!
		entries << path
		target := m.trace_file(path)!
		m.add_parent(settings_parent(path), mut missing, mut seen)!
		if target != path {
			links[path] = target
			m.add_parent(settings_parent(target), mut missing, mut seen)!
		}
	}
	for folder in folders {
		path := m.env.setting_address(folder)!
		dirs << path
		m.add_parent(path, mut missing, mut seen)!
		m.add_parent(settings_parent(path), mut missing, mut seen)!
	}
	scan := SettingsScan{files: entries, folders: dirs, missing: missing, links: links,
		individual: os.user_os() == 'macos'}
	plan := settings_files(entries, dirs, scan)!
	mut wanted := map[string]bool{}
	for path, _ in plan.parents { wanted[path] = false }
	for path, _ in plan.files {
		if path !in links && m.locate(path)!.kind == 'file' { wanted[path] = true }
	}
	m.install(wanted)!
	mut stamps := map[string]SettingsStamp{}
	for path, _ in plan.stamps {
		if path in links {
			stamps[path] = SettingsStamp{}
			continue
		}
		// Retain the required operation for the retry even if the
		// initial stamp is denied. Avoid invoking the reader again
		// until both the watch and the content grant are live.
		kind := m.locate(path)!.kind
		if kind == 'file' { m.require_source('read', path)! }
		if kind == 'folder' { m.require_source('list', path)! }
		stamp := m.env.settings_stamp(local_name(path))!
		if kind != 'folder' && stamp.kind == 'folder' { m.require_source('list', path)! }
		if kind != 'file' && stamp.kind == 'file' { m.require_source('read', path)! }
		stamps[path] = stamp
	}
	m.bound = m.f.watch
	m.active = m.f.names.clone()
	return SettingsScan{...scan, stamps: stamps}
}

fn (mut m SettingsMonitor) signal(path string, now i64) ! {
	mut handle := m.handles[path] or { return }
	mut failed := false
	event := handle.take() or {
		failed = true
		nativefs.NativeChange{}
	}
	if !failed && !event.gone && !event.unknown && event.names.len == 0 { return }
	if handle.file {
		step := contracts.settings_file_event(m.f.watch == m.bound && m.bound > 0, m.authorized(),
			event.unknown || event.names.len > 0, event.gone, failed)
		if step == -1 { return error(invalid_setting) }
		if step == 0 { return }
		m.drop(path)
		m.f.file_event(m.bound, path, 'file', '', now)
		return
	}
	mut same := true
	if !event.gone {
		name := local_name(path)
		info := nativefs.locate_under(m.env.directory, path_parts(m.env.directory, name)!)!
		if info.kind == 'missing' {
			same = false
		} else {
			if info.kind != 'folder' { return error(invalid_setting) }
			same = nativefs.environment_directory(os.join_path(m.env.directory, name))! == handle.identity
		}
	}
	interests := m.f.paths.parents[path]
	known := !event.unknown && event.names.len > 0
	wanted := '' in interests || event.names.any(it in interests)
	step := contracts.settings_event(m.f.watch == m.bound && m.bound > 0, m.authorized(),
		event.gone, same, failed, known, wanted)
	match step {
		-1 { return error(invalid_setting) }
		2 {
			m.drop(path)
			m.f.file_event(m.bound, path, 'gone', '', now)
		}
		1 { m.f.file_event(m.bound, path, 'change', '', now) }
		else {}
	}
}

fn (mut m SettingsMonitor) receive(ms int) ! {
	budget := contracts.settings_wait(ms, m.f.paths.event_ms, m.clock.elapsed().milliseconds(),
		m.f.dirty || m.queued.len > 0)
	if budget < 0 { return error(invalid_setting) }
	before := m.bound
	names := m.f.names.clone()
	// A self-removal may have closed our last handle. Sleep once until
	// the retrace deadline instead of spinning in a caller's wait loop.
	if m.handles.len == 0 && budget > 0 {
		time.sleep(time.Duration(budget) * time.millisecond)
	}
	ready := m.handles.len > 0 && nativefs.wait_notifications(m.handles.values(), budget)!
	if !m.still_live(before, names) { return }
	if !m.authorized() { return error(invalid_setting) }
	if m.registry {
		if ready { m.registry_changed()! }
		return
	}
	now := m.clock.elapsed().milliseconds()
	if ready {
		for path in m.handles.keys() { m.signal(path, now)! }
	}
	if m.f.settle_due(before, now) {
		files := m.f.paths.sources.map(local_name(it))
		dirs := m.f.paths.dirs.map(local_name(it))
		scan := m.arm(files, dirs, false)!
		if !m.still_live(before, names) || !m.authorized() { return error(invalid_setting) }
		m.queued << m.f.settle(before, now, scan)
	}
}
