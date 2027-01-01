module roomenv

import hashish.internal.contracts
import hashish.internal.nativefs

// Monitoring keys is a separate capability from following an approved
// setting. The host supplies a reader confined to the exact requested names.
pub fn (e Environment) watch_registry_settings(read fn ([]string) !LoginRead) &SettingsMonitor {
	mut m := e.watch_settings(read)
	m.registry = true
	return m
}

fn (mut m SettingsMonitor) registry_coverage(first bool, changed bool) !int {
	user := m.env.selection.request('watch_registry', 'user')
	system := m.env.selection.request('watch_registry', 'system')
	live := !m.env.selection.cancelled() && m.f.watch > 0 && !m.f.closed
	step := contracts.settings_registry_signal(live && m.env.admitted(user),
		live && m.env.admitted(system), m.handles.len, first, changed, live)
	if step < 0 || !live { return error(invalid_setting) }
	return step
}

fn (mut m SettingsMonitor) start_keys(watch i64) ! {
	if m.bound != 0 { return }
	m.checks = [m.env.selection.request('watch_registry', 'user'),
		m.env.selection.request('watch_registry', 'system')]
	// Check both grants before opening either handle.
	for check in m.checks { m.env.require_access(check)! }
	m.handles['user'] = nativefs.notify_registry(true)!
	m.handles['system'] = nativefs.notify_registry(false)!
	if m.registry_coverage(true, false)! != 1 { return error(invalid_setting) }
	m.bound = watch
}

fn (mut m SettingsMonitor) registry_changed() ! {
	mut changed := false
	for _, mut item in m.handles {
		// Re-arm before the next host read. Multiple changes in one
		// wakeup require only one fresh snapshot of the selected values.
		if item.take()!.unknown { changed = true }
	}
	if m.registry_coverage(false, changed)! == 1 { m.f.changed(m.bound) }
}
