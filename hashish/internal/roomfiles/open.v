module roomfiles

import encoding.utf8
import hashish.internal.contracts

// An address and a search hint for the composer's workspace. Neither
// grants access. A reader must still acquire the named path on the host.
pub struct FileMentionScope {
pub:
	workspace string
	machine   string
	folder    string
}

pub struct FileDestination {
pub:
	pane     string
	pending  bool
	key      string
	segments []string
	scope    ?FileMentionScope
}

fn mention_machine(id string) bool {
	return machine_key(id) && !id.contains_any('?#%') && !id.runes().any(mention_space(it))
		&& !id.bytes().any(it <= 32) && clean(id)
}

pub fn (spot FileSpot) mention_subject() bool {
	return spot.conversation == '' && mention_machine(spot.machine) && placed_path(spot.path)
		&& clean(spot.path)
}

// Check the stored spelling before parsing it into route segments. For
// example, normalizing a stored ../ before validation would change a click.
pub fn (spot FileSpot) open_mention(label string, workspace string) !FileDestination {
	is_folder := label.ends_with('/')
	subject := spot.mention_subject()
	segments := if subject { spot.segments(is_folder)! } else { []string{} }
	same := subject && parse_spot(segments, is_folder)! == spot
	mode := contracts.file_open_mode(subject, same, is_folder)
	if mode == 0 { return error(unavailable) }
	mut scope := ?FileMentionScope(none)
	if contracts.file_open_scope(mode, workspace.len in 1 .. 201 && clean(workspace)) {
		scope = FileMentionScope{workspace, spot.machine, spot.path}
	}
	return FileDestination{
		pane: if mode == 1 { 'pi.files.file' } else { 'pi.files.pane' }
		pending: mode == 1
		key: spot.machine + ' ' + spot.path
		segments: segments
		scope: scope
	}
}

pub struct FilePathStep {
pub:
	folder string
	prefix string
	typed  string
}

// A plain backslash in a POSIX name does not start a path query. An
// absolute Windows drive or share still works on a POSIX client.
pub fn file_path_query(query string) bool {
	return query.len <= 4096 && (path_root(query) > 0 || query.contains('/'))
}

pub fn file_path_step(query string, home string, start string) !FilePathStep {
	if query.len > 4096 || !utf8.validate_str(query) || query.contains('\x00') {
		return error(unavailable)
	}
	base := if query.starts_with('~/') { home } else { start }
	cut := contracts.file_step_cut(query.len, last_separator(query, base))
	if cut < 0 { return error(unavailable) }
	mut typed := query[..cut]
	if cut > 0 && typed[cut - 1] !in [`/`, `\\`] { typed += '\\' }
	step_folder := if path_root(typed) > 0 {
		machine_path(typed)!.path()
	} else if typed.starts_with('~/') {
		appended_path(home, typed[2..])!
	} else {
		appended_path(start, typed)!
	}
	return FilePathStep{step_folder, query[cut..], typed}
}

fn (p MachinePath) display_path(start string, home string, show_home bool) string {
	mut working := []string{}
	if base := machine_path(start) {
		working = p.below(base) or { []string{} }
	}
	mut home_depth := 0
	mut inside_home := false
	mut relative := []string{}
	if base := machine_path(home) {
		home_depth = base.names.len
		if names := p.below(base) {
			inside_home = true
			relative = names.clone()
		}
	}
	match contracts.file_label_base(working.len, home_depth, inside_home, show_home) {
		1 { return working.join('/') }
		2 { return if relative.len == 0 { '~' } else { '~/' + relative.join('/') } }
		else { return if p.root == '/' { p.path() } else { p.path().replace('\\', '/') } }
	}
}

pub fn (p MachinePath) label(start string, home string) string {
	return p.display_path(start, home, true)
}

pub fn (p MachinePath) step_label(typed string, start string, home string) string {
	return p.display_path(start, home, typed.starts_with('~/'))
}
