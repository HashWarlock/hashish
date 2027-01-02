module roomenv

import hashish.internal.contracts
import hashish.internal.nativefs
import time

// The host drives one serial owner. The callback returns a complete
// observation for the requested names, with paths relative to the selected
// root in slash notation. Settings and handles never enter durable state.
@[noinit]
pub struct SettingsMonitor {
	env  Environment
	read fn ([]string) !LoginRead @[required]
	clock time.StopWatch
mut:
	f       &SettingsFollowers
	bound   i64
	active  []string
	registry bool
	fish bool
	handles map[string]&nativefs.Notification
	checks  []Request
	retry   []Request
	queued  []SettingsNotice
}

pub fn (_ SettingsMonitor) str() string { return '[private settings monitor]' }

pub fn (e Environment) watch_settings(read fn ([]string) !LoginRead) &SettingsMonitor {
	return &SettingsMonitor{env: e, f: e.settings(), clock: time.new_stopwatch(), read: read}
}

// Only use folders returned by the selected Fish profile. No shell is
// launched and no environment or home directory is read by this adapter.
pub fn (e Environment) watch_fish_settings(read fn ([]string) !LoginRead) &SettingsMonitor {
	mut monitor := e.watch_settings(read)
	monitor.fish = true
	return monitor
}

fn (mut m SettingsMonitor) release() {
	for _, mut handle in m.handles { handle.close() }
	m.handles.clear()
	m.checks = []
	m.bound = 0
	m.active = []
}

pub fn (mut m SettingsMonitor) close() {
	m.release()
	m.f.close()
	m.queued = []
	m.retry = []
}

pub fn (mut m SettingsMonitor) reload() {
	m.release()
	m.retry = []
	m.queued = m.f.reload()
}

fn (mut m SettingsMonitor) sync() {
	m.f.recheck()
	if m.bound != m.f.watch { m.release() }
	if m.f.watch == 0 { m.retry = [] }
	// A host can select different source paths for each setting. Once
	// the union shrinks, discard the old handles, stamps and values
	// before asking for the smaller set. A shared name stays subscribed.
	if m.bound != 0 && m.active.any(it !in m.f.names) {
		m.release()
		m.f.reset_watch()
		m.f.reconcile()
	}
}

fn (mut m SettingsMonitor) authorized() bool {
	m.sync()
	if m.bound == 0 { return false }
	for req in m.checks {
		m.env.require_access(req) or { return false }
	}
	return true
}

// A lost source grant withdraws previous values before a retry. A late
// notice must remain unusable even if the host later restores the grant.
fn (mut m SettingsMonitor) invalidate() {
	if m.checks.len > 0 { m.retry = m.checks.clone() }
	m.release()
	if m.f.watch == 0 { return }
	m.f.known.clear()
	if !m.f.unread {
		m.f.unread = true
		m.f.version = m.f.issue()
		m.queued << m.f.all_status()
	}
	m.queued << m.f.broken(m.f.watch)
}

fn (mut m SettingsMonitor) guard() {
	m.sync()
	if m.bound != 0 && !m.authorized() { m.invalidate() }
}

pub fn (mut m SettingsMonitor) register(id string, names []string) !i64 {
	m.guard()
	serial, notices := m.f.register(id, names)!
	m.queued << notices
	m.sync()
	return serial
}

pub fn (mut m SettingsMonitor) follow(id string, serial i64, names []string) ! {
	m.guard()
	m.queued << m.f.follow(id, serial, names)!
	m.sync()
}

pub fn (mut m SettingsMonitor) remove(id string, serial i64) {
	m.f.remove(id, serial)
	m.sync()
}

pub fn (mut m SettingsMonitor) resolve(n SettingsNotice) !SettingResult {
	m.guard()
	if m.bound == 0 { return error(invalid_setting) }
	return m.f.resolve(n)!
}

pub fn (mut m SettingsMonitor) status_current(n SettingsNotice) bool {
	m.guard()
	return m.f.status_current(n)
}

fn (mut m SettingsMonitor) drain() []SettingsNotice {
	result := m.queued.clone()
	m.queued = []
	return result
}

fn (mut m SettingsMonitor) still_live(watch i64, names []string) bool {
	m.sync()
	return contracts.settings_binding(watch, m.f.watch, names == m.f.names,
		!m.env.selection.cancelled(), m.f.closed)
}

fn (mut m SettingsMonitor) observe(req SettingsRequest) ! {
	// Do not invoke a second host read on a revoked set of source paths.
	for check in m.retry { m.env.require_access(check)! }
	m.retry = []
	if m.registry {
		m.start_keys(req.watch)!
		m.active = req.names.clone()
	}
	before := m.previous_stamps()!
	if !m.still_live(req.watch, req.names) || !m.f.current(req.token) { return }
	read := m.read(req.names.clone()) or {
		if m.handles.len == 0 { m.f.installed = false }
		m.queued << m.f.failed(req.token, false)
		m.sync()
		return
	}
	if !m.still_live(req.watch, req.names) || !m.f.current(req.token) { return }
	if read.kind == 'skipped' {
		m.queued << m.f.failed(req.token, true)
		m.sync()
		return
	}
	if m.registry {
		if read.kind != 'registry' || read.files.len != 0 || read.folders.len != 0
			|| !m.authorized() { return error(invalid_setting) }
		m.queued << m.f.complete(req.token, read.values)!
		return
	}
	if read.kind != 'shell' { return error(invalid_setting) }
	scan := m.arm(read.files, read.folders, m.fish)!
	if !m.still_live(req.watch, req.names) || !m.authorized() || !m.f.current(req.token) {
		return error(invalid_setting)
	}
	m.queued << m.f.complete_files(req.token, read.values, before, scan)!
	m.sync()
}

// A call performs at most one read. The next call verifies a new file
// or services a retry without sleeping. The host can integrate wait(0)
// in an existing event loop or sleep on the OS handles for up to 1 s.
pub fn (mut m SettingsMonitor) wait(ms int) ![]SettingsNotice {
	if ms !in 0 .. 1001 { return error(invalid_setting) }
	m.guard()
	if m.f.watch == 0 || m.f.closed { return m.drain() }
	if m.bound != 0 {
		m.receive(ms) or {
			m.invalidate()
			return m.drain()
		}
	}
	req := m.f.request()
	if req.token != 0 {
		m.observe(req) or { m.invalidate() }
	}
	m.guard()
	return m.drain()
}
