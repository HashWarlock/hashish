module roomenv

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.nativefs
import hashish.internal.roomfs
import os
import time

const lost = 'environment_lost'
const invalid = 'invalid'
const maximum = 16777216

// The trusted native host binds one machine and room. No program, PATH or
// credential is inherited from a room message or the parent environment.
pub struct Selection {
pub:
	principal string
	product   string
	room      string
	machine   string
	root      string
	folder    string = '.'
	programs  map[string]string
	shell     string
	variables map[string]string
	cancelled fn () bool = never_cancelled
}

fn never_cancelled() bool {
	return false
}

pub struct Request {
pub:
	principal string
	product   string
	room      string
	machine   string
	folder    string
	action    string
	path      string
	target    string
	program   string
	args      []string
	shell     bool
}

pub struct Grant {
pub:
	member     bool
	live       bool
	machine    bool
	work       bool
	approved   bool
	shell      bool
	generation i64
	expires_ms i64
	reloading  bool
}

@[noinit]
pub struct Environment {
	selection Selection
	directory string
	identity  nativefs.LocalIdentity
	check     fn (Request) Grant @[required]
	issued    i64
	initial   Grant
}

fn (s Selection) request(action string, path string) Request {
	return Request{
		principal: s.principal
		product:   s.product
		room:      s.room
		machine:   s.machine
		folder:    s.folder
		action:    action
		path:      path
	}
}

fn (g Grant) eligible(now i64) bool {
	return contracts.env_lease(g.member, g.live, g.machine, g.work, g.approved, g.generation, now, g.expires_ms)
}

pub fn select_machine(s Selection, authorize fn (Request) Grant) !Environment {
	if s.cancelled() { return error('aborted') }
	if !model.valid_digest(s.principal) || !roomfs.valid_product(s.product) || !roomfs.valid_room(s.room)
		|| !model.plan_id(s.machine) || !os.is_abs_path(s.root) || s.root.contains_u8(0)
		|| os.is_abs_path(s.folder) || s.programs.len > 256 {
		return error(lost)
	}
	grant := authorize(s.request('select', '.'))
	if grant.reloading { return error(lost) }
	now := time.now().unix_milli()
	if !grant.eligible(now) { return error(lost) }
	root := os.real_path(s.root)
	if root == '' || !os.is_dir(root) || os.is_link(s.root) { return error(lost) }
	dir := rooted(root, s.folder, false, false) or { return error(lost) }
	identity := nativefs.environment_directory(dir) or { return error(lost) }
	if identity.inode == 0 { return error(lost) }
	mut programs := map[string]string{}
	for id, exe in s.programs {
		if !model.plan_id(id) || !os.is_abs_path(exe) || exe.contains_u8(0) || !os.is_file(exe) {
			return error(lost)
		}
		programs[id] = exe
	}
	if s.shell != '' && s.shell !in programs { return error(lost) }
	return Environment{
		selection: Selection{ ...s, programs: programs, variables: s.variables.clone() }
		directory: dir
		identity:  identity
		check:     authorize
		issued:    now
		initial:   grant
	}
}

fn (e Environment) admitted(req Request) bool {
	return e.current(req, e.check(Request{ ...req, args: req.args.clone() }))
}

fn (e Environment) current(req Request, fresh Grant) bool {
	now := time.now().unix_milli()
	ok := !fresh.reloading && fresh.eligible(now) && (!req.shell || fresh.shell)
	if !ok { return false }
	actual := nativefs.environment_directory(e.directory) or { return false }
	return contracts.env_current(ok, e.identity == actual && os.real_path(e.directory) == e.directory,
		e.initial.generation, fresh.generation, e.issued, e.initial.expires_ms, now)
}

fn (e Environment) require_access(req Request) ! {
	if e.selection.cancelled() { return error('aborted') }
	if !e.admitted(req) { return error(lost) }
}

// The host waits for its local entry to change, or returns false on
// cancellation. Never substitute a local machine for an unknown plugin.
pub fn await_machine(s Selection, authorize fn (Request) Grant, wait fn () bool) !Environment {
	mut cancelled := false
	for {
		cancelled = cancelled || s.cancelled()
		grant := if cancelled { Grant{} } else { authorize(s.request('select', '.')) }
		step := contracts.env_lookup(s.machine == 'this-device', grant.reloading,
			grant.eligible(time.now().unix_milli()), cancelled)
		match step {
			-2 { return error('aborted') }
			-1 { return error(lost) }
			0 { cancelled = !wait() }
			else { return select_machine(s, authorize)! }
		}
	}
	return error(lost)
}

// The prompt describes the selected machine without disclosing its mount.
// Loss and denial deliberately give the same answer, even after a reload.
pub fn (e Environment) prompt() string {
	if e.selection.cancelled() || !e.admitted(e.selection.request('describe', '.')) {
		return 'No machine is available.'
	}
	return 'Tools run on ' + e.selection.machine + ' in ' + e.selection.folder + '.'
}

fn inside(root string, candidate string) bool {
	return candidate == root || candidate.starts_with(root.trim_right('/\\') + os.path_separator)
}

fn path_parts(root string, path string) ![]string {
	if path == '' || path.len > 4096 || !utf8.validate_str(path) || path.bytes().any(it < 32 || it == 127) {
		return error(invalid)
	}
	mut relative := path
	if os.is_abs_path(path) {
		if !inside(root, path) { return error(invalid) }
		relative = path[root.len..].trim_left('/\\')
		// Native absolute paths come back from directory handles. Relative
		// requests use one spelling on every OS so a backslash cannot
		// introduce a path component after the host approved the request.
		$if windows {
			relative = relative.replace('\\', '/')
		}
	}
	if relative in ['.', ''] { return []string{} }
	parts := relative.split('/')
	if parts.len > 128 { return error(invalid) }
	for part in parts {
		if part in ['', '.', '..'] || part.len > 255 || part.contains_any(':\\') || part.ends_with(' ') || part.ends_with('.') {
			return error(invalid)
		}
		$if windows {
			stem := part.all_before('.').to_lower_ascii()
			if stem in ['con', 'prn', 'aux', 'nul'] || (stem.len == 4 && stem[..3] in [
				'com',
				'lpt',
			] && stem[3].is_digit()) {
				return error(invalid)
			}
		}
	}
	return parts
}

// Check every component. Follow only local targets when requested. Missing
// parents are allowed for future watch targets and implicit mkdir on writes.
fn rooted(root string, path string, follow bool, missing bool) !string {
	parts := path_parts(root, path)!
	mut resolved := root
	for i, part in parts {
		candidate := os.join_path(resolved, part)
		link := os.is_link(candidate)
		if !link && !os.exists(candidate) {
			if !missing { return error('not_found') }
			resolved = candidate
			continue
		}
		target := if link { os.real_path(candidate) } else { candidate }
		if !contracts.env_path(target != '', inside(root, target), link, follow, !link || os.exists(target)) {
			return error(invalid)
		}
		if i + 1 < parts.len && !os.is_dir(target) { return error('not_directory') }
		resolved = target
	}
	return resolved
}

pub fn (e Environment) absolute(path string) !string {
	req := e.selection.request('resolve', path)
	e.require_access(req)!
	parts := path_parts(e.directory, path)!
	return os.join_path(e.directory, ...parts)
}

pub fn (e Environment) exists(path string) !bool {
	req := e.selection.request('exists', path)
	e.require_access(req)!
	full := rooted(e.directory, path, true, true)!
	found := os.exists(full)
	e.require_access(req)!
	return found
}
