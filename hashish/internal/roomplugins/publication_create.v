module roomplugins

import hashish.internal.model
import hashish.internal.storage
import json2
import os

// Only the validated dotted plugin name is substituted in V code.
// Title and description are data in plugin.json, never program text.
const starter_server = 'module main

import sdk.worker

fn invoke(method string, request string) !string {
	if method != \'status\' || request != \'{}\' {
		return error(\'Unsupported request\')
	}
	return \'{"state":"ready"}\'
}

fn main() {
	worker.serve(worker.Plugin{
		name:    \'@NAME@\'
		members: [\'status\']
		invoke:  invoke
	}) or { exit(1) }
}
'

struct MadeSource {
	folder string
	files  []string
}

fn creation_manifest(args json2.Any) !string {
	if args.as_map().keys().any(it !in ['name', 'folder', 'title', 'description']) {
		return error(source_invalid)
	}
	name := source_text(args, 'name')
	if !valid_plugin_name(name) || reserved_name(name) { return error(source_invalid) }
	derived := name.all_after_last('.').replace('-', ' ').capitalize()
	title := if 'title' in args.as_map() { source_text(args, 'title') } else { derived }
	summary := source_text(args, 'description')
	if !source_safe_text(title) || !source_safe_text(summary) || title.trim_space() != title || summary.trim_space() != summary {
		return error(source_invalid)
	}
	if summary.starts_with('#') {
		rest := summary.trim_left('#')
		if summary.len - rest.len <= 6 && (rest == '' || rest.starts_with(' ')) {
			return error(source_invalid)
		}
	}
	text := model.render({
		'name':        json2.Any(name)
		'title':       json2.Any(title)
		'description': json2.Any(summary)
		'version':     json2.Any('0.1.0')
	}, .canonical) + '\n'
	if read_manifest(text, false).problem != '' { return error(source_invalid) }
	return text
}

fn publication_inside(path string, root string) bool {
	// Conservative on case-insensitive filesystems. The case-sensitive
	// containment check on the private root is independent of this check.
	value := os.norm_path(path).to_lower()
	base := os.norm_path(root).to_lower().trim_right(os.path_separator)
	return value == base || value.starts_with(base + os.path_separator)
}

fn (s &PublicationHost) make_source(args json2.Any, workspace string, protected []string, kit bool) !MadeSource {
	manifest := creation_manifest(args)!
	typed := source_text(args, 'folder')
	if !source_safe_text(typed) || (!os.is_abs_path(typed) && !typed.starts_with('~/'))
		|| !os.is_abs_path(workspace) || workspace != os.norm_path(workspace)
		|| (workspace != s.root && !workspace.starts_with(s.root + os.path_separator))
		|| protected.len > 128 {
		return error(source_invalid)
	}
	leaf := typed.replace('\\', '/').all_after_last('/')
	if !folder_segment(leaf) || leaf.starts_with('.') || leaf.len > 160 {
		return error(source_invalid)
	}
	raw := if typed.starts_with('~/') { os.join_path(workspace, typed[2..]) } else { typed }
	target := s.folder_key(raw, '')![4..]
	if !target.starts_with(workspace + os.path_separator) || os.file_name(target) != leaf {
		return error(source_invalid)
	}
	if kit && (os.exists(target) || os.is_link(target)) { return error('Target already exists') }
	mut avoid := protected.clone()
	for key in ['plugins', 'plugin-sources', 'plugin-copies', '.git', '.hashstack'] {
		avoid << os.join_path(s.root, key)
	}
	for item in s.state.items {
		if item.key.starts_with('dir:') { avoid << item.key[4..] }
	}
	for dir in avoid {
		if !os.is_abs_path(dir) || !source_safe_text(dir) { return error(source_invalid) }
		if publication_inside(dir, target) || publication_inside(target, dir) {
			return error('Target is in or holds the plugin root')
		}
	}
	parent := os.dir(target)
	if !os.is_dir(parent) || os.exists(target) || os.is_link(target) {
		return error(source_invalid)
	}
	guard := fn [s] () bool {
		return s.authorized()
	}
	if kit {
		files := agent_starter(manifest, source_text(args, 'name'))
		storage.create_plugin_kit(parent, leaf, files, guard) or {
			return error('Cannot confirm plugin creation. Inspect the requested folder.')
		}
		mut names := files.keys()
		names.sort()
		return MadeSource{target, names}
	}
	code := starter_server.replace('@NAME@', source_text(args, 'name'))
	storage.create_plugin_folder(parent, leaf, manifest, code, guard) or {
		return error('Cannot confirm plugin creation. Inspect the requested folder.')
	}
	return MadeSource{target, ['plugin.json', 'server.v']}
}

fn made_reply(name string, made MadeSource, install json2.Any, restart string) string {
	mut value := install
	mut lines := []string{}
	for part in name.split('.') {
		if !part.contains('-') { continue }
		tool := name.replace('.', '__').replace('-', '_') + '__counter__increment'
		lines << "warning: ${part} reads ${part.replace('-', '_')} in a kind's tool names: ${tool}"
		break
	}
	mut failed := true
	if source_kind(value) != 'not_known' {
		if said := source_answer(value, restart) {
			failed = said.failed
			lines << said.lines
		} else {
			value = source_problem('not_known', 'Installation reply unavailable')
		}
	}
	if source_kind(value) == 'not_known' {
		lines << 'the folder was made: ' + made.folder + '; whether it was installed is not known (' +
			source_text(value, 'why') + '): the plugin sources say'
	}
	return model.encode({
		'kind':    json2.Any('made')
		'folder':  made.folder
		'files':   model.strings_any(made.files)
		'install': value
		'lines':   model.strings_any(lines)
		'failed':  failed
	})
}

fn create_and_add(name string, made MadeSource, restart string, add fn (string) !string) string {
	request := model.encode({
		'source': json2.Any('dir:' + made.folder)
		'turnOn': json2.Any([]json2.Any{})
	})
	reply := add(request) or {
		return made_reply(name, made, source_problem('not_known', err.msg()), restart)
	}
	install := source_body(reply) or { source_problem('not_known', 'Installation reply unavailable') }
	return made_reply(name, made, install, restart)
}

fn (host SourceHost) create_checked(args json2.Any, workspace string, protected []string) !MadeSource {
	mut s := host.host
	s.gate.lock()
	defer { s.gate.unlock() }
	s.refresh() or {
		s.stop()
		return error(publication_unavailable)
	}
	return s.make_source(args, workspace, protected, false)!
}

// Trusted workspace and protected roots must be fixed by the host. Never
// read them from the command. Making a source does not grant it approval.
pub fn (host SourceHost) create_plugin(workspace string, protected []string, text string) !string {
	args := source_body(text)!
	made := host.create_checked(args, workspace, protected)!
	return create_and_add(source_text(args, 'name'), made, 'pi-roam restart', fn [host] (request string) !string {
		return host.call('add', request) or { return error('Installation reply unavailable') }
	})
}
