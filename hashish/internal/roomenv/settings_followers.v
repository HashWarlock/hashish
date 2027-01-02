module roomenv

import encoding.utf8
import rand
import hashish.internal.contracts

// Local, single-owner server API. The host binds one product and machine
// lease to allow. The callback also checks the live plugin and name grant.
// No values travel with queued notices, diagnostics or watch plans.
@[noinit]
pub struct SettingsFollowers {
	allow fn (string, string) bool @[required]
	scope string
mut:
	next_id    i64
	entries    map[string]SettingsEntry
	known      map[string]SettingValue
	names      []string
	watch      i64
	pending    i64
	dirty      bool
	installed  bool
	retried    bool
	unread     bool
	stopped    bool
	closed     bool
	version    i64
	paths      SettingsFiles
}

struct SettingsEntry {
	serial i64
	membership i64
	names  []string
}

struct SettingValue {
	version i64
	present bool
	text    string
}

pub struct SettingsNotice {
pub:
	follower  string
	scope     string
	membership i64
	serial    i64
	kind      string
	name      string
	version   i64
	uncovered []string
}

pub struct SettingResult {
pub:
	present bool
	text    string
}

pub struct SettingsRequest {
pub:
	watch i64
	token i64
	names []string
}

pub fn (_ SettingsFollowers) str() string { return '[private settings subscriptions]' }
pub fn (_ SettingResult) str() string { return '[private setting]' }

// Bind the broker's per-plugin and per-name decision to the selected
// machine, account, room and grant generation. No exec capability needed.
pub fn (e Environment) settings() &SettingsFollowers {
	return settings_followers(fn [e] (id string, name string) bool {
		if e.selection.cancelled() { return false }
		request := Request{...e.selection.request('settings', '.'), target: id, args: [name]}
		return e.admitted(request)
	})
}

pub fn settings_followers(allow fn (string, string) bool) &SettingsFollowers {
	// Each owner's locally increasing callbacks start in a distinct
	// random range. A callback ID never substitutes for a grant.
	return &SettingsFollowers{allow: allow, scope: rand.uuid_v4(), next_id: rand.int63() >> 1}
}

fn (mut f SettingsFollowers) issue() i64 {
	f.next_id++
	return f.next_id
}

fn (f &SettingsFollowers) status(id string) SettingsNotice {
	entry := f.entries[id]
	return SettingsNotice{
		follower: id
		scope: f.scope
		membership: entry.membership
		serial: entry.serial
		kind: 'status'
		version: f.version
		uncovered: if f.unread || f.stopped { entry.names.clone() } else { []string{} }
	}
}

fn (f &SettingsFollowers) all_status() []SettingsNotice {
	mut result := []SettingsNotice{}
	for id, _ in f.entries { result << f.status(id) }
	return result
}

fn (f &SettingsFollowers) notice(id string, name string) SettingsNotice {
	return SettingsNotice{follower: id, scope: f.scope, membership: f.entries[id].membership,
		serial: f.entries[id].serial, kind: 'changed',
		name: name, version: f.known[name].version}
}

// A revocation drops the subscription. Restoring the grant alone never
// revives the entry. The host must explicitly resubscribe.
pub fn (mut f SettingsFollowers) recheck() {
	mut changed := false
	for id, entry in f.entries {
		for name in entry.names {
			if !f.allow(id, name) {
				f.entries.delete(id)
				changed = true
				break
			}
		}
	}
	if changed { f.reconcile() }
}

fn (mut f SettingsFollowers) reset_watch() {
	f.pending = 0
	f.watch = 0
	f.paths = SettingsFiles{}
	f.installed = false
	f.retried = false
	f.dirty = false
	f.known.clear()
}

fn (mut f SettingsFollowers) reconcile() {
	mut wanted := map[string]bool{}
	for _, entry in f.entries {
		for name in entry.names { wanted[name] = true }
	}
	for name, _ in f.known {
		if name !in wanted { f.known.delete(name) }
	}
	names := wanted.keys()
	if names.any(it !in f.names) { f.dirty = true }
	if f.names != names && f.pending != 0 {
		// The answer would belong to an older union of permissions.
		f.pending = 0
		f.dirty = true
	}
	f.names = names
	if names.len == 0 {
		f.reset_watch()
		f.unread = false
		return
	}
	if f.stopped || f.closed { return }
	if f.watch == 0 { f.watch = f.issue() }
	for name in names {
		if name !in f.known && !f.unread && f.pending == 0 { f.dirty = true }
	}
}

fn (mut f SettingsFollowers) approved(id string, requested []string) ![]string {
	if f.closed || id.len !in 1 .. 129 || !id.bytes().all(it.is_alnum() || it in [`-`, `_`, `.`])
		|| requested.len > 256 { return error(invalid_setting) }
	mut all_names := map[string]bool{}
	for key, entry in f.entries {
		if key == id { continue }
		for name in entry.names { all_names[name] = true }
	}
	mut names := map[string]bool{}
	for name in requested {
		if !setting_name(name) || name[0].is_digit() || !f.allow(id, name) {
			return error(invalid_setting)
		}
		all_names[name] = true
		names[name] = true
	}
	if all_names.len > 256 || (id !in f.entries && f.entries.len >= 128) {
		return error(invalid_setting)
	}
	return names.keys()
}

// Replace a registry entry atomically, preserving the shared watch when
// the replacement follows the same names. Use the returned serial on edits.
pub fn (mut f SettingsFollowers) register(id string, requested []string) !(i64, []SettingsNotice) {
	f.recheck()
	names := f.approved(id, requested)!
	serial := f.issue()
	if id in f.entries && f.pending != 0 {
		f.pending = 0
		f.dirty = true
	}
	f.entries[id] = SettingsEntry{serial, serial, names}
	f.reconcile()
	mut notices := [f.status(id)]
	notices << f.replay(id, [])
	return serial, notices
}

fn (f &SettingsFollowers) replay(id string, previous []string) []SettingsNotice {
	mut notices := []SettingsNotice{}
	for name in f.entries[id].names {
		if name in previous { continue }
		if f.stopped || f.unread { return [f.status(id)] }
		if name in f.known { notices << f.notice(id, name) }
	}
	return notices
}

pub fn (mut f SettingsFollowers) follow(id string, serial i64, requested []string) ![]SettingsNotice {
	f.recheck()
	entry := f.entries[id] or { return error(invalid_setting) }
	if serial != entry.serial { return error(invalid_setting) }
	names := f.approved(id, requested)!
	if names == entry.names { return []SettingsNotice{} }
	membership := f.issue()
	f.entries[id] = SettingsEntry{serial, membership, names}
	f.reconcile()
	return f.replay(id, entry.names)
}

pub fn (mut f SettingsFollowers) remove(id string, serial i64) {
	entry := f.entries[id] or { return }
	if entry.serial != serial { return }
	f.entries.delete(id)
	f.reconcile()
}

// A nonzero watch identifies one live helper. A nonzero token asks the
// host to read the listed nonsecret names exactly once. Pending work is
// coalesced until complete or cancelled.
pub fn (mut f SettingsFollowers) request() SettingsRequest {
	f.recheck()
	if f.watch == 0 || !f.dirty || f.pending != 0 {
		return SettingsRequest{watch: f.watch}
	}
	f.pending = f.issue()
	f.dirty = false
	return SettingsRequest{f.watch, f.pending, f.names.clone()}
}

pub fn (mut f SettingsFollowers) changed(watch i64) {
	if watch != 0 && f.watch == watch && f.installed { f.dirty = true }
}

fn (mut f SettingsFollowers) current(token i64) bool {
	f.recheck()
	return contracts.settings_accept(f.watch > 0, f.pending, token, !f.closed && !f.stopped)
}

pub fn (mut f SettingsFollowers) complete(token i64, values map[string]string) ![]SettingsNotice {
	if !f.current(token) { return []SettingsNotice{} }
	return f.complete_current(token, values)!
}

fn (mut f SettingsFollowers) complete_current(token i64, values map[string]string) ![]SettingsNotice {
	if values.len > f.names.len { return error(invalid_setting) }
	for name, value in values {
		if name !in f.names || value.len > 32768 || value.contains_u8(0) || !utf8.validate_str(value) {
			return error(invalid_setting)
		}
	}
	f.pending = 0
	f.installed = true
	mut result := []SettingsNotice{}
	for name in f.names {
		value := SettingValue{token, name in values, values[name]}
		if old := f.known[name] {
			if old.present == value.present && old.text == value.text { continue }
		}
		f.known[name] = value
		for id, entry in f.entries {
			if name in entry.names { result << f.notice(id, name) }
		}
	}
	if f.unread {
		f.unread = false
		f.version = f.issue()
		result << f.all_status()
	}
	return result
}

fn (mut f SettingsFollowers) failure(skipped bool, reading bool) []SettingsNotice {
	step := contracts.settings_failure(f.watch != 0, skipped, f.installed, reading, f.retried, f.unread)
	f.pending = 0
	if step == 0 { return []SettingsNotice{} }
	if step == 1 {
		f.retried = true
		f.paths = SettingsFiles{}
		f.installed = false
		f.watch = f.issue()
		f.dirty = true
		return []SettingsNotice{}
	}
	if step == -1 {
		f.reset_watch()
		f.stopped = true
	} else {
		f.unread = true
		f.known.clear()
	}
	f.version = f.issue()
	return f.all_status()
}

pub fn (mut f SettingsFollowers) failed(token i64, skipped bool) []SettingsNotice {
	if !f.current(token) { return []SettingsNotice{} }
	return f.failure(skipped, true)
}

pub fn (mut f SettingsFollowers) broken(watch i64) []SettingsNotice {
	f.recheck()
	if watch == 0 || watch != f.watch { return []SettingsNotice{} }
	return f.failure(false, false)
}

// Revalidate at delivery, including queued changes after a reload or a
// failed read. A missing key is distinct from a present empty value.
pub fn (mut f SettingsFollowers) resolve(n SettingsNotice) !SettingResult {
	entry := f.entries[n.follower] or { return error(invalid_setting) }
	if n.kind != 'changed' || n.scope != f.scope || n.membership != entry.membership
		|| n.serial != entry.serial || n.name !in entry.names {
		return error(invalid_setting)
	}
	allowed := f.allow(n.follower, n.name)
	if !allowed {
		f.remove(n.follower, entry.serial)
		return error(invalid_setting)
	}
	value := f.known[n.name] or { return error(invalid_setting) }
	if !contracts.settings_deliver(entry.serial, n.serial, n.name in entry.names, allowed,
		value.version == n.version, f.stopped || f.unread || f.closed) {
		return error(invalid_setting)
	}
	return SettingResult{value.present, value.text}
}

pub fn (mut f SettingsFollowers) status_current(n SettingsNotice) bool {
	f.recheck()
	entry := f.entries[n.follower] or { return false }
	return n.kind == 'status' && n.scope == f.scope && n.membership == entry.membership
		&& entry.serial == n.serial && f.version == n.version
		&& n.uncovered == f.status(n.follower).uncovered
}

// The shell plugin restarted. Keep live registry entries and use a new
// watch identity, invalidating all previous reads and helper callbacks.
pub fn (mut f SettingsFollowers) reload() []SettingsNotice {
	if f.closed { return []SettingsNotice{} }
	f.recheck()
	f.reset_watch()
	f.stopped = false
	f.unread = false
	f.version = f.issue()
	f.reconcile()
	return f.all_status()
}

pub fn (mut f SettingsFollowers) close() {
	f.closed = true
	f.reset_watch()
	f.names = []
	f.entries.clear()
}
