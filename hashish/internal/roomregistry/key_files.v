module roomregistry

// Pi plugins/commands/pi-keys-server.ts and config/publisher.ts
// (MIT, docs/vroom/PI-LICENSE). Only the trusted host supplies roots.
// A server keeps one reader across edits, for all its signed-in people.
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.nativefs
import json2
import os
import sync
import time

const keys_main = 'keybindings.json'
const keys_dir = 'keybindings.d'
const keys_reporter = 'pi.commands.keys'

pub struct KeyGrant {
pub:
	grant  Grant
	person bool
	owner  bool
}

pub struct KeyDefaults {
pub:
	generation i64
	admin      KeyEntries
	pi         KeyEntries
}

pub struct KeyReport {
pub:
	generation i64
	layers     json2.Any = json2.null
	file       json2.Any = json2.null
}

struct KeySource {
	path string
	read bool
	body string
}

struct KeyLayer {
	seen       []KeySource
	good       map[string]map[string]json2.Any
	published  bool
	entries    KeyEntries
	skipped    map[string]string
	diagnostic string
}

struct KeyRoot {
	path string
	id   nativefs.LocalIdentity
}

@[heap]
struct KeyState {
	admin_root KeyRoot
	pi_root    KeyRoot
	authorize  fn (string) KeyGrant @[required]
	gate       &sync.Mutex = sync.new_mutex()
mut:
	generation i64
	closed     bool
	admin      KeyLayer
	pi         KeyLayer
}

@[noinit]
pub struct KeyFiles {
	state &KeyState @[skip]
}

pub fn (_ KeyFiles) str() string { return '[private Vroom key settings]' }

fn pin_key_root(root string) !KeyRoot {
	if root == '' { return KeyRoot{} }
	if !os.is_abs_path(root) || root.contains_u8(0) || !utf8.validate_str(root)
		|| os.is_link(root) { return error(refused) }
	id := nativefs.environment_directory(root) or { return error(refused) }
	return KeyRoot{root, id}
}

pub fn new_key_files(admin string, pi string, authorize fn (string) KeyGrant) !KeyFiles {
	if pi == '' { return error(refused) }
	return KeyFiles{&KeyState{admin_root: pin_key_root(admin)!, pi_root: pin_key_root(pi)!, authorize: authorize}}
}

pub fn (f KeyFiles) close() {
	mut state := f.state
	state.gate.lock()
	defer { state.gate.unlock() }
	state.closed = true
	state.admin = KeyLayer{}
	state.pi = KeyLayer{}
}

fn (root KeyRoot) current() bool {
	id := nativefs.environment_directory(root.path) or { return false }
	return id == root.id
}

fn (root KeyRoot) sources(policy bool) []KeySource {
	if root.path == '' { return []KeySource{} }
	if !root.current() { return [KeySource{path: root.path}] }
	result := key_sources(root.path, policy)
	if !root.current() { return [KeySource{path: root.path}] }
	return result
}

// Only a confirmed missing path forgets a source. A failed probe still
// needs a bounded no-follow open so it can be reported as unreadable.
fn key_missing(root string, name string) bool {
	location := nativefs.locate_under(root, [name]) or { return false }
	return location.kind == 'missing'
}

fn key_sources(root string, policy bool) []KeySource {
	mut sources := []KeySource{}
	mut left := key_file_limit
	if !key_missing(root, keys_main) {
		path := os.join_path(root, keys_main)
		if snap := nativefs.snapshot_under(root, [keys_main], left, none) {
			left -= snap.data.len
			sources << KeySource{path, true, snap.data.bytestr()}
		} else {
			sources << KeySource{path: path}
		}
	}
	if !policy || key_missing(root, keys_dir) { return sources }
	folder := os.join_path(root, keys_dir)
	files := nativefs.regular_sizes_under(root, [keys_dir], fn (name string) bool {
		return name.ends_with('.json') && !name.starts_with('.')
	}, 128) or {
		sources << KeySource{path: folder}
		return sources
	}
	for name in model.sorted_keys(files.keys()) {
		if !utf8.validate_str(name) || name.contains_any('/\\:\r\n') {
			sources << KeySource{path: folder}
			return sources
		}
		path := os.join_path(folder, name)
		snap := nativefs.snapshot_under(root, [keys_dir, name], left, none) or {
			sources << KeySource{path: path}
			continue
		}
		left -= snap.data.len
		sources << KeySource{path, true, snap.data.bytestr()}
	}
	return sources
}

fn merge_keys(earlier map[string]json2.Any, later map[string]json2.Any) map[string]json2.Any {
	mut merged := earlier.clone()
	for name, value in later {
		old := model.field(earlier, name)
		if old is map[string]json2.Any && value is map[string]json2.Any {
			merged[name] = merge_keys(old.as_map(), value.as_map())
		} else {
			merged[name] = value
		}
	}
	return merged
}

// A settled deletion forgets that source even when other sources stay.
// An unlistable drop-in folder gives no evidence of deletion inside it.
fn (previous KeyLayer) refresh(root string, layer string, seen []KeySource) KeyLayer {
	mut report := new_key_diagnostics(root, layer)
	mut good := map[string]map[string]json2.Any{}
	mut merged := map[string]json2.Any{}
	mut incomplete := false
	for src in seen {
		mut valid := src.read
		next := if src.read {
			key_object(src.body, true) or {
				valid = false
				map[string]json2.Any{}
			}
		} else { map[string]json2.Any{} }
		action := contracts.shortcut_source(src.read, valid, src.path in previous.good)
		report.source(src, action, previous.published)
		if action == 0 {
			incomplete = true
			if src.path == root || src.path == os.join_path(root, keys_dir) {
				for path, data in previous.good {
					if src.path == root || os.dir(path) == src.path { good[path] = data }
				}
			}
			continue
		}
		row := if action == 1 { next } else { previous.good[src.path] }
		good[src.path] = row
		merged = merge_keys(merged, row)
	}
	action := contracts.shortcut_layer(seen.len > 0, incomplete, previous.published)
	mut entries := KeyEntries{}
	mut skipped := map[string]string{}
	if action == 1 {
		entries, skipped = file_entries(merged)
		report.display(merged)
	} else if action == 3 {
		entries = previous.entries
		skipped = previous.skipped.clone()
	}
	return KeyLayer{
		seen: seen
		good: good
		published: action in [1, 3]
		entries: entries
		skipped: skipped
		diagnostic: report.finish(action, skipped)
	}
}

struct KeySnapshot {
	generation i64
	admin      KeyLayer
	pi         KeyLayer
}

// Keep a generation atomic across both directories. Do not publish
// a transient absence or a mixture of sources from a concurrent save.
fn (mut s KeyState) settle() !KeySnapshot {
	s.gate.lock()
	defer { s.gate.unlock() }
	if s.closed { return error(refused) }
	for _ in 0 .. 3 {
		admin := s.admin_root.sources(true)
		pi := s.pi_root.sources(false)
		a_changed := s.generation == 0 || s.admin.seen != admin
		p_changed := s.generation == 0 || s.pi.seen != pi
		if a_changed || p_changed {
			if admin != s.admin_root.sources(true) || pi != s.pi_root.sources(false) { continue }
			if a_changed { s.admin = s.admin.refresh(s.admin_root.path, 'admin', admin) }
			if p_changed { s.pi = s.pi.refresh(s.pi_root.path, 'pi', pi) }
			s.generation++
		}
		return KeySnapshot{s.generation, s.admin, s.pi}
	}
	return error(refused)
}

fn (q KeyGrant) permits(first KeyGrant, started i64, diagnostics bool) bool {
	g := q.grant
	current := contracts.facet_grant(g.member, g.active, g.approved, started, time.now().unix_milli(),
		first.grant.generation, g.generation, first.grant.expires_ms, g.expires_ms)
	return contracts.shortcut_access(current, q.person, diagnostics, q.owner)
}

fn (f KeyFiles) snapshot(person string, diagnostics bool) !KeySnapshot {
	if !model.valid_principal(person) { return error(refused) }
	mut s := f.state
	started := time.now().unix_milli()
	first := s.authorize(person)
	if !first.permits(first, started, diagnostics) { return error(refused) }
	now := s.settle()!
	last := s.authorize(person)
	if !last.permits(first, started, diagnostics) { return error(refused) }
	s.gate.lock()
	defer { s.gate.unlock() }
	if s.closed || now.generation != s.generation { return error(refused) }
	return now
}

pub fn (f KeyFiles) read(person string) !KeyDefaults {
	now := f.snapshot(person, false)!
	return KeyDefaults{now.generation, now.admin.entries, now.pi.entries}
}

pub fn (f KeyFiles) inspect(person string) !KeyReport {
	now := f.snapshot(person, true)!
	return now.report()!
}

// A held client can wait on its last generation without owning a
// directory watch. Revalidate membership on each poll, including timeout.
pub fn (f KeyFiles) wait(person string, after i64, timeout_ms int) !KeyDefaults {
	if after < 0 || timeout_ms < 0 || timeout_ms > 30_000 { return error(refused) }
	timer := time.new_stopwatch()
	for {
		now := f.read(person)!
		left := i64(timeout_ms) - timer.elapsed().milliseconds()
		if now.generation != after || left <= 0 { return now }
		time.sleep(time.Duration(if left < 25 { left } else { i64(25) }) * time.millisecond)
	}
	return error(refused)
}
